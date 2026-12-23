# 03: In-App WebSocket Alert Banners & Device-Local Audible Chime

**What to build:** Surface high-priority real-time WebSocket events as ephemeral, role-filtered, dismissible in-app alert banners across active workspaces, paired with a device-local toggleable audible chime so busy Kitchen and Packaging **Stations** catch urgent escalations immediately without interrupting service or building a separate notification inbox.

**Blocked by:** 01: Prefactor Manager/Admin 10-Tab Shell (Dashboard & History Slots) and Sprint 4 Transport/Device Seams

**Status:** ready-for-agent

- [ ] Implement a shell-level ephemeral alert banner controller subscribed to real-time WebSocket events, rendering a capped, dismissible banner stack at the top of the app shell without obscuring primary operational actions.
- [ ] Filter displayed alert banners by active workspace **Role**:
  - Kitchen / Packaging (**Station** or individual Cook/Packager): mid-flight **Catering Order** edits, Kitchen delay ETAs, Cold/Hot ready signals, overdue **Checklist Runs**, and out-of-range checklist measurements.
  - Manager / Admin: all operational escalations including new **Variances**, new **Condition Reports**, `out_of_service` **Vehicles**, overdue **Checklist Runs**, out-of-range measurements, Kitchen delays, and mid-flight order edits.
  - Driver: **Trip** and **Vehicle** events relevant to dispatch (newly assigned **Trips**, `out_of_service` **Vehicle** alerts).
- [ ] Add a device-local audible chime toggle in the app shell persisted locally via `shared_preferences`, defaulting to **ON** for **Station** tablet sessions and **OFF** for individual logins (Manager Web / Driver Mobile).
- [ ] Bundle a short chime audio asset and implement the default `ChimePlayer` with a 2-second debounce, triggering only on high-priority alert events (never on routine item checkoffs) and silently ignoring Web browser autoplay rejections before the first user interaction.
- [ ] Add Seam 2 Flutter app shell tests using a fake `ChimePlayer` verifying role-based banner filtering, manual dismissal, high-priority chime triggering, 2-second debounce, routine event exclusion, device-local default states (**Station** ON vs. individual OFF), and Web autoplay error tolerance.
