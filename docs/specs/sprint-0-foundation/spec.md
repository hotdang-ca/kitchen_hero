# Sprint 0: Foundation, Workspace, Infrastructure & Auth Skeleton

**Status:** ready-for-agent

## Problem Statement

Shelly's Indigenous Bistro needs an operational platform that works reliably across Manager web browsers, shared Kitchen and Packaging counter tablets, and Driver mobile devices, while keeping every action attributable to a real **Staff Member**. Today there is no runnable codebase, no local database or media-storage environment, no shared contract layer between the Flutter client and the Dart Frog backend, and no authentication mechanism that supports both individual logins (for Managers, Admins, and Drivers) and frictionless shared-tablet PIN attribution (for busy kitchen and packaging **Stations**). Without this foundation in place, no operational module—Checklists, Packaging, or Delivery Tracking—can be built or verified end-to-end.

## Solution

Establish the complete, runnable technical and authentication skeleton for Kitchen Hero in a single Dart workspace: a containerized local development stack (PostgreSQL, S3-compatible object storage, and the Dart Frog API), automated schema migrations, self-hosted authentication and role-based access control, **Station** device pairing with fast 4-digit PIN switching, a real-time WebSocket event hub, a media upload service, and a responsive Flutter application shell (Web, Tablet, Mobile) featuring individual login, **Station** pairing, a prominent **"Acting as"** banner, and automatic idle PIN clearing. By the end of Sprint 0, an **Admin** can launch the local stack with one command, sign into Manager Web, pair a shared **Station** tablet, and watch **Staff Members** switch attribution via 4-digit PIN end-to-end across the live API and database.

## User Stories

### Workspace, Environment & Observability

1. As a developer, I want a single Dart workspace containing the shared contracts package, the Dart Frog API service, and the Flutter application, so that domain types, enums, and validation rules stay strongly typed across client and server from day one.
2. As a developer, I want strict linting, formatting, and test commands configured across all packages in the workspace, so that every change is verified consistently before committing.
3. As a developer, I want to launch PostgreSQL, S3-compatible object storage, and the API locally with a single container-compose command, so that anyone on the team can run the full stack reproducibly without manual setup.
4. As a developer, I want database schema migrations to run cleanly and idempotently against PostgreSQL, so that schema changes are versioned, repeatable, and safe across local, test, and production environments.
5. As an operator, I want liveness and readiness health endpoints on the API that verify PostgreSQL and object-storage connectivity, so that container orchestrators and developers immediately know when the service is ready to accept traffic.
6. As an **Admin**, I want the system to seed an initial **Admin** **Staff Member** and canonical **Roles** (`Admin`, `Manager`, `Cook`, `Packager`, `Driver`) on a fresh environment via environment-configured bootstrap credentials, so that I can sign in immediately after deployment without manually editing the database.
7. As an **Admin**, I want the bistro's local IANA timezone configured at the system level while storing all timestamps in UTC, so that future scheduled checklists and daily catering boards align cleanly with local business days.

### Individual Authentication & Role-Based Access Control

8. As a **Staff Member** with an individual account (such as an **Admin**, **Manager**, or **Driver**), I want to sign in with my email and password on Web or Mobile, so that I can access my role-appropriate workspace securely.
9. As a **Staff Member**, I want my password stored using strong salted hashing (Argon2id or bcrypt), so that credentials remain protected if database records are exposed.
10. As a **Staff Member**, I want short-lived access tokens paired with rotating refresh tokens stored server-side, so that my session stays seamless without relying on long-lived unrevocable tokens.
11. As a **Staff Member**, I want to sign out cleanly so that my current refresh token is revoked immediately on the server and cleared from my device.
12. As an **Admin**, I want a deactivated **Staff Member**'s active refresh tokens and PIN access to be rejected immediately, so that former staff lose access right away while preserving historical audit attribution.
13. As a **Staff Member** who holds multiple **Roles** (for example, both `Cook` and `Packager`, or `Admin` and `Manager`), I want the API and app to recognize all of my assigned **Roles**, so that I can switch seamlessly between my permitted views without needing separate accounts.
14. As an **Admin**, I want the API to reject any request made with a **Station** device token on privileged `Admin` or `Manager` endpoints, so that nobody standing at a shared kitchen tablet can modify templates, staff records, or system configuration without an individual authenticated session.
15. As a **Staff Member**, I want clear error feedback when entering invalid credentials or when my session expires, so that I know to sign in again instead of seeing silent failures.

### Station Pairing & Shared Tablet PIN Attribution

16. As an **Admin** signed into Manager Web, I want to create a named **Station** (such as *Main Kitchen* or *Packaging Station*) with a default operational view and configurable idle auto-clear duration (default 60 seconds), so that shared counter tablets map cleanly to physical work areas.
17. As an **Admin**, I want to generate a short-lived, single-use pairing code for a **Station**, so that I can bind a physical tablet to that **Station** without typing long secrets or storing personal credentials on the tablet.
18. As an **Admin**, I want to revoke a **Station**'s device token if a tablet is lost, broken, or replaced, so that the old device immediately loses API and WebSocket access.
19. As a **Staff Member** setting up a shared kitchen or packaging tablet, I want to enter a **Station** pairing code once to authenticate the tablet persistently to that **Station**, so that the tablet stays ready on the counter across shifts.
20. As a **Staff Member** at a paired **Station** tablet, I want to see active eligible **Staff Members** as large, tappable avatars on a neutral station screen, so that I can identify myself quickly even with wet or gloved hands.
21. As a **Staff Member** at a paired **Station** tablet, I want to tap my avatar and enter my 4-digit PIN to become the active acting **Staff Member**, so that every action I record is attributed to both the **Station** and me personally.
22. As a **Staff Member** at a paired **Station** tablet, I want to see a prominent **"Acting as: [Name]"** banner at the top of the screen while my PIN session is active, so that neither I nor the next person walking up can accidentally record actions under the wrong name.
23. As a **Staff Member** at a paired **Station** tablet, I want a one-tap **"Done / Switch"** button on the banner, so that I can immediately clear my attribution or hand off the tablet to a teammate.
24. As a **Staff Member** at a paired **Station** tablet, I want my acting attribution to auto-clear back to the neutral station screen after the **Station**'s configured idle timeout (default 60 seconds of inactivity), so that walking away mid-shift never causes someone else's work to be misattributed to me.
25. As a **Staff Member** at a paired **Station** tablet, I want invalid 4-digit PIN attempts to show immediate clear feedback and enforce basic rate limiting, so that accidental mistypes are easy to retry while brute-forcing a colleague's PIN is blocked.
26. As an **Admin**, I want every authenticated mutation performed from a **Station** to carry and validate both the `stationId` and the PIN-verified acting `staffMemberId`, so that downstream operational audit trails are trustworthy.

### Real-Time WebSocket Hub & Media Storage

27. As a connected client (Web, Tablet, or Mobile), I want to open an authenticated WebSocket connection using either an individual access token or a **Station** device token, so that real-time updates flow only to authorized devices.
28. As a connected client, I want to subscribe to named domain event topics (such as `checklists`, `orders`, `packaging`, `trips`, and `alerts`) and receive live JSON event envelopes broadcast by the server, so that upcoming Sprint 1–4 modules can push real-time changes without building custom socket plumbing.
29. As a connected client, I want heartbeat ping/pong and automatic reconnection with backoff on the WebSocket transport, so that brief kitchen Wi-Fi blips recover automatically without restarting the app.
30. As an authenticated **Staff Member** (via individual login or **Station** + acting PIN), I want to upload an image/file through the API's object-storage workflow (enforcing allowed MIME types and size limits) and retrieve it via an authorized download URL, so that Sprint 1–4 features (checklist photos, **Condition Report** photos, invoice PDFs) share one secure media pipeline.

### Responsive Flutter Application Shell

31. As a **Staff Member**, I want the Flutter app to adapt cleanly to Web desktop, Tablet landscape/portrait, and Mobile phone layouts, so that Managers, Kitchen/Packaging **Stations**, and Drivers each get an ergonomic shell suited to their device.
32. As a **Staff Member** with an individual login, I want the app to route me to a role-tailored navigation shell reflecting my assigned **Roles** (`Kitchen`, `Packaging`, `Driver`, `Manager/Admin`) with placeholder module views ready for Sprints 1–4, so that navigation and role switching work end-to-end before feature modules arrive.
33. As a **Staff Member** on a paired **Station** tablet, I want the app to open directly into the **Station** shell (showing the neutral PIN-selection state and the **Station**'s configured view) and survive app reloads without re-pairing, so that counter tablets behave like dedicated kitchen appliances.
34. As a **Staff Member**, I want a clear connection-status indicator in the app shell reflecting live WebSocket connectivity, so that I can tell at a glance whether the device is connected to the bistro server.

## Implementation Decisions

- **Single Dart workspace (per ADR-0003):** Structure the repository as a single Dart workspace containing three top-level units: a pure-Dart shared contracts package (DTOs, enums, error envelopes, validation helpers, WebSocket event envelopes, and typed client interfaces), the Dart Frog backend service, and the Flutter multi-platform application (Web, iOS, Android, Tablet).
- **Containerized local infrastructure (per ADR-0003):** Provide a local container-compose stack running PostgreSQL, MinIO (S3-compatible object storage with automatic bucket initialization), and the Dart Frog API, configured via environment variables so production remains cloud-agnostic (Cloud Run, Fly.io, Railway, or VPS).
- **Database & migration design:** Use PostgreSQL with explicit forward SQL migrations tracked in a schema-migrations table and executed by a deterministic migration runner usable both at API startup/CLI and in automated integration test setup. Core Sprint 0 tables:
  - `staff_members`: UUID primary key, display name, email (unique, nullable for station-only staff), password hash (nullable for station-only staff), PIN hash (nullable until assigned), active flag, timestamps.
  - `roles` & `staff_member_roles`: canonical roles (`admin`, `manager`, `cook`, `packager`, `driver`) with many-to-many assignment to **Staff Members**.
  - `refresh_tokens`: hashed token value, `staff_member_id`, device label, expires_at, revoked_at, replaced_by_token_id (enabling rotation and reuse detection).
  - `stations`: UUID primary key, name, default view (`kitchen` | `packaging`), idle timeout seconds (default 60), device token hash, pairing code hash + pairing code expiry, active/revoked timestamps.
  - `media_objects`: UUID primary key, storage key, content type, byte size, uploaded_by_staff_id, station_id (nullable), created_at.
  - `bistro_settings`: single-row configuration table storing the bistro name and IANA timezone (defaulting via environment variable).
- **Self-hosted authentication & RBAC (per ADR-0002):**
  - Individual login issues a short-lived signed JWT access token (carrying `staffMemberId` and `roles[]`) and an opaque rotating refresh token stored hashed in PostgreSQL. Presenting an already-rotated refresh token revokes the token family.
  - **Station** pairing consumes a single-use, time-bounded pairing code (default 15-minute expiry), generates a revocable **Station** device token (stored hashed), and returns it once to the tablet.
  - **Station** PIN verification accepts a `station` device token + `staffMemberId` + 4-digit PIN, verifies the hashed PIN against active eligible **Staff Members** (with per-station rate limiting on failed attempts), and returns a short-lived acting-staff attribution token bound to both `stationId` and `staffMemberId`.
  - Middleware attaches a unified principal (`IndividualPrincipal` or `StationPrincipal` with optional verified `actingStaffMember`) to request context. Route guards enforce three tiers: `requireAuthenticated` (either), `requireActingStaff` (individual OR station + verified acting PIN), and `requireIndividualRole(Admin | Manager)` (strictly rejects **Station** tokens).
- **API contract conventions:** Versioned REST endpoints under `/api/v1/` using consistent JSON error envelopes (`code`, `message`, `details?`). Key Sprint 0 endpoints:
  - Health: liveness and readiness (verifying Postgres + S3 connectivity).
  - Individual Auth: login, refresh, logout, current-session identity (`me`).
  - Station Admin (individual `Admin` only): create/list/revoke **Stations**, generate pairing code, list/bootstrap seed check.
  - Station Runtime (`Station` token): pair device (public with one-time code), list eligible **Station** staff avatars (name, id, roles — never exposing PINs or emails), verify PIN to obtain acting attribution token.
  - Media (`requireActingStaff`): upload image/PDF with MIME & size validation, fetch authorized media download/stream URL.
- **WebSocket hub design:** Single authenticated endpoint (`/ws/v1/events`) accepting an individual access token or **Station** device token during handshake. Maintains in-memory topic subscriptions (`checklists`, `orders`, `packaging`, `trips`, `alerts`), responds to client heartbeats, and exposes a clean internal `EventBroadcaster` interface so Sprint 1–4 domain services publish typed event envelopes without coupling to socket mechanics.
- **Flutter client architecture:**
  - Single typed API & WebSocket transport abstraction backed by the shared contracts package, injected at the app root so all feature flows can run against either the live HTTP/WS server or an in-memory test transport.
  - Secure local token storage for individual sessions and persistent **Station** device tokens (surviving reloads/restarts).
  - Global **Station** acting-session manager driving the prominent **"Acting as: [Name]"** banner, one-tap **"Done / Switch"** action, and configurable idle auto-clear timer reset by user pointer/keyboard activity.
  - Responsive adaptive shell supporting Web (sidebar navigation), Tablet (rail/top bar + large touch targets for kitchen/packaging gloves), and Mobile (bottom navigation for drivers), displaying role-gated placeholder tabs for `Kitchen`, `Packaging`, `Driver`, and `Manager/Admin`.
- **External invoicing boundary respected (per ADR-0001):** No billing, pricing, POS, or multi-tenant tables or abstractions are introduced.

## Testing Decisions

- **What makes a good test:** Tests assert **external, user- or caller-visible behavior** (HTTP status codes, response payloads, token rotation/revocation semantics, RBAC enforcement, WebSocket event delivery, media round-trips, and rendered Flutter user journeys) rather than internal helper calls, private widget structure, or database query shapes.
- **Prior art:** This is a greenfield repository; Sprint 0 intentionally establishes the two canonical testing harnesses that Sprints 1–4 will reuse without reinventing mocks.
- **Seam 1 — Backend HTTP & WebSocket API Boundary (real PostgreSQL + real MinIO):**
  - Integration tests boot the real Dart Frog route handlers wired to a real migrated PostgreSQL test database and real MinIO test bucket (spun up via Docker Compose), truncating/resetting state cleanly between tests.
  - Only **clock/time** is injectable beneath this seam (to test JWT expiry, refresh token expiry, pairing code expiry, and rate-limit windows deterministically without sleeping).
  - Covers: health/readiness, idempotent migrations + Admin seed, individual login/refresh/rotation/reuse-revocation/logout, deactivated staff rejection, Station creation/pairing/revocation, PIN verification + rate limiting + acting-staff validation, strict rejection of Station tokens on Admin/Manager routes, WebSocket auth/subscribe/broadcast/disconnect, and media upload/download validation (type & size limits).
- **Seam 2 — Flutter App Shell at the API / WebSocket Transport Boundary:**
  - Widget/flow tests pump the real Flutter app shell wired to a single in-memory API & WebSocket transport fake plus Flutter's fake async clock.
  - Covers: individual Admin/Manager/Driver login and role-filtered responsive navigation across Web/Tablet/Mobile viewports, multi-role view switching, Station pairing flow and persistence across app rebuilds, tap-avatar + 4-digit PIN attribution, prominent **"Acting as: [Name]"** banner, one-tap **"Done / Switch"**, automatic idle clear after the configured 60-second timeout, invalid PIN error handling, and WebSocket connection-status indicator.
- **Shared contracts package:**
  - Lightweight pure Dart unit tests covering DTO JSON round-trips, PIN format validation, role permission helpers, and WebSocket envelope serialization.

## Out of Scope

- **Operational modules (Sprints 1–4):** `Checklist Templates` / `Checklist Runs`, `Menu Items` / `Pack Rules` / `Catering Orders` / `Pack Lists` / `Variances` / `Handoff`, `Vehicles` / `Trips` / `Trip Stops` / `Condition Reports`, Manager Live Operations Dashboard, and CSV exports.
- **Full Staff CRUD UI:** Sprint 1 delivers the full Manager/Admin Staff & Station management UI; Sprint 0 includes only the Admin seed/bootstrap and the minimal Station creation + pairing-code endpoint/screen needed to demonstrate end-to-end Station pairing and PIN switching.
- **Offline persistent write-queue:** Hardened local write-queue and reconnect replay live in Sprint 4 (Sprint 0 focuses on clean transport abstractions and WebSocket reconnection).
- **Phase 2 modules:** `Equipment` & guided self-training, `Shift Schedule`, `Corrective Action`, Cook Recipes, native OS push notifications (FCM/APNs), automated invoice PDF/CSV parsing, and physical thermal label printers.
- **Multi-tenant SaaS & external auth providers:** Single-tenant for Shelly's Indigenous Bistro only; self-hosted Dart Frog auth only.

## Further Notes

- **Canonical terminology:** All code identifiers, API payloads, UI labels, and tickets must follow `GLOSSARY` strictly (`Staff Member`, `Role`, `Station` — never *worker*, *employee*, or *user*).
- **Sprint 0 Demo / Exit Criteria:** A developer starts the local container stack with one command, logs into Manager Web as the seeded **Admin**, creates a **Station** and generates a pairing code, pairs a Tablet client to that **Station**, switches the acting **Staff Member** via 4-digit PIN (observing the **"Acting as"** banner, one-tap switch, and 60-second idle auto-clear), uploads and retrieves a sample photo, and sees live WebSocket connectivity verified by passing automated test suites across all three workspace packages.
- **Program context:** Sprint 0 is the first milestone in the 5-sprint Phase 1 roadmap recorded in the program-level Kitchen Hero spec. Once Sprint 0 tickets are generated via `/to-tickets`, subsequent sprints (Sprints 1–4) will run `/to-spec` just-in-time against the live codebase.
