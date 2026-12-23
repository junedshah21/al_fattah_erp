# INVENTORY-DEV-1.2 — hosted installation guide (apex.oracle.com, Application 165858)

This adds Inventory & Warehouse Management to the **existing** Application 165858 (alias AL-FATTAH-DEV,
workspace LABAIK, schema WKSP_LABAIK). Nothing is deleted or reinstalled:
- the application is **not** replaced;
- Configuration and Purchase pages are **not** changed;
- no table is dropped or truncated.

Only **page 2 (Modules)** and the **Navigation Menu** are replaced, each with a version that includes Inventory.

**Before you start**
- **Prerequisites:** Configuration (Phase 01) and **PURCHASE-DEV-1.1** must already be installed and working.
- **Time:** about 45 minutes. Work through the steps in order.
- **When something is wrong:** every step says what to expect. If a STOP condition occurs, stop there and keep
  the output; do not continue.
- **SQL Workshop errors:** SQL Workshop continues after an error, so always open the run's results and check the
  **With Errors** count.
- **Invalid objects of other applications:** the schema may already contain invalid objects that do not belong to
  the ERP. They are allowed, and the installation never compiles or changes them. Step 4a records exactly which
  ones exist. From then on every script stops on any other invalid object (see "Invalid-object gate" below).

**Coming from INVENTORY-DEV-1.1 and the database steps are done?** (I90 passed, A06 before snapshot saved, the
I05 baseline recorded.) Do **not** run any database script again. Continue with **step 8** of this guide. This release
changes only the APEX stage: the database scripts are byte-identical to INVENTORY-DEV-1.1, so their version label
stays `INVENTORY-DEV-1.1`. Your `A06_before.txt` stays valid, because A06 is byte-identical.
What changed and why: see `docs/APEX_PREFLIGHT_DIAGNOSIS.md`.
- The page check of A05 now works page by page. It accepts exactly one documented earlier build: page 9000 of the
  Configuration Development 1.1 build. That explains the signature `493424924757` reported by the 1.1 preflight.
- Inventory pages load the module stylesheet through the application-level CSS File URLs. The root-level
  `aferp-modules.css`, as on the hosted application, is used and checked.
- New read-only per-page diagnostic `sql/A08_PAGE_DIAGNOSTIC_READ_ONLY.sql`.

**Coming from INVENTORY-DEV-1.0?** INVENTORY-DEV-1.0 is superseded: its preflight stopped on any invalid object,
including objects unrelated to the ERP. If you ran only its read-only steps (1 to 3), keep your safety export and
your `A06_before.txt`: A06 is byte-identical in this release, so that snapshot stays valid. Continue with this
release from step 2. If you already ran INVENTORY-DEV-1.0's database scripts, this release is still the
right one: run it from step 2. Every script checks what already exists, and I05 then records the invalid
objects present at that point (`EXISTING_INSTALL`).

All file names are relative to the release folder `release/inventory/INVENTORY-DEV-1.2/` (or the ZIP
`AL_FATTAH_INVENTORY_INVENTORY-DEV-1.2.zip`). First check the files: compare their SHA-256 values with
`SHA256SUMS.txt` (Windows: `certutil -hashfile <file> SHA256`; macOS/Linux: `shasum -a 256 <file>`).

How to run a script in SQL Workshop:
1. **SQL Workshop → SQL Scripts → Upload**, choose the file, then **Run → Run Now**.
2. On the **Results** page, set **View: Detail**.
3. Check the status (**Complete**), the **With Errors** count and the script output.

---

## 1. Safety export (application backup)
1. **App Builder → 165858 → Export / Import → Export.** Keep the defaults (file format SQL) and download.
2. Keep the file `f165858.sql` somewhere safe, outside the browser's download folder.

- **Expected:** a file of several MB that starts with `prompt --application/set_environment`.
- **STOP if** the export fails. Do not continue without a backup.

## 2. Preflight (read only)
Run `sql/I00_PREFLIGHT_READ_ONLY.sql`.

- **Expected:**
  - `Schema: WKSP_LABAIK`
  - `OK: Configuration and Purchase tables present.`
  - `OK: Purchase packages present and valid.`
  - `Existing Inventory objects: 0` (first installation)
  - `Invalid objects in schema before install: <n>`, then one line per invalid object:
    `INFO  unrelated invalid object: <type> <name> (<k> error(s), last DDL <time>)`. Unrelated objects are allowed. An
    object that uses ERP tables, for example a view of your own on AFD_ITEMS, is marked `[it uses ERP objects]`.
    It is still allowed, because the ERP does not depend on it.
  - `Invalid objects: <n> (unrelated: <n>; invalid ERP objects: 0; needed by ERP objects: 0); list fingerprint <f>`
  - `OK: no invalid ERP object and no ERP dependency on an invalid object. …`
  - Check that the listed objects are exactly the invalid objects you know of (for example the 12 you found), and
    note the fingerprint.
- **Note:** the line `Purchase events addressed to Inventory so far: N (they stay HISTORICAL; reconcile explicitly)`
  is information only. Receipts posted before Inventory existed are **not** added to stock automatically (see step 15).
- **STOP if:**
  - any line starts with `STOP:` or `STOP `. In particular:
    - `STOP  invalid ERP object: …`: an AFD_ object is invalid;
    - `STOP  ERP objects depend on the invalid object …`: an AFD_ object needs an invalid object, directly or through
      other objects (USER_DEPENDENCIES is followed all the way down);
  - the schema is not WKSP_LABAIK;
  - the list contains an object you did not expect. Find out what it is before continuing.

## 3. Before snapshot (read only)
Run `sql/A06_PRESERVATION_SNAPSHOT_READ_ONLY.sql`.

1. Copy the whole output text from the results page into a file named `A06_before.txt`.
2. Check the lines. They should be:
   - `SNAPSHOT|application 165858|<time>`
   - about 35 `APEX|…` lines
   - about 214 `PAGE|…` lines
   - about 97 `DATA|…` lines
   - `END|snapshot complete`

- **STOP if:**
  - the line `END|snapshot complete` is missing;
  - there are no `DATA|` lines (the script now stops with an error in that case).

## 4. Database scripts
Run these scripts one after another, each in SQL Workshop:

| # | File | Statements | Expected |
|---|---|---|---|
| 4a | `sql/I05_INVALID_OBJECT_BASELINE.sql` | 4 | Complete, With Errors 0; `Baseline recorded: <n> pre-existing unrelated invalid object(s); list fingerprint <f> …` |
| 4b | `sql/I10_MASTER_EXTENSIONS.sql` | 49 | Complete, With Errors 0; last output line `GATE  I10: OK - …` |
| 4c | `sql/I20_INVENTORY_TABLES.sql` | 54 | Complete, With Errors 0; `GATE  I20: OK - …` |
| 4d | `sql/I30_SHARED_INTEGRATION.sql` | 15 | Complete, With Errors 0; `GATE  I30: OK - …` |
| 4e | `sql/I31_PACKAGES_AND_VIEWS.sql` | 84 | Complete, With Errors 0; `GATE  I31: OK - …` |
| 4f | `sql/I35_AUDIT_TRIGGERS.sql` | 32 | Complete, With Errors 0; `GATE  I35: OK - …` |
| 4g | `sql/I40_REFERENCE_DATA.sql` | 4 | Complete, With Errors 0; `GATE  I40: OK - …` |

**4a, the invalid-object baseline,** runs once, before anything else changes. It creates two small installation
control tables, AFD_INV_INSTALL_BASELINE and AFD_INV_INSTALL_BASELINE_OBJ, and records in them every invalid object
of the schema, one `RECORDED  <type> <name> …` line each. Its fingerprint must equal the one I00 printed. It
refuses to record anything (`ORA-20006 … Baseline not recorded`) while an ERP object is invalid or depends on an
invalid object. A recorded baseline is never changed: running I05 again only compares the schema with it.

The other scripts add 23 tables, 9 packages, 41 views and the triggers. They add columns to AFD_ITEMS,
AFD_STORAGE_LOCATIONS and AFD_WAREHOUSES, and insert 17 new document types and 12 AI tools (all NOT_CONNECTED).
Every script checks what already exists, so running one again is safe.

**Invalid-object gate.** Each script from I10 on starts by checking that the baseline is recorded. I10 and I20 repeat
that check in every statement, because SQL Workshop continues after an error. Without the baseline they change
nothing and end with `ORA-20004 … Run I05_INVALID_OBJECT_BASELINE.sql first`. Each script ends by compiling the
ERP's own AFD_ objects if needed, then runs the gate:
`GATE  <script>: OK - invalid objects now: <n>; in the baseline: <n> of <n> (recorded …)`. The gate stops with
`ORA-20005 Invalid-object gate failed after <script>` and a `STOP` line for each object:
- `STOP  newly invalid object (not in the baseline): …`: an object that was valid before is now invalid. If it
  uses ERP objects, the line says to compile it in **SQL Workshop → Object Browser** (its code is not changed)
  and run the script again;
- `STOP  invalid ERP object …`;
- `STOP  ERP objects depend on the invalid object …`: this applies even to an object in the baseline.

Objects of other applications are never compiled, changed or dropped by any script.

- **STOP if:**
  - any script shows **With Errors** greater than 0;
  - the gate line says `STOP`, or is missing.

  Re-run that same script once. If the error remains, stop and keep the result page. The usual cause is a script
  run out of order.

## 5. Purchase integration migration
Run `sql/I50_PURCHASE_INTEGRATION.sql` (6 statements).

- **Expected:** Complete, With Errors 0; `GATE  I50: OK - …`.
- **Effect:**
  - Creates Inventory settings for each company (integration mode AUTO, starting now).
  - Enables trigger AFD_INV_PURCHASE_EVENTS: Purchase goods receipts, inspections, returns, reversals and landed
    costs posted **from now on** move stock.
  - Leaves earlier Purchase events as HISTORICAL. They are not posted.
- **STOP if:** With Errors is greater than 0, or the gate line says `STOP`.

## 6. Optional demo data
Only if you want the fictional demo company. Run `sql/I60_SYNTHETIC_DEMO_DATA.sql` (4 statements).

- **What it uses:** it works only on company AFPDEMO (created by the Purchase demo) and goes through the same APIs
  as the pages.
- **What it creates:**
  - warehouse WH-BR2 and locations;
  - brand ACME and product groups;
  - items CN-GLOVE-NIT (batch and expiry), SP-PUMP-SEAL (serial) and FG-CAB-01;
  - opening stock, an issue, a transfer, a damage movement, a draft adjustment, a reservation, a count and
    replenishment recommendations.
- **Running it again:** a second run changes nothing (it checks reference DEMO-OPENING).
- **Expected:** Complete, With Errors 0, output `Synthetic Inventory demo loaded for AFPDEMO …` (or `Synthetic
  Inventory demo already present; nothing loaded.`), then `GATE  I60: OK - …`.
- **Skip** this step for a company with real data. It never touches other companies.

## 7. Database verification (read only)
Run `sql/I90_POST_INSTALL_VERIFY.sql`.

- **Expected:** every check line starts with `OK`, and the last line is `RESULT: Inventory database layer verified.`.
  The counts are:
  - tables 23/23; extensions 7/7 and 3/3;
  - package bodies 9/9 valid; views 41/41;
  - guard triggers 21/21 and audit triggers 28/28 enabled;
  - integration trigger enabled; invalid AFD objects 0;
  - one `OK    pre-existing unrelated invalid object (baseline): …` line per baseline object still invalid, then
    `GATE  I90: OK - invalid objects now: <n>; in the baseline: <n> of <n> …` and
    `OK    invalid-object gate: 0 blocking object(s) …`;
  - document types 19; AI tools 12, 0 of them able to change stock, status NOT_CONNECTED.
- I90 is read only. Run it at any time to check the schema against the baseline again.
- **Optional extra check:** run `sql/I80_FUNCTIONAL_TESTS.sql`. Expected `SUMMARY: 187 passed, 0 failed`. All test data is
  rolled back.
- **STOP if:** the last line is `RESULT: <n> check(s) failed.` or is missing. The lines that do not start with `OK`
  name the missing or invalid objects.

## 8. Module stylesheet (check, upload only if needed)
Inventory pages have **no page-level stylesheet link**. They use the module stylesheet `aferp-modules` that the
**application-level CSS File URLs** load. On the hosted application these are root-level static files:
`aferp-modules.css` and `aferp-modules.min.css`. APEX generates the `.min` file when the normal file is saved.
Step 9 (A05) checks all of this, so normally nothing is uploaded here.

Check:
1. **App Builder → 165858 → Shared Components → User Interface Attributes**, section **CSS File URLs**. One line
   must name `aferp-modules`, for example `#APP_FILES#aferp-modules#MIN#.css`.
2. **Shared Components → Static Application Files**: `aferp-modules.css` must be listed (8,875 bytes), together
   with `aferp-modules.min.css`.

Only if step 9 reports a `STOP` line about the module stylesheet:
- **File missing or without the Inventory rules:** open `aferp-modules.css` in Static Application Files (or
  **Create File** with an empty directory, so it is stored at the root level). Replace its content with
  `static-files/aferp-modules.css` of this release and click **Save Changes**. APEX regenerates
  `aferp-modules.min.css`.
- **No CSS File URL names aferp-modules:** add the line `#APP_FILES#aferp-modules#MIN#.css` under CSS File URLs and
  apply the change. Keep the existing lines; do not add a duplicate.

- **Not needed:** a `css/aferp-modules.css` copy. Inventory pages do not use it. Purchase pages still link
  `css/aferp-modules#MIN#.css?v=pur1` from their own page attributes. Where that file is absent, the browser gets a
  404 for that link, but the same rules come from the application-level file. This is unchanged by this release
  (see `docs/APEX_PREFLIGHT_DIAGNOSIS.md`).

## 9. APEX preflight, page diagnostic and target ids (read only)
1. Run `sql/A05_APEX_PREFLIGHT_READ_ONLY.sql`.
   - **Expected** last line: `RESULT: ready for the Inventory APEX import.` The script checks that:
     - 101 Purchase pages are present;
     - every page below 40000 except page 2 matches the repository build, **page by page** (213 pages). One
       documented earlier build is accepted, and shown as an `INFO` line:
       `INFO  page 9000 (App settings): Configuration Development 1.1 build (commit c49104a): header text 'Development - DEFERRED'; …`.
       The summary lines then read:
       - `INFO  Configuration and platform pages (except page 2): 112, signature 261605851242 (repository build: 112,
         260243159375; with the documented earlier build: 261605851242)`;
       - `INFO  Purchase pages: 101, signature 231819073515 (repository build: 101, 231819073515)`;
     - the navigation menu has 120 entries (or 161 if Inventory is already installed) and was not edited;
     - page 2 was not edited;
     - the templates exist;
     - the Inventory database layer is installed;
     - the invalid-object gate passes (`GATE  A05: OK - …`, then `OK    invalid-object gate: …`);
     - the module stylesheet:
       - `INFO  application CSS File URL #APP_FILES#aferp-modules#MIN#.css: aferp-modules.css 8875 bytes,
         aferp-modules.min.css <n> bytes`;
       - `INFO  aferp-modules.css is identical to static-files/aferp-modules.css of this release (8875 bytes)`;
       - `OK    module stylesheet: the application CSS File URLs load aferp-modules with the Inventory rules`.
   - **STOP if:** any line starts with `STOP`. Do not import. The message says what differs. In particular:
     - `STOP  page <n> (<name>) differs from the repository build …`: a page was changed and the import must not go
       ahead. Run A08 (next item) and send both outputs;
     - `STOP  module stylesheet: …`: see step 8.
2. Run `sql/A08_PAGE_DIAGNOSTIC_READ_ONLY.sql` and save its output as `A08_before.txt`.
   - It prints one `PAGE|<id>|…` line for every page, with ten content hashes: page attributes, regions, items,
     buttons, processes, validations, dynamic actions and their steps, computations and branches.
   - It also prints the application CSS File URLs (`UI|CSS|…`) and every static file with its size and hash
     (`FILE|…`).
   - **Expected:**
     - `SUMMARY|pages 214|match 212|match an earlier build 2|differ 0|missing 0|not in the repository build 0|Inventory pages not installed yet 94|edited in App Builder (LAST_UPDATED_ON set) 0`;
     - `RESULT: every page matches the repository build or a documented earlier build.`
   - The two earlier builds are page 9000 (Development 1.1 build) and page 2 (the PURCHASE-DEV-1.1 version, which
     the import replaces).
   - **If a page differs:** A08 names the differing kinds and prints that page's components of those kinds as `COMP|…`
     lines, with the start of their text. `sql/A08_REFERENCE_COMPONENTS.txt` lists the same lines for the
     repository build, so the changed component can be found. Send the output; do not import.
3. Run `sql/A07_TARGET_COMPONENT_IDS_READ_ONLY.sql`.
   - Copy the whole output, from `AFTARGET|1` to the `END|` line, into a text file named `A07_output.txt`.
   - **STOP if:** the `END|` line is missing.

## 10. Offline generation of the component file
1. Open `apex/APEX_COMPONENT_RETARGET.html` in a desktop browser by double-clicking it. It runs offline and sends
   nothing anywhere.
2. Paste the contents of `A07_output.txt` and click **Check and generate**.

- **Expected:**
  - `The component file is ready.`
  - A report showing:
    - your workspace, application 165858 and schema WKSP_LABAIK;
    - `Theme templates used: 11, all present in the target`;
    - `Pages: 95 in the file; 94 new (40000 .. 40950); 1 replaced` (page 2, regions kept);
    - `List "Navigation Menu": … (120 entries now, 161 after import; 41 added, 0 removed)`.
- Click **Download component file** and save `f165858_components.sql`. The page shows its sha256, which you can
  compare with the saved file.
  The sha256 is different every time you generate. New components get a fresh random id offset, as APEX's own
  installer does, so this is expected; the content is otherwise the same.
- **STOP if:** the page shows `No file was generated` or any `ERROR:` line. Nothing has been changed; keep the
  report.
- **Command-line equivalent** (same result):
  `node apex/generator/apex_retarget.js generate --template apex/generator/reference_f165858.sql --source apex/generator/reference_a07.txt --target A07_output.txt --owned 40000-49999 --out f165858_components.sql`

## 11. App Builder import
1. **App Builder → Import.** Choose the file `f165858_components.sql`, file type **Database Application, Page or
   Component Export**, then **Next**.
2. Check the next screen:
   - it shows **Import Application Components**;
   - Imported File Workspace ID, Application (165858) and Version (2026.04.07) are filled in.
3. Choose **Replace Application Components** for application 165858, then **Install**.

- **Expected:** `Application components successfully imported.`
- **STOP if:**
  - the header fields are blank;
  - the target is not 165858;
  - the import ends with an error. The import is all-or-nothing: in our failed-import test the application stayed
    unchanged. Keep the error text and continue with step 13 to confirm.

## 12. Page count
Check with **App Builder → 165858**, or with this query in **SQL Workshop → SQL Commands**:
`select count(*) from apex_application_pages where application_id = 165858;`

- **Expected:**
  - **308 pages** (214 before, plus 94 Inventory pages 40000–40950);
  - Navigation Menu: 161 entries;
  - running A05 again reports `Inventory pages already present: 94 (upgrade)`.
- **STOP if:** the count is not 308.

## 13. After comparison
1. Run `sql/A06_PRESERVATION_SNAPSHOT_READ_ONLY.sql` again and save the output as `A06_after.txt`.
2. Compare it with `A06_before.txt` in any text-compare tool.
3. Run `sql/A08_PAGE_DIAGNOSTIC_READ_ONLY.sql` again. Expected:
   `SUMMARY|pages 308|match 307|match an earlier build 1|differ 0|missing 0|not in the repository build 0|Inventory pages not installed yet 0|edited in App Builder (LAST_UPDATED_ON set) 0`.
   - Every Inventory page and the new page 2 match the repository build.
   - Page 9000 is still the documented earlier build.
   - The `UI|CSS|` and `FILE|` lines are the same as in `A08_before.txt`.

The only lines allowed to differ are:

| Line | Why |
|---|---|
| `SNAPSHOT|…` | the time stamp |
| `PAGE|2|Modules|…` | page 2 now shows the Inventory card |
| `APEX|APEX_APPLICATION_LISTS|…`, `APEX|APEX_APPLICATION_LIST_ENTRIES|…` | navigation menu: 41 Inventory entries added |
| `APEX|APEX_APPLICATIONS|…` | application header updated by the import (last import details) |
| `DATA|AFD_ITEMS`, `DATA|AFD_STORAGE_LOCATIONS`, `DATA|AFD_WAREHOUSES` | new Inventory columns (the existing values are unchanged) |
| `DATA|AFD_AI_TOOLS`, `DATA|AFD_CFG_DOCUMENT_TYPES`, `DATA|AFD_SCHEMA_COMPONENTS`, `DATA|AFD_AUDIT_TRAIL` | rows added: 12 AI tools, 17 document types, 2 component registrations, audit rows |
| `DATA|` of Purchase and master tables | only if you ran the demo (step 6) or used the application between the snapshots |

A06 leaves out all AFD_INV_* tables, so the two baseline tables of step 4a add no lines. Objects of other
applications are not part of A06; I90 and A05 check them against the baseline.

- **STOP and report if:**
  - any other `PAGE|` line differs. Configuration and Purchase pages must be identical;
  - a `DATA|` table shows **fewer** rows than before.

## 14. Inventory testing
Sign in to the application as an administrator of a company.

1. **Inventory (40000):** the dashboard opens; the Navigation Menu shows **Inventory** with its sections.
2. **Inventory setup → Inventory settings (40119):** check the costing method (moving average by default), back-dating days
   and the approval rules. The costing method locks once stock has been posted.
3. **Inventory setup → Items (40101):** open an item, set it as a stock item and save.
4. **Stock documents → Opening stock (40310):** create and submit. If the company requires approval, another
   user approves it (or you, only when self-approval is enabled and you are the only approver). Then post it.
5. Check that **Stock availability (40200)** shows the quantity, and **Stock ledger (40203)** shows one row per movement.
6. **Material issue, stock transfer (dispatch / partial receipt), stock count:** run one of each and check the
   availability after each step.
7. **Scan and find (40001):** enter a barcode or SKU manually. The camera button works only in browsers that
   support barcode detection; elsewhere it is disabled with a message.
8. **Exceptions and reconciliation (40907):** must show `Reconciled`.

Expected at the end: no error pages; availability = ledger totals; reconciliation true.

## 15. Purchase-to-Inventory testing
1. In **Purchase**, issue a purchase order for a stock item and post a goods receipt (GRN).
2. Check the result:
   - **Purchase integration (40800)** shows the event as DONE;
   - availability shows the received quantity (QUARANTINE when the line needs inspection).
3. For a batch-tracked item without a batch number on the GRN, the event is WAITING and a **draft** inventory
   goods receipt appears (**Goods receipts from Purchase, 40312**). Enter the batch (and expiry), then post it.
4. Record an inspection decision in Purchase. The stock moves from QUARANTINE to AVAILABLE, REJECTED or BLOCKED.
5. **Historical receipts** (posted before step 5): **Purchase integration (40800)** lists them as HISTORICAL.
   **Bring a receipt into stock (40802)** lets an administrator create a draft receipt for one of them, with a
   reason (audited), and post it after checking.
   Nothing is posted automatically.

Expected: each GRN line enters stock once, and repeating an action never posts twice.

---

**If you need to go back:**
- **APEX:** import the step 1 export only if Configuration or Purchase pages are damaged. That is a full
  application replacement, so check with the developer first.
- **Database:** the Inventory objects can stay; they do nothing until used. `sql/I99_ROLLBACK_EMPTY_INSTALL.sql`
  removes them, including the two baseline tables, only while they hold no stock data. A later installation then
  records a new baseline.
