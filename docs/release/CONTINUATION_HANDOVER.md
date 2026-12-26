# Continuation handover

Resume from this file and `docs/finance/IMPLEMENTATION_PROGRESS.md`.

- Branch: `claude/lucid-franklin-gewym3`
- Last checkpoint commit: see `git log -1` on that branch (each checkpoint updates this file).
- Local environment (session scratchpad, not in the repository): Oracle 23ai Free container `affdb`, APEX 26.2.0,
  ORDS on port 8181; application 165858 in workspace LABAIK; replica 865858 in workspace HOSTSIM.
  After a machine restart: start `dockerd`, `docker start affdb`, open the PDB
  (`alter pluggable database all open`), then start ORDS from the scratchpad (`ext/ords/bin/ords --config ords_config serve`).

## Next step
Phase C: write `src/database/finance/ddl/20_finance_tables.sql`, then the packages, then `tools/afgen/finance_install.py`.
