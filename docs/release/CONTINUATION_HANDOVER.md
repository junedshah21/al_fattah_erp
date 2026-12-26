# Continuation handover

Resume from this file and `docs/finance/IMPLEMENTATION_PROGRESS.md`.

- Branch: `claude/lucid-franklin-gewym3`
- Last checkpoint commit: see `git log -1` on that branch (each checkpoint updates this file).
- Local environment (session scratchpad, not in the repository): Oracle 23ai Free container `affdb`, APEX 26.2.0,
  ORDS on port 8181; application 165858 in workspace LABAIK; replica 865858 in workspace HOSTSIM.
  After a machine restart: start `dockerd`, `docker start affdb`, open the PDB
  (`alter pluggable database all open`), then start ORDS from the scratchpad (`ext/ords/bin/ords --config ords_config serve`).

## State at this checkpoint
- Finance database layer and engine implemented and installed in local LABAIK and in the replica schema HOSTSIM2
  (release scripts retargeted to that schema). F80, concurrency and module regression results:
  `docs/finance/FINANCIAL_TEST_RESULTS.md`.
- Rebuild the Finance scripts: `python3 tools/afgen/finance_install.py <dir>`; run them in order F00, F05, F10, F20,
  F30, F31, F35, F40, F50, (F80), F90.
- Replica HOSTSIM2 keeps the concurrency fixture companies T_FINCONC_* and still has the INVENTORY-DEV-1.0 bodies of
  AFD_INV_PUR / AFD_INV_STOCK / AFD_INV_UI (pre-existing; explains two I80 failures there).

## Next step
Phase F: Finance APEX pages (setup wizard, chart of accounts, posting profiles, journals, vouchers, open items and
allocation, bank reconciliation, integration monitor with historical review, closing checklist, assets) and the
financial reports (trial balance, general ledger, P&L, balance sheet, cash flow, ageing, GRNI, tax summary, budget)
with drill-down to the source documents; then the global UI work (phase B) and dashboards (phase G).
