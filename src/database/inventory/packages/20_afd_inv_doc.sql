-- Al Fattah ERP — Inventory documents: header-and-line workflows for every stock transaction.
-- Lifecycle: DRAFT -> (submit) SUBMITTED -> APPROVED | REJECTED -> (post) POSTED; transfers: APPROVED -> DISPATCHED
-- -> PARTIALLY_RECEIVED -> RECEIVED. Documents that need no approval go from DRAFT to APPROVED on submit (or straight
-- to POSTED when posted from DRAFT). Posted documents are never edited or deleted: STOCK_REVERSAL documents post
-- compensating movements. Every posting is atomic (one transaction) and idempotent (unique ledger posting keys).
create or replace package AFD_INV_DOC authid definer as
  function  create_doc(p_company_id in number, p_doc_type in varchar2, p_warehouse_id in number,
                       p_to_warehouse_id in number default null, p_doc_date in date default trunc(sysdate),
                       p_purpose in varchar2 default null, p_reference in varchar2 default null,
                       p_remarks in varchar2 default null, p_reason_code in varchar2 default null) return number;
  function  add_line(p_doc_id in number, p_item_id in number, p_quantity in number, p_unit_id in number default null,
                     p_from_location_id in number default null, p_to_location_id in number default null,
                     p_batch_no in varchar2 default null, p_unit_cost in number default null,
                     p_expiry_date in date default null, p_mfg_date in date default null, p_serials in varchar2 default null,
                     p_from_status in varchar2 default null, p_to_status in varchar2 default null,
                     p_to_batch_no in varchar2 default null, p_reservation_id in number default null,
                     p_reason in varchar2 default null, p_line_value in number default null) return number;
  -- Capability needed to create, change and post a document type (used by forms through the row triggers too).
  function  capability_for(p_doc_type in varchar2) return varchar2;
  procedure assert_edit(p_doc_id in number);
  -- Null when the document can be posted, otherwise the first problem found.
  function  check_doc(p_doc_id in number) return varchar2;
  function  estimated_value(p_doc_id in number) return number;
  procedure submit(p_doc_id in number, p_row_version in number default null, p_request_key in varchar2 default null);
  procedure approval_decide(p_task_id in number, p_action in varchar2, p_comments in varchar2, p_request_key in varchar2 default null);
  procedure post(p_doc_id in number, p_request_key in varchar2 default null);
  procedure receive_transfer(p_doc_id in number, p_line_id in number default null, p_qty in number default null,
                             p_to_location_id in number default null, p_request_key in varchar2 default null);
  procedure cancel(p_doc_id in number, p_reason in varchar2);
  procedure reopen(p_doc_id in number);
  function  reverse(p_doc_id in number, p_reason in varchar2, p_request_key in varchar2 default null) return number;
  procedure fill_expired(p_doc_id in number);
  function  putaway_from(p_doc_id in number) return number;
  function  pick_reservation(p_reservation_id in number, p_request_key in varchar2 default null) return number;
  function  issue_reservation(p_reservation_id in number, p_qty in number default null, p_reference in varchar2 default null,
                              p_request_key in varchar2 default null) return number;
  -- Posting on behalf of the Purchase integration and counts, which have done their own authorization.
  procedure post_system(p_doc_id in number) accessible by (package AFD_INV_PUR, package AFD_INV_CNT);
  procedure reverse_system(p_doc_id in number, p_reason in varchar2) accessible by (package AFD_INV_PUR);
end AFD_INV_DOC;
/
create or replace package body AFD_INV_DOC as
  c_mod constant varchar2(30) := 'INVENTORY';
  -- True while posting on behalf of an already-authorised process (Purchase integration, reservation dispatch).
  g_system boolean := false;

  function lock_doc(p_doc_id in number) return AFD_INV_DOCS%rowtype is
    d AFD_INV_DOCS%rowtype;
  begin
    select * into d from AFD_INV_DOCS where doc_id = p_doc_id for update;
    return d;
  exception when no_data_found then AFD_CORE.fail('Inventory document not found.');
  end;

  function capability_for(p_doc_type in varchar2) return varchar2 is
  begin
    return case
             when p_doc_type in ('OPENING_STOCK','COST_ADJUSTMENT') then 'ADMIN'
             when p_doc_type = 'QUALITY_RELEASE' then 'INSPECTOR'
             else 'RECEIVER' end;
  end;

  procedure assert_doc_cap(d in AFD_INV_DOCS%rowtype, p_for_post in boolean) is
  begin
    if d.doc_type in ('MATERIAL_ISSUE','MATERIAL_RETURN') and not p_for_post then
      AFD_INV.assert_any(d.company_id, 'RECEIVER,REQUESTER');
    else
      AFD_INV.assert_cap(d.company_id, capability_for(d.doc_type));
    end if;
    AFD_INV.assert_wh(d.warehouse_id, case when p_for_post then 'OPERATE' else 'VIEW' end);
  end;

  procedure assert_edit(p_doc_id in number) is
    d AFD_INV_DOCS%rowtype;
  begin
    select * into d from AFD_INV_DOCS where doc_id = p_doc_id;
    assert_doc_cap(d, false);
    if d.doc_status not in ('DRAFT','REJECTED') then
      AFD_CORE.fail('Only draft or rejected documents can be changed.');
    end if;
  end;

  procedure hist(d in AFD_INV_DOCS%rowtype, p_action in varchar2, p_from in varchar2, p_to in varchar2, p_remarks in varchar2 default null) is
  begin
    AFD_CORE.history(d.company_id, d.doc_type, d.doc_id, d.doc_no, p_action, p_from, p_to, p_remarks, c_mod);
  end;

  procedure set_status(d in out nocopy AFD_INV_DOCS%rowtype, p_status in varchar2, p_action in varchar2, p_remarks in varchar2 default null) is
    l_from varchar2(20) := d.doc_status;
  begin
    update AFD_INV_DOCS set doc_status = p_status,
           posted_at = case when p_status in ('POSTED','DISPATCHED') then systimestamp else posted_at end,
           posted_by = case when p_status in ('POSTED','DISPATCHED') then AFD_CORE.app_user else posted_by end
     where doc_id = d.doc_id;
    d.doc_status := p_status;
    hist(d, p_action, l_from, p_status, p_remarks);
  end;

  ---------------------------------------------------------------- creation
  function create_doc(p_company_id in number, p_doc_type in varchar2, p_warehouse_id in number,
                      p_to_warehouse_id in number default null, p_doc_date in date default trunc(sysdate),
                      p_purpose in varchar2 default null, p_reference in varchar2 default null,
                      p_remarks in varchar2 default null, p_reason_code in varchar2 default null) return number is
    d AFD_INV_DOCS%rowtype; l_id number;
  begin
    d.company_id := p_company_id; d.doc_type := p_doc_type; d.warehouse_id := p_warehouse_id;
    assert_doc_cap(d, false);
    AFD_INV.ensure_settings(p_company_id);
    AFD_INV_STOCK.enter;
    begin
      insert into AFD_INV_DOCS (company_id, doc_type, doc_date, warehouse_id, to_warehouse_id, purpose, reference_no, remarks,
                                reason_code, requested_by)
      values (p_company_id, p_doc_type, nvl(p_doc_date, trunc(sysdate)), p_warehouse_id, p_to_warehouse_id, p_purpose, p_reference,
              p_remarks, p_reason_code, AFD_CORE.app_user)
      returning doc_id into l_id;
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
    return l_id;
  end;

  function add_line(p_doc_id in number, p_item_id in number, p_quantity in number, p_unit_id in number default null,
                    p_from_location_id in number default null, p_to_location_id in number default null,
                    p_batch_no in varchar2 default null, p_unit_cost in number default null,
                    p_expiry_date in date default null, p_mfg_date in date default null, p_serials in varchar2 default null,
                    p_from_status in varchar2 default null, p_to_status in varchar2 default null,
                    p_to_batch_no in varchar2 default null, p_reservation_id in number default null,
                    p_reason in varchar2 default null, p_line_value in number default null) return number is
    d AFD_INV_DOCS%rowtype := lock_doc(p_doc_id); l_id number; l_no number; l_unit number;
  begin
    assert_edit(p_doc_id);
    select nvl(max(line_no), 0) + 10 into l_no from AFD_INV_DOC_LINES where doc_id = p_doc_id;
    select nvl(p_unit_id, base_unit_id) into l_unit from AFD_ITEMS where item_id = p_item_id and company_id = d.company_id;
    AFD_INV_STOCK.enter;
    begin
      insert into AFD_INV_DOC_LINES (doc_id, company_id, line_no, item_id, unit_id, quantity, from_location_id, to_location_id, batch_no,
                                     unit_cost, expiry_date, mfg_date, serial_numbers, from_status, to_status, to_batch_no,
                                     reservation_id, reason, line_value)
      values (p_doc_id, d.company_id, l_no, p_item_id, l_unit, p_quantity, p_from_location_id, p_to_location_id, trim(p_batch_no),
              p_unit_cost, p_expiry_date, p_mfg_date, p_serials, p_from_status, p_to_status, trim(p_to_batch_no),
              p_reservation_id, p_reason, p_line_value)
      returning line_id into l_id;
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
    return l_id;
  exception when no_data_found then AFD_CORE.fail('The item does not belong to the document''s company.', -20100);
  end;

  ---------------------------------------------------------------- validation
  function is_inbound(p_type in varchar2) return boolean is
  begin
    return p_type in ('OPENING_STOCK','MATERIAL_RECEIPT','INV_GOODS_RECEIPT','MATERIAL_RETURN');
  end;

  function needs_approval(d in AFD_INV_DOCS%rowtype, p_value in number) return boolean is
    s AFD_INV_SETTINGS%rowtype := AFD_INV.settings(d.company_id); l varchar2(1);
  begin
    l := case d.doc_type
           when 'OPENING_STOCK' then s.appr_opening
           when 'MATERIAL_ISSUE' then s.appr_issue
           when 'STOCK_TRANSFER' then s.appr_transfer
           when 'STOCK_ADJUSTMENT' then s.appr_adjustment
           when 'COST_ADJUSTMENT' then s.appr_adjustment
           when 'STOCK_RECLASSIFICATION' then s.appr_adjustment
           when 'STOCK_WRITE_OFF' then s.appr_write_off
           when 'COUNT_ADJUSTMENT' then s.appr_count_variance
           when 'STOCK_REVERSAL' then s.appr_reversal
           else 'N' end;
    return l = 'Y' or (s.high_value_threshold is not null and abs(p_value) >= s.high_value_threshold
                       and d.doc_type not in ('INV_GOODS_RECEIPT','QUALITY_RELEASE','SUPPLIER_RETURN'));
  end;

  function estimated_value(p_doc_id in number) return number is
    l number := 0; d AFD_INV_DOCS%rowtype;
  begin
    select * into d from AFD_INV_DOCS where doc_id = p_doc_id;
    if d.doc_type = 'STOCK_REVERSAL' then
      select nvl(sum(abs(value_base)), 0) into l from AFD_INV_LEDGER where doc_id = d.reversal_of_doc_id and qty_base > 0;
      return round(l, 4);
    end if;
    for x in (select * from AFD_INV_DOC_LINES where doc_id = p_doc_id) loop
      -- unit_cost on a line is per document unit; the average cost is per base unit.
      l := l + case when d.doc_type = 'COST_ADJUSTMENT' then abs(nvl(x.line_value, 0))
                    when x.unit_cost is not null then abs(x.quantity) * x.unit_cost
                    else abs(nvl(x.qty_base, AFD_INV.to_base(d.company_id, x.item_id, x.unit_id, x.quantity)))
                         * AFD_INV.unit_cost(x.item_id, d.warehouse_id) end;
    end loop;
    return round(l, 4);
  end;

  function check_doc(p_doc_id in number) return varchar2 is
    d AFD_INV_DOCS%rowtype; s AFD_INV_SETTINGS%rowtype; n pls_integer := 0; it AFD_ITEMS%rowtype; l_loc number;
    l_ops varchar2(12); l_cnt number; l_bid number; l_fy varchar2(20); l_q number;
  begin
    select * into d from AFD_INV_DOCS where doc_id = p_doc_id;
    s := AFD_INV.settings(d.company_id);
    if d.warehouse_id is null then return 'Choose the warehouse.'; end if;
    select operating_status into l_ops from AFD_WAREHOUSES where warehouse_id = d.warehouse_id;
    if l_ops = 'CLOSED' then return 'Warehouse ' || AFD_INV.wh_label(d.warehouse_id) || ' is closed.'; end if;
    if d.doc_date > trunc(sysdate) then return 'The document date cannot be in the future.'; end if;
    if d.doc_date < trunc(sysdate) - s.backdate_days and d.doc_type not in ('STOCK_REVERSAL','INV_GOODS_RECEIPT','QUALITY_RELEASE','SUPPLIER_RETURN') then
      return 'The document date is more than ' || s.backdate_days || ' day(s) in the past (company back-dating policy).';
    end if;
    select max(status) into l_fy from AFD_CFG_FINANCIAL_YEARS
     where company_id = d.company_id and d.doc_date between start_date and end_date;
    if l_fy = 'CLOSED' then return 'The financial year of ' || to_char(d.doc_date, 'YYYY-MM-DD') || ' is closed.'; end if;
    if d.doc_type = 'STOCK_TRANSFER' then
      if d.to_warehouse_id is null then return 'Choose the destination warehouse.'; end if;
      if d.to_warehouse_id = d.warehouse_id then return 'Source and destination are the same warehouse; use an internal move.'; end if;
      if AFD_INV.location_for_role(d.to_warehouse_id, 'TRANSIT') is null then
        return 'Destination warehouse ' || AFD_INV.wh_label(d.to_warehouse_id) || ' has no transit area (Inventory > Warehouses > Prepare).';
      end if;
    end if;
    if d.doc_type = 'STOCK_REVERSAL' then return null; end if;
    for l in (select * from AFD_INV_DOC_LINES where doc_id = p_doc_id order by line_no) loop
      n := n + 1;
      select * into it from AFD_ITEMS where item_id = l.item_id;
      if it.item_type <> 'STOCK' then return 'Line ' || l.line_no || ': ' || it.item_code || ' is not a stock item.'; end if;
      if it.status = 'BLOCKED' then return 'Line ' || l.line_no || ': item ' || it.item_code || ' is blocked.'; end if;
      l_q := nvl(l.qty_base, AFD_INV.to_base(d.company_id, l.item_id, l.unit_id, l.quantity));
      if l.quantity < 0 and d.doc_type not in ('STOCK_ADJUSTMENT','COUNT_ADJUSTMENT','COST_ADJUSTMENT') then
        return 'Line ' || l.line_no || ': quantities must be positive.';
      end if;
      if d.doc_type = 'COST_ADJUSTMENT' and nvl(l.line_value, 0) = 0 then
        return 'Line ' || l.line_no || ': enter the value change.';
      end if;
      if (is_inbound(d.doc_type) or (d.doc_type in ('STOCK_ADJUSTMENT','COUNT_ADJUSTMENT') and l.quantity > 0)) then
        l_loc := coalesce(l.to_location_id, case when d.doc_type = 'INV_GOODS_RECEIPT' then AFD_INV.location_for_role(d.warehouse_id, 'RECEIVING') end,
                          AFD_INV.default_location(l.item_id, d.warehouse_id));
        if l_loc is null then return 'Line ' || l.line_no || ': choose a receiving location (the warehouse has none).'; end if;
        if d.doc_type in ('OPENING_STOCK','MATERIAL_RECEIPT') and l.unit_cost is null then
          return 'Line ' || l.line_no || ': enter the unit cost.';
        end if;
        if it.lot_controlled = 'Y' and l.batch_id is null and l.batch_no is null then
          return 'Line ' || l.line_no || ': ' || it.item_code || ' is batch-tracked; enter the batch number.';
        end if;
        if it.lot_controlled = 'Y' and it.expiry_tracked = 'Y' and l.expiry_date is null and it.shelf_life_days is null
           and AFD_INV.find_batch(d.company_id, l.item_id, l.batch_no) is null and l.batch_id is null then
          return 'Line ' || l.line_no || ': enter the expiry date of new batch ' || l.batch_no || '.';
        end if;
      end if;
      if it.lot_controlled = 'N' and (l.batch_no is not null or l.batch_id is not null) then
        return 'Line ' || l.line_no || ': ' || it.item_code || ' is not batch-tracked; remove the batch.';
      end if;
      if it.serial_tracked = 'Y' and d.doc_type not in ('COST_ADJUSTMENT') then
        if l_q <> trunc(l_q) then return 'Line ' || l.line_no || ': serial-tracked items need whole quantities.'; end if;
        select count(*) into l_cnt from table(apex_string.split(replace(replace(l.serial_numbers, chr(13), ''), ',', chr(10)), chr(10)))
         where trim(column_value) is not null;
        if l_cnt <> abs(l_q) then
          return 'Line ' || l.line_no || ': ' || abs(l_q) || ' serial number(s) needed for ' || it.item_code || ', ' || l_cnt || ' entered.';
        end if;
      elsif it.serial_tracked = 'N' and l.serial_numbers is not null then
        return 'Line ' || l.line_no || ': ' || it.item_code || ' is not serial-tracked; remove the serial numbers.';
      end if;
      if d.doc_type in ('INTERNAL_MOVE') and l.to_location_id is null then return 'Line ' || l.line_no || ': choose the destination location.'; end if;
      if d.doc_type = 'STOCK_RECLASSIFICATION' and l.to_status is null and l.to_batch_no is null then
        return 'Line ' || l.line_no || ': choose the new stock status or batch.';
      end if;
      if d.doc_type = 'QUALITY_RELEASE' and nvl(l.to_status, 'x') not in ('AVAILABLE','REJECTED','BLOCKED','DAMAGED') then
        return 'Line ' || l.line_no || ': choose the quality decision (available, rejected, blocked or damaged).';
      end if;
    end loop;
    if n = 0 then return 'Add at least one line.'; end if;
    return null;
  end;

  ---------------------------------------------------------------- posting
  -- p_src_batch: when a new batch is split from an existing one (reclassification), it inherits its dates.
  function batch_for(d in AFD_INV_DOCS%rowtype, l in AFD_INV_DOC_LINES%rowtype, p_create in boolean, p_no in varchar2 default null,
                     p_src_batch in number default null) return number is
    it AFD_ITEMS%rowtype; l_id number; l_no varchar2(60) := trim(nvl(p_no, l.batch_no)); l_exp date; l_mfg date := l.mfg_date;
  begin
    select * into it from AFD_ITEMS where item_id = l.item_id;
    if it.lot_controlled = 'N' then return null; end if;
    if p_no is null and l.batch_id is not null then return l.batch_id; end if;
    if l_no is null then return null; end if;   -- outbound without batch: picked automatically
    l_id := AFD_INV.find_batch(d.company_id, l.item_id, l_no);
    if l_id is null and p_create then
      l_exp := l.expiry_date;
      if l_exp is null and p_src_batch is not null then
        select expiry_date, nvl(l_mfg, mfg_date) into l_exp, l_mfg from AFD_INV_BATCHES where batch_id = p_src_batch;
      end if;
      if l_exp is null and it.shelf_life_days is not null then l_exp := nvl(l_mfg, d.doc_date) + it.shelf_life_days; end if;
      if l_exp is null and it.expiry_tracked = 'Y' then AFD_CORE.fail('Enter the expiry date of new batch ' || l_no || '.'); end if;
      insert into AFD_INV_BATCHES (company_id, item_id, batch_no, supplier_batch_no, supplier_id, mfg_date, receipt_date, expiry_date,
                                   source_doc_type, source_doc_no)
      values (d.company_id, l.item_id, l_no, l.supplier_batch_no, d.supplier_id, l_mfg, d.doc_date, l_exp, d.doc_type, d.doc_no)
      returning batch_id into l_id;
    elsif l_id is null then
      AFD_CORE.fail('Batch ' || l_no || ' of ' || it.item_code || ' does not exist.');
    end if;
    return l_id;
  end;

  procedure lock_pairs(d in AFD_INV_DOCS%rowtype) is
  begin
    for p in (select distinct item_id, wh from (
                select l.item_id, d.warehouse_id wh from AFD_INV_DOC_LINES l where l.doc_id = d.doc_id
                union all
                select l.item_id, d.to_warehouse_id from AFD_INV_DOC_LINES l where l.doc_id = d.doc_id and d.to_warehouse_id is not null
                union all
                select item_id, warehouse_id from AFD_INV_LEDGER where doc_id = d.reversal_of_doc_id and d.doc_type = 'STOCK_REVERSAL')
               where wh is not null
               order by item_id, wh) loop
      AFD_INV_STOCK.lock_iw(d.company_id, p.item_id, p.wh);
    end loop;
  end;

  function new_mv(d in AFD_INV_DOCS%rowtype, l in AFD_INV_DOC_LINES%rowtype, p_step in varchar2, p_seq in pls_integer) return AFD_INV_STOCK.t_mv is
    m AFD_INV_STOCK.t_mv;
  begin
    m.company_id := d.company_id; m.branch_id := d.branch_id; m.warehouse_id := d.warehouse_id;
    m.item_id := l.item_id; m.unit_id := l.unit_id; m.doc_qty := l.quantity;
    m.doc_type := d.doc_type; m.doc_id := d.doc_id; m.doc_no := d.doc_no; m.doc_line_id := l.line_id;
    m.source_module := d.source_module; m.source_doc_type := d.source_doc_type; m.source_doc_id := d.source_doc_id;
    m.source_line_id := l.source_line_id; m.posting_date := d.doc_date; m.reservation_id := l.reservation_id;
    m.posting_key := d.doc_type || ':' || d.doc_id || ':' || l.line_id || ':' || p_step || ':' || p_seq;
    m.value_mode := 'COST'; m.allow_frozen := case when d.doc_type = 'COUNT_ADJUSTMENT' then 'Y' else 'N' end;
    m.allow_expired := case when d.doc_type in ('EXPIRY_MOVEMENT','STOCK_WRITE_OFF','SUPPLIER_RETURN','DAMAGE_MOVEMENT') then 'Y' else 'N' end;
    return m;
  end;

  -- Outbound selection: explicit serials define their own locations/batches; otherwise location/batch as given or
  -- picked automatically (FEFO/FIFO).
  function out_picks(d in AFD_INV_DOCS%rowtype, l in AFD_INV_DOC_LINES%rowtype, p_qty in number, p_status in varchar2,
                     p_wh in number) return AFD_INV_STOCK.t_picks is
    p AFD_INV_STOCK.t_picks; it AFD_ITEMS%rowtype; l_ids AFD_INV_STOCK.t_ids; n pls_integer := 0; l_bid number;
  begin
    select * into it from AFD_ITEMS where item_id = l.item_id;
    if it.serial_tracked = 'Y' then
      l_ids := AFD_INV_STOCK.serial_ids(d.company_id, l.item_id, l.serial_numbers, false);
      for g in (select s.location_id, s.batch_id, count(*) q
                  from AFD_INV_SERIALS s
                 where s.serial_id in (select column_value from table(apex_string.split_numbers(
                         (select listagg(serial_id, ',') within group (order by serial_id) from AFD_INV_SERIALS
                           where company_id = d.company_id and item_id = l.item_id
                             and serial_no in (select trim(column_value) from table(apex_string.split(replace(replace(l.serial_numbers, chr(13), ''), ',', chr(10)), chr(10)))
                                                where trim(column_value) is not null)), ',')))
                 group by s.location_id, s.batch_id order by s.location_id, s.batch_id) loop
        if g.location_id is null then AFD_CORE.fail('Line ' || l.line_no || ': a serial number is not in stock.'); end if;
        n := n + 1; p(n).location_id := g.location_id; p(n).batch_id := g.batch_id; p(n).qty := g.q;
      end loop;
      return p;
    end if;
    l_bid := batch_for(d, l, false);
    return AFD_INV_STOCK.pick(l.item_id, p_wh, p_qty, p_status, l_bid, l.from_location_id, d.doc_date, l.reservation_id,
                              case when d.doc_type in ('EXPIRY_MOVEMENT','STOCK_WRITE_OFF','SUPPLIER_RETURN','DAMAGE_MOVEMENT') then 'Y' else 'N' end);
  end;

  -- Serial ids of a line that sit at a given location/batch (for split outbound movements).
  function serials_at(d in AFD_INV_DOCS%rowtype, l in AFD_INV_DOC_LINES%rowtype, p_loc in number, p_batch in number) return AFD_INV_STOCK.t_ids is
    r AFD_INV_STOCK.t_ids; n pls_integer := 0;
  begin
    if l.serial_numbers is null then return r; end if;
    for s in (select serial_id from AFD_INV_SERIALS
               where company_id = d.company_id and item_id = l.item_id and location_id = p_loc and decode(batch_id, p_batch, 1) = 1
                 and serial_no in (select trim(column_value) from table(apex_string.split(replace(replace(l.serial_numbers, chr(13), ''), ',', chr(10)), chr(10)))
                                    where trim(column_value) is not null)
               order by serial_no) loop
      n := n + 1; r(n) := s.serial_id;
    end loop;
    return r;
  end;

  procedure post_in(d in AFD_INV_DOCS%rowtype, l in AFD_INV_DOC_LINES%rowtype, p_qty in number, p_type in varchar2, p_seq in out pls_integer) is
    m AFD_INV_STOCK.t_mv := new_mv(d, l, 'IN', p_seq); l_id number;
  begin
    m.movement_type := p_type; m.qty := p_qty;
    m.location_id := coalesce(l.to_location_id, case when d.doc_type = 'INV_GOODS_RECEIPT' then AFD_INV.location_for_role(d.warehouse_id, 'RECEIVING') end,
                              AFD_INV.default_location(l.item_id, d.warehouse_id));
    m.stock_status := nvl(l.to_status, 'AVAILABLE');
    m.batch_id := batch_for(d, l, true);
    -- The line's unit cost is per document unit; the engine values per base unit.
    m.unit_cost := coalesce(round(l.unit_cost * abs(l.quantity)
                                  / nullif(abs(nvl(l.qty_base, AFD_INV.to_base(d.company_id, l.item_id, l.unit_id, l.quantity))), 0), 8),
                            case when d.doc_type in ('MATERIAL_RETURN','STOCK_ADJUSTMENT','COUNT_ADJUSTMENT')
                                 then AFD_INV.unit_cost(l.item_id, d.warehouse_id) end);
    m.serials := AFD_INV_STOCK.serial_ids(d.company_id, l.item_id, l.serial_numbers, true, m.batch_id);
    l_id := AFD_INV_STOCK.post(m);
    p_seq := p_seq + 1;
  end;

  -- Outbound (and for transfers, the matching in-transit receipt at the destination).
  procedure post_out(d in AFD_INV_DOCS%rowtype, l in AFD_INV_DOC_LINES%rowtype, p_qty in number, p_type in varchar2,
                     p_status in varchar2, p_seq in out pls_integer) is
    p AFD_INV_STOCK.t_picks; m AFD_INV_STOCK.t_mv; t AFD_INV_STOCK.t_mv; l_id number;
  begin
    p := out_picks(d, l, p_qty, p_status, d.warehouse_id);
    for i in 1 .. p.count loop
      m := new_mv(d, l, 'OUT', p_seq);
      m.movement_type := p_type; m.qty := -p(i).qty; m.location_id := p(i).location_id; m.batch_id := p(i).batch_id;
      m.stock_status := p_status; m.serials := serials_at(d, l, p(i).location_id, p(i).batch_id);
      if m.location_id is null then AFD_CORE.fail('Line ' || l.line_no || ': no stock of ' || AFD_INV.item_label(l.item_id) || ' to take.'); end if;
      l_id := AFD_INV_STOCK.post(m);
      p_seq := p_seq + 1;
      if p_type = 'TRANSFER_OUT' then
        t := new_mv(d, l, 'TRANSIT', p_seq);
        t.warehouse_id := d.to_warehouse_id; t.movement_type := 'TRANSIT_IN'; t.qty := p(i).qty; t.batch_id := p(i).batch_id;
        t.location_id := AFD_INV.location_for_role(d.to_warehouse_id, 'TRANSIT'); t.stock_status := 'IN_TRANSIT';
        t.value_mode := 'GIVEN'; t.value := -m.value; t.serials := m.serials; t.reservation_id := null;
        l_id := AFD_INV_STOCK.post(t);
        p_seq := p_seq + 1;
      end if;
    end loop;
  end;

  -- Status / location change within the warehouse (value-neutral unless the batch changes).
  procedure post_change(d in AFD_INV_DOCS%rowtype, l in AFD_INV_DOC_LINES%rowtype, p_qty in number, p_from_status in varchar2,
                        p_to_status in varchar2, p_to_location in number, p_out_type in varchar2, p_in_type in varchar2,
                        p_seq in out pls_integer) is
    p AFD_INV_STOCK.t_picks; m AFD_INV_STOCK.t_mv; t AFD_INV_STOCK.t_mv; l_id number; l_new_batch number;
  begin
    p := out_picks(d, l, p_qty, p_from_status, d.warehouse_id);
    for i in 1 .. p.count loop
      m := new_mv(d, l, 'FROM', p_seq);
      m.movement_type := p_out_type; m.qty := -p(i).qty; m.location_id := p(i).location_id; m.batch_id := p(i).batch_id;
      m.stock_status := p_from_status; m.serials := serials_at(d, l, p(i).location_id, p(i).batch_id);
      if m.location_id is null then AFD_CORE.fail('Line ' || l.line_no || ': no ' || lower(p_from_status) || ' stock of ' || AFD_INV.item_label(l.item_id) || '.'); end if;
      l_new_batch := case when l.to_batch_no is not null then batch_for(d, l, true, l.to_batch_no, p(i).batch_id) else p(i).batch_id end;
      m.value_mode := case when AFD_CORE.differs(l_new_batch, p(i).batch_id) then 'COST' else 'NEUTRAL' end;
      if d.doc_type <> 'INTERNAL_MOVE' then m.reservation_id := null; end if;
      l_id := AFD_INV_STOCK.post(m);
      p_seq := p_seq + 1;
      t := new_mv(d, l, 'TO', p_seq);
      t.movement_type := p_in_type; t.qty := p(i).qty; t.location_id := nvl(p_to_location, p(i).location_id);
      t.batch_id := l_new_batch; t.stock_status := p_to_status; t.serials := m.serials;
      if d.doc_type <> 'INTERNAL_MOVE' then t.reservation_id := null; end if;
      if m.value_mode = 'NEUTRAL' then t.value_mode := 'NEUTRAL'; else t.value_mode := 'GIVEN'; t.value := -m.value; end if;
      l_id := AFD_INV_STOCK.post(t);
      p_seq := p_seq + 1;
    end loop;
  end;

  procedure emit_value(d in AFD_INV_DOCS%rowtype, p_step in varchar2) is
    l_payload clob; l_total number;
  begin
    select nvl(sum(value_base), 0) into l_total from AFD_INV_LEDGER where doc_id = d.doc_id and doc_type = d.doc_type
       and posting_key like d.doc_type || ':' || d.doc_id || ':%';
    update AFD_INV_DOCS set total_value = l_total where doc_id = d.doc_id;
    if d.doc_type in ('INTERNAL_MOVE','QUALITY_RELEASE','DAMAGE_MOVEMENT','EXPIRY_MOVEMENT') then return; end if;
    select json_object('doc_type' value d.doc_type, 'doc_id' value d.doc_id, 'doc_no' value d.doc_no, 'step' value p_step,
             'posting_date' value to_char(d.doc_date, 'YYYY-MM-DD'), 'currency' value AFD_INV.base_currency(d.company_id),
             'lines' value json_arrayagg(json_object('item_id' value x.item_id, 'warehouse_id' value x.warehouse_id,
                                                     'movement_type' value x.movement_type, 'value' value x.v,
                                                     'inventory_account_id' value x.acc returning clob) returning clob)
             returning clob)
      into l_payload
      from (select g.item_id, g.warehouse_id, g.movement_type, sum(g.value_base) v,
                   (select c.inventory_account_id from AFD_ITEMS i join AFD_ITEM_CATEGORIES c on c.category_id = i.category_id
                     where i.item_id = g.item_id) acc
              from AFD_INV_LEDGER g where g.doc_id = d.doc_id and g.doc_type = d.doc_type
               and g.posting_key like d.doc_type || ':' || d.doc_id || ':%:' || case p_step when 'RECEIVE' then 'R' else '%' end || '%'
             group by g.item_id, g.warehouse_id, g.movement_type having sum(g.value_base) <> 0) x;
    if json_exists(l_payload, '$.lines[0]') then
      AFD_CORE.emit(d.company_id, 'FINANCE', 'INVENTORY_VALUE_CHANGE', d.doc_type, d.doc_id, d.doc_no,
                    'INV-VAL:' || d.doc_id || ':' || p_step, l_payload, 'INVENTORY');
    end if;
  end;

  procedure do_post(p_doc_id in number) is
    d AFD_INV_DOCS%rowtype := lock_doc(p_doc_id); l_err varchar2(1000); l_seq pls_integer := 1; l_q number; l_to number;
  begin
    if d.doc_type = 'STOCK_TRANSFER' and d.doc_status not in ('DRAFT','APPROVED') then
      AFD_CORE.fail('This transfer was already dispatched.');
    elsif d.doc_status not in ('DRAFT','APPROVED') then
      AFD_CORE.fail('Only draft or approved documents can be posted (this one is ' || lower(replace(d.doc_status, '_', ' ')) || ').');
    end if;
    l_err := check_doc(p_doc_id);
    if l_err is not null then AFD_CORE.fail(l_err); end if;
    if d.doc_status = 'DRAFT' then
      if not g_system and needs_approval(d, estimated_value(p_doc_id)) then
        AFD_CORE.fail('This document needs approval. Submit it for approval first.');
      end if;
      update AFD_INV_DOCS set approval_required = 'N' where doc_id = d.doc_id;
    end if;
    -- Recompute base quantities from the current unit conversions.
    for l in (select * from AFD_INV_DOC_LINES where doc_id = d.doc_id) loop
      update AFD_INV_DOC_LINES set qty_base = AFD_INV.to_base(d.company_id, l.item_id, l.unit_id, l.quantity) where line_id = l.line_id;
    end loop;
    lock_pairs(d);
    if d.doc_type = 'STOCK_REVERSAL' then
      declare o AFD_INV_DOCS%rowtype; m AFD_INV_STOCK.t_mv; l_id number;
      begin
        select * into o from AFD_INV_DOCS where doc_id = d.reversal_of_doc_id for update;
        if o.doc_status not in ('POSTED','DISPATCHED','PARTIALLY_RECEIVED','RECEIVED') then
          AFD_CORE.fail('Document ' || o.doc_no || ' is ' || lower(o.doc_status) || ' and cannot be reversed.');
        end if;
        for g in (select * from AFD_INV_LEDGER x where x.doc_id = o.doc_id and x.doc_type = o.doc_type
                     and not exists (select 1 from AFD_INV_LEDGER y where y.reversal_of = x.movement_id)
                   order by x.movement_id desc) loop
          m := null;
          m.company_id := g.company_id; m.branch_id := g.branch_id; m.warehouse_id := g.warehouse_id; m.location_id := g.location_id;
          m.item_id := g.item_id; m.batch_id := g.batch_id; m.stock_status := g.stock_status; m.movement_type := 'REVERSAL';
          m.qty := -g.qty_base; m.unit_id := g.unit_id; m.doc_qty := -g.doc_qty; m.value_mode := 'GIVEN'; m.value := -g.value_base;
          m.doc_type := d.doc_type; m.doc_id := d.doc_id; m.doc_no := d.doc_no; m.doc_line_id := g.doc_line_id;
          m.source_module := g.source_module; m.source_doc_type := g.source_doc_type; m.source_doc_id := g.source_doc_id;
          m.source_line_id := g.source_line_id; m.reversal_of := g.movement_id; m.posting_date := d.doc_date;
          m.posting_key := 'STOCK_REVERSAL:' || d.doc_id || ':' || g.movement_id; m.allow_frozen := 'N'; m.allow_expired := 'Y';
          select serial_id bulk collect into m.serials from AFD_INV_SERIAL_MOVES where movement_id = g.movement_id order by serial_id;
          l_id := AFD_INV_STOCK.post(m);
        end loop;
        update AFD_INV_DOCS set doc_status = 'REVERSED' where doc_id = o.doc_id;
        hist(o, 'REVERSED', o.doc_status, 'REVERSED', 'Reversed by ' || d.doc_no);
      end;
      set_status(d, 'POSTED', 'POSTED');
      emit_value(d, 'POST');
      return;
    end if;
    for l in (select * from AFD_INV_DOC_LINES where doc_id = d.doc_id order by line_no) loop
      l_q := abs(l.qty_base);
      case
        when d.doc_type = 'OPENING_STOCK' then post_in(d, l, l_q, 'OPENING', l_seq);
        when d.doc_type in ('MATERIAL_RECEIPT','INV_GOODS_RECEIPT') then post_in(d, l, l_q, 'RECEIPT', l_seq);
        when d.doc_type = 'MATERIAL_RETURN' then post_in(d, l, l_q, 'RETURN_IN', l_seq);
        when d.doc_type = 'MATERIAL_ISSUE' then post_out(d, l, l_q, 'ISSUE', 'AVAILABLE', l_seq);
        when d.doc_type = 'STOCK_WRITE_OFF' then post_out(d, l, l_q, 'WRITE_OFF', nvl(l.from_status, 'AVAILABLE'), l_seq);
        when d.doc_type = 'SUPPLIER_RETURN' then post_out(d, l, l_q, 'RETURN_OUT', nvl(l.from_status, 'REJECTED'), l_seq);
        when d.doc_type = 'STOCK_TRANSFER' then post_out(d, l, l_q, 'TRANSFER_OUT', 'AVAILABLE', l_seq);
        when d.doc_type in ('STOCK_ADJUSTMENT','COUNT_ADJUSTMENT') then
          if l.qty_base > 0 then post_in(d, l, l_q, 'ADJUST_IN', l_seq); else post_out(d, l, l_q, 'ADJUST_OUT', 'AVAILABLE', l_seq); end if;
        when d.doc_type = 'INTERNAL_MOVE' then
          post_change(d, l, l_q, nvl(l.from_status, 'AVAILABLE'), nvl(l.from_status, 'AVAILABLE'), l.to_location_id, 'MOVE_OUT', 'MOVE_IN', l_seq);
        when d.doc_type = 'DAMAGE_MOVEMENT' then
          post_change(d, l, l_q, nvl(l.from_status, 'AVAILABLE'), 'DAMAGED',
                      coalesce(l.to_location_id, AFD_INV.location_for_role(d.warehouse_id, 'DAMAGED')), 'STATUS_OUT', 'STATUS_IN', l_seq);
        when d.doc_type = 'EXPIRY_MOVEMENT' then
          declare l_exp date; l_bid number := batch_for(d, l, false);
          begin
            select max(expiry_date) into l_exp from AFD_INV_BATCHES where batch_id = l_bid;
            if l_exp is null or l_exp >= d.doc_date then
              AFD_CORE.fail('Line ' || l.line_no || ': choose an expired batch (expiry date before ' || to_char(d.doc_date, 'YYYY-MM-DD') || ').');
            end if;
          end;
          post_change(d, l, l_q, 'AVAILABLE', 'EXPIRED', l.to_location_id, 'STATUS_OUT', 'STATUS_IN', l_seq);
        when d.doc_type = 'STOCK_RECLASSIFICATION' then
          post_change(d, l, l_q, nvl(l.from_status, 'AVAILABLE'), nvl(l.to_status, nvl(l.from_status, 'AVAILABLE')), l.to_location_id,
                      'STATUS_OUT', 'STATUS_IN', l_seq);
        when d.doc_type = 'QUALITY_RELEASE' then
          l_to := coalesce(l.to_location_id, case when l.to_status = 'REJECTED' then AFD_INV.location_for_role(d.warehouse_id, 'REJECTED')
                                                  when l.to_status = 'DAMAGED' then AFD_INV.location_for_role(d.warehouse_id, 'DAMAGED') end);
          post_change(d, l, l_q, nvl(l.from_status, 'QUARANTINE'), l.to_status, l_to, 'STATUS_OUT', 'STATUS_IN', l_seq);
        when d.doc_type = 'COST_ADJUSTMENT' then
          declare m AFD_INV_STOCK.t_mv := new_mv(d, l, 'VAL', l_seq); l_id number;
          begin
            m.movement_type := 'REVALUATION'; m.qty := 0; m.value_mode := 'GIVEN'; m.value := l.line_value;
            m.location_id := coalesce(l.from_location_id, l.to_location_id, AFD_INV.default_location(l.item_id, d.warehouse_id));
            m.stock_status := 'AVAILABLE'; m.batch_id := batch_for(d, l, false); m.prefer_line := l.source_line_id;
            l_id := AFD_INV_STOCK.post(m);
            l_seq := l_seq + 1;
          end;
        else AFD_CORE.fail('Unsupported document type ' || d.doc_type || '.');
      end case;
      update AFD_INV_DOC_LINES set line_value = (select sum(value_base) from AFD_INV_LEDGER where doc_line_id = l.line_id and doc_id = d.doc_id
                                                  and movement_type not in ('TRANSIT_IN'))
       where line_id = l.line_id and d.doc_type <> 'COST_ADJUSTMENT';
    end loop;
    set_status(d, case when d.doc_type = 'STOCK_TRANSFER' then 'DISPATCHED' else 'POSTED' end,
               case when d.doc_type = 'STOCK_TRANSFER' then 'DISPATCHED' else 'POSTED' end);
    emit_value(d, 'POST');
    if d.source_module = 'PURCHASE' and d.doc_type = 'INV_GOODS_RECEIPT' then
      AFD_INV_PUR.after_receipt_post(d.doc_id);
    end if;
    if d.doc_type = 'COUNT_ADJUSTMENT' then
      for c in (select * from AFD_INV_COUNTS where adjustment_doc_id = d.doc_id and count_status = 'SUBMITTED' for update) loop
        update AFD_INV_COUNTS set count_status = 'POSTED' where count_id = c.count_id;
        AFD_CORE.history(c.company_id, 'STOCK_COUNT', c.count_id, c.count_no, 'POSTED', 'SUBMITTED', 'POSTED', 'Variance ' || d.doc_no, c_mod);
      end loop;
    end if;
    if d.doc_type = 'STOCK_TRANSFER' then
      AFD_CORE.notify(d.company_id, 'INVENTORY', 'Transfer dispatched: ' || d.doc_no,
                      'Stock is in transit to ' || AFD_INV.wh_label(d.to_warehouse_id) || '. Receive it on the transfer workbench.',
                      p_capability => 'RECEIVER', p_doc_type => d.doc_type, p_doc_id => d.doc_id);
    end if;
  end;

  procedure wrap_begin is begin AFD_INV_STOCK.enter; end;
  procedure wrap_end is begin AFD_INV_STOCK.leave; end;

  procedure post(p_doc_id in number, p_request_key in varchar2 default null) is
    d AFD_INV_DOCS%rowtype;
  begin
    select * into d from AFD_INV_DOCS where doc_id = p_doc_id;
    assert_doc_cap(d, true);
    if d.doc_type = 'STOCK_TRANSFER' then AFD_INV.assert_wh(d.to_warehouse_id, 'VIEW'); end if;
    if d.doc_type in ('INV_GOODS_RECEIPT') and d.source_module = 'PURCHASE' then null; end if;
    if d.doc_type = 'STOCK_REVERSAL' then
      select * into d from AFD_INV_DOCS where doc_id = d.reversal_of_doc_id;
      if d.source_module = 'PURCHASE' then AFD_CORE.fail('Documents created from Purchase are reversed in Purchase.'); end if;
    end if;
    AFD_CORE.claim_request(p_request_key, 'INV_POST');
    wrap_begin;
    begin
      do_post(p_doc_id);
    exception when others then wrap_end; raise;
    end;
    wrap_end;
  exception when no_data_found then AFD_CORE.fail('Inventory document not found.');
  end;

  procedure post_system(p_doc_id in number) accessible by (package AFD_INV_PUR, package AFD_INV_CNT) is
    l_prev boolean := g_system;
  begin
    wrap_begin;
    g_system := true;
    begin
      do_post(p_doc_id);
    exception when others then g_system := l_prev; wrap_end; raise;
    end;
    g_system := l_prev;
    wrap_end;
  end;

  ---------------------------------------------------------------- workflow
  procedure submit(p_doc_id in number, p_row_version in number default null, p_request_key in varchar2 default null) is
    d AFD_INV_DOCS%rowtype; l_err varchar2(1000); l_val number;
  begin
    d := lock_doc(p_doc_id);
    assert_doc_cap(d, false);
    AFD_CORE.check_version(p_row_version, d.row_version);
    AFD_CORE.claim_request(p_request_key, 'INV_SUBMIT');
    if d.doc_status not in ('DRAFT','REJECTED') then AFD_CORE.fail('Only draft or rejected documents can be submitted.'); end if;
    l_err := check_doc(p_doc_id);
    if l_err is not null then AFD_CORE.fail(l_err); end if;
    l_val := estimated_value(p_doc_id);
    wrap_begin;
    begin
      if needs_approval(d, l_val) then
        update AFD_INV_DOCS set approval_required = 'Y', total_value = l_val where doc_id = d.doc_id;
        set_status(d, 'SUBMITTED', 'SUBMITTED', 'Estimated value ' || to_char(l_val, 'FM999G999G999G990D00'));
        AFD_CORE.approval_start(d.company_id, c_mod, d.doc_type, d.doc_id, d.doc_no, l_val, AFD_INV.base_currency(d.company_id), d.branch_id);
      else
        update AFD_INV_DOCS set approval_required = 'N', total_value = l_val where doc_id = d.doc_id;
        set_status(d, 'APPROVED', 'SUBMITTED', 'No approval required by the company inventory policy');
      end if;
    exception when others then wrap_end; raise;
    end;
    wrap_end;
  end;

  procedure approval_decide(p_task_id in number, p_action in varchar2, p_comments in varchar2, p_request_key in varchar2 default null) is
    t AFD_APPROVAL_TASKS%rowtype; l_out varchar2(20); d AFD_INV_DOCS%rowtype;
  begin
    select * into t from AFD_APPROVAL_TASKS where task_id = p_task_id;
    if t.module_code <> c_mod then AFD_CORE.fail('This approval belongs to another module.', -20100); end if;
    AFD_INV.assert_cap(t.company_id, 'APPROVER');
    AFD_CORE.claim_request(p_request_key, 'INV_APPROVAL');
    d := lock_doc(t.doc_id);
    if d.doc_status <> 'SUBMITTED' then AFD_CORE.fail('The document is not awaiting approval.'); end if;
    wrap_begin;
    begin
      l_out := AFD_CORE.approval_act(p_task_id, p_action, p_comments);
      hist(d, case p_action when 'APPROVE' then 'LEVEL_APPROVED' else 'LEVEL_REJECTED' end, null, null,
           t.level_name || case when p_comments is not null then ': ' || p_comments end);
      if l_out = 'APPROVED' then
        set_status(d, 'APPROVED', 'APPROVED', p_comments);
      elsif l_out = 'REJECTED' then
        set_status(d, 'REJECTED', 'REJECTED', p_comments);
      end if;
    exception when others then wrap_end; raise;
    end;
    wrap_end;
  exception when no_data_found then AFD_CORE.fail('Approval task not found.');
  end;

  procedure reopen(p_doc_id in number) is
    d AFD_INV_DOCS%rowtype := lock_doc(p_doc_id);
  begin
    assert_doc_cap(d, false);
    if d.doc_status not in ('REJECTED','SUBMITTED','APPROVED') then AFD_CORE.fail('Only submitted, approved or rejected documents can be reopened.'); end if;
    wrap_begin;
    begin
      AFD_CORE.approval_cancel(d.doc_type, d.doc_id);
      set_status(d, 'DRAFT', 'REOPENED');
    exception when others then wrap_end; raise;
    end;
    wrap_end;
  end;

  procedure cancel(p_doc_id in number, p_reason in varchar2) is
    d AFD_INV_DOCS%rowtype := lock_doc(p_doc_id);
  begin
    assert_doc_cap(d, false);
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for cancelling.'); end if;
    if d.doc_status not in ('DRAFT','SUBMITTED','APPROVED','REJECTED') then
      AFD_CORE.fail('A posted document cannot be cancelled; reverse it instead.');
    end if;
    if d.source_module = 'PURCHASE' and d.doc_type in ('INV_GOODS_RECEIPT','SUPPLIER_RETURN','QUALITY_RELEASE') then
      AFD_CORE.fail('This document comes from Purchase; reverse or cancel the Purchase document instead.');
    end if;
    wrap_begin;
    begin
      AFD_CORE.approval_cancel(d.doc_type, d.doc_id);
      set_status(d, 'CANCELLED', 'CANCELLED', p_reason);
      if d.doc_type = 'COUNT_ADJUSTMENT' then null; end if;
    exception when others then wrap_end; raise;
    end;
    wrap_end;
  end;

  function make_reversal(d in AFD_INV_DOCS%rowtype, p_reason in varchar2) return number is
    l_id number; n pls_integer;
  begin
    if d.doc_type = 'STOCK_REVERSAL' then AFD_CORE.fail('A reversal cannot be reversed; post a new document instead.'); end if;
    if d.doc_status not in ('POSTED','DISPATCHED','PARTIALLY_RECEIVED','RECEIVED') then
      AFD_CORE.fail('Only posted documents can be reversed.');
    end if;
    select count(*) into n from AFD_INV_DOCS where reversal_of_doc_id = d.doc_id and doc_status <> 'CANCELLED';
    if n > 0 then AFD_CORE.fail('A reversal already exists for ' || d.doc_no || '.', -20101); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for the reversal.'); end if;
    insert into AFD_INV_DOCS (company_id, branch_id, doc_type, doc_date, warehouse_id, to_warehouse_id, reversal_of_doc_id, remarks,
                              source_module, source_doc_type, source_doc_id, source_doc_no, requested_by)
    values (d.company_id, d.branch_id, 'STOCK_REVERSAL', trunc(sysdate), d.warehouse_id, d.to_warehouse_id, d.doc_id, p_reason,
            d.source_module, d.doc_type, d.doc_id, d.doc_no, AFD_CORE.app_user)
    returning doc_id into l_id;
    return l_id;
  end;

  function reverse(p_doc_id in number, p_reason in varchar2, p_request_key in varchar2 default null) return number is
    d AFD_INV_DOCS%rowtype := lock_doc(p_doc_id); l_id number;
  begin
    assert_doc_cap(d, true);
    if d.source_module = 'PURCHASE' and d.doc_type in ('INV_GOODS_RECEIPT','SUPPLIER_RETURN','QUALITY_RELEASE') then
      AFD_CORE.fail('This document comes from Purchase; reverse the Purchase document instead.');
    end if;
    AFD_CORE.claim_request(p_request_key, 'INV_REVERSE');
    wrap_begin;
    begin
      l_id := make_reversal(d, p_reason);
    exception when others then wrap_end; raise;
    end;
    wrap_end;
    return l_id;
  end;

  procedure reverse_system(p_doc_id in number, p_reason in varchar2) accessible by (package AFD_INV_PUR) is
    d AFD_INV_DOCS%rowtype := lock_doc(p_doc_id); l_id number;
  begin
    wrap_begin;
    begin
      l_id := make_reversal(d, p_reason);
      g_system := true;
      do_post(l_id);
      g_system := false;
    exception when others then g_system := false; wrap_end; raise;
    end;
    wrap_end;
  end;

  procedure receive_transfer(p_doc_id in number, p_line_id in number default null, p_qty in number default null,
                             p_to_location_id in number default null, p_request_key in varchar2 default null) is
    d AFD_INV_DOCS%rowtype := lock_doc(p_doc_id); m AFD_INV_STOCK.t_mv; t AFD_INV_STOCK.t_mv; l_left number; l_take number;
    l_seq pls_integer; l_id number; l_open number; l_to number; n pls_integer := 0; l_ids AFD_INV_STOCK.t_ids; l_sids AFD_INV_STOCK.t_ids;
  begin
    if d.doc_type <> 'STOCK_TRANSFER' then AFD_CORE.fail('Only transfers are received.'); end if;
    AFD_INV.assert_cap(d.company_id, 'RECEIVER');
    AFD_INV.assert_wh(d.to_warehouse_id, 'OPERATE');
    if d.doc_status not in ('DISPATCHED','PARTIALLY_RECEIVED') then AFD_CORE.fail('Only dispatched transfers can be received.'); end if;
    AFD_CORE.claim_request(p_request_key, 'INV_RECEIVE');
    wrap_begin;
    begin
      for p in (select distinct item_id from AFD_INV_DOC_LINES where doc_id = d.doc_id order by item_id) loop
        AFD_INV_STOCK.lock_iw(d.company_id, p.item_id, d.to_warehouse_id);
      end loop;
      select count(*) + 1 into l_seq from AFD_INV_LEDGER where doc_id = d.doc_id and doc_type = d.doc_type;
      for l in (select * from AFD_INV_DOC_LINES where doc_id = d.doc_id and (p_line_id is null or line_id = p_line_id) order by line_no) loop
        l_open := abs(l.qty_base) - l.received_qty;
        l_left := least(nvl(p_qty, l_open), l_open);
        if p_qty is not null and p_qty > l_open then AFD_CORE.fail('Line ' || l.line_no || ': only ' || l_open || ' remain in transit.'); end if;
        l_to := coalesce(p_to_location_id, l.to_location_id, AFD_INV.default_location(l.item_id, d.to_warehouse_id));
        if l_left > 0 and l_to is null then AFD_CORE.fail('Choose the receiving location in ' || AFD_INV.wh_label(d.to_warehouse_id) || '.'); end if;
        -- In-transit stock of this line, by batch.
        for g in (select batch_id, location_id, sum(qty_base) q from AFD_INV_LEDGER
                   where doc_id = d.doc_id and doc_type = d.doc_type and doc_line_id = l.line_id and stock_status = 'IN_TRANSIT'
                   group by batch_id, location_id having sum(qty_base) > 0 order by batch_id nulls first) loop
          exit when l_left <= 0;
          l_take := least(l_left, g.q);
          l_sids.delete;
          select s.serial_id bulk collect into l_sids from AFD_INV_SERIALS s
           where s.item_id = l.item_id and s.location_id = g.location_id and s.stock_status = 'IN_TRANSIT' and decode(s.batch_id, g.batch_id, 1) = 1
             and s.serial_id in (select sm.serial_id from AFD_INV_SERIAL_MOVES sm join AFD_INV_LEDGER x on x.movement_id = sm.movement_id
                                  where x.doc_id = d.doc_id and x.doc_line_id = l.line_id and x.movement_type = 'TRANSIT_IN')
           order by s.serial_no fetch first l_take rows only;
          m := new_mv(d, l, 'R', l_seq);
          m.warehouse_id := d.to_warehouse_id; m.movement_type := 'TRANSIT_OUT'; m.qty := -l_take; m.location_id := g.location_id;
          m.batch_id := g.batch_id; m.stock_status := 'IN_TRANSIT'; m.value_mode := 'NEUTRAL'; m.serials := l_sids;
          m.reservation_id := null; m.posting_date := trunc(sysdate);
          m.posting_key := d.doc_type || ':' || d.doc_id || ':' || l.line_id || ':R:' || l_seq;
          l_id := AFD_INV_STOCK.post(m);
          l_seq := l_seq + 1;
          t := m; t.movement_type := 'TRANSFER_IN'; t.qty := l_take; t.location_id := l_to; t.stock_status := 'AVAILABLE';
          t.posting_key := d.doc_type || ':' || d.doc_id || ':' || l.line_id || ':R:' || l_seq;
          l_id := AFD_INV_STOCK.post(t);
          l_seq := l_seq + 1;
          l_left := l_left - l_take;
          update AFD_INV_DOC_LINES set received_qty = received_qty + l_take where line_id = l.line_id;
          n := n + 1;
        end loop;
      end loop;
      if n = 0 then AFD_CORE.fail('Nothing left to receive.'); end if;
      select count(*) into n from AFD_INV_DOC_LINES where doc_id = d.doc_id and received_qty < abs(qty_base);
      set_status(d, case when n = 0 then 'RECEIVED' else 'PARTIALLY_RECEIVED' end, 'RECEIVED',
                 case when n > 0 then n || ' line(s) still in transit' end);
    exception when others then wrap_end; raise;
    end;
    wrap_end;
  end;

  ---------------------------------------------------------------- helpers for workbenches
  procedure fill_expired(p_doc_id in number) is
    d AFD_INV_DOCS%rowtype := lock_doc(p_doc_id); l_no number; n pls_integer := 0;
  begin
    if d.doc_type <> 'EXPIRY_MOVEMENT' then AFD_CORE.fail('Only expiry movements are filled from expired batches.'); end if;
    assert_edit(p_doc_id);
    select nvl(max(line_no), 0) into l_no from AFD_INV_DOC_LINES where doc_id = d.doc_id;
    wrap_begin;
    begin
      for b in (select bl.item_id, bl.location_id, t.batch_no, sum(bl.qty_on_hand - bl.allocated_qty) q, i.base_unit_id
                  from AFD_INV_BALANCES bl join AFD_INV_BATCHES t on t.batch_id = bl.batch_id join AFD_ITEMS i on i.item_id = bl.item_id
                 where bl.warehouse_id = d.warehouse_id and bl.stock_status = 'AVAILABLE' and t.expiry_date < d.doc_date
                   and i.serial_tracked = 'N'
                   and not exists (select 1 from AFD_INV_DOC_LINES x where x.doc_id = d.doc_id and x.item_id = bl.item_id
                                      and x.batch_no = t.batch_no and x.from_location_id = bl.location_id)
                 group by bl.item_id, bl.location_id, t.batch_no, i.base_unit_id having sum(bl.qty_on_hand - bl.allocated_qty) > 0
                 order by bl.item_id, t.batch_no) loop
        l_no := l_no + 10; n := n + 1;
        insert into AFD_INV_DOC_LINES (doc_id, company_id, line_no, item_id, unit_id, quantity, from_location_id, batch_no, from_status, to_status, reason)
        values (d.doc_id, d.company_id, l_no, b.item_id, b.base_unit_id, b.q, b.location_id, b.batch_no, 'AVAILABLE', 'EXPIRED', 'Batch expired');
      end loop;
    exception when others then wrap_end; raise;
    end;
    wrap_end;
    if n = 0 then AFD_CORE.fail('No expired available stock in this warehouse.'); end if;
  end;

  -- Putaway: an internal move from the receiving area to each item's default bin, for stock received by a posted
  -- receipt that is still in a receiving location.
  function putaway_from(p_doc_id in number) return number is
    d AFD_INV_DOCS%rowtype; l_id number; l_no number := 0; l_to number; l_ser varchar2(4000);
  begin
    select * into d from AFD_INV_DOCS where doc_id = p_doc_id;
    AFD_INV.assert_cap(d.company_id, 'RECEIVER');
    AFD_INV.assert_wh(d.warehouse_id, 'OPERATE');
    if d.doc_status <> 'POSTED' or d.doc_type not in ('INV_GOODS_RECEIPT','MATERIAL_RECEIPT','QUALITY_RELEASE','OPENING_STOCK','MATERIAL_RETURN') then
      AFD_CORE.fail('Putaway starts from a posted receipt or quality release.');
    end if;
    wrap_begin;
    begin
      insert into AFD_INV_DOCS (company_id, branch_id, doc_type, doc_date, warehouse_id, purpose, source_module, source_doc_type,
                                source_doc_id, source_doc_no, remarks, requested_by)
      values (d.company_id, d.branch_id, 'INTERNAL_MOVE', trunc(sysdate), d.warehouse_id, 'PUTAWAY', 'INVENTORY', d.doc_type, d.doc_id,
              d.doc_no, 'Putaway of ' || d.doc_no, AFD_CORE.app_user)
      returning doc_id into l_id;
      for g in (select x.item_id, x.location_id, x.batch_id, x.stock_status, sum(x.qty_base) q
                  from AFD_INV_LEDGER x join AFD_STORAGE_LOCATIONS lc on lc.location_id = x.location_id
                 where x.doc_id = d.doc_id and x.doc_type = d.doc_type and x.qty_base > 0 and x.stock_status = 'AVAILABLE'
                   and lc.location_role in ('RECEIVING','STAGING')
                 group by x.item_id, x.location_id, x.batch_id, x.stock_status order by x.item_id) loop
        l_to := AFD_INV.default_location(g.item_id, d.warehouse_id);
        if l_to is not null and l_to <> g.location_id then
          select least(g.q, nvl(sum(qty_on_hand - allocated_qty), 0)) into g.q from AFD_INV_BALANCES
           where location_id = g.location_id and item_id = g.item_id and batch_key = nvl(g.batch_id, 0) and stock_status = 'AVAILABLE';
          if g.q > 0 then
            select listagg(s.serial_no, chr(10)) within group (order by s.serial_no) into l_ser
              from AFD_INV_SERIALS s where s.item_id = g.item_id and s.location_id = g.location_id and s.serial_status = 'IN_STOCK'
               and s.stock_status = 'AVAILABLE' and decode(s.batch_id, g.batch_id, 1) = 1
               and s.serial_id in (select sm.serial_id from AFD_INV_SERIAL_MOVES sm join AFD_INV_LEDGER x on x.movement_id = sm.movement_id
                                    where x.doc_id = d.doc_id);
            l_no := l_no + 10;
            insert into AFD_INV_DOC_LINES (doc_id, company_id, line_no, item_id, unit_id, quantity, from_location_id, to_location_id,
                                           batch_id, batch_no, from_status, to_status, serial_numbers, reason)
            select l_id, d.company_id, l_no, g.item_id, i.base_unit_id, case when i.serial_tracked = 'Y' then
                     (select count(*) from table(apex_string.split(l_ser, chr(10)))) else g.q end,
                   g.location_id, l_to, g.batch_id, (select batch_no from AFD_INV_BATCHES where batch_id = g.batch_id),
                   'AVAILABLE', 'AVAILABLE', l_ser, 'Putaway'
              from AFD_ITEMS i where i.item_id = g.item_id;
          end if;
        end if;
      end loop;
      if l_no = 0 then AFD_CORE.fail('Nothing to put away: the stock is not in a receiving area or the items have no default bin.'); end if;
    exception when others then wrap_end; raise;
    end;
    wrap_end;
    return l_id;
  end;

  -- Dispatch preparation: moves the reservation's allocated stock to the warehouse dispatch area (posted at once).
  function pick_reservation(p_reservation_id in number, p_request_key in varchar2 default null) return number is
    r AFD_INV_RESERVATIONS%rowtype; l_id number; l_no number := 0; l_dsp number; l_ser varchar2(4000);
  begin
    select * into r from AFD_INV_RESERVATIONS where reservation_id = p_reservation_id;
    AFD_INV.assert_cap(r.company_id, 'RECEIVER');
    AFD_INV.assert_wh(r.warehouse_id, 'OPERATE');
    if r.res_status <> 'ACTIVE' or r.allocated_qty = 0 then AFD_CORE.fail('Allocate the reservation before picking.'); end if;
    l_dsp := AFD_INV.location_for_role(r.warehouse_id, 'DISPATCH');
    if l_dsp is null then AFD_CORE.fail('The warehouse has no dispatch area.'); end if;
    AFD_CORE.claim_request(p_request_key, 'INV_PICK');
    wrap_begin;
    begin
      insert into AFD_INV_DOCS (company_id, doc_type, doc_date, warehouse_id, purpose, source_module, source_doc_type, source_doc_id,
                                source_doc_no, remarks, requested_by)
      values (r.company_id, 'INTERNAL_MOVE', trunc(sysdate), r.warehouse_id, 'PICKING', r.source_module, 'STOCK_RESERVATION',
              r.reservation_id, r.reservation_no, 'Picking for ' || r.reservation_no || nvl2(r.source_ref, ' (' || r.source_ref || ')', ''),
              AFD_CORE.app_user)
      returning doc_id into l_id;
      for a in (select a.location_id, a.batch_id, sum(a.qty) q,
                       listagg(s.serial_no, chr(10)) within group (order by s.serial_no) sers
                  from AFD_INV_ALLOCATIONS a left join AFD_INV_SERIALS s on s.serial_id = a.serial_id
                 where a.reservation_id = r.reservation_id and a.alloc_status = 'OPEN' and a.location_id <> l_dsp
                 group by a.location_id, a.batch_id order by a.location_id) loop
        l_no := l_no + 10;
        insert into AFD_INV_DOC_LINES (doc_id, company_id, line_no, item_id, unit_id, quantity, from_location_id, to_location_id, batch_id,
                                       batch_no, from_status, to_status, serial_numbers, reservation_id, reason)
        select l_id, r.company_id, l_no, r.item_id, i.base_unit_id, a.q, a.location_id, l_dsp, a.batch_id,
               (select batch_no from AFD_INV_BATCHES where batch_id = a.batch_id), 'AVAILABLE', 'AVAILABLE', a.sers, r.reservation_id, 'Picking'
          from AFD_ITEMS i where i.item_id = r.item_id;
      end loop;
      if l_no = 0 then AFD_CORE.fail('The allocated stock is already in the dispatch area.'); end if;
      g_system := true;
      do_post(l_id);
      g_system := false;
    exception when others then g_system := false; wrap_end; raise;
    end;
    wrap_end;
    return l_id;
  end;

  -- Stock issue consuming a reservation (the Sales dispatch step). Allocated stock is issued first.
  function issue_reservation(p_reservation_id in number, p_qty in number default null, p_reference in varchar2 default null,
                             p_request_key in varchar2 default null) return number is
    r AFD_INV_RESERVATIONS%rowtype; l_id number; l_qty number; l_no number := 0; l_left number;
  begin
    select * into r from AFD_INV_RESERVATIONS where reservation_id = p_reservation_id;
    AFD_INV.assert_cap(r.company_id, 'RECEIVER');
    AFD_INV.assert_wh(r.warehouse_id, 'OPERATE');
    if r.res_status <> 'ACTIVE' then AFD_CORE.fail('Reservation ' || r.reservation_no || ' is ' || lower(r.res_status) || '.'); end if;
    l_qty := least(nvl(p_qty, r.reserved_qty - r.consumed_qty - r.released_qty), r.reserved_qty - r.consumed_qty - r.released_qty);
    if l_qty <= 0 then AFD_CORE.fail('Nothing left to issue on this reservation.'); end if;
    if p_request_key is not null then
      select max(doc_id) into l_id from AFD_INV_DOCS where company_id = r.company_id and reference_no = substr('REQ:' || p_request_key, 1, 60)
         and doc_type = 'MATERIAL_ISSUE' and source_doc_type = 'STOCK_RESERVATION' and source_doc_id = r.reservation_id;
      if l_id is not null then return l_id; end if;
    end if;
    wrap_begin;
    begin
      insert into AFD_INV_DOCS (company_id, doc_type, doc_date, warehouse_id, purpose, source_module, source_doc_type, source_doc_id,
                                source_doc_no, reference_no, remarks, requested_by)
      values (r.company_id, 'MATERIAL_ISSUE', trunc(sysdate), r.warehouse_id, 'DISPATCH', r.source_module, 'STOCK_RESERVATION',
              r.reservation_id, r.reservation_no, nvl2(p_request_key, substr('REQ:' || p_request_key, 1, 60), p_reference),
              'Issue against ' || r.reservation_no, AFD_CORE.app_user)
      returning doc_id into l_id;
      l_left := l_qty;
      -- Allocated stock first (one line per allocation location/batch), then the rest picked automatically.
      for a in (select a.location_id, a.batch_id, sum(a.qty) q,
                       listagg(s.serial_no, chr(10)) within group (order by s.serial_no) sers
                  from AFD_INV_ALLOCATIONS a left join AFD_INV_SERIALS s on s.serial_id = a.serial_id
                 where a.reservation_id = r.reservation_id and a.alloc_status = 'OPEN'
                 group by a.location_id, a.batch_id order by a.location_id) loop
        exit when l_left <= 0;
        l_no := l_no + 10;
        insert into AFD_INV_DOC_LINES (doc_id, company_id, line_no, item_id, unit_id, quantity, from_location_id, batch_id, batch_no,
                                       serial_numbers, reservation_id, reason)
        select l_id, r.company_id, l_no, r.item_id, i.base_unit_id, least(a.q, l_left), a.location_id, a.batch_id,
               (select batch_no from AFD_INV_BATCHES where batch_id = a.batch_id),
               case when a.q <= l_left then a.sers end, r.reservation_id, 'Reserved stock'
          from AFD_ITEMS i where i.item_id = r.item_id;
        l_left := l_left - least(a.q, l_left);
      end loop;
      if l_left > 0 then
        l_no := l_no + 10;
        insert into AFD_INV_DOC_LINES (doc_id, company_id, line_no, item_id, unit_id, quantity, batch_id, batch_no, reservation_id, reason)
        select l_id, r.company_id, l_no, r.item_id, i.base_unit_id, l_left, r.batch_id,
               (select batch_no from AFD_INV_BATCHES where batch_id = r.batch_id), r.reservation_id, 'Reserved quantity'
          from AFD_ITEMS i where i.item_id = r.item_id;
      end if;
      g_system := true;
      do_post(l_id);
      g_system := false;
    exception when others then g_system := false; wrap_end; raise;
    end;
    wrap_end;
    return l_id;
  end;
end AFD_INV_DOC;
/
