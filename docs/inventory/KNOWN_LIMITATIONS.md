# Known limitations (INVENTORY-DEV-1.0)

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

## Development edition
- **One development owner.** `AFERP_DEV_OWNER` administers every company (shared development rule; see
  SECURITY.md).
- **Purchase version label.** In the simulated hosted schemas, the Purchase component registration reads
  `PURCHASE-DEV-1.0` after installing PURCHASE-DEV-1.1, because the 1.1 fix did not change the registration
  label. This is information only; Inventory checks the Purchase objects, not the label.
- **Earlier Purchase releases keep the old A06.** The A06 snapshot defect (no DATA lines inside SQL Workshop) is
  fixed in `src/apex/inventory` and `src/apex/purchase`. The published PURCHASE-DEV-1.0 and 1.1 release folders
  are left as published, so use the Inventory release's A06 from now on.
