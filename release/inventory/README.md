# Inventory & Warehouse Management releases

| Release | Status | Use |
|---|---|---|
| [INVENTORY-DEV-1.2](INVENTORY-DEV-1.2/) | **Current** | Install from here. Start with [INSTALLATION.md](INVENTORY-DEV-1.2/INSTALLATION.md). **Database steps of 1.1 already done** (I90 passed): do not rerun any database script; continue at step 8 (stylesheet check) and step 9 (A05). Your `A06_before.txt` stays valid. |
| [INVENTORY-DEV-1.1](INVENTORY-DEV-1.1/) | **Superseded for the APEX stage** | Its database scripts are byte-identical to 1.2's (version label `INVENTORY-DEV-1.1`). Its A05 stops on the hosted application because of page 9000 (see 1.2). Kept unchanged as published. |
| [INVENTORY-DEV-1.0](INVENTORY-DEV-1.0/) | **Superseded, do not use on apex.oracle.com** | Kept unchanged as published, so its checksums stay valid. |

Problems with 1.1 that 1.2 fixes (APEX stage only; see
[APEX_PREFLIGHT_DIAGNOSIS.md](INVENTORY-DEV-1.2/docs/APEX_PREFLIGHT_DIAGNOSIS.md)):
- **Page signature stop on the hosted application** (`493424924757` instead of `492062232890`). Cause: hosted page
  9000 (App settings) is the Configuration Development 1.1 build (header text `Development · DEFERRED`), not an
  edit. All other 212 pages match. A05 now checks page by page and accepts exactly that documented earlier build;
  any other difference still stops. New read-only per-page diagnostic A08.
- **Inventory page stylesheet link** to `css/aferp-modules`, absent on the hosted application. Inventory pages now
  use the root-level module stylesheet that the application-level CSS File URLs load; A05 checks it.

Problems with 1.0 that 1.1 fixes:
- **Invalid objects.** The 1.0 preflight said to stop on any invalid object in the schema, including objects of
  other applications.
  - 1.1 records the pre-existing unrelated invalid objects once (`sql/I05_INVALID_OBJECT_BASELINE.sql`).
  - After every script, an invalid-object gate accepts only those. It stops on any newly invalid object, any invalid
    ERP (AFD_) object, or any ERP object that depends on an invalid object.
  - Objects of other applications are never compiled or changed.
- **Landed cost on a posted Purchase receipt.** The cost layers were matched by line id alone. A Purchase receipt
  line and a native Inventory line with the same id (separate sequences) made the landed cost use the wrong share
  of stock and revalue the native stock.
- **`sql/I99_ROLLBACK_EMPTY_INSTALL.sql`** stopped halfway (`ORA-04098`).

The APEX files are unchanged:
- the component template, the generator, the reference A07 and the stylesheets are byte-identical;
- the generator page differs only in its version label.

Each release folder has a `SHA256SUMS.txt`. To check a download, run `sha256sum -c SHA256SUMS.txt` in that folder
(macOS: `shasum -a 256 -c SHA256SUMS.txt`).
