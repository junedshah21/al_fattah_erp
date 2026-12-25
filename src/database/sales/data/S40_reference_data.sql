-- Global reference data for Sales & Distribution. Inserts only rows that are missing; never updates or deletes
-- existing rows (the Configuration document types SALES_ORDER, SALES_INVOICE, SALES_QUOTATION, DELIVERY_NOTE and
-- CREDIT_NOTE already exist and are kept exactly as they are).
begin
  for r in (
    select 'CUSTOMER' t, 'Customer' n, 'N' f from dual union all
    select 'SALES_ENQUIRY', 'Sales Enquiry', 'N' from dual union all
    select 'SALES_QUOTATION', 'Sales Quotation', 'N' from dual union all
    select 'SALES_CONTRACT', 'Sales Contract / Blanket Order', 'N' from dual union all
    select 'SALES_ORDER', 'Sales Order', 'N' from dual union all
    select 'CREDIT_REQUEST', 'Credit Limit / Override Request', 'N' from dual union all
    select 'PICK_LIST', 'Pick List', 'N' from dual union all
    select 'DELIVERY_NOTE', 'Delivery Note / Challan', 'N' from dual union all
    select 'SALES_INVOICE', 'Sales Invoice', 'Y' from dual union all
    select 'CREDIT_NOTE', 'Sales Credit Note', 'Y' from dual union all
    select 'SALES_DEBIT_NOTE', 'Sales Debit Note', 'Y' from dual union all
    select 'SALES_RETURN', 'Sales Return', 'N' from dual union all
    select 'SALES_ADVANCE', 'Customer Advance Reference', 'N' from dual) loop
    insert into AFD_CFG_DOCUMENT_TYPES (document_type, type_name, module_code, is_financial)
    select r.t, r.n, 'SALES', r.f from dual
     where not exists (select 1 from AFD_CFG_DOCUMENT_TYPES where document_type = r.t);
  end loop;
  -- AI assistant tool catalog (metadata only; read-only tools; no AI provider is connected; no tool writes).
  for r in (
    select 'SAL_CUSTOMER_SUMMARY' c, 'Customer summary' n, 'VIEWER' cap,
           'Status, representative, credit limit, provisional exposure, 12-month net revenue and open orders of one customer.' d,
           '{"type":"object","required":["customer_id"],"properties":{"customer_id":{"type":"integer"}},"additionalProperties":false}' j from dual union all
    select 'SAL_OPEN_ORDERS', 'Open sales orders', 'VIEWER',
           'Submitted, approved and confirmed orders not yet fully dispatched, optionally for one customer.',
           '{"type":"object","properties":{"customer_id":{"type":"integer"}},"additionalProperties":false}' from dual union all
    select 'SAL_BACKLOG', 'Backlog and backorders', 'VIEWER',
           'Open order lines with reserved, backordered and free stock quantities.',
           '{"type":"object","properties":{},"additionalProperties":false}' from dual union all
    select 'SAL_FORECAST', 'Sales forecast (separated)', 'VIEWER',
           'Confirmed revenue, committed order backlog and unconfirmed quotation pipeline of a month, reported separately.',
           '{"type":"object","properties":{"month":{"type":"string","pattern":"^[0-9]{4}-[0-9]{2}$"}},"additionalProperties":false}' from dual union all
    select 'SAL_REVENUE_BY_REP', 'Revenue by representative', 'VIEWER',
           'Net revenue and gross margin of a month by sales representative.',
           '{"type":"object","properties":{"month":{"type":"string","pattern":"^[0-9]{4}-[0-9]{2}$"}},"additionalProperties":false}' from dual union all
    select 'SAL_TOP_CUSTOMERS', 'Top customers', 'VIEWER',
           'Customers ranked by net revenue over the last N months (1 to 36).',
           '{"type":"object","properties":{"months":{"type":"integer","minimum":1,"maximum":36}},"additionalProperties":false}' from dual union all
    select 'SAL_TOP_ITEMS', 'Top items', 'VIEWER',
           'Items ranked by net revenue over the last N months (1 to 36), with quantity and gross margin.',
           '{"type":"object","properties":{"months":{"type":"integer","minimum":1,"maximum":36}},"additionalProperties":false}' from dual union all
    select 'SAL_EXPOSURE_AGEING', 'Invoiced exposure ageing', 'VIEWER',
           'Posted invoices not credited, by due-date bucket. Payments are not recorded in Sales.',
           '{"type":"object","properties":{},"additionalProperties":false}' from dual union all
    select 'SAL_PRICE_CHECK', 'Price check', 'VIEWER',
           'The price, discount, tax and minimum-price policy that would apply to a customer, item and quantity.',
           '{"type":"object","required":["customer_id","item_id"],"properties":{"customer_id":{"type":"integer"},"item_id":{"type":"integer"},"unit_id":{"type":"integer"},"quantity":{"type":"number","exclusiveMinimum":0}},"additionalProperties":false}' from dual union all
    select 'SAL_PENDING_APPROVALS', 'Pending Sales approvals', 'VIEWER',
           'Pending approval tasks of Sales documents, with whether the current user can act on them.',
           '{"type":"object","properties":{},"additionalProperties":false}' from dual union all
    select 'SAL_GST_SUMMARY', 'GST summary', 'VIEWER',
           'Taxable value and CGST, SGST, IGST and cess of posted invoices and notes of a month, by HSN/SAC and rate.',
           '{"type":"object","properties":{"month":{"type":"string","pattern":"^[0-9]{4}-[0-9]{2}$"}},"additionalProperties":false}' from dual union all
    select 'SAL_RETURNS_SUMMARY', 'Returns summary', 'VIEWER',
           'Recent sales returns with reason, status and quantities.',
           '{"type":"object","properties":{},"additionalProperties":false}' from dual) loop
    insert into AFD_AI_TOOLS (tool_code, module_code, tool_name, description, access_mode, required_capability, input_schema, status)
    select r.c, 'SALES', r.n, r.d, 'READ', r.cap, r.j, 'ENABLED' from dual
     where not exists (select 1 from AFD_AI_TOOLS where tool_code = r.c);
  end loop;
  merge into AFD_SCHEMA_COMPONENTS t using (select 'SALES' c, 'SALES-DEV-1.0' v from dual) s
     on (t.component_code = s.c and t.version_label = s.v)
   when not matched then insert (component_code, version_label, notes)
        values (s.c, s.v, 'Sales & Distribution development edition: AFD_SAL objects; Inventory through its APIs; Finance events to the outbox.');
  merge into AFD_SCHEMA_COMPONENTS t using (select 'SALES_INVENTORY_LINK' c, 'SALES-DEV-1.0' v from dual) s
     on (t.component_code = s.c and t.version_label = s.v)
   when not matched then insert (component_code, version_label, notes)
        values (s.c, s.v, 'Sales reservations, picks, issues and return receipts through AFD_INV and AFD_INV_DOC (no separate stock ledger).');
  commit;
end;
/
