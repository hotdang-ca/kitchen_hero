# Kitchen Hero — Master Specification & Phase 1 Sprint Roadmap

> **Status:** Drafted from `/grill-with-docs` session (2026-12-05)
> **Domain Vocabulary:** See [GLOSSARY.md](../../GLOSSARY.md)
> **Architectural Decisions:** See [ADR-0001](../../docs/adr/0001-external-invoicing-boundary.md), [ADR-0002](../../docs/adr/0002-station-pin-shared-devices.md), [ADR-0003](../../docs/adr/0003-dart-frog-postgresql-workspace.md)
> **Supporting Records:** [pitch.md](./pitch.md), [decisions.md](./decisions.md), [grill-session-qa.md](./grill-session-qa.md)

---

## 1. Overview & Goals

Kitchen Hero is a cross-platform operational platform (Flutter for Web, Tablet, and iOS/Android + Dart Frog API) designed to improve **accuracy, accountability, cross-role visibility, and profitability** in a restaurant and catering operation. It is built first as a **single-tenant** deployment for **The Restaurant** (~80% catering, ~20% walk-in and SkipTheDishes), while keeping domain concepts generic enough to expand later without paying multi-tenant SaaS overhead upfront.

### Primary Objectives (Phase 1)

1. **Shift accountability:** Replace unused paper checklists with fast, collaborative digital `Checklist Runs` that record item-level attribution and surface overdue/incomplete work.
2. **Eliminate missed catering items & refunds:** Expand catering invoice `Menu Items` into complete `Pack Lists` (including sides, utensils, and weight-measured cutlery sets), surface dietary/allergen flags prominently, handle mid-flight order changes cleanly, and enforce two-sided Packaging → Driver `Handoff`.
3. **Complete delivery visibility & fleet logging:** Track `Vehicle` `Trips` across 1..N `Trip Stops` and authorized non-delivery outings with monotonic odometer logs, stage check-ins, and start/end `Condition Reports`.
4. **Cross-role operational visibility:** Give Kitchen, Packaging, Drivers, and Managers a live shared picture of today's operations plus auditable history and CSV exports.

### Explicit Non-Goals (Phase 1)

- **Not a POS or invoicing system:** External invoicing, POS, and SkipTheDishes remain the financial source of truth ([ADR-0001](../../docs/adr/0001-external-invoicing-boundary.md)). Walk-in and SkipTheDishes tickets remain on existing POS/Skip tablets.
- **No multi-tenant SaaS scaffolding:** Single business/location deployment first.
- **No continuous background GPS tracking:** Stage transitions + optional one-shot GPS coordinates only.
- **No physical thermal label printer integration:** Structured on-screen label instructions first.
- **No native OS push notifications (FCM/APNs):** Live in-app WebSocket banners + optional tablet chime in Phase 1.
- **Deferred to Phase 2:** `Equipment` & guided self-training, `Shift Schedule`, `Corrective Action`, Cook Recipes (pending cook interviews), and automated invoice PDF/CSV parsing (pending sample invoices).

---

## 2. Domain Model Overview

All terminology follows [GLOSSARY.md](../../GLOSSARY.md). Core Phase 1 aggregates and relationships:

```text
Staff Member ──< StaffRole >── Role (Admin, Manager, Cook, Packager, Driver)
Station ──(bound tablet session; acting Staff Member verified via 4-digit PIN)

Checklist Template ──< Checklist Template Item
        │
        ▼ (snapshot on creation: scheduled or ad-hoc)
Checklist Run ──< Checklist Run Item ──< Audit Events (checked / unchecked / measured / N/A / photo)

Menu Item ──< Pack Rule (fixed | per_unit | ratio | weight_per_unit; Dry | Cold | Hot; Advance | Day-of)
Catering Order ──< Catering Order Line ──> Menu Item
        │
        ├──> Pack List ──< Pack Item ──< Variance (Shorted | Substituted | Waived)
        └──> Handoff (Packed [container count] ──> Loaded [Driver] | Picked Up [Client])

Vehicle ──< Trip (Trip Purpose, start/end odometer, stage, driver)
        │        └──< Trip Stop (1..N ordered stops, optional Catering Order links, arrival odometer)
        └──< Condition Report (shared seam for Phase 2 Equipment)
```

---

## 3. System Architecture & Technical Foundation

### 3.1 Single Dart Workspace ([ADR-0003](../../docs/adr/0003-dart-frog-postgresql-workspace.md))

```text
/
├── packages/
│   └── shared/          # Pure Dart: DTOs, enums, Pack Rule calculator, Pack List differ, validation
├── apps/
│   ├── api/             # Dart Frog HTTP + WebSocket backend, Postgres repository & migrations
│   └── app/             # Flutter client (Web, Tablet, iOS/Android)
├── docker-compose.yml   # Local dev: PostgreSQL + MinIO (S3-compatible) + API
└── docs/adr/            # Architectural Decision Records
```

### 3.2 Backend, Persistence & Local Dev

- **API:** Dart Frog exposing versioned REST endpoints (`/api/v1/...`) and an authenticated WebSocket hub (`/ws/v1/events`) for live multi-user updates.
- **Database:** PostgreSQL with SQL migrations, transactional writes, and append-only audit tables for accountability.
- **Object Storage:** S3-compatible storage (MinIO in Docker Compose locally; S3 or GCS in production) for checklist photos, `Condition Report` photos, and optional attached invoice PDFs. Clients compress photos before upload; API issues scoped upload/download URLs (or proxies authenticated uploads).
- **Timezone Handling:** All timestamps stored as UTC (`timestamptz`) in PostgreSQL. Daily schedules, due windows, and "Today / Tomorrow" operational views evaluate against a single configured bistro IANA timezone (e.g., `America/Winnipeg`).

### 3.3 Authentication, Authorization & Station PINs ([ADR-0002](../../docs/adr/0002-station-pin-shared-devices.md))

Self-hosted inside Dart Frog (zero external IdP lock-in):

- **Individual sessions** (Manager Web, Driver Mobile, and any privileged action):
  - Email/username + password hashed with Argon2id (or bcrypt).
  - Short-lived JWT access tokens + rotating refresh tokens persisted in PostgreSQL (revocable on deactivation/logout).
- **Station sessions** (shared Kitchen & Packaging tablets):
  - An `Admin` provisions a `Station` device via one-time pairing code, issuing a revocable `Station` device token.
  - Each `Staff Member` has a unique, hashed 4-digit PIN (scoped to active staff).
  - To act on a `Station`, a `Staff Member` taps their avatar and enters their 4-digit PIN. The API verifies the PIN and issues a short-lived acting attribution token (or validates PIN on switch), recording both `station_id` and `acting_staff_member_id` on every write.
  - **UI Safety Guard:** `Station` screens show a prominent **"Acting as: [Name]"** banner, a one-tap **"Done / Switch"** button, and a configurable **idle auto-clear timer (default 60 seconds)** that clears the active `Staff Member` back to the neutral station board.
- **Role-Based Access Control (RBAC):**
  - Every `Staff Member` holds one or more `Roles` (`Admin`, `Manager`, `Cook`, `Packager`, `Driver`).
  - `Admin` manages system settings, `Stations`, `Staff Members`, `Roles`, `Checklist Templates`, `Menu Items`, `Pack Rules`, and `Vehicles`.
  - `Manager` manages daily operations, `Catering Orders`, `Trip` assignment/reconciliation, `Variances`, `Condition Reports`, and history/CSV exports.
  - Privileged `Admin`/`Manager` routes **reject `Station` tokens** and require an individual authenticated session.

### 3.4 Online-First & Local Write-Queue

- Flutter client maintains a local persistent write-queue (e.g., Drift/SQLite on mobile/tablet; IndexedDB on web) for high-frequency operational mutations (checklist item updates, `Pack Item` completions, `Trip` stage/odometer submissions).
- Each queued mutation carries a client-generated idempotency key and client timestamp.
- When connectivity drops (walk-in cooler Wi-Fi blip, delivery dead zone), UI shows a subtle **"Queued (N pending sync)"** indicator and replays mutations in order upon reconnect.
- Server validates invariants (e.g., monotonic odometer, non-closed run) and surfaces any rejected conflict clearly to the user.

### 3.5 Real-Time Updates & In-App Alerts

- WebSocket channels broadcast domain events by topic (`checklists`, `orders`, `packaging`, `trips`, `alerts`).
- Active tablets and Manager Web display live in-app banners (with an optional toggleable audible chime on Kitchen/Packaging tablets) for high-priority events:
  - Hot/Cold food marked **Ready for Packaging** or **Delayed ETA**
  - Mid-flight `Catering Order` edit affecting an active `Pack List`
  - New `Variance` (`Shorted`/`Substituted`/`Waived`) or `Condition Report` flagged
  - `Checklist Run` crossing into **Overdue**

---

## 4. Phase 1 Detailed Module Specifications

### 4.1 Core: Staff, Roles & Stations

- **Staff management (`Admin`):** Create, edit, deactivate `Staff Members`; assign one or more `Roles`; set/reset 4-digit PIN; reset password. Deactivating a `Staff Member` immediately revokes active tokens and hides them from `Station` avatars while preserving historical audit attribution.
- **Station management (`Admin`):** Create named `Stations` (e.g., *Main Kitchen*, *Packaging Station*), configure default view and idle auto-clear timeout (default 60s), generate one-time pairing codes, and revoke lost/replaced devices.

### 4.2 Checklists

#### `Checklist Template`
- Fields: `id`, `title`, `description`, `assigned_roles[]`, `default_station_id?`, `schedule_type` (`ad_hoc` | `daily` | `weekly` | `weekdays`), `schedule_days[]`, `open_time`, `due_time`, `is_active`, `version`.
- Ordered `Checklist Template Items`: `id`, `position`, `label`, `instructions?`, `item_type` (`checkbox` | `measurement`), `measurement_unit?` (e.g., `°C`, `°F`, `lbs`), `min_value?`, `max_value?`, `photo_requirement` (`none` | `optional` | `required`), `is_required`.
- Editing a template increments its version and affects **future `Checklist Runs` only**; active/past runs keep their snapshotted items.

#### `Checklist Run`
- Created automatically by a scheduler job (for scheduled templates in bistro local time) or manually by any authorized `Staff Member` (ad-hoc).
- Lifecycle status: `open` → `completed` (all required items resolved) OR `overdue` (past `due_time` with unresolved required items; remains completable as `completed_late` so work still gets done while preserving lateness metrics).
- **Concurrent item-level collaboration:** No whole-run locking. Any eligible `Staff Member` can update any item concurrently over WebSockets.
- Each `Checklist Run Item` supports:
  - `checked` (checkbox) or `measured` (numeric value; auto-flags out-of-range if outside `min_value`/`max_value`)
  - `not_applicable` (`N/A`, requires a reason)
  - Optional `note` and `photo_url`
  - Unchecking or editing an already-completed item is allowed and appends an entry to `checklist_item_events` recording `previous_state`, `new_state`, `staff_member_id`, `station_id?`, `reason?`, and `occurred_at`.

### 4.3 Catering & Packaging

#### `Menu Item` & `Pack Rules`
- `Menu Item`: `id`, `name`, `sku_or_invoice_code?`, `category?`, `default_cold_lead_minutes?`, `default_hot_lead_minutes?`, `is_active`.
- `Pack Rule` (many per `Menu Item`):
  - `component_name` (e.g., *"Standard Cutlery Sets"*, *"Serving Tongs"*, *"Taco Beef Tray"*, *"Shredded Lettuce & Salsa"*)
  - `zone`: `dry` | `cold` | `hot`
  - `prep_horizon`: `advance` (can be prepped day before / early) | `day_of`
  - `quantity_mode`:
    - `fixed` (`quantity` per line item, e.g., 1 ladle)
    - `per_unit` (`quantity × order_line_qty`, e.g., 1 plate per guest)
    - `ratio` (`ceil(order_line_qty / ratio_divisor) × quantity`, e.g., 1 tongs per 15 guests)
    - `weight_per_unit` (`weight_per_unit × order_line_qty`, e.g., `18g × 25 = 450g` cutlery)
  - `unit_label` (e.g., `each`, `tray`, `g`, `oz`)
  - `label_template?` (default label guidance, e.g., *"Label: HOT — Hold above 60°C"*)
  - `pack_notes?`

#### `Catering Order` & Ingestion
- Fields: `id`, `order_number`, `external_invoice_ref?`, `invoice_pdf_url?`, `client_name`, `contact_name?`, `contact_phone?`, `fulfillment_type` (`delivery` | `pickup`), `delivery_address?`, `handoff_at` (target client pick-up or driver departure time), `cold_ready_target_at`, `hot_ready_target_at`, `dietary_tags[]`, `special_instructions?`, `status` (`draft` | `scheduled` | `in_prep` | `packed` | `loaded` | `delivered` | `picked_up` | `cancelled`).
- Order Lines: `menu_item_id`, `quantity`, `line_dietary_tags[]`, `line_special_instructions?`.
- Target `cold_ready_target_at` and `hot_ready_target_at` default from configurable bistro lead-time offsets before `handoff_at` (overridable per order).

#### `Pack List` Generation & Mid-Flight Order Diffing
- Creating a `Catering Order` runs the shared `PackRuleCalculator` (`packages/shared`) to generate its `Pack List` of `Pack Items` (combining identical `Pack Rule` outputs where appropriate or keeping per-line traceability when line-specific dietary tags differ).
- Managers/Packagers can add ad-hoc `Pack Items` directly to a `Pack List` for one-off client requests.
- **Mid-flight edit behavior:** When a `Catering Order` is edited after prep has begun:
  1. Recompute the target `Pack Items`.
  2. Unchanged items keep their current completion state and attribution.
  3. Items whose calculated quantity/weight, dietary tags, or notes changed are **reopened to `needs_update`** with a stored `previous_quantity` and visible delta badge (e.g., `Was 450g → Now 630g (+180g)`).
  4. Added items appear as `pending` (`NEW`); removed items appear struck-through as `removed` (so Packagers know to pull back already-prepped boxes) until acknowledged.
  5. Broadcast a high-priority WebSocket alert to the Packaging Station.

#### Kitchen Readiness & Labeling
- Cooks see upcoming `Catering Orders` ordered by `cold_ready_target_at` / `hot_ready_target_at` and tap:
  - **Cold Ready** / **Hot Ready** (timestamps readiness and flips the badge green on Packaging), or
  - **Delay ETA (+15m / custom)** with optional reason (updates Packaging and Manager Dashboard live).
- Every `Pack Item` and order view renders **structured on-screen Label Instructions**: Client Name, Order #, Item Name, Quantity/Weight, Zone (`HOT`/`COLD`/`DRY`), prominent **Dietary/Allergen badges**, and container index (`Box X of Y`).

#### `Variance` Tracking & Two-Sided `Handoff`
- Each `Pack Item` can be resolved as `packed`, `shorted`, `substituted`, or `waived`. Any non-`packed` resolution requires a reason and creates a **`Variance`** record that alerts Managers immediately.
- **Packaging completion:** Packager marks the order **`Packed`** and enters the **total container count** (e.g., `4 containers`, optional breakdown by Hot/Cold/Dry).
- **Delivery `Handoff`:** When loading the `Vehicle`, the Driver sees the expected container count, dietary alerts, and order summary, and explicitly confirms **`Loaded`** (matching count, or logging a `Variance` if a container is missing).
- **Client Pick-up `Handoff`:** Packager/Front Staff confirms **`Picked Up`** with optional recipient name and note.

### 4.4 Delivery & Fleet

#### `Vehicle` & `Condition Report`
- `Vehicle`: `id`, `name` (e.g., *"Catering Van #1"*), `license_plate`, `current_odometer`, `status` (`parked` | `in_transit` | `out_of_service`), `is_active`.
- `Condition Report` (polymorphic `asset_type` = `'vehicle'` in Phase 1; `'equipment'` in Phase 2): `id`, `asset_type`, `asset_id`, `trip_id?`, `reported_by_staff_id`, `severity` (`minor` | `needs_attention` | `unsafe_do_not_use`), `description`, `photo_url?`, `status` (`open` | `acknowledged` | `resolved`), `resolved_by_staff_id?`, `resolution_note?`, timestamps.

#### `Trip` & `Trip Stops`
- `Trip` creation: Can be **Manager-assigned** (pre-attaching one or more `Catering Orders`) or **Driver self-started** (selecting ready `Catering Orders` or starting an authorized non-delivery trip).
- `Trip Purpose`: `catering_delivery` | `supply_run` | `vehicle_maintenance` | `other_authorized`. Non-delivery trips require a brief reason/approver note and log immediately without a blocking pre-approval gate.
- `Trip Stops` (ordered `1..N`): Each stop has `sequence`, `destination_label`, `address?`, linked `catering_order_ids[]`, `stage` (`pending` | `en_route` | `arrived` | `completed`), `arrival_odometer?`, `arrived_at?`, `completed_at?`, `gps_lat?`, `gps_lng?`, `notes?`.
- **Trip lifecycle & mandatory checks:**
  1. **Start Trip:** Driver selects `Vehicle`, confirms start **Vehicle Condition Check** (pass or log `Condition Report`), enters **start odometer** (validated `>= vehicle.current_odometer`), confirms `Loaded` handoff for any attached `Catering Orders`. Stage → `en_route` (Stop 1) or `on_non_delivery_trip`.
  2. **Arrive / Complete Stop `N`:** Driver records **arrival odometer** (`>= previous odometer`), optional one-shot GPS, and marks attached `Catering Orders` as `delivered` (optional recipient note/photo). Proceeds to Stop `N+1` or `returning`.
  3. **Return & Park:** Driver enters **return odometer** (`>= previous odometer`), completes end **Vehicle Condition Check**, and taps **`Parked`**. Updates `vehicle.current_odometer` and sets vehicle status back to `parked`.
- **Manager Force-Close / Reconciliation:** If a Driver forgets to tap `Parked`, a `Manager` can reconcile and close the open `Trip` with an optional closing odometer and required audit note.

### 4.5 Four Role-Tailored Flutter Views

Multi-role `Staff Members` can switch views cleanly based on their assigned `Roles`.

1. **Kitchen (Tablet — Station + PIN):** Today's `Checklist Runs` + Catering Production Queue with Cold/Hot ready target times and one-tap **Ready** / **Delay ETA** actions.
2. **Packaging (Tablet — Station + PIN):** Chronological board split into **Advance Prep (Tomorrow+)** and **Active Today**, showing Cold/Hot readiness badges, mid-flight delta alerts, `Pack List` with weight/count & on-screen Label Instructions, `Variance` logging, and `Packed` / client `Picked Up` `Handoff`.
3. **Driver (Mobile / Van Tablet — Individual Login):** Ready/assigned `Catering Orders` to load, big-button `Trip` progression (Start → Stop 1..N → Returning → Parked), monotonic odometer keypad, start/end `Condition Check`, and quick **Start Non-Delivery Trip**.
4. **Manager / Admin (Web + Tablet — Individual Login):** Live **Operations Dashboard** (overdue/active checklists, today's catering pipeline, live `Vehicle` stage & last check-in, open `Variances` & `Condition Reports`), CRUD management for templates/catalog/pack rules/orders/staff/stations/vehicles, and filterable History + CSV Export.

### 4.6 Manager History & CSV Exports

Filterable read-only history tables + one-click CSV export in Manager Web:
- **Checklists:** Date range, template, status (`completed`, `completed_late`, `overdue`), contributing `Staff Members`.
- **Trips & Mileage:** Date range, `Vehicle`, Driver, `Trip Purpose`, start/end odometer, total distance, stops, condition flags.
- **Order Fulfillment & Variances:** Date range, `Catering Order`, target vs. actual packed/loaded/delivered times, `Shorted`/`Substituted`/`Waived` reasons.

---

## 5. Phase 2 Seams (Preserved in Phase 1 Schema & Boundaries)

To ensure Phase 2 plugs in cleanly without refactors:
- **`Equipment` & Guided Self-Training:** `Condition Report` uses polymorphic `(asset_type, asset_id)` from Sprint 3 so kitchen equipment plugs into the same reporting and Manager resolution queue.
- **`Corrective Action`:** Phase 1 entities (`Checklist Run`, `Pack List`, `Variance`, `Condition Report`, `Trip`) expose stable UUIDs so Phase 2 `Corrective Actions` can attach to any operational record with photos and due dates.
- **`Shift Schedule` & OS Push Notifications:** `Staff Member` profiles carry clean contact/device hooks so Phase 2 scheduling and FCM/APNs push alerts layer on without altering auth or RBAC.
- **Cook Recipes & Kitchen Guidance:** Pending cook interviews; Kitchen Tablet view reserves a clear module tab alongside Checklists and Catering Queue.
- **Automated Invoice Import & Thermal Printers:** `Catering Order` creation routes through a single domain service so a future PDF/CSV parser adapter feeds the exact same `Pack List` generator; Label Instructions use a structured payload ready for future printer rendering.

---

## 6. Phase 1 Sprint Roadmap

Each sprint delivers a deployable, testable vertical slice (API + shared contracts + Flutter UI + automated tests). Ready to slice into `.scratch/kitchen-hero/issues/<NN>-<slug>.md` tickets per sprint.

### Sprint 0 — Foundation, Workspace, Infra & Auth Skeleton
**Goal:** Reproducible local stack, CI-ready Dart workspace, PostgreSQL migrations, self-hosted auth, and Station PIN plumbing.
- **0.1** Initialize single Dart workspace (`packages/shared`, `apps/api`, `apps/app`) with linting, test runners, and formatting.
- **0.2** Docker Compose local dev stack (`postgres`, `minio`, `api`) + PostgreSQL migration runner + health/readiness endpoints.
- **0.3** Self-hosted auth in Dart Frog: `Staff Member` + `Roles` schema, Argon2/bcrypt passwords, JWT access + rotating refresh tokens, seed initial `Admin`.
- **0.4** `Station` provisioning (pairing code → device token) and 4-digit PIN verification + RBAC middleware rejecting `Station` tokens on privileged routes.
- **0.5** WebSocket hub skeleton (authenticated connect, topic subscribe, heartbeat) + S3/MinIO photo upload service.
- **0.6** Flutter app shell: responsive navigation (Web/Tablet/Mobile), login screen, Station pairing + PIN switcher with prominent "Acting as" banner and 60s idle auto-clear.
- **Exit Criteria:** A developer runs `docker compose up`, logs into Manager Web as `Admin`, pairs a Kitchen Tablet `Station`, and switches acting `Staff Member` via 4-digit PIN end-to-end.

### Sprint 1 — Staff/Station Admin & Collaborative Checklists
**Goal:** Replace paper checklists at The Restaurant with live, multi-person, item-attributed `Checklist Runs`.
- **1.1** Manager/Admin CRUD for `Staff Members`, `Roles`, PIN resets, and `Stations` (API + Web UI).
- **1.2** `Checklist Template` schema, versioning, and Admin Template Builder UI (checkbox & measurement items, min/max bounds, photo options, schedule rules).
- **1.3** `Checklist Run` scheduler (bistro timezone) + ad-hoc run creation with template snapshotting and `overdue` status transition.
- **1.4** Collaborative item updates (`checked`, `measured`, `N/A` + reason, note, photo upload) with append-only item audit log and live WebSocket broadcast.
- **1.5** Kitchen/Tablet Checklists UI (today's runs, live multi-person updates, overdue indicators, out-of-range temperature highlights).
- **Exit Criteria:** Two `Staff Members` on one or two tablets collaboratively complete an Opening Checklist in real time via PIN switching; unchecking an item is audited; an uncompleted run flips to `Overdue` at due time.

### Sprint 2 — Menu Catalog, Pack Rules, Catering Orders & Packaging
**Goal:** Stop missed catering items by expanding `Catering Orders` into advance/day-of `Pack Lists` with Kitchen readiness and mid-flight diffs.
- **2.1** `Menu Item` & `Pack Rule` schema, `PackRuleCalculator` in `packages/shared` (fixed, per-unit, ratio, weight-per-unit; Dry/Cold/Hot; Advance/Day-of), and Admin Catalog UI.
- **2.2** `Catering Order` manual entry UI & API (lines, `handoff_at`, offset-based Cold/Hot ready targets, invoice ref #, optional invoice PDF upload, first-class Dietary/Allergen tags & Special Instructions).
- **2.3** `Pack List` generation, ad-hoc `Pack Item` additions, and mid-flight `Catering Order` edit diffing (preserve unchanged checked items, reopen changed items with delta badge, broadcast live alert).
- **2.4** Packaging Tablet UI: Advance Prep vs. Active Today timeline, Zone filters, weight/count display, prominent Dietary/Allergen badges, and structured on-screen Label Instructions.
- **2.5** Kitchen Tablet Catering Production Queue: Cold/Hot target ready times + one-tap **Ready for Packaging** / **Delay ETA** signals syncing live to Packaging.
- **2.6** `Variance` recording (`Shorted` / `Substituted` / `Waived` with required reason) on `Pack Items` + Packaging `Packed` completion with container count.
- **Exit Criteria:** A Manager enters a 25-guest catering order, Packaging completes Advance cutlery prep by weight (450g), Manager bumps the order to 35 guests and Packaging immediately sees the reopened `+180g` delta alert, Kitchen signals Hot Ready, and Packaging marks `Packed` with 4 containers.

### Sprint 3 — Two-Sided Handoff, Vehicles, Delivery Trips & Condition Reports
**Goal:** Close the door-handoff gap and satisfy full driver trip, odometer, and vehicle condition logging.
- **3.1** `Vehicle` CRUD (Admin Web) & shared polymorphic `Condition Report` API + photo upload (`asset_type: vehicle`).
- **3.2** `Trip` & 1..N `Trip Stop` schema + state machine (Manager-assigned & Driver self-started trips, `Trip Purpose`, non-blocking non-delivery logging, monotonic odometer validation, optional one-shot GPS).
- **3.3** Two-sided `Handoff` API & UI: Driver confirms `Loaded` against Packaging's container count (or logs missing-container `Variance`); Packager/Front Staff confirms client `Picked Up`.
- **3.4** Driver Mobile / Van Tablet UI: Ready-to-load orders, start/end Vehicle Condition Check, big-button stage progression (`en route`, `stop N`, `returning`, `non-delivery`, `parked`), and odometer entry.
- **3.5** Manager `Trip` assignment UI & Force-Close / Reconciliation workflow with required audit note.
- **Exit Criteria:** A Driver loads a 4-container catering order, verifies count, logs start odometer & condition pass, completes a 2-stop delivery + a separate supply run with monotonic odometers, and parks the van—or a Manager reconciles an unparked trip cleanly.

### Sprint 4 — Live Operations Dashboard, Alerts, History/CSV Exports & Offline Hardening
**Goal:** Deliver full Manager visibility, auditable exports, and kitchen/van network resilience ready for live pilot at The Restaurant.
- **4.1** Manager Live Operations Dashboard (Web + Tablet): unified view of overdue/active checklists, today's catering pipeline (`Prepping → Packed → Loaded → Delivered`), live `Vehicle` stage & last odometer, and open `Variances` & `Condition Reports` resolution workflows.
- **4.2** In-app WebSocket alert banners + toggleable audible chime on Kitchen/Packaging tablets.
- **4.3** Filterable read-only History tables + CSV exports in Manager Web: Checklists, Trips & Mileage, and Catering Order Fulfillment & Variances.
- **4.4** Flutter local write-queue & reconnect sync hardening (idempotency keys, "Queued (N pending)" indicator, conflict surfacing) tested against simulated Wi-Fi/cellular drops.
- **4.5** Real file & photo picker dialogs + upload progress UI across all media surfaces (checklist item photos, catering invoice PDFs, `Condition Report` photos, and `Trip Stop` delivery proof photos), replacing synthetic/placeholder uploads with native file/camera selection, client-side photo compression, and live upload progress feedback.
- **4.6** Pilot readiness: seed scripts for The Restaurant's initial roles/stations/templates, end-to-end smoke suite, and production container deployment guide.
- **Exit Criteria:** The Restaurant's Managers monitor a full simulated catering day live from one dashboard, export clean CSVs for checklists/mileage/variances, and tablets/phones survive brief network drops without losing ticks or odometer readings.
