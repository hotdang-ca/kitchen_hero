# 07: Pilot Seed CLI, Full-Day E2E Smoke Suite, Human Walkthrough & Production Deployment Guide

**What to build:** Deliver everything The Restaurant needs to launch and verify a live pilot: a clean idempotent pilot seed CLI (with no real **Staff Member** credentials in git), an automated full-day end-to-end smoke suite against live Docker Compose (`make smoke`), a companion human walkthrough guide covering the exact same simulated catering day, and a single-host production container deployment guide.

**Blocked by:** 02: Manager Live Operations Dashboard (Aggregated API, Inline Resolution & Live Refresh), 03: In-App WebSocket Alert Banners & Device-Local Audible Chime, 04: Filterable History Tables & Server-Generated CSV Exports, 05: Offline Local Write-Queue, Server-Side Idempotency Keys & Conflict/PIN Recovery, 06: Real File & Photo Pickers, Pure-Dart Image Compression & Upload Progress UI

**Status:** ready-for-agent

- [ ] Build a standalone idempotent `seed_pilot` CLI (separate from `seed_dev`) with a Makefile target (`make seed-pilot`) that runs migrations, ensures bistro settings and bootstrap **Admin**, and idempotently seeds starter **Stations** (*Main Kitchen*, *Packaging Station*), starter **Checklist Templates** (Opening, Mid-Day Temp Log, Closing), starter **Menu Items** & **Pack Rules**, and an initial **Vehicle**—with zero real **Staff Member** passwords or PINs committed in git.
- [ ] Add a Seam 1 integration test verifying `seed_pilot` creates expected starter records cleanly and is strictly idempotent when run repeatedly against PostgreSQL.
- [ ] Build an automated end-to-end full-day smoke test (`make smoke`) targeting the live Docker Compose stack (`postgres`, `minio`, compiled `api`) that walks through a complete simulated catering day over real HTTP and WebSockets:
  - Pilot seed + **Admin** bootstrap login + **Station** pairing & PIN verification
  - Collaborative **Checklist Run** execution (including out-of-range measurement)
  - **Catering Order** creation, Advance Prep **Pack Item** completion, mid-flight order edit diffing, Kitchen Ready signal, and Packaging `Packed` with container count
  - **Driver** `Loaded` **Handoff**, 2-stop delivery **Trip** with monotonic odometer readings and `Parked` end condition check (plus a **Condition Report** resolution and a **Variance** resolution)
  - Manager **Dashboard** verification and **History** CSV exports (**Checklists**, **Trips & Mileage**, **Fulfillment & Variances**)
- [ ] Write a companion human walkthrough guide in `docs/` that mirrors the exact same simulated catering day step-by-step through the Flutter UI so testers, managers, and pilot stakeholders can run the identical scenario manually.
- [ ] Write a production container deployment guide in `docs/` targeting single-host Docker Compose with a Caddy TLS reverse proxy, Flutter Web static serving, required production environment variables, PostgreSQL backup/restore commands, and MinIO vs. S3/GCS object storage configuration.
- [ ] Run full repository verification (`make check`, `make build-docker-api`, and `make smoke`) and confirm everything passes green.
