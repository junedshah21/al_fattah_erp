-- Al Fattah ERP — Purchase to Inventory integration.
--
-- Purchase writes outbox events (AFD_INTEGRATION_EVENTS, target INVENTORY) in the same transaction as the Purchase
-- action. The AFD_INV_PURCHASE_EVENTS trigger hands each new event to process_event, so the stock effect commits or
-- rolls back together with the Purchase document. Each event is handled once (AFD_INV_EVENT_LOG primary key = event
-- id) and each receipt line enters stock once (AFD_INV_SOURCE_LINKS unique key), so retries cannot post twice.
--
--   Purchase transition                 Inventory effect
--   GRN posted (GOODS_RECEIVED)         INV_GOODS_RECEIPT: quality-hold lines to QUARANTINE, others AVAILABLE;
--                                       posted at once when complete (warehouse, batch/expiry known, no serials),
--                                       otherwise kept as a draft for the storekeeper to complete and post
--   Inspection (QUALITY_DECISION)       QUALITY_RELEASE: QUARANTINE -> AVAILABLE (accepted, rejected "use as is"),
--                                       -> REJECTED (return to supplier, scrap), -> BLOCKED (rework)
--   Return posted (GOODS_RETURNED)      SUPPLIER_RETURN of the receipt line's stock (rejected stock first)
--   GRN reversed (RECEIPT_REVERSED)     draft receipt cancelled, or STOCK_REVERSAL of the posted receipt
--   Landed cost allocated / cancelled   COST_ADJUSTMENT of the receipt stock still on hand; the share of stock
--                                       already consumed becomes a Finance variance event
--   PO issued / amended / cancelled     no stock effect (expected receipts are read live from open PO lines)
-- Non-stock, service and asset items never enter stock (NOT_APPLICABLE).
-- Events created before the company's integration start, or while integration is OFF, are HISTORICAL: they are
-- brought into stock only by the explicit, audited reconciliation (reconcile_apply), never silently.
create or replace package AFD_INV_PUR authid definer as
  -- Called only by the AFD_INV_PURCHASE_EVENTS trigger, in the Purchase transaction.
  procedure on_event(p_event_id in number) accessible by (trigger AFD_INV_PURCHASE_EVENTS);
  -- Storekeeper retry of WAITING / FAILED events of a company (in event order). Returns the number processed.
  function  retry_waiting(p_company_id in number) return number;
  procedure retry_event(p_event_id in number);
  -- Historical reconciliation: posted Purchase goods receipts whose lines never entered stock.
  -- Preview returns JSON; apply creates one DRAFT INV_GOODS_RECEIPT per receipt (administrator; audited; idempotent).
  function  reconcile_preview(p_company_id in number) return clob;
  function  reconcile_apply(p_company_id in number, p_receipt_id in number, p_reason in varchar2) return number;
  -- Called after an inventory receipt created from Purchase is posted, to apply decisions that were waiting for it.
  procedure after_receipt_post(p_doc_id in number) accessible by (package AFD_INV_DOC);
end AFD_INV_PUR;
/
create or replace package body AFD_INV_PUR as
  c_mod constant varchar2(30) := 'INVENTORY';
  procedure process_event(p_event_id in number, p_mode in varchar2 default 'AUTO');

  procedure log_event(e in AFD_INTEGRATION_EVENTS%rowtype, p_status in varchar2, p_mode in varchar2, p_msg in varchar2,
                      p_doc in number default null) is
  begin
    merge into AFD_INV_EVENT_LOG g using (select e.event_id id from dual) x on (g.event_id = x.id)
     when matched then update set proc_status = p_status, proc_mode = p_mode, message = substr(p_msg, 1, 1000),
                                  inv_doc_id = nvl(p_doc, g.inv_doc_id), attempts = g.attempts + 1,
                                  processed_by = AFD_CORE.app_user, processed_at = systimestamp
     when not matched then insert (event_id, company_id, event_type, proc_status, proc_mode, message, inv_doc_id, attempts, processed_by, processed_at)
                           values (e.event_id, e.company_id, e.event_type, p_status, p_mode, substr(p_msg, 1, 1000), p_doc, 1,
                                   AFD_CORE.app_user, systimestamp);
    if p_status in ('DONE','NOT_APPLICABLE') then
      update AFD_INTEGRATION_EVENTS set status = 'ACKNOWLEDGED', processed_at = systimestamp where event_id = e.event_id;
    end if;
  end;

  procedure link(p_company_id in number, p_type in varchar2, p_line in number, p_kind in varchar2, p_doc in number, p_doc_line in number) is
  begin
    insert into AFD_INV_SOURCE_LINKS (company_id, source_module, source_type, source_line_id, link_kind, doc_id, line_id)
    values (p_company_id, 'PURCHASE', p_type, p_line, p_kind, p_doc, p_doc_line);
  exception when dup_val_on_index then
    AFD_CORE.fail('Purchase receipt line ' || p_line || ' is already in stock (' || p_kind || ').', -20101);
  end;

  function rl_link(p_receipt_line_id in number) return AFD_INV_SOURCE_LINKS%rowtype is
    k AFD_INV_SOURCE_LINKS%rowtype;
  begin
    select * into k from AFD_INV_SOURCE_LINKS
     where source_module = 'PURCHASE' and source_type = 'GOODS_RECEIPT_LINE' and source_line_id = p_receipt_line_id and link_kind = 'RECEIPT';
    return k;
  exception when no_data_found then return null;
  end;

  -- Purchase quantity (PO line unit) to item base quantity.
  function base_qty(p_company_id in number, p_item_id in number, p_unit_id in number, p_qty in number) return number is
  begin
    return AFD_INV.to_base(p_company_id, p_item_id, p_unit_id, p_qty);
  end;

  ---------------------------------------------------------------- GOODS_RECEIVED
  procedure on_received(e in AFD_INTEGRATION_EVENTS%rowtype, p_mode in varchar2) is
    r AFD_PUR_RECEIPTS%rowtype; o AFD_PUR_ORDERS%rowtype; s AFD_INV_SETTINGS%rowtype; l_doc number; l_line number; l_no number := 0;
    l_wh number; l_err varchar2(1000); l_cost number; l_loc number; l_skip pls_integer := 0; it AFD_ITEMS%rowtype; l_bq number;
  begin
    select * into r from AFD_PUR_RECEIPTS where receipt_id = e.source_doc_id;
    select * into o from AFD_PUR_ORDERS where po_id = r.po_id;
    s := AFD_INV.settings(e.company_id);
    -- Validate unit conversions first: a receipt whose quantities cannot be converted must not block Purchase.
    begin
      for x in (select pl.item_id, pl.unit_id, rl.received_qty from AFD_PUR_RECEIPT_LINES rl
                  join AFD_PUR_ORDER_LINES pl on pl.po_line_id = rl.po_line_id join AFD_ITEMS i on i.item_id = pl.item_id
                 where rl.receipt_id = r.receipt_id and rl.line_status <> 'CANCELLED' and i.item_type = 'STOCK') loop
        l_bq := base_qty(e.company_id, x.item_id, x.unit_id, x.received_qty);
      end loop;
    exception when others then
      log_event(e, 'FAILED', p_mode, 'Unit conversion missing: ' || substr(sqlerrm, 1, 300) || ' Add the conversion, then retry.');
      AFD_CORE.notify(e.company_id, 'INVENTORY', 'Receipt not taken into stock: ' || r.receipt_no,
                      'A unit conversion is missing. Add it under Items and retry the event on the integration page.', p_capability => 'ADMIN');
      return;
    end;
    for x in (select rl.*, pl.item_id, pl.unit_id po_unit_id, pl.line_net, pl.quantity po_qty, pl.warehouse_id pl_wh
                from AFD_PUR_RECEIPT_LINES rl join AFD_PUR_ORDER_LINES pl on pl.po_line_id = rl.po_line_id
               where rl.receipt_id = r.receipt_id and rl.line_status <> 'CANCELLED' order by rl.receipt_line_id) loop
      if x.item_id is null or not AFD_INV.is_stock_item(x.item_id) then
        l_skip := l_skip + 1;
        continue;
      end if;
      if rl_link(x.receipt_line_id).link_id is not null then continue; end if;   -- already in stock (reconciliation)
      select * into it from AFD_ITEMS where item_id = x.item_id;
      if l_doc is null then
        l_wh := coalesce(r.warehouse_id, x.pl_wh, o.ship_to_warehouse_id);
        insert into AFD_INV_DOCS (company_id, branch_id, doc_type, doc_date, warehouse_id, supplier_id, source_module, source_doc_type,
                                  source_doc_id, source_doc_no, reference_no, remarks, requested_by)
        values (e.company_id, r.branch_id, 'INV_GOODS_RECEIPT', r.receipt_date, l_wh, r.supplier_id, 'PURCHASE', 'GOODS_RECEIPT',
                r.receipt_id, r.receipt_no, o.po_no, 'From Purchase receipt ' || r.receipt_no, AFD_CORE.app_user)
        returning doc_id into l_doc;
      end if;
      l_bq := base_qty(e.company_id, x.item_id, x.po_unit_id, x.received_qty);
      -- Unit cost in base currency per base unit: PO net price x PO exchange rate / base units per PO unit.
      l_cost := case when l_bq > 0 then round(x.line_net / x.po_qty * x.received_qty * o.exchange_rate / l_bq, 8) end;
      l_loc := case when x.location_id is not null and l_wh is not null then x.location_id end;
      if l_loc is null and l_wh is not null then
        l_loc := case when x.inspection_required = 'Y' then nvl(AFD_INV.location_for_role(l_wh, 'QUARANTINE'), AFD_INV.location_for_role(l_wh, 'RECEIVING'))
                      else AFD_INV.location_for_role(l_wh, 'RECEIVING') end;
      end if;
      l_no := l_no + 10;
      insert into AFD_INV_DOC_LINES (doc_id, company_id, line_no, item_id, unit_id, quantity, to_location_id, batch_no, to_status, unit_cost,
                                     source_line_id, reason)
      values (l_doc, e.company_id, l_no, x.item_id, it.base_unit_id, l_bq, l_loc,
              case when it.lot_controlled = 'Y' then x.lot_no end,
              case when x.inspection_required = 'Y' then 'QUARANTINE' else 'AVAILABLE' end, l_cost, x.receipt_line_id,
              case when x.inspection_required = 'Y' then 'Quality hold' end)
      returning line_id into l_line;
      link(e.company_id, 'GOODS_RECEIPT_LINE', x.receipt_line_id, 'RECEIPT', l_doc, l_line);
    end loop;
    if l_doc is null then
      log_event(e, 'NOT_APPLICABLE', p_mode, case when l_skip > 0 then 'No stock items on the receipt (non-stock, service or asset lines).'
                                                   else 'Receipt lines are already in stock.' end);
      return;
    end if;
    l_err := AFD_INV_DOC.check_doc(l_doc);
    if l_err is null and s.purchase_integration = 'AUTO' then
      AFD_INV_DOC.post_system(l_doc);
      log_event(e, 'DONE', p_mode, 'Posted to stock', l_doc);
    else
      log_event(e, 'WAITING', p_mode, nvl(l_err, 'Manual integration: review and post the inventory receipt.'), l_doc);
      AFD_CORE.notify(e.company_id, 'INVENTORY', 'Inventory receipt to complete: ' || r.receipt_no,
                      nvl(l_err, 'Review and post the inventory receipt created from Purchase.'),
                      p_capability => 'RECEIVER', p_doc_type => 'INV_GOODS_RECEIPT', p_doc_id => l_doc);
    end if;
  end;

  ---------------------------------------------------------------- QUALITY_DECISION
  -- Returns false when the receipt is not yet posted in inventory (event waits).
  function on_quality(e in AFD_INTEGRATION_EVENTS%rowtype, p_mode in varchar2) return boolean is
    l_rl number := json_value(e.payload, '$.receipt_line_id' returning number);
    l_acc number := nvl(json_value(e.payload, '$.accepted' returning number), 0);
    l_rej number := nvl(json_value(e.payload, '$.rejected' returning number), 0);
    l_disp varchar2(30) := json_value(e.payload, '$.disposition');
    k AFD_INV_SOURCE_LINKS%rowtype := rl_link(l_rl); d AFD_INV_DOCS%rowtype; l AFD_INV_DOC_LINES%rowtype; pl AFD_PUR_ORDER_LINES%rowtype;
    l_doc number; l_no number := 0; l_rej_status varchar2(12); l_ba number; l_br number; l_tl number;
  begin
    if k.link_id is null then
      log_event(e, 'NOT_APPLICABLE', p_mode, 'The receipt line is not in stock (non-stock item or historical receipt).');
      return true;
    end if;
    select * into d from AFD_INV_DOCS where doc_id = k.doc_id for update;
    select * into l from AFD_INV_DOC_LINES where line_id = k.line_id;
    select pl.* into pl from AFD_PUR_ORDER_LINES pl join AFD_PUR_RECEIPT_LINES rl on rl.po_line_id = pl.po_line_id where rl.receipt_line_id = l_rl;
    l_ba := base_qty(d.company_id, l.item_id, pl.unit_id, l_acc);
    l_br := base_qty(d.company_id, l.item_id, pl.unit_id, l_rej);
    l_rej_status := case l_disp when 'USE_AS_IS' then 'AVAILABLE' when 'REWORK' then 'BLOCKED' else 'REJECTED' end;
    if d.doc_status = 'CANCELLED' then
      log_event(e, 'NOT_APPLICABLE', p_mode, 'The inventory receipt was cancelled.');
      return true;
    end if;
    if d.doc_status in ('DRAFT','SUBMITTED','APPROVED','REJECTED') then
      if l.serial_numbers is not null or l.to_status <> 'QUARANTINE' or l.quantity < l_ba + l_br then
        log_event(e, 'WAITING', p_mode, 'Waiting for the inventory receipt ' || d.doc_no || ' to be posted.', d.doc_id);
        return false;
      end if;
      -- Draft receipt: split the quarantine line so the decided quantity is received in its final status.
      AFD_CORE.approval_cancel(d.doc_type, d.doc_id);
      select max(line_no) into l_no from AFD_INV_DOC_LINES where doc_id = d.doc_id;
      if l.quantity = l_ba + l_br then
        delete from AFD_INV_SOURCE_LINKS where link_id = k.link_id;
        delete from AFD_INV_DOC_LINES where line_id = l.line_id;
      else
        update AFD_INV_DOC_LINES set quantity = quantity - l_ba - l_br where line_id = l.line_id;
      end if;
      for p in (select 'AVAILABLE' st, l_ba q from dual where l_ba > 0 union all select l_rej_status, l_br from dual where l_br > 0) loop
        l_no := l_no + 10;
        insert into AFD_INV_DOC_LINES (doc_id, company_id, line_no, item_id, unit_id, quantity, to_location_id, batch_no, expiry_date, mfg_date,
                                       to_status, unit_cost, source_line_id, reason)
        values (d.doc_id, d.company_id, l_no, l.item_id, l.unit_id, p.q,
                case when p.st = 'REJECTED' then AFD_INV.location_for_role(d.warehouse_id, 'REJECTED') else AFD_INV.location_for_role(d.warehouse_id, 'RECEIVING') end,
                l.batch_no, l.expiry_date, l.mfg_date, p.st, l.unit_cost, l_rl, 'Quality decision')
        returning line_id into l_tl;
      end loop;
      if rl_link(l_rl).link_id is null then
        select min(line_id) into l_tl from AFD_INV_DOC_LINES where doc_id = d.doc_id and source_line_id = l_rl;
        link(d.company_id, 'GOODS_RECEIPT_LINE', l_rl, 'RECEIPT', d.doc_id, l_tl);
      end if;
      if d.doc_status <> 'DRAFT' then
        update AFD_INV_DOCS set doc_status = 'DRAFT' where doc_id = d.doc_id;
      end if;
      log_event(e, 'DONE', p_mode, 'Applied to draft inventory receipt ' || d.doc_no, d.doc_id);
      return true;
    end if;
    -- Posted receipt: move the quarantined stock.
    insert into AFD_INV_DOCS (company_id, branch_id, doc_type, doc_date, warehouse_id, supplier_id, source_module, source_doc_type,
                              source_doc_id, source_doc_no, remarks, requested_by, approval_required)
    values (d.company_id, d.branch_id, 'QUALITY_RELEASE', trunc(sysdate), d.warehouse_id, d.supplier_id, 'PURCHASE', 'GOODS_RECEIPT',
            d.source_doc_id, d.source_doc_no, 'Quality decision on ' || d.source_doc_no, AFD_CORE.app_user, 'N')
    returning doc_id into l_doc;
    for p in (select 'AVAILABLE' st, l_ba q from dual where l_ba > 0 union all select l_rej_status, l_br from dual where l_br > 0) loop
      l_no := l_no + 10;
      insert into AFD_INV_DOC_LINES (doc_id, company_id, line_no, item_id, unit_id, quantity, from_location_id, batch_no, serial_numbers,
                                     from_status, to_status, source_line_id, reason)
      values (l_doc, d.company_id, l_no, l.item_id, l.unit_id, p.q, l.to_location_id, l.batch_no,
              case when l.serial_numbers is not null then
                (select listagg(serial_no, chr(10)) within group (order by serial_no) from (
                   select s.serial_no from AFD_INV_SERIALS s where s.item_id = l.item_id and s.location_id = l.to_location_id
                      and s.stock_status = 'QUARANTINE' and s.serial_status = 'IN_STOCK'
                    order by s.serial_no offset case when p.st = 'AVAILABLE' then 0 else l_ba end rows fetch first p.q rows only)) end,
              'QUARANTINE', p.st, l_rl, case when p.st = 'AVAILABLE' then 'Accepted' else 'Rejected: ' || lower(replace(l_disp, '_', ' ')) end);
    end loop;
    AFD_INV_DOC.post_system(l_doc);
    log_event(e, 'DONE', p_mode, 'Quality release posted', l_doc);
    return true;
  end;

  ---------------------------------------------------------------- GOODS_RETURNED
  procedure on_returned(e in AFD_INTEGRATION_EVENTS%rowtype, p_mode in varchar2) is
    k AFD_INV_SOURCE_LINKS%rowtype; d AFD_INV_DOCS%rowtype; pl AFD_PUR_ORDER_LINES%rowtype; l_doc number; l_no number := 0;
    l_left number; l_take number; l_any boolean := false; l_item number; l_unit number; l_rl number; l_wh number;
  begin
    for x in (select jt.receipt_line_id, jt.quantity
                from json_table(e.payload, '$.lines[*]' columns (receipt_line_id number path '$.receipt_line_id', quantity number path '$.quantity')) jt
               order by jt.receipt_line_id) loop
      k := rl_link(x.receipt_line_id);
      continue when k.link_id is null;
      select * into d from AFD_INV_DOCS where doc_id = k.doc_id for update;
      continue when d.doc_status = 'CANCELLED';
      select pl.* into pl from AFD_PUR_ORDER_LINES pl join AFD_PUR_RECEIPT_LINES rl on rl.po_line_id = pl.po_line_id
       where rl.receipt_line_id = x.receipt_line_id;
      l_left := base_qty(d.company_id, pl.item_id, pl.unit_id, x.quantity);
      if d.doc_status not in ('POSTED') then
        -- Draft receipt: reduce what will be received (rejected lines first).
        for l in (select * from AFD_INV_DOC_LINES where doc_id = d.doc_id and source_line_id = x.receipt_line_id
                   order by case to_status when 'REJECTED' then 0 when 'BLOCKED' then 1 when 'QUARANTINE' then 2 else 3 end, line_no) loop
          exit when l_left <= 0;
          if l.serial_numbers is not null then
            AFD_CORE.fail('Post inventory receipt ' || d.doc_no || ' before returning serial-tracked goods.');
          end if;
          l_take := least(l_left, l.quantity);
          if l_take = l.quantity then
            delete from AFD_INV_SOURCE_LINKS where line_id = l.line_id;
            delete from AFD_INV_DOC_LINES where line_id = l.line_id;
          else
            update AFD_INV_DOC_LINES set quantity = quantity - l_take where line_id = l.line_id;
          end if;
          l_left := l_left - l_take;
        end loop;
        if l_left > 0 then AFD_CORE.fail('Inventory receipt ' || d.doc_no || ' does not cover the returned quantity.'); end if;
        -- Keep the receipt-line link on a remaining line, or drop the receipt if nothing is left.
        if rl_link(x.receipt_line_id).link_id is null then
          for l in (select line_id from AFD_INV_DOC_LINES where doc_id = d.doc_id and source_line_id = x.receipt_line_id
                     order by line_no fetch first 1 rows only) loop
            link(d.company_id, 'GOODS_RECEIPT_LINE', x.receipt_line_id, 'RECEIPT', d.doc_id, l.line_id);
          end loop;
        end if;
        update AFD_INV_DOCS set doc_status = case when (select count(*) from AFD_INV_DOC_LINES where doc_id = d.doc_id) = 0 then 'CANCELLED'
                                                  else 'DRAFT' end where doc_id = d.doc_id;
        AFD_CORE.approval_cancel(d.doc_type, d.doc_id);
        l_any := true;
        continue;
      end if;
      -- Posted receipt: return the stock this receipt line brought in, rejected stock first.
      if l_doc is null then
        insert into AFD_INV_DOCS (company_id, branch_id, doc_type, doc_date, warehouse_id, supplier_id, source_module, source_doc_type,
                                  source_doc_id, source_doc_no, remarks, requested_by, approval_required)
        values (d.company_id, d.branch_id, 'SUPPLIER_RETURN', trunc(sysdate), d.warehouse_id, d.supplier_id, 'PURCHASE', e.source_doc_type,
                e.source_doc_id, e.source_doc_no, 'Purchase return ' || e.source_doc_no, AFD_CORE.app_user, 'N')
        returning doc_id into l_doc;
        l_wh := d.warehouse_id;
      elsif l_wh <> d.warehouse_id then
        AFD_CORE.fail('A Purchase return must come from one warehouse.');
      end if;
      for b in (select g.location_id, g.batch_id, g.stock_status, g.qty_on_hand - g.allocated_qty q
                  from AFD_INV_BALANCES g
                 where g.item_id = pl.item_id and g.warehouse_id = d.warehouse_id and g.qty_on_hand - g.allocated_qty > 0
                   and g.stock_status in ('REJECTED','BLOCKED','DAMAGED','QUARANTINE','AVAILABLE')
                   and (g.batch_id is null or g.batch_id in (select x.batch_id from AFD_INV_LEDGER x
                                                              where x.doc_id = d.doc_id and x.doc_type = d.doc_type
                                                                and x.source_line_id = k.source_line_id))
                 order by case g.stock_status when 'REJECTED' then 0 when 'BLOCKED' then 1 when 'DAMAGED' then 2 when 'QUARANTINE' then 3 else 4 end,
                          case when exists (select 1 from AFD_INV_LEDGER x where x.doc_id = d.doc_id and x.location_id = g.location_id) then 0 else 1 end,
                          g.location_id) loop
        exit when l_left <= 0;
        l_take := least(l_left, b.q);
        l_no := l_no + 10;
        insert into AFD_INV_DOC_LINES (doc_id, company_id, line_no, item_id, unit_id, quantity, from_location_id, batch_id, batch_no,
                                       serial_numbers, from_status, source_line_id, reason)
        select l_doc, d.company_id, l_no, pl.item_id, i.base_unit_id, l_take, b.location_id, b.batch_id,
               (select batch_no from AFD_INV_BATCHES where batch_id = b.batch_id),
               case when i.serial_tracked = 'Y' then
                 (select listagg(serial_no, chr(10)) within group (order by serial_no) from (
                    select s.serial_no from AFD_INV_SERIALS s
                     where s.item_id = pl.item_id and s.location_id = b.location_id and s.stock_status = b.stock_status
                       and s.serial_status = 'IN_STOCK' and decode(s.batch_id, b.batch_id, 1) = 1
                       and not exists (select 1 from AFD_INV_ALLOCATIONS a where a.serial_id = s.serial_id and a.alloc_status = 'OPEN')
                     order by s.serial_no fetch first l_take rows only)) end,
               b.stock_status, x.receipt_line_id, 'Return to supplier'
          from AFD_ITEMS i where i.item_id = pl.item_id;
        l_left := l_left - l_take;
      end loop;
      if l_left > 0 then
        AFD_CORE.fail('Inventory does not hold enough unreserved stock of ' || AFD_INV.item_label(pl.item_id) || ' from receipt '
                      || d.source_doc_no || ' to return (' || l_left || ' short). Move the stock back or release reservations first.');
      end if;
      l_any := true;
    end loop;
    if l_doc is not null then
      AFD_INV_DOC.post_system(l_doc);
      log_event(e, 'DONE', p_mode, 'Supplier return posted', l_doc);
    elsif l_any then
      log_event(e, 'DONE', p_mode, 'Draft inventory receipt reduced');
    else
      log_event(e, 'NOT_APPLICABLE', p_mode, 'Returned lines were never in stock.');
    end if;
  end;

  ---------------------------------------------------------------- RECEIPT_REVERSED
  procedure on_reversed(e in AFD_INTEGRATION_EVENTS%rowtype, p_mode in varchar2) is
    l_n pls_integer := 0;
  begin
    for d in (select distinct doc_id from AFD_INV_SOURCE_LINKS k
               where k.source_module = 'PURCHASE' and k.source_type = 'GOODS_RECEIPT_LINE'
                 and k.source_line_id in (select receipt_line_id from AFD_PUR_RECEIPT_LINES where receipt_id = e.source_doc_id)
               order by doc_id) loop
      for x in (select * from AFD_INV_DOCS where doc_id = d.doc_id for update) loop
        if x.doc_status in ('DRAFT','SUBMITTED','APPROVED','REJECTED') then
          AFD_CORE.approval_cancel(x.doc_type, x.doc_id);
          update AFD_INV_DOCS set doc_status = 'CANCELLED' where doc_id = x.doc_id;
          AFD_CORE.history(x.company_id, x.doc_type, x.doc_id, x.doc_no, 'CANCELLED', x.doc_status, 'CANCELLED',
                           'Purchase receipt ' || e.source_doc_no || ' reversed', c_mod);
        elsif x.doc_status = 'POSTED' then
          AFD_INV_DOC.reverse_system(x.doc_id, 'Purchase receipt ' || e.source_doc_no || ' reversed');
        end if;
        l_n := l_n + 1;
      end loop;
      delete from AFD_INV_SOURCE_LINKS where doc_id = d.doc_id and source_type = 'GOODS_RECEIPT_LINE';
    end loop;
    log_event(e, case when l_n > 0 then 'DONE' else 'NOT_APPLICABLE' end, p_mode,
              case when l_n > 0 then 'Inventory receipt reversed' else 'The receipt was not in stock.' end);
  end;

  ---------------------------------------------------------------- landed costs
  procedure landed(e in AFD_INTEGRATION_EVENTS%rowtype, p_mode in varchar2, p_sign in number) is
    k AFD_INV_SOURCE_LINKS%rowtype; d AFD_INV_DOCS%rowtype; l AFD_INV_DOC_LINES%rowtype; l_doc number; l_no number := 0;
    l_rem number; l_in number; l_share number; l_var number := 0; l_wh number; l_n pls_integer := 0; l_amt number;
    l_lc number := json_value(e.payload, '$.landed_cost_id' returning number); l_payload clob; l_cur varchar2(3);
  begin
    for a in (select receipt_line_id, allocated_base amount from AFD_PUR_LC_ALLOCATIONS where landed_cost_id = l_lc order by receipt_line_id) loop
      k := rl_link(a.receipt_line_id);
      continue when k.link_id is null;
      select * into d from AFD_INV_DOCS where doc_id = k.doc_id for update;
      continue when d.doc_status = 'CANCELLED';
      l_amt := p_sign * a.amount;
      if d.doc_status <> 'POSTED' then
        -- Draft receipt: include the charge in the unit cost of its lines for this receipt line.
        select sum(quantity) into l_in from AFD_INV_DOC_LINES where doc_id = d.doc_id and source_line_id = a.receipt_line_id;
        if nvl(l_in, 0) > 0 then
          update AFD_INV_DOC_LINES set unit_cost = greatest(round(unit_cost + l_amt / l_in, 8), 0)
           where doc_id = d.doc_id and source_line_id = a.receipt_line_id;
          l_n := l_n + 1;
        end if;
        continue;
      end if;
      -- Posted receipt: revalue the part still in stock (layers of this receipt line); the rest is a variance.
      -- Layers of this receipt line only: COST_LAYERS.source_line_id also holds Inventory line ids of native
      -- documents, so the layer's own movement must come from Purchase with this receipt line.
      select nvl(sum(c.qty_remaining), 0), nvl(sum(c.qty_in), 0) into l_rem, l_in
        from AFD_INV_COST_LAYERS c
       where c.warehouse_id = d.warehouse_id and c.source_line_id = a.receipt_line_id
         and exists (select 1 from AFD_INV_LEDGER g where g.movement_id = c.movement_id
                        and g.source_module = 'PURCHASE' and g.source_line_id = a.receipt_line_id);
      if l_in = 0 then continue; end if;
      if p_sign < 0 then
        -- Reversal: undo what was capitalised for the stock still remaining, pro rata to what remains since.
        select nvl(max(sl.line_value), 0), nvl(max(sl.basis_qty), 0) into l_share, l_in
          from AFD_INV_DOC_LINES sl join AFD_INV_DOCS sd on sd.doc_id = sl.doc_id
         where sd.doc_type = 'COST_ADJUSTMENT' and sd.source_doc_type = 'LANDED_COST' and sd.source_doc_id = l_lc
           and sl.source_line_id = a.receipt_line_id and sd.doc_status = 'POSTED';
        l_share := case when l_in > 0 then -round(l_share * least(l_rem / l_in, 1), 4) else 0 end;
        l_var := l_var + (l_amt - l_share);
      else
        l_share := round(l_amt * l_rem / l_in, 4);
        l_var := l_var + (l_amt - l_share);
      end if;
      if l_share <> 0 then
        if l_doc is null then
          insert into AFD_INV_DOCS (company_id, branch_id, doc_type, doc_date, warehouse_id, supplier_id, source_module, source_doc_type,
                                    source_doc_id, source_doc_no, remarks, requested_by, approval_required)
          values (d.company_id, d.branch_id, 'COST_ADJUSTMENT', trunc(sysdate), d.warehouse_id, d.supplier_id, 'PURCHASE', 'LANDED_COST',
                  l_lc, e.source_doc_no, case when p_sign > 0 then 'Landed cost ' else 'Landed cost reversed ' end || e.source_doc_no,
                  AFD_CORE.app_user, 'N')
          returning doc_id into l_doc;
          l_wh := d.warehouse_id;
        elsif l_wh <> d.warehouse_id then
          AFD_CORE.fail('A landed cost must apply to one warehouse.');
        end if;
        select * into l from AFD_INV_DOC_LINES where line_id = k.line_id;
        l_no := l_no + 10;
        insert into AFD_INV_DOC_LINES (doc_id, company_id, line_no, item_id, unit_id, quantity, to_location_id, line_value, basis_qty,
                                       source_line_id, reason)
        values (l_doc, d.company_id, l_no, l.item_id, l.unit_id, greatest(l_rem, 0.000001), l.to_location_id, l_share, l_rem,
                a.receipt_line_id, case when p_sign > 0 then 'Landed cost on remaining stock' else 'Landed cost reversal' end);
      end if;
      l_n := l_n + 1;
    end loop;
    if l_doc is not null then AFD_INV_DOC.post_system(l_doc); end if;
    if l_var <> 0 then
      l_cur := AFD_INV.base_currency(e.company_id);
      select json_object('landed_cost_id' value l_lc, 'variance' value l_var, 'currency' value l_cur,
                         'reason' value 'Landed cost share of stock already issued' returning clob) into l_payload from dual;
      AFD_CORE.emit(e.company_id, 'FINANCE', 'INVENTORY_COST_VARIANCE', 'LANDED_COST', l_lc, e.source_doc_no,
                    'INV-LCVAR:' || e.event_id, l_payload, 'INVENTORY');
    end if;
    log_event(e, case when l_n > 0 then 'DONE' else 'NOT_APPLICABLE' end, p_mode,
              case when l_n > 0 then 'Landed cost applied' || case when l_var <> 0 then ' (variance ' || l_var || ' to Finance)' end
                   else 'The receipt lines are not in stock.' end, l_doc);
  end;

  ---------------------------------------------------------------- dispatcher
  procedure process_event(p_event_id in number, p_mode in varchar2 default 'AUTO') is
    e AFD_INTEGRATION_EVENTS%rowtype; s AFD_INV_SETTINGS%rowtype; l_status varchar2(14); l_dummy boolean; l_wait number;
  begin
    select * into e from AFD_INTEGRATION_EVENTS where event_id = p_event_id;
    if e.target_module <> 'INVENTORY' then return; end if;
    select max(proc_status) into l_status from AFD_INV_EVENT_LOG where event_id = e.event_id;
    if l_status in ('DONE','NOT_APPLICABLE') then return; end if;          -- idempotent
    if l_status = 'HISTORICAL' and p_mode <> 'RECONCILE' then return; end if;
    s := AFD_INV.settings(e.company_id);
    if p_mode = 'AUTO' and (s.purchase_integration = 'OFF' or e.created_at < s.integration_start_at) then
      log_event(e, 'HISTORICAL', p_mode, case when s.purchase_integration = 'OFF' then 'Purchase integration is off.'
                                               else 'Created before Inventory integration started; use reconciliation.' end);
      return;
    end if;
    -- Decisions on a receipt that is still waiting are applied in order, after the receipt.
    select count(*) into l_wait from AFD_INV_EVENT_LOG g join AFD_INTEGRATION_EVENTS x on x.event_id = g.event_id
     where g.proc_status = 'WAITING' and g.event_type = 'QUALITY_DECISION' and x.source_doc_id = e.source_doc_id
       and x.source_doc_type = e.source_doc_type and x.event_id < e.event_id;
    if e.event_type in ('QUALITY_DECISION','GOODS_RETURNED','LANDED_COST_ALLOCATED','LANDED_COST_REVERSED') and l_wait > 0 then
      log_event(e, 'WAITING', p_mode, 'Waiting for earlier decisions on ' || e.source_doc_no || '.');
      return;
    end if;
    case e.event_type
      when 'GOODS_RECEIVED' then on_received(e, p_mode);
      when 'QUALITY_DECISION' then l_dummy := on_quality(e, p_mode);
      when 'GOODS_RETURNED' then on_returned(e, p_mode);
      when 'RECEIPT_REVERSED' then on_reversed(e, p_mode);
      when 'LANDED_COST_ALLOCATED' then landed(e, p_mode, 1);
      when 'LANDED_COST_REVERSED' then landed(e, p_mode, -1);
      else log_event(e, 'NOT_APPLICABLE', p_mode, 'No stock effect (' || lower(replace(e.event_type, '_', ' ')) || ').');
    end case;
  end;

  procedure on_event(p_event_id in number) accessible by (trigger AFD_INV_PURCHASE_EVENTS) is
  begin
    AFD_INV_STOCK.enter;
    begin
      process_event(p_event_id, 'AUTO');
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
  end;

  procedure after_receipt_post(p_doc_id in number) accessible by (package AFD_INV_DOC) is
    d AFD_INV_DOCS%rowtype;
  begin
    select * into d from AFD_INV_DOCS where doc_id = p_doc_id;
    if d.source_module <> 'PURCHASE' or d.doc_type <> 'INV_GOODS_RECEIPT' then return; end if;
    update AFD_INV_EVENT_LOG set proc_status = 'DONE', message = 'Posted to stock by ' || AFD_CORE.app_user, processed_at = systimestamp
     where inv_doc_id = p_doc_id and event_type = 'GOODS_RECEIVED' and proc_status in ('WAITING','FAILED');
    update AFD_INTEGRATION_EVENTS set status = 'ACKNOWLEDGED', processed_at = systimestamp
     where event_id in (select event_id from AFD_INV_EVENT_LOG where inv_doc_id = p_doc_id and event_type = 'GOODS_RECEIVED')
       and status = 'PENDING';
    for w in (select g.event_id from AFD_INV_EVENT_LOG g join AFD_INTEGRATION_EVENTS x on x.event_id = g.event_id
               where g.company_id = d.company_id and g.proc_status = 'WAITING' and g.event_type <> 'GOODS_RECEIVED'
                 and x.source_doc_id = d.source_doc_id and x.source_doc_type = 'GOODS_RECEIPT'
               order by g.event_id) loop
      process_event(w.event_id, 'MANUAL');
    end loop;
  end;

  function retry_waiting(p_company_id in number) return number is
    n pls_integer := 0;
  begin
    AFD_INV.assert_cap(p_company_id, 'RECEIVER');
    AFD_INV_STOCK.enter;
    begin
      for w in (select g.event_id from AFD_INV_EVENT_LOG g where g.company_id = p_company_id and g.proc_status in ('WAITING','FAILED')
                   and g.event_type <> 'GOODS_RECEIVED' order by g.event_id) loop
        process_event(w.event_id, 'MANUAL');
        n := n + 1;
      end loop;
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
    return n;
  end;

  procedure retry_event(p_event_id in number) is
    g AFD_INV_EVENT_LOG%rowtype;
  begin
    select * into g from AFD_INV_EVENT_LOG where event_id = p_event_id;
    AFD_INV.assert_cap(g.company_id, 'RECEIVER');
    if g.proc_status not in ('WAITING','FAILED') then AFD_CORE.fail('Only waiting or failed events can be retried.'); end if;
    if g.event_type = 'GOODS_RECEIVED' and g.inv_doc_id is not null then
      AFD_CORE.fail('Complete and post the inventory receipt ' || g.inv_doc_id || ' instead.');
    end if;
    AFD_INV_STOCK.enter;
    begin
      process_event(p_event_id, 'MANUAL');
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
  exception when no_data_found then AFD_CORE.fail('Integration event not found.');
  end;

  ---------------------------------------------------------------- historical reconciliation
  function reconcile_preview(p_company_id in number) return clob is
    l clob;
  begin
    AFD_INV.assert_cap(p_company_id, 'VIEWER');
    select json_object('company_id' value p_company_id,
             'receipts' value nvl((select json_arrayagg(json_object('receipt_id' value receipt_id, 'receipt_no' value receipt_no,
                                       'receipt_date' value receipt_date, 'lines' value lines, 'quantity' value qty) order by receipt_id returning clob)
                                 from AFD_INV_PUR_RECON_V v where v.company_id = p_company_id), '[]') format json
             returning clob) into l from dual;
    return l;
  end;

  function reconcile_apply(p_company_id in number, p_receipt_id in number, p_reason in varchar2) return number is
    r AFD_PUR_RECEIPTS%rowtype; o AFD_PUR_ORDERS%rowtype; l_doc number; l_no number := 0; l_line number; l_wh number; it AFD_ITEMS%rowtype;
    l_avail number; l_quar number; l_rejr number; l_cost number; l_bq number; n pls_integer := 0;
  begin
    AFD_INV.assert_cap(p_company_id, 'ADMIN');
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for reconciling this receipt.'); end if;
    select * into r from AFD_PUR_RECEIPTS where receipt_id = p_receipt_id and company_id = p_company_id for update;
    if r.doc_status <> 'POSTED' or r.receipt_type <> 'GOODS' then AFD_CORE.fail('Only posted goods receipts are reconciled.'); end if;
    select * into o from AFD_PUR_ORDERS where po_id = r.po_id;
    AFD_INV_STOCK.enter;
    begin
      for x in (select rl.*, pl.item_id, pl.unit_id po_unit_id, pl.line_net, pl.quantity po_qty, pl.warehouse_id pl_wh
                  from AFD_PUR_RECEIPT_LINES rl join AFD_PUR_ORDER_LINES pl on pl.po_line_id = rl.po_line_id
                 where rl.receipt_id = r.receipt_id and rl.line_status <> 'CANCELLED' and pl.item_id is not null
                 order by rl.receipt_line_id) loop
        continue when not AFD_INV.is_stock_item(x.item_id) or rl_link(x.receipt_line_id).link_id is not null;
        select * into it from AFD_ITEMS where item_id = x.item_id;
        if l_doc is null then
          l_wh := coalesce(r.warehouse_id, x.pl_wh, o.ship_to_warehouse_id);
          if l_wh is null then AFD_CORE.fail('The receipt has no warehouse.'); end if;
          AFD_INV.assert_wh(l_wh, 'OPERATE');
          insert into AFD_INV_DOCS (company_id, branch_id, doc_type, doc_date, warehouse_id, supplier_id, source_module, source_doc_type,
                                    source_doc_id, source_doc_no, reference_no, remarks, requested_by)
          values (p_company_id, r.branch_id, 'INV_GOODS_RECEIPT', trunc(sysdate), l_wh, r.supplier_id, 'PURCHASE', 'GOODS_RECEIPT',
                  r.receipt_id, r.receipt_no, o.po_no, 'Reconciliation of historical receipt ' || r.receipt_no || ': ' || p_reason,
                  AFD_CORE.app_user)
          returning doc_id into l_doc;
        end if;
        -- Current Purchase position of the line: accepted less returns beyond rejections, pending inspection, rejected not returned.
        l_avail := x.accepted_qty - greatest(x.returned_qty - x.rejected_qty, 0);
        l_quar := x.received_qty - x.accepted_qty - x.rejected_qty;
        l_rejr := greatest(x.rejected_qty - x.returned_qty, 0);
        l_bq := base_qty(p_company_id, x.item_id, x.po_unit_id, x.received_qty);
        l_cost := case when l_bq > 0 then round(x.line_net / x.po_qty * x.received_qty * o.exchange_rate / l_bq, 8) end;
        l_line := null;
        for p in (select 'AVAILABLE' st, l_avail q from dual union all select 'QUARANTINE', l_quar from dual
                  union all select 'REJECTED', l_rejr from dual) loop
          continue when p.q <= 0;
          l_no := l_no + 10;
          insert into AFD_INV_DOC_LINES (doc_id, company_id, line_no, item_id, unit_id, quantity, to_location_id, batch_no, to_status,
                                         unit_cost, source_line_id, reason)
          values (l_doc, p_company_id, l_no, x.item_id, it.base_unit_id, AFD_INV.to_base(p_company_id, x.item_id, x.po_unit_id, p.q),
                  case p.st when 'AVAILABLE' then AFD_INV.location_for_role(l_wh, 'RECEIVING')
                            else nvl(AFD_INV.location_for_role(l_wh, p.st), AFD_INV.location_for_role(l_wh, 'RECEIVING')) end,
                  case when it.lot_controlled = 'Y' then x.lot_no end, p.st, l_cost, x.receipt_line_id, 'Historical reconciliation')
          returning line_id into l_line;
        end loop;
        if l_line is not null then
          select min(line_id) into l_line from AFD_INV_DOC_LINES where doc_id = l_doc and source_line_id = x.receipt_line_id;
          link(p_company_id, 'GOODS_RECEIPT_LINE', x.receipt_line_id, 'RECEIPT', l_doc, l_line);
          n := n + 1;
        end if;
      end loop;
      if l_doc is null or n = 0 then AFD_CORE.fail('Nothing to reconcile: the receipt has no stock lines that are not already in stock.'); end if;
      update AFD_INV_EVENT_LOG set proc_status = 'DONE', proc_mode = 'RECONCILE', inv_doc_id = l_doc, processed_by = AFD_CORE.app_user,
                                   processed_at = systimestamp, message = 'Reconciled into draft ' || l_doc
       where company_id = p_company_id and proc_status = 'HISTORICAL'
         and event_id in (select event_id from AFD_INTEGRATION_EVENTS where source_doc_type = 'GOODS_RECEIPT' and source_doc_id = r.receipt_id);
      AFD_CORE.history(p_company_id, 'INV_GOODS_RECEIPT', l_doc, null, 'RECONCILED', null, 'DRAFT',
                       'Historical Purchase receipt ' || r.receipt_no || ': ' || p_reason, c_mod);
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
    return l_doc;
  end;
end AFD_INV_PUR;
/
