# Implementation progress (ERP-DEV-2.0)

Branch `claude/lucid-franklin-gewym3`; base commit `4f003a5` (SALES-DEV-1.0). Updated at every checkpoint.
Status words: **implemented** (code exists), **tested locally** (passes on the local development instance),
**tested on the replica** (passes on HOSTSIM through SQL Workshop / App Builder), **hosted verified** (owner, on
apex.oracle.com), **owner accepted**. Nothing below is hosted verified.

| Phase | Item | Status |
|---|---|---|
| A | baseline, master plan, event catalogue | done |
| C/D/E | Finance database layer and engine | in progress |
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
