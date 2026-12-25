-- Al Fattah ERP — Sales events for the future Finance module, through the shared AFD_INTEGRATION_EVENTS outbox
-- (AFD_CORE.emit, unique idempotency key: each business event is recorded once however often it is raised).
-- No ledger is posted here, no receivable is settled and no payment is processed: the events are the documented
-- contract a Finance module will consume. Receivable balances shown in Sales are "open invoiced exposure", not
-- settled receivables.
create or replace package AFD_SAL_FIN authid definer as
  procedure delivery_dispatched(p_delivery_id in number) accessible by (package AFD_SAL_FUL, package AFD_SAL_BILL, package AFD_SAL_RET, package AFD_SAL_COM);
  procedure delivery_reversed(p_delivery_id in number) accessible by (package AFD_SAL_FUL, package AFD_SAL_BILL, package AFD_SAL_RET, package AFD_SAL_COM);
  procedure invoice_posted(p_invoice_id in number) accessible by (package AFD_SAL_FUL, package AFD_SAL_BILL, package AFD_SAL_RET, package AFD_SAL_COM);
  procedure invoice_cancelled(p_invoice_id in number) accessible by (package AFD_SAL_FUL, package AFD_SAL_BILL, package AFD_SAL_RET, package AFD_SAL_COM);
  procedure note_posted(p_note_id in number) accessible by (package AFD_SAL_FUL, package AFD_SAL_BILL, package AFD_SAL_RET, package AFD_SAL_COM);
  -- Emits one SALES_RETURN_RECEIVED event per posted receipt document of the return (safe to call repeatedly).
  procedure return_received(p_return_id in number) accessible by (package AFD_SAL_FUL, package AFD_SAL_BILL, package AFD_SAL_RET, package AFD_SAL_COM);
  procedure commission_approved(p_company_id in number, p_rep_id in number, p_month in date) accessible by (package AFD_SAL_FUL, package AFD_SAL_BILL, package AFD_SAL_RET, package AFD_SAL_COM);
  function  advance_record(p_customer_id in number, p_order_id in number, p_ref in varchar2, p_date in date, p_currency in varchar2,
                           p_amount in number, p_text in varchar2) return number;
  procedure advance_cancel(p_advance_id in number, p_reason in varchar2);
end AFD_SAL_FIN;
/
create or replace package body AFD_SAL_FIN as
  c_src constant varchar2(30) := 'SALES';
  c_fin constant varchar2(30) := 'FINANCE';

  procedure delivery_dispatched(p_delivery_id in number) accessible by (package AFD_SAL_FUL, package AFD_SAL_BILL, package AFD_SAL_RET, package AFD_SAL_COM) is
    d AFD_SAL_DELIVERIES%rowtype; l clob;
  begin
    select * into d from AFD_SAL_DELIVERIES where delivery_id = p_delivery_id;
    select json_object('delivery_no' value d.delivery_no, 'customer_id' value d.customer_id, 'warehouse_id' value d.warehouse_id,
             'dispatch_date' value to_char(d.delivery_date, 'YYYY-MM-DD'), 'cogs_value_base' value d.cogs_value,
             'currency' value AFD_CORE.base_currency(d.company_id),
             'inventory_documents' value (select json_arrayagg(z.inv_doc_id order by z.inv_doc_id)
                                            from (select distinct k.inv_doc_id from AFD_SAL_INV_LINKS k
                                                    join AFD_SAL_DELIVERY_LINES x on x.delivery_line_id = k.sales_line_id
                                                   where k.sales_doc_type = 'DELIVERY_NOTE' and k.link_kind = 'ISSUE'
                                                     and x.delivery_id = d.delivery_id) z)
             returning clob) into l from dual;
    AFD_CORE.emit(d.company_id, c_fin, 'SALES_COGS', 'DELIVERY_NOTE', d.delivery_id, d.delivery_no, 'SAL:DLV:COGS:' || d.delivery_id, l, c_src);
  end;

  procedure delivery_reversed(p_delivery_id in number) accessible by (package AFD_SAL_FUL, package AFD_SAL_BILL, package AFD_SAL_RET, package AFD_SAL_COM) is
    d AFD_SAL_DELIVERIES%rowtype; l clob;
  begin
    select * into d from AFD_SAL_DELIVERIES where delivery_id = p_delivery_id;
    select json_object('delivery_no' value d.delivery_no, 'cogs_value_base' value -d.cogs_value, 'reason' value d.reversal_reason
             returning clob) into l from dual;
    AFD_CORE.emit(d.company_id, c_fin, 'SALES_COGS_REVERSED', 'DELIVERY_NOTE', d.delivery_id, d.delivery_no,
                  'SAL:DLV:REV:' || d.delivery_id, l, c_src);
  end;

  procedure invoice_posted(p_invoice_id in number) accessible by (package AFD_SAL_FUL, package AFD_SAL_BILL, package AFD_SAL_RET, package AFD_SAL_COM) is
    i AFD_SAL_INVOICES%rowtype; l clob;
  begin
    select * into i from AFD_SAL_INVOICES where invoice_id = p_invoice_id;
    select json_object('invoice_no' value i.invoice_no, 'invoice_date' value to_char(i.invoice_date, 'YYYY-MM-DD'),
             'due_date' value to_char(i.due_date, 'YYYY-MM-DD'), 'customer_id' value i.customer_id,
             'customer_code' value (select customer_code from AFD_SAL_CUSTOMERS where customer_id = i.customer_id),
             'invoice_type' value i.invoice_type, 'supply_type' value i.supply_type, 'place_of_supply' value i.place_of_supply,
             'currency' value i.currency_code, 'exchange_rate' value i.exchange_rate,
             'taxable_amount' value i.taxable_amount, 'cgst' value i.cgst_amount, 'sgst' value i.sgst_amount, 'igst' value i.igst_amount,
             'cess' value i.cess_amount, 'vat' value i.vat_amount, 'round_off' value i.round_off, 'total_amount' value i.total_amount,
             'total_amount_base' value i.total_amount_base, 'cogs_value_base' value i.cogs_value_base,
             'receivable' value 'OPEN - settlement is recorded by Finance, not by Sales'
             returning clob) into l from dual;
    AFD_CORE.emit(i.company_id, c_fin, 'SALES_INVOICE_POSTED', 'SALES_INVOICE', i.invoice_id, i.invoice_no, 'SAL:INV:POST:' || i.invoice_id, l, c_src);
  end;

  procedure invoice_cancelled(p_invoice_id in number) accessible by (package AFD_SAL_FUL, package AFD_SAL_BILL, package AFD_SAL_RET, package AFD_SAL_COM) is
    i AFD_SAL_INVOICES%rowtype; l clob;
  begin
    select * into i from AFD_SAL_INVOICES where invoice_id = p_invoice_id;
    select json_object('invoice_no' value i.invoice_no, 'total_amount' value -i.total_amount, 'total_amount_base' value -i.total_amount_base,
             'reason' value i.cancel_reason returning clob) into l from dual;
    AFD_CORE.emit(i.company_id, c_fin, 'SALES_INVOICE_REVERSED', 'SALES_INVOICE', i.invoice_id, i.invoice_no, 'SAL:INV:REV:' || i.invoice_id, l, c_src);
  end;

  procedure note_posted(p_note_id in number) accessible by (package AFD_SAL_FUL, package AFD_SAL_BILL, package AFD_SAL_RET, package AFD_SAL_COM) is
    n AFD_SAL_NOTES%rowtype; l clob;
  begin
    select * into n from AFD_SAL_NOTES where note_id = p_note_id;
    select json_object('note_no' value n.note_no, 'note_date' value to_char(n.note_date, 'YYYY-MM-DD'), 'reason' value n.reason_code,
             'invoice_no' value (select invoice_no from AFD_SAL_INVOICES where invoice_id = n.invoice_id), 'customer_id' value n.customer_id,
             'currency' value n.currency_code, 'taxable_amount' value n.taxable_amount, 'cgst' value n.cgst_amount, 'sgst' value n.sgst_amount,
             'igst' value n.igst_amount, 'cess' value n.cess_amount, 'vat' value n.vat_amount, 'total_amount' value n.total_amount,
             'total_amount_base' value n.total_amount_base returning clob) into l from dual;
    AFD_CORE.emit(n.company_id, c_fin, case n.note_kind when 'CREDIT' then 'SALES_CREDIT_NOTE_POSTED' else 'SALES_DEBIT_NOTE_POSTED' end,
                  case n.note_kind when 'CREDIT' then 'CREDIT_NOTE' else 'SALES_DEBIT_NOTE' end, n.note_id, n.note_no,
                  'SAL:NOTE:POST:' || n.note_id, l, c_src);
  end;

  procedure return_received(p_return_id in number) accessible by (package AFD_SAL_FUL, package AFD_SAL_BILL, package AFD_SAL_RET, package AFD_SAL_COM) is
    r AFD_SAL_RETURNS%rowtype; l clob;
  begin
    select * into r from AFD_SAL_RETURNS where return_id = p_return_id;
    for d in (select k.inv_doc_id, sum(k.value_base) value_base, sum(k.qty_base) qty_base
                from AFD_SAL_INV_LINKS k join AFD_SAL_RETURN_LINES x on x.return_line_id = k.sales_line_id
                join AFD_INV_DOCS v on v.doc_id = k.inv_doc_id
               where k.sales_doc_type = 'SALES_RETURN' and k.link_kind = 'RETURN_RECEIPT' and x.return_id = r.return_id and v.doc_status = 'POSTED'
               group by k.inv_doc_id) loop
      select json_object('return_no' value r.return_no, 'customer_id' value r.customer_id, 'inventory_doc_id' value d.inv_doc_id,
               'quantity_base' value d.qty_base, 'stock_value_base' value d.value_base, 'reason' value r.reason_code returning clob)
        into l from dual;
      AFD_CORE.emit(r.company_id, c_fin, 'SALES_RETURN_RECEIVED', 'SALES_RETURN', r.return_id, r.return_no,
                    'SAL:RET:RCV:' || d.inv_doc_id, l, c_src);
    end loop;
  end;

  procedure commission_approved(p_company_id in number, p_rep_id in number, p_month in date) accessible by (package AFD_SAL_FUL, package AFD_SAL_BILL, package AFD_SAL_RET, package AFD_SAL_COM) is
    l clob; l_amt number; l_cnt number;
  begin
    select nvl(sum(commission_base), 0), count(*) into l_amt, l_cnt from AFD_SAL_COMMISSIONS
     where company_id = p_company_id and rep_id = p_rep_id and period_month = p_month and entry_status = 'APPROVED';
    select json_object('rep_id' value p_rep_id, 'rep_code' value (select rep_code from AFD_SAL_REPS where rep_id = p_rep_id),
             'month' value to_char(p_month, 'YYYY-MM'), 'approved_amount_base' value l_amt, 'entries' value l_cnt,
             'currency' value AFD_CORE.base_currency(p_company_id),
             'payment' value 'NOT PAID - liability reference only' returning clob) into l from dual;
    -- the key includes the approved total so a later approval of new entries in the same month is a new event
    AFD_CORE.emit(p_company_id, c_fin, 'COMMISSION_LIABILITY', 'SALES_COMMISSION', p_rep_id, to_char(p_month, 'YYYY-MM'),
                  'SAL:COM:' || p_rep_id || ':' || to_char(p_month, 'YYYYMM') || ':' || l_cnt || ':' || l_amt, l, c_src);
  end;

  function advance_record(p_customer_id in number, p_order_id in number, p_ref in varchar2, p_date in date, p_currency in varchar2,
                          p_amount in number, p_text in varchar2) return number is
    l_co number; l_id number; n pls_integer; l clob;
  begin
    select company_id into l_co from AFD_SAL_CUSTOMERS where customer_id = p_customer_id;
    AFD_SAL.assert_cap(l_co, 'BILLING_CLERK');
    AFD_SAL.assert_customer(p_customer_id);
    if trim(p_ref) is null or p_date is null or p_amount is null or p_amount <= 0 or p_currency is null then
      AFD_CORE.fail('Enter the reference, date, currency and a positive amount.');
    end if;
    if p_date > trunc(sysdate) then AFD_CORE.fail('The receipt date cannot be in the future.'); end if;
    if p_order_id is not null then
      select count(*) into n from AFD_SAL_ORDERS where order_id = p_order_id and customer_id = p_customer_id;
      if n = 0 then AFD_CORE.fail('The order belongs to another customer.'); end if;
    end if;
    AFD_SAL.enter;
    begin
      insert into AFD_SAL_ADVANCES (company_id, advance_ref, customer_id, order_id, received_date, currency_code, amount, reference_text)
      values (l_co, trim(p_ref), p_customer_id, p_order_id, p_date, upper(p_currency), p_amount, p_text)
      returning advance_id into l_id;
    exception when dup_val_on_index then AFD_SAL.leave; AFD_CORE.fail('This advance reference is already recorded.');
              when others then AFD_SAL.leave; raise;
    end;
    AFD_SAL.leave;
    select json_object('advance_ref' value trim(p_ref), 'customer_id' value p_customer_id, 'order_id' value p_order_id,
             'received_date' value to_char(p_date, 'YYYY-MM-DD'), 'currency' value upper(p_currency), 'amount' value p_amount,
             'status' value 'REFERENCE ONLY - money received outside this system; no receipt posted' returning clob) into l from dual;
    AFD_CORE.emit(l_co, c_fin, 'CUSTOMER_ADVANCE_REFERENCE', 'SALES_ADVANCE', l_id, trim(p_ref), 'SAL:ADV:' || l_id, l, c_src);
    return l_id;
  exception when no_data_found then AFD_CORE.fail('Customer not found.');
  end;

  procedure advance_cancel(p_advance_id in number, p_reason in varchar2) is
    a AFD_SAL_ADVANCES%rowtype; l clob;
  begin
    select * into a from AFD_SAL_ADVANCES where advance_id = p_advance_id for update;
    AFD_SAL.assert_cap(a.company_id, 'BILLING_CLERK');
    AFD_SAL.assert_customer(a.customer_id);
    if a.adv_status <> 'RECORDED' then AFD_CORE.fail('The advance reference is already cancelled.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason.'); end if;
    AFD_SAL.enter;
    begin
      update AFD_SAL_ADVANCES set adv_status = 'CANCELLED', reference_text = substr(reference_text || ' | Cancelled: ' || p_reason, 1, 400)
       where advance_id = a.advance_id;
    exception when others then AFD_SAL.leave; raise;
    end;
    AFD_SAL.leave;
    select json_object('advance_ref' value a.advance_ref, 'amount' value -a.amount, 'reason' value p_reason returning clob) into l from dual;
    AFD_CORE.emit(a.company_id, c_fin, 'CUSTOMER_ADVANCE_CANCELLED', 'SALES_ADVANCE', a.advance_id, a.advance_ref,
                  'SAL:ADV:CAN:' || a.advance_id, l, c_src);
  exception when no_data_found then AFD_CORE.fail('Advance reference not found.');
  end;
end AFD_SAL_FIN;
/
