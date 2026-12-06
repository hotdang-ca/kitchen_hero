# 03: Station Provisioning & Shared Tablet Pairing

**What to build:** End-to-end **Station** device lifecycle connecting Manager Web and shared counter tablets. An individually authenticated **Admin** can create named **Stations** (such as *Main Kitchen* or *Packaging Station*) with a default operational view and configurable idle auto-clear duration (default 60 seconds), generate a short-lived single-use pairing code, and revoke lost or replaced devices. A shared tablet enters the pairing code once to obtain a persistent revocable **Station** device token, survives app reloads without re-pairing, opens onto the neutral **Station** screen, and is strictly blocked from accessing privileged `Admin` or `Manager` API routes.

**Blocked by:** 02 (Individual Staff Login, Token Rotation & Role-Gated Adaptive Shell)

**Status:** ready-for-agent

- [ ] Migrations create `stations` storing name, default view (`kitchen` or `packaging`), configurable idle timeout in seconds (default 60), hashed pairing code + expiry, hashed device token, and active/revoked timestamps.
- [ ] An individually authenticated **Admin** can create a **Station**, list **Stations**, generate a short-lived single-use pairing code (default 15-minute expiry), and revoke a **Station**'s device token; any attempt to call these or other `Admin`/`Manager` routes with a **Station** device token is strictly rejected (`403`).
- [ ] Exchanging a valid, unexpired pairing code issues a revocable **Station** device token once and immediately invalidates the pairing code so it cannot be reused; expired or invalid codes return clear structured errors.
- [ ] Revoking a **Station**'s device token immediately invalidates subsequent API requests from that tablet.
- [ ] Manager Web includes a minimal **Station** provisioning view where an **Admin** can create a **Station**, generate and view its pairing code, and revoke an active device.
- [ ] The Flutter tablet flow supports entering a pairing code, persists the **Station** device token across app restarts/reloads, opens directly into the neutral **Station** shell for that **Station**'s configured view, and gracefully returns to pairing if the device token is revoked.
- [ ] Seam 1 backend tests (verifying pairing-code expiry via injectable clock, single-use enforcement, revocation, and privileged-route rejection of **Station** tokens) and Seam 2 Flutter flow tests verify the complete pairing and reload persistence journey.
