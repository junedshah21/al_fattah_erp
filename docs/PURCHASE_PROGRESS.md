# Purchase Management — progress and status

Branch `feat/purchase-management` (from `dev/free-apex-persistent` at 790a5857). Not merged.
The "46-section Purchase Master Development Specification" named in the order was **not attached**. This work
follows the 55-item scope and the engineering, testing and installation sections in the order itself.

## Milestones (kept separate)

| Milestone | Status | Evidence |
|---|---|---|
| Source implementation complete | **Complete for the eligible scope below**, with the partial items listed | this document |
| Database compilation verified | **Done (local)** | Oracle 23ai Free: P00–P60 without errors; P90 "Purchase database layer verified" (67 tables, 10 packages), 0 invalid objects. 1.1: also through SQL Workshop → SQL Scripts in two separate workspaces, with 0 errors in every script |
| Automated testing complete | **Done (local)** | TEST_RESULTS.md: P80 173/0 (166/0 inside SQL Workshop), browser workflow, closure (print, AI, downloads), two-user isolation, crawl, security, UI/mobile/PWA; all 101 Purchase pages opened |
| Installation method verified | **Done (local, 1.1)** | 1.0's APEXlang-built component file is refused by APEX 26.2.2 (blank header), so it is superseded. 1.1 uses a native component export, retargeted to the owner's ids by the offline generator (A07 → `APEX_COMPONENT_RETARGET.html`). It was imported through the App Builder UI into a hosted-like application in a separate workspace. A06 showed only the expected changes, A05 showed the Configuration signature unchanged, and all browser suites passed. Not yet executed on apex.oracle.com. |
| Hosted installation complete | **In progress (owner)**: 1.0 database scripts P00–P40 and P90 run by the owner; P40 and P90 failed there (fixed in 1.1, Path A) | owner steps in PURCHASE_INSTALLATION.md (SQL Workshop + App Builder only); apex.oracle.com is not reachable from this environment |
| Hosted functional acceptance complete | **Not started** | after hosted installation |
| Commercial SaaS production readiness | **Not ready** | see "Commercial prerequisites" |

All test results are from a local replica: Oracle 23ai Free, APEX 26.2 and ORDS, with application 165858 in workspace LABAIK and schema WKSP_LABAIK.
None of them are from the hosted workspace.

## Scope coverage (55 items)

Legend: **B** = exercised end to end in the browser workflow test. **P** = covered by PL/SQL functional tests (P80).
**O** = page opens without errors (crawl/UI tests) but its workflow has no dedicated automated test.

| # | Item | Status | Where | Tests |
|---|---|---|---|---|
| 1 | Purchase dashboard | Implemented | 30000 (KPIs per company, links) | B O |
| 2 | Procurement workbench | Implemented | 30033 (requisition lines → PO or RFQ) | B P |
| 3 | Purchase masters | Implemented | 30110 hub, 30111–30132 (items, categories, UOM conversions, warehouses, locations, cost centres, projects, payment terms, account references, purchasing orgs, access) | P O |
| 4 | Supplier management | Implemented | 30020–30026 | P O |
| 5 | Supplier onboarding | Implemented | onboarding checks; approval blocked until mandatory checks pass | P O |
| 6 | Supplier qualification | Implemented | qualifications on the supplier page | O |
| 7 | Approved supplier lists | Implemented | 30027, AFD_PUR_ASL_V; unapproved/blocked suppliers cannot be used | P O |
| 8 | Supplier risk management | Implemented | risks on the supplier page | O |
| 9 | Supplier price lists | Implemented | 30135–30137; price applied on PO lines | B P |
| 10 | Purchase requisitions | Implemented | 30030–30032 | B P |
| 11 | Budget control | Implemented | 30100/30101; hard/advisory budgets, reservation → commitment → actual | B P |
| 12 | Requisition consolidation | Implemented | several requisition lines into one PO line | P |
| 13 | Request for quotation | Implemented | 30040–30049 | B P |
| 14 | Request for proposal | Implemented | RFQ type RFP on the same pages | O |
| 15 | Supplier quotations | Implemented | 30044, 30045, 30048 | B P |
| 16 | Technical evaluation | Implemented | criteria (30047), scores (30049), minimum score | B P |
| 17 | Commercial evaluation | Implemented | commercial score from base-currency totals; weighted ranking | B P |
| 18 | Quotation comparison | Implemented | 30046 matrix | B P |
| 19 | Supplier selection and award | Implemented | award best / per line with justification (30035), cancel award (30034), PO from award (30036) | B P |
| 20 | Purchase orders | Implemented | 30050–30057 | B P |
| 21 | PO approvals | Implemented | multi-level by amount, approval limits, segregation of duties | B P |
| 22 | PO amendments | Implemented | revisions; rejected amendment restores previous values | P |
| 23 | Purchase contracts | Implemented | 30060–30062 | P O |
| 24 | Blanket purchase agreements | Implemented | ceiling control | P O |
| 25 | Contract releases | Implemented | release within ceiling; none from terminated contracts | P |
| 26 | Delivery scheduling | Implemented | 30053/30054; over-scheduling refused | B |
| 27 | Goods receipt notes | Implemented | 30069–30072; partial receipts, tolerance | B P |
| 28 | Service entry sheets | Implemented | service receipts (document type SERVICE_ENTRY) on the receipt pages | O |
| 29 | Quality inspection | Implemented | 30073/30074 | B P |
| 30 | Rejected goods | Implemented | 30075 | B P |
| 31 | Purchase returns | Implemented | 30068, 30076/30077; Inventory event queued | B P |
| 32 | Purchase invoices | Implemented | 30080–30082, 30092 | B P |
| 33 | Two-way matching | Implemented | match type TWO_WAY (default for service orders) | P |
| 34 | Three-way matching | Implemented | | B P |
| 35 | Four-way matching | Implemented | accepted quantity limit | P |
| 36 | Invoice exceptions | Implemented | 30083/30084; resolve/waive, quantity waivers need administrator | B P |
| 37 | Debit notes | Implemented | from returns; one per return | B P |
| 38 | Credit notes | Implemented | note type on 30085/30086 | O |
| 39 | Supplier advances | Implemented | 30087–30089, 30093; payment-term cap; Finance confirmation recorded, never paid here | B P |
| 40 | Payment requests | Implemented | 30090; stops at SENT_TO_FINANCE (no settlement) | B P |
| 41 | International purchasing | Implemented | Incoterms 2020, foreign-currency suppliers and orders | B P |
| 42 | Import procurement | Implemented | import orders and shipments (30057) | O |
| 43 | Landed cost | Implemented | 30078/30079; allocation without rounding loss, reversal | P O |
| 44 | Multi-currency transactions | Implemented | document and base currency, exchange rates from Configuration | B P |
| 45 | Configurable taxation | Implemented (rates from Configuration tax codes) | no jurisdiction-specific engine | B P |
| 46 | Procurement approvals | Implemented | 30010/30011 inbox; idempotent decisions | B P |
| 47 | Procurement notifications | Implemented (in-application only) | 30204; no e-mail | P O |
| 48 | Supplier performance | Implemented | 30201 scorecards | O |
| 49 | Contract expiry management | Implemented | expiry notifications | P |
| 50 | Procurement reports | Implemented | 30200–30205 with downloads (authorization `page-export`) | O |
| 51 | Procurement analytics | Implemented (basic) | spend and status analytics on 30200 | O |
| 52 | Procurement audit | Implemented | 30203 history, 30205 audit trail, audit triggers on 100 tables | P O |
| 53 | Print and document templates | Implemented | 30055 prints all 12 Purchase document types through the shared renderer AFD_PRINT and the Configuration document templates (1360/1361): active template by company, type, language and version; built-in layout otherwise; escaped placeholders. No PDF or e-mail delivery | B P |
| 54 | Mobile and PWA | Implemented (shared app PWA) | responsive pages, mobile navigation, manifest and service worker | UI test |
| 55 | Future AI assistant readiness | Implemented (readiness only) | AFD_AI_TOOLS catalog (5 read-only Purchase tools), AFD_AI.invoke with company capability checks, metadata-only AFD_AI_CALL_LOG, page 30142. No AI service connected, no outbound calls, paid AI not activated | B P |

## Defects found and fixed while testing (this phase)
- Approval dialog reused its request key: a second approval in one session was refused.
- Order print raised ORA-01481 (invalid number format).
- Invoice registration and advance form defaulted to the company currency for foreign-currency
  suppliers. The forms now default from supplier/order; the database refuses an invoice in another
  currency than its order (P80 test added).
- Dialogs opened from document action buttons left the document showing its old status: the page now reloads on close.
- Routine confirmations used the red "danger" style; only cancel/reject/waive/delete keep it.
- KPI card decoration covered part of the label text; module summary styles depend on the module
  stylesheet, which must be uploaded (now checked by the UI test and the APEX preflight).
- Page 1 (Home) was changed by the build without being in the import list. The Purchase card on page 1 is
  removed, so page 1 is not touched by the installation.
- Supplier invoice form: clearing the order list (when the supplier changed) blanked the defaulted
  currency, so a duplicate invoice number was refused with "Currency must have some value" instead of the
  duplicate check. Value-copying actions now run only when the source item has a value; the browser test
  now requires the duplicate-invoice message.
- P80 GRNI test counted Finance events by document id only. Ids of different document types can be equal,
  so it failed once the browser tests had created payment requests with the same ids. The query now filters
  on document type and event type (test defect only; no product change).

## Closure phase (hosted installation readiness)
- **Installation route:** App Builder → Import of one component file (`apex/PURCHASE_COMPONENTS_165858.sql`) into the
  existing application, built from the APEXlang compiler output (`purchase_apex_sql.py`, `capture_apexlang_plsql.sh`).
  App Builder does not accept APEXlang ZIP subsets or single `.apx` files (tested). Verified on copy 965858,
  including the static stylesheet upload through Static Application Files (`t_appbuilder_static_css.js`); after
  it, the workflow, security, UI, closure and crawl suites passed on the copy as on 165858.
- **Print templates:** item 53 above. A defect found while building it (infinite loop on a template without
  placeholders) was fixed before release; P80 covers selection, escaping, fallback and company refusal.
- **AI readiness:** item 55 above.
- **Self-approval safeguard:** `AFD_CORE.self_approval_effective` — the setting applies only while no other user holds
  approver/administrator access to the company (approvals and supplier approval). Default stays `N`; only the
  synthetic AFPDEMO company sets `Y`.
- **Defect fixed:** `AFD_PUR_UI.status_of('RETURN_NOTE')` did not restrict to the user's companies.
- **Page count:** 101 Purchase pages (30142 AI readiness added; 30055 changed from the order-only print page to the
  generic print page). Earlier reports said 100 pages, "94 crawled + 7 by
  the workflow"; the list of 7 wrongly included 30045, which the crawl reaches — the correct split was 94 + 6.
  Now: 95 crawled + 6 by other suites (30047, 30048, 30049, 30053, 30074, 30093); APEX activity log: 101 of 101 viewed.
- **Application 165858 admits only `AFERP_DEV_OWNER`** (Phase 01 owner-only authorization and login check; unchanged).
  Two-user browser isolation therefore runs on the copy 965858 with a local test-only variant that also admits
  QA_NORTH and QA_SOUTH (`tests/e2e/make_qa_multiuser_copy.py`); 165858 refusing both users is itself tested.

## PURCHASE-DEV-1.1: hosted-compatibility fix (2026-12-19)
- **Component file.** The 1.0 `PURCHASE_COMPONENTS_165858.sql` came from the SQLcl APEXlang compiler output. Its
  `import_begin` uses expressions:
  - `wwv_flow_application_install.get_workspace_id`;
  - `p_is_apexlang`;
  - `wwv_imp_util` name lookups.

  App Builder reads the header as text, so it showed workspace id, application and version blank. APEX 26.2.0
  continued; apex.oracle.com (26.2.2) refuses the file.

  Replaced by a genuine native export (SQLcl `apex export-components`) plus `tools/apex-retarget`:
  - **A07** (read only) prints the target's ids.
  - **`apex_retarget.js`** (Node CLI and offline HTML) does three things:
    - writes the target workspace id, application id and owner as literals;
    - points the navigation menu, page group and authorization at the target's ids;
    - moves created ids by a random offset in [10^11, 10^12).

    It checks every theme template, and refuses to write a file if a navigation entry or a page 2
    region/item/button of the target would be lost.
  - **Findings that shaped the design** (tested):
    - With a foreign workspace id, APEX re-offsets ids and fails on a duplicate Navigation Menu.
    - Without the offset, created ids collide when the reference app is in the same instance.
    - The copy rule requires the target application as the file's application.
- **SQL Workshop installer context.** SQL Scripts run inside an APEX developer session (app 4500). The AI catalog
  guard treated it as an end user, so P40 rolled back. `set_test_user` refused it, so P60 failed.
  - `AFD_CORE.installer_context` accepts a session with no APEX identity. It also accepts an App Builder or SQL
    Workshop session whose user is an unlocked developer of the session's workspace.
  - Application sessions are unchanged.
  - The test user is bound to the session that set it.
  - P80 has 11 new checks, using a real `apex_session` application session.
- **P30 order.** Specifications, then views, then triggers, then bodies, so SQL Scripts reports 0 errors.
- **P60.** A failed run rolls back and clears the demo identity.
- **Hosted upgrade path (no reinstall).** P30 (1.1), then P40, then P90, with P60 optional. Then A07, the
  generator, the App Builder import and the A06 comparison.
- **Local test workspaces left in place** (local instance only):
  - HOSTSIM, with application 865858 and a REST-enabled WKSP_HOSTSIM schema;
  - HOSTSIM2.

## Commits on `feat/purchase-management`
1c86a98 database layer · bb6368d reference/synthetic data and P80 · 41e21e2 row-level company authorization ·
a85bf77 shared module stylesheet · dcb0956 APEX pages · 978b0a2 browser workflow test and fixes ·
70e138a currency defaults, dialog refresh · bd593ee weighted RFQ and delivery split tests ·
040a8ec browser security tests · aecefe0 KPI fix and UI/mobile/PWA test · 56476a3 page 1 untouched, APEX preflight ·
4638a9d invoice currency fix · 03d1e9d P80 query fix · 88715f0 installation package and documents ·
449e0ac App Builder component import route and A06 snapshot · 72bbfa6 print templates, AI readiness, self-approval
safeguard · f1707f8 print and AI pages · 6d854c2 closure and isolation browser tests · later: package and documents (`git log`).

## Known limitations
- Hosted workspace not installed or tested from here (no access to apex.oracle.com). Two hosted upload limits are
  not verified:
  - SQL Scripts: the largest script is about 0.3 MB; the local limit is 0.5 MB;
  - App Builder import: the component file is about 1.5 MB.
- The component file must be generated for the owner's workspace, because its id is not known here. The offline
  generator does this from the A07 output, with no round trip.
- DBMS_CRYPTO unavailable: bank accounts keep only the last four digits.
- No e-mail, payments, ledger postings, stock balances or external APIs. Integration events wait in 30202.
- Approval routing uses the Configuration approval workflows. Segregation of duties blocks self-approval by
  default (setting `self_approval = 'N'`). The synthetic company AFPDEMO sets `self_approval = 'Y'` (P60) so that
  the single development owner can run the workflows. Even when set, it is ignored as soon as a second person holds
  approver or administrator access to the company.
- Print delivery (PDF generation, e-mail) is not enabled; printing uses the browser.
- Interactive grids are not used. Line maintenance uses modal forms.
- Interactive report searches persist per session (standard APEX behaviour).

## Commercial prerequisites (not met by this development edition)
Production database with encryption (DBMS_CRYPTO or TDE) and backups, e-mail delivery, Finance and
Inventory modules to consume the integration events, legal review of tax/e-invoicing per country,
penetration test, performance test with production volumes, accessibility audit, and hosted acceptance by the owner.
