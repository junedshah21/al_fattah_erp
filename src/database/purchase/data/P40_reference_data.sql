-- Global reference data for Purchase. Inserts only rows that are missing; never updates
-- or deletes existing Configuration rows.
begin
  for r in (
    select 'PURCHASE_RFQ' t, 'Request for Quotation / Proposal' n, 'N' f from dual union all
    select 'PURCHASE_CONTRACT', 'Purchase Contract / Blanket Agreement', 'Y' from dual union all
    select 'SERVICE_ENTRY', 'Service Entry Sheet', 'N' from dual union all
    select 'QUALITY_INSPECTION', 'Receiving Inspection', 'N' from dual union all
    select 'PURCHASE_RETURN', 'Purchase Return', 'N' from dual union all
    select 'PURCHASE_DEBIT_NOTE', 'Supplier Debit Note', 'Y' from dual union all
    select 'PURCHASE_CREDIT_NOTE', 'Supplier Credit Note', 'Y' from dual union all
    select 'SUPPLIER_ADVANCE', 'Supplier Advance', 'Y' from dual union all
    select 'PAYMENT_REQUEST', 'Supplier Payment Request', 'Y' from dual union all
    select 'LANDED_COST', 'Landed Cost', 'Y' from dual union all
    select 'SUPPLIER', 'Supplier Registration', 'N' from dual) loop
    insert into AFD_CFG_DOCUMENT_TYPES (document_type, type_name, module_code, is_financial)
    select r.t, r.n, 'PURCHASE', r.f from dual
     where not exists (select 1 from AFD_CFG_DOCUMENT_TYPES where document_type = r.t);
  end loop;
  -- Trade-term codes (Incoterms(R) 2020 edition). Names only; the rules are published by ICC.
  for r in (
    select 'EXW' c, 'Ex Works' n, 'ANY' m from dual union all
    select 'FCA', 'Free Carrier', 'ANY' from dual union all
    select 'CPT', 'Carriage Paid To', 'ANY' from dual union all
    select 'CIP', 'Carriage and Insurance Paid To', 'ANY' from dual union all
    select 'DAP', 'Delivered at Place', 'ANY' from dual union all
    select 'DPU', 'Delivered at Place Unloaded', 'ANY' from dual union all
    select 'DDP', 'Delivered Duty Paid', 'ANY' from dual union all
    select 'FAS', 'Free Alongside Ship', 'SEA' from dual union all
    select 'FOB', 'Free on Board', 'SEA' from dual union all
    select 'CFR', 'Cost and Freight', 'SEA' from dual union all
    select 'CIF', 'Cost, Insurance and Freight', 'SEA' from dual) loop
    insert into AFD_INCOTERMS (incoterm_code, incoterm_name, edition_year, transport_mode)
    select r.c, r.n, 2020, r.m from dual where not exists (select 1 from AFD_INCOTERMS where incoterm_code = r.c);
  end loop;
  -- AI assistant tool catalog (metadata only; read-only tools; no AI provider is connected).
  for r in (
    select 'PUR_OPEN_APPROVALS' c, 'Open purchase approvals' n, 'APPROVER' cap,
           'Pending approval steps of the company with document, level, amount and due date.' d,
           '{"type":"object","properties":{},"additionalProperties":false}' j from dual union all
    select 'PUR_DOCUMENT_SUMMARY', 'Purchase document summary', 'VIEWER',
           'Header fields, lines and totals of one Purchase document (same content as its print layout).',
           '{"type":"object","required":["doc_type","doc_id"],"properties":{"doc_type":{"type":"string"},"doc_id":{"type":"integer"}},"additionalProperties":false}' from dual union all
    select 'PUR_SUPPLIER_OVERVIEW', 'Supplier overview', 'VIEWER',
           'Supplier status, risk rating and open order totals. Bank and contact details are not included.',
           '{"type":"object","required":["supplier_id"],"properties":{"supplier_id":{"type":"integer"}},"additionalProperties":false}' from dual union all
    select 'PUR_SPEND_SUMMARY', 'Spend by supplier', 'VIEWER',
           'Issued and closed order value in the company base currency by supplier for the last N days (1 to 730).',
           '{"type":"object","properties":{"days":{"type":"integer","minimum":1,"maximum":730}},"additionalProperties":false}' from dual union all
    select 'PUR_OVERDUE_DELIVERIES', 'Overdue deliveries', 'VIEWER',
           'Order lines whose scheduled delivery date has passed with quantity still open.',
           '{"type":"object","properties":{},"additionalProperties":false}' from dual) loop
    insert into AFD_AI_TOOLS (tool_code, module_code, tool_name, description, access_mode, required_capability, input_schema, status)
    select r.c, 'PURCHASE', r.n, r.d, 'READ', r.cap, r.j, 'ENABLED' from dual
     where not exists (select 1 from AFD_AI_TOOLS where tool_code = r.c);
  end loop;
  merge into AFD_SCHEMA_COMPONENTS t using (select 'PURCHASE' c, 'PURCHASE-DEV-1.0' v from dual) s
     on (t.component_code = s.c and t.version_label = s.v)
   when not matched then insert (component_code, version_label, notes)
        values (s.c, s.v, 'Purchase Management development edition: shared foundations and AFD_PUR objects.');
  commit;
  dbms_output.put_line('Reference data ready.');
end;
/
