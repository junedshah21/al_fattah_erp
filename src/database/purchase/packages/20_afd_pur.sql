create or replace package AFD_PUR authid definer as
  -- Purchase core: settings, suppliers, requisitions, purchase orders, amendments, contracts.
  c_pr  constant varchar2(30) := 'PURCHASE_REQUISITION';
  c_po  constant varchar2(30) := 'PURCHASE_ORDER';
  c_ctr constant varchar2(30) := 'PURCHASE_CONTRACT';

  procedure ensure_settings(p_company_id in number);

  -- Suppliers
  procedure supplier_start_onboarding(p_supplier_id in number);
  procedure supplier_verify_check(p_check_id in number, p_status in varchar2, p_reference in varchar2 default null,
                                  p_expiry in date default null, p_remarks in varchar2 default null);
  procedure supplier_approve(p_supplier_id in number, p_row_version in number default null);
  procedure supplier_block(p_supplier_id in number, p_reason in varchar2);
  procedure supplier_unblock(p_supplier_id in number);
  procedure supplier_refresh_risk(p_supplier_id in number);
  procedure assert_supplier_usable(p_company_id in number, p_supplier_id in number);
  function  best_price(p_company_id in number, p_supplier_id in number, p_item_id in number, p_unit_id in number,
                       p_qty in number, p_currency in varchar2, p_date in date) return number;
  procedure price_list_activate(p_price_list_id in number);

  -- Requisitions
  procedure req_recalc(p_req_id in number);
  procedure req_submit(p_req_id in number, p_row_version in number default null, p_request_key in varchar2 default null);
  procedure req_reopen(p_req_id in number);
  procedure req_cancel(p_req_id in number, p_reason in varchar2);
  procedure req_close(p_req_id in number, p_reason in varchar2 default null);
  procedure req_refresh_status(p_req_id in number);
  procedure req_on_decision(p_req_id in number, p_outcome in varchar2, p_comments in varchar2);

  -- Purchase orders
  procedure po_recalc(p_po_id in number);
  function  po_from_req_lines(p_company_id in number, p_supplier_id in number, p_req_line_ids in varchar2,
                              p_currency in varchar2 default null, p_warehouse_id in number default null) return number;
  function  po_open_qty(p_po_line_id in number) return number;
  procedure po_add_source(p_po_line_id in number, p_req_line_id in number, p_qty in number);
  procedure po_submit(p_po_id in number, p_row_version in number default null, p_request_key in varchar2 default null);
  procedure po_on_decision(p_po_id in number, p_outcome in varchar2, p_comments in varchar2);
  procedure po_reopen(p_po_id in number);
  procedure po_issue(p_po_id in number);
  procedure po_cancel(p_po_id in number, p_reason in varchar2);
  procedure po_close(p_po_id in number, p_reason in varchar2 default null);
  procedure po_start_amendment(p_po_id in number, p_reason in varchar2);
  procedure po_submit_amendment(p_po_id in number, p_request_key in varchar2 default null);
  procedure po_withdraw_amendment(p_po_id in number);
  procedure po_refresh_progress(p_po_id in number);
  procedure po_add_schedule(p_po_line_id in number, p_date in date, p_qty in number);

  -- Contracts and blanket agreements
  procedure contract_submit(p_contract_id in number, p_request_key in varchar2 default null);
  procedure contract_on_decision(p_contract_id in number, p_outcome in varchar2, p_comments in varchar2);
  procedure contract_terminate(p_contract_id in number, p_reason in varchar2);
  function  contract_release(p_contract_id in number) return number;
  procedure contract_refresh_expiry(p_company_id in number);

  -- Approval inbox dispatcher (used by every Purchase document)
  procedure approval_decide(p_task_id in number, p_action in varchar2, p_comments in varchar2, p_request_key in varchar2 default null);
end AFD_PUR;
/
create or replace package body AFD_PUR as

  ------------------------------------------------------------------ helpers
  procedure ensure_settings(p_company_id in number) is
    l_cur varchar2(3);
  begin
    select max(base_currency) into l_cur from AFD_SAAS_COMPANIES where company_id = p_company_id;
    if l_cur is null then AFD_CORE.fail('Set the company base currency under Configuration before using Purchase.'); end if;
    insert into AFD_PUR_SETTINGS (company_id, base_currency)
    select p_company_id, l_cur from dual where not exists (select 1 from AFD_PUR_SETTINGS where company_id = p_company_id);
  end;

  function settings(p_company_id in number) return AFD_PUR_SETTINGS%rowtype is
    s AFD_PUR_SETTINGS%rowtype;
  begin
    ensure_settings(p_company_id);
    select * into s from AFD_PUR_SETTINGS where company_id = p_company_id;
    return s;
  end;

  function lock_req(p_id in number) return AFD_PUR_REQUISITIONS%rowtype is
    r AFD_PUR_REQUISITIONS%rowtype;
  begin
    select * into r from AFD_PUR_REQUISITIONS where req_id = p_id for update;
    AFD_CORE.assert_access(r.company_id, 'VIEWER');
    return r;
  exception when no_data_found then AFD_CORE.fail('Requisition not found.');
  end;

  function lock_po(p_id in number) return AFD_PUR_ORDERS%rowtype is
    r AFD_PUR_ORDERS%rowtype;
  begin
    select * into r from AFD_PUR_ORDERS where po_id = p_id for update;
    AFD_CORE.assert_access(r.company_id, 'VIEWER');
    return r;
  exception when no_data_found then AFD_CORE.fail('Purchase order not found.');
  end;

  procedure set_req_status(r in AFD_PUR_REQUISITIONS%rowtype, p_to in varchar2, p_action in varchar2, p_remarks in varchar2 default null) is
  begin
    update AFD_PUR_REQUISITIONS set doc_status = p_to where req_id = r.req_id;
    AFD_CORE.history(r.company_id, c_pr, r.req_id, r.req_no, p_action, r.doc_status, p_to, p_remarks);
  end;

  procedure set_po_status(r in AFD_PUR_ORDERS%rowtype, p_to in varchar2, p_action in varchar2, p_remarks in varchar2 default null) is
  begin
    update AFD_PUR_ORDERS set doc_status = p_to where po_id = r.po_id;
    AFD_CORE.history(r.company_id, c_po, r.po_id, r.po_no, p_action, r.doc_status, p_to, p_remarks);
  end;

  ------------------------------------------------------------------ suppliers
  function lock_supplier(p_id in number) return AFD_PUR_SUPPLIERS%rowtype is
    s AFD_PUR_SUPPLIERS%rowtype;
  begin
    select * into s from AFD_PUR_SUPPLIERS where supplier_id = p_id for update;
    AFD_CORE.assert_any(s.company_id, 'SUPPLIER_MANAGER,BUYER');
    return s;
  exception when no_data_found then AFD_CORE.fail('Supplier not found.');
  end;

  procedure supplier_start_onboarding(p_supplier_id in number) is
    s AFD_PUR_SUPPLIERS%rowtype := lock_supplier(p_supplier_id);
  begin
    if s.lifecycle_status not in ('DRAFT','INACTIVE') then AFD_CORE.fail('Onboarding can start only for a draft or inactive supplier.'); end if;
    insert into AFD_PUR_ONBOARDING_CHECKS (supplier_id, company_id, check_code, check_name, is_mandatory)
    select s.supplier_id, s.company_id, c, n, m from (
      select 'TAX_REGISTRATION' c, 'Tax registration evidence' n, 'Y' m from dual union all
      select 'LEGAL_ENTITY', 'Legal entity / trade licence', 'Y' from dual union all
      select 'BANK_DETAILS', 'Bank details confirmed by call-back', 'Y' from dual union all
      select 'COMPLIANCE_DECLARATION', 'Anti-bribery, sanctions and conduct declaration', 'Y' from dual union all
      select 'QUALITY_CERTIFICATION', 'Quality or industry certification', 'N' from dual union all
      select 'INSURANCE', 'Insurance certificate', 'N' from dual) x
     where not exists (select 1 from AFD_PUR_ONBOARDING_CHECKS o where o.supplier_id = s.supplier_id and o.check_code = x.c);
    update AFD_PUR_SUPPLIERS set lifecycle_status = 'ONBOARDING' where supplier_id = s.supplier_id;
    AFD_CORE.history(s.company_id, 'SUPPLIER', s.supplier_id, s.supplier_code, 'ONBOARDING_STARTED', s.lifecycle_status, 'ONBOARDING');
  end;

  procedure supplier_verify_check(p_check_id in number, p_status in varchar2, p_reference in varchar2 default null,
                                  p_expiry in date default null, p_remarks in varchar2 default null) is
    c AFD_PUR_ONBOARDING_CHECKS%rowtype; s AFD_PUR_SUPPLIERS%rowtype;
  begin
    select * into c from AFD_PUR_ONBOARDING_CHECKS where check_id = p_check_id for update;
    s := lock_supplier(c.supplier_id);
    if p_status not in ('VERIFIED','REJECTED','WAIVED','PENDING') then AFD_CORE.fail('Invalid check status.'); end if;
    if p_status = 'WAIVED' and c.is_mandatory = 'Y' and not AFD_CORE.has_access(s.company_id, 'ADMIN') then
      AFD_CORE.fail('Only a Purchase administrator can waive a mandatory onboarding check.', -20100);
    end if;
    if p_status in ('WAIVED','REJECTED') and trim(p_remarks) is null then AFD_CORE.fail('Enter remarks for a waived or rejected check.'); end if;
    if p_expiry is not null and p_expiry < trunc(sysdate) then AFD_CORE.fail('The evidence has already expired.'); end if;
    update AFD_PUR_ONBOARDING_CHECKS
       set check_status = p_status, reference_no = nvl(p_reference, reference_no), expiry_date = p_expiry, remarks = p_remarks,
           verified_by = case when p_status <> 'PENDING' then AFD_CORE.app_user end,
           verified_at = case when p_status <> 'PENDING' then systimestamp end
     where check_id = p_check_id;
    AFD_CORE.history(s.company_id, 'SUPPLIER', s.supplier_id, s.supplier_code, 'CHECK_' || p_status, null, null, c.check_name);
  end;

  procedure supplier_approve(p_supplier_id in number, p_row_version in number default null) is
    s AFD_PUR_SUPPLIERS%rowtype := lock_supplier(p_supplier_id); n pls_integer;
  begin
    AFD_CORE.assert_access(s.company_id, 'SUPPLIER_MANAGER');
    AFD_CORE.check_version(p_row_version, s.row_version);
    if s.lifecycle_status <> 'ONBOARDING' then AFD_CORE.fail('Only a supplier in onboarding can be approved.'); end if;
    select count(*) into n from AFD_PUR_ONBOARDING_CHECKS
     where supplier_id = s.supplier_id and is_mandatory = 'Y' and check_status not in ('VERIFIED','WAIVED');
    if n > 0 then AFD_CORE.fail(n || ' mandatory onboarding check(s) are not verified.'); end if;
    if s.created_by = AFD_CORE.app_user and not AFD_CORE.self_approval_effective(s.company_id, AFD_CORE.app_user, 'SUPPLIER_MANAGER') then
      AFD_CORE.fail('Segregation of duties: the person who created the supplier cannot approve it.', -20100);
    end if;
    update AFD_PUR_SUPPLIERS set lifecycle_status = 'APPROVED', approved_by = AFD_CORE.app_user, approved_at = systimestamp
     where supplier_id = s.supplier_id;
    AFD_CORE.history(s.company_id, 'SUPPLIER', s.supplier_id, s.supplier_code, 'APPROVED', s.lifecycle_status, 'APPROVED');
  end;

  procedure supplier_block(p_supplier_id in number, p_reason in varchar2) is
    s AFD_PUR_SUPPLIERS%rowtype := lock_supplier(p_supplier_id);
  begin
    AFD_CORE.assert_access(s.company_id, 'SUPPLIER_MANAGER');
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for blocking the supplier.'); end if;
    update AFD_PUR_SUPPLIERS set lifecycle_status = 'BLOCKED', blocked_reason = p_reason where supplier_id = s.supplier_id;
    AFD_CORE.history(s.company_id, 'SUPPLIER', s.supplier_id, s.supplier_code, 'BLOCKED', s.lifecycle_status, 'BLOCKED', p_reason);
    AFD_CORE.notify(s.company_id, 'SUPPLIER', 'Supplier blocked: ' || s.legal_name, p_reason, p_capability => 'BUYER',
                    p_doc_type => 'SUPPLIER', p_doc_id => s.supplier_id);
  end;

  procedure supplier_unblock(p_supplier_id in number) is
    s AFD_PUR_SUPPLIERS%rowtype := lock_supplier(p_supplier_id);
  begin
    AFD_CORE.assert_access(s.company_id, 'SUPPLIER_MANAGER');
    if s.lifecycle_status <> 'BLOCKED' then AFD_CORE.fail('The supplier is not blocked.'); end if;
    update AFD_PUR_SUPPLIERS set lifecycle_status = case when approved_at is not null then 'APPROVED' else 'ONBOARDING' end,
           blocked_reason = null where supplier_id = s.supplier_id;
    AFD_CORE.history(s.company_id, 'SUPPLIER', s.supplier_id, s.supplier_code, 'UNBLOCKED', 'BLOCKED', null);
  end;

  procedure supplier_refresh_risk(p_supplier_id in number) is
    l number; s AFD_PUR_SUPPLIERS%rowtype;
  begin
    select * into s from AFD_PUR_SUPPLIERS where supplier_id = p_supplier_id;
    AFD_CORE.assert_access(s.company_id, 'VIEWER');
    select max(risk_score) into l from AFD_PUR_SUPPLIER_RISKS where supplier_id = p_supplier_id and risk_status = 'OPEN';
    update AFD_PUR_SUPPLIERS
       set risk_rating = case when l is null then case when (select count(*) from AFD_PUR_SUPPLIER_RISKS where supplier_id = p_supplier_id) > 0 then 'LOW' else 'UNRATED' end
                              when l >= 20 then 'CRITICAL' when l >= 12 then 'HIGH' when l >= 6 then 'MEDIUM' else 'LOW' end
     where supplier_id = p_supplier_id;
  end;

  procedure assert_supplier_usable(p_company_id in number, p_supplier_id in number) is
    s AFD_PUR_SUPPLIERS%rowtype;
  begin
    select * into s from AFD_PUR_SUPPLIERS where supplier_id = p_supplier_id and company_id = p_company_id;
    if s.lifecycle_status <> 'APPROVED' then
      AFD_CORE.fail('Supplier ' || s.supplier_code || ' is ' || lower(s.lifecycle_status) || '; only approved suppliers can be used.');
    end if;
  exception when no_data_found then AFD_CORE.fail('The supplier does not belong to this company.', -20100);
  end;

  function best_price(p_company_id in number, p_supplier_id in number, p_item_id in number, p_unit_id in number,
                      p_qty in number, p_currency in varchar2, p_date in date) return number is
    l number;
  begin
    select max(round(l.unit_price * (1 - l.discount_pct / 100), 6)
               * AFD_CORE.fx_rate(p_company_id, h.currency_code, p_currency, p_date))
           keep (dense_rank first order by l.min_qty desc)
      into l
      from AFD_PUR_PRICE_LISTS h join AFD_PUR_PRICE_LIST_LINES l on l.price_list_id = h.price_list_id
     where h.company_id = p_company_id and h.supplier_id = p_supplier_id and h.pl_status = 'ACTIVE'
       and p_date between h.valid_from and nvl(h.valid_to, p_date)
       and l.item_id = p_item_id and l.unit_id = p_unit_id and l.min_qty <= nvl(p_qty, 0);
    return l;
  end;

  procedure price_list_activate(p_price_list_id in number) is
    h AFD_PUR_PRICE_LISTS%rowtype; n pls_integer;
  begin
    select * into h from AFD_PUR_PRICE_LISTS where price_list_id = p_price_list_id for update;
    AFD_CORE.assert_any(h.company_id, 'BUYER,SUPPLIER_MANAGER');
    if h.pl_status <> 'DRAFT' then AFD_CORE.fail('Only a draft price list can be activated.'); end if;
    assert_supplier_usable(h.company_id, h.supplier_id);
    select count(*) into n from AFD_PUR_PRICE_LIST_LINES where price_list_id = h.price_list_id;
    if n = 0 then AFD_CORE.fail('Add at least one price line.'); end if;
    select count(*) into n from AFD_PUR_PRICE_LISTS o
     where o.supplier_id = h.supplier_id and o.currency_code = h.currency_code and o.pl_status = 'ACTIVE'
       and o.price_list_id <> h.price_list_id
       and o.valid_from <= nvl(h.valid_to, date '9999-12-31') and nvl(o.valid_to, date '9999-12-31') >= h.valid_from
       and exists (select 1 from AFD_PUR_PRICE_LIST_LINES a join AFD_PUR_PRICE_LIST_LINES b on b.item_id = a.item_id and b.unit_id = a.unit_id
                    where a.price_list_id = o.price_list_id and b.price_list_id = h.price_list_id);
    if n > 0 then AFD_CORE.fail('Another active price list for this supplier and currency overlaps these dates and items.'); end if;
    update AFD_PUR_PRICE_LISTS set pl_status = 'ACTIVE' where price_list_id = h.price_list_id;
  end;

  ------------------------------------------------------------------ requisitions
  procedure req_recalc(p_req_id in number) is
  begin
    update AFD_PUR_REQUISITIONS r
       set total_amount = (select nvl(sum(line_amount), 0) from AFD_PUR_REQ_LINES l where l.req_id = r.req_id and l.line_status <> 'CANCELLED')
     where req_id = p_req_id;
  end;

  procedure req_reserve(r in AFD_PUR_REQUISITIONS%rowtype, p_enforce in boolean) is
    l_res varchar2(20); l_status varchar2(20) := 'NO_BUDGET'; l_remaining number;
  begin
    for l in (select * from AFD_PUR_REQ_LINES where req_id = r.req_id and line_status in ('OPEN','SOURCING')) loop
      l_remaining := round((l.quantity - l.ordered_qty) * l.est_unit_price, 4);
      if l_remaining > 0 then
        l_res := AFD_CORE.budget_consume(r.company_id, c_pr, r.req_id, l.req_line_id, r.req_date,
                   nvl(l.cost_center_id, r.cost_center_id), nvl(l.project_id, r.project_id), l.account_ref_id,
                   l_remaining, r.currency_code, 'RESERVED', p_enforce);
        if l_res = 'EXCEEDED_ADV' or (l_res = 'WITHIN' and l_status = 'NO_BUDGET') then l_status := l_res; end if;
      end if;
    end loop;
    update AFD_PUR_REQUISITIONS set budget_status = case l_status when 'WITHIN' then 'RESERVED' else l_status end where req_id = r.req_id;
  end;

  procedure req_submit(p_req_id in number, p_row_version in number default null, p_request_key in varchar2 default null) is
    r AFD_PUR_REQUISITIONS%rowtype := lock_req(p_req_id); n pls_integer; s AFD_PUR_SETTINGS%rowtype; l_base number;
  begin
    AFD_CORE.assert_access(r.company_id, 'REQUESTER');
    AFD_CORE.check_version(p_row_version, r.row_version);
    AFD_CORE.claim_request(p_request_key, 'REQ_SUBMIT');
    if r.doc_status <> 'DRAFT' then AFD_CORE.fail('Only a draft requisition can be submitted.'); end if;
    select count(*) into n from AFD_PUR_REQ_LINES where req_id = r.req_id and line_status = 'OPEN';
    if n = 0 then AFD_CORE.fail('Add at least one line before submitting.'); end if;
    select count(*) into n from AFD_PUR_REQ_LINES where req_id = r.req_id and need_by_date < r.req_date;
    if n > 0 or r.need_by_date < r.req_date then AFD_CORE.fail('Need-by dates cannot be earlier than the requisition date.'); end if;
    select count(*) into n from AFD_PUR_REQ_LINES l join AFD_ITEMS i on i.item_id = l.item_id
     where l.req_id = r.req_id and i.status <> 'ACTIVE';
    if n > 0 then AFD_CORE.fail('One or more items are inactive or blocked.'); end if;
    if r.branch_id is not null then
      select count(*) into n from AFD_SAAS_BRANCHES where branch_id = r.branch_id and company_id = r.company_id;
      if n = 0 then AFD_CORE.fail('The branch belongs to another company.', -20100); end if;
    end if;
    if r.department_id is not null then
      select count(*) into n from AFD_SAAS_DEPARTMENTS where department_id = r.department_id and company_id = r.company_id;
      if n = 0 then AFD_CORE.fail('The department belongs to another company.', -20100); end if;
    end if;
    req_recalc(r.req_id);
    select * into r from AFD_PUR_REQUISITIONS where req_id = r.req_id;
    s := settings(r.company_id);
    if s.budget_check = 'Y' then req_reserve(r, true); end if;
    l_base := AFD_CORE.round_amt(r.total_amount * AFD_CORE.fx_rate(r.company_id, r.currency_code, s.base_currency, r.req_date), s.base_currency);
    set_req_status(r, 'SUBMITTED', 'SUBMITTED');
    AFD_CORE.approval_start(r.company_id, 'PURCHASE', c_pr, r.req_id, r.req_no, l_base, s.base_currency, r.branch_id);
  end;

  procedure req_on_decision(p_req_id in number, p_outcome in varchar2, p_comments in varchar2) is
    r AFD_PUR_REQUISITIONS%rowtype := lock_req(p_req_id);
  begin
    if r.doc_status <> 'SUBMITTED' then AFD_CORE.fail('The requisition is not awaiting approval.'); end if;
    if p_outcome = 'APPROVED' then
      set_req_status(r, 'APPROVED', 'APPROVED', p_comments);
      AFD_CORE.notify(r.company_id, 'REQUISITION', 'Requisition approved: ' || r.req_no, 'Ready for sourcing.',
                      p_capability => 'BUYER', p_doc_type => c_pr, p_doc_id => r.req_id);
      AFD_CORE.notify(r.company_id, 'REQUISITION', 'Your requisition ' || r.req_no || ' was approved', p_comments,
                      p_user => r.requester, p_doc_type => c_pr, p_doc_id => r.req_id);
    else
      AFD_CORE.budget_release(c_pr, r.req_id, 'RESERVED');
      update AFD_PUR_REQUISITIONS set budget_status = 'RELEASED' where req_id = r.req_id;
      set_req_status(r, 'REJECTED', 'REJECTED', p_comments);
      AFD_CORE.notify(r.company_id, 'REQUISITION', 'Your requisition ' || r.req_no || ' was rejected', p_comments,
                      p_user => r.requester, p_doc_type => c_pr, p_doc_id => r.req_id);
    end if;
  end;

  procedure req_reopen(p_req_id in number) is
    r AFD_PUR_REQUISITIONS%rowtype := lock_req(p_req_id);
  begin
    AFD_CORE.assert_access(r.company_id, 'REQUESTER');
    if r.doc_status <> 'REJECTED' then AFD_CORE.fail('Only a rejected requisition can be revised.'); end if;
    update AFD_PUR_REQUISITIONS set budget_status = 'NOT_CHECKED' where req_id = r.req_id;
    set_req_status(r, 'DRAFT', 'REOPENED');
  end;

  procedure req_cancel(p_req_id in number, p_reason in varchar2) is
    r AFD_PUR_REQUISITIONS%rowtype := lock_req(p_req_id); n number;
  begin
    AFD_CORE.assert_any(r.company_id, 'REQUESTER,BUYER');
    if trim(p_reason) is null then AFD_CORE.fail('Enter a cancellation reason.'); end if;
    if r.doc_status not in ('DRAFT','SUBMITTED','APPROVED','REJECTED') then AFD_CORE.fail('This requisition can no longer be cancelled.'); end if;
    select nvl(sum(ordered_qty), 0) into n from AFD_PUR_REQ_LINES where req_id = r.req_id;
    if n > 0 then AFD_CORE.fail('Lines of this requisition are already on purchase orders or RFQs; close it instead.'); end if;
    AFD_CORE.approval_cancel(c_pr, r.req_id);
    AFD_CORE.budget_release(c_pr, r.req_id, 'RESERVED');
    update AFD_PUR_REQ_LINES set line_status = 'CANCELLED' where req_id = r.req_id;
    update AFD_PUR_REQUISITIONS set budget_status = case when budget_status in ('RESERVED','WITHIN','EXCEEDED_ADV') then 'RELEASED' else budget_status end
     where req_id = r.req_id;
    set_req_status(r, 'CANCELLED', 'CANCELLED', p_reason);
  end;

  procedure req_close(p_req_id in number, p_reason in varchar2 default null) is
    r AFD_PUR_REQUISITIONS%rowtype := lock_req(p_req_id);
  begin
    AFD_CORE.assert_any(r.company_id, 'BUYER,REQUESTER');
    if r.doc_status not in ('APPROVED','PARTIALLY_ORDERED','ORDERED') then AFD_CORE.fail('Only an approved requisition can be closed.'); end if;
    AFD_CORE.budget_release(c_pr, r.req_id, 'RESERVED');
    update AFD_PUR_REQ_LINES set line_status = 'CLOSED' where req_id = r.req_id and line_status in ('OPEN','SOURCING');
    set_req_status(r, 'CLOSED', 'CLOSED', p_reason);
  end;

  procedure req_refresh_status(p_req_id in number) is
    r AFD_PUR_REQUISITIONS%rowtype; n_open number; n_ord number;
  begin
    select * into r from AFD_PUR_REQUISITIONS where req_id = p_req_id for update;
    update AFD_PUR_REQ_LINES set line_status = case when ordered_qty >= quantity then 'ORDERED' when ordered_qty > 0 then 'SOURCING' else 'OPEN' end
     where req_id = p_req_id and line_status in ('OPEN','SOURCING','ORDERED');
    if r.doc_status not in ('APPROVED','PARTIALLY_ORDERED','ORDERED') then return; end if;
    select count(case when line_status in ('OPEN','SOURCING') then 1 end), count(case when ordered_qty > 0 then 1 end)
      into n_open, n_ord from AFD_PUR_REQ_LINES where req_id = p_req_id and line_status <> 'CANCELLED';
    if n_open = 0 and r.doc_status <> 'ORDERED' then set_req_status(r, 'ORDERED', 'FULLY_ORDERED');
    elsif n_open > 0 and n_ord > 0 and r.doc_status <> 'PARTIALLY_ORDERED' then set_req_status(r, 'PARTIALLY_ORDERED', 'PARTIALLY_ORDERED');
    elsif n_ord = 0 and r.doc_status <> 'APPROVED' then set_req_status(r, 'APPROVED', 'ORDER_REVERSED');
    end if;
  end;

  ------------------------------------------------------------------ purchase orders
  procedure po_recalc(p_po_id in number) is
    h AFD_PUR_ORDERS%rowtype; l_sub number := 0; l_tax number := 0;
  begin
    select * into h from AFD_PUR_ORDERS where po_id = p_po_id for update;
    if h.doc_status = 'DRAFT' then
      -- Drafts show a current base-currency value; submission re-reads the rate and fails if none exists.
      declare l_base varchar2(3) := AFD_CORE.base_currency(h.company_id); l_rate number;
      begin
        l_rate := case when h.currency_code = l_base then 1 else AFD_CORE.fx_rate(h.company_id, h.currency_code, l_base, h.po_date) end;
        if l_rate <> h.exchange_rate then update AFD_PUR_ORDERS set exchange_rate = l_rate where po_id = p_po_id; end if;
      exception when others then null;   -- no rate yet: keep the draft editable
      end;
    end if;
    for l in (select po_line_id, tax_id, line_net from AFD_PUR_ORDER_LINES where po_id = p_po_id and line_status <> 'CANCELLED') loop
      declare r number := AFD_CORE.tax_rate(h.company_id, l.tax_id, h.po_date);
      begin
        update AFD_PUR_ORDER_LINES set tax_rate = r where po_line_id = l.po_line_id and tax_rate <> r;
        l_sub := l_sub + l.line_net;
        l_tax := l_tax + AFD_CORE.round_amt(l.line_net * r / 100, h.currency_code);
      end;
    end loop;
    l_sub := AFD_CORE.round_amt(l_sub, h.currency_code);
    update AFD_PUR_ORDERS set subtotal = l_sub, tax_amount = l_tax, total_amount = l_sub + l_tax,
           total_amount_base = AFD_CORE.round_amt((l_sub + l_tax) * exchange_rate, AFD_CORE.base_currency(h.company_id))
     where po_id = p_po_id;
  end;

  procedure po_add_source(p_po_line_id in number, p_req_line_id in number, p_qty in number) is
    pl AFD_PUR_ORDER_LINES%rowtype; rl AFD_PUR_REQ_LINES%rowtype; h AFD_PUR_REQUISITIONS%rowtype; po AFD_PUR_ORDERS%rowtype;
  begin
    select * into pl from AFD_PUR_ORDER_LINES where po_line_id = p_po_line_id;
    select * into po from AFD_PUR_ORDERS where po_id = pl.po_id;
    AFD_CORE.assert_access(po.company_id, 'BUYER');
    if po.doc_status <> 'DRAFT' then AFD_CORE.fail('Sources can be linked only while the order is a draft.'); end if;
    select * into rl from AFD_PUR_REQ_LINES where req_line_id = p_req_line_id and company_id = po.company_id for update;
    select * into h from AFD_PUR_REQUISITIONS where req_id = rl.req_id;
    if h.doc_status not in ('APPROVED','PARTIALLY_ORDERED') then AFD_CORE.fail('Requisition ' || h.req_no || ' is not approved.'); end if;
    if p_qty <= 0 or rl.ordered_qty + p_qty > rl.quantity then
      AFD_CORE.fail('Requisition ' || h.req_no || ' line ' || rl.line_no || ' has only ' || (rl.quantity - rl.ordered_qty) || ' open.');
    end if;
    insert into AFD_PUR_LINE_SOURCES (company_id, target_doc_type, target_line_id, req_line_id, quantity)
    values (po.company_id, 'PO', p_po_line_id, p_req_line_id, p_qty);
    update AFD_PUR_REQ_LINES set ordered_qty = ordered_qty + p_qty where req_line_id = p_req_line_id;
    req_refresh_status(h.req_id);
  end;

  function po_from_req_lines(p_company_id in number, p_supplier_id in number, p_req_line_ids in varchar2,
                             p_currency in varchar2 default null, p_warehouse_id in number default null) return number is
    l_po number; l_cur varchar2(3); l_line number; l_no pls_integer := 0; s AFD_PUR_SUPPLIERS%rowtype; l_price number; n pls_integer;
  begin
    AFD_CORE.assert_access(p_company_id, 'BUYER');
    assert_supplier_usable(p_company_id, p_supplier_id);
    select * into s from AFD_PUR_SUPPLIERS where supplier_id = p_supplier_id;
    l_cur := nvl(p_currency, s.currency_code);
    select count(*) into n from AFD_PUR_REQ_LINES l join AFD_PUR_REQUISITIONS r on r.req_id = l.req_id
     where l.req_line_id in (select to_number(column_value) from table(apex_string.split(p_req_line_ids, ':')))
       and l.company_id = p_company_id and r.doc_status in ('APPROVED','PARTIALLY_ORDERED') and l.quantity > l.ordered_qty
       and l.line_status in ('OPEN','SOURCING');
    if n = 0 then AFD_CORE.fail('Select approved requisition lines with open quantity.'); end if;
    insert into AFD_PUR_ORDERS (company_id, supplier_id, currency_code, payment_term_id, incoterm_code, buyer, ship_to_warehouse_id,
                                exchange_rate, is_import, po_type)
    values (p_company_id, p_supplier_id, l_cur, s.payment_term_id, s.incoterm_code, AFD_CORE.app_user, p_warehouse_id,
            AFD_CORE.fx_rate(p_company_id, l_cur, AFD_CORE.base_currency(p_company_id), trunc(sysdate)),
            case when s.country_code <> (select country_code from AFD_SAAS_COMPANIES where company_id = p_company_id) then 'Y' else 'N' end,
            case when s.supplier_type = 'SERVICES' then 'SERVICE' else 'STANDARD' end)
    returning po_id into l_po;
    -- Consolidate identical item/unit/cost objects into one order line.
    for g in (select l.item_id, l.unit_id, min(l.description) description,
                     nvl(l.cost_center_id, r.cost_center_id) cost_center_id, nvl(l.project_id, r.project_id) project_id, l.account_ref_id,
                     min(nvl(l.need_by_date, r.need_by_date)) need_by, sum(l.quantity - l.ordered_qty) qty,
                     max(l.est_unit_price * AFD_CORE.fx_rate(p_company_id, r.currency_code, l_cur, trunc(sysdate))) est_price,
                     max(l.warehouse_id) warehouse_id,
                     listagg(l.req_line_id, ':') within group (order by l.req_line_id) ids
                from AFD_PUR_REQ_LINES l join AFD_PUR_REQUISITIONS r on r.req_id = l.req_id
               where l.req_line_id in (select to_number(column_value) from table(apex_string.split(p_req_line_ids, ':')))
                 and l.company_id = p_company_id and r.doc_status in ('APPROVED','PARTIALLY_ORDERED')
                 and l.quantity > l.ordered_qty and l.line_status in ('OPEN','SOURCING')
               group by l.item_id, l.unit_id, case when l.item_id is null then l.description end,
                        nvl(l.cost_center_id, r.cost_center_id), nvl(l.project_id, r.project_id), l.account_ref_id) loop
      l_no := l_no + 1;
      l_price := case when g.item_id is not null then best_price(p_company_id, p_supplier_id, g.item_id, g.unit_id, g.qty, l_cur, trunc(sysdate)) end;
      insert into AFD_PUR_ORDER_LINES (po_id, company_id, line_no, item_id, description, unit_id, quantity, unit_price, tax_id,
                                       need_by_date, warehouse_id, cost_center_id, project_id, account_ref_id, inspection_required)
      values (l_po, p_company_id, l_no * 10, g.item_id, g.description, g.unit_id, g.qty, round(nvl(l_price, g.est_price), 6),
              (select default_tax_id from AFD_ITEMS where item_id = g.item_id), g.need_by, nvl(g.warehouse_id, p_warehouse_id),
              g.cost_center_id, g.project_id, g.account_ref_id,
              nvl((select inspection_required from AFD_ITEMS where item_id = g.item_id), 'N'))
      returning po_line_id into l_line;
      for x in (select to_number(column_value) id from table(apex_string.split(g.ids, ':'))) loop
        declare q number;
        begin
          select quantity - ordered_qty into q from AFD_PUR_REQ_LINES where req_line_id = x.id;
          po_add_source(l_line, x.id, q);
        end;
      end loop;
    end loop;
    po_recalc(l_po);
    for p in (select po_no from AFD_PUR_ORDERS where po_id = l_po) loop
      AFD_CORE.history(p_company_id, c_po, l_po, p.po_no, 'CREATED_FROM_REQUISITIONS', null, 'DRAFT', l_no || ' line(s)');
    end loop;
    return l_po;
  end;

  function po_open_qty(p_po_line_id in number) return number is
    l AFD_PUR_ORDER_LINES%rowtype;
  begin
    select * into l from AFD_PUR_ORDER_LINES where po_line_id = p_po_line_id;
    return greatest(l.quantity - l.received_qty + l.returned_qty, 0);
  end;

  procedure po_validate(h in AFD_PUR_ORDERS%rowtype) is
    n pls_integer;
  begin
    assert_supplier_usable(h.company_id, h.supplier_id);
    select count(*) into n from AFD_PUR_ORDER_LINES where po_id = h.po_id and line_status = 'OPEN';
    if n = 0 then AFD_CORE.fail('Add at least one line before submitting.'); end if;
    for l in (select l.line_no, l.quantity, (select sum(quantity) from AFD_PUR_ORDER_SCHEDULES s where s.po_line_id = l.po_line_id) sched
                from AFD_PUR_ORDER_LINES l where l.po_id = h.po_id and l.line_status = 'OPEN') loop
      if l.sched is not null and l.sched <> l.quantity then
        AFD_CORE.fail('Line ' || l.line_no || ': delivery schedules total ' || l.sched || ' but the line quantity is ' || l.quantity || '.');
      end if;
    end loop;
    select count(*) into n from AFD_PUR_ORDER_LINES l join AFD_ITEMS i on i.item_id = l.item_id
     where l.po_id = h.po_id and i.status <> 'ACTIVE';
    if n > 0 then AFD_CORE.fail('One or more items are inactive or blocked.'); end if;
    if h.ship_to_warehouse_id is null and h.po_type <> 'SERVICE' then
      select count(*) into n from AFD_PUR_ORDER_LINES l
       where l.po_id = h.po_id and l.warehouse_id is null and l.line_status = 'OPEN'
         and nvl((select item_type from AFD_ITEMS i where i.item_id = l.item_id), 'NON_STOCK') = 'STOCK';
      if n > 0 then AFD_CORE.fail('Stock items need a delivery warehouse.'); end if;
    end if;
    if h.contract_id is not null then
      declare c AFD_PUR_CONTRACTS%rowtype; l_rel number;
      begin
        select * into c from AFD_PUR_CONTRACTS where contract_id = h.contract_id;
        if c.doc_status <> 'ACTIVE' then AFD_CORE.fail('Contract ' || c.contract_no || ' is not active.'); end if;
        if h.po_date not between c.start_date and c.end_date then AFD_CORE.fail('The order date is outside the contract period.'); end if;
        if c.supplier_id <> h.supplier_id or c.currency_code <> h.currency_code then
          AFD_CORE.fail('Releases must use the contract supplier and currency.');
        end if;
        for l in (select l.line_no, l.quantity, l.unit_price, l.discount_pct, cl.agreed_price, cl.max_qty, cl.released_qty
                    from AFD_PUR_ORDER_LINES l join AFD_PUR_CONTRACT_LINES cl on cl.contract_line_id = l.contract_line_id
                   where l.po_id = h.po_id and l.line_status = 'OPEN') loop
          if round(l.unit_price * (1 - l.discount_pct / 100), 6) > l.agreed_price then
            AFD_CORE.fail('Line ' || l.line_no || ': price exceeds the agreed contract price ' || l.agreed_price || '.');
          end if;
          if l.max_qty is not null and l.released_qty + l.quantity > l.max_qty then
            AFD_CORE.fail('Line ' || l.line_no || ': only ' || (l.max_qty - l.released_qty) || ' remain on the contract.');
          end if;
        end loop;
        select nvl(sum(line_net), 0) into l_rel from AFD_PUR_ORDER_LINES where po_id = h.po_id and line_status = 'OPEN';
        if c.ceiling_amount is not null and c.released_amount + l_rel > c.ceiling_amount then
          AFD_CORE.fail('This release exceeds the contract ceiling; ' || (c.ceiling_amount - c.released_amount) || ' remains.');
        end if;
      end;
    end if;
  end;

  -- Outstanding commitment of a line = order value not yet invoiced, in the order currency.
  procedure po_commit(h in AFD_PUR_ORDERS%rowtype, p_enforce in boolean) is
    l_res varchar2(20);
  begin
    for l in (select * from AFD_PUR_ORDER_LINES where po_id = h.po_id and line_status = 'OPEN') loop
      -- Convert the requisition reservation of the sourced quantity into this commitment.
      for s in (select req_line_id from AFD_PUR_LINE_SOURCES where target_doc_type = 'PO' and target_line_id = l.po_line_id and status = 'ACTIVE') loop
        for rl in (select req_id from AFD_PUR_REQ_LINES where req_line_id = s.req_line_id) loop
          AFD_CORE.budget_release(c_pr, rl.req_id, 'RESERVED', s.req_line_id);
        end loop;
      end loop;
      if l.line_net - l.invoiced_amount > 0 then
        l_res := AFD_CORE.budget_consume(h.company_id, c_po, h.po_id, l.po_line_id, h.po_date, l.cost_center_id, l.project_id,
                                         l.account_ref_id, l.line_net - l.invoiced_amount, h.currency_code, 'COMMITTED', p_enforce);
      end if;
    end loop;
  end;

  procedure po_submit(p_po_id in number, p_row_version in number default null, p_request_key in varchar2 default null) is
    h AFD_PUR_ORDERS%rowtype := lock_po(p_po_id); s AFD_PUR_SETTINGS%rowtype;
  begin
    AFD_CORE.assert_access(h.company_id, 'BUYER');
    AFD_CORE.check_version(p_row_version, h.row_version);
    AFD_CORE.claim_request(p_request_key, 'PO_SUBMIT');
    if h.doc_status <> 'DRAFT' then AFD_CORE.fail('Only a draft purchase order can be submitted.'); end if;
    s := settings(h.company_id);
    if h.currency_code <> s.base_currency then
      update AFD_PUR_ORDERS set exchange_rate = AFD_CORE.fx_rate(h.company_id, h.currency_code, s.base_currency, h.po_date) where po_id = h.po_id;
    else
      update AFD_PUR_ORDERS set exchange_rate = 1 where po_id = h.po_id;
    end if;
    po_recalc(h.po_id);
    select * into h from AFD_PUR_ORDERS where po_id = h.po_id;
    po_validate(h);
    if s.budget_check = 'Y' then po_commit(h, true); end if;
    set_po_status(h, 'SUBMITTED', 'SUBMITTED');
    AFD_CORE.approval_start(h.company_id, 'PURCHASE', c_po, h.po_id, h.po_no, h.total_amount_base, s.base_currency, h.branch_id);
  end;

  procedure po_uncommit(h in AFD_PUR_ORDERS%rowtype) is
    r AFD_PUR_REQUISITIONS%rowtype;
  begin
    AFD_CORE.budget_release(c_po, h.po_id, 'COMMITTED');
    -- Put back requisition reservations for quantities that remain linked to this order.
    for x in (select distinct rl.req_id from AFD_PUR_LINE_SOURCES s join AFD_PUR_ORDER_LINES l on l.po_line_id = s.target_line_id
                join AFD_PUR_REQ_LINES rl on rl.req_line_id = s.req_line_id
               where s.target_doc_type = 'PO' and l.po_id = h.po_id and s.status = 'ACTIVE') loop
      select * into r from AFD_PUR_REQUISITIONS where req_id = x.req_id;
      if settings(h.company_id).budget_check = 'Y' then
        for s in (select s.req_line_id, s.quantity from AFD_PUR_LINE_SOURCES s join AFD_PUR_ORDER_LINES l on l.po_line_id = s.target_line_id
                   join AFD_PUR_REQ_LINES rl on rl.req_line_id = s.req_line_id
                   where s.target_doc_type = 'PO' and l.po_id = h.po_id and s.status = 'ACTIVE' and rl.req_id = r.req_id) loop
          declare l_res varchar2(20); rl AFD_PUR_REQ_LINES%rowtype;
          begin
            select * into rl from AFD_PUR_REQ_LINES where req_line_id = s.req_line_id;
            l_res := AFD_CORE.budget_consume(r.company_id, c_pr, r.req_id, rl.req_line_id, r.req_date,
                       nvl(rl.cost_center_id, r.cost_center_id), nvl(rl.project_id, r.project_id), rl.account_ref_id,
                       round(s.quantity * rl.est_unit_price, 4), r.currency_code, 'RESERVED', false);
          end;
        end loop;
      end if;
    end loop;
  end;

  procedure contract_apply_release(h in AFD_PUR_ORDERS%rowtype, p_sign in number) is
  begin
    if h.contract_id is null then return; end if;
    for l in (select contract_line_id, sum(quantity) q from AFD_PUR_ORDER_LINES
               where po_id = h.po_id and contract_line_id is not null and line_status <> 'CANCELLED' group by contract_line_id) loop
      update AFD_PUR_CONTRACT_LINES set released_qty = released_qty + p_sign * l.q where contract_line_id = l.contract_line_id;
    end loop;
    update AFD_PUR_CONTRACTS set released_amount = released_amount + p_sign *
           (select nvl(sum(line_net), 0) from AFD_PUR_ORDER_LINES where po_id = h.po_id and line_status <> 'CANCELLED')
     where contract_id = h.contract_id;
  end;

  procedure restore_snapshot(h in AFD_PUR_ORDERS%rowtype, p_snapshot in clob) is
  begin
    -- Lines added during the rejected amendment are removed; existing lines get their approved values back.
    delete from AFD_PUR_ORDER_SCHEDULES where po_line_id in (
      select po_line_id from AFD_PUR_ORDER_LINES where po_id = h.po_id
         and po_line_id not in (select id from json_table(p_snapshot, '$.lines[*]' columns (id number path '$.po_line_id'))));
    delete from AFD_PUR_ORDER_LINES where po_id = h.po_id
       and po_line_id not in (select id from json_table(p_snapshot, '$.lines[*]' columns (id number path '$.po_line_id')));
    for j in (select * from json_table(p_snapshot, '$.lines[*]' columns (
                po_line_id number path '$.po_line_id', quantity number path '$.quantity', unit_price number path '$.unit_price',
                discount_pct number path '$.discount_pct', tax_id number path '$.tax_id', need_by_date varchar2(10) path '$.need_by_date',
                description varchar2(1000) path '$.description', line_status varchar2(10) path '$.line_status'))) loop
      update AFD_PUR_ORDER_LINES set quantity = j.quantity, unit_price = j.unit_price, discount_pct = j.discount_pct, tax_id = j.tax_id,
             need_by_date = to_date(j.need_by_date, 'YYYY-MM-DD'), description = j.description, line_status = j.line_status
       where po_line_id = j.po_line_id;
    end loop;
    for j in (select * from json_table(p_snapshot, '$' columns (payment_term_id number path '$.payment_term_id',
                incoterm_code varchar2(3) path '$.incoterm_code', notes varchar2(4000) path '$.notes'))) loop
      update AFD_PUR_ORDERS set payment_term_id = j.payment_term_id, incoterm_code = j.incoterm_code, notes = j.notes where po_id = h.po_id;
    end loop;
    po_recalc(h.po_id);
  end;

  procedure po_on_decision(p_po_id in number, p_outcome in varchar2, p_comments in varchar2) is
    h AFD_PUR_ORDERS%rowtype := lock_po(p_po_id); rv AFD_PUR_ORDER_REVISIONS%rowtype; s AFD_PUR_SETTINGS%rowtype := settings(h.company_id);
  begin
    if h.doc_status = 'SUBMITTED' then
      if p_outcome = 'APPROVED' then
        contract_apply_release(h, 1);
        set_po_status(h, 'APPROVED', 'APPROVED', p_comments);
        update AFD_PUR_AWARDS set award_status = 'PO_CREATED'
         where po_line_id in (select po_line_id from AFD_PUR_ORDER_LINES where po_id = h.po_id) and award_status = 'AWARDED';
        AFD_CORE.notify(h.company_id, 'ORDER', 'Purchase order approved: ' || h.po_no, 'Ready to issue to the supplier.',
                        p_user => h.buyer, p_doc_type => c_po, p_doc_id => h.po_id);
      else
        if s.budget_check = 'Y' then po_uncommit(h); end if;
        set_po_status(h, 'REJECTED', 'REJECTED', p_comments);
        AFD_CORE.notify(h.company_id, 'ORDER', 'Purchase order rejected: ' || h.po_no, p_comments,
                        p_user => h.buyer, p_doc_type => c_po, p_doc_id => h.po_id);
      end if;
    elsif h.doc_status = 'AMEND_SUBMITTED' then
      select * into rv from AFD_PUR_ORDER_REVISIONS where po_id = h.po_id and rev_status = 'SUBMITTED' for update;
      if p_outcome = 'APPROVED' then
        -- Contract releases: replace the previously approved release values by the amended ones.
        if h.contract_id is not null then
          declare old_net number;
          begin
            select nvl(sum(x.line_net), 0) into old_net from json_table(rv.snapshot, '$.lines[*]' columns (line_net number path '$.line_net')) x;
            for j in (select * from json_table(rv.snapshot, '$.lines[*]' columns (contract_line_id number path '$.contract_line_id', quantity number path '$.quantity'))
                       where contract_line_id is not null) loop
              update AFD_PUR_CONTRACT_LINES set released_qty = released_qty - j.quantity where contract_line_id = j.contract_line_id;
            end loop;
            update AFD_PUR_CONTRACTS set released_amount = released_amount - old_net where contract_id = h.contract_id;
            contract_apply_release(h, 1);
          end;
        end if;
        update AFD_PUR_ORDER_REVISIONS set rev_status = 'APPROVED', new_total = h.total_amount where revision_id = rv.revision_id;
        update AFD_PUR_ORDERS set revision_no = rv.revision_no where po_id = h.po_id;
        set_po_status(h, 'ISSUED', 'AMENDMENT_APPROVED', p_comments);
        AFD_CORE.emit(h.company_id, 'INVENTORY', 'PO_AMENDED', c_po, h.po_id, h.po_no, 'PO_AMENDED:' || h.po_id || ':' || rv.revision_no,
                      json_object('po_id' value h.po_id, 'po_no' value h.po_no, 'revision' value rv.revision_no));
      else
        if s.budget_check = 'Y' then AFD_CORE.budget_release(c_po, h.po_id, 'COMMITTED'); end if;
        -- Lines are editable only in AMENDMENT state; restore there, then return the order to ISSUED below.
        update AFD_PUR_ORDERS set doc_status = 'AMENDMENT' where po_id = h.po_id;
        restore_snapshot(h, rv.snapshot);
        select * into h from AFD_PUR_ORDERS where po_id = h.po_id;
        if s.budget_check = 'Y' then po_commit(h, false); end if;
        update AFD_PUR_ORDER_REVISIONS set rev_status = 'REJECTED' where revision_id = rv.revision_id;
        set_po_status(h, 'ISSUED', 'AMENDMENT_REJECTED', p_comments);
      end if;
    else
      AFD_CORE.fail('The purchase order is not awaiting approval.');
    end if;
  end;

  procedure po_reopen(p_po_id in number) is
    h AFD_PUR_ORDERS%rowtype := lock_po(p_po_id);
  begin
    AFD_CORE.assert_access(h.company_id, 'BUYER');
    if h.doc_status <> 'REJECTED' then AFD_CORE.fail('Only a rejected purchase order can be revised.'); end if;
    set_po_status(h, 'DRAFT', 'REOPENED');
  end;

  procedure po_issue(p_po_id in number) is
    h AFD_PUR_ORDERS%rowtype := lock_po(p_po_id); l_payload clob;
  begin
    AFD_CORE.assert_access(h.company_id, 'BUYER');
    if h.doc_status <> 'APPROVED' then AFD_CORE.fail('Only an approved purchase order can be issued.'); end if;
    set_po_status(h, 'ISSUED', 'ISSUED');
    select json_object('po_id' value h.po_id, 'po_no' value h.po_no, 'supplier_id' value h.supplier_id,
             'lines' value json_arrayagg(json_object('po_line_id' value po_line_id, 'item_id' value item_id,
                 'unit_id' value unit_id, 'quantity' value quantity, 'need_by' value to_char(need_by_date, 'YYYY-MM-DD'),
                 'warehouse_id' value nvl(warehouse_id, h.ship_to_warehouse_id)) returning clob) returning clob)
      into l_payload from AFD_PUR_ORDER_LINES where po_id = h.po_id and line_status = 'OPEN';
    AFD_CORE.emit(h.company_id, 'INVENTORY', 'EXPECTED_RECEIPT', c_po, h.po_id, h.po_no, 'EXPECTED_RECEIPT:' || h.po_id || ':' || h.revision_no, l_payload);
  end;

  procedure po_cancel(p_po_id in number, p_reason in varchar2) is
    h AFD_PUR_ORDERS%rowtype := lock_po(p_po_id); n number;
  begin
    AFD_CORE.assert_access(h.company_id, 'BUYER');
    if trim(p_reason) is null then AFD_CORE.fail('Enter a cancellation reason.'); end if;
    if h.doc_status not in ('DRAFT','SUBMITTED','APPROVED','ISSUED','REJECTED') then AFD_CORE.fail('This purchase order cannot be cancelled.'); end if;
    select nvl(sum(received_qty), 0) + nvl(sum(invoiced_qty), 0) into n from AFD_PUR_ORDER_LINES where po_id = h.po_id;
    if n > 0 then AFD_CORE.fail('Goods or invoices are recorded against this order; close it instead of cancelling.'); end if;
    select count(*) into n from AFD_PUR_INVOICES where po_id = h.po_id and doc_status <> 'CANCELLED';
    if n > 0 then AFD_CORE.fail('Cancel the supplier invoices linked to this order first.'); end if;
    AFD_CORE.approval_cancel(c_po, h.po_id);
    if h.doc_status in ('APPROVED','ISSUED') then contract_apply_release(h, -1); end if;
    if h.doc_status in ('SUBMITTED','APPROVED','ISSUED') and settings(h.company_id).budget_check = 'Y' then po_uncommit(h); end if;
    -- Free the requisition quantities and awards.
    for s in (select s.source_id, s.req_line_id, s.quantity, rl.req_id from AFD_PUR_LINE_SOURCES s
                join AFD_PUR_ORDER_LINES l on l.po_line_id = s.target_line_id
                join AFD_PUR_REQ_LINES rl on rl.req_line_id = s.req_line_id
               where s.target_doc_type = 'PO' and l.po_id = h.po_id and s.status = 'ACTIVE') loop
      update AFD_PUR_LINE_SOURCES set status = 'REVERSED' where source_id = s.source_id;
      update AFD_PUR_REQ_LINES set ordered_qty = greatest(ordered_qty - s.quantity, 0) where req_line_id = s.req_line_id;
      req_refresh_status(s.req_id);
    end loop;
    update AFD_PUR_AWARDS set award_status = 'AWARDED', po_line_id = null
     where po_line_id in (select po_line_id from AFD_PUR_ORDER_LINES where po_id = h.po_id);
    update AFD_PUR_ORDER_LINES set line_status = 'CANCELLED' where po_id = h.po_id;
    set_po_status(h, 'CANCELLED', 'CANCELLED', p_reason);
    if h.doc_status = 'ISSUED' then
      AFD_CORE.emit(h.company_id, 'INVENTORY', 'EXPECTED_RECEIPT_CANCELLED', c_po, h.po_id, h.po_no, 'PO_CANCELLED:' || h.po_id,
                    json_object('po_id' value h.po_id, 'reason' value p_reason));
    end if;
  end;

  procedure po_close(p_po_id in number, p_reason in varchar2 default null) is
    h AFD_PUR_ORDERS%rowtype := lock_po(p_po_id); n pls_integer;
  begin
    AFD_CORE.assert_access(h.company_id, 'BUYER');
    if h.doc_status <> 'ISSUED' then AFD_CORE.fail('Only an issued purchase order can be closed.'); end if;
    select count(*) into n from AFD_PUR_INVOICES where po_id = h.po_id and doc_status in ('DRAFT','EXCEPTION','MATCHED','SUBMITTED','ON_HOLD');
    if n > 0 then AFD_CORE.fail('Finish or cancel the open supplier invoices for this order first.'); end if;
    AFD_CORE.budget_release(c_po, h.po_id, 'COMMITTED');
    update AFD_PUR_ORDER_LINES set line_status = 'CLOSED' where po_id = h.po_id and line_status = 'OPEN';
    set_po_status(h, 'CLOSED', 'CLOSED', p_reason);
  end;

  procedure po_start_amendment(p_po_id in number, p_reason in varchar2) is
    h AFD_PUR_ORDERS%rowtype := lock_po(p_po_id); l_snap clob; l_rev number;
  begin
    AFD_CORE.assert_access(h.company_id, 'BUYER');
    if trim(p_reason) is null then AFD_CORE.fail('Enter the reason for the amendment.'); end if;
    if h.doc_status not in ('APPROVED','ISSUED') then AFD_CORE.fail('Only an approved or issued purchase order can be amended.'); end if;
    select json_object('po_id' value h.po_id, 'po_no' value h.po_no, 'revision_no' value h.revision_no,
             'payment_term_id' value h.payment_term_id, 'incoterm_code' value h.incoterm_code, 'notes' value h.notes,
             'total_amount' value h.total_amount,
             'lines' value (select json_arrayagg(json_object('po_line_id' value po_line_id, 'line_no' value line_no, 'item_id' value item_id,
                              'description' value description, 'quantity' value quantity, 'unit_price' value unit_price,
                              'discount_pct' value discount_pct, 'tax_id' value tax_id, 'line_net' value line_net,
                              'contract_line_id' value contract_line_id, 'line_status' value line_status,
                              'need_by_date' value to_char(need_by_date, 'YYYY-MM-DD')) order by line_no returning clob)
                              from AFD_PUR_ORDER_LINES where po_id = h.po_id) returning clob)
      into l_snap from dual;
    select nvl(max(revision_no), h.revision_no) + 1 into l_rev from AFD_PUR_ORDER_REVISIONS where po_id = h.po_id;
    insert into AFD_PUR_ORDER_REVISIONS (po_id, company_id, revision_no, reason, snapshot, old_total)
    values (h.po_id, h.company_id, l_rev, p_reason, l_snap, h.total_amount);
    set_po_status(h, 'AMENDMENT', 'AMENDMENT_STARTED', p_reason);
  end;

  procedure po_submit_amendment(p_po_id in number, p_request_key in varchar2 default null) is
    h AFD_PUR_ORDERS%rowtype := lock_po(p_po_id); s AFD_PUR_SETTINGS%rowtype; n pls_integer; rv AFD_PUR_ORDER_REVISIONS%rowtype;
  begin
    AFD_CORE.assert_access(h.company_id, 'BUYER');
    AFD_CORE.claim_request(p_request_key, 'PO_AMEND_SUBMIT');
    if h.doc_status <> 'AMENDMENT' then AFD_CORE.fail('The purchase order is not being amended.'); end if;
    select count(*) into n from AFD_PUR_ORDER_LINES
     where po_id = h.po_id and (quantity < received_qty - returned_qty or quantity < invoiced_qty);
    if n > 0 then AFD_CORE.fail('Quantities cannot be reduced below what was already received or invoiced.'); end if;
    s := settings(h.company_id);
    po_recalc(h.po_id);
    select * into h from AFD_PUR_ORDERS where po_id = h.po_id;
    select * into rv from AFD_PUR_ORDER_REVISIONS where po_id = h.po_id and rev_status = 'OPEN' for update;
    -- Validate against the contract after taking this order's own previous release out of the totals.
    if h.contract_id is not null then
      declare c AFD_PUR_CONTRACTS%rowtype; old_net number; l_new number;
      begin
        select * into c from AFD_PUR_CONTRACTS where contract_id = h.contract_id;
        select nvl(sum(x.line_net), 0) into old_net from json_table(rv.snapshot, '$.lines[*]' columns (line_net number path '$.line_net')) x;
        select nvl(sum(line_net), 0) into l_new from AFD_PUR_ORDER_LINES where po_id = h.po_id and line_status <> 'CANCELLED';
        if c.ceiling_amount is not null and c.released_amount - old_net + l_new > c.ceiling_amount then
          AFD_CORE.fail('The amended release exceeds the contract ceiling.');
        end if;
      end;
    end if;
    assert_supplier_usable(h.company_id, h.supplier_id);
    if s.budget_check = 'Y' then
      AFD_CORE.budget_release(c_po, h.po_id, 'COMMITTED');
      po_commit(h, true);
    end if;
    update AFD_PUR_ORDER_REVISIONS set rev_status = 'SUBMITTED', new_total = h.total_amount where revision_id = rv.revision_id;
    set_po_status(h, 'AMEND_SUBMITTED', 'AMENDMENT_SUBMITTED');
    AFD_CORE.approval_start(h.company_id, 'PURCHASE', c_po, h.po_id, h.po_no || ' rev ' || rv.revision_no,
                            h.total_amount_base, s.base_currency, h.branch_id);
  end;

  procedure po_withdraw_amendment(p_po_id in number) is
    h AFD_PUR_ORDERS%rowtype := lock_po(p_po_id); rv AFD_PUR_ORDER_REVISIONS%rowtype;
  begin
    AFD_CORE.assert_access(h.company_id, 'BUYER');
    if h.doc_status <> 'AMENDMENT' then AFD_CORE.fail('There is no open amendment to withdraw.'); end if;
    select * into rv from AFD_PUR_ORDER_REVISIONS where po_id = h.po_id and rev_status = 'OPEN' for update;
    restore_snapshot(h, rv.snapshot);
    update AFD_PUR_ORDER_REVISIONS set rev_status = 'WITHDRAWN' where revision_id = rv.revision_id;
    set_po_status(h, 'ISSUED', 'AMENDMENT_WITHDRAWN');
  end;

  procedure po_refresh_progress(p_po_id in number) is
    q number; r number; i number; iq number;
  begin
    select sum(quantity), sum(least(received_qty - returned_qty, quantity)), sum(invoiced_amount), sum(invoiced_qty)
      into q, r, i, iq from AFD_PUR_ORDER_LINES where po_id = p_po_id and line_status <> 'CANCELLED';
    update AFD_PUR_ORDERS
       set receipt_status = case when nvl(r, 0) <= 0 then 'NONE' when r >= q then 'FULL' else 'PARTIAL' end,
           invoice_status = case when nvl(iq, 0) <= 0 then 'NONE' when iq >= q then 'FULL' else 'PARTIAL' end
     where po_id = p_po_id;
  end;

  procedure po_add_schedule(p_po_line_id in number, p_date in date, p_qty in number) is
    l AFD_PUR_ORDER_LINES%rowtype; h AFD_PUR_ORDERS%rowtype; n number;
  begin
    select * into l from AFD_PUR_ORDER_LINES where po_line_id = p_po_line_id;
    h := lock_po(l.po_id);
    AFD_CORE.assert_access(h.company_id, 'BUYER');
    if h.doc_status not in ('DRAFT','AMENDMENT') then AFD_CORE.fail('Schedules can change only on a draft or amended order.'); end if;
    if p_date < h.po_date then AFD_CORE.fail('A delivery cannot be scheduled before the order date.'); end if;
    select nvl(sum(quantity), 0) into n from AFD_PUR_ORDER_SCHEDULES where po_line_id = p_po_line_id;
    if n + p_qty > l.quantity then AFD_CORE.fail('Schedules would exceed the line quantity (' || l.quantity || ').'); end if;
    insert into AFD_PUR_ORDER_SCHEDULES (po_line_id, company_id, schedule_no, scheduled_date, quantity)
    values (p_po_line_id, l.company_id, (select nvl(max(schedule_no), 0) + 1 from AFD_PUR_ORDER_SCHEDULES where po_line_id = p_po_line_id), p_date, p_qty);
  end;

  ------------------------------------------------------------------ contracts
  function lock_contract(p_id in number) return AFD_PUR_CONTRACTS%rowtype is
    c AFD_PUR_CONTRACTS%rowtype;
  begin
    select * into c from AFD_PUR_CONTRACTS where contract_id = p_id for update;
    AFD_CORE.assert_access(c.company_id, 'VIEWER');
    return c;
  exception when no_data_found then AFD_CORE.fail('Contract not found.');
  end;

  procedure contract_submit(p_contract_id in number, p_request_key in varchar2 default null) is
    c AFD_PUR_CONTRACTS%rowtype := lock_contract(p_contract_id); n pls_integer; l_amt number; s AFD_PUR_SETTINGS%rowtype;
  begin
    AFD_CORE.assert_access(c.company_id, 'CONTRACT_MANAGER');
    AFD_CORE.claim_request(p_request_key, 'CONTRACT_SUBMIT');
    if c.doc_status not in ('DRAFT','REJECTED') then AFD_CORE.fail('Only a draft contract can be submitted.'); end if;
    assert_supplier_usable(c.company_id, c.supplier_id);
    select count(*) into n from AFD_PUR_CONTRACT_LINES where contract_id = c.contract_id;
    if n = 0 and c.contract_type <> 'FRAMEWORK' then AFD_CORE.fail('Add at least one contract line.'); end if;
    if c.end_date < trunc(sysdate) then AFD_CORE.fail('The contract end date has passed.'); end if;
    s := settings(c.company_id);
    l_amt := nvl(c.ceiling_amount, 0) * AFD_CORE.fx_rate(c.company_id, c.currency_code, s.base_currency, c.start_date);
    update AFD_PUR_CONTRACTS set doc_status = 'SUBMITTED' where contract_id = c.contract_id;
    AFD_CORE.history(c.company_id, c_ctr, c.contract_id, c.contract_no, 'SUBMITTED', c.doc_status, 'SUBMITTED');
    AFD_CORE.approval_start(c.company_id, 'PURCHASE', c_ctr, c.contract_id, c.contract_no, AFD_CORE.round_amt(l_amt, s.base_currency), s.base_currency);
  end;

  procedure contract_on_decision(p_contract_id in number, p_outcome in varchar2, p_comments in varchar2) is
    c AFD_PUR_CONTRACTS%rowtype := lock_contract(p_contract_id); l_to varchar2(20);
  begin
    if c.doc_status <> 'SUBMITTED' then AFD_CORE.fail('The contract is not awaiting approval.'); end if;
    l_to := case when p_outcome = 'APPROVED' then 'ACTIVE' else 'REJECTED' end;
    update AFD_PUR_CONTRACTS set doc_status = l_to where contract_id = c.contract_id;
    AFD_CORE.history(c.company_id, c_ctr, c.contract_id, c.contract_no, p_outcome, c.doc_status, l_to, p_comments);
  end;

  procedure contract_terminate(p_contract_id in number, p_reason in varchar2) is
    c AFD_PUR_CONTRACTS%rowtype := lock_contract(p_contract_id);
  begin
    AFD_CORE.assert_access(c.company_id, 'CONTRACT_MANAGER');
    if trim(p_reason) is null then AFD_CORE.fail('Enter the termination reason.'); end if;
    if c.doc_status not in ('ACTIVE','SUSPENDED') then AFD_CORE.fail('Only an active contract can be terminated.'); end if;
    update AFD_PUR_CONTRACTS set doc_status = 'TERMINATED' where contract_id = c.contract_id;
    AFD_CORE.history(c.company_id, c_ctr, c.contract_id, c.contract_no, 'TERMINATED', c.doc_status, 'TERMINATED', p_reason);
  end;

  function contract_release(p_contract_id in number) return number is
    c AFD_PUR_CONTRACTS%rowtype := lock_contract(p_contract_id); l_po number; n pls_integer := 0;
  begin
    AFD_CORE.assert_access(c.company_id, 'BUYER');
    if c.doc_status <> 'ACTIVE' then AFD_CORE.fail('Releases can be created only from an active contract.'); end if;
    if trunc(sysdate) not between c.start_date and c.end_date then AFD_CORE.fail('Today is outside the contract period.'); end if;
    assert_supplier_usable(c.company_id, c.supplier_id);
    insert into AFD_PUR_ORDERS (company_id, supplier_id, contract_id, po_type, currency_code, payment_term_id, incoterm_code, buyer, exchange_rate)
    values (c.company_id, c.supplier_id, c.contract_id, 'RELEASE', c.currency_code, c.payment_term_id, c.incoterm_code, AFD_CORE.app_user,
            AFD_CORE.fx_rate(c.company_id, c.currency_code, AFD_CORE.base_currency(c.company_id), trunc(sysdate)))
    returning po_id into l_po;
    for l in (select * from AFD_PUR_CONTRACT_LINES where contract_id = c.contract_id
               and (max_qty is null or max_qty > released_qty) order by line_no) loop
      n := n + 1;
      insert into AFD_PUR_ORDER_LINES (po_id, company_id, line_no, item_id, description, unit_id, quantity, unit_price, contract_line_id, tax_id, inspection_required)
      values (l_po, c.company_id, n * 10, l.item_id, l.description, l.unit_id, nvl(l.max_qty - l.released_qty, 1), l.agreed_price, l.contract_line_id,
              (select default_tax_id from AFD_ITEMS where item_id = l.item_id), nvl((select inspection_required from AFD_ITEMS where item_id = l.item_id), 'N'));
    end loop;
    if n = 0 then AFD_CORE.fail('All contract quantities are already released.'); end if;
    po_recalc(l_po);
    for p in (select po_no from AFD_PUR_ORDERS where po_id = l_po) loop
      AFD_CORE.history(c.company_id, c_po, l_po, p.po_no, 'RELEASE_CREATED', null, 'DRAFT', 'From contract ' || c.contract_no);
    end loop;
    return l_po;
  end;

  procedure contract_refresh_expiry(p_company_id in number) is
    l_days number;
  begin
    AFD_CORE.assert_access(p_company_id, 'VIEWER');
    l_days := settings(p_company_id).contract_expiry_days;
    for c in (select * from AFD_PUR_CONTRACTS where company_id = p_company_id and doc_status = 'ACTIVE' and end_date < trunc(sysdate) for update) loop
      update AFD_PUR_CONTRACTS set doc_status = 'EXPIRED' where contract_id = c.contract_id;
      AFD_CORE.history(c.company_id, c_ctr, c.contract_id, c.contract_no, 'EXPIRED', 'ACTIVE', 'EXPIRED');
    end loop;
    for c in (select * from AFD_PUR_CONTRACTS c where company_id = p_company_id and doc_status = 'ACTIVE'
                 and end_date between trunc(sysdate) and trunc(sysdate) + greatest(l_days, notice_days)
                 and not exists (select 1 from AFD_NOTIFICATIONS n where n.doc_type = c_ctr and n.doc_id = c.contract_id
                                    and n.category = 'CONTRACT_EXPIRY' and n.created_at > systimestamp - interval '7' day)) loop
      AFD_CORE.notify(c.company_id, 'CONTRACT_EXPIRY', 'Contract ' || c.contract_no || ' expires on ' || to_char(c.end_date, 'YYYY-MM-DD'),
                      c.title || case when c.auto_renew = 'Y' then ' (auto-renew flagged; confirm renewal terms)' end,
                      p_capability => 'CONTRACT_MANAGER', p_doc_type => c_ctr, p_doc_id => c.contract_id);
    end loop;
  end;

  ------------------------------------------------------------------ approval dispatcher
  procedure approval_decide(p_task_id in number, p_action in varchar2, p_comments in varchar2, p_request_key in varchar2 default null) is
    t AFD_APPROVAL_TASKS%rowtype; l_out varchar2(20);
  begin
    select * into t from AFD_APPROVAL_TASKS where task_id = p_task_id;
    AFD_CORE.assert_access(t.company_id, 'APPROVER');
    AFD_CORE.claim_request(p_request_key, 'APPROVAL');
    l_out := AFD_CORE.approval_act(p_task_id, p_action, p_comments);
    AFD_CORE.history(t.company_id, t.doc_type, t.doc_id, t.doc_no, case p_action when 'APPROVE' then 'LEVEL_APPROVED' else 'LEVEL_REJECTED' end,
                     null, null, t.level_name || case when p_comments is not null then ': ' || p_comments end);
    if l_out in ('APPROVED','REJECTED') then
      case t.doc_type
        when c_pr  then req_on_decision(t.doc_id, l_out, p_comments);
        when c_po  then po_on_decision(t.doc_id, l_out, p_comments);
        when c_ctr then contract_on_decision(t.doc_id, l_out, p_comments);
        else AFD_PUR_AP.on_decision(t.doc_type, t.doc_id, l_out, p_comments);
      end case;
    end if;
  exception when no_data_found then AFD_CORE.fail('Approval task not found.');
  end;
end AFD_PUR;
/
