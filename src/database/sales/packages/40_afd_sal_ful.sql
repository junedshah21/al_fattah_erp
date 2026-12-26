-- Al Fattah ERP — Sales fulfilment: stock reservations, picking, packing, delivery, dispatch, proof of delivery
-- and dispatch reversal. Stock is changed ONLY through the published Inventory APIs:
--   AFD_INV.reserve / allocate / release / cancel_reservation          reservations (no overselling: the engine
--                                                                        reserves under the item-warehouse lock)
--   AFD_INV_DOC.pick_reservation                                         allocated stock moved to the dispatch area
--   AFD_INV_DOC.issue_reservation                                        the dispatch issue (posted, idempotent by key)
--   AFD_INV_DOC.reverse + submit + post                                  dispatch reversal
-- The Inventory engine keeps its own permission checks: reserving needs Inventory REQUESTER or RECEIVER, picking
-- and dispatching need Inventory RECEIVER and warehouse OPERATE access. Sales stores links only
-- (AFD_SAL_ORDER_RESERVATIONS, AFD_SAL_INV_LINKS); the stock ledger is Inventory's.
-- Quantities: Sales lines are in the line unit; Inventory is always called in the item base unit
-- (base = line quantity * qty_base / quantity, rounded to 6 decimals).
create or replace package AFD_SAL_FUL authid definer as
  procedure reserve_order(p_order_id in number);
  -- Releases reservations above the open quantity; with p_top_up also reserves what is still missing.
  procedure sync_reservations(p_order_id in number, p_top_up in boolean);
  procedure reserve_line(p_order_line_id in number, p_qty in number default null);
  procedure release_line(p_order_line_id in number, p_qty in number, p_reason in varchar2);
  procedure release_order(p_order_id in number, p_reason in varchar2);
  procedure refresh_line(p_order_line_id in number);
  -- JSON comparison of Sales tracking with Inventory reservations and issues for one order (read-only).
  function  reconcile_json(p_order_id in number) return clob;
  -- Quantity (line unit) that can still go on a new delivery.
  function  dispatchable_qty(p_order_line_id in number, p_exclude_delivery_id in number default null) return number;
  function  reserved_open_base(p_order_line_id in number) return number;

  function  create_pick_list(p_order_id in number, p_warehouse_id in number, p_request_key in varchar2 default null) return number;
  procedure pick_confirm(p_pick_line_id in number, p_qty in number, p_batches in varchar2 default null,
                         p_serials in varchar2 default null, p_request_key in varchar2 default null);
  procedure pick_exception(p_pick_line_id in number, p_kind in varchar2, p_note in varchar2);
  procedure pick_cancel(p_pick_list_id in number, p_reason in varchar2);

  function  create_delivery(p_order_id in number, p_warehouse_id in number, p_pick_list_id in number default null,
                            p_request_key in varchar2 default null) return number;
  procedure delivery_authorize(p_delivery_id in number, p_row_version in number default null);
  procedure delivery_packed(p_delivery_id in number);
  procedure delivery_dispatch(p_delivery_id in number, p_request_key in varchar2 default null);
  procedure delivery_pod(p_delivery_id in number, p_received_by in varchar2, p_pod_date in date, p_remarks in varchar2);
  procedure delivery_cancel(p_delivery_id in number, p_reason in varchar2);
  procedure delivery_reverse(p_delivery_id in number, p_reason in varchar2, p_request_key in varchar2 default null);
  procedure delivery_reversal_refresh(p_delivery_id in number);
end AFD_SAL_FUL;
/
create or replace package body AFD_SAL_FUL as
  c_mod constant varchar2(30) := 'SALES';

  procedure enter is begin AFD_SAL.enter; end;
  procedure leave is begin AFD_SAL.leave; end;

  function factor(l in AFD_SAL_ORDER_LINES%rowtype) return number is
  begin
    return nvl(l.qty_base, l.quantity) / l.quantity;
  end;

  function lock_line(p_id in number) return AFD_SAL_ORDER_LINES%rowtype is
    l AFD_SAL_ORDER_LINES%rowtype;
  begin
    select * into l from AFD_SAL_ORDER_LINES where order_line_id = p_id for update;
    return l;
  exception when no_data_found then AFD_CORE.fail('Order line not found.');
  end;

  function order_of(p_id in number) return AFD_SAL_ORDERS%rowtype is
    o AFD_SAL_ORDERS%rowtype;
  begin
    select * into o from AFD_SAL_ORDERS where order_id = p_id;
    AFD_SAL.assert_customer(o.customer_id);
    return o;
  end;

  function reserved_open_base(p_order_line_id in number) return number is
    l number;
  begin
    select nvl(sum(r.reserved_qty - r.consumed_qty - r.released_qty), 0) into l
      from AFD_SAL_ORDER_RESERVATIONS k join AFD_INV_RESERVATIONS r on r.reservation_id = k.reservation_id
     where k.order_line_id = p_order_line_id and k.link_status = 'ACTIVE' and r.res_status = 'ACTIVE';
    return l;
  end;

  procedure refresh_line(p_order_line_id in number) is
    l AFD_SAL_ORDER_LINES%rowtype; l_f number;
  begin
    select * into l from AFD_SAL_ORDER_LINES where order_line_id = p_order_line_id;
    enter;
    begin
      update AFD_SAL_ORDER_RESERVATIONS k set link_status = 'CLOSED'
       where k.order_line_id = p_order_line_id and k.link_status = 'ACTIVE'
         and not exists (select 1 from AFD_INV_RESERVATIONS r where r.reservation_id = k.reservation_id and r.res_status = 'ACTIVE');
      l_f := factor(l);
      update AFD_SAL_ORDER_LINES set reserved_qty = round(reserved_open_base(p_order_line_id) / l_f, 6)
       where order_line_id = p_order_line_id;
    exception when others then leave; raise;
    end;
    leave;
  end;

  -- Reserves p_base (base unit) for a line; with p_partial = 'Y' only what is free (possibly nothing: backorder).
  procedure reserve_base(o in AFD_SAL_ORDERS%rowtype, l in AFD_SAL_ORDER_LINES%rowtype, p_base in number, p_partial in varchar2) is
    l_free number; l_q number; l_link number; l_res number; l_unit number; l_batch number; s AFD_SAL_SETTINGS%rowtype;
  begin
    if p_base <= 0 then return; end if;
    s := AFD_SAL.settings(o.company_id);
    if l.batch_no is not null then l_batch := AFD_INV.find_batch(o.company_id, l.item_id, l.batch_no); end if;
    l_free := AFD_INV.free_qty(l.item_id, l.warehouse_id);
    l_q := case when p_partial = 'Y' then least(p_base, l_free) else p_base end;
    if l_q <= 0 then return; end if;     -- nothing free: the line stays on backorder
    select base_unit_id into l_unit from AFD_ITEMS where item_id = l.item_id;
    enter;
    begin
      insert into AFD_SAL_ORDER_RESERVATIONS (company_id, order_line_id, warehouse_id, batch_id, requested_base)
      values (o.company_id, l.order_line_id, l.warehouse_id, l_batch, round(l_q, 6))
      returning link_id into l_link;
    exception when others then leave; raise;
    end;
    leave;
    l_res := AFD_INV.reserve(l.item_id, l.warehouse_id, round(l_q, 6), l_unit, 'SALES', 'SALES_ORDER', o.order_id, l_link,
                             o.order_no || '/' || l.line_no, systimestamp + numtodsinterval(s.reservation_days, 'DAY'),
                             l_batch, p_partial, 'SAL-RES-' || l_link);
    enter;
    begin
      update AFD_SAL_ORDER_RESERVATIONS set reservation_id = l_res,
             requested_base = (select reserved_qty from AFD_INV_RESERVATIONS where reservation_id = l_res)
       where link_id = l_link;
    exception when others then leave; raise;
    end;
    leave;
  end;

  function need_base(l in AFD_SAL_ORDER_LINES%rowtype) return number is
  begin
    return round((l.quantity - l.cancelled_qty - l.dispatched_qty) * factor(l), 6) - reserved_open_base(l.order_line_id);
  end;

  procedure sync_reservations(p_order_id in number, p_top_up in boolean) is
    o AFD_SAL_ORDERS%rowtype := order_of(p_order_id); s AFD_SAL_SETTINGS%rowtype := AFD_SAL.settings(o.company_id); l_need number;
    l_open number; l_rel number;
  begin
    for l in (select * from AFD_SAL_ORDER_LINES where order_id = p_order_id and is_stock = 'Y' and line_status in ('OPEN','PARTIAL')
               order by line_no for update) loop
      l_need := need_base(l);
      if l_need < 0 then
        -- more reserved than still needed (quantity reduced in an amendment): release the excess, newest first
        for k in (select k.reservation_id, r.reserved_qty - r.consumed_qty - r.released_qty - r.allocated_qty free_part
                    from AFD_SAL_ORDER_RESERVATIONS k join AFD_INV_RESERVATIONS r on r.reservation_id = k.reservation_id
                   where k.order_line_id = l.order_line_id and k.link_status = 'ACTIVE' and r.res_status = 'ACTIVE'
                   order by k.link_id desc) loop
          exit when l_need >= 0;
          l_rel := least(-l_need, k.free_part);
          if l_rel > 0 then
            AFD_INV.release(k.reservation_id, l_rel, 'Order ' || o.order_no || ' quantity reduced');
            l_need := l_need + l_rel;
          end if;
        end loop;
      elsif l_need > 0 and p_top_up then
        reserve_base(o, l, l_need, s.allow_backorder);
        if s.allow_backorder = 'N' and need_base(l) > 0 then
          AFD_CORE.fail('Line ' || l.line_no || ': not enough free stock of ' || AFD_SAL.label_item(l.item_id) || ' in '
                        || AFD_INV.wh_label(l.warehouse_id) || ' and backorders are not allowed.');
        end if;
      end if;
      refresh_line(l.order_line_id);
    end loop;
    l_open := 0;
  end;

  procedure reserve_order(p_order_id in number) is
  begin
    sync_reservations(p_order_id, true);
  end;

  procedure reserve_line(p_order_line_id in number, p_qty in number default null) is
    l AFD_SAL_ORDER_LINES%rowtype := lock_line(p_order_line_id); o AFD_SAL_ORDERS%rowtype := order_of(l.order_id); l_need number;
  begin
    AFD_SAL.assert_any(o.company_id, 'SALES_REP,DISPATCHER');
    if o.doc_status not in ('CONFIRMED','PARTIALLY_DISPATCHED') then AFD_CORE.fail('Stock is reserved for confirmed orders only.'); end if;
    if l.is_stock <> 'Y' then AFD_CORE.fail('Line ' || l.line_no || ' is not a stock item.'); end if;
    l_need := need_base(l);
    if p_qty is not null then
      if round(p_qty * factor(l), 6) > l_need then AFD_CORE.fail('Only ' || round(l_need / factor(l), 6) || ' remain to be reserved.'); end if;
      l_need := round(p_qty * factor(l), 6);
    end if;
    if l_need <= 0 then AFD_CORE.fail('The line is fully reserved.'); end if;
    reserve_base(o, l, l_need, 'Y');
    refresh_line(l.order_line_id);
  end;

  procedure release_line(p_order_line_id in number, p_qty in number, p_reason in varchar2) is
    l AFD_SAL_ORDER_LINES%rowtype := lock_line(p_order_line_id); o AFD_SAL_ORDERS%rowtype := order_of(l.order_id); l_left number; l_rel number;
  begin
    AFD_SAL.assert_any(o.company_id, 'SALES_REP,DISPATCHER');
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for the release.'); end if;
    l_left := round(nvl(p_qty, l.reserved_qty) * factor(l), 6);
    if l_left <= 0 then AFD_CORE.fail('Enter the quantity to release.'); end if;
    for k in (select k.reservation_id, r.reserved_qty - r.consumed_qty - r.released_qty - r.allocated_qty free_part
                from AFD_SAL_ORDER_RESERVATIONS k join AFD_INV_RESERVATIONS r on r.reservation_id = k.reservation_id
               where k.order_line_id = l.order_line_id and k.link_status = 'ACTIVE' and r.res_status = 'ACTIVE' order by k.link_id desc) loop
      exit when l_left <= 0;
      l_rel := least(l_left, k.free_part);
      if l_rel > 0 then AFD_INV.release(k.reservation_id, l_rel, p_reason); l_left := l_left - l_rel; end if;
    end loop;
    if l_left > 0 then AFD_CORE.fail('Picked or allocated stock cannot be released here; ' || round(l_left / factor(l), 6) || ' remain allocated.'); end if;
    refresh_line(l.order_line_id);
  end;

  procedure release_order(p_order_id in number, p_reason in varchar2) is
  begin
    for k in (select k.reservation_id, k.order_line_id from AFD_SAL_ORDER_RESERVATIONS k
                join AFD_SAL_ORDER_LINES l on l.order_line_id = k.order_line_id
                join AFD_INV_RESERVATIONS r on r.reservation_id = k.reservation_id
               where l.order_id = p_order_id and k.link_status = 'ACTIVE' and r.res_status = 'ACTIVE') loop
      AFD_INV.cancel_reservation(k.reservation_id, p_reason);
    end loop;
    for l in (select order_line_id from AFD_SAL_ORDER_LINES where order_id = p_order_id) loop
      refresh_line(l.order_line_id);
    end loop;
  end;

  function reconcile_json(p_order_id in number) return clob is
    o AFD_SAL_ORDERS%rowtype := order_of(p_order_id); l clob;
  begin
    select json_object('order_no' value o.order_no,
             'lines' value (select json_arrayagg(json_object(
                 'line_no' value l.line_no, 'item_id' value l.item_id,
                 'dispatched_base' value round(l.dispatched_qty * nvl(l.qty_base, l.quantity) / l.quantity, 6),
                 'issued_base' value (select nvl(sum(k.qty_base), 0) from AFD_SAL_INV_LINKS k join AFD_SAL_DELIVERY_LINES d
                                         on d.delivery_line_id = k.sales_line_id
                                        where k.sales_doc_type = 'DELIVERY_NOTE' and k.link_kind = 'ISSUE' and d.order_line_id = l.order_line_id
                                          and d.line_status = 'DISPATCHED'),
                 'reserved_base_sales' value round(l.reserved_qty * nvl(l.qty_base, l.quantity) / l.quantity, 6),
                 'reserved_base_inventory' value reserved_open_base(l.order_line_id)) order by l.line_no returning clob)
                 from AFD_SAL_ORDER_LINES l where l.order_id = o.order_id and l.is_stock = 'Y') returning clob)
      into l from dual;
    return l;
  end;

  function dispatchable_qty(p_order_line_id in number, p_exclude_delivery_id in number default null) return number is
    l AFD_SAL_ORDER_LINES%rowtype; s AFD_SAL_SETTINGS%rowtype; l_pend number;
  begin
    select * into l from AFD_SAL_ORDER_LINES where order_line_id = p_order_line_id;
    if l.is_stock <> 'Y' or l.line_status in ('CANCELLED','CLOSED') then return 0; end if;
    s := AFD_SAL.settings(l.company_id);
    select nvl(sum(d.quantity), 0) into l_pend
      from AFD_SAL_DELIVERY_LINES d join AFD_SAL_DELIVERIES h on h.delivery_id = d.delivery_id
     where d.order_line_id = l.order_line_id and h.doc_status in ('DRAFT','AUTHORIZED','PACKED')
       and (p_exclude_delivery_id is null or h.delivery_id <> p_exclude_delivery_id);
    return greatest(case when s.require_picking = 'Y' then l.picked_qty - l.dispatched_qty
                         else l.quantity - l.cancelled_qty - l.dispatched_qty end - l_pend, 0);
  end;

  ---------------------------------------------------------------- picking
  function create_pick_list(p_order_id in number, p_warehouse_id in number, p_request_key in varchar2 default null) return number is
    o AFD_SAL_ORDERS%rowtype; l_id number; n pls_integer := 0; l_q number; l_pend number; l_no varchar2(60);
  begin
    select * into o from AFD_SAL_ORDERS where order_id = p_order_id for update;
    AFD_SAL.assert_cap(o.company_id, 'DISPATCHER');
    AFD_SAL.assert_customer(o.customer_id);
    AFD_INV.assert_wh(p_warehouse_id, 'OPERATE');
    if o.doc_status not in ('CONFIRMED','PARTIALLY_DISPATCHED') then AFD_CORE.fail('Pick lists are created for confirmed orders.'); end if;
    AFD_SAL.assert_customer_active(o.customer_id);
    AFD_CORE.claim_request(p_request_key, 'SAL_PICK_CREATE');
    enter;
    begin
      insert into AFD_SAL_PICK_LISTS (company_id, pick_no, order_id, warehouse_id, assigned_to)
      values (o.company_id, AFD_CORE.next_doc_no(o.company_id, 'PICK_LIST', trunc(sysdate), o.branch_id), o.order_id, p_warehouse_id,
              AFD_CORE.app_user) returning pick_list_id into l_id;
      for l in (select * from AFD_SAL_ORDER_LINES where order_id = o.order_id and is_stock = 'Y' and warehouse_id = p_warehouse_id
                   and line_status in ('OPEN','PARTIAL') order by line_no) loop
        -- reserved and not yet picked, less what other open pick lists already cover
        select nvl(sum(p.qty_to_pick - p.picked_qty), 0) into l_pend
          from AFD_SAL_PICK_LINES p join AFD_SAL_PICK_LISTS h on h.pick_list_id = p.pick_list_id
         where p.order_line_id = l.order_line_id and h.doc_status in ('OPEN','PARTIALLY_PICKED') and p.line_status in ('OPEN','PARTIAL');
        l_q := round(reserved_open_base(l.order_line_id) / factor(l), 6) - (l.picked_qty - l.dispatched_qty) - l_pend;
        if l_q > 0 then
          insert into AFD_SAL_PICK_LINES (company_id, pick_list_id, order_line_id, qty_to_pick)
          values (o.company_id, l_id, l.order_line_id, l_q);
          n := n + 1;
        end if;
      end loop;
      if n = 0 then AFD_CORE.fail('Nothing reserved is waiting to be picked in this warehouse. Reserve stock first.'); end if;
      select pick_no into l_no from AFD_SAL_PICK_LISTS where pick_list_id = l_id;
      AFD_CORE.history(o.company_id, 'PICK_LIST', l_id, l_no, 'CREATED', null, 'OPEN', 'Order ' || o.order_no, c_mod);
    exception when others then leave; raise;
    end;
    leave;
    return l_id;
  end;

  function list_has(p_list in varchar2, p_value in varchar2) return boolean is
    n pls_integer;
  begin
    select count(*) into n from table(apex_string.split(replace(replace(p_list, chr(13), ''), ',', chr(10)), chr(10)))
     where upper(trim(column_value)) = upper(trim(p_value));
    return n > 0;
  end;

  procedure pick_confirm(p_pick_line_id in number, p_qty in number, p_batches in varchar2 default null,
                         p_serials in varchar2 default null, p_request_key in varchar2 default null) is
    p AFD_SAL_PICK_LINES%rowtype; h AFD_SAL_PICK_LISTS%rowtype; l AFD_SAL_ORDER_LINES%rowtype; o AFD_SAL_ORDERS%rowtype;
    l_left number; l_alloc number; l_doc number; l_seq pls_integer; l_verify varchar2(12) := 'NOT_REQUIRED'; l_n pls_integer;
  begin
    select * into p from AFD_SAL_PICK_LINES where pick_line_id = p_pick_line_id for update;
    select * into h from AFD_SAL_PICK_LISTS where pick_list_id = p.pick_list_id for update;
    AFD_SAL.assert_cap(h.company_id, 'DISPATCHER');
    l := lock_line(p.order_line_id);
    o := order_of(l.order_id);
    if h.doc_status not in ('OPEN','PARTIALLY_PICKED') then AFD_CORE.fail('The pick list is ' || lower(h.doc_status) || '.'); end if;
    if p_qty is null or p_qty <= 0 then AFD_CORE.fail('Enter the picked quantity.'); end if;
    if p.picked_qty + p_qty > p.qty_to_pick then
      AFD_CORE.fail('Only ' || (p.qty_to_pick - p.picked_qty) || ' remain to pick on this line.');
    end if;
    AFD_CORE.claim_request(p_request_key, 'SAL_PICK');
    l_left := round(p_qty * factor(l), 6);
    select count(*) into l_seq from AFD_SAL_INV_LINKS where sales_doc_type = 'PICK_LIST' and sales_line_id = p.pick_line_id and link_kind = 'PICK';
    for k in (select r.reservation_id, r.reserved_qty - r.consumed_qty - r.released_qty - r.allocated_qty unalloc
                from AFD_SAL_ORDER_RESERVATIONS k join AFD_INV_RESERVATIONS r on r.reservation_id = k.reservation_id
               where k.order_line_id = l.order_line_id and k.link_status = 'ACTIVE' and r.res_status = 'ACTIVE'
                 and r.warehouse_id = h.warehouse_id order by k.link_id) loop
      exit when l_left <= 0;
      l_alloc := least(l_left, k.unalloc);
      if l_alloc > 0 then
        AFD_INV.allocate(k.reservation_id, l_alloc);
        l_doc := AFD_INV_DOC.pick_reservation(k.reservation_id, 'SAL-PICK-' || p.pick_line_id || '-' || k.reservation_id || '-' || (l_seq + 1));
        l_seq := l_seq + 1;
        enter;
        begin
          insert into AFD_SAL_INV_LINKS (company_id, sales_doc_type, sales_line_id, link_kind, link_seq, inv_doc_id, reservation_id, qty_base)
          values (h.company_id, 'PICK_LIST', p.pick_line_id, 'PICK', l_seq, l_doc, k.reservation_id, l_alloc);
        exception when others then leave; raise;
        end;
        leave;
        -- Batch and serial verification against what the Inventory engine allocated (FEFO / picking rule).
        for b in (select distinct batch_no, serial_numbers from AFD_INV_DOC_LINES where doc_id = l_doc) loop
          if p_batches is not null and b.batch_no is not null then
            if not list_has(p_batches, b.batch_no) then
              AFD_CORE.fail('Batch check failed: the allocated batch ' || b.batch_no || ' was not scanned. Pick the batch shown on the pick list.');
            end if;
            l_verify := 'VERIFIED';
          end if;
          if p_serials is not null and b.serial_numbers is not null then
            for s in (select trim(column_value) sn from table(apex_string.split(replace(b.serial_numbers, ',', chr(10)), chr(10)))
                       where trim(column_value) is not null) loop
              if not list_has(p_serials, s.sn) then
                AFD_CORE.fail('Serial check failed: allocated serial ' || s.sn || ' was not scanned.');
              end if;
            end loop;
            l_verify := 'VERIFIED';
          end if;
        end loop;
        l_left := l_left - l_alloc;
      end if;
    end loop;
    if l_left > 0 then
      AFD_CORE.fail('Only ' || round((round(p_qty * factor(l), 6) - l_left) / factor(l), 6) || ' of ' || p_qty
                    || ' are reserved in this warehouse. Reserve more stock first.');
    end if;
    enter;
    begin
      update AFD_SAL_PICK_LINES
         set picked_qty = picked_qty + p_qty,
             scanned_batches = substr(ltrim(scanned_batches || chr(10) || p_batches, chr(10)), 1, 4000),
             scanned_serials = substr(ltrim(scanned_serials || chr(10) || p_serials, chr(10)), 1, 4000),
             verify_status = case when l_verify = 'VERIFIED' or verify_status = 'VERIFIED' then 'VERIFIED' else 'NOT_REQUIRED' end,
             line_status = case when picked_qty + p_qty >= qty_to_pick then 'PICKED' else 'PARTIAL' end
       where pick_line_id = p.pick_line_id;
      update AFD_SAL_ORDER_LINES set picked_qty = picked_qty + p_qty where order_line_id = l.order_line_id;
      select count(*) into l_n from AFD_SAL_PICK_LINES where pick_list_id = h.pick_list_id and line_status in ('OPEN','PARTIAL','EXCEPTION');
      update AFD_SAL_PICK_LISTS set doc_status = case when l_n = 0 then 'PICKED' else 'PARTIALLY_PICKED' end where pick_list_id = h.pick_list_id;
      AFD_CORE.history(h.company_id, 'PICK_LIST', h.pick_list_id, h.pick_no, 'PICKED', h.doc_status,
                       case when l_n = 0 then 'PICKED' else 'PARTIALLY_PICKED' end, 'Line ' || l.line_no || ': ' || p_qty, c_mod);
    exception when others then leave; raise;
    end;
    leave;
    refresh_line(l.order_line_id);
  end;

  procedure pick_exception(p_pick_line_id in number, p_kind in varchar2, p_note in varchar2) is
    p AFD_SAL_PICK_LINES%rowtype; h AFD_SAL_PICK_LISTS%rowtype; l_n pls_integer;
  begin
    select * into p from AFD_SAL_PICK_LINES where pick_line_id = p_pick_line_id for update;
    select * into h from AFD_SAL_PICK_LISTS where pick_list_id = p.pick_list_id for update;
    AFD_SAL.assert_cap(h.company_id, 'DISPATCHER');
    if h.doc_status not in ('OPEN','PARTIALLY_PICKED') then AFD_CORE.fail('The pick list is ' || lower(h.doc_status) || '.'); end if;
    if p_kind is null or trim(p_note) is null then AFD_CORE.fail('Choose the exception and describe it.'); end if;
    enter;
    begin
      -- The unpicked remainder leaves this pick list; it stays reserved and can be picked on a new list.
      update AFD_SAL_PICK_LINES set exception_kind = p_kind, exception_note = p_note,
             line_status = case when picked_qty > 0 then 'PICKED' else 'EXCEPTION' end,
             qty_to_pick = case when picked_qty > 0 then picked_qty else qty_to_pick end
       where pick_line_id = p.pick_line_id;
      select count(*) into l_n from AFD_SAL_PICK_LINES where pick_list_id = h.pick_list_id and line_status in ('OPEN','PARTIAL');
      if l_n = 0 then update AFD_SAL_PICK_LISTS set doc_status = 'PICKED' where pick_list_id = h.pick_list_id; end if;
      AFD_CORE.history(h.company_id, 'PICK_LIST', h.pick_list_id, h.pick_no, 'EXCEPTION', null, null, p_kind || ': ' || p_note, c_mod);
      AFD_CORE.notify(h.company_id, 'SALES', 'Picking exception ' || h.pick_no, p_kind || ': ' || p_note, p_capability => 'DISPATCHER',
                      p_doc_type => 'PICK_LIST', p_doc_id => h.pick_list_id);
    exception when others then leave; raise;
    end;
    leave;
  end;

  procedure pick_cancel(p_pick_list_id in number, p_reason in varchar2) is
    h AFD_SAL_PICK_LISTS%rowtype; n pls_integer;
  begin
    select * into h from AFD_SAL_PICK_LISTS where pick_list_id = p_pick_list_id for update;
    AFD_SAL.assert_cap(h.company_id, 'DISPATCHER');
    if h.doc_status <> 'OPEN' then AFD_CORE.fail('Only pick lists with nothing picked can be cancelled.'); end if;
    select count(*) into n from AFD_SAL_PICK_LINES where pick_list_id = h.pick_list_id and picked_qty > 0;
    if n > 0 then AFD_CORE.fail('Stock was already picked on this list.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for cancelling.'); end if;
    enter;
    begin
      update AFD_SAL_PICK_LINES set line_status = 'CANCELLED' where pick_list_id = h.pick_list_id;
      update AFD_SAL_PICK_LISTS set doc_status = 'CANCELLED' where pick_list_id = h.pick_list_id;
      AFD_CORE.history(h.company_id, 'PICK_LIST', h.pick_list_id, h.pick_no, 'CANCELLED', h.doc_status, 'CANCELLED', p_reason, c_mod);
    exception when others then leave; raise;
    end;
    leave;
  end;

  ---------------------------------------------------------------- deliveries
  function lock_dlv(p_id in number) return AFD_SAL_DELIVERIES%rowtype is
    d AFD_SAL_DELIVERIES%rowtype;
  begin
    select * into d from AFD_SAL_DELIVERIES where delivery_id = p_id for update;
    AFD_SAL.assert_customer(d.customer_id);
    return d;
  exception when no_data_found then AFD_CORE.fail('Delivery not found.');
  end;

  procedure dlv_status(d in AFD_SAL_DELIVERIES%rowtype, p_status in varchar2, p_action in varchar2, p_remarks in varchar2 default null) is
  begin
    enter;
    begin
      update AFD_SAL_DELIVERIES set doc_status = p_status where delivery_id = d.delivery_id;
      AFD_CORE.history(d.company_id, 'DELIVERY_NOTE', d.delivery_id, d.delivery_no, p_action, d.doc_status, p_status, p_remarks, c_mod);
    exception when others then leave; raise;
    end;
    leave;
  end;

  function create_delivery(p_order_id in number, p_warehouse_id in number, p_pick_list_id in number default null,
                           p_request_key in varchar2 default null) return number is
    o AFD_SAL_ORDERS%rowtype; l_id number; n pls_integer := 0; l_q number; l_pick number; l_no varchar2(60);
  begin
    select * into o from AFD_SAL_ORDERS where order_id = p_order_id for update;
    AFD_SAL.assert_cap(o.company_id, 'DISPATCHER');
    AFD_SAL.assert_customer(o.customer_id);
    AFD_INV.assert_wh(p_warehouse_id, 'OPERATE');
    if o.doc_status not in ('CONFIRMED','PARTIALLY_DISPATCHED') then AFD_CORE.fail('Deliveries are created for confirmed orders.'); end if;
    AFD_SAL.assert_customer_active(o.customer_id);
    AFD_CORE.claim_request(p_request_key, 'SAL_DLV_CREATE');
    enter;
    begin
      insert into AFD_SAL_DELIVERIES (company_id, branch_id, order_id, customer_id, warehouse_id, ship_to_id, pick_list_id, scheduled_date)
      values (o.company_id, o.branch_id, o.order_id, o.customer_id, p_warehouse_id, o.ship_to_id, p_pick_list_id, trunc(sysdate))
      returning delivery_id into l_id;
      for l in (select * from AFD_SAL_ORDER_LINES where order_id = o.order_id and is_stock = 'Y' and warehouse_id = p_warehouse_id
                   and line_status in ('OPEN','PARTIAL') order by line_no) loop
        l_q := dispatchable_qty(l.order_line_id, l_id);
        if l_q > 0 then
          l_pick := null;
          if p_pick_list_id is not null then
            select max(pick_line_id) into l_pick from AFD_SAL_PICK_LINES where pick_list_id = p_pick_list_id and order_line_id = l.order_line_id;
          end if;
          n := n + 10;
          insert into AFD_SAL_DELIVERY_LINES (company_id, delivery_id, line_no, order_line_id, pick_line_id, item_id, unit_id, quantity, qty_base)
          values (o.company_id, l_id, n, l.order_line_id, l_pick, l.item_id, l.unit_id, l_q, round(l_q * nvl(l.qty_base, l.quantity) / l.quantity, 6));
        end if;
      end loop;
      if n = 0 then
        AFD_CORE.fail(case when AFD_SAL.settings(o.company_id).require_picking = 'Y'
                           then 'Nothing picked is waiting for dispatch in this warehouse. Pick the order first.'
                           else 'Nothing is open for dispatch in this warehouse.' end);
      end if;
      select delivery_no into l_no from AFD_SAL_DELIVERIES where delivery_id = l_id;
      AFD_CORE.history(o.company_id, 'DELIVERY_NOTE', l_id, l_no, 'CREATED', null, 'DRAFT', 'Order ' || o.order_no, c_mod);
    exception when others then leave; raise;
    end;
    leave;
    return l_id;
  end;

  procedure check_lines(d in AFD_SAL_DELIVERIES%rowtype) is
    l AFD_SAL_ORDER_LINES%rowtype; l_max number; n pls_integer := 0;
  begin
    for x in (select * from AFD_SAL_DELIVERY_LINES where delivery_id = d.delivery_id and line_status = 'OPEN' for update) loop
      n := n + 1;
      select * into l from AFD_SAL_ORDER_LINES where order_line_id = x.order_line_id;
      l_max := dispatchable_qty(l.order_line_id, d.delivery_id);
      if x.quantity > l_max then
        AFD_CORE.fail('Delivery line ' || x.line_no || ': only ' || l_max || ' can be dispatched (entered ' || x.quantity || ').');
      end if;
      if x.item_id <> l.item_id or x.unit_id <> l.unit_id then AFD_CORE.fail('Delivery line ' || x.line_no || ' does not match its order line.'); end if;
      enter;
      begin
        update AFD_SAL_DELIVERY_LINES set qty_base = round(x.quantity * nvl(l.qty_base, l.quantity) / l.quantity, 6)
         where delivery_line_id = x.delivery_line_id;
      exception when others then leave; raise;
      end;
      leave;
    end loop;
    if n = 0 then AFD_CORE.fail('The delivery has no open lines.'); end if;
  end;

  procedure check_packing(d in AFD_SAL_DELIVERIES%rowtype) is
    n pls_integer; l_bad varchar2(400);
  begin
    select count(*) into n from AFD_SAL_PACKAGES where delivery_id = d.delivery_id;
    if n = 0 then return; end if;
    select max('Line ' || x.line_no || ': packed ' || nvl(p.q, 0) || ' of ' || x.quantity) into l_bad
      from AFD_SAL_DELIVERY_LINES x
      left join (select pl.delivery_line_id, sum(pl.quantity) q from AFD_SAL_PACKAGE_LINES pl
                   join AFD_SAL_PACKAGES pk on pk.package_id = pl.package_id where pk.delivery_id = d.delivery_id
                  group by pl.delivery_line_id) p on p.delivery_line_id = x.delivery_line_id
     where x.delivery_id = d.delivery_id and x.line_status = 'OPEN' and nvl(p.q, 0) <> x.quantity;
    if l_bad is not null then AFD_CORE.fail('Packing does not match the delivery. ' || l_bad || '.'); end if;
  end;

  procedure delivery_authorize(p_delivery_id in number, p_row_version in number default null) is
    d AFD_SAL_DELIVERIES%rowtype := lock_dlv(p_delivery_id);
  begin
    AFD_SAL.assert_cap(d.company_id, 'DISPATCHER');
    AFD_CORE.check_version(p_row_version, d.row_version);
    if d.doc_status <> 'DRAFT' then AFD_CORE.fail('Only draft deliveries can be authorized.'); end if;
    AFD_SAL.assert_customer_active(d.customer_id);
    check_lines(d);
    enter;
    begin
      update AFD_SAL_DELIVERIES set authorized_by = AFD_CORE.app_user, authorized_at = systimestamp where delivery_id = d.delivery_id;
    exception when others then leave; raise;
    end;
    leave;
    dlv_status(d, 'AUTHORIZED', 'AUTHORIZED');
  end;

  procedure delivery_packed(p_delivery_id in number) is
    d AFD_SAL_DELIVERIES%rowtype := lock_dlv(p_delivery_id); n pls_integer;
  begin
    AFD_SAL.assert_cap(d.company_id, 'DISPATCHER');
    if d.doc_status <> 'AUTHORIZED' then AFD_CORE.fail('Only authorized deliveries can be marked packed.'); end if;
    select count(*) into n from AFD_SAL_PACKAGES where delivery_id = d.delivery_id;
    if n = 0 then AFD_CORE.fail('Add the packages and their contents first.'); end if;
    check_packing(d);
    enter;
    begin
      update AFD_SAL_PACKAGES set verified = 'Y' where delivery_id = d.delivery_id;
    exception when others then leave; raise;
    end;
    leave;
    dlv_status(d, 'PACKED', 'PACKED', n || ' package(s)');
  end;

  procedure delivery_dispatch(p_delivery_id in number, p_request_key in varchar2 default null) is
    d AFD_SAL_DELIVERIES%rowtype := lock_dlv(p_delivery_id); o AFD_SAL_ORDERS%rowtype; l AFD_SAL_ORDER_LINES%rowtype;
    s AFD_SAL_SETTINGS%rowtype; l_rem number; l_q number; l_doc number; l_seq pls_integer; l_val number; l_cogs number := 0;
    l_line_cogs number; l_sales number := 0; l_batches varchar2(4000); l_serials varchar2(4000); l_res number;
  begin
    AFD_SAL.assert_cap(d.company_id, 'DISPATCHER');
    if d.doc_status not in ('AUTHORIZED','PACKED') then
      AFD_CORE.fail(case when d.doc_status in ('DISPATCHED','DELIVERED') then 'This delivery was already dispatched.'
                         else 'Authorize the delivery before dispatching it.' end, case when d.doc_status in ('DISPATCHED','DELIVERED') then -20101 else -20000 end);
    end if;
    AFD_SAL.assert_customer_active(d.customer_id);
    AFD_CORE.claim_request(p_request_key, 'SAL_DISPATCH');
    select * into o from AFD_SAL_ORDERS where order_id = d.order_id for update;
    if o.doc_status not in ('CONFIRMED','PARTIALLY_DISPATCHED') then AFD_CORE.fail('Order ' || o.order_no || ' is ' || lower(o.doc_status) || '.'); end if;
    s := AFD_SAL.settings(d.company_id);
    check_lines(d);
    check_packing(d);
    for x in (select * from AFD_SAL_DELIVERY_LINES where delivery_id = d.delivery_id and line_status = 'OPEN' order by line_no for update) loop
      l := lock_line(x.order_line_id);
      l_rem := x.qty_base; l_seq := 0; l_line_cogs := 0;
      for k in (select r.reservation_id, r.reserved_qty - r.consumed_qty - r.released_qty avail
                  from AFD_SAL_ORDER_RESERVATIONS k join AFD_INV_RESERVATIONS r on r.reservation_id = k.reservation_id
                 where k.order_line_id = l.order_line_id and k.link_status = 'ACTIVE' and r.res_status = 'ACTIVE'
                   and r.warehouse_id = d.warehouse_id
                 order by r.allocated_qty desc, k.link_id) loop
        exit when l_rem <= 0;
        l_q := least(l_rem, k.avail);
        if l_q > 0 then
          l_seq := l_seq + 1;
          l_doc := AFD_INV_DOC.issue_reservation(k.reservation_id, l_q, d.delivery_no,
                                                 'SAL-DLV-' || x.delivery_line_id || '-' || k.reservation_id);
          select -nvl(sum(value_base), 0) into l_val from AFD_INV_LEDGER where doc_id = l_doc and movement_type = 'ISSUE';
          enter;
          begin
            insert into AFD_SAL_INV_LINKS (company_id, sales_doc_type, sales_line_id, link_kind, link_seq, inv_doc_id, reservation_id, qty_base, value_base)
            values (d.company_id, 'DELIVERY_NOTE', x.delivery_line_id, 'ISSUE', l_seq, l_doc, k.reservation_id, l_q, l_val);
          exception when others then leave; raise;
          end;
          leave;
          l_line_cogs := l_line_cogs + l_val;
          l_rem := l_rem - l_q;
        end if;
      end loop;
      if l_rem > 0 then
        if s.require_picking = 'Y' then
          AFD_CORE.fail('Delivery line ' || x.line_no || ': ' || round(l_rem / factor(l), 6) || ' are not reserved and picked.');
        end if;
        -- No picking step: reserve the rest now (all or nothing, so stock cannot be oversold), then issue it.
        reserve_base(o, l, l_rem, 'N');
        select max(k.reservation_id) into l_res from AFD_SAL_ORDER_RESERVATIONS k where k.order_line_id = l.order_line_id and k.link_status = 'ACTIVE';
        l_seq := l_seq + 1;
        l_doc := AFD_INV_DOC.issue_reservation(l_res, l_rem, d.delivery_no, 'SAL-DLV-' || x.delivery_line_id || '-' || l_res);
        select -nvl(sum(value_base), 0) into l_val from AFD_INV_LEDGER where doc_id = l_doc and movement_type = 'ISSUE';
        enter;
        begin
          insert into AFD_SAL_INV_LINKS (company_id, sales_doc_type, sales_line_id, link_kind, link_seq, inv_doc_id, reservation_id, qty_base, value_base)
          values (d.company_id, 'DELIVERY_NOTE', x.delivery_line_id, 'ISSUE', l_seq, l_doc, l_res, l_rem, l_val);
        exception when others then leave; raise;
        end;
        leave;
        l_line_cogs := l_line_cogs + l_val;
      end if;
      select substr(listagg(distinct dl.batch_no, ', ') within group (order by dl.batch_no), 1, 4000),
             substr(listagg(dl.serial_numbers, chr(10)) within group (order by dl.line_id), 1, 4000)
        into l_batches, l_serials
        from AFD_INV_DOC_LINES dl join AFD_SAL_INV_LINKS k on k.inv_doc_id = dl.doc_id
       where k.sales_doc_type = 'DELIVERY_NOTE' and k.sales_line_id = x.delivery_line_id and k.link_kind = 'ISSUE';
      enter;
      begin
        update AFD_SAL_DELIVERY_LINES set cogs_value = round(l_line_cogs, 4), batch_numbers = l_batches, serial_numbers = l_serials,
               line_status = 'DISPATCHED'
         where delivery_line_id = x.delivery_line_id;
        update AFD_SAL_ORDER_LINES set dispatched_qty = dispatched_qty + x.quantity where order_line_id = l.order_line_id;
        if x.pick_line_id is not null then
          update AFD_SAL_PICK_LINES set dispatched_qty = least(picked_qty, dispatched_qty + x.quantity) where pick_line_id = x.pick_line_id;
        end if;
      exception when others then leave; raise;
      end;
      leave;
      refresh_line(l.order_line_id);
      l_cogs := l_cogs + l_line_cogs;
      l_sales := l_sales + round(l.taxable_amount * x.quantity / l.quantity, 4);
    end loop;
    enter;
    begin
      update AFD_SAL_DELIVERIES
         set dispatched_by = AFD_CORE.app_user, dispatched_at = systimestamp, cogs_value = round(l_cogs, 4),
             total_value = AFD_CORE.round_amt(l_sales, o.currency_code),
             eway_status = case when s.tax_regime = 'GST_IN' and l_sales * o.exchange_rate >= s.eway_threshold then 'REQUIRED' else 'NOT_REQUIRED' end
       where delivery_id = d.delivery_id;
      update AFD_SAL_PICK_LISTS h set doc_status = 'CLOSED'
       where pick_list_id = d.pick_list_id and doc_status = 'PICKED'
         and not exists (select 1 from AFD_SAL_PICK_LINES p where p.pick_list_id = h.pick_list_id and p.dispatched_qty < p.picked_qty);
    exception when others then leave; raise;
    end;
    leave;
    dlv_status(d, 'DISPATCHED', 'DISPATCHED', 'Cost of goods ' || round(l_cogs, 2));
    AFD_SAL_DOC.order_refresh_status(o.order_id);
    AFD_SAL_FIN.delivery_dispatched(d.delivery_id);
  end;

  procedure delivery_pod(p_delivery_id in number, p_received_by in varchar2, p_pod_date in date, p_remarks in varchar2) is
    d AFD_SAL_DELIVERIES%rowtype := lock_dlv(p_delivery_id);
  begin
    AFD_SAL.assert_cap(d.company_id, 'DISPATCHER');
    if d.doc_status <> 'DISPATCHED' then AFD_CORE.fail('Proof of delivery is recorded for dispatched deliveries.'); end if;
    if trim(p_received_by) is null or p_pod_date is null then AFD_CORE.fail('Enter who received the goods and when.'); end if;
    if p_pod_date > trunc(sysdate) or p_pod_date < d.delivery_date then AFD_CORE.fail('The delivery date must be between dispatch and today.'); end if;
    enter;
    begin
      update AFD_SAL_DELIVERIES set pod_received_by = p_received_by, pod_date = p_pod_date, pod_remarks = p_remarks where delivery_id = d.delivery_id;
    exception when others then leave; raise;
    end;
    leave;
    dlv_status(d, 'DELIVERED', 'DELIVERED', p_received_by);
  end;

  procedure delivery_cancel(p_delivery_id in number, p_reason in varchar2) is
    d AFD_SAL_DELIVERIES%rowtype := lock_dlv(p_delivery_id);
  begin
    AFD_SAL.assert_cap(d.company_id, 'DISPATCHER');
    if d.doc_status not in ('DRAFT','AUTHORIZED','PACKED') then AFD_CORE.fail('A dispatched delivery cannot be cancelled; reverse it.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for cancelling.'); end if;
    enter;
    begin
      update AFD_SAL_DELIVERY_LINES set line_status = 'CANCELLED' where delivery_id = d.delivery_id;
    exception when others then leave; raise;
    end;
    leave;
    dlv_status(d, 'CANCELLED', 'CANCELLED', p_reason);
  end;

  procedure delivery_reverse(p_delivery_id in number, p_reason in varchar2, p_request_key in varchar2 default null) is
    d AFD_SAL_DELIVERIES%rowtype := lock_dlv(p_delivery_id); n pls_integer; l_rev number; l_st varchar2(30);
  begin
    AFD_SAL.assert_cap(d.company_id, 'DISPATCHER');
    if d.doc_status not in ('DISPATCHED','DELIVERED') then AFD_CORE.fail('Only dispatched deliveries can be reversed.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for the reversal.'); end if;
    select count(*) into n from AFD_SAL_DELIVERY_LINES where delivery_id = d.delivery_id and (invoiced_qty > 0 or returned_qty > 0);
    if n = 0 then
      select count(*) into n from AFD_SAL_INVOICE_LINES il join AFD_SAL_DELIVERY_LINES x on x.delivery_line_id = il.delivery_line_id
        join AFD_SAL_INVOICES i on i.invoice_id = il.invoice_id
       where x.delivery_id = d.delivery_id and i.doc_status not in ('CANCELLED','REJECTED');
    end if;
    if n > 0 then AFD_CORE.fail('The delivery is invoiced or returned; use a sales return instead.'); end if;
    AFD_CORE.claim_request(p_request_key, 'SAL_DLV_REVERSE');
    for k in (select k.* from AFD_SAL_INV_LINKS k join AFD_SAL_DELIVERY_LINES x on x.delivery_line_id = k.sales_line_id
               where k.sales_doc_type = 'DELIVERY_NOTE' and k.link_kind = 'ISSUE' and x.delivery_id = d.delivery_id order by k.link_id) loop
      l_rev := AFD_INV_DOC.reverse(k.inv_doc_id, 'Sales delivery ' || d.delivery_no || ' reversed: ' || p_reason);
      AFD_INV_DOC.submit(l_rev);
      select doc_status into l_st from AFD_INV_DOCS where doc_id = l_rev;
      if l_st = 'APPROVED' then AFD_INV_DOC.post(l_rev); end if;
      enter;
      begin
        insert into AFD_SAL_INV_LINKS (company_id, sales_doc_type, sales_line_id, link_kind, link_seq, inv_doc_id, reservation_id, qty_base, value_base)
        values (d.company_id, 'DELIVERY_NOTE', k.sales_line_id, 'REVERSAL', k.link_seq, l_rev, k.reservation_id, k.qty_base, k.value_base);
      exception when others then leave; raise;
      end;
      leave;
    end loop;
    enter;
    begin
      update AFD_SAL_DELIVERIES set reversal_reason = p_reason where delivery_id = d.delivery_id;
    exception when others then leave; raise;
    end;
    leave;
    dlv_status(d, 'REVERSAL_PENDING', 'REVERSAL_STARTED', p_reason);
    delivery_reversal_refresh(d.delivery_id);
  end;

  procedure delivery_reversal_refresh(p_delivery_id in number) is
    d AFD_SAL_DELIVERIES%rowtype := lock_dlv(p_delivery_id); n pls_integer;
  begin
    AFD_SAL.assert_any(d.company_id, 'DISPATCHER,SALES_REP');
    if d.doc_status <> 'REVERSAL_PENDING' then return; end if;
    select count(*) into n from AFD_SAL_INV_LINKS k join AFD_SAL_DELIVERY_LINES x on x.delivery_line_id = k.sales_line_id
      join AFD_INV_DOCS v on v.doc_id = k.inv_doc_id
     where k.sales_doc_type = 'DELIVERY_NOTE' and k.link_kind = 'REVERSAL' and x.delivery_id = d.delivery_id and v.doc_status <> 'POSTED';
    if n > 0 then return; end if;   -- an Inventory approval is still pending for a reversal document
    enter;
    begin
      for x in (select * from AFD_SAL_DELIVERY_LINES where delivery_id = d.delivery_id and line_status = 'DISPATCHED') loop
        update AFD_SAL_ORDER_LINES set dispatched_qty = dispatched_qty - x.quantity where order_line_id = x.order_line_id;
        update AFD_SAL_DELIVERY_LINES set line_status = 'REVERSED' where delivery_line_id = x.delivery_line_id;
      end loop;
    exception when others then leave; raise;
    end;
    leave;
    dlv_status(d, 'REVERSED', 'REVERSED', d.reversal_reason);
    declare o AFD_SAL_ORDERS%rowtype;
    begin
      select * into o from AFD_SAL_ORDERS where order_id = d.order_id for update;
      if o.doc_status = 'DISPATCHED' or o.doc_status = 'PARTIALLY_DISPATCHED' then
        enter;
        begin
          update AFD_SAL_ORDER_LINES set line_status = case when dispatched_qty > 0 then 'PARTIAL' else 'OPEN' end
           where order_id = o.order_id and line_status in ('DISPATCHED','PARTIAL');
          update AFD_SAL_ORDERS set doc_status = 'PARTIALLY_DISPATCHED' where order_id = o.order_id;
        exception when others then leave; raise;
        end;
        leave;
        AFD_SAL_DOC.order_refresh_status(o.order_id);
      end if;
    end;
    AFD_SAL_FIN.delivery_reversed(d.delivery_id);
  end;
end AFD_SAL_FUL;
/
