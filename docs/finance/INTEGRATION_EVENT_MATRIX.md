# Integration event matrix (ERP-DEV-2.0)

Business events reach Finance through the shared outbox `AFD_INTEGRATION_EVENTS` (target module FINANCE), written by
`AFD_CORE.emit` with a unique idempotency key. Finance keeps its own state per event in `AFD_FIN_EVENT_LOG`.
Rules per event: ACCOUNTING_RULES.md section 3.

## Finance states

| State | Meaning | Next |
|---|---|---|
| (not synced) | in the outbox, not yet seen by Finance | `sync` / `process_pending` adds it |
| HISTORICAL | created before the company's go-live date | preview, then `historical_apply` (financial controller, reason) or `mark_not_applicable` |
| PENDING | waiting to be processed (or waiting for another event, e.g. the Inventory issue of a dispatch) | `process_pending` |
| FAILED | the handler raised; nothing was kept; the error is in `last_error` | fix the cause, `retry_event` (a financial controller may give another posting date) |
| POSTED | journal posted (`journal_id`) | — (reversal events reverse it) |
| RECONCILED | no journal by design (rule R2); values checked against the Inventory events | — |
| AWAITING_APPROVAL | a draft voucher waits for the cashier (`voucher_id`) | posting the voucher → POSTED; cancelling → NOT_APPLICABLE |
| NOT_APPLICABLE | nothing to post (no rule, zero value, stock-only accrual, marked with a reason) | — |
| REVERSED | its journal was reversed by a later event | — |

The outbox row becomes ACKNOWLEDGED when the event is POSTED, RECONCILED or NOT_APPLICABLE.

## Matrix

| Source | Event type | Key (idempotency) | Finance handler | Result | Waits for |
|---|---|---|---|---|---|
| Inventory | INVENTORY_VALUE_CHANGE | per document and step | `h_inv_value` | journal (or NOT_APPLICABLE when it nets to zero per account) | — |
| Inventory | INVENTORY_COST_VARIANCE | per document | `h_cost_variance` | journal | — |
| Purchase | GRNI_ACCRUAL | per receipt | `h_accrual` | journal for non-stock lines; NOT_APPLICABLE for stock-only receipts | — |
| Purchase | SERVICE_ACCRUAL | per receipt | `h_accrual` | journal | — |
| Purchase | RECEIPT_REVERSED | per receipt | `h_receipt_reversed` | reversal journal | the accrual |
| Purchase | AP_INVOICE_APPROVED | per invoice | `h_ap_invoice` | journal + payable open item (+ advance allocation) | — |
| Purchase | AP_DEBIT_NOTE, AP_CREDIT_NOTE | per note | `h_ap_note` | journal + open item, allocated to the invoice | — |
| Purchase | PAYMENT_REQUESTED | per payment request | `h_payment_request` | draft payment voucher | the invoice |
| Sales | SALES_INVOICE_POSTED | `SAL:INV:POST:<id>` | `h_sales_invoice` | journal + receivable open item | — |
| Sales | SALES_INVOICE_REVERSED | per invoice | `h_sales_invoice_reversed` | reversal journal, open item cancelled | the invoice |
| Sales | SALES_CREDIT_NOTE_POSTED, SALES_DEBIT_NOTE_POSTED | per note | `h_sales_note` | journal + open item | — |
| Sales | SALES_COGS | per delivery | `h_sales_cost` | RECONCILED | the Inventory issue events |
| Sales | SALES_COGS_REVERSED | per delivery | `h_sales_cost` | RECONCILED | the Inventory reversal events |
| Sales | SALES_RETURN_RECEIVED | `SAL:RET:RCV:<inv doc>` | `h_sales_cost` | RECONCILED | the Inventory return receipt event |
| Sales | COMMISSION_LIABILITY | per rep, month, count, amount | `h_commission` | journal for the difference | — |
| Sales | CUSTOMER_ADVANCE_REFERENCE | per advance | `h_customer_advance` | draft receipt voucher | — |
| Sales | CUSTOMER_ADVANCE_CANCELLED | per advance | `h_customer_advance` | draft cancelled (refused once posted) | — |
| any | other | — | — | NOT_APPLICABLE | — |

## Events in the local development data (before Finance)

| Company | Source | Event type | Count |
|---|---|---|---|
| 25 (AED) | Inventory | INVENTORY_VALUE_CHANGE | 58 |
| 25 | Purchase | AP_INVOICE_APPROVED / GRNI_ACCRUAL / PAYMENT_REQUESTED | 33 / 41 / 35 |
| 290 (INR) | Inventory | INVENTORY_VALUE_CHANGE | 18 |
| 290 | Sales | SALES_INVOICE_POSTED / SALES_COGS / SALES_CREDIT_NOTE_POSTED / SALES_DEBIT_NOTE_POSTED / SALES_RETURN_RECEIVED | 8 / 8 / 3 / 2 / 5 |
| 131, 132 | Inventory | INVENTORY_VALUE_CHANGE | 1 each |

All stay PENDING in the outbox after installation; none is posted. F80 replays them inside a rolled-back
transaction to test the rules (FINANCIAL_TEST_RESULTS.md).
