# 02: Manager Live Operations Dashboard (Aggregated API, Inline Resolution & Live Refresh)

**What to build:** Give **Managers** and **Admins** a single live **Dashboard** as their default landing tab, backed by an aggregated API snapshot refreshed over WebSockets, so they can monitor today's **Checklist Runs**, **Catering Order** pipeline, **Vehicles** & live **Trips**, and resolve open **Variances** and **Condition Reports** inline without tab-hopping.

**Blocked by:** 01: Prefactor Manager/Admin 10-Tab Shell (Dashboard & History Slots) and Sprint 4 Transport/Device Seams

**Status:** ready-for-agent

- [ ] Add targeted PostgreSQL performance indexes (forward SQL migration) supporting fast today-window aggregation and unresolved attention-queue queries across `checklist_runs`, `catering_orders`, `trips`, `variances`, and `condition_reports`.
- [ ] Define immutable shared DTOs for the Operations Dashboard snapshot (checklist summary + carryover overdue runs, today's catering pipeline buckets + Tomorrow Advance Prep count, active **Vehicles** with embedded live **Trip** summary, and unified open/acknowledged attention items for **Variances** and **Condition Reports**) with pure-Dart JSON round-trip unit tests.
- [ ] Implement `GET /api/v1/operations/dashboard` (requiring `Manager` or `Admin` individual login; rejecting **Station** tokens and other **Roles**):
  - Evaluates "today" and "tomorrow" against the bistro's configured IANA timezone.
  - Includes today's **Checklist Runs** plus any still-uncompleted `overdue` **Checklist Runs** carried over from earlier days.
  - Groups today's **Catering Orders** into **Prepping** (`scheduled` + `in_prep`), **Packed**, **Loaded**, and **Completed** (`delivered` + `picked_up`), includes a secondary `cancelled` count, and returns a **Tomorrow Advance Prep** count.
  - Returns all active **Vehicles** with status (`parked`, `in_transit`, `out_of_service`), current odometer (`km`), and active **Trip** summary (**Driver**, **Trip Purpose**, **Trip Stop** progress, last check-in timestamp).
  - Returns all `open` and `acknowledged` **Variances** and **Condition Reports** regardless of creation date, sorted by severity/urgency first and oldest first.
- [ ] Implement the **Dashboard** tab in the `Manager/Admin` workspace:
  - Subscribes to all five WebSocket topics (`checklists`, `orders`, `packaging`, `trips`, `alerts`) and refreshes automatically on incoming domain events.
  - Supports inline **Acknowledge** and **Resolve** dialogs for open **Variances** and **Condition Reports** (preserving required resolution notes and the default-checked "Return vehicle to Parked" option when resolving the final `unsafe_do_not_use` **Condition Report**).
  - Provides quick-jump links from each section to switch directly to the **Checklists**, **Orders**, **Trips**, or **Fleet** tab.
- [ ] Add Seam 1 API integration tests (bistro-timezone scoping, carryover overdue checklists, pipeline buckets, attention sorting, RBAC/**Station** rejection, route parity) and Seam 2 Flutter app shell tests (default tab load, live WebSocket refresh, inline resolution, tab-jump navigation).
