# 04: Filterable History Tables & Server-Generated CSV Exports

**What to build:** Give **Managers** and **Admins** a **History** tab with three filterable, paginated operational tables (**Checklists**, **Trips & Mileage**, and **Fulfillment & Variances**) and one-click server-generated CSV downloads so historical compliance, mileage, and fulfillment records can be audited and exported cleanly.

**Blocked by:** 01: Prefactor Manager/Admin 10-Tab Shell (Dashboard & History Slots) and Sprint 4 Transport/Device Seams

**Status:** ready-for-agent

- [ ] Define immutable shared DTOs for paginated **History** responses (`items`, `page`, `pageSize`, `totalCount`, `hasNextPage`) and filter models across **Checklists**, **Trips & Mileage**, and **Fulfillment & Variances**, with pure-Dart JSON round-trip unit tests.
- [ ] Implement filtered, paginated History REST endpoints (requiring `Manager` or `Admin` individual login; rejecting **Station** tokens and other **Roles**, defaulting to the last 30 days in bistro local time, 50 rows/page default, max 100):
  - **Checklists** (`/api/v1/history/checklists`): filter by date range, **Checklist Template**, and status (`open`, `completed`, `completed_late`, `overdue`); return date, template title, status, due time, completed time, lateness, item completion ratio, contributing **Staff Members**, and out-of-range count.
  - **Trips & Mileage** (`/api/v1/history/trips`): filter by date range, **Vehicle**, **Driver**, **Trip Purpose**, and stage (`parked`, `force_closed`, `cancelled`); return date, **Vehicle**, **Driver**, **Trip Purpose**, stage, start/end odometer (`km`), total distance (`km`), stop count, linked order numbers, condition flag count, and force-close note.
  - **Fulfillment & Variances** (`/api/v1/history/fulfillment`): filter by date range, order number/client search, status, and "Has Variances Only" toggle; return order number, client, fulfillment type, `handoff_at`, actual packed/loaded/delivered/picked-up times, on-time vs. late delta, and **Variance** summary.
- [ ] Implement server-generated RFC 4180 UTF-8 CSV export endpoints matching all three History filter sets:
  - Export the full filtered result set (not just the current page) with `Content-Disposition: attachment` and bistro-local formatted timestamps.
  - Apply spreadsheet formula-injection escaping (prefixing cells starting with `=`, `+`, `-`, `@` with `'`).
  - Enforce a 5,000-row safety cap per export, returning `422 Unprocessable Entity` with a clear message asking to narrow the date range when exceeded.
- [ ] Implement the **History** tab in the `Manager/Admin` workspace with sub-view switcher (**Checklists**, **Trips & Mileage**, **Fulfillment & Variances**), date-range and domain filter bars, 50-row paginated tables with total counts, and a one-click **Export CSV** action (handling download cleanly across Web and native/desktop and surfacing `422` cap errors clearly).
- [ ] Add Seam 1 API integration tests (all three endpoints, filters, pagination, RFC 4180 + formula-injection CSV escaping, bistro-timezone formatting, 5,000-row cap `422`, RBAC/**Station** rejection, route parity) and Seam 2 Flutter app shell tests (sub-view navigation, filtering, pagination, and CSV export flow).
