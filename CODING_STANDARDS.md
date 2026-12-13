# Coding Standards

Judgement-call standards for `/code-review`. Mechanical formatting, strict typing, and lint rules are enforced deterministically by `analysis_options.yaml` and `make check`.

## Domain Language

- Use `GLOSSARY.md` canonical terms across identifiers, API payloads, comments, UI copy, and tests (`Staff Member`, `Role`, `Station`, `Checklist Run`, `Catering Order`, `Pack List`, `Vehicle`, `Trip`). Avoid listed synonyms (`user`, `worker`, `employee`, `van`, `ticket`, `dish`).

## Dart Frog API (`apps/api`)

- **Single routing tree:** Define every HTTP and WebSocket endpoint under `apps/api/routes/` with `apps/api/main.dart` as the sole server entrypoint. Keep `ApiTestHarness` mounted against those exact route files rather than maintaining a parallel router.
- **Typed exceptions across boundaries:** Implement `ApiHttpException` for expected domain or infrastructure runtime failures (never `StateError` or `Error`), and rely on `apiMiddleware` to map them centrally to structured `ApiErrorEnvelope` JSON responses rather than repeating `try/catch` blocks in individual route handlers.
- **Create/update invariant parity:** Enforce domain invariants (such as credential, role, schedule, or measurement-bound requirements) on both create and update mutations, not just create.
- **Grouped configuration:** Group per-dependency settings into value objects (`PostgresConfig`, `ObjectStorageConfig`) inside `ApiConfig`. Test code reads `POSTGRES_TEST_DB` and `MINIO_TEST_BUCKET` via `ApiConfig.forTests`.
- **UTC storage:** Persist and serialize all timestamps in UTC (`TIMESTAMPTZ` / `.toUtc()`). Evaluate local business-day logic against the configured IANA timezone in `bistro_settings`.
- **Shared-device auth & rate-limit scoping:** Scope rate-limit or lockout resets on shared **Stations** to the verified `(stationId, staffMemberId)` pair rather than clearing shared device counters, and pair auth or middleware changes with negative Seam 1 tests for cross-**Station** and cross-principal token misuse.
- **Binary uploads & downloads:** Validate untrusted uploads by content (magic bytes/signature) as well as `Content-Type`, enforce bounded stream reads before writing to object storage, and stream binary downloads (`Response.stream`) instead of buffering full payloads in memory.

## Flutter App (`apps/app`)

- **Session & device token resilience:** Clear persisted local auth or Station storage only on terminal auth rejections (`token_expired`, `token_revoked`, `token_reuse_detected`, `staff_deactivated`, `unauthenticated`). Preserve stored credentials across transient network or 5xx outages and surface an explicit Retry action so the **Staff Member** can recover without restarting the app.
- **Adaptive Material 3 & glove ergonomics:** Prefer standard Material 3 navigation widgets (`NavigationDrawer`, `NavigationRail`, `NavigationBar`) so Seam 2 tests assert real widgets instead of test-only layout keys. Size every interactive control on shared counter tablets (including secondary icon buttons such as remove or clear) for wet or gloved hands (`>= 56px` touch targets).
- **Shell-level state exposure:** Expose shell-wide controllers consumed by descendant feature views (such as `StationActingScope` or WebSocket connection state) via `InheritedNotifier` scopes rather than keeping them private inside shell widget state.
- **Async & real-time state ordering:** Arm timeout timers before dispatching the triggering send (so synchronous test fakes or immediate replies cancel the timer cleanly), and transition disconnecting or terminal UI state before awaiting teardown I/O.

## Shared Contracts (`packages/shared`)

- Keep DTOs, enums, wire error codes (`ApiErrorCodes`), status constants (`HealthStatuses`), and the typed `KitchenHeroTransport` interface in `packages/shared` as the single source of truth shared by `apps/api` and `apps/app`.
- Avoid duplicating wire string literals across packages when a shared constant or enum belongs in `packages/shared`.

## Testing Seams

- **Seam 1 (`apps/api`):** Test HTTP/WebSocket behavior through `ApiTestHarness` against real migrated PostgreSQL and real MinIO with injectable `MutableClock` and per-test `resetState()`. Avoid mocking internal repositories or services.
- **Seam 2 (`apps/app`):** Test Flutter flows through `AppTestHarness` wired to `InMemoryKitchenHeroTransport` (system-boundary fake). Assert user-visible state and interactions rather than internal widget structure.
