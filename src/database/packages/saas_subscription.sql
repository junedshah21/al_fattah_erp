create or replace package saas_subscription authid definer as
  /* Plans, limits, entitlement and concurrency-safe limit enforcement.
     Prices and limits are read from versioned tables; nothing is hard-coded. */
  function current_subscription_id(p_tenant_id in number) return number;
  function current_plan_code(p_tenant_id in number) return varchar2;
  function limit_value(p_tenant_id in number, p_limit_code in varchar2) return number;   -- null = unlimited
  function usage_value(p_tenant_id in number, p_limit_code in varchar2) return number;
  function is_writable(p_tenant_id in number) return varchar2;
  function days_remaining(p_tenant_id in number) return number;
  function has_feature(p_tenant_id in number, p_feature_code in varchar2) return varchar2;

  procedure lock_tenant(p_tenant_id in number);
  procedure assert_limit(p_tenant_id in number, p_limit_code in varchar2, p_pending in number default 0);
  procedure assert_module_entitled(p_tenant_id in number, p_module_code in varchar2);

  function create_subscription(p_tenant_id in number, p_plan_code in varchar2, p_billing_period in varchar2 default 'NONE',
                               p_source in varchar2 default 'SIGNUP') return number;
  procedure change_plan(p_tenant_id in number, p_plan_code in varchar2, p_billing_period in varchar2 default 'MONTHLY');
  procedure downgrade_to_free(p_tenant_id in number);
  function downgrade_blockers(p_tenant_id in number, p_plan_code in varchar2 default 'FREE') return varchar2;

  -- metered usage (future modules call these inside their own transactions)
  procedure record_transactions(p_tenant_id in number, p_count in number default 1);
  procedure record_storage(p_tenant_id in number, p_bytes in number);
  procedure assert_can_add(p_tenant_id in number, p_limit_code in varchar2, p_count in number default 1);
end saas_subscription;
/
create or replace package body saas_subscription as

  function current_row(p_tenant_id in number) return saas_subscriptions%rowtype is
    l_row saas_subscriptions%rowtype;
  begin
    select * into l_row from saas_subscriptions where tenant_id = p_tenant_id and is_current = 'Y';
    return l_row;
  exception when no_data_found then
    return null;
  end current_row;

  function current_subscription_id(p_tenant_id in number) return number is
  begin
    return current_row(p_tenant_id).subscription_id;
  end current_subscription_id;

  function current_plan_code(p_tenant_id in number) return varchar2 is
    l_code saas_plans.plan_code%type;
  begin
    select p.plan_code into l_code
      from saas_subscriptions s join saas_plans p on p.plan_id = s.plan_id
     where s.tenant_id = p_tenant_id and s.is_current = 'Y';
    return l_code;
  exception when no_data_found then
    return null;
  end current_plan_code;

  function limit_value(p_tenant_id in number, p_limit_code in varchar2) return number is
    l_val number;
    l_found boolean := false;
  begin
    for r in (select pl.limit_value
                from saas_subscriptions s
                join saas_plan_limits pl on pl.plan_id = s.plan_id and pl.version_no = s.limits_version
               where s.tenant_id = p_tenant_id and s.is_current = 'Y' and pl.limit_code = p_limit_code) loop
      l_val := r.limit_value; l_found := true;
    end loop;
    if not l_found then return 0; end if;   -- no subscription / no limit row: nothing allowed
    return l_val;                           -- null limit value = unlimited (custom/enterprise)
  end limit_value;

  function usage_value(p_tenant_id in number, p_limit_code in varchar2) return number is
    l_val number;
  begin
    case p_limit_code
      when 'COMPANIES' then select count(*) into l_val from saas_companies where tenant_id = p_tenant_id and status = 'ACTIVE';
      when 'BRANCHES' then select count(*) into l_val from saas_branches where tenant_id = p_tenant_id and status = 'ACTIVE';
      when 'USERS' then select count(*) into l_val from saas_tenant_users where tenant_id = p_tenant_id and status = 'ACTIVE';
      when 'MONTHLY_TXN' then
        select nvl(max(used_value), 0) into l_val from saas_usage
         where tenant_id = p_tenant_id and metric_code = 'TXN' and period_key = to_char(sys_extract_utc(systimestamp), 'YYYY-MM');
      when 'LIFETIME_TXN' then
        select nvl(max(used_value), 0) into l_val from saas_usage where tenant_id = p_tenant_id and metric_code = 'TXN' and period_key = 'LIFETIME';
      when 'STORAGE_MB' then
        select round(nvl(sum(file_size), 0) / 1048576, 2) into l_val from saas_attachments where tenant_id = p_tenant_id and status = 'ACTIVE';
      else  -- PRODUCTS / CUSTOMERS / SUPPLIERS: counters maintained by their (future) modules
        select nvl(max(used_value), 0) into l_val from saas_usage where tenant_id = p_tenant_id and metric_code = p_limit_code and period_key = 'CURRENT';
    end case;
    return l_val;
  end usage_value;

  function is_writable(p_tenant_id in number) return varchar2 is
    l_row    saas_subscriptions%rowtype := current_row(p_tenant_id);
    l_status saas_tenants.status%type;
  begin
    select status into l_status from saas_tenants where tenant_id = p_tenant_id;
    if l_status <> 'ACTIVE' then return 'N'; end if;
    if l_row.subscription_id is null then return 'N'; end if;
    if l_row.status in ('ACTIVE') then return 'Y'; end if;
    if l_row.status = 'TRIAL' and (l_row.end_date is null or l_row.end_date >= trunc(sys_extract_utc(systimestamp))) then
      return 'Y';
    end if;
    return 'N';
  exception when no_data_found then
    return 'N';
  end is_writable;

  function days_remaining(p_tenant_id in number) return number is
    l_row saas_subscriptions%rowtype := current_row(p_tenant_id);
  begin
    if l_row.end_date is null then return null; end if;
    return greatest(l_row.end_date - trunc(sys_extract_utc(systimestamp)), 0);
  end days_remaining;

  function has_feature(p_tenant_id in number, p_feature_code in varchar2) return varchar2 is
    l_cnt pls_integer;
  begin
    select count(*) into l_cnt
      from saas_subscriptions s
      join saas_plan_features pf on pf.plan_id = s.plan_id and pf.included = 'Y'
      join saas_features f on f.feature_code = pf.feature_code and f.release_status = 'RELEASED'
     where s.tenant_id = p_tenant_id and s.is_current = 'Y' and pf.feature_code = p_feature_code
       and s.status in ('ACTIVE', 'TRIAL', 'READ_ONLY');
    return case when l_cnt > 0 then 'Y' else 'N' end;
  end has_feature;

  procedure lock_tenant(p_tenant_id in number) is
    l_id number;
  begin
    -- Serializes limit checks per tenant: concurrent inserts wait here, then count committed rows.
    select subscription_id into l_id from saas_subscriptions
     where tenant_id = p_tenant_id and is_current = 'Y' for update;
  exception when no_data_found then
    null;   -- tenant being provisioned: subscription row is created in the same transaction
  end lock_tenant;

  procedure assert_limit(p_tenant_id in number, p_limit_code in varchar2, p_pending in number default 0) is
    l_limit number := limit_value(p_tenant_id, p_limit_code);
    l_used  number;
  begin
    if l_limit is null then return; end if;   -- unlimited
    l_used := usage_value(p_tenant_id, p_limit_code) + nvl(p_pending, 0);
    if l_used > l_limit then
      saas_util.raise_error('SUB-001', initcap(replace(p_limit_code, '_', ' ')), to_char(l_limit));
    end if;
  end assert_limit;

  procedure assert_module_entitled(p_tenant_id in number, p_module_code in varchar2) is
    l_release saas_modules.release_status%type;
    l_feature saas_modules.required_feature%type;
  begin
    select release_status, required_feature into l_release, l_feature from saas_modules where module_code = p_module_code;
    if l_release <> 'RELEASED' or (l_feature is not null and has_feature(p_tenant_id, l_feature) <> 'Y') then
      saas_util.raise_error('VAL-007', p_module_code);
    end if;
  exception when no_data_found then
    saas_util.raise_error('VAL-007', p_module_code);
  end assert_module_entitled;

  function active_price(p_plan_id in number, p_period in varchar2) return saas_plan_prices%rowtype is
    l_row saas_plan_prices%rowtype;
  begin
    select * into l_row from (
      select * from saas_plan_prices
       where plan_id = p_plan_id and billing_period = p_period and status = 'ACTIVE'
         and effective_from <= trunc(sysdate) and (effective_to is null or effective_to >= trunc(sysdate))
       order by version_no desc)
     where rownum = 1;
    return l_row;
  exception when no_data_found then
    return null;
  end active_price;

  function create_subscription(p_tenant_id in number, p_plan_code in varchar2, p_billing_period in varchar2 default 'NONE',
                               p_source in varchar2 default 'SIGNUP') return number is
    l_plan   saas_plans%rowtype;
    l_price  saas_plan_prices%rowtype;
    l_ver    number;
    l_id     number;
    l_today  date := trunc(sys_extract_utc(systimestamp));
  begin
    -- This low-level writer is only used by trusted provisioning and guarded plan transitions.
    if not saas_ctx.is_system then
      raise_application_error(-20001,'Subscription creation requires trusted system context.');
    end if;
    select * into l_plan from saas_plans where plan_code = p_plan_code and status = 'ACTIVE';
    if l_plan.plan_type in ('PAID','CUSTOM')
       and nvl(saas_util.setting('LIVE_PAYMENTS_ENABLED','N'),'N') <> 'Y' then
      raise_application_error(-20001,'Commercial plan activation is disabled.');
    end if;
    lock_tenant(p_tenant_id);
    if p_source='SIGNUP' then
      declare l_existing number; begin
        select count(*) into l_existing from saas_subscriptions where tenant_id=p_tenant_id;
        if l_existing<>0 then raise_application_error(-20001,'Workspace already has a subscription.'); end if;
      end;
    end if;
    l_price := active_price(l_plan.plan_id, p_billing_period);
    if l_plan.plan_type='PAID' and l_price.price_id is null then
      raise_application_error(-20001,'No active price for this billing period.');
    end if;
    select nvl(max(version_no), 1) into l_ver from saas_plan_limits where plan_id = l_plan.plan_id;
    update saas_subscriptions set is_current = 'N', status = case when status in ('ACTIVE', 'TRIAL', 'READ_ONLY') then 'SUPERSEDED' else status end
     where tenant_id = p_tenant_id and is_current = 'Y';
    insert into saas_subscriptions (tenant_id, plan_id, price_id, limits_version, billing_period, start_date, end_date,
                                    grace_end_date, is_current, status, source)
    values (p_tenant_id, l_plan.plan_id, l_price.price_id, l_ver, p_billing_period, l_today,
            case when l_plan.plan_type = 'TRIAL' then l_today + l_plan.trial_days end,
            case when l_plan.plan_type = 'TRIAL' then l_today + l_plan.trial_days
                      + saas_util.setting_num('TRIAL_READ_ONLY_GRACE_DAYS', 7) end,
            'Y', case when l_plan.plan_type = 'TRIAL' then 'TRIAL' else 'ACTIVE' end, p_source)
    returning subscription_id into l_id;
    return l_id;
  exception when no_data_found then
    saas_util.raise_error('SUB-002', p_plan_code);
  end create_subscription;

  function downgrade_blockers(p_tenant_id in number, p_plan_code in varchar2 default 'FREE') return varchar2 is
    l_out varchar2(4000);
    l_plan_id number;
    l_ver number;
  begin
    select plan_id into l_plan_id from saas_plans where plan_code = p_plan_code;
    select nvl(max(version_no), 1) into l_ver from saas_plan_limits where plan_id = l_plan_id;
    for r in (select limit_code, limit_value from saas_plan_limits
               where plan_id = l_plan_id and version_no = l_ver and limit_value is not null
                 and limit_code in ('COMPANIES', 'BRANCHES', 'USERS', 'PRODUCTS', 'CUSTOMERS', 'SUPPLIERS', 'STORAGE_MB', 'MONTHLY_TXN', 'LIFETIME_TXN')) loop
      if usage_value(p_tenant_id, r.limit_code) > r.limit_value then
        l_out := l_out || case when l_out is not null then '; ' end || initcap(replace(r.limit_code, '_', ' ')) || ': '
                 || usage_value(p_tenant_id, r.limit_code) || ' used, ' || r.limit_value || ' allowed';
      end if;
    end loop;
    return l_out;
  end downgrade_blockers;

  procedure change_plan(p_tenant_id in number, p_plan_code in varchar2, p_billing_period in varchar2 default 'MONTHLY') is
    l_id number;
    l_blockers varchar2(4000);
    l_type saas_plans.plan_type%type;
    l_system boolean := false;
  begin
    saas_authz.assert_platform('BILLING');
    select plan_type into l_type from saas_plans where plan_code = p_plan_code and status='ACTIVE';
    if l_type='TRIAL' then raise_application_error(-20001,'Trials are assigned only during eligible registration.'); end if;
    if l_type in ('PAID','CUSTOM') and nvl(saas_util.setting('LIVE_PAYMENTS_ENABLED','N'),'N')<>'Y' then
      raise_application_error(-20001,'Commercial plan activation is disabled.');
    end if;
    lock_tenant(p_tenant_id);
    l_blockers := downgrade_blockers(p_tenant_id, p_plan_code);
    if l_blockers is not null then saas_util.raise_error('SUB-003', l_blockers); end if;
    saas_ctx.begin_system; l_system:=true;
    l_id := create_subscription(p_tenant_id, p_plan_code, case when l_type = 'PAID' then p_billing_period else 'NONE' end, 'ADMIN');
    update saas_tenants set status = 'ACTIVE', suspended_at = null where tenant_id = p_tenant_id and status in ('READ_ONLY', 'SUSPENDED');
    update saas_trial_history set status = 'CONVERTED', converted_at = sys_extract_utc(systimestamp), converted_plan_code = p_plan_code
     where tenant_id = p_tenant_id and status in ('ACTIVE', 'EXPIRED') and l_type in ('PAID', 'CUSTOM');
    saas_ctx.end_system; l_system:=false;
  exception when others then
    if l_system then saas_ctx.end_system; end if;
    raise;
  end change_plan;

  procedure downgrade_to_free(p_tenant_id in number) is
    l_blockers varchar2(4000);
    l_id number;
    l_system boolean := false;
    l_status saas_tenants.status%type;
    l_pending number;
    l_current saas_subscriptions%rowtype;
  begin
    if p_tenant_id is null or saas_ctx.user_id is null or saas_ctx.tenant_id is null
       or p_tenant_id<>saas_ctx.tenant_id or nvl(saas_authz.is_owner,'N')<>'Y' then
      raise_application_error(-20001,'Only the current workspace owner can request a free downgrade.');
    end if;
    lock_tenant(p_tenant_id);
    select status into l_status from saas_tenants where tenant_id=p_tenant_id;
    if l_status not in ('ACTIVE','READ_ONLY') then
      raise_application_error(-20001,'This workspace is not eligible for a self-service downgrade.');
    end if;
    if current_plan_code(p_tenant_id)='FREE' then return; end if;
    l_current:=current_row(p_tenant_id);
    if current_plan_code(p_tenant_id)<>'TRIAL' or l_current.subscription_id is null
       or (l_current.grace_end_date is not null and l_current.grace_end_date<trunc(sys_extract_utc(systimestamp))) then
      raise_application_error(-20001,'Self-service downgrade is limited to eligible trial workspaces within the grace period.');
    end if;
    select count(*) into l_pending from saas_deletion_queue
     where tenant_id=p_tenant_id and status not in ('CANCELLED','COMPLETED');
    if l_pending>0 then raise_application_error(-20001,'Contact support to review pending retention actions before changing plans.'); end if;
    l_blockers := downgrade_blockers(p_tenant_id, 'FREE');
    if l_blockers is not null then saas_util.raise_error('SUB-003', l_blockers); end if;
    saas_ctx.begin_system; l_system:=true;
    l_id := create_subscription(p_tenant_id, 'FREE', 'NONE', 'DOWNGRADE');
    update saas_tenants set status = 'ACTIVE' where tenant_id = p_tenant_id and status = 'READ_ONLY';
    update saas_trial_history set status = 'DOWNGRADED' where tenant_id = p_tenant_id and status in ('ACTIVE', 'EXPIRED');
    saas_ctx.end_system; l_system:=false;
  exception when others then
    if l_system then saas_ctx.end_system; end if;
    raise;
  end downgrade_to_free;

  procedure bump(p_tenant_id in number, p_metric in varchar2, p_period in varchar2, p_delta in number) is
  begin
    merge into saas_usage u
    using (select p_tenant_id tenant_id, p_metric metric_code, p_period period_key from dual) s
       on (u.tenant_id = s.tenant_id and u.metric_code = s.metric_code and u.period_key = s.period_key)
     when matched then update set u.used_value = u.used_value + p_delta, u.updated_at = sys_extract_utc(systimestamp)
     when not matched then insert (tenant_id, metric_code, period_key, used_value, updated_at)
          values (s.tenant_id, s.metric_code, s.period_key, p_delta, sys_extract_utc(systimestamp));
  end bump;

  procedure record_transactions(p_tenant_id in number, p_count in number default 1) is
  begin
    lock_tenant(p_tenant_id);
    assert_limit(p_tenant_id, 'MONTHLY_TXN', p_count);
    assert_limit(p_tenant_id, 'LIFETIME_TXN', p_count);
    bump(p_tenant_id, 'TXN', to_char(sys_extract_utc(systimestamp), 'YYYY-MM'), p_count);
    bump(p_tenant_id, 'TXN', 'LIFETIME', p_count);
  end record_transactions;

  procedure record_storage(p_tenant_id in number, p_bytes in number) is
  begin
    lock_tenant(p_tenant_id);
    assert_limit(p_tenant_id, 'STORAGE_MB', round(p_bytes / 1048576, 2));
  end record_storage;

  procedure assert_can_add(p_tenant_id in number, p_limit_code in varchar2, p_count in number default 1) is
  begin
    lock_tenant(p_tenant_id);
    assert_limit(p_tenant_id, p_limit_code, p_count);
  end assert_can_add;

end saas_subscription;
/
