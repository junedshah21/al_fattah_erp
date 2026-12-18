# Purchase Management: installing into your hosted Application 165858 (apex.oracle.com)

Package: `AL_FATTAH_PURCHASE_PURCHASE-DEV-1.0` (built by `tools/afgen/purchase_package.py`).
Target: apex.oracle.com, workspace LABAIK, parsing schema WKSP_LABAIK, Application 165858 (alias AL-FATTAH-DEV).

This procedure uses only the two tools apex.oracle.com gives you: **SQL Workshop** (for database scripts)
and **App Builder** (for the APEX pages). It needs no SQLcl, no database connection from outside and no
paid service. Application 165858 is not deleted, replaced or reinstalled:
- The database scripts only add objects. They never drop, truncate or alter existing ones.
- The App Builder step imports a *component* file into the existing application. It creates or replaces
  only the components it names: the 101 Purchase pages (30000–30205), page 2 (Modules) and the navigation menu.
- Page 1, the Configuration pages, the other shared components, the application settings and all
  Configuration records stay as they are.

## What changes

| Area | Change | What stays as it is |
|---|---|---|
| Database (WKSP_LABAIK) | 24 shared foundation tables (items, warehouses, cost centres, budgets, AI tool catalog and call log…), 43 `AFD_PUR_*` tables, 10 packages, 23 views, 122 triggers (100 audit, 22 guard) | All existing tables. 17 Configuration tables are *read* as masters (P00 checks that they exist). |
| Reference data | 11 Purchase document types in `AFD_CFG_DOCUMENT_TYPES`, 11 Incoterms® 2020 codes and 5 read-only AI tool descriptions, inserted only where missing | Existing rows are never updated or deleted. |
| APEX pages | 101 new pages, 30000–30205 | No existing page id is reused. |
| APEX navigation menu | 23 Purchase entries added | The other entries are unchanged (the import contains them unchanged). |
| APEX page 2 (Modules) | The Purchase card becomes available | Imported as one page. |
| Static files | `css/aferp-modules.css` and `css/aferp-modules.min.css` | Other static files and the application CSS settings are not changed. |

## Before you start
- Unzip the package on your computer. The steps below name files inside it.
- Sign in to the LABAIK workspace on apex.oracle.com as a developer.
- Allow about one hour. Do the steps in order, and do not skip a check. If a check fails, stop
  and send the output. Running a step again is safe, but do not continue past a failed check.

## Step-by-step

### Step 1: Back up the application (App Builder)
1. App Builder → Application 165858 → **Export / Import** → **Export**.
2. Keep the downloaded file somewhere safe. It is a safety copy only; this procedure never asks you to import it.

### Step 2: Take the "before" snapshot (SQL Workshop, read only)
1. SQL Workshop → **SQL Scripts** → **Upload** `sql/A06_PRESERVATION_SNAPSHOT_READ_ONLY.sql` → **Run** → **Run Now**.
2. Open the result (**View Results**). Copy all output lines into a text file named `snapshot-0-before.txt`.

The snapshot lists one line per item, with a hash of its contents: 35 kinds of shared components, every page below 30000, and every non-Purchase table (row count plus content hash). It changes nothing.

### Step 3: Install the database layer (SQL Workshop → SQL Scripts)
Upload and run each script in this order. For each run, the **Errors** column must show 0. If it does not,
open the results and stop.

| Order | Script | What it does | Check |
|---|---|---|---|
| 1 | `sql/P00_PREFLIGHT_READ_ONLY.sql` | Read only: schema, Configuration tables, existing objects | No `STOP:` line |
| 2 | `sql/P10_SHARED_FOUNDATIONS.sql` | Shared foundation tables (create if missing) | Errors 0 |
| 3 | `sql/P20_PURCHASE_TABLES.sql` | Purchase tables, constraints, indexes | Errors 0 |
| 4 | `sql/P30_PACKAGES_AND_VIEWS.sql` | Packages (AFD_CORE, AFD_PRINT, AFD_AI, AFD_PUR, AFD_PUR_SRC, AFD_PUR_RCV, AFD_PUR_AP, AFD_PUR_UI, AFD_PUR_PRINT, AFD_PUR_AI), guards, views | Errors 0 |
| 5 | `sql/P35_AUDIT_TRIGGERS.sql` | Audit and company-authorization triggers | Errors 0 |
| 6 | `sql/P40_REFERENCE_DATA.sql` | Document types, Incoterms, AI tool catalog (insert where missing) | Errors 0 |
| 7 | `sql/P60_SYNTHETIC_DEMO_DATA.sql` | **Optional.** Synthetic company AFPDEMO with labelled sample records and two demo print templates | Errors 0 |
| 8 | `sql/P90_POST_INSTALL_VERIFY.sql` | Read only | Last line `RESULT: Purchase database layer verified.` |

Notes:
- SQL Scripts skips SQL*Plus-only commands such as `set` and `prompt` and lists them as ignored. That is expected.
- Do not run `P80_FUNCTIONAL_TESTS.sql` or `P99_ROLLBACK_EMPTY_INSTALL.sql` here. P80 is for development
  databases. P99 is only for removing an empty installation.
- Then run A06 again and save its output as `snapshot-1-after-database.txt`. Compared with snapshot 0, only `DATA|`
  lines may differ:
  - new lines for the newly created shared tables;
  - `AFD_CFG_DOCUMENT_TYPES` with 11 more rows;
  - if you ran P60, the synthetic company rows (`AFD_SAAS_COMPANIES`, branches, departments, financial years,
    exchange rates, tax codes, approval workflow and levels, document sequences, document templates).

  No `APEX|` or `PAGE|` line may change.

### Step 4: APEX preflight (SQL Workshop, read only)
Run `sql/A05_APEX_PREFLIGHT_READ_ONLY.sql` the same way. Continue only if it ends with
`RESULT: ready for the Purchase APEX import.` A `STOP` line means that something in 165858 differs from
what the package expects (for example, the navigation menu was edited in App Builder). Do not import in that case.
Send the output instead.

### Step 5: Static files (App Builder)
Shared Components → **Static Application Files**:
- If `css/aferp-modules.css` is not listed yet, click **Create File** and upload
  `static-files/css/aferp-modules.css`, with the directory set to `css`. Do the same for `aferp-modules.min.css`.
- If the files are already listed (an earlier installation), open each one and replace its content with the new
  file.

Do not change other files or the application's CSS settings.

### Step 6: Import the Purchase components (App Builder)
1. App Builder → **Import**.
2. Drag in `apex/PURCHASE_COMPONENTS_165858.sql`.
   - **File type:** *Application, Page or Component Export*.
   - Click **Next**.
3. App Builder shows **Import Application Components**. In **Import Into Application**, make sure that
   **165858** is selected. Click **Next** or **Install**.
4. The confirmation page **Replace Components** names the application. Check that it says
   **Application 165858**, then click **Replace Application Components**.
5. Wait until App Builder shows **"Application components successfully imported."** In testing this took
   20–50 seconds.

This file replaces only the components listed in its header: page 2, the Purchase pages and the navigation
menu. Every other reference is looked up by name in your application. The file contains no application
id, workspace id or component id of another environment.

Do **not** import the full application ZIP and do **not** use "Replace existing application". Neither is needed.

### Step 7: Take the "after" snapshot and compare (SQL Workshop, read only)
Run A06 again and save the output as `snapshot-2-after-apex.txt`. Compare it with
`snapshot-1-after-database.txt` in any text-compare tool on your computer. Only these lines may differ:
- `APEX|APEX_APPLICATION_LISTS|…` (the navigation menu content)
- `APEX|APEX_APPLICATION_LIST_ENTRIES|…` (23 more entries)
- `PAGE|2|…` (Modules)

Every other `APEX|`, every other `PAGE|` line (all Configuration pages and page 1) and every `DATA|` line must be
identical.

### Step 8: Check the result
1. Run A05 again. It reports 101 Purchase pages and an unchanged signature for the non-Purchase pages.
2. Sign in to the application. Then check:
   - **Purchase** appears in the menu and on the Modules page.
   - In the light and dark themes, open the Purchase workspace, a requisition, an order and the approval inbox.
   - On an order, click **Print**. The print page names the layout it used.
   - Purchase setup → **AI assistant readiness** says *No AI service is connected*.
   - On a list such as Purchase orders, use Actions → Download → CSV.
3. Configuration pages: open a few you use often (for example Companies, Currencies, Document templates).
   They should look and behave as before.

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
- APEX: App Builder reports an error if the component import fails. Send the message. The Configuration pages and
  page 1 are not part of the import.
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
- **Locally verified** on Oracle Database 23ai Free with APEX 26.2 and an isolated copy (965858) of the application:
  - every step above, including the App Builder component import with a temporary local developer account;
  - the A06 comparison;
  - the browser tests.

  See TEST_RESULTS.md.
- **Not run on apex.oracle.com:** the package was not installed on your hosted workspace, because this
  environment cannot reach apex.oracle.com. In particular, two limits there were not tested:
  - the hosted SQL Scripts upload limit (the largest script, P30, is about 0.3 MB);
  - the App Builder import limit (the component file is about 3.4 MB).

  If either upload is refused, send the message.
