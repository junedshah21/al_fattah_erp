create or replace package saas_onboard authid definer as
  /* Onboarding checklist. Completion of each step is computed from real configuration data,
     never from a manually ticked flag, so progress cannot drift from reality. */
  function step_done(p_step in pls_integer, p_tenant_id in number default null) return varchar2;   -- Y / N
  function progress_pct(p_tenant_id in number default null) return number;
  function next_step(p_tenant_id in number default null) return pls_integer;
  function steps_json(p_tenant_id in number default null) return clob;
  procedure advance(p_to_step in pls_integer);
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
    s(1,  'WELCOME',       'Welcome to Al Fattah ERP',        9300, 'A short tour of what is ready for you.');
    s(2,  'ORG_PROFILE',   'Complete organization profile',   1010, 'Industry, size, contact and address of your organization.');
    s(3,  'COMPANY',       'Complete company information',    1020, 'Legal name, registration number and address.');
    s(4,  'BRANCH',        'Create your first branch',        1030, 'Add the address of your head office or first location.');
    s(5,  'COUNTRY_LANG',  'Select country and language',     1010, 'Country and preferred language of the workspace.');
    s(6,  'CURRENCY',      'Select currency',                 1100, 'Base currency and the currencies your company uses.');
    s(7,  'TIME_ZONE',     'Configure time zone',             1340, 'Workspace time zone for dates and schedules.');
    s(8,  'FIN_YEAR',      'Configure financial year',        1250, 'Financial year dates and accounting periods.');
    s(9,  'REGIONAL',      'Configure regional preferences',  1340, 'Date, time and number formats.');
    s(10, 'BUSINESS',      'Complete business setup',         1330, 'Document numbering, tax codes or departments.');
    s(11, 'DASHBOARD',     'Open the Configuration Dashboard',1000, 'Finish the wizard and explore all settings.');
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
      when 1 then select count(*) into l_n from saas_onboarding where tenant_id = l_t and current_step > 1;
      when 2 then select count(*) into l_n from saas_tenants
                   where tenant_id = l_t and contact_email is not null and industry_code is not null
                     and (address_line1 is not null or city_name is not null);
      when 3 then select count(*) into l_n from saas_companies
                   where tenant_id = l_t and status = 'ACTIVE' and legal_name is not null and base_currency is not null
                     and (registration_no is not null or address_line1 is not null);
      when 4 then select count(*) into l_n from saas_branches where tenant_id = l_t and status = 'ACTIVE' and address_line1 is not null;
      when 5 then select count(*) into l_n from saas_tenants where tenant_id = l_t and country_code is not null and language_code is not null;
      when 6 then select count(*) into l_n from cfg_company_currencies where tenant_id = l_t and status = 'ACTIVE';
      when 7 then select count(*) into l_n from cfg_regional_preferences where tenant_id = l_t and time_zone is not null;
      when 8 then select count(*) into l_n from cfg_financial_years where tenant_id = l_t;
      when 9 then select count(*) into l_n from cfg_regional_preferences where tenant_id = l_t and date_format is not null and number_format is not null;
      when 10 then select count(*) into l_n from (select 1 from cfg_document_sequences where tenant_id = l_t
                                                   union all select 1 from cfg_tax_codes where tenant_id = l_t
                                                   union all select 1 from saas_departments where tenant_id = l_t);
      when 11 then select count(*) into l_n from saas_onboarding where tenant_id = l_t and status = 'COMPLETED';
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

  procedure advance(p_to_step in pls_integer) is
  begin
    update saas_onboarding set current_step = greatest(current_step, least(p_to_step, c_steps))
     where tenant_id = saas_ctx.tenant_id;
  end advance;

  procedure dismiss is
  begin
    update saas_onboarding set status = 'DISMISSED' where tenant_id = saas_ctx.tenant_id and status = 'IN_PROGRESS';
  end dismiss;

  procedure complete_if_done is
    l_done pls_integer := 0;
    l_next pls_integer;
  begin
    for i in 1 .. c_steps - 1 loop
      if step_done(i) = 'Y' then l_done := l_done + 1; end if;
    end loop;
    if l_done = c_steps - 1 then
      update saas_onboarding set status = 'COMPLETED', completed_at = saas_util.utc_now, current_step = c_steps
       where tenant_id = saas_ctx.tenant_id and status <> 'COMPLETED';
      saas_ctx.begin_system;
      update saas_tenants set onboarding_completed_at = nvl(onboarding_completed_at, saas_util.utc_now)
       where tenant_id = saas_ctx.tenant_id;
      saas_ctx.end_system;
    else
      l_next := nvl(next_step, c_steps);   -- evaluated before the update (next_step reads SAAS_ONBOARDING)
      update saas_onboarding set current_step = l_next
       where tenant_id = saas_ctx.tenant_id and status = 'IN_PROGRESS';
    end if;
  exception when others then
    saas_ctx.end_system;
    raise;
  end complete_if_done;

end saas_onboard;
/
