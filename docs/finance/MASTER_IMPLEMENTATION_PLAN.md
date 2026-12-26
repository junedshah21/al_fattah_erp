# Master implementation plan — Finance, global UI, dashboards, BI, Help Centre, Assistant, Private Signature 99

Release name: **ERP-DEV-2.0** (incremental release for Application 165858).
Branch: `claude/lucid-franklin-gewym3`, started from the SALES-DEV-1.0 release commit `4f003a5`. Every earlier
module branch (Purchase, Inventory, Sales) is an ancestor of that commit: the history is linear and nothing needs
merging.

Progress, test results and the exact next step are kept in `docs/finance/IMPLEMENTATION_PROGRESS.md` and
`docs/release/CONTINUATION_HANDOVER.md`. Those two files are the checkpoint to resume from.

## 1. Baseline (verified at the start)
- **Local application 165858:** 426 pages (Configuration 113 incl. pages 0–9999, Purchase 101, Inventory 94,
  Sales 118); the generator rebuilds it from `tools/afgen`.
- **Shared finance-related masters that already exist and must be reused, not duplicated:**

  | Object | Use in Finance |
  |---|---|
  | AFD_ACCOUNT_REFS | the Chart of Accounts (extended additively: hierarchy, type, posting flag, control type) |
  | AFD_CFG_FINANCIAL_YEARS, AFD_CFG_ACCOUNTING_PERIODS | financial years and periods (periods are generated from the years) |
  | AFD_COST_CENTERS, AFD_PROJECTS, AFD_SAAS_DEPARTMENTS, AFD_SAAS_BRANCHES | accounting dimensions |
  | AFD_BUDGETS, AFD_BUDGET_CONSUMPTION | budgets and commitments (Purchase already writes commitments) |
  | AFD_CFG_TAX_CODES, AFD_CFG_EXCHANGE_RATES, AFD_CFG_CURRENCIES, AFD_CFG_BANKS | tax codes, rates, currencies, banks |
  | AFD_CFG_FIN_APPROVAL_RULES, AFD_APPROVAL_TASKS | financial approvals through the shared engine |
  | AFD_INTEGRATION_EVENTS | the event outbox Purchase, Inventory and Sales already write to (target FINANCE) |
  | AFD_SEC_USER_ACCESS, AFD_CORE | capabilities per company and module |

- **Events waiting for Finance** (local schema): INVENTORY_VALUE_CHANGE, AP_INVOICE_APPROVED, GRNI_ACCRUAL,
  PAYMENT_REQUESTED, SALES_INVOICE_POSTED, SALES_COGS, SALES_CREDIT_NOTE_POSTED, SALES_DEBIT_NOTE_POSTED,
  SALES_RETURN_RECEIVED, plus reversal and commission events defined in the code.
- **Repository visibility: public.** This decides where Private Signature 99 material may live (section 7).

## 2. Free page ranges
| Range | Use |
|---|---|
| 50000–50999 | Finance & Accounting |
| 60000–60999 | Business Intelligence (Executive Dashboard, cross-module analytics) |
| 70000–70999 | Help & Training Centre, ERP Assistant |
| module dashboards | Configuration, Purchase, Inventory and Sales dashboards stay in their own module ranges |

## 3. Phases and order
Financial correctness has the highest priority, so the Finance database engine is built and tested before the UI
work that touches every existing page.

| Phase | Content | Exit criterion |
|---|---|---|
| A | baseline, plan, progress files | this document |
| C/D/E | Finance tables, Chart of Accounts template, posting profiles, journal engine, event processing of every existing event type, AP/AR open items, payments and receipts, advances, bank reconciliation, tax, budget, fixed assets, multi-currency, closing | F80 tests pass with independently calculated expected values |
| F | Finance pages, reports, statements | browser tests; statements reconcile |
| B | generator layout rules, UI audit of all pages, navigation hierarchy, design system, motion, themes | semantic preservation check passes for every existing page |
| G | module dashboards, Executive Dashboard | metric definitions documented and reconciled |
| H | Help Centre, deterministic Assistant | assistant tests |
| I | Private Signature 99 (disabled) | privacy tests |
| J | regression, replica rehearsal, release | release ZIP verified after download |

## 4. Finance architecture (summary; details in ACCOUNTING_RULES.md)
- **One engine.** `AFD_FIN_ENG` reads FINANCE events from AFD_INTEGRATION_EVENTS. Each event type has one handler
  that turns the event into a journal: accounts come from posting profiles (account roles resolved per company,
  optionally per item category, warehouse or tax code, effective-dated). No account id is hard-coded.
- **Exactly once.** `AFD_FIN_EVENT_LOG` has the event id as primary key; posting locks the log row; a journal has a
  unique source key. A replayed event finds its log row and does nothing.
- **Journals.** Balanced in base currency (checked by the engine and by a deferred guard), immutable after
  posting, corrected only by reversal. Periods must be OPEN.
- **Subledgers.** Open items for suppliers and customers are created from the posted journals of invoices and
  notes; payments and receipts allocate against them. Inventory value comes only from Inventory events.
- **Purchase receipts.** Stock items: Inventory's value event posts Inventory against GRNI. Purchase's GRNI_ACCRUAL
  posts only the lines that never enter stock (services, non-stock items). This prevents double counting.

## 5. Global UI approach
The layout defect (one full-width row per item) comes from the generators. The fix goes into the shared item
emitter so that regenerated pages keep it. Every existing page is then regenerated, and a semantic comparison tool
checks that only layout attributes changed (column span, start new row, template options, region grouping,
dialog size), never processes, validations, authorization, sources or item names. The allowlist of permitted
attribute changes is part of the release.

## 6. Hosted installation
Same proven route as the module releases: guarded rerunnable database scripts, read-only checks, a native
component export retargeted offline, App Builder import. Because the UI work changes existing pages, the release
replaces those pages with versions whose only differences are on the allowlist, and the preflight checks this
page by page.

## 7. Private Signature 99 and the public repository
The repository is public. The order requires that the implementation and the confidential mapping stay within
private resources. Therefore nothing of Private Signature 99 (code, Names dataset, mapping register, owner
procedure) is committed to this repository. It is built in an ignored local folder and handed to the owner as a
private file. The owner decides where it is kept (for example a new private repository). It stays disabled.

## 8. Honest scope statement
This assignment covers work for several sessions. Each phase is committed when its tests pass; the progress file
states what is implemented, what is tested locally, what is tested on the replica, and what is not done yet.
Nothing is reported as done before it is.
