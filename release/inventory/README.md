# Inventory & Warehouse Management releases

| Release | Status | Use |
|---|---|---|
| [INVENTORY-DEV-1.1](INVENTORY-DEV-1.1/) | **Current** | Install from here. Start with [INSTALLATION.md](INVENTORY-DEV-1.1/INSTALLATION.md). If you ran only the read-only steps of 1.0 (safety export, I00, A06), keep your export and `A06_before.txt` (A06 is byte-identical) and continue from step 2. |
| [INVENTORY-DEV-1.0](INVENTORY-DEV-1.0/) | **Superseded, do not use on apex.oracle.com** | Kept unchanged as published, so its checksums stay valid. |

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
