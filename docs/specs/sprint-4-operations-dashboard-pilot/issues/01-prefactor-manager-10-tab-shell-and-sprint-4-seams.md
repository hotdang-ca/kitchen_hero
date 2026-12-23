# 01: Prefactor Manager/Admin 10-Tab Shell (Dashboard & History Slots) and Sprint 4 Transport/Device Seams

**What to build:** Prepare the shared transport/contract seams and the Manager/Admin Flutter shell so all subsequent Sprint 4 feature tickets (**Dashboard**, **Alert Banners & Chime**, **History & CSV Exports**, **Offline Write-Queue**, and **Real Media Pickers**) can be built in parallel without colliding on navigation wiring or transport interfaces.

**Blocked by:** None (can start immediately)

**Status:** ready-for-agent

- [ ] Expand the `Manager/Admin` workspace tab bar from 8 tabs to 10 tabs in order: **Dashboard** (new default first tab), **Orders**, **Catalog**, **Checklists**, **Templates**, **Staff**, **Stations**, **Trips**, **Fleet**, and **History** (with isolated placeholder widgets for **Dashboard** and **History**, and a clean tab-jump callback mechanism ready for **Dashboard** quick links).
- [ ] Update any existing Seam 2 Flutter app shell tests that implicitly assumed **Orders** was tab index `0` so all existing tests pass cleanly with **Dashboard** as the default first tab.
- [ ] Extend `KitchenHeroTransport` (and its HTTP and in-memory test implementations) with optional `idempotencyKey` support on queueable high-frequency operational mutations (`Checklist Run` item updates, `Pack Item` completions & `Variances`, Kitchen readiness/delay signals, and `Trip`/`Trip Stop` stage & odometer submissions) and an optional `onProgress(double fraction)` callback on `uploadMedia`, preserving full backward compatibility for existing callers.
- [ ] Introduce thin, injectable platform seams for Sprint 4 device boundaries: `ChimePlayer` (for audible alert playback) and `OfflineQueueStore` (for persistent JSON mutation storage), wired with safe defaults and injectable test fakes in the Flutter app test harness.
- [ ] Verify all existing static checks, shared tests, API tests, and Flutter app tests pass with zero regressions (`make check-static` and `make test-app`).
