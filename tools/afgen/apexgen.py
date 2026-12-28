"""APEXlang application generator for Al Fattah ERP — Configuration (Phase 01).

Writes a complete APEX 26.2 APEXlang source tree to apex/aferp-configuration/ and the
page-registry seed to src/database/seed/400_page_registry.sql.  Every page that is not
public is registered with the permission that protects it; the application-level
authorization scheme denies any page that is not registered (fail closed).

Run through tools/afgen/build.py.  Validate with SQLcl:  apex validate -input <dir>
"""
import pathlib
import shutil

from apxw import ML, Comp, Group, c, g, render, render_all

APP_ALIAS = "AL-FATTAH-ERP"
APP_NAME = "Al Fattah ERP"
APP_DIR_NAME = "aferp-configuration"
DEFAULT_APP_ID = 260101          # configurable at import time (apex import -id N)

ROOT = None
APP = None
REGISTRY = []                    # (page_id, name, area, module, screen_no, permission, access, modal)

def mark_svg(uid='afHdrG'):
    return MARK_SVG_T.replace('afHdrG', uid)


MARK_SVG_T = ('<svg viewBox="0 0 64 64" aria-hidden="true" focusable="false"><rect width="64" height="64" rx="14" fill="#101B2D"/>'
            '<defs><linearGradient id="afHdrG" gradientUnits="userSpaceOnUse" x1="13" y1="49" x2="50" y2="15">'
            '<stop offset="0" stop-color="#167E70"/><stop offset="1" stop-color="#32C7AF"/></linearGradient></defs>'
            '<g fill="none" stroke="url(#afHdrG)" stroke-width="6" stroke-linecap="round" stroke-linejoin="round">'
            '<path d="M13 49 L31 15 L50 15"/><path d="M31 15 L31 49"/><path d="M20.4 35 L45 35"/></g>'
            '<circle cx="48.5" cy="47.5" r="3.6" fill="#D1AB70"/></svg>')
MARK_SVG = MARK_SVG_T
LOGO_HTML = f'<span class="af-logo">{MARK_SVG}<span>Al Fattah <b>ERP</b></span></span>'


# ----------------------------------------------------------------------------- helpers
def register(page_id, name, area, module, access, permission=None, screen_no=None, modal=False):
    REGISTRY.append((page_id, name, area, module, screen_no, permission, access, "Y" if modal else "N"))


def write(rel, text):
    p = APP / rel
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(text)


def page_file(page_id, name):
    slug = "".join(ch.lower() if ch.isalnum() else "-" for ch in name)
    while "--" in slug:
        slug = slug.replace("--", "-")
    return f"pages/p{page_id:05d}-{slug.strip('-')}.apx"


def _fix_exec_ids(comp, page_id):
    """executionMappingIdentifier must be unique application-wide: derive it from page id + component."""
    for m in comp.members:
        if isinstance(m, Comp):
            if m.kind == "process":
                for gm in m.members:
                    if isinstance(gm, Group) and gm.name == "advanced" and "executionMappingIdentifier" in gm.props:
                        gm.props["executionMappingIdentifier"] = exec_id(page_id, m.ident)
            _fix_exec_ids(m, page_id)


def write_page(comp):
    _fix_exec_ids(comp, comp.ident)
    import ui_layout
    ui_layout.size(comp)
    old = list(APP.glob(f"pages/p{comp.ident:05d}-*.apx"))
    for f in old:
        f.unlink()
    write(page_file(comp.ident, comp.props.get("alias") or comp.props["name"]), render(comp))


def esc_html(s):
    return (str(s).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace('"', "&quot;"))


def plsql(text):
    return ML(text, "plsql")


def sql(text):
    return ML(text, "sql")


def html(text):
    return ML(text, "html")


def js(text):
    return ML(text, "javascript")


def cond_expr(expr):
    return g("serverSideCondition", type="expression", language="plsql", plsqlExpression=expr)


def layout(seq, slot="regionBody", region=None, **kw):
    return g("layout", sequence=seq, region=f"@{region}" if region else None, slot=slot, **kw)


def region_static(ident, name, seq, html_text, slot="body", template="@/blank-with-attributes-no-grid",
                  css=None, parent=None, layout_kw=None, **extra_groups):
    if parent and slot == "body":
        slot = "subRegions"
    members = [g("source", htmlCode=html(html_text)) if html_text else None,
               g("layout", sequence=seq, slot=slot, parentRegion=f"@{parent}" if parent else None, **(layout_kw or {})),
               g("appearance", template=template, templateOptions="#DEFAULT#", cssClasses=css)]
    for name_, grp in extra_groups.items():
        members.append(grp)
    r = c("region", ident, name=name, type="staticContent")
    r.add(*[m for m in members if m is not None])
    return r


def region_plsql(ident, name, seq, body, slot="body", template="@/blank-with-attributes-no-grid", css=None,
                 parent=None, items_to_submit=None, static_id=None):
    """Dynamic Content region: PL/SQL function body returning HTML (escaping is done in the PL/SQL)."""
    r = c("region", ident, name=name, type="dynamicContent")
    if parent and slot == "body":
        slot = "subRegions"
    r.add(g("source", language="plsql", plsqlFunctionBody=plsql(body), pageItemsToSubmit=items_to_submit),
          g("layout", sequence=seq, slot=slot, parentRegion=f"@{parent}" if parent else None),
          g("appearance", template=template, templateOptions="#DEFAULT#", cssClasses=css),
          g("advanced", staticId=static_id) if static_id else None)
    return r


def item(name, typ, seq, region, label=None, **groups):
    it = c("pageItem", name, type=typ)
    if label is not None:
        it.add(g("label", label=label, alignment="right"))
    it.add(g("layout", sequence=seq, region=f"@{region}", slot="regionBody", alignment="left"))
    for gname, props in groups.items():
        if props:
            it.add(g(gname, **props))
    return it


def hidden(name, seq, region, protect=True, value_protected=True):
    it = c("pageItem", name, type="hidden")
    it.add(g("layout", sequence=seq, region=f"@{region}", slot="regionBody"))
    it.add(g("settings", valueProtected=value_protected))
    if protect:
        it.add(g("security", sessionStateProtection="checksumRequiredSessionLevel"))
    return it


def button(ident, name, label, seq, region, slot="next", hot=False, action=None, target=None, icon=None,
           template="@/text", options="#DEFAULT#", condition=None, confirm=None, validate=True, db_action=None,
           css=None, static_id=None, confirm_style="danger"):
    b = c("button", ident, buttonName=name, label=label)
    b.add(g("layout", sequence=seq, region=f"@{region}", slot=slot))
    if icon and template == "@/text" and options == "#DEFAULT#":
        options = ["#DEFAULT#", "t-Button--iconLeft"]   # text-with-icon renders both icon slots; pick one
    b.add(g("appearance", buttonTemplate=("@/text-with-icon" if icon and template == "@/text" else template),
            hot=hot if hot else None, icon=icon, templateOptions=options, cssClasses=css))
    beh = {} if action == "definedByDynamicAction" else {"warnOnUnsavedChanges": "doNotCheck"}
    if action:
        beh["action"] = action
    if target:
        beh["target"] = target
    if not validate:
        beh["executeValidations"] = False
    if db_action:
        beh["databaseAction"] = db_action
    if confirm:
        beh["requiresConfirmation"] = True
    b.add(g("behavior", **beh))
    if confirm:
        b.add(g("confirmation", message=confirm, style=confirm_style))
    if condition:
        b.add(condition)
    if static_id:
        b.add(g("advanced", htmlDomId=static_id))
    return b


import zlib


def exec_id(*parts):
    """Deterministic numeric executionMappingIdentifier (required, unique per process)."""
    key = "|".join(str(p) for p in parts)
    return 9100000000000000000 + zlib.crc32(key.encode()) * 1000 + (len(key) % 1000)


def process_code(ident, name, seq, code, point=None, when_button=None, success=None, condition=None, error=None):
    p = c("process", ident, name=name, type="executeCode")
    p.add(g("source", plsqlCode=plsql(code)),
          g("execution", sequence=seq, point=point),
          g("advanced", executionMappingIdentifier=exec_id(ident, name, seq, point)))
    if success:
        p.add(g("successMessage", successMessage=success))
    if error:
        p.add(g("error", errorMessage=error))
    if when_button or condition:
        p.add(condition if condition else g("serverSideCondition", whenButtonPressed=f"@{when_button}"))
    return p


def validation_fn(ident, name, seq, body, message, item_name=None, when_button=None):
    v = c("validation", ident, name=name)
    v.add(g("execution", sequence=seq),
          g("validation", type="functionBodyReturningBoolean", language="plsql", plsqlFunctionBody=plsql(body)),
          g("error", errorMessage=message,
            displayLocation="inlineWithField" if item_name else "inlineInNotification",
            associatedItem=f"@{item_name}" if item_name else None))
    if when_button:
        v.add(g("serverSideCondition", whenButtonPressed=f"@{when_button}"))
    return v


def validation_err(ident, name, seq, body, when_button=None, item_name=None):
    """PL/SQL function body returning an error text (null = valid). The text comes from SAAS_MESSAGES."""
    v = c("validation", ident, name=name)
    v.add(g("execution", sequence=seq),
          g("validation", type="functionBody", language="plsql", plsqlFunctionBody=plsql(body)),
          g("error", displayLocation="inlineWithField" if item_name else "inlineInNotification",
            associatedItem=f"@{item_name}" if item_name else None))
    if when_button:
        v.add(g("serverSideCondition", whenButtonPressed=f"@{when_button}"))
    return v


def branch_page(ident, name, seq, page, when_button=None, point="afterProcessing", items=None, clear=None):
    tgt = {"page": page}
    if items:
        tgt["items"] = items
    if clear:
        tgt["clearCache"] = clear
    b = c("branch", ident, name=name)
    b.add(g("behavior", type="pageOrUrl", target=tgt),
          g("execution", sequence=seq, point=point))
    if when_button:
        b.add(g("serverSideCondition", whenButtonPressed=f"@{when_button}"))
    return b


def da_click_js(ident, name, seq, button_ident, code):
    d = c("dynamicAction", ident, name=name)
    d.add(g("execution", sequence=seq),
          g("when", event="click", selectionType="button", button=f"@{button_ident}"))
    d.add(c("action", "run-js", action="executeJsCode",
            *[g("settings", code=js(code)), g("execution", sequence=10, fireOnInit=False)]))
    return d


def public_page(page_id, name, alias, title, template="@/minimal-no-navigation", css_classes=None, members=(),
                inline_css=None, onload=None, help_text=None, focus=True, access_protection="argumentsMustHaveChecksum"):
    p = c("page", page_id, name=name, alias=alias, title=title)
    p.add(g("appearance", pageTemplate=template, templateOptions="#DEFAULT#", cssClasses=css_classes),
          g("navigation", cursorFocus="firstItemOnPage" if focus else "doNotFocusCursor", warnOnUnsavedChanges=False),
          g("security", authentication="public", pageAccessProtection=access_protection,
            formAutoComplete=False),
          g("css", inline=ML(inline_css, "css") if inline_css else None),
          g("javaScript", executeWhenPageLoads=js(onload) if onload else None),
          g("help", helpText=help_text) if help_text else None)
    p.add(*members)
    register(page_id, name, "PUBLIC", "CORE", "PUBLIC")
    return p


def app_page(page_id, name, alias, title, access, permission=None, area="APP", module="CORE", screen_no=None,
             members=(), modal=False, template=None, onload=None, inline_css=None, help_text=None, group=None,
             dialog_width="720"):
    p = c("page", page_id, name=name, alias=alias, title=title)
    if modal:
        p.add(g("appearance", pageMode="modalDialog", dialogTemplate="@/modal-dialog", templateOptions="#DEFAULT#"),
              g("dialog", chained=False, width=dialog_width, maxWidth="960", resizable=True))
    else:
        p.add(g("appearance", pageTemplate=template or "@/standard", templateOptions="#DEFAULT#"))
    p.add(g("navigation", warnOnUnsavedChanges=None),
          g("security", pageAccessProtection="argumentsMustHaveChecksum"),
          g("css", inline=ML(inline_css, "css") if inline_css else None),
          g("javaScript", executeWhenPageLoads=js(onload) if onload else None),
          g("help", helpText=help_text) if help_text else None)
    if group:
        p.props["pageGroup"] = f"@{group}"
    p.add(*members)
    register(page_id, name, area, module, access, permission, screen_no, modal)
    return p


# ----------------------------------------------------------------------------- shared components
def application():
    app = c("app", APP_ALIAS, name=APP_NAME, version="Phase 01 - Configuration modular QA 1.2")
    app.add(
        g("logo", type="custom", customHtml=LOGO_HTML),
        g("navigation", homeUrl={"page": 1}, loginUrl={"page": "LOGIN"}),
        g("navigationMenu", listTemplate="@/side-navigation-menu",
          templateOptions=["#DEFAULT#", "t-TreeNav--styleA", "js-defaultCollapsed"], list="@navigation-menu"),
        g("navigationBar", list="@navigation-bar", listTemplate="@/navigation-bar", templateOptions="#DEFAULT#"),
        g("userInterface", currentTheme="@universal-theme", globalPage=0, addBuiltWithApexToFooter=False,
          autoDismissSuccessMessages=True),
        g("databaseSession", initPlsqlCode=plsql("saas_ctx.init_request;"), cleanupPlsqlCode=plsql("saas_ctx.clear;")),
        g("security", allowBotAccess=False, referrerPolicy="strictOriginWhenCrossOrigin", htmlEscapingMode="extended",
          deepLinking=False, embedInFrames="deny", browserCache=False,
          httpResponseHeaders=ML("X-Content-Type-Options: nosniff\nPermissions-Policy: camera=(), microphone=(), geolocation=(), payment=()")),
        g("globalization", primaryLanguage="en", languageDerivedFrom="appPrimaryLanguage", autoTimeZone=True),
        g("appFormatMasks", date="DD-MON-YYYY", dateTime="DD-MON-YYYY HH24:MI", timestamp="DD-MON-YYYY HH24:MI",
          timestampTimeZone="DD-MON-YYYY HH24:MI TZR"),
        g("authentication", scheme="@al-fattah-custom"),
        g("authorization", scheme="@page-access", runOnPublicPages=False),
        g("sessionManagement", maxSessionLength=28800, maxSessionIdleTime=3600, sessionTimeoutWarning=300,
          rejoinSessions="false", sessionStateCommits="endOfRequest"),
        g("sessionStateProtection", enabled=True),
        g("errorHandling", defaultDisplayLocation="inlineWithFieldAndInNotification",
          errorHandlingFunctionName="saas_error.handle"),
        g("css", fileUrls="#APP_FILES#css/aferp#MIN#.css?v=1.2.0"),
        g("javaScript", fileUrls="#APP_FILES#js/aferp#MIN#.js?v=1.0.0"),
        g("progressiveWebApp", enable=True, appShortName="Al Fattah", installable=True, display="standalone", themeColor="#101B2D", backgroundColor="#F4F7FA"),
        g("reportPrinting", type="useInstanceSettings"),
        g("runtime", friendlyUrls=True, allowFeedback=False, debugging=False),
    )
    app.add(c("substitution", "APP_NAME", g("value", staticValue=APP_NAME)))
    app.add(c("substitution", "AF_TAGLINE", g("value", staticValue="One Platform. Limitless Possibilities.")))
    return app


def authentications():
    a = c("authentication", "al-fattah-custom", name="Al Fattah Custom (saas_auth)", type="custom")
    a.add(g("settings", authFunctionName="saas_auth.authenticate", sentryFunctionName="saas_auth.session_valid",
            postLogoutProcedureName="saas_auth.on_logout"),
          g("loginProcessing", postAuthenticationProcedureName="saas_auth.post_auth"),
          g("sessionNotValid", redirectTo="loginPage"),
          g("postLogout", redirectTo="url", url="f?p=&APP_ID.:LOGIN:0"),
          g("comments", comments="Credentials are verified by SAAS_AUTH (PBKDF2-SHA256 with pepper, generic failures, "
                                 "rate limits and lockout). The session sentry re-validates the server-side session row "
                                 "on every request."))
    return render(a)


AUTHZ = [
    ("page-access", "Page Access (page registry)", "return saas_authz.can_access_page(:APP_PAGE_ID);",
     "You do not have access to this page.", "perPageView"),
    ("authenticated", "Signed-in User", "return saas_ctx.user_id is not null;",
     "Please sign in to continue.", "perPageView"),
    ("has-workspace", "Workspace Selected", "return saas_ctx.has_workspace = 'Y';",
     "Select a workspace to continue.", "perPageView"),
    ("platform-admin", "Platform Administrator", "return saas_ctx.is_platform_admin = 'Y';",
     "This area is restricted to platform administrators.", "perPageView"),
    ("platform-super-admin", "Platform Super Administrator", "return saas_ctx.platform_role = 'SUPER_ADMIN';",
     "This action requires the platform super administrator role.", "perPageView"),
    ("workspace-owner", "Workspace Owner", "return saas_authz.is_owner = 'Y';",
     "Only the workspace owner can do this.", "perPageView"),
    # generic action schemes: the resource comes from the page registry entry of the current page
    ("page-create", "Page Permission: Create", "return saas_authz.page_perm_y(:APP_PAGE_ID, 'CREATE') = 'Y';",
     "You are not allowed to create records here.", "perPageView"),
    ("page-edit", "Page Permission: Edit", "return saas_authz.page_perm_y(:APP_PAGE_ID, 'EDIT') = 'Y';",
     "You are not allowed to change records here.", "perPageView"),
    ("page-deactivate", "Page Permission: Deactivate", "return saas_authz.page_perm_y(:APP_PAGE_ID, 'DEACTIVATE') = 'Y';",
     "You are not allowed to deactivate records here.", "perPageView"),
    ("page-manage", "Page Permission: Manage (delete)", "return saas_authz.page_perm_y(:APP_PAGE_ID, 'MANAGE') = 'Y';",
     "You are not allowed to delete records here.", "perPageView"),
    ("page-export", "Page Permission: Export",
     "return saas_authz.page_perm_y(:APP_PAGE_ID, 'EXPORT') = 'Y' and nvl(saas_config.tenant_setting('EXPORT_ALLOWED'), 'Y') = 'Y';",
     "You are not allowed to export data here.", "perPageView"),
]


def authorizations():
    out = []
    for ident, name, body, msg, ev in AUTHZ:
        a = c("authorization", ident, name=name, type="plSqlFunctionBody")
        a.add(g("settings", plsqlFunctionBody=plsql(body)), g("error", errorMessage=msg),
              g("advanced", evaluationType=ev))
        out.append(a)
    return render_all(out)


APP_ITEMS = ["AF_USER_NAME", "AF_WS_LABEL", "AF_THEME", "AF_ENV", "AF_IS_PLATFORM"]


def app_items():
    out = []
    for n in APP_ITEMS:
        out.append(c("appItem", n, g("security", sessionStateProtection="restricted")))
    return render_all(out)


def app_processes():
    load_shell = """
declare
  l_ws varchar2(400);
begin
  if saas_ctx.user_id is null then
    return;
  end if;
  select nvl(full_name, email), nvl(theme_pref, 'SYSTEM')
    into :AF_USER_NAME, :AF_THEME
    from saas_users where user_id = saas_ctx.user_id;
  if saas_ctx.tenant_id is not null then
    select t.org_name || nvl2(c.legal_name, ' / ' || nvl(c.trading_name, c.legal_name), null)
      into l_ws
      from saas_tenants t left join saas_companies c on c.company_id = saas_ctx.company_id and c.tenant_id = t.tenant_id
     where t.tenant_id = saas_ctx.tenant_id;
  end if;
  :AF_WS_LABEL := nvl(l_ws, 'Select workspace');
  :AF_ENV := saas_util.setting('ENVIRONMENT_TYPE');
  :AF_IS_PLATFORM := saas_ctx.is_platform_admin;
exception when no_data_found then
  null;
end;"""
    captcha = """
declare
  l_purpose varchar2(30) := upper(apex_application.g_x01);
  l_mode    varchar2(10) := case when upper(apex_application.g_x02) = 'TEXT' then 'ACCESSIBLE' else 'IMAGE' end;
  l_out     varchar2(32767);
begin
  if l_purpose not in ('LOGIN', 'REGISTER', 'FORGOT_PASSWORD') then
    l_purpose := 'LOGIN';
  end if;
  l_out := saas_captcha.issue(l_purpose, l_mode);
  apex_json.open_object;
  if l_mode = 'IMAGE' then
    apex_json.write('image', l_out);
    apex_json.write('prompt', 'Type the characters shown in the image.');
  else
    apex_json.write('image', '');
    apex_json.write('prompt', l_out);
  end if;
  apex_json.close_object;
end;"""
    theme = """
declare
  l_mode varchar2(10) := upper(apex_application.g_x01);
begin
  if l_mode in ('LIGHT', 'DARK', 'SYSTEM') and saas_ctx.user_id is not null then
    saas_ctx.begin_system;
    update saas_users set theme_pref = l_mode where user_id = saas_ctx.user_id;
    saas_ctx.end_system;
    :AF_THEME := l_mode;
  end if;
  htp.p('OK');
exception when others then
  saas_ctx.end_system;
  raise;
end;"""
    procs = [
        c("appProcess", "load-shell-context", g("execution", point="beforeHeader", sequence=10),
          g("source", location="localDatabase", language="plsql", plsqlCode=plsql(load_shell)),
          g("serverSideCondition", type="userIsAuthenticated"), name="Load shell context", type="executeCode"),
        c("appProcess", "AF_CAPTCHA_REFRESH", g("execution", point="ajaxCallback", sequence=10),
          g("source", location="localDatabase", language="plsql", plsqlCode=plsql(captcha)),
          name="AF_CAPTCHA_REFRESH", type="executeCode"),
        c("appProcess", "AF_SET_THEME", g("execution", point="ajaxCallback", sequence=20),
          g("source", location="localDatabase", language="plsql", plsqlCode=plsql(theme)),
          g("security", authorizationScheme="@authenticated"),
          name="AF_SET_THEME", type="executeCode"),
    ]
    return render_all(procs)


def theme():
    t = c("theme", "universal-theme", name="Universal Theme", themeNumber=42, baseTheme="ut-26.2")
    t.add(g("style", currentThemeStyle="@/Vita"),
          g("javaScript", fileUrls=["#APEX_FILES#libraries/apex/#MIN_DIRECTORY#widget.stickyWidget#MIN#.js?v=#APEX_VERSION#",
                                    "#THEME_FILES#js/theme42#MIN#.js?v=#APEX_VERSION#"]),
          g("css", fileUrls="#THEME_FILES#css/Core#MIN#.css?v=#APEX_VERSION#"),
          g("componentDefaults", page="@/standard", navigationBarList="@/navigation-bar", navigationMenuListPosition="side",
            navigationMenuListTop="@/top-navigation-menu", navigationMenuListSide="@/side-navigation-menu",
            loginPage="@/login", errorPage="@/login", printerFriendlyPage="@/standard", breadcrumb="@/breadcrumb",
            button="@/text", defaultLabel="@/optional-floating", optionalLabel="@/optional-floating",
            requiredLabel="@/required-floating", list="@/links-list", region="@/standard", classicReport="@/standard"),
          g("regionDefaults", breadcrumbs="@/title-bar", charts="@/standard", forms="@/standard", lists="@/standard",
            reports="@/standard", wizards="@/standard", interactiveReports="@/interactive-report"),
          g("dialogDefaults", dialogContentRegion="@/blank-with-attributes", dialogButtonRegion="@/buttons-container",
            dialogPage="@/modal-dialog"),
          g("icons", library="fontApex"),
          g("advanced", filePrefix="#APEX_FILES#themes/theme_42/26.2/", identifier="UNIVERSAL_THEME"))
    return render(t)


STATIC = [  # (served path, source relative to repo, mime)
    ("css/aferp.css", "src/ui/css/aferp.css", "text/css"),
    ("js/aferp.js", "src/ui/js/aferp.js", "application/javascript"),
    ("fonts/InterVariable.woff2", "brand/fonts/InterVariable.woff2", "font/woff2"),
    ("fonts/Inter-LICENSE.txt", "brand/fonts/Inter-LICENSE.txt", "text/plain"),
    ("brand/favicon.svg", "brand/favicon/favicon.svg", "image/svg+xml"),
    ("brand/favicon.ico", "brand/favicon/favicon.ico", "image/x-icon"),
    ("brand/apple-touch-icon.png", "brand/favicon/apple-touch-icon.png", "image/png"),
    ("brand/af-mark-tile.svg", "brand/logo/af-mark-tile.svg", "image/svg+xml"),
    ("brand/af-logo-horizontal-light.svg", "brand/logo/af-logo-horizontal-light.svg", "image/svg+xml"),
    ("brand/af-logo-horizontal-dark.svg", "brand/logo/af-logo-horizontal-dark.svg", "image/svg+xml"),
    ("icons/app-icon-192.png", "brand/favicon/icon-192.png", "image/png"),
    ("icons/app-icon-512.png", "brand/favicon/icon-512.png", "image/png"),
    ("icons/app-icon-32.png", None, "image/png"),
]


def static_files():
    out = []
    sf = APP / "shared-components" / "static-files"
    for served, src, mime in STATIC:
        dst = sf / served
        dst.parent.mkdir(parents=True, exist_ok=True)
        if src:
            shutil.copyfile(ROOT / src, dst)
        else:   # 32 px icon rendered from the favicon set
            from PIL import Image
            Image.open(ROOT / "brand/favicon/icon-192.png").resize((32, 32), Image.LANCZOS).save(dst)
        cs = "utf-8" if mime.startswith("text/") or mime in ("application/javascript", "image/svg+xml") else None
        out.append(c("file", served, mimeType=mime, charSet=cs))
    # minified copies are the same bytes (served when debug is off via #MIN#)
    for served, mime in (("css/aferp.min.css", "text/css"), ("js/aferp.min.js", "application/javascript")):
        base = served.replace(".min", "")
        shutil.copyfile(sf / base, sf / served)
        out.append(c("file", served, mimeType=mime, charSet="utf-8"))
    return render_all(out)


# ----------------------------------------------------------------------------- lists
def entry(ident, label, seq, page=None, url=None, icon=None, parent=None, authz=None, cond=None, current_pages=None,
          attrs=None):
    e = c("entry", ident, label=label)
    if icon:
        e.add(g("icon", imageIconCssClasses=icon))
    e.add(g("layout", sequence=seq, parentEntry=f"@{parent}" if parent else None))
    if page is not None:
        e.add(g("link", target={"page": page}))
    elif url is not None:
        e.add(g("link", target={"type": "url", "url": url}))
    if current_pages:
        e.add(g("isCurrent", type="pages", pages=[int(x) for x in str(current_pages).split(",")]))
    if authz:
        e.add(g("security", authorizationScheme=f"@{authz}"))
    if cond:
        e.add(cond)
    if attrs:
        e.add(g("userDefinedAttributes", **attrs))
    return e


def navigation_bar():
    lst = c("list", "navigation-bar", name="Navigation Bar")
    lst.add(
        entry("workspace", "&AF_WS_LABEL.", 10, page=9200, icon="fa-building-o",
              cond=g("serverSideCondition", type="userIsAuthenticated")),
        entry("help", "Help", 20, page=1530, icon="fa-question-circle-o",
              cond=cond_expr("saas_ctx.has_workspace = 'Y'")),
        entry("user", "&AF_USER_NAME.", 30, url="#", icon="fa-user-circle-o",
              cond=g("serverSideCondition", type="userIsAuthenticated"), attrs={"2": "has-username"}),
        entry("profile", "My Profile", 40, page=9210, parent="user", icon="fa-id-card-o",
              cond=cond_expr("saas_ctx.has_workspace = 'Y'")),
        entry("theme-light", "Light theme", 50, url="javascript:AF.setTheme('LIGHT');", parent="user", icon="fa-sun-o"),
        entry("theme-dark", "Dark theme", 60, url="javascript:AF.setTheme('DARK');", parent="user", icon="fa-moon-o"),
        entry("theme-system", "Use system theme", 70, url="javascript:AF.setTheme('SYSTEM');", parent="user", icon="fa-desktop"),
        entry("sep", "---", 80, url="separator", parent="user"),
        entry("switch", "Switch workspace", 90, page=9200, parent="user", icon="fa-exchange"),
        entry("sign-out", "Sign out", 100, url="&LOGOUT_URL.", parent="user", icon="fa-sign-out",
              cond=g("serverSideCondition", type="userIsAuthenticated")),
    )
    return render(lst)


def navigation_menu(cfg_sections, platform_pages):
    lst = c("list", "navigation-menu", name="Navigation Menu")
    def accessible(pages):
        return "(" + " or ".join(f"saas_authz.page_access_y({pid}) = 'Y'" for pid in pages) + ")"
    all_entries = [x["page"] for sec in cfg_sections for x in sec["children"]]
    lst.add(entry("home", "Home", 10, page=1, icon="fa-home"),
            entry("configuration", "Configuration", 20, url="#", icon="fa-sliders",
                  cond=cond_expr("saas_ctx.has_workspace = 'Y' and " + accessible([1000] + all_entries))),
            entry("cfg-overview", "Configuration overview", 10, page=1000, parent="configuration",
                  icon="fa-th-large", cond=cond_expr("saas_authz.page_access_y(1000) = 'Y'")))
    seq = 30
    for sec in cfg_sections:
        parent = f"cfg-{sec['key']}"
        lst.add(entry(parent, sec["title"], seq, url="#", parent="configuration", icon=sec["icon"],
                      cond=cond_expr(accessible([x["page"] for x in sec["children"]]))))
        for index, child in enumerate(sec["children"], 1):
            pid = child["page"]
            lst.add(entry(f"cfg-page-{pid}", child["title"], index * 10, page=pid, parent=parent,
                          current_pages=",".join(str(p) for p in child["pages"]),
                          cond=cond_expr(f"saas_authz.page_access_y({pid}) = 'Y'")))
        seq += 10
    lst.add(entry("onboarding", "Getting Started", 200, page=9300, icon="fa-rocket",
                  cond=cond_expr("saas_ctx.has_workspace = 'Y' and saas_onboard.progress_pct < 100")))
    lst.add(entry("platform", "Platform Admin", 300, page=8000, icon="fa-shield", authz="platform-super-admin"))
    seq = 310
    for pid, title, icon in platform_pages:
        lst.add(entry(f"plt-{pid}", title, seq, page=pid, parent="platform", icon=icon, authz="platform-super-admin"))
        seq += 10
    return render(lst)


# ----------------------------------------------------------------------------- build
def scaffold():
    write(".apex/apexlang.json", '{\n  "mmdVersion" : "26.2.0+3479"\n}\n')
    write("deployments/default.json",
          '{\n  "app" : {\n    "id" : %d,\n    "runtime" : {\n      "debugging" : false\n    }\n  }\n}\n' % DEFAULT_APP_ID)
    write("page-groups.apx", render_all([c("pageGroup", n, name=t) for n, t in (
        ("public", "Public"), ("workspace", "Workspace"), ("configuration", "Configuration"),
        ("platform", "Platform Administration"))]))
    write("shared-components/build-options.apx", render(c("buildOption", "commented-out", name="Commented Out")))
    write("shared-components/component-settings.apx", render_all([
        c("componentSetting", None, g("settings", uncheckedValue="N"), type="item", name="checkbox"),
        c("componentSetting", None, g("settings", onValue="Y"), type="item", name="switch"),
        c("componentSetting", None, type="region", name="interactiveReport"),
    ]))


def main(root):
    global ROOT, APP
    ROOT = pathlib.Path(root)
    APP = ROOT / "apex" / APP_DIR_NAME
    if APP.exists():
        shutil.rmtree(APP)
    REGISTRY.clear()
    import apex_pages_public as pub
    import apex_pages_app as wsp
    import apex_pages_config as cfg
    import apex_pages_platform as plt

    scaffold()
    write("application.apx", render(application()))
    write("shared-components/authentications.apx", authentications())
    write("shared-components/authorizations.apx", authorizations())
    write("shared-components/app-items.apx", app_items())
    write("shared-components/app-processes.apx", app_processes())
    write("shared-components/static-files.apx", static_files())
    write("shared-components/themes/universal-theme/theme.apx", theme())

    pub.build()
    wsp.build()
    sections = cfg.build()
    platform_pages = plt.build()
    write("shared-components/lists/navigation-bar.apx", navigation_bar())
    write("shared-components/lists/navigation-menu.apx", navigation_menu(sections, platform_pages))
    cfg.write_lovs()
    write_registry_seed()
    print("apexgen:", len(list((APP / "pages").glob("*.apx"))), "pages,", len(REGISTRY), "registry entries ->",
          APP.relative_to(ROOT))


def write_registry_seed():
    ids = [r[0] for r in REGISTRY]
    dup = {i for i in ids if ids.count(i) > 1}
    if dup:
        raise SystemExit(f"duplicate page ids: {sorted(dup)}")

    def q(v):
        return "null" if v is None else ("'" + str(v).replace("'", "''") + "'")
    lines = ["-- GENERATED by tools/afgen/apexgen.py (do not edit by hand).",
             "-- Page registry: every page of the configuration application with the access rule that protects it.",
             "-- Re-runnable: rows are merged by page id.",
             "set define off",
             "begin",
             "  saas_ctx.begin_system;",
             "  saas_audit.suppress_for_install(true);"]
    for pid, name, area, module, screen, perm, access, modal in sorted(REGISTRY):
        lines.append(
            "  merge into saas_page_registry d using (select %d page_id, %s page_name, %s page_area, %s module_code, "
            "%s screen_no, %s permission_code, %s access_type, %s is_modal from dual) s on (d.page_id = s.page_id) "
            "when matched then update set d.page_name = s.page_name, d.page_area = s.page_area, d.module_code = s.module_code, "
            "d.screen_no = s.screen_no, d.permission_code = s.permission_code, d.access_type = s.access_type, d.is_modal = s.is_modal "
            "when not matched then insert (page_id, page_name, page_area, module_code, screen_no, permission_code, access_type, is_modal) "
            "values (s.page_id, s.page_name, s.page_area, s.module_code, s.screen_no, s.permission_code, s.access_type, s.is_modal);"
            % (pid, q(name), q(area), q(module), q(screen), q(perm), q(access), q(modal)))
    lines += ["  delete from saas_page_registry where page_id not in (" + ", ".join(str(i) for i in sorted(ids)) + ")",
              "     and page_id < 20000;   -- future-phase pages (20000+) are left untouched",
              "  saas_audit.suppress_for_install(false);",
              "  saas_ctx.end_system;",
              "  commit;",
              "exception when others then",
              "  rollback;",
              "  saas_audit.suppress_for_install(false);",
              "  saas_ctx.end_system;",
              "  raise;",
              "end;",
              "/"]
    (ROOT / "src/database/seed/400_page_registry.sql").write_text("\n".join(lines) + "\n")
