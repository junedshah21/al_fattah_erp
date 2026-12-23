# Integration (INVENTORY-DEV-1.2)

## Purchase → Inventory
Purchase writes an outbox event (`AFD_INTEGRATION_EVENTS`, target INVENTORY) in the same transaction as the
Purchase action. Trigger `AFD_INV_PURCHASE_EVENTS` hands each new event to `AFD_INV_PUR`. The stock effect
therefore commits or rolls back **together** with the Purchase document.

| Purchase action (event) | Inventory effect |
|---|---|
| GRN posted (GOODS_RECEIVED) | INV_GOODS_RECEIPT: lines needing inspection go to QUARANTINE, others to AVAILABLE. It is posted at once when complete (warehouse, batch and expiry known, no serials needed). Otherwise it is kept as a **draft** for the storekeeper, and the event is WAITING. |
| Inspection decision (QUALITY_DECISION) | QUALITY_RELEASE: QUARANTINE → AVAILABLE (accepted, or rejected "use as is"); → REJECTED (return to supplier, scrap); → BLOCKED (rework) |
| Return posted (GOODS_RETURNED) | SUPPLIER_RETURN of the receipt line's stock (rejected stock first) |
| GRN reversed (RECEIPT_REVERSED) | the draft receipt is cancelled, or the posted receipt gets a STOCK_REVERSAL |
| Landed cost allocated / reversed | COST_ADJUSTMENT of the receipt stock still on hand; the share already issued becomes a Finance variance event |
| PO issued, amended, cancelled | no stock effect. **Expected incoming** reads open PO lines live. |

Further rules:
- **Items that never enter stock:** non-stock, service and asset items (the event is NOT_APPLICABLE).
- **Exactly once:** each event is handled once (`AFD_INV_EVENT_LOG` primary key = event id), and each receipt
  line enters stock once (`AFD_INV_SOURCE_LINKS` unique key). Retries cannot post twice.
- **Waiting and failed events:** they are retried from page 40800 (**Retry waiting events**) or one at a time on
  40801. A decision that waits for an unposted receipt is applied automatically when that receipt is posted.
- **Integration mode** (company setting, page 40119):
  - **AUTO** (default): events are processed at once;
  - **MANUAL**: events wait for the storekeeper;
  - **OFF**: events are recorded as HISTORICAL.

### Receipts from before Inventory existed
- **What happens to them:** events created before the company's integration start time (the moment I50 ran), or
  while integration is OFF, are **HISTORICAL**. They are **never** posted automatically.
- **Where to see them:** page 40800 lists posted Purchase receipts whose stock lines are not in stock
  (`AFD_INV_PUR_RECON_V`).
- **How to bring one in:** an administrator uses **Bring a receipt into stock** (40802) for one receipt, with a
  reason. This creates a **draft** INV_GOODS_RECEIPT from the receipt's current Purchase position (received less
  returned, split into available / quarantine / rejected).
- **After that:** the draft is approved and posted like any document. The action is audited and possible only
  once per receipt.

Tested by:
- I80 (integration section);
- the browser flow (`t_purchase_flow.js`, then `t_inventory_flow.js` step 9: a batch-tracked receipt waits, and
  the storekeeper enters the batch and posts);
- the clean-room install. Purchase events created before the install stayed untouched (PENDING), and no stock
  was created for them.

## Inventory → Finance
- **No ledger posting.** Inventory never posts to a financial ledger.
- **Value events:** a posted document that changes stock value emits **one** `INVENTORY_VALUE_CHANGE` event to
  FINANCE through `AFD_CORE.emit`, idempotent per document. Landed-cost shares of stock already issued emit
  `INVENTORY_COST_VARIANCE`.
- **Where they wait:** Finance is not installed, so the events stay in the shared queue. Page 40911 (Finance
  value events) lists them.

## Inventory → Purchase (replenishment)
- **Calculation:** replenishment computes recommendations from min/max, reorder level, safety stock, lead time
  and expected receipts (`AFD_INV_RPL.calculate`; page 40700).
- **Before conversion:** an approver approves or dismisses each recommendation.
- **What conversion creates:**
  - a **draft Purchase requisition** for PURCHASE recommendations;
  - a **draft stock transfer** for TRANSFER recommendations, from the source warehouse.
- **No automatic purchase orders.** Inventory never creates a purchase order.

## Inventory for Sales and production (reservations API)
Future modules (Sales, production) reserve stock through the API, not through tables:

| Call | Does |
|---|---|
| `AFD_INV.availability_json(item, warehouse)` | JSON: on hand, available, reserved, allocated, free, quarantine, in transit, expected |
| `AFD_INV.reserve(item, warehouse, qty, unit, source_module, source_doc_type, source_doc_id, source_line_id, source_ref, expires_at, batch, partial, request_key)` | reserves free stock (company from the warehouse); refuses when free stock is short unless `p_partial = 'Y'`; idempotent with a request key |
| `AFD_INV.allocate(reservation, qty)` | ties the reservation to batches and locations: FEFO (earliest expiry) or FIFO, as the item's picking rule says |
| `AFD_INV.release(reservation, qty, reason)` | gives back the reserved quantity |
| `AFD_INV.cancel_reservation(reservation, reason)` | cancels the reservation |
| `AFD_INV.expire_reservations(company)` | releases reservations past their expiry |
| pick and issue (page 40502) | create and post a picking move and a material issue |

Reserved and allocated stock is excluded from *free* stock. A count variance can never remove allocated stock.

## Printing and exports
- **Printing:** documents print through the shared `AFD_PRINT` templates (package `AFD_INV_PRINT`, page 40950).
- **Exports:** every report is an interactive report with CSV/Excel download (tested: availability CSV, flow
  step 7).
