# Continuation handover

Resume from this file, `docs/finance/IMPLEMENTATION_PROGRESS.md` and `docs/release/ERP-DEV-2.0/`.

- Branch: `claude/lucid-franklin-gewym3`. Nothing is merged; no pull request.
- Last checkpoint commit: see `git log -1` on that branch.
- **Local environment** (session scratchpad, not in the repository):
  - Oracle 23ai Free container `affdb`, APEX 26.2.0, ORDS on port 8181;
  - development application 165858 in workspace LABAIK (506 pages);
  - replica 865858 in workspace HOSTSIM, upgraded from the SALES-DEV-1.0 state with ERP-DEV-2.0. It also holds test
    fixtures (Finance QA companies, concurrency company T_FINCONC_*);
  - QA two-user copy 965858 in LABAIK.

  After a machine restart:
  1. start `dockerd`;
  2. `docker start affdb`;
  3. open the PDB (`alter pluggable database all open`);
  4. start ORDS from the scratchpad (`ext/ords/bin/ords --config ords_config serve`).

## State at this checkpoint
- **Hosted application (owner's report):** SALES-DEV-1.0, 426 pages. The developer has not modified it.
- **Release ERP-DEV-2.0:** `release/erp/ERP-DEV-2.0/` and `AL_FATTAH_ERP_ERP-DEV-2.0.zip`.
  - Incremental upgrade of 165858 from that state to 506 pages.
  - Rehearsed on the replica through SQL Workshop and App Builder.
  - Full regression on the replica: `docs/release/ERP-DEV-2.0/TEST_RESULTS.md`.
- **Build the release:**
  1. Build the reference export of the development application (290 pages and the two navigation lists) and its A07
     output. Do this with SQLcl `apex export-components`; the files are in the release under `apex/generator/`.
  2. Run `python3 tools/afgen/erp_apex_expect.py --main <A08 output of 165858> --baseline-app <SALES-DEV-1.0 apex/app>
     [--native <A08 after an App Builder import>] --reference-out <dir>/A08_REFERENCE_COMPONENTS.txt`.
  3. Run `python3 tools/afgen/erp_package.py <out> --reference <dir> --release release/erp/ERP-DEV-2.0`.
- **Finance:** installed nowhere hosted. Inactive (SETUP) for every company until a financial controller activates
  it. Historical events are never posted automatically.

## Open items
1. **Owner:**
   - run `docs/release/ERP-DEV-2.0/INSTALLATION.md` on apex.oracle.com and record the results;
   - record the acceptance of this release;
   - record the earlier open acceptance items of INVENTORY-DEV-1.2 and SALES-DEV-1.0.
2. **Next release:** its APEX preflight must also accept a page that meets all of these conditions:
   - it is protected by its own authorization scheme;
   - it lies outside the release's page ranges;
   - it is not part of the build.

   The import leaves such a page untouched. The preflight should report it as INFO and leave it out of the module
   page counts, while still stopping on any other unknown page. ERP-DEV-2.0's A05 stops on it, which is acceptable
   only because no such page can exist before ERP-DEV-2.0 is installed.
3. **Not done (outside this release):**
   - statutory review of tax outputs by a qualified professional;
   - real payment, banking and e-invoice connections (development payloads only);
   - commercial certification.
