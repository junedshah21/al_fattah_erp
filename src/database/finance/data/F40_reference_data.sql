-- Global reference data for Finance & Accounting. Inserts only rows that are missing; existing rows (document types,
-- components) are never changed. The account role catalogue is reference data of the installer: a role says what an
-- account is used for; each company maps roles to its own accounts (posting profiles).
begin
  for r in (
    select 'AR_CONTROL' c, 'Trade receivables (control)' n, 'RECEIVABLES' g, 'ASSET' t, 'PARTY' q, 'Y' req,
           'Customer invoices and notes; settled by receipts.' d from dual union all
    select 'AP_CONTROL', 'Trade payables (control)', 'PAYABLES', 'LIABILITY', 'PARTY', 'Y', 'Supplier invoices and notes; settled by payments.' from dual union all
    select 'GRNI', 'Goods received not invoiced', 'PAYABLES', 'LIABILITY', 'PARTY', 'Y', 'Credited by receipts, debited by supplier invoices.' from dual union all
    select 'INVENTORY', 'Inventory', 'INVENTORY', 'ASSET', 'CATEGORY,WAREHOUSE', 'Y', 'Stock value; the item category inventory account is used first.' from dual union all
    select 'INVENTORY_IN_TRANSIT', 'Inventory in transit', 'INVENTORY', 'ASSET', 'WAREHOUSE', 'N', 'Stock between warehouses; falls back to Inventory.' from dual union all
    select 'COGS', 'Cost of goods sold', 'INVENTORY', 'COGS', 'CATEGORY', 'Y', 'Stock issued for sales deliveries (from the Inventory issue).' from dual union all
    select 'STOCK_CONSUMPTION', 'Consumption of stores', 'INVENTORY', 'EXPENSE', 'CATEGORY', 'Y', 'Stock issued for internal use.' from dual union all
    select 'STOCK_ADJUSTMENT', 'Stock adjustments and write-offs', 'INVENTORY', 'COGS', 'CATEGORY', 'Y', 'Counts, adjustments, damage and write-offs.' from dual union all
    select 'STOCK_RECEIPT_CLEARING', 'Stock receipt clearing', 'INVENTORY', 'LIABILITY', null, 'Y', 'Receipts not from a purchase order.' from dual union all
    select 'LANDED_COST_CLEARING', 'Landed cost clearing', 'INVENTORY', 'LIABILITY', null, 'N', 'Landed cost capitalised before the charge invoice.' from dual union all
    select 'OPENING_BALANCE_EQUITY', 'Opening balance equity', 'EQUITY', 'EQUITY', null, 'Y', 'Opening stock and opening balances.' from dual union all
    select 'RETAINED_EARNINGS', 'Retained earnings', 'EQUITY', 'EQUITY', null, 'Y', 'Profit or loss of closed years.' from dual union all
    select 'SALES_REVENUE', 'Sales revenue', 'REVENUE', 'REVENUE', 'CATEGORY', 'Y', 'Taxable value of sales invoices.' from dual union all
    select 'SALES_RETURNS', 'Sales returns and allowances', 'REVENUE', 'REVENUE', null, 'Y', 'Taxable value of sales credit notes.' from dual union all
    select 'SALES_CHARGES', 'Charges recovered from customers', 'REVENUE', 'REVENUE', null, 'Y', 'Freight and other charge lines of invoices.' from dual union all
    select 'OUTPUT_CGST', 'Output CGST', 'TAX', 'LIABILITY', 'TAX', 'Y', 'Central GST on sales.' from dual union all
    select 'OUTPUT_SGST', 'Output SGST / UTGST', 'TAX', 'LIABILITY', 'TAX', 'Y', 'State or Union Territory GST on sales.' from dual union all
    select 'OUTPUT_IGST', 'Output IGST', 'TAX', 'LIABILITY', 'TAX', 'Y', 'Integrated GST on inter-state sales.' from dual union all
    select 'OUTPUT_CESS', 'Output compensation cess', 'TAX', 'LIABILITY', 'TAX', 'Y', 'GST compensation cess on sales.' from dual union all
    select 'OUTPUT_VAT', 'Output VAT', 'TAX', 'LIABILITY', 'TAX', 'Y', 'VAT on sales (non-GST companies).' from dual union all
    select 'RCM_PAYABLE', 'Tax payable under reverse charge', 'TAX', 'LIABILITY', 'TAX', 'Y', 'Tax the company owes on reverse charge purchases.' from dual union all
    select 'INPUT_TAX', 'Input tax credit', 'TAX', 'ASSET', 'TAX', 'Y', 'Recoverable tax on purchases (by tax code profile).' from dual union all
    select 'INPUT_CGST', 'Input CGST', 'TAX', 'ASSET', 'TAX', 'N', 'Recoverable central GST.' from dual union all
    select 'INPUT_SGST', 'Input SGST / UTGST', 'TAX', 'ASSET', 'TAX', 'N', 'Recoverable state GST.' from dual union all
    select 'INPUT_IGST', 'Input IGST', 'TAX', 'ASSET', 'TAX', 'N', 'Recoverable integrated GST.' from dual union all
    select 'INPUT_CESS', 'Input cess', 'TAX', 'ASSET', 'TAX', 'N', 'Recoverable cess.' from dual union all
    select 'INPUT_VAT', 'Input VAT', 'TAX', 'ASSET', 'TAX', 'N', 'Recoverable VAT.' from dual union all
    select 'NON_RECOVERABLE_TAX', 'Non-recoverable purchase tax', 'TAX', 'COGS', 'TAX', 'Y', 'Tax without input credit (cost).' from dual union all
    select 'TDS_PAYABLE', 'TDS payable', 'TAX', 'LIABILITY', null, 'N', 'Tax deducted at source from supplier payments.' from dual union all
    select 'TCS_PAYABLE', 'TCS payable', 'TAX', 'LIABILITY', null, 'N', 'Tax collected at source.' from dual union all
    select 'TDS_RECEIVABLE', 'TDS receivable', 'TAX', 'ASSET', null, 'N', 'Tax deducted by customers.' from dual union all
    select 'FREIGHT_IN', 'Freight inward', 'PAYABLES', 'COGS', null, 'Y', 'Freight charged on supplier invoices.' from dual union all
    select 'PRICE_VARIANCE', 'Purchase price and exchange variance', 'PAYABLES', 'COGS', null, 'Y', 'Invoice against receipt valuation differences.' from dual union all
    select 'PURCHASE_EXPENSE', 'Purchase expense (non-stock)', 'PAYABLES', 'EXPENSE', 'CATEGORY', 'Y', 'Services and non-stock items without an account on the order line.' from dual union all
    select 'SUPPLIER_ADVANCE', 'Advances to suppliers', 'PAYABLES', 'ASSET', 'PARTY', 'Y', 'Payments before invoice.' from dual union all
    select 'CUSTOMER_ADVANCE', 'Advances from customers', 'RECEIVABLES', 'LIABILITY', 'PARTY', 'Y', 'Receipts before invoice.' from dual union all
    select 'FX_GAIN', 'Exchange gain (realised)', 'FX', 'OTHER_INCOME', null, 'Y', 'Settlement at a better rate.' from dual union all
    select 'FX_LOSS', 'Exchange loss (realised)', 'FX', 'OTHER_EXPENSE', null, 'Y', 'Settlement at a worse rate.' from dual union all
    select 'FX_UNREALISED', 'Unrealised exchange difference', 'FX', 'OTHER_EXPENSE', null, 'N', 'Period-end revaluation (reversed next day).' from dual union all
    select 'ROUNDING', 'Rounding differences', 'GENERAL', 'OTHER_EXPENSE', null, 'Y', 'Invoice round-off and conversion rounding within tolerance.' from dual union all
    select 'COMMISSION_EXPENSE', 'Sales commission', 'RECEIVABLES', 'EXPENSE', null, 'N', 'Approved commission of sales representatives.' from dual union all
    select 'COMMISSION_PAYABLE', 'Commission payable', 'RECEIVABLES', 'LIABILITY', null, 'N', 'Commission approved and not paid.' from dual union all
    select 'BAD_DEBT_EXPENSE', 'Bad debts', 'RECEIVABLES', 'EXPENSE', null, 'N', 'Receivables written off.' from dual union all
    select 'BAD_DEBT_PROVISION', 'Provision for doubtful debts', 'RECEIVABLES', 'ASSET', null, 'N', 'Contra receivable provision.' from dual union all
    select 'BANK_CHARGES', 'Bank charges', 'CASH', 'EXPENSE', null, 'N', 'Charges on bank statements.' from dual union all
    select 'ASSET_DISPOSAL', 'Gain or loss on disposal', 'ASSETS', 'OTHER_EXPENSE', null, 'N', 'Disposal of fixed assets.' from dual union all
    select 'IC_DUE_FROM', 'Intercompany receivable', 'INTERCOMPANY', 'ASSET', null, 'N', 'Amounts due from group companies.' from dual union all
    select 'IC_DUE_TO', 'Intercompany payable', 'INTERCOMPANY', 'LIABILITY', null, 'N', 'Amounts due to group companies.' from dual) loop
    insert into AFD_FIN_ROLE_CATALOG (role_code, role_name, role_group, account_type, qualifiers, required_flag, description)
    select r.c, r.n, r.g, r.t, r.q, r.req, r.d from dual where not exists (select 1 from AFD_FIN_ROLE_CATALOG where role_code = r.c);
  end loop;
  for r in (
    select 'JOURNAL' t, 'Journal Voucher' n, 'Y' f from dual union all
    select 'FIN_PAYMENT', 'Payment Voucher', 'Y' from dual union all
    select 'FIN_RECEIPT', 'Receipt Voucher', 'Y' from dual union all
    select 'FIN_CONTRA', 'Contra Voucher (bank / cash transfer)', 'Y' from dual union all
    select 'PETTY_CASH', 'Petty Cash Voucher', 'Y' from dual union all
    select 'FIXED_ASSET', 'Fixed Asset', 'N' from dual) loop
    insert into AFD_CFG_DOCUMENT_TYPES (document_type, type_name, module_code, is_financial)
    select r.t, r.n, 'FINANCE', r.f from dual where not exists (select 1 from AFD_CFG_DOCUMENT_TYPES where document_type = r.t);
  end loop;
  merge into AFD_SCHEMA_COMPONENTS t using (select 'FINANCE' c, 'ERP-DEV-2.0' v from dual) s
     on (t.component_code = s.c and t.version_label = s.v)
   when not matched then insert (component_code, version_label, notes)
        values (s.c, s.v, 'Finance & Accounting development edition: AFD_FIN objects; posts the business events of Purchase, Inventory and Sales. Inactive per company until set up and activated.');
  commit;
end;
/
