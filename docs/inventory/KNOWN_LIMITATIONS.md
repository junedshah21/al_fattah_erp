# Known limitations (INVENTORY-DEV-1.2)

## Testing and hosting
- **No apex.oracle.com run yet.** Nothing in this release was executed on apex.oracle.com. The hosted procedure
  was simulated on a local replica (Oracle 23ai Free, APEX 26.2.0, ORDS), in separate workspaces, through SQL
  Workshop and the App Builder UI. apex.oracle.com runs APEX 26.2.2. The first real hosted installation is the
  owner's, following INSTALLATION.md.
- **SQL Workshop does not stop on errors.** It runs every statement of a script even after an error. Each step
  of the guide therefore says to check **With Errors**.
- **P80 inside SQL Workshop.** It runs inside an APEX session there, which cannot open a nested application
  session. Its 7 application-session checks are skipped there (reported as INFO, not counted): 166 tests there,
  173 in SQL*Plus.
- **The invalid-object gate is strict after the baseline.** I05 records the invalid objects once. If an object of
  another application becomes invalid later, for any reason, the gate in I90 and A05 and in any script re-run
  stops on it, although the ERP does not use it. Compile or fix that object, or report it. The baseline is never
  widened automatically.
- **ERP objects are the `AFD_` objects.** The gate treats every `AFD_` object as part of the ERP and every other
  object as belonging to something else. An object of your own that is named `AFD_…` is treated as an ERP object.
- **Baseline after an earlier installation.** If Inventory objects already exist when I05 first runs, the baseline
  is marked `EXISTING_INSTALL`. It then describes the schema at that moment, not before the first installation.
- **SQL Workshop and the baseline check.** SQL Workshop runs the rest of a script after an error. I10 and I20
  therefore check the baseline in every statement. I30 to I60 check it once, at the start; I05 must be run first in
  any case (step 4a).
- **Clean-room row comparison needs a DBA account.** It runs on the local replica only. On apex.oracle.com the
  check is A06 (row counts and content fingerprints).

## Function
- **Requested transaction types map onto fewer document types.** The 22 requested types map onto 19 document
  types: material request, putaway and picking are modes of MATERIAL_ISSUE and INTERNAL_MOVE (see FLOWS.md).
- **Count posting cannot remove allocated stock.** A count variance that would remove allocated (reserved for
  picking) stock is refused ("Insufficient available stock … 0 free"). Release or reallocate the reservation
  first.
- **Batch-tracked receipts without a batch wait.** A batch-tracked Purchase receipt without a batch number does
  not post automatically: a draft inventory receipt waits for the storekeeper to enter the batch and post it.
  The same applies to serial-tracked items, whose serials are entered in Inventory.
- **Historical receipts are not backfilled.** Purchase receipts posted before the integration start enter stock
  only through the explicit reconciliation (draft receipt, administrator, reason).
- **No financial ledger.** Inventory emits Finance value events, which wait in the shared queue until a Finance
  module exists.
- **AI tools are not connected.** The 12 AI tools are metadata and read-only functions only: status
  NOT_CONNECTED, no AI service, no cost.
- **Barcode camera support depends on the browser.** Scanning uses the browser's BarcodeDetector where
  available, which is only some browsers (for example Chrome on Android). Elsewhere the camera button is
  disabled with the message "Camera scanning is not supported by this browser", and manual or keyboard-wedge
  scanner entry works.
- **Sales range moved.** The planned Sales page range was moved to 20000–29999 so that Inventory could use
  40000–49999, as ordered. No Sales pages exist yet.

## Hosted application specifics (INVENTORY-DEV-1.2)
- **Page 9000 stays the Development 1.1 build.** The hosted App settings page shows `Development · DEFERRED`; the
  repository build shows `Development · DEVICE SETTINGS`. This release does not change page 9000. A05 accepts
  exactly this earlier build and A08 reports it as `OK EARLIER BUILD`.
- **Purchase pages request `css/aferp-modules`.** PURCHASE-DEV-1.1 pages link `css/aferp-modules#MIN#.css?v=pur1`.
  Where only the root-level stylesheet exists the browser logs a 404 for it; the pages are styled by the
  application-level root file. Not changed here (Purchase pages are not modified by Inventory). Optional: upload
  `aferp-modules.css` once more with directory `css`.

## Fixed in INVENTORY-DEV-1.2
- **Preflight page signature.** 1.1 compared one total over 213 pages, so a documented earlier build of one page
  (page 9000) stopped the installation, and the output could not say which page differed. 1.2 compares page by
  page and adds A08.
- **Inventory page stylesheet link.** 1.1 pages linked `css/aferp-modules#MIN#.css?v=inv1`, which does not exist
  on the hosted application (root-level files). 1.2 pages use the application-level link.

## Fixed in INVENTORY-DEV-1.1
- **Preflight stopped on any invalid object.** INVENTORY-DEV-1.0 told the owner to stop when any invalid object
  existed, including objects unrelated to the ERP. 1.1 records the unrelated ones (I05) and stops only on invalid
  ERP objects, ERP dependencies on invalid objects, or newly invalid objects.
- **Landed cost with overlapping line ids.** In 1.0 a landed cost on a posted Purchase receipt looked up cost layers
  by line id alone. A Purchase receipt line can have the same id as a native Inventory document line in the same
  warehouse, because the two use separate id sequences. The landed cost then used the wrong share of stock on hand,
  and could revalue the native stock. 1.1 matches only layers whose stock movement came from Purchase with that
  receipt line. Found when I80 ran on a schema without Purchase demo data. A new I80 test stages the overlap on
  purpose: it fails on the 1.0 code (`11 added, expected 6`) and passes on 1.1.
- **I99 stopped halfway.** In 1.0 the empty-install rollback dropped the Inventory packages before the audit
  triggers that call them, then failed (`ORA-04098 … AFD_INV_SETTINGS_AUD is invalid`). 1.1 drops the Inventory
  tables' own triggers first.

## Development edition
- **One development owner.** `AFERP_DEV_OWNER` administers every company (shared development rule; see
  SECURITY.md).
- **Purchase version label.** In the simulated hosted schemas, the Purchase component registration reads
  `PURCHASE-DEV-1.0` after installing PURCHASE-DEV-1.1, because the 1.1 fix did not change the registration
  label. This is information only; Inventory checks the Purchase objects, not the label.
- **Earlier Purchase releases keep the old A06.** The A06 snapshot defect (no DATA lines inside SQL Workshop) is
  fixed in `src/apex/inventory` and `src/apex/purchase`. The published PURCHASE-DEV-1.0 and 1.1 release folders
  are left as published, so use the Inventory release's A06 from now on.
