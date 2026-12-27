# Kitchen Hero — Production Container Deployment Guide

This guide deploys **Kitchen Hero** on a single Linux host using **Docker Compose**, a **Caddy** automatic-TLS reverse proxy, static **Flutter Web** hosting, **PostgreSQL 16**, and **MinIO** (or managed S3/GCS) object storage.

---

## 1. Host Prerequisites

- Linux VM (2+ vCPU, 4 GB RAM, 40+ GB SSD) with a public DNS record pointing to the host (e.g., `ops.therestaurant.ca`).
- Ports `80/tcp` and `443/tcp` open to the internet (for Let's Encrypt HTTP-01/TLS-ALPN-01 and HTTPS traffic). Keep PostgreSQL (`5432`) and MinIO (`9000`/`9001`) bound strictly to the internal Docker network—never expose them publicly.
- Docker Engine (`>= 24`) and Docker Compose v2 (`docker compose version`).
- Flutter SDK (Dart `^3.6.0+`) on your build machine (or CI runner) to compile the static Flutter Web bundle.

---

## 2. Build the Flutter Web Bundle

On your build machine or CI runner, compile the release Flutter Web bundle pointing at your production origin (same-origin relative or explicit HTTPS URL):

```bash
cd apps/app
flutter pub get
flutter build web --release \
  --dart-define=API_BASE_URL=https://ops.therestaurant.ca
```

Copy `apps/app/build/web/` to `/srv/kitchen-hero/web` on the production host (e.g., via `rsync -avz --delete apps/app/build/web/ user@host:/srv/kitchen-hero/web/`).

---

## 3. Configure Production Environment Variables

Create `/srv/kitchen-hero/.env` (`chmod 600 /srv/kitchen-hero/.env`) and replace every secret and placeholder below. Never commit `.env` to git.

| Variable | Required | Notes / Production Guidance |
| --- | --- | --- |
| `POSTGRES_DB` | Yes | Database name (e.g., `kitchen_hero`). |
| `POSTGRES_USER` | Yes | Database user (e.g., `kitchen_hero`). |
| `POSTGRES_PASSWORD` | Yes | Strong random password (`openssl rand -base64 32`). |
| `MINIO_ENDPOINT` | Yes | `http://minio:9000` for co-located MinIO, or your managed S3/GCS endpoint (see Section 8). |
| `MINIO_ROOT_USER` | Yes | MinIO root user or S3/GCS HMAC access key ID. |
| `MINIO_ROOT_PASSWORD` | Yes | MinIO root password or S3/GCS HMAC secret key (`openssl rand -base64 32`). |
| `MINIO_BUCKET` | Yes | Bucket name for photos and invoice PDFs (e.g., `kitchen-hero-media`). |
| `MINIO_REGION` | Yes | Region string (e.g., `us-east-1` for MinIO, or your cloud bucket region). |
| `MEDIA_MAX_UPLOAD_BYTES` | No | Max upload size in bytes (default `10485760` = 10 MiB). |
| `BISTRO_NAME` | Yes | Display name persisted in `bistro_settings` (e.g., `The Restaurant`). |
| `BISTRO_TIMEZONE` | Yes | IANA timezone for business-day & CSV formatting (e.g., `America/Winnipeg`). |
| `AUTH_JWT_SECRET` | Yes | High-entropy HS256 signing secret (`openssl rand -hex 48`). |
| `AUTH_ACCESS_TOKEN_TTL_SECONDS` | No | Individual JWT access token TTL (default `900` = 15 min). |
| `AUTH_REFRESH_TOKEN_TTL_SECONDS` | No | Refresh token TTL (default `2592000` = 30 days). |
| `STATION_PAIRING_CODE_TTL_SECONDS` | No | One-time Station pairing code TTL (default `900` = 15 min). |
| `ACTING_STAFF_TOKEN_TTL_SECONDS` | No | PIN-verified acting Staff Member token TTL (default `900` = 15 min). |
| `STATION_PIN_MAX_FAILED_ATTEMPTS` | No | Failed PIN attempts before lockout (default `5`). |
| `STATION_PIN_RATE_LIMIT_WINDOW_SECONDS` | No | Lockout window in seconds (default `300`). |
| `BOOTSTRAP_ADMIN_NAME` | Yes | Initial Admin display name (e.g., `Bistro Admin`). |
| `BOOTSTRAP_ADMIN_EMAIL` | Yes | Initial Admin email address. |
| `BOOTSTRAP_ADMIN_PASSWORD` | Yes | Strong initial Admin password (rotate after first login). |

---

## 4. Caddy TLS Reverse Proxy (`Caddyfile`)

Create `/srv/kitchen-hero/Caddyfile`. Caddy automatically provisions and renews Let's Encrypt TLS certificates, forwards `/api/*` and WebSocket upgrades on `/ws/*` to the Dart Frog API container, and serves the static Flutter Web SPA from `/srv/web`:

```caddyfile
ops.therestaurant.ca {
    encode zstd gzip

    # REST API and WebSocket event hub
    handle /api/* {
        reverse_proxy api:8080
    }

    handle /ws/* {
        reverse_proxy api:8080
    }

    # Static Flutter Web application (SPA fallback)
    handle {
        root * /srv/web
        try_files {path} /index.html
        file_server
    }

    header {
        Strict-Transport-Security "max-age=31536000; includeSubDomains"
        X-Content-Type-Options "nosniff"
        X-Frame-Options "DENY"
        Referrer-Policy "strict-origin-when-cross-origin"
    }
}
```

---

## 5. Production Docker Compose (`docker-compose.prod.yml`)

Place `/srv/kitchen-hero/docker-compose.prod.yml` alongside your repo checkout (or point `image:` at your built container registry image):

```yaml
services:
  caddy:
    image: caddy:2-alpine
    restart: unless-stopped
    ports:
      - "80:80"
      - "443:443"
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
      - ./web:/srv/web:ro
      - caddy_data:/data
      - caddy_config:/config
    depends_on:
      api:
        condition: service_healthy

  postgres:
    image: postgres:16-alpine
    restart: unless-stopped
    env_file: .env
    environment:
      TZ: UTC
    volumes:
      - postgres_data:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U ${POSTGRES_USER} -d ${POSTGRES_DB}"]
      interval: 10s
      timeout: 5s
      retries: 10

  minio:
    image: cgr.dev/chainguard/minio:latest
    restart: unless-stopped
    command: server /data --console-address ":9001"
    env_file: .env
    volumes:
      - minio_data:/data

  minio-init:
    image: cgr.dev/chainguard/minio-client:latest-dev
    depends_on:
      - minio
    env_file: .env
    entrypoint:
      - /bin/sh
      - -c
      - |
        until mc alias set local http://minio:9000 "$$MINIO_ROOT_USER" "$$MINIO_ROOT_PASSWORD"; do
          sleep 1
        done
        mc mb --ignore-existing "local/$$MINIO_BUCKET"
    restart: "no"

  api:
    build:
      context: .
      dockerfile: apps/api/Dockerfile
    restart: unless-stopped
    env_file: .env
    environment:
      PORT: 8080
      POSTGRES_HOST: postgres
      POSTGRES_PORT: 5432
      MINIO_ACCESS_KEY: ${MINIO_ROOT_USER}
      MINIO_SECRET_KEY: ${MINIO_ROOT_PASSWORD}
    depends_on:
      postgres:
        condition: service_healthy
      minio-init:
        condition: service_completed_successfully
    healthcheck:
      test: ["CMD", "curl", "-fsS", "http://localhost:8080/api/v1/health/live"]
      interval: 10s
      timeout: 5s
      retries: 10

volumes:
  caddy_data:
  caddy_config:
  postgres_data:
  minio_data:
```

---

## 6. Start the Stack & Initialize Pilot Data

1. Build and start all services:
   ```bash
   docker compose -f docker-compose.prod.yml up -d --build
   ```
2. Verify readiness through Caddy:
   ```bash
   curl -fsS https://ops.therestaurant.ca/api/v1/health/ready
   ```
   Expected response includes `"status":"ok"` for both PostgreSQL and object storage.
3. Run the idempotent pilot seed once inside an ephemeral `dart:stable` container attached to the Compose network (since `postgres` is intentionally not exposed on the host) to populate starter **Stations**, **Checklist Templates**, **Menu Items** & **Pack Rules**, and *Catering Van #1* without committing any real **Staff Member** credentials:
   ```bash
   docker run --rm \
     --network kitchen-hero_default \
     --env-file /srv/kitchen-hero/.env \
     -e POSTGRES_HOST=postgres \
     -e POSTGRES_PORT=5432 \
     -v /srv/kitchen-hero/repo:/workspace:ro \
     -w /workspace/apps/api \
     dart:stable sh -c "dart pub get && dart run bin/seed_pilot.dart"
   ```
   *(Replace `kitchen-hero_default` with your Compose project's network name from `docker network ls`.)*
4. Sign in at `https://ops.therestaurant.ca` with `BOOTSTRAP_ADMIN_EMAIL` / `BOOTSTRAP_ADMIN_PASSWORD`, create real **Staff Members** (with individual passwords and 4-digit Station PINs), and pair the kitchen and packaging tablets.

---

## 7. PostgreSQL Backup & Restore

### Daily Automated Backup

Run a compressed custom-format dump via `cron` or a `systemd` timer (keep at least 14–30 daily snapshots off-host):

```bash
# Example daily backup command (02:15 local time)
mkdir -p /srv/kitchen-hero/backups
docker compose -f /srv/kitchen-hero/docker-compose.prod.yml exec -T postgres \
  sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --format=custom --compress=9' \
  > "/srv/kitchen-hero/backups/kitchen_hero_$(date -u +%Y%m%dT%H%M%SZ).dump"
```

### Restore from a Backup

Stop the `api` container before restoring so no active connections block schema replacement:

```bash
docker compose -f /srv/kitchen-hero/docker-compose.prod.yml stop api

docker compose -f /srv/kitchen-hero/docker-compose.prod.yml exec -T postgres \
  sh -c 'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists --no-owner' \
  < /srv/kitchen-hero/backups/kitchen_hero_20260101T021500Z.dump

docker compose -f /srv/kitchen-hero/docker-compose.prod.yml start api
```

---

## 8. Object Storage: Self-Hosted MinIO vs. Managed S3 / GCS

Kitchen Hero communicates with object storage using SigV4-signed path-style S3 HTTP requests (`apps/api/lib/src/storage/object_storage_client.dart`).

### Option A: Self-Hosted MinIO (Default in `docker-compose.prod.yml`)

- Set `MINIO_ENDPOINT=http://minio:9000`, `MINIO_REGION=us-east-1`, and strong `MINIO_ROOT_USER` / `MINIO_ROOT_PASSWORD`.
- Back up the `minio_data` volume alongside PostgreSQL (e.g., `mc mirror` to an off-site bucket or nightly `restic` snapshot).

### Option B: Managed AWS S3 or Google Cloud Storage (HMAC)

1. Remove the `minio` and `minio-init` services (and the `minio-init` `depends_on` entry on `api`) from `docker-compose.prod.yml`.
2. Provision a private bucket with public access blocked and versioning/lifecycle policies enabled.
3. Configure `.env` for your cloud provider:
   - **AWS S3:**
     ```env
     MINIO_ENDPOINT=https://s3.<region>.amazonaws.com
     MINIO_REGION=<region>
     MINIO_BUCKET=<your-private-bucket>
     MINIO_ROOT_USER=<iam-access-key-id>
     MINIO_ROOT_PASSWORD=<iam-secret-access-key>
     ```
     Grant the IAM user only `s3:GetObject`, `s3:PutObject`, `s3:DeleteObject`, `s3:HeadObject`, and `s3:ListBucket` scoped to `<your-private-bucket>`.
   - **Google Cloud Storage (S3 Interoperability / HMAC):**
     ```env
     MINIO_ENDPOINT=https://storage.googleapis.com
     MINIO_REGION=auto
     MINIO_BUCKET=<your-private-gcs-bucket>
     MINIO_ROOT_USER=<gcs-hmac-access-id>
     MINIO_ROOT_PASSWORD=<gcs-hmac-secret>
     ```
     Create a dedicated service account with `roles/storage.objectAdmin` on the bucket and generate an HMAC key for it.
4. Restart `api` and verify `GET /api/v1/health/ready` reports object storage healthy.
