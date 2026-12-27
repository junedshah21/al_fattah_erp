# Al Fattah ERP — ERP-DEV-2.0 (integrated incremental release for Application 165858)

**Starting point:** the hosted Application 165858 at SALES-DEV-1.0, with 426 pages:

| Pages | Module |
|---|---|
| 113 | Configuration and platform |
| 101 | Purchase |
| 94 | Inventory |
| 118 | Sales |

**Result:** 506 pages. The same application, page ids, aliases, data, settings and integrations.

| Part | What it adds or changes |
|---|---|
| Finance & Accounting | 67 pages (50000–50813); 26 `AFD_FIN_*` tables; 11 packages; automatic double-entry posting of Purchase, Inventory and Sales events **after** a company activates Finance; period close, bank reconciliation, fixed assets, statements. Nothing is posted during installation. |
| Business Intelligence | 7 pages (60000–60900): Executive dashboard (consolidated), Sales, Purchase, Inventory and Finance analytics with KPIs, trends, funnels and drill-downs, Configuration overview, metric definitions. Read only. |
| Help Centre and ERP Assistant | 6 pages (70000–70100): guides for every page, module workflows, A to Z index, troubleshooting, and a deterministic, read-only assistant. No paid AI and no external call. |
| Global interface | compact native APEX form layouts sized to each field, breadcrumbs, the grouped navigation menu (230 entries, none removed), the Help entry in the navigation bar, page-entry and loading feedback without artificial delays, responsive and dark-theme rules. 210 existing pages are replaced, and each keeps every region, item and button by name. |

## Contents

| Path | What |
|---|---|
| `INSTALLATION.md` | **step-by-step hosted installation guide** (apex.oracle.com, owner only) |
| `TEST_RESULTS.md` | actual test results, including two full rehearsals on the replica of the hosted application |
| `sql/F00…F99` | database scripts:<br>• F00 preflight (read only)<br>• F05 invalid-object baseline<br>• F10–F40 installation<br>• F50 source check (read only)<br>• F90 verification (read only)<br>• F99 empty-install rollback |
| `sql/F80, B80, H80, H82` | optional database tests; each rolls back everything it creates |
| `sql/A05…A08` | read-only APEX checks:<br>• A05 preflight<br>• A06 preservation snapshot<br>• A07 target ids<br>• A08 per-page diagnostic |
| `sql/A08_REFERENCE_COMPONENTS.txt` | component listing of every page of this build, to identify a differing component |
| `apex/APEX_COMPONENT_RETARGET.html` | offline generator of the component file for your own workspace and application |
| `apex/generator/` | its inputs:<br>• genuine native component export of the reference application (290 pages and the two navigation lists)<br>• reference A07 output<br>• command-line generator |
| `apex/app/`, `apex/IMPORT_FILES.txt` | **ZIP only:** the complete generated APEXlang application and the file list of the local SQLcl route |
| `static-files/` | `aferp-modules.css` and `.min.css`: every SALES-DEV-1.0 line kept, new rules added |
| `docs/` | finance, ui, analytics and help documents of this release |
| `tests/` | browser and database tests (local QA instances only) |
| `SHA256SUMS.txt` | checksums |

## Safety
- No application is deleted, replaced or reinstalled. Application attributes, authentication, authorization, the theme
  and the application settings are not imported.
- No table is dropped or truncated, and no existing row is removed. The only existing rows that change are the
  chart-of-accounts rows: the new ledger columns are filled from each account's class, once, audited. See
  INSTALLATION.md.
- Finance stays in SETUP for every company until a financial controller activates it. Events from before the go-live
  date are never posted automatically.
- No DBMS_CRYPTO dependency, no paid service, no external call, no credentials in any file.
- Development release with synthetic data. No statutory compliance certification is claimed: tax and accounting
  outputs need review by a qualified professional before real use.
