# 02: Individual Staff Login, Token Rotation & Role-Gated Adaptive Shell

**What to build:** End-to-end individual **Staff Member** authentication, role-based access control, and the responsive Flutter navigation shell across Web, Tablet, and Mobile. A fresh environment seeds the five canonical **Roles** (`Admin`, `Manager`, `Cook`, `Packager`, `Driver`) and an initial **Admin** **Staff Member** from environment bootstrap credentials. **Staff Members** with individual accounts can sign in with email and password, stay signed in seamlessly via short-lived JWT access tokens and server-side rotating refresh tokens, sign out cleanly, and navigate a responsive shell tailored to all of their assigned **Roles** (`Kitchen`, `Packaging`, `Driver`, `Manager/Admin`) with seamless multi-role switching.

**Blocked by:** 01 (Workspace, Local Stack & Health Tracer Bullet)

**Status:** done

- [x] Migrations create `staff_members`, `roles`, `staff_member_roles`, and `refresh_tokens`, and startup bootstrap idempotently seeds the five canonical **Roles** (`Admin`, `Manager`, `Cook`, `Packager`, `Driver`) and an initial active **Admin** **Staff Member** from environment credentials.
- [x] A **Staff Member** can sign in with valid email and salted/hashed password (Argon2id or bcrypt) to receive a short-lived signed JWT access token (carrying `staffMemberId` and all assigned **Roles**) and an opaque rotating refresh token stored hashed server-side; invalid credentials return clear structured errors without leaking whether the email exists.
- [x] Calling token refresh rotates the refresh token and invalidates the prior token; presenting an already-rotated refresh token revokes the entire token family; signing out revokes the current refresh token and clears local session storage.
- [x] Deactivating a **Staff Member** immediately causes token refresh and authenticated requests to be rejected while preserving the **Staff Member** record for historical audit trails.
- [x] RBAC middleware attaches the authenticated principal and enforces role-gated endpoints, including strict individual-session enforcement for privileged `Admin` and `Manager` endpoints.
- [x] The Flutter app provides an individual login screen with clear invalid-credential and expired-session feedback, persists sessions across reloads, and renders an adaptive shell (Web sidebar, Tablet rail/top bar, Mobile bottom navigation) showing only the placeholder operational views (`Kitchen`, `Packaging`, `Driver`, `Manager/Admin`) matching the signed-in **Staff Member**'s **Roles** with seamless switching for multi-role staff.
- [x] Seam 1 backend tests (using injectable clock for access/refresh expiry) and Seam 2 Flutter flow tests verify login, refresh rotation, reuse revocation, logout, deactivated rejection, and multi-role adaptive navigation across Web, Tablet, and Mobile viewports.
