create or replace package saas_lifecycle authid definer as
  /* Trial-expiry and Free-plan inactivity policies driven by SAAS_RETENTION_POLICY steps
     (day offsets are data, not code). Every step runs at most once per tenant per cycle
     (SAAS_POLICY_EXECUTIONS unique cycle key).
     Deletion is a separate, guarded pipeline:
        DELETION_ELIGIBLE step -> SAAS_DELETION_QUEUE (PENDING_REVIEW)
        dry_run      -> row counts per table (no changes)
        approve      -> platform SUPER_ADMIN
        execute      -> refused unless setting DESTRUCTIVE_JOBS_ENABLED = Y, tenant has no legal hold,
                        the request is approved and the dry run is less than 24 hours old.
     As shipped, DESTRUCTIVE_JOBS_ENABLED = N and the execute job is DISABLED. */
  function  run_policies(p_as_of in date default null, p_dry_run in boolean default false) return pls_integer;
  procedure touch_activity(p_tenant_id in number default null);
  function  dry_run(p_deletion_id in number) return clob;
  procedure approve_deletion(p_deletion_id in number);
  procedure cancel_deletion(p_deletion_id in number, p_reason in varchar2);
  procedure execute_deletion(p_deletion_id in number);
  procedure reactivate(p_tenant_id in number);
end saas_lifecycle;
/
create or replace package body saas_lifecycle as

  type t_names is table of varchar2(128);

  function tenant_tables return t_names is
    l_names t_names;
  begin
    -- every tenant-owned table, children before parents (FK depth descending)
    select table_name bulk collect into l_names
      from (select c.table_name,
                   max(level) lvl
              from (select uc.table_name, pk.table_name parent_table
                      from user_constraints uc
                      join user_constraints pk on pk.constraint_name = uc.r_constraint_name
                     where uc.constraint_type = 'R') c
             start with c.parent_table = 'SAAS_TENANTS'
            connect by nocycle prior c.table_name = c.parent_table
             group by c.table_name)
     where table_name not in ('SAAS_TENANTS', 'SAAS_DELETION_QUEUE', 'SAAS_DELETION_HISTORY', 'SAAS_TRIAL_HISTORY')
     order by lvl desc, table_name;
    return l_names;
  end tenant_tables;

  procedure notify_owner(p_tenant_id in number, p_template in varchar2, p_cycle in varchar2, p_days_left in number, p_step_id in number) is
    l_email  varchar2(320);
    l_name   varchar2(200);
    l_org    varchar2(200);
    l_lang   varchar2(20);
    l_params json_object_t := json_object_t();
    l_id     number;
  begin
    select u.email, u.full_name, t.org_name, nvl(u.language_code, 'en') into l_email, l_name, l_org, l_lang
      from saas_tenants t join saas_users u on u.user_id = t.owner_user_id
     where t.tenant_id = p_tenant_id;
    l_params.put('USER_NAME', l_name);
    l_params.put('ORG_NAME', l_org);
    l_params.put('DAYS_LEFT', to_char(greatest(p_days_left, 0)));
    l_id := saas_email.enqueue(p_template, l_email, l_params, l_lang, p_tenant_id, null, 'LC-' || p_tenant_id || '-' || p_cycle || '-' || p_step_id);
    insert into saas_notifications (tenant_id, user_id, category, severity, title, body, created_at)
    select p_tenant_id, t.owner_user_id, 'SUBSCRIPTION', case when p_days_left <= 7 then 'DANGER' else 'WARNING' end,
           tpl.subject, null, saas_util.utc_now
      from saas_tenants t
      cross join (select max(subject) keep (dense_rank last order by version_no) subject
                    from saas_email_templates where template_code = p_template and language_code = 'en' and status = 'ACTIVE') tpl
     where t.tenant_id = p_tenant_id;
  exception when no_data_found then
    null;   -- tenant without an owner account: nothing to notify
  end notify_owner;

  function apply_step(p_tenant_id in number, p_step in saas_retention_policy%rowtype, p_cycle in varchar2,
                      p_days_left in number, p_dry_run in boolean) return boolean is
    l_cnt pls_integer;
  begin
    if p_dry_run then   -- report what would run; change nothing
      select count(*) into l_cnt from saas_policy_executions
       where tenant_id = p_tenant_id and policy_step_id = p_step.policy_step_id and cycle_key = p_cycle;
      return l_cnt = 0;
    end if;
    begin
      insert into saas_policy_executions (tenant_id, policy_step_id, cycle_key, executed_at, result)
      values (p_tenant_id, p_step.policy_step_id, p_cycle, saas_util.utc_now, 'APPLIED');
    exception when dup_val_on_index then
      return false;   -- already applied for this cycle
    end;
    case p_step.action_code
      when 'EMAIL' then null;
      when 'DELETION_WARNING' then null;
      when 'FINAL_WARNING' then null;
      when 'EXPIRE_TRIAL' then
        update saas_subscriptions set status = 'READ_ONLY'
         where tenant_id = p_tenant_id and is_current = 'Y' and status = 'TRIAL';
        update saas_tenants set status = 'READ_ONLY' where tenant_id = p_tenant_id and status = 'ACTIVE';
        saas_trial.mark_status(p_tenant_id, 'EXPIRED');
      when 'READ_ONLY' then
        update saas_tenants set status = 'READ_ONLY' where tenant_id = p_tenant_id and status = 'ACTIVE';
      when 'SUSPEND' then
        update saas_tenants set status = 'SUSPENDED', suspended_at = saas_util.utc_now
         where tenant_id = p_tenant_id and status in ('ACTIVE', 'READ_ONLY');
      when 'DELETION_ELIGIBLE' then
        insert into saas_deletion_queue (tenant_id, tenant_ref, reason_code, eligible_at, status)
        select p_tenant_id, t.workspace_slug,
               case p_step.policy_code when 'TRIAL_EXPIRY' then 'TRIAL_EXPIRED' else 'FREE_INACTIVE' end,
               saas_util.utc_now,
               case when t.legal_hold = 'Y' then 'BLOCKED' else 'PENDING_REVIEW' end
          from saas_tenants t
         where t.tenant_id = p_tenant_id
           and not exists (select 1 from saas_deletion_queue q
                            where q.tenant_id = p_tenant_id and q.status not in ('CANCELLED', 'COMPLETED'));
        update saas_tenants set status = 'PENDING_DELETION' where tenant_id = p_tenant_id and legal_hold = 'N';
    end case;
    if p_step.template_code is not null then
      notify_owner(p_tenant_id, p_step.template_code, p_cycle, p_days_left, p_step.policy_step_id);
    end if;
    return true;
  end apply_step;

  function run_policies(p_as_of in date default null, p_dry_run in boolean default false) return pls_integer is
    l_today date := coalesce(p_as_of, trunc(sys_extract_utc(systimestamp)));
    l_n pls_integer := 0;
    l_system boolean := false;
  begin
    if saas_ctx.apex_session_id is not null or saas_ctx.user_id is not null then
      raise_application_error(-20001,'Lifecycle policy execution is restricted to the database scheduler.');
    end if;
    saas_ctx.begin_system; l_system:=true;
    -- trial expiry: anchored on the trial subscription start date
    for t in (select s.tenant_id, s.start_date, s.end_date, s.subscription_id
                from saas_subscriptions s join saas_tenants tn on tn.tenant_id = s.tenant_id
               where s.is_current = 'Y' and s.status in ('TRIAL', 'READ_ONLY')
                 and s.plan_id = (select plan_id from saas_plans where plan_code = 'TRIAL')
                 and tn.status not in ('DELETED')) loop
      for st in (select * from saas_retention_policy
                  where policy_code = 'TRIAL_EXPIRY' and status = 'ACTIVE'
                    and t.start_date + day_offset <= l_today
                  order by day_offset) loop
        if apply_step(t.tenant_id, st, 'TRIAL-' || t.subscription_id, t.end_date - l_today, p_dry_run) then
          l_n := l_n + 1;
        end if;
      end loop;
    end loop;
    -- free-plan inactivity: anchored on the last recorded activity, so any activity restarts the cycle
    for t in (select tn.tenant_id, trunc(nvl(tn.last_activity_at, tn.created_at)) last_act
                from saas_tenants tn
                join saas_subscriptions s on s.tenant_id = tn.tenant_id and s.is_current = 'Y'
                join saas_plans p on p.plan_id = s.plan_id and p.plan_code = 'FREE'
               where tn.status in ('ACTIVE', 'SUSPENDED')) loop
      for st in (select * from saas_retention_policy
                  where policy_code = 'FREE_INACTIVITY' and status = 'ACTIVE'
                    and t.last_act + day_offset <= l_today
                  order by day_offset) loop
        if apply_step(t.tenant_id, st, 'FREE-' || to_char(t.last_act, 'YYYYMMDD'),
                      t.last_act + 60 - l_today, p_dry_run) then
          l_n := l_n + 1;
        end if;
      end loop;
    end loop;
    saas_ctx.end_system; l_system:=false;
    return l_n;
  exception when others then
    if l_system then saas_ctx.end_system; end if;
    raise;
  end run_policies;

  procedure touch_activity(p_tenant_id in number default null) is
    l_tenant number := coalesce(p_tenant_id, saas_ctx.tenant_id);
  begin
    if l_tenant is null then return; end if;
    update saas_tenants set last_activity_at = saas_util.utc_now
     where tenant_id = l_tenant and (last_activity_at is null or last_activity_at < saas_util.utc_now - interval '1' hour);
  end touch_activity;

  function dry_run(p_deletion_id in number) return clob is
    l_q   saas_deletion_queue%rowtype;
    l_out json_object_t := json_object_t();
    l_cnt number;
    l_tables t_names := tenant_tables;
    l_report clob;
  begin
    saas_authz.assert_platform('SUPPORT');
    select * into l_q from saas_deletion_queue where deletion_id = p_deletion_id for update;
    for i in 1 .. l_tables.count loop
      execute immediate 'select count(*) from ' || dbms_assert.simple_sql_name(l_tables(i)) || ' where tenant_id = :t'
        into l_cnt using l_q.tenant_id;
      if l_cnt > 0 then l_out.put(lower(l_tables(i)), l_cnt); end if;
    end loop;
    l_out.put('tenant_ref', l_q.tenant_ref);
    l_out.put('generated_at_utc', to_char(saas_util.utc_now, 'YYYY-MM-DD"T"HH24:MI:SS"Z"'));
    l_out.put('destructive_jobs_enabled', saas_util.setting('DESTRUCTIVE_JOBS_ENABLED', 'N'));
    l_report := l_out.to_clob;
    saas_ctx.begin_system;
    update saas_deletion_queue
       set dry_run_report = l_report, dry_run_at = saas_util.utc_now,
           status = case when status in ('PENDING_REVIEW', 'DRY_RUN_DONE') then 'DRY_RUN_DONE' else status end
     where deletion_id = p_deletion_id;
    saas_ctx.end_system;
    return l_report;
  exception when others then
    saas_ctx.end_system;
    raise;
  end dry_run;

  procedure approve_deletion(p_deletion_id in number) is
    l_q saas_deletion_queue%rowtype;
    l_hold varchar2(1);
  begin
    saas_authz.assert_platform('SUPER_ADMIN');
    select * into l_q from saas_deletion_queue where deletion_id = p_deletion_id for update;
    select legal_hold into l_hold from saas_tenants where tenant_id = l_q.tenant_id;
    if l_q.status <> 'DRY_RUN_DONE' then saas_util.raise_error('DEL-001'); end if;
    if l_hold = 'Y' then saas_util.raise_error('DEL-002'); end if;
    saas_ctx.begin_system;
    update saas_deletion_queue set status = 'APPROVED', approved_by = saas_ctx.app_user, approved_at = saas_util.utc_now
     where deletion_id = p_deletion_id;
    saas_ctx.end_system;
    saas_audit.security_event('DELETION_APPROVED', 'HIGH', 'Deletion approved for ' || l_q.tenant_ref, l_q.tenant_id);
  exception when others then
    saas_ctx.end_system;
    raise;
  end approve_deletion;

  procedure cancel_deletion(p_deletion_id in number, p_reason in varchar2) is
  begin
    saas_authz.assert_platform('SUPPORT');
    saas_ctx.begin_system;
    update saas_deletion_queue set status = 'CANCELLED', blocked_reason = substr(p_reason, 1, 400)
     where deletion_id = p_deletion_id and status in ('PENDING_REVIEW', 'DRY_RUN_DONE', 'APPROVED', 'BLOCKED');
    saas_ctx.end_system;
  exception when others then
    saas_ctx.end_system;
    raise;
  end cancel_deletion;

  procedure execute_deletion(p_deletion_id in number) is
    l_q saas_deletion_queue%rowtype;
    l_hold varchar2(1);
    l_tables t_names;
    l_rows number := 0;
  begin
    if saas_util.setting('DESTRUCTIVE_JOBS_ENABLED', 'N') <> 'Y' then
      saas_util.raise_error('DEL-003');     -- shipped state: permanently refused until separately authorized
    end if;
    saas_authz.assert_platform('SUPER_ADMIN');
    select * into l_q from saas_deletion_queue where deletion_id = p_deletion_id for update;
    -- Lock the tenant as well as the queue entry so a concurrent legal hold
    -- cannot race the destructive path. This does not enable execution.
    if l_q.tenant_id is null or l_q.status <> 'APPROVED'
       or l_q.eligible_at > saas_util.utc_now
       or l_q.dry_run_at is null or l_q.dry_run_at > saas_util.utc_now
       or l_q.dry_run_at < saas_util.utc_now - interval '1' day then
      saas_util.raise_error('DEL-001');
    end if;
    select legal_hold into l_hold from saas_tenants where tenant_id = l_q.tenant_id for update;
    if l_hold = 'Y' then saas_util.raise_error('DEL-002'); end if;
    saas_ctx.begin_system;
    update saas_deletion_queue set status = 'EXECUTING' where deletion_id = p_deletion_id;
    l_tables := tenant_tables;
    for i in 1 .. l_tables.count loop
      execute immediate 'delete from ' || dbms_assert.simple_sql_name(l_tables(i)) || ' where tenant_id = :t' using l_q.tenant_id;
      l_rows := l_rows + sql%rowcount;
    end loop;
    update saas_tenants
       set status = 'DELETED', deleted_at = saas_util.utc_now, logo_blob = null, contact_email = null, contact_phone = null,
           contact_name = null, address_line1 = null, address_line2 = null
     where tenant_id = l_q.tenant_id;
    saas_trial.mark_status(l_q.tenant_id, 'DATA_DELETED');
    insert into saas_deletion_history (deletion_id, tenant_ref, rows_deleted, performed_by, deleted_at)
    values (p_deletion_id, l_q.tenant_ref, l_rows, saas_ctx.app_user, saas_util.utc_now);
    update saas_deletion_queue set status = 'COMPLETED', executed_at = saas_util.utc_now where deletion_id = p_deletion_id;
    saas_ctx.end_system;
  exception when others then
    saas_ctx.end_system;
    raise;
  end execute_deletion;

  procedure reactivate(p_tenant_id in number) is
  begin
    saas_authz.assert_platform('SUPPORT');
    saas_ctx.begin_system;
    update saas_tenants set status = 'ACTIVE', suspended_at = null, last_activity_at = saas_util.utc_now
     where tenant_id = p_tenant_id and status in ('SUSPENDED', 'PENDING_DELETION');
    update saas_deletion_queue set status = 'CANCELLED', blocked_reason = 'Tenant reactivated'
     where tenant_id = p_tenant_id and status in ('PENDING_REVIEW', 'DRY_RUN_DONE', 'APPROVED', 'BLOCKED');
    saas_ctx.end_system;
  exception when others then
    saas_ctx.end_system;
    raise;
  end reactivate;

end saas_lifecycle;
/
