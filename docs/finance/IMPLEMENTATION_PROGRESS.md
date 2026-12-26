# Implementation progress (ERP-DEV-2.0)

Branch `claude/lucid-franklin-gewym3`; base commit `4f003a5` (SALES-DEV-1.0). Updated at every checkpoint.
Status words: **implemented** (code exists), **tested locally** (passes on the local development instance),
**tested on the replica** (passes on HOSTSIM through SQL Workshop / App Builder), **hosted verified** (owner, on
apex.oracle.com), **owner accepted**. Nothing below is hosted verified.

| Phase | Item | Status |
|---|---|---|
| A | baseline, master plan, event catalogue | done |
| C/D/E | Finance database layer and engine | implemented; tested locally and on the replica (F80, concurrency, P80/I80/S80) |
| F | Finance pages and reports | not started |
| B | global UI | not started |
| G | dashboards, BI | not started |
| H | Help Centre, Assistant | not started |
| I | Private Signature 99 | not started |
| J | regression, rehearsal, release | not started |

## Baseline facts recorded in Phase A
- All module branches are ancestors of `4f003a5`; no merge needed.
- The repository is public (see MASTER_IMPLEMENTATION_PLAN.md section 7).
- Sales dispatches emit both INVENTORY_VALUE_CHANGE (the Inventory issue document, source SALES) and SALES_COGS
  for the same value. Finance must post that value once (ACCOUNTING_RULES.md rule R2).
- Purchase goods receipts emit GRNI_ACCRUAL (Purchase) and the Inventory receipt emits INVENTORY_VALUE_CHANGE for
  stock lines. Finance posts stock lines from Inventory only (rule R1).
- AFD_CFG_ACCOUNTING_PERIODS is empty locally; Finance generates periods from AFD_CFG_FINANCIAL_YEARS.

## Phase C/D/E checkpoint
- Database: chart-of-accounts extensions of AFD_ACCOUNT_REFS (additive), 26 AFD_FIN tables, 6 packages (AFD_FIN,
  AFD_FIN_GL, AFD_FIN_APAR, AFD_FIN_ENG, AFD_FIN_BANK, AFD_FIN_CLOSE), 13 views, 17 guard triggers, 50 audit triggers,
  48 account roles. AFD_CORE: Finance settings, numbering prefixes, ledger-master access (additive).
- Installer: `tools/afgen/finance_install.py` → F00–F99 (same safety model as Sales: baseline, gates, guarded DDL,
  rollback only while empty). Nothing is posted on install; Finance stays in SETUP per company.
- Tests: FINANCIAL_TEST_RESULTS.md (F80 local 166/0, replica 253/0; concurrency 9/0; P80/I80/S80 regression).
- Rules: ACCOUNTING_RULES.md; events: INTEGRATION_EVENT_MATRIX.md.
- Open items for later phases: Finance APEX pages and reports (phase F), the budget-line maintenance functions
  (tables exist; budget report reads Purchase consumption), tax rule maintenance pages, opening GRNI at go-live
  (documented as a cut-over step).
