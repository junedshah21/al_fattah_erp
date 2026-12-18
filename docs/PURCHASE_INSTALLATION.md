# Purchase Management — incremental installation into Application 165858

Package: `AL_FATTAH_PURCHASE_PURCHASE-DEV-1.0` (built by `tools/afgen/purchase_package.py`).
Target: workspace LABAIK, parsing schema WKSP_LABAIK, Application 165858 (alias AL-FATTAH-DEV).

This installs Purchase *into* the existing application. Application 165858 is never deleted or
recreated. Configuration pages, Configuration records and existing settings are not changed. Every database script
is additive: it creates missing objects only and never drops, truncates or alters existing ones.

## What the package changes

| Area | Change | Existing content |
|---|---|---|
| Database (WKSP_LABAIK) | 22 shared foundation tables (items, warehouses, cost centres, budgets…), 43 `AFD_PUR_*` tables, 6 packages, 23 views, 120 triggers (100 audit, 20 guard) | Untouched. 17 Configuration tables are *read* as masters (P00 checks they exist). |
| Reference data | 11 Purchase document types added to the Configuration table `AFD_CFG_DOCUMENT_TYPES` and 11 Incoterms® 2020 codes, inserted only where missing. Numbering rows are added to `AFD_CFG_DOCUMENT_SEQUENCES` the first time a company creates each Purchase document type | Existing rows are never updated or deleted. P99 leaves these added Configuration rows in place |
| APEX pages | 100 new pages 30000–30205 | No existing page id is reused |
| APEX navigation menu | 23 Purchase entries added (97 → 120 entries) | Imported as one list file: see step 3 preflight |
| APEX page 2 (Modules) | Purchase card becomes available | Imported as one page file: see step 3 preflight |
| Static files | `css/aferp-modules.css` and `css/aferp-modules.min.css` added | Existing static files and application CSS settings are not changed |

Page 1 (Home), application attributes, authentication, authorization schemes, LOVs, templates and all other
pages are **not** imported.

## Steps

### 1. Back up (owner)
1. App Builder → Application 165858 → Export/Import → Export. Keep the file.
2. Note the current page count (App Builder shows it) and the navigation menu entry count.

### 2. Database (SQL Workshop → SQL Scripts, or SQLcl/SQL*Plus as WKSP_LABAIK)
Run in this order. In SQLcl/SQL*Plus each script stops at the first error. SQL Workshop lists errors in the
run results; if any appear, stop and send the results.

| Order | Script | Purpose |
|---|---|---|
| 1 | `sql/P00_PREFLIGHT_READ_ONLY.sql` | Read only: schema, required Configuration tables, existing Purchase objects |
| 2 | `sql/P10_SHARED_FOUNDATIONS.sql` | Shared item/warehouse/budget foundations (create if missing) |
| 3 | `sql/P20_PURCHASE_TABLES.sql` | Purchase tables, constraints, indexes |
| 4 | `sql/P30_PACKAGES_AND_VIEWS.sql` | AFD_CORE, AFD_PUR, AFD_PUR_SRC, AFD_PUR_RCV, AFD_PUR_AP, AFD_PUR_UI, guards, views |
| 5 | `sql/P35_AUDIT_TRIGGERS.sql` | Audit and row-level company authorization triggers |
| 6 | `sql/P40_REFERENCE_DATA.sql` | Purchase document types and Incoterms codes (insert where missing) |
| 7 | `sql/P60_SYNTHETIC_DEMO_DATA.sql` | Optional: synthetic company AFPDEMO with labelled sample records |
| 8 | `sql/P90_POST_INSTALL_VERIFY.sql` | Read only: must end with `RESULT: Purchase database layer verified.` |

`P80_FUNCTIONAL_TESTS.sql` is for development databases: it runs 116 business-rule tests and rolls all
test data back. `P99_ROLLBACK_EMPTY_INSTALL.sql` removes Purchase objects **only while every Purchase table
is empty**; it refuses otherwise and never touches Configuration objects.

### 3. APEX preflight (read only)
Run `sql/A05_APEX_PREFLIGHT_READ_ONLY.sql` in SQL Workshop. It checks:
- application 165858 exists and the APEX release reads APEXlang files (26 or later)
- whether Purchase pages already exist (first install or upgrade)
- the 112 non-Purchase pages other than page 2 match the repository build (content signature)
- the navigation menu and page 2 have not been edited in App Builder
- the page group, authorization scheme and Universal Theme templates the Purchase pages use exist
- whether the module stylesheets are uploaded

Continue only when it prints `RESULT: ready for the Purchase APEX import.` On any `STOP` line, do not
import. Send the full output instead: it is the one piece of information needed to adapt the import.

### 4. Static files (App Builder, manual)
Shared Components → Static Application Files → Upload `static-files/css/aferp-modules.css` and
`static-files/css/aferp-modules.min.css` into directory `css/`. Do not change existing files or the
application CSS settings. Purchase pages load the stylesheet themselves.

### 5. APEX components
Import exactly the files listed in `apex/IMPORT_FILES.txt` from the complete application folder `apex/app`.

**Route A: SQLcl (verified).** This needs a SQLcl connection to the workspace schema. From inside `apex/app`:

```
sql WKSP_LABAIK@<connect-string>
apex import -input "<full path to apex/app>" -id 165858 -alias al-fattah-dev -workspace LABAIK -files "pages/p30*.apx shared-components/lists/navigation-menu.apx pages/p00002-eval-2.apx"
```

The `-files` list must be a single quoted string and the command must be run from inside the folder.

**Route B: App Builder (not verified).** APEX 26.2 App Builder import of a *partial* APEXlang ZIP into an
existing application was not tested: no App Builder developer account was available in the test instance.
Do not use App Builder "Replace existing application" with the full ZIP as a shortcut. It replaces every
page and shared component of 165858. See "Owner decision" below.

Not available: the PL/SQL API `apex_application_install.install` rejects APEXlang file sets, even a
complete unmodified export. This was tested on APEX 26.2. Classic SQL page exports from another
environment are not portable either, because component ids differ between imports. Both were tested,
and neither is offered.

### 6. Verify
1. Run `sql/A05_APEX_PREFLIGHT_READ_ONLY.sql` again. It should report 100 Purchase pages, 120 menu entries
   and an unchanged signature for the non-Purchase pages.
2. Sign in, open **Purchase** from the menu and the Modules page. In light and dark theme, check the
   workspace KPIs, a requisition, an order and the approval inbox.
3. Optional on a test instance (never against production): the browser tests in `tests/`, described in TEST_RESULTS.md.

## Owner decision needed (one request)
Before step 5, tell us which applies:
1. **SQLcl can connect to WKSP_LABAIK** (for example an Autonomous Database with a wallet). Use Route A.
2. **Only App Builder is available** (apex.oracle.com does not accept direct database connections). Then
   either provide a temporary App Builder developer login on a *copy* of 165858, so the partial ZIP import
   can be verified first, or approve a full-application replacement. Only consider replacement after A05
   shows an identical signature (no OK/STOP differences) and with the step-1 export kept. It keeps all table data.

## Recovery
- APEX: re-import the step-1 export into 165858.
- Database: Purchase objects are separate from Configuration objects. `P99_ROLLBACK_EMPTY_INSTALL.sql`
  removes them while they hold no records. With records present, keep the objects: the Purchase pages
  can be removed from the application without data loss.

## Platform restrictions in this edition
- DBMS_CRYPTO is unavailable. Supplier bank accounts keep only the last four digits; no full account
  numbers are stored.
- No e-mail, payment, bank, ledger or external API calls. Finance, Inventory and payments receive
  *pending integration events* only (screen 30202). No stock balances, postings or settlements are created.
- Notifications are in-application only (screen 30204).
- No paid AI services are used or enabled.
- Tax rates come from the Configuration tax codes. No jurisdiction-specific tax engine or e-invoicing
  compliance is claimed.
