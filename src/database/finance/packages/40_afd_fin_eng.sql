-- Al Fattah ERP — Finance: the central accounting engine. It reads the business events that Purchase, Inventory and
-- Sales write to the shared outbox AFD_INTEGRATION_EVENTS (target FINANCE) and turns each into at most one balanced
-- journal (and its open items), exactly once: AFD_FIN_EVENT_LOG has one row per event, processing locks that row,
-- and AFD_FIN_JOURNALS has a unique source key per business source. Nothing is posted automatically during
-- installation: events created before the company's go-live date are HISTORICAL and are posted only one by one, by a
-- financial controller, after a preview. Rules: docs/finance/ACCOUNTING_RULES.md.
create or replace package AFD_FIN_ENG authid definer as
  -- Adds the log rows of new FINANCE events of the company (PENDING, or HISTORICAL before go-live). Returns the count.
  function  sync(p_company_id in number) return number;
  -- Processes pending events of the company in event order (accountant). Returns the number of events handled.
  function  process_pending(p_company_id in number, p_max in number default 500) return number;
  -- Processes one FAILED or PENDING event again; a financial controller may give another posting date.
  procedure retry_event(p_event_id in number, p_posting_date in date default null);
  -- Dry run of one event (any state that is not yet posted): the journal it would post, as JSON. Nothing is kept.
  function  preview(p_event_id in number, p_posting_date in date default null) return clob;
  -- Historical reconciliation: JSON list of the HISTORICAL events of the company with totals; read only.
  function  historical_preview(p_company_id in number) return clob;
  -- Posts one HISTORICAL event after review (financial controller; reason recorded).
  procedure historical_apply(p_event_id in number, p_reason in varchar2, p_posting_date in date default null);
  -- Marks an event as needing no posting (financial controller; reason recorded), e.g. accounted for outside the system.
  procedure mark_not_applicable(p_event_id in number, p_reason in varchar2);
  procedure voucher_posted(p_voucher_id in number) accessible by (package AFD_FIN_APAR);
  procedure voucher_cancelled(p_voucher_id in number) accessible by (package AFD_FIN_APAR);
  -- Counts by status for the integration monitor.
  function  status_count(p_company_id in number, p_status in varchar2) return number;
end AFD_FIN_ENG;
/
create or replace package body AFD_FIN_ENG as
  e_wait exception; pragma exception_init(e_wait, -20120);
  type t_res is record (status varchar2(20), journal_id number, voucher_id number, amount_base number, note varchar2(400));
  g_date date;   -- posting date override of the current run

  function msg(p_err in varchar2) return varchar2 is
  begin
    return substr(regexp_replace(p_err, '^ORA-2[0-9]{4}: ', ''), 1, 2000);
  end;

  procedure wait_for(p_text in varchar2) is
  begin
    raise_application_error(-20120, p_text);
  end;

  -- Top-level payload values (JSON paths in SQL must be literals, so PL/SQL reads the payload with JSON_OBJECT_T).
  function jobj(p_payload in clob) return json_object_t is
  begin
    return json_object_t.parse(p_payload);
  end;

  function jnum(p_payload in clob, p_key in varchar2) return number is
  begin
    return jobj(p_payload).get_number(p_key);
  end;

  function jstr(p_payload in clob, p_key in varchar2) return varchar2 is
  begin
    return substr(jobj(p_payload).get_string(p_key), 1, 400);
  end;

  function jdate(p_payload in clob, p_key in varchar2) return date is
    l varchar2(40) := jstr(p_payload, p_key);
  begin
    return case when l is not null then to_date(substr(l, 1, 10), 'YYYY-MM-DD') end;
  end;

  function pdate(p_date in date) return date is
  begin
    return trunc(nvl(g_date, p_date));
  end;

  function src_key(e in AFD_INTEGRATION_EVENTS%rowtype) return varchar2 is
  begin
    return 'EV:' || e.event_id;
  end;

  function new_j(e in AFD_INTEGRATION_EVENTS%rowtype, p_date in date, p_currency in varchar2, p_rate in number, p_text in varchar2,
                 p_doc_type in varchar2 default null, p_doc_id in number default null, p_doc_no in varchar2 default null) return number is
  begin
    return AFD_FIN_GL.new_journal(e.company_id, 'AUTO', p_date, nvl(p_currency, AFD_FIN.base_currency(e.company_id)), p_rate,
                                  p_text, e.source_module, nvl(p_doc_type, e.source_doc_type), nvl(p_doc_id, e.source_doc_id),
                                  nvl(p_doc_no, e.source_doc_no), src_key(e), e.event_id);
  end;

  function acct(p_co in number, p_role in varchar2, p_date in date, p_cat in number default null, p_wh in number default null,
                p_tax in number default null, p_ptype in varchar2 default null, p_pid in number default null) return number is
  begin
    return AFD_FIN.account(p_co, p_role, p_date, p_cat, p_wh, p_tax, p_ptype, p_pid);
  end;

  function category_of(p_item_id in number) return number is
    l number;
  begin
    if p_item_id is null then return null; end if;
    select category_id into l from AFD_ITEMS where item_id = p_item_id;
    return l;
  exception when no_data_found then return null;
  end;

  function is_stock(p_item_id in number) return boolean is
  begin
    return p_item_id is not null and AFD_INV.is_stock_item(p_item_id);
  exception when no_data_found then return false;
  end;

  procedure grni(p_co in number, p_po_line in number, p_supplier in number, p_kind in varchar2, p_qty in number, p_value in number,
                 p_journal in number, p_event in number, p_src_line in number, p_date in date) is
  begin
    if nvl(p_qty, 0) = 0 and nvl(p_value, 0) = 0 then return; end if;
    AFD_FIN.enter;
    begin
      insert into AFD_FIN_GRNI_LEDGER (company_id, po_line_id, supplier_id, entry_kind, quantity, value_base, journal_id, event_id,
                                       source_line_id, entry_date)
      values (p_co, p_po_line, p_supplier, p_kind, nvl(p_qty, 0), nvl(p_value, 0), p_journal, p_event, p_src_line, p_date);
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
  end;

  -- Net quantity and value still credited to GRNI for a purchase order line (receipts minus invoices and returns).
  procedure grni_open(p_po_line in number, p_qty out number, p_val out number, p_direct out number) is
  begin
    select nvl(sum(case when entry_kind not in ('DIRECT','DIRECT_MATCH') then quantity end), 0),
           nvl(sum(case when entry_kind not in ('DIRECT','DIRECT_MATCH') then value_base end), 0),
           nvl(sum(case entry_kind when 'DIRECT' then quantity when 'DIRECT_MATCH' then -quantity end), 0)
      into p_qty, p_val, p_direct
      from AFD_FIN_GRNI_LEDGER g
     where g.po_line_id = p_po_line
       and exists (select 1 from AFD_FIN_JOURNALS j where j.journal_id = g.journal_id and j.doc_status = 'POSTED');
  end;

  function expense_account(p_co in number, p_po_line_id in number, p_item_id in number, p_date in date) return number is
    l number;
  begin
    if p_po_line_id is not null then
      select max(account_ref_id) into l from AFD_PUR_ORDER_LINES where po_line_id = p_po_line_id;
      if l is not null and AFD_FIN.account_ok(p_co, l) then return l; end if;
    end if;
    return acct(p_co, 'PURCHASE_EXPENSE', p_date, category_of(p_item_id));
  end;

  ---------------------------------------------------------------- Inventory
  -- A stock issue or return belongs to a sale when it is the Sales dispatch issue or the Sales return receipt
  -- (recorded by Sales in AFD_SAL_INV_LINKS): its value is cost of goods sold, never consumption.
  function sales_linked(p_doc_id in number) return boolean is
    n number;
  begin
    select count(*) into n from AFD_SAL_INV_LINKS
     where inv_doc_id = p_doc_id and link_kind in ('ISSUE','RETURN_RECEIPT') and sales_doc_type in ('DELIVERY_NOTE','SALES_RETURN');
    return n > 0;
  end;

  function inv_offset_role(d in AFD_INV_DOCS%rowtype) return varchar2 is
    o AFD_INV_DOCS%rowtype;
  begin
    if d.reversal_of_doc_id is not null then
      select * into o from AFD_INV_DOCS where doc_id = d.reversal_of_doc_id;
      return inv_offset_role(o);
    end if;
    if d.doc_type in ('MATERIAL_ISSUE','MATERIAL_RETURN') and (d.source_module = 'SALES' or sales_linked(d.doc_id)) then
      return 'COGS';
    end if;
    return case
      when d.doc_type = 'OPENING_STOCK' then 'OPENING_BALANCE_EQUITY'
      when d.doc_type = 'INV_GOODS_RECEIPT' and d.source_module = 'PURCHASE' then 'GRNI'
      when d.doc_type in ('INV_GOODS_RECEIPT','MATERIAL_RECEIPT') then 'STOCK_RECEIPT_CLEARING'
      when d.doc_type in ('MATERIAL_ISSUE','MATERIAL_RETURN') then 'STOCK_CONSUMPTION'
      when d.doc_type = 'SUPPLIER_RETURN' then 'GRNI'
      when d.doc_type in ('STOCK_TRANSFER','STOCK_RECLASSIFICATION','INTERNAL_MOVE','QUALITY_RELEASE') then 'NONE'
      when d.doc_type = 'COST_ADJUSTMENT' and d.source_module = 'PURCHASE' then 'LANDED_COST_CLEARING'
      else 'STOCK_ADJUSTMENT' end;
  end;

  function h_inv_value(e in AFD_INTEGRATION_EVENTS%rowtype) return t_res is
    l_key number := jnum(e.payload, 'doc_id'); r t_res; d AFD_INV_DOCS%rowtype; l_role varchar2(30); l_date date; l_j number; l_line number; l_sum number := 0;
    l_acc number; l_cat number; l_net number; l_no varchar2(30); n pls_integer := 0;
    type t_map is table of number index by varchar2(30);
    l_by_acc t_map; k varchar2(30);
  begin
    select * into d from AFD_INV_DOCS where doc_id = l_key;
    l_role := inv_offset_role(d);
    l_date := pdate(nvl(jdate(e.payload, 'posting_date'), d.doc_date));
    -- net movement per ledger account first: a transfer between locations of one account posts nothing
    for x in (select item_id, warehouse_id, movement_type, value, inventory_account_id
                from json_table(e.payload, '$.lines[*]' columns (item_id number path '$.item_id', warehouse_id number path '$.warehouse_id',
                                movement_type varchar2(30) path '$.movement_type', value number path '$.value',
                                inventory_account_id number path '$.inventory_account_id'))) loop
      if nvl(x.value, 0) <> 0 then
        l_cat := category_of(x.item_id);
        l_acc := null;
        if x.movement_type like 'TRANSIT%' then
          l_acc := AFD_FIN.account(e.company_id, 'INVENTORY_IN_TRANSIT', l_date, l_cat, x.warehouse_id, p_required => false);
        end if;
        l_acc := nvl(l_acc, acct(e.company_id, 'INVENTORY', l_date, l_cat, x.warehouse_id));
        k := to_char(l_acc);
        l_by_acc(k) := case when l_by_acc.exists(k) then l_by_acc(k) else 0 end + x.value;
        l_sum := l_sum + x.value;
      end if;
    end loop;
    l_sum := AFD_FIN.round_base(e.company_id, l_sum);
    if l_role = 'NONE' and l_sum <> 0 then
      AFD_CORE.fail('The stock values of ' || d.doc_no || ' do not net to zero (' || l_sum || '); a transfer or reclassification must.');
    end if;
    k := l_by_acc.first;
    while k is not null loop
      if AFD_FIN.round_base(e.company_id, l_by_acc(k)) <> 0 then n := n + 1; end if;
      k := l_by_acc.next(k);
    end loop;
    if n = 0 then
      r.status := 'NOT_APPLICABLE'; r.amount_base := 0;
      r.note := 'No ledger movement: ' || case when l_sum = 0 and l_role = 'NONE' then 'stock moved between locations of the same ledger account'
                                               else 'zero value' end;
      return r;
    end if;
    l_j := new_j(e, l_date, null, 1, substr(initcap(replace(d.doc_type, '_', ' ')) || ' ' || d.doc_no, 1, 400), d.doc_type, d.doc_id, d.doc_no);
    k := l_by_acc.first;
    while k is not null loop
      l_net := AFD_FIN.round_base(e.company_id, l_by_acc(k));
      l_line := AFD_FIN_GL.line_signed(l_j, to_number(k), l_net, 'Stock ' || d.doc_no, 'INVENTORY');
      k := l_by_acc.next(k);
    end loop;
    if l_sum <> 0 then
      l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, l_role, l_date), -l_sum, initcap(replace(l_role, '_', ' ')) || ' ' || d.doc_no,
                                       l_role, p_cost_center_id => case when l_role = 'STOCK_CONSUMPTION' then d.cost_center_id end,
                                       p_project_id => case when l_role = 'STOCK_CONSUMPTION' then d.project_id end,
                                       p_party_type => case when l_role = 'GRNI' then 'SUPPLIER' end,
                                       p_party_id => case when l_role = 'GRNI' then d.supplier_id end);
    end if;
    l_no := AFD_FIN_GL.post_system(l_j);
    -- GRNI subledger: purchase stock receipts and supplier returns, per purchase order line
    if l_role = 'GRNI' then
      for g in (select rl.po_line_id, po.supplier_id, rl.receipt_line_id,
                       sum(AFD_CORE.convert_qty(e.company_id, l.item_id, l.unit_id, pl.unit_id, l.doc_qty)) qty, sum(l.value_base) val
                  from AFD_INV_LEDGER l
                  join AFD_PUR_RECEIPT_LINES rl on rl.receipt_line_id = l.source_line_id
                  join AFD_PUR_ORDER_LINES pl on pl.po_line_id = rl.po_line_id
                  join AFD_PUR_ORDERS po on po.po_id = pl.po_id
                 where l.doc_id = d.doc_id and l.source_module = 'PURCHASE' and d.doc_type = 'INV_GOODS_RECEIPT'
                 group by rl.po_line_id, po.supplier_id, rl.receipt_line_id) loop
        grni(e.company_id, g.po_line_id, g.supplier_id, case when d.reversal_of_doc_id is null then 'RECEIPT' else 'REVERSAL' end,
             g.qty, AFD_FIN.round_base(e.company_id, g.val), l_j, e.event_id, g.receipt_line_id, l_date);
      end loop;
    end if;
    r.status := 'POSTED'; r.journal_id := l_j; r.amount_base := abs(l_sum);
    return r;
  exception when no_data_found then AFD_CORE.fail('Inventory document ' || jnum(e.payload, 'doc_id') || ' not found.');
  end;

  function h_cost_variance(e in AFD_INTEGRATION_EVENTS%rowtype) return t_res is
    r t_res; l_var number := AFD_FIN.round_base(e.company_id, jnum(e.payload, 'variance')); l_date date := pdate(trunc(e.created_at));
    l_j number; l_line number; l_no varchar2(30);
  begin
    if nvl(l_var, 0) = 0 then r.status := 'NOT_APPLICABLE'; r.note := 'Zero variance'; return r; end if;
    l_j := new_j(e, l_date, null, 1, substr('Landed cost variance ' || e.source_doc_no || ': ' || jstr(e.payload, 'reason'), 1, 400));
    l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, 'PRICE_VARIANCE', l_date), l_var, 'Landed cost not capitalised', 'PRICE_VARIANCE');
    l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, 'LANDED_COST_CLEARING', l_date), -l_var, 'Landed cost clearing', 'LANDED_COST_CLEARING');
    l_no := AFD_FIN_GL.post_system(l_j);
    r.status := 'POSTED'; r.journal_id := l_j; r.amount_base := abs(l_var);
    return r;
  end;

  ---------------------------------------------------------------- Purchase
  function h_accrual(e in AFD_INTEGRATION_EVENTS%rowtype) return t_res is
    l_key number := jnum(e.payload, 'receipt_id'); r t_res; rc AFD_PUR_RECEIPTS%rowtype; po AFD_PUR_ORDERS%rowtype; l_date date; l_j number; l_line number; l_no varchar2(30);
    l_total number := 0; l_qty number; l_val number; q number; v number; dq number; l_match number; n pls_integer := 0;
  begin
    select * into rc from AFD_PUR_RECEIPTS where receipt_id = l_key;
    select * into po from AFD_PUR_ORDERS where po_id = rc.po_id;
    l_date := pdate(nvl(jdate(e.payload, 'receipt_date'), rc.receipt_date));
    for x in (select j.receipt_line_id, j.item_id, j.received_qty, j.unit_cost, rl.po_line_id, pl.cost_center_id, pl.project_id
                from json_table(e.payload, '$.lines[*]' columns (receipt_line_id number path '$.receipt_line_id', item_id number path '$.item_id',
                                received_qty number path '$.received_qty', unit_cost number path '$.unit_cost')) j
                join AFD_PUR_RECEIPT_LINES rl on rl.receipt_line_id = j.receipt_line_id
                join AFD_PUR_ORDER_LINES pl on pl.po_line_id = rl.po_line_id) loop
      -- stock items are valued and posted from the Inventory receipt (rule R1); only the rest is accrued here
      if not (e.event_type = 'GRNI_ACCRUAL' and is_stock(x.item_id)) and nvl(x.received_qty, 0) <> 0 then
        grni_open(x.po_line_id, q, v, dq);
        l_match := least(greatest(dq, 0), x.received_qty);     -- already expensed by an invoice that came first
        l_qty := x.received_qty - l_match;
        l_val := AFD_FIN.round_base(e.company_id, l_qty * x.unit_cost * po.exchange_rate);
        if l_j is null and l_val <> 0 then
          l_j := new_j(e, l_date, po.currency_code, po.exchange_rate, substr('Receipt accrual ' || rc.receipt_no, 1, 400),
                       'GOODS_RECEIPT', rc.receipt_id, rc.receipt_no);
        end if;
        if l_val <> 0 then
          l_line := AFD_FIN_GL.line_signed(l_j, expense_account(e.company_id, x.po_line_id, x.item_id, l_date), l_val,
                                           'Received ' || x.received_qty || ' (PO line ' || x.po_line_id || ')', 'PURCHASE_EXPENSE',
                                           p_cost_center_id => x.cost_center_id, p_project_id => x.project_id, p_item_id => x.item_id,
                                           p_amount_txn => l_qty * x.unit_cost);
          l_total := l_total + l_val; n := n + 1;
          grni(e.company_id, x.po_line_id, rc.supplier_id, 'RECEIPT', l_qty, l_val, l_j, e.event_id, x.receipt_line_id, l_date);
        end if;
        if l_match <> 0 then
          select max(journal_id) into v from AFD_FIN_GRNI_LEDGER where po_line_id = x.po_line_id and entry_kind = 'DIRECT';
          grni(e.company_id, x.po_line_id, rc.supplier_id, 'DIRECT_MATCH', l_match, 0, v, e.event_id, x.receipt_line_id, l_date);
          n := n + 1;
        end if;
      end if;
    end loop;
    if l_j is null then
      r.status := 'NOT_APPLICABLE';
      r.note := case when n > 0 then 'Already expensed by the supplier invoice that came first (matched).'
                     else 'Stock lines are posted from the Inventory receipt (rule R1).' end;
      return r;
    end if;
    l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, 'GRNI', l_date), -l_total, 'GRNI ' || rc.receipt_no, 'GRNI', 'SUPPLIER', rc.supplier_id);
    l_no := AFD_FIN_GL.post_system(l_j);
    r.status := 'POSTED'; r.journal_id := l_j; r.amount_base := l_total;
    return r;
  exception when no_data_found then AFD_CORE.fail('Purchase receipt ' || jnum(e.payload, 'receipt_id') || ' not found.');
  end;

  function h_receipt_reversed(e in AFD_INTEGRATION_EVENTS%rowtype) return t_res is
    r t_res; l_j number; l_rev number; l_date date := pdate(trunc(e.created_at));
  begin
    select max(l.journal_id) into l_j from AFD_FIN_EVENT_LOG l join AFD_INTEGRATION_EVENTS x on x.event_id = l.event_id
     where x.company_id = e.company_id and x.event_type in ('GRNI_ACCRUAL','SERVICE_ACCRUAL') and x.source_doc_id = e.source_doc_id
       and x.source_doc_type = e.source_doc_type and l.fin_status = 'POSTED';
    if l_j is null then
      select count(*) into r.amount_base from AFD_FIN_EVENT_LOG l join AFD_INTEGRATION_EVENTS x on x.event_id = l.event_id
       where x.company_id = e.company_id and x.event_type in ('GRNI_ACCRUAL','SERVICE_ACCRUAL') and x.source_doc_id = e.source_doc_id
         and l.fin_status in ('PENDING','FAILED','HISTORICAL');
      if r.amount_base > 0 then wait_for('The accrual of this receipt is not posted yet.'); end if;
      r.status := 'NOT_APPLICABLE'; r.amount_base := 0; r.note := 'Nothing was accrued for this receipt.'; return r;
    end if;
    l_rev := AFD_FIN_GL.reverse_internal(l_j, l_date, 'Receipt ' || e.source_doc_no || ' reversed in Purchase');
    for g in (select * from AFD_FIN_GRNI_LEDGER where journal_id = l_j) loop
      grni(g.company_id, g.po_line_id, g.supplier_id, 'REVERSAL', -g.quantity, -g.value_base, l_rev, e.event_id, g.source_line_id, l_date);
    end loop;
    update AFD_FIN_EVENT_LOG set fin_status = 'REVERSED' where journal_id = l_j and fin_status = 'POSTED';
    select total_debit_base into r.amount_base from AFD_FIN_JOURNALS where journal_id = l_rev;
    r.status := 'POSTED'; r.journal_id := l_rev;
    return r;
  end;

  function tax_role(p_co in number, p_tax_id in number) return varchar2 is
    t AFD_FIN_TAX_RULES%rowtype;
  begin
    select * into t from AFD_FIN_TAX_RULES where company_id = p_co and tax_id = p_tax_id;
    return case when t.itc_eligible = 'N' then 'NON_RECOVERABLE_TAX' else 'INPUT_TAX' end;
  exception when no_data_found then return 'INPUT_TAX';
  end;

  function is_rcm(p_co in number, p_tax_id in number) return boolean is
    l varchar2(1);
  begin
    select reverse_charge into l from AFD_FIN_TAX_RULES where company_id = p_co and tax_id = p_tax_id;
    return l = 'Y';
  exception when no_data_found then return false;
  end;

  function h_ap_invoice(e in AFD_INTEGRATION_EVENTS%rowtype) return t_res is
    l_key number := jnum(e.payload, 'invoice_id'); r t_res; i AFD_PUR_INVOICES%rowtype; l_date date; l_j number; l_line number; l_no varchar2(30); l_rate number;
    l_debits number := 0; l_ap_base number; l_rcm number := 0; l_tax_left number; l_tax number; l_tax_base number; n_taxed pls_integer;
    k pls_integer := 0; q number; v number; dq number; l_match number; l_clear number; l_rem number; l_rem_val number; l_net_base number;
    l_unit_val number; l_item number; l_alloc number; l_var number; l_note varchar2(400); l_po_rate number;
  begin
    select * into i from AFD_PUR_INVOICES where invoice_id = l_key;
    l_date := pdate(i.invoice_date);
    l_rate := case when i.currency_code = AFD_FIN.base_currency(e.company_id) then 1 else i.exchange_rate end;
    l_j := new_j(e, l_date, i.currency_code, l_rate, substr('Supplier invoice ' || i.invoice_no || ' (' || i.supplier_invoice_no || ')', 1, 400),
                 'SUPPLIER_INVOICE', i.invoice_id, i.invoice_no);
    l_tax_left := i.tax_amount;
    select count(case when tax_rate > 0 then 1 end) into n_taxed from AFD_PUR_INVOICE_LINES where invoice_id = i.invoice_id;
    for l in (select il.*, pl.item_id, pl.quantity po_qty, pl.line_net po_net, pl.cost_center_id, pl.project_id, pl.unit_id po_unit
                from AFD_PUR_INVOICE_LINES il left join AFD_PUR_ORDER_LINES pl on pl.po_line_id = il.po_line_id
               where il.invoice_id = i.invoice_id order by il.line_no) loop
      l_net_base := AFD_FIN.round_base(e.company_id, l.line_net * l_rate);
      if l.po_line_id is not null and nvl(l.quantity, 0) > 0 then
        grni_open(l.po_line_id, q, v, dq);
        l_match := least(l.quantity, greatest(q, 0));
        l_clear := case when l_match = 0 then 0 when l_match = q then v else AFD_FIN.round_base(e.company_id, v * l_match / q) end;
        l_rem := l.quantity - l_match;
        l_rem_val := 0;
        if l_rem > 0 and (is_stock(l.item_id) or i.match_type = 'THREE_WAY') then
          -- invoiced before it is received: GRNI is debited at the order valuation and cleared by the receipt
          l_unit_val := case when nvl(l.po_qty, 0) > 0 then l.po_net / l.po_qty else l.unit_price end;
          select o.exchange_rate into l_po_rate from AFD_PUR_ORDERS o join AFD_PUR_ORDER_LINES ol on ol.po_id = o.po_id
           where ol.po_line_id = l.po_line_id;
          l_rem_val := AFD_FIN.round_base(e.company_id, l_rem * l_unit_val * l_po_rate);
          l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, 'GRNI', l_date), l_clear + l_rem_val, 'Clear GRNI PO line ' || l.po_line_id,
                                           'GRNI', 'SUPPLIER', i.supplier_id, p_item_id => l.item_id);
          grni(e.company_id, l.po_line_id, i.supplier_id, 'INVOICE', -l.quantity, -(l_clear + l_rem_val), l_j, e.event_id, l.invoice_line_id, l_date);
          l_debits := l_debits + l_clear + l_rem_val;
        else
          if l_clear <> 0 then
            l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, 'GRNI', l_date), l_clear, 'Clear GRNI PO line ' || l.po_line_id,
                                             'GRNI', 'SUPPLIER', i.supplier_id, p_item_id => l.item_id);
            grni(e.company_id, l.po_line_id, i.supplier_id, 'INVOICE', -l_match, -l_clear, l_j, e.event_id, l.invoice_line_id, l_date);
            l_debits := l_debits + l_clear;
          end if;
          if l_rem > 0 then
            -- non-stock line invoiced before receipt (two-way match): expensed now; a later receipt does not accrue it again
            v := AFD_FIN.round_base(e.company_id, l_net_base * l_rem / l.quantity);
            l_line := AFD_FIN_GL.line_signed(l_j, expense_account(e.company_id, l.po_line_id, l.item_id, l_date), v,
                                             nvl(l.description, 'Invoice line ' || l.line_no), 'PURCHASE_EXPENSE',
                                             p_cost_center_id => l.cost_center_id, p_project_id => l.project_id, p_item_id => l.item_id);
            grni(e.company_id, l.po_line_id, i.supplier_id, 'DIRECT', l_rem, 0, l_j, e.event_id, l.invoice_line_id, l_date);
            l_debits := l_debits + v;
          end if;
        end if;
      else
        l_line := AFD_FIN_GL.line_signed(l_j, expense_account(e.company_id, null, l.item_id, l_date), l_net_base,
                                         nvl(l.description, 'Invoice line ' || l.line_no), 'PURCHASE_EXPENSE',
                                         p_cost_center_id => l.cost_center_id, p_project_id => l.project_id);
        l_debits := l_debits + l_net_base;
      end if;
      -- tax per line; the last taxed line takes the rest so the lines add up to the invoice tax
      if nvl(l.tax_rate, 0) > 0 and i.tax_amount <> 0 then
        k := k + 1;
        l_tax := case when k = n_taxed then l_tax_left else round(l.line_net * l.tax_rate / 100, 2) end;
        l_tax_left := l_tax_left - l_tax;
        l_tax_base := AFD_FIN.round_base(e.company_id, l_tax * l_rate);
        l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, tax_role(e.company_id, l.tax_id), l_date, p_tax => l.tax_id), l_tax_base,
                                         'Tax ' || l.tax_rate || '%', tax_role(e.company_id, l.tax_id), p_tax_id => l.tax_id, p_amount_txn => l_tax);
        l_debits := l_debits + l_tax_base;
        if is_rcm(e.company_id, l.tax_id) then
          l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, 'RCM_PAYABLE', l_date), -l_tax_base, 'Reverse charge ' || l.tax_rate || '%',
                                           'RCM_PAYABLE', p_tax_id => l.tax_id, p_amount_txn => l_tax);
          l_rcm := l_rcm + l_tax;
        end if;
      end if;
    end loop;
    if l_tax_left <> 0 then AFD_CORE.fail('The invoice tax ' || i.tax_amount || ' has no taxed line to post to.'); end if;
    if nvl(i.freight_amount, 0) <> 0 then
      v := AFD_FIN.round_base(e.company_id, i.freight_amount * l_rate);
      l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, 'FREIGHT_IN', l_date), v, 'Freight', 'FREIGHT_IN', p_amount_txn => i.freight_amount);
      l_debits := l_debits + v;
    end if;
    -- payable (reverse charge tax is owed to the government, not the supplier)
    l_ap_base := AFD_FIN.round_base(e.company_id, (i.total_amount - l_rcm) * l_rate);
    l_debits := l_debits - AFD_FIN.round_base(e.company_id, l_rcm * l_rate);
    l_var := l_ap_base - l_debits;
    if l_var <> 0 then
      l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, 'PRICE_VARIANCE', l_date), l_var, 'Price and exchange variance', 'PRICE_VARIANCE',
                                       p_amount_txn => 0);
    end if;
    l_item := AFD_FIN_APAR.new_open_item(e.company_id, 'SUPPLIER', i.supplier_id, 'INVOICE', 'SUPPLIER_INVOICE', i.invoice_id, i.invoice_no,
                                         i.invoice_date, i.due_date, i.currency_code, l_rate, i.total_amount - l_rcm, l_ap_base,
                                         acct(e.company_id, 'AP_CONTROL', l_date, p_ptype => 'SUPPLIER', p_pid => i.supplier_id), l_j);
    l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, 'AP_CONTROL', l_date, p_ptype => 'SUPPLIER', p_pid => i.supplier_id), -l_ap_base,
                                     'Payable ' || i.supplier_invoice_no, 'AP_CONTROL', 'SUPPLIER', i.supplier_id,
                                     p_open_item_id => l_item, p_amount_txn => i.total_amount - l_rcm);
    l_no := AFD_FIN_GL.post_system(l_j);
    -- advances applied in Purchase settle the invoice when Finance holds the advance payment
    for a in (select aa.advance_id, sum(aa.amount) amt from AFD_PUR_ADVANCE_APPLICATIONS aa where aa.invoice_id = i.invoice_id group by aa.advance_id) loop
      declare l_adv number; begin
        select max(open_item_id) into l_adv from AFD_FIN_OPEN_ITEMS
         where company_id = e.company_id and doc_type = 'SUPPLIER_ADVANCE' and doc_id = a.advance_id and item_kind = 'ADVANCE'
           and item_status in ('OPEN','PARTIAL');
        if l_adv is not null then
          l_alloc := AFD_FIN_APAR.allocate_internal(l_item, l_adv, null, l_date);
        else
          l_note := substr(l_note || 'Advance #' || a.advance_id || ' (' || a.amt || ') applied in Purchase has no Finance payment yet; allocate it when recorded. ', 1, 400);
        end if;
      end;
    end loop;
    r.status := 'POSTED'; r.journal_id := l_j; r.amount_base := l_ap_base; r.note := l_note;
    return r;
  exception when no_data_found then AFD_CORE.fail('Supplier invoice ' || jnum(e.payload, 'invoice_id') || ' not found.');
  end;

  function h_ap_note(e in AFD_INTEGRATION_EVENTS%rowtype) return t_res is
    l_key number := jnum(e.payload, 'note_id'); r t_res; n AFD_PUR_NOTES%rowtype; l_rate number; l_date date; l_j number; l_line number; l_no varchar2(30); l_total_base number;
    l_tax_base number; l_net_base number := 0; l_item number; l_inv_item number; l_alloc number; l_sign number; l_v number;
  begin
    select * into n from AFD_PUR_NOTES where note_id = l_key;
    l_date := pdate(n.note_date);
    if n.currency_code = AFD_FIN.base_currency(e.company_id) then l_rate := 1;
    elsif n.invoice_id is not null then select exchange_rate into l_rate from AFD_PUR_INVOICES where invoice_id = n.invoice_id;
    else l_rate := AFD_CORE.fx_rate(e.company_id, n.currency_code, AFD_FIN.base_currency(e.company_id), n.note_date); end if;
    -- debit note: the supplier owes the company (negative item); credit note: the company owes more (positive item)
    l_sign := case n.note_type when 'DEBIT' then -1 else 1 end;
    l_total_base := AFD_FIN.round_base(e.company_id, n.total_amount * l_rate);
    l_tax_base := AFD_FIN.round_base(e.company_id, n.tax_amount * l_rate);
    l_j := new_j(e, l_date, n.currency_code, l_rate, substr(initcap(n.note_type) || ' note ' || n.note_no || ': ' || n.reason, 1, 400),
                 'PURCHASE_' || n.note_type || '_NOTE', n.note_id, n.note_no);
    l_item := AFD_FIN_APAR.new_open_item(e.company_id, 'SUPPLIER', n.supplier_id, n.note_type || '_NOTE', 'PURCHASE_' || n.note_type || '_NOTE',
                                         n.note_id, n.note_no, n.note_date, n.note_date, n.currency_code, l_rate, l_sign * n.total_amount,
                                         l_sign * l_total_base, acct(e.company_id, 'AP_CONTROL', l_date, p_ptype => 'SUPPLIER', p_pid => n.supplier_id), l_j);
    l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, 'AP_CONTROL', l_date, p_ptype => 'SUPPLIER', p_pid => n.supplier_id),
                                     -l_sign * l_total_base, 'Payable ' || n.note_no, 'AP_CONTROL', 'SUPPLIER', n.supplier_id,
                                     p_open_item_id => l_item, p_amount_txn => n.total_amount);
    if l_tax_base <> 0 then
      l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, 'INPUT_TAX', l_date), l_sign * l_tax_base, 'Input tax ' || n.note_no, 'INPUT_TAX',
                                       p_amount_txn => n.tax_amount);
    end if;
    -- goods returned: GRNI per order line (the stock left through the Inventory supplier return); otherwise a price difference
    if n.note_type = 'DEBIT' and n.return_id is not null then
      for g in (select rl.po_line_id, sum(x.line_amount) amt, sum(x.quantity) qty
                  from AFD_PUR_RETURN_LINES x join AFD_PUR_RECEIPT_LINES rl on rl.receipt_line_id = x.receipt_line_id
                 where x.return_id = n.return_id group by rl.po_line_id) loop
        l_v := AFD_FIN.round_base(e.company_id, g.amt * l_rate);
        l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, 'GRNI', l_date), -l_v, 'Returned goods PO line ' || g.po_line_id, 'GRNI',
                                         'SUPPLIER', n.supplier_id, p_amount_txn => g.amt);
        grni(e.company_id, g.po_line_id, n.supplier_id, 'NOTE', g.qty, l_v, l_j, e.event_id, null, l_date);
        l_net_base := l_net_base + l_v;
      end loop;
    end if;
    l_v := l_total_base - l_tax_base - l_net_base;
    if l_v <> 0 then
      l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, 'PRICE_VARIANCE', l_date), l_sign * l_v, 'Price difference ' || n.note_no,
                                       'PRICE_VARIANCE', p_amount_txn => 0);
    end if;
    l_no := AFD_FIN_GL.post_system(l_j);
    if n.invoice_id is not null then
      select max(open_item_id) into l_inv_item from AFD_FIN_OPEN_ITEMS
       where company_id = e.company_id and doc_type = 'SUPPLIER_INVOICE' and doc_id = n.invoice_id and item_status in ('OPEN','PARTIAL');
      if l_inv_item is not null and l_sign < 0 then l_alloc := AFD_FIN_APAR.allocate_internal(l_inv_item, l_item, null, l_date); end if;
    end if;
    r.status := 'POSTED'; r.journal_id := l_j; r.amount_base := l_total_base;
    return r;
  exception when no_data_found then AFD_CORE.fail('Purchase note ' || jnum(e.payload, 'note_id') || ' not found.');
  end;

  function h_payment_request(e in AFD_INTEGRATION_EVENTS%rowtype) return t_res is
    r t_res; l_inv number := jnum(e.payload, 'invoice_id'); l_adv number := jnum(e.payload, 'advance_id'); l_item number;
  begin
    if l_inv is not null then
      select max(open_item_id) into l_item from AFD_FIN_OPEN_ITEMS
       where company_id = e.company_id and doc_type = 'SUPPLIER_INVOICE' and doc_id = l_inv and item_status in ('OPEN','PARTIAL');
      if l_item is null then
        select count(*) into r.amount_base from AFD_FIN_EVENT_LOG l join AFD_INTEGRATION_EVENTS x on x.event_id = l.event_id
         where x.company_id = e.company_id and x.event_type = 'AP_INVOICE_APPROVED' and x.source_doc_id = l_inv
           and l.fin_status in ('PENDING','FAILED');
        if r.amount_base > 0 then wait_for('The supplier invoice is not posted in Finance yet.'); end if;
      end if;
    end if;
    r.voucher_id := AFD_FIN_APAR.draft_voucher(e.company_id, 'PAYMENT', case when l_inv is not null then 'SETTLEMENT' else 'ADVANCE' end,
                       greatest(pdate(nvl(jdate(e.payload, 'requested_date'), trunc(e.created_at))), trunc(sysdate)),
                       'SUPPLIER', jnum(e.payload, 'supplier_id'), jstr(e.payload, 'currency'), jnum(e.payload, 'amount'),
                       'Payment request ' || e.source_doc_no, 'PURCHASE', case when l_inv is not null then 'SUPPLIER_INVOICE' else 'SUPPLIER_ADVANCE' end,
                       nvl(l_inv, l_adv), e.event_id, l_item);
    r.status := 'AWAITING_APPROVAL';
    r.note := 'Draft payment voucher for the cashier; nothing has been paid.';
    return r;
  end;

  ---------------------------------------------------------------- Sales
  function out_tax(l_j in number, p_co in number, p_date in date, p_role in varchar2, p_amt in number, p_rate in number, p_sign in number) return number is
    l_b number; l_line number;
  begin
    if nvl(p_amt, 0) = 0 then return 0; end if;
    l_b := AFD_FIN.round_base(p_co, p_amt * p_rate);
    l_line := AFD_FIN_GL.line_signed(l_j, acct(p_co, p_role, p_date), p_sign * l_b, initcap(replace(p_role, '_', ' ')), p_role, p_amount_txn => p_amt);
    return l_b;
  end;

  function h_sales_invoice(e in AFD_INTEGRATION_EVENTS%rowtype) return t_res is
    r t_res; s AFD_SAL_INVOICES%rowtype; l_date date; l_j number; l_line number; l_no varchar2(30); l_rate number;
    l_cr number := 0; l_b number; l_item number; l_ar number; l_bal number;
  begin
    select * into s from AFD_SAL_INVOICES where invoice_id = e.source_doc_id;
    l_date := pdate(s.invoice_date);
    l_rate := case when s.currency_code = AFD_FIN.base_currency(e.company_id) then 1 else s.exchange_rate end;
    l_j := new_j(e, l_date, s.currency_code, l_rate, substr('Sales invoice ' || s.invoice_no, 1, 400), 'SALES_INVOICE', s.invoice_id, s.invoice_no);
    -- revenue per line (item category profiles), charges separately
    for x in (select il.line_kind, il.item_id, sum(il.taxable_amount) taxable from AFD_SAL_INVOICE_LINES il
               where il.invoice_id = s.invoice_id group by il.line_kind, il.item_id having sum(il.taxable_amount) <> 0) loop
      l_b := AFD_FIN.round_base(e.company_id, x.taxable * l_rate);
      l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, case when x.line_kind = 'CHARGE' then 'SALES_CHARGES' else 'SALES_REVENUE' end,
                                                 l_date, category_of(x.item_id)), -l_b, 'Revenue',
                                       case when x.line_kind = 'CHARGE' then 'SALES_CHARGES' else 'SALES_REVENUE' end,
                                       p_item_id => x.item_id, p_amount_txn => x.taxable);
      l_cr := l_cr + l_b;
    end loop;
    l_cr := l_cr + out_tax(l_j, e.company_id, l_date, 'OUTPUT_CGST', s.cgst_amount, l_rate, -1)
                 + out_tax(l_j, e.company_id, l_date, 'OUTPUT_SGST', s.sgst_amount, l_rate, -1)
                 + out_tax(l_j, e.company_id, l_date, 'OUTPUT_IGST', s.igst_amount, l_rate, -1)
                 + out_tax(l_j, e.company_id, l_date, 'OUTPUT_CESS', s.cess_amount, l_rate, -1)
                 + out_tax(l_j, e.company_id, l_date, 'OUTPUT_VAT', s.vat_amount, l_rate, -1);
    l_ar := nvl(s.total_amount_base, AFD_FIN.round_base(e.company_id, s.total_amount * l_rate));
    -- invoice round-off and conversion differences (bounded by the company tolerance)
    l_bal := l_ar - l_cr;
    if l_bal <> 0 then
      if abs(l_bal) > greatest(AFD_FIN.settings(e.company_id).rounding_tolerance, abs(AFD_FIN.round_base(e.company_id, nvl(s.round_off, 0) * l_rate)) + 0.01) then
        AFD_CORE.fail('The invoice lines (' || l_cr || ') do not add up to the invoice total (' || l_ar || ').');
      end if;
      l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, 'ROUNDING', l_date), -l_bal, 'Round-off', 'ROUNDING', p_amount_txn => 0);
    end if;
    l_item := AFD_FIN_APAR.new_open_item(e.company_id, 'CUSTOMER', s.customer_id, 'INVOICE', 'SALES_INVOICE', s.invoice_id, s.invoice_no,
                                         s.invoice_date, s.due_date, s.currency_code, l_rate, s.total_amount, l_ar,
                                         acct(e.company_id, 'AR_CONTROL', l_date, p_ptype => 'CUSTOMER', p_pid => s.customer_id), l_j);
    l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, 'AR_CONTROL', l_date, p_ptype => 'CUSTOMER', p_pid => s.customer_id), l_ar,
                                     'Receivable ' || s.invoice_no, 'AR_CONTROL', 'CUSTOMER', s.customer_id, p_open_item_id => l_item,
                                     p_amount_txn => s.total_amount);
    l_no := AFD_FIN_GL.post_system(l_j);
    r.status := 'POSTED'; r.journal_id := l_j; r.amount_base := l_ar;
    return r;
  exception when no_data_found then AFD_CORE.fail('Sales invoice ' || e.source_doc_id || ' not found.');
  end;

  function h_sales_invoice_reversed(e in AFD_INTEGRATION_EVENTS%rowtype) return t_res is
    r t_res; l_j number; l_rev number; l_item number;
  begin
    select max(l.journal_id) into l_j from AFD_FIN_EVENT_LOG l join AFD_INTEGRATION_EVENTS x on x.event_id = l.event_id
     where x.company_id = e.company_id and x.event_type = 'SALES_INVOICE_POSTED' and x.source_doc_id = e.source_doc_id and l.fin_status = 'POSTED';
    if l_j is null then
      select count(*) into r.amount_base from AFD_FIN_EVENT_LOG l join AFD_INTEGRATION_EVENTS x on x.event_id = l.event_id
       where x.company_id = e.company_id and x.event_type = 'SALES_INVOICE_POSTED' and x.source_doc_id = e.source_doc_id
         and l.fin_status in ('PENDING','FAILED');
      if r.amount_base > 0 then wait_for('The invoice is not posted in Finance yet.'); end if;
      r.status := 'NOT_APPLICABLE'; r.amount_base := 0; r.note := 'The invoice was never posted in Finance.'; return r;
    end if;
    select max(open_item_id) into l_item from AFD_FIN_OPEN_ITEMS where journal_id = l_j and item_status <> 'CANCELLED';
    if l_item is not null then AFD_FIN_APAR.cancel_open_item(l_item); end if;
    l_rev := AFD_FIN_GL.reverse_internal(l_j, pdate(trunc(e.created_at)), 'Sales invoice ' || e.source_doc_no || ' cancelled');
    update AFD_FIN_EVENT_LOG set fin_status = 'REVERSED' where journal_id = l_j and fin_status = 'POSTED';
    select total_debit_base into r.amount_base from AFD_FIN_JOURNALS where journal_id = l_rev;
    r.status := 'POSTED'; r.journal_id := l_rev;
    return r;
  end;

  function h_sales_note(e in AFD_INTEGRATION_EVENTS%rowtype) return t_res is
    r t_res; n AFD_SAL_NOTES%rowtype; l_date date; l_j number; l_line number; l_no varchar2(30); l_rate number; l_s number;
    l_b number; l_tax number := 0; l_ar number; l_bal number; l_item number; l_inv number; l_alloc number;
  begin
    select * into n from AFD_SAL_NOTES where note_id = e.source_doc_id;
    l_date := pdate(n.note_date);
    l_rate := case when n.currency_code = AFD_FIN.base_currency(e.company_id) then 1 else n.exchange_rate end;
    -- credit note: revenue and tax down, receivable down (negative item); debit note: the opposite
    l_s := case n.note_kind when 'CREDIT' then 1 else -1 end;
    l_j := new_j(e, l_date, n.currency_code, l_rate, substr(initcap(n.note_kind) || ' note ' || n.note_no || ' (' || n.reason_code || ')', 1, 400),
                 e.source_doc_type, n.note_id, n.note_no);
    l_b := AFD_FIN.round_base(e.company_id, n.taxable_amount * l_rate);
    if l_b <> 0 then
      l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, case n.note_kind when 'CREDIT' then 'SALES_RETURNS' else 'SALES_REVENUE' end, l_date),
                                       l_s * l_b, initcap(n.note_kind) || ' note ' || n.note_no,
                                       case n.note_kind when 'CREDIT' then 'SALES_RETURNS' else 'SALES_REVENUE' end, p_amount_txn => n.taxable_amount);
    end if;
    l_tax := out_tax(l_j, e.company_id, l_date, 'OUTPUT_CGST', n.cgst_amount, l_rate, l_s)
           + out_tax(l_j, e.company_id, l_date, 'OUTPUT_SGST', n.sgst_amount, l_rate, l_s)
           + out_tax(l_j, e.company_id, l_date, 'OUTPUT_IGST', n.igst_amount, l_rate, l_s)
           + out_tax(l_j, e.company_id, l_date, 'OUTPUT_CESS', n.cess_amount, l_rate, l_s)
           + out_tax(l_j, e.company_id, l_date, 'OUTPUT_VAT', n.vat_amount, l_rate, l_s);
    l_ar := nvl(n.total_amount_base, AFD_FIN.round_base(e.company_id, n.total_amount * l_rate));
    l_bal := l_ar - l_b - l_tax;
    if l_bal <> 0 then
      if abs(l_bal) > AFD_FIN.settings(e.company_id).rounding_tolerance then
        AFD_CORE.fail('The note lines do not add up to the note total (' || l_ar || ').');
      end if;
      l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, 'ROUNDING', l_date), l_s * l_bal, 'Round-off', 'ROUNDING', p_amount_txn => 0);
    end if;
    l_item := AFD_FIN_APAR.new_open_item(e.company_id, 'CUSTOMER', n.customer_id, n.note_kind || '_NOTE', e.source_doc_type, n.note_id, n.note_no,
                                         n.note_date, n.note_date, n.currency_code, l_rate, -l_s * n.total_amount, -l_s * l_ar,
                                         acct(e.company_id, 'AR_CONTROL', l_date, p_ptype => 'CUSTOMER', p_pid => n.customer_id), l_j);
    l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, 'AR_CONTROL', l_date, p_ptype => 'CUSTOMER', p_pid => n.customer_id), -l_s * l_ar,
                                     'Receivable ' || n.note_no, 'AR_CONTROL', 'CUSTOMER', n.customer_id, p_open_item_id => l_item,
                                     p_amount_txn => n.total_amount);
    l_no := AFD_FIN_GL.post_system(l_j);
    if n.note_kind = 'CREDIT' and n.invoice_id is not null then
      select max(open_item_id) into l_inv from AFD_FIN_OPEN_ITEMS
       where company_id = e.company_id and doc_type = 'SALES_INVOICE' and doc_id = n.invoice_id and item_status in ('OPEN','PARTIAL');
      if l_inv is not null then l_alloc := AFD_FIN_APAR.allocate_internal(l_inv, l_item, null, l_date); end if;
    end if;
    r.status := 'POSTED'; r.journal_id := l_j; r.amount_base := l_ar;
    return r;
  exception when no_data_found then AFD_CORE.fail('Sales note ' || e.source_doc_id || ' not found.');
  end;

  -- Cost of sales and return receipts are posted once, from the Inventory documents (rule R2). These events are
  -- reconciled against the Inventory value events of the same documents.
  function inv_value_of(p_co in number, p_doc_id in number, p_found out boolean) return number is
    l number; n pls_integer;
  begin
    select count(*) into n
      from AFD_INTEGRATION_EVENTS x
     where x.company_id = p_co and x.event_type = 'INVENTORY_VALUE_CHANGE' and json_value(x.payload, '$.doc_id' returning number) = p_doc_id;
    p_found := n > 0;
    select nvl(sum(j.value), 0) into l
      from AFD_INTEGRATION_EVENTS x,
           json_table(x.payload, '$.lines[*]' columns (value number path '$.value')) j
     where x.company_id = p_co and x.event_type = 'INVENTORY_VALUE_CHANGE' and json_value(x.payload, '$.doc_id' returning number) = p_doc_id;
    return l;
  end;

  function h_sales_cost(e in AFD_INTEGRATION_EVENTS%rowtype) return t_res is
    r t_res; l_total number := 0; l_v number; l_found boolean; l_expected number; l_docs varchar2(400); n pls_integer := 0;
  begin
    if e.event_type = 'SALES_COGS' then
      l_expected := -jnum(e.payload, 'cogs_value_base');
      for d in (select doc_id from json_table(e.payload, '$.inventory_documents[*]' columns (doc_id number path '$'))) loop
        l_v := inv_value_of(e.company_id, d.doc_id, l_found);
        if not l_found then wait_for('Waiting for the Inventory value event of document ' || d.doc_id || '.'); end if;
        l_total := l_total + l_v; n := n + 1; l_docs := substr(l_docs || d.doc_id || ' ', 1, 300);
      end loop;
    elsif e.event_type = 'SALES_COGS_REVERSED' then
      l_expected := -jnum(e.payload, 'cogs_value_base');
      for d in (select v.doc_id from AFD_INV_DOCS v
                 where v.company_id = e.company_id and v.doc_status = 'POSTED'
                   and v.reversal_of_doc_id in (select k.inv_doc_id from AFD_SAL_INV_LINKS k join AFD_SAL_DELIVERY_LINES x on x.delivery_line_id = k.sales_line_id
                                                 where k.sales_doc_type = 'DELIVERY_NOTE' and k.link_kind = 'ISSUE' and x.delivery_id = e.source_doc_id)) loop
        l_v := inv_value_of(e.company_id, d.doc_id, l_found);
        if not l_found then wait_for('Waiting for the Inventory value event of reversal document ' || d.doc_id || '.'); end if;
        l_total := l_total + l_v; n := n + 1; l_docs := substr(l_docs || d.doc_id || ' ', 1, 300);
      end loop;
      if n = 0 then wait_for('Waiting for the Inventory reversal documents of the delivery.'); end if;
    else -- SALES_RETURN_RECEIVED
      l_expected := jnum(e.payload, 'stock_value_base');
      l_v := inv_value_of(e.company_id, jnum(e.payload, 'inventory_doc_id'), l_found);
      if not l_found then wait_for('Waiting for the Inventory value event of the return receipt.'); end if;
      l_total := l_v; n := 1; l_docs := to_char(jnum(e.payload, 'inventory_doc_id'));
    end if;
    if abs(AFD_FIN.round_base(e.company_id, l_total) - AFD_FIN.round_base(e.company_id, l_expected)) > AFD_FIN.settings(e.company_id).rounding_tolerance then
      AFD_CORE.fail('Sales reports ' || l_expected || ' but the Inventory documents ' || l_docs || 'moved ' || l_total || '. Review before posting.');
    end if;
    r.status := 'RECONCILED'; r.amount_base := abs(l_expected);
    r.note := substr('Posted once through Inventory document(s) ' || l_docs || '(rule R2).', 1, 400);
    return r;
  end;

  function h_commission(e in AFD_INTEGRATION_EVENTS%rowtype) return t_res is
    r t_res; l_rep number := jnum(e.payload, 'rep_id'); l_month varchar2(7) := jstr(e.payload, 'month'); l_amt number;
    l_done number; l_delta number; l_date date; l_j number; l_line number; l_no varchar2(30);
  begin
    l_amt := AFD_FIN.round_base(e.company_id, jnum(e.payload, 'approved_amount_base'));
    select nvl(sum(z.debit_base - z.credit_base), 0) into l_done
      from AFD_FIN_EVENT_LOG l join AFD_INTEGRATION_EVENTS x on x.event_id = l.event_id
      join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id and j.doc_status = 'POSTED'
      join AFD_FIN_JOURNAL_LINES z on z.journal_id = j.journal_id and z.role_code = 'COMMISSION_EXPENSE'
     where x.company_id = e.company_id and x.event_type = 'COMMISSION_LIABILITY' and l.fin_status = 'POSTED'
       and json_value(x.payload, '$.rep_id' returning number) = l_rep and json_value(x.payload, '$.month') = l_month;
    l_delta := l_amt - l_done;
    if l_delta = 0 then r.status := 'NOT_APPLICABLE'; r.note := 'Commission for the month is already posted.'; return r; end if;
    -- the commission belongs to its month: dated at the month end, or at the approval date while the month is running
    l_date := pdate(least(last_day(to_date(l_month, 'YYYY-MM')), greatest(trunc(e.created_at), to_date(l_month, 'YYYY-MM'))));
    l_j := new_j(e, l_date, null, 1, substr('Sales commission ' || jstr(e.payload, 'rep_code') || ' ' || l_month, 1, 400));
    l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, 'COMMISSION_EXPENSE', l_date), l_delta, 'Commission ' || l_month, 'COMMISSION_EXPENSE');
    l_line := AFD_FIN_GL.line_signed(l_j, acct(e.company_id, 'COMMISSION_PAYABLE', l_date), -l_delta, 'Commission payable (not paid)', 'COMMISSION_PAYABLE');
    l_no := AFD_FIN_GL.post_system(l_j);
    r.status := 'POSTED'; r.journal_id := l_j; r.amount_base := abs(l_delta);
    return r;
  end;

  function h_customer_advance(e in AFD_INTEGRATION_EVENTS%rowtype) return t_res is
    r t_res; v AFD_FIN_VOUCHERS%rowtype;
  begin
    if e.event_type = 'CUSTOMER_ADVANCE_REFERENCE' then
      r.voucher_id := AFD_FIN_APAR.draft_voucher(e.company_id, 'RECEIPT', 'ADVANCE',
                        greatest(pdate(nvl(jdate(e.payload, 'received_date'), trunc(e.created_at))), trunc(sysdate)),
                        'CUSTOMER', jnum(e.payload, 'customer_id'), jstr(e.payload, 'currency'), jnum(e.payload, 'amount'),
                        'Customer advance ' || e.source_doc_no || ' (reference from Sales)', 'SALES', 'SALES_ADVANCE', e.source_doc_id, e.event_id);
      r.status := 'AWAITING_APPROVAL'; r.note := 'Draft receipt voucher; confirm it when the money is in the bank.';
      return r;
    end if;
    begin
      select * into v from AFD_FIN_VOUCHERS
       where company_id = e.company_id and source_doc_type = 'SALES_ADVANCE' and source_doc_id = e.source_doc_id
         and doc_status not in ('CANCELLED','REJECTED','REVERSED') for update;
    exception when no_data_found then
      r.status := 'NOT_APPLICABLE'; r.note := 'No receipt voucher exists for this advance.'; return r;
    end;
    if v.doc_status = 'POSTED' then
      AFD_CORE.fail('Receipt voucher ' || v.voucher_no || ' for this advance is already posted. Refund or reverse it before the cancellation is accepted.');
    end if;
    AFD_FIN.enter;
    begin
      update AFD_FIN_VOUCHERS set doc_status = 'CANCELLED', narration = substr(narration || ' | Advance cancelled in Sales', 1, 400)
       where voucher_id = v.voucher_id;
      update AFD_FIN_EVENT_LOG set fin_status = 'NOT_APPLICABLE', handled_note = 'Advance cancelled in Sales before the receipt was recorded.'
       where event_id = v.source_event_id;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    r.status := 'NOT_APPLICABLE'; r.voucher_id := v.voucher_id; r.note := 'Draft receipt voucher cancelled.';
    return r;
  end;

  ---------------------------------------------------------------- dispatch and processing
  function handle(e in AFD_INTEGRATION_EVENTS%rowtype) return t_res is
    r t_res;
  begin
    case e.event_type
      when 'INVENTORY_VALUE_CHANGE' then r := h_inv_value(e);
      when 'INVENTORY_COST_VARIANCE' then r := h_cost_variance(e);
      when 'GRNI_ACCRUAL' then r := h_accrual(e);
      when 'SERVICE_ACCRUAL' then r := h_accrual(e);
      when 'RECEIPT_REVERSED' then r := h_receipt_reversed(e);
      when 'AP_INVOICE_APPROVED' then r := h_ap_invoice(e);
      when 'AP_DEBIT_NOTE' then r := h_ap_note(e);
      when 'AP_CREDIT_NOTE' then r := h_ap_note(e);
      when 'PAYMENT_REQUESTED' then r := h_payment_request(e);
      when 'SALES_INVOICE_POSTED' then r := h_sales_invoice(e);
      when 'SALES_INVOICE_REVERSED' then r := h_sales_invoice_reversed(e);
      when 'SALES_CREDIT_NOTE_POSTED' then r := h_sales_note(e);
      when 'SALES_DEBIT_NOTE_POSTED' then r := h_sales_note(e);
      when 'SALES_COGS' then r := h_sales_cost(e);
      when 'SALES_COGS_REVERSED' then r := h_sales_cost(e);
      when 'SALES_RETURN_RECEIVED' then r := h_sales_cost(e);
      when 'COMMISSION_LIABILITY' then r := h_commission(e);
      when 'CUSTOMER_ADVANCE_REFERENCE' then r := h_customer_advance(e);
      when 'CUSTOMER_ADVANCE_CANCELLED' then r := h_customer_advance(e);
      else r.status := 'NOT_APPLICABLE'; r.note := 'No accounting rule for event type ' || e.event_type || '.';
    end case;
    return r;
  end;

  procedure set_log(p_event_id in number, p_status in varchar2, r in t_res, p_error in varchar2 default null) is
  begin
    AFD_FIN.enter;
    begin
      update AFD_FIN_EVENT_LOG
         set fin_status = p_status, attempts = attempts + 1, last_error = p_error,
             journal_id = nvl(r.journal_id, journal_id), voucher_id = nvl(r.voucher_id, voucher_id),
             amount_base = nvl(r.amount_base, amount_base), handled_note = nvl(substr(r.note, 1, 400), handled_note),
             processed_by = AFD_CORE.app_user, processed_at = systimestamp
       where event_id = p_event_id;
      if p_status in ('POSTED','NOT_APPLICABLE','RECONCILED') then
        update AFD_INTEGRATION_EVENTS set status = 'ACKNOWLEDGED', processed_at = systimestamp
         where event_id = p_event_id and status = 'PENDING';
      end if;
    exception when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
  end;

  -- Processes one event; returns true when it was handled (posted, reconciled, not applicable or passed to a cashier).
  function process_one(p_event_id in number, p_allowed in varchar2, p_date in date default null) return boolean is
    g AFD_FIN_EVENT_LOG%rowtype; e AFD_INTEGRATION_EVENTS%rowtype; r t_res; l_err varchar2(2000); l_code number;
  begin
    begin
      select * into g from AFD_FIN_EVENT_LOG where event_id = p_event_id for update skip locked;
    exception when no_data_found then return false;    -- another session is processing it
    end;
    if instr(',' || p_allowed || ',', ',' || g.fin_status || ',') = 0 then return false; end if;
    select * into e from AFD_INTEGRATION_EVENTS where event_id = p_event_id;
    g_date := p_date;
    savepoint afd_fin_event;
    begin
      AFD_FIN.enter;
      r := handle(e);
      AFD_FIN.leave;
      g_date := null;
      set_log(e.event_id, r.status, r);
      return true;
    exception when others then
      l_code := sqlcode; l_err := msg(sqlerrm);
      AFD_FIN.leave;
      g_date := null;
      rollback to afd_fin_event;
      r := null;
      set_log(e.event_id, case when l_code = -20120 then g.fin_status else 'FAILED' end, r, l_err);
      return false;
    end;
  end;

  function sync(p_company_id in number) return number is
    s AFD_FIN_SETTINGS%rowtype; n pls_integer := 0;
  begin
    AFD_FIN.assert_any(p_company_id, 'ACCOUNTANT,FIN_CONTROLLER');
    s := AFD_FIN.settings(p_company_id);
    if s.finance_status <> 'ACTIVE' then return 0; end if;
    AFD_FIN.enter;
    begin
      insert into AFD_FIN_EVENT_LOG (event_id, company_id, event_type, fin_status, handled_note)
      select x.event_id, x.company_id, x.event_type,
             case when trunc(x.created_at) < s.go_live_date then 'HISTORICAL' else 'PENDING' end,
             case when trunc(x.created_at) < s.go_live_date then 'Created before the go-live date; posted only after review.' end
        from AFD_INTEGRATION_EVENTS x
       where x.company_id = p_company_id and x.target_module = 'FINANCE'
         and not exists (select 1 from AFD_FIN_EVENT_LOG l where l.event_id = x.event_id);
      n := sql%rowcount;
    exception
      when dup_val_on_index then AFD_FIN.leave; return 0;     -- a concurrent sync added them
      when others then AFD_FIN.leave; raise;
    end;
    AFD_FIN.leave;
    return n;
  end;

  function process_pending(p_company_id in number, p_max in number default 500) return number is
    n pls_integer := 0; l_synced number;
  begin
    AFD_FIN.assert_any(p_company_id, 'ACCOUNTANT,FIN_CONTROLLER');
    if AFD_FIN.settings(p_company_id).finance_status <> 'ACTIVE' then
      AFD_CORE.fail('Finance is not active for this company. Complete the setup and activate it first.');
    end if;
    l_synced := sync(p_company_id);
    for g in (select event_id from AFD_FIN_EVENT_LOG where company_id = p_company_id and fin_status = 'PENDING' order by event_id) loop
      exit when n >= nvl(p_max, 500);
      if process_one(g.event_id, 'PENDING') then n := n + 1; end if;
    end loop;
    return n;
  end;

  procedure retry_event(p_event_id in number, p_posting_date in date default null) is
    g AFD_FIN_EVENT_LOG%rowtype;
  begin
    select * into g from AFD_FIN_EVENT_LOG where event_id = p_event_id;
    if p_posting_date is not null then AFD_FIN.assert_cap(g.company_id, 'FIN_CONTROLLER');
    else AFD_FIN.assert_any(g.company_id, 'ACCOUNTANT,FIN_CONTROLLER'); end if;
    if g.fin_status not in ('FAILED','PENDING') then AFD_CORE.fail('Only a failed or pending event can be processed again.'); end if;
    if not process_one(p_event_id, 'FAILED,PENDING', p_posting_date) then
      select * into g from AFD_FIN_EVENT_LOG where event_id = p_event_id;
      AFD_CORE.fail('The event could not be posted: ' || g.last_error);
    end if;
  exception when no_data_found then AFD_CORE.fail('Event not found in the Finance log.');
  end;

  function preview(p_event_id in number, p_posting_date in date default null) return clob is
    g AFD_FIN_EVENT_LOG%rowtype; e AFD_INTEGRATION_EVENTS%rowtype; r t_res; l clob; l_err varchar2(2000);
  begin
    select * into g from AFD_FIN_EVENT_LOG where event_id = p_event_id;
    AFD_FIN.assert_any(g.company_id, 'ACCOUNTANT,FIN_CONTROLLER');
    if g.fin_status not in ('PENDING','FAILED','HISTORICAL') then AFD_CORE.fail('The event is already handled (' || g.fin_status || ').'); end if;
    select * into e from AFD_INTEGRATION_EVENTS where event_id = p_event_id;
    g_date := p_posting_date;
    savepoint afd_fin_preview;
    begin
      AFD_FIN.enter;
      r := handle(e);
      AFD_FIN.leave;
      select json_object('event_id' value e.event_id, 'event_type' value e.event_type, 'result' value r.status, 'note' value r.note,
               'lines' value (select json_arrayagg(json_object('account' value a.account_code || ' ' || a.account_name,
                                     'debit' value l.debit_base, 'credit' value l.credit_base, 'description' value l.description)
                                     order by l.line_no returning clob)
                                from AFD_FIN_JOURNAL_LINES l join AFD_ACCOUNT_REFS a on a.account_ref_id = l.account_ref_id
                               where l.journal_id = r.journal_id)
               returning clob) into l from dual;
    exception when others then
      l_err := msg(sqlerrm);
      AFD_FIN.leave;
      select json_object('event_id' value e.event_id, 'event_type' value e.event_type, 'result' value 'WOULD_FAIL', 'error' value l_err
                         returning clob) into l from dual;
    end;
    g_date := null;
    rollback to afd_fin_preview;
    return l;
  exception when no_data_found then AFD_CORE.fail('Event not found in the Finance log.');
  end;

  function historical_preview(p_company_id in number) return clob is
    l clob; l_go date;
  begin
    AFD_FIN.assert_any(p_company_id, 'ACCOUNTANT,FIN_CONTROLLER');
    select max(go_live_date) into l_go from AFD_FIN_SETTINGS where company_id = p_company_id;
    select json_object('company_id' value p_company_id, 'go_live_date' value to_char(l_go, 'YYYY-MM-DD'),
             'historical_events' value (select count(*) from AFD_FIN_EVENT_LOG where company_id = p_company_id and fin_status = 'HISTORICAL'),
             'by_type' value (select json_arrayagg(json_object('event_type' value event_type, 'count' value cnt) order by event_type)
                                from (select event_type, count(*) cnt from AFD_FIN_EVENT_LOG
                                       where company_id = p_company_id and fin_status = 'HISTORICAL' group by event_type)),
             'note' value 'Nothing is posted by this preview. Each historical event is posted only by historical_apply, after review.'
             returning clob)
      into l from dual;
    return l;
  end;

  procedure historical_apply(p_event_id in number, p_reason in varchar2, p_posting_date in date default null) is
    g AFD_FIN_EVENT_LOG%rowtype;
  begin
    select * into g from AFD_FIN_EVENT_LOG where event_id = p_event_id;
    AFD_FIN.assert_cap(g.company_id, 'FIN_CONTROLLER');
    if g.fin_status <> 'HISTORICAL' then AFD_CORE.fail('The event is not a historical event.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason (review reference).'); end if;
    if not process_one(p_event_id, 'HISTORICAL', p_posting_date) then
      select * into g from AFD_FIN_EVENT_LOG where event_id = p_event_id;
      AFD_CORE.fail('The historical event could not be posted: ' || g.last_error);
    end if;
    AFD_FIN.hist(g.company_id, 'FIN_EVENT', p_event_id, to_char(p_event_id), 'HISTORICAL_POSTED', 'HISTORICAL', null, p_reason);
  exception when no_data_found then AFD_CORE.fail('Event not found in the Finance log.');
  end;

  procedure mark_not_applicable(p_event_id in number, p_reason in varchar2) is
    g AFD_FIN_EVENT_LOG%rowtype; r t_res;
  begin
    select * into g from AFD_FIN_EVENT_LOG where event_id = p_event_id for update;
    AFD_FIN.assert_cap(g.company_id, 'FIN_CONTROLLER');
    if g.fin_status not in ('PENDING','FAILED','HISTORICAL') then AFD_CORE.fail('Only an unposted event can be marked.'); end if;
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason.'); end if;
    r.note := substr('Marked not applicable: ' || p_reason, 1, 400);
    set_log(p_event_id, 'NOT_APPLICABLE', r);
    AFD_FIN.hist(g.company_id, 'FIN_EVENT', p_event_id, to_char(p_event_id), 'NOT_APPLICABLE', g.fin_status, 'NOT_APPLICABLE', p_reason);
  exception when no_data_found then AFD_CORE.fail('Event not found in the Finance log.');
  end;

  procedure voucher_posted(p_voucher_id in number) accessible by (package AFD_FIN_APAR) is
    v AFD_FIN_VOUCHERS%rowtype; r t_res;
  begin
    select * into v from AFD_FIN_VOUCHERS where voucher_id = p_voucher_id;
    r.journal_id := v.journal_id; r.voucher_id := v.voucher_id; r.amount_base := AFD_FIN.round_base(v.company_id, v.amount * v.exchange_rate);
    r.note := 'Voucher ' || v.voucher_no || ' posted.';
    set_log(v.source_event_id, 'POSTED', r);
  end;

  procedure voucher_cancelled(p_voucher_id in number) accessible by (package AFD_FIN_APAR) is
    v AFD_FIN_VOUCHERS%rowtype; r t_res;
  begin
    select * into v from AFD_FIN_VOUCHERS where voucher_id = p_voucher_id;
    r.voucher_id := v.voucher_id; r.note := 'Draft voucher cancelled by the cashier; nothing was paid.';
    set_log(v.source_event_id, 'NOT_APPLICABLE', r);
  end;

  function status_count(p_company_id in number, p_status in varchar2) return number is
    n number;
  begin
    select count(*) into n from AFD_FIN_EVENT_LOG where company_id = p_company_id and fin_status = p_status;
    return n;
  end;
end AFD_FIN_ENG;
/
