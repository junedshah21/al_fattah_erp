# Purchase Management releases

| Release | Status | Use |
|---|---|---|
| [PURCHASE-DEV-1.1](PURCHASE-DEV-1.1/) | **Current** | Install or upgrade from here. Start with [INSTALLATION.md](PURCHASE-DEV-1.1/INSTALLATION.md). If you already ran the 1.0 database scripts, follow its **Path A**. Nothing is reinstalled. |
| [PURCHASE-DEV-1.0](PURCHASE-DEV-1.0/) | **Superseded, do not use on apex.oracle.com** | Kept unchanged as published, so its checksums stay valid. |

Problems with 1.0 that 1.1 fixes:
- `apex/PURCHASE_COMPONENTS_165858.sql` is refused by App Builder on apex.oracle.com (APEX 26.2.2): *"File is not a
  valid Oracle APEX component import file"*, with a blank workspace id, application and version.
  - 1.1 ships a genuine native component export.
  - An offline generator adapts it to your workspace (`apex/APEX_COMPONENT_RETARGET.html` with
    `sql/A07_TARGET_COMPONENT_IDS_READ_ONLY.sql`).
- `sql/P30_PACKAGES_AND_VIEWS.sql` reports "With Errors 1" in SQL Workshop (compile order).
- `sql/P40_REFERENCE_DATA.sql` and `sql/P60_SYNTHETIC_DEMO_DATA.sql` fail in SQL Workshop with ORA-20100.
  `P90_POST_INSTALL_VERIFY.sql` then reports 4 failed checks.
  - The installer-context fix is in the 1.1 P30.
  - The 1.1 P40 is identical to 1.0 apart from its version line. It succeeds once the 1.1 P30 is installed.

Each release folder has a `SHA256SUMS.txt`. To check a download, run `sha256sum -c SHA256SUMS.txt` in that folder
(macOS: `shasum -a 256 -c SHA256SUMS.txt`).
