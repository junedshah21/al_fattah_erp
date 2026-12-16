create or replace package saas_onboard authid definer as
  /* Onboarding checklist. Completion of each step is computed from real configuration data,
     never from a manually ticked flag, so progress cannot drift from reality. */
  function step_done(p_step in pls_integer, p_tenant_id in number default null) return varchar2;   -- Y / N
  function progress_pct(p_tenant_id in number default null) return number;
  function next_step(p_tenant_id in number default null) return pls_integer;
  function steps_json(p_tenant_id in number default null) return clob;
  procedure dismiss;
  procedure complete_if_done;
end saas_onboard;
/
create or replace package body saas_onboard as
  c_steps constant pls_integer := 11;

  type t_step is record (code varchar2(30), title varchar2(100), page_id number, hint varchar2(200));
  type t_steps is table of t_step index by pls_integer;

  function steps return t_steps is
    l t_steps;
    procedure s(n pls_integer, c varchar2, t varchar2, p number, h varchar2) is
    begin l(n).code := c; l(n).title := t; l(n).page_id := p; l(n).hint := h; end;
  begin
    s(1,  'ORG_PROFILE',   'Organization profile',      1010, 'Add your organization logo, contact and address.');
    s(2,  'COMPANY',       'Company details',           1020, 'Complete legal name, registration and base currency.');
    s(3,  'BRANCHES',      'Branches and locations',    1030, 'Confirm your head office and add branches.');
    s(4,  'REGIONAL',      'Regional preferences',      1560, 'Time zone, date and number formats, language.');
    s(5,  'CURRENCIES',    'Currencies',                1120, 'Enable the currencies your company uses.');
    s(6,  'FIN_YEAR',      'Financial year and periods',1400, 'Define the financial year and generate periods.');
    s(7,  'TAX',           'Tax codes',                 1430, 'Configure the tax codes that apply to you.');
    s(8,  'DOC_NUMBERING', 'Document numbering',        1540, 'Set prefixes and sequences for documents.');
    s(9,  'TEAM',          'Invite your team',          1210, 'Invite colleagues and assign their access.');
    s(10, 'ROLES',         'Roles and permissions',     1220, 'Review roles and adjust permissions.');
    s(11, 'APPROVALS',     'Approval workflows',        1300, 'Define who approves what (optional).');
    return l;
  end steps;

  function tid(p_tenant_id in number) return number is
  begin
    return coalesce(p_tenant_id, saas_ctx.tenant_id);
  end tid;

  function step_done(p_step in pls_integer, p_tenant_id in number default null) return varchar2 is
    l_t number := tid(p_tenant_id);
    l_n number;
  begin
    case p_step
      when 1 then select count(*) into l_n from saas_tenants
                   where tenant_id = l_t and (logo_blob is not null or address_line1 is not null) and contact_email is not null;
      when 2 then select count(*) into l_n from saas_companies
                   where tenant_id = l_t and status = 'ACTIVE' and legal_name is not null and base_currency is not null
                     and (registration_no is not null or address_line1 is not null);
      when 3 then select count(*) into l_n from saas_branches where tenant_id = l_t and status = 'ACTIVE' and address_line1 is not null;
      when 4 then select count(*) into l_n from cfg_regional_preferences where tenant_id = l_t;
      when 5 then select count(*) into l_n from cfg_company_currencies where tenant_id = l_t and status = 'ACTIVE';
      when 6 then select count(*) into l_n from cfg_accounting_periods where tenant_id = l_t;
      when 7 then select count(*) into l_n from cfg_tax_codes where tenant_id = l_t and status = 'ACTIVE';
      when 8 then select count(*) into l_n from cfg_document_sequences where tenant_id = l_t and status = 'ACTIVE';
      when 9 then select count(*) into l_n from (select 1 from saas_user_invitations where tenant_id = l_t
                                                  union all
                                                  select 1 from saas_tenant_users where tenant_id = l_t and is_owner = 'N');
      when 10 then select count(*) into l_n from saas_roles where tenant_id = l_t and is_system = 'N';
      when 11 then select count(*) into l_n from cfg_approval_workflows where tenant_id = l_t;
      else l_n := 0;
    end case;
    return case when l_n > 0 then 'Y' else 'N' end;
  end step_done;

  function progress_pct(p_tenant_id in number default null) return number is
    l_done pls_integer := 0;
  begin
    for i in 1 .. c_steps loop
      if step_done(i, p_tenant_id) = 'Y' then l_done := l_done + 1; end if;
    end loop;
    return round(l_done * 100 / c_steps);
  end progress_pct;

  function next_step(p_tenant_id in number default null) return pls_integer is
  begin
    for i in 1 .. c_steps loop
      if step_done(i, p_tenant_id) = 'N' then return i; end if;
    end loop;
    return null;
  end next_step;

  function steps_json(p_tenant_id in number default null) return clob is
    l_arr json_array_t := json_array_t();
    l_obj json_object_t;
    l_steps t_steps := steps;
  begin
    for i in 1 .. c_steps loop
      l_obj := json_object_t();
      l_obj.put('no', i);
      l_obj.put('code', l_steps(i).code);
      l_obj.put('title', l_steps(i).title);
      l_obj.put('hint', l_steps(i).hint);
      l_obj.put('page', l_steps(i).page_id);
      l_obj.put('done', step_done(i, p_tenant_id) = 'Y');
      l_arr.append(l_obj);
    end loop;
    return l_arr.to_clob;
  end steps_json;

  procedure dismiss is
  begin
    update saas_onboarding set status = 'DISMISSED' where tenant_id = saas_ctx.tenant_id and status = 'IN_PROGRESS';
  end dismiss;

  procedure complete_if_done is
  begin
    if progress_pct = 100 then
      update saas_onboarding set status = 'COMPLETED', completed_at = saas_util.utc_now, current_step = c_steps
       where tenant_id = saas_ctx.tenant_id and status <> 'COMPLETED';
      saas_ctx.begin_system;
      update saas_tenants set onboarding_completed_at = nvl(onboarding_completed_at, saas_util.utc_now)
       where tenant_id = saas_ctx.tenant_id;
      saas_ctx.end_system;
    else
      update saas_onboarding set current_step = nvl(next_step, c_steps)
       where tenant_id = saas_ctx.tenant_id and status = 'IN_PROGRESS';
    end if;
  exception when others then
    saas_ctx.end_system;
    raise;
  end complete_if_done;

end saas_onboard;
/
