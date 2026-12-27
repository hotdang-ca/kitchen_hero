# Kitchen Hero — Pilot Full-Day Walkthrough Guide

This step-by-step walkthrough mirrors the exact simulated catering day executed automatically by `make smoke` (`apps/api/bin/smoke_full_day.dart`). Use it to demo Kitchen Hero, onboard **Staff Members**, and verify a live pilot environment for **The Restaurant** across **Manager/Admin** Web, **Main Kitchen** and **Packaging Station** tablets, and the **Driver** workspace.

---

## Prerequisites

1. The stack is running (`make up` locally, or your production Docker Compose host from `docs/deployment-guide.md`).
2. Pilot starter data has been seeded idempotently:
   ```bash
   make seed-pilot
   ```
   This seeds:
   - **Stations:** *Main Kitchen* (Kitchen view) and *Packaging Station* (Packaging view)
   - **Checklist Templates:** *Opening Checklist*, *Mid-Day Temp Log*, and *Closing Checklist*
   - **Menu Items** & **Pack Rules:** *Artisan Sandwich Platter*, *Braised Short Rib Hot Pan*, and *Seasonal Garden Salad Bowl*
   - **Vehicle:** *Catering Van #1* (`TR-CATER-1`, odometer `12,450 km`)
3. Have four browser windows or devices ready (or use separate browser profiles / incognito windows):
   - **Window A:** Manager/Admin Web (desktop)
   - **Window B:** *Main Kitchen* **Station** tablet
   - **Window C:** *Packaging Station* **Station** tablet
   - **Window D:** **Driver** mobile/web

---

## Step 1: Bootstrap Admin Login & Pilot Staff Setup

1. Open **Window A** and sign in with your configured `BOOTSTRAP_ADMIN_EMAIL` and `BOOTSTRAP_ADMIN_PASSWORD`.
2. Verify **Dashboard** opens as the default first tab in the **Manager/Admin** workspace, and confirm the live connection pill in the top bar reads **Connected**.
3. Open the **Staff** tab and create three pilot **Staff Members** (using your own pilot passwords and 4-digit PINs):
   - A **Cook** / **Packager** (assign both `Cook` and `Packager` **Roles**, set a 4-digit Station PIN)
   - A **Manager** (assign `Manager` **Role**, set email & password)
   - A **Driver** (assign `Driver` **Role**, set email & password)
4. Confirm the starter records are present across tabs:
   - **Stations:** *Main Kitchen* and *Packaging Station*
   - **Templates:** *Opening Checklist*, *Mid-Day Temp Log*, *Closing Checklist*
   - **Catalog:** *Artisan Sandwich Platter*, *Braised Short Rib Hot Pan*, *Seasonal Garden Salad Bowl*
   - **Fleet:** *Catering Van #1* (`Parked`)

---

## Step 2: Pair Both Shared Stations & Verify PIN Attribution

1. In **Window A**, open the **Stations** tab:
   - Click **Generate Pairing Code** on *Main Kitchen* and note the one-time code.
   - Click **Generate Pairing Code** on *Packaging Station* and note the one-time code.
2. On **Window B** (*Main Kitchen* tablet), choose **Pair Station**, enter *Main Kitchen*'s pairing code, and confirm it lands on the **Kitchen** view with the audible chime toggle defaulted to **ON**.
3. On **Window C** (*Packaging Station* tablet), choose **Pair Station**, enter *Packaging Station*'s pairing code, and confirm it lands on the **Packaging** view with the audible chime toggle defaulted to **ON**.
4. In **Window A**, sign out of the bootstrap **Admin** account and sign in as your **Manager** account (keeping **Dashboard** open to observe live WebSocket updates and alert banners).

---

## Step 3: Collaborative Checklist Run (Out-of-Range Temp & Photo)

1. On **Window B** (*Main Kitchen* tablet), open the **Checklists** view and tap **Start Ad-hoc Run** → **Mid-Day Temp Log** (or open today's scheduled *Mid-Day Temp Log* **Checklist Run**).
2. Tap your **Cook** name on the Station roster and enter their 4-digit PIN to set the acting **Staff Member**.
3. On item 1 (*Walk-in cooler temperature*, `0–4 °C`):
   - Enter **`7.5`** (`°C`) and add a note (`Door propped open during morning receiving`).
   - Tap **Add Photo** and attach a photo (using the device camera or gallery); confirm the upload progress bar completes and the thumbnail appears.
   - Confirm the item is highlighted **Out of Range**.
   - **Verify on Window A (Manager):** An ephemeral **Alert Banner** appears for the out-of-range temperature measurement.
4. On item 2 (*Prep line reach-in fridge temperature*), enter **`2.5`** (`°C`) as the **Cook**.
5. On **Window A (Manager)**, open the **Checklists** tab, open the same *Mid-Day Temp Log* **Checklist Run**, and enter **`68`** (`°C`) on item 3 (*Hot holding cabinet temperature*).
6. Confirm the **Checklist Run** automatically transitions to **Completed** (or **Completed Late** if past due) with both **Staff Members** recorded in the item audit log.

---

## Step 4: Catering Orders, Advance Prep, Mid-Flight Edit, Kitchen Ready & Packed

1. In **Window A (Manager)**, open the **Orders** tab and create two delivery **Catering Orders** for today (~2 hours from now):
   - **Order 1 — Riverview Legal** (`201 Portage Ave, Suite 1400`, Contact: *Alex Mercer*, Phone: `204-555-0142`):
     - Attach an external invoice PDF via **Upload Invoice PDF** (confirm upload progress bar finishes).
     - Add **Menu Items:** `2 × Artisan Sandwich Platter`, `1 × Braised Short Rib Hot Pan`.
     - Save and click **Publish**.
   - **Order 2 — Prairie Tech Studio** (`100 Innovation Dr, Building B`, Contact: *Samira Patel*, Phone: `204-555-0199`):
     - Add **Menu Items:** `2 × Seasonal Garden Salad Bowl`, `1 × Artisan Sandwich Platter`.
     - Save and click **Publish**.
2. **Advance Prep on Packaging Station (Window C):**
   - Enter the **Cook/Packager** 4-digit PIN on *Packaging Station*.
   - Open **Order 1 (Riverview Legal)** and mark an **Advance** **Pack Item** (e.g., *Napkin & Cutlery Roll*) as **Packed**.
3. **Mid-Flight Order Edit (Window A):**
   - Edit **Order 1 (Riverview Legal)** and increase *Artisan Sandwich Platter* from **`2`** to **`4`**, then save.
   - **Verify on Windows B & C:** An in-app **Alert Banner** announces the mid-flight edit (with audible chime on **Stations**), and Order 1's **Pack List** updates *Assorted Sandwiches* to `4 platters` and *Serving Tongs* to `2 tongs` while preserving completed work.
4. **Kitchen Ready Signals (Window B — Main Kitchen):**
   - On the Kitchen queue, mark **Cold Ready** and **Hot Ready** for **Order 1**, and **Cold Ready** for **Order 2**.
   - **Verify on Window C (Packaging):** Ready indicators update immediately in real time.
5. **Packaging, Variance & `Packed` (Window C — Packaging Station):**
   - On **Order 1**, mark *Serving Tongs* as **Substituted** (Reason: `Standard tongs in dish pit`, Substitution Note: `Substituted bamboo serving tongs`) to log a **Variance**.
   - Mark all remaining **Pack Items** on **Order 1** as **Packed**, then click **Mark Packed** with **`4` containers** (`1 Hot, 2 Cold, 1 Dry`).
   - On **Order 2**, mark all **Pack Items** as **Packed**, then click **Mark Packed** with **`2` containers** (`1 Cold, 1 Dry`).

---

## Step 5: Driver `Loaded` Handoff, 2-Stop Delivery Trip & `Parked` Check

1. Open **Window D** and sign in as your **Driver**.
2. Start a new **Catering Delivery** **Trip**:
   - Select **Vehicle:** *Catering Van #1*.
   - Attach **Order 1 (Riverview Legal)** as **Stop 1** and **Order 2 (Prairie Tech Studio)** as **Stop 2**.
   - Confirm **Loaded** **Handoff** container counts (`4` for Order 1, `2` for Order 2).
   - Enter **Start Odometer** (`current odometer + 1 km`), mark pre-trip condition check **All Clear**, and tap **Start Trip**.
3. **Stop 1 (Riverview Legal):**
   - Tap **En Route**, then **Arrived** with odometer `start + 6 km`.
   - Attach a delivery proof photo, enter note `Delivered to 14th floor reception`, and tap **Mark Delivered**.
4. **Stop 2 (Prairie Tech Studio):**
   - Tap **En Route**, then **Arrived** with odometer `start + 14 km`.
   - Enter note `Delivered to Building B breakroom` and tap **Mark Delivered**.
5. **Park Vehicle & Log Post-Trip Condition Report:**
   - Tap **Park Vehicle**, enter **End Odometer** `start + 21 km`.
   - Choose **Report Issue** → Severity **Needs Attention** → Description: `Rear cargo latch sticking on close`, then submit.

---

## Step 6: Manager Dashboard Inline Resolution & Live Verification

1. Return to **Window A (Manager)** on the **Dashboard** tab (no reload needed).
2. Confirm the four live sections reflect the day:
   - **Checklists:** *Mid-Day Temp Log* counted as completed.
   - **Catering Pipeline:** Both orders counted under **Completed**.
   - **Fleet & Trips:** *Catering Van #1* shows **Parked** at the updated end odometer.
   - **Attention Queue:** Shows both the open **Variance** (*Serving Tongs* substitution on Order 1) and the open **Condition Report** (*Rear cargo latch sticking on close* on *Catering Van #1*).
3. Resolve both directly inline from the **Dashboard**:
   - Click **Resolve** on the **Variance**, enter resolution note `Confirmed bamboo tongs substitution approved by client.`, and confirm.
   - Click **Resolve** on the **Condition Report**, enter resolution note `Lubricated rear cargo latch and verified smooth close.`, and confirm.
4. Confirm both items clear from the **Attention Queue**.

---

## Step 7: History Tables & RFC 4180 CSV Exports

1. In **Window A (Manager)**, open the **History** tab.
2. Inspect each sub-view and click **Export CSV**:
   - **Checklists:** Verify *Mid-Day Temp Log* appears with its out-of-range count (`1`) and contributing **Staff Members**; download CSV and open it in Excel / Google Sheets.
   - **Trips & Mileage:** Verify the 2-stop *Catering Van #1* **Trip** appears with `21 km` distance and both linked order numbers; download CSV.
   - **Fulfillment & Variances:** Verify *Riverview Legal* (with its resolved **Variance**) and *Prairie Tech Studio* appear with actual packed/loaded/delivered timestamps; download CSV.
3. Confirm every CSV opens cleanly with bistro-local timestamps and no formatting or formula-injection issues.
