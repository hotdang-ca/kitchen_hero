# Lightweight Offline Write-Queue and Server-Side Idempotency Keys

Kitchen Hero stays online-first while tolerating brief kitchen walk-in cooler Wi-Fi drops and delivery dead zones by persisting a lightweight cross-platform JSON mutation queue on the client (`shared_preferences` behind a testable store interface) paired with client-generated UUID `Idempotency-Key` headers enforced by a server-side PostgreSQL `idempotency_keys` table (24-hour retention).

## Considered Options

- **Full local Drift/SQLite (+ IndexedDB/WASM) offline-first replica**: Supports offline read caching and arbitrary local queries, but introduces significant cross-platform build complexity (SQLite FFI on mobile/desktop + WASM/IndexedDB on Web), schema-migration duplication between client and server, and multi-user merge ambiguity on shared `Station` tablets.
- **Lightweight JSON write-queue + server-side idempotency keys (chosen)**: Scopes offline resilience specifically to high-frequency operational mutations (`Checklist Run` item updates, `Pack Item` completions and `Variances`, Kitchen readiness/delay signals, and `Trip`/`Trip Stop` stage and odometer submissions), avoids native/WASM database build fragility across Web, iOS, Android, and CI, and guarantees strictly at-most-once server replay while keeping PostgreSQL as the single source of truth.

## Consequences

- Binary media uploads and low-frequency `Admin`/`Manager` CRUD operations require an active network connection and are not queued offline.
- Replayed mutations that fail with permanent `4xx` conflicts (`409 Conflict`, `422 Unprocessable Entity`, etc.) are quarantined individually in a visible Sync Conflicts drawer rather than head-of-line blocking unrelated queued mutations.
- Queued `Station` mutations whose short-lived acting PIN token expires before reconnect pause with a "Needs PIN re-verification" prompt for the original `Staff Member` so audit attribution is never silently lost or reassigned.
