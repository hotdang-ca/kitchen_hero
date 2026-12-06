# Station-Bound Shared Tablets with Fast PIN Switching

Kitchen and packaging tablets stay authenticated to a fixed `Station` and attribute individual actions via a fast tap-avatar + 4-digit PIN switch, while Manager web sessions and Driver mobile devices use standard individual accounts.

## Considered Options

- **Individual email/password logins on every device**: Maximizes strict per-session authentication, but creates high friction for kitchen and packaging staff with wet or gloved hands—directly risking the same non-adoption problem as existing paper checklists.
- **Station session + fast PIN attribution (chosen)**: Keeps shared counter tablets immediately usable during peak service while preserving per-`Staff Member` item-level accountability.

## Consequences

- Every write from a `Station` carries both `stationId` and the acting `staffMemberId` verified by PIN.
- Privileged administrative and manager actions (template edits, staff management, corrective actions) must require an individually authenticated session rather than a shared Station token.
