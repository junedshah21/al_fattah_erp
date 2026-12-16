"""Platform administration: initial read-only, super-admin-only increment.

Do not enable writes, exports, deletion, email dispatch or billing here.
The existing app-wide page registry guard is complemented by a per-page
server guard and an independent SQL predicate on each report.
This module is source-level work pending SQLcl validation and Oracle runtime tests.
"""
import apexgen as A
import apex_crud as X

REPORTS = [
    (8010, "Tenant Management", "saas_tenants", "tenant_id org_name workspace_slug country_code status last_activity_at created_at", "Workspace directory and activity metadata."),
    (8020, "Customer Account Management", "saas_users", "user_id status email_verified_at last_login_at created_at", "Account lifecycle metadata; personal contact details are not exposed."),
    (8030, "Subscription Plans", "saas_plans", "plan_id plan_code plan_name plan_type trial_days is_public status", "Current subscription plan definitions."),
    (8040, "Pricing Management", "saas_plan_prices", "price_id plan_id version_no billing_period currency_code amount effective_from effective_to status", "Versioned prices and billing periods."),
    (8050, "Plan Features", "saas_plan_features", "plan_feature_id plan_id feature_code included", "Plan entitlement mappings."),
    (8060, "Resource Limits", "saas_plan_limits", "plan_limit_id plan_id version_no limit_code limit_value", "Versioned plan quotas."),
    (8070, "Trial Policies", "saas_retention_policy", "policy_step_id policy_code day_offset action_code template_code status", "Configured trial-expiry lifecycle steps."),
    (8080, "Trial History", "saas_trial_history", "trial_id tenant_id activated_at expires_at converted_at data_deleted_at status", "Trial lifecycle without email fingerprints."),
    (8090, "Inactivity Policies", "saas_retention_policy", "policy_step_id policy_code day_offset action_code status", "Configured retention lifecycle steps."),
    (8100, "Deletion Queue", "saas_deletion_queue", "deletion_id tenant_id reason_code eligible_at approved_at executed_at status", "Deletion queue status only; no execution action."),
    (8110, "Deletion Dry-Run Preview", "saas_deletion_queue", "deletion_id tenant_id dry_run_at eligible_at status", "Existing preview timestamps only; generating or approving previews is not available in this increment."),
    (8120, "Registration Abuse Monitoring", "saas_abuse_events", "abuse_id event_type score occurred_at status", "Abuse event metadata; identifiers and details are excluded."),
    (8130, "Email Queue", "saas_email_queue", "email_id tenant_id template_code provider_code attempts next_attempt_at handed_off_at status", "Delivery metadata only; no recipients, message contents or credentials."),
    (8140, "Email Templates", "saas_email_templates", "template_id template_code language_code version_no category status", "Template catalog metadata."),
    (8150, "Support Requests", "saas_support_requests", "ticket_id tenant_id ticket_no category priority created_at resolved_at status", "Support queue metadata; request contents require separate scoped support access."),
    (8160, "System Settings", "saas_system_settings", "setting_code category data_type is_secret updated_at", "Setting definitions only; no setting values or secrets."),
    (8170, "Global Reference Data", "cfg_countries", "country_code iso3_code country_name default_currency status", "Country reference catalog; other global master editors are outside this increment."),
    (8180, "Platform Security", "saas_security_events", "event_id tenant_id event_type severity occurred_at status", "Security event metadata; no IP or event detail."),
    (8190, "Platform Audit Trail", "saas_audit_log", "audit_id tenant_id company_id entity_name operation performed_at", "Audit metadata; no before/after values."),
    (8200, "System Health", "saas_scheduled_tasks", "task_code task_name is_destructive last_run_at next_run_at last_status failure_count status", "Actual scheduler metadata; no task execution actions."),
]

def platform_page(pid, title):
    p = A.app_page(pid, title, f"PLATFORM-{pid}", title, "PLATFORM",
                   area="PLATFORM", group="platform")
    # PLATFORM registry access includes lesser platform roles; restrict this
    # initial implementation to SUPER_ADMIN before rendering any data.
    p.add(A.process_code("require-super-admin", "Require platform super administrator", 1,
                         "saas_authz.assert_platform('SUPER_ADMIN');", point="beforeHeader"))
    return p

def dashboard():
    p = platform_page(8000, "Platform Administration")
    p.add(A.region_static("head", "Platform administration", 5,
                          '<div class="af-page-head"><div class="af-page-head__text">'
                          '<h1>Platform Administration</h1><p>Read-only operational overview.</p>'
                          '</div></div>', css="af-head-region"))
    body = """declare
  l_tenants number; l_users number; l_trials number; l_pending number;
  l_out clob;
begin
  saas_authz.assert_platform('SUPER_ADMIN');
  select count(*) into l_tenants from saas_tenants where status = 'ACTIVE';
  select count(*) into l_users from saas_users where status = 'ACTIVE';
  select count(*) into l_trials from saas_subscriptions s join saas_plans p on p.plan_id=s.plan_id
   where s.is_current='Y' and s.status='TRIAL' and p.plan_type='TRIAL' and s.end_date >= trunc(sysdate);
  select count(*) into l_pending from saas_support_requests where resolved_at is null;
  return '<div class="af-kpis"><div class="af-kpi"><div><span class="af-kpi__label">Active tenants</span><strong class="af-kpi__value">'
    || l_tenants || '</strong></div></div><div class="af-kpi"><div><span class="af-kpi__label">Active users</span><strong class="af-kpi__value">'
    || l_users || '</strong></div></div><div class="af-kpi"><div><span class="af-kpi__label">Active trials</span><strong class="af-kpi__value">'
    || l_trials || '</strong></div></div><div class="af-kpi"><div><span class="af-kpi__label">Unresolved support requests</span><strong class="af-kpi__value">'
    || l_pending || '</strong></div></div></div>';
end;"""
    p.add(A.region_plsql("metrics", "Platform metrics", 10, body))
    A.write_page(p)

def report(pid, title, table, names, desc):
    cols = names.split()
    p = platform_page(pid, title)
    p.add(A.region_static("head", "Header", 5,
                          '<div class="af-page-head"><div class="af-page-head__text"><h1>'
                          + A.esc_html(title) + '</h1><p>' + A.esc_html(desc)
                          + '</p><p>Read-only platform overview.</p></div></div>',
                          css="af-head-region"))
    # No SELECT *, sensitive values, or user-supplied SQL. Exports disabled.
    q = ("select " + ", ".join(cols) + " from " + table
         + " where (select saas_ctx.platform_role from dual) = 'SUPER_ADMIN'")
    columns = [(name, {}) for name in cols]
    p.add(X.ir_region("report", title, 20, q, columns, cols[0], export=False, page_id=pid))
    A.write_page(p)

def build():
    dashboard()
    for row in REPORTS:
        report(*row)
    return [(pid, title, "fa-shield") for pid, title, _, _, _ in REPORTS]
