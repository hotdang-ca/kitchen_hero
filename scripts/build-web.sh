#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="${ROOT_DIR}/apps/app"
LOCAL_DIST_DIR="${ROOT_DIR}/deploy/web"
RSYNC_TARGET=""
API_BASE_URL=""

usage() {
  cat <<'EOF'
Usage: scripts/build-web.sh [options]

Compile the Flutter Web release bundle locally (avoiding a Flutter build on the VPS)
and optionally rsync it directly to the production host.

Options:
  --rsync <user@host:/path/to/deploy/web>
                        Rsync the built bundle to a remote host after building
  --api-base-url <url>  Optional explicit API_BASE_URL override (by default, release
                        web builds use window.location.origin automatically)
  -h, --help            Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --rsync)
      RSYNC_TARGET="$2"
      shift 2
      ;;
    --api-base-url)
      API_BASE_URL="$2"
      shift 2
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

if ! command -v flutter >/dev/null 2>&1; then
  echo "Error: flutter is not installed or not on PATH." >&2
  exit 1
fi

echo "Building Flutter Web release bundle..."
cd "${APP_DIR}"
flutter pub get

BUILD_ARGS=(build web --release)
if [[ -n "${API_BASE_URL}" ]]; then
  BUILD_ARGS+=("--dart-define=API_BASE_URL=${API_BASE_URL}")
fi

flutter "${BUILD_ARGS[@]}"

mkdir -p "${LOCAL_DIST_DIR}"
rsync -a --delete "${APP_DIR}/build/web/" "${LOCAL_DIST_DIR}/"
echo "Local bundle staged at ${LOCAL_DIST_DIR}/"

if [[ -n "${RSYNC_TARGET}" ]]; then
  if ! command -v rsync >/dev/null 2>&1; then
    echo "Error: rsync is not installed or not on PATH." >&2
    exit 1
  fi
  TARGET_SLASH="${RSYNC_TARGET%/}/"
  echo "Syncing Flutter Web bundle to ${TARGET_SLASH}..."
  rsync -avz --delete "${LOCAL_DIST_DIR}/" "${TARGET_SLASH}"
  echo "Sync complete."
fi
