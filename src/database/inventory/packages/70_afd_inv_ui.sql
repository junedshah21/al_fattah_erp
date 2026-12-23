-- Inventory page helpers: document links, action availability, timelines, dashboard and availability panels.
-- Everything read here goes through the Inventory views, so pages show only the user's companies and warehouses.
create or replace package AFD_INV_UI authid definer as
  procedure handle_error(p_code in number, p_message in varchar2);
  function  doc_page(p_doc_type in varchar2) return number;
  function  doc_url(p_doc_type in varchar2, p_doc_id in number) return varchar2;
  function  list_page(p_doc_type in varchar2) return number;
  function  status_badge(p_status in varchar2) return varchar2;
  function  money(p_amount in number, p_currency in varchar2) return varchar2;
  function  qty(p_qty in number) return varchar2;
  -- 'Y' when the current user may perform the action on the document now (page button conditions).
  -- Actions: EDIT, SUBMIT, POST, CANCEL, REOPEN, REVERSE, RECEIVE, PUTAWAY, PRINT, FILL_EXPIRED.
  function  can(p_action in varchar2, p_doc_id in number) return varchar2;
  function  count_can(p_action in varchar2, p_count_id in number) return varchar2;
  function  res_can(p_action in varchar2, p_reservation_id in number) return varchar2;
  function  timeline_html(p_doc_type in varchar2, p_doc_id in number) return clob;
  function  related_html(p_doc_id in number) return clob;
  function  dashboard_html return clob;
  function  warehouse_cards_html return clob;
  function  availability_html(p_item_id in number, p_warehouse_id in number default null) return clob;
  function  status_of(p_kind in varchar2, p_id in number) return varchar2;
  -- Barcode / scan lookup: item barcode, SKU, item code, batch, serial or location code. JSON {kind,id,label,url}.
  function  scan_lookup(p_code in varchar2) return clob;
  function  doc_types_lov return varchar2;
end AFD_INV_UI;
/
create or replace package body AFD_INV_UI as

  procedure handle_error(p_code in number, p_message in varchar2) is
  begin
    AFD_PUR_UI.handle_error(p_code, p_message);
  end;

  function doc_page(p_doc_type in varchar2) return number is
  begin
    return case
             when p_doc_type = 'STOCK_COUNT' then 40602
             when p_doc_type = 'STOCK_RESERVATION' then 40502
             when p_doc_type = 'BATCH' then 40205
             when p_doc_type = 'SERIAL' then 40207
             when p_doc_type in ('OPENING_STOCK','INV_GOODS_RECEIPT','MATERIAL_RECEIPT','MATERIAL_ISSUE','MATERIAL_RETURN','STOCK_TRANSFER',
                                 'INTERNAL_MOVE','STOCK_ADJUSTMENT','STOCK_WRITE_OFF','DAMAGE_MOVEMENT','EXPIRY_MOVEMENT',
                                 'STOCK_RECLASSIFICATION','SUPPLIER_RETURN','QUALITY_RELEASE','COUNT_ADJUSTMENT','COST_ADJUSTMENT',
                                 'STOCK_REVERSAL') then 40301
           end;
  end;

  function list_page(p_doc_type in varchar2) return number is
  begin
    return case p_doc_type
             when 'OPENING_STOCK' then 40310 when 'MATERIAL_RECEIPT' then 40311 when 'INV_GOODS_RECEIPT' then 40312
             when 'MATERIAL_ISSUE' then 40313 when 'MATERIAL_RETURN' then 40314 when 'STOCK_TRANSFER' then 40315
             when 'INTERNAL_MOVE' then 40316 when 'STOCK_ADJUSTMENT' then 40317 when 'STOCK_WRITE_OFF' then 40318
             when 'DAMAGE_MOVEMENT' then 40319 when 'EXPIRY_MOVEMENT' then 40319 when 'STOCK_RECLASSIFICATION' then 40320
             when 'SUPPLIER_RETURN' then 40321 when 'QUALITY_RELEASE' then 40322 when 'COST_ADJUSTMENT' then 40323
             when 'STOCK_REVERSAL' then 40324 when 'COUNT_ADJUSTMENT' then 40600 else 40300 end;
  end;

  function doc_url(p_doc_type in varchar2, p_doc_id in number) return varchar2 is
    l_page number := doc_page(p_doc_type);
  begin
    if p_doc_id is null then return null; end if;
    if l_page is null then
      return AFD_PUR_UI.doc_url(p_doc_type, p_doc_id);   -- Purchase documents (source of receipts, landed costs)
    end if;
    return apex_page.get_url(p_page => l_page,
                             p_items => case l_page when 40301 then 'P40301_DOC_ID' when 40602 then 'P40602_COUNT_ID'
                                                    when 40502 then 'P40502_RESERVATION_ID' when 40205 then 'P40205_BATCH_ID'
                                                    when 40207 then 'P40207_SERIAL_ID' end,
                             p_values => p_doc_id);
  end;

  function status_badge(p_status in varchar2) return varchar2 is
  begin
    return AFD_PUR_UI.status_badge(p_status);
  end;

  function money(p_amount in number, p_currency in varchar2) return varchar2 is
  begin
    return AFD_PUR_UI.money(p_amount, p_currency);
  end;

  function qty(p_qty in number) return varchar2 is
  begin
    return rtrim(rtrim(to_char(nvl(p_qty, 0), 'FM999G999G999G990D999999'), '0'), '.,');
  end;

  function can(p_action in varchar2, p_doc_id in number) return varchar2 is
    d AFD_INV_DOCS_V%rowtype; l_ok boolean := false; n pls_integer;
    function cap(p in varchar2) return boolean is begin return AFD_INV.has_cap(d.company_id, p); end;
  begin
    begin
      select * into d from AFD_INV_DOCS_V where doc_id = p_doc_id;
    exception when no_data_found then return 'N';
    end;
    l_ok := case upper(p_action)
      when 'EDIT' then d.doc_status in ('DRAFT','REJECTED') and d.doc_type not in ('STOCK_REVERSAL','COUNT_ADJUSTMENT')
                       and (cap(AFD_INV_DOC.capability_for(d.doc_type))
                            or (d.doc_type in ('MATERIAL_ISSUE','MATERIAL_RETURN') and cap('REQUESTER')))
      when 'SUBMIT' then d.doc_status in ('DRAFT','REJECTED') and d.line_count > 0
                       and (cap(AFD_INV_DOC.capability_for(d.doc_type))
                            or (d.doc_type in ('MATERIAL_ISSUE','MATERIAL_RETURN') and cap('REQUESTER')))
      when 'POST' then d.doc_status in ('APPROVED') and cap(AFD_INV_DOC.capability_for(d.doc_type))
                       and AFD_INV.wh_access(d.warehouse_id, 'OPERATE')
      when 'CANCEL' then d.doc_status in ('DRAFT','SUBMITTED','APPROVED','REJECTED')
                       and not (d.source_module = 'PURCHASE' and d.doc_type in ('INV_GOODS_RECEIPT','SUPPLIER_RETURN','QUALITY_RELEASE'))
                       and (cap(AFD_INV_DOC.capability_for(d.doc_type)) or (d.doc_type in ('MATERIAL_ISSUE','MATERIAL_RETURN') and cap('REQUESTER')))
      when 'REOPEN' then d.doc_status in ('SUBMITTED','APPROVED','REJECTED')
                       and (cap(AFD_INV_DOC.capability_for(d.doc_type)) or (d.doc_type in ('MATERIAL_ISSUE','MATERIAL_RETURN') and cap('REQUESTER')))
      when 'REVERSE' then d.doc_status in ('POSTED','DISPATCHED','PARTIALLY_RECEIVED','RECEIVED') and d.doc_type <> 'STOCK_REVERSAL'
                       and d.reversed_by_no is null and nvl(d.source_module, 'INVENTORY') <> 'PURCHASE'
                       and cap(AFD_INV_DOC.capability_for(d.doc_type)) and AFD_INV.wh_access(d.warehouse_id, 'OPERATE')
      when 'RECEIVE' then d.doc_type = 'STOCK_TRANSFER' and d.doc_status in ('DISPATCHED','PARTIALLY_RECEIVED') and cap('RECEIVER')
                       and AFD_INV.wh_access(d.to_warehouse_id, 'OPERATE')
      when 'PUTAWAY' then d.doc_status = 'POSTED' and cap('RECEIVER')
                       and d.doc_type in ('INV_GOODS_RECEIPT','MATERIAL_RECEIPT','QUALITY_RELEASE','OPENING_STOCK','MATERIAL_RETURN')
      when 'FILL_EXPIRED' then d.doc_type = 'EXPIRY_MOVEMENT' and d.doc_status = 'DRAFT' and cap('RECEIVER')
      when 'PRINT' then true
      else false end;
    return case when l_ok then 'Y' else 'N' end;
  end;

  function count_can(p_action in varchar2, p_count_id in number) return varchar2 is
    c AFD_INV_COUNTS_V%rowtype; l_ok boolean;
  begin
    begin
      select * into c from AFD_INV_COUNTS_V where count_id = p_count_id;
    exception when no_data_found then return 'N';
    end;
    l_ok := case upper(p_action)
      when 'ENTER' then c.count_status in ('IN_PROGRESS','RECOUNT') and AFD_INV.has_cap(c.company_id, 'RECEIVER')
      when 'SUBMIT' then c.count_status in ('IN_PROGRESS','RECOUNT') and AFD_INV.has_cap(c.company_id, 'RECEIVER')
      when 'RECOUNT' then c.count_status = 'SUBMITTED' and c.adjustment_doc_id is null and AFD_INV.has_cap(c.company_id, 'ADMIN')
      when 'POST' then c.count_status = 'SUBMITTED' and (c.adjustment_doc_id is null or c.adjustment_status = 'CANCELLED')
                       and AFD_INV.has_cap(c.company_id, 'RECEIVER')
      when 'CANCEL' then c.count_status in ('DRAFT','IN_PROGRESS','SUBMITTED','RECOUNT')
                       and nvl(c.adjustment_status, 'CANCELLED') in ('CANCELLED','DRAFT','REJECTED') and AFD_INV.has_cap(c.company_id, 'RECEIVER')
      else false end;
    return case when l_ok then 'Y' else 'N' end;
  end;

  function res_can(p_action in varchar2, p_reservation_id in number) return varchar2 is
    r AFD_INV_RESERVATIONS_V%rowtype; l_ok boolean;
  begin
    begin
      select * into r from AFD_INV_RESERVATIONS_V where reservation_id = p_reservation_id;
    exception when no_data_found then return 'N';
    end;
    l_ok := r.res_status = 'ACTIVE' and AFD_INV.wh_access(r.warehouse_id, 'OPERATE') and case upper(p_action)
      when 'ALLOCATE' then AFD_INV.has_cap(r.company_id, 'RECEIVER') and r.allocated_qty < r.open_qty
      when 'PICK' then AFD_INV.has_cap(r.company_id, 'RECEIVER') and r.allocated_qty > 0
      when 'ISSUE' then AFD_INV.has_cap(r.company_id, 'RECEIVER') and r.open_qty > 0
      when 'RELEASE' then (AFD_INV.has_cap(r.company_id, 'RECEIVER') or AFD_INV.has_cap(r.company_id, 'REQUESTER')) and r.open_qty > 0
      when 'CANCEL' then AFD_INV.has_cap(r.company_id, 'RECEIVER') or AFD_INV.has_cap(r.company_id, 'REQUESTER')
      else false end;
    return case when l_ok then 'Y' else 'N' end;
  end;

  function timeline_html(p_doc_type in varchar2, p_doc_id in number) return clob is
    l clob; n pls_integer := 0;
  begin
    if p_doc_id is null then return null; end if;
    l := '<div class="af-timeline"><h3 class="af-section-title">Approvals</h3><ol class="af-timeline__list">';
    for t in (select t.cycle_no, t.level_no, t.level_name, t.status, t.acted_by, t.acted_at, t.comments, t.due_at
                from AFD_APPROVAL_TASKS t
               where t.doc_type = p_doc_type and t.doc_id = p_doc_id and t.module_code = 'INVENTORY'
                 and t.company_id in (select company_id from AFD_INV_MY_COMPANIES_V)
               order by t.cycle_no desc, t.level_no) loop
      n := n + 1;
      l := l || '<li class="af-timeline__item af-timeline__item--' || lower(t.status) || '"><strong>Cycle ' || t.cycle_no
             || ' · Level ' || t.level_no || ' · ' || apex_escape.html(t.level_name) || '</strong> ' || status_badge(t.status)
             || case when t.acted_by is not null then '<span class="af-muted"> by ' || apex_escape.html(t.acted_by) || ' · '
                     || to_char(t.acted_at, 'YYYY-MM-DD HH24:MI') || ' UTC</span>' end
             || case when t.comments is not null then '<p>' || apex_escape.html(t.comments) || '</p>' end || '</li>';
    end loop;
    if n = 0 then l := l || '<li class="af-muted">No approval requested.</li>'; end if;
    l := l || '</ol><h3 class="af-section-title">History</h3><ol class="af-timeline__list">';
    n := 0;
    for h in (select action, to_status, remarks, performed_by, performed_at from AFD_INV_HISTORY_V
               where doc_type = p_doc_type and doc_id = p_doc_id order by history_id desc fetch first 40 rows only) loop
      n := n + 1;
      l := l || '<li class="af-timeline__item"><strong>' || apex_escape.html(initcap(replace(h.action, '_', ' '))) || '</strong>'
             || case when h.to_status is not null then ' ' || status_badge(h.to_status) end
             || '<span class="af-muted"> ' || apex_escape.html(h.performed_by) || ' · ' || to_char(h.performed_at, 'YYYY-MM-DD HH24:MI') || ' UTC</span>'
             || case when h.remarks is not null then '<p>' || apex_escape.html(h.remarks) || '</p>' end || '</li>';
    end loop;
    if n = 0 then l := l || '<li class="af-muted">No history yet.</li>'; end if;
    return l || '</ol></div>';
  end;

  function related_html(p_doc_id in number) return clob is
    l clob; n pls_integer := 0;
    procedure item(p_label varchar2, p_type varchar2, p_id number, p_no varchar2, p_status varchar2) is
      u varchar2(4000);
    begin
      begin u := doc_url(p_type, p_id); exception when others then u := null; end;
      n := n + 1;
      l := l || '<li><span class="af-muted">' || apex_escape.html(p_label) || '</span> '
             || case when u is not null then '<a href="' || apex_escape.html_attribute(u) || '">' || apex_escape.html(nvl(p_no, '#' || p_id)) || '</a>'
                     else apex_escape.html(nvl(p_no, '#' || p_id)) end
             || case when p_status is not null then ' ' || status_badge(p_status) end || '</li>';
    end;
  begin
    if p_doc_id is null then return null; end if;
    l := '<ul class="af-related-docs">';
    for d in (select * from AFD_INV_DOCS_V where doc_id = p_doc_id) loop
      if d.doc_type = 'STOCK_REVERSAL' then
        null;   -- the reversed document is listed below
      elsif d.source_doc_id is not null and d.source_module = 'PURCHASE' then
        item('Purchase source', d.source_doc_type, d.source_doc_id, d.source_doc_no, null);
      elsif d.source_doc_type = 'STOCK_COUNT' then
        item('Count', 'STOCK_COUNT', d.source_doc_id, d.source_doc_no, null);
      elsif d.source_doc_type = 'STOCK_RESERVATION' then
        item('Reservation', 'STOCK_RESERVATION', d.source_doc_id, d.source_doc_no, null);
      elsif d.source_doc_id is not null then
        item('Source', d.source_doc_type, d.source_doc_id, d.source_doc_no, null);
      end if;
      if d.reversal_of_doc_id is not null then
        item('Reverses', nvl(d.source_doc_type, 'STOCK_REVERSAL'), d.reversal_of_doc_id, d.reversal_of_no, null);
      end if;
      for x in (select doc_id, doc_type, doc_no, doc_status, doc_label from AFD_INV_DOCS_V
                 where (reversal_of_doc_id = d.doc_id) or (source_module = 'INVENTORY' and source_doc_id = d.doc_id and source_doc_type = d.doc_type)
                    or (d.source_module = 'PURCHASE' and source_module = 'PURCHASE' and source_doc_id = d.source_doc_id
                        and source_doc_type = d.source_doc_type and doc_id <> d.doc_id)
                 order by doc_id) loop
        item(x.doc_label, x.doc_type, x.doc_id, x.doc_no, x.doc_status);
      end loop;
    end loop;
    if n = 0 then l := l || '<li class="af-muted">No related documents.</li>'; end if;
    return l || '</ul>';
  end;

  function dashboard_html return clob is
    l clob; n pls_integer := 0;
    procedure kpi(p_label varchar2, p_value varchar2, p_page number, p_tone varchar2 default null) is
    begin
      l := l || '<a class="af-kpi' || case when p_tone is not null then ' af-kpi--' || p_tone end || '" href="'
             || apex_escape.html_attribute(apex_page.get_url(p_page => p_page)) || '"><div><span class="af-kpi__label">'
             || apex_escape.html(p_label) || '</span><strong class="af-kpi__value">' || apex_escape.html(p_value) || '</strong></div></a>';
    end;
  begin
    for d in (select * from AFD_INV_KPI_V order by company_name) loop
      n := n + 1;
      l := l || '<section class="af-pur-company"><h2 class="af-section-title">' || apex_escape.html(d.company_name) || '</h2><div class="af-kpis">';
      kpi('Stock value', money(d.stock_value, d.base_currency), 40210);
      kpi('Items in stock', d.items_in_stock, 40200);
      kpi('Low stock', d.low_stock, 40700, case when d.low_stock > 0 then 'warning' end);
      kpi('Out of stock', d.out_of_stock, 40700, case when d.out_of_stock > 0 then 'attention' end);
      kpi('Near expiry', d.near_expiry, 40906, case when d.near_expiry > 0 then 'warning' end);
      kpi('Expired', d.expired, 40906, case when d.expired > 0 then 'attention' end);
      kpi('Quarantine quantity', qty(d.quarantine_qty), 40200);
      kpi('Reserved quantity', qty(d.reserved_qty), 40500);
      kpi('In transit', qty(d.in_transit_qty), 40403);
      kpi('Transfers to receive', d.transfers_to_receive, 40403, case when d.transfers_to_receive > 0 then 'attention' end);
      kpi('Lines to put away', d.putaway_lines, 40401);
      kpi('My approvals', d.my_approvals, 40002, case when d.my_approvals > 0 then 'attention' end);
      kpi('Purchase events waiting', d.integration_waiting, 40800, case when d.integration_waiting > 0 then 'warning' end);
      kpi('Negative balances', d.negative_balances, 40907, case when d.negative_balances > 0 then 'attention' end);
      kpi('Open counts', d.open_counts, 40600);
      kpi('Open recommendations', d.open_recommendations, 40700);
      l := l || '</div></section>';
    end loop;
    if n = 0 then
      l := '<div class="af-callout af-callout--info"><div>No company is available to you for Inventory. A company administrator grants '
        || 'Inventory access on the Inventory access page.</div></div>';
    end if;
    return l;
  end;

  function warehouse_cards_html return clob is
    l clob; n pls_integer := 0;
  begin
    l := '<div class="af-wh-cards">';
    for w in (select o.*, (select count(*) from AFD_INV_PUTAWAY_V p where p.warehouse_id = o.warehouse_id) putaway,
                     (select count(*) from AFD_INV_PENDING_V p where p.next_action = 'RECEIVE'
                         and p.doc_id in (select doc_id from AFD_INV_DOCS where to_warehouse_id = o.warehouse_id)) to_receive,
                     (select count(*) from AFD_INV_COUNTS_V k where k.warehouse_id = o.warehouse_id and k.count_status in ('IN_PROGRESS','SUBMITTED','RECOUNT')) counts,
                     (select operating_status from AFD_WAREHOUSES x where x.warehouse_id = o.warehouse_id) ops,
                     (select c.base_currency from AFD_INV_MY_COMPANIES_V c where c.company_id = o.company_id) cur
                from AFD_INV_OCCUPANCY_V o order by o.warehouse_code) loop
      n := n + 1;
      l := l || '<article class="af-wh-card"><header><a href="' || apex_escape.html_attribute(apex_page.get_url(p_page => 40200,
                 p_items => 'P40200_WAREHOUSE_ID', p_values => w.warehouse_id)) || '"><strong>' || apex_escape.html(w.warehouse_code)
             || '</strong> ' || apex_escape.html(w.warehouse_name) || '</a> ' || status_badge(w.ops) || '</header><dl>'
             || '<dt>Stock value</dt><dd>' || money(w.stock_value, w.cur) || '</dd>'
             || '<dt>Locations used</dt><dd>' || w.occupied_locations || ' / ' || w.locations || '</dd>'
             || case when w.capacity_pct is not null then '<dt>Capacity used</dt><dd>' || w.capacity_pct || ' %</dd>' end
             || '<dt>To put away</dt><dd>' || w.putaway || '</dd><dt>To receive</dt><dd>' || w.to_receive || '</dd>'
             || '<dt>Open counts</dt><dd>' || w.counts || '</dd></dl></article>';
    end loop;
    if n = 0 then l := l || '<p class="af-muted">No warehouse is available to you.</p>'; end if;
    return l || '</div>';
  end;

  function availability_html(p_item_id in number, p_warehouse_id in number default null) return clob is
    l clob; n pls_integer := 0;
  begin
    if p_item_id is null then return null; end if;
    l := '<table class="af-table af-avail"><thead><tr><th>Warehouse</th><th class="u-tR">On hand</th><th class="u-tR">Available</th>'
      || '<th class="u-tR">Reserved</th><th class="u-tR">Free</th><th class="u-tR">Quarantine</th><th class="u-tR">In transit</th>'
      || '<th class="u-tR">Expected</th><th class="u-tR">Value</th></tr></thead><tbody>';
    for s in (select * from AFD_INV_STOCK_V where item_id = p_item_id and (p_warehouse_id is null or warehouse_id = p_warehouse_id)
               order by warehouse_code) loop
      n := n + 1;
      l := l || '<tr><td>' || apex_escape.html(s.warehouse_code) || '</td><td class="u-tR">' || qty(s.on_hand_qty) || '</td><td class="u-tR">'
             || qty(s.available_qty) || '</td><td class="u-tR">' || qty(s.reserved_qty) || '</td><td class="u-tR"><strong>' || qty(s.free_qty)
             || '</strong></td><td class="u-tR">' || qty(s.quarantine_qty) || '</td><td class="u-tR">' || qty(s.in_transit_qty) || '</td><td class="u-tR">'
             || qty(s.expected_qty) || '</td><td class="u-tR">' || money(s.stock_value, s.base_currency) || '</td></tr>';
    end loop;
    if n = 0 then l := l || '<tr><td colspan="9" class="af-muted">No stock of this item in your warehouses.</td></tr>'; end if;
    return l || '</tbody></table>';
  end;

  function status_of(p_kind in varchar2, p_id in number) return varchar2 is
    l varchar2(30);
  begin
    case upper(p_kind)
      when 'DOC' then select max(doc_status) into l from AFD_INV_DOCS_V where doc_id = p_id;
      when 'COUNT' then select max(count_status) into l from AFD_INV_COUNTS_V where count_id = p_id;
      when 'RESERVATION' then select max(res_status) into l from AFD_INV_RESERVATIONS_V where reservation_id = p_id;
      when 'BATCH' then select max(batch_status) into l from AFD_INV_BATCHES_V where batch_id = p_id;
      when 'DOC_TYPE' then select max(doc_type) into l from AFD_INV_DOCS_V where doc_id = p_id;
      when 'REC' then select max(rec_status) into l from AFD_INV_REPLENISHMENT_V where rec_id = p_id;
      when 'REC_TYPE' then select max(rec_type) into l from AFD_INV_REPLENISHMENT_V where rec_id = p_id;
      when 'EVENT' then select max(proc_status) into l from AFD_INV_EVENTS_V where event_id = p_id;
      -- 'Y' when the company has Purchase receipts that are not in stock yet (historical reconciliation).
      when 'RECON_PENDING' then select case when count(*) > 0 then 'Y' else 'N' end into l from AFD_INV_PUR_RECON_V where company_id = p_id;
      else l := null;
    end case;
    return l;
  end;

  function scan_lookup(p_code in varchar2) return clob is
    l_code varchar2(200) := trim(p_code); l clob;
    procedure found(p_kind varchar2, p_id number, p_label varchar2, p_url varchar2) is
    begin
      select json_object('kind' value p_kind, 'id' value p_id, 'label' value p_label, 'url' value p_url) into l from dual;
    end;
  begin
    if l_code is null then return '{"kind":"NONE"}'; end if;
    for r in (select i.item_id, i.item_label from AFD_INV_ITEMS_V i
               where i.item_code = l_code or i.sku = l_code
                  or i.item_id in (select b.item_id from AFD_INV_ITEM_BARCODES b where b.barcode = l_code and b.status = 'ACTIVE'
                                      and b.company_id in (select company_id from AFD_INV_MY_COMPANIES_V))
               fetch first 1 rows only) loop
      found('ITEM', r.item_id, r.item_label, apex_page.get_url(p_page => 40201, p_items => 'P40201_ITEM_ID', p_values => r.item_id));
      return l;
    end loop;
    for r in (select serial_id, item_code || ' serial ' || serial_no lbl from AFD_INV_SERIALS_V where serial_no = l_code fetch first 1 rows only) loop
      found('SERIAL', r.serial_id, r.lbl, doc_url('SERIAL', r.serial_id));
      return l;
    end loop;
    for r in (select batch_id, item_code || ' batch ' || batch_no lbl from AFD_INV_BATCHES_V where batch_no = l_code fetch first 1 rows only) loop
      found('BATCH', r.batch_id, r.lbl, doc_url('BATCH', r.batch_id));
      return l;
    end loop;
    for r in (select location_id, location_label from AFD_INV_LOCATIONS_V where location_code = l_code or location_label = l_code
               fetch first 1 rows only) loop
      found('LOCATION', r.location_id, r.location_label, apex_page.get_url(p_page => 40406, p_items => 'P40406_LOCATION_ID', p_values => r.location_id));
      return l;
    end loop;
    for r in (select doc_id, doc_type, doc_no from AFD_INV_DOCS_V where doc_no = l_code fetch first 1 rows only) loop
      found('DOCUMENT', r.doc_id, r.doc_no, doc_url(r.doc_type, r.doc_id));
      return l;
    end loop;
    return '{"kind":"NONE"}';
  end;

  function doc_types_lov return varchar2 is
  begin
    return 'OPENING_STOCK,MATERIAL_RECEIPT,MATERIAL_ISSUE,MATERIAL_RETURN,STOCK_TRANSFER,INTERNAL_MOVE,STOCK_ADJUSTMENT,STOCK_WRITE_OFF,'
        || 'DAMAGE_MOVEMENT,EXPIRY_MOVEMENT,STOCK_RECLASSIFICATION,SUPPLIER_RETURN,COST_ADJUSTMENT';
  end;
end AFD_INV_UI;
/
