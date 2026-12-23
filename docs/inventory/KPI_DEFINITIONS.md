# Inventory KPI definitions (INVENTORY-DEV-1.0)

These are the definitions shown on page 40914 (KPI definitions); the same text is generated from
`tools/afgen/inventory_pages.py`.
- **Source of every figure:** posted documents and the stock ledger (`AFD_INV_LEDGER`), through views filtered to
  the user's companies and warehouses.
- **Units:** quantities are in the item's base unit; values are in the company's valuation currency.
- **Settings used:** the near-expiry days, slow-moving days and non-moving days come from the company's
  Inventory settings (page 40119).

| KPI | Definition | Shown on |
|---|---|---|
| Stock value | Sum of stock value over item positions (FIFO: remaining cost layers; moving average: quantity x average cost), in the company valuation currency. In-transit stock is valued at the receiving warehouse. | 40210 Stock valuation, dashboard 40000 |
| On hand | Available + quarantine + rejected + damaged + blocked + expired quantity in base units (in transit excluded). | 40200, 40201, 40202 |
| Free | Available - reserved. Only free stock can be issued or newly reserved. | 40200, 40201, reservations |
| Expected | Open purchase order quantity not yet received (issued orders) plus quantity in transit to the warehouse. | 40208 Expected incoming |
| Low stock / out of stock | Below reorder level (or minimum) after safety stock; out of stock = free quantity 0 or less. | dashboard 40000, 40700 |
| Near expiry | Batches with stock whose expiry date is within the company's near-expiry days; expired = expiry date passed. | 40906 Expiry, dashboard |
| Ageing | On-hand quantity split by the receipt date of the remaining cost layers: 0-30, 31-60, 61-90, 91-180, over 180 days. | 40901 |
| Slow, non-moving, dead | Idle days since the last issue: slow from the company's slow-moving days, non-moving from its non-moving days, dead when the item was never issued. | 40902 |
| ABC class | Items ordered by issue value of the last 365 days: A up to 80 % cumulative, B up to 95 %, C the rest. | 40903 |
| Turnover | Issue value of the last 365 days divided by current stock value. Days of cover = on hand / (issued quantity / 365). | 40904 |
| Occupancy | Locations holding stock / active stock locations; capacity used = on hand / recorded capacity. | 40908 |
| Transfer lead time | Hours from dispatch to the last receipt of the transfer. | 40909 |
| Count variance | Final counted quantity (recount when entered) - snapshot quantity, valued at the snapshot unit cost. | 40602, 40603 |
| Reconciliation | Ledger totals = stock balances = item positions; ledger value = position value; FIFO layer value = position value; serials in stock = serial-tracked balances; active reservations = reserved quantities. | 40907 |
