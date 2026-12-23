# Inventory process flows (INVENTORY-DEV-1.2)

## Document workflow (all stock documents)
```mermaid
stateDiagram-v2
  [*] --> DRAFT
  DRAFT --> SUBMITTED: submit
  SUBMITTED --> APPROVED: approve (or no approval required)
  SUBMITTED --> REJECTED: reject
  REJECTED --> SUBMITTED: submit again
  SUBMITTED --> DRAFT: back to draft
  APPROVED --> DRAFT: back to draft
  REJECTED --> DRAFT: back to draft
  DRAFT --> POSTED: post (no approval required)
  APPROVED --> POSTED: post
  APPROVED --> DISPATCHED: dispatch (transfer)
  DISPATCHED --> PARTIALLY_RECEIVED: receive part
  PARTIALLY_RECEIVED --> RECEIVED: receive rest
  DISPATCHED --> RECEIVED: receive all
  DRAFT --> CANCELLED: cancel
  SUBMITTED --> CANCELLED: cancel
  APPROVED --> CANCELLED: cancel
  REJECTED --> CANCELLED: cancel
  POSTED --> REVERSED: posted reversal document
  RECEIVED --> REVERSED: posted reversal document
```
- **Submitting** computes the document value. It routes the document to approval (SUBMITTED) when the company
  requires approval for that type, or when the value is at or above the high-value threshold. Otherwise the
  document becomes APPROVED at once with the note "No approval required by the company inventory policy".
- **Posting** is allowed from APPROVED, or straight from DRAFT when the document needs no approval (the check is
  repeated at posting). It runs in one transaction for all lines. It writes the ledger, balances,
  positions, cost layers and serial moves. A failure in any line posts nothing.
- **Reversal** creates a draft STOCK_REVERSAL. That document is approved and posted like any other, and the
  original becomes REVERSED. Documents are never deleted.
- **Purchase-sourced documents:** goods receipts, quality releases and supplier returns created from Purchase are
  cancelled or reversed through Purchase (GRN reversal), not in Inventory.

## Document types (19) and the requested transaction types
The 22 requested transaction types are covered by 19 document types. Material request, putaway and picking are
modes of existing types, not separate types.

| Requested | Document type | Stock effect |
|---|---|---|
| Opening stock | OPENING_STOCK | + to location, status |
| Goods receipt (from Purchase) | INV_GOODS_RECEIPT | + QUARANTINE or AVAILABLE |
| Material receipt (non-Purchase) | MATERIAL_RECEIPT | + |
| Material request | MATERIAL_ISSUE in request mode (workbench 40405) | none until issued |
| Material issue | MATERIAL_ISSUE | − to cost centre / project |
| Material return | MATERIAL_RETURN | + back from consumption |
| Stock transfer (warehouse to warehouse) | STOCK_TRANSFER | − source, + IN_TRANSIT; receipt − IN_TRANSIT, + destination |
| Internal move / putaway / picking | INTERNAL_MOVE (putaway and picking workbenches 40401, 40402) | location to location |
| Stock adjustment | STOCK_ADJUSTMENT | + / − |
| Write-off | STOCK_WRITE_OFF | − |
| Damage | DAMAGE_MOVEMENT | status → DAMAGED |
| Expiry | EXPIRY_MOVEMENT ("Add expired stock" fills the lines) | status → EXPIRED |
| Reclassification (status or item) | STOCK_RECLASSIFICATION | status / batch change |
| Supplier return | SUPPLIER_RETURN | − (rejected stock first) |
| Quality release | QUALITY_RELEASE | QUARANTINE → AVAILABLE / REJECTED / BLOCKED |
| Count adjustment | COUNT_ADJUSTMENT (created by a posted count) | + / − variance |
| Cost adjustment / landed cost | COST_ADJUSTMENT | value only |
| Reversal | STOCK_REVERSAL | opposite of the original |
| Stock count | STOCK_COUNT (count sheets 40600–40604) | none until variance posted |
| Reservation | STOCK_RESERVATION (40500–40502) | reserved / allocated, not moved |

## Purchase to Inventory
```mermaid
sequenceDiagram
  participant P as Purchase
  participant Q as AFD_INTEGRATION_EVENTS
  participant I as AFD_INV_PUR
  participant S as Stock engine
  P->>Q: GRN posted (same transaction)
  Q->>I: trigger AFD_INV_PURCHASE_EVENTS
  alt complete (warehouse, batch, expiry known)
    I->>S: INV_GOODS_RECEIPT posted (QUARANTINE if inspection needed)
  else batch, expiry or serials missing
    I-->>I: draft INV_GOODS_RECEIPT, event WAITING
    Note over I: storekeeper completes and posts (40312)
  end
  P->>Q: inspection decision
  Q->>I: QUALITY_RELEASE (QUARANTINE → AVAILABLE / REJECTED / BLOCKED)
  Note over S: putaway (40401) moves stock from RECEIVING to bins
```

## Transfer
1. Create the STOCK_TRANSFER (40315, or from a replenishment recommendation).
2. Approve it, then dispatch (40403/40404). Stock leaves the source and is IN_TRANSIT.
3. At the destination, receive (40304) all or part. Every receipt posts the quantity received.
4. Stock in transit and transfer lead times are reported on 40909 and 40910.

## Count
1. Create a count (40601): by warehouse, location or items; blind or with expected quantities; snapshot at start.
2. Enter counts (40603), including found items (40604). Mark lines for recount where needed.
3. Submit. Variances need approval when the company requires it.
4. Posting creates and posts one COUNT_ADJUSTMENT. A variance that would remove allocated stock is refused
   ("Insufficient available stock … 0 free").

## Reservation (Sales API)
1. Reserve, which reduces free stock.
2. Allocate to batches and locations (FEFO/FIFO).
3. Pick (an INTERNAL_MOVE to dispatch) and issue (a MATERIAL_ISSUE), or release / cancel.

## Replenishment
1. Calculate (40700).
2. An approver approves or dismisses each recommendation.
3. Conversion creates a draft Purchase requisition, or a draft stock transfer. It never creates a purchase order.

## Mobile, scanning, printing
- **Workbenches:** 40400–40406 and Scan and find (40001) work at 390 px and in dark mode.
- **Scanning:**
  - the camera uses the browser's BarcodeDetector where available;
  - manual entry always works;
  - a scan resolves item codes, SKUs and barcodes, batch numbers, serial numbers, locations and document numbers.
- **Printing:** documents print with the shared print templates (40950).
