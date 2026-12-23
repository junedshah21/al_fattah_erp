-- Al Fattah ERP — Inventory core: settings, access control, the stock posting engine and reservations.
--
-- AFD_INV_STOCK is the only writer of stock (ledger, balances, item-warehouse positions, cost layers, serials,
-- reservations). It is ACCESSIBLE BY the Inventory packages only, so no page process, form or other code can
-- call it directly; the guard triggers on the stock tables refuse every write made outside it.
--
-- Concurrency: every posting first locks the AFD_INV_ITEM_WH rows it touches, in (item_id, warehouse_id) order.
-- Balances, cost layers, reservations and serials of an item-warehouse are only changed under that lock, so
-- simultaneous issues, transfers and reservations of the same stock are serialised and cannot deadlock.
--
-- Valuation scope: item per warehouse, in the company base currency, by the company costing method:
--   MOVING_AVERAGE  issues at stock value / quantity (an issue of the whole quantity takes the whole value)
--   FIFO            issues consume the oldest cost layers (of the issued batch, if any)
-- Values are rounded to 4 decimals, unit costs to 8, quantities to 6 (Oracle ROUND, half away from zero).
create or replace package AFD_INV_STOCK authid definer
  accessible by (package AFD_INV, package AFD_INV_DOC, package AFD_INV_PUR, package AFD_INV_CNT, package AFD_INV_RPL) as
  type t_ids is table of number index by pls_integer;
  type t_mv is record (
    company_id number, branch_id number, warehouse_id number, location_id number, item_id number, batch_id number,
    stock_status varchar2(12), movement_type varchar2(20), qty number, unit_id number, doc_qty number,
    value_mode varchar2(8), unit_cost number, value number,
    doc_type varchar2(30), doc_id number, doc_no varchar2(60), doc_line_id number,
    source_module varchar2(30), source_doc_type varchar2(30), source_doc_id number, source_line_id number,
    reversal_of number, posting_key varchar2(200), posting_date date, reservation_id number, prefer_line number,
    serials t_ids, allow_frozen varchar2(1), allow_expired varchar2(1));
  type t_pick is record (location_id number, batch_id number, qty number, balance_id number);
  type t_picks is table of t_pick index by pls_integer;

  procedure enter;
  procedure leave;
  function  active return boolean;
  procedure lock_iw(p_company_id in number, p_item_id in number, p_warehouse_id in number);
  function  post(m in out nocopy t_mv) return number;
  function  pick(p_item_id in number, p_warehouse_id in number, p_qty in number, p_status in varchar2,
                 p_batch_id in number, p_location_id in number, p_date in date, p_reservation_id in number,
                 p_allow_expired in varchar2 default 'N') return t_picks;
  function  serial_ids(p_company_id in number, p_item_id in number, p_list in varchar2, p_create in boolean,
                       p_batch_id in number default null) return t_ids;
  procedure expire_due(p_item_id in number, p_warehouse_id in number);
  function  reserve(p_company_id in number, p_item_id in number, p_warehouse_id in number, p_qty in number,
                    p_batch_id in number, p_source_module in varchar2, p_source_doc_type in varchar2, p_source_doc_id in number,
                    p_source_line_id in number, p_source_ref in varchar2, p_expires_at in timestamp with time zone,
                    p_request_key in varchar2, p_partial in varchar2) return number;
  procedure allocate(p_reservation_id in number, p_qty in number);
  procedure release(p_reservation_id in number, p_qty in number, p_status in varchar2 default 'RELEASED');
  procedure set_batch(p_batch_id in number, p_status in varchar2, p_reason in varchar2,
                      p_expiry in date, p_mfg in date, p_supplier_batch in varchar2, p_update_dates in boolean);
  procedure set_serial(p_serial_id in number, p_start in date, p_end in date);
end AFD_INV_STOCK;
/
create or replace package AFD_INV authid definer as
  c_module constant varchar2(30) := 'INVENTORY';

  -- True only while AFD_INV_STOCK is posting (read by the guard triggers of the stock tables).
  function  engine_active return boolean;

  ---------------------------------------------------------------- settings and access
  procedure ensure_settings(p_company_id in number);
  function  settings(p_company_id in number) return AFD_INV_SETTINGS%rowtype;
  function  has_cap(p_company_id in number, p_capability in varchar2) return boolean;
  function  has_cap_y(p_company_id in number, p_capability in varchar2) return varchar2;
  procedure assert_cap(p_company_id in number, p_capability in varchar2);
  procedure assert_any(p_company_id in number, p_caps in varchar2);
  function  company_ids_csv(p_capability in varchar2 default 'VIEWER') return varchar2;
  -- Warehouse access: VIEW, OPERATE (post movements) or MANAGE. Company administrators and companies that do not
  -- restrict warehouse access pass; otherwise the user needs an active AFD_INV_WAREHOUSE_USERS row.
  function  wh_access(p_warehouse_id in number, p_level in varchar2 default 'VIEW') return boolean;
  function  wh_access_y(p_warehouse_id in number, p_level in varchar2 default 'VIEW') return varchar2;
  procedure assert_wh(p_warehouse_id in number, p_level in varchar2 default 'OPERATE');
  function  warehouse_ids_csv(p_level in varchar2 default 'VIEW') return varchar2;

  ---------------------------------------------------------------- helpers
  function  base_currency(p_company_id in number) return varchar2;
  function  to_base(p_company_id in number, p_item_id in number, p_unit_id in number, p_qty in number) return number;
  function  is_stock_item(p_item_id in number) return boolean;
  function  free_qty(p_item_id in number, p_warehouse_id in number, p_date in date default trunc(sysdate)) return number;
  function  unit_cost(p_item_id in number, p_warehouse_id in number) return number;
  function  location_for_role(p_warehouse_id in number, p_role in varchar2) return number;
  function  default_location(p_item_id in number, p_warehouse_id in number) return number;
  function  find_batch(p_company_id in number, p_item_id in number, p_batch_no in varchar2) return number;
  function  item_label(p_item_id in number) return varchar2;
  function  wh_label(p_warehouse_id in number) return varchar2;
  function  loc_label(p_location_id in number) return varchar2;
  -- Creates the standard areas (receiving, quarantine, rejected, damaged, dispatch, transit) a warehouse needs.
  procedure prepare_warehouse(p_warehouse_id in number);

  ---------------------------------------------------------------- reservations (contract for Sales and other modules)
  -- JSON {item_id, warehouse_id, on_hand, available, reserved, allocated, free, quarantine, in_transit, expected}
  function  availability_json(p_item_id in number, p_warehouse_id in number) return clob;
  function  reserve(p_item_id in number, p_warehouse_id in number, p_qty in number, p_unit_id in number default null,
                    p_source_module in varchar2 default 'INVENTORY', p_source_doc_type in varchar2 default null,
                    p_source_doc_id in number default null, p_source_line_id in number default null,
                    p_source_ref in varchar2 default null, p_expires_at in timestamp with time zone default null,
                    p_batch_id in number default null, p_partial in varchar2 default 'N',
                    p_request_key in varchar2 default null) return number;
  procedure allocate(p_reservation_id in number, p_qty in number default null);
  procedure release(p_reservation_id in number, p_qty in number default null, p_reason in varchar2 default null);
  procedure cancel_reservation(p_reservation_id in number, p_reason in varchar2);
  function  expire_reservations(p_company_id in number) return number;

  ---------------------------------------------------------------- batches and serials
  procedure batch_status(p_batch_id in number, p_status in varchar2, p_reason in varchar2);
  procedure batch_dates(p_batch_id in number, p_mfg_date in date, p_expiry_date in date, p_supplier_batch_no in varchar2);
  procedure serial_warranty(p_serial_id in number, p_start in date, p_end in date);

  ---------------------------------------------------------------- reconciliation (read-only)
  -- Differences between the ledger and balances, item-warehouse positions and cost layers. JSON with counts.
  function  reconcile_json(p_company_id in number) return clob;
end AFD_INV;
/
create or replace package body AFD_INV_STOCK as
  g_depth pls_integer := 0;
  type t_mova is record (allocation_id number, qty number, full_row boolean);
  type t_movas is table of t_mova index by pls_integer;
  g_moving t_movas;            -- allocations travelling with a MOVE_OUT until the matching MOVE_IN
  g_moving_res number;
  type t_use is record (layer_id number, qty number, value_base number);
  type t_uses is table of t_use index by pls_integer;
  g_uses t_uses;               -- layer consumption of the movement being posted (written after its ledger row)

  procedure enter is begin g_depth := g_depth + 1; end;
  procedure leave is begin g_depth := greatest(g_depth - 1, 0); end;
  function active return boolean is begin return g_depth > 0; end;

  function is_in(p_type in varchar2) return boolean is
  begin
    return p_type in ('OPENING','RECEIPT','RETURN_IN','TRANSIT_IN','TRANSFER_IN','MOVE_IN','STATUS_IN','ADJUST_IN');
  end;

  function is_out(p_type in varchar2) return boolean is
  begin
    return p_type in ('ISSUE','RETURN_OUT','TRANSFER_OUT','TRANSIT_OUT','MOVE_OUT','STATUS_OUT','ADJUST_OUT','WRITE_OFF');
  end;

  function iw(p_item_id in number, p_warehouse_id in number) return AFD_INV_ITEM_WH%rowtype is
    r AFD_INV_ITEM_WH%rowtype;
  begin
    select * into r from AFD_INV_ITEM_WH where item_id = p_item_id and warehouse_id = p_warehouse_id;
    return r;
  end;

  function total_qty(r in AFD_INV_ITEM_WH%rowtype) return number is
  begin
    return r.available_qty + r.quarantine_qty + r.rejected_qty + r.damaged_qty + r.blocked_qty + r.expired_qty + r.in_transit_qty;
  end;

  procedure lock_iw(p_company_id in number, p_item_id in number, p_warehouse_id in number) is
    l number; c number;
  begin
    select max(company_id) into c from AFD_WAREHOUSES where warehouse_id = p_warehouse_id;
    if c is null or c <> p_company_id then AFD_CORE.fail('The warehouse does not belong to the document''s company.', -20100); end if;
    select max(company_id) into c from AFD_ITEMS where item_id = p_item_id;
    if c is null or c <> p_company_id then AFD_CORE.fail('The item does not belong to the document''s company.', -20100); end if;
    begin
      insert into AFD_INV_ITEM_WH (company_id, item_id, warehouse_id) values (p_company_id, p_item_id, p_warehouse_id);
    exception when dup_val_on_index then null;
    end;
    select row_version into l from AFD_INV_ITEM_WH where item_id = p_item_id and warehouse_id = p_warehouse_id for update;
    expire_due(p_item_id, p_warehouse_id);
  end;

  procedure frozen_check(m in t_mv) is
    l_no varchar2(60);
  begin
    if m.allow_frozen = 'Y' then return; end if;
    select max(c.count_no) into l_no
      from AFD_INV_COUNTS c
     where c.warehouse_id = m.warehouse_id and c.count_mode = 'FREEZE' and c.count_status in ('IN_PROGRESS','SUBMITTED','RECOUNT')
       and (c.count_type = 'FULL'
            or exists (select 1 from AFD_INV_COUNT_LINES l where l.count_id = c.count_id and l.item_id = m.item_id
                          and l.location_id = m.location_id));
    if l_no is not null then
      AFD_CORE.fail('This stock is frozen for physical count ' || l_no || '. Post or cancel the count first.');
    end if;
  end;

  function balance_for(m in t_mv) return AFD_INV_BALANCES%rowtype is
    b AFD_INV_BALANCES%rowtype;
  begin
    begin
      select * into b from AFD_INV_BALANCES
       where location_id = m.location_id and item_id = m.item_id and batch_key = nvl(m.batch_id, 0) and stock_status = m.stock_status
         for update;
    exception when no_data_found then
      insert into AFD_INV_BALANCES (company_id, warehouse_id, location_id, item_id, batch_id, stock_status)
      values (m.company_id, m.warehouse_id, m.location_id, m.item_id, m.batch_id, m.stock_status)
      returning balance_id into b.balance_id;
      select * into b from AFD_INV_BALANCES where balance_id = b.balance_id for update;
    end;
    return b;
  end;

  -- FIFO consumption of cost layers. Returns the (positive) value taken; records layer uses for the movement.
  function consume_layers(m in t_mv, p_qty in number, p_movement_id in number, p_strict in boolean) return number is
    l_left number := p_qty; l_take number; l_val number; l_total number := 0;
  begin
    for ly in (select * from AFD_INV_COST_LAYERS
                where item_id = m.item_id and warehouse_id = m.warehouse_id and qty_remaining > 0
                  and (m.batch_id is null or decode(batch_id, m.batch_id, 1) = 1 or not p_strict)
                order by case when m.batch_id is not null and decode(batch_id, m.batch_id, 1) = 1 then 0 else 1 end,
                         case when m.prefer_line is not null and source_line_id = m.prefer_line then 0 else 1 end,
                         layer_date, layer_id
                for update) loop
      exit when l_left <= 0;
      l_take := least(l_left, ly.qty_remaining);
      l_val := case when l_take = ly.qty_remaining then ly.value_remaining
                    else least(ly.value_remaining, round(l_take * ly.unit_cost, 4)) end;
      update AFD_INV_COST_LAYERS set qty_remaining = qty_remaining - l_take, value_remaining = value_remaining - l_val
       where layer_id = ly.layer_id;
      g_uses(g_uses.count + 1).layer_id := ly.layer_id;
      g_uses(g_uses.count).qty := l_take;
      g_uses(g_uses.count).value_base := l_val;
      l_left := l_left - l_take;
      l_total := l_total + l_val;
    end loop;
    if l_left > 0 and p_strict then
      AFD_CORE.fail('Cost layers do not cover the issued quantity of ' || AFD_INV.item_label(m.item_id) || '. Run stock reconciliation.');
    end if;
    return l_total;
  end;

  procedure serial_check_count(m in t_mv) is
    l_serial varchar2(1);
  begin
    select serial_tracked into l_serial from AFD_ITEMS where item_id = m.item_id;
    if l_serial = 'Y' and m.qty <> 0 then
      if abs(m.qty) <> trunc(abs(m.qty)) then
        AFD_CORE.fail('Serial-tracked item ' || AFD_INV.item_label(m.item_id) || ' needs whole quantities.');
      end if;
      if m.serials.count <> abs(m.qty) then
        AFD_CORE.fail(AFD_INV.item_label(m.item_id) || ' is serial-tracked: ' || abs(m.qty) || ' serial number(s) needed, '
                      || m.serials.count || ' given.');
      end if;
    elsif l_serial = 'N' and m.serials.count > 0 then
      AFD_CORE.fail(AFD_INV.item_label(m.item_id) || ' is not serial-tracked; remove the serial numbers.');
    end if;
  end;

  procedure serial_apply(m in t_mv, p_movement_id in number) is
    s AFD_INV_SERIALS%rowtype; n pls_integer;
  begin
    if m.serials.count = 0 then return; end if;
    for i in 1 .. m.serials.count loop
      select * into s from AFD_INV_SERIALS where serial_id = m.serials(i) for update;
      if s.item_id <> m.item_id then AFD_CORE.fail('Serial ' || s.serial_no || ' belongs to another item.', -20100); end if;
      if m.qty > 0 or (m.movement_type = 'REVERSAL' and m.qty > 0) then
        if s.serial_status in ('IN_STOCK','IN_TRANSIT') then
          AFD_CORE.fail('Serial ' || s.serial_no || ' is already in stock at ' || AFD_INV.loc_label(s.location_id) || '.', -20101);
        end if;
        update AFD_INV_SERIALS
           set warehouse_id = m.warehouse_id, location_id = m.location_id, stock_status = m.stock_status, batch_id = m.batch_id,
               serial_status = case when m.stock_status = 'IN_TRANSIT' then 'IN_TRANSIT' else 'IN_STOCK' end,
               last_movement_id = p_movement_id
         where serial_id = s.serial_id;
      else
        if s.serial_status not in ('IN_STOCK','IN_TRANSIT') or s.location_id <> m.location_id or s.stock_status <> m.stock_status
           or AFD_CORE.differs(s.batch_id, m.batch_id) then
          AFD_CORE.fail('Serial ' || s.serial_no || ' is not in ' || lower(m.stock_status) || ' stock at '
                        || AFD_INV.loc_label(m.location_id) || '.');
        end if;
        select count(*) into n from AFD_INV_ALLOCATIONS
         where serial_id = s.serial_id and alloc_status = 'OPEN' and reservation_id <> nvl(m.reservation_id, -1);
        if n > 0 then AFD_CORE.fail('Serial ' || s.serial_no || ' is allocated to a reservation.'); end if;
        update AFD_INV_SERIALS
           set warehouse_id = case when m.movement_type in ('MOVE_OUT','STATUS_OUT','TRANSIT_OUT','TRANSFER_OUT') then warehouse_id end,
               location_id = null, stock_status = null,
               serial_status = case m.movement_type when 'RETURN_OUT' then 'RETURNED' when 'WRITE_OFF' then 'SCRAPPED'
                                                    when 'REVERSAL' then 'RETURNED' else 'ISSUED' end,
               last_movement_id = p_movement_id
         where serial_id = s.serial_id;
      end if;
      insert into AFD_INV_SERIAL_MOVES (serial_id, movement_id) values (s.serial_id, p_movement_id);
    end loop;
  end;

  -- Consumes (part of) a reservation with an outbound movement of available stock.
  function consume_reservation(m in t_mv, p_balance_id in number) return number is
    r AFD_INV_RESERVATIONS%rowtype; l_open number; l_take number; l_left number; l_a number; l_alloc_taken number := 0;
  begin
    if m.reservation_id is null then return 0; end if;
    select * into r from AFD_INV_RESERVATIONS where reservation_id = m.reservation_id for update;
    if r.item_id <> m.item_id or r.warehouse_id <> m.warehouse_id then
      AFD_CORE.fail('The reservation is for another item or warehouse.', -20100);
    end if;
    if r.res_status <> 'ACTIVE' then AFD_CORE.fail('Reservation ' || r.reservation_no || ' is ' || lower(r.res_status) || '.'); end if;
    l_open := r.reserved_qty - r.consumed_qty - r.released_qty;
    l_take := least(-m.qty, l_open);
    l_left := l_take;
    for a in (select * from AFD_INV_ALLOCATIONS where reservation_id = r.reservation_id and alloc_status = 'OPEN'
                 and balance_id = p_balance_id order by allocation_id for update) loop
      exit when l_left <= 0;
      l_a := least(l_left, a.qty);
      if l_a = a.qty then
        update AFD_INV_ALLOCATIONS set alloc_status = 'CONSUMED' where allocation_id = a.allocation_id;
      else
        update AFD_INV_ALLOCATIONS set qty = qty - l_a where allocation_id = a.allocation_id;
      end if;
      update AFD_INV_BALANCES set allocated_qty = allocated_qty - l_a where balance_id = p_balance_id;
      l_left := l_left - l_a;
      l_alloc_taken := l_alloc_taken + l_a;
    end loop;
    update AFD_INV_RESERVATIONS
       set consumed_qty = consumed_qty + l_take, allocated_qty = allocated_qty - l_alloc_taken,
           res_status = case when consumed_qty + l_take + released_qty >= reserved_qty then 'CONSUMED' else res_status end
     where reservation_id = r.reservation_id;
    update AFD_INV_ITEM_WH set reserved_qty = reserved_qty - l_take, allocated_qty = allocated_qty - l_alloc_taken
     where item_id = m.item_id and warehouse_id = m.warehouse_id;
    return l_take;
  end;

  function post(m in out nocopy t_mv) return number is
    s AFD_INV_SETTINGS%rowtype; w AFD_INV_ITEM_WH%rowtype; b AFD_INV_BALANCES%rowtype; it AFD_ITEMS%rowtype;
    loc AFD_STORAGE_LOCATIONS%rowtype; bt AFD_INV_BATCHES%rowtype;
    l_tot number; l_val number := 0; l_mid number; l_other_alloc number; l_consumed number := 0; l_neg boolean;
    l_new_tot number; l_new_val number; l_qty number := round(m.qty, 6); l_basis number; l_done number; l_last number;
    l_moved_alloc number := 0; l_new_alloc number;
  begin
    if not active then AFD_CORE.fail('Stock can be changed only by posting inventory documents.', -20100); end if;
    s := AFD_INV.settings(m.company_id);
    select * into it from AFD_ITEMS where item_id = m.item_id;
    if it.company_id <> m.company_id then AFD_CORE.fail('Item and document belong to different companies.', -20100); end if;
    if it.item_type <> 'STOCK' then
      AFD_CORE.fail(AFD_INV.item_label(m.item_id) || ' is a ' || lower(replace(it.item_type, '_', '-')) || ' item and is not kept in stock.');
    end if;
    m.qty := l_qty;
    if m.movement_type = 'REVALUATION' then
      if l_qty <> 0 then AFD_CORE.fail('A revaluation changes value only.'); end if;
    elsif m.movement_type = 'REVERSAL' then
      if l_qty = 0 and nvl(m.value, 0) = 0 then AFD_CORE.fail('Nothing to reverse.'); end if;
    elsif is_in(m.movement_type) and l_qty <= 0 or is_out(m.movement_type) and l_qty >= 0 then
      AFD_CORE.fail('Quantity sign does not match the movement type ' || m.movement_type || '.');
    end if;
    -- Location must belong to the warehouse; inbound stock only to locations that may hold stock.
    begin
      select * into loc from AFD_STORAGE_LOCATIONS where location_id = m.location_id;
    exception when no_data_found then AFD_CORE.fail('Choose a storage location.');
    end;
    if loc.warehouse_id <> m.warehouse_id then
      AFD_CORE.fail('Location ' || loc.location_code || ' is not in warehouse ' || AFD_INV.wh_label(m.warehouse_id) || '.', -20100);
    end if;
    if l_qty > 0 and (loc.status <> 'ACTIVE' or loc.stock_allowed <> 'Y') then
      AFD_CORE.fail('Location ' || loc.location_code || ' cannot hold stock (inactive or a parent area).');
    end if;
    if l_qty > 0 and loc.allowed_storage is not null and loc.allowed_storage <> it.storage_requirement
       and m.stock_status <> 'IN_TRANSIT' then
      AFD_CORE.fail('Location ' || loc.location_code || ' is restricted to ' || lower(loc.allowed_storage) || ' storage; '
                    || AFD_INV.item_label(m.item_id) || ' needs ' || lower(it.storage_requirement) || '.');
    end if;
    -- Batch rules.
    if it.lot_controlled = 'Y' and m.batch_id is null then
      AFD_CORE.fail(AFD_INV.item_label(m.item_id) || ' is batch-tracked: a batch is required.');
    end if;
    if it.lot_controlled = 'N' and m.batch_id is not null then
      AFD_CORE.fail(AFD_INV.item_label(m.item_id) || ' is not batch-tracked.');
    end if;
    if m.batch_id is not null then
      select * into bt from AFD_INV_BATCHES where batch_id = m.batch_id;
      if bt.item_id <> m.item_id then AFD_CORE.fail('The batch belongs to another item.', -20100); end if;
      if l_qty < 0 and m.movement_type in ('ISSUE','TRANSFER_OUT') and m.stock_status = 'AVAILABLE' then
        if bt.batch_status <> 'RELEASED' then
          AFD_CORE.fail('Batch ' || bt.batch_no || ' is ' || lower(bt.batch_status) || ' and cannot be issued or transferred.');
        end if;
        if bt.expiry_date < m.posting_date and nvl(m.allow_expired, 'N') <> 'Y' then
          AFD_CORE.fail('Batch ' || bt.batch_no || ' expired on ' || to_char(bt.expiry_date, 'YYYY-MM-DD') || ' and cannot be issued.');
        end if;
      end if;
    end if;
    serial_check_count(m);
    frozen_check(m);
    w := iw(m.item_id, m.warehouse_id);          -- locked by the caller (lock_iw)
    b := balance_for(m);
    l_tot := total_qty(w);
    l_neg := s.allow_negative_stock = 'Y' and m.stock_status = 'AVAILABLE' and it.lot_controlled = 'N' and it.serial_tracked = 'N'
             and m.movement_type in ('ISSUE','ADJUST_OUT','WRITE_OFF','TRANSFER_OUT');
    g_uses.delete;
    -- Outbound: reservation consumption, then quantity checks.
    if l_qty < 0 then
      if m.reservation_id is not null and m.movement_type in ('ISSUE','TRANSFER_OUT','RETURN_OUT','ADJUST_OUT','WRITE_OFF') then
        if m.stock_status <> 'AVAILABLE' then AFD_CORE.fail('Reservations apply to available stock only.'); end if;
        l_consumed := consume_reservation(m, b.balance_id);
        select * into b from AFD_INV_BALANCES where balance_id = b.balance_id;
        w := iw(m.item_id, m.warehouse_id);
      elsif m.reservation_id is not null and m.movement_type = 'MOVE_OUT' then
        -- Picking: the reservation's allocations on this balance travel with the stock to the MOVE_IN location.
        g_moving.delete; g_moving_res := m.reservation_id;
        declare l_left number := -l_qty; l_t number;
        begin
          for a in (select * from AFD_INV_ALLOCATIONS where reservation_id = m.reservation_id and balance_id = b.balance_id
                       and alloc_status = 'OPEN' order by allocation_id for update) loop
            exit when l_left <= 0;
            l_t := least(l_left, a.qty);
            g_moving(g_moving.count + 1).allocation_id := a.allocation_id;
            g_moving(g_moving.count).qty := l_t;
            g_moving(g_moving.count).full_row := l_t = a.qty;
            l_left := l_left - l_t;
            l_moved_alloc := l_moved_alloc + l_t;
          end loop;
        end;
        update AFD_INV_BALANCES set allocated_qty = allocated_qty - l_moved_alloc where balance_id = b.balance_id;
        b.allocated_qty := b.allocated_qty - l_moved_alloc;
      end if;
      l_other_alloc := b.allocated_qty;
      if b.qty_on_hand + l_qty < l_other_alloc and not (l_neg and l_other_alloc = 0) then
        AFD_CORE.fail('Insufficient ' || lower(replace(m.stock_status, '_', ' ')) || ' stock of ' || AFD_INV.item_label(m.item_id)
                      || ' at ' || loc.location_code || nvl2(m.batch_id, ' (batch ' || bt.batch_no || ')', '')
                      || ': ' || (b.qty_on_hand - l_other_alloc) || ' free, ' || (-l_qty) || ' needed.');
      end if;
      if m.stock_status = 'AVAILABLE' and m.movement_type not in ('MOVE_OUT','REVERSAL')
         and w.available_qty + l_qty < w.reserved_qty and not l_neg then
        AFD_CORE.fail('Stock of ' || AFD_INV.item_label(m.item_id) || ' in ' || AFD_INV.wh_label(m.warehouse_id)
                      || ' is reserved: ' || greatest(w.available_qty - w.reserved_qty, 0) || ' free, ' || (-l_qty) || ' needed.');
      end if;
    elsif l_qty > 0 and m.stock_status = 'AVAILABLE' and b.qty_on_hand < 0 and m.movement_type not in ('MOVE_IN') then
      null;  -- a receipt covering negative stock (only possible under a reviewed negative-stock policy)
    end if;
    -- Valuation.
    if m.value_mode = 'NEUTRAL' then
      l_val := 0;
    elsif m.movement_type = 'REVALUATION' then
      l_val := round(m.value, 4);
      if w.stock_value + l_val < 0 then AFD_CORE.fail('The revaluation would make the stock value negative.'); end if;
      if s.costing_method = 'FIFO' or m.prefer_line is not null then
        -- Spread over open layers (of the source line when given), remainder to the last one.
        -- A source line is a line of the source module (a Purchase receipt line for landed costs). COST_LAYERS.source_line_id
        -- also holds Inventory line ids of native documents, so the layer's movement must come from that module and line.
        select sum(c.qty_remaining), max(c.layer_id) into l_basis, l_last from AFD_INV_COST_LAYERS c
         where c.item_id = m.item_id and c.warehouse_id = m.warehouse_id and c.qty_remaining > 0
           and (m.prefer_line is null
                or (c.source_line_id = m.prefer_line
                    and exists (select 1 from AFD_INV_LEDGER g where g.movement_id = c.movement_id
                                   and g.source_module = m.source_module and g.source_line_id = m.prefer_line)));
        if nvl(l_basis, 0) = 0 then
          if s.costing_method = 'FIFO' then AFD_CORE.fail('No remaining stock to revalue.'); end if;
        else
          l_done := 0;
          for ly in (select * from AFD_INV_COST_LAYERS c where c.item_id = m.item_id and c.warehouse_id = m.warehouse_id and c.qty_remaining > 0
                        and (m.prefer_line is null
                             or (c.source_line_id = m.prefer_line
                                 and exists (select 1 from AFD_INV_LEDGER g where g.movement_id = c.movement_id
                                                and g.source_module = m.source_module and g.source_line_id = m.prefer_line)))
                      order by c.layer_id for update) loop
            if ly.layer_id = l_last then
              update AFD_INV_COST_LAYERS set value_remaining = value_remaining + (l_val - l_done),
                     unit_cost = round((value_remaining + (l_val - l_done)) / qty_remaining, 8) where layer_id = ly.layer_id;
            else
              update AFD_INV_COST_LAYERS set value_remaining = value_remaining + round(l_val * ly.qty_remaining / l_basis, 4),
                     unit_cost = round((value_remaining + round(l_val * ly.qty_remaining / l_basis, 4)) / qty_remaining, 8)
               where layer_id = ly.layer_id;
              l_done := l_done + round(l_val * ly.qty_remaining / l_basis, 4);
            end if;
          end loop;
          select count(*) into l_done from AFD_INV_COST_LAYERS where item_id = m.item_id and warehouse_id = m.warehouse_id and value_remaining < 0;
          if l_done > 0 then AFD_CORE.fail('The revaluation would make a cost layer negative.'); end if;
        end if;
      end if;
    elsif l_qty > 0 then
      if m.value_mode = 'GIVEN' then
        l_val := round(m.value, 4);
      else
        if m.unit_cost is null or m.unit_cost < 0 then AFD_CORE.fail('Enter a unit cost for ' || AFD_INV.item_label(m.item_id) || '.'); end if;
        l_val := round(l_qty * m.unit_cost, 4);
      end if;
      if m.movement_type = 'REVERSAL' and m.reversal_of is not null then
        -- Reversing an outbound movement: restore the cost layers it consumed (original costs).
        l_val := 0;
        for u in (select * from AFD_INV_LAYER_USES where movement_id = m.reversal_of) loop
          update AFD_INV_COST_LAYERS set qty_remaining = qty_remaining + u.qty, value_remaining = value_remaining + u.value_base
           where layer_id = u.layer_id;
          l_val := l_val + u.value_base;
        end loop;
        -- Moving average: the layers are quantity bookkeeping only; the reversal restores exactly the value issued.
        if l_val = 0 or s.costing_method = 'MOVING_AVERAGE' then l_val := round(m.value, 4); end if;
      end if;
    else  -- outbound
      if m.movement_type = 'REVERSAL' and m.reversal_of is not null then
        -- Reversing an inbound movement: its own layer must still hold the quantity.
        declare ly AFD_INV_COST_LAYERS%rowtype;
        begin
          select * into ly from AFD_INV_COST_LAYERS where movement_id = m.reversal_of for update;
          if ly.qty_remaining < -l_qty then
            AFD_CORE.fail('Stock received by this document was already issued or moved (' || ly.qty_remaining || ' of '
                          || ly.qty_in || ' remain). Reverse the later movements first.');
          end if;
          l_val := case when ly.qty_remaining = -l_qty then ly.value_remaining else least(ly.value_remaining, round(-l_qty * ly.unit_cost, 4)) end;
          update AFD_INV_COST_LAYERS set qty_remaining = qty_remaining + l_qty, value_remaining = value_remaining - l_val
           where layer_id = ly.layer_id;
          if s.costing_method = 'MOVING_AVERAGE' then
            l_val := case when l_tot + l_qty = 0 then w.stock_value else least(w.stock_value, round(-m.value, 4)) end;
          end if;
          l_val := -l_val;
        exception when no_data_found then
          l_val := round(m.value, 4);   -- value-neutral original (no layer)
        end;
      elsif m.value_mode = 'GIVEN' then
        l_val := round(m.value, 4);
        l_basis := consume_layers(m, -l_qty, null, false);
      elsif s.costing_method = 'FIFO' then
        l_val := -consume_layers(m, -l_qty, null, true);
      else
        l_val := case when l_tot + l_qty = 0 then -w.stock_value
                      when l_tot <= 0 then round(l_qty * w.avg_cost, 4)
                      else round(l_qty * w.stock_value / l_tot, 4) end;
        l_basis := consume_layers(m, least(-l_qty, greatest(l_tot, 0)), null, false);  -- quantity bookkeeping only
      end if;
    end if;
    m.value := l_val;
    m.unit_cost := case when l_qty <> 0 then round(abs(l_val / l_qty), 8) else 0 end;
    -- Ledger row, with its final value (the ledger is append-only), then the layer uses that reference it.
    insert into AFD_INV_LEDGER (company_id, branch_id, warehouse_id, location_id, item_id, batch_id, stock_status, movement_type,
                                qty_base, unit_id, doc_qty, unit_cost, value_base, currency_code, doc_type, doc_id, doc_no, doc_line_id,
                                source_module, source_doc_type, source_doc_id, source_line_id, reversal_of, posting_key, posting_date,
                                posted_by)
    values (m.company_id, m.branch_id, m.warehouse_id, m.location_id, m.item_id, m.batch_id, m.stock_status, m.movement_type,
            l_qty, nvl(m.unit_id, it.base_unit_id), m.doc_qty, m.unit_cost, l_val, s.base_currency, m.doc_type, m.doc_id, m.doc_no, m.doc_line_id,
            m.source_module, m.source_doc_type, m.source_doc_id, m.source_line_id, m.reversal_of, m.posting_key,
            nvl(m.posting_date, trunc(sysdate)), AFD_CORE.app_user)
    returning movement_id into l_mid;
    for i in 1 .. g_uses.count loop
      insert into AFD_INV_LAYER_USES (movement_id, layer_id, qty, value_base) values (l_mid, g_uses(i).layer_id, g_uses(i).qty, g_uses(i).value_base);
    end loop;
    g_uses.delete;
    -- New cost layer for inbound stock (not for value-neutral moves or reversals, which restore layers).
    if l_qty > 0 and m.value_mode <> 'NEUTRAL' and m.movement_type <> 'REVERSAL' then
      insert into AFD_INV_COST_LAYERS (company_id, item_id, warehouse_id, batch_id, movement_id, layer_date, qty_in, qty_remaining,
                                       unit_cost, value_remaining, source_line_id)
      values (m.company_id, m.item_id, m.warehouse_id, m.batch_id, l_mid, nvl(m.posting_date, trunc(sysdate)), l_qty, l_qty,
              round(l_val / l_qty, 8), l_val, nvl(m.source_line_id, m.doc_line_id));
    end if;
    -- Balances and the item-warehouse position.
    update AFD_INV_BALANCES set qty_on_hand = qty_on_hand + l_qty, last_movement_id = l_mid, updated_at = systimestamp
     where balance_id = b.balance_id;
    if m.movement_type = 'MOVE_IN' and m.reservation_id is not null and g_moving_res = m.reservation_id and g_moving.count > 0 then
      l_moved_alloc := 0;
      for i in 1 .. g_moving.count loop
        if g_moving(i).full_row then
          update AFD_INV_ALLOCATIONS set balance_id = b.balance_id, location_id = m.location_id, picked = 'Y'
           where allocation_id = g_moving(i).allocation_id;
        else
          update AFD_INV_ALLOCATIONS set qty = qty - g_moving(i).qty where allocation_id = g_moving(i).allocation_id;
          insert into AFD_INV_ALLOCATIONS (reservation_id, company_id, balance_id, location_id, batch_id, serial_id, qty, picked)
          select reservation_id, company_id, b.balance_id, m.location_id, batch_id, serial_id, g_moving(i).qty, 'Y'
            from AFD_INV_ALLOCATIONS where allocation_id = g_moving(i).allocation_id;
        end if;
        l_moved_alloc := l_moved_alloc + g_moving(i).qty;
      end loop;
      update AFD_INV_BALANCES set allocated_qty = allocated_qty + l_moved_alloc where balance_id = b.balance_id;
      g_moving.delete; g_moving_res := null;
    end if;
    l_new_tot := l_tot + l_qty;
    l_new_val := w.stock_value + l_val;
    if l_new_tot = 0 and l_new_val <> 0 and m.value_mode <> 'NEUTRAL' and m.movement_type <> 'REVALUATION' then
      AFD_CORE.fail('Valuation error: zero quantity with value ' || l_new_val || ' for ' || AFD_INV.item_label(m.item_id) || '.');
    end if;
    update AFD_INV_ITEM_WH
       set available_qty  = available_qty  + case when m.stock_status = 'AVAILABLE'  then l_qty else 0 end,
           quarantine_qty = quarantine_qty + case when m.stock_status = 'QUARANTINE' then l_qty else 0 end,
           rejected_qty   = rejected_qty   + case when m.stock_status = 'REJECTED'   then l_qty else 0 end,
           damaged_qty    = damaged_qty    + case when m.stock_status = 'DAMAGED'    then l_qty else 0 end,
           blocked_qty    = blocked_qty    + case when m.stock_status = 'BLOCKED'    then l_qty else 0 end,
           expired_qty    = expired_qty    + case when m.stock_status = 'EXPIRED'    then l_qty else 0 end,
           in_transit_qty = in_transit_qty + case when m.stock_status = 'IN_TRANSIT' then l_qty else 0 end,
           stock_value = l_new_val,
           avg_cost = case when l_new_tot > 0 then round(l_new_val / l_new_tot, 8)
                           when l_qty > 0 and m.value_mode <> 'NEUTRAL' then round(l_val / l_qty, 8) else avg_cost end,
           last_receipt_at = case when l_qty > 0 and m.movement_type in ('OPENING','RECEIPT','ADJUST_IN','RETURN_IN') then systimestamp else last_receipt_at end,
           last_issue_at = case when l_qty < 0 and m.movement_type in ('ISSUE','ADJUST_OUT','WRITE_OFF','RETURN_OUT','TRANSFER_OUT') then systimestamp else last_issue_at end,
           last_movement_id = l_mid, row_version = row_version + 1
     where item_id = m.item_id and warehouse_id = m.warehouse_id;
    serial_apply(m, l_mid);
    return l_mid;
  end;

  -- Automatic selection of stock for an outbound line without location/batch: the reservation's own allocations
  -- first, then FEFO (earliest expiry) or FIFO (earliest batch receipt) as the item's picking rule says,
  -- then pick sequence. Expired, quarantined or blocked batches are skipped for available stock.
  function pick(p_item_id in number, p_warehouse_id in number, p_qty in number, p_status in varchar2,
                p_batch_id in number, p_location_id in number, p_date in date, p_reservation_id in number,
                p_allow_expired in varchar2 default 'N') return t_picks is
    l t_picks; l_left number := p_qty; l_free number; l_rule varchar2(10); l_own number; n pls_integer := 0;
  begin
    select picking_rule into l_rule from AFD_ITEMS where item_id = p_item_id;
    for b in (select bl.balance_id, bl.location_id, bl.batch_id, bl.qty_on_hand, bl.allocated_qty,
                     nvl((select sum(a.qty) from AFD_INV_ALLOCATIONS a where a.balance_id = bl.balance_id and a.alloc_status = 'OPEN'
                             and a.reservation_id = p_reservation_id), 0) own
                from AFD_INV_BALANCES bl
                join AFD_STORAGE_LOCATIONS lc on lc.location_id = bl.location_id
                left join AFD_INV_BATCHES bt on bt.batch_id = bl.batch_id
               where bl.item_id = p_item_id and bl.warehouse_id = p_warehouse_id and bl.stock_status = p_status
                 and bl.qty_on_hand > 0
                 and (p_batch_id is null or bl.batch_id = p_batch_id)
                 and (p_location_id is null or bl.location_id = p_location_id)
                 and (p_status <> 'AVAILABLE' or bt.batch_id is null
                      or (bt.batch_status = 'RELEASED' and (p_allow_expired = 'Y' or bt.expiry_date is null or bt.expiry_date >= p_date)))
               order by case when p_reservation_id is not null and exists (select 1 from AFD_INV_ALLOCATIONS a where a.balance_id = bl.balance_id
                                 and a.alloc_status = 'OPEN' and a.reservation_id = p_reservation_id) then 0 else 1 end,
                        case when l_rule = 'FEFO' then bt.expiry_date end nulls last,
                        bt.receipt_date nulls first, case lc.location_role when 'DISPATCH' then 0 when 'STORAGE' then 1 else 2 end,
                        lc.pick_sequence nulls last, lc.location_code, bl.balance_id) loop
      exit when l_left <= 0;
      l_own := b.own;
      l_free := b.qty_on_hand - (b.allocated_qty - l_own);
      if l_free > 0 then
        n := n + 1;
        l(n).location_id := b.location_id; l(n).batch_id := b.batch_id; l(n).balance_id := b.balance_id;
        l(n).qty := least(l_left, l_free);
        l_left := l_left - l(n).qty;
      end if;
    end loop;
    if l_left > 0 then
      n := n + 1;   -- shortfall line: posting will report the exact shortage (or apply a negative-stock policy)
      l(n).location_id := nvl(p_location_id, AFD_INV.default_location(p_item_id, p_warehouse_id));
      l(n).batch_id := p_batch_id; l(n).qty := l_left;
    end if;
    return l;
  end;

  -- Serial list ("A1, A2" or one per line) to ids. p_create registers unknown serials (inbound documents).
  function serial_ids(p_company_id in number, p_item_id in number, p_list in varchar2, p_create in boolean,
                      p_batch_id in number default null) return t_ids is
    l t_ids; l_id number; n pls_integer := 0; l_all number; l_dist number;
  begin
    select count(*), count(distinct trim(column_value)) into l_all, l_dist
      from table(apex_string.split(replace(replace(p_list, chr(13), ''), ',', chr(10)), chr(10)))
     where trim(column_value) is not null;
    if l_all <> l_dist then AFD_CORE.fail('The serial numbers contain duplicates.'); end if;
    for r in (select distinct trim(column_value) sn
                from table(apex_string.split(replace(replace(p_list, chr(13), ''), ',', chr(10)), chr(10)))
               where trim(column_value) is not null order by 1) loop
      if length(r.sn) > 80 then AFD_CORE.fail('Serial number too long: ' || substr(r.sn, 1, 20) || '...'); end if;
      begin
        select serial_id into l_id from AFD_INV_SERIALS where company_id = p_company_id and item_id = p_item_id and serial_no = r.sn;
      exception when no_data_found then
        if not p_create then AFD_CORE.fail('Unknown serial number ' || r.sn || ' for ' || AFD_INV.item_label(p_item_id) || '.'); end if;
        insert into AFD_INV_SERIALS (company_id, item_id, serial_no, batch_id, serial_status)
        values (p_company_id, p_item_id, r.sn, p_batch_id, 'ISSUED') returning serial_id into l_id;  -- placed by the posting
      end;
      n := n + 1; l(n) := l_id;
    end loop;
    return l;
  end;

  procedure expire_due(p_item_id in number, p_warehouse_id in number) is
  begin
    for r in (select reservation_id from AFD_INV_RESERVATIONS
               where item_id = p_item_id and warehouse_id = p_warehouse_id and res_status = 'ACTIVE' and expires_at < systimestamp) loop
      release(r.reservation_id, null, 'EXPIRED');
    end loop;
  end;

  function reserve(p_company_id in number, p_item_id in number, p_warehouse_id in number, p_qty in number,
                   p_batch_id in number, p_source_module in varchar2, p_source_doc_type in varchar2, p_source_doc_id in number,
                   p_source_line_id in number, p_source_ref in varchar2, p_expires_at in timestamp with time zone,
                   p_request_key in varchar2, p_partial in varchar2) return number is
    l_id number; l_free number; l_qty number := round(p_qty, 6); w AFD_INV_ITEM_WH%rowtype; l_batch_free number;
    l_days number := AFD_INV.settings(p_company_id).reservation_days;
  begin
    if p_request_key is not null then
      select max(reservation_id) into l_id from AFD_INV_RESERVATIONS where request_key = p_request_key;
      if l_id is not null then return l_id; end if;   -- idempotent repeat
    end if;
    if l_qty is null or l_qty <= 0 then AFD_CORE.fail('Enter a quantity to reserve.'); end if;
    lock_iw(p_company_id, p_item_id, p_warehouse_id);
    w := iw(p_item_id, p_warehouse_id);
    l_free := AFD_INV.free_qty(p_item_id, p_warehouse_id);
    if p_batch_id is not null then
      select nvl(sum(b.qty_on_hand - b.allocated_qty), 0) into l_batch_free from AFD_INV_BALANCES b join AFD_INV_BATCHES t on t.batch_id = b.batch_id
       where b.item_id = p_item_id and b.warehouse_id = p_warehouse_id and b.batch_id = p_batch_id and b.stock_status = 'AVAILABLE'
         and t.batch_status = 'RELEASED' and (t.expiry_date is null or t.expiry_date >= trunc(sysdate));
      select l_batch_free - nvl(sum(reserved_qty - consumed_qty - released_qty - allocated_qty), 0) into l_batch_free
        from AFD_INV_RESERVATIONS where item_id = p_item_id and warehouse_id = p_warehouse_id and batch_id = p_batch_id and res_status = 'ACTIVE';
      l_free := least(l_free, l_batch_free);
    end if;
    if l_free < l_qty then
      if p_partial = 'Y' and l_free > 0 then
        l_qty := l_free;
      else
        AFD_CORE.fail('Only ' || greatest(l_free, 0) || ' of ' || AFD_INV.item_label(p_item_id) || ' can be reserved in '
                      || AFD_INV.wh_label(p_warehouse_id) || '.');
      end if;
    end if;
    begin
      insert into AFD_INV_RESERVATIONS (company_id, reservation_no, item_id, warehouse_id, batch_id, reserved_qty, source_module,
                                        source_doc_type, source_doc_id, source_line_id, source_ref, request_key, expires_at)
      values (p_company_id, AFD_CORE.next_doc_no(p_company_id, 'STOCK_RESERVATION'), p_item_id, p_warehouse_id, p_batch_id, l_qty,
              upper(nvl(p_source_module, 'INVENTORY')), p_source_doc_type, p_source_doc_id, p_source_line_id, p_source_ref, p_request_key,
              nvl(p_expires_at, systimestamp + numtodsinterval(l_days, 'DAY')))
      returning reservation_id into l_id;
    exception when dup_val_on_index then
      AFD_CORE.fail('An active reservation already exists for this source line.', -20101);
    end;
    update AFD_INV_ITEM_WH set reserved_qty = reserved_qty + l_qty, row_version = row_version + 1
     where item_id = p_item_id and warehouse_id = p_warehouse_id;
    return l_id;
  end;

  procedure allocate(p_reservation_id in number, p_qty in number) is
    r AFD_INV_RESERVATIONS%rowtype; l_need number; l_picks t_picks; l_serial varchar2(1); l_take number; l_sid number;
  begin
    select * into r from AFD_INV_RESERVATIONS where reservation_id = p_reservation_id;
    lock_iw(r.company_id, r.item_id, r.warehouse_id);
    select * into r from AFD_INV_RESERVATIONS where reservation_id = p_reservation_id for update;
    if r.res_status <> 'ACTIVE' then AFD_CORE.fail('Only an active reservation can be allocated.'); end if;
    l_need := least(nvl(p_qty, r.reserved_qty), r.reserved_qty - r.consumed_qty - r.released_qty - r.allocated_qty);
    if l_need <= 0 then AFD_CORE.fail('The reservation is already fully allocated.'); end if;
    select serial_tracked into l_serial from AFD_ITEMS where item_id = r.item_id;
    l_picks := pick(r.item_id, r.warehouse_id, l_need, 'AVAILABLE', r.batch_id, null, trunc(sysdate), null);
    for i in 1 .. l_picks.count loop
      if l_picks(i).balance_id is null then
        AFD_CORE.fail('Only ' || (l_need - l_picks(i).qty) || ' can be allocated from stock that is not already allocated.');
      end if;
      if l_serial = 'Y' then
        -- One allocation per serial unit, lowest serial numbers first.
        l_take := l_picks(i).qty;
        for s in (select serial_id from AFD_INV_SERIALS se
                   where se.item_id = r.item_id and se.location_id = l_picks(i).location_id and se.serial_status = 'IN_STOCK'
                     and se.stock_status = 'AVAILABLE' and decode(se.batch_id, l_picks(i).batch_id, 1) = 1
                     and not exists (select 1 from AFD_INV_ALLOCATIONS a where a.serial_id = se.serial_id and a.alloc_status = 'OPEN')
                   order by se.serial_no fetch first l_take rows only) loop
          insert into AFD_INV_ALLOCATIONS (reservation_id, company_id, balance_id, location_id, batch_id, serial_id, qty)
          values (r.reservation_id, r.company_id, l_picks(i).balance_id, l_picks(i).location_id, l_picks(i).batch_id, s.serial_id, 1);
        end loop;
      else
        insert into AFD_INV_ALLOCATIONS (reservation_id, company_id, balance_id, location_id, batch_id, qty)
        values (r.reservation_id, r.company_id, l_picks(i).balance_id, l_picks(i).location_id, l_picks(i).batch_id, l_picks(i).qty);
      end if;
      update AFD_INV_BALANCES set allocated_qty = allocated_qty + l_picks(i).qty where balance_id = l_picks(i).balance_id;
    end loop;
    update AFD_INV_RESERVATIONS set allocated_qty = allocated_qty + l_need where reservation_id = r.reservation_id;
    update AFD_INV_ITEM_WH set allocated_qty = allocated_qty + l_need, row_version = row_version + 1
     where item_id = r.item_id and warehouse_id = r.warehouse_id;
  end;

  procedure release(p_reservation_id in number, p_qty in number, p_status in varchar2 default 'RELEASED') is
    r AFD_INV_RESERVATIONS%rowtype; l_open number; l_rel number; l_unalloc number; l_from_alloc number; l_left number; l_a number;
  begin
    select * into r from AFD_INV_RESERVATIONS where reservation_id = p_reservation_id for update;
    if r.res_status <> 'ACTIVE' then AFD_CORE.fail('Reservation ' || r.reservation_no || ' is ' || lower(r.res_status) || '.'); end if;
    l_open := r.reserved_qty - r.consumed_qty - r.released_qty;
    l_rel := least(nvl(p_qty, l_open), l_open);
    if l_rel <= 0 then AFD_CORE.fail('Nothing to release.'); end if;
    l_unalloc := l_open - r.allocated_qty;
    l_from_alloc := greatest(l_rel - l_unalloc, 0);      -- unallocated quantity is released first
    l_left := l_from_alloc;
    for a in (select * from AFD_INV_ALLOCATIONS where reservation_id = r.reservation_id and alloc_status = 'OPEN'
               order by allocation_id desc for update) loop
      exit when l_left <= 0;
      l_a := least(l_left, a.qty);
      if l_a = a.qty then
        update AFD_INV_ALLOCATIONS set alloc_status = 'RELEASED' where allocation_id = a.allocation_id;
      else
        update AFD_INV_ALLOCATIONS set qty = qty - l_a where allocation_id = a.allocation_id;
      end if;
      update AFD_INV_BALANCES set allocated_qty = allocated_qty - l_a where balance_id = a.balance_id;
      l_left := l_left - l_a;
    end loop;
    update AFD_INV_RESERVATIONS
       set released_qty = released_qty + l_rel, allocated_qty = allocated_qty - l_from_alloc,
           res_status = case when consumed_qty + released_qty + l_rel >= reserved_qty then
                             case when consumed_qty > 0 and p_status = 'RELEASED' then 'CONSUMED' else p_status end
                        else res_status end
     where reservation_id = r.reservation_id;
    update AFD_INV_ITEM_WH set reserved_qty = reserved_qty - l_rel, allocated_qty = allocated_qty - l_from_alloc, row_version = row_version + 1
     where item_id = r.item_id and warehouse_id = r.warehouse_id;
  end;

  procedure set_batch(p_batch_id in number, p_status in varchar2, p_reason in varchar2,
                      p_expiry in date, p_mfg in date, p_supplier_batch in varchar2, p_update_dates in boolean) is
  begin
    if p_update_dates then
      update AFD_INV_BATCHES set expiry_date = p_expiry, mfg_date = p_mfg, supplier_batch_no = p_supplier_batch where batch_id = p_batch_id;
    else
      update AFD_INV_BATCHES set batch_status = p_status, status_reason = p_reason where batch_id = p_batch_id;
    end if;
  end;

  procedure set_serial(p_serial_id in number, p_start in date, p_end in date) is
  begin
    update AFD_INV_SERIALS set warranty_start = p_start, warranty_end = p_end where serial_id = p_serial_id;
  end;

end AFD_INV_STOCK;
/
create or replace package body AFD_INV as

  function engine_active return boolean is
  begin
    return AFD_INV_STOCK.active;
  end;

  ---------------------------------------------------------------- settings and access
  procedure ensure_settings(p_company_id in number) is
    l_cur varchar2(3);
  begin
    select max(base_currency) into l_cur from AFD_SAAS_COMPANIES where company_id = p_company_id;
    if l_cur is null then AFD_CORE.fail('Set the company base currency under Configuration before using Inventory.'); end if;
    AFD_INV_STOCK.enter;
    begin
      insert into AFD_INV_SETTINGS (company_id, base_currency)
      select p_company_id, l_cur from dual where not exists (select 1 from AFD_INV_SETTINGS where company_id = p_company_id);
    exception
      when dup_val_on_index then null;
      when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
  end;

  function settings(p_company_id in number) return AFD_INV_SETTINGS%rowtype is
    s AFD_INV_SETTINGS%rowtype;
  begin
    begin
      select * into s from AFD_INV_SETTINGS where company_id = p_company_id;
    exception when no_data_found then
      ensure_settings(p_company_id);
      select * into s from AFD_INV_SETTINGS where company_id = p_company_id;
    end;
    return s;
  end;

  function has_cap(p_company_id in number, p_capability in varchar2) return boolean is
  begin
    return AFD_CORE.has_access(p_company_id, p_capability, c_module);
  end;

  function has_cap_y(p_company_id in number, p_capability in varchar2) return varchar2 is
  begin
    return case when has_cap(p_company_id, p_capability) then 'Y' else 'N' end;
  end;

  procedure assert_cap(p_company_id in number, p_capability in varchar2) is
  begin
    AFD_CORE.assert_access(p_company_id, p_capability, c_module);
  end;

  procedure assert_any(p_company_id in number, p_caps in varchar2) is
  begin
    AFD_CORE.assert_any(p_company_id, p_caps, c_module);
  end;

  function company_ids_csv(p_capability in varchar2 default 'VIEWER') return varchar2 is
  begin
    return AFD_CORE.company_ids_csv(p_capability, c_module);
  end;

  function wh_access(p_warehouse_id in number, p_level in varchar2 default 'VIEW') return boolean is
    l_co number; l_restrict varchar2(1); n pls_integer; u varchar2(255) := AFD_CORE.app_user;
  begin
    select max(company_id) into l_co from AFD_WAREHOUSES where warehouse_id = p_warehouse_id;
    if l_co is null or not has_cap(l_co, 'VIEWER') then return false; end if;
    if has_cap(l_co, 'ADMIN') then return true; end if;
    select nvl(max(restrict_warehouse_access), 'N') into l_restrict from AFD_INV_SETTINGS where company_id = l_co;
    if l_restrict = 'N' then return true; end if;
    select count(*) into n from AFD_INV_WAREHOUSE_USERS
     where warehouse_id = p_warehouse_id and user_name = u and status = 'ACTIVE'
       and (upper(p_level) = 'VIEW' or (upper(p_level) = 'OPERATE' and access_level in ('OPERATE','MANAGE')) or access_level = 'MANAGE');
    return n > 0;
  end;

  function wh_access_y(p_warehouse_id in number, p_level in varchar2 default 'VIEW') return varchar2 is
  begin
    return case when wh_access(p_warehouse_id, p_level) then 'Y' else 'N' end;
  end;

  procedure assert_wh(p_warehouse_id in number, p_level in varchar2 default 'OPERATE') is
  begin
    if p_warehouse_id is not null and not wh_access(p_warehouse_id, p_level) then
      AFD_CORE.fail('You are not authorized to ' || case upper(p_level) when 'VIEW' then 'view' else 'post movements in' end
                    || ' warehouse ' || wh_label(p_warehouse_id) || '.', -20100);
    end if;
  end;

  function warehouse_ids_csv(p_level in varchar2 default 'VIEW') return varchar2 is
    l varchar2(32767);
  begin
    for r in (select warehouse_id from AFD_WAREHOUSES w
               where w.company_id in (select to_number(column_value) from table(apex_string.split(company_ids_csv('VIEWER'), ',')))
               order by warehouse_id) loop
      if wh_access(r.warehouse_id, p_level) then l := l || case when l is not null then ',' end || r.warehouse_id; end if;
    end loop;
    return l;
  end;

  ---------------------------------------------------------------- helpers
  function base_currency(p_company_id in number) return varchar2 is
  begin
    return settings(p_company_id).base_currency;
  end;

  function to_base(p_company_id in number, p_item_id in number, p_unit_id in number, p_qty in number) return number is
    l_base number;
  begin
    select base_unit_id into l_base from AFD_ITEMS where item_id = p_item_id;
    if p_unit_id is null or p_unit_id = l_base then return round(p_qty, 6); end if;
    return round(AFD_CORE.convert_qty(p_company_id, p_item_id, p_unit_id, l_base, p_qty), 6);
  end;

  function is_stock_item(p_item_id in number) return boolean is
    l varchar2(20);
  begin
    select item_type into l from AFD_ITEMS where item_id = p_item_id;
    return l = 'STOCK';
  end;

  -- Available stock that is not reserved and not in an expired, quarantined or blocked batch.
  function free_qty(p_item_id in number, p_warehouse_id in number, p_date in date default trunc(sysdate)) return number is
    l_avail number; l_bad number; l_res number;
  begin
    select nvl(max(available_qty), 0), nvl(max(reserved_qty), 0) into l_avail, l_res
      from AFD_INV_ITEM_WH where item_id = p_item_id and warehouse_id = p_warehouse_id;
    select nvl(sum(b.qty_on_hand), 0) into l_bad
      from AFD_INV_BALANCES b join AFD_INV_BATCHES t on t.batch_id = b.batch_id
     where b.item_id = p_item_id and b.warehouse_id = p_warehouse_id and b.stock_status = 'AVAILABLE' and b.qty_on_hand > 0
       and (t.batch_status <> 'RELEASED' or t.expiry_date < p_date);
    return l_avail - l_bad - l_res;
  end;

  function unit_cost(p_item_id in number, p_warehouse_id in number) return number is
    l number;
  begin
    select max(avg_cost) into l from AFD_INV_ITEM_WH where item_id = p_item_id and warehouse_id = p_warehouse_id;
    if nvl(l, 0) = 0 then
      select max(avg_cost) keep (dense_rank last order by last_movement_id nulls first) into l
        from AFD_INV_ITEM_WH where item_id = p_item_id and avg_cost > 0;
    end if;
    return nvl(l, 0);
  end;

  function location_for_role(p_warehouse_id in number, p_role in varchar2) return number is
    l number;
  begin
    select min(location_id) keep (dense_rank first order by pick_sequence nulls last, location_code) into l
      from AFD_STORAGE_LOCATIONS
     where warehouse_id = p_warehouse_id and location_role = p_role and status = 'ACTIVE' and stock_allowed = 'Y';
    return l;
  end;

  function default_location(p_item_id in number, p_warehouse_id in number) return number is
    l number;
  begin
    select max(location_id) into l from AFD_INV_ITEM_LOCATIONS where item_id = p_item_id and warehouse_id = p_warehouse_id and is_default = 'Y';
    if l is null then l := location_for_role(p_warehouse_id, 'STORAGE'); end if;
    if l is null then l := location_for_role(p_warehouse_id, 'RECEIVING'); end if;
    return l;
  end;

  function find_batch(p_company_id in number, p_item_id in number, p_batch_no in varchar2) return number is
    l number;
  begin
    select max(batch_id) into l from AFD_INV_BATCHES where company_id = p_company_id and item_id = p_item_id and batch_no = trim(p_batch_no);
    return l;
  end;

  function item_label(p_item_id in number) return varchar2 is
    l varchar2(300);
  begin
    select item_code || ' ' || item_name into l from AFD_ITEMS where item_id = p_item_id;
    return l;
  exception when no_data_found then return 'item ' || p_item_id;
  end;

  function wh_label(p_warehouse_id in number) return varchar2 is
    l varchar2(300);
  begin
    select warehouse_code into l from AFD_WAREHOUSES where warehouse_id = p_warehouse_id;
    return l;
  exception when no_data_found then return 'warehouse ' || p_warehouse_id;
  end;

  function loc_label(p_location_id in number) return varchar2 is
    l varchar2(300);
  begin
    select w.warehouse_code || '/' || l.location_code into l from AFD_STORAGE_LOCATIONS l join AFD_WAREHOUSES w on w.warehouse_id = l.warehouse_id
     where l.location_id = p_location_id;
    return l;
  exception when no_data_found then return 'location ' || p_location_id;
  end;

  procedure prepare_warehouse(p_warehouse_id in number) is
    w AFD_WAREHOUSES%rowtype;
  begin
    select * into w from AFD_WAREHOUSES where warehouse_id = p_warehouse_id;
    assert_cap(w.company_id, 'ADMIN');
    -- Written as a Purchase master (AFD_STORAGE_LOCATIONS); its row trigger requires Purchase administrator access
    -- unless the company administrator works with the development owner account.
    for r in (select 'RCV' c, 'Receiving area' n, 'RECEIVING' rl, 'AREA' k from dual union all
              select 'QUA', 'Quarantine area', 'QUARANTINE', 'AREA' from dual union all
              select 'REJ', 'Rejected material area', 'REJECTED', 'AREA' from dual union all
              select 'DMG', 'Damaged stock area', 'DAMAGED', 'AREA' from dual union all
              select 'DSP', 'Dispatch area', 'DISPATCH', 'AREA' from dual union all
              select 'TRN', 'In transit (inbound)', 'TRANSIT', 'AREA' from dual) loop
      insert into AFD_STORAGE_LOCATIONS (company_id, warehouse_id, location_code, location_name, location_kind, location_role)
      select w.company_id, w.warehouse_id, r.c, r.n, r.k, r.rl from dual
       where not exists (select 1 from AFD_STORAGE_LOCATIONS where warehouse_id = w.warehouse_id and location_role = r.rl)
         and not exists (select 1 from AFD_STORAGE_LOCATIONS where warehouse_id = w.warehouse_id and location_code = r.c);
    end loop;
    AFD_CORE.history(w.company_id, 'WAREHOUSE', w.warehouse_id, w.warehouse_code, 'PREPARED', null, null,
                     'Standard inventory areas created where missing', 'INVENTORY');
  end;

  ---------------------------------------------------------------- reservations
  function availability_json(p_item_id in number, p_warehouse_id in number) return clob is
    l clob; w AFD_INV_ITEM_WH%rowtype; l_co number; l_exp number;
  begin
    select max(company_id) into l_co from AFD_WAREHOUSES where warehouse_id = p_warehouse_id;
    assert_cap(l_co, 'VIEWER');
    assert_wh(p_warehouse_id, 'VIEW');
    begin
      select * into w from AFD_INV_ITEM_WH where item_id = p_item_id and warehouse_id = p_warehouse_id;
    exception when no_data_found then
      w.available_qty := 0; w.quarantine_qty := 0; w.rejected_qty := 0; w.damaged_qty := 0; w.blocked_qty := 0;
      w.expired_qty := 0; w.in_transit_qty := 0; w.reserved_qty := 0; w.allocated_qty := 0; w.stock_value := 0;
    end;
    select nvl(sum(expected_qty), 0) into l_exp from AFD_INV_EXPECTED_V where item_id = p_item_id and warehouse_id = p_warehouse_id;
    select json_object('item_id' value p_item_id, 'warehouse_id' value p_warehouse_id,
                       'on_hand' value w.available_qty + w.quarantine_qty + w.rejected_qty + w.damaged_qty + w.blocked_qty + w.expired_qty,
                       'available' value w.available_qty, 'reserved' value w.reserved_qty, 'allocated' value w.allocated_qty,
                       'free' value free_qty(p_item_id, p_warehouse_id), 'quarantine' value w.quarantine_qty,
                       'in_transit' value w.in_transit_qty, 'expected' value l_exp returning clob)
      into l from dual;
    return l;
  end;

  function reserve(p_item_id in number, p_warehouse_id in number, p_qty in number, p_unit_id in number default null,
                   p_source_module in varchar2 default 'INVENTORY', p_source_doc_type in varchar2 default null,
                   p_source_doc_id in number default null, p_source_line_id in number default null,
                   p_source_ref in varchar2 default null, p_expires_at in timestamp with time zone default null,
                   p_batch_id in number default null, p_partial in varchar2 default 'N',
                   p_request_key in varchar2 default null) return number is
    l_co number; l_id number;
  begin
    select max(company_id) into l_co from AFD_WAREHOUSES where warehouse_id = p_warehouse_id;
    assert_any(l_co, 'RECEIVER,REQUESTER');
    assert_wh(p_warehouse_id, 'OPERATE');
    if not is_stock_item(p_item_id) then AFD_CORE.fail('Only stock items can be reserved.'); end if;
    AFD_INV_STOCK.enter;
    begin
      l_id := AFD_INV_STOCK.reserve(l_co, p_item_id, p_warehouse_id, to_base(l_co, p_item_id, p_unit_id, p_qty), p_batch_id,
                                    p_source_module, p_source_doc_type, p_source_doc_id, p_source_line_id, p_source_ref, p_expires_at,
                                    p_request_key, p_partial);
      AFD_CORE.history(l_co, 'STOCK_RESERVATION', l_id, null, 'RESERVED', null, 'ACTIVE', p_source_ref, c_module);
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
    return l_id;
  end;

  function lock_res(p_reservation_id in number) return AFD_INV_RESERVATIONS%rowtype is
    r AFD_INV_RESERVATIONS%rowtype;
  begin
    select * into r from AFD_INV_RESERVATIONS where reservation_id = p_reservation_id;
    assert_any(r.company_id, 'RECEIVER,REQUESTER');
    assert_wh(r.warehouse_id, 'OPERATE');
    return r;
  exception when no_data_found then AFD_CORE.fail('Reservation not found.');
  end;

  procedure allocate(p_reservation_id in number, p_qty in number default null) is
    r AFD_INV_RESERVATIONS%rowtype := lock_res(p_reservation_id);
  begin
    assert_cap(r.company_id, 'RECEIVER');
    AFD_INV_STOCK.enter;
    begin
      AFD_INV_STOCK.allocate(p_reservation_id, p_qty);
      AFD_CORE.history(r.company_id, 'STOCK_RESERVATION', r.reservation_id, r.reservation_no, 'ALLOCATED', null, null, null, c_module);
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
  end;

  procedure release(p_reservation_id in number, p_qty in number default null, p_reason in varchar2 default null) is
    r AFD_INV_RESERVATIONS%rowtype := lock_res(p_reservation_id);
  begin
    AFD_INV_STOCK.enter;
    begin
      AFD_INV_STOCK.lock_iw(r.company_id, r.item_id, r.warehouse_id);
      AFD_INV_STOCK.release(p_reservation_id, p_qty);
      AFD_CORE.history(r.company_id, 'STOCK_RESERVATION', r.reservation_id, r.reservation_no, 'RELEASED', null, null,
                       nvl(p_reason, 'Released ' || nvl(to_char(p_qty), 'all open quantity')), c_module);
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
  end;

  procedure cancel_reservation(p_reservation_id in number, p_reason in varchar2) is
    r AFD_INV_RESERVATIONS%rowtype := lock_res(p_reservation_id);
  begin
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for cancelling the reservation.'); end if;
    AFD_INV_STOCK.enter;
    begin
      AFD_INV_STOCK.lock_iw(r.company_id, r.item_id, r.warehouse_id);
      AFD_INV_STOCK.release(p_reservation_id, null, 'CANCELLED');
      AFD_CORE.history(r.company_id, 'STOCK_RESERVATION', r.reservation_id, r.reservation_no, 'CANCELLED', 'ACTIVE', 'CANCELLED', p_reason, c_module);
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
  end;

  function expire_reservations(p_company_id in number) return number is
    n pls_integer := 0;
  begin
    assert_cap(p_company_id, 'VIEWER');
    AFD_INV_STOCK.enter;
    begin
      for r in (select distinct item_id, warehouse_id from AFD_INV_RESERVATIONS
                 where company_id = p_company_id and res_status = 'ACTIVE' and expires_at < systimestamp
                 order by item_id, warehouse_id) loop
        AFD_INV_STOCK.lock_iw(p_company_id, r.item_id, r.warehouse_id);   -- releases what is due
        n := n + 1;
      end loop;
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
    return n;
  end;

  ---------------------------------------------------------------- batches and serials
  procedure batch_status(p_batch_id in number, p_status in varchar2, p_reason in varchar2) is
    b AFD_INV_BATCHES%rowtype;
  begin
    select * into b from AFD_INV_BATCHES where batch_id = p_batch_id for update;
    assert_cap(b.company_id, 'INSPECTOR');
    if p_status not in ('RELEASED','QUARANTINE','BLOCKED','RECALLED') then AFD_CORE.fail('Unknown batch status.'); end if;
    if p_status <> 'RELEASED' and trim(p_reason) is null then AFD_CORE.fail('Enter the reason for holding or recalling the batch.'); end if;
    AFD_INV_STOCK.enter;
    begin
      AFD_INV_STOCK.set_batch(p_batch_id, p_status, p_reason, null, null, null, false);
      AFD_CORE.history(b.company_id, 'BATCH', b.batch_id, b.batch_no, 'BATCH_' || p_status, b.batch_status, p_status, p_reason, c_module);
      if p_status = 'RECALLED' then
        AFD_CORE.notify(b.company_id, 'INVENTORY', 'Batch recalled: ' || b.batch_no,
                        item_label(b.item_id) || ' batch ' || b.batch_no || ' was recalled. Trace it on the batch traceability page.',
                        p_capability => 'RECEIVER', p_doc_type => 'BATCH', p_doc_id => b.batch_id);
      end if;
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
  end;

  procedure batch_dates(p_batch_id in number, p_mfg_date in date, p_expiry_date in date, p_supplier_batch_no in varchar2) is
    b AFD_INV_BATCHES%rowtype;
  begin
    select * into b from AFD_INV_BATCHES where batch_id = p_batch_id for update;
    assert_cap(b.company_id, 'INSPECTOR');
    if p_expiry_date < p_mfg_date then AFD_CORE.fail('The expiry date is before the manufacturing date.'); end if;
    AFD_INV_STOCK.enter;
    begin
      AFD_INV_STOCK.set_batch(p_batch_id, null, null, p_expiry_date, p_mfg_date, p_supplier_batch_no, true);
      AFD_CORE.history(b.company_id, 'BATCH', b.batch_id, b.batch_no, 'DATES_CHANGED', null, null,
                       'Expiry ' || nvl(to_char(b.expiry_date, 'YYYY-MM-DD'), '-') || ' -> ' || nvl(to_char(p_expiry_date, 'YYYY-MM-DD'), '-'), c_module);
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
  end;

  procedure serial_warranty(p_serial_id in number, p_start in date, p_end in date) is
    s AFD_INV_SERIALS%rowtype;
  begin
    select * into s from AFD_INV_SERIALS where serial_id = p_serial_id for update;
    assert_cap(s.company_id, 'RECEIVER');
    if p_end < p_start then AFD_CORE.fail('The warranty end is before its start.'); end if;
    AFD_INV_STOCK.enter;
    begin
      AFD_INV_STOCK.set_serial(p_serial_id, p_start, p_end);
    exception when others then AFD_INV_STOCK.leave; raise;
    end;
    AFD_INV_STOCK.leave;
  end;

  ---------------------------------------------------------------- reconciliation
  function reconcile_json(p_company_id in number) return clob is
    l clob; n_bal number; n_iw number; n_val number; n_lay number; n_ser number; n_res number;
  begin
    assert_cap(p_company_id, 'VIEWER');
    -- 1. Ledger quantity per balance key = balance quantity.
    select count(*) into n_bal from (
      select nvl(l.k, b.k) k from
        (select location_id || ':' || item_id || ':' || nvl(batch_id, 0) || ':' || stock_status k, sum(qty_base) q
           from AFD_INV_LEDGER where company_id = p_company_id group by location_id, item_id, nvl(batch_id, 0), stock_status) l
        full join
        (select location_id || ':' || item_id || ':' || nvl(batch_id, 0) || ':' || stock_status k, qty_on_hand q
           from AFD_INV_BALANCES where company_id = p_company_id) b on b.k = l.k
       where nvl(l.q, 0) <> nvl(b.q, 0));
    -- 2. Balances per item-warehouse and status = item-warehouse position.
    select count(*) into n_iw from AFD_INV_ITEM_WH w
     where w.company_id = p_company_id
       and (w.available_qty  <> (select nvl(sum(qty_on_hand), 0) from AFD_INV_BALANCES b where b.item_id = w.item_id and b.warehouse_id = w.warehouse_id and b.stock_status = 'AVAILABLE')
         or w.quarantine_qty <> (select nvl(sum(qty_on_hand), 0) from AFD_INV_BALANCES b where b.item_id = w.item_id and b.warehouse_id = w.warehouse_id and b.stock_status = 'QUARANTINE')
         or w.rejected_qty   <> (select nvl(sum(qty_on_hand), 0) from AFD_INV_BALANCES b where b.item_id = w.item_id and b.warehouse_id = w.warehouse_id and b.stock_status = 'REJECTED')
         or w.damaged_qty    <> (select nvl(sum(qty_on_hand), 0) from AFD_INV_BALANCES b where b.item_id = w.item_id and b.warehouse_id = w.warehouse_id and b.stock_status = 'DAMAGED')
         or w.blocked_qty    <> (select nvl(sum(qty_on_hand), 0) from AFD_INV_BALANCES b where b.item_id = w.item_id and b.warehouse_id = w.warehouse_id and b.stock_status = 'BLOCKED')
         or w.expired_qty    <> (select nvl(sum(qty_on_hand), 0) from AFD_INV_BALANCES b where b.item_id = w.item_id and b.warehouse_id = w.warehouse_id and b.stock_status = 'EXPIRED')
         or w.in_transit_qty <> (select nvl(sum(qty_on_hand), 0) from AFD_INV_BALANCES b where b.item_id = w.item_id and b.warehouse_id = w.warehouse_id and b.stock_status = 'IN_TRANSIT'));
    -- 3. Ledger value per item-warehouse = stock value.
    select count(*) into n_val from AFD_INV_ITEM_WH w
     where w.company_id = p_company_id
       and w.stock_value <> (select nvl(sum(value_base), 0) from AFD_INV_LEDGER l where l.item_id = w.item_id and l.warehouse_id = w.warehouse_id);
    -- 4. FIFO: remaining layer value and quantity = stock value and quantity.
    select count(*) into n_lay from AFD_INV_ITEM_WH w
     where w.company_id = p_company_id
       and exists (select 1 from AFD_INV_SETTINGS st where st.company_id = w.company_id and st.costing_method = 'FIFO')
       and (w.stock_value <> (select nvl(sum(value_remaining), 0) from AFD_INV_COST_LAYERS c where c.item_id = w.item_id and c.warehouse_id = w.warehouse_id)
         or (w.available_qty + w.quarantine_qty + w.rejected_qty + w.damaged_qty + w.blocked_qty + w.expired_qty + w.in_transit_qty)
            <> (select nvl(sum(qty_remaining), 0) from AFD_INV_COST_LAYERS c where c.item_id = w.item_id and c.warehouse_id = w.warehouse_id));
    -- 5. Serial-tracked stock: serials in stock per balance = balance quantity.
    select count(*) into n_ser from AFD_INV_BALANCES b join AFD_ITEMS i on i.item_id = b.item_id
     where b.company_id = p_company_id and i.serial_tracked = 'Y'
       and b.qty_on_hand <> (select count(*) from AFD_INV_SERIALS s where s.location_id = b.location_id and s.item_id = b.item_id
                                and s.stock_status = b.stock_status and decode(s.batch_id, b.batch_id, 1) = 1
                                and s.serial_status in ('IN_STOCK','IN_TRANSIT'));
    -- 6. Open reservations and allocations = item-warehouse reserved and allocated quantities.
    select count(*) into n_res from AFD_INV_ITEM_WH w
     where w.company_id = p_company_id
       and (w.reserved_qty <> (select nvl(sum(reserved_qty - consumed_qty - released_qty), 0) from AFD_INV_RESERVATIONS r
                                where r.item_id = w.item_id and r.warehouse_id = w.warehouse_id and r.res_status = 'ACTIVE')
         or w.allocated_qty <> (select nvl(sum(a.qty), 0) from AFD_INV_ALLOCATIONS a join AFD_INV_RESERVATIONS r on r.reservation_id = a.reservation_id
                                 where r.item_id = w.item_id and r.warehouse_id = w.warehouse_id and a.alloc_status = 'OPEN'));
    select json_object('company_id' value p_company_id, 'ledger_vs_balances' value n_bal, 'balances_vs_positions' value n_iw,
                       'ledger_vs_value' value n_val, 'layers_vs_value' value n_lay, 'serials_vs_balances' value n_ser,
                       'reservations_vs_positions' value n_res,
                       'reconciled' value case when n_bal + n_iw + n_val + n_lay + n_ser + n_res = 0 then 'true' else 'false' end format json
                       returning clob)
      into l from dual;
    return l;
  end;
end AFD_INV;
/
