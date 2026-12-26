create or replace package AFD_CORE authid definer as
  -- Shared services for Purchase and later modules: access control, numbering,
  -- history, notifications, integration outbox, currency, units, tax, budgets, approvals.
  c_owner constant varchar2(30) := 'AFERP_DEV_OWNER';

  e_denied     exception; pragma exception_init(e_denied, -20100);
  e_duplicate  exception; pragma exception_init(e_duplicate, -20101);
  e_stale      exception; pragma exception_init(e_stale, -20102);

  function  app_user return varchar2;
  -- Installer context: the schema owner working directly with the database, never an application user.
  -- True (a) without an APEX session (SQL*Plus, SQLcl, jobs), or (b) in an APEX development-environment
  -- session (SQL Workshop 4500, App Builder 4000) of an unlocked developer of the session's workspace, which
  -- is how scripts run on apex.oracle.com. APP_ID and APP_USER come from the APEX$SESSION context, which only
  -- the APEX engine can set. Sessions of applications (165858 and any other) are never installer context.
  function  installer_context return boolean;
  -- Installer context with no test user acting: allowed to maintain installer-only data (guards).
  function  is_installer return boolean;
  -- Test and demo-data harness only, in installer context. The test user applies only to the session that
  -- set it (database session without APEX, or the same APEX development session) and never to an
  -- application session that later reuses the database connection.
  procedure set_test_user(p_user in varchar2);

  function  has_access(p_company_id in number, p_capability in varchar2) return boolean;
  function  has_access_y(p_company_id in number, p_capability in varchar2) return varchar2;
  -- Module-aware forms (grants in AFD_SEC_USER_ACCESS are per module: PURCHASE, INVENTORY, ...). The forms
  -- without p_module are the Purchase checks and behave exactly as before.
  function  has_access(p_company_id in number, p_capability in varchar2, p_module in varchar2) return boolean;
  function  has_access_y(p_company_id in number, p_capability in varchar2, p_module in varchar2) return varchar2;
  procedure assert_access(p_company_id in number, p_capability in varchar2, p_module in varchar2);
  procedure assert_any(p_company_id in number, p_caps in varchar2, p_module in varchar2);
  procedure check_row_access(p_company_id in number, p_capability in varchar2, p_module in varchar2);
  procedure check_grant_change(p_company_id in number, p_changed_ids in varchar2, p_module in varchar2);
  function  company_ids_csv(p_capability in varchar2, p_module in varchar2) return varchar2;
  function  self_approval_effective(p_company_id in number, p_user in varchar2, p_capability in varchar2, p_module in varchar2) return boolean;
  -- Shared masters (items, categories, warehouses, locations, unit conversions, ...): writable by an administrator
  -- of any installed module of the company (Purchase or Inventory), the installer, or the development owner.
  procedure check_master_access(p_company_id in number);
  -- Ledger masters (chart of accounts, cost centres, projects, budgets): writable by a Purchase administrator (as
  -- before) or a Finance administrator / financial controller of the company, the installer, or the development owner.
  procedure check_ledger_master_access(p_company_id in number);
  -- Self-approval applies only when the company setting allows it AND nobody else holds the capability
  -- (or ADMIN) for the company: a single-user evaluation. As soon as a second approver exists, segregation
  -- of duties is enforced whatever the setting says.
  function  self_approval_effective(p_company_id in number, p_user in varchar2, p_capability in varchar2 default 'APPROVER') return boolean;
  procedure assert_access(p_company_id in number, p_capability in varchar2);
  procedure assert_any(p_company_id in number, p_caps in varchar2);
  -- Row-level tenant check used by table triggers for writes made from application sessions
  -- (forms) or by PL/SQL acting as a named test user. Installer and batch sessions are not affected.
  procedure check_row_access(p_company_id in number, p_capability in varchar2 default 'VIEWER');
  -- Access grants: the acting user needs an administrator grant other than the grants being changed.
  procedure check_grant_change(p_company_id in number, p_changed_ids in varchar2);
  function  company_ids_csv(p_capability in varchar2 default 'VIEWER') return varchar2;

  procedure fail(p_message in varchar2, p_code in pls_integer default -20000);
  -- Null-safe inequality for triggers (PL/SQL has no IS DISTINCT FROM).
  function  differs(a in number, b in number) return boolean;
  function  differs(a in varchar2, b in varchar2) return boolean;
  function  differs(a in date, b in date) return boolean;
  procedure claim_request(p_request_key in varchar2, p_action in varchar2);
  procedure check_version(p_expected in number, p_actual in number);

  function  next_doc_no(p_company_id in number, p_doc_type in varchar2,
                        p_doc_date in date default trunc(sysdate), p_branch_id in number default null) return varchar2;

  procedure history(p_company_id in number, p_doc_type in varchar2, p_doc_id in number, p_doc_no in varchar2,
                    p_action in varchar2, p_from in varchar2 default null, p_to in varchar2 default null,
                    p_remarks in varchar2 default null, p_module in varchar2 default 'PURCHASE');
  procedure notify(p_company_id in number, p_category in varchar2, p_title in varchar2, p_message in varchar2,
                   p_user in varchar2 default null, p_capability in varchar2 default null,
                   p_doc_type in varchar2 default null, p_doc_id in number default null);
  procedure emit(p_company_id in number, p_target in varchar2, p_event_type in varchar2,
                 p_doc_type in varchar2, p_doc_id in number, p_doc_no in varchar2,
                 p_key in varchar2, p_payload in clob, p_source in varchar2 default 'PURCHASE');

  function  base_currency(p_company_id in number) return varchar2;
  function  minor_units(p_currency in varchar2) return pls_integer;
  function  round_amt(p_amount in number, p_currency in varchar2) return number;
  function  fx_rate(p_company_id in number, p_from in varchar2, p_to in varchar2, p_date in date,
                    p_rate_type in varchar2 default 'SPOT') return number;
  function  convert_qty(p_company_id in number, p_item_id in number, p_from_unit in number,
                        p_to_unit in number, p_qty in number) return number;
  function  tax_rate(p_company_id in number, p_tax_id in number, p_date in date) return number;

  -- Budget control: returns WITHIN, EXCEEDED_ADV or NO_BUDGET; raises when a HARD budget is exceeded.
  function  budget_for(p_company_id in number, p_date in date, p_cost_center_id in number,
                       p_project_id in number, p_account_ref_id in number) return number;
  function  budget_available(p_budget_id in number) return number;
  function  budget_consume(p_company_id in number, p_doc_type in varchar2, p_doc_id in number, p_line_id in number,
                           p_date in date, p_cost_center_id in number, p_project_id in number, p_account_ref_id in number,
                           p_amount in number, p_currency in varchar2, p_stage in varchar2,
                           p_enforce in boolean default true) return varchar2;
  procedure budget_release(p_doc_type in varchar2, p_doc_id in number, p_stage in varchar2, p_line_id in number default null);

  -- Approvals routed by AFD_CFG_APPROVAL_WORKFLOWS / LEVELS; limits by AFD_CFG_APPROVAL_LIMITS.
  procedure approval_start(p_company_id in number, p_module in varchar2, p_doc_type in varchar2, p_doc_id in number,
                           p_doc_no in varchar2, p_amount in number, p_currency in varchar2, p_branch_id in number default null);
  function  approval_act(p_task_id in number, p_action in varchar2, p_comments in varchar2) return varchar2;
  procedure approval_cancel(p_doc_type in varchar2, p_doc_id in number);
  function  can_approve(p_task_id in number) return varchar2;
end AFD_CORE;
/
create or replace package body AFD_CORE as
  g_test_user    varchar2(255);
  g_test_session varchar2(64);   -- APEX session that set the test user ('-' = no APEX session)
  c_no_session   constant varchar2(1) := '-';

  function installer_context return boolean is
    l_app varchar2(30) := sys_context('APEX$SESSION','APP_ID');
    n pls_integer;
  begin
    if sys_context('APEX$SESSION','APP_SESSION') is null and sys_context('APEX$SESSION','APP_USER') is null then
      return true;                                   -- direct database session (SQL*Plus, SQLcl, job)
    end if;
    if l_app is null or l_app not in ('4000', '4500') then
      return false;                                  -- any application session, including 165858
    end if;
    select count(*) into n from apex_workspace_apex_users
     where workspace_id = to_number(sys_context('APEX$SESSION','WORKSPACE_ID'))
       and user_name = upper(sys_context('APEX$SESSION','APP_USER'))
       and is_application_developer = 'Yes' and account_locked = 'No';
    return n > 0;
  end;

  function current_session_key return varchar2 is
  begin
    return nvl(sys_context('APEX$SESSION','APP_SESSION'), c_no_session);
  end;

  -- The acting test user, or null when none applies to this session.
  function test_user return varchar2 is
  begin
    if g_test_user is null or g_test_session is null or g_test_session <> current_session_key then
      return null;
    end if;
    if not installer_context then
      return null;
    end if;
    return g_test_user;
  end;

  function is_installer return boolean is
  begin
    return installer_context and test_user is null;
  end;

  function app_user return varchar2 is
  begin
    return upper(coalesce(test_user, sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')));
  end;

  procedure set_test_user(p_user in varchar2) is
  begin
    if not installer_context then
      raise_application_error(-20100, 'Test user switching is not available in an application session.');
    end if;
    g_test_user := upper(p_user);
    g_test_session := case when p_user is null then null else current_session_key end;
  end;

  procedure fail(p_message in varchar2, p_code in pls_integer default -20000) is
  begin
    raise_application_error(p_code, p_message);
  end;

  function differs(a in number, b in number) return boolean is
  begin return (a is null and b is not null) or (a is not null and b is null) or a <> b; end;
  function differs(a in varchar2, b in varchar2) return boolean is
  begin return (a is null and b is not null) or (a is not null and b is null) or a <> b; end;
  function differs(a in date, b in date) return boolean is
  begin return (a is null and b is not null) or (a is not null and b is null) or a <> b; end;

  function has_access(p_company_id in number, p_capability in varchar2) return boolean is
  begin
    return has_access(p_company_id, p_capability, 'PURCHASE');
  end;

  function has_access(p_company_id in number, p_capability in varchar2, p_module in varchar2) return boolean is
    n pls_integer;
    u varchar2(255) := app_user;
  begin
    if p_company_id is null then return false; end if;
    select count(*) into n from AFD_SAAS_COMPANIES where company_id = p_company_id and status = 'ACTIVE';
    if n = 0 then return false; end if;
    -- The single development owner administers every company in this edition.
    if u = c_owner then return true; end if;
    select count(*) into n from AFD_SEC_USER_ACCESS
     where user_name = u and company_id = p_company_id and module_code = upper(p_module) and status = 'ACTIVE'
       and (capability = upper(p_capability) or capability = 'ADMIN'
            or (upper(p_capability) = 'VIEWER'));
    return n > 0;
  end;

  function has_access_y(p_company_id in number, p_capability in varchar2) return varchar2 is
  begin
    return case when has_access(p_company_id, p_capability) then 'Y' else 'N' end;
  end;

  function has_access_y(p_company_id in number, p_capability in varchar2, p_module in varchar2) return varchar2 is
  begin
    return case when has_access(p_company_id, p_capability, p_module) then 'Y' else 'N' end;
  end;

  -- Company setting of a module, read without a compile-time dependency on the module's tables.
  function module_setting(p_company_id in number, p_module in varchar2, p_column in varchar2) return varchar2 is
    l varchar2(100);
  begin
    if p_column not in ('SELF_APPROVAL','APPROVAL_FALLBACK') then return null; end if;
    if upper(p_module) = 'PURCHASE' then
      execute immediate 'select max(' || p_column || ') from AFD_PUR_SETTINGS where company_id = :c' into l using p_company_id;
    elsif upper(p_module) = 'INVENTORY' then
      execute immediate 'select max(' || p_column || ') from AFD_INV_SETTINGS where company_id = :c' into l using p_company_id;
    elsif upper(p_module) = 'SALES' then
      execute immediate 'select max(' || p_column || ') from AFD_SAL_SETTINGS where company_id = :c' into l using p_company_id;
    elsif upper(p_module) = 'FINANCE' then
      execute immediate 'select max(' || p_column || ') from AFD_FIN_SETTINGS where company_id = :c' into l using p_company_id;
    end if;
    return l;
  exception when others then
    if sqlcode = -942 then return null; end if;   -- module not installed
    raise;
  end;

  function self_approval_effective(p_company_id in number, p_user in varchar2, p_capability in varchar2 default 'APPROVER') return boolean is
  begin
    return self_approval_effective(p_company_id, p_user, p_capability, 'PURCHASE');
  end;

  function self_approval_effective(p_company_id in number, p_user in varchar2, p_capability in varchar2, p_module in varchar2) return boolean is
    l_self varchar2(1); n pls_integer;
  begin
    l_self := nvl(module_setting(p_company_id, p_module, 'SELF_APPROVAL'), 'N');
    if l_self <> 'Y' then return false; end if;
    select count(*) into n from AFD_SEC_USER_ACCESS
     where company_id = p_company_id and module_code = upper(p_module) and status = 'ACTIVE'
       and capability in (upper(p_capability), 'ADMIN') and user_name <> nvl(p_user, '-');
    return n = 0;
  end;

  procedure assert_access(p_company_id in number, p_capability in varchar2) is
  begin
    assert_access(p_company_id, p_capability, 'PURCHASE');
  end;

  procedure assert_access(p_company_id in number, p_capability in varchar2, p_module in varchar2) is
  begin
    if not has_access(p_company_id, p_capability, p_module) then
      raise_application_error(-20100, 'You are not authorized to perform this action for the selected company ('
        || lower(replace(p_capability, '_', ' ')) || ' access required).');
    end if;
  end;

  procedure check_row_access(p_company_id in number, p_capability in varchar2 default 'VIEWER') is
  begin
    check_row_access(p_company_id, p_capability, 'PURCHASE');
  end;

  procedure check_row_access(p_company_id in number, p_capability in varchar2, p_module in varchar2) is
  begin
    if p_company_id is null or is_installer then
      return;
    end if;
    if not has_access(p_company_id, p_capability, p_module) then
      raise_application_error(-20100, case when upper(p_capability) = 'VIEWER'
        then 'You are not authorized to change data of this company.'
        else 'You are not authorized to change this data (' || lower(replace(p_capability, '_', ' ')) || ' access required).' end);
    end if;
  end;

  procedure check_master_access(p_company_id in number) is
  begin
    if p_company_id is null or is_installer then
      return;
    end if;
    if not has_access(p_company_id, 'ADMIN', 'PURCHASE') and not has_access(p_company_id, 'ADMIN', 'INVENTORY')
       and not has_access(p_company_id, 'ADMIN', 'SALES') then
      raise_application_error(-20100, 'You are not authorized to change this data (administrator access required).');
    end if;
  end;

  procedure check_ledger_master_access(p_company_id in number) is
  begin
    if p_company_id is null or is_installer then
      return;
    end if;
    if not has_access(p_company_id, 'ADMIN', 'PURCHASE') and not has_access(p_company_id, 'ADMIN', 'FINANCE')
       and not has_access(p_company_id, 'FIN_CONTROLLER', 'FINANCE') then
      raise_application_error(-20100, 'You are not authorized to change this data (administrator or financial controller access required).');
    end if;
  end;

  procedure check_grant_change(p_company_id in number, p_changed_ids in varchar2) is
  begin
    check_grant_change(p_company_id, p_changed_ids, 'PURCHASE');
  end;

  procedure check_grant_change(p_company_id in number, p_changed_ids in varchar2, p_module in varchar2) is
    n pls_integer;
    u varchar2(255) := app_user;
  begin
    if p_company_id is null or is_installer or u = c_owner then
      return;
    end if;
    select count(*) into n from AFD_SEC_USER_ACCESS a
     where a.user_name = u and a.company_id = p_company_id and a.module_code = upper(p_module) and a.status = 'ACTIVE'
       and a.capability = 'ADMIN'
       and a.access_id not in (select to_number(column_value) from table(apex_string.split(p_changed_ids, ',')));
    if n = 0 then
      raise_application_error(-20100, 'Access grants can be changed only by a ' || initcap(p_module) || ' administrator of the company.');
    end if;
  end;

  procedure assert_any(p_company_id in number, p_caps in varchar2) is
  begin
    assert_any(p_company_id, p_caps, 'PURCHASE');
  end;

  procedure assert_any(p_company_id in number, p_caps in varchar2, p_module in varchar2) is
  begin
    for r in (select trim(column_value) c from table(apex_string.split(p_caps, ','))) loop
      if has_access(p_company_id, r.c, p_module) then return; end if;
    end loop;
    raise_application_error(-20100, 'You are not authorized to perform this action for the selected company.');
  end;

  function company_ids_csv(p_capability in varchar2 default 'VIEWER') return varchar2 is
  begin
    return company_ids_csv(p_capability, 'PURCHASE');
  end;

  function company_ids_csv(p_capability in varchar2, p_module in varchar2) return varchar2 is
    l varchar2(32767);
  begin
    for r in (select company_id from AFD_SAAS_COMPANIES where status = 'ACTIVE' order by company_id) loop
      if has_access(r.company_id, p_capability, p_module) then l := l || case when l is not null then ',' end || r.company_id; end if;
    end loop;
    return l;
  end;

  procedure claim_request(p_request_key in varchar2, p_action in varchar2) is
  begin
    if p_request_key is null then return; end if;
    insert into AFD_REQUEST_KEYS (request_key, action) values (p_request_key, p_action);
  exception when dup_val_on_index then
    raise_application_error(-20101, 'This request was already processed. Refresh the page before trying again.');
  end;

  procedure check_version(p_expected in number, p_actual in number) is
  begin
    if p_expected is not null and p_expected <> p_actual then
      raise_application_error(-20102, 'This record was changed by another user. Reload it and try again.');
    end if;
  end;

  ---------------------------------------------------------------- numbering
  function default_prefix(p_doc_type in varchar2) return varchar2 is
  begin
    return case p_doc_type
      when 'PURCHASE_REQUISITION' then 'PR-' when 'PURCHASE_ORDER' then 'PO-' when 'GOODS_RECEIPT' then 'GRN-'
      when 'SERVICE_ENTRY' then 'SES-' when 'SUPPLIER_INVOICE' then 'PINV-' when 'PURCHASE_RFQ' then 'RFQ-'
      when 'PURCHASE_CONTRACT' then 'CTR-' when 'PURCHASE_RETURN' then 'PRT-' when 'PURCHASE_DEBIT_NOTE' then 'PDN-'
      when 'PURCHASE_CREDIT_NOTE' then 'PCN-' when 'SUPPLIER_ADVANCE' then 'ADV-' when 'PAYMENT_REQUEST' then 'PAY-'
      when 'LANDED_COST' then 'LC-' when 'QUALITY_INSPECTION' then 'QI-' when 'SUPPLIER' then 'SUP-'
      when 'OPENING_STOCK' then 'OS-' when 'INV_GOODS_RECEIPT' then 'IGR-' when 'MATERIAL_RECEIPT' then 'MRC-'
      when 'MATERIAL_ISSUE' then 'MIS-' when 'MATERIAL_RETURN' then 'MRT-' when 'STOCK_TRANSFER' then 'TRF-'
      when 'INTERNAL_MOVE' then 'MOV-' when 'STOCK_ADJUSTMENT' then 'ADJ-' when 'STOCK_WRITE_OFF' then 'WOF-'
      when 'DAMAGE_MOVEMENT' then 'DMG-' when 'EXPIRY_MOVEMENT' then 'EXP-' when 'STOCK_RECLASSIFICATION' then 'RCL-'
      when 'SUPPLIER_RETURN' then 'SRT-' when 'QUALITY_RELEASE' then 'QRL-' when 'COUNT_ADJUSTMENT' then 'CVA-'
      when 'COST_ADJUSTMENT' then 'CAD-' when 'STOCK_REVERSAL' then 'REV-' when 'STOCK_COUNT' then 'CNT-'
      when 'STOCK_RESERVATION' then 'RES-'
      when 'SALES_ENQUIRY' then 'ENQ-' when 'SALES_QUOTATION' then 'QTN-' when 'SALES_CONTRACT' then 'SCT-'
      when 'SALES_ORDER' then 'SO-' when 'PICK_LIST' then 'PCK-' when 'DELIVERY_NOTE' then 'DC-'
      when 'SALES_INVOICE' then 'INV-' when 'SALES_RETURN' then 'SRN-' when 'CREDIT_NOTE' then 'CN-'
      when 'SALES_DEBIT_NOTE' then 'DN-' when 'CREDIT_REQUEST' then 'CRQ-' when 'CUSTOMER' then 'CUS-'
      when 'JOURNAL' then 'JV-' when 'FIN_PAYMENT' then 'PV-' when 'FIN_RECEIPT' then 'RV-' when 'FIN_CONTRA' then 'CV-'
      when 'PETTY_CASH' then 'PCV-' when 'FIXED_ASSET' then 'FA-'
      else substr(p_doc_type, 1, 4) || '-' end;
  end;

  function next_doc_no(p_company_id in number, p_doc_type in varchar2,
                       p_doc_date in date default trunc(sysdate), p_branch_id in number default null) return varchar2 is
    s AFD_CFG_DOCUMENT_SEQUENCES%rowtype;
    l_key varchar2(20);
    l_fy  varchar2(20);
    l_val number;
    l_no  varchar2(200);
    l_prefix varchar2(20) := default_prefix(p_doc_type);
  begin
    begin
      select * into s from (
        select * from AFD_CFG_DOCUMENT_SEQUENCES
         where company_id = p_company_id and document_type = p_doc_type and status = 'ACTIVE'
           and (branch_id = p_branch_id or branch_id is null)
         order by case when branch_id = p_branch_id then 0 else 1 end, sequence_id)
       where rownum = 1;
    exception when no_data_found then
      -- No numbering configured yet: add a company-level default to the Configuration master
      -- (visible and editable on the Document Numbering screen).
      insert into AFD_CFG_DOCUMENT_SEQUENCES (company_id, document_type, prefix, format_mask, padding, reset_rule, current_value)
      values (p_company_id, p_doc_type, l_prefix, '{PREFIX}{YYYY}-{NUM}{SUFFIX}', 5, 'CALENDAR_YEAR', 0)
      returning sequence_id into s.sequence_id;
      select * into s from AFD_CFG_DOCUMENT_SEQUENCES where sequence_id = s.sequence_id;
    end;
    select * into s from AFD_CFG_DOCUMENT_SEQUENCES where sequence_id = s.sequence_id for update;
    begin
      select fy_code into l_fy from AFD_CFG_FINANCIAL_YEARS
       where company_id = p_company_id and p_doc_date between start_date and end_date and status <> 'CLOSED' and rownum = 1;
    exception when no_data_found then l_fy := to_char(p_doc_date, 'YYYY'); end;
    l_key := case s.reset_rule when 'NEVER' then 'ALL' when 'FISCAL_YEAR' then 'FY' || l_fy
                               when 'CALENDAR_YEAR' then to_char(p_doc_date, 'YYYY') else to_char(p_doc_date, 'YYYYMM') end;
    merge into AFD_DOC_COUNTERS c using (select s.sequence_id sid, l_key pk from dual) x
       on (c.sequence_id = x.sid and c.period_key = x.pk)
     when matched then update set last_value = last_value + 1, updated_at = systimestamp
     when not matched then insert (sequence_id, period_key, last_value) values (x.sid, x.pk, 1);
    select last_value into l_val from AFD_DOC_COUNTERS where sequence_id = s.sequence_id and period_key = l_key;
    update AFD_CFG_DOCUMENT_SEQUENCES set current_value = l_val where sequence_id = s.sequence_id;
    l_no := replace(replace(replace(replace(replace(replace(replace(s.format_mask,
              '{PREFIX}', s.prefix), '{SUFFIX}', s.suffix), '{YYYY}', to_char(p_doc_date, 'YYYY')),
              '{YY}', to_char(p_doc_date, 'YY')), '{MM}', to_char(p_doc_date, 'MM')), '{FY}', l_fy),
              '{NUM}', lpad(l_val, s.padding, '0'));
    return substr(l_no, 1, 60);
  end;

  ---------------------------------------------------------------- history / notifications / events
  procedure history(p_company_id in number, p_doc_type in varchar2, p_doc_id in number, p_doc_no in varchar2,
                    p_action in varchar2, p_from in varchar2 default null, p_to in varchar2 default null,
                    p_remarks in varchar2 default null, p_module in varchar2 default 'PURCHASE') is
  begin
    insert into AFD_DOC_HISTORY (company_id, module_code, doc_type, doc_id, doc_no, action, from_status, to_status, remarks, performed_by)
    values (p_company_id, p_module, p_doc_type, p_doc_id, p_doc_no, p_action, p_from, p_to, substr(p_remarks, 1, 2000), app_user);
  end;

  procedure notify(p_company_id in number, p_category in varchar2, p_title in varchar2, p_message in varchar2,
                   p_user in varchar2 default null, p_capability in varchar2 default null,
                   p_doc_type in varchar2 default null, p_doc_id in number default null) is
  begin
    insert into AFD_NOTIFICATIONS (company_id, user_name, capability, category, title, message, doc_type, doc_id)
    values (p_company_id, upper(p_user), case when p_user is null then nvl(p_capability, 'ADMIN') end,
            p_category, substr(p_title, 1, 200), substr(p_message, 1, 2000), p_doc_type, p_doc_id);
  end;

  procedure emit(p_company_id in number, p_target in varchar2, p_event_type in varchar2,
                 p_doc_type in varchar2, p_doc_id in number, p_doc_no in varchar2,
                 p_key in varchar2, p_payload in clob, p_source in varchar2 default 'PURCHASE') is
  begin
    insert into AFD_INTEGRATION_EVENTS (company_id, source_module, target_module, event_type, source_doc_type,
                                        source_doc_id, source_doc_no, idempotency_key, payload)
    values (p_company_id, p_source, p_target, p_event_type, p_doc_type, p_doc_id, p_doc_no, p_key, p_payload);
  exception when dup_val_on_index then null; -- idempotent: the same business event is recorded once
  end;

  ---------------------------------------------------------------- currency, units, tax
  function base_currency(p_company_id in number) return varchar2 is
    l varchar2(3);
  begin
    select max(base_currency) into l from AFD_PUR_SETTINGS where company_id = p_company_id;
    if l is null then select max(base_currency) into l from AFD_SAAS_COMPANIES where company_id = p_company_id; end if;
    if l is null then fail('Set the company base currency before creating purchase documents.'); end if;
    return l;
  end;

  function minor_units(p_currency in varchar2) return pls_integer is
    n number;
  begin
    select max(minor_units) into n from AFD_CFG_CURRENCIES where currency_code = p_currency;
    return nvl(n, 2);
  end;

  function round_amt(p_amount in number, p_currency in varchar2) return number is
  begin
    return round(p_amount, minor_units(p_currency));
  end;

  function fx_rate(p_company_id in number, p_from in varchar2, p_to in varchar2, p_date in date,
                   p_rate_type in varchar2 default 'SPOT') return number is
    r number;
  begin
    if p_from = p_to then return 1; end if;
    select max(exchange_rate) keep (dense_rank last order by effective_date) into r
      from AFD_CFG_EXCHANGE_RATES
     where company_id = p_company_id and from_currency = p_from and to_currency = p_to
       and rate_type = p_rate_type and status = 'ACTIVE' and effective_date <= p_date;
    if r is null then
      select max(1 / exchange_rate) keep (dense_rank last order by effective_date) into r
        from AFD_CFG_EXCHANGE_RATES
       where company_id = p_company_id and from_currency = p_to and to_currency = p_from
         and rate_type = p_rate_type and status = 'ACTIVE' and effective_date <= p_date;
    end if;
    if r is null then
      fail('No ' || lower(p_rate_type) || ' exchange rate from ' || p_from || ' to ' || p_to || ' on or before '
           || to_char(p_date, 'YYYY-MM-DD') || '. Add it under Configuration > Exchange Rates.');
    end if;
    return round(r, 10);
  end;

  function convert_qty(p_company_id in number, p_item_id in number, p_from_unit in number,
                       p_to_unit in number, p_qty in number) return number is
    f number; a AFD_CFG_UNITS%rowtype; b AFD_CFG_UNITS%rowtype;
  begin
    if p_from_unit = p_to_unit or p_qty is null then return p_qty; end if;
    select max(factor) keep (dense_rank first order by item_id nulls last) into f from AFD_ITEM_UOM_CONVERSIONS
     where company_id = p_company_id and status = 'ACTIVE' and from_unit_id = p_from_unit and to_unit_id = p_to_unit
       and (item_id = p_item_id or item_id is null);
    if f is not null then return p_qty * f; end if;
    select max(1 / factor) keep (dense_rank first order by item_id nulls last) into f from AFD_ITEM_UOM_CONVERSIONS
     where company_id = p_company_id and status = 'ACTIVE' and from_unit_id = p_to_unit and to_unit_id = p_from_unit
       and (item_id = p_item_id or item_id is null);
    if f is not null then return p_qty * f; end if;
    select * into a from AFD_CFG_UNITS where unit_id = p_from_unit;
    select * into b from AFD_CFG_UNITS where unit_id = p_to_unit;
    if a.base_unit_code = b.base_unit_code and a.conversion_offset = 0 and b.conversion_offset = 0 then
      return p_qty * a.conversion_factor / b.conversion_factor;
    end if;
    fail('No conversion from ' || a.unit_code || ' to ' || b.unit_code || ' is defined.');
  end;

  function tax_rate(p_company_id in number, p_tax_id in number, p_date in date) return number is
    r number;
  begin
    if p_tax_id is null then return 0; end if;
    select max(tax_rate) into r from AFD_CFG_TAX_CODES
     where tax_id = p_tax_id and company_id = p_company_id and status = 'ACTIVE'
       and p_date >= effective_from and (effective_to is null or p_date <= effective_to);
    if r is null then fail('The tax code is not active for this company on ' || to_char(p_date, 'YYYY-MM-DD') || '.'); end if;
    return r;
  end;

  ---------------------------------------------------------------- budgets
  function budget_for(p_company_id in number, p_date in date, p_cost_center_id in number,
                      p_project_id in number, p_account_ref_id in number) return number is
    l number;
  begin
    select max(b.budget_id) keep (dense_rank first order by
             case when b.project_id is not null then 0 else 1 end,
             case when b.account_ref_id is not null then 0 else 1 end,
             case when b.cost_center_id is not null then 0 else 1 end)
      into l
      from AFD_BUDGETS b join AFD_CFG_FINANCIAL_YEARS y on y.fy_id = b.fy_id
     where b.company_id = p_company_id and b.status in ('ACTIVE','FROZEN')
       and p_date between y.start_date and y.end_date
       and (b.cost_center_id is null or b.cost_center_id = p_cost_center_id)
       and (b.project_id is null or b.project_id = p_project_id)
       and (b.account_ref_id is null or b.account_ref_id = p_account_ref_id)
       and coalesce(b.cost_center_id, b.project_id, b.account_ref_id) is not null;
    return l;
  end;

  function budget_available(p_budget_id in number) return number is
    l number;
  begin
    select b.budget_amount - nvl((select sum(c.amount) from AFD_BUDGET_CONSUMPTION c where c.budget_id = b.budget_id), 0)
      into l from AFD_BUDGETS b where b.budget_id = p_budget_id;
    return l;
  end;

  function budget_consume(p_company_id in number, p_doc_type in varchar2, p_doc_id in number, p_line_id in number,
                          p_date in date, p_cost_center_id in number, p_project_id in number, p_account_ref_id in number,
                          p_amount in number, p_currency in varchar2, p_stage in varchar2,
                          p_enforce in boolean default true) return varchar2 is
    l_bid number; b AFD_BUDGETS%rowtype; l_amt number; l_avail number;
  begin
    l_bid := budget_for(p_company_id, p_date, p_cost_center_id, p_project_id, p_account_ref_id);
    if l_bid is null then return 'NO_BUDGET'; end if;
    select * into b from AFD_BUDGETS where budget_id = l_bid for update;  -- serialize consumers of one budget
    if b.control_mode = 'NONE' then return 'NO_BUDGET'; end if;
    l_amt := round(p_amount * fx_rate(p_company_id, p_currency, b.currency_code, p_date, 'SPOT'), 4);
    l_avail := budget_available(l_bid);
    if b.status = 'FROZEN' and l_amt > 0 and p_enforce then
      fail('Budget ' || b.budget_code || ' is frozen.', -20110);
    end if;
    if l_amt > l_avail and b.control_mode = 'HARD' and p_enforce then
      fail('Budget ' || b.budget_code || ' exceeded: available ' || to_char(l_avail, 'FM999G999G999G990D00')
           || ' ' || b.currency_code || ', required ' || to_char(l_amt, 'FM999G999G999G990D00') || '.', -20110);
    end if;
    insert into AFD_BUDGET_CONSUMPTION (budget_id, company_id, doc_type, doc_id, doc_line_id, stage, amount)
    values (l_bid, p_company_id, p_doc_type, p_doc_id, p_line_id, p_stage, l_amt);
    return case when l_amt > l_avail then 'EXCEEDED_ADV' else 'WITHIN' end;
  end;

  procedure budget_release(p_doc_type in varchar2, p_doc_id in number, p_stage in varchar2, p_line_id in number default null) is
  begin
    -- Append-only: outstanding positive amounts are offset by reversal rows.
    for r in (select c.budget_id, c.company_id, c.doc_line_id, sum(c.amount) outstanding
                from AFD_BUDGET_CONSUMPTION c
               where c.doc_type = p_doc_type and c.doc_id = p_doc_id and c.stage = p_stage
                 and (p_line_id is null or c.doc_line_id = p_line_id)
               group by c.budget_id, c.company_id, c.doc_line_id having sum(c.amount) <> 0) loop
      insert into AFD_BUDGET_CONSUMPTION (budget_id, company_id, doc_type, doc_id, doc_line_id, stage, amount, reversal_of)
      values (r.budget_id, r.company_id, p_doc_type, p_doc_id, r.doc_line_id, p_stage, -r.outstanding,
              (select max(consumption_id) from AFD_BUDGET_CONSUMPTION
                where doc_type = p_doc_type and doc_id = p_doc_id and stage = p_stage and amount > 0
                  and budget_id = r.budget_id and decode(doc_line_id, r.doc_line_id, 1) = 1));
    end loop;
  end;

  ---------------------------------------------------------------- approvals
  procedure approval_start(p_company_id in number, p_module in varchar2, p_doc_type in varchar2, p_doc_id in number,
                           p_doc_no in varchar2, p_amount in number, p_currency in varchar2, p_branch_id in number default null) is
    l_cycle number; l_wf AFD_CFG_APPROVAL_WORKFLOWS%rowtype; l_found boolean := false; l_first boolean := true;
    l_fallback varchar2(12); n pls_integer := 0;
  begin
    select nvl(max(cycle_no), 0) + 1 into l_cycle from AFD_APPROVAL_TASKS where doc_type = p_doc_type and doc_id = p_doc_id;
    approval_cancel(p_doc_type, p_doc_id);
    begin
      select * into l_wf from (
        select * from AFD_CFG_APPROVAL_WORKFLOWS
         where company_id = p_company_id and document_type = p_doc_type and status = 'ACTIVE'
           and trunc(sysdate) >= effective_from and (effective_to is null or trunc(sysdate) <= effective_to)
           and (branch_id is null or branch_id = p_branch_id)
         order by case when branch_id = p_branch_id then 0 else 1 end, effective_from desc)
       where rownum = 1;
      l_found := true;
    exception when no_data_found then null; end;
    if l_found then
      for lv in (select * from AFD_CFG_APPROVAL_LEVELS
                  where workflow_id = l_wf.workflow_id and status = 'ACTIVE'
                    and (min_amount is null or p_amount >= min_amount)
                  order by level_no) loop
        insert into AFD_APPROVAL_TASKS (company_id, module_code, doc_type, doc_id, doc_no, cycle_no, level_no, level_name,
                                        workflow_id, required_count, amount, currency_code, status, requested_by, due_at)
        values (p_company_id, p_module, p_doc_type, p_doc_id, p_doc_no, l_cycle, lv.level_no, lv.level_name, l_wf.workflow_id,
                case lv.approval_type when 'ANY_ONE' then 1 else lv.required_approvers end, p_amount, p_currency,
                case when l_first or l_wf.routing_mode = 'PARALLEL' then 'PENDING' else 'WAITING' end, app_user,
                case when lv.escalation_hours is not null then systimestamp + numtodsinterval(lv.escalation_hours, 'HOUR') end);
        l_first := false; n := n + 1;
      end loop;
    end if;
    if n = 0 then
      l_fallback := module_setting(p_company_id, p_module, 'APPROVAL_FALLBACK');
      if nvl(l_fallback, 'SINGLE') = 'BLOCK' then
        fail('No active approval workflow covers this ' || lower(replace(p_doc_type, '_', ' ')) || '. Configure one under Configuration > Approval Workflows.');
      end if;
      insert into AFD_APPROVAL_TASKS (company_id, module_code, doc_type, doc_id, doc_no, cycle_no, level_no, level_name,
                                      required_count, amount, currency_code, status, requested_by)
      values (p_company_id, p_module, p_doc_type, p_doc_id, p_doc_no, l_cycle, 1, 'Approval', 1, p_amount, p_currency, 'PENDING', app_user);
    end if;
    notify(p_company_id, 'APPROVAL', 'Approval required: ' || p_doc_no,
           replace(initcap(replace(p_doc_type, '_', ' ')), 'Rfq', 'RFQ') || ' ' || p_doc_no || ' awaits approval.',
           p_capability => 'APPROVER', p_doc_type => p_doc_type, p_doc_id => p_doc_id);
  end;

  function limit_ok(t AFD_APPROVAL_TASKS%rowtype, p_user in varchar2) return boolean is
    n_limits pls_integer; n_ok pls_integer;
  begin
    select count(*) into n_limits from AFD_CFG_APPROVAL_LIMITS
     where company_id = t.company_id and document_type = t.doc_type and status = 'ACTIVE';
    if n_limits = 0 or p_user = c_owner then return true; end if;   -- no limits configured: capability suffices
    select count(*) into n_ok
      from AFD_CFG_APPROVAL_LIMITS l
      join AFD_SEC_USER_ACCESS a on a.role_id = l.role_id and a.company_id = l.company_id
     where l.company_id = t.company_id and l.document_type = t.doc_type and l.status = 'ACTIVE'
       and a.user_name = p_user and a.status = 'ACTIVE' and a.module_code = t.module_code
       and trunc(sysdate) >= l.effective_from and (l.effective_to is null or trunc(sysdate) <= l.effective_to)
       and l.currency_code = t.currency_code
       and t.amount >= l.min_amount and (l.max_amount is null or t.amount <= l.max_amount);
    return n_ok > 0;
  end;

  function eligible(t AFD_APPROVAL_TASKS%rowtype, p_user in varchar2) return varchar2 is
    l_self varchar2(1); n pls_integer;
  begin
    if t.status <> 'PENDING' then return 'This approval step is not pending.'; end if;
    if not has_access(t.company_id, 'APPROVER', t.module_code) then return 'Approver access is required for this company.'; end if;
    l_self := case when self_approval_effective(t.company_id, p_user, 'APPROVER', t.module_code) then 'Y' else 'N' end;
    if p_user = t.requested_by and l_self = 'N' then
      return 'Segregation of duties: you cannot approve a document you submitted.';
    end if;
    select count(*) into n from AFD_APPROVAL_ACTIONS a join AFD_APPROVAL_TASKS x on x.task_id = a.task_id
     where x.doc_type = t.doc_type and x.doc_id = t.doc_id and x.cycle_no = t.cycle_no and a.acted_by = p_user and x.task_id <> t.task_id;
    if n > 0 and l_self = 'N' then return 'You already approved another level of this document.'; end if;
    if not limit_ok(t, p_user) then return 'Your approval limit does not cover ' || t.amount || ' ' || t.currency_code || '.'; end if;
    return null;
  end;

  function can_approve(p_task_id in number) return varchar2 is
    t AFD_APPROVAL_TASKS%rowtype;
  begin
    select * into t from AFD_APPROVAL_TASKS where task_id = p_task_id;
    return case when eligible(t, app_user) is null then 'Y' else 'N' end;
  exception when no_data_found then return 'N';
  end;

  function approval_act(p_task_id in number, p_action in varchar2, p_comments in varchar2) return varchar2 is
    t AFD_APPROVAL_TASKS%rowtype; u varchar2(255) := app_user; l_err varchar2(400); n pls_integer; l_next number;
  begin
    select * into t from AFD_APPROVAL_TASKS where task_id = p_task_id for update;
    l_err := eligible(t, u);
    if l_err is not null then fail(l_err, -20100); end if;
    if p_action not in ('APPROVE','REJECT') then fail('Unknown approval action.'); end if;
    if p_action = 'REJECT' and trim(p_comments) is null then fail('Enter a reason for the rejection.'); end if;
    begin
      insert into AFD_APPROVAL_ACTIONS (task_id, company_id, action, acted_by, comments) values (t.task_id, t.company_id, p_action, u, p_comments);
    exception when dup_val_on_index then fail('You have already acted on this approval step.', -20101); end;
    if p_action = 'REJECT' then
      update AFD_APPROVAL_TASKS set status = 'REJECTED', acted_by = u, acted_at = systimestamp, comments = p_comments where task_id = t.task_id;
      update AFD_APPROVAL_TASKS set status = 'CANCELLED' where doc_type = t.doc_type and doc_id = t.doc_id and cycle_no = t.cycle_no and status in ('PENDING','WAITING');
      return 'REJECTED';
    end if;
    select count(*) into n from AFD_APPROVAL_ACTIONS where task_id = t.task_id and action = 'APPROVE';
    if n < t.required_count then return 'PENDING'; end if;
    update AFD_APPROVAL_TASKS set status = 'APPROVED', acted_by = u, acted_at = systimestamp, comments = p_comments where task_id = t.task_id;
    select min(level_no) into l_next from AFD_APPROVAL_TASKS
     where doc_type = t.doc_type and doc_id = t.doc_id and cycle_no = t.cycle_no and status = 'WAITING';
    if l_next is not null then
      update AFD_APPROVAL_TASKS set status = 'PENDING'
       where doc_type = t.doc_type and doc_id = t.doc_id and cycle_no = t.cycle_no and status = 'WAITING' and level_no = l_next;
      return 'PENDING';
    end if;
    select count(*) into n from AFD_APPROVAL_TASKS
     where doc_type = t.doc_type and doc_id = t.doc_id and cycle_no = t.cycle_no and status = 'PENDING';
    return case when n = 0 then 'APPROVED' else 'PENDING' end;
  end;

  procedure approval_cancel(p_doc_type in varchar2, p_doc_id in number) is
  begin
    update AFD_APPROVAL_TASKS set status = 'CANCELLED'
     where doc_type = p_doc_type and doc_id = p_doc_id and status in ('PENDING','WAITING');
  end;
end AFD_CORE;
/
