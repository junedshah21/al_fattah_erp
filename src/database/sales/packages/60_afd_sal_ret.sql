-- Al Fattah ERP — Sales returns: return authorization against dispatched (and invoiced) goods, warehouse receipt
-- into quarantine through an Inventory MATERIAL_RETURN document, inspection through an Inventory QUALITY_RELEASE
-- document (restock as available, or move to damaged / rejected stock), replacement orders, credit notes (AFD_SAL_BILL)
-- and closing. A customer can never return more than was delivered: open return quantities are checked when lines
-- are added and received quantities are recomputed from posted Inventory documents (idempotent).
-- Returned stock is valued at the cost it left with (issue cost of the original delivery line, per base unit).
create or replace package AFD_SAL_RET authid definer as
  function  return_create(p_customer_id in number, p_invoice_id in number, p_delivery_id in number, p_warehouse_id in number,
                          p_reason_code in varchar2, p_reason_text in varchar2, p_request_key in varchar2 default null) return number;
  procedure return_add_line(p_return_id in number, p_delivery_line_id in number, p_qty in number, p_disposition in varchar2 default 'CREDIT',
                            p_batch_no in varchar2 default null, p_serials in varchar2 default null);
  procedure return_remove_line(p_return_line_id in number);
  -- Quantity of a delivery line still eligible for a new return (line unit).
  function  returnable_qty(p_delivery_line_id in number, p_exclude_return_id in number default null) return number;
  procedure return_submit(p_return_id in number, p_request_key in varchar2 default null);
  procedure return_decided(p_return_id in number, p_outcome in varchar2, p_comments in varchar2) accessible by (package AFD_SAL_DOC);
  -- p_lines: null receives every open quantity; otherwise "return_line_id:qty,...".
  procedure return_receive(p_return_id in number, p_lines in varchar2 default null, p_request_key in varchar2 default null);
  procedure return_refresh(p_return_id in number);
  procedure return_inspect(p_return_line_id in number, p_accepted in number, p_damaged in number, p_rejected in number,
                           p_note in varchar2, p_request_key in varchar2 default null);
  function  return_replace(p_return_id in number, p_request_key in varchar2 default null) return number;
  procedure return_close(p_return_id in number, p_remarks in varchar2);
  procedure return_cancel(p_return_id in number, p_reason in varchar2);
end AFD_SAL_RET;
/
create or replace package body AFD_SAL_RET as
  c_mod constant varchar2(30) := 'SALES';

  procedure enter is begin AFD_SAL.enter; end;
  procedure leave is begin AFD_SAL.leave; end;

  function lock_ret(p_id in number) return AFD_SAL_RETURNS%rowtype is
    r AFD_SAL_RETURNS%rowtype;
  begin
    select * into r from AFD_SAL_RETURNS where return_id = p_id for update;
    AFD_SAL.assert_customer(r.customer_id);
    return r;
  exception when no_data_found then AFD_CORE.fail('Sales return not found.');
  end;

  procedure ret_status(r in AFD_SAL_RETURNS%rowtype, p_status in varchar2, p_action in varchar2, p_remarks in varchar2 default null) is
  begin
    enter;
    begin
      update AFD_SAL_RETURNS set doc_status = p_status where return_id = r.return_id;
      AFD_CORE.history(r.company_id, 'SALES_RETURN', r.return_id, r.return_no, p_action, r.doc_status, p_status, p_remarks, c_mod);
    exception when others then leave; raise;
    end;
    leave;
  end;

  function returnable_qty(p_delivery_line_id in number, p_exclude_return_id in number default null) return number is
    d AFD_SAL_DELIVERY_LINES%rowtype; l_pend number;
  begin
    select * into d from AFD_SAL_DELIVERY_LINES where delivery_line_id = p_delivery_line_id;
    if d.line_status <> 'DISPATCHED' then return 0; end if;
    -- open quantities of other returns not yet received (received quantities are already in returned_qty)
    select nvl(sum(l.quantity - l.received_qty), 0) into l_pend
      from AFD_SAL_RETURN_LINES l join AFD_SAL_RETURNS r on r.return_id = l.return_id
     where l.delivery_line_id = p_delivery_line_id and r.doc_status in ('DRAFT','SUBMITTED','APPROVED','PARTIALLY_RECEIVED')
       and (p_exclude_return_id is null or r.return_id <> p_exclude_return_id);
    return greatest(d.quantity - d.returned_qty - l_pend, 0);
  end;

  function return_create(p_customer_id in number, p_invoice_id in number, p_delivery_id in number, p_warehouse_id in number,
                         p_reason_code in varchar2, p_reason_text in varchar2, p_request_key in varchar2 default null) return number is
    l_id number; l_co number; l_wh number := p_warehouse_id; l_dlv number := p_delivery_id; n pls_integer; s AFD_SAL_SETTINGS%rowtype;
    l_date date; l_no varchar2(60);
  begin
    select company_id into l_co from AFD_SAL_CUSTOMERS where customer_id = p_customer_id;
    AFD_SAL.assert_any(l_co, 'SALES_REP,DISPATCHER');
    AFD_SAL.assert_customer(p_customer_id);
    if p_invoice_id is null and p_delivery_id is null then AFD_CORE.fail('Choose the invoice or the delivery being returned.'); end if;
    if p_invoice_id is not null then
      select count(*) into n from AFD_SAL_INVOICES where invoice_id = p_invoice_id and customer_id = p_customer_id and doc_status = 'POSTED';
      if n = 0 then AFD_CORE.fail('The invoice is not a posted invoice of this customer.'); end if;
    end if;
    if p_delivery_id is not null then
      select count(*), max(warehouse_id), max(delivery_date) into n, l_wh, l_date from AFD_SAL_DELIVERIES
       where delivery_id = p_delivery_id and customer_id = p_customer_id and doc_status in ('DISPATCHED','DELIVERED');
      if n = 0 then AFD_CORE.fail('The delivery is not a dispatched delivery of this customer.'); end if;
      l_wh := nvl(p_warehouse_id, l_wh);
      s := AFD_SAL.settings(l_co);
      if trunc(sysdate) - l_date > s.return_window_days then
        AFD_CORE.fail('The goods were dispatched ' || (trunc(sysdate) - l_date) || ' days ago; the return window is ' || s.return_window_days || ' days.');
      end if;
    end if;
    if l_wh is null then AFD_CORE.fail('Choose the receiving warehouse.'); end if;
    if p_reason_code is null then AFD_CORE.fail('Choose the return reason.'); end if;
    AFD_CORE.claim_request(p_request_key, 'SAL_RET_CREATE');
    enter;
    begin
      insert into AFD_SAL_RETURNS (company_id, customer_id, invoice_id, delivery_id, warehouse_id, reason_code, reason_text)
      values (l_co, p_customer_id, p_invoice_id, l_dlv, l_wh, p_reason_code, p_reason_text)
      returning return_id into l_id;
      select return_no into l_no from AFD_SAL_RETURNS where return_id = l_id;
      AFD_CORE.history(l_co, 'SALES_RETURN', l_id, l_no, 'CREATED', null, 'DRAFT', p_reason_code, c_mod);
    exception when others then leave; raise;
    end;
    leave;
    return l_id;
  exception when no_data_found then AFD_CORE.fail('Customer not found.');
  end;

  procedure return_add_line(p_return_id in number, p_delivery_line_id in number, p_qty in number, p_disposition in varchar2 default 'CREDIT',
                            p_batch_no in varchar2 default null, p_serials in varchar2 default null) is
    r AFD_SAL_RETURNS%rowtype := lock_ret(p_return_id); d AFD_SAL_DELIVERY_LINES%rowtype; h AFD_SAL_DELIVERIES%rowtype; l_max number;
    l_il number; l_cost number; s AFD_SAL_SETTINGS%rowtype;
  begin
    AFD_SAL.assert_any(r.company_id, 'SALES_REP,DISPATCHER');
    if r.doc_status <> 'DRAFT' then AFD_CORE.fail('Lines change only while the return is a draft.'); end if;
    select * into d from AFD_SAL_DELIVERY_LINES where delivery_line_id = p_delivery_line_id for update;
    select * into h from AFD_SAL_DELIVERIES where delivery_id = d.delivery_id;
    if h.customer_id <> r.customer_id then AFD_CORE.fail('The delivery belongs to another customer.'); end if;
    if r.delivery_id is not null and h.delivery_id <> r.delivery_id then AFD_CORE.fail('The line is not on the delivery being returned.'); end if;
    if r.invoice_id is not null then
      select max(invoice_line_id) into l_il from AFD_SAL_INVOICE_LINES where invoice_id = r.invoice_id and delivery_line_id = d.delivery_line_id;
      if l_il is null then AFD_CORE.fail('The delivery line is not on the invoice being returned.'); end if;
    end if;
    s := AFD_SAL.settings(r.company_id);
    if trunc(sysdate) - h.delivery_date > s.return_window_days then
      AFD_CORE.fail('Delivery ' || h.delivery_no || ' is outside the return window of ' || s.return_window_days || ' days.');
    end if;
    if p_qty is null or p_qty <= 0 then AFD_CORE.fail('Enter the quantity returned.'); end if;
    select nvl(sum(quantity), 0) into l_max from AFD_SAL_RETURN_LINES where return_id = r.return_id and delivery_line_id = d.delivery_line_id;
    l_max := returnable_qty(d.delivery_line_id, r.return_id) - l_max;
    if p_qty > l_max then AFD_CORE.fail('Only ' || l_max || ' of delivery line ' || d.line_no || ' can still be returned.'); end if;
    if p_disposition not in ('CREDIT','REPLACE','NONE') then AFD_CORE.fail('Choose credit, replacement or no disposition.'); end if;
    l_cost := round(d.cogs_value / d.qty_base, 8);
    enter;
    begin
      insert into AFD_SAL_RETURN_LINES (company_id, return_id, line_no, delivery_line_id, invoice_line_id, item_id, unit_id, quantity, qty_base,
                                        unit_cost_base, batch_no, serial_numbers, disposition)
      values (r.company_id, r.return_id, (select nvl(max(line_no), 0) + 10 from AFD_SAL_RETURN_LINES where return_id = r.return_id),
              d.delivery_line_id, l_il, d.item_id, d.unit_id, p_qty, round(p_qty * d.qty_base / d.quantity, 6), l_cost,
              nvl(p_batch_no, case when instr(d.batch_numbers, ',') = 0 then d.batch_numbers end), p_serials, p_disposition);
    exception when others then leave; raise;
    end;
    leave;
  exception when no_data_found then AFD_CORE.fail('Delivery line not found.');
  end;

  procedure return_remove_line(p_return_line_id in number) is
    x AFD_SAL_RETURN_LINES%rowtype; r AFD_SAL_RETURNS%rowtype;
  begin
    select * into x from AFD_SAL_RETURN_LINES where return_line_id = p_return_line_id;
    r := lock_ret(x.return_id);
    AFD_SAL.assert_any(r.company_id, 'SALES_REP,DISPATCHER');
    if r.doc_status <> 'DRAFT' then AFD_CORE.fail('Lines change only while the return is a draft.'); end if;
    enter;
    begin
      delete from AFD_SAL_RETURN_LINES where return_line_id = p_return_line_id;
    exception when others then leave; raise;
    end;
    leave;
  exception when no_data_found then AFD_CORE.fail('Return line not found.');
  end;

  procedure return_submit(p_return_id in number, p_request_key in varchar2 default null) is
    r AFD_SAL_RETURNS%rowtype := lock_ret(p_return_id); n pls_integer; l_val number; s AFD_SAL_SETTINGS%rowtype;
  begin
    AFD_SAL.assert_any(r.company_id, 'SALES_REP,DISPATCHER');
    AFD_CORE.claim_request(p_request_key, 'SAL_RET_SUBMIT');
    if r.doc_status not in ('DRAFT','REJECTED') then AFD_CORE.fail('Only draft or rejected returns can be submitted.'); end if;
    -- value of the returned goods at the order price (taxable, base currency), used for the approval limit
    select count(*), nvl(sum(x.quantity / l.quantity * l.taxable_amount * o.exchange_rate), 0)
      into n, l_val
      from AFD_SAL_RETURN_LINES x join AFD_SAL_DELIVERY_LINES d on d.delivery_line_id = x.delivery_line_id
      join AFD_SAL_ORDER_LINES l on l.order_line_id = d.order_line_id
      join AFD_SAL_ORDERS o on o.order_id = l.order_id
     where x.return_id = r.return_id;
    if n = 0 then AFD_CORE.fail('Add at least one line.'); end if;
    for x in (select * from AFD_SAL_RETURN_LINES where return_id = r.return_id) loop
      if x.quantity > returnable_qty(x.delivery_line_id, r.return_id) then
        AFD_CORE.fail('Line ' || x.line_no || ': more than the eligible quantity (' || returnable_qty(x.delivery_line_id, r.return_id) || ').');
      end if;
    end loop;
    s := AFD_SAL.settings(r.company_id);
    if s.return_approval = 'Y' then
      ret_status(r, 'SUBMITTED', 'SUBMITTED');
      AFD_CORE.approval_start(r.company_id, c_mod, 'SALES_RETURN', r.return_id, r.return_no, round(l_val, 2),
                              AFD_CORE.base_currency(r.company_id), r.branch_id);
    else
      ret_status(r, 'APPROVED', 'SUBMITTED', 'No approval required by the company sales policy');
    end if;
  end;

  procedure return_decided(p_return_id in number, p_outcome in varchar2, p_comments in varchar2) accessible by (package AFD_SAL_DOC) is
    r AFD_SAL_RETURNS%rowtype;
  begin
    select * into r from AFD_SAL_RETURNS where return_id = p_return_id for update;
    if r.doc_status <> 'SUBMITTED' then AFD_CORE.fail('The return is not awaiting approval.'); end if;
    ret_status(r, p_outcome, p_outcome, p_comments);
  end;

  -- Recomputes received quantities from posted receipt documents, then the delivery/order line returned quantities.
  procedure return_refresh(p_return_id in number) is
    r AFD_SAL_RETURNS%rowtype := lock_ret(p_return_id); l_open number; l_rcv number; l_new varchar2(20);
  begin
    enter;
    begin
      for x in (select * from AFD_SAL_RETURN_LINES where return_id = r.return_id for update) loop
        select nvl(sum(k.qty_base), 0) into l_rcv from AFD_SAL_INV_LINKS k join AFD_INV_DOCS v on v.doc_id = k.inv_doc_id
         where k.sales_doc_type = 'SALES_RETURN' and k.sales_line_id = x.return_line_id and k.link_kind = 'RETURN_RECEIPT' and v.doc_status = 'POSTED';
        update AFD_SAL_RETURN_LINES set received_qty = round(l_rcv * quantity / qty_base, 6) where return_line_id = x.return_line_id;
      end loop;
      for d in (select distinct delivery_line_id from AFD_SAL_RETURN_LINES where return_id = r.return_id) loop
        update AFD_SAL_DELIVERY_LINES set returned_qty =
               (select nvl(sum(l.received_qty), 0) from AFD_SAL_RETURN_LINES l join AFD_SAL_RETURNS h on h.return_id = l.return_id
                 where l.delivery_line_id = d.delivery_line_id and h.doc_status not in ('CANCELLED','REJECTED'))
         where delivery_line_id = d.delivery_line_id;
        update AFD_SAL_ORDER_LINES o set returned_qty =
               (select nvl(sum(returned_qty), 0) from AFD_SAL_DELIVERY_LINES where order_line_id = o.order_line_id and line_status = 'DISPATCHED')
         where order_line_id = (select order_line_id from AFD_SAL_DELIVERY_LINES where delivery_line_id = d.delivery_line_id);
      end loop;
      select nvl(sum(quantity - received_qty), 0), nvl(sum(received_qty), 0) into l_open, l_rcv
        from AFD_SAL_RETURN_LINES where return_id = r.return_id;
    exception when others then leave; raise;
    end;
    leave;
    if r.doc_status in ('APPROVED','PARTIALLY_RECEIVED') then
      l_new := case when l_open = 0 then 'RECEIVED' when l_rcv > 0 then 'PARTIALLY_RECEIVED' else r.doc_status end;
      if l_new <> r.doc_status then ret_status(r, l_new, 'RECEIVED'); end if;
    end if;
    AFD_SAL_FIN.return_received(r.return_id);   -- one event per posted receipt document (idempotent)
  end;

  procedure return_receive(p_return_id in number, p_lines in varchar2 default null, p_request_key in varchar2 default null) is
    r AFD_SAL_RETURNS%rowtype := lock_ret(p_return_id); l_doc number; l_line number; l_q number; l_pend number; l_qloc number;
    l_unit number; l_st varchar2(30); n pls_integer := 0; l_seq pls_integer;
    function wanted(p_id number, p_open number) return number is
      l number;
    begin
      if p_lines is null then return p_open; end if;
      for x in (select trim(column_value) v from table(apex_string.split(p_lines, ','))) loop
        if substr(x.v, 1, instr(x.v, ':') - 1) = to_char(p_id) then
          l := to_number(substr(x.v, instr(x.v, ':') + 1), '9999999999999990D999999', 'NLS_NUMERIC_CHARACTERS=''.,''');
        end if;
      end loop;
      return nvl(l, 0);
    end;
  begin
    AFD_SAL.assert_cap(r.company_id, 'DISPATCHER');
    if r.doc_status not in ('APPROVED','PARTIALLY_RECEIVED') then AFD_CORE.fail('Only approved returns can be received.'); end if;
    AFD_CORE.claim_request(p_request_key, 'SAL_RET_RECEIVE');
    l_qloc := AFD_INV.location_for_role(r.warehouse_id, 'QUARANTINE');
    if l_qloc is null then AFD_CORE.fail('The warehouse has no quarantine area (Inventory > Warehouses > Prepare).'); end if;
    l_doc := AFD_INV_DOC.create_doc(r.company_id, 'MATERIAL_RETURN', r.warehouse_id, null, trunc(sysdate), null,
                                    substr('SRN:' || r.return_no, 1, 60), 'Customer return ' || r.return_no || ' (' || r.reason_code || ')');
    for x in (select * from AFD_SAL_RETURN_LINES where return_id = r.return_id order by line_no for update) loop
      -- quantity already on receipt documents (posted or awaiting Inventory approval)
      select nvl(sum(k.qty_base), 0) into l_pend from AFD_SAL_INV_LINKS k join AFD_INV_DOCS v on v.doc_id = k.inv_doc_id
       where k.sales_doc_type = 'SALES_RETURN' and k.sales_line_id = x.return_line_id and k.link_kind = 'RETURN_RECEIPT'
         and v.doc_status not in ('CANCELLED','REJECTED');
      l_q := wanted(x.return_line_id, round((x.qty_base - l_pend) * x.quantity / x.qty_base, 6));
      if l_q > 0 then
        if round(l_q * x.qty_base / x.quantity, 6) > x.qty_base - l_pend then
          AFD_CORE.fail('Line ' || x.line_no || ': only ' || round((x.qty_base - l_pend) * x.quantity / x.qty_base, 6) || ' remain to be received.');
        end if;
        select base_unit_id into l_unit from AFD_ITEMS where item_id = x.item_id;
        l_line := AFD_INV_DOC.add_line(l_doc, x.item_id, round(l_q * x.qty_base / x.quantity, 6), l_unit, null, l_qloc, x.batch_no,
                                       x.unit_cost_base, null, null, x.serial_numbers, null, 'QUARANTINE', null, null,
                                       'Customer return ' || r.return_no);
        select count(*) + 1 into l_seq from AFD_SAL_INV_LINKS
         where sales_doc_type = 'SALES_RETURN' and sales_line_id = x.return_line_id and link_kind = 'RETURN_RECEIPT';
        enter;
        begin
          insert into AFD_SAL_INV_LINKS (company_id, sales_doc_type, sales_line_id, link_kind, link_seq, inv_doc_id, qty_base, value_base)
          values (r.company_id, 'SALES_RETURN', x.return_line_id, 'RETURN_RECEIPT', l_seq, l_doc, round(l_q * x.qty_base / x.quantity, 6),
                  round(l_q * x.qty_base / x.quantity * x.unit_cost_base, 4));
        exception when others then leave; raise;
        end;
        leave;
        n := n + 1;
      end if;
    end loop;
    if n = 0 then AFD_CORE.fail('Nothing remains to be received on this return.'); end if;
    AFD_INV_DOC.submit(l_doc);
    select doc_status into l_st from AFD_INV_DOCS where doc_id = l_doc;
    if l_st = 'APPROVED' then AFD_INV_DOC.post(l_doc); end if;
    return_refresh(r.return_id);
  end;

  procedure return_inspect(p_return_line_id in number, p_accepted in number, p_damaged in number, p_rejected in number,
                           p_note in varchar2, p_request_key in varchar2 default null) is
    x AFD_SAL_RETURN_LINES%rowtype; r AFD_SAL_RETURNS%rowtype; l_doc number; l_line number; l_unit number; l_qloc number; l_st varchar2(30);
    f number; l_open number; l_seq pls_integer; l_inspected pls_integer;
    procedure one(p_qty number, p_status varchar2) is
    begin
      if nvl(p_qty, 0) <= 0 then return; end if;
      l_line := AFD_INV_DOC.add_line(l_doc, x.item_id, round(p_qty * f, 6), l_unit, l_qloc, null, x.batch_no, null, null, null,
                                     null, 'QUARANTINE', p_status, null, null, 'Return inspection ' || r.return_no);
    end;
  begin
    select * into x from AFD_SAL_RETURN_LINES where return_line_id = p_return_line_id for update;
    r := lock_ret(x.return_id);
    AFD_SAL.assert_cap(r.company_id, 'DISPATCHER');
    if r.doc_status not in ('PARTIALLY_RECEIVED','RECEIVED') then AFD_CORE.fail('Inspect returns after the goods are received.'); end if;
    l_open := x.received_qty - x.accepted_qty - x.damaged_qty - x.rejected_qty;
    if nvl(p_accepted, 0) < 0 or nvl(p_damaged, 0) < 0 or nvl(p_rejected, 0) < 0 then AFD_CORE.fail('Quantities cannot be negative.'); end if;
    if nvl(p_accepted, 0) + nvl(p_damaged, 0) + nvl(p_rejected, 0) = 0 then AFD_CORE.fail('Enter the inspection result.'); end if;
    if nvl(p_accepted, 0) + nvl(p_damaged, 0) + nvl(p_rejected, 0) > l_open then
      AFD_CORE.fail('Only ' || l_open || ' received are waiting for inspection.');
    end if;
    AFD_CORE.claim_request(p_request_key, 'SAL_RET_INSPECT');
    f := x.qty_base / x.quantity;
    select base_unit_id into l_unit from AFD_ITEMS where item_id = x.item_id;
    l_qloc := AFD_INV.location_for_role(r.warehouse_id, 'QUARANTINE');
    l_doc := AFD_INV_DOC.create_doc(r.company_id, 'QUALITY_RELEASE', r.warehouse_id, null, trunc(sysdate), null,
                                    substr('SRN:' || r.return_no, 1, 60), 'Inspection of customer return ' || r.return_no
                                    || case when p_note is not null then ': ' || substr(p_note, 1, 200) end);
    one(p_accepted, 'AVAILABLE');
    one(p_damaged, 'DAMAGED');
    one(p_rejected, 'REJECTED');
    AFD_INV_DOC.submit(l_doc);
    select doc_status into l_st from AFD_INV_DOCS where doc_id = l_doc;
    if l_st = 'APPROVED' then AFD_INV_DOC.post(l_doc);
    else AFD_CORE.fail('The inspection document needs Inventory approval; approve and post it in Inventory first.');
    end if;
    select count(*) + 1 into l_seq from AFD_SAL_INV_LINKS where sales_doc_type = 'SALES_RETURN' and sales_line_id = x.return_line_id and link_kind = 'INSPECTION';
    enter;
    begin
      insert into AFD_SAL_INV_LINKS (company_id, sales_doc_type, sales_line_id, link_kind, link_seq, inv_doc_id, qty_base)
      values (r.company_id, 'SALES_RETURN', x.return_line_id, 'INSPECTION', l_seq, l_doc,
              round((nvl(p_accepted, 0) + nvl(p_damaged, 0) + nvl(p_rejected, 0)) * f, 6));
      update AFD_SAL_RETURN_LINES set accepted_qty = accepted_qty + nvl(p_accepted, 0), damaged_qty = damaged_qty + nvl(p_damaged, 0),
             rejected_qty = rejected_qty + nvl(p_rejected, 0),
             inspection_note = substr(ltrim(inspection_note || chr(10) || p_note, chr(10)), 1, 1000)
       where return_line_id = x.return_line_id;
      select count(*) into l_inspected from AFD_SAL_RETURN_LINES
       where return_id = r.return_id and (received_qty < quantity or accepted_qty + damaged_qty + rejected_qty < received_qty);
    exception when others then leave; raise;
    end;
    leave;
    if l_inspected = 0 then ret_status(r, 'INSPECTED', 'INSPECTED', p_note);
    else AFD_CORE.history(r.company_id, 'SALES_RETURN', r.return_id, r.return_no, 'LINE_INSPECTED', null, null,
                          'Line ' || x.line_no || ': accepted ' || nvl(p_accepted, 0) || ', damaged ' || nvl(p_damaged, 0)
                          || ', rejected ' || nvl(p_rejected, 0), c_mod);
    end if;
  end;

  function return_replace(p_return_id in number, p_request_key in varchar2 default null) return number is
    r AFD_SAL_RETURNS%rowtype := lock_ret(p_return_id); o AFD_SAL_ORDERS%rowtype; l AFD_SAL_ORDER_LINES%rowtype; l_id number;
    l_no number := 0; l_q number; d AFD_SAL_DELIVERY_LINES%rowtype; l_ono varchar2(60);
  begin
    AFD_SAL.assert_cap(r.company_id, 'SALES_REP');
    AFD_SAL.assert_customer_active(r.customer_id);
    if r.doc_status not in ('PARTIALLY_RECEIVED','RECEIVED','INSPECTED') then AFD_CORE.fail('Replacements are ordered for received returns.'); end if;
    AFD_CORE.claim_request(p_request_key, 'SAL_RET_REPLACE');
    enter;
    begin
      for x in (select * from AFD_SAL_RETURN_LINES where return_id = r.return_id and disposition = 'REPLACE'
                   and received_qty > replaced_qty order by line_no for update) loop
        select * into d from AFD_SAL_DELIVERY_LINES where delivery_line_id = x.delivery_line_id;
        select * into l from AFD_SAL_ORDER_LINES where order_line_id = d.order_line_id;
        if l_id is null then
          select * into o from AFD_SAL_ORDERS where order_id = l.order_id;
          insert into AFD_SAL_ORDERS (company_id, branch_id, order_type, customer_id, customer_po_no, bill_to_id, ship_to_id, rep_id,
                                      currency_code, exchange_rate, payment_term_id, incoterm_code, warehouse_id, remarks, return_id)
          values (o.company_id, o.branch_id, 'REPLACEMENT', o.customer_id, 'RETURN ' || r.return_no, o.bill_to_id, o.ship_to_id, o.rep_id,
                  o.currency_code, o.exchange_rate, o.payment_term_id, o.incoterm_code, r.warehouse_id,
                  'Free replacement for return ' || r.return_no, r.return_id)
          returning order_id into l_id;
        end if;
        l_q := x.received_qty - x.replaced_qty;
        l_no := l_no + 10;
        insert into AFD_SAL_ORDER_LINES (company_id, order_id, line_no, item_id, description, unit_id, quantity, warehouse_id, price_source,
                                         list_price, unit_price, tax_id, return_line_id)
        values (r.company_id, l_id, l_no, x.item_id, 'Replacement: ' || nvl(l.description, AFD_SAL.label_item(x.item_id)), x.unit_id, l_q,
                l.warehouse_id, 'ZERO', 0, 0, l.tax_id, x.return_line_id);
        update AFD_SAL_RETURN_LINES set replaced_qty = replaced_qty + l_q where return_line_id = x.return_line_id;
      end loop;
      if l_id is null then AFD_CORE.fail('No received line with disposition "replace" is waiting for a replacement.'); end if;
      update AFD_SAL_RETURNS set replacement_order_id = l_id where return_id = r.return_id;
    exception when others then leave; raise;
    end;
    leave;
    AFD_SAL_DOC.order_recalc(l_id);
    select order_no into l_ono from AFD_SAL_ORDERS where order_id = l_id;
    AFD_CORE.history(r.company_id, 'SALES_RETURN', r.return_id, r.return_no, 'REPLACEMENT_ORDERED', null, null, l_ono, c_mod);
    return l_id;
  end;

  procedure return_close(p_return_id in number, p_remarks in varchar2) is
    r AFD_SAL_RETURNS%rowtype := lock_ret(p_return_id); n pls_integer;
  begin
    AFD_SAL.assert_any(r.company_id, 'SALES_REP,DISPATCHER');
    if r.doc_status not in ('RECEIVED','INSPECTED','PARTIALLY_RECEIVED') then AFD_CORE.fail('Only received returns can be closed.'); end if;
    select count(*) into n from AFD_SAL_RETURN_LINES
     where return_id = r.return_id and accepted_qty + damaged_qty + rejected_qty < received_qty;
    if n > 0 then AFD_CORE.fail('Inspect every received line before closing the return.'); end if;
    enter;
    begin
      update AFD_SAL_RETURNS set close_remarks = p_remarks where return_id = r.return_id;
    exception when others then leave; raise;
    end;
    leave;
    ret_status(r, 'CLOSED', 'CLOSED', p_remarks);
  end;

  procedure return_cancel(p_return_id in number, p_reason in varchar2) is
    r AFD_SAL_RETURNS%rowtype := lock_ret(p_return_id); n pls_integer;
  begin
    AFD_SAL.assert_any(r.company_id, 'SALES_REP,DISPATCHER');
    if r.doc_status not in ('DRAFT','SUBMITTED','APPROVED','REJECTED') then AFD_CORE.fail('Received returns cannot be cancelled.'); end if;
    select count(*) into n from AFD_SAL_INV_LINKS k join AFD_SAL_RETURN_LINES x on x.return_line_id = k.sales_line_id
     where k.sales_doc_type = 'SALES_RETURN' and x.return_id = r.return_id;
    if n > 0 then AFD_CORE.fail('Goods were already received against this return.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for cancelling.'); end if;
    AFD_CORE.approval_cancel('SALES_RETURN', r.return_id);
    ret_status(r, 'CANCELLED', 'CANCELLED', p_reason);
  end;
end AFD_SAL_RET;
/
