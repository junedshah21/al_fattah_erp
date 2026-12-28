"""Generic report + modal form generator driven by the data model (model.py).

A list page (interactive report on the entity's secure view) and a modal form page (form region on the same
view) are produced for an entity. Security is not delegated to the UI: the secure view filters rows by the
trusted tenant/company context and the compound trigger on the base table checks the permission of every
insert/update/delete. The UI only mirrors those rules (buttons are hidden when the permission is missing).
"""
import zlib

import apexgen as A
from apxw import c, g
import ddl
import model
from core import GLOBAL, GLOBAL_EXT, PLATFORM, COMPANY, BRANCH, TENANT

AUDIT_COLS = ("created_at", "created_by", "updated_at", "updated_by")
HIDDEN_ALWAYS = ("tenant_id", "company_id", "branch_id", "row_version")


def end_user_alias(n):
    out = ""
    while n > 0:
        n, r = divmod(n - 1, 26)
        out = chr(65 + r) + out
    return out


def num_id(*parts):
    return str(9000000000 + zlib.crc32("|".join(map(str, parts)).encode()))


def label_of(name, col):
    if col is not None:
        return col.label_text
    return {"status": "Status", "created_at": "Created", "created_by": "Created By", "updated_at": "Updated",
            "updated_by": "Updated By", "record_owner": "Owner"}.get(name, name.replace("_", " ").title())


def status_html(col_alias="STATUS"):
    return f'<span class="af-badge af-badge--#{col_alias}#">#{col_alias}#</span>'


def static_lov(values):
    return "STATIC2:" + ",".join(f"{v.replace('_', ' ').title()};{v}" for v in values)


def page_head(title, desc, section, icon, actions_html=""):
    return (f'<div class="af-page-head"><div class="af-page-head__icon"><span class="fa {icon}" aria-hidden="true"></span></div>'
            f'<div class="af-page-head__text"><nav class="af-crumbs" aria-label="Breadcrumb"><a href="f?p=&APP_ID.:1000:&SESSION.">'
            f'Configuration</a><span aria-hidden="true">/</span><span>{A.esc_html(section)}</span></nav>'
            f'<h1>{A.esc_html(title)}</h1><p>{A.esc_html(desc)}</p></div>{actions_html}</div>')


def entity_cols(e):
    """(name, col_or_None) of the secure view in order."""
    out = [(n, col) for n, _, col in ddl.all_columns(e) if col is None or not col.sensitive]
    if ddl.ext_semantics(e):
        out.append(("record_owner", None))
    return out


# ------------------------------------------------------------------------------------------------ report
def ir_region(ident, name, seq, sql_query, columns, pk, link_page=None, link_items=None, export=True,
              default_cols=None, sort_col=None, no_data="No records yet.", region_static_id=None, page_id=0,
              css_extra=None):
    r = c("region", ident, name=name, type="interactiveReport")
    r.add(g("source", location="localDatabase", type="sqlQuery", sqlQuery=A.sql(sql_query)),
          g("layout", sequence=seq, slot="body"),
          g("appearance", template="@/standard",
            templateOptions=["#DEFAULT#", "t-Region--removeHeader js-removeLandmark", "t-Region--scrollBody"],
            cssClasses="af-report" + (f" {css_extra}" if css_extra else "")))
    if link_page:
        r.add(g("link", linkColumn="customTarget",
                target={"page": link_page, "items": link_items or {}},
                linkIcon='<span class="fa fa-pencil-square-o" aria-hidden="true" title="Open"></span><span class="u-vh">Open</span>'))
    else:
        r.add(g("link", linkColumn="exclude"))
    r.add(g("pagination", type="rowRangesXToYOfZ"),
          g("messages", whenNoDataFound=no_data,
            whenMoreDataFound="More than #MAX_ROW_COUNT# rows. Please filter the report."),
          g("actionsMenu", subscription=False if export else None, flashback=False, savePublicReport=False,
            download=bool(export)),
          g("advanced", savedReportMappingIdentifier=num_id(page_id, ident, "saved"), staticId=region_static_id))
    if export:
        r.add(g("download", formats=["csv", "html", "excel", "pdf"], authorization="@page-export",
                filename=name.lower().replace(" ", "_").replace("&", "and"), sendAsEmail=False))
    seqn = 1
    for alias, cdef in columns:
        typ = cdef.get("type", "plainText")
        col = c("column", alias.upper(), type=typ)
        col.add(g("heading", heading=cdef.get("heading", alias.replace("_", " ").title())))
        col.add(g("layout", sequence=seqn),
                g("source", dataType=cdef.get("dt", "varchar2"), primaryKey=True if alias == pk else None))
        if cdef.get("lov"):
            col.add(g("lov", lov=f"@{cdef['lov']}"))
        if cdef.get("html"):
            col.add(g("columnFormatting", htmlExpression=cdef["html"]))
        if cdef.get("mask"):
            col.add(g("appearance", formatMask=cdef["mask"]))
        if cdef.get("escape") is False:
            col.add(g("security", escapeSpecialChars=False))
        col.add(g("advanced", endUserAlias=end_user_alias(seqn)))
        r.add(col)
        seqn += 1
    shown = default_cols or [a for a, d in columns if d.get("type", "plainText") != "hidden"][:8]
    sr = c("savedReport", num_id(page_id, ident, "primary"), visibility="primaryDefault")
    sr.add(g("view", rowsPerPage=25))
    for i, a in enumerate(shown, 1):
        sr.add(c("displayColumn", a.upper(), sequence=i))
    if sort_col:
        sr.add(c("sort", None, g("sort", sequence=1, direction=None), column=sort_col.upper()))
    r.add(sr)
    return r


def report_columns(e, include_audit=True):
    cols = []
    for name, col in entity_cols(e):
        d = {"heading": label_of(name, col)}
        bt = col.base_type if col else ("NUMBER" if name.endswith("_id") else
                                        "TIMESTAMP" if name.endswith("_at") else "VARCHAR2")
        if name == e.pk or name in HIDDEN_ALWAYS or (col is not None and (not col.report or col.ui in ("none", "hidden"))):
            d["type"] = "hidden"
        if bt in ("CLOB", "BLOB", "RAW"):
            continue
        if bt == "NUMBER":
            d["dt"] = "number"
            d["align"] = "end"
        elif bt in ("DATE",):
            d["dt"] = "date"
            d["mask"] = "DD-MON-YYYY"
        elif bt.startswith("TIMESTAMP"):
            d["dt"] = "date" if False else "varchar2"
        if name == "status" or name == "record_owner":
            d["html"] = status_html(name.upper())
        if col is not None and col.lov and col.lov in LOV_SQL and d.get("type") != "hidden":
            d["type"] = "plainTextBasedOnLov"
            d["lov"] = lov_ident(col.lov)
        if col is not None and col.values == ("Y", "N") and d.get("type") != "hidden":
            d["html"] = '<span class="af-yn af-yn--#' + name.upper() + '#">#' + name.upper() + '#</span>'
        if name in AUDIT_COLS and not include_audit:
            continue
        cols.append((name, d))
    return cols


def select_list(e, cols):
    out = []
    for name, d in cols:
        if name.endswith("_at") and (d.get("dt") == "varchar2"):
            out.append(f"to_char({name}, 'YYYY-MM-DD HH24:MI') || ' UTC' {name}" if name in AUDIT_COLS
                       else f"to_char({name}, 'YYYY-MM-DD HH24:MI') {name}")
        else:
            out.append(name)
    return out


# ------------------------------------------------------------------------------------------------ form items
def item_for(P, e, name, col, region, seq):
    it_name = f"{P}_{name.upper()}"
    bt = col.base_type if col else "VARCHAR2"
    req = bool(col and col.req and col.default is None)
    tmpl = "@/required-floating" if req else "@/optional-floating"
    src = {"formRegion": f"@{region}", "column": name.upper(),
           "dataType": "number" if bt == "NUMBER" else ("date" if bt == "DATE" else
                                                        "timestamp" if bt.startswith("TIMESTAMP") else
                                                        "clob" if bt == "CLOB" else "varchar2")}
    label = label_of(name, col)
    help_ = {"inlineHelpText": col.help} if col is not None and col.help else {}
    ui = col.ui if col else "auto"
    if col is not None and (col.readonly or ui == "display"):
        return A.item(it_name, "displayOnly", seq, region, label, appearance={"template": "@/optional-floating",
                      "templateOptions": "#DEFAULT#"}, source=dict(src, queryOnly=True), help=help_)
    if col is not None and ui == "hidden":
        return A.item(it_name, "hidden", seq, region, None, source=src)
    length = None
    if "(" in (col.type if col else ""):
        try:
            length = int(col.type.split("(")[1].split()[0].split(",")[0].rstrip(")"))
        except ValueError:
            length = None
    val = {"valueRequired": req}
    if col is not None and col.values == ("Y", "N") or ui == "switch":
        return A.item(it_name, "switch", seq, region, label,
                      appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#"},
                      settings={"useDefaults": False, "onValue": "Y", "onLabel": "Yes", "offValue": "N", "offLabel": "No"},
                      source=src, help=help_)
    if col is not None and (col.values or col.lov or col.lov_sql or ui == "selectmany"):
        many = ui == "selectmany"
        if col.values:
            lov = {"type": "staticValues", "staticValues": static_lov(col.values)}
        elif col.lov and col.cascade_parent and col.lov in CASCADE_SQL:
            lov = {"type": "sqlQuery", "sqlQuery": A.sql(CASCADE_SQL[col.lov].format(parent=f"{P}_{col.cascade_parent.upper()}"))}
        elif col.lov:
            lov = {"type": "sharedComponent", "lov": f"@{lov_ident(col.lov)}"}
        else:
            lov = {"type": "sqlQuery", "sqlQuery": A.sql(col.lov_sql)}
        if not many:
            lov.update({"displayExtraValues": False, "displayNullValue": True, "nullDisplayValue": "- Select -"})
        groups = dict(appearance={"template": tmpl, "templateOptions": "#DEFAULT#"}, validation=val,
                      lov=lov, source=src, help=help_)
        if col.cascade_parent:
            groups["cascadingLov"] = {"parentItems": f"{P}_{col.cascade_parent.upper()}",
                                      "itemsToSubmit": f"{P}_{col.cascade_parent.upper()}", "parentRequired": False}
        if many:
            groups["multipleValues"] = {"type": "delimitedList", "separator": ","}
            return A.item(it_name, "selectMany", seq, region, label, **groups)
        return A.item(it_name, "selectList", seq, region, label, **groups)
    if bt == "NUMBER":
        return A.item(it_name, "numberField", seq, region, label,
                      appearance={"template": tmpl, "templateOptions": "#DEFAULT#"}, validation=val, source=src,
                      help=help_)
    if bt == "DATE" or bt.startswith("TIMESTAMP"):
        return A.item(it_name, "datePicker", seq, region, label,
                      appearance={"template": tmpl, "templateOptions": "#DEFAULT#", "formatMask": "YYYY-MM-DD"
                                  if bt == "DATE" else "YYYY-MM-DD HH24:MI"},
                      settings={"showTime": bt != "DATE", "displayAs": "popup"},
                      validation=val, source=src, help=help_)
    if ui == "textarea" or bt == "CLOB" or (length and length >= 1000):
        return A.item(it_name, "textarea", seq, region, label,
                      appearance={"template": tmpl, "templateOptions": "#DEFAULT#", "height": 4},
                      settings={"autoHeight": True, "resizable": True},
                      validation=dict(val, maxLength=None if bt == "CLOB" else length), source=src, help=help_)
    if ui == "color":
        return A.item(it_name, "colorPicker", seq, region, label,
                      appearance={"template": tmpl, "templateOptions": "#DEFAULT#"}, validation=val, source=src)
    settings = {}
    if ui == "email":
        settings["subtype"] = "email"
    elif ui == "url":
        settings["subtype"] = "url"
    if col is not None and col.upper:
        settings["textCase"] = "upper"
    elif col is not None and col.lower:
        settings["textCase"] = "lower"
    return A.item(it_name, "textField", seq, region, label,
                  appearance={"template": tmpl, "templateOptions": "#DEFAULT#"},
                  validation=dict(val, maxLength=length), settings=settings or None, source=src, help=help_)


def form_page(page_id, e, title, resource, region_note=None, extra_members=(), skip_cols=(), after_dml=None,
              allow_delete=True, readonly=False):
    P = f"P{page_id}"
    region = "record"
    view = ddl.view_name(e)
    ext = ddl.ext_semantics(e)
    p = A.app_page(page_id, title, f"{e.table.replace('_', '-').upper()}-FORM", title, "PERMISSION",
                   permission=f"{resource}:VIEW", area="CONFIG", modal=True, group="configuration")
    members = [
        A.region_static("buttons", "Buttons", 20, None, slot="dialogFooter", template="@/buttons-container"),
        c("region", region, name=title, type="form").add(
            g("source", location="localDatabase", tableName=view.upper()),
            g("layout", sequence=10, slot="contentBody"),
            g("appearance", template="@/blank-with-attributes", templateOptions="#DEFAULT#", cssClasses="af-form"),
            g("edit", enabled=False) if readonly else
            g("edit", enabled=True, allowedOperations=["add", "update"] + (["delete"] if allow_delete else []))),
    ]
    if region_note:
        members.append(A.region_static("note", "Note", 5, f'<div class="af-callout af-callout--info"><div>{region_note}</div></div>',
                                       slot="contentBody"))
    seq = 10
    members.append(c("pageItem", f"{P}_{e.pk.upper()}", type="hidden").add(
        g("layout", sequence=seq, region=f"@{region}", slot="regionBody"),
        g("source", formRegion=f"@{region}", column=e.pk.upper(), dataType="number" if ddl.pk_is_identity(e) else "varchar2",
          primaryKey=True),
        g("security", sessionStateProtection="checksumRequiredSessionLevel")))
    if ext:
        members.append(c("pageItem", f"{P}_RECORD_OWNER", type="hidden").add(
            g("layout", sequence=11, region=f"@{region}", slot="regionBody"),
            g("source", formRegion=f"@{region}", column="RECORD_OWNER", dataType="varchar2", queryOnly=True)))
    for name, col in entity_cols(e):
        if col is None or name in skip_cols or name == e.pk:
            continue
        if col.sensitive or not col.form or col.ui == "none" or col.base_type in ("BLOB", "RAW"):
            continue
        seq += 10
        members.append(item_for(P, e, name, col, region, seq))
    if e.status_values:
        seq += 10
        members.append(A.item(f"{P}_STATUS", "selectList", seq, region, "Status",
                              appearance={"template": "@/required-floating", "templateOptions": "#DEFAULT#"},
                              validation={"valueRequired": True},
                              lov={"type": "staticValues", "staticValues": static_lov(e.status_values),
                                   "displayExtraValues": False, "displayNullValue": False},
                              default={"type": "static", "staticValue": e.status_default},
                              source={"formRegion": f"@{region}", "column": "STATUS", "dataType": "varchar2"}))
    if e.audit:
        seq += 10
        members.append(A.region_plsql("audit-info", "Record history", 15, f"""declare l {view}%rowtype;
begin
  if :{P}_{e.pk.upper()} is null then return null; end if;
  select * into l from {view} where {e.pk} = :{P}_{e.pk.upper()};
  return '<p class="af-audit-line"><span class="fa fa-history" aria-hidden="true"></span> '
      || apex_escape.html('Created ' || to_char(l.created_at, 'YYYY-MM-DD HH24:MI') || ' UTC by ' || l.created_by
         || case when l.updated_at is not null then ' - updated ' || to_char(l.updated_at, 'YYYY-MM-DD HH24:MI')
                 || ' UTC by ' || l.updated_by end || ' - version ' || l.row_version) || '</p>';
exception when no_data_found then return null;
end;""", slot="contentBody", items_to_submit=None))
        members.append(c("pageItem", f"{P}_ROW_VERSION", type="hidden").add(
            g("layout", sequence=seq + 1, region=f"@{region}", slot="regionBody"),
            g("source", formRegion=f"@{region}", column="ROW_VERSION", dataType="number")))
    pk_item = f"{P}_{e.pk.upper()}"
    platform_row = f" and nvl(:{P}_RECORD_OWNER, 'TENANT') = 'TENANT'" if ext else ""
    members += [
        A.button("cancel", "CANCEL", "Cancel", 10, "buttons", slot="close", action="definedByDynamicAction"),
        A.button("delete", "DELETE", "Delete", 20, "buttons", slot="delete",
                 options=["#DEFAULT#", "t-Button--danger", "t-Button--simple"], validate=False, db_action="delete",
                 confirm="Delete this record? If other records use it, deactivate it instead.",
                 condition=A.cond_expr(f":{pk_item} is not null and saas_authz.page_perm_y(:APP_PAGE_ID, 'MANAGE') = 'Y'{platform_row}"))
        if allow_delete and not readonly else None,
        A.button("save", "SAVE", "Save changes", 30, "buttons", slot="next", hot=True, db_action="update",
                 condition=A.cond_expr(f":{pk_item} is not null and saas_authz.page_perm_y(:APP_PAGE_ID, 'EDIT') = 'Y'{platform_row}"))
        if not readonly else None,
        A.button("create", "CREATE", "Create", 40, "buttons", slot="next", hot=True, db_action="insert",
                 condition=A.cond_expr(f":{pk_item} is null and saas_authz.page_perm_y(:APP_PAGE_ID, 'CREATE') = 'Y'"))
        if not readonly else None,
        c("dynamicAction", "cancel-dialog", name="Cancel Dialog").add(
            g("execution", sequence=10), g("when", event="click", selectionType="button", button="@cancel"),
            c("action", "cancel", g("execution", sequence=10, fireOnInit=False), action="cancelDialog")),
        c("process", "init-form", name="Initialize form", type="formInitialization", formRegion=f"@{region}").add(
            g("execution", sequence=10, point="beforeHeader"),
            g("advanced", executionMappingIdentifier=A.exec_id(page_id, "init"))),
        c("process", "dml", name="Save record", type="formAutoRowProcessing", formRegion=f"@{region}").add(
            g("execution", sequence=10),
            g("advanced", executionMappingIdentifier=A.exec_id(page_id, "dml")),
            g("successMessage", successMessage="Saved."),
            g("serverSideCondition", type="requestIsContainedInValue", value="CREATE,SAVE,DELETE"))
        if not readonly else None,
    ]
    if after_dml:
        members.append(A.process_code("after-dml", "After save", 20, after_dml,
                                      condition=g("serverSideCondition", type="requestIsContainedInValue", value="CREATE,SAVE")))
    members.append(c("process", "close", name="Close dialog", type="closeDialog").add(
        g("settings", showSuccessMessages=True),
        g("execution", sequence=50),
        g("advanced", executionMappingIdentifier=A.exec_id(page_id, "close")),
        g("serverSideCondition", type="requestIsContainedInValue", value="CREATE,SAVE,DELETE")))
    members += list(extra_members)
    p.add(*[m for m in members if m is not None])
    return p


def list_page(page_id, form_id, e, title, desc, section, icon, resource, screen_no=None, extra_regions=(),
              create_label="Create", where=None, order=None, note=None, export=True, can_create=True):
    view = ddl.view_name(e)
    cols = report_columns(e)
    sel = ",\n       ".join(select_list(e, cols))
    q = f"select {sel}\n  from {view}" + (f"\n where {where}" if where else "")
    head = page_head(title, desc, section, icon)
    p = A.app_page(page_id, title, f"{e.table.replace('_', '-').upper()}", title, "PERMISSION",
                   permission=f"{resource}:VIEW", area="CONFIG", screen_no=screen_no, group="configuration",
                   inline_css=None)
    members = [A.region_static("head", "Header", 5, head, slot="body",
                               template="@/blank-with-attributes-no-grid", css="af-head-region")]
    if note:
        members.append(A.region_static("note", "Note", 8, f'<div class="af-callout af-callout--info"><div>{note}</div></div>'))
    default_cols = [a for a, d in cols if d.get("type") != "hidden" and a not in AUDIT_COLS][:7]
    if "status" in [a for a, _ in cols] and "status" not in default_cols:
        default_cols.append("status")
    ir = ir_region("report", title, 10, q, cols, e.pk, link_page=form_id,
                   link_items={f"P{form_id}_{e.pk.upper()}": f"\\#{e.pk.upper()}#\\"}, export=export,
                   default_cols=default_cols, page_id=page_id,
                   no_data=f"No {title.lower()} yet." + (" Use Create to add the first one." if can_create else ""))
    members.append(ir)
    if can_create:
        members.append(A.button("create", "CREATE", create_label, 10, "report", slot="rightOfInteractiveReportSearchBar",
                                hot=True, icon="fa-plus", action="redirectThisApp",
                                target={"page": form_id, "clearCache": str(form_id)},
                                condition=g("security", authorizationScheme="@page-create")))
    members.append(c("dynamicAction", "dialog-closed", name="Refresh after dialog").add(
        g("execution", sequence=10),
        g("when", event="apexafterclosedialog", selectionType="region", region="@report"),
        c("action", "refresh", g("affectedElements", selectionType="region", region="@report"),
          g("execution", sequence=10, fireOnInit=False), action="refresh")))
    members += list(extra_regions)
    p.add(*members)
    return p


# ------------------------------------------------------------------------------------------------ LOVs
def lov_ident(name):
    return "m-" + name.lower().replace("_", "-")


LOV_SQL = {
    "AI_PROVIDERS": "select 'Not configured' d, 'NONE' r from dual union all select 'OCI Generative AI', 'OCI_GENAI' from dual union all select 'OpenAI-compatible endpoint', 'OPENAI_COMPATIBLE' from dual",
    "API_SCOPES": "select initcap(replace(resource_name, '_', ' ')) || ' (read)' d, resource_code || ':READ' r from (select distinct resource_code, resource_name from saas_permissions where is_platform = 'N') order by 1",
    "APPROVAL_LEVELS": "select 'Level ' || level_no || ' - ' || level_name d, level_id r from cfg_approval_levels_v where status = 'ACTIVE' and workflow_id = :P1221_WORKFLOW_ID order by level_no",
    "BANKS": "select bank_name || nvl2(swift_bic, ' (' || swift_bic || ')', null) d, bank_id r from cfg_banks_v where status = 'ACTIVE' order by 1",
    "BRANCHES": "select branch_name || ' (' || branch_code || ')' d, branch_id r from saas_branches_v where status = 'ACTIVE' order by 1",
    "BUSINESS_UNITS": "select bu_name d, business_unit_id r from saas_business_units_v where status = 'ACTIVE' order by 1",
    "CITIES": "select city_name d, city_id r from cfg_cities_v where status = 'ACTIVE' order by 1",
    "COMPANIES": "select legal_name || ' (' || company_code || ')' d, company_id r from saas_companies_v where status = 'ACTIVE' order by 1",
    "COMPANY_TYPES": "select d, r from (select 'Limited liability company' d, 'LLC' r, 1 o from dual union all select 'Public limited company', 'PLC', 2 from dual union all select 'Private limited company', 'PRIVATE_LTD', 3 from dual union all select 'Sole proprietorship', 'SOLE_PROPRIETOR', 4 from dual union all select 'Partnership', 'PARTNERSHIP', 5 from dual union all select 'Branch of a foreign company', 'FOREIGN_BRANCH', 6 from dual union all select 'Free zone establishment', 'FREE_ZONE', 7 from dual union all select 'Non-profit organization', 'NON_PROFIT', 8 from dual union all select 'Government entity', 'GOVERNMENT', 9 from dual union all select 'Other', 'OTHER', 10 from dual) order by o",
    "COUNTRIES": "select country_name d, country_code r from cfg_countries where status = 'ACTIVE' order by 1",
    "CURRENCIES": "select currency_code || ' - ' || currency_name d, currency_code r from cfg_currencies where status = 'ACTIVE' order by 1",
    "DATE_FORMATS": "select d, r from (select '2026-12-31 (ISO)' d, 'YYYY-MM-DD' r, 1 o from dual union all select '31/12/2026', 'DD/MM/YYYY', 2 from dual union all select '12/31/2026', 'MM/DD/YYYY', 3 from dual union all select '31.12.2026', 'DD.MM.YYYY', 4 from dual union all select '31-Dec-2026', 'DD-Mon-YYYY', 5 from dual) order by o",
    "DEPARTMENTS": "select department_name d, department_id r from saas_departments_v where status = 'ACTIVE' order by 1",
    "DOCUMENT_TYPES": "select type_name d, document_type r from cfg_document_types_v where status = 'ACTIVE' order by 1",
    "EMAIL_TEMPLATES": "select template_name d, template_code r from (select distinct template_code, template_name from saas_email_templates where status = 'ACTIVE') order by 1",
    "FIN_YEARS": "select fy_name || ' (' || to_char(start_date, 'YYYY-MM-DD') || ' - ' || to_char(end_date, 'YYYY-MM-DD') || ')' d, fy_id r from cfg_financial_years_v order by start_date desc",
    "INDUSTRIES": "select d, r from (select 'Agriculture' d, 'AGRICULTURE' r from dual union all select 'Automotive', 'AUTOMOTIVE' from dual union all select 'Construction', 'CONSTRUCTION' from dual union all select 'Distribution & wholesale', 'DISTRIBUTION' from dual union all select 'Education', 'EDUCATION' from dual union all select 'Food & beverage', 'FOOD' from dual union all select 'Healthcare', 'HEALTHCARE' from dual union all select 'Hospitality', 'HOSPITALITY' from dual union all select 'Logistics', 'LOGISTICS' from dual union all select 'Manufacturing', 'MANUFACTURING' from dual union all select 'Non-profit', 'NON_PROFIT' from dual union all select 'Professional services', 'SERVICES' from dual union all select 'Real estate', 'REAL_ESTATE' from dual union all select 'Retail', 'RETAIL' from dual union all select 'Technology', 'TECHNOLOGY' from dual union all select 'Trading', 'TRADING' from dual union all select 'Other', 'OTHER' from dual) order by 1",
    "INTEGRATION_PROVIDERS": "select d, r from (select 'Email (SMTP via APEX)' d, 'APEX_MAIL' r from dual union all select 'Payment gateway', 'PAYMENT_GATEWAY' from dual union all select 'Accounting export', 'ACCOUNTING_EXPORT' from dual union all select 'Object storage', 'OBJECT_STORAGE' from dual union all select 'Custom REST endpoint', 'CUSTOM_REST' from dual) order by 1",
    "LANGUAGES": "select language_name d, language_code r from cfg_languages where status = 'ACTIVE' order by 1",
    "MODULES": "select module_name || case when release_status <> 'RELEASED' then ' (not released)' end d, module_code r from saas_modules order by display_order",
    "MONTHS": "select to_char(to_date(level, 'MM'), 'Month', 'NLS_DATE_LANGUAGE=ENGLISH') d, level r from dual connect by level <= 12",
    "NOTIFICATION_EVENTS": "select d, r from (select 'Usage limit warning' d, 'USAGE_LIMIT' r from dual union all select 'Trial reminders', 'TRIAL_REMINDER' from dual union all select 'New user joined', 'USER_JOINED' from dual union all select 'Security alert', 'SECURITY_ALERT' from dual union all select 'Approval requested', 'APPROVAL_REQUESTED' from dual union all select 'Support request update', 'SUPPORT_UPDATE' from dual) order by 1",
    "PLANS": "select plan_name d, plan_id r from saas_plans order by display_order",
    "REGIONS": "select region_name d, region_id r from cfg_regions_v where status = 'ACTIVE' order by 1",
    "RESOURCES": "select distinct resource_name || ' (' || resource_code || ')' d, resource_code r from saas_permissions where is_platform = 'N' order by 1",
    "ROLES": "select role_name d, role_id r from saas_roles_v where status = 'ACTIVE' order by 1",
    "TENANT_PERMISSIONS": "select resource_name || ' - ' || initcap(action_code) d, permission_code r from saas_permissions where is_platform = 'N' order by resource_name, action_code",
    "SUBDIVISIONS": "select subdivision_name d, subdivision_id r from cfg_subdivisions_v where status = 'ACTIVE' order by 1",
    "TENANTS": "select org_name || ' (' || workspace_slug || ')' d, tenant_id r from saas_tenants where (select saas_ctx.platform_read_allowed from dual) = 'Y' order by 1",
    "TENANT_USERS": "select full_name || ' <' || email || '>' d, user_id r from saas_tenant_user_directory_v where membership_status = 'ACTIVE' order by 1",
    "TIME_ZONES": "select distinct tz_name d, tz_name r from cfg_time_zones where status = 'ACTIVE' order by 1",
    "USERS": "select full_name || ' <' || email || '>' d, user_id r from saas_tenant_user_directory_v order by 1",
    "WEBHOOK_EVENTS": "select d, r from (select 'Company created' d, 'COMPANY.CREATED' r from dual union all select 'Branch created', 'BRANCH.CREATED' from dual union all select 'User joined', 'USER.JOINED' from dual union all select 'Approval completed', 'APPROVAL.COMPLETED' from dual) order by 1",
    "WORKFLOWS": "select workflow_name d, workflow_id r from cfg_approval_workflows_v where status = 'ACTIVE' order by 1",
}

# cascading LOVs filter by the parent item of the page they are used on (written per page)
CASCADE_SQL = {
    "SUBDIVISIONS": "select subdivision_name d, subdivision_id r from cfg_subdivisions_v where status = 'ACTIVE' and country_code = :{parent} order by 1",
    "CITIES": "select city_name d, city_id r from cfg_cities_v where status = 'ACTIVE' and country_code = :{parent} order by 1",
    "BRANCHES": "select branch_name || ' (' || branch_code || ')' d, branch_id r from saas_branches b where b.tenant_id = (select saas_ctx.tenant_id from dual) and b.status = 'ACTIVE' and b.company_id = :{parent} order by 1",
    "APPROVAL_LEVELS": "select 'Level ' || level_no || ' - ' || level_name d, level_id r from cfg_approval_levels_v where status = 'ACTIVE' and workflow_id = :{parent} order by level_no",
}


def shared_lovs():
    out = {}
    for name, q in LOV_SQL.items():
        if name == "APPROVAL_LEVELS":
            q = "select 'Level ' || level_no || ' - ' || level_name d, level_id r from cfg_approval_levels_v where status = 'ACTIVE' order by workflow_id, level_no"
        out[lov_ident(name)] = (name.replace("_", " "), q)
    return out
