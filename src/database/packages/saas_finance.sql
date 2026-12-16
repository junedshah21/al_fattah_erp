create or replace package saas_finance authid definer as
  /* Financial-year and accounting-period governance (configuration only; no postings in Phase 01). */
  procedure assert_fy_no_overlap(p_fy_id in number);
  procedure on_period_status_change(p_period_id in number, p_tenant_id in number, p_company_id in number,
                                    p_old in varchar2, p_new in varchar2);
  function  generate_periods(p_fy_id in number) return pls_integer;     -- monthly periods; returns count created
  function  current_period_label(p_company_id in number default null) return varchar2;
  procedure assert_period_open(p_company_id in number, p_date in date);
end saas_finance;
/
create or replace package body saas_finance as

  procedure assert_fy_no_overlap(p_fy_id in number) is
    l_fy  cfg_financial_years%rowtype;
    l_cnt pls_integer;
  begin
    select * into l_fy from cfg_financial_years where fy_id = p_fy_id;
    if l_fy.end_date <= l_fy.start_date then saas_util.raise_error('FIN-001'); end if;
    if months_between(l_fy.end_date + 1, l_fy.start_date) > 24 then saas_util.raise_error('FIN-002'); end if;
    select count(*) into l_cnt
      from cfg_financial_years f
     where f.tenant_id = l_fy.tenant_id and f.company_id = l_fy.company_id and f.fy_id <> l_fy.fy_id
       and f.start_date <= l_fy.end_date and f.end_date >= l_fy.start_date;
    if l_cnt > 0 then saas_util.raise_error('FIN-003'); end if;
  exception when no_data_found then
    null;   -- deleted in the same statement
  end assert_fy_no_overlap;

  procedure on_period_status_change(p_period_id in number, p_tenant_id in number, p_company_id in number,
                                    p_old in varchar2, p_new in varchar2) is
  begin
    if p_old = 'LOCKED' and p_new <> 'LOCKED' and not saas_authz.can('FIN.PERIOD', 'ADMIN') then
      saas_util.raise_error('FIN-004');
    end if;
    if p_new in ('CLOSED', 'LOCKED') and not saas_ctx.is_system and not saas_authz.can('FIN.PERIOD', 'APPROVE') then
      saas_util.raise_error('SEC-003');
    end if;
    -- runs inside the caller's transaction (not autonomous): the history row has a foreign key to the
    -- period, which may itself be uncommitted; tenant/company are passed in to avoid re-reading the mutating row
    insert into cfg_period_close_history (tenant_id, company_id, period_id, from_status, to_status, changed_by, changed_at)
    values (p_tenant_id, p_company_id, p_period_id, p_old, p_new, saas_ctx.app_user, saas_util.utc_now);
  end on_period_status_change;

  function generate_periods(p_fy_id in number) return pls_integer is
    l_fy cfg_financial_years%rowtype;
    l_start date;
    l_end date;
    l_n pls_integer := 0;
    l_cnt pls_integer;
  begin
    select * into l_fy from cfg_financial_years where fy_id = p_fy_id;
    select count(*) into l_cnt from cfg_accounting_periods where fy_id = p_fy_id;
    if l_cnt > 0 then saas_util.raise_error('FIN-005'); end if;
    l_start := l_fy.start_date;
    while l_start <= l_fy.end_date loop
      l_n := l_n + 1;
      l_end := least(add_months(l_start, 1) - 1, l_fy.end_date);
      insert into cfg_accounting_periods (tenant_id, company_id, fy_id, period_no, period_name, start_date, end_date, status)
      values (l_fy.tenant_id, l_fy.company_id, p_fy_id, l_n, to_char(l_start, 'Mon YYYY', 'NLS_DATE_LANGUAGE=ENGLISH'),
              l_start, l_end, 'OPEN');
      l_start := l_end + 1;
    end loop;
    return l_n;
  end generate_periods;

  function current_period_label(p_company_id in number default null) return varchar2 is
    l_label varchar2(200);
    l_company number := coalesce(p_company_id, saas_ctx.company_id);
  begin
    select f.fy_code || ' · ' || p.period_name || ' (' || initcap(p.status) || ')' into l_label
      from cfg_accounting_periods p join cfg_financial_years f on f.fy_id = p.fy_id
     where p.tenant_id = saas_ctx.tenant_id and p.company_id = l_company
       and trunc(sys_extract_utc(systimestamp)) between p.start_date and p.end_date
       and rownum = 1;
    return l_label;
  exception when no_data_found then
    return null;
  end current_period_label;

  procedure assert_period_open(p_company_id in number, p_date in date) is
    l_status varchar2(20);
  begin
    select p.status into l_status from cfg_accounting_periods p
     where p.tenant_id = saas_ctx.tenant_id and p.company_id = p_company_id and trunc(p_date) between p.start_date and p.end_date
       and rownum = 1;
    if l_status <> 'OPEN' then saas_util.raise_error('FIN-006'); end if;
  exception when no_data_found then
    saas_util.raise_error('FIN-007');
  end assert_period_open;

end saas_finance;
/
