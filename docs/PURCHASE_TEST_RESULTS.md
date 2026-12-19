# Purchase Management — test results

The PURCHASE-DEV-1.1 section below holds the 2026-12-19 runs. The sections after it are the actual results of the
closure-phase runs on 2026-12-18. The final regression on Application 165858
ran from 14:56 to 15:06 UTC. The App Builder route was checked afterwards on the isolated copy 965858.
All tests ran on a **local replica**:
- Oracle Database 23ai Free (FREEPDB1), APEX 26.2 and ORDS;
- Chromium with Playwright 1.63 and Node 22;
- Application 165858 in workspace LABAIK with schema WKSP_LABAIK, built from this branch.

**Nothing here was executed on the hosted workspace.** Hosted installation and acceptance are still owner steps
(see PURCHASE_INSTALLATION.md).

## PURCHASE-DEV-1.1: hosted-compatibility fix (2026-12-19)

These runs reproduce and fix the hosted failures reported for 1.0. All ran on the local replica, Oracle 23ai Free
with APEX 26.2.0 and ORDS. To model apex.oracle.com, they used:
- **two extra workspaces**, each with its own schema and developer account;
- **SQL Workshop → SQL Scripts** in the browser (`tests/e2e/sqlworkshop.js`), never SQLcl, for the Purchase
  scripts. Phase 01 script 02 is 1.4 MB, above the 0.5 MB SQL Scripts limit, so it was loaded with SQLcl as that
  workspace's schema;
- **the App Builder UI** (`tests/e2e/t_appbuilder_import.js`) for every application and component import.

**Nothing was executed on apex.oracle.com.**

### Reproducing the reported problems with the 1.0 files
| Check | Result |
|---|---|
| 1.0 `PURCHASE_COMPONENTS_165858.sql` in App Builder | Imported File Workspace ID, Application and Version **blank**. The tightened `t_appbuilder_import.js` now fails on this. The cause is the APEXlang-generated header (expressions instead of literals). APEX 26.2.2 refuses such a file. |
| 1.0 P30 in SQL Scripts (workspace HOSTSIM) | 67 statements, 66 successful, **With Errors 1**: `PLS-00201: identifier 'AFD_PUR_AP.ON_DECISION' must be declared` |
| 1.0 P40 in SQL Scripts | **With Errors 1**: `ORA-20100: The AI tool catalog is maintained by the installer only`. The whole block rolled back. |
| 1.0 P90 in SQL Scripts | **RESULT: 4 check(s) failed.** Document types, Incoterms, AI catalog and component registration were missing. |
| Native export of 165858 imported into another application (965858) | `Cannot import page; target application is not the source application or a copy of the source application` (copy rule). |

### Database layer 1.1 through SQL Scripts
| Run | P00 | P10 | P20 | P30 | P35 | P40 | P60 | P80 | P90 |
|---|---|---|---|---|---|---|---|---|---|
| **Path A**: workspace HOSTSIM, upgrade of the failed 1.0 state | not repeated | not repeated | not repeated | 67/67, errors 0 | not repeated | 2/2, errors 0 | 3/3, errors 0 | not run | **verified** |
| **Path B**: workspace HOSTSIM2, fresh | errors 0 | 41/41 | 66/66 | 67/67 | 102/102 | 2/2 | 3/3 | **166 passed, 0 failed** (inside SQL Workshop) | **verified** |
| Reference 165858 (SQL*Plus) | | | | 0 compile errors | | | | **173 passed, 0 failed** | **verified** |

The 11 new P80 checks cover the installer context.
- **SQL*Plus session:** recognised as the installer, so the catalog and test-user operations work.
- **Real APEX application session** (created with `apex_session.create_session` for an end user):
  - not recognised as the installer;
  - catalog insert, update and delete are refused with ORA-20100;
  - the call-log update is refused;
  - `set_test_user` is refused;
  - `app_user` is the session user.
- **Test user:** applies only to the session that set it.

In HOSTSIM2 there is no application, so P80 skipped the application-session checks there. On 165858 they ran.

### Component file: native export, retargeted, imported through App Builder
| Step | Result |
|---|---|
| Reference export | SQLcl `apex export-components` of 165858: PAGE:2, 101 PAGE:300xx, LIST navigation-menu. 1,479,561 bytes. 2,647 components defined in the file. Only 2 references point outside it: page group *Workspace* and authorization *page-export*. Generator self-check: literal header, REPLACE mode, no APEXlang calls. |
| Hosted-like target | Workspace HOSTSIM (id 12800182484083417). Application 865858 was imported through the App Builder UI from the Phase 01 APEXlang ZIP, as on apex.oracle.com: 113 pages, navigation menu with 97 entries. |
| A07 in SQL Workshop | Complete, 1 statement, 0 errors. 447 lines, including 69 theme templates. |
| Generator unit tests (`test_apex_retarget.js`) | **11 passed, 0 failed.** |
| Generated file | Header ws 12800182484083417, app 865858, owner WKSP_HOSTSIM. 173 references rewritten to the target's ids. 2,646 created ids moved by a random offset. All 12 theme templates present in the target. |
| Negative: file with the reference workspace id | App Builder read the header, but the import failed with `WWV_FLOW_LISTS_UK` (a second "Navigation Menu"). **Nothing was imported**: still 113 pages, 97 entries. |
| Negative: no id offset (same instance as the reference) | Failed with `WWV_FLOW_LIST_ITEMS_PK`. Nothing was imported. This led to the id offset. |
| **App Builder import of the generated file** | Header read (ws 12800182484083417, app 865858, version 2026.04.07). Confirmation named 865858 only. **"Application components successfully imported."** in 12 s. |
| Result | 214 pages: 101 Purchase pages, all in page group *Workspace*. One Navigation Menu with 120 entries, no duplicate. Lineage unchanged: offset 0, origin 865858 / HOSTSIM. |
| Same file imported again | Success. Application and list rows identical before and after. |
| **Owner path**: offline HTML page in Chromium, then App Builder | 0 network requests and 0 page errors. Download sha256 equal to the one shown. Bad input refused, with no file. The HTML-built file imported over the existing Purchase pages: success. **A06 identical before and after.** |
| A06 before and after the first import | Differences only in the APEX_APPLICATIONS row (`LAST_IMPORT_FORMAT` APEXLANG → SQL), APEX_APPLICATION_LISTS (entry count), APEX_APPLICATION_LIST_ENTRIES (97 → 120) and PAGE 2. Every other APEX line, all 112 other pages below 30000 and every DATA line were identical. |
| A05 after the import (SQL Workshop) | Configuration and platform pages: 112, signature 260243159375, equal to the repository build. **RESULT: ready**. |

### Browser suites on the App Builder-imported application 865858
CSS was uploaded first through App Builder Static Application Files (`t_appbuilder_static_css.js`): 2 files.

| Suite | Result |
|---|---|
| t_purchase_flow.js | **24 passed, 0 failed, 0 JavaScript errors** (requisition → PO → receipt → invoice → payment request, RFQ, schedules, returns, advances, variances) |
| t_purchase_security.js | **7 passed, 0 failed** |
| t_purchase_ui.js | **7 passed, 0 failed**. A first run before the flow suite failed on 4 viewports, because HOSTSIM had no RFQ for the test to open (fixture data, not the import). |
| t_purchase_closure.js | **13 passed, 0 failed** |
| t_purchase_crawl.js | **97 Purchase pages opened, 0 with problems**, after the flow suite had created records to follow. A first run before it: 83 pages, 0 with problems. |
| t_purchase_isolation.js (two users, on the local QA copy 965858 in WKSP_LABAIK with the 1.1 database code; 165858 admits only the owner) | **17 passed, 0 failed** |

## Summary — final regression on 165858

| Suite | How it is run | Result |
|---|---|---|
| P80 PL/SQL functional tests | `sql/P80_FUNCTIONAL_TESTS.sql` as the schema owner (all data rolled back) | **162 passed, 0 failed** |
| P90 post-install verification | `sql/P90_POST_INSTALL_VERIFY.sql` | **RESULT: Purchase database layer verified** |
| APEX validation | `apex validate` (SQLcl) on the generated application | **Validation successful** |
| Browser workflow | `node tests/t_purchase_flow.js` | **24 passed, 0 failed, 0 JavaScript errors** |
| Browser security | `node tests/t_purchase_security.js` | **7 passed, 0 failed** |
| UI regression, mobile, PWA | `node tests/t_purchase_ui.js` | **7 passed, 0 failed** |
| Print, AI readiness, CSV and Excel downloads | `node tests/t_purchase_closure.js` | **13 passed, 0 failed** |
| Page crawl | `node tests/t_purchase_crawl.js` | **95 Purchase pages opened, 0 with problems** |
| Configuration preservation | page signature of all pages below 30000, before and after | **113 of 113 identical** |
| APEX preflight (A05) on 165858 | `sql/A05_APEX_PREFLIGHT_READ_ONLY.sql` | **Ready (upgrade).** 101 Purchase pages; the menu (120 entries) and page 2 not edited |

## Summary — isolated copy 965858

| Check | Result |
|---|---|
| App Builder import of the component file (`t_appbuilder_import.js`) | **PASS**: "Application components successfully imported." in 17 s |
| A06 inventory before and after the import | **200 of 203 lines identical.** Only the navigation list, its entries (102 → 125) and page 2 changed |
| App Builder route compared with the SQLcl route | **0 differences** over 102 pages (details below) |
| Static file upload through App Builder (`t_appbuilder_static_css.js`) | **PASS**: both module stylesheets uploaded; sizes equal the source files (6,527 and 5,202 bytes) |
| Browser suites on the copy after the App Builder import | Workflow 24/0, security 7/0, UI 7/0, closure 13/0; crawl 95 pages, 0 problems |
| Two-user company isolation (`t_purchase_isolation.js`) | **17 passed, 0 failed** |

## P80 coverage (162 checks)
The previous phase had 116 checks in these sections:
- supplier onboarding;
- requisitions, budget and approvals;
- purchase order creation and approval;
- receipts, inspection and returns;
- landed cost;
- invoices and matching;
- supplier advances;
- amendments and cancellation;
- RFQ, evaluation and award;
- contracts and releases;
- weighted RFP evaluation;
- cancellation and reversal;
- integration, audit and history;
- row-level company authorization.

The closure phase added three sections.

**Document print templates (19 checks)**
- The built-in layout is used when no template is active.
- The highest active version for the language is used. Retired templates are not used.
- Language falls back to the primary subtag (ar-AE → ar), then to English.
- Template text and document data are escaped. Unknown placeholders render empty.
- Branding follows the template setting, and the line table is rendered inside the template.
- Requisition, order, goods receipt and supplier invoice all print.
- Unsupported document types are refused.
- Another company's document cannot be printed. The print page shows a message instead.

**Self-approval policy (7 checks)**
- The setting is ignored while other approvers exist, so it has no effect for a company with several approvers.
- It is off by setting, even for a single user.
- It takes effect only for a single-user company.
- A second approver disables it automatically.
- New company settings default to no self-approval.
- A user cannot approve their own document.

**AI assistant interface, no AI service connected (20 checks)**
- Status is NOT_CONNECTED.
- The catalog lists only the tools the user may call.
- The five read-only tools run. The supplier overview excludes bank and contact details.
- These calls are refused:
  - unknown tools;
  - unknown or out-of-range arguments;
  - non-JSON arguments;
  - the assistant channel;
  - other companies' data;
  - disabled tools.
- Application users cannot change the catalog, and the call log cannot be deleted.
- Every call is logged, with metadata only.
- The interface code makes no outbound calls: there is no UTL_HTTP, UTL_TCP, UTL_SMTP, APEX_WEB_SERVICE, DBMS_CLOUD, APEX_AI, DBMS_VECTOR or DBMS_AI.

## P90 checks
- Tables: 67 of 67.
- Valid package bodies: 10 of 10.
- Valid views: 23 of 23.
- Enabled guard triggers: 22 of 22.
- Enabled audit triggers: 100 of 100.
- Invalid AFD objects: 0.
- Purchase document types: 15.
- Incoterms codes: 11.
- AI tool catalog: 5 entries; assistant status NOT_CONNECTED.

## Browser workflow (t_purchase_flow.js, final regression on 165858)
The workflow uses the synthetic company AFPDEMO. Every step goes through the real pages and dialogs.

| # | Step | Result |
|---|---|---|
| 1 | sign in | pass |
| 2 | create requisition with a line (dialog) and submit | PR-2026-00048 SUBMITTED |
| 3 | approve requisition from the inbox (dialog) | APPROVED; budget RESERVED |
| 4 | sourcing workbench creates a purchase order | PO-2026-00041, total 12,442.50 |
| 5 | submit, approve and issue the order | ISSUED; timeline shows the approval |
| 6 | print the order | printable document rendered |
| 7 | receive against the order and post the receipt | GRN-2026-00027 POSTED |
| 8 | register supplier invoice against the order | PINV-2026-00022, total 12,442.50 |
| 9 | duplicate supplier invoice number is refused | "Duplicate invoice: supplier invoice … is already recorded for this supplier." |
| 10 | run matching, submit and approve the invoice | MATCHED; POSTING_PENDING |
| 11 | payment request to Finance (no payment executed) | PAY-2026-00027 SENT_TO_FINANCE; integration event PENDING |
| 12 | requisition for sourcing by RFQ | PR-2026-00049 |
| 13 | create RFQ from the workbench and invite suppliers (dialog) | RFQ-2026-00013, weighted 30/70, 1 technical criterion, issued to 2 suppliers |
| 14 | record two quotations with prices and technical scores (dialogs) | Alpha 28.50 (score 5/10), Gamma 26.75 (score 9/10) |
| 15 | close, evaluate, compare, award and finalize | lowest = Gamma; AWARDED |
| 16 | create purchase order from the award | PO-2026-00042 (DRAFT), total 1,070 |
| 17 | split delivery schedule (dialog); over-scheduling refused | deliveries 25 + 15; 41st unit refused |
| 18 | order for inspected goods, approve and issue | PO-2026-00043 |
| 19 | receive and inspect with rejection (dialog) | GRN-2026-00028: 90 accepted, 10 rejected |
| 20 | return rejected goods and raise a debit note | PRT-2026-00012 POSTED; debit note PDN-2026-00012, total 31.50 |
| 21 | advance above the payment-terms limit is refused | ADV-2026-00020 stays DRAFT ("would exceed 0% …") |
| 22 | supplier advance requested from Finance; confirmation recorded (dialog; no payment made) | ADV-2026-00021 → PAY-2026-00028; PAID 50 EUR |
| 23 | invoice price variance raises an exception that is resolved (dialogs) | PINV-2026-00023: 1 exception raised and resolved; MATCHED (overridden) |
| 24 | apply the paid advance and request the balance from Finance | advance 50 applied; payment request for 271.30 |

"PAID" in step 22 only records a confirmation entered by a user. No payment is executed and no ledger entry is posted.

## Print, AI readiness and downloads (t_purchase_closure.js)
1. The order prints with the active Configuration template DEMO-PO (version 1, en).
2. The print page offers the template languages, the placeholder list and a way back. These controls are hidden in print media.
3. The requisition prints with its own template, DEMO-PR.
4. A goods receipt, which has no template, prints with the built-in layout.
5. A supplier invoice record prints with the built-in layout.
6. Print parameters cannot be changed in the URL. Session state protection refuses the change.
7. The AI readiness page states that no AI service is connected, and lists 5 read-only tools.
8. The AI preview runs a read-only tool for an authorized company and returns 2 supplier rows.
9. The AI preview refuses invalid arguments. The call log records the outcome (INVALID_INPUT) only.
10. The purchase order list downloads as CSV (`purchase_orders.csv`). The file was read back and has 43 data rows.
11. The purchase order list downloads as Excel (`purchase_orders.xlsx`). The file was unzipped and its sheet checked.
12. The supplier list downloads as CSV (`suppliers.csv`).
13. No JavaScript errors.

The templates DEMO-PO and DEMO-PR are synthetic. They belong only to the demo company AFPDEMO and are created by P60.

## Two-user company isolation (t_purchase_isolation.js)
The fixture `tests/e2e/purchase_isolation_fixture.sql` sets up:
- two synthetic companies, AFPQAN and AFPQAS;
- two synthetic APEX users, QA_NORTH and QA_SOUTH, each administrator of its own company only;
- one submitted requisition in each company, both numbered PR-2026-00001;
- self-approval off.

Only AFERP_DEV_OWNER may sign in to Application 165858. It is an owner-only development application, a Phase 01 setting that was not changed.
- The two-user steps therefore ran on the isolated copy 965858, built by `make_qa_multiuser_copy.py`.
- That local QA variant widens the owner-only checks to the two QA users.
- The test refuses to run its two-user steps against 165858.

| # | Check | Result |
|---|---|---|
| 1 | application 165858 refuses both QA users at sign-in | both refused |
| 2 | South signs in and sees only its own requisition | pass |
| 3 | South's company id is taken from its own AI preview list | 1 company in the list |
| 4–11 | North sees no other company's data in requisitions, purchase orders, suppliers, receipts, supplier invoices, approval inbox, Purchase access and settings | own requisition only; no foreign rows |
| 12 | North's company select lists contain only its own company | "QA North Trading (synthetic) (AFPQAN)" |
| 13 | North cannot open South's requisition with South's link | refused |
| 14 | North cannot print South's requisition by URL | refused |
| 15 | North cannot query South through the AI preview by changing the submitted company | DENIED by the database interface |
| 16 | North cannot approve North's own requisition (self-approval off by default) | no Approve button; segregation notice shown |
| 17 | no JavaScript errors | 0 |

**Result: 17 passed, 0 failed.**

P80 also covers the self-approval safeguard, `AFD_CORE.self_approval_effective`. Self-approval takes effect only when both are true:
- the company setting is Y;
- no other active user holds approver or administrator access for Purchase in that company.

A commercial company with more than one approver therefore cannot self-approve, even if the setting is switched on.

## Security (t_purchase_security.js)
1. Seven Purchase page and dialog URLs opened without a session go to sign-in or are refused.
2. Protected items cannot be set through the URL. This was refused on pages 30051, 30031, 30081 and 30131.
3. A checksummed link changed to another record id is refused.
4. User text is escaped:
   - A script payload in a requisition purpose renders as text on 5 views: requisition form, requisition list, Purchase workspace, document history and audit trail.
   - A positive control proves the detector works.
   - The probe requisition was cancelled afterwards.
5. Pages send `X-Frame-Options: DENY`.
6. Signing out ends the session. The old session URL returns to sign-in.

## UI regression, mobile and PWA (t_purchase_ui.js)
17 representative pages were checked in four variants: desktop at 1440 px and phone (iPhone 13 emulation), each in light and dark mode. Each check covered:
- no errors;
- no horizontal overflow;
- the module stylesheet loaded;
- minimum WCAG contrast.

| Variant | Minimum contrast: heading / text / links |
|---|---|
| desktop and phone, light | 16.24 / 7.80 / 4.59 |
| desktop and phone, dark | 15.95 / 9.36 / 8.80 |

The thresholds are 3 for headings and 4.5 for text and links. Further checks:
- On phone, the navigation menu opens and lists Purchase.
- The order print view renders in print media.
- The PWA manifest is "Al Fattah ERP — Development", with display standalone, 3 icons and 1 service worker registration.

## Page coverage: exactly 101 Purchase pages
The application has **101 Purchase pages** in the range 30000–30205.

The APEX activity log for the final regression window shows that **all 101** were opened:
- The crawl reached **95** through menus and links, to depth 3, with 0 problems.
- The workflow suite opened the six dialogs the crawl does not follow:

| Page | Dialog |
|---|---|
| 30047 | Evaluation criterion |
| 30048 | Record quotation |
| 30049 | Technical score |
| 30053 | Add delivery |
| 30074 | Record inspection |
| 30093 | Record Finance confirmation |

**Correction to the previous report.** It said the crawl opened 94 pages and listed seven more pages opened by the workflow: 30045, 30047, 30048, 30049, 30053, 30074 and 30093. Page 30045 was already among the 94 crawled pages. The true split was 94 + 6, which is **100 unique pages**: every Purchase page at that time.

The closure phase made two page changes:
- Page 30055 changed from a purchase-order-only print page to the generic document print page.
- Page 30142, AI assistant readiness, was added.

That gives 101 pages. It also explains why the crawl now reaches 95.

## App Builder incremental import (copy 965858)
1. **Component file.**
   - `PURCHASE_COMPONENTS_<app>.sql` is produced from the SQL that SQLcl `apex import -files` runs.
   - It contains 36 blocks, 102 pages (page 2 plus the 101 Purchase pages) and the navigation list. Its size is about 3.4 MB.
   - The 965858 and 165858 versions differ only in the application id.
   - `purchase_package.py --components` checks that the file's page list equals the generated pages.
2. **Reset.** The copy was returned to the baseline: 113 pages, no Purchase.
3. **Preflight.** A05 reported "first installation, ready".
4. **Import.**
   - Steps: App Builder → Import → "Application, Page or Component Export" → target 965858 → "Replace Application Components".
   - Result: "Application components successfully imported." in 17 s. The copy then had 214 pages, 101 of them Purchase.
   - During the run, the App Builder UI itself requested apex.oracle.com. The local network proxy blocked that request. It did not come from the test, and the import completed.
5. **A06 inventory.**
   - 200 of 203 lines were identical.
   - Only three lines changed: the navigation list's hash, its entry count (102 → 125) and `PAGE|2`.
   - Every Configuration page, shared component, setting and table row count was unchanged.
6. **Route comparison.** The App Builder route (965858) showed **0 differences** from the SQLcl route (165858). The comparison covered:
   - 102 pages;
   - 320 regions, 581 items, 262 buttons and 247 processes;
   - 107 dynamic actions and 107 actions;
   - 71 interactive reports, 735 IR columns and 71 saved reports;
   - 25 branches and 71 report attributes.
7. **Static files (hosted step 5).**
   - The module stylesheets were uploaded through Shared Components → Static Application Files → Create File, in directory `css`.
   - Before the upload, the closure check "screen-only controls are printed" failed on the copy. That failure is what happens if step 5 is skipped.
   - After the upload, closure passed 13/0.

App Builder **rejects** APEXlang ZIP subsets and single `.apx` files for this purpose, as tested earlier. The component SQL file is the verified route.

## Configuration preservation on 165858
The page signature of every page below 30000 was the same before and after the Purchase installation: 113 of 113 identical.

Table row counts changed only where synthetic demo and QA data added rows. No existing row was changed or deleted.

| Table | Rows before → after | Added rows |
|---|---|---|
| Document sequences | 6 → 14 | |
| Document templates | 0 → 2 | DEMO-PO and DEMO-PR, AFPDEMO only |
| Financial years | 2 → 6 | |
| Tax codes | 2 → 4 | |
| Branches | 1 → 3 | |
| Companies | 1 → 3 | AFPQAN and AFPQAS |

## Not tested
- Anything on the hosted workspace: installation, import and acceptance.
- The hosted upload size limits, for the 3.4 MB component file and the 0.3 MB P30 script.
- Browser download of the interactive-report PDF format. CSV and Excel were tested.
- E-mail delivery of printed documents. It is not implemented.
- Load, performance, penetration and formal accessibility audits.

## Reproduce
```
python3 tools/afgen/purchase_install.py <out>        # SQL scripts P00..P99
python3 tools/afgen/build_free_development.py <out>  # APEXlang application
cd tests/e2e && AF_TEST_SECRETS=<dir with credentials> node t_purchase_flow.js
AF_AB_TARGET=<copy id> AF_AB_FILE=<component file> node t_appbuilder_import.js   # never 165858
AF_AB_TARGET=<copy id> node t_appbuilder_static_css.js                          # never 165858
# 1.1: SQL Workshop runs, reference export, generator
AF_SQLWS_OUT=<dir> node sqlworkshop.js <workspace> <developer> <pw file> <scripts...>   # local instance only
tools/apex-retarget/export_reference_components.sh <out> WKSP_LABAIK <pw file> //localhost:1521/FREEPDB1 165858 30000 30999 "2" "navigation-menu"
node tools/apex-retarget/test_apex_retarget.js
node tools/apex-retarget/apex_retarget.js generate --template <out>/reference_f165858.sql --source <out>/reference_a07.txt \
     --target <A07 output of the target> --owned 30000-30999 --out <file>
AF_AB_TARGET=<target id> AF_AB_WORKSPACE=<ws> AF_AB_USER=<developer> AF_AB_PWFILE=<pw file> AF_AB_EXPECT_WS=<ws id> \
     AF_AB_FILE=<file> node t_appbuilder_import.js
```
Credentials come from files outside the repository. None are stored in it.
