# Purchase Management — progress and status

Branch `feat/purchase-management` (from `dev/free-apex-persistent` at 790a5857). Not merged.
The "46-section Purchase Master Development Specification" named in the order was **not attached**. This work
follows the 55-item scope and the engineering, testing and installation sections in the order itself.

## Milestones (kept separate)

| Milestone | Status | Evidence |
|---|---|---|
| Source implementation complete | **Complete for the eligible scope below**, with the partial items listed | this document |
| Database compilation verified | **Done (local)** | Oracle 23ai Free: P00–P60 without errors; P90 "Purchase database layer verified", 0 invalid objects |
| Automated testing complete | **Done (local)** | TEST_RESULTS.md: P80 116/0, browser workflow, crawl, security, UI/mobile/PWA |
| Hosted installation complete | **Not started** | needs the owner steps in PURCHASE_INSTALLATION.md; no hosted access from this environment |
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
| 53 | Print and document templates | **Partial** | printable purchase order (30055). Configurable document templates are not implemented | B |
| 54 | Mobile and PWA | Implemented (shared app PWA) | responsive pages, mobile navigation, manifest and service worker | UI test |
| 55 | Future AI assistant readiness | **Not implemented** | structured packages, views and an integration event queue only; no AI service connected (paid AI not activated) | — |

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

## Commits on `feat/purchase-management`
1c86a98 database layer · bb6368d reference/synthetic data and P80 · 41e21e2 row-level company authorization ·
a85bf77 shared module stylesheet · dcb0956 APEX pages · 978b0a2 browser workflow test and fixes ·
70e138a currency defaults, dialog refresh · bd593ee weighted RFQ and delivery split tests ·
040a8ec browser security tests · aecefe0 KPI fix and UI/mobile/PWA test · 56476a3 page 1 untouched, APEX preflight ·
4638a9d invoice currency fix · later commits: P80 query fix, installation package and documents (see `git log`).

## Known limitations
- Hosted workspace not installed or tested. The App Builder partial-import route is unverified (see installation guide).
- DBMS_CRYPTO unavailable: bank accounts keep only the last four digits.
- No e-mail, payments, ledger postings, stock balances or external APIs. Integration events wait in 30202.
- Approval routing uses the Configuration approval workflows. Segregation of duties blocks self-approval by
  default (setting `self_approval = 'N'`). The synthetic company AFPDEMO sets `self_approval = 'Y'` (P60) so that
  the single development owner can run the workflows; keep `N` for any real company.
- Interactive grids are not used. Line maintenance uses modal forms.
- Interactive report searches persist per session (standard APEX behaviour).

## Commercial prerequisites (not met by this development edition)
Production database with encryption (DBMS_CRYPTO or TDE) and backups, e-mail delivery, Finance and
Inventory modules to consume the integration events, legal review of tax/e-invoicing per country,
penetration test, performance test with production volumes, accessibility audit, and hosted acceptance by the owner.
