# Kitchen Hero — Grill-With-Docs Q&A Transcript (Human Reference)

_Recorded on 2026-12-05 for human reference. This captures every question posed across all three rounds of the `/grill-with-docs` session, the recommended answer, and the user's response._

---

## Round 1 — Scope, External Boundaries, Core Tech & Actors

### Q1 — Single-tenant for The Restaurant first
**Question:** Your pitch frames Kitchen Hero for a general restaurant/catering company, built specifically for The Restaurant. Building true multi-tenant SaaS from Sprint 1 (tenant isolation, onboarding, billing, per-tenant feature flags) adds heavy tax before The Restaurant gets value. Should we build **single-tenant for The Restaurant first** while keeping domain names generic (avoiding hardcoding single-tenant assumptions where cheap)?

**Recommended answer:** Yes — build single-tenant for The Restaurant first, keeping domain concepts clean enough to generalize later if a second restaurant comes along.

### Q2 — Phase 1 module scope
**Question:** You listed six distinct modules (Checklists, Equipment/Training, Packaging, Delivery Tracking, Cook Recipes/Checklists pending interviews, and Manager Scheduling/Corrective Actions). Should we focus our deep design and **Phase 1 sprints** on **Core (Staff/Roles) + Checklists + Packaging + Delivery Tracking**—the modules that directly build shift accountability, stop missed catering items, and meet the new driver reporting rules—while sketching clean boundaries for **Equipment/Training**, **Manager Scheduling/Corrective Actions**, and **Cook Recipes** (deferred to Phase 2 / post-interviews)?

**Recommended answer:** Yes — prioritize Core + Checklists + Packaging + Delivery Tracking for Phase 1, and keep Equipment, Scheduling/Corrective Actions, and Cook Recipes scoped at the boundary level for Phase 2.

### Q3 — Catering vs. Walk-in / SkipTheDishes in Packaging & Delivery
**Question:** Walk-in and SkipTheDishes (20%) are rapid, minute-by-minute POS/tablet orders, whereas Catering (80%) involves advance prep, hot/cold staging, and van dispatch. Should the **Order, Packaging, and Delivery** modules cover **Catering orders only** initially (both client pick-up and van delivery), leaving walk-in/SkipTheDishes on existing POS/Skip tablets, while Checklists, Equipment, and Scheduling cover the entire bistro?

**Recommended answer:** Yes — scope Packaging and Delivery to Catering orders first (pick-up and delivery), while Checklists, Equipment, and Scheduling span the whole bistro.

### Q4 — Source of truth for Orders & Invoices
**Question:** Packagers currently read from an "invoice" whose line items imply extra side dishes, utensils, cutlery-by-weight, and add-ons. Should Kitchen Hero **not** replace The Restaurant's existing invoicing/POS software, and instead ingest Catering Orders from it (starting with manual entry or PDF/CSV import, with API integration later if the existing tool supports it) and expand line items using Kitchen Hero's own packaging rules?

**Recommended answer:** Yes — keep The Restaurant's existing invoicing/POS system as the financial source of truth and have Kitchen Hero ingest orders and own the operational pack-list expansion.

### Q5 — Shared kitchen devices vs. individual logins
**Question:** On shared kitchen and packaging tablets, email/password logins kill adoption (especially with gloved or wet hands). Should shared tablets stay authenticated to a **Station** (e.g., *Packaging Station*, *Main Kitchen*) and let staff attribute actions with a **fast tap-avatar + 4-digit PIN**, while managers on web and drivers on personal/van mobile devices sign in with individual accounts?

**Recommended answer:** Yes — use Station-bound shared tablets with fast PIN switching for kitchen/packaging accountability, and individual logins for manager web and driver mobile devices.

### Q6 — Offline resilience
**Question:** Kitchens have Wi-Fi dead zones (walk-ins, stainless walls) and delivery vans hit cellular dead zones. Full multi-user offline-first sync (CRDTs/conflict resolution) is expensive, while zero offline handling loses driver odometer logs and checklist ticks. Should v1 be **online-first with a local write-queue / draft cache** (queued actions sync automatically on reconnect, no complex offline multi-editor merge)?

**Recommended answer:** Yes — online-first with a resilient local write-queue for brief drops on checklists and delivery trip logs, deferring full offline-first conflict resolution.

### Q7 — Driver location tracking granularity
**Question:** "Knowing where the driver is" splits sharply between continuous background GPS streaming (live moving dot on a map, OS background-location hurdles, battery & privacy friction) vs. explicit stage check-ins. Should v1 track drivers via **explicit stage transitions** (`en route`, `second stop`, `returning`, `authorized non-delivery`, `parked`) with an optional **one-shot GPS coordinate captured at each tap**, rather than continuous live GPS streaming?

**Recommended answer:** Yes — stage-based transitions with optional one-shot GPS coordinates at each stage change, no continuous background GPS tracking in v1.

### Q8 — Backend stack & persistence
**Question:** You want a Dart backend (e.g., Dart Frog). Should we pair **Dart Frog** with **PostgreSQL** (relational integrity for orders, checklists, schedules, audit trails), **WebSockets** (live multi-person checklist updates and dispatch visibility), and **object storage (S3/GCS)** for photos—rather than a batteries-included framework like Serverpod or a NoSQL BaaS like Firebase?

**Recommended answer:** Yes — Dart Frog + PostgreSQL + WebSockets + object storage (S3/GCS), containerized for flexible hosting.

### Q9 — Core actor vocabulary & multi-role staff (Domain Modeling)
**Question:** Your pitch mixes "workers", "staff", "administrators", "managers", "packagers", "delivery drivers", and "cooks". In small/medium kitchens, one person often wears multiple hats across a week or shift. Should we standardize on **`Staff Member`** (avoiding *worker*, *employee*, *user*), allow a **Staff Member** to hold **multiple `Roles`**, and treat **`Admin`** (configures system, templates, pack rules) and **`Manager`** (runs shifts, schedules, corrective actions) as distinct roles (which one person can hold together)?

**Recommended answer:** Yes — use `Staff Member` with one or more `Roles`, keeping `Admin` and `Manager` distinct so permissions stay clean even when the same person wears both hats.

**User response (Round 1):**
> This looks like great answers so far, I agree with all of these.

---

## Round 2 — Phase 1 Modules, Seams & Repo Structure

### Q1 — Checklist Template vs. Checklist Run & Accountability
**Question:** "Checklist" currently means both the reusable blueprint an `Admin` edits and today's sheet being ticked off. Consider a scenario: two cooks finish 11 of 12 items on Tuesday's Opening Checklist and miss the last item before the due window closes. Should we separate **`Checklist Template`** (blueprint; edits affect future runs only) from **`Checklist Run`** (scheduled daily/weekly/weekday or ad-hoc instance), and keep unfinished runs visible as **Overdue / Incomplete** after their due window rather than silently rolling them over or hiding them?

**Recommended answer:** Yes — separate `Checklist Template` and `Checklist Run`, support scheduled + ad-hoc runs, snapshot templates at run creation, and surface missed runs as Overdue/Incomplete for manager visibility.

### Q2 — Multi-person checklist collaboration & item types
**Question:** When multiple `Staff Members` contribute to a single `Checklist Run` (e.g., Cook A checks items 1–4, Cook B checks 5–8 and realizes item 3 wasn't actually done and unchecks it), should attribution live at the **item level** (no whole-checklist locking; concurrent updates over WebSockets; full audit trail of who checked, unchecked, or flagged each item), and should items support **checkbox**, **numeric/temperature measurement**, **N/A with reason**, and **optional note/photo**?

**Recommended answer:** Yes — item-level attribution with an audit trail and live concurrent editing, supporting checkbox, measurement (e.g., cooler temp), N/A with reason, and optional note/photo.

### Q3 — Packaging expansion model (`Menu Item` → `Pack Rules` → `Pack List`)
**Question:** An invoice line like *"25× Bannock Taco Bar"* expands into hot trays, cold toppings, serving tongs (e.g., 1 per 15 guests), and cutlery sets measured **by weight** (e.g., `25 × 18g = 450g`). Should we model each **`Menu Item`** with configurable **`Pack Rules`** supporting **fixed**, **per-unit**, **ratio (1 per N)**, and **weight-per-unit** calculations—tagged by zone (**Dry**, **Cold**, **Hot**) and prep timing (**Advance** vs. **Day-of**)—so every `Catering Order` auto-generates a **`Pack List`** (while still letting a Manager/Packager add one-off ad-hoc items)?

**Recommended answer:** Yes — `Menu Item` + `Pack Rules` (fixed, per-unit, ratio, weight-based; Dry/Cold/Hot; Advance/Day-of) generating a concrete `Pack List` per `Catering Order`, with support for ad-hoc additions.

### Q4 — Packaging timing & labeling in v1
**Question:** Packagers need to know *when* hot and cold items will be ready and *how* to label containers. Should v1 calculate expected Cold and Hot ready times from each `Catering Order`'s target **Handoff Time** (via configurable lead-time offsets, plus simple Cook taps for **"Ready for Packing"** or **"Delayed ETA"**), and display **structured on-screen label instructions** (client, order #, item, hot/cold, dietary/allergen flags, "Box X of Y") rather than integrating physical thermal label printers in v1?

**Recommended answer:** Yes — offset-based expected ready times with Cook Ready/Delayed signals, and structured on-screen label instructions in v1 (deferring thermal printer hardware integration until later).

### Q5 — Two-sided Packaging → Delivery / Pick-up Handoff
**Question:** Imagine Packaging packs 4 containers (2 hot cambros, 1 cold crate, 1 dry box), and a Driver grabs 3 and leaves the cold crate in the walk-in. Should Packaging end with an explicit **Handoff** step: Packager marks the order **`Packed`** with a **container count**, and for deliveries the **Driver confirms `Loaded` against that container count** (while client pick-ups record a single `Picked Up` confirmation with optional recipient name)?

**Recommended answer:** Yes — enforce a two-sided `Packed` → `Loaded` container-count handoff for deliveries and a `Picked Up` confirmation for client pick-ups so missed boxes get caught at the door.

### Q6 — Delivery `Trip`, multi-stop model & monotonic odometers
**Question:** Your pitch mentions going to a destination, an optional second destination, returning, or an authorized non-delivery trip (shopping, vehicle maintenance), plus odometer readings at start, destination, and return. Should we model a **`Trip`** with a required **`Trip Purpose`** (`Catering Delivery`, `Supply Run`, `Vehicle Maintenance`, `Other Authorized`), an ordered list of **1..N `Trip Stops`** (not hardcoded to max 2, each optionally linked to one or more `Catering Orders`), **mandatory monotonic odometer readings** (`>=` previous reading) at departure, each stop arrival, and return-to-base, plus a quick **Vehicle Condition Check** (pass or flag with note/photo) at trip start and park?

**Recommended answer:** Yes — `Trip` with `Trip Purpose`, 1..N `Trip Stops`, monotonic odometer readings at start/stop/park, and start/end Vehicle Condition Checks.

### Q7 — `Vehicle` vs. Phase 2 `Equipment` seam
**Question:** Both the delivery van (Phase 1) and kitchen equipment (Phase 2) need self-reported condition tracking. Should **`Vehicle`** remain its own domain entity in Phase 1 (owning odometers, trips, and live dispatch status), while sharing a reusable **`Condition Report`** concept (asset, severity, description, optional photo, resolution status) that Phase 2's **`Equipment`** module will also use?

**Recommended answer:** Yes — keep `Vehicle` distinct from kitchen `Equipment`, connected through a shared `Condition Report` model.

### Q8 — Single Dart workspace structure
**Question:** With Flutter for the frontend and Dart Frog for the backend, should we structure this repository as a **single Dart workspace** (`packages/shared` for pure-Dart API contracts/DTOs/enums/validation, `apps/api` for Dart Frog, `apps/app` for Flutter web/tablet/mobile) so client and server stay strongly typed in lockstep?

**Recommended answer:** Yes — single Dart workspace (`packages/shared`, `apps/api`, `apps/app`).

### Q9 — Clarifying Phase 2 boundary: `Shift Schedule` vs. `Corrective Action`
**Question:** Your pitch says *"managers require setting up staff schedules, recording corrective actions, which may include photos, for today and for the future (up to two weeks, or sometimes more to help accommodate known demands or lulls in business volume)"*. That phrasing could blend scheduling with incident follow-up. Should we treat **`Shift Schedule`** (staff shifts planned 2+ weeks ahead around volume) and **`Corrective Action`** (logged operational, safety, or coaching issues with photos, assigned owner, and follow-up date—linkable from a missed checklist, condition report, or missed pack item) as two distinct concepts?

**Recommended answer:** Yes — separate `Shift Schedule` (forward staffing) from `Corrective Action` (accountability/issue follow-up with photos and due dates, linkable back to Phase 1 operational records).

**User response (Round 2):**
> Great. Looks good.

---

## Round 3 — Edge Cases, Cross-Role UX, Security, Infra & Sprint Handoff

### Q1 — Order ingestion & mid-flight Catering Order edits
**Question:** Catering clients frequently change guest counts or add notes *after* advance prep has started (e.g., cutlery already weighed for 25 guests, then bumped to 35). Should v1 start with **fast manual `Catering Order` entry** (selecting `Menu Items`, quantities, handoff time, client/address, invoice reference #, and optional attached invoice PDF—deferring automated PDF/CSV parsing until we see sample invoices), and when an order is edited mid-flight, **diff the `Pack List`**: leave unchanged items checked, reopen only affected `Pack Items` with a visible **delta badge** (e.g., `Was 450g → Now 630g (+180g)`), and trigger a live alert on the Packaging screen?

**Recommended answer:** Yes — start with fast manual order entry + optional invoice PDF attachment, and diff mid-flight edits so unchanged work stays checked while changed items reopen with a clear delta alert.

### Q2 — Dietary / Allergen flags & special instructions
**Question:** Missed allergies and dietary substitutions are high-cost catering failures. Should `Catering Orders` and individual `Menu Item` lines support first-class **Dietary / Allergen tags** (e.g., Gluten-Free, Nut-Free, Vegan, Dairy-Free) plus free-text **Special Instructions** that render prominently on the `Pack List`, on-screen **Label Instructions**, and the Driver **Handoff** summary (never hidden behind an extra tap)?

**Recommended answer:** Yes — first-class Dietary/Allergen tags and Special Instructions surfaced prominently across `Pack Lists`, Label Instructions, and `Handoff`.

### Q3 — Shorted / Substituted / Waived items (Variance tracking)
**Question:** Suppose it's 11:25 AM, the van leaves at 11:30 AM, and an item is out of stock or the client waived cutlery—or a Driver catches a missing box during `Loaded` confirmation. If staff can only tick "Done", they'll fake green checkmarks just to clear the screen. Should `Pack Items` and `Handoff` support explicit **`Shorted`**, **`Substituted`**, and **`Waived`** states with a required reason, automatically creating a **`Variance`** alert visible to Managers so missed/changed items are caught before dispatch and tracked over time?

**Recommended answer:** Yes — support `Shorted` / `Substituted` / `Waived` with required reasons and automatic Manager `Variance` alerts so staff never fake completions.

### Q4 — Four role-tailored Phase 1 views
**Question:** To keep screens clutter-free during service while building cross-role visibility, should Phase 1 organize the Flutter app around four role-tailored views (with multi-role `Staff Members` able to switch cleanly):
- **Kitchen (Tablet)**: Today's `Checklist Runs` + upcoming `Catering Orders` queue with target Cold/Hot ready times and one-tap **"Ready for Packaging"** / **"Delay ETA"** buttons
- **Packaging (Tablet)**: Timeline of today's + tomorrow's `Catering Orders` split into *Advance Prep* vs. *Active Today*, live Cold/Hot readiness badges, `Pack List` + label instructions, and `Packed` / `Handoff`
- **Driver (Mobile / Van Tablet)**: Assigned or available `Catering Orders` to load, big-button `Trip` stage flow + monotonic odometer + start/end `Vehicle` condition check, and quick **"Start Non-Delivery Trip"**
- **Manager / Admin (Web + Tablet)**: Live **Operations Dashboard** (overdue checklists, order pipeline `Prepping → Packed → Loaded → Delivered`, live van stage/odometer, open `Variances` & `Condition Reports`) plus template, `Menu Item` / `Pack Rule`, `Vehicle`, and staff management?

**Recommended answer:** Yes — align Phase 1 UX around those four role-tailored views (`Kitchen`, `Packaging`, `Driver`, `Manager/Admin`) backed by one live operational state.

### Q5 — Trip creation, non-delivery authorization & forgotten "Park"
**Question:** Three real-world driver edge cases: (a) sometimes a Manager assigns orders to a Driver in advance, and sometimes a Driver grabs ready orders or heads out on a supply run; (b) blocking a Driver at the van waiting for an in-app approval button for a supply run causes friction; (c) Drivers occasionally forget to tap **`Parked`** at the end of a shift, which would leave the `Vehicle` stuck "in transit." Should we support both **Manager-assigned** and **Driver self-started `Trips`**, log authorized non-delivery trips via `Trip Purpose` + reason/approver note **without a blocking pre-approval gate** (immediate Manager dashboard visibility), and allow **Managers to force-close/reconcile** an unparked `Trip` with an audit note?

**Recommended answer:** Yes — allow both Manager-assigned and Driver self-started `Trips`, non-blocking non-delivery logging with immediate Manager visibility, and Manager force-close/reconciliation with an audit note.

### Q6 — Station PIN idle timeout & privileged action guard
**Question:** On a shared `Station` tablet, if Cook A enters their PIN, checks 3 items, and walks away, Cook B could accidentally record item 4 under Cook A's name—yet prompting for a PIN on *every* tap kills adoption. Should `Station` tablets display a prominent **"Acting as: [Name]"** banner with a one-tap **"Done / Switch"** button and a short configurable **idle auto-clear (default 60 seconds)**, while all Admin/Manager configuration and sensitive actions require an individual authenticated session?

**Recommended answer:** Yes — prominent "Acting as" banner + 60-second configurable idle auto-clear + one-tap switch on `Station` tablets, with individual auth required for Manager/Admin actions.

### Q7 — Phase 1 history views & CSV export
**Question:** Before building custom analytics charts, Managers and accounting get immediate value from auditable records. Should Phase 1 include filterable read-only history tables + **CSV export** in Manager Web for: (1) `Checklist Run` completion & overdue history, (2) `Vehicle` `Trip` & mileage logs (by date, driver, vehicle, and `Trip Purpose`), and (3) `Catering Order` fulfillment & `Variance` logs?

**Recommended answer:** Yes — include filterable history + CSV export for Checklists, Mileage/Trips, and Order Variances in Phase 1.

### Q8 — Self-hosted auth & local Docker Compose dev stack
**Question:** To keep PIN/Station sessions first-class with zero external auth vendor lock-in and make multi-sprint agent/developer work reproducible, should we implement **self-hosted auth inside Dart Frog** (Argon2/bcrypt passwords + short-lived JWT access tokens + rotating refresh tokens in Postgres + Station tokens + hashed 4-digit PINs) and include a **Docker Compose** local stack (PostgreSQL + MinIO S3-compatible storage + API)?

**Recommended answer:** Yes — self-hosted auth in Dart Frog and Docker Compose (PostgreSQL + MinIO) for one-command local dev and cloud-agnostic production deployment.

### Q9 — In-app live alerts vs. OS push notifications in Phase 1
**Question:** When a Cook marks hot food ready, a `Catering Order` changes mid-flight, or a Driver flags a `Vehicle` defect, active kitchen/packaging tablets and Manager web dashboards are already connected over WebSockets. Should Phase 1 use **in-app live banners + optional audible tablet chime over WebSockets**, deferring native mobile OS push notifications (FCM/APNs certificates & setup) until Phase 2 (when `Shift Schedules` and off-shift alerts actually require phone push)?

**Recommended answer:** Yes — live WebSocket banners + optional tablet chime in Phase 1; defer native FCM/APNs push notifications to Phase 2.

### Q10 — Deliverables once grilling finishes (Master Spec + Sprint Roadmap)
**Question:** Since this is a multi-sprint project with several issues per sprint, once we confirm shared understanding, should our next output be a cohesive **Master Spec** (`.scratch/kitchen-hero/spec.md`) covering system architecture, domain model, Phase 1 detailed module specs, Phase 2 seams, and a **Sprint Roadmap** (Sprint 0: workspace/infra/auth skeleton → Sprint 1: Staff/Stations/Checklists → Sprint 2: Menu/Pack Rules/Catering Orders/Packaging → Sprint 3: Handoff/Vehicles/Delivery Trips → Sprint 4: Manager Dashboard, Alerts & CSV Exports), ready to break into sprint issues?

**Recommended answer:** Yes — write the Master Spec + 5-sprint Phase 1 Roadmap in `.scratch/kitchen-hero/spec.md`, ready to slice into per-sprint tickets.

**User response (Round 3):**
> sounds good on all points. Also please record these questions and their responses to a file, for human-only reference later.
