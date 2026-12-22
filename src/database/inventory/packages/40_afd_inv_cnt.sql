-- Al Fattah ERP — Physical and cycle counting, and replenishment.
--
-- Counting: start() takes a snapshot of available stock for the counted scope (full warehouse, a location, an item
-- or a category). In FREEZE mode postings to the counted stock are refused until the count is posted or cancelled,
-- so the variance is exact; in SNAPSHOT mode the variance (counted - snapshot) is applied to current stock.
-- Counters enter quantities (blind counts hide the snapshot); lines can be sent for recount; posting creates one
-- COUNT_ADJUSTMENT document, which follows the company approval policy for count variances. A count can be posted
-- only once (its adjustment document id is stored and the document posts with unique ledger keys).
--
-- Replenishment: calculate() compares free stock + open purchase orders + inbound transfers with each item's
-- reorder level, safety stock and maximum, and records recommendations and alerts. Approved purchase
-- recommendations become a DRAFT Purchase Requisition (never a purchase order, never sent to a supplier);
-- transfer recommendations become a DRAFT stock transfer.
create or replace package AFD_INV_CNT authid definer as
  function  start_count(p_company_id in number, p_warehouse_id in number, p_count_type in varchar2,
                        p_location_id in number default null, p_item_id in number default null, p_category_id in number default null,
                        p_mode in varchar2 default null, p_blind in varchar2 default 'N', p_assigned_to in varchar2 default null,
                        p_remarks in varchar2 default null) return number;
  procedure enter_count(p_count_line_id in number, p_qty in number);
  function  add_line(p_count_id in number, p_item_id in number, p_location_id in number, p_batch_no in varchar2, p_qty in number) return number;
  procedure submit(p_count_id in number);
  procedure request_recount(p_count_id in number, p_line_ids in varchar2 default null);
  -- Creates (and, when no approval is needed, posts) the COUNT_ADJUSTMENT. Returns its document id.
  function  post_count(p_count_id in number) return number;
  procedure cancel_count(p_count_id in number, p_reason in varchar2);
end AFD_INV_CNT;
/
create or replace package AFD_INV_RPL authid definer as
  function  calculate(p_company_id in number, p_warehouse_id in number default null) return number;
  procedure decide(p_rec_id in number, p_action in varchar2, p_remarks in varchar2 default null);
  -- Approved purchase recommendations of one warehouse into one DRAFT Purchase Requisition. Returns req_id.
  function  to_requisition(p_company_id in number, p_rec_ids in varchar2) return number;
  function  to_transfer(p_rec_id in number) return number;
end AFD_INV_RPL;
/
create or replace package body AFD_INV_CNT as
  c_mod constant varchar2(30) := 'INVENTORY';

  function lock_count(p_count_id in number) return AFD_INV_COUNTS%rowtype is
    c AFD_INV_COUNTS%rowtype;
  begin
    select * into c from AFD_INV_COUNTS where count_id = p_count_id for update;
    return c;
  exception when no_data_found then AFD_CORE.fail('Count not found.');
  end;

  procedure hist(c in AFD_INV_COUNTS%rowtype, p_action in varchar2, p_from in varchar2, p_to in varchar2, p_remarks in varchar2 default null) is
  begin
    AFD_CORE.history(c.company_id, 'STOCK_COUNT', c.count_id, c.count_no, p_action, p_from, p_to, p_remarks, c_mod);
  end;

  procedure set_status(c in out nocopy AFD_INV_COUNTS%rowtype, p_status in varchar2, p_action in varchar2, p_remarks in varchar2 default null) is
    l_from varchar2(12) := c.count_status;
  begin
    update AFD_INV_COUNTS set count_status = p_status where count_id = c.count_id;
    c.count_status := p_status;
    hist(c, p_action, l_from, p_status, p_remarks);
  end;

  function start_count(p_company_id in number, p_warehouse_id in number, p_count_type in varchar2,
                       p_location_id in number default null, p_item_id in number default null, p_category_id in number default null,
                       p_mode in varchar2 default null, p_blind in varchar2 default 'N', p_assigned_to in varchar2 default null,
                       p_remarks in varchar2 default null) return number is
    c AFD_INV_COUNTS%rowtype; l_id number; n pls_integer; l_mv number; l_mode varchar2(10);
  begin
    AFD_INV.assert_cap(p_company_id, 'RECEIVER');
    AFD_INV.assert_wh(p_warehouse_id, 'OPERATE');
    if p_count_type not in ('FULL','CYCLE','ITEM','LOCATION') then AFD_CORE.fail('Choose the count type.'); end if;
    if p_count_type = 'LOCATION' and p_location_id is null then AFD_CORE.fail('Choose the location to count.'); end if;
    if p_count_type = 'ITEM' and p_item_id is null then AFD_CORE.fail('Choose the item to count.'); end if;
    if p_count_type = 'CYCLE' and p_location_id is null and p_item_id is null and p_category_id is null then
      AFD_CORE.fail('A cycle count needs a location, an item or a category.');
    end if;
    select count(*) into n from AFD_INV_COUNTS where warehouse_id = p_warehouse_id and count_status in ('IN_PROGRESS','SUBMITTED','RECOUNT')
       and (count_type = 'FULL' or p_count_type = 'FULL');
    if n > 0 then AFD_CORE.fail('A full count of this warehouse is open, or this full count overlaps an open count.'); end if;
    AFD_INV_STOCK.enter;
    begin
      -- Lock every position in scope so the snapshot is consistent with concurrent postings.
      for p in (select distinct b.item_id from AFD_INV_BALANCES b join AFD_ITEMS i on i.item_id = b.item_id
                 where b.warehouse_id = p_warehouse_id and (p_item_id is null or b.item_id = p_item_id)
                   and (p_category_id is null or i.category_id = p_category_id)
                   and (p_location_id is null or b.location_id = p_location_id)
                 order by b.item_id) loop
        AFD_INV_STOCK.lock_iw(p_company_id, p.item_id, p_warehouse_id);
      end loop;
      select nvl(max(movement_id), 0) into l_mv from AFD_INV_LEDGER where company_id = p_company_id;
      l_mode := nvl(p_mode, AFD_INV.settings(p_company_id).count_mode);
      insert into AFD_INV_COUNTS (company_id, count_no, warehouse_id, count_type, count_mode, blind_count, location_id, category_id, item_id,
                                  assigned_to, count_status, snapshot_at, snapshot_movement_id, remarks)
      values (p_company_id, AFD_CORE.next_doc_no(p_company_id, 'STOCK_COUNT'), p_warehouse_id, p_count_type,
              l_mode, nvl(p_blind, 'N'), p_location_id, p_category_id, p_item_id,
              upper(p_assigned_to), 'IN_PROGRESS', systimestamp, l_mv, p_remarks)
      returning count_id into l_id;
      insert into AFD_INV_COUNT_LINES (count_id, company_id, location_id, item_id, batch_id, snapshot_qty, unit_cost)
      select l_id, p_company_id, b.location_id, b.item_id, b.batch_id, sum(b.qty_on_hand), max(w.avg_cost)
        from AFD_INV_BALANCES b join AFD_ITEMS i on i.item_id = b.item_id
        join AFD_STORAGE_LOCATIONS lc on lc.location_id = b.location_id
        join AFD_INV_ITEM_WH w on w.item_id = b.item_id and w.warehouse_id = b.warehouse_id
       where b.warehouse_id = p_warehouse_id and b.stock_status = 'AVAILABLE' and lc.location_role <> 'TRANSIT'
         and (p_item_id is null or b.item_id = p_item_id) and (p_category_id is null or i.category_id = p_category_id)
         and (p_location_id is null or b.location_id = p_location_id)
         and (b.qty_on_hand <> 0 or exists (select 1 from AFD_INV_ITEM_LOCATIONS il where il.item_id = b.item_id and il.location_id = b.location_id))
       group by b.location_id, b.item_id, b.batch_id;
      select * into c from AFD_INV_COUNTS where count_id = l_id;
      hist(c, 'STARTED', null, 'IN_PROGRESS', c.count_type || ' count, ' || lower(c.count_mode) || ' mode');
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
    return l_id;
  end;

  procedure enter_count(p_count_line_id in number, p_qty in number) is
    l AFD_INV_COUNT_LINES%rowtype; c AFD_INV_COUNTS%rowtype;
  begin
    select * into l from AFD_INV_COUNT_LINES where count_line_id = p_count_line_id;
    c := lock_count(l.count_id);
    AFD_INV.assert_cap(c.company_id, 'RECEIVER');
    AFD_INV.assert_wh(c.warehouse_id, 'OPERATE');
    if c.assigned_to is not null and c.assigned_to <> AFD_CORE.app_user and not AFD_INV.has_cap(c.company_id, 'ADMIN') then
      AFD_CORE.fail('This count is assigned to ' || c.assigned_to || '.', -20100);
    end if;
    if p_qty is null or p_qty < 0 then AFD_CORE.fail('Enter the counted quantity (zero or more).'); end if;
    AFD_INV_STOCK.enter;
    begin
      if c.count_status = 'IN_PROGRESS' then
        update AFD_INV_COUNT_LINES set counted_qty = round(p_qty, 6), counted_by = AFD_CORE.app_user, counted_at = systimestamp, line_status = 'COUNTED'
         where count_line_id = l.count_line_id;
      elsif c.count_status = 'RECOUNT' and l.line_status = 'RECOUNT' then
        update AFD_INV_COUNT_LINES set recount_qty = round(p_qty, 6), counted_by = AFD_CORE.app_user, counted_at = systimestamp, line_status = 'FINAL'
         where count_line_id = l.count_line_id;
      else
        AFD_CORE.fail('This count line is not open for counting.');
      end if;
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
  exception when no_data_found then AFD_CORE.fail('Count line not found.');
  end;

  function add_line(p_count_id in number, p_item_id in number, p_location_id in number, p_batch_no in varchar2, p_qty in number) return number is
    c AFD_INV_COUNTS%rowtype := lock_count(p_count_id); l_id number; l_bid number; l_cost number; l_wh number;
  begin
    AFD_INV.assert_cap(c.company_id, 'RECEIVER');
    AFD_INV.assert_wh(c.warehouse_id, 'OPERATE');
    if c.count_status <> 'IN_PROGRESS' then AFD_CORE.fail('Lines can be added only while the count is in progress.'); end if;
    select warehouse_id into l_wh from AFD_STORAGE_LOCATIONS where location_id = p_location_id;
    if l_wh <> c.warehouse_id then AFD_CORE.fail('The location is in another warehouse.', -20100); end if;
    if c.location_id is not null and c.location_id <> p_location_id then AFD_CORE.fail('This count covers another location.'); end if;
    if c.item_id is not null and c.item_id <> p_item_id then AFD_CORE.fail('This count covers another item.'); end if;
    if not AFD_INV.is_stock_item(p_item_id) then AFD_CORE.fail('Only stock items are counted.'); end if;
    if p_batch_no is not null then
      l_bid := AFD_INV.find_batch(c.company_id, p_item_id, p_batch_no);
      if l_bid is null then AFD_CORE.fail('Unknown batch ' || p_batch_no || '. Found stock of a new batch is received with a material receipt.'); end if;
    end if;
    l_cost := AFD_INV.unit_cost(p_item_id, c.warehouse_id);
    AFD_INV_STOCK.enter;
    begin
      insert into AFD_INV_COUNT_LINES (count_id, company_id, location_id, item_id, batch_id, snapshot_qty, counted_qty, unit_cost, counted_by,
                                       counted_at, line_status)
      values (c.count_id, c.company_id, p_location_id, p_item_id, l_bid, 0, round(p_qty, 6), l_cost, AFD_CORE.app_user, systimestamp, 'COUNTED')
      returning count_line_id into l_id;
    exception
      when dup_val_on_index then AFD_INV_STOCK.leave; AFD_CORE.fail('This item, location and batch is already on the count sheet.', -20101);
      when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
    return l_id;
  end;

  procedure submit(p_count_id in number) is
    c AFD_INV_COUNTS%rowtype := lock_count(p_count_id); n pls_integer;
  begin
    AFD_INV.assert_cap(c.company_id, 'RECEIVER');
    AFD_INV.assert_wh(c.warehouse_id, 'OPERATE');
    if c.count_status not in ('IN_PROGRESS','RECOUNT') then AFD_CORE.fail('Only a count in progress can be submitted.'); end if;
    select count(*) into n from AFD_INV_COUNT_LINES where count_id = c.count_id
       and ((c.count_status = 'IN_PROGRESS' and counted_qty is null) or (c.count_status = 'RECOUNT' and line_status = 'RECOUNT'));
    if n > 0 then AFD_CORE.fail(n || ' line(s) are not counted yet. Enter zero for empty locations.'); end if;
    AFD_INV_STOCK.enter;
    begin
      update AFD_INV_COUNT_LINES set line_status = 'FINAL' where count_id = c.count_id and line_status = 'COUNTED';
      set_status(c, 'SUBMITTED', 'SUBMITTED');
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
  end;

  procedure request_recount(p_count_id in number, p_line_ids in varchar2 default null) is
    c AFD_INV_COUNTS%rowtype := lock_count(p_count_id); n pls_integer;
  begin
    AFD_INV.assert_cap(c.company_id, 'ADMIN');
    if c.count_status <> 'SUBMITTED' then AFD_CORE.fail('Only a submitted count can be sent for recount.'); end if;
    AFD_INV_STOCK.enter;
    begin
      update AFD_INV_COUNT_LINES set line_status = 'RECOUNT', recount_qty = null
       where count_id = c.count_id
         and ((p_line_ids is null and nvl(counted_qty, 0) <> snapshot_qty)
              or count_line_id in (select to_number(column_value) from table(apex_string.split(p_line_ids, ','))));
      n := sql%rowcount;
      if n = 0 then AFD_CORE.fail('No lines selected for recount (no variances).'); end if;
      set_status(c, 'RECOUNT', 'RECOUNT_REQUESTED', n || ' line(s)');
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
  end;

  function post_count(p_count_id in number) return number is
    c AFD_INV_COUNTS%rowtype := lock_count(p_count_id); l_doc number; l_no number := 0; l_var number; l_cur number; n pls_integer := 0;
    l_final number; l_ser varchar2(4000); it AFD_ITEMS%rowtype;
  begin
    AFD_INV.assert_cap(c.company_id, 'RECEIVER');
    AFD_INV.assert_wh(c.warehouse_id, 'OPERATE');
    if c.adjustment_doc_id is not null then
      select count(*) into n from AFD_INV_DOCS where doc_id = c.adjustment_doc_id and doc_status <> 'CANCELLED';
      if n > 0 then AFD_CORE.fail('The variance of this count was already created (' || c.adjustment_doc_id || ').', -20101); end if;
    end if;
    if c.count_status <> 'SUBMITTED' then AFD_CORE.fail('Submit the count before posting its variance.'); end if;
    AFD_INV_STOCK.enter;
    begin
      insert into AFD_INV_DOCS (company_id, doc_type, doc_date, warehouse_id, source_module, source_doc_type, source_doc_id, source_doc_no,
                                remarks, requested_by)
      values (c.company_id, 'COUNT_ADJUSTMENT', trunc(sysdate), c.warehouse_id, 'INVENTORY', 'STOCK_COUNT', c.count_id, c.count_no,
              'Variance of count ' || c.count_no, AFD_CORE.app_user)
      returning doc_id into l_doc;
      for l in (select * from AFD_INV_COUNT_LINES where count_id = c.count_id order by location_id, item_id) loop
        l_final := nvl(l.recount_qty, l.counted_qty);
        if c.count_mode = 'FREEZE' then
          l_var := l_final - l.snapshot_qty;
        else
          -- SNAPSHOT: variance against the snapshot, applied to the current quantity.
          l_var := l_final - l.snapshot_qty;
          select nvl(sum(qty_on_hand), 0) into l_cur from AFD_INV_BALANCES
           where location_id = l.location_id and item_id = l.item_id and batch_key = nvl(l.batch_id, 0) and stock_status = 'AVAILABLE';
          if l_cur + l_var < 0 then l_var := -l_cur; end if;
        end if;
        continue when l_var = 0;
        select * into it from AFD_ITEMS where item_id = l.item_id;
        l_ser := null;
        if it.serial_tracked = 'Y' and l_var < 0 then
          -- Missing serials: the highest serial numbers in the location (the counter confirms them on the document).
          select listagg(serial_no, chr(10)) within group (order by serial_no) into l_ser from (
            select serial_no from AFD_INV_SERIALS where item_id = l.item_id and location_id = l.location_id and serial_status = 'IN_STOCK'
               and stock_status = 'AVAILABLE' and decode(batch_id, l.batch_id, 1) = 1 order by serial_no desc fetch first -l_var rows only);
        end if;
        l_no := l_no + 10; n := n + 1;
        insert into AFD_INV_DOC_LINES (doc_id, company_id, line_no, item_id, unit_id, quantity, from_location_id, to_location_id, batch_id,
                                       batch_no, unit_cost, counted_qty, serial_numbers, reason)
        values (l_doc, c.company_id, l_no, l.item_id, it.base_unit_id, l_var, case when l_var < 0 then l.location_id end,
                case when l_var > 0 then l.location_id end, l.batch_id, (select batch_no from AFD_INV_BATCHES where batch_id = l.batch_id),
                case when l_var > 0 then l.unit_cost end, l_final, l_ser, 'Count ' || c.count_no || ': snapshot ' || l.snapshot_qty || ', counted ' || l_final);
      end loop;
      update AFD_INV_COUNTS set adjustment_doc_id = l_doc where count_id = c.count_id;
      if n = 0 then
        update AFD_INV_DOCS set doc_status = 'CANCELLED', remarks = remarks || ' (no variance)' where doc_id = l_doc;
        set_status(c, 'POSTED', 'POSTED', 'No variance');
      else
        -- The count stays SUBMITTED (stock frozen) until its adjustment is posted; see after_adjustment below.
        hist(c, 'VARIANCE_CREATED', null, null, n || ' variance line(s)');
      end if;
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
    if n > 0 then
      begin
        AFD_INV_DOC.submit(l_doc);
        declare l_status varchar2(20);
        begin
          select doc_status into l_status from AFD_INV_DOCS where doc_id = l_doc;
          if l_status = 'APPROVED' then AFD_INV_DOC.post(l_doc); end if;
        end;
      end;
    end if;
    return l_doc;
  end;

  procedure cancel_count(p_count_id in number, p_reason in varchar2) is
    c AFD_INV_COUNTS%rowtype := lock_count(p_count_id); l_st varchar2(20);
  begin
    AFD_INV.assert_cap(c.company_id, 'RECEIVER');
    AFD_INV.assert_wh(c.warehouse_id, 'OPERATE');
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for cancelling the count.'); end if;
    if c.count_status in ('POSTED','CANCELLED') then AFD_CORE.fail('The count is already ' || lower(c.count_status) || '.'); end if;
    if c.adjustment_doc_id is not null then
      select doc_status into l_st from AFD_INV_DOCS where doc_id = c.adjustment_doc_id;
      if l_st not in ('CANCELLED','REJECTED','DRAFT') then
        AFD_CORE.fail('The count variance document is ' || lower(l_st) || '; reject or cancel it first.');
      end if;
      if l_st <> 'CANCELLED' then AFD_INV_DOC.cancel(c.adjustment_doc_id, p_reason); end if;
    end if;
    AFD_INV_STOCK.enter;
    begin
      set_status(c, 'CANCELLED', 'CANCELLED', p_reason);
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
  end;
end AFD_INV_CNT;
/
create or replace package body AFD_INV_RPL as
  c_mod constant varchar2(30) := 'INVENTORY';

  function calculate(p_company_id in number, p_warehouse_id in number default null) return number is
    n pls_integer := 0; l_level varchar2(12); l_type varchar2(10); l_qty number; l_src number;
  begin
    AFD_INV.assert_cap(p_company_id, 'VIEWER');
    if p_warehouse_id is not null then AFD_INV.assert_wh(p_warehouse_id, 'VIEW'); end if;
    AFD_INV_STOCK.enter;
    begin
      update AFD_INV_REPLENISHMENT set rec_status = 'SUPERSEDED'
       where company_id = p_company_id and rec_status = 'NEW' and (p_warehouse_id is null or warehouse_id = p_warehouse_id);
      for r in (select * from AFD_INV_REORDER_V v
                 where v.company_id = p_company_id and (p_warehouse_id is null or v.warehouse_id = p_warehouse_id)
                   and v.alert_level <> 'OK'
                   and not exists (select 1 from AFD_INV_REPLENISHMENT x where x.item_id = v.item_id and x.warehouse_id = v.warehouse_id
                                      and x.rec_status = 'APPROVED')
                 order by v.warehouse_id, v.item_id) loop
        l_level := r.alert_level;
        l_type := case when l_level = 'OVERSTOCK' then 'OVERSTOCK' else 'PURCHASE' end;
        l_qty := r.suggested_qty;
        l_src := null;
        if l_type = 'PURCHASE' then
          -- Prefer a transfer from another warehouse of the company holding free stock above its own maximum/reorder level.
          select max(warehouse_id) keep (dense_rank first order by surplus desc) into l_src from (
            select w.warehouse_id, AFD_INV.free_qty(w.item_id, w.warehouse_id)
                   - greatest(nvl(i.max_stock_qty, 0), nvl(i.reorder_level, 0) + nvl(i.safety_stock_qty, 0)) surplus
              from AFD_INV_ITEM_WH w join AFD_ITEMS i on i.item_id = w.item_id
             where w.item_id = r.item_id and w.warehouse_id <> r.warehouse_id and w.company_id = p_company_id)
           where surplus >= l_qty;
          if l_src is not null then l_type := 'TRANSFER'; end if;
        end if;
        insert into AFD_INV_REPLENISHMENT (company_id, item_id, warehouse_id, rec_type, alert_level, available_qty, on_order_qty, in_transit_qty,
                                           reserved_qty, reorder_level, safety_stock_qty, max_stock_qty, suggested_qty, source_warehouse_id)
        values (p_company_id, r.item_id, r.warehouse_id, l_type, l_level, r.free_qty, r.on_order_qty, r.in_transit_qty, r.reserved_qty,
                r.reorder_level, r.safety_stock_qty, r.max_stock_qty, l_qty, l_src);
        n := n + 1;
      end loop;
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
    if n > 0 then
      AFD_CORE.notify(p_company_id, 'INVENTORY', 'Replenishment: ' || n || ' recommendation(s)',
                      'Low, out-of-stock or overstock items were found. Review them on the replenishment page.', p_capability => 'RECEIVER');
    end if;
    return n;
  end;

  procedure decide(p_rec_id in number, p_action in varchar2, p_remarks in varchar2 default null) is
    r AFD_INV_REPLENISHMENT%rowtype;
  begin
    select * into r from AFD_INV_REPLENISHMENT where rec_id = p_rec_id for update;
    AFD_INV.assert_cap(r.company_id, case when p_action = 'APPROVE' then 'APPROVER' else 'RECEIVER' end);
    AFD_INV.assert_wh(r.warehouse_id, 'VIEW');
    if r.rec_status <> 'NEW' then AFD_CORE.fail('Only new recommendations can be decided.'); end if;
    if p_action not in ('APPROVE','REJECT','DISMISS') then AFD_CORE.fail('Unknown action.'); end if;
    if p_action = 'APPROVE' and r.rec_type = 'OVERSTOCK' then AFD_CORE.fail('Overstock alerts are dismissed, not approved.'); end if;
    AFD_INV_STOCK.enter;
    begin
      update AFD_INV_REPLENISHMENT set rec_status = case p_action when 'APPROVE' then 'APPROVED' when 'REJECT' then 'REJECTED' else 'DISMISSED' end,
             decided_by = AFD_CORE.app_user, decided_at = systimestamp, remarks = p_remarks
       where rec_id = r.rec_id;
      AFD_CORE.history(r.company_id, 'REPLENISHMENT', r.rec_id, null, p_action, r.rec_status, null, p_remarks, c_mod);
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
  exception when no_data_found then AFD_CORE.fail('Recommendation not found.');
  end;

  function to_requisition(p_company_id in number, p_rec_ids in varchar2) return number is
    l_req number; l_no number := 0; l_wh number; l_cur varchar2(3); it AFD_ITEMS%rowtype; n pls_integer := 0; l_unit number; l_qty number;
  begin
    AFD_INV.assert_cap(p_company_id, 'RECEIVER');
    AFD_CORE.assert_access(p_company_id, 'REQUESTER', 'PURCHASE');   -- the requisition is a Purchase document of this user
    l_cur := AFD_CORE.base_currency(p_company_id);
    for r in (select * from AFD_INV_REPLENISHMENT
               where company_id = p_company_id and rec_id in (select to_number(column_value) from table(apex_string.split(p_rec_ids, ',')))
               order by warehouse_id, item_id for update) loop
      if r.rec_status <> 'APPROVED' or r.rec_type <> 'PURCHASE' then
        AFD_CORE.fail('Only approved purchase recommendations become requisitions.');
      end if;
      if l_wh is not null and l_wh <> r.warehouse_id then AFD_CORE.fail('Choose recommendations of one warehouse.'); end if;
      l_wh := r.warehouse_id;
      select * into it from AFD_ITEMS where item_id = r.item_id;
      if l_req is null then
        insert into AFD_PUR_REQUISITIONS (company_id, requester, purpose, priority, currency_code, need_by_date)
        values (p_company_id, AFD_CORE.app_user, 'Stock replenishment for ' || AFD_INV.wh_label(r.warehouse_id) || ' (Inventory recommendation)',
                case when r.alert_level = 'OUT_OF_STOCK' then 'HIGH' else 'NORMAL' end, l_cur, trunc(sysdate) + nvl(it.lead_time_days, 7))
        returning req_id into l_req;
      end if;
      l_unit := nvl(it.purchase_unit_id, it.base_unit_id);
      l_qty := case when l_unit = it.base_unit_id then r.suggested_qty
                    else ceil(AFD_CORE.convert_qty(p_company_id, it.item_id, it.base_unit_id, l_unit, r.suggested_qty) * 1000000) / 1000000 end;
      l_no := l_no + 1;
      insert into AFD_PUR_REQ_LINES (req_id, company_id, line_no, item_id, description, unit_id, quantity, est_unit_price, need_by_date, warehouse_id)
      values (l_req, p_company_id, l_no, it.item_id, it.item_name, l_unit, l_qty,
              round(AFD_INV.unit_cost(it.item_id, r.warehouse_id) * case when l_unit = it.base_unit_id then 1
                    else r.suggested_qty / nullif(l_qty, 0) end, 6),
              trunc(sysdate) + nvl(it.lead_time_days, 7), r.warehouse_id);
      AFD_INV_STOCK.enter;
      begin
        update AFD_INV_REPLENISHMENT set rec_status = 'CONVERTED', req_id = l_req where rec_id = r.rec_id;
      exception when others then AFD_INV_STOCK.leave; raise;
      end;
      AFD_INV_STOCK.leave;
      n := n + 1;
    end loop;
    if n = 0 then AFD_CORE.fail('Choose approved purchase recommendations.'); end if;
    AFD_PUR.req_recalc(l_req);
    AFD_CORE.history(p_company_id, 'REPLENISHMENT', l_req, null, 'REQUISITION_DRAFTED', null, 'DRAFT',
                     n || ' recommendation(s) into a draft Purchase Requisition', c_mod);
    return l_req;
  end;

  function to_transfer(p_rec_id in number) return number is
    r AFD_INV_REPLENISHMENT%rowtype; l_doc number; l_line number; it AFD_ITEMS%rowtype;
  begin
    select * into r from AFD_INV_REPLENISHMENT where rec_id = p_rec_id for update;
    if r.rec_status <> 'APPROVED' or r.rec_type <> 'TRANSFER' or r.source_warehouse_id is null then
      AFD_CORE.fail('Only approved transfer recommendations become transfers.');
    end if;
    select * into it from AFD_ITEMS where item_id = r.item_id;
    l_doc := AFD_INV_DOC.create_doc(r.company_id, 'STOCK_TRANSFER', r.source_warehouse_id, r.warehouse_id, trunc(sysdate), 'REPLENISHMENT',
                                    null, 'Replenishment of ' || AFD_INV.wh_label(r.warehouse_id));
    l_line := AFD_INV_DOC.add_line(l_doc, r.item_id, r.suggested_qty, it.base_unit_id);
    AFD_INV_STOCK.enter;
    begin
      update AFD_INV_REPLENISHMENT set rec_status = 'CONVERTED', transfer_doc_id = l_doc where rec_id = r.rec_id;
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
    return l_doc;
  exception when no_data_found then AFD_CORE.fail('Recommendation not found.');
  end;
end AFD_INV_RPL;
/
