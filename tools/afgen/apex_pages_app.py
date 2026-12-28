"""Workspace pages: global page, home dashboard, workspace selector, onboarding and the user's own profile."""
from apxw import ML, c, g
import apexgen as A
import apex_crud as X
import apex_pages_public as P


def global_page():
    """Page 0: environment ribbon on non-production installations (shown on every application page)."""
    ribbon = """begin
  if nvl(:AF_ENV, 'DEV') = 'PROD' or saas_ctx.user_id is null then return null; end if;
  return '<div class="af-env-ribbon" role="note">' || apex_escape.html(case :AF_ENV when 'TEST' then 'Test environment'
         else 'Development environment' end) || ' - data here is not production data</div>';
end;"""
    p = c("page", 0, name="Global Page")
    p.add(A.region_plsql("env-ribbon", "Environment", 1, ribbon, slot="body"))
    A.write_page(p)


def kpi(label, value_expr, hint_expr, icon):
    return (f"'<div class=\"af-kpi\"><span class=\"af-kpi__icon fa {icon}\" aria-hidden=\"true\"></span><div>"
            f"<span class=\"af-kpi__label\">{label}</span><strong class=\"af-kpi__value\">' || {value_expr} || "
            f"'</strong><span class=\"af-kpi__hint\">' || {hint_expr} || '</span></div></div>'")


def home():
    guard = "if saas_ctx.has_workspace = 'N' then\n  apex_util.redirect_url(apex_page.get_url(p_page => 9200));\nend if;"
    hero = """declare l_name varchar2(200); l_org varchar2(400); l_h number := to_number(to_char(sys_extract_utc(systimestamp), 'HH24'));
begin
  select full_name into l_name from saas_users where user_id = saas_ctx.user_id;
  select org_name into l_org from saas_tenants where tenant_id = saas_ctx.tenant_id;
  return '<div class="af-welcome"><div><span class="af-eyebrow">' || apex_escape.html(l_org) || '</span><h1>Welcome back, '
      || apex_escape.html(regexp_substr(l_name, '^\\S+')) || '</h1><p>Here is the state of your workspace today.</p></div>'
      || '<div class="af-welcome__actions"><a class="af-btn af-btn--primary" href="' || apex_page.get_url(p_page => 1000)
      || '"><span class="fa fa-sliders" aria-hidden="true"></span> Configuration</a></div></div>';
end;"""
    kpis = ("""declare l_t number := saas_ctx.tenant_id; l_days number := saas_subscription.days_remaining(l_t);
  l_plan varchar2(100); l_pct number := saas_onboard.progress_pct;
begin
  select p.plan_name into l_plan from saas_subscriptions s join saas_plans p on p.plan_id = s.plan_id
   where s.tenant_id = l_t and s.is_current = 'Y';
  return '<div class="af-kpis">' || """
            + kpi("Plan", "apex_escape.html(l_plan)",
                  "case when l_days is not null then l_days || ' days remaining' else 'no end date' end", "fa-credit-card")
            + " || " + kpi("Setup", "l_pct || '%'", "'of the setup checklist'", "fa-rocket")
            + " || " + kpi("Users", "saas_subscription.usage_value(l_t, 'USERS')",
                           "'of ' || nvl(to_char(saas_subscription.limit_value(l_t, 'USERS')), 'unlimited') || ' allowed'", "fa-users")
            + " || " + kpi("Branches", "saas_subscription.usage_value(l_t, 'BRANCHES')",
                           "'of ' || nvl(to_char(saas_subscription.limit_value(l_t, 'BRANCHES')), 'unlimited') || ' allowed'", "fa-map-marker")
            + """ || '</div>';
exception when no_data_found then return null;
end;""")
    setup = """declare l_next number := saas_onboard.next_step; l_pct number := saas_onboard.progress_pct; l_title varchar2(200); l_hint varchar2(400);
begin
  if l_next is null or nvl(saas_config.tenant_setting('SHOW_ONBOARDING'), 'Y') = 'N' then return null; end if;
  select title, hint into l_title, l_hint from json_table(saas_onboard.steps_json, '$[*]' columns (no number path '$.no',
         title varchar2(200) path '$.title', hint varchar2(400) path '$.hint')) where no = l_next;
  return '<section class="af-card af-setup-card"><div><span class="af-eyebrow">Next setup step - ' || l_pct || '% complete</span>'
      || '<h2>' || apex_escape.html(l_title) || '</h2><p>' || apex_escape.html(l_hint) || '</p>'
      || '<div class="af-progress" role="progressbar" aria-label="Setup progress" aria-valuemin="0" aria-valuemax="100" aria-valuenow="'
      || l_pct || '"><span style="width:' || l_pct || '%"></span></div></div><a class="af-btn af-btn--primary" href="'
      || apex_page.get_url(p_page => 9300) || '">Continue setup</a></section>';
end;"""
    activity = """declare l_out clob; l_n number := 0;
  procedure add(p in varchar2) is begin l_out := l_out || p; end;
begin
  add('<section class="af-card"><h2 class="af-section-title" style="margin-top:0">Recent activity</h2><ul class="af-activity">');
  for a in (select occurred_at, description from saas_activity_log_v order by occurred_at desc fetch first 6 rows only) loop
    l_n := l_n + 1;
    add('<li><span class="af-activity__time">' || to_char(a.occurred_at, 'YYYY-MM-DD HH24:MI') || ' UTC</span><span>'
     || apex_escape.html(a.description) || '</span></li>');
  end loop;
  if l_n = 0 then add('<li class="af-muted">Nothing recorded yet.</li>'); end if;
  add('</ul></section>');
  return l_out;
end;"""
    # Module catalogue uses the existing registry, not a duplicate hard-coded installation list.
    # A future module needs release approval, tenant enablement, entitlement, and a registered
    # non-modal landing page at the reserved range start before a link can appear.
    scope = """declare
  l_out clob;
  l_page number;
  l_state varchar2(80);
  l_enabled number;
  l_icon varchar2(60);
  procedure add(p in varchar2) is begin l_out := l_out || p; end;
begin
  if saas_ctx.has_workspace <> 'Y' then return null; end if;
  add('<section class="af-module-directory" aria-labelledby="af-modules-title"><div class="af-module-heading"><div><h2 id="af-modules-title">ERP modules</h2><p>Manage your organization in one workspace. Available modules follow your access permissions.</p></div></div><div class="af-module-grid">');
  for m in (select m.module_code,m.module_name,m.release_status,m.required_feature,m.description,m.icon_class,r.page_from
              from saas_modules m left join saas_page_ranges r on r.range_code=m.module_code
             order by m.display_order,m.module_code) loop
    l_page := null;
    l_state := 'Planned';
    if m.release_status = 'RELEASED' then
      l_state := 'Unavailable';
      if m.module_code = 'CONFIG' then
        l_enabled := 1;
      else
        select count(*) into l_enabled from cfg_module_settings
         where tenant_id=saas_ctx.tenant_id and module_code=m.module_code and is_enabled='Y';
      end if;
      if l_enabled > 0 and (m.required_feature is null or saas_subscription.has_feature(saas_ctx.tenant_id,m.required_feature)='Y') then
        select max(page_id) into l_page from saas_page_registry
         where page_id=m.page_from and (module_code=m.module_code or (m.module_code='CONFIG' and module_code='CORE' and page_area='CONFIG')) and is_modal='N'
           and access_type in ('WORKSPACE','PERMISSION');
        if l_page is not null and saas_authz.page_access_y(l_page)='Y' then
          l_state := 'Available';
        else
          l_page := null;
        end if;
      end if;
    end if;
    l_icon := case when regexp_like(m.icon_class,'^fa-[a-z0-9-]+$') then m.icon_class else 'fa-cubes' end;
    add('<article class="af-module-card" data-module="'||apex_escape.html_attribute(m.module_code)||'"><span class="af-module-icon fa '||apex_escape.html_attribute(l_icon)||'" aria-hidden="true"></span>'
        ||'<span class="af-module-state">'||apex_escape.html(l_state)||'</span><h3>'||apex_escape.html(m.module_name)||'</h3><p>'||apex_escape.html(m.description)||'</p>');
    if l_page is not null then
      add('<a class="af-btn af-btn--primary" href="'||apex_escape.html_attribute(apex_page.get_url(p_page=>l_page))||'">Open <span>'||apex_escape.html(m.module_name)||'</span></a>');
    end if;
    add('</article>');
  end loop;
  add('</div></section>');
  return l_out;
end;"""
    p = A.app_page(1, "Home", "HOME", "Home", "AUTHENTICATED")
    p.add(A.process_code("guard", "Require a workspace", 5, guard, point="beforeHeader"),
          A.region_plsql("hero", "Welcome", 5, hero),
          A.region_plsql("kpis", "Key figures", 10, kpis),
          A.region_plsql("setup", "Setup", 20, setup),
          A.region_plsql("activity", "Recent activity", 30, activity),
          A.region_plsql("scope", "ERP modules", 40, scope))
    A.write_page(p)


def workspace_selector():
    pid, F = 9200, "P9200"
    cards = """declare l_out clob; l_n number := 0;
  procedure add(p in varchar2) is begin l_out := l_out || p; end;
begin
  add('<div class="af-cfg-grid af-ws-grid">');
  for w in (select * from saas_my_workspaces_v order by org_name, company_name) loop
    l_n := l_n + 1;
    add('<button type="button" class="af-cfg-card af-ws-card' || case when w.tenant_id = saas_ctx.tenant_id
     and w.company_id = saas_ctx.company_id then ' is-current' end || '" data-ws="' || w.tenant_id || ':' || w.company_id || '">'
     || '<span class="af-cfg-card__icon"><span class="fa fa-building-o" aria-hidden="true"></span></span><span class="af-cfg-card__body">'
     || '<span class="af-cfg-card__eyebrow">' || apex_escape.html(nvl(w.plan_name, 'No plan')) || case when w.tenant_status <> 'ACTIVE'
        then ' - ' || w.tenant_status end || '</span><strong>' || apex_escape.html(w.org_name) || '</strong><span>'
     || apex_escape.html(w.company_name) || ' (' || apex_escape.html(w.company_code) || ')</span></span>'
     || '<span class="fa fa-angle-right af-cfg-card__go" aria-hidden="true"></span></button>');
  end loop;
  add('</div>');
  if l_n = 0 then
    return '<div class="af-empty"><span class="fa fa-building-o" aria-hidden="true"></span><h2>No active workspace</h2>'
        || '<p>Your account is not a member of an active workspace. If you were invited, open the link in the invitation '
        || 'email. Otherwise create a new workspace.</p><p><a class="af-btn af-btn--primary" href="' || apex_page.get_url(p_page => 9101)
        || '">Create a workspace</a></p></div>';
  end if;
  return l_out;
end;"""
    select = f"""declare l_t number := to_number(regexp_substr(:{F}_WS, '^[0-9]+')); l_c number := to_number(regexp_substr(:{F}_WS, '[0-9]+$'));
begin
  saas_ctx.set_workspace(l_t, l_c, null);   -- validates membership, tenant status and company access
end;"""
    onload = ("document.addEventListener('click', function (e) {\n"
              "  var b = e.target.closest('[data-ws]'); if (!b) return;\n"
              f"  apex.submit({{ request: 'SELECT', set: {{ {F}_WS: b.getAttribute('data-ws') }}, showWait: true }});\n"
              "});")
    p = A.app_page(pid, "Select Workspace", "SELECT-WORKSPACE", "Select a workspace", "AUTHENTICATED", onload=onload)
    p.add(A.region_static("head", "Header", 5, '<div class="af-page-head"><div class="af-page-head__icon"><span class="fa fa-exchange" '
                          'aria-hidden="true"></span></div><div class="af-page-head__text"><h1>Select a workspace</h1><p>Choose the '
                          'organization and company you want to work in. You can switch at any time from the top bar.</p></div></div>',
                          css="af-head-region"),
          A.region_plsql("cards", "Workspaces", 10, cards),
          A.c("pageItem", f"{F}_WS", type="hidden").add(
              g("layout", sequence=1, region="@cards", slot="regionBody"), g("settings", valueProtected=False)),
          A.process_code("select", "Select workspace", 10, select,
                         condition=g("serverSideCondition", type="request=Value", value="SELECT")),
          A.branch_page("home", "Go home", 10, 1))
    A.write_page(p)


def profile():
    pid, F = 9210, "P9210"
    load = f"""select full_name, email, phone, language_code, nvl(theme_pref, 'SYSTEM')
  into :{F}_FULL_NAME, :{F}_EMAIL, :{F}_PHONE, :{F}_LANGUAGE, :{F}_THEME
  from saas_users where user_id = saas_ctx.user_id;"""
    cols = [("login_id", {"type": "hidden", "dt": "number"}), ("occurred_at", {"heading": "When (UTC)"}),
            ("event_type", {"heading": "Event", "html": '<span class="af-badge af-badge--#EVENT_TYPE#">#EVENT_TYPE#</span>'}),
            ("ip_masked", {"heading": "Network (masked)"}), ("user_agent", {"heading": "Device"})]
    q = """select login_id, to_char(occurred_at, 'YYYY-MM-DD HH24:MI') occurred_at, event_type, ip_masked, user_agent
  from saas_my_login_history_v"""
    p = A.app_page(pid, "My Profile", "PROFILE", "My Profile", "AUTHENTICATED")
    card = lambda ident, name, seq, span=None, new_row=True: c("region", ident, name=name, type="staticContent").add(
        g("layout", sequence=seq, slot="body", columnSpan=span, startNewRow=None if new_row else False),
        g("appearance", template="@/standard", templateOptions="#DEFAULT#", cssClasses="af-form-card"))
    p.add(A.region_static("head", "Header", 5, '<div class="af-page-head"><div class="af-page-head__icon"><span class="fa fa-id-card-o" '
                          'aria-hidden="true"></span></div><div class="af-page-head__text"><h1>My profile</h1><p>Your name, '
                          'preferences, password and recent sign-ins.</p></div></div>', css="af-head-region"),
          card("details", "Personal details", 10, span=6),
          card("password", "Change password", 20, span=6, new_row=False),
          P.text(f"{F}_FULL_NAME", 10, "details", "Full name", maxlen=200),
          A.item(f"{F}_EMAIL", "displayOnly", 20, "details", "Email address",
                 appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#"}),
          P.text(f"{F}_PHONE", 30, "details", "Phone", required=False, maxlen=40),
          P.select(f"{F}_LANGUAGE", 40, "details", "Language", shared="m-languages"),
          P.select(f"{F}_THEME", 50, "details", "Theme", static="STATIC2:Follow my device;SYSTEM,Light;LIGHT,Dark;DARK"),
          A.button("save", "SAVE", "Save details", 10, "details", slot="next", hot=True),
          P.text(f"{F}_CURRENT", 10, "password", "Current password", ptype="password", maxlen=128, required=False),
          P.text(f"{F}_NEW", 20, "password", "New password", ptype="password", maxlen=128, required=False,
                 help_="At least 10 characters; a long passphrase is best."),
          P.text(f"{F}_CONFIRM", 30, "password", "Confirm new password", ptype="password", maxlen=128, required=False),
          A.button("change", "CHANGE_PASSWORD", "Change password", 10, "password", slot="next", hot=True),
          A.region_static("sessions", "Sessions", 30, '<p>Signed in on another device you no longer use? End all your other '
                          'sessions; this one stays signed in.</p>', template="@/standard"),
          A.button("signout", "SIGN_OUT_OTHERS", "Sign out other sessions", 10, "sessions", slot="next",
                   confirm="Sign out all your other sessions?"),
          A.region_static("install-app", "Install Al Fattah ERP", 35,
                          '<div class="af-form-card"><p>Use Al Fattah ERP from your device home screen. A connected, authenticated session is required for all business operations.</p>'
                          '<p><a class="t-Button t-Button--hot a-pwaInstall" href="#action$a-pwa-install"><span class="fa fa-download" aria-hidden="true"></span> Install app</a></p>'
                          '<p class="af-muted">If installation is not offered, use your browser’s Add to Home Screen option. Offline transactions and push notifications are not enabled.</p></div>',
                          template="@/standard"),
          X.ir_region("history", "My recent sign-ins", 40, q, cols, "login_id", page_id=pid, export=False,
                      no_data="No sign-ins recorded."),
          A.process_code("load", "Load profile", 10, load, point="beforeHeader"),
          A.process_code("save", "Save details", 10,
                         f"saas_config.update_my_profile(:{F}_FULL_NAME, :{F}_PHONE, :{F}_LANGUAGE, :{F}_THEME);\n:AF_THEME := :{F}_THEME;",
                         when_button="save", success="Your details were saved."),
          A.validation_fn("pw-required", "Password fields required", 10,
                          f"return :{F}_CURRENT is not null and :{F}_NEW is not null and :{F}_CONFIRM is not null;",
                          "Fill in all three password fields.", when_button="change"),
          P.msg_validation("pw-change", 20, f"saas_auth.change_password(:{F}_CURRENT, :{F}_NEW, :{F}_CONFIRM);", "change"),
          A.process_code("pw-done", "Password changed", 20,
                         f":{F}_CURRENT := null; :{F}_NEW := null; :{F}_CONFIRM := null;", when_button="change",
                         success="Your password was changed. Your other sessions were signed out."),
          A.process_code("signout", "Sign out other sessions", 30, "saas_config.sign_out_other_sessions;",
                         when_button="signout", success="Your other sessions were signed out."),
          A.branch_page("back", "Back", 10, pid))
    A.write_page(p)


def onboarding():
    pid = 9300
    guard = "if saas_ctx.has_workspace = 'N' then\n  apex_util.redirect_url(apex_page.get_url(p_page => 9200));\nend if;\nsaas_onboard.complete_if_done;"
    body = """declare l_out clob; l_pct number := saas_onboard.progress_pct; l_next number := saas_onboard.next_step;
  procedure add(p in varchar2) is begin l_out := l_out || p; end;
begin
  add('<div class="af-onb"><div class="af-onb__intro"><span class="af-eyebrow">Setup checklist</span><h1>'
   || case when l_next is null then 'Your workspace is ready' else 'Let''s set up your workspace' end || '</h1><p>'
   || case when l_next is null then 'Every setup step is complete. You can change any setting later in Configuration.'
           else 'Eleven short steps. Progress is calculated from what is actually configured, so you can do the steps in any order.' end
   || '</p><div class="af-progress" role="progressbar" aria-label="Setup progress" aria-valuemin="0" aria-valuemax="100" aria-valuenow="'
   || l_pct || '"><span style="width:' || l_pct || '%"></span></div><p class="af-muted">' || l_pct || '% complete</p></div>');
  add('<ol class="af-steps-list">');
  for s in (select * from json_table(saas_onboard.steps_json, '$[*]' columns (no number path '$.no', title varchar2(100) path '$.title',
                    hint varchar2(200) path '$.hint', page_id number path '$.page', done varchar2(5) path '$.done'))) loop
    add('<li class="' || case when s.done = 'true' then 'is-done' when s.no = l_next then 'is-next' end || '">'
     || '<span class="af-step-mark" aria-hidden="true">' || case when s.done = 'true' then '<span class="fa fa-check"></span>' else to_char(s.no) end
     || '</span><div><strong>' || apex_escape.html(s.title) || '</strong><span>' || apex_escape.html(s.hint) || '</span></div>'
     || case when s.done = 'true' then '<span class="af-badge af-badge--COMPLETED">Done</span>'
             when s.no in (1, 11) then null
             when saas_authz.page_access_y(s.page_id) = 'Y' then '<a class="af-btn' || case when s.no = l_next then ' af-btn--primary' end
               || '" href="' || apex_page.get_url(p_page => s.page_id) || '">' || case when s.no = l_next then 'Start' else 'Open' end
               || '<span class="u-vh"> ' || apex_escape.html(s.title) || '</span></a>'
             else '<span class="af-muted">Ask your administrator</span>' end || '</li>');
  end loop;
  add('</ol></div>');
  return l_out;
end;"""
    p = A.app_page(pid, "Getting Started Wizard", "ONBOARDING", "Set up your workspace", "AUTHENTICATED")
    p.add(A.process_code("guard", "Require a workspace", 5, guard, point="beforeHeader"),
          A.region_plsql("steps", "Setup", 10, body),
          A.region_static("actions", "Actions", 20, None, template="@/buttons-container"),
          A.button("begin", "BEGIN", "I have read the welcome - continue", 10, "actions", slot="next", hot=True,
                   condition=A.cond_expr("saas_onboard.step_done(1) = 'N'")),
          A.button("dismiss", "DISMISS", "Hide the checklist from Home", 20, "actions", slot="previous",
                   condition=A.cond_expr("saas_onboard.next_step is not null and nvl(saas_config.tenant_setting('SHOW_ONBOARDING'), 'Y') = 'Y'"
                                         " and saas_authz.can_y('SYS.GENERAL', 'EDIT') = 'Y'"),
                   confirm="Hide the setup checklist from Home? You can still open it from Help & Support."),
          A.process_code("begin", "Welcome done", 10, "saas_onboard.advance(2);", when_button="begin"),
          A.process_code("dismiss", "Hide checklist", 20, "saas_config.set_tenant_setting('SHOW_ONBOARDING', 'N');\nsaas_onboard.dismiss;",
                         when_button="dismiss", success="The checklist is hidden from Home."),
          A.branch_page("back", "Back", 20, pid))
    A.write_page(p)


def build():
    global_page()
    home()
    workspace_selector()
    profile()
    onboarding()
