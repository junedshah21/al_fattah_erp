create or replace package saas_jobs authid definer as
  /* DBMS_SCHEDULER integration driven by SAAS_SCHEDULED_TASKS.
     sync_jobs creates/updates one job per task; destructive tasks stay disabled unless the task is
     ENABLED, approved, and setting DESTRUCTIVE_JOBS_ENABLED = Y (also enforced by a check constraint). */
  procedure run_task(p_task_code in varchar2);
  procedure sync_jobs;
  procedure drop_jobs;
  -- task bodies
  procedure task_email_queue;
  procedure task_cleanup;
  procedure task_lifecycle;
  procedure task_lifecycle_dry_run;
  procedure task_deletion_execute;
end saas_jobs;
/
create or replace package body saas_jobs as

  procedure run_task(p_task_code in varchar2) is
    l_task saas_scheduled_tasks%rowtype;
    l_run  number;
    l_err  varchar2(1000);
  begin
    select * into l_task from saas_scheduled_tasks where task_code = p_task_code;
    if l_task.status <> 'ENABLED' then return; end if;
    if l_task.is_destructive = 'Y' and (l_task.approved_at is null or saas_util.setting('DESTRUCTIVE_JOBS_ENABLED', 'N') <> 'Y') then
      saas_audit.security_event('DESTRUCTIVE_TASK_BLOCKED', 'HIGH', 'Task ' || p_task_code || ' blocked');
      return;
    end if;
    insert into saas_task_runs (task_code, started_at, status) values (p_task_code, saas_util.utc_now, 'RUNNING')
    returning run_id into l_run;
    commit;
    begin
      execute immediate 'begin ' || dbms_assert.qualified_sql_name(l_task.program_call) || '; end;';
      update saas_task_runs set status = 'SUCCEEDED', finished_at = saas_util.utc_now where run_id = l_run;
      saas_ctx.begin_system;
      update saas_scheduled_tasks set last_run_at = saas_util.utc_now, last_status = 'SUCCEEDED', failure_count = 0
       where task_code = p_task_code;
      saas_ctx.end_system;
      commit;
    exception when others then
      l_err := substr(sqlerrm, 1, 1000);
      rollback;
      saas_ctx.end_system;
      update saas_task_runs set status = 'FAILED', finished_at = saas_util.utc_now, message = l_err where run_id = l_run;
      saas_ctx.begin_system;
      update saas_scheduled_tasks set last_run_at = saas_util.utc_now, last_status = 'FAILED', failure_count = nvl(failure_count, 0) + 1
       where task_code = p_task_code;
      saas_ctx.end_system;
      commit;
    end;
  end run_task;

  procedure sync_jobs is
    l_exists pls_integer;
    l_enable boolean;
  begin
    for t in (select * from saas_scheduled_tasks) loop
      select count(*) into l_exists from user_scheduler_jobs where job_name = upper(t.job_name);
      if l_exists = 0 then
        dbms_scheduler.create_job(
          job_name        => t.job_name,
          job_type        => 'PLSQL_BLOCK',
          job_action      => 'begin saas_jobs.run_task(''' || replace(t.task_code, '''', '''''') || '''); end;',
          repeat_interval => t.repeat_interval,
          enabled         => false,
          comments        => substr('Al Fattah ERP: ' || t.task_name, 1, 240));
      else
        dbms_scheduler.set_attribute(t.job_name, 'repeat_interval', t.repeat_interval);
      end if;
      l_enable := t.status = 'ENABLED'
                  and (t.is_destructive = 'N'
                       or (t.approved_at is not null and saas_util.setting('DESTRUCTIVE_JOBS_ENABLED', 'N') = 'Y'));
      if l_enable then
        dbms_scheduler.enable(t.job_name);
      else
        dbms_scheduler.disable(t.job_name, force => true);
      end if;
    end loop;
  end sync_jobs;

  procedure drop_jobs is
  begin
    for j in (select job_name from user_scheduler_jobs where job_name like 'AFERP\_%' escape '\') loop
      dbms_scheduler.drop_job(j.job_name, force => true);
    end loop;
  end drop_jobs;

  procedure task_email_queue is
  begin
    saas_email.process_queue(100);
  end task_email_queue;

  procedure task_cleanup is
  begin
    saas_captcha.cleanup;
    saas_otp.cleanup;
    saas_registration.cleanup;
    saas_ratelimit.purge;
    saas_email.purge;
    update saas_user_sessions set status = 'ENDED', revoke_reason = 'Idle timeout'
     where status = 'ACTIVE'
       and last_seen_at < saas_util.utc_now - numtodsinterval(nvl(saas_util.setting_num('SESSION_IDLE_MINUTES'), 60) * 24, 'MINUTE');
    update saas_admin_init_tokens set status = 'EXPIRED' where status = 'ISSUED' and expires_at < saas_util.utc_now;
  end task_cleanup;

  procedure task_lifecycle is
    l_n pls_integer;
  begin
    l_n := saas_lifecycle.run_policies;
  end task_lifecycle;

  procedure task_lifecycle_dry_run is
    l_n pls_integer;
  begin
    l_n := saas_lifecycle.run_policies(p_dry_run => true);
  end task_lifecycle_dry_run;

  procedure task_deletion_execute is
  begin
    if saas_util.setting('DESTRUCTIVE_JOBS_ENABLED', 'N') <> 'Y' then
      saas_util.raise_error('DEL-003');
    end if;
    saas_ctx.begin_system;   -- approvals were given by a SUPER_ADMIN in the platform area
    for q in (select deletion_id from saas_deletion_queue where status = 'APPROVED') loop
      saas_lifecycle.execute_deletion(q.deletion_id);
    end loop;
    saas_ctx.end_system;
  exception when others then
    saas_ctx.end_system;
    raise;
  end task_deletion_execute;

end saas_jobs;
/
