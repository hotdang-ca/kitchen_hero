# External Invoicing Remains the Financial Source of Truth

Kitchen Hero does not replace the bistro's existing invoicing, POS, or SkipTheDishes systems. Instead, Kitchen Hero ingests `Catering Orders` from external invoices and owns the operational `Menu Item` → `Pack Rule` → `Pack List` expansion, preparation timing, handoff, and delivery tracking.

## Considered Options

- **Build invoicing & POS inside Kitchen Hero**: Eliminates order ingestion, but multiplies scope with billing, taxes, refunds, and accounting compliance before solving the core operational leaks (missed pack items, checklist accountability, delivery logs).
- **Operational overlay (chosen)**: Keeps financial accounting untouched and lets Kitchen Hero focus immediately on prep, packaging accuracy, and cross-role visibility, starting with manual/file ingestion and leaving API sync as an optional future adapter.

## Consequences

- `Menu Items` in Kitchen Hero must map cleanly to invoice line items without duplicating pricing or tax rules.
- External invoice edits must be reflected in Kitchen Hero via explicit order updates that diff active `Pack Lists`.
