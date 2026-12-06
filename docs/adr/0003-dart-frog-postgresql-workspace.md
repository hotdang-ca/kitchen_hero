# Dart Frog Backend, PostgreSQL, WebSockets, and Single Dart Workspace

We will build Kitchen Hero as a single Dart workspace (`packages/shared`, `apps/api`, `apps/app`) pairing Flutter with a containerized Dart Frog API, PostgreSQL, WebSockets for real-time updates, and S3-compatible object storage for photos.

## Considered Options

- **Firebase / Supabase BaaS**: Faster initial scaffolding, but pushes relational integrity (audit trails, monotonic odometers, pack-rule expansion) into NoSQL constraints or non-Dart server code.
- **Serverpod**: Batteries-included Dart framework, but introduces heavier framework lock-in and codegen conventions than needed for clean HTTP/WebSocket APIs.
- **Dart Frog + PostgreSQL + WebSockets in a single Dart workspace (chosen)**: Keeps the entire stack in Dart with strongly typed shared DTOs and validation in `packages/shared`, full relational integrity in PostgreSQL, and cloud-agnostic container deployment.

## Consequences

- Domain contracts, enums, and validation rules live once in `packages/shared` and are consumed by both `apps/app` and `apps/api`.
- The API owns schema migrations, authentication, and WebSocket fan-out directly rather than delegating them to a managed BaaS.
