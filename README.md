# Kitchen Hero

> **Status: Active Work in Progress** — This repository is under active development. Setup and deployment instructions will be added once Phase 1 stabilizes.

**Kitchen Hero** is a cross-platform operational platform for restaurant and catering teams—designed around an actual, real-world, catering-heavy bistro—to improve **accuracy, accountability, cross-role visibility, and profitability**.

Rather than replacing existing POS or accounting tools, Kitchen Hero acts as an **operational overlay** ([ADR-0001](docs/adr/0001-external-invoicing-boundary.md)) that connects Kitchen, Packaging, Drivers, and Managers around the daily work that paper checklists and raw invoices miss.

---

## Why Kitchen Hero?

High-volume catering and bistro operations lose margin in the gaps between roles:

- **Paper checklists go unused**, leaving managers without visibility into opening, prep, cleaning, or closing completion.
- **Invoices don't tell Packagers everything that goes in the box**—menu items expand into sides, utensils, weight-measured cutlery sets, temperature-zone requirements (Dry / Cold / Hot), and dietary or allergen callouts. A single missed component leads to customer refunds and wasted food.
- **Mid-flight order edits** create silent drift between what the kitchen is cooking and what packaging is assembling.
- **Delivery handoffs and fleet trips** lack consistent container-count sign-offs, odometer logs, stage visibility, and vehicle condition reporting.

Kitchen Hero is designed for real kitchen ergonomics: shared counter tablets stay paired to a physical **Station** with fast **tap-avatar + 4-digit PIN** attribution and glove-friendly touch targets (`>= 56px`), while Managers on Web and Drivers on Mobile use individual authenticated sessions ([ADR-0002](docs/adr/0002-station-pin-shared-devices.md)).

---

## Current Scope & Progress

Development is organized into incremental, vertically sliced sprints tracked under [`docs/specs/`](docs/specs/):

- **Sprint 0 — Foundation (Implemented):** Single Dart workspace, Dart Frog HTTP/WebSocket API, PostgreSQL migrations, S3-compatible media storage, self-hosted authentication (JWT + rotating refresh tokens, Station device pairing, 4-digit PIN attribution), role-based access control, and an adaptive Material 3 Flutter shell.
- **Sprint 1 — Collaborative Checklists (Implemented):** Reusable `Checklist Templates`, scheduled and ad-hoc `Checklist Runs`, multi-staff item-level attribution, append-only audit trails, and photo attachments.
- **Sprint 2 — Catering & Packaging (Implemented):** `Menu Item` catalog, formula-driven `Pack Rules` (fixed, per-unit, ratio, and weight-per-unit across Dry/Cold/Hot zones and advance vs. day-of prep), `Catering Order` entry with invoice PDF attachment, automatic `Pack List` generation, mid-flight order edit diffing, Kitchen Catering Queue with Cold/Hot readiness signals, and a Packaging Board with structured label instructions and `Variance` tracking (`Shorted`, `Substituted`, `Waived`).
- **Sprint 3 — Delivery, Handoff & Fleet (Implemented):** Two-sided Packager-to-Driver and client pick-up `Handoffs`, `Vehicle` `Trips` with multi-stop tracking, monotonic odometer validation, `Condition Reports` with safety lockout, and Manager Force-Close reconciliation.
- **Sprint 4 — Operations Dashboard, Exports & Hardening (Implemented):** Manager Live Operations Dashboard with inline resolution, role-filtered WebSocket alert banners & device-local audible chime, filterable History tables & RFC 4180 CSV exports, offline local write-queue with server-side idempotency & conflict/PIN recovery ([ADR-0004](docs/adr/0004-lightweight-offline-write-queue-and-idempotency.md)), real file/photo pickers with client-side image compression & upload progress UI, idempotent pilot seed CLI (`make seed-pilot`), full-day E2E smoke suite (`make smoke`), [pilot walkthrough guide](docs/pilot-walkthrough.md), and [production deployment guide](docs/deployment-guide.md).
- **Phase 2 — Planned:** Equipment condition & guided self-training, `Shift Schedules`, `Corrective Actions`, Cook recipes, and automated invoice parsing.

---

## Architecture & Technologies

Kitchen Hero is built as a **single Dart workspace** ([ADR-0003](docs/adr/0003-dart-frog-postgresql-workspace.md)) so domain contracts, validation rules, and calculations are written once and shared across client and server:

```text
packages/shared   Pure Dart domain contracts, DTOs, enums, Pack Rule calculator, Pack List differ, and typed transport interface
apps/api          Dart Frog REST (/api/v1) & WebSocket (/ws/v1) backend, PostgreSQL repositories, SQL migrations, AOT Docker build
apps/app          Flutter cross-platform client (Web, Counter Tablet, iOS, Android) with adaptive Material 3 UI
docs/             Domain ADRs, agent workflow guides, and sprint specifications
```

### Tech Stack

| Layer | Technologies |
| --- | --- |
| **Language & Workspace** | Dart 3 (pub workspace monorepo) |
| **Client** | Flutter (Web, Tablet, iOS, Android), Material 3 (`material_ui`), `flutter_secure_storage`, `web_socket_channel` |
| **Backend API** | Dart Frog, Shelf, WebSockets (`shelf_web_socket`), self-hosted JWT & `bcrypt` auth |
| **Database** | PostgreSQL 16 (forward SQL migrations, UTC `TIMESTAMPTZ`, relational audit trails) |
| **Object Storage** | S3-compatible storage (MinIO locally via Chainguard images; S3/GCS-ready in production) |
| **Containers & CI** | Docker, Docker Compose, GitHub Actions CI, AOT-compiled API container image |
| **Static Analysis & Quality** | `very_good_analysis` (`--fatal-infos`), `dart format`, Git pre-commit hooks |

### Testing Strategy

Instead of brittle unit tests coupled to mocked internals, Kitchen Hero tests at two explicit system boundaries:

- **Seam 1 (`apps/api`):** End-to-end HTTP and WebSocket tests executed through `ApiTestHarness` against real migrated PostgreSQL and real MinIO with an injectable clock.
- **Seam 2 (`apps/app`):** Flutter widget/flow tests executed through `AppTestHarness` wired to an in-memory system-boundary transport fake, asserting user-visible behavior and real Material 3 navigation widgets.

---

## AI-Assisted Development Process

Kitchen Hero is built using a disciplined, spec-driven AI-assisted engineering workflow based on **Matt Pocock's agent skills process**. Rather than ad-hoc prompting, AI agents operate inside explicit engineering guardrails:

1. **Requirements Grilling (`grilling`):** Features begin with structured Q&A sessions that surface edge cases, non-goals, and architectural trade-offs before code is written (see [`docs/specs/kitchen-hero/grill-session-qa.md`](docs/specs/kitchen-hero/grill-session-qa.md) and [`decisions.md`](docs/specs/kitchen-hero/decisions.md)).
2. **Ubiquitous Domain Language (`domain-modeling`):** Canonical business terminology is codified in [`GLOSSARY.md`](GLOSSARY.md) and major technical choices are recorded in [`docs/adr/`](docs/adr/), keeping human and agent code aligned on the exact same concepts.
3. **Grounded Specifications:** Sprint specs and tickets under [`docs/specs/`](docs/specs/) are informed by real operational discovery questionnaires across roles (Owner, Executive Chef/GM, Cooks, Packaging, and Delivery Drivers).
4. **Test-Driven, Deep-Module Implementation (`tdd` & `codebase-design`):** Vertical slices are implemented test-first against Seam 1 and Seam 2 with strict static analysis (`make check`) and Docker AOT build verification.
5. **Two-Axis Code Review (`code-review`):** Changes are reviewed along two independent axes—**Standards** (against [`CODING_STANDARDS.md`](CODING_STANDARDS.md)) and **Spec** (against the originating ticket)—and agent-authored commits are explicitly tagged `[agent]` in Git history for full traceability.
