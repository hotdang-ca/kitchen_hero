# 06: Manager Trip Monitoring & Force-Close Reconciliation

**What to build:** Complete the `Manager/Admin` **Trips** tab with live WebSocket monitoring of all `assigned`, active, and recently completed **Trips**, plus the **Force-Close / Reconciliation** workflow so **Managers** can safely close forgotten unparked **Trips** without leaving **Vehicles** stuck `in_transit` or **Catering Orders** stranded in `loaded`.

**Blocked by:** 05 (Driver Loaded Handoff & Multi-Stop Delivery Trip Progression)

**Status:** ready-for-agent

- [ ] Implement the `Manager`/`Admin` **Trip** Force-Close endpoint (rejecting `Station` tokens and non-active **Trips**): requires non-empty `force_close_note`, accepts optional `end_odometer >= trip.last_recorded_odometer` (updating `vehicle.current_odometer` when provided), and requires an explicit disposition (`mark_delivered` vs. `return_to_packed`) for every non-completed **Trip Stop** on delivery **Trips**.
- [ ] Enforce Force-Close transactional state updates: for `mark_delivered` stops, mark the stop `completed` and transition its `loaded` **Catering Orders** to `delivered`; for `return_to_packed` stops, mark the stop `skipped` and transition its `loaded` **Catering Orders** back to `packed` (releasing them for re-dispatch on a future **Trip**). Mark the **Trip** `force_closed`, release `vehicle.status` to `parked` (preserving `out_of_service` if locked), and broadcast `trip.force_closed`, `vehicle.updated`, and order updates across `trips`, `orders`, and `packaging`.
- [ ] Complete the `Manager/Admin` **Trips** tab UI with live WebSocket updates (`trips` and `orders` topics): filterable views of `assigned`, active (`en_route`, `on_non_delivery_trip`, `returning`), and recently completed (`parked`, `force_closed`, `cancelled`) **Trips** showing **Vehicle**, **Driver**, stage, stop progress, and latest odometer, plus the **Force-Close** dialog with required audit note, optional closing odometer, and per-stop disposition selector (with a quick bulk default).
- [ ] Add Seam 1 backend tests (verifying `mark_delivered`, `return_to_packed` re-dispatchability, monotonic closing odometer validation, `out_of_service` preservation, RBAC, and route-table parity) and Seam 2 Flutter tests verifying live Manager **Trips** monitoring and Force-Close reconciliation end-to-end.
