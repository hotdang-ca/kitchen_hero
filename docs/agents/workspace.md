# Workspace & Testing Notes

Non-obvious conventions and gotchas for working in this repository.

## Local Toolchain & Verification

- **Toolchain & host access:** `make check-static` (`format-check`, `analyze`, `test-shared`, `test-api-static`) runs standalone without network or Docker. `docker compose` (`~/.docker`), `make build-api` (`~/.mason-cache`, `~/.dart-cli-completion`), `make test-api` (`localhost:5432`/`9000`, and `api_middleware_test.dart` binds loopback `127.0.0.1`), `make test-app` (loopback test-runner socket), and `git` write operations (`git add`, `git mv`, GPG-signed `git commit` using `.git/index.lock` and `~/.gnupg`) require host sockets or home-directory caches.
- **File discovery:** Prefer `git ls-files packages apps docs` over `find` when surveying the workspace so `.dart_tool/` and `build/` caches stay out of output.
- **Single-file / subset API tests:** Run `cd apps/api && dart test test/<file>.dart` so `apps/api/dart_test.yaml` (`concurrency: 1`) applies. When invoking multiple API test files from the repo root, pass `-j 1` so suites don't clobber the shared Postgres/MinIO test state.

## Flutter UI (`apps/app`)

- **Flutter 3.50 Material import:** Import `package:material_ui/material_ui.dart` for Material widgets. `package:flutter/material.dart` is deprecated in Flutter 3.50 and fails `dart analyze --fatal-infos`.

## Dart Frog API (`apps/api`)

- **Single routing tree:** Add new HTTP (`api/v1/...`) and WebSocket (`ws/v1/...`) endpoints under `apps/api/routes/` (entry in `apps/api/main.dart`) using `lower_case_with_underscores` route filenames (e.g. `pairing_code.dart`, not `pairing-code.dart`, to satisfy `file_names` under `--fatal-infos`). Mount each route file in `ApiTestHarness` (`apps/api/test/helpers/api_test_harness.dart`, which provides `uri` and `wsUri`), mapping Dart Frog `[param]` directories to `<param>` router paths. `apps/api/test/routes_sync_test.dart` fails if `routes/` and `ApiTestHarness` diverge.
- **Production build:** `make build-api` runs `dart_frog build` (requires `dart pub global activate dart_frog_cli`).
- **Migrations & env sync:** Add forward SQL files under `apps/api/migrations/` (lexical prefix `NNNN_description.sql`); `MigrationRunner` splits statements on `;`, so keep migrations standard DDL without PL/pgSQL `$$` blocks. Run standalone via `make migrate` and seed optional local dev Staff Members via `make seed-dev`. Wire every new production `ApiConfig` env key into `docker-compose.yml` and `.env.example` (`apps/api/test/config_env_sync_test.dart` fails on drift).

## Docker Stack & Testing Seams

- **MinIO images:** Official Docker Hub `minio/minio` and `minio/mc` images are unavailable; `docker-compose.yml` uses `cgr.dev/chainguard/minio:latest` and `cgr.dev/chainguard/minio-client:latest-dev`.
- **Seam 1 (`apps/api`):** Ensure Postgres + MinIO are running up front (`docker compose up -d postgres minio minio-init` or `make up`) before running `make test-api` or single API test files. Suites run sequentially (`apps/api/dart_test.yaml`) against `POSTGRES_TEST_DB` and `MINIO_TEST_BUCKET` via `apps/api/test/helpers/api_test_harness.dart`. For subagent worktrees, use managed `Workspace: 'share'` worktrees (never external directories outside the repo); if running Seam 1 concurrently across worktrees, pre-create a dedicated Postgres DB and MinIO bucket per worktree and pass `POSTGRES_TEST_DB` and `MINIO_TEST_BUCKET` overrides (`ApiTestHarness` does not auto-create them).
- **Seam 2 (`apps/app`):** Pump the app shell via `apps/app/test/helpers/app_test_harness.dart` wired to `InMemoryKitchenHeroTransport` (split into per-domain `part` files under `apps/app/test/helpers/transport/`, run via `make test-app`). Use `tapManagerAdminTab(tester, ManagerAdminTab.<tab>)` to switch `Manager/Admin` sub-tabs so the scrollable 10-tab bar scrolls off-screen tabs into view before tapping. Filter a single Flutter test from `apps/app` (`cd apps/app && flutter test test/<file>.dart --plain-name "<substring>"`) so `material_ui` shader assets resolve cleanly. For in-memory stream fakes tested under `testWidgets` (`FakeAsync`), use `StreamController.broadcast(sync: true)` and avoid raw `await sub.cancel()` / `await controller.close()` (use `unawaited(...)` + `await tester.pump()` so microtask flushing never stalls).
- **Full verification:** Run `make check-static` for fast static checks (`format-check`, `analyze`, `test-shared`, `test-api-static`), and `make check` for full verification including `build-api`, `test-api`, and `test-app`. Also run `make build-docker-api` whenever `apps/api/pubspec.yaml`, `packages/shared/pubspec.yaml`, or `apps/api/Dockerfile` changes so the 2-package AOT Docker build stays green before CI. Run `make setup-hooks` once per clone to enable `.githooks/pre-commit`.
