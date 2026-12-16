"""Public pages: login, registration wizard, forgot password, pricing, platform admin initialization."""
from apxw import ML, c, g
import apexgen as A

ASIDE = """<div class="af-auth-aside-inner">
  <div class="af-logo">{logo}</div>
  <h2>One Platform. <em>Limitless Possibilities.</em></h2>
  <p>Set up your organization, companies and branches once, then grow into every module as it is released.</p>
  <ul class="af-auth-points">
    <li>Free Forever plan &mdash; no credit card required</li>
    <li>90 days of Premium features for new workspaces</li>
    <li>Your data is isolated per workspace and encrypted where it matters</li>
    <li>Built for international businesses: any country, currency and time zone</li>
  </ul>
  <div class="af-auth-foot">&copy; Al Fattah ERP</div>
</div>"""


def auth_shell(page_id, name, alias, title, heading, sub, form_members, extra_regions=(), onload=None, steps=None,
               css_extra=None, access_protection="argumentsMustHaveChecksum"):
    """Split-screen authentication page: brand panel + form panel (stacks on small screens)."""
    aside = A.region_static("brand-panel", "Brand Panel", 10, ASIDE.format(logo=A.mark_svg("afAsideG") + "<span>Al Fattah <b>ERP</b></span>"),
                            css="af-auth-aside", layout_kw={"columnSpan": 6})
    main = A.c("region", "form-panel", name="Form Panel", type="staticContent")
    head_html = (f'<div class="af-logo af-auth-mobile-logo">{A.mark_svg("afMobG")}<span>Al Fattah <b>ERP</b></span></div>'
                 + (steps or "") + f'<h1>{heading}</h1><p class="af-sub">{sub}</p>')
    main.add(A.g("source", htmlCode=A.html(head_html)),
             A.g("layout", sequence=20, slot="body", startNewRow=False, columnSpan=6),
             A.g("appearance", template="@/blank-with-attributes", templateOptions="#DEFAULT#",
                 cssClasses="af-auth-main af-auth-panel"))
    p = A.public_page(page_id, name, alias, title, css_classes="af-auth-page", onload=onload,
                      members=[aside, main, *extra_regions, *form_members], access_protection=access_protection)
    return p


def steps_html(current, labels):
    out = ['<ol class="af-steps" aria-label="Registration progress">']
    for i, lab in enumerate(labels, 1):
        cls = "is-done" if i < current else ("is-current" if i == current else "")
        aria = ' aria-current="step"' if i == current else ""
        out.append(f'<li class="{cls}"{aria}>{i}. {lab}</li>')
    out.append("</ol>")
    return "".join(out)


def captcha_region(purpose, page_prefix, seq, parent):
    """Server-rendered CAPTCHA challenge. A new single-use challenge is issued on every render."""
    body = f"""
declare
  l_img varchar2(32767);
begin
  l_img := saas_captcha.issue('{purpose}', 'IMAGE');
  return '<div class="af-captcha" role="group" aria-labelledby="af_cap_{purpose.lower()}_lbl">'
      || '<span id="af_cap_{purpose.lower()}_lbl" class="af-captcha-prompt">Security check</span>'
      || '<img id="af_cap_{purpose.lower()}" src="' || l_img || '" alt="Distorted characters for the security check. '
      || 'Use the text question link if you cannot read the image." width="240" height="80">'
      || '<span class="af-captcha-actions">'
      || '<button type="button" class="t-Button t-Button--small t-Button--noUI" '
      || 'onclick="AF.refreshCaptcha(''{purpose}'',''af_cap_{purpose.lower()}'',''{page_prefix}_CAPTCHA'',''IMAGE'')">'
      || '<span class="fa fa-refresh" aria-hidden="true"></span> New image</button>'
      || '<button type="button" class="t-Button t-Button--small t-Button--noUI" '
      || 'onclick="AF.refreshCaptcha(''{purpose}'',''af_cap_{purpose.lower()}'',''{page_prefix}_CAPTCHA'',''TEXT'')">'
      || '<span class="fa fa-font" aria-hidden="true"></span> Text question</button></span>'
      || '<span id="af_cap_{purpose.lower()}_prompt" class="af-captcha-help">Type the characters shown. Letters are not case sensitive.</span>'
      || '<span id="af_cap_{purpose.lower()}_live" class="af-sr-only" aria-live="polite"></span>'
      || '</div>';
end;"""
    return A.region_plsql("captcha", "Security Check", seq, body, slot="subRegions", parent=parent)


def captcha_item(page_prefix, seq, region):
    return A.item(f"{page_prefix}_CAPTCHA", "textField", seq, region, "Type the answer",
                  appearance={"template": "@/required-floating", "templateOptions": "#DEFAULT#", "width": 20},
                  validation={"valueRequired": True, "maxLength": 40},
                  advanced={"customAttributes": 'autocomplete="off" autocapitalize="characters" spellcheck="false"'},
                  sessionState={"storage": "request"})


def captcha_validation(purpose, page_prefix, seq, when_button):
    return A.validation_fn("captcha-valid", "Type the answer", seq,
                           f"return saas_captcha.verify('{purpose}', :{page_prefix}_CAPTCHA);",
                           "The security check answer is incorrect or has expired. A new challenge is shown; please try again.",
                           item_name=f"{page_prefix}_CAPTCHA", when_button=when_button)


# ------------------------------------------------------------------------------------------------ login
def login():
    P = "P9999"
    form = A.c("region", "login-form", name="Sign in", type="staticContent")
    form.add(A.g("layout", sequence=30, slot="subRegions", parentRegion="@form-panel"),
             A.g("appearance", template="@/blank-with-attributes", templateOptions="#DEFAULT#"))
    links = A.region_static("login-links", "Account Links", 60,
                            '<p class="af-row af-between af-auth-links">'
                            '<a href="f?p=&APP_ID.:9110:&SESSION.::NO:9110,9111,9112,9113::">Forgot password?</a>'
                            '<span>New here? <a href="f?p=&APP_ID.:9101:&SESSION.::NO:RP,9101,9102,9103,9104,9105::">Create a free workspace</a></span></p>'
                            '<p class="af-muted af-auth-legal"><a href="f?p=&APP_ID.:9100:&SESSION.">Plans &amp; pricing</a></p>',
                            slot="subRegions", parent="form-panel")
    members = [
        form,
        A.item(f"{P}_USERNAME", "textField", 10, "login-form", "Email address",
               appearance={"template": "@/required-floating", "templateOptions": "#DEFAULT#", "icon": "fa-envelope-o"},
               validation={"valueRequired": True, "maxLength": 320},
               advanced={"customAttributes": 'autocomplete="username" inputmode="email" autocapitalize="off" spellcheck="false"'},
               sessionState={"storage": "request"}),
        A.item(f"{P}_PASSWORD", "password", 20, "login-form", "Password",
               appearance={"template": "@/required-floating", "templateOptions": "#DEFAULT#", "icon": "fa-key"},
               validation={"valueRequired": True, "maxLength": 128},
               advanced={"customAttributes": 'autocomplete="current-password"'},
               sessionState={"storage": "request"}),
        captcha_region("LOGIN", P, 40, "form-panel"),
        A.c("region", "login-captcha-answer", name="Security Check Answer", type="staticContent").add(
            A.g("layout", sequence=45, slot="subRegions", parentRegion="@form-panel"),
            A.g("appearance", template="@/blank-with-attributes", templateOptions="#DEFAULT#")),
        captcha_item(P, 10, "login-captcha-answer"),
        A.item(f"{P}_REMEMBER", "checkbox", 20, "login-captcha-answer", "Remember my email on this device",
               appearance={"template": "@/hidden", "templateOptions": "#DEFAULT#"},
               sessionState={"storage": "request"}),
        A.item(f"{P}_PERSIST", "checkbox", 30, "login-captcha-answer", "Keep me signed in on this device",
               appearance={"template": "@/hidden", "templateOptions": "#DEFAULT#"},
               serverSideCondition={"type": "expression", "language": "plsql",
                                    "plsqlExpression": "apex_authentication.persistent_auth_enabled"},
               sessionState={"storage": "request"}),
        A.button("login", "LOGIN", "Sign in", 50, "login-captcha-answer", slot="next", hot=True,
                 css="af-btn-block", static_id="af-login-btn"),
        links,
        captcha_validation("LOGIN", P, 10, "login"),
        A.process_code("get-username-cookie", "Get username cookie", 10,
                       f":{P}_USERNAME := apex_authentication.get_login_username_cookie;\n"
                       f":{P}_REMEMBER := case when :{P}_USERNAME is not null then 'Y' end;",
                       point="beforeHeader"),
        A.process_code("set-username-cookie", "Set username cookie", 10,
                       f"apex_authentication.send_login_username_cookie(\n"
                       f"  p_username => lower(trim(:{P}_USERNAME)),\n"
                       f"  p_consent  => :{P}_REMEMBER = 'Y');", when_button="login"),
        A.process_code("login", "Login", 20,
                       f"apex_authentication.login(\n"
                       f"  p_username            => lower(trim(:{P}_USERNAME)),\n"
                       f"  p_password            => :{P}_PASSWORD,\n"
                       f"  p_set_persistent_auth => nvl(:{P}_PERSIST, 'N') = 'Y');", when_button="login"),
        A.c("process", "clear-page-cache", A.g("execution", sequence=30),
            A.g("advanced", executionMappingIdentifier=A.exec_id(9999, "clear-page-cache")),
            A.g("serverSideCondition", whenButtonPressed="@login"), name="Clear page cache", type="clearSessionState"),
    ]
    page = auth_shell(9999, "Login", "LOGIN", "Sign in | Al Fattah ERP", "Welcome back",
                      "Sign in to your Al Fattah ERP workspace.", members)
    A.write_page(page)



# ------------------------------------------------------------------------------------------------ shared bits
def form_region(ident, seq, parent="form-panel"):
    return A.c("region", ident, name=ident.replace("-", " ").title(), type="staticContent").add(
        A.g("layout", sequence=seq, slot="subRegions", parentRegion=f"@{parent}"),
        A.g("appearance", template="@/blank-with-attributes", templateOptions="#DEFAULT#"))


def text(name, seq, region, label, required=True, maxlen=200, attrs=None, icon=None, help_=None, ptype="textField",
         css=None, placeholder=None):
    return A.item(name, ptype, seq, region, label,
                  appearance={"template": "@/required-floating" if required else "@/optional-floating",
                              "templateOptions": "#DEFAULT#", "icon": icon, "valuePlaceholder": placeholder},
                  validation={"valueRequired": required, "maxLength": maxlen},
                  advanced={"customAttributes": attrs, "cssClasses": css},
                  help={"inlineHelpText": help_} if help_ else {})


def select(name, seq, region, label, lov_sql=None, shared=None, required=True, null_text="- Select -", static=None):
    lov = {"type": "sharedComponent", "lov": f"@{shared}"} if shared else (
        {"type": "staticValues", "staticValues": static} if static else {"type": "sqlQuery", "sqlQuery": A.sql(lov_sql)})
    lov.update({"displayExtraValues": False, "displayNullValue": True, "nullDisplayValue": null_text})
    return A.item(name, "selectList", seq, region, label,
                  appearance={"template": "@/required-floating" if required else "@/optional-floating",
                              "templateOptions": "#DEFAULT#"},
                  validation={"valueRequired": required}, lov=lov)


def actions(ident, seq, parent="form-panel"):
    """Button row: Back on the left, primary action on the right."""
    return A.c("region", ident, name="Actions", type="staticContent").add(
        A.g("layout", sequence=seq, slot="subRegions", parentRegion=f"@{parent}"),
        A.g("appearance", template="@/blank-with-attributes", templateOptions="#DEFAULT#", cssClasses="af-form-actions"))


def checkbox(name, seq, region, label_html):
    return A.item(name, "checkbox", seq, region, label_html,
                  appearance={"template": "@/hidden", "templateOptions": "#DEFAULT#"})


def msg_validation(ident, seq, call, when_button, item_name=None):
    """Runs a PL/SQL API; a raised [AF:...] error becomes the (localized, sanitized) validation message."""
    body = f"""begin
  {call}
  return null;
exception when others then
  return saas_error.message_for(sqlcode, sqlerrm, dbms_utility.format_error_backtrace);
end;"""
    return A.validation_err(ident, ident.replace("-", " ").title(), seq, body, when_button=when_button, item_name=item_name)


def guard(page_id, expr, target):
    """Before-header redirect when the visitor is not at the right step (server-side flow control)."""
    return A.process_code(f"guard-{page_id}", "Step guard", 5,
                          f"if not ({expr}) then\n  apex_util.redirect_url(apex_page.get_url(p_page => {target}));\nend if;",
                          point="beforeHeader")


REG_STEPS = ["Account", "Business", "Verify email", "Activate"]
INDUSTRIES = ("STATIC2:Agriculture;AGRICULTURE,Automotive;AUTOMOTIVE,Construction;CONSTRUCTION,Distribution & wholesale;DISTRIBUTION,"
              "Education;EDUCATION,Food & beverage;FOOD,Healthcare;HEALTHCARE,Hospitality;HOSPITALITY,Logistics;LOGISTICS,"
              "Manufacturing;MANUFACTURING,Non-profit;NON_PROFIT,Professional services;SERVICES,Real estate;REAL_ESTATE,"
              "Retail;RETAIL,Technology;TECHNOLOGY,Trading;TRADING,Other;OTHER")
SIZES = "STATIC2:1-10 people;1-10,11-50 people;11-50,51-200 people;51-200,201-1000 people;201-1000,More than 1000 people;1000+"


# ------------------------------------------------------------------------------------------------ registration
def reg_page(page_id, step, name, alias, heading, sub, members, guard_expr=None, guard_target=9101):
    m = list(members)
    if guard_expr:
        m.append(guard(page_id, guard_expr, guard_target))
    return auth_shell(page_id, name, alias, f"{name} | Al Fattah ERP", heading, sub, m,
                      steps=steps_html(step, REG_STEPS) if step else None)


def register_pages():
    # step 1 -- account
    P = "P9101"
    m = [form_region("reg-account", 30),
         text(f"{P}_FULL_NAME", 10, "reg-account", "Full name", maxlen=200, attrs='autocomplete="name"', icon="fa-user"),
         text(f"{P}_EMAIL", 20, "reg-account", "Work email", maxlen=320, icon="fa-envelope-o",
              attrs='autocomplete="email" inputmode="email" autocapitalize="off" spellcheck="false"'),
         text(f"{P}_PASSWORD", 30, "reg-account", "Create password", maxlen=128, ptype="password", icon="fa-key",
              attrs='autocomplete="new-password"', css="af-pw",
              help_="Use a long passphrase you do not use anywhere else. Longer is stronger."),
         text(f"{P}_CONFIRM", 40, "reg-account", "Confirm password", maxlen=128, ptype="password", icon="fa-key",
              attrs='autocomplete="new-password"'),
         A.button("next", "NEXT", "Continue", 50, "reg-account", hot=True, css="af-btn-block", static_id="af-next"),
         A.region_static("reg-links", "Links", 60,
                         '<p class="af-auth-links">Already have an account? <a href="f?p=&APP_ID.:LOGIN:&SESSION.">Sign in</a></p>',
                         slot="subRegions", parent="form-panel"),
         msg_validation("account-valid", 10,
                        f"saas_registration.step1_account(:{P}_EMAIL, :{P}_FULL_NAME, :{P}_PASSWORD, :{P}_CONFIRM);", "next"),
         A.branch_page("to-step-2", "Go to step 2", 10, 9102, when_button="next")]
    A.write_page(reg_page(9101, 1, "Create Account", "REGISTER", "Create your free workspace",
                          "No credit card required. Nothing is created until you verify your email.", m))

    # step 2 -- business
    P = "P9102"
    m = [form_region("reg-business", 30),
         text(f"{P}_ORG_NAME", 10, "reg-business", "Organization name", maxlen=200, icon="fa-sitemap",
              attrs='autocomplete="organization"'),
         text(f"{P}_COMPANY_NAME", 20, "reg-business", "First company legal name", maxlen=200, icon="fa-building-o",
              help_="You can add more companies later, within your plan limits."),
         select(f"{P}_COUNTRY", 30, "reg-business", "Country", shared="countries"),
         select(f"{P}_INDUSTRY", 40, "reg-business", "Industry", static=INDUSTRIES),
         select(f"{P}_SIZE", 50, "reg-business", "Team size", static=SIZES),
         select(f"{P}_LANGUAGE", 60, "reg-business", "Preferred language", shared="languages", required=False,
                null_text="English"),
         actions("reg-business-actions", 40),
         A.button("back", "BACK", "Back", 70, "reg-business-actions", slot="previous", action="redirectThisApp",
                  target={"page": 9101}),
         A.button("next", "NEXT", "Continue", 80, "reg-business-actions", hot=True, static_id="af-next"),
         msg_validation("business-valid", 10,
                        f"saas_registration.step2_business(:{P}_ORG_NAME, :{P}_COMPANY_NAME, :{P}_COUNTRY, :{P}_INDUSTRY, :{P}_SIZE, nvl(:{P}_LANGUAGE, 'en'));",
                        "next"),
         A.branch_page("to-step-3", "Go to step 3", 10, 9103, when_button="next")]
    A.write_page(reg_page(9102, 2, "Business Details", "REGISTER-BUSINESS", "Tell us about your business",
                          "This sets up your organization, first company, currency and time zone.", m,
                          guard_expr="saas_registration.current_step >= 2"))

    # step 3 -- consent + CAPTCHA, then send the code
    P = "P9103"
    m = [form_region("reg-consent", 30),
         A.region_static("consent-docs", "Legal Documents", 25,
                         '<p class="af-muted">Please read the <a href="f?p=&APP_ID.:9120:&SESSION." target="_blank" rel="noopener">'
                         'Terms of Service</a> and the <a href="f?p=&APP_ID.:9121:&SESSION." target="_blank" rel="noopener">'
                         'Privacy Notice</a> (they open in a new tab).</p>', slot="subRegions", parent="form-panel"),
         checkbox(f"{P}_TERMS", 10, "reg-consent", "I agree to the Terms of Service"),
         checkbox(f"{P}_PRIVACY", 20, "reg-consent", "I have read the Privacy Notice"),
         captcha_region("REGISTER", P, 40, "form-panel"),
         form_region("reg-captcha-answer", 45),
         captcha_item(P, 10, "reg-captcha-answer"),
         actions("reg-consent-actions", 50),
         A.button("back", "BACK", "Back", 70, "reg-consent-actions", slot="previous", action="redirectThisApp",
                  target={"page": 9102}),
         A.button("send", "SEND", "Send verification code", 80, "reg-consent-actions", hot=True, static_id="af-send"),
         captcha_validation("REGISTER", P, 10, "send"),
         msg_validation("send-code", 20, f"saas_registration.step3_send_code(:{P}_TERMS, :{P}_PRIVACY);", "send"),
         A.branch_page("to-step-4", "Go to step 4", 10, 9104, when_button="send")]
    A.write_page(reg_page(9103, 3, "Verify It Is You", "REGISTER-SECURITY", "Confirm and verify",
                          "We will email a 6-digit code to the address you entered.", m,
                          guard_expr="saas_registration.current_step >= 3", guard_target=9102))

    # step 4 -- enter the code, then provision
    P = "P9104"
    info = """declare
  l_left number := saas_registration.code_seconds_left;
  l_wait number := saas_registration.resend_wait;
begin
  return '<div class="af-callout af-callout--info"><span class="fa fa-envelope-o" aria-hidden="true"></span><div>'
      || 'If <strong>' || apex_escape.html(saas_registration.current_email_masked) || '</strong> can receive a new workspace, '
      || 'a 6-digit code is on its way. It expires in <strong><span data-af-countdown="' || l_left
      || '" data-af-done="0:00 - request a new code">' || l_left || '</span></strong>.'
      || ' <span class="af-muted">Check your spam folder if it does not arrive.</span></div></div>'
      || '<p class="af-muted af-mt-0" style="margin-top:12px">You can request a new code in '
      || '<span data-af-countdown="' || l_wait || '" data-af-enable="af-resend" data-af-done="a moment">' || l_wait || '</span>.</p>';
end;"""
    m = [A.region_plsql("code-info", "Code Information", 25, info, slot="subRegions", parent="form-panel"),
         form_region("reg-code", 30),
         text(f"{P}_CODE", 10, "reg-code", "6-digit code", maxlen=6, css="af-otp-input", icon="fa-shield",
              attrs='autocomplete="one-time-code" inputmode="numeric" pattern="[0-9]*"'),
         A.button("verify", "VERIFY", "Verify and create my workspace", 20, "reg-code", hot=True, css="af-btn-block",
                  static_id="af-verify"),
         A.button("resend", "RESEND", "Send a new code", 30, "reg-code", slot="next", validate=False,
                  static_id="af-resend", options=["#DEFAULT#", "t-Button--link"], template="@/text"),
         A.validation_fn("code-valid", "Code", 10, f"return saas_registration.step3_verify_code(:{P}_CODE);",
                         "The code is incorrect or has expired.", item_name=f"{P}_CODE", when_button="verify"),
         msg_validation("resend-code", 10, "saas_registration.resend_code;", "resend"),
         A.process_code("provision", "Create workspace", 10,
                        "declare l_tenant number; begin l_tenant := saas_registration.step4_provision; end;",
                        when_button="verify"),
         A.process_code("resent", "Code resent", 20, "null;", when_button="resend",
                        success="If the address can receive a new workspace, a new code has been sent."),
         A.branch_page("to-done", "Done", 10, 9105, when_button="verify"),
         A.branch_page("stay", "Stay", 20, 9104, when_button="resend")]
    p = reg_page(9104, 3, "Enter Verification Code", "REGISTER-VERIFY", "Check your email",
                 "Enter the code we sent to finish creating your workspace.", m,
                 guard_expr="saas_registration.current_step >= 3", guard_target=9103)
    A.write_page(p)

    # done
    done = """declare
  l_plan varchar2(10) := saas_registration.plan_offer;
begin
  if saas_registration.current_step < 4 then
    return '<div class="af-callout af-callout--warning">Your registration is not complete yet. '
        || '<a href="' || apex_page.get_url(p_page => 9101) || '">Start again</a>.</div>';
  end if;
  return '<div class="af-callout af-callout--success"><span class="fa fa-check-circle" aria-hidden="true"></span><div>'
      || '<strong>Your workspace is ready.</strong> '
      || case when l_plan = 'TRIAL'
              then 'You are on the 90-day Premium Trial. When it ends you move to the Free Forever plan automatically - '
                || 'there are no automatic charges.'
              else 'You are on the Free Forever plan. You can upgrade whenever you need more.' end
      || '</div></div>'
      || '<p style="margin-top:16px">Sign in with the email and password you just created. We will guide you through a short setup.</p>'
      || '<a class="af-btn af-btn--primary af-btn-block" href="' || apex_page.get_url(p_page => 'LOGIN') || '">Sign in to your workspace</a>';
end;"""
    A.write_page(reg_page(9105, 5, "Workspace Ready", "REGISTER-DONE", "Welcome to Al Fattah ERP",
                          "Everything is set up.", [A.region_plsql("done", "Done", 30, done, slot="subRegions", parent="form-panel")]))


# ------------------------------------------------------------------------------------------------ forgot password
def forgot_pages():
    P = "P9110"
    m = [form_region("fp-request", 30),
         text(f"{P}_EMAIL", 10, "fp-request", "Email address", maxlen=320, icon="fa-envelope-o",
              attrs='autocomplete="username" inputmode="email" autocapitalize="off" spellcheck="false"'),
         captcha_region("FORGOT_PASSWORD", P, 40, "form-panel"),
         form_region("fp-captcha-answer", 45),
         captcha_item(P, 10, "fp-captcha-answer"),
         A.button("send", "SEND", "Send reset code", 20, "fp-captcha-answer", hot=True, css="af-btn-block", static_id="af-send"),
         A.region_static("fp-links", "Links", 60,
                         '<p class="af-auth-links"><a href="f?p=&APP_ID.:LOGIN:&SESSION.">Back to sign in</a></p>',
                         slot="subRegions", parent="form-panel"),
         captcha_validation("FORGOT_PASSWORD", P, 10, "send"),
         msg_validation("request", 20, f"saas_auth.reset_request(:{P}_EMAIL);", "send"),
         A.branch_page("to-code", "Code", 10, 9111, when_button="send")]
    A.write_page(auth_shell(9110, "Forgot Password", "FORGOT-PASSWORD", "Reset password | Al Fattah ERP",
                            "Reset your password", "Enter your account email. If it belongs to an account, we will send a code.", m))

    P = "P9111"
    info = """declare
  l_left number := saas_auth.reset_seconds_left;
  l_wait number := saas_auth.reset_resend_wait;
begin
  return '<div class="af-callout af-callout--info"><div>If an account exists for that address, we sent a 6-digit code. '
      || 'It expires in <strong><span data-af-countdown="' || l_left || '" data-af-done="0:00">' || l_left || '</span></strong>.</div></div>'
      || '<p class="af-muted" style="margin-top:12px">You can request a new code in <span data-af-countdown="' || l_wait
      || '" data-af-enable="af-resend" data-af-done="a moment">' || l_wait || '</span>.</p>';
end;"""
    m = [A.region_plsql("code-info", "Code Information", 25, info, slot="subRegions", parent="form-panel"),
         form_region("fp-code", 30),
         text(f"{P}_CODE", 10, "fp-code", "6-digit code", maxlen=6, css="af-otp-input", icon="fa-shield",
              attrs='autocomplete="one-time-code" inputmode="numeric" pattern="[0-9]*"'),
         A.button("verify", "VERIFY", "Continue", 20, "fp-code", hot=True, css="af-btn-block", static_id="af-verify"),
         A.button("resend", "RESEND", "Send a new code", 30, "fp-code", slot="next", validate=False,
                  static_id="af-resend", options=["#DEFAULT#", "t-Button--link"], template="@/text"),
         A.validation_fn("code-valid", "Code", 10, f"return saas_auth.reset_verify_code(:{P}_CODE);",
                         "The code is incorrect or has expired.", item_name=f"{P}_CODE", when_button="verify"),
         msg_validation("resend-code", 10, "saas_auth.reset_resend;", "resend"),
         A.process_code("resent", "Code resent", 20, "null;", when_button="resend",
                        success="If an account exists for that address, a new code has been sent."),
         A.branch_page("to-new", "New password", 10, 9112, when_button="verify"),
         A.branch_page("stay", "Stay", 20, 9111, when_button="resend"),
         guard(9111, "saas_auth.reset_state in ('OTP_PENDING', 'AUTHORIZED')", 9110)]
    A.write_page(auth_shell(9111, "Reset Code", "RESET-CODE", "Reset password | Al Fattah ERP",
                            "Check your email", "Enter the code to continue.", m))

    P = "P9112"
    m = [form_region("fp-new", 30),
         text(f"{P}_PASSWORD", 10, "fp-new", "New password", maxlen=128, ptype="password", icon="fa-key",
              attrs='autocomplete="new-password"', css="af-pw",
              help_="Use a long passphrase. You cannot reuse a recent password."),
         text(f"{P}_CONFIRM", 20, "fp-new", "Confirm new password", maxlen=128, ptype="password", icon="fa-key",
              attrs='autocomplete="new-password"'),
         A.button("save", "SAVE", "Set new password", 30, "fp-new", hot=True, css="af-btn-block", static_id="af-save"),
         msg_validation("complete", 10, f"saas_auth.reset_complete(:{P}_PASSWORD, :{P}_CONFIRM);", "save"),
         A.branch_page("to-done", "Done", 10, 9113, when_button="save"),
         guard(9112, "saas_auth.reset_state = 'AUTHORIZED'", 9110)]
    A.write_page(auth_shell(9112, "New Password", "RESET-NEW", "Reset password | Al Fattah ERP",
                            "Choose a new password", "For your security, you will be signed out on other devices.", m))

    done = """begin
  if saas_auth.reset_state <> 'COMPLETED' then
    return '<div class="af-callout af-callout--warning">This reset is not complete. '
        || '<a href="' || apex_page.get_url(p_page => 9110) || '">Start again</a>.</div>';
  end if;
  return '<div class="af-callout af-callout--success"><div><strong>Your password has been changed.</strong> '
      || 'Other sessions were signed out. We also sent a confirmation email.</div></div>'
      || '<p style="margin-top:16px"><a class="af-btn af-btn--primary af-btn-block" href="'
      || apex_page.get_url(p_page => 'LOGIN') || '">Sign in</a></p>';
end;"""
    A.write_page(auth_shell(9113, "Password Changed", "RESET-DONE", "Password changed | Al Fattah ERP",
                            "All set", "You can now sign in with your new password.",
                            [A.region_plsql("done", "Done", 30, done, slot="subRegions", parent="form-panel")]))


# ------------------------------------------------------------------------------------------------ pricing
def plans_body(mode="public"):
    """PL/SQL that renders the plan cards from the database (public pricing page or workspace plan screen)."""
    body = """declare
  l_out clob;
  procedure add(p in varchar2) is begin l_out := l_out || p; end;
  function fmt_limit(p_code in varchar2, p_val in number) return varchar2 is
  begin
    if p_val is null then return 'Unlimited'; end if;
    if p_code = 'STORAGE_MB' then
      return case when p_val >= 1024 then to_char(p_val / 1024, 'FM999G990') || ' GB' else p_val || ' MB' end;
    end if;
    return to_char(p_val, 'FM999G999G990');
  end;
  function price(p_plan in number, p_period in varchar2) return varchar2 is
    l_amt saas_plan_prices.amount%type; l_custom varchar2(1);
  begin
    select amount, is_custom into l_amt, l_custom from (
      select amount, is_custom from saas_plan_prices
       where plan_id = p_plan and billing_period = p_period and currency_code = 'USD' and status = 'ACTIVE'
         and effective_from <= trunc(sysdate) and (effective_to is null or effective_to >= trunc(sysdate))
       order by version_no desc) where rownum = 1;
    if l_custom = 'Y' or l_amt is null then return 'Custom'; end if;
    return '$' || to_char(l_amt, 'FM999G990');
  exception when no_data_found then
    return null;
  end;
begin
  add('<div class="af-hero"><span class="af-eyebrow">Plans &amp; pricing (USD)</span><h1>Start Free. Grow Smarter.</h1>'
   || '<p>90 Days Premium Experience. Free Forever Available.</p>'
   || '<ul class="af-assurances"><li>No Credit Card Required</li><li>No Automatic Charges</li>'
   || '<li>Upgrade Only When You Need More</li></ul>'
   || '<div class="af-billing-toggle" role="group" aria-label="Billing period" data-af-billing-toggle="#af-plans">'
   || '<button type="button" data-billing="monthly" aria-pressed="true">Monthly</button>'
   || '<button type="button" data-billing="yearly" aria-pressed="false">Yearly</button></div></div>');
  add('<div id="af-plans" class="af-plans" data-billing="monthly">');
  for p in (select plan_id, plan_code, plan_name, plan_type, tagline, highlight_label
              from saas_plans where is_public = 'Y' and status = 'ACTIVE' order by display_order) loop
    add('<section class="af-card af-plan' || case when p.highlight_label is not null then ' is-featured' end
     || '" aria-labelledby="plan-' || p.plan_code || '">');
    if p.highlight_label is not null then
      add('<span class="af-badge af-badge--gold">' || apex_escape.html(p.highlight_label) || '</span>');
    end if;
    add('<h3 id="plan-' || p.plan_code || '">' || apex_escape.html(p.plan_name) || '</h3>'
     || '<p class="af-muted af-mt-0">' || apex_escape.html(p.tagline) || '</p>');
    if p.plan_type = 'FREE' then
      add('<div class="af-price">$0 <small>forever</small></div>');
    elsif p.plan_type = 'CUSTOM' then
      add('<div class="af-price">Custom</div>');
    else
      add('<div class="af-price af-monthly">' || price(p.plan_id, 'MONTHLY') || ' <small>/ month</small></div>'
       || '<div class="af-price af-yearly">' || price(p.plan_id, 'YEARLY') || ' <small>/ year</small></div>');
    end if;
    add('<ul>');
    for l in (select l.limit_code, l.limit_value from saas_plan_limits l
               where l.plan_id = p.plan_id
                 and l.version_no = (select max(version_no) from saas_plan_limits where plan_id = p.plan_id)
                 and l.limit_code in ('COMPANIES', 'BRANCHES', 'USERS', 'PRODUCTS', 'CUSTOMERS', 'SUPPLIERS', 'MONTHLY_TXN', 'STORAGE_MB')
               order by decode(l.limit_code, 'COMPANIES', 1, 'BRANCHES', 2, 'USERS', 3, 'PRODUCTS', 4, 'CUSTOMERS', 5,
                                              'SUPPLIERS', 6, 'MONTHLY_TXN', 7, 8)) loop
      add('<li><span>' || initcap(replace(replace(l.limit_code, 'MONTHLY_TXN', 'Transactions / month'), 'STORAGE_MB', 'Storage'))
       || '</span><strong>' || fmt_limit(l.limit_code, l.limit_value) || '</strong></li>');
    end loop;
    if p.plan_type = 'CUSTOM' then
      add('<li><span>Limits</span><strong>Agreed with you</strong></li>');
    end if;
    add('</ul>');
    if p.plan_type = 'FREE' then
      add('<a class="af-btn af-btn--primary" href="' || apex_page.get_url(p_page => 9101) || '">Start free</a>');
    elsif p.plan_type = 'CUSTOM' then
      add('<span class="af-btn" aria-disabled="true">Contact sales from your workspace</span>');
    else
      add('<a class="af-btn" href="' || apex_page.get_url(p_page => 9101) || '">Start 90-day trial</a>');
    end if;
    add('</section>');
  end loop;
  add('</div><p class="af-muted" style="text-align:center;padding:0 16px 48px">Prices in US dollars, excluding any applicable taxes. '
   || 'Online payment is not enabled yet: paid plans are arranged with our team, and nothing is ever charged automatically. '
   || 'Only modules that are released today are included; future modules are announced when they are available.</p>');
  return l_out;
end;"""
    if mode == "workspace":
        hero_start = body.index("  add('<div class=\"af-hero\">")
        hero_end = body.index("  add('<div id=\"af-plans\"")
        body = body[:hero_start] + WS_TOGGLE + body[hero_end:]
        cta_start = body.index("    if p.plan_type = 'FREE' then\n      add('<a class")
        cta_end = body.index("    add('</section>');")
        body = body[:cta_start] + WS_CTA + body[cta_end:]
        foot_start = body.index("  add('</div><p class=\"af-muted\"")
        foot_end = body.index("  return l_out;", foot_start)
        body = body[:foot_start] + "  add('</div>');\n" + body[foot_end:]
        body = body.replace("begin\n  add(", "begin\n  l_cur := saas_subscription.current_plan_code(saas_ctx.tenant_id);\n  add(", 1)
        body = body.replace("  l_out clob;", "  l_out clob;\n  l_cur varchar2(30);", 1)
    return body


WS_TOGGLE = """  add('<div class="af-billing-toggle af-billing-toggle--inline" role="group" aria-label="Billing period" data-af-billing-toggle="#af-plans">'
   || '<button type="button" data-billing="monthly" aria-pressed="true">Monthly</button>'
   || '<button type="button" data-billing="yearly" aria-pressed="false">Yearly</button></div>');
"""
WS_CTA = """    if p.plan_code = l_cur then
      add('<span class="af-btn" aria-disabled="true"><span class="fa fa-check" aria-hidden="true"></span> Your current plan</span>');
    elsif saas_authz.can_y('SUB.SUBSCRIPTION', 'MANAGE') = 'Y' then
      add('<a class="af-btn' || case when p.highlight_label is not null then ' af-btn--primary' end || '" href="'
       || apex_page.get_url(p_page => 1491, p_items => 'P1491_PLAN', p_values => p.plan_code) || '">'
       || case when p.plan_type = 'CUSTOM' then 'Talk to our team' else 'Request this plan' end || '</a>');
    end if;
"""


def pricing():
    body = plans_body("public")
    top = A.region_static("top", "Top Bar", 5,
                          '<header class="af-public-top"><a class="af-logo" href="f?p=&APP_ID.:LOGIN:&SESSION.">'
                          + A.mark_svg("afPriceG") + '<span>Al Fattah <b>ERP</b></span></a><nav>'
                          '<a class="af-btn" href="f?p=&APP_ID.:LOGIN:&SESSION.">Sign in</a>'
                          '<a class="af-btn af-btn--primary" href="f?p=&APP_ID.:9101:&SESSION.">Start free</a></nav></header>')
    A.write_page(A.public_page(9100, "Pricing", "PRICING", "Plans & Pricing | Al Fattah ERP", css_classes="af-public-page",
                               members=[top, A.region_plsql("plans", "Plans", 10, body)], focus=False))


# ------------------------------------------------------------------------------------------------ legal + admin init
def legal_pages():
    for pid, alias, title, key in ((9120, "TERMS", "Terms of Service", "TERMS_URL"), (9121, "PRIVACY", "Privacy Notice", "PRIVACY_URL")):
        body = f"""declare
  l_url varchar2(1000) := saas_util.setting('{key}');
begin
  return '<div class="af-card" style="max-width:760px;margin:48px auto"><h1>{title}</h1>'
      || case when l_url is not null
              then '<p>The current {title.lower()} is published at <a href="' || apex_escape.html_attribute(l_url) || '" rel="noopener">'
                || apex_escape.html(l_url) || '</a>.</p>'
              else '<p>The {title.lower()} has not been published by the operator of this installation yet. '
                || 'A platform administrator sets its address in System Settings ({key}).</p>' end
      || '<p class="af-muted">Version ' || apex_escape.html(saas_util.setting('TERMS_VERSION', '1.0')) || '</p></div>';
end;"""
        A.write_page(A.public_page(pid, title, alias, f"{title} | Al Fattah ERP", css_classes="af-public-page",
                                   members=[A.region_plsql("legal", title, 10, body)], focus=False))


def admin_init():
    P = "P9900"
    state = """begin
  if saas_platform.admin_init_open = 'Y' then
    return '<div class="af-callout af-callout--info"><div>Enter the one-time initialization token generated in the database '
        || '(see 05_ADMIN_INITIALIZATION.sql). It can be used once and expires quickly.</div></div>';
  end if;
  return '<div class="af-callout af-callout--warning"><div>Platform administrator initialization is closed on this installation.</div></div>';
end;"""
    m = [A.region_plsql("init-state", "State", 25, state, slot="subRegions", parent="form-panel"),
         form_region("init-form", 30),
         text(f"{P}_TOKEN", 10, "init-form", "Initialization token", maxlen=200, ptype="password", attrs='autocomplete="off"'),
         text(f"{P}_EMAIL", 20, "init-form", "Administrator email", maxlen=320, attrs='autocomplete="email"'),
         text(f"{P}_FULL_NAME", 30, "init-form", "Full name", maxlen=200),
         text(f"{P}_PASSWORD", 40, "init-form", "Password", maxlen=128, ptype="password", css="af-pw",
              attrs='autocomplete="new-password"'),
         text(f"{P}_CONFIRM", 50, "init-form", "Confirm password", maxlen=128, ptype="password",
              attrs='autocomplete="new-password"'),
         A.button("create", "CREATE", "Create platform administrator", 60, "init-form", hot=True, css="af-btn-block",
                  static_id="af-create",
                  condition=A.cond_expr("saas_platform.admin_init_open = 'Y'")),
         msg_validation("redeem", 10,
                        f"saas_platform.redeem_admin_init_token(:{P}_EMAIL, :{P}_TOKEN, :{P}_FULL_NAME, :{P}_PASSWORD, :{P}_CONFIRM);",
                        "create"),
         A.process_code("done", "Done", 10, "null;", when_button="create",
                        success="The platform administrator was created. Sign in to continue."),
         A.branch_page("to-login", "Login", 10, "LOGIN", when_button="create")]
    A.write_page(auth_shell(9900, "Platform Initialization", "PLATFORM-INIT", "Platform initialization | Al Fattah ERP",
                            "Initialize platform administration", "One-time setup for the operator of this installation.", m))


def build():
    login()
    register_pages()
    forgot_pages()
    pricing()
    legal_pages()
    admin_init()
