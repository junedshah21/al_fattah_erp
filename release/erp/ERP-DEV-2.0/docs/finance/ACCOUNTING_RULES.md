# Accounting rules (ERP-DEV-2.0)

These are the rules the Finance engine (`AFD_FIN_ENG`) and the Finance packages apply. They are designed for a
synthetic Indian trading company (GST) and also work for VAT companies. **They are not certified for statutory use:
a qualified accountant must review the chart of accounts, the account role mapping and these rules before real use.**

Source: `src/database/finance/packages/*.sql`. Tests: `src/database/finance/tests/F80_FUNCTIONAL_TESTS.sql`,
`tests/db/fin_concurrency.sh` (results in FINANCIAL_TEST_RESULTS.md).

## 1. General principles

| # | Rule |
|---|---|
| G1 | Every ledger entry is a balanced journal (base currency debits = credits; checked when posting and by a guard). Posted journals and their lines are never changed or deleted; corrections are reversal journals. |
| G2 | Accounts are found through **account roles** (AR_CONTROL, GRNI, INVENTORY, …). Each company maps roles to its own accounts with effective-dated **posting profiles**; the most specific active profile wins (party → tax code → warehouse → item category → company-wide). An item category's own inventory or expense account is used before the company-wide profile. |
| G3 | Control accounts (receivables, payables, GRNI, inventory, bank, cash, advances, retained earnings) cannot be used in manual journals (`allow_manual = N`); only the engine and the voucher functions post to them. |
| G4 | Postings need an OPEN accounting period. Periods are generated monthly from the Configuration financial years. Closed periods accept nothing; locked periods are reopened only by a Finance administrator; periods of a closed year cannot be reopened. |
| G5 | User journals cannot be dated beyond the allowed future days (default 0). Period-end system journals (revaluation, depreciation, year close) are dated on the last day of the period. |
| G6 | Base-currency rounding differences within the company tolerance (default 1.00) go to the ROUNDING role; larger differences refuse the posting. |
| G7 | Nothing is posted during installation. Finance is inactive (SETUP) for every company until a financial controller sets a go-live date, maps every required role and activates it. |
| G8 | Business events created **before the go-live date are HISTORICAL**: they are never posted automatically. A financial controller previews each one (dry run, nothing kept) and posts it individually with a recorded reason (`historical_apply`), or marks it not applicable. |
| G9 | Each business event is posted **at most once**: one Finance log row per event (locked with `for update skip locked` while processed), one live journal per source key (unique index), and the handler runs inside a savepoint (a failure leaves nothing and marks the event FAILED). |
| G10 | Finance never changes Purchase, Inventory or Sales documents. It acknowledges the outbox event (`status = ACKNOWLEDGED`) once handled. The only call into another module is confirming a supplier advance as paid in Purchase, and only when the cashier also holds Purchase administrator access. |

## 2. No double counting (cross-module rules)

| # | Rule | Why |
|---|---|---|
| R1 | Stock lines of a purchase receipt are posted **from the Inventory receipt** (Dr Inventory / Cr GRNI at the Inventory ledger value = accepted quantity × order price × order rate). The Purchase GRNI_ACCRUAL event posts only non-stock lines (services, consumables): Dr expense / Cr GRNI. When a receipt has only stock lines the accrual event is NOT_APPLICABLE. | Purchase and Inventory both report the same receipt. |
| R2 | Cost of goods sold is posted **from the Inventory issue** of the dispatch (Dr COGS / Cr Inventory) and reversed from the Inventory return receipt of a sales return. The Sales events SALES_COGS, SALES_COGS_REVERSED and SALES_RETURN_RECEIVED are **RECONCILED** (no journal): the engine checks that the Inventory value events of the named documents exist and that their value equals the Sales value within the tolerance; it waits while an Inventory event is missing and fails (for review) on a difference. | Sales and Inventory both report the same dispatch. |
| R3 | Requisitions, purchase orders, quotations and sales orders post nothing (they are commitments, tracked by the budget consumption of Purchase). | Only documents that change assets or obligations are accounted. |
| R4 | Inventory valuation is the one of Inventory (`AFD_INV_LEDGER.value_base`); Finance never revalues stock. | One costing engine. |
| R5 | A Sales stock issue or return is cost of sales when Sales recorded it (`AFD_SAL_INV_LINKS`, link ISSUE or RETURN_RECEIPT), even if the Inventory document carries no source module. | Found in testing: return receipts have no source module. |

## 3. Event rules

| Event (source) | Journal | Notes |
|---|---|---|
| INVENTORY_VALUE_CHANGE (Inventory) | Dr/Cr Inventory per account (net per document) / offset by document type: opening stock → OPENING_BALANCE_EQUITY; purchase receipt → GRNI (+ GRNI subledger per order line); other receipts → STOCK_RECEIPT_CLEARING; Sales issue/return → COGS (R5); other issues/returns → STOCK_CONSUMPTION (with cost centre/project); supplier return → GRNI; adjustments, counts, write-offs → STOCK_ADJUSTMENT; landed cost from Purchase → LANDED_COST_CLEARING; transfers, reclassifications, moves, quality release → none (must net to zero; transit movements use INVENTORY_IN_TRANSIT); reversal → the original document's offset. | Moves between locations of one ledger account post nothing (NOT_APPLICABLE). |
| INVENTORY_COST_VARIANCE (Inventory) | Dr PRICE_VARIANCE / Cr LANDED_COST_CLEARING | Landed cost that could not be capitalised. |
| GRNI_ACCRUAL, SERVICE_ACCRUAL (Purchase) | Dr expense (order line account → item category → PURCHASE_EXPENSE) / Cr GRNI, non-stock lines only (R1), at received qty × order unit cost × order rate | Quantity already expensed by an invoice that came first is matched (DIRECT_MATCH), not accrued again. |
| RECEIPT_REVERSED (Purchase) | Reversal of the accrual journal, with reversing GRNI entries | Waits while the accrual is unposted. |
| AP_INVOICE_APPROVED (Purchase) | Dr GRNI (average open GRNI value of the matched quantity; unreceived stock quantity at order valuation) or Dr expense (unreceived non-stock, two-way) / Dr input tax per line (INPUT_TAX, or NON_RECOVERABLE_TAX when the tax rule has no input credit) / Dr FREIGHT_IN / Cr AP_CONTROL (total × invoice rate) with an open item / PRICE_VARIANCE takes the difference (price and exchange). Reverse charge: Dr input tax / Cr RCM_PAYABLE and the payable excludes that tax. | Advances applied in Purchase are allocated to the Finance advance payment when it exists; otherwise a note asks the accountant to allocate when the payment is recorded. |
| AP_DEBIT_NOTE / AP_CREDIT_NOTE (Purchase) | Debit note: Dr AP / Cr input tax / Cr GRNI (goods returned, per order line) or PRICE_VARIANCE; allocated to the invoice. Credit note: the reverse. | |
| PAYMENT_REQUESTED (Purchase) | none: a **draft payment voucher** for the cashier (event AWAITING_APPROVAL) | Nothing is paid. Waits while the invoice is unposted. Posting the voucher marks the event POSTED; cancelling it marks it NOT_APPLICABLE. |
| SALES_INVOICE_POSTED (Sales) | Dr AR_CONTROL (total in base) with an open item / Cr SALES_REVENUE per item (category profile), SALES_CHARGES for charge lines / Cr OUTPUT_CGST, SGST, IGST, CESS, VAT / round-off to ROUNDING within tolerance | |
| SALES_INVOICE_REVERSED (Sales) | Reversal of the invoice journal; the open item is cancelled (only while fully open) | |
| SALES_CREDIT_NOTE_POSTED / SALES_DEBIT_NOTE_POSTED (Sales) | Credit: Dr SALES_RETURNS, Dr output taxes / Cr AR (negative open item, allocated to the invoice). Debit: the reverse with SALES_REVENUE. | |
| SALES_COGS, SALES_COGS_REVERSED, SALES_RETURN_RECEIVED (Sales) | none: RECONCILED (R2) | |
| COMMISSION_LIABILITY (Sales) | Dr COMMISSION_EXPENSE / Cr COMMISSION_PAYABLE for the difference against what is already posted for the representative and month | Dated at the month end, or the approval date while the month is running. |
| CUSTOMER_ADVANCE_REFERENCE / _CANCELLED (Sales) | none: a draft receipt voucher; the cancellation cancels the draft (refused once the receipt is posted) | |
| any other event type | none: NOT_APPLICABLE with a note | |

## 4. Vouchers, settlement and foreign currency

| # | Rule |
|---|---|
| V1 | Payment: Dr AP (settlement) or SUPPLIER_ADVANCE (advance) / Cr bank (net of TDS) / Cr TDS_PAYABLE. Receipt: Dr bank / Dr TDS_RECEIVABLE / Cr AR or CUSTOMER_ADVANCE. Refunds reverse the direction. Contra: bank to bank/cash. Petty cash: Dr expense / Cr petty cash. |
| V2 | Every posted payment or receipt is an open item; settlements are allocated to the target item or FIFO by due date. Payments may need approval by policy (ALWAYS / ABOVE an amount / NEVER); receipts never wait. A bank-matched voucher cannot be reversed. |
| V3 | Open item signs: receivables positive, customer receipts/credits negative; supplier invoices positive, supplier payments/debits negative. Allocation pairs a positive and a negative item of the same party and currency. |
| V4 | Realised exchange difference: when the two items of an allocation carry different base values, the difference goes to FX_LOSS or FX_GAIN in the same journal. Example (tested): 100 USD received at 83 (8,300) and refunded at 85 (8,500) → loss 200. |
| V5 | Unrealised exchange difference: at period end, open foreign currency items are revalued at the period-end rate (FX_UNREALISED); the journal reverses on the next day. Each period is revalued once. |

## 5. Closing, assets and budgets

| # | Rule |
|---|---|
| C1 | Closing checklist (blocking unless stated): unposted journals; pending or failed events; trial balance of the period; receivable and payable subledgers equal their control accounts. Warnings (may be waived with a reason by a financial controller): open vouchers, unmatched bank lines, GRNI older than 90 days, inventory accounts against the stock ledger, missing depreciation, accruals due for reversal. |
| C2 | Year close: all earlier periods closed; the closing journal moves every revenue, cost and expense account of the year to RETAINED_EARNINGS on the last day; the year is marked closed. |
| C3 | Fixed assets: straight-line or written-down-value monthly depreciation (Dr depreciation / Cr accumulated depreciation), once per asset and period; disposal removes cost and accumulated depreciation and posts the gain or loss to ASSET_DISPOSAL. |
| C4 | Budgets: Purchase records reservations, commitments and actuals; the Finance budget report adds them up. Budget control on Finance journals is a setting (OFF / WARN / BLOCK). |

## 6. Cut-over (go-live) guidance
- Opening balances are entered as OPENING journals (financial controller) dated before the first posted event.
- Goods received before go-live and invoiced after go-live: the invoice debits GRNI at order valuation, which leaves a
  negative GRNI line in the subledger until the opening GRNI balance is posted. The GRNI report shows these lines;
  include open GRNI in the opening balances.
- Historical events (before go-live) are reviewed and posted one by one, or marked not applicable when the opening
  balances already contain them. **Never post historical events and opening balances for the same transactions.**

## 7. Known limitations (development edition)
- Tax rules beyond the role mapping (place of supply, ITC eligibility by section, blocked credits) follow the Sales and
  Purchase documents; Finance does not recompute tax. GST, TDS and TCS returns are not filed; no statutory submission
  is made.
- No real bank connection: statements are imported from CSV text; payments are recorded, never executed.
- Re-running Purchase P35 re-creates the ledger-master audit triggers with the Purchase-only check; re-run F30 after it.
- Rounding: inventory postings are rounded per document and account, so the inventory accounts may differ from the
  stock ledger by at most 0.01 per document (tested; within the closing tolerance).
