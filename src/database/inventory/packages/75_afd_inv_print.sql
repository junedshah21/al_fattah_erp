-- Inventory documents for printing with the shared AFD_PRINT renderer and the Configuration document templates
-- (template type = document type, e.g. STOCK_TRANSFER). Read only through the Inventory views, so a document is
-- printed only for a user who may view its company and warehouse. The browser prints to paper or PDF.
create or replace package AFD_INV_PRINT authid definer as
  c_types constant varchar2(600) := 'OPENING_STOCK,INV_GOODS_RECEIPT,MATERIAL_RECEIPT,MATERIAL_ISSUE,MATERIAL_RETURN,STOCK_TRANSFER,'
    || 'TRANSFER_RECEIPT,DISPATCH_NOTE,INTERNAL_MOVE,STOCK_ADJUSTMENT,STOCK_WRITE_OFF,DAMAGE_MOVEMENT,EXPIRY_MOVEMENT,STOCK_RECLASSIFICATION,'
    || 'SUPPLIER_RETURN,QUALITY_RELEASE,COUNT_ADJUSTMENT,COST_ADJUSTMENT,STOCK_REVERSAL,STOCK_COUNT,COUNT_VARIANCE,BATCH_TRACE,STOCK_VALUATION';
  function document(p_doc_type in varchar2, p_doc_id in number, p_language in varchar2 default null) return AFD_PRINT.t_doc;
  function html(p_doc_type in varchar2, p_doc_id in number, p_language in varchar2 default null) return clob;
  function page_html(p_doc_type in varchar2, p_doc_id in number, p_language in varchar2 default null) return clob;
end AFD_INV_PRINT;
/
create or replace package body AFD_INV_PRINT as
  function d(p in date) return varchar2 is begin return to_char(p, 'YYYY-MM-DD'); end;
  function q(p in number) return varchar2 is begin return AFD_INV_UI.qty(p); end;
  function m(p in number, c in varchar2) return varchar2 is begin return AFD_INV_UI.money(p, c); end;
  function st(p in varchar2) return varchar2 is begin return initcap(replace(p, '_', ' ')); end;
  function lang(p in varchar2) return varchar2 is begin return lower(coalesce(p, apex_util.get_session_lang, 'en')); end;

  function document(p_doc_type in varchar2, p_doc_id in number, p_language in varchar2 default null) return AFD_PRINT.t_doc is
    x AFD_PRINT.t_doc; r AFD_PRINT.t_row; l_found boolean := false; l_cur varchar2(3);
    procedure head(p_company in number, p_type in varchar2, p_title in varchar2, p_no in varchar2) is
    begin
      x.company_id := p_company; x.doc_type := p_type; x.title := p_title; x.doc_no := p_no; x.language := lang(p_language);
      l_found := true;
      select max(base_currency) into l_cur from AFD_INV_MY_COMPANIES_V where company_id = p_company;
    end;
  begin
    if p_doc_type in ('STOCK_COUNT','COUNT_VARIANCE') then
      for c in (select * from AFD_INV_COUNTS_V where count_id = p_doc_id) loop
        head(c.company_id, p_doc_type, case p_doc_type when 'STOCK_COUNT' then 'Count sheet' else 'Count variance report' end, c.count_no);
        AFD_PRINT.field(x, 'warehouse', 'Warehouse', c.warehouse_code);
        AFD_PRINT.field(x, 'count_type', 'Count type', st(c.count_type) || ' · ' || st(c.count_mode) || case when c.blind_count = 'Y' then ' · blind' end);
        AFD_PRINT.field(x, 'scope', 'Scope', coalesce(c.location_code, c.item_code, c.category_name, 'Whole warehouse'));
        AFD_PRINT.field(x, 'snapshot', 'Snapshot', to_char(c.snapshot_at, 'YYYY-MM-DD HH24:MI'));
        AFD_PRINT.field(x, 'assigned_to', 'Assigned to', c.assigned_to);
        AFD_PRINT.field(x, 'status', 'Status', st(c.count_status));
        AFD_PRINT.col(x, 'location', 'Location'); AFD_PRINT.col(x, 'item', 'Item'); AFD_PRINT.col(x, 'batch', 'Batch');
        if p_doc_type = 'STOCK_COUNT' then
          if c.blind_count = 'N' then AFD_PRINT.col(x, 'book', 'Book quantity', 'num'); end if;
          AFD_PRINT.col(x, 'counted', 'Counted', 'num'); AFD_PRINT.col(x, 'unit', 'Unit');
        else
          AFD_PRINT.col(x, 'book', 'Snapshot', 'num'); AFD_PRINT.col(x, 'counted', 'Final count', 'num');
          AFD_PRINT.col(x, 'variance', 'Variance', 'num'); AFD_PRINT.col(x, 'value', 'Variance value', 'num');
        end if;
        for l in (select * from AFD_INV_COUNT_LINES_V where count_id = c.count_id
                    and (p_doc_type = 'STOCK_COUNT' or nvl(variance_qty, 0) <> 0) order by location_code, item_code) loop
          r.delete;
          r('location') := l.location_code; r('item') := l.item_code || ' ' || l.item_name; r('batch') := l.batch_no;
          r('book') := q(l.snapshot_qty); r('counted') := case when l.final_qty is not null then q(l.final_qty) end; r('unit') := l.unit_code;
          r('variance') := q(l.variance_qty); r('value') := to_char(l.variance_value, 'FM999G999G999G990D00');
          AFD_PRINT.add_row(x, r);
        end loop;
        if p_doc_type = 'COUNT_VARIANCE' then AFD_PRINT.total(x, 'variance_value', 'Net variance value', m(c.variance_value, l_cur)); end if;
      end loop;
    elsif p_doc_type = 'BATCH_TRACE' then
      for b in (select * from AFD_INV_BATCHES_V where batch_id = p_doc_id) loop
        head(b.company_id, p_doc_type, 'Batch traceability', b.batch_no);
        AFD_PRINT.field(x, 'item', 'Item', b.item_code || ' ' || b.item_name);
        AFD_PRINT.field(x, 'supplier_batch', 'Supplier batch', b.supplier_batch_no);
        AFD_PRINT.field(x, 'mfg_date', 'Manufactured', d(b.mfg_date));
        AFD_PRINT.field(x, 'expiry_date', 'Expiry', d(b.expiry_date));
        AFD_PRINT.field(x, 'status', 'Status', st(b.batch_status) || nvl2(b.status_reason, ' - ' || b.status_reason, ''));
        AFD_PRINT.field(x, 'source', 'Received by', b.source_doc_no);
        AFD_PRINT.field(x, 'on_hand', 'On hand', q(b.qty_on_hand));
        AFD_PRINT.col(x, 'date', 'Date'); AFD_PRINT.col(x, 'doc', 'Document'); AFD_PRINT.col(x, 'movement', 'Movement');
        AFD_PRINT.col(x, 'location', 'Location'); AFD_PRINT.col(x, 'status', 'Stock status'); AFD_PRINT.col(x, 'qty', 'Quantity', 'num');
        for g in (select * from AFD_INV_LEDGER_V where batch_id = b.batch_id order by movement_id) loop
          r.delete;
          r('date') := d(g.posting_date); r('doc') := g.doc_no; r('movement') := st(g.movement_type);
          r('location') := g.warehouse_code || '/' || g.location_code; r('status') := st(g.stock_status); r('qty') := q(g.qty_base);
          AFD_PRINT.add_row(x, r);
        end loop;
      end loop;
    elsif p_doc_type = 'STOCK_VALUATION' then
      -- p_doc_id = warehouse id
      for w in (select * from AFD_INV_MY_WAREHOUSES_V where warehouse_id = p_doc_id) loop
        head(w.company_id, p_doc_type, 'Stock valuation', w.warehouse_code || ' ' || to_char(sysdate, 'YYYY-MM-DD'));
        AFD_PRINT.field(x, 'warehouse', 'Warehouse', w.warehouse_label);
        for s in (select costing_method from AFD_INV_SETTINGS where company_id = w.company_id) loop
          AFD_PRINT.field(x, 'costing', 'Costing method', st(s.costing_method));
        end loop;
        AFD_PRINT.field(x, 'as_of', 'As of', to_char(sysdate, 'YYYY-MM-DD HH24:MI'));
        AFD_PRINT.col(x, 'category', 'Category'); AFD_PRINT.col(x, 'item', 'Item'); AFD_PRINT.col(x, 'qty', 'Quantity', 'num');
        AFD_PRINT.col(x, 'cost', 'Average cost', 'num'); AFD_PRINT.col(x, 'value', 'Value', 'num');
        for v in (select * from AFD_INV_VALUATION_V where warehouse_id = w.warehouse_id order by category_name, item_code) loop
          r.delete;
          r('category') := v.category_name; r('item') := v.item_code || ' ' || v.item_name; r('qty') := q(v.on_hand_qty + v.in_transit_qty);
          r('cost') := to_char(v.avg_cost, 'FM999G999G990D0099'); r('value') := to_char(v.stock_value, 'FM999G999G999G990D00');
          AFD_PRINT.add_row(x, r);
        end loop;
        for t in (select sum(stock_value) v from AFD_INV_VALUATION_V where warehouse_id = w.warehouse_id) loop
          AFD_PRINT.total(x, 'total', 'Total stock value', m(t.v, l_cur));
        end loop;
      end loop;
    else
      for h in (select * from AFD_INV_DOCS_V where doc_id = p_doc_id) loop
        head(h.company_id, case when p_doc_type in ('TRANSFER_RECEIPT','DISPATCH_NOTE') then p_doc_type else h.doc_type end,
             case p_doc_type when 'TRANSFER_RECEIPT' then 'Transfer receipt' when 'DISPATCH_NOTE' then 'Dispatch note' else h.doc_label end,
             h.doc_no);
        AFD_PRINT.field(x, 'doc_date', 'Date', d(h.doc_date));
        AFD_PRINT.field(x, 'status', 'Status', st(h.doc_status));
        AFD_PRINT.field(x, 'warehouse', case when h.to_warehouse_code is not null then 'From warehouse' else 'Warehouse' end, h.warehouse_code);
        AFD_PRINT.field(x, 'to_warehouse', 'To warehouse', h.to_warehouse_code);
        AFD_PRINT.field(x, 'purpose', 'Purpose', st(h.purpose));
        AFD_PRINT.field(x, 'reference', 'Reference', h.reference_no);
        AFD_PRINT.field(x, 'source', 'Source document', h.source_doc_no);
        AFD_PRINT.field(x, 'reverses', 'Reverses', h.reversal_of_no);
        AFD_PRINT.field(x, 'requested_by', 'Requested by', h.requested_by);
        AFD_PRINT.field(x, 'posted', 'Posted', case when h.posted_at is not null then to_char(h.posted_at, 'YYYY-MM-DD HH24:MI') || ' · ' || h.posted_by end);
        AFD_PRINT.field(x, 'remarks', 'Remarks', h.remarks);
        AFD_PRINT.col(x, 'line', 'Line', 'num'); AFD_PRINT.col(x, 'item', 'Item'); AFD_PRINT.col(x, 'qty', 'Quantity', 'num');
        AFD_PRINT.col(x, 'unit', 'Unit'); AFD_PRINT.col(x, 'from', 'From'); AFD_PRINT.col(x, 'to', 'To'); AFD_PRINT.col(x, 'batch', 'Batch / serials');
        if p_doc_type = 'TRANSFER_RECEIPT' then AFD_PRINT.col(x, 'received', 'Received', 'num'); end if;
        if p_doc_type not in ('DISPATCH_NOTE','TRANSFER_RECEIPT') then AFD_PRINT.col(x, 'value', 'Value', 'num'); end if;
        for l in (select * from AFD_INV_DOC_LINES_V where doc_id = h.doc_id order by line_no) loop
          r.delete;
          r('line') := l.line_no; r('item') := l.item_code || ' ' || l.item_name; r('qty') := q(l.quantity); r('unit') := l.unit_code;
          r('from') := trim(l.from_location || ' ' || st(l.from_status)); r('to') := trim(l.to_location || ' ' || st(l.to_status));
          r('batch') := trim(l.batch_no || case when l.serial_numbers is not null then ' ' || replace(l.serial_numbers, chr(10), ', ') end);
          r('received') := q(l.received_qty); r('value') := to_char(l.line_value, 'FM999G999G999G990D00');
          AFD_PRINT.add_row(x, r);
        end loop;
        if p_doc_type not in ('DISPATCH_NOTE','TRANSFER_RECEIPT') then AFD_PRINT.total(x, 'total', 'Total value', m(h.total_value, h.base_currency)); end if;
      end loop;
    end if;
    if not l_found then
      raise_application_error(-20100, 'The document was not found or is not in your companies or warehouses.');
    end if;
    return x;
  end;

  function html(p_doc_type in varchar2, p_doc_id in number, p_language in varchar2 default null) return clob is
  begin
    return AFD_PRINT.render(document(p_doc_type, p_doc_id, p_language));
  end;

  function page_html(p_doc_type in varchar2, p_doc_id in number, p_language in varchar2 default null) return clob is
    x AFD_PRINT.t_doc; l_id number; l_label varchar2(400);
  begin
    x := document(p_doc_type, p_doc_id, p_language);
    l_id := AFD_PRINT.template_id(x.company_id, x.doc_type, x.language);
    if l_id is null then
      l_label := 'Built-in layout (no active template for this document type)';
    else
      select template_name || ' (' || template_code || ', version ' || version_no || ')' into l_label
        from AFD_CFG_DOCUMENT_TEMPLATES where doc_template_id = l_id;
    end if;
    return '<p class="af-print-template af-no-print">Layout: ' || apex_escape.html(l_label)
        || '. Templates are maintained in Configuration, Document templates, for the document type ' || apex_escape.html(x.doc_type)
        || '. Use the browser''s Print command to print or save as PDF.</p>' || AFD_PRINT.render(x);
  exception
    when others then
      if sqlcode in (-20100, -20000) then
        return '<div class="af-callout af-callout--warning"><div>' || apex_escape.html(regexp_replace(sqlerrm, '^ORA-[0-9]+: ', '')) || '</div></div>';
      end if;
      raise;
  end;
end AFD_INV_PRINT;
/
