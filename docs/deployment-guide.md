# Kitchen Hero — Production Container Deployment Guide

This guide deploys **Kitchen Hero** on a Linux host running **Docker**, **Docker Compose v2**, **`jwilder/nginx-proxy`**, and **`jrcs/letsencrypt-nginx-proxy-companion:latest`**.

---

## Architecture Overview

- **`web`** (`nginx:1.27-alpine` + `docker/nginx/default.conf`): Serves the prebuilt static Flutter Web bundle mounted read-only from `./deploy/web` and reverse-proxies `/api/*` and `/ws/*` to `api:8080`. This is the **only** service attached to the external `jwilder/nginx-proxy` network (`VIRTUAL_HOST`, `LETSENCRYPT_HOST`, `LETSENCRYPT_EMAIL`). No Flutter SDK is needed on the VPS.
- **`api`** (`apps/api/Dockerfile`): AOT-compiled Dart Frog API and WebSocket hub on the private `internal` Docker network.
- **`postgres`** (`postgres:16-alpine`): Primary database on the private `internal` Docker network (no host ports exposed).
- **`minio`** + **`minio-init`** (`cgr.dev/chainguard/minio:latest`): Self-hosted S3-compatible object storage for photos and invoice PDFs on the private `internal` Docker network (no host ports exposed).

---

## 1. Host Prerequisites

- Linux VM (2+ vCPU, 4 GB RAM, 40+ GB SSD) with a public DNS `A`/`AAAA` record pointing to the host (e.g., `ops.therestaurant.ca`).
- Docker Engine (`>= 24`) and Docker Compose v2 (`docker compose version`). No Flutter SDK is required on the host.
- `jwilder/nginx-proxy` and `jrcs/letsencrypt-nginx-proxy-companion:latest` already running on the host and attached to a shared external Docker network (e.g., `nginx-proxy`; check with `docker network ls`).
- **Upload size limit on `jwilder/nginx-proxy`:** Nginx defaults to `client_max_body_size 1m;`, which will reject Kitchen Hero photo/PDF uploads (up to 10 MiB) with HTTP `413`. Add `client_max_body_size 16m;` to your `nginx-proxy` host's `vhost.d/<VIRTUAL_HOST>` file (or global `conf.d` override):
  ```bash
  echo 'client_max_body_size 16m;' | sudo tee /path/to/nginx-proxy/vhost.d/ops.therestaurant.ca
  docker exec <nginx-proxy-container> nginx -s reload
  ```

---

## 2. Build & Sync the Flutter Web Bundle (Local Machine)

Release Flutter Web builds default `API_BASE_URL` to `window.location.origin`, so a single build works on any domain behind Nginx without baking hostnames into the bundle.

On your dev machine (with Flutter installed), build and `rsync` the static web bundle to the host:

```bash
./scripts/build-web.sh --rsync user@host:/srv/kitchen_hero/deploy/web
```

*(Make sure `/srv/kitchen_hero/deploy/web` exists on the host first, e.g., `ssh user@host "mkdir -p /srv/kitchen_hero/deploy/web"`.)*

---

## 3. Configure Production Environment Variables (Host)

Clone or pull this repository on the host, then create `.env.prod` from `.env.prod.example`:

```bash
cp .env.prod.example .env.prod
chmod 600 .env.prod
```

Edit `.env.prod` and replace every `CHANGE_ME_*` placeholder, domain, email, and network name. Never commit `.env.prod` to git.

| Variable | Required | Notes / Production Guidance |
| --- | --- | --- |
| `VIRTUAL_HOST` | Yes | Public hostname routed by `jwilder/nginx-proxy` (e.g., `ops.therestaurant.ca`). |
| `LETSENCRYPT_HOST` | Yes | Usually identical to `VIRTUAL_HOST`. |
| `LETSENCRYPT_EMAIL` | Yes | Email for Let's Encrypt certificate notifications. |
| `NGINX_PROXY_NETWORK` | Yes | External Docker network shared with `jwilder/nginx-proxy` (default `nginx-proxy`). |
| `WEB_DIST_DIR` | No | Host directory containing the prebuilt Flutter Web bundle (default `./deploy/web`). |
| `POSTGRES_DB` | Yes | Database name (e.g., `kitchen_hero`). |
| `POSTGRES_USER` | Yes | Database user (e.g., `kitchen_hero`). |
| `POSTGRES_PASSWORD` | Yes | Strong random password (`openssl rand -base64 32`). |
| `MINIO_ENDPOINT` | Yes | `http://minio:9000` for co-located MinIO, or your managed S3/GCS endpoint (see Section 7). |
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

## 4. Deploy & Initialize Pilot Data (Host)

Run the deploy helper script from the repository root on the host:

```bash
# First deploy (builds API, starts stack, and runs idempotent pilot seed)
./scripts/deploy.sh --seed-pilot

# Subsequent deploys / updates
./scripts/deploy.sh
```

Or run Docker Compose directly:

```bash
docker compose --env-file .env.prod -f docker-compose.prod.yml up -d --build --wait --remove-orphans
```

Verify readiness once `jrcs/letsencrypt-nginx-proxy-companion` provisions the TLS certificate:

```bash
curl -fsS https://ops.therestaurant.ca/api/v1/health/ready
```

Expected response includes `"status":"ok"` for both PostgreSQL and object storage.

Sign in at `https://ops.therestaurant.ca` with `BOOTSTRAP_ADMIN_EMAIL` / `BOOTSTRAP_ADMIN_PASSWORD`, rotate the admin password, create real **Staff Members** (with individual passwords and 4-digit Station PINs), and pair the kitchen and packaging tablets.

---

## 5. Updating / Re-deploying

- **Web-only update** (no restart needed — Nginx serves the mounted files immediately):
  ```bash
  ./scripts/build-web.sh --rsync user@host:/srv/kitchen_hero/deploy/web
  ```
- **API / full stack update** (on the host):
  ```bash
  git pull
  ./scripts/deploy.sh
  ```
  Database migrations under `apps/api/migrations/` run automatically when the `api` container starts.

---

## 6. PostgreSQL Backup & Restore

### Daily Automated Backup

Run a compressed custom-format dump via `cron` or a `systemd` timer (keep at least 14–30 daily snapshots off-host):

```bash
# Example daily backup command (02:15 local time)
mkdir -p /srv/kitchen-hero/backups
docker compose --env-file .env.prod -f docker-compose.prod.yml exec -T postgres \
  sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --format=custom --compress=9' \
  > "/srv/kitchen-hero/backups/kitchen_hero_$(date -u +%Y%m%dT%H%M%SZ).dump"
```

### Restore from a Backup

Stop the `api` container before restoring so no active connections block schema replacement:

```bash
docker compose --env-file .env.prod -f docker-compose.prod.yml stop api

docker compose --env-file .env.prod -f docker-compose.prod.yml exec -T postgres \
  sh -c 'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists --no-owner' \
  < /srv/kitchen-hero/backups/kitchen_hero_20260101T021500Z.dump

docker compose --env-file .env.prod -f docker-compose.prod.yml start api
```

---

## 7. Object Storage: Self-Hosted MinIO vs. Managed S3 / GCS

Kitchen Hero communicates with object storage using SigV4-signed path-style S3 HTTP requests (`apps/api/lib/src/storage/object_storage_client.dart`).

### Option A: Self-Hosted MinIO (Default in `docker-compose.prod.yml`)

- Set `MINIO_ENDPOINT=http://minio:9000`, `MINIO_REGION=us-east-1`, and strong `MINIO_ROOT_USER` / `MINIO_ROOT_PASSWORD` in `.env.prod`.
- Back up the `minio_data` volume alongside PostgreSQL (e.g., `mc mirror` to an off-site bucket or nightly `restic` snapshot).

### Option B: Managed AWS S3 or Google Cloud Storage (HMAC)

1. Remove the `minio` and `minio-init` services (and the `minio-init` `depends_on` entry and `MINIO_ENDPOINT` override on `api`) from `docker-compose.prod.yml`.
2. Provision a private bucket with public access blocked and versioning/lifecycle policies enabled.
3. Configure `.env.prod` for your cloud provider:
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
