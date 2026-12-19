# 03: Client Picked Up Handoff, Unified Handoff Variances & Post-Handoff Order Lock

**What to build:** Introduce first-class **Handoff** records and unify **Variances** across both **Pack Items** and **Handoffs**, deliver the end-to-end client **Picked Up** **Handoff** workflow on the **Packaging Board** (`Station` + PIN) and **Manager Orders** tab, and freeze **Catering Order** edits and cancellations once an order reaches `loaded`, `delivered`, or `picked_up`.

**Blocked by:** 01 (Prefactor Manager/Admin Fleet & Trips Tabs, Driver Shell Slot, and Sprint 3 Realtime Constants)

**Status:** ready-for-agent

- [ ] Add forward SQL migration creating `handoffs` (`catering_order_id`, nullable `trip_id`, `handoff_type` in `driver_load` | `client_pickup`, `expected_container_count`, `actual_container_count`, `recipient_name`, `note`, `staff_member_id`, nullable `station_id`, `occurred_at`) and altering `variances` so `pack_item_id` is nullable, `handoff_id` is added, and an exclusive-XOR constraint requires exactly one of `pack_item_id` or `handoff_id`.
- [ ] Update shared **Handoff** and **Variance** contracts (exposing variance scope and optional `packItemId` / `handoffId`) with pure-Dart JSON round-trip and validation unit tests.
- [ ] Implement the client **Picked Up** **Handoff** API endpoint on `packed` pick-up **Catering Orders** (`fulfillment_type == 'pickup'`), authorized for `Packager`, `Manager`, and `Admin` via individual login or attributed `Station` + PIN (rejecting unattributed `Station` sessions). Records the `handoffs` row (`client_pickup`), transitions the order to `picked_up`, appends an order event, and broadcasts `handoff.recorded` on `orders` and `packaging`.
- [ ] Update existing **Catering Order** edit and cancellation handlers to reject (`409 Conflict`) any modification when `status IN ('loaded', 'delivered', 'picked_up')`.
- [ ] Update Manager **Orders** and **Packaging Board** UI: expose a **Mark Picked Up** action (with optional recipient name and note) on `packed` pick-up orders (requiring PIN attribution on `Station` tablets), and render both **Pack Item** and **Handoff** **Variances** plus recorded **Handoff** details in the Manager **Orders** view.
- [ ] Add Seam 1 backend tests (including XOR constraint, `Station` + PIN attribution, `409 Conflict` edit/cancel freeze, and route-table parity) and Seam 2 Flutter tests covering client **Picked Up** from both the Packaging Board and Manager Orders tab.
