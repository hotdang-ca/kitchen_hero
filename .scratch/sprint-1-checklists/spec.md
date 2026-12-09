# Sprint 1: Staff/Station Admin & Collaborative Checklists

**Status:** ready-for-agent

## Problem Statement

Shelly's Indigenous Bistro currently relies on paper opening, line, and closing checklists that go unused or lack clear accountability when multiple **Staff Members** share kitchen and packaging duties across a shift. In addition, Sprint 0 established authentication, **Station** pairing, real-time WebSockets, and media storage, but **Admins** still cannot create or manage **Staff Members**, reset PINs or passwords, edit or re-pair **Stations**, or author reusable **Checklist Templates**. Without self-service staff/station administration and live, collaborative **Checklist Runs**, managers cannot see what is completed, overdue, or out of temperature range in real time.

## Solution

Deliver complete **Staff Member** and **Station** administration alongside end-to-end collaborative **Checklists** across Web, Tablet, and Mobile:
- **Admins** manage **Staff Members** (including PIN-only kitchen/packaging accounts, email/password accounts for individual logins, **Role** assignments, direct PIN/password resets, and deactivation/reactivation), edit or re-pair **Stations**, and build versioned **Checklist Templates** with checkbox items, numeric measurement items (supporting one- or two-sided bounds), multi-photo requirements (`none`, `optional`, `required` with `1..N` photos), and bistro-timezone schedules.
- **Managers** have read-only visibility into **Staff Members**, **Stations**, and **Checklist Templates**, plus full operational control over **Checklist Runs** (browsing today and prior business days, starting ad-hoc runs, and inspecting the append-only item audit log).
- Eligible **Staff Members** view today's **Checklist Runs** live—including a glanceable read-only board in **Station** neutral mode that prompts for avatar + 4-digit PIN on interaction—collaboratively check, measure, mark `N/A`, and attach multiple photos (`1..N`) with real-time WebSocket synchronization, automatic completion and `overdue` transitions, out-of-range temperature alerts, and a complete append-only item audit trail.

## User Stories

### Staff Member & Station Administration

1. As an **Admin**, I want to view a list of all active and deactivated **Staff Members** showing their assigned **Roles**, whether they have email login or a 4-digit PIN configured, and their active status, so that I can audit bistro staffing at a glance.
2. As an **Admin**, I want to create a station-only **Staff Member** (`Cook` or `Packager`) with just a display name, **Roles**, and a 4-digit PIN (without requiring an email or password), so that kitchen and packaging staff can onboard quickly onto shared **Station** tablets.
3. As an **Admin**, I want to create an individually authenticated **Staff Member** (`Admin`, `Manager`, or `Driver`) with a unique email address, password, **Roles**, and optional 4-digit PIN, so that privileged and mobile staff sign in securely while still being able to PIN in on counter tablets when helping on the line.
4. As an **Admin**, I want the system to allow different **Staff Members** to choose the same 4-digit PIN (since **Stations** require selecting an avatar first), so that setting a PIN never leaks whether a colleague uses the same digits.
5. As an **Admin**, I want to edit a **Staff Member**'s display name, email, and assigned **Roles**, so that cross-trained staff can gain or lose operational views cleanly.
6. As an **Admin**, I want to set or reset a **Staff Member**'s 4-digit PIN or password directly in the admin interface without requiring outbound email, so that forgotten credentials are resolved immediately during a shift.
7. As an **Admin**, I want resetting a **Staff Member**'s password or changing their **Roles** to immediately revoke their active refresh tokens and drop live individual WebSocket connections, so that permission changes take effect right away.
8. As an **Admin**, I want to deactivate a former **Staff Member** (revoking their refresh tokens, dropping live individual WebSockets, and removing them from **Station** rosters while preserving historical attribution) and reactivate them later if they return, so that audit history stays intact without duplicating accounts.
9. As an **Admin**, I want the system to prevent me from deactivating myself or removing/deactivating the last active **Admin**, so that the bistro can never accidentally lock itself out of administration.
10. As an **Admin**, I want to edit an existing **Station**'s name, default view (`Kitchen` or `Packaging`), and idle auto-clear timeout, so that counter tablets stay accurately configured as workflows evolve.
11. As an **Admin**, I want to generate a fresh pairing code for a revoked **Station** and re-pair a replacement tablet to that same **Station** record (clearing its revoked state without deleting historical audit links), so that hardware replacements are seamless.
12. As a **Manager**, I want read-only access to the **Staff Members**, **Stations**, and **Checklist Templates** lists in the `Manager/Admin` workspace, while any configuration mutation remains restricted to **Admins** on individual sessions, so that I have full context without risking unintended configuration changes.

### Checklist Templates & Versioning

13. As an **Admin**, I want to create a **Checklist Template** with a title, optional description, one or more assigned **Roles**, an optional default **Station**, a schedule (`ad_hoc`, `daily`, `weekdays`, or `weekly` with chosen weekdays and same-day `open_time < due_time`), and an ordered list of at least one task item, so that every recurring or on-demand bistro routine is standardized.
14. As an **Admin**, I want each **Checklist Template** item to be either a `checkbox` item or a `measurement` item (with required measurement unit and optional `min_value` and/or `max_value` supporting one-sided bounds like `>= 60°C` or `<= 4°C` as well as two-sided ranges), so that both cleaning tasks and food-safety temperature checks are captured accurately.
15. As an **Admin**, I want to configure each item's photo requirement (`none`, `optional`, or `required`) and whether the item is required for run completion, so that critical verification steps require visual evidence while optional items never block completion.
16. As an **Admin**, I want to edit a **Checklist Template** (including adding, removing, updating, or reordering items), incrementing its version in place while leaving all active and past **Checklist Runs** completely unchanged with their original snapshotted items, so that template improvements never corrupt in-progress or historical records.
17. As an **Admin**, I want to deactivate (archive) a **Checklist Template** instead of hard-deleting it—and reactivate it later if needed—so that deactivated templates stop generating future scheduled runs while preserving all historical **Checklist Runs**.

### Scheduled & Ad-Hoc Checklist Runs

18. As a **Staff Member**, I want scheduled **Checklist Runs** to appear automatically on the correct days and at the configured `open_time` in the bistro's local IANA timezone (with zero duplicates even across server restarts), so that opening, mid-shift, and closing checklists are always ready without manual setup.
19. As an **Admin**, I want creating or reactivating a scheduled **Checklist Template** mid-day to generate today's **Checklist Run** immediately if the current bistro time is inside `[open_time, due_time)`, and to wait until the next scheduled day if the current bistro time is already past `due_time`, so that creating a morning checklist in the afternoon never spawns an instantly overdue run.
20. As a **Staff Member** (holding an assigned **Role**, or a **Manager**/**Admin**), I want to start an ad-hoc **Checklist Run** from any active **Checklist Template**—including extra runs of a scheduled template—with an optional deadline, so that unexpected sanitation checks or double-shifts are tracked with the same accountability.
21. As a **Manager** or **Staff Member**, I want an unfinished scheduled (or deadline-bearing ad-hoc) **Checklist Run** to transition automatically to `overdue` once `due_at` passes and broadcast a live WebSocket update, while remaining completable as `completed_late`, so that late work still gets done without hiding lateness metrics.
22. As a **Staff Member** signed in individually, I want to see **Checklist Runs** matching my assigned **Roles** (and if I am a **Manager** or **Admin**, all runs across the bistro, with a date selector defaulting to Today to inspect prior business days read-only), so that I only focus on relevant work.
23. As a **Staff Member** walking past a paired **Station** tablet in neutral mode (before entering a PIN), I want to see a live read-only preview of today's **Checklist Runs** for that **Station** (titles, `X/Y` progress, and `OVERDUE` badges) alongside the tap-avatar switcher, and be prompted for my avatar and 4-digit PIN the moment I tap to check an item or start a run, so that operational status is visible at a glance without compromising attribution.

### Collaborative Execution, Multi-Photo Evidence & Audit Trail

24. As a **Cook** or **Packager** acting on a shared **Station** tablet (or signed in individually), I want to check off `checkbox` items, enter numeric readings on `measurement` items, add optional notes, or mark an item `not_applicable` (`N/A`) with a required reason, so that real kitchen conditions are captured accurately without friction.
25. As a **Cook** logging an out-of-range temperature (such as `9°C` on a `0–4°C` cooler check), I want the reading to save and count as resolved while prominently flagging the item as out-of-range and broadcasting an alert on the `alerts` WebSocket topic, so that a genuine equipment issue is surfaced immediately without blocking checklist completion.
26. As a **Staff Member** working on an item whose photo requirement is `optional` or `required`, I want to upload and attach one or more photos (`1..N`, up to 10 per item), preview all attached photos, and remove mistaken photos—while the system blocks marking a `required`-photo item `checked`/`measured` (or removing its final photo while resolved) until at least one photo is attached or the item is marked `N/A` with a reason—so that multi-angle visual proof is easy to attach and impossible to skip silently.
27. As two **Staff Members** working simultaneously on the same **Checklist Run** (either on separate tablets or via PIN switching on one tablet), I want every item update and photo attachment to use item-level last-write-wins and broadcast live over the `checklists` WebSocket topic, so that teammates never hit blocking lock conflicts and see each other's ticks in real time.
28. As a **Staff Member**, I want a **Checklist Run** to auto-transition to `completed` (or `completed_late`) the moment the final required item is resolved, and if someone unchecks a required item later on the same bistro business day, to automatically reopen back to `open` (or `overdue`) while keeping prior business days' completed runs locked read-only, so that accidental taps are fixable during the shift without allowing retroactive tampering.
29. As a **Manager** or **Admin**, I want every item state change, measurement edit, uncheck, `N/A`, and photo add/remove recorded in an append-only item audit log showing `Staff Member`, optional `Station`, previous and new state/value, reason/note, and timestamp—and viewable in an expandable **Item Audit Log** on the run detail screen—so that shift accountability is completely transparent.

## Implementation Decisions

- **Strict RBAC & Individual Session Boundaries (per ADR-0002):**
  - **Staff Member** CRUD (create, update, password reset, PIN set/reset, deactivate, reactivate), **Station** edit/pairing-code/revoke, and **Checklist Template** CRUD (create, update, deactivate, reactivate) require an individual authenticated `Admin` session and reject `Station` tokens.
  - `Manager` receives read-only access to **Staff Members**, **Stations**, and **Checklist Templates**, plus full operational access to **Checklist Runs** (view all runs across any date, start ad-hoc runs, update items, inspect audit logs).
  - Non-manager operational **Staff Members** see runs matching their assigned **Roles**. Paired **Station** tokens can read (`GET`) runs matching that **Station** (`default_station_id` match or view-role match: `kitchen` → `Cook`, `packaging` → `Packager`) and active templates for ad-hoc starts, while every **Checklist Run** mutation (`POST` ad-hoc run, `PATCH` item, `POST`/`DELETE` item photo) requires `requireActingStaff` (`IndividualPrincipal` or `StationPrincipal` + verified PIN attribution token) and verifies that the acting **Staff Member** holds at least one of the run's/template's `assigned_roles` (or `Admin`/`Manager`).
- **Staff Member Credential & Session Invariants:**
  - `Cook` and `Packager` **Staff Members** may be created with PIN-only credentials (nullable email and password hash); any **Staff Member** assigned `Admin`, `Manager`, or `Driver` must have a unique (case-insensitive) email and password hash.
  - 4-digit PINs are hashed per **Staff Member** with no global uniqueness constraint.
  - Deactivating a **Staff Member**, resetting their password, or modifying their **Roles** immediately revokes all of their active refresh tokens in PostgreSQL and drops any open individual WebSocket connections via the real-time hub.
  - Self-deactivation and deactivating or removing the `Admin` **Role** from the last active `Admin` are rejected with structured conflict errors.
- **Station Edit & Re-Pairing:**
  - **Stations** remain soft-revoked (never hard-deleted) to preserve audit foreign keys.
  - **Admins** can update a **Station**'s name, default view, and idle timeout, and can generate a new single-use pairing code for a revoked **Station**; consuming that pairing code issues a new device token and clears the revoked timestamp.
- **Checklist Data Model & Multi-Photo Standard:**
  - Forward SQL migration adds `checklist_templates`, `checklist_template_roles`, `checklist_template_items`, `checklist_runs`, `checklist_run_items`, `checklist_run_item_photos`, and `checklist_item_events`.
  - **Template Versioning & Snapshotting:** Editing a template replaces its metadata, assigned roles, and ordered items in a transaction and increments `version` in place. Creating a **Checklist Run** snapshots template metadata, `version`, `assigned_roles`, `default_station_id`, and all item definitions into `checklist_runs` and `checklist_run_items` so later template edits never alter existing runs.
  - **1..N Photo Attachments:** `checklist_run_item_photos` links `checklist_run_items` to `media_objects` (ordered by attachment timestamp, capped at 10 photos per item, validating that referenced media is an image and that the item's `photo_requirement` is `optional` or `required`). This 1..N join-table pattern establishes the cross-cutting multi-photo standard reused in Sprint 3 (**Condition Reports**) and Phase 2 (**Corrective Actions**).
  - **Append-Only Audit Log:** Every item state transition (`state_changed`) and photo link mutation (`photo_added`, `photo_removed`) appends an immutable row to `checklist_item_events` recording `previous_state`, `new_state`, previous/new measurement values, optional `media_object_id`, `reason`, `note`, acting `staff_member_id`, optional `station_id`, and UTC `occurred_at`.
- **Bistro-Timezone Scheduling & Overdue Engine:**
  - All timestamps are persisted in UTC (`TIMESTAMPTZ`), while scheduled business dates, weekdays, and same-day `[open_time, due_time)` windows are evaluated in PostgreSQL against the single configured IANA timezone in `bistro_settings` using the injected server clock.
  - Scheduled run creation is guarded by a unique partial index on `(template_id, scheduled_date)` for scheduled runs so generation is strictly idempotent.
  - Both a 60-second periodic background scheduler in the API process and idempotent read-time catch-up on today's run queries trigger scheduled generation and `open` → `overdue` transitions.
  - Mid-day creation or reactivation of a scheduled template generates today's run immediately when current bistro time is within `[open_time, due_time)`, and defers until the next scheduled day when already past `due_time`.
- **Collaborative State Transitions & Real-Time Events:**
  - Item updates use item-level last-write-wins inside a transaction locking the run and item rows.
  - Measurement bounds support optional one-sided (`min_value` only or `max_value` only) or two-sided (`min_value <= max_value`) checks; out-of-range readings save as `measured` with `is_out_of_range = true` and publish an `alert.measurement_out_of_range` event on the `alerts` WebSocket topic.
  - `not_applicable` requires a non-empty `reason`; resetting to `pending` (unchecking) allows an optional `reason`; `note` is always optional.
  - Required-photo items block `checked`/`measured` if 0 photos are attached, and block removing the final photo while in `checked`/`measured` state; `not_applicable` bypasses the photo requirement.
  - Resolving the final required item auto-transitions the run to `completed` (or `completed_late` if past `due_at` / already `overdue`). Unchecking a required item on the current bistro business day reopens the run to `open` (before `due_at`) or `overdue` (at/after `due_at`). Completed runs from prior bistro business days reject mutations with `checklist_run_locked`.
  - Run creation, overdue transitions, item updates, and photo attachments/removals broadcast typed event envelopes on the `checklists` WebSocket topic.
- **Shared Contracts & Flutter UI Architecture:**
  - Shared DTOs, enums, wire error codes, validation helpers, event type constants, and typed `KitchenHeroTransport` methods live in the shared contracts package so both API and Flutter stay strongly typed.
  - All operational sections (`Kitchen`, `Packaging`, `Driver`, `Manager/Admin`) and both `Station` views (`Kitchen`, `Packaging`) subscribe to the `checklists` WebSocket topic.
  - The `Manager/Admin` section of the adaptive shell hosts four sub-tabs: **Checklists** (live runs + date selector defaulting to Today + ad-hoc start + audit log), **Templates**, **Staff**, and **Stations** (read-only for `Manager`, full CRUD for `Admin`).
  - The `Kitchen` and `Packaging` sections and paired `Station` tablets render the live **Checklists** board with glove-friendly (`>= 56px`) touch targets, multi-photo upload/preview galleries wired through the existing media pipeline, out-of-range highlights, and expandable **Item Audit Log** panels. In **Station** neutral mode, the live read-only board sits alongside the tap-avatar switcher and triggers PIN entry when a **Staff Member** attempts an interactive action.

## Testing Decisions

- **What makes a good test:** Assert caller-visible HTTP status codes, JSON envelopes, RBAC rejections, real-time WebSocket broadcasts, PostgreSQL/MinIO persistence semantics, and rendered Flutter user journeys—never internal private helpers, SQL query shapes, or widget tree implementation details.
- **Prior art & canonical seams:** Reuse Sprint 0's two established testing seams without introducing new mocks:
  - **Seam 1 — Backend HTTP & WebSocket API Boundary (real PostgreSQL + real MinIO):** Boot real Dart Frog route handlers wired to migrated PostgreSQL and MinIO via the existing backend test harness with `MutableClock` and per-test `resetState()`. Covers:
    - Staff Admin CRUD (PIN-only vs email+password creation, duplicate email conflict, role change & password reset revoking refresh tokens and dropping live WebSockets, PIN reset without global uniqueness, deactivation hiding from Station roster + reactivation, self-deactivation and last-Admin guards, Manager read-only, Station token rejection).
    - Station edit and re-pairing of a revoked Station.
    - Checklist Template CRUD, version increment, snapshot isolation on existing runs, one-sided and two-sided measurement bounds validation, checkbox field rejection, deactivation/reactivation.
    - Bistro-timezone scheduling (`daily`, `weekdays`, `weekly`), idempotency across repeated ticks/reads, mid-day creation inside vs past `[open_time, due_time)`, `overdue` sweep + `checklists` WebSocket event, ad-hoc runs (multiple/day, optional `due_at`), role and Station visibility filtering.
    - Collaborative item updates (individual + Station+PIN, unattributed Station rejection, role mismatch rejection, out-of-range measurement flag + `alerts` WebSocket event, `N/A` reason enforcement, auto-completion & same-day reopening, prior-day lock, append-only audit log, and 1..N photo attach/remove with cap 10 and required-photo guards).
    - Automatic route-table parity verification between route files and the Seam 1 test harness.
  - **Seam 2 — Flutter App Shell at the Transport Boundary:** Pump the real Flutter app shell wired to the in-memory `KitchenHeroTransport` fake and `FakeAsync` clock. Covers:
    - `Admin` Staff & Station management flows (creating PIN-only and email staff, editing roles, resetting PIN, deactivating/reactivating, editing and re-pairing a Station) and `Manager` read-only enforcement across Staff, Stations, and Templates tabs.
    - `Admin` Checklist Template Builder flow (scheduled template with checkbox, measurement bounds, required photo, edit version bump, archive/reactivate).
    - End-to-end collaborative Checklist flow on a paired `Station` tablet: neutral-mode read-only preview prompting avatar + PIN on tap, two **Staff Members** switching via `"Acting as"` banner, checking & logging an out-of-range temperature (showing warning highlight), attaching 2 photos to a required-photo item, unchecking an item, inspecting the expandable **Item Audit Log**, live WebSocket board updates without manual refresh, and `Manager` date browsing of prior-day read-only runs.
  - **Shared contracts unit tests:** Pure Dart JSON round-trips and validation helper tests for all Staff and Checklist DTOs, enums, and event constants.

## Out of Scope

- **Sprint 2–4 operational modules:** `Menu Items`, `Pack Rules`, `Catering Orders`, `Pack Lists`, `Variances`, `Handoff`, `Vehicles`, `Trips`, `Trip Stops`, `Condition Reports`, Manager Live Operations Dashboard, cross-range history filters, and CSV exports.
- **Cross-midnight checklist schedules:** Sprint 1 supports same-day windows (`open_time < due_time`) in the bistro's local timezone.
- **Offline persistent write-queue:** Hardened local write-queue and reconnect replay live in Sprint 4.
- **Outbound email / self-service password reset links:** `Admin` resets passwords and PINs directly in Phase 1.
- **Phase 2 modules:** `Equipment` & self-training, `Shift Schedule`, `Corrective Action`, Cook Recipes, and native OS push notifications.

## Further Notes

- **Cross-cutting 1..N photo rule:** Any feature requiring or allowing photo uploads across Sprints 1–4 and Phase 2 (Checklist Run Items, Condition Reports, Corrective Actions) supports **multiple photos (`0..N` / `1..N`)** via a dedicated join table rather than a single `photo_media_id` column.
- **Canonical terminology:** All identifiers, payloads, UI labels, and tests follow `GLOSSARY.md` (`Staff Member`, `Role`, `Station`, `Checklist Template`, `Checklist Run` — never *user*, *worker*, *employee*, *master checklist*, or *sheet*).
- **Sprint 1 Demo / Exit Criteria:** Two **Staff Members** on one or two tablets collaboratively complete an Opening **Checklist Run** in real time via PIN switching—including logging an out-of-range temperature and attaching multiple photos to a required-photo item; unchecking an item is audited and visible in the **Item Audit Log**; an uncompleted scheduled run flips to `Overdue` at due time and updates live on Manager Web.
