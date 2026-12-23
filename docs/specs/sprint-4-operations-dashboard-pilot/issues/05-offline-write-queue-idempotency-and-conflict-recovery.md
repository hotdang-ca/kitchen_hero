# 05: Offline Local Write-Queue, Server-Side Idempotency Keys & Conflict/PIN Recovery

**What to build:** Make high-frequency kitchen, packaging, and delivery actions resilient to brief Wi-Fi and cellular drops per [ADR-0004](../../../adr/0004-lightweight-offline-write-queue-and-idempotency.md) by persisting queued operational mutations locally, replaying them automatically on reconnect with server-enforced `Idempotency-Key` protection, quarantining permanent `4xx` conflicts individually, and prompting for **Station** PIN re-verification when an acting token expires offline.

**Blocked by:** 01: Prefactor Manager/Admin 10-Tab Shell (Dashboard & History Slots) and Sprint 4 Transport/Device Seams

**Status:** ready-for-agent

- [ ] Add a forward SQL migration creating the `idempotency_keys` table (scoped by `key`, `principal_scope`, `method`, `path`, storing `request_hash`, `status_code`, `response_body`, `created_at`, and `expires_at` with 24-hour TTL and expiry index).
- [ ] Enforce optional `Idempotency-Key` header handling on all queueable high-frequency operational mutation routes (**Checklist Run** item updates, **Pack Item** completions & **Variances**, Kitchen readiness/delay signals, and **Trip**/**Trip Stop** stage & odometer submissions):
  - Replay stored `2xx` responses for matching unexpired keys and `request_hash` without re-applying mutations.
  - Reject mismatched payloads for the same key with `409 Conflict`.
  - Do not cache transient `5xx` or permanent `4xx` failures, and allow fresh execution after the 24-hour TTL expires.
- [ ] Implement the Flutter `OfflineWriteQueueController` backed by a `shared_preferences` JSON `OfflineQueueStore` (and injectable in-memory fake for tests):
  - Scope queuing to the high-frequency operational mutations above (leaving binary media uploads and low-frequency Admin/Manager CRUD online-only with clear offline feedback).
  - Generate a UUID `Idempotency-Key` per mutation, apply optimistic UI feedback, persist across app restarts, and drain in FIFO order automatically on WebSocket reconnect or manual retry.
  - Surface a tappable **"Queued (N pending sync)"** / **"Sync Conflicts (N)"** indicator in the app shell opening a Sync Queue & Conflicts drawer.
  - Quarantine permanent `4xx` rejections (`400`, `403`, `404`, `409`, `422`) individually with server error details and **Retry** / **Discard** actions so unrelated queued mutations continue syncing.
  - On `401 Unauthorized` for a queued **Station** mutation whose acting PIN token expired offline, pause those items under **"Needs PIN re-verification"** and prompt the original **Staff Member** to re-enter their 4-digit PIN to mint a fresh acting token and resume replay (or discard).
- [ ] Add shared unit tests for queue envelope serialization, Seam 1 API tests for `Idempotency-Key` replay, payload-mismatch `409`, `4xx` non-caching, and 24-hour expiration (via `MutableClock`), and Seam 2 Flutter app shell tests simulating offline drops, persistence across restarts, reconnect replay, conflict quarantine, and expired-PIN re-verification.
