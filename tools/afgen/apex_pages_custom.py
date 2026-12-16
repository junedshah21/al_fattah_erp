"""Configuration screens that are not plain table maintenance (settings, organization profile, users and
invitations, API keys, email, scheduled tasks, performance, subscription, help and support), and the public
invitation acceptance page.

Every action calls a PL/SQL API that checks permissions itself (saas_config, saas_subscription ...); button
conditions only decide what is shown. Nothing here takes payments, shows fabricated data or reveals secrets.
"""
import apexgen as A
from apxw import c, g
import apex_crud as X
import apex_pages_public as P

SEQ_HEAD = 5


# ------------------------------------------------------------------------------------------------ helpers
def perm(action):
    return f"saas_authz.page_perm_y(:APP_PAGE_ID, '{action}') = 'Y'"


def head(no, title, desc, sec):
    return A.region_static("head", "Header", SEQ_HEAD, X.page_head(title, desc, sec[2], sec[3]),
                           template="@/blank-with-attributes-no-grid", css="af-head-region")


def card(ident, name, seq, html=None, parent=None, css=None, title=True, span=None, new_row=True):
    """A titled card region (standard template) that can hold items or static HTML."""
    r = c("region", ident, name=name, type="staticContent")
    r.add(g("source", htmlCode=A.html(html)) if html else None,
          g("layout", sequence=seq, slot="subRegions" if parent else "body", parentRegion=f"@{parent}" if parent else None,
            columnSpan=span, startNewRow=None if new_row else False),
          g("appearance", template="@/standard",
            templateOptions="#DEFAULT#" if title else ["#DEFAULT#", "t-Region--removeHeader js-removeLandmark"],
            cssClasses=css))
    return r


def note(ident, seq, html, kind="info", slot="body"):
    return A.region_static(ident, "Note", seq, f'<div class="af-callout af-callout--{kind}"><div>{html}</div></div>', slot=slot)


def dlg_buttons():
    return A.region_static("buttons", "Buttons", 90, None, slot="dialogFooter", template="@/buttons-container")


def cancel_button(label="Cancel"):
    return [A.button("cancel", "CANCEL", label, 10, "buttons", slot="close", action="definedByDynamicAction"),
            c("dynamicAction", "cancel-dialog", name="Cancel Dialog").add(
                g("execution", sequence=10), g("when", event="click", selectionType="button", button="@cancel"),
                c("action", "cancel", g("execution", sequence=10, fireOnInit=False), action="cancelDialog"))]


def close_dialog(page_id, requests):
    return c("process", "close", name="Close dialog", type="closeDialog").add(
        g("settings", showSuccessMessages=True),
        g("execution", sequence=90),
        g("advanced", executionMappingIdentifier=A.exec_id(page_id, "close")),
        g("serverSideCondition", type="requestIsContainedInValue", value=requests))


def refresh_on_close(region="report", ident="dialog-closed"):
    return c("dynamicAction", ident, name="Refresh after dialog").add(
        g("execution", sequence=10),
        g("when", event="apexafterclosedialog", selectionType="region", region=f"@{region}"),
        c("action", "refresh", g("affectedElements", selectionType="region", region=f"@{region}"),
          g("execution", sequence=10, fireOnInit=False), action="refresh"))


def create_button(target, label="Create", region="report", authz="@page-create", icon="fa-plus"):
    return A.button("create", "CREATE", label, 10, region, slot="rightOfInteractiveReportSearchBar", hot=True,
                    icon=icon, action="redirectThisApp", target={"page": target, "clearCache": str(target)},
                    condition=g("security", authorizationScheme=authz) if authz else None)


def modal(pid, title, resource, members, width="640"):
    p = A.app_page(pid, title, f"CFG-{pid}", title, "PERMISSION", permission=f"{resource}:VIEW", area="CONFIG",
                   modal=True, group="configuration", dialog_width=width)
    p.add(*[m for m in members if m is not None])
    return p


def page(pid, title, resource, no, members, alias=None):
    p = A.app_page(pid, title, alias or f"CFG-{no:02d}", title, "PERMISSION", permission=f"{resource}:VIEW",
                   area="CONFIG", screen_no=no, group="configuration")
    p.add(*[m for m in members if m is not None])
    return p


def ts(col, fmt="YYYY-MM-DD HH24:MI"):
    return f"to_char({col}, '{fmt}') {col}"


def hidden_item(name, seq, region, protect=True):
    return A.hidden(name, seq, region, protect=protect)


def display(name, seq, region, label):
    return A.item(name, "displayOnly", seq, region, label,
                  appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#"})


def textarea(name, seq, region, label, required=True, maxlen=4000, rows=5):
    return A.item(name, "textarea", seq, region, label,
                  appearance={"template": "@/required-floating" if required else "@/optional-floating",
                              "templateOptions": "#DEFAULT#", "height": rows},
                  settings={"autoHeight": True, "resizable": True},
                  validation={"valueRequired": required, "maxLength": maxlen})


def select_many(name, seq, region, label, shared, help_=None):
    return A.item(name, "selectMany", seq, region, label,
                  appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#"},
                  lov={"type": "sharedComponent", "lov": f"@{shared}"},
                  multipleValues={"type": "delimitedList", "separator": ","},
                  help={"inlineHelpText": help_} if help_ else {})


def api_process(ident, name, seq, code, when_button=None, success=None, requests=None):
    cond = (g("serverSideCondition", type="requestIsContainedInValue", value=requests) if requests else None)
    return A.process_code(ident, name, seq, code, when_button=when_button if not cond else None, success=success,
                          condition=cond)


# ------------------------------------------------------------------------------------------------ settings (18, 31)
def settings_screen(no, sec, title, resource, desc, security):
    pid = 1000 + 10 * no
    fid = pid + 1
    where = "category = 'Security'" if security else "category <> 'Security'"
    cols = [("setting_code", {"type": "hidden"}),
            ("category", {"heading": "Category"}),
            ("label", {"heading": "Setting"}),
            ("effective_value", {"heading": "Value"}),
            ("value_source", {"heading": "Source", "html": '<span class="af-badge af-badge--#VALUE_SOURCE#">#VALUE_SOURCE#</span>'}),
            ("default_value", {"heading": "Default"}),
            ("description", {"heading": "Description"})]
    q = ("select setting_code, category, label,\n"
         "       case data_type when 'BOOLEAN' then decode(effective_value, 'Y', 'Yes', 'N', 'No', effective_value)\n"
         "            else effective_value end effective_value,\n"
         "       value_source,\n"
         "       case data_type when 'BOOLEAN' then decode(default_value, 'Y', 'Yes', 'N', 'No', default_value)\n"
         "            else default_value end default_value, description, display_order\n"
         f"  from saas_tenant_settings_ui_v\n where {where}")
    ir = X.ir_region("report", title, 10, q, cols, "setting_code", link_page=fid,
                     link_items={f"P{fid}_CODE": "\\#SETTING_CODE#\\"}, page_id=pid,
                     default_cols=["category", "label", "effective_value", "value_source", "description"],
                     no_data="No settings in this area.")
    A.write_page(page(pid, title, resource, no, [head(no, title, desc, sec), ir, refresh_on_close()]))

    F = f"P{fid}"
    info = f"""declare l saas_tenant_settings_ui_v%rowtype;
begin
  select * into l from saas_tenant_settings_ui_v where setting_code = :{F}_CODE and {where};
  return '<p class="af-muted">' || apex_escape.html(l.description) || '</p><dl class="af-dl"><dt>Default</dt><dd>'
      || apex_escape.html(nvl(l.default_value, '-')) || '</dd><dt>Current</dt><dd>' || apex_escape.html(nvl(l.effective_value, '-'))
      || '</dd></dl>';
exception when no_data_found then return '<p>This setting is not available here.</p>';
end;"""
    load = f"""begin
  select data_type, label, effective_value into :{F}_TYPE, :{F}_LABEL, :{F}_VALUE
    from saas_tenant_settings_ui_v where setting_code = :{F}_CODE and {where};
  :{F}_BOOL := :{F}_VALUE; :{F}_LIST := :{F}_VALUE; :{F}_NUM := :{F}_VALUE; :{F}_TEXT := :{F}_VALUE;
exception when no_data_found then
  :{F}_TYPE := null;
end;"""
    save = f"""saas_config.set_tenant_setting(:{F}_CODE,
  case :{F}_TYPE when 'BOOLEAN' then :{F}_BOOL when 'LIST' then :{F}_LIST when 'NUMBER' then :{F}_NUM else :{F}_TEXT end);"""
    members = [
        A.region_plsql("info", "About this setting", 5, info, slot="contentBody"),
        c("region", "value", name="Value", type="staticContent").add(
            g("layout", sequence=10, slot="contentBody"),
            g("appearance", template="@/blank-with-attributes", templateOptions="#DEFAULT#", cssClasses="af-form")),
        dlg_buttons(),
        hidden_item(f"{F}_CODE", 1, "value"),
        hidden_item(f"{F}_TYPE", 2, "value"),
        hidden_item(f"{F}_VALUE", 3, "value", protect=False),
        display(f"{F}_LABEL", 5, "value", "Setting"),
        A.item(f"{F}_BOOL", "switch", 10, "value", "Enabled",
               appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#"},
               settings={"useDefaults": False, "onValue": "Y", "onLabel": "Yes", "offValue": "N", "offLabel": "No"},
               serverSideCondition={"type": "expression", "language": "plsql", "plsqlExpression": A.plsql(f":{F}_TYPE = 'BOOLEAN'")}),
        A.item(f"{F}_LIST", "selectList", 20, "value", "Value",
               appearance={"template": "@/required-floating", "templateOptions": "#DEFAULT#"},
               lov={"type": "sqlQuery", "sqlQuery": A.sql(
                   "select initcap(replace(s.column_value, '_', ' ')) d, s.column_value r\n"
                   "  from saas_setting_definitions d, table(apex_string.split(d.allowed_values, ',')) s\n"
                   f" where d.setting_code = :{F}_CODE"),
                    "displayExtraValues": False, "displayNullValue": False},
               serverSideCondition={"type": "expression", "language": "plsql", "plsqlExpression": A.plsql(f":{F}_TYPE = 'LIST'")}),
        A.item(f"{F}_NUM", "numberField", 30, "value", "Value",
               appearance={"template": "@/required-floating", "templateOptions": "#DEFAULT#"},
               validation={"valueRequired": True},
               serverSideCondition={"type": "expression", "language": "plsql", "plsqlExpression": A.plsql(f":{F}_TYPE = 'NUMBER'")}),
        A.item(f"{F}_TEXT", "textField", 40, "value", "Value",
               appearance={"template": "@/required-floating", "templateOptions": "#DEFAULT#"},
               validation={"valueRequired": True, "maxLength": 400},
               serverSideCondition={"type": "expression", "language": "plsql",
                                    "plsqlExpression": A.plsql(f":{F}_TYPE not in ('BOOLEAN', 'LIST', 'NUMBER')")}),
        *cancel_button(),
        A.button("save", "SAVE", "Save", 30, "buttons", slot="next", hot=True,
                 condition=A.cond_expr(f":{F}_TYPE is not null and {perm('EDIT')}")),
        A.process_code("load", "Load setting", 10, load, point="beforeHeader"),
        api_process("save", "Save setting", 10, save, when_button="save", success="Setting saved."),
        close_dialog(fid, "SAVE"),
    ]
    A.write_page(modal(fid, "Setting", resource, members, width="560"))


# ------------------------------------------------------------------------------------------------ 1 organization profile
def org_profile(sec):
    pid, F = 1010, "P1010"
    title, desc = "Organization Profile", "Name, logo, industry, contacts, address and regional defaults of your organization."
    cols = ["ORG_NAME", "INDUSTRY", "ORG_SIZE", "WEBSITE", "CONTACT_NAME", "CONTACT_EMAIL", "CONTACT_PHONE", "COUNTRY",
            "LANGUAGE", "TIME_ZONE", "CURRENCY", "DATE_FORMAT", "NUMBER_FORMAT", "ADDRESS1", "ADDRESS2", "CITY", "STATE",
            "POSTAL_CODE", "ROW_VERSION"]
    load = f"""begin
  select org_name, industry_code, org_size, website, contact_name, contact_email, contact_phone, country_code,
         language_code, time_zone, currency_code, date_format, number_format, address_line1, address_line2,
         city_name, state_name, postal_code, row_version
    into {', '.join(f':{F}_{x}' for x in cols)}
    from saas_tenant_profile_v;
end;"""
    save = f"""saas_config.update_org_profile(
  p_org_name => :{F}_ORG_NAME, p_industry => :{F}_INDUSTRY, p_org_size => :{F}_ORG_SIZE, p_website => :{F}_WEBSITE,
  p_contact_name => :{F}_CONTACT_NAME, p_contact_email => :{F}_CONTACT_EMAIL, p_contact_phone => :{F}_CONTACT_PHONE,
  p_country => :{F}_COUNTRY, p_language => :{F}_LANGUAGE, p_time_zone => :{F}_TIME_ZONE, p_currency => :{F}_CURRENCY,
  p_date_format => :{F}_DATE_FORMAT, p_number_format => :{F}_NUMBER_FORMAT, p_address1 => :{F}_ADDRESS1,
  p_address2 => :{F}_ADDRESS2, p_city => :{F}_CITY, p_state => :{F}_STATE, p_postal_code => :{F}_POSTAL_CODE,
  p_row_version => :{F}_ROW_VERSION);"""
    logo_info = """declare l saas_tenant_profile_v%rowtype;
begin
  select * into l from saas_tenant_profile_v;
  return '<dl class="af-dl"><dt>Workspace</dt><dd>' || apex_escape.html(l.workspace_slug) || '</dd><dt>Status</dt><dd>'
      || '<span class="af-badge af-badge--' || l.status || '">' || l.status || '</span></dd><dt>Logo</dt><dd>'
      || case when l.logo_bytes > 0 then apex_escape.html(l.logo_filename) || ' (' || round(l.logo_bytes / 1024) || ' KB)'
              else 'No logo uploaded yet' end
      || '</dd><dt>Created</dt><dd>' || to_char(l.created_at, 'YYYY-MM-DD') || ' UTC</dd><dt>Last updated</dt><dd>'
      || case when l.updated_at is null then '-' else to_char(l.updated_at, 'YYYY-MM-DD HH24:MI') || ' UTC' end || '</dd></dl>';
end;"""
    logo_save = f"""for f in (select blob_content, mime_type, filename from apex_application_temp_files where name = :{F}_LOGO) loop
  saas_config.set_org_logo(f.blob_content, f.mime_type, f.filename);
end loop;"""
    members = [
        head(1, title, desc, sec),
        A.region_static("cols", "Columns", 8, None, template="@/blank-with-attributes"),
        card("org", "Organization", 10, parent="cols", css="af-form-card", span=6),
        card("regional", "Regional defaults", 20, parent="cols", css="af-form-card", span=6, new_row=False),
        card("contact", "Contact & address", 30, parent="cols", css="af-form-card", span=6),
        card("logo", "Logo & workspace", 40, parent="cols", css="af-form-card", span=6, new_row=False),
        A.region_plsql("logo-info", "Workspace details", 5, logo_info, parent="logo"),
        P.text(f"{F}_ORG_NAME", 10, "org", "Organization name", maxlen=200),
        P.select(f"{F}_INDUSTRY", 20, "org", "Industry", static=P.INDUSTRIES, required=False),
        P.select(f"{F}_ORG_SIZE", 30, "org", "Organization size", static=P.SIZES, required=False),
        P.text(f"{F}_WEBSITE", 40, "org", "Website", required=False, maxlen=300, placeholder="https://"),
        P.text(f"{F}_CONTACT_NAME", 10, "contact", "Contact person", required=False, maxlen=200),
        P.text(f"{F}_CONTACT_EMAIL", 20, "contact", "Contact email", required=False, maxlen=320),
        P.text(f"{F}_CONTACT_PHONE", 30, "contact", "Contact phone", required=False, maxlen=40),
        P.text(f"{F}_ADDRESS1", 40, "contact", "Address line 1", required=False, maxlen=200),
        P.text(f"{F}_ADDRESS2", 50, "contact", "Address line 2", required=False, maxlen=200),
        P.text(f"{F}_CITY", 60, "contact", "City", required=False, maxlen=100),
        P.text(f"{F}_STATE", 70, "contact", "State / province", required=False, maxlen=100),
        P.text(f"{F}_POSTAL_CODE", 80, "contact", "Postal code", required=False, maxlen=20),
        P.select(f"{F}_COUNTRY", 10, "regional", "Country", shared="m-countries"),
        P.select(f"{F}_LANGUAGE", 20, "regional", "Language", shared="m-languages"),
        P.select(f"{F}_TIME_ZONE", 30, "regional", "Time zone", shared="m-time-zones"),
        P.select(f"{F}_CURRENCY", 40, "regional", "Base currency", shared="m-currencies"),
        P.select(f"{F}_DATE_FORMAT", 50, "regional", "Date format", shared="m-date-formats", required=False),
        P.select(f"{F}_NUMBER_FORMAT", 60, "regional", "Number format", required=False, lov_sql=
                 "select d, r from (select '1,234.56' d, '1,234.56' r, 1 o from dual union all select '1.234,56', '1.234,56', 2 from dual"
                 " union all select '1 234,56', '1 234,56', 3 from dual union all select '1''234.56', '1''234.56', 4 from dual"
                 " union all select '12,34,567.89', '12,34,567.89', 5 from dual) order by o"),
        hidden_item(f"{F}_ROW_VERSION", 90, "org"),
        A.item(f"{F}_LOGO", "fileUpload", 20, "logo", "Upload a new logo",
               display={"displayAs": "inlineDropzone", "dropzoneTitle": "Drop a logo here or browse",
                        "dropzoneDesc": "PNG, JPEG or WebP, up to 1 MB"},
               storage={"type": "appTempFiles", "purgeFileAt": "endOfRequest", "fileTypes": "image/png,image/jpeg,image/webp",
                        "maxFileSize": 1024},
               appearance={"template": "@/optional-above", "templateOptions": "#DEFAULT#"}),
        A.button("upload", "UPLOAD_LOGO", "Upload logo", 30, "logo", slot="next", icon="fa-upload",
                 condition=A.cond_expr(perm("EDIT"))),
        A.region_static("actions", "Actions", 50, None, template="@/buttons-container"),
        A.button("save", "SAVE", "Save profile", 10, "actions", slot="next", hot=True, icon="fa-check",
                 condition=A.cond_expr(perm("EDIT"))),
        A.process_code("load", "Load profile", 10, load, point="beforeHeader"),
        api_process("save", "Save profile", 10, save, when_button="save", success="Organization profile saved."),
        api_process("upload", "Save logo", 20, logo_save, when_button="upload", success="Logo uploaded."),
        A.validation_fn("logo-required", "Logo file required", 10, f"return :{F}_LOGO is not null;",
                        "Choose a logo file to upload.", item_name=f"{F}_LOGO", when_button="upload"),
        A.branch_page("back", "Back to profile", 10, pid),
    ]
    A.write_page(page(pid, title, "ORG.PROFILE", 1, members))


# ------------------------------------------------------------------------------------------------ 13 users
def users(sec):
    pid, fid = 1130, 1131
    title, desc = "User Management", "People in your workspace, their status and last sign-in."
    cols = [("user_id", {"type": "hidden", "dt": "number"}), ("full_name", {"heading": "Name"}),
            ("email", {"heading": "Email"}),
            ("is_owner", {"heading": "Owner", "html": '<span class="af-yn af-yn--#IS_OWNER#">#IS_OWNER#</span>'}),
            ("roles", {"heading": "Roles"}),
            ("membership_status", {"heading": "Status", "html": X.status_html("MEMBERSHIP_STATUS")}),
            ("last_login_at", {"heading": "Last sign-in (UTC)"}), ("joined_at", {"heading": "Joined (UTC)"})]
    q = """select d.user_id, d.full_name, d.email, d.is_owner,
       (select listagg(distinct a.role_name, ', ') within group (order by a.role_name)
          from saas_user_access_v a where a.email = d.email and a.role_status = 'ACTIVE') roles,
       d.membership_status, to_char(d.last_login_at, 'YYYY-MM-DD HH24:MI') last_login_at,
       to_char(d.joined_at, 'YYYY-MM-DD') joined_at
  from saas_tenant_user_directory_v d"""
    ir = X.ir_region("report", title, 10, q, cols, "user_id", link_page=fid,
                     link_items={f"P{fid}_USER_ID": "\\#USER_ID#\\"}, page_id=pid, no_data="No members yet.")
    members = [head(13, title, desc, sec), ir,
               A.button("invite", "INVITE", "Invite people", 10, "report", slot="rightOfInteractiveReportSearchBar",
                        hot=True, icon="fa-user-plus", action="redirectThisApp", target={"page": 1141, "clearCache": "1141"},
                        condition=A.cond_expr("saas_authz.can_y('USR.INVITATION', 'CREATE') = 'Y'")),
               refresh_on_close()]
    A.write_page(page(pid, title, "USR.USER", 13, members))

    F = f"P{fid}"
    load = f"""select membership_status, is_owner, case when user_id = saas_ctx.user_id then 'Y' else 'N' end
  into :{F}_STATUS, :{F}_OWNER, :{F}_SELF
  from saas_tenant_user_directory_v where user_id = :{F}_USER_ID;"""
    info = f"""declare l saas_tenant_user_directory_v%rowtype; l_roles varchar2(4000);
begin
  select * into l from saas_tenant_user_directory_v where user_id = :{F}_USER_ID;
  select listagg(role_name || nvl2(company_name, ' - ' || company_name, null) || nvl2(branch_name, ' / ' || branch_name, null), '; ')
         within group (order by role_name)
    into l_roles from saas_user_access_v where email = l.email and role_status = 'ACTIVE';
  return '<dl class="af-dl"><dt>Name</dt><dd>' || apex_escape.html(l.full_name) || '</dd><dt>Email</dt><dd>'
      || apex_escape.html(l.email) || '</dd><dt>Status</dt><dd><span class="af-badge af-badge--' || l.membership_status || '">'
      || l.membership_status || '</span>' || case when l.is_owner = 'Y' then ' <span class="af-badge af-badge--gold">Owner</span>' end
      || '</dd><dt>Roles</dt><dd>' || apex_escape.html(nvl(l_roles, 'No active role')) || '</dd><dt>Last sign-in</dt><dd>'
      || case when l.last_login_at is null then 'Never' else to_char(l.last_login_at, 'YYYY-MM-DD HH24:MI') || ' UTC' end || '</dd><dt>Joined</dt><dd>'
      || nvl(to_char(l.joined_at, 'YYYY-MM-DD') , '-') || '</dd></dl>'
      || case when l.is_owner = 'Y' then '<p class="af-muted">The workspace owner cannot be suspended.</p>'
              when l.user_id = saas_ctx.user_id then '<p class="af-muted">You cannot change your own access.</p>' end;
exception when no_data_found then return '<p>This member is not part of your workspace.</p>';
end;"""
    can = f":{F}_OWNER = 'N' and :{F}_SELF = 'N' and {perm('DEACTIVATE')}"
    members = [
        A.region_plsql("info", "Member", 5, info, slot="contentBody"),
        c("region", "hold", name="Hidden", type="staticContent").add(
            g("layout", sequence=10, slot="contentBody"),
            g("appearance", template="@/blank-with-attributes", templateOptions="#DEFAULT#")),
        dlg_buttons(),
        hidden_item(f"{F}_USER_ID", 1, "hold"), hidden_item(f"{F}_STATUS", 2, "hold"),
        hidden_item(f"{F}_OWNER", 3, "hold"), hidden_item(f"{F}_SELF", 4, "hold"),
        *cancel_button("Close"),
        A.button("access", "ACCESS", "Roles & access", 20, "buttons", slot="next", action="redirectThisApp",
                 target={"page": 1160}, condition=A.cond_expr("saas_authz.can_y('USR.ACCESS', 'VIEW') = 'Y'")),
        A.button("suspend", "SUSPEND", "Suspend", 30, "buttons", slot="next",
                 options=["#DEFAULT#", "t-Button--danger"], confirm="Suspend this member? Their open sessions in this workspace end immediately.",
                 condition=A.cond_expr(f":{F}_STATUS = 'ACTIVE' and {can}")),
        A.button("reactivate", "REACTIVATE", "Reactivate", 40, "buttons", slot="next", hot=True,
                 condition=A.cond_expr(f":{F}_STATUS = 'SUSPENDED' and {can}")),
        A.process_code("load", "Load member", 10, load, point="beforeHeader"),
        api_process("suspend", "Suspend", 10, f"saas_config.set_member_status(:{F}_USER_ID, 'SUSPENDED');",
                    when_button="suspend", success="Member suspended."),
        api_process("reactivate", "Reactivate", 20, f"saas_config.set_member_status(:{F}_USER_ID, 'ACTIVE');",
                    when_button="reactivate", success="Member reactivated."),
        close_dialog(fid, "SUSPEND,REACTIVATE"),
    ]
    A.write_page(modal(fid, "Member", "USR.USER", members, width="600"))


# ------------------------------------------------------------------------------------------------ 14 invitations
def invitations(sec):
    pid, nid, did = 1140, 1141, 1142
    title, desc = "User Invitations", "Invite people by email. Invitations expire and can be resent or cancelled."
    cols = [("invitation_id", {"type": "hidden", "dt": "number"}), ("email", {"heading": "Email"}),
            ("full_name", {"heading": "Name"}), ("role_id", {"heading": "Role", "type": "plainTextBasedOnLov", "lov": "m-roles", "dt": "number"}),
            ("status", {"heading": "Status", "html": X.status_html()}), ("expires_at", {"heading": "Expires (UTC)"}),
            ("send_count", {"heading": "Sent", "dt": "number"}), ("last_sent_at", {"heading": "Last sent (UTC)"}),
            ("accepted_at", {"heading": "Accepted (UTC)"})]
    q = """select invitation_id, email, full_name, role_id,
       case when status = 'PENDING' and expires_at < sys_extract_utc(systimestamp) then 'EXPIRED' else status end status,
       to_char(expires_at, 'YYYY-MM-DD HH24:MI') expires_at, send_count, to_char(last_sent_at, 'YYYY-MM-DD HH24:MI') last_sent_at,
       to_char(accepted_at, 'YYYY-MM-DD HH24:MI') accepted_at
  from saas_user_invitations_v"""
    ir = X.ir_region("report", title, 10, q, cols, "invitation_id", link_page=did,
                     link_items={f"P{did}_ID": "\\#INVITATION_ID#\\"}, page_id=pid,
                     no_data="No invitations yet. Use Invite to add a colleague.")
    A.write_page(page(pid, title, "USR.INVITATION", 14, [
        head(14, title, desc, sec),
        note("note", 8, "Invitations count toward the user limit of your plan while they are pending. "
                        "The invitation link is sent by email only; it is never shown here."),
        ir, create_button(nid, "Invite", icon="fa-user-plus"), refresh_on_close()]))

    F = f"P{nid}"
    invite = f"""declare l number;
begin
  l := saas_config.invite_user(:{F}_EMAIL, :{F}_FULL_NAME, :{F}_ROLE, :{F}_COMPANIES, :{F}_BRANCHES);
end;"""
    A.write_page(modal(nid, "Invite a colleague", "USR.INVITATION", [
        c("region", "form", name="Invitation", type="staticContent").add(
            g("layout", sequence=10, slot="contentBody"),
            g("appearance", template="@/blank-with-attributes", templateOptions="#DEFAULT#", cssClasses="af-form")),
        dlg_buttons(),
        P.text(f"{F}_EMAIL", 10, "form", "Email address", maxlen=320, ptype="textField"),
        P.text(f"{F}_FULL_NAME", 20, "form", "Full name", required=False, maxlen=200),
        P.select(f"{F}_ROLE", 30, "form", "Role", shared="m-roles"),
        select_many(f"{F}_COMPANIES", 40, "form", "Companies", "m-companies", "Leave empty to give access to all companies."),
        select_many(f"{F}_BRANCHES", 50, "form", "Branches", "m-branches", "Optional: limit access to these branches."),
        *cancel_button(),
        A.button("send", "SEND", "Send invitation", 30, "buttons", slot="next", hot=True, icon="fa-paper-plane-o",
                 condition=A.cond_expr(perm("CREATE"))),
        api_process("invite", "Send invitation", 10, invite, when_button="send",
                    success="Invitation queued for delivery."),
        close_dialog(nid, "SEND"),
    ], width="600"))

    F = f"P{did}"
    load = f"""select case when status = 'PENDING' and expires_at < sys_extract_utc(systimestamp) then 'EXPIRED' else status end
  into :{F}_STATUS from saas_user_invitations_v where invitation_id = :{F}_ID;"""
    info = f"""declare l saas_user_invitations_v%rowtype; l_role varchar2(200);
begin
  select * into l from saas_user_invitations_v where invitation_id = :{F}_ID;
  select max(role_name) into l_role from saas_roles_v where role_id = l.role_id;
  return '<dl class="af-dl"><dt>Email</dt><dd>' || apex_escape.html(l.email) || '</dd><dt>Name</dt><dd>'
      || apex_escape.html(nvl(l.full_name, '-')) || '</dd><dt>Role</dt><dd>' || apex_escape.html(nvl(l_role, '-'))
      || '</dd><dt>Status</dt><dd><span class="af-badge af-badge--' || :{F}_STATUS || '">' || :{F}_STATUS || '</span></dd>'
      || '<dt>Expires</dt><dd>' || to_char(l.expires_at, 'YYYY-MM-DD HH24:MI') || ' UTC</dd><dt>Times sent</dt><dd>'
      || l.send_count || '</dd></dl>';
exception when no_data_found then return '<p>This invitation is not available.</p>';
end;"""
    A.write_page(modal(did, "Invitation", "USR.INVITATION", [
        A.region_plsql("info", "Invitation", 5, info, slot="contentBody"),
        c("region", "hold", name="Hidden", type="staticContent").add(
            g("layout", sequence=10, slot="contentBody"),
            g("appearance", template="@/blank-with-attributes", templateOptions="#DEFAULT#")),
        dlg_buttons(),
        hidden_item(f"{F}_ID", 1, "hold"), hidden_item(f"{F}_STATUS", 2, "hold"),
        *cancel_button("Close"),
        A.button("revoke", "CANCEL_INVITE", "Cancel invitation", 20, "buttons", slot="next",
                 options=["#DEFAULT#", "t-Button--danger"], confirm="Cancel this invitation? The link in the email stops working.",
                 condition=A.cond_expr(f":{F}_STATUS in ('PENDING', 'EXPIRED') and {perm('DEACTIVATE')}")),
        A.button("resend", "RESEND", "Resend", 30, "buttons", slot="next", hot=True, icon="fa-refresh",
                 condition=A.cond_expr(f":{F}_STATUS in ('PENDING', 'EXPIRED') and {perm('EDIT')}")),
        A.process_code("load", "Load invitation", 10, load, point="beforeHeader"),
        api_process("resend", "Resend", 10, f"saas_config.resend_invitation(:{F}_ID);", when_button="resend",
                    success="Invitation sent again with a new link."),
        api_process("cancel", "Cancel", 20, f"saas_config.cancel_invitation(:{F}_ID);", when_button="revoke",
                    success="Invitation cancelled."),
        close_dialog(did, "RESEND,CANCEL_INVITE"),
    ], width="560"))


def accept_invitation_page():
    pid, F = 9130, "P9130"
    state = f"""begin
  :{F}_VALID := saas_config.invitation_valid(:{F}_TOKEN);
  if :{F}_VALID = 'Y' then
    :{F}_ORG := saas_config.invitation_org(:{F}_TOKEN);
    :{F}_NEW := saas_config.invitation_needs_account(:{F}_TOKEN);
  end if;
end;"""
    intro = f"""begin
  if :{F}_DONE = 'Y' then
    return '<div class="af-callout af-callout--success"><div>You have joined the workspace. Sign in to start working.</div></div>'
        || '<p><a class="af-btn af-btn--primary" href="' || apex_page.get_url(p_page => 'LOGIN') || '">Sign in</a></p>';
  elsif nvl(:{F}_VALID, 'N') = 'N' then
    return '<div class="af-callout af-callout--warning"><div>This invitation link is not valid. It may have expired, been '
        || 'cancelled or already been used. Ask the person who invited you to send a new invitation.</div></div>'
        || '<p><a class="af-btn" href="' || apex_page.get_url(p_page => 'LOGIN') || '">Go to sign in</a></p>';
  end if;
  return '<p>You were invited to join <strong>' || apex_escape.html(:{F}_ORG) || '</strong>.'
      || case when :{F}_NEW = 'Y' then ' Choose your name and a password to create your account.'
              else ' You already have an account: accept to add this workspace to it, then sign in as usual.' end || '</p>';
end;"""
    show_form = f"nvl(:{F}_VALID, 'N') = 'Y' and :{F}_DONE is null"
    members = [
        A.region_plsql("intro", "Invitation", 10, intro, parent="form-panel"),
        P.form_region("form", 20),
        P.actions("actions", 30),
        A.c("pageItem", f"{F}_TOKEN", type="hidden").add(
            g("layout", sequence=1, region="@form", slot="regionBody"),
            g("settings", valueProtected=False),
            g("security", sessionStateProtection="unrestricted")),
        hidden_item(f"{F}_VALID", 2, "form"), hidden_item(f"{F}_ORG", 3, "form"),
        hidden_item(f"{F}_NEW", 4, "form"), hidden_item(f"{F}_DONE", 5, "form"),
        A.item(f"{F}_FULL_NAME", "textField", 10, "form", "Full name",
               appearance={"template": "@/required-floating", "templateOptions": "#DEFAULT#"},
               validation={"valueRequired": False, "maxLength": 200},
               serverSideCondition={"type": "expression", "language": "plsql",
                                    "plsqlExpression": A.plsql(f"{show_form} and :{F}_NEW = 'Y'")}),
        A.item(f"{F}_PASSWORD", "password", 20, "form", "Password",
               appearance={"template": "@/required-floating", "templateOptions": "#DEFAULT#"},
               validation={"valueRequired": False, "maxLength": 128},
               serverSideCondition={"type": "expression", "language": "plsql",
                                    "plsqlExpression": A.plsql(f"{show_form} and :{F}_NEW = 'Y'")}),
        A.item(f"{F}_CONFIRM", "password", 30, "form", "Confirm password",
               appearance={"template": "@/required-floating", "templateOptions": "#DEFAULT#"},
               validation={"valueRequired": False, "maxLength": 128},
               serverSideCondition={"type": "expression", "language": "plsql",
                                    "plsqlExpression": A.plsql(f"{show_form} and :{F}_NEW = 'Y'")}),
        A.button("accept", "ACCEPT", "Accept invitation", 10, "actions", slot="next", hot=True,
                 condition=A.cond_expr(show_form)),
        A.process_code("state", "Check invitation", 10, state, point="beforeHeader"),
        P.msg_validation("accept-call", 10,
                         f"saas_config.accept_invitation(:{F}_TOKEN, :{F}_FULL_NAME, :{F}_PASSWORD, :{F}_CONFIRM);",
                         "accept"),
        A.process_code("done", "Mark accepted", 10, f":{F}_DONE := 'Y'; :{F}_PASSWORD := null; :{F}_CONFIRM := null;",
                       when_button="accept"),
        A.branch_page("stay", "Show result", 10, pid),
    ]
    A.write_page(P.auth_shell(pid, "Accept Invitation", "ACCEPT-INVITATION", "Join a workspace",
                              "Accept your invitation", "Al Fattah ERP workspace invitation", members,
                              access_protection="unrestricted"))


# ------------------------------------------------------------------------------------------------ 37 API keys
def api_keys(sec):
    pid, nid, did = 1370, 1371, 1372
    title, desc = "API Management", "API keys for your integrations. A key is shown once when it is created."
    cols = [("api_client_id", {"type": "hidden", "dt": "number"}), ("client_name", {"heading": "Name"}),
            ("client_key_prefix", {"heading": "Key prefix"}), ("scopes", {"heading": "Scopes"}),
            ("expires_at", {"heading": "Expires (UTC)"}), ("last_used_at", {"heading": "Last used (UTC)"}),
            ("status", {"heading": "Status", "html": X.status_html()}), ("created_at", {"heading": "Created (UTC)"})]
    q = """select api_client_id, client_name, client_key_prefix, replace(scopes, ',', ', ') scopes,
       to_char(expires_at, 'YYYY-MM-DD') expires_at, to_char(last_used_at, 'YYYY-MM-DD HH24:MI') last_used_at,
       status, to_char(created_at, 'YYYY-MM-DD HH24:MI') created_at
  from cfg_api_clients_v"""
    ir = X.ir_region("report", title, 10, q, cols, "api_client_id", link_page=did,
                     link_items={f"P{did}_ID": "\\#API_CLIENT_ID#\\"}, page_id=pid, no_data="No API keys yet.")
    A.write_page(page(pid, title, "INT.API", 37, [
        head(37, title, desc, sec),
        note("note", 8, "The public REST API is <strong>not released yet</strong>. Keys created here are stored securely "
                        "(only a hash is kept) and will work once the API is published. Keys are read-only and limited "
                        "to the scopes you select."),
        ir, create_button(nid, "Create key", icon="fa-key"), refresh_on_close()]))

    F = f"P{nid}"
    shown = f"""declare l varchar2(200) := :{F}_KEY;
begin
  if l is null then return null; end if;
  apex_util.set_session_state('{F}_KEY', null);   -- shown once: removed from session state after this render
  return '<div class="af-callout af-callout--success"><div><strong>Copy your new API key now.</strong> '
      || 'It will not be shown again.</div></div><code class="af-secret">' || apex_escape.html(l) || '</code>';
end;"""
    create = f":{F}_KEY := saas_config.create_api_client(:{F}_NAME, :{F}_SCOPES, to_date(:{F}_EXPIRES, 'YYYY-MM-DD'));"
    A.write_page(modal(nid, "Create API key", "INT.API", [
        A.region_plsql("key", "New key", 5, shown, slot="contentBody"),
        c("region", "form", name="API key", type="staticContent").add(
            g("layout", sequence=10, slot="contentBody"),
            g("appearance", template="@/blank-with-attributes", templateOptions="#DEFAULT#", cssClasses="af-form"),
            A.cond_expr(f":{F}_KEY is null")),
        dlg_buttons(),
        hidden_item(f"{F}_KEY", 1, "form", protect=False),
        P.text(f"{F}_NAME", 10, "form", "Name", maxlen=100),
        select_many(f"{F}_SCOPES", 20, "form", "Scopes (read-only)", "m-api-scopes"),
        A.item(f"{F}_EXPIRES", "datePicker", 30, "form", "Expires on",
               appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#", "formatMask": "YYYY-MM-DD"},
               settings={"showTime": False, "displayAs": "popup"},
               help={"inlineHelpText": "Leave empty for one year."}),
        *cancel_button("Close"),
        A.button("create", "CREATE", "Create key", 30, "buttons", slot="next", hot=True, icon="fa-key",
                 condition=A.cond_expr(f":{F}_KEY is null and {perm('CREATE')}")),
        A.validation_fn("scopes", "Scopes required", 10, f"return :{F}_SCOPES is not null;", "Select at least one scope.",
                        item_name=f"{F}_SCOPES", when_button="create"),
        api_process("create", "Create key", 10, create, when_button="create"),
        A.branch_page("show", "Show key", 10, nid),
    ], width="600"))

    F = f"P{did}"
    info = f"""declare l cfg_api_clients_v%rowtype;
begin
  select * into l from cfg_api_clients_v where api_client_id = :{F}_ID;
  return '<dl class="af-dl"><dt>Name</dt><dd>' || apex_escape.html(l.client_name) || '</dd><dt>Key prefix</dt><dd><code>'
      || apex_escape.html(l.client_key_prefix) || '</code></dd><dt>Scopes</dt><dd>' || apex_escape.html(replace(l.scopes, ',', ', '))
      || '</dd><dt>Status</dt><dd><span class="af-badge af-badge--' || l.status || '">' || l.status || '</span></dd>'
      || '<dt>Expires</dt><dd>' || to_char(l.expires_at, 'YYYY-MM-DD') || '</dd><dt>Last used</dt><dd>'
      || case when l.last_used_at is null then 'Never' else to_char(l.last_used_at, 'YYYY-MM-DD HH24:MI') || ' UTC' end || '</dd></dl>'
      || '<p class="af-muted">The full key cannot be shown again. If it was lost, revoke it and create a new one.</p>';
exception when no_data_found then return '<p>This key is not available.</p>';
end;"""
    A.write_page(modal(did, "API key", "INT.API", [
        A.region_plsql("info", "API key", 5, info, slot="contentBody"),
        c("region", "hold", name="Hidden", type="staticContent").add(
            g("layout", sequence=10, slot="contentBody"),
            g("appearance", template="@/blank-with-attributes", templateOptions="#DEFAULT#")),
        dlg_buttons(),
        hidden_item(f"{F}_ID", 1, "hold"), hidden_item(f"{F}_STATUS", 2, "hold"),
        *cancel_button("Close"),
        A.button("revoke", "REVOKE", "Revoke key", 20, "buttons", slot="next", options=["#DEFAULT#", "t-Button--danger"],
                 confirm="Revoke this key? Integrations that use it stop working immediately.",
                 condition=A.cond_expr(f":{F}_STATUS = 'ACTIVE' and {perm('DEACTIVATE')}")),
        A.process_code("load", "Load key", 10, f"select status into :{F}_STATUS from cfg_api_clients_v where api_client_id = :{F}_ID;",
                       point="beforeHeader"),
        api_process("revoke", "Revoke", 10, f"saas_config.revoke_api_client(:{F}_ID);", when_button="revoke",
                    success="API key revoked."),
        close_dialog(did, "REVOKE"),
    ], width="560"))


# ------------------------------------------------------------------------------------------------ 39 email
def email_config(sec):
    pid = 1390
    title, desc = "Email Configuration", "How the platform sends email for your workspace, and the messages sent recently."
    summary = """declare
  l_provider varchar2(100) := saas_util.setting('EMAIL_PROVIDER', 'LOG_ONLY');
  l_from     varchar2(320) := saas_util.setting('EMAIL_FROM_ADDRESS', null);
  function n(p_status in varchar2) return number is l number;
  begin select count(*) into l from saas_tenant_email_log_v where status = p_status
          and created_at > sys_extract_utc(systimestamp) - interval '30' day; return l; end;
begin
  return case when l_provider = 'LOG_ONLY' then
      '<div class="af-callout af-callout--warning"><div><strong>Email delivery is not connected yet.</strong> Messages are '
      || 'recorded in the queue below but are not delivered to mailboxes until the platform operator configures an email '
      || 'service. Nothing below claims that a message was delivered.</div></div>' end
    || '<div class="af-kpis">'
    || '<div class="af-kpi"><span class="af-kpi__icon fa fa-paper-plane-o" aria-hidden="true"></span><div><span class="af-kpi__label">Delivery</span>'
    || '<strong class="af-kpi__value">' || apex_escape.html(case l_provider when 'LOG_ONLY' then 'Not connected' else 'Platform email' end)
    || '</strong><span class="af-kpi__hint">' || apex_escape.html(nvl(l_from, '-')) || '</span></div></div>'
    || '<div class="af-kpi"><span class="af-kpi__icon fa fa-clock-o" aria-hidden="true"></span><div><span class="af-kpi__label">Queued</span>'
    || '<strong class="af-kpi__value">' || n('QUEUED') || '</strong><span class="af-kpi__hint">last 30 days</span></div></div>'
    || '<div class="af-kpi"><span class="af-kpi__icon fa fa-check" aria-hidden="true"></span><div><span class="af-kpi__label">Handed to provider</span>'
    || '<strong class="af-kpi__value">' || (n('HANDED_OFF') + n('SENT')) || '</strong><span class="af-kpi__hint">accepted for delivery</span></div></div>'
    || '<div class="af-kpi"><span class="af-kpi__icon fa fa-exclamation-triangle" aria-hidden="true"></span><div><span class="af-kpi__label">Failed</span>'
    || '<strong class="af-kpi__value">' || n('FAILED') || '</strong><span class="af-kpi__hint">last 30 days</span></div></div>'
    || '</div>';
end;"""
    cols = [("email_id", {"type": "hidden", "dt": "number"}), ("created_at", {"heading": "Queued (UTC)"}),
            ("template_code", {"heading": "Message type"}), ("to_address_masked", {"heading": "Recipient (masked)"}),
            ("subject", {"heading": "Subject"}), ("status", {"heading": "Status", "html": X.status_html()}),
            ("attempts", {"heading": "Attempts", "dt": "number"}), ("handed_off_at", {"heading": "Handed off (UTC)"})]
    q = """select email_id, to_char(created_at, 'YYYY-MM-DD HH24:MI') created_at, initcap(replace(template_code, '_', ' ')) template_code,
       to_address_masked, subject, status, attempts, to_char(handed_off_at, 'YYYY-MM-DD HH24:MI') handed_off_at
  from saas_tenant_email_log_v"""
    A.write_page(page(pid, title, "SYS.EMAIL", 39, [
        head(39, title, desc, sec),
        A.region_plsql("summary", "Delivery", 8, summary),
        X.ir_region("report", "Recent messages", 10, q, cols, "email_id", page_id=pid,
                    no_data="No messages for this workspace yet."),
        note("privacy", 20, "Message bodies are never shown here, and the subject of security messages (verification and "
                           "reset codes) is withheld. Recipients are masked.", kind="info")]))


# ------------------------------------------------------------------------------------------------ 41 tasks, 47 performance
def scheduled_tasks(sec):
    pid = 1410
    title, desc = "Scheduled Tasks", "Background jobs that keep your workspace healthy, and their recent runs."
    cols = [("task_code", {"type": "hidden"}), ("task_name", {"heading": "Task"}),
            ("repeat_interval", {"heading": "Schedule"}), ("status", {"heading": "Status", "html": X.status_html()}),
            ("last_run_at", {"heading": "Last run (UTC)"}),
            ("last_status", {"heading": "Last result", "html": '<span class="af-badge af-badge--#LAST_STATUS#">#LAST_STATUS#</span>'}),
            ("next_run_at", {"heading": "Next run (UTC)"}), ("is_destructive", {"heading": "Deletes data",
             "html": '<span class="af-yn af-yn--#IS_DESTRUCTIVE#">#IS_DESTRUCTIVE#</span>'})]
    q = """select task_code, task_name, repeat_interval, status, to_char(last_run_at, 'YYYY-MM-DD HH24:MI') last_run_at,
       last_status, to_char(next_run_at, 'YYYY-MM-DD HH24:MI') next_run_at, is_destructive
  from saas_tenant_tasks_v"""
    A.write_page(page(pid, title, "SYS.TASK", 41, [
        head(41, title, desc, sec),
        note("note", 8, "These maintenance tasks are run by the platform for all workspaces. Tasks that permanently delete "
                        "data stay <strong>disabled</strong> until they are separately authorized and verified."),
        X.ir_region("report", title, 10, q, cols, "task_code", page_id=pid, export=False,
                    no_data="No scheduled tasks are registered.")]))


def performance(sec):
    pid = 1470
    title, desc = "Performance Monitoring", "Page response times of your workspace over the last 30 days."
    kpi = """declare l_views number; l_avg number; l_err number;
begin
  select nvl(sum(page_views), 0), round(sum(avg_seconds * page_views) / nullif(sum(page_views), 0), 3), nvl(sum(errors), 0)
    into l_views, l_avg, l_err from saas_tenant_performance_v;
  return '<div class="af-kpis">'
    || '<div class="af-kpi"><span class="af-kpi__icon fa fa-eye" aria-hidden="true"></span><div><span class="af-kpi__label">Page views</span>'
    || '<strong class="af-kpi__value">' || to_char(l_views, 'FM999G999G990') || '</strong><span class="af-kpi__hint">last 30 days</span></div></div>'
    || '<div class="af-kpi"><span class="af-kpi__icon fa fa-tachometer" aria-hidden="true"></span><div><span class="af-kpi__label">Average response</span>'
    || '<strong class="af-kpi__value">' || nvl(to_char(l_avg, 'FM990.000'), '-') || ' s</strong><span class="af-kpi__hint">server time per page</span></div></div>'
    || '<div class="af-kpi"><span class="af-kpi__icon fa fa-exclamation-circle" aria-hidden="true"></span><div><span class="af-kpi__label">Page errors</span>'
    || '<strong class="af-kpi__value">' || l_err || '</strong><span class="af-kpi__hint">last 30 days</span></div></div></div>';
end;"""
    cols = [("page_id", {"heading": "Page", "dt": "number"}), ("page_name", {"heading": "Page name"}),
            ("page_views", {"heading": "Views", "dt": "number"}), ("avg_seconds", {"heading": "Average (s)", "dt": "number"}),
            ("p95_seconds", {"heading": "95th percentile (s)", "dt": "number"}),
            ("max_seconds", {"heading": "Slowest (s)", "dt": "number"}), ("errors", {"heading": "Errors", "dt": "number"}),
            ("last_view", {"heading": "Last view (UTC)"})]
    q = """select page_id, page_name, page_views, round(avg_seconds, 3) avg_seconds, round(p95_seconds, 3) p95_seconds,
       round(max_seconds, 3) max_seconds, errors, to_char(last_view, 'YYYY-MM-DD HH24:MI') last_view
  from saas_tenant_performance_v"""
    A.write_page(page(pid, title, "AUD.PERFORMANCE", 47, [
        head(47, title, desc, sec),
        A.region_plsql("kpis", "Summary", 8, kpi),
        X.ir_region("report", "Pages", 10, q, cols, "page_id", page_id=pid,
                    no_data="No page activity has been recorded for your workspace yet."),
        note("src", 20, "Measured by Oracle APEX for requests made in your workspace sessions. Only your own workspace "
                        "is included.")]))


# ------------------------------------------------------------------------------------------------ 48 - 52 subscription
def subscription(sec):
    # 48 current subscription
    body = """declare l_sub saas_subscriptions_v%rowtype; l_plan saas_plans%rowtype; l_days number;
begin
  select * into l_sub from saas_subscriptions_v where is_current = 'Y';
  select * into l_plan from saas_plans where plan_id = l_sub.plan_id;
  l_days := saas_subscription.days_remaining(saas_ctx.tenant_id);
  return '<div class="af-kpis">'
    || '<div class="af-kpi"><span class="af-kpi__icon fa fa-credit-card" aria-hidden="true"></span><div><span class="af-kpi__label">Plan</span>'
    || '<strong class="af-kpi__value">' || apex_escape.html(l_plan.plan_name) || '</strong><span class="af-kpi__hint">'
    || apex_escape.html(l_plan.tagline) || '</span></div></div>'
    || '<div class="af-kpi"><span class="af-kpi__icon fa fa-check-circle-o" aria-hidden="true"></span><div><span class="af-kpi__label">Status</span>'
    || '<strong class="af-kpi__value"><span class="af-badge af-badge--' || l_sub.status || '">' || l_sub.status || '</span></strong>'
    || '<span class="af-kpi__hint">' || initcap(l_sub.billing_period) || ' billing</span></div></div>'
    || '<div class="af-kpi"><span class="af-kpi__icon fa fa-calendar" aria-hidden="true"></span><div><span class="af-kpi__label">'
    || case when l_sub.end_date is null then 'Valid' else 'Ends on' end || '</span><strong class="af-kpi__value">'
    || nvl(to_char(l_sub.end_date, 'YYYY-MM-DD'), 'No end date') || '</strong><span class="af-kpi__hint">'
    || case when l_days is not null then l_days || ' days remaining' else 'Started ' || to_char(l_sub.start_date, 'YYYY-MM-DD') end
    || '</span></div></div></div>'
    || case when l_plan.plan_type = 'TRIAL' or l_sub.status = 'TRIAL' then
         '<div class="af-callout af-callout--info"><div><strong>90-day premium trial.</strong> When the trial ends your '
         || 'workspace can continue on Free Forever, or you can ask us to move you to a paid plan. You are never charged '
         || 'automatically.</div></div>' end
    || '<p><a class="af-btn af-btn--primary" href="' || apex_page.get_url(p_page => 1490) || '">Compare plans</a> '
    || '<a class="af-btn" href="' || apex_page.get_url(p_page => 1500) || '">Usage &amp; limits</a></p>';
exception when no_data_found then
  return '<div class="af-callout af-callout--warning"><div>No active subscription was found for this workspace. Please contact support.</div></div>';
end;"""
    hist_cols = [("subscription_id", {"type": "hidden", "dt": "number"}),
                 ("plan_id", {"heading": "Plan", "type": "plainTextBasedOnLov", "lov": "m-plans", "dt": "number"}),
                 ("billing_period", {"heading": "Billing"}), ("start_date", {"heading": "Start"}),
                 ("end_date", {"heading": "End"}), ("source", {"heading": "Source"}),
                 ("status", {"heading": "Status", "html": X.status_html()}), ("is_current", {"heading": "Current"})]
    hq = """select subscription_id, plan_id, initcap(billing_period) billing_period, to_char(start_date, 'YYYY-MM-DD') start_date,
       to_char(end_date, 'YYYY-MM-DD') end_date, initcap(source) source, status, is_current
  from saas_subscriptions_v"""
    downgrade_guard = "saas_authz.is_owner = 'Y' and saas_subscription.current_plan_code(saas_ctx.tenant_id) = 'TRIAL'"
    downgrade_info = """declare l_blockers varchar2(4000);
begin
  if nvl(saas_authz.is_owner,'N') <> 'Y' then return null; end if;
  l_blockers := saas_subscription.downgrade_blockers(saas_ctx.tenant_id,'FREE');
  return '<div class="af-callout af-callout--info"><div><strong>Free Forever</strong><p>'
    || 'An eligible trial workspace can explicitly switch to Free Forever. The system checks all applicable limits, '
    || 'trial grace eligibility and pending retention actions before changing the subscription. No records will be deleted.</p>'
    || case when l_blockers is not null then '<p><strong>Current quota blockers:</strong> '
            || apex_escape.html(l_blockers) || '</p>'
       else '<p>Current usage fits the Free Forever limits. Other eligibility checks are performed on submission.</p>' end
    || '</div></div>';
end;"""
    t, d = "Current Subscription", "Your plan, its status and important dates."
    A.write_page(page(1480, t, "SUB.SUBSCRIPTION", 48, [
        head(48, t, d, sec), A.region_plsql("current", "Current plan", 8, body),
        X.ir_region("report", "Subscription history", 10, hq, hist_cols, "subscription_id", page_id=1480,
                    no_data="No subscription history."),
        A.region_plsql("free-downgrade", "Switch to Free Forever", 30, downgrade_info).add(A.cond_expr(downgrade_guard)),
        A.button("free-downgrade-submit", "FREE_DOWNGRADE", "Switch to Free Forever", 40, "free-downgrade",
                 hot=True, condition=A.cond_expr(downgrade_guard),
                 confirm="Switch this trial workspace to Free Forever? The premium trial cannot be restarted."),
        api_process("free-downgrade-submit", "Confirm Free Forever transition", 40,
                    "saas_subscription.downgrade_to_free(saas_ctx.tenant_id);",
                    when_button="free-downgrade-submit", success="Your workspace is now on Free Forever.")]))

    # 49 available plans (shared rendering with the public pricing page)
    t, d = "Available Plans", "Compare plans and request a change."
    plans = P.plans_body(mode="workspace")
    A.write_page(page(1490, t, "SUB.PLANS", 49, [
        head(49, t, d, sec),
        note("note", 7, "Online payment is not enabled yet. A plan change is arranged by our team after you send a request; "
                        "nothing is charged automatically and you can keep using Free Forever."),
        A.region_plsql("plans", "Plans", 10, plans)]))
    F = "P1491"
    info = f"""declare l saas_plans%rowtype;
begin
  select * into l from saas_plans where plan_code = :{F}_PLAN and status = 'ACTIVE' and is_public = 'Y';
  return '<p>You are asking to move to <strong>' || apex_escape.html(l.plan_name) || '</strong>. Our team will contact '
      || 'you to confirm the details. Your current plan stays active until the change is made.</p>';
exception when no_data_found then return '<p>This plan is not available.</p>';
end;"""
    req = f"""declare l number;
begin
  l := saas_config.request_plan_change(:{F}_PLAN, nvl(:{F}_PERIOD, 'NONE'), :{F}_NOTE);
end;"""
    A.write_page(modal(1491, "Request a plan change", "SUB.PLANS", [
        A.region_plsql("info", "Plan", 5, info, slot="contentBody"),
        c("region", "form", name="Request", type="staticContent").add(
            g("layout", sequence=10, slot="contentBody"),
            g("appearance", template="@/blank-with-attributes", templateOptions="#DEFAULT#", cssClasses="af-form")),
        dlg_buttons(),
        hidden_item(f"{F}_PLAN", 1, "form"),
        P.select(f"{F}_PERIOD", 10, "form", "Billing period", static="STATIC2:Monthly;MONTHLY,Yearly;YEARLY,Not applicable;NONE"),
        textarea(f"{F}_NOTE", 20, "form", "Note for our team", required=False, maxlen=2000, rows=4),
        *cancel_button(),
        A.button("send", "SEND", "Send request", 30, "buttons", slot="next", hot=True,
                 condition=A.cond_expr("saas_authz.can_y('SUB.SUBSCRIPTION', 'MANAGE') = 'Y'")),
        api_process("send", "Send request", 10, req, when_button="send",
                    success="Request sent. You can follow it under Support Requests."),
        close_dialog(1491, "SEND"),
    ], width="560"))

    # 50 usage
    usage = """declare l_out clob; l_t number := saas_ctx.tenant_id;
  procedure add(p in varchar2) is begin l_out := l_out || p; end;
begin
  add('<div class="af-card"><div class="af-usage">');
  for r in (select column_value code, rownum o from table(sys.odcivarchar2list('COMPANIES', 'BRANCHES', 'USERS', 'MONTHLY_TXN',
                    'LIFETIME_TXN', 'STORAGE_MB', 'PRODUCTS', 'CUSTOMERS', 'SUPPLIERS'))) loop
    declare
      l_lim number := saas_subscription.limit_value(l_t, r.code);
      l_use number := saas_subscription.usage_value(l_t, r.code);
      l_pct number := case when l_lim > 0 then least(100, round(100 * l_use / l_lim)) else 0 end;
      l_label varchar2(100) := case r.code when 'MONTHLY_TXN' then 'Transactions this month' when 'LIFETIME_TXN' then 'Transactions (lifetime)'
                                when 'STORAGE_MB' then 'Storage (MB)' else initcap(r.code) end;
    begin
      if r.code = 'LIFETIME_TXN' and l_lim is null and l_use = 0 then continue; end if;
      add('<div class="af-usage-row"><span>' || l_label
       || case when r.code in ('PRODUCTS', 'CUSTOMERS', 'SUPPLIERS') then ' <span class="af-badge">counted when the module is released</span>' end
       || '</span><strong>' || to_char(l_use, case when l_use = trunc(l_use) then 'FM999G999G990' else 'FM999G999G990D00' end,
                                         'NLS_NUMERIC_CHARACTERS=''.,''') || ' / '
       || case when l_lim is null then 'Unlimited' else to_char(l_lim, 'FM999G999G990') end || '</strong>'
       || '<div class="af-progress' || case when l_pct >= 100 then ' af-progress--danger' when l_pct >= 80 then ' af-progress--warn' end
       || '" role="progressbar" aria-label="' || l_label || '" aria-valuemin="0" aria-valuemax="100" aria-valuenow="' || l_pct
       || '" style="grid-column:1/-1"><span style="width:' || l_pct || '%"></span></div></div>');
    end;
  end loop;
  add('</div></div>');
  return l_out;
end;"""
    t, d = "Usage & Limits", "How much of your plan you are using."
    A.write_page(page(1500, t, "SUB.USAGE", 50, [
        head(50, t, d, sec), A.region_plsql("usage", "Usage", 10, usage),
        note("note", 20, "Usage is calculated from your live data. When a limit is reached, adding more records is blocked "
                         "with a clear message; existing data is never removed because of a limit.")]))

    # 51 billing history
    t, d = "Billing History", "Invoices and payments of your workspace."
    inv_cols = [("invoice_id", {"type": "hidden", "dt": "number"}), ("invoice_no", {"heading": "Invoice"}),
                ("period_start", {"heading": "From"}), ("period_end", {"heading": "To"}),
                ("amount", {"heading": "Amount", "dt": "number", "mask": "FML999G999G990D00"}),
                ("currency_code", {"heading": "Currency"}), ("issued_at", {"heading": "Issued (UTC)"}),
                ("status", {"heading": "Status", "html": X.status_html()})]
    iq = """select invoice_id, invoice_no, to_char(period_start, 'YYYY-MM-DD') period_start, to_char(period_end, 'YYYY-MM-DD') period_end,
       amount, currency_code, to_char(issued_at, 'YYYY-MM-DD') issued_at, status
  from saas_billing_invoices_v"""
    pay_cols = [("payment_id", {"type": "hidden", "dt": "number"}), ("paid_at", {"heading": "Paid (UTC)"}),
                ("amount", {"heading": "Amount", "dt": "number", "mask": "FML999G999G990D00"}),
                ("currency_code", {"heading": "Currency"}), ("method_summary", {"heading": "Method"}),
                ("provider_ref", {"heading": "Reference"}), ("status", {"heading": "Status", "html": X.status_html()})]
    pq = """select payment_id, to_char(paid_at, 'YYYY-MM-DD HH24:MI') paid_at, amount, currency_code, method_summary, provider_ref, status
  from saas_payments_v"""
    A.write_page(page(1510, t, "SUB.BILLING", 51, [
        head(51, t, d, sec),
        X.ir_region("report", "Invoices", 10, iq, inv_cols, "invoice_id", page_id=1510,
                    no_data="No invoices yet. Free Forever and trial plans are never invoiced."),
        X.ir_region("payments", "Payments", 20, pq, pay_cols, "payment_id", page_id=1510,
                    no_data="No payments recorded. Online payment is not enabled yet.")]))

    # 52 payment methods: honest status, no card capture
    t, d = "Payment Methods", "How paid plans are paid for."
    html = ('<div class="af-card"><h2 class="af-section-title" style="margin-top:0">No payment method is stored</h2>'
            '<p>Online payment is not enabled on Al Fattah ERP yet, so no card or bank details are collected or kept. '
            'Free Forever and the 90-day trial never require a payment method, and nothing is ever charged automatically.</p>'
            '<p>To move to a paid plan, send a request from <a href="f?p=&APP_ID.:1490:&SESSION.">Available Plans</a>; '
            'our team arranges the payment with you directly.</p></div>')
    A.write_page(page(1520, t, "SUB.PAYMENT", 52, [head(52, t, d, sec),
                                                   A.region_static("status", "Payment status", 10, html)]))


def support_consent_controls():
    """Owner-managed, ticket-only consent. No broad tenant impersonation."""
    owner = "saas_authz.is_owner = 'Y' and saas_authz.can_y('USR.SUPPORT_ACCESS','MANAGE') = 'Y'"
    guard = "tenant_id = (select saas_ctx.tenant_id from dual) and (select saas_authz.is_owner from dual) = 'Y' and (select saas_authz.can_y('USR.SUPPORT_ACCESS','MANAGE') from dual) = 'Y'"
    return [
        A.region_static("support-consent", "Temporary support access", 30,
                        '<p>Share only a specific ticket with a named platform administrator. '
                        'Use the administrator identifier supplied by your verified support contact. '
                        'The grant is read-only, expires automatically, and can be revoked below. '
                        'Your other business records are not shared.</p>',
                        template="@/standard", css="af-form-card").add(A.cond_expr(owner)),
        P.select("P1570_CONSENT_TICKET", 10, "support-consent", "Support ticket", required=False,
                 lov_sql="select ticket_no || ' / ' || subject d, ticket_id r from saas_support_requests_v "
                         "where status<>'CLOSED' and (select saas_authz.is_owner from dual)='Y' order by ticket_id desc"),
        P.text("P1570_CONSENT_ADMIN", 20, "support-consent", "Named administrator ID", required=False, maxlen=18),
        P.text("P1570_CONSENT_HOURS", 30, "support-consent", "Access duration (1–72 hours)", required=False, maxlen=2),
        P.text("P1570_CONSENT_REASON", 40, "support-consent", "Reason for sharing", required=False, maxlen=1000),
        A.button("grant-ticket", "GRANT_TICKET", "Grant temporary access", 50, "support-consent",
                 hot=True, validate=False, condition=A.cond_expr(owner),
                 confirm="Share this ticket with the selected administrator until the grant expires?"),
        A.process_code("grant-ticket", "Grant ticket consent", 30, """declare l_grant number;
begin
  l_grant := saas_platform.grant_ticket_access(saas_ctx.tenant_id,:P1570_CONSENT_TICKET,
      :P1570_CONSENT_ADMIN,:P1570_CONSENT_REASON,:P1570_CONSENT_HOURS);
end;""", when_button="grant-ticket", success="Temporary ticket access granted."),
        A.region_static("revoke-consent", "Revoke access", 50,
                        '<p>Revoking a grant prevents further ticket access immediately.</p>',
                        template="@/standard", css="af-form-card").add(A.cond_expr(owner)),
        P.select("P1570_CONSENT_GRANT", 10, "revoke-consent", "Active grant", required=False,
                 lov_sql="select 'Grant ' || grant_id || ' / ticket ' || ticket_id || ' / admin ' || admin_user_id d, grant_id r "
                         "from saas_support_access where status='APPROVED' and " + guard + " order by grant_id desc"),
        A.button("revoke-ticket", "REVOKE_TICKET", "Revoke access", 20, "revoke-consent", validate=False,
                 condition=A.cond_expr(owner), confirm="Revoke this ticket grant?"),
        A.process_code("revoke-ticket", "Revoke ticket consent", 40,
                       "saas_platform.revoke_support_access(:P1570_CONSENT_GRANT);",
                       when_button="revoke-ticket", success="Ticket access revoked."),
        X.ir_region("support-grants", "Temporary support access history", 60,
                    "select grant_id,ticket_id,admin_user_id,to_char(expires_at,'YYYY-MM-DD HH24:MI:SS') expires_utc,"
                    "status from saas_support_access where " + guard,
                    [(n, {"dt":"number"} if n.endswith("_id") else {}) for n in
                     ("grant_id","ticket_id","admin_user_id","expires_utc","status")],
                    "grant_id", export=False, page_id=1570).add(A.cond_expr(owner)),
    ]


# ------------------------------------------------------------------------------------------------ 53 - 57 help
def help_screens(sec):
    t, d = "Getting Started", "Your setup checklist and what to do next."
    steps = """declare l_out clob; l_pct number := saas_onboard.progress_pct;
  procedure add(p in varchar2) is begin l_out := l_out || p; end;
begin
  add('<div class="af-card"><div class="af-usage-row"><span>Setup progress</span><strong>' || l_pct || '%</strong>'
   || '<div class="af-progress" role="progressbar" aria-label="Setup progress" aria-valuemin="0" aria-valuemax="100" aria-valuenow="'
   || l_pct || '" style="grid-column:1/-1"><span style="width:' || l_pct || '%"></span></div></div></div>');
  add('<ol class="af-steps-list">');
  for s in (select * from json_table(saas_onboard.steps_json, '$[*]' columns (no number path '$.no', title varchar2(100) path '$.title',
                    hint varchar2(200) path '$.hint', page_id number path '$.page', done varchar2(5) path '$.done'))) loop
    add('<li class="' || case when s.done = 'true' then 'is-done' end || '"><span class="af-step-mark" aria-hidden="true">'
     || case when s.done = 'true' then '<span class="fa fa-check"></span>' else to_char(s.no) end || '</span><div><strong>'
     || apex_escape.html(s.title) || '</strong><span>' || apex_escape.html(s.hint) || '</span></div>'
     || case when s.done = 'true' then '<span class="af-badge af-badge--COMPLETED">Done</span>'
             when saas_authz.page_access_y(s.page_id) = 'Y' then
               '<a class="af-btn" href="' || apex_page.get_url(p_page => s.page_id) || '">Open<span class="u-vh"> '
               || apex_escape.html(s.title) || '</span></a>' end || '</li>');
  end loop;
  add('</ol>');
  return l_out;
end;"""
    A.write_page(page(1530, t, "CFG.DASHBOARD", 53, [head(53, t, d, sec), A.region_plsql("steps", "Steps", 10, steps)]))

    t, d = "Tutorial Videos", "Short videos that explain each area."
    tut = """declare l_out clob; l_n number := 0;
  procedure add(p in varchar2) is begin l_out := l_out || p; end;
begin
  add('<div class="af-cfg-grid">');
  for v in (select * from saas_tutorials_v where status = 'AVAILABLE' and video_url like 'https://%' order by display_order) loop
    l_n := l_n + 1;
    add('<a class="af-cfg-card" href="' || apex_escape.html_attribute(v.video_url) || '" target="_blank" rel="noopener noreferrer">'
     || '<span class="af-cfg-card__icon"><span class="fa fa-play-circle-o" aria-hidden="true"></span></span><span class="af-cfg-card__body">'
     || '<span class="af-cfg-card__eyebrow">' || apex_escape.html(v.category) || nvl2(v.duration_minutes, ' - ' || v.duration_minutes || ' min', null)
     || '</span><strong>' || apex_escape.html(v.title) || '</strong><span>' || apex_escape.html(v.description) || '</span></span></a>');
  end loop;
  add('</div>');
  if l_n = 0 then
    return '<div class="af-empty"><span class="fa fa-film" aria-hidden="true"></span><h2>Tutorial videos are being prepared</h2>'
        || '<p>No videos are published yet. Until then, the Getting Started checklist and the Knowledge Base explain each step.</p>'
        || '<p><a class="af-btn" href="' || apex_page.get_url(p_page => 1550) || '">Open the Knowledge Base</a></p></div>';
  end if;
  return l_out;
end;"""
    A.write_page(page(1540, t, "HLP.TUTORIAL", 54, [head(54, t, d, sec), A.region_plsql("videos", "Videos", 10, tut)]))

    t, d = "Knowledge Base", "Answers to common questions."
    kb_cols = [("article_id", {"type": "hidden", "dt": "number"}), ("title", {"heading": "Article"}),
               ("category", {"heading": "Category"}), ("summary", {"heading": "Summary"}),
               ("updated", {"heading": "Updated (UTC)"})]
    kq = """select article_id, title, category, summary, to_char(nvl(updated_at, created_at), 'YYYY-MM-DD') updated
  from saas_kb_articles_v where status = 'PUBLISHED' and language_code = 'en'"""
    A.write_page(page(1550, t, "HLP.KB", 55, [
        head(55, t, d, sec),
        X.ir_region("report", t, 10, kq, kb_cols, "article_id", link_page=1551,
                    link_items={"P1551_ID": "\\#ARTICLE_ID#\\"}, page_id=1550, export=False,
                    no_data="No articles are published yet.")]))
    art = """declare l saas_kb_articles_v%rowtype;
begin
  select * into l from saas_kb_articles_v where article_id = :P1551_ID and status = 'PUBLISHED';
  return '<article class="af-article"><h2>' || apex_escape.html(l.title) || '</h2><p class="af-muted">'
      || apex_escape.html(l.summary) || '</p>' || l.body_html || '</article>';   -- platform-authored, sanitized on save
exception when no_data_found then return '<p>This article is not available.</p>';
end;"""
    A.write_page(modal(1551, "Article", "HLP.KB", [
        A.region_plsql("article", "Article", 5, art, slot="contentBody"),
        c("region", "hold", name="Hidden", type="staticContent").add(
            g("layout", sequence=10, slot="contentBody"),
            g("appearance", template="@/blank-with-attributes", templateOptions="#DEFAULT#")),
        dlg_buttons(), hidden_item("P1551_ID", 1, "hold"), *cancel_button("Close")], width="760"))

    # 57 support requests
    t, d = "Support Requests", "Ask for help and follow your requests."
    cols = [("ticket_id", {"type": "hidden", "dt": "number"}), ("ticket_no", {"heading": "Request"}),
            ("subject", {"heading": "Subject"}), ("category", {"heading": "Category"}),
            ("priority", {"heading": "Priority", "html": '<span class="af-badge af-badge--#PRIORITY#">#PRIORITY#</span>'}),
            ("status", {"heading": "Status", "html": X.status_html()}), ("created_at", {"heading": "Opened (UTC)"}),
            ("updated_at", {"heading": "Updated (UTC)"})]
    q = """select ticket_id, ticket_no, subject, initcap(replace(category, '_', ' ')) category, priority, status,
       to_char(created_at, 'YYYY-MM-DD HH24:MI') created_at, to_char(updated_at, 'YYYY-MM-DD HH24:MI') updated_at
  from saas_support_requests_v"""
    A.write_page(page(1570, t, "HLP.SUPPORT", 57, [
        head(57, t, d, sec),
        X.ir_region("report", t, 10, q, cols, "ticket_id", link_page=1572, link_items={"P1572_ID": "\\#TICKET_ID#\\"},
                    page_id=1570, no_data="No support requests yet."),
        create_button(1571, "New request", icon="fa-plus"), refresh_on_close(),
        *support_consent_controls()]))
    F = "P1571"
    create = f"""declare l number;
begin
  l := saas_config.create_support_request(:{F}_CATEGORY, :{F}_SUBJECT, :{F}_DESCRIPTION, :{F}_PRIORITY);
end;"""
    A.write_page(modal(1571, "New support request", "HLP.SUPPORT", [
        c("region", "form", name="Request", type="staticContent").add(
            g("layout", sequence=10, slot="contentBody"),
            g("appearance", template="@/blank-with-attributes", templateOptions="#DEFAULT#", cssClasses="af-form")),
        dlg_buttons(),
        P.select(f"{F}_CATEGORY", 10, "form", "Category", static=X.static_lov(
            ("GENERAL", "ACCOUNT", "BILLING", "CONFIGURATION", "BUG", "FEATURE_REQUEST", "SECURITY"))),
        P.select(f"{F}_PRIORITY", 20, "form", "Priority", static=X.static_lov(("LOW", "NORMAL", "HIGH", "URGENT"))),
        P.text(f"{F}_SUBJECT", 30, "form", "Subject", maxlen=200),
        textarea(f"{F}_DESCRIPTION", 40, "form", "Describe the problem", maxlen=8000, rows=6),
        *cancel_button(),
        A.button("send", "SEND", "Send request", 30, "buttons", slot="next", hot=True, condition=A.cond_expr(perm("CREATE"))),
        api_process("send", "Send request", 10, create, when_button="send",
                    success="Request received. We have sent you a confirmation email."),
        close_dialog(1571, "SEND"),
    ], width="640"))
    F = "P1572"
    thread = f"""declare l saas_support_requests_v%rowtype; l_out clob;
  procedure add(p in varchar2) is begin l_out := l_out || p; end;
begin
  select * into l from saas_support_requests_v where ticket_id = :{F}_ID;
  :{F}_STATUS := l.status;
  add('<div class="af-ticket-head"><strong>' || apex_escape.html(l.ticket_no) || '</strong> <span class="af-badge af-badge--'
   || l.status || '">' || l.status || '</span> <span class="af-badge">' || apex_escape.html(l.priority) || '</span></div>'
   || '<h2 class="af-section-title">' || apex_escape.html(l.subject) || '</h2><ol class="af-thread">'
   || '<li><div class="af-thread__meta">You - ' || to_char(l.created_at, 'YYYY-MM-DD HH24:MI') || ' UTC</div><div class="af-thread__body">'
   || replace(apex_escape.html(dbms_lob.substr(l.description, 8000, 1)), chr(10), '<br>') || '</div></li>');
  for r in (select * from saas_support_replies_v where ticket_id = l.ticket_id and is_internal = 'N' order by created_at) loop
    add('<li class="' || case when r.is_staff = 'Y' then 'is-staff' end || '"><div class="af-thread__meta">'
     || case when r.is_staff = 'Y' then 'Support team' else 'Your workspace' end || ' - ' || to_char(r.created_at, 'YYYY-MM-DD HH24:MI')
     || ' UTC</div><div class="af-thread__body">' || replace(apex_escape.html(dbms_lob.substr(r.body, 8000, 1)), chr(10), '<br>')
     || '</div></li>');
  end loop;
  add('</ol>');
  if l.resolution is not null then
    add('<div class="af-callout af-callout--success"><div><strong>Resolution:</strong> ' || apex_escape.html(l.resolution) || '</div></div>');
  end if;
  return l_out;
exception when no_data_found then return '<p>This request is not available.</p>';
end;"""
    load = f"select status into :{F}_STATUS from saas_support_requests_v where ticket_id = :{F}_ID;"
    A.write_page(modal(1572, "Support request", "HLP.SUPPORT", [
        A.region_plsql("thread", "Conversation", 5, thread, slot="contentBody"),
        c("region", "form", name="Reply", type="staticContent").add(
            g("layout", sequence=10, slot="contentBody"),
            g("appearance", template="@/blank-with-attributes", templateOptions="#DEFAULT#", cssClasses="af-form")),
        dlg_buttons(),
        hidden_item(f"{F}_ID", 1, "form"), hidden_item(f"{F}_STATUS", 2, "form"),
        A.item(f"{F}_REPLY", "textarea", 10, "form", "Your reply",
               appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#", "height": 4},
               settings={"autoHeight": True, "resizable": True}, validation={"maxLength": 8000},
               serverSideCondition={"type": "expression", "language": "plsql",
                                    "plsqlExpression": A.plsql(f":{F}_STATUS <> 'CLOSED' and {perm('CREATE')}")}),
        *cancel_button("Close"),
        A.button("close-req", "CLOSE_REQUEST", "Close request", 20, "buttons", slot="next",
                 confirm="Close this request? You can open a new one at any time.",
                 condition=A.cond_expr(f":{F}_STATUS <> 'CLOSED' and {perm('EDIT')}")),
        A.button("reply", "REPLY", "Send reply", 30, "buttons", slot="next", hot=True,
                 condition=A.cond_expr(f":{F}_STATUS <> 'CLOSED' and {perm('CREATE')}")),
        A.process_code("load", "Load request", 10, load, point="beforeHeader"),
        A.validation_fn("reply-required", "Reply required", 10, f"return :{F}_REPLY is not null;", "Write a reply first.",
                        item_name=f"{F}_REPLY", when_button="reply"),
        api_process("reply", "Send reply", 10, f"saas_config.add_support_reply(:{F}_ID, :{F}_REPLY);", when_button="reply",
                    success="Reply sent."),
        api_process("close-req", "Close request", 20, f"saas_config.close_support_request(:{F}_ID);",
                    when_button="close-req", success="Request closed."),
        close_dialog(1572, "REPLY,CLOSE_REQUEST"),
    ], width="720"))


# ------------------------------------------------------------------------------------------------ entry point
def build(SEC):
    settings_screen(18, SEC["usr"], "Security Settings", "USR.SECURITY",
                    "Session timeout, password expiry and related workspace policies.", True)
    settings_screen(31, SEC["sys"], "General Settings", "SYS.GENERAL", "Workspace-wide preferences.", False)
    org_profile(SEC["org"])
    users(SEC["usr"])
    invitations(SEC["usr"])
    api_keys(SEC["int"])
    email_config(SEC["int"])
    scheduled_tasks(SEC["int"])
    performance(SEC["aud"])
    subscription(SEC["sub"])
    help_screens(SEC["hlp"])
    accept_invitation_page()
