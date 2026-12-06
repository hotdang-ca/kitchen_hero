# Kitchen Hero — Design Decisions Log

_Captured during `/grill-with-docs` sessions._

## Round 1 — Scope, External Boundaries, Core Tech & Actors (Settled)

1. **Single-tenant first**: Build single-tenant for Shelly's Indigenous Bistro first; keep domain concepts clean and generic enough to generalize later without paying multi-tenant SaaS overhead upfront.
2. **Phase 1 module scope**: Prioritize **Core (Staff/Roles/Stations) + Checklists + Packaging + Delivery Tracking** for Phase 1 sprints. Keep **Equipment/Training**, **Manager Scheduling & Corrective Actions**, and **Cook Recipes** (pending cook interviews) scoped at clean domain boundaries for Phase 2.
3. **Catering-only for Packaging & Delivery**: Scope Order/Packaging/Delivery to Catering orders first (client pick-up and van delivery), leaving walk-in and SkipTheDishes (20%) on existing POS/Skip tablets. Checklists, Equipment, and Scheduling span the whole bistro.
4. **External invoicing remains source of truth**: Kitchen Hero does not replace Shelly's existing invoicing/POS system. It ingests Catering Orders (manual entry or PDF/CSV import initially; API integration later if supported) and owns operational pack-list expansion.
5. **Station-bound shared tablets + PIN switching**: Kitchen and packaging tablets stay signed into a **Station** with fast tap-avatar + 4-digit PIN switching for per-person attribution. Manager web and driver mobile devices use individual logins.
6. **Online-first with local write-queue**: Brief Wi-Fi or cellular dead zones queue actions locally and sync on reconnect; no full offline-first multi-editor CRDT resolution in v1.
7. **Stage-based driver tracking**: Track drivers via explicit stage transitions (`en route`, `second stop`, `returning`, `authorized non-delivery`, `parked`) with optional one-shot GPS coordinates captured at each transition — no continuous background GPS streaming in v1.
8. **Backend stack**: Dart Frog + PostgreSQL + WebSockets (real-time multi-person checklist & dispatch updates) + object storage (S3/GCS) for photos, containerized for flexible hosting.
9. **Core actors & roles**: Standardize on `Staff Member` (holding one or more `Roles`), keeping `Admin` (configures templates, pack rules, system) distinct from `Manager` (runs shifts, schedules, corrective actions).

## Round 2 — Phase 1 Modules, Seams & Repo Structure (Settled)

1. **Checklist Template vs. Run**: Separate reusable `Checklist Template` (edits affect future runs only; snapshot on creation) from `Checklist Run` (scheduled daily/weekly/weekday or ad-hoc with due window). Unfinished runs flip to Overdue/Incomplete after due time rather than disappearing or rolling over.
2. **Multi-person checklist collaboration**: Item-level attribution and full audit trail (who checked/unchecked/flagged and when), no whole-checklist locking, live concurrent updates via WebSockets. Item types include checkbox, numeric/temperature measurement, N/A with reason, and optional note/photo.
3. **Packaging expansion model**: `Menu Item` → configurable `Pack Rules` (fixed, per-unit, ratio 1-per-N, weight-per-unit) tagged by zone (`Dry`, `Cold`, `Hot`) and prep horizon (`Advance` vs. `Day-of`) → auto-generated `Pack List` of `Pack Items` per `Catering Order`, plus ad-hoc additions.
4. **Packaging timing & labeling**: Compute expected Cold/Hot ready times from order Handoff Time via configurable lead-time offsets, augmented by simple Cook "Ready for Packing" / "Delayed ETA" signals. Display structured on-screen label instructions in v1 (defer physical thermal label printer hardware integration).
5. **Two-sided Handoff**: Packager marks `Packed` with total container count; Driver confirms `Loaded` against that container count for deliveries. Client pick-ups record a single `Picked Up` confirmation (with optional recipient name).
6. **Delivery `Trip` & multi-stop model**: Model `Trip` with required `Trip Purpose`, ordered 1..N `Trip Stops` (optionally linked to `Catering Orders`), mandatory monotonic odometer readings (`>=` previous) at start, each stop, and park, plus start/end Vehicle Condition Checks (pass or flag with note/photo).
7. **`Vehicle` vs. `Equipment` seam**: Keep `Vehicle` distinct in Phase 1 (odometers, trips, dispatch status), connected to Phase 2's `Equipment` module via a shared `Condition Report` model.
8. **Single Dart workspace**: Structure the repo as a single Dart workspace (`packages/shared`, `apps/api`, `apps/app`) for shared typed contracts, DTOs, enums, and validation across Flutter and Dart Frog.
9. **Phase 2 Management boundary**: Keep `Shift Schedule` (forward staffing 2+ weeks out) distinct from `Corrective Action` (incident/safety/coaching records with photos, owner, due date, linkable back to Phase 1 records).

## Round 3 — Edge Cases, Cross-Role UX, Security, Infra & Sprint Handoff (Settled)

1. **Order ingestion & mid-flight edits**: Start with fast structured manual `Catering Order` entry (with invoice reference # and optional PDF attachment; defer automated invoice parsing until sample invoices are reviewed). Mid-flight edits diff the active `Pack List`: unchanged `Pack Items` remain checked, affected items reopen with a visible delta badge, and a live Packaging alert fires.
2. **Dietary / Allergen flags & Special Instructions**: First-class Dietary/Allergen tags and free-text Special Instructions at both order and line-item levels, rendered prominently on `Pack Lists`, on-screen Label Instructions, and `Handoff` summaries.
3. **Variance tracking (`Shorted` / `Substituted` / `Waived`)**: `Pack Items` and `Handoff` support explicit `Shorted`, `Substituted`, and `Waived` states with a required reason, generating automatic Manager `Variance` alerts so staff never fake green checkmarks.
4. **Four role-tailored Phase 1 views**: Organize Flutter UX around `Kitchen` (Tablet), `Packaging` (Tablet), `Driver` (Mobile / Van Tablet), and `Manager / Admin` (Web + Tablet), with seamless view switching for multi-role `Staff Members`.
5. **Driver trip rules**: Support both Manager-assigned and Driver self-started `Trips`; log authorized non-delivery trips via `Trip Purpose` + reason/approver note without a blocking pre-approval gate (immediate Manager visibility); allow Managers to force-close/reconcile an unparked `Trip` with an audit note.
6. **Station PIN safety & privileged boundaries**: Show a prominent "Acting as: [Name]" banner, one-tap "Done / Switch", and configurable short idle auto-clear (default 60s) on `Station` tablets. Require individual authenticated sessions for Admin/Manager configuration and sensitive actions.
7. **Phase 1 history & CSV export**: Provide filterable read-only history tables and CSV exports in Manager Web for Checklist completion/overdue history, Vehicle Trip & mileage logs, and Catering Order fulfillment & Variance logs.
8. **Self-hosted auth & local dev stack**: Implement self-hosted auth in Dart Frog (Argon2/bcrypt passwords, short-lived JWTs, rotating refresh tokens, Station device tokens, hashed 4-digit PINs) and a Docker Compose local dev stack (PostgreSQL + MinIO S3-compatible storage + API).
9. **Phase 1 notifications**: Use live in-app WebSocket banners + optional audible tablet chimes in Phase 1; defer native mobile OS push notifications (FCM/APNs) to Phase 2.
10. **Next deliverable**: Write `.scratch/kitchen-hero/spec.md` (Master Spec + 5-sprint Phase 1 Roadmap: Sprint 0 workspace/infra/auth → Sprint 1 Staff/Stations/Checklists → Sprint 2 Menu/Pack Rules/Orders/Packaging → Sprint 3 Handoff/Vehicles/Delivery Trips → Sprint 4 Manager Dashboard, Alerts & CSV Exports), ready to slice into per-sprint issues.
