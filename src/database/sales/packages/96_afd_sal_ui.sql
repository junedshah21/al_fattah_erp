-- Sales page helpers: page routing, action availability for buttons, timelines, related documents, dashboard and
-- the customer 360 panel. Button conditions are a convenience only: every action is authorized again by the
-- Sales packages and guard triggers on the server.
create or replace package AFD_SAL_UI authid definer as
  procedure handle_error(p_code in number, p_message in varchar2);
  function  doc_page(p_doc_type in varchar2) return number;
  function  doc_item(p_doc_type in varchar2) return varchar2;
  function  doc_url(p_doc_type in varchar2, p_doc_id in number) return varchar2;
  function  status_badge(p_status in varchar2) return varchar2;
  function  money(p_amount in number, p_currency in varchar2) return varchar2;
  function  qty(p_qty in number) return varchar2;
  -- 'Y' when the current user may perform the action on the document now (page button conditions).
  function  can(p_action in varchar2, p_doc_type in varchar2, p_doc_id in number) return varchar2;
  function  timeline_html(p_doc_type in varchar2, p_doc_id in number) return clob;
  function  related_html(p_doc_type in varchar2, p_doc_id in number) return clob;
  function  dashboard_html return clob;
  function  customer_360_html(p_customer_id in number) return clob;
  function  credit_html(p_customer_id in number, p_amount_base in number default 0, p_order_id in number default null) return clob;
  function  availability_html(p_order_id in number) return clob;
end AFD_SAL_UI;
/
create or replace package body AFD_SAL_UI as

  procedure handle_error(p_code in number, p_message in varchar2) is
  begin
    AFD_PUR_UI.handle_error(p_code, p_message);
  end;

  function doc_page(p_doc_type in varchar2) return number is
  begin
    return case p_doc_type
             when 'CUSTOMER' then 20101 when 'SALES_ENQUIRY' then 20301 when 'SALES_QUOTATION' then 20311
             when 'SALES_CONTRACT' then 20321 when 'SALES_ORDER' then 20401 when 'CREDIT_REQUEST' then 20405
             when 'PICK_LIST' then 20501 when 'DELIVERY_NOTE' then 20511 when 'SALES_INVOICE' then 20601
             when 'CREDIT_NOTE' then 20611 when 'SALES_DEBIT_NOTE' then 20611 when 'SALES_RETURN' then 20701 end;
  end;

  function doc_item(p_doc_type in varchar2) return varchar2 is
  begin
    return case p_doc_type
             when 'CUSTOMER' then 'P20101_CUSTOMER_ID' when 'SALES_ENQUIRY' then 'P20301_ENQUIRY_ID'
             when 'SALES_QUOTATION' then 'P20311_QUOTE_ID' when 'SALES_CONTRACT' then 'P20321_CONTRACT_ID'
             when 'SALES_ORDER' then 'P20401_ORDER_ID' when 'CREDIT_REQUEST' then 'P20405_REQUEST_ID'
             when 'PICK_LIST' then 'P20501_PICK_LIST_ID' when 'DELIVERY_NOTE' then 'P20511_DELIVERY_ID'
             when 'SALES_INVOICE' then 'P20601_INVOICE_ID' when 'CREDIT_NOTE' then 'P20611_NOTE_ID'
             when 'SALES_DEBIT_NOTE' then 'P20611_NOTE_ID' when 'SALES_RETURN' then 'P20701_RETURN_ID' end;
  end;

  function doc_url(p_doc_type in varchar2, p_doc_id in number) return varchar2 is
    l_page number := doc_page(p_doc_type);
  begin
    if p_doc_id is null then return null; end if;
    if l_page is null then return AFD_INV_UI.doc_url(p_doc_type, p_doc_id); end if;
    return apex_page.get_url(p_page => l_page, p_items => doc_item(p_doc_type), p_values => p_doc_id);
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
    return AFD_INV_UI.qty(p_qty);
  end;

  function can(p_action in varchar2, p_doc_type in varchar2, p_doc_id in number) return varchar2 is
    l_ok boolean := false; a varchar2(30) := upper(p_action); n pls_integer; l_co number;
    function cap(p in varchar2) return boolean is begin return AFD_SAL.has_cap(l_co, p); end;
    -- Some goods of the delivery are not yet on a live invoice.
    function delivery_uninvoiced(p_delivery_id in number) return boolean is
    begin
      for l in (select delivery_line_id from AFD_SAL_DELIVERY_LINES where delivery_id = p_delivery_id) loop
        if AFD_SAL_BILL.invoice_open_goods(l.delivery_line_id) > 0 then return true; end if;
      end loop;
      return false;
    end;
  begin
    if p_doc_id is null then return 'N'; end if;
    case p_doc_type
    when 'CUSTOMER' then
      for c in (select * from AFD_SAL_CUSTOMERS_V where customer_id = p_doc_id) loop
        l_co := c.company_id;
        l_ok := case a
          when 'EDIT' then (cap('CUSTOMER_MANAGER') or cap('SALES_REP')) and c.lifecycle_status not in ('INACTIVE','PENDING_APPROVAL')
          when 'SUBMIT' then (cap('CUSTOMER_MANAGER') or cap('SALES_REP')) and c.lifecycle_status in ('DRAFT','REJECTED')
          when 'HOLD' then cap('CREDIT_CONTROLLER') and c.lifecycle_status = 'ACTIVE'
          when 'RELEASE' then cap('CREDIT_CONTROLLER') and c.lifecycle_status in ('ON_HOLD','BLOCKED')
          when 'BLOCK' then cap('CREDIT_CONTROLLER') and c.lifecycle_status in ('ACTIVE','ON_HOLD')
          when 'DEACTIVATE' then cap('CUSTOMER_MANAGER') and c.lifecycle_status in ('ACTIVE','ON_HOLD','BLOCKED')
          when 'REACTIVATE' then cap('CUSTOMER_MANAGER') and c.lifecycle_status = 'INACTIVE'
          when 'REASSIGN' then cap('CUSTOMER_MANAGER') and c.lifecycle_status not in ('DRAFT','REJECTED')
          when 'CREDIT_REQUEST' then (cap('SALES_REP') or cap('CUSTOMER_MANAGER') or cap('CREDIT_CONTROLLER'))
                                     and c.lifecycle_status in ('ACTIVE','ON_HOLD')
          else false end;
      end loop;
    when 'SALES_ENQUIRY' then
      for e in (select * from AFD_SAL_ENQUIRIES_V where enquiry_id = p_doc_id) loop
        l_co := e.company_id;
        l_ok := cap('SALES_REP') and case a
          when 'EDIT' then e.doc_status = 'OPEN' when 'QUOTE' then e.doc_status = 'OPEN' and e.line_count > 0
          when 'LOST' then e.doc_status in ('OPEN','QUOTED') when 'CANCEL' then e.doc_status = 'OPEN'
          when 'REOPEN' then e.doc_status in ('LOST','CANCELLED') else false end;
      end loop;
    when 'SALES_QUOTATION' then
      for q in (select * from AFD_SAL_QUOTES_V where quote_id = p_doc_id) loop
        l_co := q.company_id;
        select count(*) into n from AFD_SAL_QUOTE_LINES where quote_id = q.quote_id;
        l_ok := case a
          when 'PRINT' then true
          when 'EDIT' then cap('SALES_REP') and q.doc_status in ('DRAFT','REJECTED')
          when 'SUBMIT' then cap('SALES_REP') and q.doc_status in ('DRAFT','REJECTED') and n > 0
          when 'ACCEPT' then cap('SALES_REP') and q.doc_status = 'APPROVED' and q.is_expired = 'N'
          when 'CUSTOMER_REJECT' then cap('SALES_REP') and q.doc_status in ('APPROVED','ACCEPTED')
          when 'REVISE' then cap('SALES_REP') and q.doc_status in ('SUBMITTED','APPROVED','ACCEPTED','REJECTED','CUSTOMER_REJECTED','EXPIRED')
          when 'CANCEL' then cap('SALES_REP') and q.doc_status in ('DRAFT','SUBMITTED','APPROVED','ACCEPTED','REJECTED')
          when 'CONVERT' then cap('SALES_REP') and q.doc_status in ('APPROVED','ACCEPTED','PARTIALLY_ORDERED') and q.is_expired = 'N'
          else false end;
      end loop;
    when 'SALES_CONTRACT' then
      for k in (select * from AFD_SAL_CONTRACTS_V where contract_id = p_doc_id) loop
        l_co := k.company_id;
        l_ok := cap('SALES_REP') and case a
          when 'EDIT' then k.doc_status in ('DRAFT','REJECTED','AMENDMENT')
          when 'SUBMIT' then k.doc_status in ('DRAFT','REJECTED','AMENDMENT') and k.contract_qty > 0
          when 'AMEND' then k.doc_status = 'ACTIVE' when 'CLOSE' then k.doc_status = 'ACTIVE'
          when 'CANCEL' then k.doc_status in ('DRAFT','SUBMITTED','REJECTED') or (k.doc_status = 'ACTIVE' and k.released_qty = 0)
          when 'RELEASE' then k.doc_status = 'ACTIVE' and k.released_qty < k.contract_qty and trunc(sysdate) between k.valid_from and k.valid_to
          else false end;
      end loop;
    when 'SALES_ORDER' then
      for o in (select * from AFD_SAL_ORDERS_V where order_id = p_doc_id) loop
        l_co := o.company_id;
        select count(*) into n from AFD_SAL_ORDER_LINES where order_id = o.order_id;
        l_ok := case a
          when 'PRINT' then true
          when 'EDIT' then cap('SALES_REP') and o.doc_status in ('DRAFT','REJECTED','AMENDMENT')
          when 'SUBMIT' then cap('SALES_REP') and o.doc_status in ('DRAFT','REJECTED') and n > 0
          when 'SUBMIT_AMENDMENT' then cap('SALES_REP') and o.doc_status = 'AMENDMENT'
          when 'CONFIRM' then cap('SALES_REP') and o.doc_status = 'APPROVED'
          when 'REOPEN' then cap('SALES_REP') and o.doc_status in ('SUBMITTED','APPROVED','REJECTED')
          when 'AMEND' then cap('SALES_REP') and o.doc_status in ('CONFIRMED','PARTIALLY_DISPATCHED')
          when 'CANCEL' then cap('SALES_REP') and o.doc_status in ('DRAFT','SUBMITTED','APPROVED','CONFIRMED','REJECTED') and o.dispatched_qty = 0
          when 'CLOSE' then cap('SALES_REP') and o.doc_status in ('PARTIALLY_DISPATCHED','DISPATCHED','CONFIRMED')
          when 'CREDIT_OVERRIDE' then cap('SALES_REP') and o.doc_status in ('DRAFT','SUBMITTED','APPROVED','REJECTED') and o.credit_status = 'HOLD'
          when 'RESERVE' then (cap('SALES_REP') or cap('DISPATCHER')) and o.doc_status in ('CONFIRMED','PARTIALLY_DISPATCHED')
          when 'PICK' then cap('DISPATCHER') and o.doc_status in ('CONFIRMED','PARTIALLY_DISPATCHED')
          when 'DELIVER' then cap('DISPATCHER') and o.doc_status in ('CONFIRMED','PARTIALLY_DISPATCHED')
          when 'INVOICE' then cap('BILLING_CLERK') and o.doc_status in ('CONFIRMED','PARTIALLY_DISPATCHED','DISPATCHED','CLOSED')
                              and o.invoiced_qty < o.ordered_qty
          else false end;
      end loop;
    when 'PICK_LIST' then
      for p in (select * from AFD_SAL_PICK_LISTS_V where pick_list_id = p_doc_id) loop
        l_co := p.company_id;
        l_ok := cap('DISPATCHER') and case a
          when 'CONFIRM' then p.doc_status in ('OPEN','PARTIALLY_PICKED')
          when 'CANCEL' then p.doc_status = 'OPEN' when 'DELIVER' then p.doc_status in ('PICKED','PARTIALLY_PICKED')
          when 'PRINT' then true else false end;
      end loop;
    when 'DELIVERY_NOTE' then
      for d in (select * from AFD_SAL_DELIVERIES_V where delivery_id = p_doc_id) loop
        l_co := d.company_id;
        l_ok := case a
          when 'PRINT' then d.doc_status not in ('CANCELLED')
          when 'EDIT' then cap('DISPATCHER') and d.doc_status in ('DRAFT','AUTHORIZED','PACKED','DISPATCHED') and d.eway_status <> 'MANUALLY_RECORDED'
          when 'EDIT_LINES' then cap('DISPATCHER') and d.doc_status = 'DRAFT'
          when 'AUTHORIZE' then cap('DISPATCHER') and d.doc_status = 'DRAFT'
          when 'PACK' then cap('DISPATCHER') and d.doc_status in ('DRAFT','AUTHORIZED')
          when 'PACKED' then cap('DISPATCHER') and d.doc_status = 'AUTHORIZED' and d.package_count > 0
          when 'DISPATCH' then cap('DISPATCHER') and d.doc_status in ('AUTHORIZED','PACKED')
          when 'POD' then cap('DISPATCHER') and d.doc_status = 'DISPATCHED'
          when 'CANCEL' then cap('DISPATCHER') and d.doc_status in ('DRAFT','AUTHORIZED','PACKED')
          when 'REVERSE' then cap('DISPATCHER') and d.doc_status in ('DISPATCHED','DELIVERED')
          when 'REFRESH' then (cap('DISPATCHER') or cap('SALES_REP')) and d.doc_status = 'REVERSAL_PENDING'
          when 'INVOICE' then cap('BILLING_CLERK') and d.doc_status in ('DISPATCHED','DELIVERED') and delivery_uninvoiced(d.delivery_id)
          when 'EWAY' then (cap('DISPATCHER') or cap('BILLING_CLERK')) and d.doc_status in ('AUTHORIZED','PACKED','DISPATCHED','DELIVERED')
                           and d.eway_status in ('REQUIRED','PREPARED','NOT_REQUIRED')
          when 'EWAY_RECORD' then (cap('DISPATCHER') or cap('BILLING_CLERK')) and d.eway_status = 'PREPARED'
          when 'RETURN' then (cap('SALES_REP') or cap('DISPATCHER')) and d.doc_status in ('DISPATCHED','DELIVERED')
          else false end;
      end loop;
    when 'SALES_INVOICE' then
      for i in (select * from AFD_SAL_INVOICES_V where invoice_id = p_doc_id) loop
        l_co := i.company_id;
        l_ok := case a
          when 'PRINT' then true
          when 'EDIT' then cap('BILLING_CLERK') and i.doc_status in ('DRAFT','REJECTED')
          when 'SUBMIT' then cap('BILLING_CLERK') and i.doc_status in ('DRAFT','REJECTED')
          when 'POST' then cap('BILLING_CLERK') and i.doc_status = 'APPROVED'
          when 'CANCEL' then cap('BILLING_CLERK') and (i.doc_status in ('DRAFT','SUBMITTED','APPROVED','REJECTED')
                                                       or (i.doc_status = 'POSTED' and i.einv_status <> 'MANUALLY_RECORDED'
                                                           and i.credited_amount = 0 and i.debited_amount = 0))
          when 'EINVOICE' then cap('BILLING_CLERK') and i.doc_status = 'POSTED'
                               and i.einv_status in ('PENDING_PREPARATION','PREPARED','VALIDATION_FAILED')
          when 'IRN' then cap('BILLING_CLERK') and i.einv_status = 'PREPARED'
          when 'CREDIT_NOTE' then cap('BILLING_CLERK') and i.doc_status = 'POSTED'
          when 'DEBIT_NOTE' then cap('BILLING_CLERK') and i.doc_status = 'POSTED'
          when 'RETURN' then (cap('SALES_REP') or cap('DISPATCHER')) and i.doc_status = 'POSTED'
          else false end;
      end loop;
    when 'CREDIT_NOTE' then
      for x in (select * from AFD_SAL_NOTES_V where note_id = p_doc_id) loop
        l_co := x.company_id;
        l_ok := case a
          when 'PRINT' then true
          when 'EDIT' then cap('BILLING_CLERK') and x.doc_status in ('DRAFT','REJECTED')
          when 'SUBMIT' then cap('BILLING_CLERK') and x.doc_status in ('DRAFT','REJECTED')
          when 'POST' then cap('BILLING_CLERK') and x.doc_status = 'APPROVED'
          when 'CANCEL' then cap('BILLING_CLERK') and x.doc_status in ('DRAFT','SUBMITTED','APPROVED','REJECTED')
          else false end;
      end loop;
    when 'SALES_RETURN' then
      for r in (select * from AFD_SAL_RETURNS_V where return_id = p_doc_id) loop
        l_co := r.company_id;
        select count(*) into n from AFD_SAL_RETURN_LINES where return_id = r.return_id;
        l_ok := case a
          when 'PRINT' then true
          when 'EDIT' then (cap('SALES_REP') or cap('DISPATCHER')) and r.doc_status in ('DRAFT','REJECTED')
          when 'SUBMIT' then (cap('SALES_REP') or cap('DISPATCHER')) and r.doc_status in ('DRAFT','REJECTED') and n > 0
          when 'RECEIVE' then cap('DISPATCHER') and r.doc_status in ('APPROVED','PARTIALLY_RECEIVED')
          when 'REFRESH' then cap('DISPATCHER') and r.doc_status in ('APPROVED','PARTIALLY_RECEIVED')
          when 'INSPECT' then cap('DISPATCHER') and r.doc_status in ('PARTIALLY_RECEIVED','RECEIVED')
          when 'CREDIT' then cap('BILLING_CLERK') and r.doc_status in ('PARTIALLY_RECEIVED','RECEIVED','INSPECTED')
          when 'REPLACE' then cap('SALES_REP') and r.doc_status in ('PARTIALLY_RECEIVED','RECEIVED','INSPECTED')
          when 'CLOSE' then (cap('SALES_REP') or cap('DISPATCHER')) and r.doc_status in ('RECEIVED','INSPECTED','PARTIALLY_RECEIVED')
          when 'CANCEL' then (cap('SALES_REP') or cap('DISPATCHER')) and r.doc_status in ('DRAFT','SUBMITTED','APPROVED','REJECTED')
          else false end;
      end loop;
    else
      l_ok := false;
    end case;
    return case when l_ok then 'Y' else 'N' end;
  exception when others then return 'N';
  end;

  function timeline_html(p_doc_type in varchar2, p_doc_id in number) return clob is
    l clob; n pls_integer := 0;
  begin
    if p_doc_id is null then return null; end if;
    l := '<div class="af-timeline"><h3 class="af-section-title">Approvals</h3><ol class="af-timeline__list">';
    for t in (select t.cycle_no, t.level_no, t.level_name, t.status, t.acted_by, t.acted_at, t.comments
                from AFD_APPROVAL_TASKS t
               where t.doc_type = p_doc_type and t.doc_id = p_doc_id and t.module_code = 'SALES'
                 and t.company_id in (select company_id from AFD_SAL_MY_COMPANIES_V)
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
    for h in (select action, to_status, remarks, performed_by, performed_at from AFD_SAL_HISTORY_V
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

  function related_html(p_doc_type in varchar2, p_doc_id in number) return clob is
    l clob; n pls_integer := 0;
    procedure item(p_label varchar2, p_type varchar2, p_id number, p_no varchar2, p_status varchar2) is
      u varchar2(4000);
    begin
      if p_id is null then return; end if;
      begin u := doc_url(p_type, p_id); exception when others then u := null; end;
      n := n + 1;
      l := l || '<li><span class="af-muted">' || apex_escape.html(p_label) || '</span> '
             || case when u is not null then '<a href="' || apex_escape.html_attribute(u) || '">' || apex_escape.html(nvl(p_no, '#' || p_id)) || '</a>'
                     else apex_escape.html(nvl(p_no, '#' || p_id)) end
             || case when p_status is not null then ' ' || status_badge(p_status) end || '</li>';
    end;
    procedure order_family(p_order_id number) is
    begin
      for d in (select delivery_id, delivery_no, doc_status from AFD_SAL_DELIVERIES_V where order_id = p_order_id order by delivery_id) loop
        item('Delivery', 'DELIVERY_NOTE', d.delivery_id, d.delivery_no, d.doc_status);
      end loop;
      for p in (select pick_list_id, pick_no, doc_status from AFD_SAL_PICK_LISTS_V where order_id = p_order_id order by pick_list_id) loop
        item('Pick list', 'PICK_LIST', p.pick_list_id, p.pick_no, p.doc_status);
      end loop;
      for i in (select invoice_id, invoice_ref, doc_status from AFD_SAL_INVOICES_V where order_id = p_order_id order by invoice_id) loop
        item('Invoice', 'SALES_INVOICE', i.invoice_id, i.invoice_ref, i.doc_status);
      end loop;
    end;
  begin
    if p_doc_id is null then return null; end if;
    l := '<ul class="af-related-docs">';
    case p_doc_type
    when 'SALES_ENQUIRY' then
      for q in (select quote_id, quote_ref, doc_status from AFD_SAL_QUOTES_V where enquiry_id = p_doc_id order by quote_id) loop
        item('Quotation', 'SALES_QUOTATION', q.quote_id, q.quote_ref, q.doc_status);
      end loop;
    when 'SALES_QUOTATION' then
      for q in (select * from AFD_SAL_QUOTES_V where quote_id = p_doc_id) loop
        for e in (select enquiry_id, enquiry_no, doc_status from AFD_SAL_ENQUIRIES_V where enquiry_id = q.enquiry_id) loop
          item('Enquiry', 'SALES_ENQUIRY', e.enquiry_id, e.enquiry_no, e.doc_status);
        end loop;
        for r in (select quote_id, quote_ref, doc_status from AFD_SAL_QUOTES_V where quote_no = q.quote_no and quote_id <> q.quote_id
                     and company_id = q.company_id order by revision_no) loop
          item('Revision', 'SALES_QUOTATION', r.quote_id, r.quote_ref, r.doc_status);
        end loop;
        for o in (select order_id, order_no, doc_status from AFD_SAL_ORDERS_V where quote_id = q.quote_id order by order_id) loop
          item('Order', 'SALES_ORDER', o.order_id, o.order_no, o.doc_status);
        end loop;
      end loop;
    when 'SALES_CONTRACT' then
      for o in (select order_id, order_no, doc_status from AFD_SAL_ORDERS_V where contract_id = p_doc_id order by order_id) loop
        item('Release order', 'SALES_ORDER', o.order_id, o.order_no, o.doc_status);
      end loop;
    when 'SALES_ORDER' then
      for o in (select * from AFD_SAL_ORDERS_V where order_id = p_doc_id) loop
        for q in (select quote_id, quote_ref, doc_status from AFD_SAL_QUOTES_V where quote_id = o.quote_id) loop
          item('Quotation', 'SALES_QUOTATION', q.quote_id, q.quote_ref, q.doc_status);
        end loop;
        for k in (select contract_id, contract_no, doc_status from AFD_SAL_CONTRACTS_V where contract_id = o.contract_id) loop
          item('Contract', 'SALES_CONTRACT', k.contract_id, k.contract_no, k.doc_status);
        end loop;
        for r in (select return_id, return_no, doc_status from AFD_SAL_RETURNS_V where return_id = o.return_id) loop
          item('Return', 'SALES_RETURN', r.return_id, r.return_no, r.doc_status);
        end loop;
        for c in (select request_id, request_no, req_status from AFD_SAL_CREDIT_REQUESTS_V where order_id = o.order_id order by request_id) loop
          item('Credit request', 'CREDIT_REQUEST', c.request_id, c.request_no, c.req_status);
        end loop;
        order_family(o.order_id);
      end loop;
    when 'PICK_LIST' then
      for p in (select * from AFD_SAL_PICK_LISTS_V where pick_list_id = p_doc_id) loop
        item('Order', 'SALES_ORDER', p.order_id, p.order_no, null);
        for d in (select delivery_id, delivery_no, doc_status from AFD_SAL_DELIVERIES_V where pick_list_id = p.pick_list_id) loop
          item('Delivery', 'DELIVERY_NOTE', d.delivery_id, d.delivery_no, d.doc_status);
        end loop;
      end loop;
    when 'DELIVERY_NOTE' then
      for d in (select * from AFD_SAL_DELIVERIES_V where delivery_id = p_doc_id) loop
        item('Order', 'SALES_ORDER', d.order_id, d.order_no, null);
        for x in (select distinct i.invoice_id, nvl(i.invoice_no, 'Draft ' || i.invoice_id) invoice_ref, i.doc_status
                    from AFD_SAL_INVOICE_LINES il join AFD_SAL_INVOICES i on i.invoice_id = il.invoice_id
                    join AFD_SAL_DELIVERY_LINES dl on dl.delivery_line_id = il.delivery_line_id
                   where dl.delivery_id = d.delivery_id) loop
          item('Invoice', 'SALES_INVOICE', x.invoice_id, x.invoice_ref, x.doc_status);
        end loop;
        for k in (select distinct k.inv_doc_id, v.doc_no, v.doc_status, k.link_kind from AFD_SAL_INV_LINKS k
                    join AFD_SAL_DELIVERY_LINES dl on dl.delivery_line_id = k.sales_line_id join AFD_INV_DOCS v on v.doc_id = k.inv_doc_id
                   where k.sales_doc_type = 'DELIVERY_NOTE' and dl.delivery_id = d.delivery_id order by k.inv_doc_id) loop
          item(case k.link_kind when 'ISSUE' then 'Inventory issue' else 'Inventory reversal' end, 'MATERIAL_ISSUE', k.inv_doc_id, k.doc_no, k.doc_status);
        end loop;
        for r in (select return_id, return_no, doc_status from AFD_SAL_RETURNS_V where delivery_id = d.delivery_id) loop
          item('Return', 'SALES_RETURN', r.return_id, r.return_no, r.doc_status);
        end loop;
      end loop;
    when 'SALES_INVOICE' then
      for i in (select * from AFD_SAL_INVOICES_V where invoice_id = p_doc_id) loop
        item('Order', 'SALES_ORDER', i.order_id, i.order_no, null);
        for n2 in (select note_id, note_ref, doc_status, note_kind from AFD_SAL_NOTES_V where invoice_id = i.invoice_id order by note_id) loop
          item(initcap(n2.note_kind) || ' note', case n2.note_kind when 'CREDIT' then 'CREDIT_NOTE' else 'SALES_DEBIT_NOTE' end,
               n2.note_id, n2.note_ref, n2.doc_status);
        end loop;
        for r in (select return_id, return_no, doc_status from AFD_SAL_RETURNS_V where invoice_id = i.invoice_id) loop
          item('Return', 'SALES_RETURN', r.return_id, r.return_no, r.doc_status);
        end loop;
      end loop;
    when 'CREDIT_NOTE' then
      for x in (select * from AFD_SAL_NOTES_V where note_id = p_doc_id) loop
        item('Invoice', 'SALES_INVOICE', x.invoice_id, x.invoice_no, null);
        for r in (select return_id, return_no, doc_status from AFD_SAL_RETURNS_V where return_id = x.return_id) loop
          item('Return', 'SALES_RETURN', r.return_id, r.return_no, r.doc_status);
        end loop;
      end loop;
    when 'SALES_RETURN' then
      for r in (select * from AFD_SAL_RETURNS_V where return_id = p_doc_id) loop
        item('Invoice', 'SALES_INVOICE', r.invoice_id, r.invoice_no, null);
        item('Delivery', 'DELIVERY_NOTE', r.delivery_id, r.delivery_no, null);
        item('Replacement order', 'SALES_ORDER', r.replacement_order_id, r.replacement_order_no, null);
        item('Credit note', 'CREDIT_NOTE', r.credit_note_id, r.credit_note_no, null);
        for k in (select distinct k.inv_doc_id, v.doc_no, v.doc_status, k.link_kind from AFD_SAL_INV_LINKS k
                    join AFD_SAL_RETURN_LINES x on x.return_line_id = k.sales_line_id join AFD_INV_DOCS v on v.doc_id = k.inv_doc_id
                   where k.sales_doc_type = 'SALES_RETURN' and x.return_id = r.return_id order by k.inv_doc_id) loop
          item(case k.link_kind when 'RETURN_RECEIPT' then 'Inventory receipt' else 'Inventory inspection' end,
               case k.link_kind when 'RETURN_RECEIPT' then 'MATERIAL_RETURN' else 'QUALITY_RELEASE' end, k.inv_doc_id, k.doc_no, k.doc_status);
        end loop;
      end loop;
    else
      null;
    end case;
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
    for c in (select m.*,
                (select nvl(sum(amount_base), 0) from AFD_SAL_REVENUE_V v where v.company_id = m.company_id
                    and v.doc_date >= trunc(sysdate, 'MM')) revenue_mtd,
                (select nvl(sum(amount_base - nvl(cogs_value_base, 0)), 0) from AFD_SAL_REVENUE_V v where v.company_id = m.company_id
                    and v.doc_date >= trunc(sysdate, 'MM')) margin_mtd,
                (select count(*) from AFD_SAL_ORDERS_V o where o.company_id = m.company_id and o.doc_status in ('CONFIRMED','PARTIALLY_DISPATCHED')) open_orders,
                (select nvl(sum(total_amount_base), 0) from AFD_SAL_ORDERS_V o where o.company_id = m.company_id
                    and o.doc_status in ('CONFIRMED','PARTIALLY_DISPATCHED')) open_order_value,
                (select count(*) from AFD_SAL_QUOTES_V q where q.company_id = m.company_id and q.doc_status in ('APPROVED','ACCEPTED','PARTIALLY_ORDERED')
                    and q.is_expired = 'N') open_quotes,
                (select count(*) from AFD_SAL_BACKLOG_V b where b.company_id = m.company_id and b.backorder_qty > 0) backorders,
                (select count(*) from AFD_SAL_DELIVERIES_V d where d.company_id = m.company_id and d.doc_status in ('DRAFT','AUTHORIZED','PACKED')) to_dispatch,
                (select count(*) from AFD_SAL_DELIVERIES_V d where d.company_id = m.company_id and d.doc_status in ('DISPATCHED','DELIVERED')
                    and exists (select 1 from AFD_SAL_DELIVERY_LINES x where x.delivery_id = d.delivery_id and x.line_status = 'DISPATCHED'
                                   and x.invoiced_qty < x.quantity)) to_invoice,
                (select count(*) from AFD_SAL_ORDERS_V o where o.company_id = m.company_id and o.credit_status = 'HOLD'
                    and o.doc_status in ('DRAFT','SUBMITTED','APPROVED')) credit_holds,
                (select nvl(sum(open_invoiced_base), 0) from AFD_SAL_EXPOSURE_AGEING_V a where a.company_id = m.company_id
                    and a.ageing_bucket <> 'NOT_DUE') overdue_exposure,
                (select count(*) from AFD_SAL_RETURNS_V r where r.company_id = m.company_id
                    and r.doc_status in ('SUBMITTED','APPROVED','PARTIALLY_RECEIVED','RECEIVED')) open_returns,
                (select count(*) from AFD_SAL_APPROVALS_V a where a.company_id = m.company_id and a.can_act = 'Y') my_approvals,
                (select count(*) from AFD_SAL_INVOICES_V i where i.company_id = m.company_id and i.einv_status in ('PENDING_PREPARATION','VALIDATION_FAILED')) einv_pending
                from AFD_SAL_MY_COMPANIES_V m order by m.company_name) loop
      n := n + 1;
      l := l || '<section class="af-pur-company"><h2 class="af-section-title">' || apex_escape.html(c.company_name) || '</h2><div class="af-kpis">';
      kpi('Net revenue this month', money(c.revenue_mtd, c.base_currency), 20900);
      kpi('Gross margin this month', money(c.margin_mtd, c.base_currency), 20900);
      kpi('Open orders', c.open_orders || ' · ' || money(c.open_order_value, c.base_currency), 20400);
      kpi('Open quotations', c.open_quotes, 20310);
      kpi('Lines on backorder', c.backorders, 20403, case when c.backorders > 0 then 'warning' end);
      kpi('Deliveries to dispatch', c.to_dispatch, 20510, case when c.to_dispatch > 0 then 'attention' end);
      kpi('Deliveries to invoice', c.to_invoice, 20510, case when c.to_invoice > 0 then 'attention' end);
      kpi('Orders on credit hold', c.credit_holds, 20400, case when c.credit_holds > 0 then 'warning' end);
      kpi('Overdue invoiced exposure', money(c.overdue_exposure, c.base_currency), 20903, case when c.overdue_exposure > 0 then 'warning' end);
      kpi('Open returns', c.open_returns, 20700);
      kpi('My approvals', c.my_approvals, 20050, case when c.my_approvals > 0 then 'attention' end);
      kpi('E-invoices to prepare', c.einv_pending, 20620, case when c.einv_pending > 0 then 'warning' end);
      l := l || '</div></section>';
    end loop;
    if n = 0 then
      l := '<div class="af-callout af-callout--info"><div>No company is available to you for Sales. A company administrator grants '
        || 'Sales access on the Sales access page.</div></div>';
    end if;
    return l || '<p class="af-muted af-small">Revenue is posted invoices less credit notes plus debit notes (taxable value). '
             || 'Exposure is invoiced and not credited; payments are not recorded in Sales.</p>';
  end;

  function credit_html(p_customer_id in number, p_amount_base in number default 0, p_order_id in number default null) return clob is
    l_lim number; l_exp number; l_st varchar2(20); l_cur varchar2(3); l_co number;
  begin
    select company_id into l_co from AFD_SAL_CUSTOMERS_V where customer_id = p_customer_id;
    l_cur := AFD_CORE.base_currency(l_co);
    l_lim := AFD_SAL.credit_limit_base(p_customer_id);
    l_exp := AFD_SAL.exposure(p_customer_id, p_order_id);
    l_st := AFD_SAL.credit_status(p_customer_id, nvl(p_amount_base, 0), p_order_id);
    return '<dl class="af-dl af-credit"><dt>Credit limit</dt><dd>' || case when l_lim is null then 'No limit' else money(l_lim, l_cur) end || '</dd>'
        || '<dt>Exposure</dt><dd>' || money(l_exp, l_cur) || '</dd>'
        || case when nvl(p_amount_base, 0) <> 0 then '<dt>This document</dt><dd>' || money(p_amount_base, l_cur) || '</dd>' end
        || '<dt>Available</dt><dd>' || case when l_lim is null then '-' else money(l_lim - l_exp - nvl(p_amount_base, 0), l_cur) end || '</dd>'
        || '<dt>Credit check</dt><dd>' || status_badge(l_st) || '</dd></dl>'
        || '<p class="af-muted af-small">Provisional: open orders, uninvoiced dispatches and posted invoices less credit notes. '
        || 'Customer payments are not recorded in Sales.</p>';
  exception
    when no_data_found then return null;
    when others then
      -- A business error (for example no exchange rate from the customer currency to the base currency) is shown in place,
      -- so the rest of the page stays usable; anything else is raised.
      if sqlcode between -20999 and -20000 then
        return '<div class="af-callout af-callout--warning"><div><strong>Credit position unavailable:</strong> '
            || apex_escape.html(regexp_replace(substr(sqlerrm, 1, 400), '^ORA-[0-9]+: ', '')) || '</div></div>';
      end if;
      raise;
  end;

  function customer_360_html(p_customer_id in number) return clob is
    l clob; c AFD_SAL_CUSTOMERS_V%rowtype; l_cur varchar2(3);
  begin
    begin
      select * into c from AFD_SAL_CUSTOMERS_V where customer_id = p_customer_id;
    exception when no_data_found then return null;
    end;
    l_cur := AFD_CORE.base_currency(c.company_id);
    l := '<div class="af-c360">' || credit_html(p_customer_id) || '<dl class="af-dl">';
    for s in (select (select nvl(sum(amount_base), 0) from AFD_SAL_REVENUE_V where customer_id = c.customer_id
                         and doc_date >= add_months(trunc(sysdate), -12)) rev12,
                     (select count(*) from AFD_SAL_ORDERS where customer_id = c.customer_id and doc_status in ('CONFIRMED','PARTIALLY_DISPATCHED')) open_orders,
                     (select count(*) from AFD_SAL_QUOTES where customer_id = c.customer_id and doc_status in ('APPROVED','ACCEPTED','PARTIALLY_ORDERED')) open_quotes,
                     (select max(invoice_date) from AFD_SAL_INVOICES where customer_id = c.customer_id and doc_status = 'POSTED') last_invoice,
                     (select count(*) from AFD_SAL_RETURNS where customer_id = c.customer_id and doc_status not in ('CANCELLED','REJECTED')) returns_cnt
                from dual) loop
      l := l || '<dt>Net revenue, last 12 months</dt><dd>' || money(s.rev12, l_cur) || '</dd>'
             || '<dt>Open orders</dt><dd>' || s.open_orders || '</dd><dt>Open quotations</dt><dd>' || s.open_quotes || '</dd>'
             || '<dt>Last invoice</dt><dd>' || nvl(to_char(s.last_invoice, 'YYYY-MM-DD'), '-') || '</dd>'
             || '<dt>Returns</dt><dd>' || s.returns_cnt || '</dd>';
    end loop;
    return l || '</dl></div>';
  end;

  function availability_html(p_order_id in number) return clob is
    l clob; n pls_integer := 0;
  begin
    l := '<table class="af-mini-table"><thead><tr><th>Line</th><th>Item</th><th>Open</th><th>Reserved</th><th>Picked</th>'
      || '<th>Free in warehouse (base)</th></tr></thead><tbody>';
    for b in (select * from AFD_SAL_ORDER_LINES_V where order_id = p_order_id and is_stock = 'Y' and line_status in ('OPEN','PARTIAL')
               order by line_no) loop
      n := n + 1;
      l := l || '<tr><td>' || b.line_no || '</td><td>' || apex_escape.html(b.item_label) || '</td><td>' || qty(b.open_qty) || ' '
             || apex_escape.html(b.unit_code) || '</td><td>' || qty(b.reserved_qty) || '</td><td>' || qty(b.picked_qty) || '</td><td>'
             || case when b.warehouse_id is not null then qty(AFD_INV.free_qty(b.item_id, b.warehouse_id)) else '-' end || '</td></tr>';
    end loop;
    if n = 0 then return '<p class="af-muted">No open stock lines.</p>'; end if;
    return l || '</tbody></table>';
  end;
end AFD_SAL_UI;
/
