-- Presentation helpers for the Purchase pages (APEX 30000-30299). No business rules live here:
-- every action is performed by AFD_PUR* packages, which enforce access and state rules.
create or replace package AFD_PUR_UI authid definer as
  procedure handle_error(p_code in number, p_message in varchar2);
  function  doc_page(p_doc_type in varchar2) return number;
  function  doc_url(p_doc_type in varchar2, p_doc_id in number) return varchar2;
  function  timeline_html(p_doc_type in varchar2, p_doc_id in number) return clob;
  function  related_html(p_doc_type in varchar2, p_doc_id in number) return clob;
  function  dashboard_html return clob;
  function  status_badge(p_status in varchar2) return varchar2;
  function  money(p_amount in number, p_currency in varchar2) return varchar2;
  -- Current status of a record for page conditions (null when missing or outside the user's companies).
  function  status_of(p_kind in varchar2, p_id in number) return varchar2;
end AFD_PUR_UI;
/

create or replace package body AFD_PUR_UI as

  procedure handle_error(p_code in number, p_message in varchar2) is
    l varchar2(4000) := regexp_substr(p_message, '^[^' || chr(10) || ']*');
  begin
    l := regexp_replace(l, '^ORA-[0-9]+: ', '');
    l := case
           when p_code between -20999 and -20000 then l
           when p_code = -1    then 'This value already exists. Use a different number or code.'
           when p_code = -2290 then 'A value is not allowed by a business rule (' || lower(regexp_substr(p_message, '\.([A-Z0-9_$#]+)\)', 1, 1, null, 1)) || ').'
           when p_code = -2291 then 'A selected record does not exist or belongs to another company.'
           when p_code = -2292 then 'This record is used by other records and cannot be changed this way.'
           when p_code in (-1400, -1407) then 'A required value is missing.'
           when p_code = -54   then 'Another user is changing this record. Try again in a moment.'
           when p_code = -8177 then 'The record changed while you were working. Refresh and try again.'
           else 'The action could not be completed: ' || l
         end;
    apex_error.add_error(p_message => l, p_display_location => apex_error.c_inline_in_notification);
  end;

  function doc_page(p_doc_type in varchar2) return number is
  begin
    return case p_doc_type
             when 'PURCHASE_REQUISITION' then 30031
             when 'PURCHASE_ORDER'       then 30051
             when 'PURCHASE_RFQ'         then 30041
             when 'PURCHASE_CONTRACT'    then 30061
             when 'GOODS_RECEIPT'        then 30071
             when 'SERVICE_ENTRY'        then 30071
             when 'PURCHASE_RETURN'      then 30076
             when 'SUPPLIER_INVOICE'     then 30081
             when 'PURCHASE_DEBIT_NOTE'  then 30086
             when 'PURCHASE_CREDIT_NOTE' then 30086
             when 'SUPPLIER_ADVANCE'     then 30088
             when 'PAYMENT_REQUEST'      then 30090
             when 'LANDED_COST'          then 30079
             when 'SUPPLIER'             then 30021
           end;
  end;

  function doc_item(p_doc_type in varchar2) return varchar2 is
  begin
    return case p_doc_type
             when 'PURCHASE_REQUISITION' then 'P30031_REQ_ID'
             when 'PURCHASE_ORDER'       then 'P30051_PO_ID'
             when 'PURCHASE_RFQ'         then 'P30041_RFQ_ID'
             when 'PURCHASE_CONTRACT'    then 'P30061_CONTRACT_ID'
             when 'GOODS_RECEIPT'        then 'P30071_RECEIPT_ID'
             when 'SERVICE_ENTRY'        then 'P30071_RECEIPT_ID'
             when 'PURCHASE_RETURN'      then 'P30076_RETURN_ID'
             when 'SUPPLIER_INVOICE'     then 'P30081_INVOICE_ID'
             when 'PURCHASE_DEBIT_NOTE'  then 'P30086_NOTE_ID'
             when 'PURCHASE_CREDIT_NOTE' then 'P30086_NOTE_ID'
             when 'SUPPLIER_ADVANCE'     then 'P30088_ADVANCE_ID'
             when 'PAYMENT_REQUEST'      then 'P30090_PAY_REQUEST_ID'
             when 'LANDED_COST'          then 'P30079_LANDED_COST_ID'
             when 'SUPPLIER'             then 'P30021_SUPPLIER_ID'
           end;
  end;

  function doc_url(p_doc_type in varchar2, p_doc_id in number) return varchar2 is
    l_page number := doc_page(p_doc_type);
  begin
    if l_page is null or p_doc_id is null then return null; end if;
    return apex_page.get_url(p_page => l_page, p_clear_cache => to_char(l_page), p_items => doc_item(p_doc_type),
                             p_values => to_char(p_doc_id));
  end;

  function status_badge(p_status in varchar2) return varchar2 is
  begin
    return '<span class="af-badge af-badge--' || apex_escape.html_attribute(p_status) || '">'
        || apex_escape.html(initcap(replace(p_status, '_', ' '))) || '</span>';
  end;

  function money(p_amount in number, p_currency in varchar2) return varchar2 is
  begin
    return p_currency || ' ' || to_char(nvl(p_amount, 0), 'FM999G999G999G990D00');
  end;

  function timeline_html(p_doc_type in varchar2, p_doc_id in number) return clob is
    l clob; n pls_integer := 0;
  begin
    if p_doc_id is null then return null; end if;
    l := '<div class="af-timeline"><h3 class="af-section-title">Approvals</h3><ol class="af-timeline__list">';
    for t in (select t.cycle_no, t.level_no, t.level_name, t.status, t.acted_by, t.acted_at, t.comments, t.required_count, t.due_at
                from AFD_APPROVAL_TASKS t
               where t.doc_type = p_doc_type and t.doc_id = p_doc_id
                 and t.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)
               order by t.cycle_no desc, t.level_no) loop
      n := n + 1;
      l := l || '<li class="af-timeline__item af-timeline__item--' || lower(t.status) || '"><strong>Cycle ' || t.cycle_no
             || ' · Level ' || t.level_no || ' · ' || apex_escape.html(t.level_name) || '</strong> ' || status_badge(t.status)
             || case when t.acted_by is not null then '<span class="af-muted"> by ' || apex_escape.html(t.acted_by) || ' · '
                     || to_char(t.acted_at, 'YYYY-MM-DD HH24:MI') || ' UTC</span>' end
             || case when t.comments is not null then '<p>' || apex_escape.html(t.comments) || '</p>' end
             || case when t.status in ('PENDING','WAITING') and t.due_at is not null then '<span class="af-muted"> Due '
                     || to_char(t.due_at, 'YYYY-MM-DD HH24:MI') || ' UTC</span>' end || '</li>';
    end loop;
    if n = 0 then l := l || '<li class="af-muted">No approval requested yet.</li>'; end if;
    l := l || '</ol><h3 class="af-section-title">History</h3><ol class="af-timeline__list">';
    n := 0;
    for h in (select action, from_status, to_status, remarks, performed_by, performed_at
                from AFD_PUR_HISTORY_V where doc_type = p_doc_type and doc_id = p_doc_id
               order by history_id desc fetch first 30 rows only) loop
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
  begin
    if p_doc_id is null then return null; end if;
    l := '<ul class="af-related-docs">';
    for r in (select distinct to_type, to_id, to_no, to_status from AFD_PUR_DOC_LINKS_V
               where from_type = p_doc_type and from_id = p_doc_id order by to_type, to_no) loop
      n := n + 1;
      l := l || '<li><span class="af-muted">' || apex_escape.html(initcap(replace(r.to_type, '_', ' '))) || '</span> '
             || case when doc_url(r.to_type, r.to_id) is not null
                     then '<a href="' || apex_escape.html_attribute(doc_url(r.to_type, r.to_id)) || '">' || apex_escape.html(r.to_no) || '</a>'
                     else apex_escape.html(r.to_no) end
             || ' ' || status_badge(r.to_status) || '</li>';
    end loop;
    if n = 0 then return '<p class="af-muted">No related documents yet.</p>'; end if;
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
    for d in (select v.*, c.company_name from AFD_PUR_DASHBOARD_V v join AFD_PUR_MY_COMPANIES_V c on c.company_id = v.company_id
               order by c.company_name) loop
      n := n + 1;
      l := l || '<section class="af-pur-company"><h2 class="af-section-title">' || apex_escape.html(d.company_name) || '</h2><div class="af-kpis">';
      kpi('My approvals', d.my_approvals, 30010, case when d.my_approvals > 0 then 'attention' end);
      kpi('Requisitions awaiting approval', d.pr_pending, 30030);
      kpi('Requisition lines to source', d.pr_lines_to_source, 30033);
      kpi('Orders awaiting approval', d.po_pending, 30050);
      kpi('Open orders', d.po_open, 30050);
      kpi('Late delivery lines', d.late_lines, 30054, case when d.late_lines > 0 then 'warning' end);
      kpi('Inspections pending', d.inspections, 30073);
      kpi('Invoice exceptions', d.invoice_exceptions, 30083, case when d.invoice_exceptions > 0 then 'warning' end);
      kpi('Contracts expiring', d.contracts_expiring, 30060);
      kpi('Integration items pending', d.integration_pending, 30202);
      kpi('Order spend this year', money(d.spend_ytd, d.base_currency), 30200);
      l := l || '</div></section>';
    end loop;
    if n = 0 then
      l := '<div class="af-callout af-callout--info"><div>No company is available to you for Purchase. Create a company in Configuration, '
        || 'then grant Purchase access on the Purchase access page.</div></div>';
    end if;
    return l;
  end;

  function status_of(p_kind in varchar2, p_id in number) return varchar2 is
    r varchar2(30);
  begin
    if p_id is null then return null; end if;
    case upper(p_kind)
      when 'REQ'        then select max(doc_status)      into r from AFD_PUR_REQUISITIONS where req_id = p_id and company_id in (select company_id from AFD_PUR_MY_COMPANIES_V);
      when 'RFQ'        then select max(doc_status)      into r from AFD_PUR_RFQS where rfq_id = p_id and company_id in (select company_id from AFD_PUR_MY_COMPANIES_V);
      when 'PO'         then select max(doc_status)      into r from AFD_PUR_ORDERS where po_id = p_id and company_id in (select company_id from AFD_PUR_MY_COMPANIES_V);
      when 'CONTRACT'   then select max(doc_status)      into r from AFD_PUR_CONTRACTS where contract_id = p_id and company_id in (select company_id from AFD_PUR_MY_COMPANIES_V);
      when 'RECEIPT'    then select max(doc_status)      into r from AFD_PUR_RECEIPTS where receipt_id = p_id and company_id in (select company_id from AFD_PUR_MY_COMPANIES_V);
      when 'RETURN'     then select max(doc_status)      into r from AFD_PUR_RETURNS where return_id = p_id and company_id in (select company_id from AFD_PUR_MY_COMPANIES_V);
      when 'INVOICE'    then select max(doc_status)      into r from AFD_PUR_INVOICES where invoice_id = p_id and company_id in (select company_id from AFD_PUR_MY_COMPANIES_V);
      when 'PRICE_LIST' then select max(pl_status)       into r from AFD_PUR_PRICE_LISTS where price_list_id = p_id and company_id in (select company_id from AFD_PUR_MY_COMPANIES_V);
      when 'SHIPMENT'   then select max(shipment_status) into r from AFD_PUR_SHIPMENTS where shipment_id = p_id and company_id in (select company_id from AFD_PUR_MY_COMPANIES_V);
      when 'AWARD'      then select max(award_status)    into r from AFD_PUR_AWARDS where award_id = p_id and company_id in (select company_id from AFD_PUR_MY_COMPANIES_V);
      when 'EXCEPTION'  then select max(exc_status)      into r from AFD_PUR_MATCH_EXCEPTIONS where exception_id = p_id and company_id in (select company_id from AFD_PUR_MY_COMPANIES_V);
      -- 'Y' when a debit note that is not cancelled exists for the return.
      when 'RETURN_NOTE' then select case when count(*) > 0 then 'Y' else 'N' end into r from AFD_PUR_NOTES where return_id = p_id and doc_status <> 'CANCELLED'
                          and company_id in (select company_id from AFD_PUR_MY_COMPANIES_V);
      else raise_application_error(-20000, 'Unknown record kind ' || p_kind);
    end case;
    return r;
  end;

end AFD_PUR_UI;
/
