# Kitchen Hero

Operational accuracy, accountability, and cross-role visibility for a restaurant and catering business (built first for Shelly's Indigenous Bistro).

## Language

### People & Places

**Staff Member**:
A person working at the bistro who performs operational duties and holds one or more **Roles**.
_Avoid_: Worker, employee, user

**Role**:
A named set of operational responsibilities and permissions—such as Admin, Manager, Cook, Packager, or Driver—assigned to a **Staff Member**.

**Station**:
A physical work area in the bistro (such as the Packaging Station or Main Kitchen) equipped with a shared device where **Staff Members** record work.

### Checklists

**Checklist Template**:
A reusable blueprint of operational tasks maintained by an **Admin**, assigned to one or more **Roles** and optionally a default **Station**.
_Avoid_: Master checklist, form

**Checklist Run**:
A single scheduled or ad-hoc instance of a **Checklist Template** (with a due window when scheduled), completed collaboratively by one or more **Staff Members** with item-level attribution.
_Avoid_: Checklist instance, sheet

### Catering & Packaging

**Catering Order**:
A scheduled order for a catering client, fulfilled via client pick-up or van delivery, ingested from an external invoice and tracked through preparation, packaging, and **Handoff**.
_Avoid_: Invoice, ticket

**Menu Item**:
A catering offering as it appears on an external invoice, mapped to one or more **Pack Rules**.
_Avoid_: Dish, line item, product

**Pack Rule**:
A formula attached to a **Menu Item** defining a required food, side, utensil, or weight-measured cutlery component, its temperature zone (Dry, Cold, or Hot), and whether it can be prepped in advance or day-of.
_Avoid_: Recipe, BOM

**Pack List**:
The concrete set of **Pack Items** generated from a **Catering Order**'s **Menu Items** (plus any ad-hoc additions) for Packagers to prep, label, and pack.
_Avoid_: Pick list, packing slip

**Pack Item**:
A single prep-and-pack entry on a **Pack List** with a calculated count or weight, temperature zone, label instructions, and completion state.

**Handoff**:
The custody transfer of a packed **Catering Order**—either from a Packager to a Driver (confirming container count) or directly to a pick-up client.

**Variance**:
A logged deviation on a **Pack Item** or **Handoff**—marked as Shorted, Substituted, or Waived with a required reason—surfaced to **Managers** so missed or altered items are visible before dispatch and tracked over time.

### Delivery & Fleet

**Vehicle**:
A bistro-owned delivery vehicle (such as the catering van) tracked across **Trips**, odometer readings, and **Condition Reports**.
_Avoid_: Van, car, fleet unit

**Trip**:
A single start-to-park outing of a **Vehicle** driven by a **Staff Member**, carrying a **Trip Purpose**, monotonic odometer readings, start and end condition checks, and zero or more **Trip Stops** (one or more for Catering Delivery).
_Avoid_: Run, route, delivery

**Trip Purpose**:
The authorized reason for a **Trip**, such as Catering Delivery, Supply Run, Vehicle Maintenance, or Other Authorized.

**Trip Stop**:
An ordered destination within a **Trip**, optionally linked to one or more **Catering Orders**, with its own arrival stage and odometer reading.

**Condition Report**:
A self-reported defect or condition flag logged by a **Staff Member** against a **Vehicle** (or kitchen equipment in later phases) with severity, notes, optional photo, and resolution status.

### Management (Phase 2 Boundaries)

**Shift Schedule**:
A forward-looking plan of **Staff Member** shifts and **Roles** scheduled days or weeks ahead to match expected catering and bistro volume.

**Corrective Action**:
A documented operational, safety, or coaching issue recorded by a **Manager** with optional photos, an owner, and a follow-up due date, optionally linked to a **Checklist Run**, **Pack List**, or **Condition Report**.
