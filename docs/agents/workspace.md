# Workspace & Testing Notes

Non-obvious conventions and gotchas for working in this repository.

## Local Toolchain & Verification

- **Toolchain & host access:** `make check-static` (`format-check`, `analyze`, `test-shared`) runs standalone without network or Docker. `docker compose` (`~/.docker`), `make build-api` (`~/.mason-cache`, `~/.dart-cli-completion`), `make test-api` (`localhost:5432`/`9000`), `make test-app` (loopback test-runner socket), and GPG-signed `git commit` (`~/.gnupg`) require host sockets or home-directory caches.
- **File discovery:** Prefer `git ls-files packages apps docs` over `find` when surveying the workspace so `.dart_tool/` and `build/` caches stay out of output.
- **Single-file tests:** `dart test apps/api/test/<file>.dart` works from the repo root as well as inside `apps/api`.

## Flutter UI (`apps/app`)

- **Flutter 3.50 Material import:** Import `package:material_ui/material_ui.dart` for Material widgets. `package:flutter/material.dart` is deprecated in Flutter 3.50 and fails `dart analyze --fatal-infos`.

## Dart Frog API (`apps/api`)

- **Single routing tree:** Add new endpoints under `apps/api/routes/` (entry in `apps/api/main.dart`) using `lower_case_with_underscores` route filenames (e.g. `pairing_code.dart`, not `pairing-code.dart`, to satisfy `file_names` under `--fatal-infos`). Mount each route file in `ApiTestHarness` (`apps/api/test/helpers/api_test_harness.dart`), mapping Dart Frog `[param]` directories to `<param>` router paths. `apps/api/test/routes_sync_test.dart` fails if `routes/` and `ApiTestHarness` diverge.
- **Production build:** `make build-api` runs `dart_frog build` (requires `dart pub global activate dart_frog_cli`).
- **Migrations & env sync:** Add forward SQL files under `apps/api/migrations/` (lexical prefix `NNNN_description.sql`). Run standalone via `make migrate` and seed optional local dev Staff Members via `make seed-dev`. Wire every new production `ApiConfig` env key into `docker-compose.yml` and `.env.example` (`apps/api/test/config_env_sync_test.dart` fails on drift).

## Docker Stack & Testing Seams

- **MinIO images:** Official Docker Hub `minio/minio` and `minio/mc` images are unavailable; `docker-compose.yml` uses `cgr.dev/chainguard/minio:latest` and `cgr.dev/chainguard/minio-client:latest-dev`.
- **Seam 1 (`apps/api`):** Start Postgres + MinIO (`make up` or `docker compose up -d postgres minio minio-init`) before running `make test-api`. Suites run sequentially (`apps/api/dart_test.yaml`) against `POSTGRES_TEST_DB` and `MINIO_TEST_BUCKET` via `apps/api/test/helpers/api_test_harness.dart`.
- **Seam 2 (`apps/app`):** Pump the app shell via `apps/app/test/helpers/app_test_harness.dart` wired to `InMemoryKitchenHeroTransport` (`make test-app`).
- **Full verification:** Run `make check-static` for fast static checks (`format-check`, `analyze`, `test-shared`), and `make check` for full verification including `build-api`, `test-api`, and `test-app`. Run `make setup-hooks` once per clone to enable `.githooks/pre-commit`.
