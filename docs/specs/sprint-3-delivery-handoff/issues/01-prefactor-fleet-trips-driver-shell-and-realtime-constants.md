# 01: Prefactor Manager/Admin Fleet & Trips Tabs, Driver Shell Slot, and Sprint 3 Realtime Constants

**What to build:** Prepare the shared contracts and Flutter app shell so all subsequent Sprint 3 feature tickets can evolve **Vehicles**, **Condition Reports**, **Handoffs**, and **Trips** independently without colliding on navigation, WebSocket event constants, or Driver shell wiring.

**Blocked by:** None (can start immediately)

**Status:** ready-for-agent

- [ ] Expand the `Manager/Admin` workspace tab bar from 6 tabs to 8 tabs by adding isolated **Trips** and **Fleet** tab slots alongside **Orders**, **Catalog**, **Checklists**, **Templates**, **Staff**, and **Stations**, keeping all existing 6 tabs and their tests intact.
- [ ] Extract a clean, isolated **Driver** workspace widget mounted inside the adaptive shell for individual-login `Driver` **Staff Members** (replacing the inline placeholder), and ensure relevant `Manager/Admin`, `Packaging`, and `Driver` views subscribe to the `trips` WebSocket topic alongside `orders`, `packaging`, and `alerts`.
- [ ] Add Sprint 3 canonical `RealtimeEventTypes` constants to the shared realtime contracts (`vehicle.updated`, `condition_report.created`, `condition_report.updated`, `handoff.recorded`, `trip.created`, `trip.updated`, `trip.started`, `trip.stop_updated`, `trip.parked`, `trip.force_closed`, `trip.cancelled`, `alert.condition_report_created`, `alert.vehicle_out_of_service`) with pure-Dart unit tests.
- [ ] Verify existing Seam 2 Flutter app shell tests and shared contract unit tests pass with zero regressions (`make check-static` and `make test-app`).
