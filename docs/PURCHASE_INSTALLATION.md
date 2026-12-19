# Purchase Management: installing into your hosted Application 165858 (apex.oracle.com)

Package: `AL_FATTAH_PURCHASE_PURCHASE-DEV-1.1` (built by `tools/afgen/purchase_package.py`). It replaces 1.0.
Target: apex.oracle.com, workspace LABAIK, parsing schema WKSP_LABAIK, Application 165858 (alias AL-FATTAH-DEV).

This procedure uses only the two tools apex.oracle.com gives you: **SQL Workshop** (for database scripts)
and **App Builder** (for the APEX pages). It also uses one offline page that you open in your own browser. It needs
no SQLcl, no database connection from outside and no paid service.

Application 165858 is not deleted, replaced or reinstalled:
- The database scripts only add objects or replace Purchase package code. They never drop, truncate or alter
  existing tables, and they never delete rows.
- The App Builder step imports a *component* file into the existing application. It replaces only the components
  named in its header: the 101 Purchase pages (30000–30205), page 2 (Modules) and the navigation menu.
- Page 1, the Configuration pages, the other shared components, the application settings and all Configuration
  records stay as they are.

## What changed from 1.0, and why
| Problem on apex.oracle.com | Cause | 1.1 |
|---|---|---|
| App Builder: *"File is not a valid Oracle APEX component import file."* Imported File Workspace ID, Application and Version blank. | `PURCHASE_COMPONENTS_165858.sql` was built from the APEXlang compiler output. Its header uses expressions instead of the literal workspace id, application id and owner that App Builder reads. APEX 26.2.0 still imported it; 26.2.2 refuses it. | **Genuine native APEX component export** (SQLcl `apex export-components`) of the tested reference application. An offline page (`apex/APEX_COMPONENT_RETARGET.html`) adapts it to your workspace id, your application's component ids and a fresh id range. You give it the read-only output of `sql/A07_TARGET_COMPONENT_IDS_READ_ONLY.sql`. |
| P30 in SQL Scripts: "With Errors 1" (`PLS-00201 AFD_PUR_AP.ON_DECISION`) | A package body was compiled before a package specification that it uses. The final recompile fixed it, but SQL Scripts still counted the error. | All specifications come first, then views, triggers and bodies. 0 errors. |
| P40 in SQL Scripts: `ORA-20100 The AI tool catalog is maintained by the installer only.` The whole script rolled back, so document types, Incoterms and the AI catalog are missing, and P90 reports `4 check(s) failed`. | The guard on the AI catalog recognised only SQL*Plus/SQLcl sessions as the installer. A SQL Workshop script runs inside an APEX developer session. | `AFD_CORE.installer_context` also recognises an APEX **developer** session of SQL Workshop or App Builder (apps 4500/4000). It checks the user against the workspace's developer list. End-user application sessions are still refused. P40 itself is unchanged. |
| P60 in SQL Scripts: `ORA-20100` from `AFD_CORE.set_test_user` | The same session detection. | The same fix. The demo identity now applies only to the session that set it, and a failed P60 run rolls back and clears it. |

Security is not weakened:
- In an application session (any app other than SQL Workshop or App Builder), and for any APEX user who is not
  an unlocked developer of the workspace, the catalog guard, the row-access checks and `set_test_user` behave as
  before.
- `P80_FUNCTIONAL_TESTS.sql` adds 11 checks for this, covering a real APEX application session. All pass.

## Which path applies to you
- **You already ran 1.0 P00–P40 and P90** (your case): follow **Path A**. Nothing is reinstalled. You re-run three
  database scripts, which is safe, then do the APEX steps.
- **Nothing installed yet:** follow **Path B**.

## Before you start
- Unzip the package on your computer. The steps below name files inside it.
- Sign in to the LABAIK workspace on apex.oracle.com as a developer.
- Allow about one hour. Do the steps in order, and do not skip a check. If a check fails, stop and send the output.
  Running a step again is safe, but do not continue past a failed check.
- How to run a script: SQL Workshop → **SQL Scripts** → **Upload** the file → **Run** → **Run Now**. To see the
  results, open **View Results** and choose the **Detail** view.
- SQL Scripts lists SQL*Plus commands such as `set` and `prompt` as ignored. That is expected.

### Step 1: Back up the application (App Builder)
1. App Builder → Application 165858 → **Export / Import** → **Export**.
2. Keep the downloaded file somewhere safe. It is a safety copy only; this procedure never asks you to import it.

### Step 2: Take the "before" snapshot (SQL Workshop, read only)
Run `sql/A06_PRESERVATION_SNAPSHOT_READ_ONLY.sql`. Copy all output lines into a text file named
`snapshot-0-before.txt`.

The snapshot lists one line per item, with a hash of its contents: 35 kinds of shared components, every page below
30000, and every non-Purchase table (row count plus content hash). It changes nothing.

### Step 3: Database layer

**Path A: upgrade an existing 1.0 installation (do not run P10, P20 or P35 again).**

| Order | Script | What it does | Check |
|---|---|---|---|
| 1 | `sql/P00_PREFLIGHT_READ_ONLY.sql` | Read only | No `STOP:` line |
| 2 | `sql/P30_PACKAGES_AND_VIEWS.sql` | Replaces the Purchase package code, views and guard triggers with 1.1. No table or row is touched. | **With Errors 0** (67 statements) |
| 3 | `sql/P40_REFERENCE_DATA.sql` | Inserts the document types, Incoterms and AI tool catalog that the failed 1.0 run rolled back. Rows that already exist are left alone. | With Errors 0 |
| 4 | `sql/P90_POST_INSTALL_VERIFY.sql` | Read only | Last line `RESULT: Purchase database layer verified.` |
| 5 | `sql/P60_SYNTHETIC_DEMO_DATA.sql` | **Optional.** Synthetic company AFPDEMO with labelled sample records and two demo print templates | With Errors 0 |

**Path B: first installation.**
Run, in order: P00, P10, P20, P30, P35, P40 and P90. P60 is optional.
- P00 and P90 are read only.
- For the others the check is *With Errors 0*.
- P90 must end with `RESULT: Purchase database layer verified.`

Do not run `P80_FUNCTIONAL_TESTS.sql` or `P99_ROLLBACK_EMPTY_INSTALL.sql` here. P80 is for development databases.
P99 is only for removing an empty installation.

Then run A06 again and save it as `snapshot-1-after-database.txt`. Compared with snapshot 0, only `DATA|` lines may
differ:
- `AFD_CFG_DOCUMENT_TYPES`: 11 more rows, if P40 had not completed before.
- Path B only: new lines for the newly created shared tables.
- If you ran P60, the synthetic company rows:
  - `AFD_SAAS_COMPANIES`, branches and departments;
  - financial years, exchange rates and tax codes;
  - the approval workflow and levels, and document templates;
  - shared masters such as items, warehouses and cost centres.

`AFD_AI_TOOLS`, `AFD_INCOTERMS` and `AFD_SCHEMA_COMPONENTS` are installer tables and may also change.
No `APEX|` or `PAGE|` line may change.

### Step 4: APEX preflight (SQL Workshop, read only)
Run `sql/A05_APEX_PREFLIGHT_READ_ONLY.sql`. Continue only if it ends with `RESULT: ready for the Purchase APEX import.`

A `STOP` line means that something in 165858 differs from what the package expects, for example the navigation
menu was edited in App Builder. Do not import in that case; send the output instead.

### Step 5: Static files (App Builder)
Shared Components → **Static Application Files**:
- If `css/aferp-modules.css` is not listed yet, click **Create File** and upload `static-files/css/aferp-modules.css`,
  with the directory set to `css`. Do the same for `aferp-modules.min.css`.
- If they are already listed, open each one and replace its content with the new file.

Do not change other files or the application's CSS settings.

### Step 6: Make the component file for your application (SQL Workshop + your browser)
1. Run `sql/A07_TARGET_COMPONENT_IDS_READ_ONLY.sql`. It is read only. It prints the ids that the import must use:
   your workspace id, application 165858, the navigation menu, page groups, authorization schemes, theme templates,
   the page list and the regions of page 2. It prints no data and no credentials.
2. In the results (Detail view), select everything from the line `AFTARGET|1` down to the line `END|…` and copy it.
3. On your computer, open `apex/APEX_COMPONENT_RETARGET.html` in Chrome, Edge, Firefox or Safari. The page works
   offline and sends nothing anywhere.
4. Paste the A07 output and click **Check and generate**.
   - "The component file is ready" means you can continue. The report lists what will change:
     - 101 new Purchase pages;
     - page 2 replaced, keeping all of its regions;
     - the navigation menu replaced, with 97 entries now and 120 afterwards.
   - "No file was generated" means you should stop and send the report. Nothing has been changed.

     The page refuses whenever the import could lose something of yours. Examples are a navigation entry, or a
     region on page 2, that the package does not contain.
5. Click **Download component file**. You get `f165858_components.sql`. Note the sha256 shown next to the button.

### Step 7: Import the Purchase components (App Builder)
1. App Builder → **Import**.
2. Drag in `f165858_components.sql`.
   - **File type:** *Application, Page or Component Export*.
   - Click **Next**.
3. App Builder shows **Import Application Components**:
   - **Imported File Workspace ID** must show your workspace id. This is the `APP|WORKSPACE_ID` line of A07.
   - **Imported File Application** must show 165858.
   - **Imported File Version** must show 2026.04.07.

   If a field is blank, stop. Then, in **Import Into Application**, make sure that **165858** is selected.
4. The confirmation page **Replace Components** names the application. Check that it says **Application 165858**,
   then click **Replace Application Components**.
5. Wait until App Builder shows **"Application components successfully imported."** In testing this took
   10–20 seconds.

Do **not** import the full application ZIP and do **not** use "Replace existing application". Neither is needed.
Importing the same file again is safe: it replaces the same components again.

### Step 8: Take the "after" snapshot and compare (SQL Workshop, read only)
Run A06 again and save the output as `snapshot-2-after-apex.txt`. Compare it with `snapshot-1-after-database.txt`
in any text-compare tool on your computer. Only these lines may differ:

| Line | Why it changes |
|---|---|
| `APEX\|APEX_APPLICATIONS\|…` | APEX records the latest import format (`LAST_IMPORT_FORMAT` becomes SQL), and step 5 advances the static-file version (`FILES_VERSION`). |
| `APEX\|APEX_APPLICATION_STATIC_FILES\|…` | The two stylesheets of step 5 (2 more files on a first installation). |
| `APEX\|APEX_APPLICATION_LISTS\|…` | The navigation menu entry count. |
| `APEX\|APEX_APPLICATION_LIST_ENTRIES\|…` | 23 more entries. |
| `PAGE\|2\|…` | Modules. |

Every other `APEX|` line, every other `PAGE|` line (all Configuration pages and page 1), and every `DATA|` line must be
identical.

### Step 9: Check the result
1. Run A05 again. It reports 101 Purchase pages and an unchanged signature for the non-Purchase pages.
2. Sign in to the application. Then check:
   - **Purchase** appears in the menu and on the Modules page.
   - In the light and dark themes, open the Purchase workspace, a requisition, an order and the approval inbox.
   - On an order, click **Print**. The print page names the layout it used.
   - Purchase setup → **AI assistant readiness** says *No AI service is connected*.
   - On a list such as Purchase orders, use Actions → Download → CSV.
3. Configuration pages: open a few you use often (for example Companies, Currencies, Document templates).
   They should look and behave as before.

## Later modules (Inventory, Sales, Finance)
Each module release uses the same route:
1. Database scripts run in SQL Workshop (installer context as above).
2. A07 runs.
3. The offline generator builds a native component file for your workspace.
4. App Builder imports it.

Each module has its own page range. The generator refuses to replace anything outside that range without
reviewing it. See `tools/apex-retarget/README.md`.

## Print templates
Purchase documents print through the Configuration table **Document templates**, which pages 1360 and 1361 maintain.
- **Without an active template:** a document type prints with the built-in layout.
- **With templates:** for each company and document type, the print page uses the **Active** template that
  best matches the session language. The order is: exact language, then main language, then English. Within a
  language, the highest version is used.
- **Placeholders:** the Template placeholders section on the print page lists every placeholder, such as
  `{{doc_no}}`, `{{supplier_name}}`, `{{details}}`, `{{lines}}` and `{{totals}}`.
- **Escaping:** text in a template is escaped. HTML typed into a template shows as text.

Page 1360 still says "Stored template text only. No rendering or delivery is enabled." That text belongs to the
Configuration module and is left unchanged. Rendering now happens in Purchase printing. Delivery (e-mail, PDF
service) is still not enabled.

## Self-approval
Self-approval is meant for single-person evaluation. The company setting is **off** by default. When it is on,
it applies only while **no other user** holds approver or administrator access to that company. As soon as a
second approver exists, segregation of duties is enforced whatever the setting says. Only the synthetic demo
company AFPDEMO (P60) has it on.

## AI assistant readiness
The database holds a catalog of 5 read-only Purchase tools. Each tool checks the user's company access, and every
call is logged as metadata only. No inputs or results are stored. No AI service is connected and nothing calls
outside the database. The **AI assistant readiness** page under Purchase setup can preview the tools. Connecting a
real assistant would need a separate, approved decision covering the provider, network access and credentials.

## If something goes wrong
- Stop at the first failed check and send the output of that step. Do not continue to the next step.
- Database: Purchase objects are separate from Configuration objects. Running a script again is safe, because it
  creates only what is missing.
- APEX: App Builder reports an error if the component import fails, and then nothing is imported (tested). Send the
  message. The Configuration pages and page 1 are not part of the import.
- The step 1 export stays your safety copy.

## Platform restrictions in this edition
- DBMS_CRYPTO is unavailable. Supplier bank accounts keep only the last four digits; full account numbers
  are never stored.
- There are no e-mail, payment, bank, ledger or external API calls. Finance, Inventory and payments receive
  *pending integration events* only (screen 30202). No stock balances, postings or settlements are created.
- Notifications appear only inside the application (screen 30204).
- No paid AI services are used or enabled.
- Tax rates come from the Configuration tax codes. No jurisdiction-specific tax engine or e-invoicing compliance
  is claimed.

## What was verified, and where
- **Local Oracle Database 23ai Free with APEX 26.2.0.** This simulates apex.oracle.com as closely as a local
  instance can. Details are in TEST_RESULTS.md.
  - **Workspace HOSTSIM** has its own schema and developer. Application 865858 was imported there through the App
    Builder UI from the Phase 01 APEXlang ZIP, as on apex.oracle.com.
  - **Database layer, through SQL Workshop → SQL Scripts** (not SQLcl):
    - The 1.0 scripts reproduced the hosted failures: P30 with 1 error, P40 failed, P90 with 4 checks failed.
    - Path A then gave P30 67/67 with 0 errors, P40 OK, P90 verified and P60 OK.
    - A second fresh workspace ran Path B, then P80 inside SQL Workshop: 166 passed, 0 failed.
  - **Component file.** A07 ran in SQL Workshop. The file was built twice: once by the Node command line, and
    once by the offline HTML page in Chromium, which made no network request and showed the same sha256 as the
    downloaded file. App Builder then:
    - read the header (workspace id, application, version);
    - imported the file: *Application components successfully imported*;
    - imported the HTML-built file over the existing Purchase pages, leaving every A06 line unchanged;
    - refused, without importing anything, a file carrying another workspace's id.
  - **A06 before and after the import.** Only the lines in step 8 differed.
  - **Browser tests on the imported application:** the crawl, the end-to-end flow, security, UI and closure tests.
- **Not run on apex.oracle.com.** This environment cannot reach apex.oracle.com, so the package has not been
  installed on your hosted workspace. Two hosted limits were not tested:
  - the SQL Scripts upload limit: the largest script, P30, is about 0.3 MB; the local limit is 0.5 MB;
  - the App Builder import of the 1.5 MB component file.

  APEX 26.2.2 on apex.oracle.com is a patch release of the 26.2 version tested here; the file format is 2026.04.07.
