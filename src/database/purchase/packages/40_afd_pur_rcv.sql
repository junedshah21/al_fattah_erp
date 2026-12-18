create or replace package AFD_PUR_RCV authid definer as
  -- Receiving: goods receipts, service entry sheets, inspection, returns, landed cost, shipments.
  -- Stock is NOT updated here: accepted quantities are published to the Inventory outbox.
  c_grn constant varchar2(30) := 'GOODS_RECEIPT';
  c_ses constant varchar2(30) := 'SERVICE_ENTRY';
  c_ret constant varchar2(30) := 'PURCHASE_RETURN';
  c_lc  constant varchar2(30) := 'LANDED_COST';

  function  receipt_from_po(p_po_id in number, p_receipt_date in date default trunc(sysdate),
                            p_delivery_note in varchar2 default null, p_full in varchar2 default 'Y') return number;
  procedure receipt_post(p_receipt_id in number, p_row_version in number default null, p_request_key in varchar2 default null);
  procedure receipt_cancel(p_receipt_id in number, p_reason in varchar2);
  procedure inspect(p_receipt_line_id in number, p_accepted in number, p_rejected in number,
                    p_reason in varchar2 default null, p_disposition in varchar2 default null);
  function  return_from_receipt(p_receipt_id in number, p_reason in varchar2) return number;
  procedure return_line(p_return_id in number, p_receipt_line_id in number, p_qty in number);
  procedure return_post(p_return_id in number, p_request_key in varchar2 default null);
  procedure return_cancel(p_return_id in number, p_reason in varchar2);
  procedure landed_cost_allocate(p_landed_cost_id in number);
  procedure landed_cost_cancel(p_landed_cost_id in number, p_reason in varchar2);
  procedure shipment_status(p_shipment_id in number, p_status in varchar2, p_customs_status in varchar2 default null);
end AFD_PUR_RCV;
/
create or replace package body AFD_PUR_RCV as

  function lock_receipt(p_id in number) return AFD_PUR_RECEIPTS%rowtype is
    r AFD_PUR_RECEIPTS%rowtype;
  begin
    select * into r from AFD_PUR_RECEIPTS where receipt_id = p_id for update;
    AFD_CORE.assert_access(r.company_id, 'RECEIVER');
    return r;
  exception when no_data_found then AFD_CORE.fail('Receipt not found.');
  end;

  function doc_type(r in AFD_PUR_RECEIPTS%rowtype) return varchar2 is
  begin
    return case r.receipt_type when 'SERVICE' then c_ses else c_grn end;
  end;

  function receipt_from_po(p_po_id in number, p_receipt_date in date default trunc(sysdate),
                           p_delivery_note in varchar2 default null, p_full in varchar2 default 'Y') return number is
    h AFD_PUR_ORDERS%rowtype; l_id number; n pls_integer := 0;
  begin
    select * into h from AFD_PUR_ORDERS where po_id = p_po_id;
    AFD_CORE.assert_access(h.company_id, 'RECEIVER');
    if h.doc_status <> 'ISSUED' then AFD_CORE.fail('Receipts can be recorded only against an issued purchase order.'); end if;
    if p_receipt_date > trunc(sysdate) then AFD_CORE.fail('The receipt date cannot be in the future.'); end if;
    if p_receipt_date < h.po_date then AFD_CORE.fail('The receipt date is before the order date.'); end if;
    insert into AFD_PUR_RECEIPTS (company_id, branch_id, receipt_type, po_id, supplier_id, receipt_date, warehouse_id, delivery_note_no)
    values (h.company_id, h.branch_id, case when h.po_type = 'SERVICE' then 'SERVICE' else 'GOODS' end, h.po_id, h.supplier_id,
            p_receipt_date, h.ship_to_warehouse_id, p_delivery_note)
    returning receipt_id into l_id;
    for l in (select l.*, AFD_PUR.po_open_qty(l.po_line_id) open_qty from AFD_PUR_ORDER_LINES l
               where l.po_id = h.po_id and l.line_status = 'OPEN' order by line_no) loop
      if l.open_qty > 0 then
        n := n + 1;
        insert into AFD_PUR_RECEIPT_LINES (receipt_id, company_id, po_line_id, received_qty, inspection_required, schedule_id)
        values (l_id, h.company_id, l.po_line_id, case when p_full = 'Y' then l.open_qty else l.open_qty end,
                case when h.po_type = 'SERVICE' then 'N' else l.inspection_required end,
                (select min(schedule_id) keep (dense_rank first order by scheduled_date) from AFD_PUR_ORDER_SCHEDULES s
                  where s.po_line_id = l.po_line_id and s.received_qty < s.quantity));
      end if;
    end loop;
    if n = 0 then AFD_CORE.fail('Everything on this order has already been received.'); end if;
    return l_id;
  end;

  procedure receipt_post(p_receipt_id in number, p_row_version in number default null, p_request_key in varchar2 default null) is
    r AFD_PUR_RECEIPTS%rowtype := lock_receipt(p_receipt_id); h AFD_PUR_ORDERS%rowtype; pl AFD_PUR_ORDER_LINES%rowtype;
    s AFD_PUR_SETTINGS%rowtype; n pls_integer := 0; l_insp pls_integer := 0; l_payload clob;
  begin
    AFD_CORE.check_version(p_row_version, r.row_version);
    AFD_CORE.claim_request(p_request_key, 'RECEIPT_POST');
    if r.doc_status <> 'DRAFT' then AFD_CORE.fail('Only a draft receipt can be posted.'); end if;
    select * into h from AFD_PUR_ORDERS where po_id = r.po_id for update;
    if h.doc_status <> 'ISSUED' then AFD_CORE.fail('The purchase order is ' || lower(h.doc_status) || '; receipts need an issued order.'); end if;
    AFD_PUR.ensure_settings(r.company_id);
    select * into s from AFD_PUR_SETTINGS where company_id = r.company_id;
    for l in (select * from AFD_PUR_RECEIPT_LINES where receipt_id = r.receipt_id and line_status <> 'CANCELLED') loop
      select * into pl from AFD_PUR_ORDER_LINES where po_line_id = l.po_line_id for update;
      if pl.po_id <> r.po_id then AFD_CORE.fail('A receipt line refers to another purchase order.', -20100); end if;
      if pl.line_status <> 'OPEN' then AFD_CORE.fail('Order line ' || pl.line_no || ' is ' || lower(pl.line_status) || '.'); end if;
      if pl.received_qty - pl.returned_qty + l.received_qty > pl.quantity * (1 + s.over_receipt_pct / 100) then
        AFD_CORE.fail('Line ' || pl.line_no || ': receiving ' || l.received_qty || ' exceeds the open quantity '
                      || AFD_PUR.po_open_qty(pl.po_line_id) || ' (over-receipt tolerance ' || s.over_receipt_pct || '%).');
      end if;
      update AFD_PUR_ORDER_LINES
         set received_qty = received_qty + l.received_qty,
             accepted_qty = accepted_qty + case when l.inspection_required = 'Y' then 0 else l.received_qty end
       where po_line_id = pl.po_line_id;
      update AFD_PUR_RECEIPT_LINES
         set accepted_qty = case when inspection_required = 'Y' then 0 else received_qty end,
             line_status = case when inspection_required = 'Y' then 'INSPECTION' else 'ACCEPTED' end
       where receipt_line_id = l.receipt_line_id;
      if l.schedule_id is not null then
        update AFD_PUR_ORDER_SCHEDULES set received_qty = received_qty + l.received_qty where schedule_id = l.schedule_id;
      end if;
      n := n + 1;
      if l.inspection_required = 'Y' then l_insp := l_insp + 1; end if;
    end loop;
    if n = 0 then AFD_CORE.fail('The receipt has no lines.'); end if;
    update AFD_PUR_RECEIPTS set doc_status = 'POSTED', inspection_status = case when l_insp > 0 then 'PENDING' else 'NOT_REQUIRED' end
     where receipt_id = r.receipt_id;
    AFD_PUR.po_refresh_progress(r.po_id);
    AFD_CORE.history(r.company_id, doc_type(r), r.receipt_id, r.receipt_no, 'POSTED', 'DRAFT', 'POSTED', n || ' line(s)');
    select json_object('receipt_id' value r.receipt_id, 'receipt_no' value r.receipt_no, 'po_id' value r.po_id,
             'warehouse_id' value r.warehouse_id, 'receipt_date' value to_char(r.receipt_date, 'YYYY-MM-DD'),
             'lines' value json_arrayagg(json_object('receipt_line_id' value rl.receipt_line_id, 'item_id' value pl.item_id,
                 'unit_id' value pl.unit_id, 'received_qty' value rl.received_qty, 'quality_hold' value rl.inspection_required,
                 'unit_cost' value round(pl.line_net / pl.quantity, 6), 'currency' value h.currency_code,
                 'location_id' value rl.location_id, 'lot_no' value rl.lot_no) returning clob) returning clob)
      into l_payload
      from AFD_PUR_RECEIPT_LINES rl join AFD_PUR_ORDER_LINES pl on pl.po_line_id = rl.po_line_id
     where rl.receipt_id = r.receipt_id and rl.line_status <> 'CANCELLED';
    if r.receipt_type = 'GOODS' then
      AFD_CORE.emit(r.company_id, 'INVENTORY', 'GOODS_RECEIVED', c_grn, r.receipt_id, r.receipt_no, 'GOODS_RECEIVED:' || r.receipt_id, l_payload);
    end if;
    AFD_CORE.emit(r.company_id, 'FINANCE', case r.receipt_type when 'SERVICE' then 'SERVICE_ACCRUAL' else 'GRNI_ACCRUAL' end,
                  doc_type(r), r.receipt_id, r.receipt_no, 'ACCRUAL:' || r.receipt_id, l_payload);
    if l_insp > 0 then
      AFD_CORE.notify(r.company_id, 'INSPECTION', 'Inspection required: ' || r.receipt_no, l_insp || ' line(s) are on quality hold.',
                      p_capability => 'INSPECTOR', p_doc_type => c_grn, p_doc_id => r.receipt_id);
    end if;
  end;

  procedure receipt_cancel(p_receipt_id in number, p_reason in varchar2) is
    r AFD_PUR_RECEIPTS%rowtype := lock_receipt(p_receipt_id); n number;
  begin
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for reversing the receipt.'); end if;
    if r.doc_status = 'DRAFT' then
      update AFD_PUR_RECEIPTS set doc_status = 'CANCELLED' where receipt_id = r.receipt_id;
      AFD_CORE.history(r.company_id, doc_type(r), r.receipt_id, r.receipt_no, 'CANCELLED', 'DRAFT', 'CANCELLED', p_reason);
      return;
    end if;
    if r.doc_status <> 'POSTED' then AFD_CORE.fail('This receipt is already cancelled.'); end if;
    select nvl(sum(invoiced_qty + returned_qty), 0) into n from AFD_PUR_RECEIPT_LINES where receipt_id = r.receipt_id;
    if n > 0 then AFD_CORE.fail('Goods on this receipt were invoiced or returned; reverse those documents first.'); end if;
    select count(*) into n from AFD_PUR_INSPECTIONS i join AFD_PUR_RECEIPT_LINES l on l.receipt_line_id = i.receipt_line_id
     where l.receipt_id = r.receipt_id and i.doc_status = 'COMPLETED';
    if n > 0 then AFD_CORE.fail('Inspections are recorded on this receipt; it cannot be reversed.'); end if;
    select count(*) into n from AFD_PUR_LANDED_COSTS where receipt_id = r.receipt_id and doc_status = 'ALLOCATED';
    if n > 0 then AFD_CORE.fail('Cancel the landed costs allocated to this receipt first.'); end if;
    for l in (select * from AFD_PUR_RECEIPT_LINES where receipt_id = r.receipt_id and line_status <> 'CANCELLED') loop
      update AFD_PUR_ORDER_LINES set received_qty = received_qty - l.received_qty, accepted_qty = accepted_qty - l.accepted_qty
       where po_line_id = l.po_line_id;
      if l.schedule_id is not null then
        update AFD_PUR_ORDER_SCHEDULES set received_qty = received_qty - l.received_qty where schedule_id = l.schedule_id;
      end if;
    end loop;
    update AFD_PUR_RECEIPT_LINES set line_status = 'CANCELLED' where receipt_id = r.receipt_id;
    update AFD_PUR_RECEIPTS set doc_status = 'CANCELLED' where receipt_id = r.receipt_id;
    AFD_PUR.po_refresh_progress(r.po_id);
    AFD_CORE.history(r.company_id, doc_type(r), r.receipt_id, r.receipt_no, 'REVERSED', 'POSTED', 'CANCELLED', p_reason);
    AFD_CORE.emit(r.company_id, case r.receipt_type when 'GOODS' then 'INVENTORY' else 'FINANCE' end, 'RECEIPT_REVERSED', doc_type(r),
                  r.receipt_id, r.receipt_no, 'RECEIPT_REVERSED:' || r.receipt_id, json_object('receipt_id' value r.receipt_id, 'reason' value p_reason));
  end;

  procedure inspect(p_receipt_line_id in number, p_accepted in number, p_rejected in number,
                    p_reason in varchar2 default null, p_disposition in varchar2 default null) is
    l AFD_PUR_RECEIPT_LINES%rowtype; r AFD_PUR_RECEIPTS%rowtype; l_done number; n pls_integer;
  begin
    select * into l from AFD_PUR_RECEIPT_LINES where receipt_line_id = p_receipt_line_id for update;
    select * into r from AFD_PUR_RECEIPTS where receipt_id = l.receipt_id for update;
    AFD_CORE.assert_access(r.company_id, 'INSPECTOR');
    if r.doc_status <> 'POSTED' or l.line_status <> 'INSPECTION' then AFD_CORE.fail('This line is not waiting for inspection.'); end if;
    if nvl(p_accepted, 0) < 0 or nvl(p_rejected, 0) < 0 or nvl(p_accepted, 0) + nvl(p_rejected, 0) = 0 then
      AFD_CORE.fail('Enter accepted and/or rejected quantities.');
    end if;
    if nvl(p_rejected, 0) > 0 and trim(p_reason) is null then AFD_CORE.fail('Enter the reason for rejecting goods.'); end if;
    if nvl(p_rejected, 0) > 0 and nvl(p_disposition, 'x') not in ('RETURN_TO_SUPPLIER','SCRAP','REWORK','USE_AS_IS') then
      AFD_CORE.fail('Choose a disposition for the rejected quantity: return to supplier, scrap, rework or use as is.');
    end if;
    l_done := l.accepted_qty + l.rejected_qty;
    if l_done + p_accepted + p_rejected > l.received_qty then
      AFD_CORE.fail('Only ' || (l.received_qty - l_done) || ' remain to be inspected on this line.');
    end if;
    insert into AFD_PUR_INSPECTIONS (company_id, receipt_line_id, inspection_no, inspected_qty, accepted_qty, rejected_qty,
                                     rejection_reason, disposition, inspector)
    values (r.company_id, l.receipt_line_id, AFD_CORE.next_doc_no(r.company_id, 'QUALITY_INSPECTION'), p_accepted + p_rejected,
            p_accepted, p_rejected, p_reason, case when p_rejected > 0 then p_disposition end, AFD_CORE.app_user);
    update AFD_PUR_RECEIPT_LINES
       set accepted_qty = accepted_qty + p_accepted, rejected_qty = rejected_qty + p_rejected,
           line_status = case when l_done + p_accepted + p_rejected = received_qty then 'ACCEPTED' else 'INSPECTION' end
     where receipt_line_id = l.receipt_line_id;
    update AFD_PUR_ORDER_LINES set accepted_qty = accepted_qty + p_accepted, rejected_qty = rejected_qty + p_rejected
     where po_line_id = l.po_line_id;
    select count(*) into n from AFD_PUR_RECEIPT_LINES where receipt_id = r.receipt_id and line_status = 'INSPECTION';
    if n = 0 then update AFD_PUR_RECEIPTS set inspection_status = 'COMPLETED' where receipt_id = r.receipt_id; end if;
    AFD_CORE.history(r.company_id, doc_type(r), r.receipt_id, r.receipt_no, 'INSPECTED', null, null,
                     'Accepted ' || p_accepted || ', rejected ' || p_rejected || nvl2(p_reason, ': ' || p_reason, ''));
    AFD_CORE.emit(r.company_id, 'INVENTORY', 'QUALITY_DECISION', doc_type(r), r.receipt_id, r.receipt_no,
                  'QUALITY:' || l.receipt_line_id || ':' || (l_done + p_accepted + p_rejected),
                  json_object('receipt_line_id' value l.receipt_line_id, 'accepted' value p_accepted, 'rejected' value p_rejected,
                              'disposition' value p_disposition));
  end;

  function return_from_receipt(p_receipt_id in number, p_reason in varchar2) return number is
    r AFD_PUR_RECEIPTS%rowtype := lock_receipt(p_receipt_id); l_id number; n pls_integer := 0;
  begin
    if r.doc_status <> 'POSTED' then AFD_CORE.fail('Returns need a posted receipt.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for the return.'); end if;
    insert into AFD_PUR_RETURNS (company_id, supplier_id, po_id, receipt_id, reason)
    values (r.company_id, r.supplier_id, r.po_id, r.receipt_id, p_reason) returning return_id into l_id;
    -- Default: return everything rejected at inspection and not yet returned.
    for l in (select rl.receipt_line_id, rl.rejected_qty - least(rl.returned_qty, rl.rejected_qty) q,
                     round(pl.line_net / pl.quantity, 6) price
                from AFD_PUR_RECEIPT_LINES rl join AFD_PUR_ORDER_LINES pl on pl.po_line_id = rl.po_line_id
               where rl.receipt_id = r.receipt_id and rl.line_status <> 'CANCELLED') loop
      if l.q > 0 then
        insert into AFD_PUR_RETURN_LINES (return_id, company_id, receipt_line_id, quantity, unit_price)
        values (l_id, r.company_id, l.receipt_line_id, l.q, l.price);
        n := n + 1;
      end if;
    end loop;
    return l_id;
  end;

  procedure return_line(p_return_id in number, p_receipt_line_id in number, p_qty in number) is
    t AFD_PUR_RETURNS%rowtype; rl AFD_PUR_RECEIPT_LINES%rowtype; pl AFD_PUR_ORDER_LINES%rowtype;
  begin
    select * into t from AFD_PUR_RETURNS where return_id = p_return_id for update;
    AFD_CORE.assert_access(t.company_id, 'RECEIVER');
    if t.doc_status <> 'DRAFT' then AFD_CORE.fail('Only a draft return can be changed.'); end if;
    select * into rl from AFD_PUR_RECEIPT_LINES where receipt_line_id = p_receipt_line_id and receipt_id = t.receipt_id;
    select * into pl from AFD_PUR_ORDER_LINES where po_line_id = rl.po_line_id;
    if p_qty <= 0 then
      delete from AFD_PUR_RETURN_LINES where return_id = p_return_id and receipt_line_id = p_receipt_line_id;
      return;
    end if;
    if p_qty > rl.accepted_qty + rl.rejected_qty - rl.returned_qty then
      AFD_CORE.fail('Only ' || (rl.accepted_qty + rl.rejected_qty - rl.returned_qty) || ' can be returned from this receipt line.');
    end if;
    merge into AFD_PUR_RETURN_LINES x using (select p_return_id rid, p_receipt_line_id lid from dual) s
       on (x.return_id = s.rid and x.receipt_line_id = s.lid)
     when matched then update set quantity = p_qty
     when not matched then insert (return_id, company_id, receipt_line_id, quantity, unit_price)
                           values (p_return_id, t.company_id, p_receipt_line_id, p_qty, round(pl.line_net / pl.quantity, 6));
  exception when no_data_found then AFD_CORE.fail('The receipt line does not belong to the return''s receipt.');
  end;

  procedure return_post(p_return_id in number, p_request_key in varchar2 default null) is
    t AFD_PUR_RETURNS%rowtype; rl AFD_PUR_RECEIPT_LINES%rowtype; n pls_integer := 0; l_total number := 0; l_payload clob;
  begin
    select * into t from AFD_PUR_RETURNS where return_id = p_return_id for update;
    AFD_CORE.assert_access(t.company_id, 'RECEIVER');
    AFD_CORE.claim_request(p_request_key, 'RETURN_POST');
    if t.doc_status <> 'DRAFT' then AFD_CORE.fail('Only a draft return can be posted.'); end if;
    for x in (select * from AFD_PUR_RETURN_LINES where return_id = t.return_id) loop
      select * into rl from AFD_PUR_RECEIPT_LINES where receipt_line_id = x.receipt_line_id for update;
      if x.quantity > rl.accepted_qty + rl.rejected_qty - rl.returned_qty then
        AFD_CORE.fail('Return quantity exceeds what can be returned for a receipt line.');
      end if;
      update AFD_PUR_RECEIPT_LINES set returned_qty = returned_qty + x.quantity where receipt_line_id = x.receipt_line_id;
      update AFD_PUR_ORDER_LINES set returned_qty = returned_qty + x.quantity where po_line_id = rl.po_line_id;
      n := n + 1; l_total := l_total + x.line_amount;
    end loop;
    if n = 0 then AFD_CORE.fail('Add at least one line to return.'); end if;
    update AFD_PUR_RETURNS set doc_status = 'POSTED', total_amount = l_total where return_id = t.return_id;
    AFD_PUR.po_refresh_progress(t.po_id);
    AFD_CORE.history(t.company_id, c_ret, t.return_id, t.return_no, 'POSTED', 'DRAFT', 'POSTED', t.reason);
    select json_object('return_id' value t.return_id, 'receipt_id' value t.receipt_id,
             'lines' value json_arrayagg(json_object('receipt_line_id' value receipt_line_id, 'quantity' value quantity) returning clob) returning clob)
      into l_payload from AFD_PUR_RETURN_LINES where return_id = t.return_id;
    AFD_CORE.emit(t.company_id, 'INVENTORY', 'GOODS_RETURNED', c_ret, t.return_id, t.return_no, 'GOODS_RETURNED:' || t.return_id, l_payload);
  end;

  procedure return_cancel(p_return_id in number, p_reason in varchar2) is
    t AFD_PUR_RETURNS%rowtype;
  begin
    select * into t from AFD_PUR_RETURNS where return_id = p_return_id for update;
    AFD_CORE.assert_access(t.company_id, 'RECEIVER');
    if t.doc_status <> 'DRAFT' then AFD_CORE.fail('A posted return cannot be cancelled; record a new receipt for replacement goods.'); end if;
    update AFD_PUR_RETURNS set doc_status = 'CANCELLED' where return_id = t.return_id;
    AFD_CORE.history(t.company_id, c_ret, t.return_id, t.return_no, 'CANCELLED', 'DRAFT', 'CANCELLED', p_reason);
  end;

  procedure landed_cost_allocate(p_landed_cost_id in number) is
    c AFD_PUR_LANDED_COSTS%rowtype; r AFD_PUR_RECEIPTS%rowtype; l_basis number; l_done number := 0; l_last number; l_cnt pls_integer := 0;
    l_base_cur varchar2(3); l_payload clob;
  begin
    select * into c from AFD_PUR_LANDED_COSTS where landed_cost_id = p_landed_cost_id for update;
    AFD_CORE.assert_any(c.company_id, 'RECEIVER,AP_CLERK');
    if c.doc_status <> 'DRAFT' then AFD_CORE.fail('Only a draft landed cost can be allocated.'); end if;
    select * into r from AFD_PUR_RECEIPTS where receipt_id = c.receipt_id;
    if r.doc_status <> 'POSTED' or r.receipt_type <> 'GOODS' then AFD_CORE.fail('Landed costs apply to posted goods receipts.'); end if;
    l_base_cur := AFD_CORE.base_currency(c.company_id);
    if c.currency_code = l_base_cur and c.exchange_rate <> 1 then
      update AFD_PUR_LANDED_COSTS set exchange_rate = 1 where landed_cost_id = c.landed_cost_id;
    elsif c.currency_code <> l_base_cur then
      update AFD_PUR_LANDED_COSTS set exchange_rate = AFD_CORE.fx_rate(c.company_id, c.currency_code, l_base_cur, r.receipt_date)
       where landed_cost_id = c.landed_cost_id;
    end if;
    select * into c from AFD_PUR_LANDED_COSTS where landed_cost_id = p_landed_cost_id;
    select sum(case c.allocation_basis when 'QUANTITY' then rl.received_qty - rl.rejected_qty
                    else (rl.received_qty - rl.rejected_qty) * pl.line_net / pl.quantity * h.exchange_rate end)
      into l_basis
      from AFD_PUR_RECEIPT_LINES rl join AFD_PUR_ORDER_LINES pl on pl.po_line_id = rl.po_line_id join AFD_PUR_ORDERS h on h.po_id = pl.po_id
     where rl.receipt_id = r.receipt_id and rl.line_status <> 'CANCELLED';
    if nvl(l_basis, 0) <= 0 then AFD_CORE.fail('No accepted value on the receipt to allocate against.'); end if;
    for x in (select rl.receipt_line_id,
                     case c.allocation_basis when 'QUANTITY' then rl.received_qty - rl.rejected_qty
                          else (rl.received_qty - rl.rejected_qty) * pl.line_net / pl.quantity * h.exchange_rate end basis
                from AFD_PUR_RECEIPT_LINES rl join AFD_PUR_ORDER_LINES pl on pl.po_line_id = rl.po_line_id join AFD_PUR_ORDERS h on h.po_id = pl.po_id
               where rl.receipt_id = r.receipt_id and rl.line_status <> 'CANCELLED' and rl.received_qty > rl.rejected_qty
               order by basis, rl.receipt_line_id) loop
      l_cnt := l_cnt + 1;
      insert into AFD_PUR_LC_ALLOCATIONS (landed_cost_id, company_id, receipt_line_id, basis_value, allocated_base)
      values (c.landed_cost_id, c.company_id, x.receipt_line_id, round(x.basis, 6),
              AFD_CORE.round_amt(c.amount_base * x.basis / l_basis, l_base_cur))
      returning allocation_id into l_last;
    end loop;
    -- Rounding remainder goes to the line with the largest basis (allocated last).
    select sum(allocated_base) into l_done from AFD_PUR_LC_ALLOCATIONS where landed_cost_id = c.landed_cost_id;
    update AFD_PUR_LC_ALLOCATIONS set allocated_base = allocated_base + (AFD_CORE.round_amt(c.amount_base, l_base_cur) - l_done)
     where allocation_id = l_last;
    update AFD_PUR_LANDED_COSTS set doc_status = 'ALLOCATED' where landed_cost_id = c.landed_cost_id;
    AFD_CORE.history(c.company_id, c_lc, c.landed_cost_id, c.lc_no, 'ALLOCATED', 'DRAFT', 'ALLOCATED', l_cnt || ' receipt line(s)');
    select json_object('landed_cost_id' value c.landed_cost_id, 'charge_type' value c.charge_type, 'currency' value l_base_cur,
             'allocations' value json_arrayagg(json_object('receipt_line_id' value receipt_line_id, 'amount' value allocated_base) returning clob) returning clob)
      into l_payload from AFD_PUR_LC_ALLOCATIONS where landed_cost_id = c.landed_cost_id;
    AFD_CORE.emit(c.company_id, 'INVENTORY', 'LANDED_COST_ALLOCATED', c_lc, c.landed_cost_id, c.lc_no, 'LC_ALLOC:' || c.landed_cost_id, l_payload);
  end;

  procedure landed_cost_cancel(p_landed_cost_id in number, p_reason in varchar2) is
    c AFD_PUR_LANDED_COSTS%rowtype;
  begin
    select * into c from AFD_PUR_LANDED_COSTS where landed_cost_id = p_landed_cost_id for update;
    AFD_CORE.assert_any(c.company_id, 'RECEIVER,AP_CLERK');
    if trim(p_reason) is null then AFD_CORE.fail('Enter a reason.'); end if;
    if c.doc_status = 'CANCELLED' then AFD_CORE.fail('Already cancelled.'); end if;
    if c.doc_status = 'ALLOCATED' then
      AFD_CORE.emit(c.company_id, 'INVENTORY', 'LANDED_COST_REVERSED', c_lc, c.landed_cost_id, c.lc_no, 'LC_REV:' || c.landed_cost_id,
                    json_object('landed_cost_id' value c.landed_cost_id, 'reason' value p_reason));
    end if;
    update AFD_PUR_LANDED_COSTS set doc_status = 'CANCELLED' where landed_cost_id = c.landed_cost_id;
    AFD_CORE.history(c.company_id, c_lc, c.landed_cost_id, c.lc_no, 'CANCELLED', c.doc_status, 'CANCELLED', p_reason);
  end;

  procedure shipment_status(p_shipment_id in number, p_status in varchar2, p_customs_status in varchar2 default null) is
    s AFD_PUR_SHIPMENTS%rowtype;
  begin
    select * into s from AFD_PUR_SHIPMENTS where shipment_id = p_shipment_id for update;
    AFD_CORE.assert_any(s.company_id, 'BUYER,RECEIVER');
    if s.shipment_status in ('CLOSED','CANCELLED') then AFD_CORE.fail('This shipment is closed.'); end if;
    if p_status = 'CLEARED' and nvl(p_customs_status, s.customs_status) <> 'CLEARED' then
      AFD_CORE.fail('Record customs clearance before marking the shipment cleared.');
    end if;
    update AFD_PUR_SHIPMENTS set shipment_status = p_status, customs_status = nvl(p_customs_status, customs_status) where shipment_id = s.shipment_id;
    AFD_CORE.history(s.company_id, 'SHIPMENT', s.shipment_id, s.shipment_no, 'STATUS', s.shipment_status, p_status);
  end;
end AFD_PUR_RCV;
/
