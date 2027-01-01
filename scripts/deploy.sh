#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COMPOSE_FILE="${ROOT_DIR}/docker-compose.prod.yml"
ENV_FILE="${ROOT_DIR}/.env.prod"
SEED_PILOT=false

usage() {
  cat <<'EOF'
Usage: scripts/deploy.sh [options]

Deploy Kitchen Hero using Docker Compose behind jwilder/nginx-proxy and
jrcs/letsencrypt-nginx-proxy-companion.

Options:
  --env-file <path>   Path to production env file (default: .env.prod)
  --seed-pilot        Run the idempotent pilot seed after containers are healthy
  -h, --help          Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --env-file)
      ENV_FILE="$2"
      shift 2
      ;;
    --seed-pilot)
      SEED_PILOT=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if ! command -v docker >/dev/null 2>&1; then
  echo "Error: docker is not installed or not on PATH." >&2
  exit 1
fi

if ! docker compose version >/dev/null 2>&1; then
  echo "Error: Docker Compose v2 ('docker compose') is required." >&2
  exit 1
fi

if [[ ! -f "${ENV_FILE}" ]]; then
  echo "Error: ${ENV_FILE} not found." >&2
  echo "Copy .env.prod.example to .env.prod, set secrets/domain, and chmod 600 .env.prod." >&2
  exit 1
fi

if grep -Eq 'CHANGE_ME_' "${ENV_FILE}"; then
  echo "Error: ${ENV_FILE} still contains CHANGE_ME_ placeholder values." >&2
  echo "Replace all placeholders with strong production secrets before deploying." >&2
  exit 1
fi

set -a
# shellcheck disable=SC1090
source "${ENV_FILE}"
set +a

PROXY_NET="${NGINX_PROXY_NETWORK:-nginx-proxy}"
if ! docker network inspect "${PROXY_NET}" >/dev/null 2>&1; then
  echo "Error: External Docker network '${PROXY_NET}' does not exist." >&2
  echo "Create it or set NGINX_PROXY_NETWORK in ${ENV_FILE} to the network used by jwilder/nginx-proxy." >&2
  exit 1
fi

WEB_DIR="${WEB_DIST_DIR:-${ROOT_DIR}/deploy/web}"
if [[ "${WEB_DIR}" != /* ]]; then
  WEB_DIR="${ROOT_DIR}/${WEB_DIR}"
fi
if [[ ! -f "${WEB_DIR}/index.html" ]]; then
  echo "Error: Prebuilt Flutter Web bundle not found at ${WEB_DIR}/index.html." >&2
  echo "Build it on your dev machine and sync it to this host first:" >&2
  echo "  ./scripts/build-web.sh --rsync user@host:${WEB_DIR}" >&2
  exit 1
fi

echo "Building and starting Kitchen Hero production stack for ${VIRTUAL_HOST}..."
ENV_FILE="${ENV_FILE}" BUILDKIT_PROGRESS=plain docker compose \
  --env-file "${ENV_FILE}" \
  -f "${COMPOSE_FILE}" \
  up -d --build --wait --remove-orphans

if [[ "${SEED_PILOT}" == "true" ]]; then
  API_CONTAINER_ID="$(ENV_FILE="${ENV_FILE}" docker compose --env-file "${ENV_FILE}" -f "${COMPOSE_FILE}" ps -q api)"
  INTERNAL_NET="$(docker inspect -f '{{range $name, $_ := .NetworkSettings.Networks}}{{$name}}{{end}}' "${API_CONTAINER_ID}")"
  echo "Running idempotent pilot seed on network '${INTERNAL_NET}'..."
  docker run --rm \
    --network "${INTERNAL_NET}" \
    --env-file "${ENV_FILE}" \
    -e POSTGRES_HOST=postgres \
    -e POSTGRES_PORT=5432 \
    -v "${ROOT_DIR}:/workspace:ro" \
    -w /workspace/apps/api \
    dart:stable sh -c '
      set -e
      mkdir -p /tmp/seed-workspace/packages /tmp/seed-workspace/apps
      cp -r /workspace/packages/shared /tmp/seed-workspace/packages/shared
      cp -r /workspace/apps/api /tmp/seed-workspace/apps/api
      printf "name: kitchen_hero_workspace\npublish_to: none\nenvironment:\n  sdk: ^3.6.0\nworkspace:\n  - packages/shared\n  - apps/api\n" > /tmp/seed-workspace/pubspec.yaml
      cd /tmp/seed-workspace/apps/api
      dart pub get
      dart run bin/seed_pilot.dart
    '
fi

echo ""
echo "Kitchen Hero is up!"
echo "Verify readiness once Let's Encrypt finishes provisioning TLS:"
echo "  curl -fsS https://${VIRTUAL_HOST}/api/v1/health/ready"
echo ""
echo "Reminder: Ensure jwilder/nginx-proxy allows uploads >= 16m (client_max_body_size 16m;)"
echo "in your proxy vhost.d/${VIRTUAL_HOST} or conf.d so photo/PDF uploads are not rejected with 413."
