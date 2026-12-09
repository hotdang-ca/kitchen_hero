# 01: Prefactor — Manager/Admin 4-Tab Shell, Checklists Realtime Topic & Shared Constants

**What to build:** Establish the shared workspace seams that unblock parallel implementation of Sprint 1 features without shell or contract conflicts. Replace the single `Manager/Admin` view in the adaptive Flutter shell with a four-tab workspace (**Checklists**, **Templates**, **Staff**, **Stations**), each backed by an isolated tab widget so downstream tickets replace only their own pane cleanly. Allow **Managers** read-only access to the **Stations** list both on the API and in the **Stations** tab while keeping mutations `Admin`-only, subscribe `Packaging` and `Driver` individual sessions as well as `Packaging` **Stations** to the `checklists` real-time WebSocket topic, and introduce Sprint 1 error codes and real-time event type constants in the shared contracts package.

**Blocked by:** None (can start immediately)

**Status:** ready-for-agent

- [ ] The `Manager/Admin` section of the adaptive Flutter shell displays four navigable sub-tabs (**Checklists**, **Templates**, **Staff**, **Stations**), with each tab isolated in its own dedicated widget so downstream tickets do not conflict on shell wiring.
- [ ] The **Stations** listing endpoint accepts both `Admin` and `Manager` individual sessions (rejecting **Station** tokens and non-manager roles), while **Station** creation, pairing-code generation, and revocation remain strictly `Admin`-only.
- [ ] The **Stations** tab renders full management actions for an `Admin` and a clean read-only view (hiding creation, pairing-code, and revoke controls) for a `Manager`.
- [ ] Individual sessions with `Packaging` or `Driver` access and paired `Packaging` **Stations** automatically subscribe to the `checklists` WebSocket topic alongside their existing topics.
- [ ] Shared contracts define and test the Sprint 1 wire error codes (`email_already_in_use`, `cannot_deactivate_self`, `last_admin_required`, `template_inactive`, `checklist_run_locked`, `photo_required`, `photo_limit_exceeded`, `conflict`) and real-time event type constants (`checklist.run_created`, `checklist.run_updated`, `checklist.run_overdue`, `checklist.item_updated`, `alert.measurement_out_of_range`) without adding unimplemented transport stubs.
- [ ] Seam 1 backend tests (`Manager` read-only stations access and `Admin`-only mutation rejection), Seam 2 Flutter flow tests (4-tab navigation, `Manager` read-only **Stations** tab, `checklists` topic subscriptions), and shared unit tests pass cleanly.
