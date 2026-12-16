-- Hand-written DDL that the generator does not express: function-based unique indexes and
-- read-only views over SYSTEM tables (no sensitive columns: hashes, bodies and secrets excluded).

-- one current subscription per tenant (concurrency-safe at the database level)
create unique index subscriptions_current_uix on saas_subscriptions (case when is_current = 'Y' then tenant_id end);
-- one head office per company
create unique index branches_head_office_uix on saas_branches (case when is_head_office = 'Y' then tenant_id end,
                                                               case when is_head_office = 'Y' then company_id end);
-- one default company / branch per user within a tenant
create unique index user_companies_default_uix on saas_user_companies (case when is_default = 'Y' then tenant_id end,
                                                                       case when is_default = 'Y' then user_id end);
-- one active pending registration per APEX session
create unique index pending_reg_session_uix on saas_pending_registrations
  (case when status in ('DRAFT', 'OTP_SENT', 'VERIFIED') then apex_session_id end);
create index otp_lookup_ix on saas_otp_challenges (purpose, subject_ref, status);
create index captcha_lookup_ix on saas_captcha_challenges (apex_session_id, purpose, status);

-- current tenant's login history (tenant admins); IP is masked, email is not stored
create or replace force view saas_login_history_v as
select h.login_id, h.user_id, u.full_name, u.email, h.event_type, h.failure_reason, h.occurred_at, h.ip_masked, h.user_agent
  from saas_login_history h
  join saas_users u on u.user_id = h.user_id
 where exists (select 1 from saas_tenant_users tu
                where tu.user_id = h.user_id and tu.tenant_id = (select saas_ctx.tenant_id from dual));

-- current user's own sign-in activity
create or replace force view saas_my_login_history_v as
select h.login_id, h.event_type, h.failure_reason, h.occurred_at, h.ip_masked, h.user_agent
  from saas_login_history h
 where h.user_id = (select saas_ctx.user_id from dual);

create or replace force view saas_audit_log_v as
select a.* from saas_audit_log a
 where a.tenant_id = (select saas_ctx.tenant_id from dual);

create or replace force view saas_security_events_v as
select e.event_id, e.event_type, e.severity, e.detail, e.occurred_at, e.status, e.user_id
  from saas_security_events e
 where e.tenant_id = (select saas_ctx.tenant_id from dual);

create or replace force view saas_activity_log_v as
select a.* from saas_activity_log a
 where a.tenant_id = (select saas_ctx.tenant_id from dual);

create or replace force view saas_notifications_v as
select n.notification_id, n.category, n.severity, n.title, n.body, n.link_page, n.created_at, n.read_at
  from saas_notifications n
 where n.user_id = (select saas_ctx.user_id from dual)
   and (n.tenant_id is null or n.tenant_id = (select saas_ctx.tenant_id from dual));

-- tenant user directory: membership + profile, no credential columns
create or replace force view saas_tenant_user_directory_v as
select tu.membership_id, tu.tenant_id, tu.user_id, u.full_name, u.email, u.phone, u.language_code,
       tu.is_owner, tu.status membership_status, u.status account_status, u.last_login_at, tu.joined_at,
       tu.row_version
  from saas_tenant_users tu join saas_users u on u.user_id = tu.user_id
 where tu.tenant_id = (select saas_ctx.tenant_id from dual);

-- the signed-in user's workspaces (tenant / company / branch combinations the user may select)
create or replace force view saas_my_workspaces_v as
select t.tenant_id, t.org_name, t.workspace_slug, t.status tenant_status, c.company_id, c.legal_name company_name,
       c.company_code, p.plan_code, p.plan_name
  from saas_tenant_users tu
  join saas_tenants t on t.tenant_id = tu.tenant_id and t.status in ('ACTIVE', 'READ_ONLY')
  join saas_companies c on c.tenant_id = t.tenant_id and c.status = 'ACTIVE'
  left join saas_subscriptions s on s.tenant_id = t.tenant_id and s.is_current = 'Y'
  left join saas_plans p on p.plan_id = s.plan_id
 where tu.user_id = (select saas_ctx.user_id from dual)
   and tu.status = 'ACTIVE'
   and (tu.is_owner = 'Y'
        or exists (select 1 from saas_user_roles ur join saas_roles r on r.role_id = ur.role_id
                    where ur.tenant_id = t.tenant_id and ur.user_id = tu.user_id and ur.status = 'ACTIVE'
                      and r.scope_level = 'TENANT')
        or exists (select 1 from saas_user_companies uc
                    where uc.tenant_id = t.tenant_id and uc.user_id = tu.user_id and uc.company_id = c.company_id
                      and uc.status = 'ACTIVE'));

-- email queue for platform administrators: never exposes bodies
create or replace force view saas_email_queue_admin_v as
select q.email_id, q.template_code, q.language_code, q.tenant_id, q.user_id,
       regexp_replace(q.to_address, '^(.{2}).*(@.*)$', '\1***\2') to_address_masked,
       q.subject, q.contains_secret, q.priority, q.attempts, q.max_attempts, q.status, q.next_attempt_at,
       q.provider_code, q.provider_ref, q.last_error, q.created_at, q.handed_off_at, q.purged_at
  from saas_email_queue q
 where (select saas_ctx.platform_read_allowed from dual) = 'Y';

-- effective permissions of the signed-in user in the current tenant
create or replace force view saas_my_permissions_v as
select distinct rp.permission_code, p.resource_code, p.action_code, p.resource_name, p.area_code
  from saas_user_roles ur
  join saas_roles r on r.role_id = ur.role_id and r.status = 'ACTIVE'
  join saas_role_permissions rp on rp.role_id = r.role_id
  join saas_permissions p on p.permission_code = rp.permission_code
 where ur.tenant_id = (select saas_ctx.tenant_id from dual)
   and ur.user_id = (select saas_ctx.user_id from dual)
   and ur.status = 'ACTIVE'
   and trunc(sysdate) between nvl(ur.valid_from, date '1900-01-01') and nvl(ur.valid_to, date '9999-12-31');

-- platform dashboard metrics (platform administrators only)
create or replace force view saas_platform_metrics_v as
select (select count(*) from saas_tenants where status <> 'DELETED') tenants_total,
       (select count(*) from saas_tenants where status = 'ACTIVE') tenants_active,
       (select count(*) from saas_subscriptions s join saas_plans p on p.plan_id = s.plan_id
         where s.is_current = 'Y' and p.plan_code = 'TRIAL' and s.status = 'TRIAL') trials_active,
       (select count(*) from saas_subscriptions s join saas_plans p on p.plan_id = s.plan_id
         where s.is_current = 'Y' and p.plan_type = 'PAID') paid_subscriptions,
       (select count(*) from saas_users where status = 'ACTIVE') users_active,
       (select count(*) from saas_email_queue where status = 'QUEUED') emails_queued,
       (select count(*) from saas_email_queue where status = 'FAILED') emails_failed,
       (select count(*) from saas_security_events where occurred_at > sys_extract_utc(systimestamp) - interval '1' day
           and severity in ('HIGH', 'CRITICAL')) security_events_24h,
       (select count(*) from saas_deletion_queue where status in ('PENDING_REVIEW', 'DRY_RUN_DONE', 'APPROVED')) deletions_pending,
       (select count(*) from saas_error_log where status = 'OPEN') errors_open
  from dual
 where (select saas_ctx.platform_read_allowed from dual) = 'Y';

-- ------------------------------------------------------------------ configuration UI views (read-only)
-- organization profile of the current tenant (writes go through saas_config.update_org_profile)
create or replace force view saas_tenant_profile_v as
select t.tenant_id, t.workspace_slug, t.org_name, t.industry_code, t.org_size, t.website, t.contact_name,
       t.contact_email, t.contact_phone, t.country_code, t.language_code, t.time_zone, t.currency_code,
       t.date_format, t.number_format, t.address_line1, t.address_line2, t.city_name, t.state_name, t.postal_code,
       t.logo_mime, t.logo_filename, dbms_lob.getlength(t.logo_blob) logo_bytes, t.status, t.created_at,
       t.updated_at, t.row_version
  from saas_tenants t
 where t.tenant_id = (select saas_ctx.tenant_id from dual);

-- tenant settings with their definitions and effective values
create or replace force view saas_tenant_settings_ui_v as
select d.setting_code, d.category, d.label, d.data_type, d.default_value, d.allowed_values, d.description,
       d.display_order, s.setting_value, nvl(s.setting_value, d.default_value) effective_value,
       case when s.setting_value is null then 'Default' else 'Customized' end value_source
  from saas_setting_definitions d
  left join (select setting_code, setting_value from saas_tenant_settings
              where tenant_id = (select saas_ctx.tenant_id from dual)) s on s.setting_code = d.setting_code
 where (select saas_ctx.tenant_id from dual) is not null;

-- errors raised while serving this tenant (public part only; technical detail stays with platform admins)
create or replace force view saas_tenant_errors_v as
select e.error_id, e.reference_code, e.occurred_at, e.severity, e.user_id, e.page_id, e.error_code,
       e.public_message, e.status
  from saas_error_log e
 where e.tenant_id = (select saas_ctx.tenant_id from dual);

-- who can access what: users x roles x company/branch scope
create or replace force view saas_user_access_v as
select ur.user_role_id, u.full_name, u.email, tu.status membership_status, tu.is_owner, r.role_name, r.scope_level,
       c.legal_name company_name, b.branch_name, ur.valid_from, ur.valid_to, ur.status role_status, ur.granted_by,
       u.last_login_at
  from saas_user_roles ur
  join saas_users u on u.user_id = ur.user_id
  join saas_tenant_users tu on tu.tenant_id = ur.tenant_id and tu.user_id = ur.user_id
  join saas_roles r on r.role_id = ur.role_id
  left join saas_companies c on c.company_id = ur.company_id
  left join saas_branches b on b.branch_id = ur.branch_id
 where ur.tenant_id = (select saas_ctx.tenant_id from dual);

-- page performance of this tenant's sessions (APEX activity log joined through the tenant's own sessions)
create or replace force view saas_tenant_performance_v as
select a.page_id, a.page_name, count(*) page_views, round(avg(a.elapsed_time), 3) avg_seconds,
       round(max(a.elapsed_time), 3) max_seconds,
       round(percentile_cont(0.95) within group (order by a.elapsed_time), 3) p95_seconds,
       sum(case when a.error_message is not null then 1 else 0 end) errors, max(a.view_date) last_view
  from apex_workspace_activity_log a
  join saas_user_sessions s on s.apex_session_id = a.apex_session_id
 where s.tenant_id = (select saas_ctx.tenant_id from dual)
   and a.application_id = (select to_number(sys_context('APEX$SESSION', 'APP_ID')) from dual)
   and a.view_date > sysdate - 30
 group by a.page_id, a.page_name;

-- tenant email log: messages sent to or about this workspace; recipient masked, no bodies,
-- and the subject of messages that carried a one-time secret is withheld
create or replace force view saas_tenant_email_log_v as
select q.email_id, q.template_code, q.language_code, q.user_id,
       regexp_replace(q.to_address, '^(.{2}).*(@.*)$', '\1***\2') to_address_masked,
       case when q.contains_secret = 'Y' then '(security message)' else q.subject end subject,
       q.status, q.attempts, q.provider_code, q.created_at, q.handed_off_at
  from saas_email_queue q
 where q.tenant_id = (select saas_ctx.tenant_id from dual);

-- platform maintenance tasks as visible to a workspace: schedule and outcome only (no program text)
create or replace force view saas_tenant_tasks_v as
select t.task_code, t.task_name, t.repeat_interval, t.is_destructive, t.last_run_at, t.last_status, t.next_run_at,
       t.status
  from saas_scheduled_tasks t
 where (select saas_ctx.tenant_id from dual) is not null;

-- Named, unexpired ticket consent allows reading the customer-visible conversation only.
-- No internal notes, other ticket data, user email, impersonation or write access.
create or replace force view saas_consented_ticket_replies_v as
select r.reply_id, r.ticket_id, t.ticket_no, r.is_staff, r.body, r.created_at
  from saas_support_replies r
  join saas_support_requests t on t.tenant_id=r.tenant_id and t.ticket_id=r.ticket_id
 where r.is_internal='N'
   and saas_platform.ticket_access_y(r.ticket_id)='Y'
 with read only;
