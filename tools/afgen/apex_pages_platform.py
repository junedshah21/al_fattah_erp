"""Platform administration: initial read-only, super-admin-only increment.

Only draft-price and deletion-review metadata actions are writable. Never enable exports, deletion, email dispatch or billing here.
The existing app-wide page registry guard is complemented by a per-page
server guard and an independent SQL predicate on each report.
This module is source-level work pending SQLcl validation and Oracle runtime tests.
"""
import apexgen as A
import apex_crud as X
import apex_pages_public as P
from apxw import g

REPORTS = [
    (8010, "Tenant Management", "saas_tenants", "tenant_id org_name workspace_slug country_code status legal_hold last_activity_at created_at", "Workspace directory and activity metadata."),
    (8020, "Customer Account Management", "saas_users", "user_id status email_verified_at last_login_at created_at", "Account lifecycle metadata; personal contact details are not exposed."),
    (8030, "Subscription Plans", "saas_plans", "plan_id plan_code plan_name plan_type tagline trial_days is_public status row_version", "Current subscription plan definitions."),
    (8040, "Pricing Management", "saas_plan_prices", "price_id plan_id version_no billing_period currency_code amount effective_from effective_to status", "Versioned prices and billing periods."),
    (8050, "Plan Features", "saas_plan_features", "plan_feature_id plan_id feature_code included note row_version", "Plan entitlement mappings."),
    (8060, "Resource Limits", "saas_plan_limits", "plan_limit_id plan_id version_no limit_code limit_value", "Versioned plan quotas."),
    (8070, "Trial Policies", "saas_retention_policy", "policy_step_id policy_code day_offset action_code template_code status description row_version", "Configured trial-expiry lifecycle steps."),
    (8080, "Trial History", "saas_trial_history", "trial_id tenant_id activated_at expires_at converted_at data_deleted_at status", "Trial lifecycle without email fingerprints."),
    (8090, "Inactivity Policies", "saas_retention_policy", "policy_step_id policy_code day_offset action_code status description row_version", "Configured retention lifecycle steps."),
    (8100, "Deletion Queue", "saas_deletion_queue", "deletion_id tenant_id reason_code eligible_at approved_at executed_at status", "Deletion queue status only; no execution action."),
    (8110, "Deletion Dry-Run Preview", "saas_deletion_queue", "deletion_id tenant_id dry_run_at eligible_at status", "Existing preview timestamps only; generating or approving previews is not available in this increment."),
    (8120, "Registration Abuse Monitoring", "saas_abuse_events", "abuse_id event_type score occurred_at status", "Abuse event metadata; identifiers and details are excluded."),
    (8130, "Email Queue", "saas_email_queue", "email_id tenant_id template_code provider_code attempts next_attempt_at handed_off_at status", "Delivery metadata only; no recipients, message contents or credentials."),
    (8140, "Email Templates", "saas_email_templates", "template_id template_code language_code version_no category subject heading status", "Template catalog metadata."),
    (8150, "Support Requests", "saas_support_requests", "ticket_id tenant_id ticket_no category priority created_at resolved_at status", "Support queue metadata; request contents require separate scoped support access."),
    (8160, "System Settings", "saas_system_settings", "setting_code category data_type is_secret updated_at", "Setting definitions only; no setting values or secrets."),
    (8170, "Global Reference Data", "cfg_countries", "country_code iso3_code country_name default_currency status row_version", "Country reference catalog; other global master editors are outside this increment."),
    (8180, "Platform Security", "saas_security_events", "event_id tenant_id event_type severity occurred_at status", "Security event metadata; no IP or event detail."),
    (8190, "Platform Audit Trail", "saas_audit_log", "audit_id tenant_id company_id entity_name operation performed_at", "Audit metadata; no before/after values."),
    (8200, "System Health", "saas_scheduled_tasks", "task_code task_name is_destructive last_run_at next_run_at last_status failure_count status", "Actual scheduler metadata; no task execution actions."),
]

# Types checked against generated Oracle DDL, used for report metadata and formatting.
COLUMN_TYPES = {
    "saas_tenants": {
        "tenant_id": "number",
        "org_name": "varchar2",
        "workspace_slug": "varchar2",
        "country_code": "char",
        "legal_hold": "varchar2",
        "status": "varchar2",
        "last_activity_at": "timestamp",
        "created_at": "timestamp"
    },
    "saas_users": {
        "user_id": "number",
        "status": "varchar2",
        "email_verified_at": "timestamp",
        "last_login_at": "timestamp",
        "created_at": "timestamp"
    },
    "saas_plans": {
        "plan_id": "number",
        "plan_code": "varchar2",
        "plan_name": "varchar2",
        "plan_type": "varchar2",
        "tagline": "varchar2",
        "row_version": "number",
        "trial_days": "number",
        "is_public": "varchar2",
        "status": "varchar2"
    },
    "saas_plan_prices": {
        "price_id": "number",
        "plan_id": "number",
        "version_no": "number",
        "billing_period": "varchar2",
        "currency_code": "char",
        "amount": "number",
        "effective_from": "date",
        "effective_to": "date",
        "status": "varchar2"
    },
    "saas_plan_features": {
        "note": "varchar2",
        "row_version": "number",
        "plan_feature_id": "number",
        "plan_id": "number",
        "feature_code": "varchar2",
        "included": "varchar2"
    },
    "saas_plan_limits": {
        "plan_limit_id": "number",
        "plan_id": "number",
        "version_no": "number",
        "limit_code": "varchar2",
        "limit_value": "number"
    },
    "saas_retention_policy": {
        "description": "varchar2",
        "row_version": "number",
        "policy_step_id": "number",
        "policy_code": "varchar2",
        "day_offset": "number",
        "action_code": "varchar2",
        "template_code": "varchar2",
        "status": "varchar2"
    },
    "saas_trial_history": {
        "trial_id": "number",
        "tenant_id": "number",
        "activated_at": "timestamp",
        "expires_at": "timestamp",
        "converted_at": "timestamp",
        "data_deleted_at": "timestamp",
        "status": "varchar2"
    },
    "saas_deletion_queue": {
        "deletion_id": "number",
        "tenant_id": "number",
        "reason_code": "varchar2",
        "eligible_at": "timestamp",
        "approved_at": "timestamp",
        "executed_at": "timestamp",
        "status": "varchar2",
        "dry_run_at": "timestamp"
    },
    "saas_abuse_events": {
        "abuse_id": "number",
        "event_type": "varchar2",
        "score": "number",
        "occurred_at": "timestamp",
        "status": "varchar2"
    },
    "saas_email_queue": {
        "email_id": "number",
        "tenant_id": "number",
        "template_code": "varchar2",
        "provider_code": "varchar2",
        "attempts": "number",
        "next_attempt_at": "timestamp",
        "handed_off_at": "timestamp",
        "status": "varchar2"
    },
    "saas_email_templates": {
        "subject": "varchar2",
        "heading": "varchar2",
        "template_id": "number",
        "template_code": "varchar2",
        "language_code": "varchar2",
        "version_no": "number",
        "category": "varchar2",
        "status": "varchar2"
    },
    "saas_support_requests": {
        "ticket_id": "number",
        "tenant_id": "number",
        "ticket_no": "varchar2",
        "category": "varchar2",
        "priority": "varchar2",
        "created_at": "timestamp",
        "resolved_at": "timestamp",
        "status": "varchar2"
    },
    "saas_system_settings": {
        "setting_code": "varchar2",
        "category": "varchar2",
        "data_type": "varchar2",
        "is_secret": "varchar2",
        "updated_at": "timestamp"
    },
    "cfg_countries": {
        "country_code": "char",
        "iso3_code": "char",
        "country_name": "varchar2",
        "default_currency": "char",
        "status": "varchar2",
        "row_version": "number"
    },
    "saas_security_events": {
        "event_id": "number",
        "tenant_id": "number",
        "event_type": "varchar2",
        "severity": "varchar2",
        "occurred_at": "timestamp",
        "status": "varchar2"
    },
    "saas_audit_log": {
        "audit_id": "number",
        "tenant_id": "number",
        "company_id": "number",
        "entity_name": "varchar2",
        "operation": "varchar2",
        "performed_at": "timestamp"
    },
    "saas_scheduled_tasks": {
        "task_code": "varchar2",
        "task_name": "varchar2",
        "is_destructive": "varchar2",
        "last_run_at": "timestamp",
        "next_run_at": "timestamp",
        "last_status": "varchar2",
        "failure_count": "number",
        "status": "varchar2"
    }
}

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
    sections = (
        ("Customer operations", 8010, 8020, 8070, 8080, 8090),
        ("Plans and commercial settings", 8030, 8040, 8050, 8060),
        ("Retention and security", 8100, 8110, 8120, 8180, 8190),
        ("Platform operations", 8130, 8140, 8150, 8160, 8170, 8200),
    )
    cards = []
    for title, *ids in sections:
        cards.append('<h2 class="af-section-title">' + A.esc_html(title) + '</h2><div class="af-cfg-grid">')
        for pid, label, _, _, desc in REPORTS:
            if pid not in ids:
                continue
            cards.append('<a class="af-cfg-card" href="f?p=&APP_ID.:' + str(pid) + ':&SESSION.">'
                         '<span class="af-cfg-card__icon"><span class="fa fa-shield" aria-hidden="true"></span></span>'
                         '<span class="af-cfg-card__body"><strong>' + A.esc_html(label) + '</strong><span>'
                         + A.esc_html(desc) + '</span></span><span class="fa fa-angle-right af-cfg-card__go" aria-hidden="true"></span></a>')
        cards.append('</div>')
    p.add(A.region_static("admin-navigation", "Administration sections", 20, "".join(cards)))
    A.write_page(p)

def report(pid, title, table, names, desc):
    cols = names.split()
    p = platform_page(pid, title)
    p.add(A.region_static("head", "Header", 5,
                          '<div class="af-page-head"><div class="af-page-head__text"><h1>'
                          + A.esc_html(title) + '</h1><p>' + A.esc_html(desc)
                          + '</p><p>Platform operational overview.</p></div></div>',
                          css="af-head-region"))
    # No SELECT *, sensitive values, or user-supplied SQL. Exports disabled.
    types = COLUMN_TYPES[table]
    projections = []
    columns = []
    for name in cols:
        kind = types[name]
        if kind in ("date", "timestamp"):
            fmt = "YYYY-MM-DD" if kind == "date" else "YYYY-MM-DD HH24:MI:SS"
            projections.append(f"to_char({name}, '{fmt}') {name}")
        else:
            projections.append(name)
        columns.append((name, {"dt": "number"} if kind == "number" else {}))
    q = ("select " + ", ".join(projections) + " from " + table
         + " where (select saas_ctx.platform_role from dual) = 'SUPER_ADMIN'")
    if pid == 8070:
        q += " and policy_code = 'TRIAL_EXPIRY'"
    if pid == 8090:
        q += " and policy_code = 'FREE_INACTIVITY'"
    p.add(X.ir_region("report", title, 20, q, columns, cols[0], export=False, page_id=pid,
                      default_cols=cols if pid in (8030, 8050, 8070, 8090, 8140) else None))
    if pid == 8010:
        legal_hold_form(p)
    if pid == 8020:
        revoke_session_form(p)
    if pid == 8030:
        plan_copy(p)
    if pid == 8040:
        price_draft(p)
    if pid == 8050:
        feature_note(p)
    if pid in (8070, 8090):
        policy_description(p, pid)
    if pid == 8140:
        email_template_draft(p)
    if pid == 8120:
        review_event(p, 8120, 'abuse')
    if pid == 8180:
        review_event(p, 8180, 'security')
    if pid == 8100:
        cancel_deletion(p)
    if pid == 8110:
        deletion_preview(p)
    if pid == 8150:
        scoped_support_report(p)
    if pid == 8170:
        global_reference_reports(p)
        reference_label_edit(p)
    if pid == 8200:
        health_reports(p)
    A.write_page(p)

def scoped_support_report(p):
    p.add(A.region_static("support-consent", "Approved ticket access", 30,
                          '<h2 class="af-section-title">Ticket details with consent</h2>'
                          '<p>Only tickets explicitly shared with your administrator account are visible. '
                          'The grant expires automatically and may be revoked by the workspace owner. '
                          'No workspace impersonation or business record access is granted.</p>'))
    p.add(X.ir_region("consented-tickets", "Approved ticket details", 40,
                      "select ticket_id, ticket_no, subject, dbms_lob.substr(description,1000,1) description_excerpt, "
                      "category, priority, status from saas_support_requests "
                      "where saas_platform.ticket_access_y(ticket_id)='Y'",
                      [(n, {"dt":"number"} if n=="ticket_id" else {})
                       for n in ("ticket_id","ticket_no","subject","description_excerpt","category","priority","status")],
                      "ticket_id", export=False, page_id=8150))
    p.add(X.ir_region("consented-conversation", "Shared ticket conversation", 60,
                      "select reply_id,ticket_no,case is_staff when 'Y' then 'Support' else 'Customer' end author_type, "
                      "body,to_char(created_at,'YYYY-MM-DD HH24:MI:SS') created_utc "
                      "from saas_consented_ticket_replies_v",
                      [("reply_id", {"dt":"number","type":"hidden"}), ("ticket_no", {}),
                       ("author_type", {}), ("body", {}), ("created_utc", {})],
                      "reply_id", export=False, page_id=8150))


def global_reference_reports(p):
    # Shared master records only. Tenant extensions never appear in this catalog.
    specs = [
        ("currencies", "Currencies", "cfg_currencies", "currency_code currency_name symbol minor_units status row_version", ""),
        ("languages", "Languages", "cfg_languages", "language_code locale_code language_name native_name text_direction ui_available status", ""),
        ("time-zones", "Time zones", "cfg_time_zones", "tz_name country_code utc_offset is_primary status", ""),
        ("subdivisions", "Global subdivisions", "cfg_subdivisions", "subdivision_id country_code subdivision_code subdivision_name status", " and tenant_id is null"),
        ("cities", "Global cities", "cfg_cities", "city_id country_code city_name subdivision_id status", " and tenant_id is null"),
    ]
    for i, (ident, title, table, names, extra) in enumerate(specs, start=1):
        cols = names.split()
        q = ("select " + ", ".join(cols) + " from " + table
             + " where (select saas_ctx.platform_role from dual) = 'SUPER_ADMIN'" + extra)
        definitions = [(n, {"dt": "number"} if n.endswith("_id") or n in ("minor_units","row_version") else {}) for n in cols]
        p.add(A.region_static(ident + "-heading", title, 30+i*20,
                              '<h2 class="af-section-title">' + A.esc_html(title) + '</h2>'))
        p.add(X.ir_region(ident, title, 40+i*20, q, definitions, cols[0], export=False, page_id=8170))


def reference_label_edit(p):
    p.add(A.region_static("reference-edit", "Maintain catalog display names", 160,
                          '<p>Correct country or currency display names without changing ISO codes, '
                          'currency precision or regional behavior. Use the record version shown in the report.</p>',
                          template="@/standard", css="af-form-card"),
          P.select("P8170_KIND", 10, "reference-edit", "Catalog", static="STATIC2:Country;COUNTRY,Currency;CURRENCY"),
          P.text("P8170_CODE", 20, "reference-edit", "ISO code", maxlen=3),
          P.text("P8170_VERSION", 30, "reference-edit", "Current record version", maxlen=10),
          P.text("P8170_LABEL", 40, "reference-edit", "Display name", maxlen=200),
          A.button("save-reference", "SAVE_REFERENCE", "Save display name", 50, "reference-edit", hot=True),
          A.process_code("save-reference", "Save catalog label", 30,
                         "saas_admin_ops.update_reference_label(:P8170_KIND,:P8170_CODE,:P8170_VERSION,:P8170_LABEL);",
                         when_button="save-reference", success="Catalog display name saved."))


def health_reports(p):
    p.add(A.region_static("health-heading", "Execution and errors", 40,
                          '<h2 class="af-section-title">Recent task executions</h2>'
                          '<p>Stored execution metadata. No task is started from this page.</p>'))
    p.add(X.ir_region("task-runs", "Task execution history", 50,
                      "select run_id, task_code, to_char(started_at,'YYYY-MM-DD HH24:MI:SS') started_at, "
                      "to_char(finished_at,'YYYY-MM-DD HH24:MI:SS') finished_at, rows_processed, status "
                      "from saas_task_runs where (select saas_ctx.platform_role from dual)='SUPER_ADMIN'",
                      [(n, {"dt":"number"} if n in ("run_id","rows_processed") else {})
                       for n in ("run_id","task_code","started_at","finished_at","rows_processed","status")],
                      "run_id", export=False, page_id=8200))
    p.add(A.region_static("errors-heading", "Application errors", 60,
                          '<h2 class="af-section-title">Application error metadata</h2>'
                          '<p>Internal stack traces and customer content are excluded.</p>'))
    p.add(X.ir_region("error-metadata", "Application errors", 70,
                      "select error_id, reference_code, to_char(occurred_at,'YYYY-MM-DD HH24:MI:SS') occurred_at, "
                      "severity, app_id, page_id, error_code, status from saas_error_log "
                      "where (select saas_ctx.platform_role from dual)='SUPER_ADMIN'",
                      [(n, {"dt":"number"} if n in ("error_id","app_id","page_id") else {})
                       for n in ("error_id","reference_code","occurred_at","severity","app_id","page_id","error_code","status")],
                      "error_id", export=False, page_id=8200))
    p.add(A.region_static("error-review", "Triage an application error", 80,
                          '<p>Mark an open error as investigating. Internal error details stay restricted.</p>',
                          template="@/standard", css="af-form-card"),
          P.select("P8200_ERROR", 10, "error-review", "Open error",
                   lov_sql="select reference_code || ' / ' || error_id d,error_id r from saas_error_log "
                           "where status='OPEN' and (select saas_ctx.platform_role from dual)='SUPER_ADMIN' order by error_id desc"),
          A.button("investigate-error", "INVESTIGATE_ERROR", "Mark investigating", 20, "error-review", hot=True),
          A.process_code("investigate-error", "Triage application error", 30,
                         "saas_admin_ops.investigate_error(:P8200_ERROR);",
                         when_button="investigate-error", success="Error marked as investigating."))


def legal_hold_form(p):
    p.add(A.region_static("legal-hold", "Place a tenant on legal hold", 30,
                          '<p>Prevents future destructive retention execution. Does not change subscription, '
                          'membership or login access. Release of a hold requires separate legal review.</p>',
                          template="@/standard", css="af-form-card"),
          P.select("P8010_HOLD_TENANT", 10, "legal-hold", "Workspace",
                   lov_sql="select org_name || ' / ' || tenant_id d,tenant_id r from saas_tenants "
                           "where status<>'DELETED' and legal_hold='N' and "
                           "(select saas_ctx.platform_role from dual)='SUPER_ADMIN' order by org_name"),
          P.text("P8010_HOLD_REASON", 20, "legal-hold", "Reason for preservation", maxlen=400),
          A.button("place-hold", "PLACE_HOLD", "Place legal hold", 30, "legal-hold", hot=True,
                   confirm="Place a preservation hold on this workspace?"),
          A.process_code("place-hold", "Place preservation hold", 30,
                         "saas_admin_ops.place_legal_hold(:P8010_HOLD_TENANT,:P8010_HOLD_REASON);",
                         when_button="place-hold", success="Legal hold placed."))


def revoke_session_form(p):
    p.add(A.region_static("revoke-sessions", "Revoke customer sessions", 30,
                          '<p>Sign out an ordinary customer across their active sessions. '
                          'The customer can sign in again; account status and password are unchanged. '
                          'This control excludes platform administrators.</p>',
                          template="@/standard", css="af-form-card"),
          P.select("P8020_REVOKE_USER", 10, "revoke-sessions", "Customer account ID",
                   lov_sql="select 'Account ' || u.user_id d,u.user_id r from saas_users u "
                           "where u.status='ACTIVE' and u.user_id<>saas_ctx.user_id "
                           "and not exists (select 1 from saas_platform_admins a where a.user_id=u.user_id and a.status='ACTIVE') "
                           "and exists (select 1 from saas_user_sessions s where s.user_id=u.user_id and s.status='ACTIVE') "
                           "and (select saas_ctx.platform_role from dual)='SUPER_ADMIN' order by u.user_id"),
          P.text("P8020_REVOKE_REASON", 20, "revoke-sessions", "Reason for signing out sessions", maxlen=180),
          A.button("revoke-sessions", "REVOKE_SESSIONS", "Revoke active sessions", 30, "revoke-sessions", hot=True,
                   confirm="Sign this customer out of all active sessions?"),
          A.process_code("revoke-sessions", "Revoke sessions", 30,
                         "saas_admin_ops.revoke_customer_sessions(:P8020_REVOKE_USER,:P8020_REVOKE_REASON);",
                         when_button="revoke-sessions", success="Active sessions revoked."))


def feature_note(p):
    p.add(A.region_static("feature-note", "Maintain entitlement documentation", 30,
                          '<p>Edit the descriptive note only. Feature inclusion and module availability remain unchanged.</p>',
                          template="@/standard", css="af-form-card"),
          P.select("P8050_FEATURE", 10, "feature-note", "Plan feature",
                   lov_sql="select p.plan_code || ' / ' || f.feature_code d, f.plan_feature_id r "
                           "from saas_plan_features f join saas_plans p on p.plan_id=f.plan_id "
                           "where (select saas_ctx.platform_role from dual)='SUPER_ADMIN' order by p.plan_code,f.feature_code"),
          P.text("P8050_VERSION", 20, "feature-note", "Current record version", maxlen=10),
          P.text("P8050_NOTE", 30, "feature-note", "Feature note", required=False, maxlen=200),
          A.button("save-feature-note", "SAVE_FEATURE_NOTE", "Save feature note", 40, "feature-note", hot=True),
          A.process_code("save-feature-note", "Update feature documentation", 30,
                         "saas_admin_ops.update_feature_note(:P8050_FEATURE,:P8050_VERSION,:P8050_NOTE);",
                         when_button="save-feature-note", success="Feature note saved."))


def policy_description(p, pid):
    code = "TRIAL_EXPIRY" if pid == 8070 else "FREE_INACTIVITY"
    prefix = f"P{pid}_"
    p.add(A.region_static("policy-copy", "Maintain policy description", 30,
                          '<p>Update the explanation only. Approved offsets, actions, email templates and retention status remain unchanged.</p>',
                          template="@/standard", css="af-form-card"),
          P.select(prefix+"STEP", 10, "policy-copy", "Policy step",
                   lov_sql="select 'Day ' || day_offset || ' / ' || action_code d,policy_step_id r "
                           "from saas_retention_policy where policy_code='"+code+"' "
                           "and (select saas_ctx.platform_role from dual)='SUPER_ADMIN' order by day_offset,action_code"),
          P.text(prefix+"VERSION", 20, "policy-copy", "Current record version", maxlen=10),
          P.text(prefix+"DESCRIPTION", 30, "policy-copy", "Policy description", maxlen=400),
          A.button("save-policy-copy", "SAVE_POLICY_COPY", "Save description", 40, "policy-copy", hot=True),
          A.process_code("save-policy-copy", "Update policy description", 30,
                         f"saas_admin_ops.update_policy_description(:{prefix}STEP,:{prefix}VERSION,:{prefix}DESCRIPTION);",
                         when_button="save-policy-copy", success="Policy description saved."))


def email_template_draft(p):
    p.add(A.region_static("template-draft", "Prepare a versioned email draft", 30,
                          '<p>Copy the latest active template, preserving its language, body, placeholders and security classification. '
                          'Only the subject and heading are revised. Saving a draft never sends an email or replaces an active template.</p>',
                          template="@/standard", css="af-form-card"),
          P.select("P8140_SOURCE", 10, "template-draft", "Active source template",
                   lov_sql="select t.template_code || ' / ' || t.language_code || ' / v' || t.version_no d,t.template_id r "
                           "from saas_email_templates t where t.status='ACTIVE' and t.version_no=(select max(x.version_no) "
                           "from saas_email_templates x where x.template_code=t.template_code and x.language_code=t.language_code "
                           "and x.status='ACTIVE') and (select saas_ctx.platform_role from dual)='SUPER_ADMIN' "
                           "order by t.template_code,t.language_code"),
          P.text("P8140_SUBJECT", 20, "template-draft", "Draft subject", maxlen=300),
          P.text("P8140_HEADING", 30, "template-draft", "Draft heading", required=False, maxlen=300),
          A.button("save-template-draft", "SAVE_TEMPLATE_DRAFT", "Create draft", 40, "template-draft", hot=True),
          A.process_code("save-template-draft", "Create versioned email draft", 30,
                         "saas_admin_ops.create_email_template_draft(:P8140_SOURCE,:P8140_SUBJECT,:P8140_HEADING);",
                         when_button="save-template-draft", success="Email draft created. Active delivery template unchanged."))


def plan_copy(p):
    p.add(A.region_static("plan-copy", "Edit public plan information", 30,
                          '<p>Use the current record version shown in the report. This changes the display name '
                          'and tagline only, not billing, trial duration or limits.</p>',
                          template="@/standard", css="af-form-card"),
          P.select("P8030_PLAN", 10, "plan-copy", "Plan",
                   lov_sql="select plan_name d, plan_id r from saas_plans where "
                           "(select saas_ctx.platform_role from dual)='SUPER_ADMIN' order by display_order"),
          P.text("P8030_VERSION", 20, "plan-copy", "Current record version", maxlen=10),
          P.text("P8030_NAME", 30, "plan-copy", "Display name", maxlen=100),
          P.text("P8030_TAGLINE", 40, "plan-copy", "Tagline", required=False, maxlen=300),
          A.button("save-plan", "SAVE_COPY", "Save plan information", 10, "plan-copy", hot=True),
          A.process_code("save-plan", "Save plan copy", 30,
                         "saas_admin_ops.update_plan_copy(:P8030_PLAN,:P8030_VERSION,:P8030_NAME,:P8030_TAGLINE);",
                         when_button="save-plan", success="Plan information saved."))


def review_event(p, pid, kind):
    if kind == "security":
        label, action, table, key, status, procedure = (
            "Acknowledge open security event", "Acknowledge", "saas_security_events",
            "event_id", "OPEN", "acknowledge_security")
    else:
        label, action, table, key, status, procedure = (
            "Review registration abuse event", "Mark reviewed", "saas_abuse_events",
            "abuse_id", "NEW", "review_abuse")
    item = f"P{pid}_EVENT"
    p.add(A.region_static("event-review", label, 30,
                          '<p>Records a review decision only. No account is blocked, '
                          'no security alert is deleted and no automated enforcement is activated.</p>',
                          template="@/standard", css="af-form-card"),
          P.select(item, 10, "event-review", "Event",
                   lov_sql=f"select event_type || ' / ' || {key} d, {key} r from {table} "
                           f"where status='{status}' and (select saas_ctx.platform_role from dual)='SUPER_ADMIN' "
                           f"order by {key} desc"),
          A.button("review-event", "REVIEW_EVENT", action, 10, "event-review", hot=True),
          A.process_code("review-event", label, 30,
                         f"saas_admin_ops.{procedure}(:{item});",
                         when_button="review-event", success="Review recorded."))


def price_draft(p):
    p.add(A.region_static("price-draft", "Prepare a new USD price", 30,
                          '<p>Draft prices do not affect current subscriptions or start payments. '
                          'Activation requires separate commercial review.</p>',
                          template="@/standard", css="af-form-card"),
          P.select("P8040_PLAN_ID", 10, "price-draft", "Paid plan",
                   lov_sql="select plan_name d, plan_id r from saas_plans where plan_type='PAID' and status='ACTIVE' "
                           "and (select saas_ctx.platform_role from dual)='SUPER_ADMIN' order by display_order"),
          P.select("P8040_PERIOD", 20, "price-draft", "Billing period",
                   static="STATIC2:Monthly;MONTHLY,Yearly;YEARLY"),
          P.text("P8040_AMOUNT", 30, "price-draft", "Amount (USD)", maxlen=13,
                 help_="Use a decimal point and up to two fractional digits."),
          P.text("P8040_EFFECTIVE", 40, "price-draft", "Proposed effective date (YYYY-MM-DD)", maxlen=10),
          A.button("price-save", "SAVE_DRAFT", "Save price draft", 10, "price-draft", hot=True),
          A.process_code("price-save", "Create price draft", 30,
                         "saas_admin_ops.create_price_draft(:P8040_PLAN_ID,:P8040_PERIOD,:P8040_AMOUNT,:P8040_EFFECTIVE);",
                         when_button="price-save", success="Draft saved. Existing pricing has not changed."))


def cancel_deletion(p):
    p.add(A.region_static("cancel-deletion", "Cancel a pending deletion", 30,
                          '<p>Cancellation prevents this queue entry from being executed. '
                          'It does not restore previously deleted data.</p>',
                          template="@/standard", css="af-form-card"),
          P.select("P8100_DELETION_ID", 10, "cancel-deletion", "Deletion queue entry",
                   lov_sql="select 'Queue ' || deletion_id || ' / tenant ' || tenant_id d, deletion_id r "
                           "from saas_deletion_queue where status in ('PENDING_REVIEW','DRY_RUN_DONE','APPROVED','BLOCKED') "
                           "and (select saas_ctx.platform_role from dual)='SUPER_ADMIN' order by deletion_id"),
          P.text("P8100_REASON", 20, "cancel-deletion", "Cancellation reason", maxlen=400),
          A.button("cancel-queued", "CANCEL_QUEUED", "Cancel deletion", 10, "cancel-deletion",
                   confirm="Cancel this deletion queue entry? No business records will be deleted."),
          A.process_code("cancel-queued", "Cancel queue entry", 30,
                         "saas_admin_ops.cancel_pending_deletion(:P8100_DELETION_ID,:P8100_REASON);",
                         when_button="cancel-queued", success="Deletion queue entry cancelled."))


def deletion_preview(p):
    # Only count rows and store the review report. Never approve or execute deletion.
    # Recheck state under the same row lock used by the existing lifecycle API.
    p.add(A.region_static("preview", "Generate deletion preview", 30,
                          '<p>Choose an eligible queue entry. This counts affected records and '
                          'stores a preview; it does not delete or approve anything.</p>',
                          template="@/standard", css="af-form-card"),
          P.select("P8110_DELETION_ID", 10, "preview", "Deletion queue entry",
                   lov_sql="select 'Queue ' || deletion_id || ' / tenant ' || tenant_id d, deletion_id r "
                           "from saas_deletion_queue where status in ('PENDING_REVIEW','DRY_RUN_DONE') "
                           "and (select saas_ctx.platform_role from dual) = 'SUPER_ADMIN' order by deletion_id"),
          A.button("preview-run", "PREVIEW", "Generate preview", 20, "preview", hot=True),
          A.process_code("preview-run", "Generate row-count preview", 30, """declare
  l_status saas_deletion_queue.status%type; l_result clob;
begin
  saas_authz.assert_platform('SUPER_ADMIN');
  if :P8110_DELETION_ID is null then
    raise_application_error(-20001, 'Select a deletion queue entry.');
  end if;
  select status into l_status from saas_deletion_queue
   where deletion_id = :P8110_DELETION_ID for update;
  if l_status not in ('PENDING_REVIEW','DRY_RUN_DONE') then
    raise_application_error(-20001, 'Only pending review entries can be previewed.');
  end if;
  l_result := saas_lifecycle.dry_run(:P8110_DELETION_ID);
end;""", when_button="preview-run",
                         success="Preview generated. No business records were deleted."))
    q = """select deletion_id, substr(dry_run_report,1,4000) preview_summary
  from saas_deletion_queue
 where dry_run_at is not null
   and (select saas_ctx.platform_role from dual) = 'SUPER_ADMIN'"""
    # Convert CLOB to a bounded VARCHAR2 for report metadata.
    q = q.replace("substr(dry_run_report,1,4000)", "dbms_lob.substr(dry_run_report,1000,1)")
    p.add(X.ir_region("preview-results", "Stored preview excerpts", 40, q,
                      [("deletion_id", {"dt":"number"}), ("preview_summary", {})],
                      "deletion_id", export=False, page_id=8110))


def build():
    dashboard()
    for row in REPORTS:
        report(*row)
    return [(pid, title, "fa-shield") for pid, title, _, _, _ in REPORTS]
