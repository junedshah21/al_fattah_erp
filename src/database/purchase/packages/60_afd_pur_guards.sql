-- Server-side guards that apply whatever screen or API writes the data:
-- document numbering, editable-state enforcement and immutable posted lines.

create or replace trigger AFD_PUR_REQUISITIONS_NUM
before insert or update on AFD_PUR_REQUISITIONS for each row
begin
  if inserting then
    :new.doc_status := 'DRAFT';
    :new.requester := upper(nvl(:new.requester, AFD_CORE.app_user));
    if :new.req_no is null then :new.req_no := AFD_CORE.next_doc_no(:new.company_id, 'PURCHASE_REQUISITION', nvl(:new.req_date, trunc(sysdate)), :new.branch_id); end if;
  elsif :old.doc_status <> 'DRAFT' and (
        AFD_CORE.differs(:new.branch_id, :old.branch_id) or AFD_CORE.differs(:new.department_id, :old.department_id)
     or AFD_CORE.differs(:new.cost_center_id, :old.cost_center_id) or AFD_CORE.differs(:new.project_id, :old.project_id)
     or :new.req_date <> :old.req_date or AFD_CORE.differs(:new.need_by_date, :old.need_by_date)
     or :new.purpose <> :old.purpose or :new.currency_code <> :old.currency_code or :new.requester <> :old.requester) then
    raise_application_error(-20120, 'Requisition ' || :old.req_no || ' is ' || lower(:old.doc_status) || ' and can no longer be edited.');
  end if;
end;
/
create or replace trigger AFD_PUR_REQ_LINES_GUARD
before insert or update or delete on AFD_PUR_REQ_LINES for each row
declare
  l_status varchar2(30);
begin
  select doc_status into l_status from AFD_PUR_REQUISITIONS where req_id = coalesce(:new.req_id, :old.req_id);
  if l_status <> 'DRAFT' and (inserting or deleting
     or AFD_CORE.differs(:new.item_id, :old.item_id) or :new.quantity <> :old.quantity or :new.est_unit_price <> :old.est_unit_price
     or :new.unit_id <> :old.unit_id or :new.description <> :old.description
     or AFD_CORE.differs(:new.cost_center_id, :old.cost_center_id) or AFD_CORE.differs(:new.project_id, :old.project_id)
     or AFD_CORE.differs(:new.account_ref_id, :old.account_ref_id)) then
    raise_application_error(-20120, 'Lines can be changed only while the requisition is a draft.');
  end if;
end;
/
create or replace trigger AFD_PUR_ORDERS_NUM
before insert or update on AFD_PUR_ORDERS for each row
begin
  if inserting then
    :new.doc_status := 'DRAFT';
    :new.buyer := upper(nvl(:new.buyer, AFD_CORE.app_user));
    if :new.po_no is null then :new.po_no := AFD_CORE.next_doc_no(:new.company_id, 'PURCHASE_ORDER', nvl(:new.po_date, trunc(sysdate)), :new.branch_id); end if;
  elsif :old.doc_status not in ('DRAFT','AMENDMENT') and (
        :new.supplier_id <> :old.supplier_id or :new.currency_code <> :old.currency_code or :new.po_date <> :old.po_date
     or AFD_CORE.differs(:new.payment_term_id, :old.payment_term_id) or AFD_CORE.differs(:new.incoterm_code, :old.incoterm_code)
     or AFD_CORE.differs(:new.ship_to_warehouse_id, :old.ship_to_warehouse_id) or AFD_CORE.differs(:new.contract_id, :old.contract_id)) then
    raise_application_error(-20120, 'Purchase order ' || :old.po_no || ' is ' || lower(:old.doc_status) || '; start an amendment to change it.');
  elsif :old.doc_status = 'AMENDMENT' and (:new.supplier_id <> :old.supplier_id or :new.currency_code <> :old.currency_code) then
    raise_application_error(-20120, 'Supplier and currency cannot change in an amendment.');
  end if;
end;
/
create or replace trigger AFD_PUR_ORDER_LINES_GUARD
before insert or update or delete on AFD_PUR_ORDER_LINES for each row
declare
  l_status varchar2(30);
begin
  select doc_status into l_status from AFD_PUR_ORDERS where po_id = coalesce(:new.po_id, :old.po_id);
  if deleting then
    if l_status not in ('DRAFT','AMENDMENT') or :old.received_qty > 0 or :old.invoiced_qty > 0 then
      raise_application_error(-20120, 'This order line cannot be deleted.');
    end if;
    return;
  end if;
  if inserting then
    if l_status not in ('DRAFT','AMENDMENT') then raise_application_error(-20120, 'Lines can be added only to a draft or amended order.'); end if;
    return;
  end if;
  if l_status not in ('DRAFT','AMENDMENT') and (
        AFD_CORE.differs(:new.item_id, :old.item_id) or :new.quantity <> :old.quantity or :new.unit_price <> :old.unit_price
     or :new.discount_pct <> :old.discount_pct or AFD_CORE.differs(:new.tax_id, :old.tax_id) or :new.unit_id <> :old.unit_id
     or :new.description <> :old.description or AFD_CORE.differs(:new.need_by_date, :old.need_by_date)
     or AFD_CORE.differs(:new.cost_center_id, :old.cost_center_id) or AFD_CORE.differs(:new.project_id, :old.project_id)
     or AFD_CORE.differs(:new.account_ref_id, :old.account_ref_id) or AFD_CORE.differs(:new.contract_line_id, :old.contract_line_id)) then
    raise_application_error(-20120, 'The order is ' || lower(l_status) || '; start an amendment to change its lines.');
  end if;
  if l_status = 'AMENDMENT' and (AFD_CORE.differs(:new.item_id, :old.item_id) or :new.unit_id <> :old.unit_id)
     and (:old.received_qty > 0 or :old.invoiced_qty > 0) then
    raise_application_error(-20120, 'Item and unit cannot change on a line that has receipts or invoices.');
  end if;
end;
/
create or replace trigger AFD_PUR_RFQS_NUM
before insert on AFD_PUR_RFQS for each row
begin
  :new.doc_status := 'DRAFT';
  if :new.rfq_no is null then :new.rfq_no := AFD_CORE.next_doc_no(:new.company_id, 'PURCHASE_RFQ'); end if;
end;
/
create or replace trigger AFD_PUR_RFQ_LINES_GUARD
before insert or update or delete on AFD_PUR_RFQ_LINES for each row
declare l_status varchar2(30);
begin
  select doc_status into l_status from AFD_PUR_RFQS where rfq_id = coalesce(:new.rfq_id, :old.rfq_id);
  if l_status <> 'DRAFT' then raise_application_error(-20120, 'RFQ lines can be changed only while the RFQ is a draft.'); end if;
end;
/
create or replace trigger AFD_PUR_CONTRACTS_NUM
before insert or update on AFD_PUR_CONTRACTS for each row
begin
  if inserting then
    :new.doc_status := 'DRAFT';
    if :new.contract_no is null then :new.contract_no := AFD_CORE.next_doc_no(:new.company_id, 'PURCHASE_CONTRACT', nvl(:new.start_date, trunc(sysdate))); end if;
  elsif :old.doc_status not in ('DRAFT','REJECTED') and (
        :new.supplier_id <> :old.supplier_id or :new.currency_code <> :old.currency_code or :new.start_date <> :old.start_date
     or :new.end_date <> :old.end_date or AFD_CORE.differs(:new.ceiling_amount, :old.ceiling_amount) or :new.contract_type <> :old.contract_type) then
    raise_application_error(-20120, 'An approved contract cannot be edited directly.');
  end if;
end;
/
create or replace trigger AFD_PUR_CONTRACT_LINES_GUARD
before insert or update or delete on AFD_PUR_CONTRACT_LINES for each row
declare l_status varchar2(30);
begin
  select doc_status into l_status from AFD_PUR_CONTRACTS where contract_id = coalesce(:new.contract_id, :old.contract_id);
  if l_status not in ('DRAFT','REJECTED') and (inserting or deleting or :new.agreed_price <> :old.agreed_price
     or AFD_CORE.differs(:new.max_qty, :old.max_qty) or AFD_CORE.differs(:new.item_id, :old.item_id)) then
    raise_application_error(-20120, 'Contract lines can be changed only while the contract is a draft.');
  end if;
end;
/
create or replace trigger AFD_PUR_RECEIPTS_NUM
before insert on AFD_PUR_RECEIPTS for each row
begin
  :new.doc_status := 'DRAFT';
  if :new.receipt_no is null then
    :new.receipt_no := AFD_CORE.next_doc_no(:new.company_id, case :new.receipt_type when 'SERVICE' then 'SERVICE_ENTRY' else 'GOODS_RECEIPT' end,
                                            nvl(:new.receipt_date, trunc(sysdate)), :new.branch_id);
  end if;
end;
/
create or replace trigger AFD_PUR_RECEIPT_LINES_GUARD
before insert or update or delete on AFD_PUR_RECEIPT_LINES for each row
declare l_status varchar2(30);
begin
  select doc_status into l_status from AFD_PUR_RECEIPTS where receipt_id = coalesce(:new.receipt_id, :old.receipt_id);
  if l_status <> 'DRAFT' and (inserting or deleting or :new.received_qty <> :old.received_qty or :new.po_line_id <> :old.po_line_id) then
    raise_application_error(-20120, 'A posted receipt cannot be edited; reverse it instead.');
  end if;
end;
/
create or replace trigger AFD_PUR_RETURNS_NUM
before insert on AFD_PUR_RETURNS for each row
begin
  :new.doc_status := 'DRAFT';
  if :new.return_no is null then :new.return_no := AFD_CORE.next_doc_no(:new.company_id, 'PURCHASE_RETURN', nvl(:new.return_date, trunc(sysdate))); end if;
end;
/
create or replace trigger AFD_PUR_INVOICES_NUM
before insert or update on AFD_PUR_INVOICES for each row
begin
  if inserting then
    :new.doc_status := 'DRAFT';
    if :new.invoice_no is null then :new.invoice_no := AFD_CORE.next_doc_no(:new.company_id, 'SUPPLIER_INVOICE', nvl(:new.invoice_date, trunc(sysdate)), :new.branch_id); end if;
  elsif :old.doc_status not in ('DRAFT','EXCEPTION','MATCHED','ON_HOLD') and (
        :new.supplier_id <> :old.supplier_id or :new.supplier_invoice_no <> :old.supplier_invoice_no or :new.invoice_date <> :old.invoice_date
     or :new.currency_code <> :old.currency_code or :new.supplier_total <> :old.supplier_total or :new.freight_amount <> :old.freight_amount
     or AFD_CORE.differs(:new.po_id, :old.po_id) or :new.match_type <> :old.match_type) then
    raise_application_error(-20120, 'Invoice ' || :old.invoice_no || ' is ' || lower(:old.doc_status) || ' and can no longer be edited.');
  end if;
end;
/
create or replace trigger AFD_PUR_INVOICE_LINES_GUARD
before insert or update or delete on AFD_PUR_INVOICE_LINES for each row
declare l_status varchar2(30);
begin
  select doc_status into l_status from AFD_PUR_INVOICES where invoice_id = coalesce(:new.invoice_id, :old.invoice_id);
  if l_status not in ('DRAFT','EXCEPTION','MATCHED') and (inserting or deleting or :new.quantity <> :old.quantity
     or :new.unit_price <> :old.unit_price or AFD_CORE.differs(:new.tax_id, :old.tax_id) or AFD_CORE.differs(:new.po_line_id, :old.po_line_id)) then
    raise_application_error(-20120, 'Invoice lines can be changed only before the invoice is submitted.');
  end if;
end;
/
create or replace trigger AFD_PUR_NOTES_NUM
before insert on AFD_PUR_NOTES for each row
begin
  :new.doc_status := 'DRAFT';
  if :new.note_no is null then
    :new.note_no := AFD_CORE.next_doc_no(:new.company_id, case :new.note_type when 'DEBIT' then 'PURCHASE_DEBIT_NOTE' else 'PURCHASE_CREDIT_NOTE' end,
                                         nvl(:new.note_date, trunc(sysdate)));
  end if;
end;
/
create or replace trigger AFD_PUR_ADVANCES_NUM
before insert on AFD_PUR_ADVANCES for each row
begin
  :new.doc_status := 'DRAFT'; :new.paid_amount := 0; :new.applied_amount := 0;
  if :new.advance_no is null then :new.advance_no := AFD_CORE.next_doc_no(:new.company_id, 'SUPPLIER_ADVANCE'); end if;
end;
/
create or replace trigger AFD_PUR_PAYMENT_REQUESTS_NUM
before insert on AFD_PUR_PAYMENT_REQUESTS for each row
begin
  :new.doc_status := 'DRAFT';
  if :new.request_no is null then :new.request_no := AFD_CORE.next_doc_no(:new.company_id, 'PAYMENT_REQUEST'); end if;
end;
/
create or replace trigger AFD_PUR_LANDED_COSTS_NUM
before insert on AFD_PUR_LANDED_COSTS for each row
begin
  :new.doc_status := 'DRAFT';
  if :new.lc_no is null then :new.lc_no := AFD_CORE.next_doc_no(:new.company_id, 'LANDED_COST'); end if;
end;
/
create or replace trigger AFD_PUR_SUPPLIERS_NUM
before insert or update on AFD_PUR_SUPPLIERS for each row
begin
  if inserting then
    :new.lifecycle_status := 'DRAFT'; :new.approved_by := null; :new.approved_at := null;
    if :new.supplier_code is null then :new.supplier_code := AFD_CORE.next_doc_no(:new.company_id, 'SUPPLIER'); end if;
  elsif :old.lifecycle_status = 'APPROVED' and :new.lifecycle_status = 'APPROVED' and (
        AFD_CORE.differs(:new.tax_registration_no, :old.tax_registration_no) or :new.country_code <> :old.country_code
     or :new.legal_name <> :old.legal_name) then
    raise_application_error(-20120, 'Legal name, country and tax registration of an approved supplier change only through re-onboarding (block, edit, re-approve).');
  elsif :old.lifecycle_status = 'BLOCKED' and (AFD_CORE.differs(:new.tax_registration_no, :old.tax_registration_no)
     or :new.country_code <> :old.country_code or :new.legal_name <> :old.legal_name) then
    -- Identity changed while blocked: unblocking returns the supplier to onboarding for re-approval.
    :new.approved_at := null; :new.approved_by := null;
  end if;
end;
/
create or replace trigger AFD_PUR_SUPPLIER_BANKS_GUARD
before insert or update on AFD_PUR_SUPPLIER_BANKS for each row
begin
  -- Changed bank details always need fresh verification (payment-fraud control).
  if inserting or :new.account_last4 <> :old.account_last4 or AFD_CORE.differs(:new.bank_id, :old.bank_id) then
    :new.verification := 'UNVERIFIED';
  end if;
end;
/

create or replace trigger AFD_SEC_USER_ACCESS_GUARD
for insert or update or delete on AFD_SEC_USER_ACCESS compound trigger
  -- Access grants change only by an administrator of the grant's module (Purchase, Inventory, ...) in the
  -- company, or the development owner. Checked after the statement, ignoring the grants being changed, so
  -- nobody can grant themselves access.
  type t_ids is table of number index by pls_integer;
  type t_mods is table of varchar2(30) index by pls_integer;
  g_co  t_ids;
  g_mod t_mods;
  g_ids varchar2(32767);
  before each row is
  begin
    if updating and AFD_CORE.differs(:new.company_id, :old.company_id) then
      raise_application_error(-20100, 'Access grants cannot be moved to another company.');
    end if;
    if updating and AFD_CORE.differs(:new.module_code, :old.module_code) then
      raise_application_error(-20100, 'Access grants cannot be moved to another module.');
    end if;
    g_mod(g_co.count + 1) := coalesce(:new.module_code, :old.module_code);
    g_co(g_co.count + 1) := coalesce(:new.company_id, :old.company_id);
    g_ids := g_ids || case when g_ids is not null then ',' end || coalesce(:new.access_id, :old.access_id);
  end before each row;
  after statement is
  begin
    for i in 1 .. g_co.count loop
      AFD_CORE.check_grant_change(g_co(i), g_ids, g_mod(i));
    end loop;
  end after statement;
end;
/

create or replace trigger AFD_AI_TOOLS_GUARD
before insert or update or delete on AFD_AI_TOOLS
begin
  -- The AI tool catalog is maintained by the installer scripts only, never from an application session.
  if not AFD_CORE.is_installer then
    raise_application_error(-20100, 'The AI tool catalog is maintained by the installer only.');
  end if;
end;
/

create or replace trigger AFD_AI_CALL_LOG_GUARD
before update or delete on AFD_AI_CALL_LOG
begin
  -- The AI call log is append-only for application sessions.
  if not AFD_CORE.is_installer then
    raise_application_error(-20100, 'The AI call log cannot be changed.');
  end if;
end;
/
