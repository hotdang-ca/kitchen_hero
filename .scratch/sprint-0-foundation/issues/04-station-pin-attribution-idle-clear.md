# 04: Station Tap-Avatar & 4-Digit PIN Attribution with Idle Auto-Clear

**What to build:** End-to-end shared-tablet **Staff Member** attribution designed for wet or gloved kitchen hands. On a paired **Station** tablet, active eligible **Staff Members** appear as large tappable avatars; tapping an avatar and entering a 4-digit PIN verifies the **Staff Member** against the API and establishes an acting attribution session bound to both `stationId` and `staffMemberId`. While active, the tablet displays an unmistakable **"Acting as: [Name]"** banner with a one-tap **"Done / Switch"** button and automatically clears back to the neutral **Station** screen after the **Station**'s configured idle timeout (default 60 seconds).

**Blocked by:** 03 (Station Provisioning & Shared Tablet Pairing)

**Status:** ready-for-agent

- [ ] A **Station**-authenticated roster endpoint returns active eligible **Staff Members** with only safe display fields (id, display name, assigned **Roles**), never exposing PIN hashes, emails, or deactivated staff.
- [ ] A **Station**-authenticated PIN verification endpoint validates a 4-digit PIN against the selected active **Staff Member**'s hashed PIN, enforces per-**Station** rate limiting on repeated failed attempts, rejects deactivated staff, and returns a short-lived acting attribution token bound to both `stationId` and `staffMemberId`.
- [ ] Acting-staff middleware (`requireActingStaff`) accepts either an individual session or a valid **Station** token paired with a matching verified acting attribution token, exposing both `stationId` and `actingStaffMemberId` for downstream audit attribution, and rejects unattributed **Station** mutations.
- [ ] The paired **Station** tablet displays large tappable **Staff Member** avatars and a 4-digit PIN entry pad with clear error feedback on invalid PINs or rate-limit lockouts.
- [ ] Once verified, the tablet shows a prominent **"Acting as: [Name]"** banner at the top of the **Station** view with a one-tap **"Done / Switch"** button that immediately clears acting attribution.
- [ ] Inactivity for the **Station**'s configured idle timeout (default 60 seconds, reset on pointer or keyboard interaction) automatically clears the acting attribution back to the neutral **Station** screen.
- [ ] Seam 1 backend tests (PIN verification, rate limiting, deactivated staff rejection, acting-staff middleware enforcement) and Seam 2 Flutter flow tests (avatar tap, PIN entry, invalid PIN error, **"Acting as"** banner, one-tap switch, and 60-second idle auto-clear using fake async time) pass end-to-end.
