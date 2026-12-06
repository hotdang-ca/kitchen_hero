# 01: Workspace, Local Stack & Health Tracer Bullet

**What to build:** A single runnable Dart workspace containing the shared contracts package, Dart Frog API service, and Flutter application, backed by a one-command container-compose stack (PostgreSQL, MinIO S3-compatible object storage with an initialized bucket, and the API). Starting the stack runs idempotent database migrations, configures the bistro's local IANA timezone while storing timestamps in UTC, exposes API liveness and readiness checks verifying live PostgreSQL and MinIO connectivity, renders a minimal Flutter shell displaying live server health, and establishes both canonical testing harnesses (Seam 1 live HTTP + PostgreSQL + MinIO integration harness with an injectable clock, and Seam 2 Flutter app-shell harness wired to an in-memory API/WebSocket transport fake).

**Blocked by:** None (can start immediately)

**Status:** ready-for-agent

- [ ] A single Dart workspace links the shared contracts package, the Dart Frog API, and the Flutter app with strict linting, formatting, and test commands passing across all three packages.
- [ ] Running one container-compose command launches PostgreSQL, MinIO (with the configured bucket automatically initialized), and the Dart Frog API cleanly.
- [ ] The PostgreSQL migration runner applies forward SQL migrations idempotently, tracks applied versions, and persists the configured bistro name and local IANA timezone.
- [ ] The API liveness endpoint reports service availability, and the readiness endpoint verifies live connectivity to both PostgreSQL and MinIO, returning a structured error envelope when either dependency is unavailable.
- [ ] The Flutter app shell connects through the shared typed API transport abstraction and displays live readiness status (healthy vs. unreachable).
- [ ] Seam 1 (backend integration harness against real migrated PostgreSQL and real MinIO with injectable clock and clean per-test state reset) and Seam 2 (Flutter widget/flow harness using an in-memory transport fake) are in place and verified green with end-to-end health tests.
- [ ] Shared contract unit tests verify JSON round-trips for health payloads and standard API error envelopes.
