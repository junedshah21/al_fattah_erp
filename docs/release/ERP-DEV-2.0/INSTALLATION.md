# ERP-DEV-2.0 — hosted installation guide (apex.oracle.com, Application 165858)

This is an **incremental upgrade of the existing Application 165858** (alias AL-FATTAH-DEV, workspace LABAIK, schema
WKSP_LABAIK). It starts from the SALES-DEV-1.0 state that is installed today, with **426 pages**:

| Pages | Module |
|---|---|
| 113 | Configuration and platform (pages below 20000) |
| 101 | Purchase (30000–39999) |
| 94 | Inventory (40000–49999) |
| 118 | Sales (20000–29999) |

Sales is **not** installed again. The release adds:
- **Finance & Accounting** (67 pages, 50000–50813) with its database layer;
- **Business Intelligence** (7 pages, 60000–60900), including the Executive dashboard;
- the **Help Centre and ERP Assistant** (6 pages, 70000–70100), read only and deterministic;
- the **global layout and navigation changes** of existing pages: compact form layouts, breadcrumbs, the grouped
  navigation menu and the Help entry in the navigation bar.

After the upgrade the application has **506 pages**.

What it does **not** do:
- the application is **not** deleted, replaced or exported over;
- no page id or alias changes; no page is removed;
- no table is dropped or truncated; no Configuration, Purchase, Inventory or Sales row is removed;
- application attributes, authentication, authorization, the theme, the application CSS/JS File URLs and the
  application settings are **not** imported or changed;
- **nothing is posted to the ledger.** Finance stays in SETUP for every company until a financial controller activates
  it (step 13). Business events from before the go-live date are never posted automatically.

The only existing rows that change are the **chart-of-accounts rows** (`AFD_ACCOUNT_REFS`):
- F10 adds the ledger columns (account type, normal balance, posting flag and others) and fills the account type and
  normal balance of each existing account from its existing class, for example INVENTORY → ASSET/D and
  GRNI → LIABILITY/C;
- each account is updated **once**. Its row trigger records the update (`UPDATED_BY`, `UPDATED_AT`, `ROW_VERSION` + 1)
  and the audit trail gets one entry;
- code, name, class, status, company and creation stamp stay as they are.

**Owner authorization.** Only the owner runs this guide on apex.oracle.com. The developer has not modified the hosted
application. Every result in `TEST_RESULTS.md` comes from local instances, including the replica of the hosted
application (HOSTSIM, Application 865858 at the SALES-DEV-1.0 state), where this guide was rehearsed twice from start
to end.

---

## 0. Before you start

**Prerequisites:**
- SALES-DEV-1.0 is installed in 165858 (426 pages).
- The open acceptance items of the earlier releases are recorded:
  - INVENTORY-DEV-1.2: the A06 before/after comparison and the hosted functional acceptance;
  - SALES-DEV-1.0: the A06 comparison (step 12 of its guide) and the Sales acceptance (step 13).

  If any of them is still open, complete it first. If an earlier `A06_…_before.txt` was not saved, write that down;
  the upgrade can go ahead, because step 3 takes its own baseline.
- About **75 minutes**. Work in a quiet window: nobody should be entering data while the scripts run.

**General rules:**
- **When something is wrong:** every step says what to expect. If a STOP condition occurs, stop there, keep the
  output and send it.
- **SQL Workshop errors:** SQL Workshop continues after an error. Always open the run's results, set
  **View: Detail**, and check the **With Errors** count.
- **Unrelated invalid objects** (on the replica, 12 legacy objects) are allowed:
  - F05 records them once;
  - every later script stops only on a *different* invalid object, or on an ERP object that is invalid or depends on
    an invalid object;
  - no script compiles or changes them.
- **Script size:** the largest script, F31, is about 425,000 bytes. SQL Workshop accepts scripts up to its
  "Maximum Script Size", 500,000 bytes by default. If the upload is refused as too large, stop and send the message.

**Files.** All file names are relative to the release folder `release/erp/ERP-DEV-2.0/` (or the ZIP
`AL_FATTAH_ERP_ERP-DEV-2.0.zip`). First compare the files' SHA-256 values with `SHA256SUMS.txt`:
- Windows: `certutil -hashfile <file> SHA256`;
- macOS/Linux: `shasum -a 256 <file>`.

**Running a script in SQL Workshop:**
1. **SQL Workshop → SQL Scripts → Upload**, choose the file, then **Run → Run Now**.
2. On the **Results** page, set **View: Detail**.
3. Check the status (**Complete**), the **With Errors** count and the output.

## 1. Safety export (application backup)
1. **App Builder → 165858 → Export / Import → Export**, keep the defaults, download.
2. Keep `f165858.sql` somewhere safe.

- **STOP if:** the export fails.

## 2. Preflight (read only)
Run `sql/F00_PREFLIGHT_READ_ONLY.sql` (2 statements).

- **Expected:**
  - `OK: Configuration, Purchase, Inventory and Sales tables present.`
  - `OK: Purchase, Inventory and Sales packages present and valid.`
  - one `INFO unrelated invalid object: …` line per invalid object of other applications;
  - `OK: no invalid ERP object and no ERP dependency on an invalid object. F05 records the … unrelated object(s) above as the baseline; the installation leaves them unchanged.`
- **STOP if:**
  - a line starts with `STOP`;
  - the list contains an invalid object you do not know.

## 3. Before snapshots (read only)
1. Run `sql/A06_PRESERVATION_SNAPSHOT_READ_ONLY.sql` and save the whole output as `A06_erp_before.txt`. It has:
   - `SNAPSHOT|…`;
   - about 35 `APEX|` lines;
   - **426** `PAGE|` lines (every page outside 50000–79999, the Sales pages included);
   - one `DATA|` line per table;
   - `END|snapshot complete`.

   It takes about 40 seconds.
2. Run `sql/A08_PAGE_DIAGNOSTIC_READ_ONLY.sql` and save the output as `A08_erp_before.txt`. Expected (replica):

   `SUMMARY|pages 426|match 402|match an earlier build 24|differ 0|missing 0|not in the repository build 0|ERP-DEV-2.0 pages not installed yet 80|edited in App Builder (LAST_UPDATED_ON set) 0`

   The earlier builds are:
   - the 23 pages that this release changes, still in their SALES-DEV-1.0 version (`OK EARLIER BUILD|SALES-DEV-1.0 version …`);
   - page 9000, if it carries the documented Configuration Development 1.1 build.

   If your page 9000 has the current build, the line reads `match 403|match an earlier build 23`.

- **STOP if:**
  - `END|snapshot complete` is missing;
  - A08 reports `differ` or `missing` greater than 0. Send both outputs.

## 4. Database scripts
Run each script in SQL Workshop, in this order. On the replica the whole step took under 2 minutes.

| # | File | Statements | Expected |
|---|---|---|---|
| 4a | `sql/F05_INVALID_OBJECT_BASELINE.sql` | 4 | Complete, With Errors 0; one `RECORDED …` line per unrelated invalid object; `GATE F05: OK - invalid objects now: <n>; in the baseline: <n> of <n> …` |
| 4b | `sql/F10_MASTER_EXTENSIONS.sql` | 7 | Complete, With Errors 0; `existing accounts given an account type and normal balance from their class: <n>`; `GATE F10: OK - …` |
| 4c | `sql/F20_FINANCE_TABLES.sql` | 47 | Complete, With Errors 0; `GATE F20: OK - …` |
| 4d | `sql/F30_SHARED_INTEGRATION.sql` | 12 | Complete, With Errors 0; `GATE F30: OK - …` |
| 4e | `sql/F31_PACKAGES_AND_VIEWS.sql` | 68 | Complete, With Errors 0; `GATE F31: OK - …` |
| 4f | `sql/F35_AUDIT_TRIGGERS.sql` | 54 | Complete, With Errors 0; `GATE F35: OK - …` |
| 4g | `sql/F40_REFERENCE_DATA.sql` | 4 | Complete, With Errors 0; `GATE F40: OK - …` |
| 4h | `sql/F50_SOURCE_INTEGRATION_CHECK.sql` | 2 | read only: one `OK …` line per Purchase, Inventory and Sales function and column Finance reads; `RESULT: the source interface read by Finance is present. Nothing was posted.` |

What the scripts change:
- **4a** creates the installation control tables `AFD_FIN_INSTALL_BASELINE` and `AFD_FIN_INSTALL_BASELINE_OBJ` and records
  every invalid object once. It refuses while an ERP object is invalid.
- **4b**:
  - re-creates the access-grant check constraint as a superset with the Finance capabilities, so every existing
    grant stays valid;
  - adds the ledger columns of the chart of accounts and fills them for existing accounts (see the introduction);
  - re-creates the account-class constraint as a superset.
- **4c** adds the 26 `AFD_FIN_*` tables.
- **4d** installs the shared `AFD_CORE` (module-aware, with the ledger-master access check) and `AFD_AI` packages. The
  ledger masters (chart of accounts, cost centres, projects, budgets) become editable by a Finance administrator
  or financial controller as well as a Purchase administrator.
- **4e** installs:
  - 11 Finance packages, 25 views and the guard triggers;
  - the read-only Business Intelligence package `AFD_BI`;
  - the Assistant and Help Centre packages `AFD_ASSIST` and `AFD_HELP`;
  - the page-header extension `AFD_UI_EXT`, whose standard body shows nothing.
- **4f** adds the audit triggers of the Finance tables.
- **4g** inserts the account-role catalogue, the 6 Finance document types and the component registration. Existing
  rows are reused, never duplicated.

Every script checks what already exists, so running one again is safe. On the replica, a full second run of F05–F90:
- updated 0 accounts;
- kept the recorded baseline;
- passed every gate.

**Guards.**
- Every script from F10 on refuses to change anything before the baseline exists: `ORA-20004 F10: the invalid-object
  baseline is not recorded. …`. Tested on the replica: nothing was changed.
- Every script refuses in any schema other than WKSP_LABAIK: `ORA-20001: Wrong parsing schema.`
- Each script ends with the invalid-object gate. If the gate fails, the script ends with `ORA-20005 Invalid-object gate
  failed after <script>` and one `STOP` line per blocking object.

- **STOP if:**
  - **With Errors** is greater than 0;
  - a `GATE` line says `STOP` or is missing.

  Run the same script once more. If the error remains, stop and keep the results page.

## 5. Database verification (read only)
Run `sql/F90_POST_INSTALL_VERIFY.sql` (1 statement).

- **Expected:** the last line is `RESULT: Finance database layer verified.` The check lines are:
  - `OK finance tables 26 of 26`;
  - `OK valid finance package bodies 11 of 11`;
  - `OK valid finance views 25 of 25`;
  - `OK enabled finance guard triggers 17 of 17`;
  - `OK enabled finance audit triggers 50 of 50`;
  - `OK ledger-master triggers with Finance access: 4 of 4`;
  - `OK invalid AFD objects: 0`;
  - `GATE F90: OK - …`;
  - `OK account role catalogue: 48`;
  - `OK finance document types: 6 of 6`;
  - `OK component registration: 1`.

  It also prints these INFO lines:
  - `INFO companies with Finance active: 0 (activation is a separate, owner-authorised step)`
  - `INFO posted journals: 0`
  - `INFO historical events awaiting review (never posted automatically): 0`
- **Optional tests:** each rolls back everything it creates.
  - `sql/F80_FUNCTIONAL_TESTS.sql`: `SUMMARY: … passed, 0 failed …`. Checks that need business documents of a kind
    your companies do not have are reported as `SKIP`.
  - `sql/B80_BI_METRIC_TESTS.sql`, `sql/H80_ASSIST_TESTS.sql`, `sql/H82_PAGE_GUIDE_TESTS.sql`: `… 0 failed`.
- **STOP if:** the last line is not `RESULT: Finance database layer verified.`

## 6. (No demo data)
This release loads no demo data. Finance is activated per company in step 13.

## 7. Module stylesheet (replace the content of one static file)
The new pages use the module stylesheet that the application CSS File URLs already load
(`#APP_FILES#aferp-modules#MIN#.css`).

1. Go to **App Builder → 165858 → Shared Components → Static Application Files** and open `aferp-modules.css`. It is
   at the root level, 10,305 bytes (the SALES-DEV-1.0 file).
2. Replace its content with `static-files/aferp-modules.css` of this release (18,431 bytes) and click
   **Save Changes**. APEX regenerates `aferp-modules.min.css` (15,782 bytes on the replica).

The new file keeps every line of the SALES-DEV-1.0 file unchanged. It adds the Finance, Business Intelligence, Help
Centre, layout and navigation rules.

**APEX side effect (expected, as in earlier releases).** Saving a static file makes APEX:
- raise the application's file version, so browsers load the new file;
- reset the checksum salt. A record-page link copied **before** this step (a URL with `cs=`) stops working; pages
  opened from the menu are not affected.

## 8. APEX preflight and target ids (read only)
1. Run `sql/A05_APEX_PREFLIGHT_READ_ONLY.sql`. Expected last line: `RESULT: ready for the ERP-DEV-2.0 APEX import.`

   The script checks that:
   - Configuration/platform 113, Purchase 101, Inventory 94 and Sales 118 pages are present, and `Finance, Business
     Intelligence and Help Centre pages already present: 0 (first installation)`;
   - **every one of the 426 existing pages** matches the SALES-DEV-1.0 release, this release, or a documented earlier
     build, **page by page**. Replica:
     `INFO  existing pages: 404 with the same signature in both releases; 21 in the SALES-DEV-1.0 version; 0 already in this release's version; 1 of a documented earlier build`;
   - no page that the import replaces was saved in App Builder;
   - the Navigation Menu (182 entries) and the Navigation Bar (5 entries) were not edited;
   - the page group, authorization and theme templates exist;
   - the Sales, Finance, Business Intelligence, Assistant, Help Centre and page-header packages are valid;
   - the invalid-object gate passes;
   - the stylesheet: `INFO  aferp-modules.css is identical to static-files/aferp-modules.css of this release (18431 bytes)`.

   - **STOP if:** any line starts with `STOP`.
     - `STOP  page <n> (<name>) differs …`: run A08 and send both outputs.
     - `STOP  page <n> … was saved in App Builder and this import replaces it`: send the output. The import would
       overwrite that edit.
     - `STOP  module stylesheet: … lacks the rules of this release …`: step 7 was not completed. On the replica this was
       the only STOP before step 7.
2. Run `sql/A07_TARGET_COMPONENT_IDS_READ_ONLY.sql` and copy the output, from `AFTARGET|1` to the `END|` line, into
   `A07_output.txt`. It is about 3,800 lines:
   - your ids;
   - the names of the regions, items and buttons of the 210 pages this release changes;
   - several `DETAIL|` lines.

## 9. Offline generation of the component file
1. Open `apex/APEX_COMPONENT_RETARGET.html` in a desktop browser. It works offline and sends nothing.
2. Paste `A07_output.txt` and click **Check and generate**.

- **Expected:** `The component file is ready.` The report shows:
  - your workspace, application 165858 and schema WKSP_LABAIK;
  - `Theme templates used: 13, all present in the target with the same ids`;
  - `Pages: 290 in the file; 80 new (50000 .. 70100); 210 replaced`, followed by one entry per replaced page with
    `all kept by name`. Every region, item and button of each replaced page is in the new version;
  - `List "Navigation Bar": … (5 entries now, 6 after import; 1 added, 0 removed)`;
  - `List "Navigation Menu": … (182 entries now, 230 after import; 48 added, 0 removed)`.
- Click **Download component file** to save `f165858_components.sql` (about 4.1 MB). The page shows its sha256. It
  differs on every generation, because new components get a fresh id offset.
- **STOP if:** the page shows `No file was generated` or an `ERROR:` line. Nothing has been changed.
- **Command-line equivalent:**
  `node apex/generator/apex_retarget.js generate --template apex/generator/reference_f165858.sql --source apex/generator/reference_a07.txt --target A07_output.txt --owned 50000-79999 --out f165858_components.sql`

## 10. App Builder import
1. Go to **App Builder → Import**, choose `f165858_components.sql` (**Database Application, Page or Component
   Export**), then **Next**.
2. Check that the screen shows **Import Application Components**, with Workspace ID, Application 165858 and Version
   2026.04.07 filled in.
3. Choose **Replace Application Components** for 165858, then **Install**.

- **Expected:** `Application components successfully imported.` On the replica it took 33–34 seconds.
- **STOP if:**
  - the header fields are blank;
  - the target is not 165858;
  - the import ends with an error.

## 11. Page count
In SQL Workshop → SQL Commands run:
`select count(*) from apex_application_pages where application_id = 165858;`

- **Expected:** **506** (426 before plus 80 new pages). The Navigation Menu has 230 entries and the Navigation Bar 6.
- **STOP if:** the count is not 506.

## 12. After comparison
1. Run `sql/A08_PAGE_DIAGNOSTIC_READ_ONLY.sql`. Expected (replica):

   `SUMMARY|pages 506|match 504|match an earlier build 2|differ 0|missing 0|not in the repository build 0|ERP-DEV-2.0 pages not installed yet 0|edited in App Builder (LAST_UPDATED_ON set) 0`

   The two earlier builds are:
   - page 9000 (as before);
   - page 0, the global page: `ERP-DEV-2.0 imported through App Builder: the component export does not name a page
     template for the global page, so App Builder gives it the theme default (Standard) …`. The global page is never
     shown by itself, and its regions are exactly this release's.

   If your page 9000 has the current build: `match 505|match an earlier build 1`.
2. Run `sql/A05_APEX_PREFLIGHT_READ_ONLY.sql`. Expected:
   - `Finance, Business Intelligence and Help Centre pages already present: 80`;
   - `existing pages: 404 with the same signature in both releases; 0 in the SALES-DEV-1.0 version; 21 already in this release's version`;
   - `RESULT: ready for the ERP-DEV-2.0 APEX import.`
3. Run `sql/F90_POST_INSTALL_VERIFY.sql` again: `RESULT: Finance database layer verified.`
4. Run `sql/A06_PRESERVATION_SNAPSHOT_READ_ONLY.sql`, save it as `A06_erp_after.txt`, and compare it line by line with
   `A06_erp_before.txt` (any text-compare tool).

Lines allowed to differ:

| Line | Why |
|---|---|
| `SNAPSHOT|…` | time stamp |
| `APEX|APEX_APPLICATIONS|…` | file version raised by step 7 (APEX). Nothing else in the application attributes changes. |
| `APEX|APEX_APPLICATION_LISTS|…`, `APEX|APEX_APPLICATION_LIST_ENTRIES|…` | 48 entries added to the Navigation Menu and 1 to the Navigation Bar; none removed |
| `PAGE|0|Global Page|…` | the global page: page-header extension slot, interface regions and breadcrumbs |
| `PAGE|8010|…` … `PAGE|8200|…` (the 20 platform administration pages) | breadcrumbs added to the page header |
| `DATA|AFD_ACCOUNT_REFS|…` | same row count; ledger columns of existing accounts filled once (see the introduction) |
| `DATA|AFD_AUDIT_TRAIL|…` | rows added: one audit entry per updated account |
| `DATA|AFD_CFG_DOCUMENT_TYPES|…` | 6 Finance document types added |
| `DATA|AFD_SCHEMA_COMPONENTS|…` | 1 component registration added |
| further `DATA|AFD_…` lines | only when the application was used between the snapshots: **rows added only** |

On the replica, exactly the lines above differed:
- 2 APEX list lines, `APEX_APPLICATIONS`, 21 PAGE lines and 4 DATA lines;
- of the 641 lines, every other one was identical.

The other 189 replaced pages changed only in layout attributes (column spans, compact layout), which A06 does not
fingerprint. A08 and the by-name review of step 9 cover them.

- **STOP and report if:**
  - any other `PAGE|` line differs;
  - any `DATA|` line shows **fewer** rows;
  - `AFD_ACCOUNT_REFS` shows a different row count.

## 13. Acceptance testing
Sign in as the application owner (an administrator of a company). Use a synthetic or test company for the Finance
steps.

**Navigation and interface (every module):**
1. The navigation menu shows the functional groups: Configuration, Purchase, Inventory, Sales, Finance, Analytics
   and Help, each with its sections. The current page is highlighted.
2. A record page shows breadcrumbs, and the navigation bar shows **Help**.
3. A Configuration form (Company, 1021), a Purchase form, an Inventory form and a Sales form open with the compact
   layout. Every field from before is still there.
4. On a phone-width window, the menu collapses and forms stack into one column.
5. Light and dark theme both read well.

**Dashboards (Business Intelligence):**

6. Executive dashboard (60000) gives the consolidated overview of every module.
7. Sales (60100), Purchase (60200), Inventory (60300) and Finance (60400) analytics open, with KPIs, trend charts and
   drill-down links. Metric definitions (60900) explain each figure.

**Help Centre and Assistant:**

8. Help Centre (70000), Page guide (70002, choose any page), A to Z index (70003), Workflows (70004) and the
   Assistant (70100) answer from the application's own data. Nothing is sent outside.

**Finance (setup only, nothing posts until you activate):**

9. Finance (50000) opens. The company status is **SETUP**.
10. Finance access (50080): grant `FIN_CONTROLLER` for the test company. Access grants can be changed only by a
    Finance administrator of the company or the application owner.
11. Finance setup (50010):
    - apply the standard chart of accounts;
    - map the account roles (50030);
    - set the go-live date and **Activate**.

    Events of earlier dates appear in the Integration monitor (50400) as **HISTORICAL**. They are never posted
    automatically; post them one by one after review, or mark them not applicable.
12. Journals (50102): create a balanced journal and submit it. A second user approves it (or you, only where
    self-approval is on). An unbalanced journal is refused.
13. Financial reports (50800): the trial balance balances. The balance sheet and the profit and loss open, and the
    Day book shows the journal.
14. Period close (50500): run the checklist. A warning can be waived only with a reason (50502).

Expected:
- no error page;
- no posting before activation;
- every pre-existing Configuration, Purchase, Inventory and Sales page works as before.

---

## If you need to go back
- **APEX:**
  - the new pages and the navigation entries can stay; they do nothing for users without Finance access;
  - the 210 replaced pages keep every region, item and button of SALES-DEV-1.0;
  - importing the step 1 export is a full application replacement: do it only with the developer, and only if
    existing pages were damaged.
- **Database:**
  - the Finance objects can stay; they are inert while Finance is in SETUP;
  - `sql/F99_ROLLBACK_EMPTY_INSTALL.sql` removes them, including the baseline tables, **only while every Finance table
    is empty**. Otherwise it refuses and changes nothing;
  - it keeps the shared packages (`AFD_CORE`, `AFD_AI`, `AFD_UI_EXT`) and the added chart-of-accounts columns, and
    never touches Configuration, Purchase, Inventory or Sales tables.
