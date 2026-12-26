# SALES-DEV-1.0 — hosted installation guide (apex.oracle.com, Application 165858)

This adds Sales & Distribution Management to the **existing** Application 165858 (alias AL-FATTAH-DEV, workspace
LABAIK, schema WKSP_LABAIK). Nothing is deleted or reinstalled:
- the application is **not** replaced;
- no Configuration, Purchase or Inventory page is changed;
- no table is dropped or truncated, and no existing row is changed;
- legacy `SALES_*` tables of the schema are **not** read, changed or reused.

Changed in the application, each with a version that adds Sales and keeps everything else:
- **page 2 (Modules)**, which gets the Sales card;
- the **Navigation Menu**, which gets 21 Sales entries, with 0 removed;
- the root-level static file **`aferp-modules.css`**, which keeps every Inventory rule and adds the Sales rules.

Application attributes, authentication, the theme and the application CSS/JS File URLs are **not** imported or
changed.

**Owner authorization.** Only the owner runs this guide on apex.oracle.com. The developer has not modified the
hosted application. Every result in `TEST_RESULTS.md` comes from local instances, including the replica of the
hosted application (HOSTSIM).

---

## 0. Required first: finish the INVENTORY-DEV-1.2 hosted acceptance
Two hosted acceptance items of INVENTORY-DEV-1.2 are **still outstanding**:
1. the **A06 before/after preservation comparison** of the Inventory installation (step 13 of the Inventory guide);
2. the **hosted functional acceptance** of Inventory (steps 14 and 15 of the Inventory guide).

The Sales installation must not bypass them. Complete both before step 1 of this guide:

1. **The A06 comparison.**
   - Run `release/inventory/INVENTORY-DEV-1.2/sql/A06_PRESERVATION_SNAPSHOT_READ_ONLY.sql` now.
   - Compare its output with the `A06_before.txt` you saved before the Inventory import, as described in step 13
     of the Inventory guide.
   - Only the differences listed there are allowed. Data you entered since then also shows up, as more rows,
     never fewer.
2. **The Inventory functional acceptance.** Run steps 14 and 15 of the Inventory guide in the hosted application.
3. **Record the results:** the date, the A06 comparison (which lines differed) and the outcome of steps 14 and 15.

- **STOP if:**
  - the Inventory comparison shows a difference that its guide does not allow;
  - an Inventory acceptance step fails;
  - the Inventory `A06_before.txt` was not saved. Without it the comparison cannot be made: ask the developer how to
    proceed, and do not start the Sales installation until that is decided.

Then take the Sales "before" snapshot of step 3. It must come **after** the Inventory acceptance, so that Inventory
test data entered during the acceptance is part of the baseline.

---

**Before you start**
- **Prerequisites:**
  - Configuration (Phase 01), PURCHASE-DEV-1.1 and INVENTORY-DEV-1.2 are installed;
  - Inventory acceptance (step 0) is complete;
  - the hosted A08 of INVENTORY-DEV-1.2 reported 307 matching pages and 1 earlier build (page 9000).
- **Time:** about 60 minutes. Work through the steps in order.
- **When something is wrong:** every step says what to expect. If a STOP condition occurs, stop there and keep the
  output.
- **SQL Workshop errors:** SQL Workshop continues after an error. Always open the run's results and check the
  **With Errors** count.
- **Unrelated invalid objects** (for example the 12 legacy objects of the schema) are allowed:
  - step 4a records them;
  - every later script stops only on a *different* invalid object, or on an ERP object that is invalid or depends
    on an invalid object;
  - no script compiles or changes them.

All file names are relative to the release folder `release/sales/SALES-DEV-1.0/` (or the ZIP
`AL_FATTAH_SALES_SALES-DEV-1.0.zip`). First compare the files' SHA-256 values with `SHA256SUMS.txt`:
- Windows: `certutil -hashfile <file> SHA256`;
- macOS/Linux: `shasum -a 256 <file>`.

How to run a script in SQL Workshop:
1. **SQL Workshop → SQL Scripts → Upload**, choose the file, then **Run → Run Now**.
2. On the **Results** page, set **View: Detail**.
3. Check the status (**Complete**), the **With Errors** count and the output.

## 1. Safety export (application backup)
1. Go to **App Builder → 165858 → Export / Import → Export**.
2. Keep the defaults and download.
3. Keep `f165858.sql` somewhere safe.

- **STOP if:** the export fails.

## 2. Preflight (read only)
Run `sql/S00_PREFLIGHT_READ_ONLY.sql` (2 statements).

- **Expected:**
  - `OK: Configuration, Purchase and Inventory tables present.`
  - `OK: Purchase and Inventory packages present and valid.`
  - One `INFO legacy table SALES_… exists; Sales does not read, change or reuse it.` line for each legacy table.
  - One `INFO unrelated invalid object: …` line for each invalid object of other applications (12 on the replica).
  - `OK: no invalid ERP object and no ERP dependency on an invalid object. S05 records the … unrelated object(s) above as the baseline …`
- **STOP if:**
  - any line starts with `STOP`;
  - the list contains an invalid object you do not know.

## 3. Before snapshots (read only)
1. Run `sql/A06_PRESERVATION_SNAPSHOT_READ_ONLY.sql` and save the whole output as `A06_sales_before.txt`. It has:
   - `SNAPSHOT|…`;
   - about 35 `APEX|` lines;
   - 308 `PAGE|` lines (every page outside 20000–29999);
   - one `DATA|` line per table, including the legacy `SALES_*` tables;
   - `END|snapshot complete`.
2. Run `sql/A08_PAGE_DIAGNOSTIC_READ_ONLY.sql` and save the output as `A08_sales_before.txt`. Expected:
   `SUMMARY|pages 308|match 306|match an earlier build 2|differ 0|missing 0|not in the repository build 0|Sales pages not installed yet 118|edited in App Builder (LAST_UPDATED_ON set) 0`.
   The two earlier builds are page 9000 (Configuration Development 1.1 build) and page 2 (the INVENTORY-DEV-1.2
   version, which the import replaces).

- **STOP if:**
  - `END|snapshot complete` is missing;
  - A08 reports `differ` or `missing` greater than 0. Send both outputs.

## 4. Database scripts
Run each script in SQL Workshop, in this order:

| # | File | Statements | Expected |
|---|---|---|---|
| 4a | `sql/S05_INVALID_OBJECT_BASELINE.sql` | 4 | Complete, With Errors 0; one `RECORDED <type> <name> …` line per unrelated invalid object; `GATE S05: OK - invalid objects now: <n>; in the baseline: <n> of <n> …` |
| 4b | `sql/S10_MASTER_EXTENSIONS.sql` | 6 | Complete, With Errors 0; `GATE S10: OK - …` |
| 4c | `sql/S20_SALES_TABLES.sql` | 92 | Complete, With Errors 0; `GATE S20: OK - …` |
| 4d | `sql/S30_SHARED_INTEGRATION.sql` | 8 | Complete, With Errors 0; `GATE S30: OK - …` |
| 4e | `sql/S31_PACKAGES_AND_VIEWS.sql` | 94 | Complete, With Errors 0; `GATE S31: OK - …` |
| 4f | `sql/S35_AUDIT_TRIGGERS.sql` | 98 | Complete, With Errors 0; `GATE S35: OK - …` |
| 4g | `sql/S40_REFERENCE_DATA.sql` | 4 | Complete, With Errors 0; `GATE S40: OK - …` |
| 4h | `sql/S50_INVENTORY_INTEGRATION_CHECK.sql` | 2 | read only: one `OK AFD_INV…` line per Inventory function, argument and table Sales uses |
| 4i | `sql/S55_FINANCE_EVENTS_CHECK.sql` | 2 | read only: `RESULT: the Finance event outbox is ready. No ledger is posted by Sales.` |

What the scripts change:
- **4a** creates the installation control tables AFD_SAL_INSTALL_BASELINE and AFD_SAL_INSTALL_BASELINE_OBJ and records
  every invalid object once. It refuses while an ERP object is invalid.
- **4b** re-creates the access-grant check constraint as a superset with the six Sales capabilities. Every existing
  grant stays valid.
- **4c to 4f** add 52 tables, 11 packages, 25 views, 43 guard triggers and the audit triggers.
- **4g** inserts the Sales document types (existing types are reused, not duplicated), 12 read-only AI tools (status
  NOT_CONNECTED) and 2 component registrations.

Every script checks what already exists, so running one again is safe. On the replica a full second run of S05–S60
changed no row count.

**Guards.**
- Every script from S10 on refuses to change anything before the baseline exists: `ORA-20004 … Run
  S05_INVALID_OBJECT_BASELINE.sql first.`
- Every script refuses in any schema other than WKSP_LABAIK.
- Each script ends with the invalid-object gate. If the gate fails, the script ends with `ORA-20005 Invalid-object gate
  failed after <script>` and one `STOP` line per blocking object.

- **STOP if:**
  - **With Errors** is greater than 0;
  - a `GATE` line says `STOP` or is missing.

  Run the same script once more. If the error remains, stop and keep the results page.

## 5. Optional demo data
Only if you want the fictional demo company. Run `sql/S60_SYNTHETIC_DEMO_DATA.sql` (4 statements).

- **What it creates:** a **new** company, AFSDEMO ("Sales Demo Distribution Private Limited (synthetic)"). It never
  touches other companies.
- **Contents:** branch, warehouse, items, demo tax codes and exchange rate (both marked synthetic), customers,
  price lists, and documents created through the same APIs as the pages: enquiry, quotations, contract, 5 orders,
  deliveries, 3 invoices, a credit note, a return, commission and targets. Its opening stock goes through Inventory
  documents.
- **Expected:**
  - first run: `Synthetic Sales demo loaded for AFSDEMO: 5 orders.`, then `GATE S60: OK - …`;
  - a second run: `Synthetic Sales demo company AFSDEMO already present; nothing loaded.`

## 6. Database verification (read only)
Run `sql/S90_POST_INSTALL_VERIFY.sql` (1 statement).

- **Expected:** every line starts with `OK`, and the last line is `RESULT: Sales database layer verified.` The check lines are:
  - sales tables 52 of 52;
  - valid sales package bodies 11 of 11;
  - valid sales views 25 of 25;
  - enabled sales guard triggers 43 of 43;
  - enabled sales audit triggers 94 of 94;
  - invalid AFD objects: 0;
  - `GATE S90: OK - …`;
  - sales document types: 13 of 13;
  - AI assistant sales tools 12, of which 0 are able to change sales data, status NOT_CONNECTED;
  - component registration: 2;
  - Sales triggers on legacy SALES_* tables: 0.
- **Optional:** run `sql/S80_FUNCTIONAL_TESTS.sql`. Expected: `SUMMARY: 161 passed, 0 failed (all test data rolled
  back)`.
- **STOP if:** the last line is not `RESULT: Sales database layer verified.`

## 7. Module stylesheet (replace the content of one static file)
Sales pages use the module stylesheet that the application CSS File URLs already load
(`#APP_FILES#aferp-modules#MIN#.css`, added by INVENTORY-DEV-1.2).

1. Go to **App Builder → 165858 → Shared Components → Static Application Files** and open `aferp-modules.css`. It is
   at the root level, 8,875 bytes.
2. Replace its content with `static-files/aferp-modules.css` of this release (10,305 bytes) and click **Save Changes**.
   APEX regenerates `aferp-modules.min.css`.

The new file contains every line of the INVENTORY-DEV-1.2 file unchanged and adds 18 lines of Sales rules.

**APEX side effect (expected).** Saving a static file makes APEX:
- raise the application's file version, so browsers load the new file;
- reset the application's checksum salt.

Because of the salt reset, a link to a record page that someone copied **before** this step (a URL with `cs=`) stops
working. Pages opened from the menu are not affected. Both effects were observed on the replica and on a local copy.

## 8. APEX preflight and target ids (read only)
1. Run `sql/A05_APEX_PREFLIGHT_READ_ONLY.sql`. Expected last line: `RESULT: ready for the Sales APEX import.`

   The script checks that:
   - 101 Purchase pages and 94 Inventory pages are present, and `Sales pages already present: 0 (first installation)`;
   - every page outside 20000–29999 except page 2 matches the repository build, **page by page** (307 pages). Page
     9000 may be the documented earlier build; that is shown as an `INFO  page 9000 (App settings): Configuration
     Development 1.1 build …` line. The summary lines read:
     - `INFO  Configuration and platform pages (except page 2): 112, signature 261605851242 (repository build: 112, 260243159375; with the documented earlier build: 261605851242)`
     - `INFO  Purchase pages: 101, signature 231819073515 (repository build: 101, 231819073515)`
     - `INFO  Inventory pages: 94, signature 201841241005 (repository build: 94, 201841241005)`
   - the navigation menu has 161 entries and was not edited, and page 2 was not edited;
   - the page group, authorization and theme templates exist;
   - the Sales database layer is installed (11 valid package bodies);
   - the invalid-object gate passes;
   - the module stylesheet:
     - `INFO  aferp-modules.css is identical to static-files/aferp-modules.css of this release (10305 bytes)`
     - `OK    module stylesheet: the application CSS File URLs load aferp-modules with the Inventory and Sales rules`

   - **STOP if:** any line starts with `STOP`.
     - `STOP  page <n> (<name>) differs from the repository build …`: run A08 and send both outputs.
     - `STOP  module stylesheet: … lacks the Sales rules …`: step 7 was not completed.
2. Run `sql/A07_TARGET_COMPONENT_IDS_READ_ONLY.sql` and copy the output, from `AFTARGET|1` to the `END|` line, into
   `A07_output.txt`.

## 9. Offline generation of the component file
1. Open `apex/APEX_COMPONENT_RETARGET.html` in a desktop browser. It works offline and sends nothing.
2. Paste `A07_output.txt` and click **Check and generate**.

- **Expected:** `The component file is ready.` The report shows:
  - your workspace, application 165858 and schema WKSP_LABAIK;
  - `Theme templates used: 12, all present in the target with the same ids`;
  - `Pages: 119 in the file; 118 new (20000 .. 20990); 1 replaced` (page 2, its 2 regions kept by name);
  - `List "Navigation Menu": … (161 entries now, 182 after import; 21 added, 0 removed)`.
- Click **Download component file** to save `f165858_components.sql`. The page shows its sha256. It differs on every
  generation, because new components get a fresh id offset.
- **STOP if:** the page shows `No file was generated` or an `ERROR:` line. Nothing has been changed.
- **Command-line equivalent:**
  `node apex/generator/apex_retarget.js generate --template apex/generator/reference_f165858.sql --source apex/generator/reference_a07.txt --target A07_output.txt --owned 20000-29999 --out f165858_components.sql`

## 10. App Builder import
1. Go to **App Builder → Import**, choose `f165858_components.sql` (**Database Application, Page or Component Export**), then **Next**.
2. Check that the screen shows **Import Application Components**, with Workspace ID, Application 165858 and Version
   2026.04.07 filled in.
3. Choose **Replace Application Components** for 165858, then **Install**.

- **Expected:** `Application components successfully imported.`
- **STOP if:**
  - the header fields are blank;
  - the target is not 165858;
  - the import ends with an error.

## 11. Page count
Run in SQL Workshop → SQL Commands:
`select count(*) from apex_application_pages where application_id = 165858;`

- **Expected:** **426** (308 before, plus 118 Sales pages 20000–20990). The Navigation Menu has 182 entries.
- **STOP if:** the count is not 426.

## 12. After comparison
1. Run `sql/A08_PAGE_DIAGNOSTIC_READ_ONLY.sql`. Expected:
   `SUMMARY|pages 426|match 425|match an earlier build 1|differ 0|missing 0|not in the repository build 0|Sales pages not installed yet 0|edited in App Builder (LAST_UPDATED_ON set) 0`
   (page 9000 is the earlier build).
2. Run `sql/A05_APEX_PREFLIGHT_READ_ONLY.sql`. Expected: `Sales pages already present: 118 (upgrade)` and
   `RESULT: ready for the Sales APEX import.`
3. Run `sql/A06_PRESERVATION_SNAPSHOT_READ_ONLY.sql`, save the output as `A06_sales_after.txt`, and compare it with
   `A06_sales_before.txt`.

Lines allowed to differ:

| Line | Why |
|---|---|
| `SNAPSHOT|…` | time stamp |
| `APEX|APEX_APPLICATIONS|…` | file version raised by step 7 (APEX) |
| `APEX|APEX_APPLICATION_LISTS|…`, `APEX|APEX_APPLICATION_LIST_ENTRIES|…` | 21 Sales entries in the Navigation Menu |
| `PAGE|2|Modules|…` | page 2 with the Sales card |
| `DATA|AFD_AI_TOOLS`, `DATA|AFD_CFG_DOCUMENT_TYPES`, `DATA|AFD_SCHEMA_COMPONENTS`, `DATA|AFD_AUDIT_TRAIL` | rows added by S40 and their audit rows |
| further `DATA|AFD_…` lines (companies, items, warehouses, Inventory documents and ledger, approvals, numbering, history, notifications, integration events) | only with the demo (step 5) or when the application was used between the snapshots: **rows added only** |

On the replica (with the demo) the differing DATA lines were exactly: AFD_ACCOUNT_REFS, AFD_AI_TOOLS,
AFD_APPROVAL_ACTIONS, AFD_APPROVAL_TASKS, AFD_AUDIT_TRAIL, AFD_CFG_DOCUMENT_SEQUENCES, AFD_CFG_DOCUMENT_TYPES,
AFD_CFG_EXCHANGE_RATES, AFD_CFG_FINANCIAL_YEARS, AFD_CFG_TAX_CODES, AFD_DOC_COUNTERS, AFD_DOC_HISTORY,
AFD_INTEGRATION_EVENTS, AFD_INV_ALLOCATIONS, AFD_INV_BALANCES, AFD_INV_BATCHES, AFD_INV_COST_LAYERS, AFD_INV_DOCS,
AFD_INV_DOC_LINES, AFD_INV_ITEM_WH, AFD_INV_LAYER_USES, AFD_INV_LEDGER, AFD_INV_RESERVATIONS, AFD_INV_SETTINGS,
AFD_ITEMS, AFD_ITEM_CATEGORIES, AFD_ITEM_UOM_CONVERSIONS, AFD_NOTIFICATIONS, AFD_PAYMENT_TERMS, AFD_REQUEST_KEYS,
AFD_SAAS_BRANCHES, AFD_SAAS_COMPANIES, AFD_SCHEMA_COMPONENTS, AFD_STORAGE_LOCATIONS and AFD_WAREHOUSES. Every one
had only rows added. A row-level comparison against the pre-installation copy confirmed that no existing row was
changed or removed in any table (see PRESERVATION.md).

The legacy `SALES_*` lines must be identical. A06 leaves out the AFD_SAL_* tables.

- **STOP and report if:**
  - any `PAGE|` line other than page 2 differs;
  - any `DATA|` line shows **fewer** rows;
  - a legacy `SALES_*` line differs.

## 13. Sales acceptance testing
Sign in as an administrator of a company.

1. **Sales (20000)** opens. The menu shows **Sales** with its sections, and **Modules (2)** shows the Sales card.
2. **Sales setup → Sales settings (20190):** check the approval rules, credit control, self-approval and
   representative restriction.
3. **Sales setup → Sales access (20192):** grant a second user a Sales capability (for example SALES_REP). A user
   cannot grant themselves access.
4. **Customers:**
   - create a customer (20107) with a GSTIN, then add an address and a contact;
   - submit it; a second user approves it (or you, only where self-approval is on).
5. **Pricing:** create a price list with a line in Price lists (20201) and check the price on a new quotation.
6. **Quotations (20310):**
   - create one and submit it;
   - approve it and record the customer's acceptance;
   - convert part of it into an order. Converting more than remains is refused.
7. **Sales orders (20400):**
   - submit the order. It is confirmed, the credit check is shown, and stock is reserved;
   - Inventory stock availability (40200) shows the reservation.
8. **Deliveries (20510):**
   - create a delivery, pack it and dispatch it;
   - the Inventory stock ledger (40203) shows exactly one issue;
   - record the proof of delivery.
9. **Invoices (20600):**
   - create the invoice from the delivery and post it;
   - check CGST/SGST (same state) or IGST (other state) and the HSN code;
   - a second invoice for the same delivery is not offered.
10. **E-invoice and e-way bill (20620):** the payload is prepared, and no IRN or e-way bill number is generated
    (development only; no government API is called).
11. **Returns (20700) and Credit and debit notes (20610):**
    - receive a return and inspect it;
    - post the credit note;
    - the credit exposure (20407) goes down.
12. **Reports (20900):** the forecast labels pipeline and backlog as "not revenue".

Expected: no error page; stock issued once per dispatch; no invoice above the delivered quantity.

---

## If you need to go back
See `docs/ROLLBACK.md`. In short:
- **APEX:** the Sales pages, page 2 and the navigation can stay. They do nothing for users without Sales access.
  Importing the step 1 export is a full application replacement: do it only with the developer, if Configuration,
  Purchase or Inventory pages were damaged.
- **Database:**
  - the Sales objects can stay; they are inert without the pages;
  - `sql/S99_ROLLBACK_EMPTY_INSTALL.sql` removes them, including the two baseline tables, **only while every Sales
    table is empty**. Otherwise it refuses and changes nothing;
  - it never touches Configuration, Purchase, Inventory or legacy tables.
