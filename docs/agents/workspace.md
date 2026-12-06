# Workspace & Testing Notes

Non-obvious conventions and gotchas for working in this repository.

## Local Toolchain & Verification

- **Toolchain paths:** Flutter/Dart (`~/.asdf`), pub cache (`~/.pub-cache`), and Docker config (`~/.docker`) live outside the repository; `dart`, `flutter`, `docker compose`, and `.githooks/pre-commit` require access to those directories.
- **Single-file tests:** `dart test apps/api/test/<file>.dart` works from the repo root as well as inside `apps/api`.

## Flutter UI (`apps/app`)

- **Flutter 3.50 Material import:** Import `package:material_ui/material_ui.dart` for Material widgets. `package:flutter/material.dart` is deprecated in Flutter 3.50 and fails `dart analyze --fatal-infos`.

## Dart Frog API (`apps/api`)

- **Single routing tree:** Add new endpoints under `apps/api/routes/` (entry in `apps/api/main.dart`) and mount each route file in `ApiTestHarness` (`apps/api/test/helpers/api_test_harness.dart`). `apps/api/test/routes_sync_test.dart` fails if `routes/` and `ApiTestHarness` diverge.
- **Production build:** `make build-api` runs `dart_frog build` (requires `dart pub global activate dart_frog_cli`).
- **Migrations:** Add forward SQL files under `apps/api/migrations/` (lexical prefix `NNNN_description.sql`). Run standalone via `make migrate`.

## Docker Stack & Testing Seams

- **MinIO images:** Official Docker Hub `minio/minio` and `minio/mc` images are unavailable; `docker-compose.yml` uses `cgr.dev/chainguard/minio:latest` and `cgr.dev/chainguard/minio-client:latest-dev`.
- **Seam 1 (`apps/api`):** Start Postgres + MinIO (`make up` or `docker compose up -d postgres minio minio-init`) before running `make test-api`. Suites run sequentially (`apps/api/dart_test.yaml`) against `POSTGRES_TEST_DB` and `MINIO_TEST_BUCKET` via `apps/api/test/helpers/api_test_harness.dart`.
- **Seam 2 (`apps/app`):** Pump the app shell via `apps/app/test/helpers/app_test_harness.dart` wired to `InMemoryKitchenHeroTransport` (`make test-app`).
- **Full verification:** Run `make check` (`format-check`, `analyze`, `build-api`, and all three test suites). Run `make setup-hooks` once per clone to enable `.githooks/pre-commit`.
