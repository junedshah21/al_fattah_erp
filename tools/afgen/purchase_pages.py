"""Purchase Management pages (30000-30299) for the integrated development application.

Native APEX components only: interactive reports with CSV/Excel download, form regions on the
AFD_ tables, modal dialogs for lines and masters, and page processes that call the AFD_PUR*
packages. Business rules, access checks and state transitions are enforced in the database;
pages only hide actions that cannot apply.

Field types, lengths, required flags and allowed values are read from the Purchase DDL so forms
never drift from the tables.
"""
import pathlib, re
from apxw import c, g

A = X = None
ROOT = pathlib.Path(__file__).resolve().parents[2]
DDL_DIR = ROOT / "src" / "database" / "purchase" / "ddl"
CSS_URL = "#APP_FILES#css/aferp-modules#MIN#.css?v=pur1"
PAGES = []          # (page id, title) of every generated page
LAST_PAGES = {}     # page id -> component, for small post-build additions
NAV = []            # navigation entries (ident, label, seq, page, parent, icon)


# ----------------------------------------------------------------------------------------- DDL model
def parse_ddl():
    tables = {}
    for f in sorted(DDL_DIR.glob("*.sql")):
        for m in re.finditer(r"(?ms)^create table (\w+) \((.*?)^\)\s*$", f.read_text()):
            name, body = m.group(1).upper(), m.group(2)
            cols = {}
            for line in body.splitlines():
                cm = re.match(r"\s{2}(\w+)\s+(number|varchar2|char|date|timestamp|clob)(\(([^)]*)\))?(.*?),?\s*$", line, re.I)
                if not cm or cm.group(1).lower() == "constraint":
                    continue
                rest = cm.group(5).lower()
                length = None
                if cm.group(4) and cm.group(2).lower() in ("varchar2", "char"):
                    length = int(cm.group(4).split()[0])
                cols[cm.group(1).lower()] = dict(
                    type=cm.group(2).lower(), len=length,
                    notnull="not null" in rest, default="default" in rest,
                    virtual="generated always" in rest, identity="identity" in rest, values=None)
            for ck in re.finditer(r"check \((?:\w+ is null or )?(\w+) in \(([^)]*)\)\)", body, re.I):
                if ck.group(1).lower() in cols:
                    cols[ck.group(1).lower()]["values"] = re.findall(r"'([^']*)'", ck.group(2))
            tables[name] = cols
    return tables


DDL = parse_ddl()

# Company-scoped lookups: {co} is the page item that holds the company.
MY_COMPANIES = "select company_name || ' (' || company_code || ')' d, company_id r from AFD_PUR_MY_COMPANIES_V order by 1"
LOVS = {
    "company_id": (MY_COMPANIES, False),
    "branch_id": ("select branch_name || ' (' || branch_code || ')' d, branch_id r from AFD_SAAS_BRANCHES where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "department_id": ("select department_name d, department_id r from AFD_SAAS_DEPARTMENTS where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "cost_center_id": ("select cost_center_name || ' (' || cost_center_code || ')' d, cost_center_id r from AFD_COST_CENTERS where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "project_id": ("select project_name || ' (' || project_code || ')' d, project_id r from AFD_PROJECTS where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "account_ref_id": ("select account_code || ' - ' || account_name d, account_ref_id r from AFD_ACCOUNT_REFS where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "warehouse_id": ("select warehouse_name || ' (' || warehouse_code || ')' d, warehouse_id r from AFD_WAREHOUSES where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "location_id": ("select l.location_code || ' - ' || l.location_name || ' / ' || w.warehouse_code d, l.location_id r from AFD_STORAGE_LOCATIONS l join AFD_WAREHOUSES w on w.warehouse_id = l.warehouse_id where l.company_id = :{co} and l.status = 'ACTIVE' order by 1", True),
    "payment_term_id": ("select term_name || ' (' || term_code || ')' d, term_id r from AFD_PAYMENT_TERMS where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "incoterm_code": ("select incoterm_code || ' - ' || incoterm_name d, incoterm_code r from AFD_INCOTERMS where status = 'ACTIVE' order by 1", False),
    "currency_code": ("select currency_code || ' - ' || currency_name d, currency_code r from AFD_CFG_CURRENCIES where status = 'ACTIVE' order by 1", False),
    "country_code": ("select country_name d, country_code r from AFD_CFG_COUNTRIES where status = 'ACTIVE' order by 1", False),
    "supplier_id": ("select legal_name || ' (' || supplier_code || ')' || case when lifecycle_status <> 'APPROVED' then ' - ' || lower(lifecycle_status) end d, supplier_id r from AFD_PUR_SUPPLIERS where company_id = :{co} order by 1", True),
    "item_id": ("select item_name || ' (' || item_code || ')' d, item_id r from AFD_ITEMS where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "category_id": ("select category_name || ' (' || category_code || ')' d, category_id r from AFD_ITEM_CATEGORIES where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "unit_id": ("select unit_name || ' (' || unit_code || ')' d, unit_id r from AFD_CFG_UNITS where status = 'ACTIVE' order by 1", False),
    "tax_id": ("select tax_code || ' - ' || tax_name || ' ' || tax_rate || '%' d, tax_id r from AFD_CFG_TAX_CODES where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "fy_id": ("select fy_name || ' (' || fy_code || ')' d, fy_id r from AFD_CFG_FINANCIAL_YEARS where company_id = :{co} order by start_date desc", True),
    "role_id": ("select role_name || ' (' || role_code || ')' d, role_id r from AFD_SAAS_ROLES where status = 'ACTIVE' order by 1", False),
    "purchasing_org_id": ("select org_name || ' (' || org_code || ')' d, purchasing_org_id r from AFD_PURCHASING_ORGS where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "po_id": ("select po_no || ' - ' || (select legal_name from AFD_PUR_SUPPLIERS s where s.supplier_id = o.supplier_id) d, po_id r from AFD_PUR_ORDERS o where company_id = :{co} and doc_status in ('ISSUED','AMENDMENT','AMEND_SUBMITTED','CLOSED') order by po_id desc", True),
    "receipt_id": ("select receipt_no || ' - ' || to_char(receipt_date, 'YYYY-MM-DD') d, receipt_id r from AFD_PUR_RECEIPTS where company_id = :{co} and doc_status = 'POSTED' order by receipt_id desc", True),
    "shipment_id": ("select shipment_no d, shipment_id r from AFD_PUR_SHIPMENTS where company_id = :{co} order by shipment_id desc", True),
    "invoice_id": ("select invoice_no || ' / ' || supplier_invoice_no d, invoice_id r from AFD_PUR_INVOICES where company_id = :{co} and doc_status <> 'CANCELLED' order by invoice_id desc", True),
    "contract_id": ("select contract_no || ' - ' || title d, contract_id r from AFD_PUR_CONTRACTS where company_id = :{co} order by contract_id desc", True),
}
ALIASES = {"ship_to_warehouse_id": "warehouse_id", "default_tax_id": "tax_id", "base_unit_id": "unit_id",
           "purchase_unit_id": "unit_id", "from_unit_id": "unit_id", "to_unit_id": "unit_id",
           "suggested_supplier_id": "supplier_id", "service_supplier_id": "supplier_id",
           "origin_country": "country_code", "parent_category_id": "category_id",
           "expense_account_id": "account_ref_id", "inventory_account_id": "account_ref_id",
           "from_currency": "currency_code", "base_currency": "currency_code"}


def esc(s):
    return A.esc_html(s)


def label_of(col):
    special = {"po_id": "Purchase order", "req_id": "Requisition", "rfq_id": "RFQ", "fy_id": "Financial year",
               "tax_id": "Tax code", "uom": "Unit", "unit_id": "Unit", "incoterm_code": "Incoterm",
               "is_import": "Import order", "ship_to_warehouse_id": "Ship-to warehouse", "po_type": "Order type",
               "tax_registration_no": "Tax registration no.", "registration_no": "Registration no.",
               "supplier_invoice_no": "Supplier invoice no.", "pct": "%"}
    if col in special:
        return special[col]
    t = col[:-3] if col.endswith("_id") else col
    t = t.replace("_pct", " %").replace("_qty", " quantity").replace("_no", " no.").replace("_", " ")
    return t[:1].upper() + t[1:]


# ----------------------------------------------------------------------------------------- items
def field(P, table, col, region, seq, label=None, kind=None, req=None, co_item=None, span=6, new_row=None,
          help_text=None, lov=None):
    info = DDL[table].get(col)
    if info is None:
        raise KeyError(f"{table}.{col}")
    name = f"{P}_{col.upper()}"
    lbl = label or label_of(col)
    dt = "number" if info["type"] == "number" else "date" if info["type"] == "date" else \
         "timestamp" if info["type"] == "timestamp" else "varchar2"
    src = {"formRegion": f"@{region}", "column": col.upper(), "dataType": dt}
    required = info["notnull"] and not info["default"] if req is None else req
    tmpl = "@/required-floating" if required else "@/optional-floating"
    lay = {"sequence": seq, "region": f"@{region}", "slot": "regionBody", "alignment": "left"}
    it_kind = kind
    if it_kind is None:
        key = ALIASES.get(col, col)
        if lov or key in LOVS:
            it_kind = "select"
        elif info["values"] == ["Y", "N"] or info["values"] == ["N", "Y"]:
            it_kind = "switch"
        elif info["values"]:
            it_kind = "static"
        elif info["type"] == "number":
            it_kind = "number"
        elif info["type"] == "date":
            it_kind = "date"
        elif info["type"] == "clob" or (info["len"] or 0) >= 1000:
            it_kind = "textarea"
        else:
            it_kind = "text"
    if it_kind in ("textarea",):
        span = 12
    groups = {}
    if it_kind == "display":
        it = c("pageItem", name, type="displayOnly")
        src = dict(src, queryOnly=True)
        groups["appearance"] = {"template": "@/optional-floating", "templateOptions": "#DEFAULT#"}
    elif it_kind == "hidden":
        it = c("pageItem", name, type="hidden")
        it.add(g("layout", sequence=seq, region=f"@{region}", slot="regionBody"), g("source", **src))
        return it
    else:
        typ = {"select": "selectList", "static": "selectList", "switch": "switch", "number": "numberField",
               "date": "datePicker", "textarea": "textarea", "text": "textField"}[it_kind]
        it = c("pageItem", name, type=typ)
        groups["appearance"] = {"template": tmpl, "templateOptions": "#DEFAULT#"}
        if it_kind != "switch":
            groups["validation"] = {"valueRequired": bool(required)}
        if it_kind == "text" and info["len"]:
            groups["validation"]["maxLength"] = info["len"]
        if it_kind == "textarea":
            groups["validation"]["maxLength"] = info["len"]
            groups["appearance"]["height"] = 3
            groups["settings"] = {"autoHeight": True, "resizable": True}
        if it_kind == "date":
            groups["appearance"]["formatMask"] = "YYYY-MM-DD"
            groups["settings"] = {"showTime": False, "displayAs": "popup"}
        if it_kind == "switch":
            groups["settings"] = {"useDefaults": False, "onValue": "Y", "onLabel": "Yes", "offValue": "N", "offLabel": "No"}
        if it_kind == "static":
            groups["lov"] = {"type": "staticValues",
                             "staticValues": "STATIC2:" + ",".join(f"{v.replace('_', ' ').title()};{v}" for v in info["values"]),
                             "displayExtraValues": False, "displayNullValue": not required}
            if not required:
                groups["lov"]["nullDisplayValue"] = "- Select -"
        if it_kind == "select":
            q, cascade = lov if lov else LOVS[ALIASES.get(col, col)]
            if cascade and co_item:
                q = q.replace("{co}", co_item)
            elif "{co}" in q:
                raise ValueError(f"{table}.{col} needs a company item")
            groups["lov"] = {"type": "sqlQuery", "sqlQuery": A.sql(q), "displayExtraValues": False,
                             "displayNullValue": True, "nullDisplayValue": "- Select -"}
            if cascade and co_item and co_item.startswith(P + "_") and co_item != name and co_item.endswith("COMPANY_ID") \
                    and not co_item.endswith("PARENT_COMPANY_ID"):
                groups["cascadingLov"] = {"parentItems": co_item, "itemsToSubmit": co_item, "parentRequired": True}
    it.add(g("label", label=lbl, alignment="right"))
    if new_row is False:
        lay["startNewRow"] = False
    if span and span != 12:
        lay["columnSpan"] = span
    it.add(g("layout", **lay))
    for gname, props in groups.items():
        it.add(g(gname, **props))
    it.add(g("source", **src))
    if help_text:
        it.add(g("help", inlineHelpText=help_text))
    return it


def items_for(P, table, specs, region, co_item, start_seq=20):
    """specs: list of 'col', or (col, dict(options)). Two columns per row on wide screens."""
    out, seq, half = [], start_seq, 0
    for s in specs:
        col, opt = (s, {}) if isinstance(s, str) else s
        opt = dict(opt)
        span = opt.pop("span", 6)
        info = DDL[table][col]
        if opt.get("kind") == "textarea" or info["type"] == "clob" or ((info["len"] or 0) >= 1000 and opt.get("kind") is None):
            span = 12
        if opt.get("kind") == "hidden":
            out.append(field(P, table, col, region, seq, co_item=co_item, **opt))
            seq += 10
            continue
        new_row = None if half == 0 or span == 12 else False
        out.append(field(P, table, col, region, seq, co_item=co_item, span=span, new_row=new_row, **opt))
        half = 0 if span == 12 or half == 1 else 1
        seq += 10
    return out


def pk_item(P, pk, region):
    return c("pageItem", f"{P}_{pk.upper()}", type="hidden").add(
        g("layout", sequence=1, region=f"@{region}", slot="regionBody"),
        g("source", formRegion=f"@{region}", column=pk.upper(), dataType="number", primaryKey=True),
        g("security", sessionStateProtection="checksumRequiredSessionLevel"))


def plain_hidden(name, seq, region, protect=True):
    it = c("pageItem", name, type="hidden")
    it.add(g("layout", sequence=seq, region=f"@{region}", slot="regionBody"), g("settings", valueProtected=True))
    if protect:
        it.add(g("security", sessionStateProtection="checksumRequiredSessionLevel"))
    return it


def assign(item, expr):
    """PL/SQL assignment of a default; scalar subqueries are evaluated through SQL (not allowed in PL/SQL expressions)."""
    if re.search(r"\bselect\b", expr, re.I):
        return f"select {expr} into :{item} from dual;"
    return f":{item} := {expr};"


def guarded(code, success=None):
    """Run an API call; business errors are rolled back to the start of the action and shown inline."""
    return ("begin\n  savepoint af_action;\n" + "\n".join("  " + x for x in code.strip().splitlines())
            + "\nexception when others then\n  rollback to af_action;\n  AFD_PUR_UI.handle_error(sqlcode, sqlerrm);\nend;")


# ----------------------------------------------------------------------------------------- page shells
def head(title, desc, crumb=None, icon="fa-shopping-cart"):
    crumbs = '<nav class="af-crumbs" aria-label="Breadcrumb"><a href="f?p=&APP_ID.:30000:&SESSION.">Purchase</a>'
    if crumb:
        crumbs += f'<span aria-hidden="true"> / </span><a href="f?p=&APP_ID.:{crumb[0]}:&SESSION.">{esc(crumb[1])}</a>'
    crumbs += '</nav>'
    return A.region_static("head", "Header", 5,
        f'<div class="af-page-head"><div class="af-page-head__icon"><span class="fa {icon}" aria-hidden="true"></span></div>'
        f'<div class="af-page-head__text">{crumbs}<h1>{esc(title)}</h1><p>{esc(desc)}</p></div></div>',
        css="af-head-region")


def page(pid, title, members, modal=False, width="840", template=None, onload=None):
    p = A.app_page(pid, title, f"PUR-{pid}", title, "AUTHENTICATED", group="workspace", members=[], modal=modal,
                   template=template, dialog_width=width, onload=onload)
    # Shared module stylesheet (presentation only); pages remain readable without it.
    for m in p.members:
        if getattr(m, "name", None) == "css":
            m.props["fileUrls"] = CSS_URL
    p.add(*[m for m in members if m is not None])
    A.write_page(p)
    PAGES.append((pid, title))
    LAST_PAGES[pid] = p
    return p


def cols(spec):
    """'alias:Heading:kind' entries; kind in text,num,money,date,status,hidden,html,ts."""
    out = []
    for s in spec.split("|"):
        parts = s.strip().split(":")
        alias, heading = parts[0], parts[1] if len(parts) > 1 and parts[1] else label_of(parts[0])
        kind = parts[2] if len(parts) > 2 else "text"
        d = {"heading": heading}
        if kind == "hidden":
            d["type"] = "hidden"
            d["dt"] = "number" if alias.endswith("_id") else "varchar2"
        elif kind in ("num", "money", "qty"):
            d["dt"] = "number"
            d["mask"] = "999G999G999G990D00" if kind == "money" else None
            if d["mask"] is None:
                d.pop("mask")
        elif kind == "date":
            d["dt"] = "date"
            d["mask"] = "YYYY-MM-DD"
        elif kind == "status":
            d["html"] = f'<span class="af-badge af-badge--#{alias.upper()}#">#{alias.upper()}#</span>'
        elif kind == "html":
            d["escape"] = False
        out.append((alias, d))
    return out


def ir(ident, title, seq, sql, spec, pk, link=None, export=True, default=None, sort=None, no_data=None, pid=0,
       static_id=None):
    columns = cols(spec)
    link_page = link_items = None
    if link:
        link_page, link_items = link
    r = X.ir_region(ident, title, seq, sql, columns, pk, link_page=link_page, link_items=link_items, export=export,
                    default_cols=default, sort_col=sort, no_data=no_data or f"No {title.lower()} found.",
                    region_static_id=static_id, page_id=pid, css_extra=f"af-ir-{ident}")
    return r


def refresh_on_close(region, ident="dialog-closed", reload=False):
    d = c("dynamicAction", ident, name="After dialog closes")
    d.add(g("execution", sequence=10),
          g("when", event="apexafterclosedialog", selectionType="region", region=f"@{region}"))
    if reload:
        d.add(c("action", "reload", action="executeJsCode").add(
            g("settings", jsCode=A.js("window.location.reload();")), g("execution", sequence=10, fireOnInit=False)))
    else:
        d.add(c("action", "refresh", g("affectedElements", selectionType="region", region=f"@{region}"),
                g("execution", sequence=10, fireOnInit=False), action="refresh"))
    return d


def confirm_style(ident):
    """Red (danger) confirmations only for destructive actions; routine steps use the warning style."""
    return "danger" if re.search(r"cancel|delete|remove|reject|waive|void|terminate", ident) else "warning"


def set_on_change(ident, trigger_item, target_item, sql_query, submit):
    """When trigger_item changes to a value, set target_item from a SQL query (the user can still change it).
    Nothing happens when trigger_item is cleared (for example by a cascading list refresh)."""
    d = c("dynamicAction", ident, name=f"Default {target_item} from {trigger_item}")
    d.add(g("execution", sequence=30), g("when", event="change", selectionType="items", items=trigger_item))
    d.add(c("action", "set", action="setValue").add(
        g("settings", type="sqlQuery", sqlQuery=A.sql(sql_query), itemsToSubmit=submit),
        g("affectedElements", selectionType="items", items=target_item),
        g("clientSideCondition", type="itemIsNotNull", item=trigger_item),
        g("execution", sequence=10, fireOnInit=False)))
    return d


def link_button(ident, label, seq, region, page_id, items=None, hot=False, icon=None, condition=None, slot=None,
                clear=True):
    tgt = {"page": page_id}
    if items:
        tgt["items"] = items
    if clear:
        tgt["clearCache"] = str(page_id)
    return A.button(ident, ident.upper().replace("-", "_"), label, seq, region,
                    slot=slot or "next", hot=hot, icon=icon, action="redirectThisApp", target=tgt,
                    condition=condition)


def list_page(pid, title, desc, sql, spec, pk, open_page=None, open_item=None, create_page=None, create_label="Create",
              crumb=None, icon="fa-shopping-cart", extra=(), default=None, sort=None, note=None, modal_open=False):
    link = (open_page, {open_item: f"\\#{pk.upper()}#\\"}) if open_page else None
    members = [head(title, desc, crumb, icon)]
    if note:
        members.append(A.region_static("note", "Note", 8, f'<div class="af-callout af-callout--info"><div>{note}</div></div>'))
    members.append(ir("report", title, 10, sql, spec, pk, link=link, default=default, sort=sort, pid=pid))
    if create_page:
        members.append(A.button("create", "CREATE", create_label, 10, "report", slot="rightOfInteractiveReportSearchBar",
                                hot=True, icon="fa-plus", action="redirectThisApp",
                                target={"page": create_page, "clearCache": str(create_page)}))
    if modal_open or (create_page and create_page == open_page):
        members.append(refresh_on_close("report"))
    members += list(extra)
    return page(pid, title, members)


# ----------------------------------------------------------------------------------------- forms
def modal_form(pid, title, table, pk, specs, parent=None, defaults=None, after=None, can_edit=None, can_create=None,
               note=None, extra=(), width="840", company_from=None, delete=False):
    """Modal native form on a table. parent=(col, parent_table, parent_pk): hidden protected parent key,
    company taken from the parent row. company_from: SQL returning the company for a new row."""
    P = f"P{pid}"
    region = "record"
    members = [A.region_static("buttons", "Buttons", 20, None, slot="dialogFooter", template="@/buttons-container"),
               c("region", region, name=title, type="form").add(
                   g("source", location="localDatabase", tableName=table),
                   g("layout", sequence=10, slot="contentBody"),
                   g("appearance", template="@/blank-with-attributes", templateOptions="#DEFAULT#", cssClasses="af-form"),
                   g("edit", enabled=True, allowedOperations=["add", "update"] + (["delete"] if delete else []))),
               pk_item(P, pk, region)]
    if note:
        members.append(A.region_static("note", "Note", 5, f'<div class="af-callout af-callout--info"><div>{note}</div></div>',
                                       slot="contentBody"))
    co_item = f"{P}_COMPANY_ID"
    has_company = "company_id" in DDL[table]
    seq0 = 20
    if parent:
        pcol, ptable, ppk = parent
        members.append(field(P, table, pcol, region, 2, kind="hidden"))
        members[-1].add(g("security", sessionStateProtection="checksumRequiredSessionLevel"))
    if has_company and (parent or company_from):
        members.append(field(P, table, "company_id", region, 3, kind="hidden"))
    specs = [s for s in specs if (s if isinstance(s, str) else s[0]) not in ("company_id",)] if (parent or company_from) else specs
    members += items_for(P, table, specs, region, co_item if has_company else None, seq0)
    init_lines = []
    if parent:
        pcol, ptable, ppk = parent
        if has_company:
            init_lines.append(f"if :{co_item} is null then select company_id into :{co_item} from {ptable} where {ppk} = :{P}_{pcol.upper()}; end if;")
    elif company_from:
        init_lines.append(f"if :{co_item} is null then {assign(co_item, '(' + company_from + ')')} end if;")
    for col, expr in (defaults or {}).items():
        init_lines.append(f"if :{P}_{pk.upper()} is null and :{P}_{col.upper()} is null then {assign(P + '_' + col.upper(), expr)} end if;")
    edit_cond = f":{P}_{pk.upper()} is not null" + (f" and ({can_edit})" if can_edit else "")
    create_cond = f":{P}_{pk.upper()} is null" + (f" and ({can_create})" if can_create else "")
    members += [
        A.button("cancel", "CANCEL", "Cancel", 10, "buttons", slot="close", action="definedByDynamicAction"),
        A.button("save", "SAVE", "Save", 30, "buttons", slot="next", hot=True, db_action="update",
                 condition=A.cond_expr(edit_cond)),
        A.button("create", "CREATE", "Create", 40, "buttons", slot="next", hot=True, db_action="insert",
                 condition=A.cond_expr(create_cond)),
        A.button("delete", "DELETE", "Remove", 20, "buttons", slot="delete",
                 options=["#DEFAULT#", "t-Button--danger", "t-Button--simple"], validate=False, db_action="delete",
                 confirm="Remove this line?", condition=A.cond_expr(edit_cond)) if delete else None,
        c("dynamicAction", "cancel-dialog", name="Cancel Dialog").add(
            g("execution", sequence=10), g("when", event="click", selectionType="button", button="@cancel"),
            c("action", "cancel", g("execution", sequence=10, fireOnInit=False), action="cancelDialog")),
        c("process", "init-form", name="Initialize form", type="formInitialization", formRegion=f"@{region}").add(
            g("execution", sequence=10, point="beforeHeader"),
            g("advanced", executionMappingIdentifier=A.exec_id(pid, "init"))),
        A.process_code("defaults", "Defaults", 20, "\n".join(init_lines), point="beforeHeader") if init_lines else None,
        c("process", "dml", name="Save record", type="formAutoRowProcessing", formRegion=f"@{region}").add(
            g("execution", sequence=10),
            g("advanced", executionMappingIdentifier=A.exec_id(pid, "dml")),
            g("successMessage", successMessage="Saved."),
            g("serverSideCondition", type="requestIsContainedInValue", value="CREATE,SAVE,DELETE")),
        A.process_code("after-dml", "Recalculate", 20, guarded(after),
                       condition=g("serverSideCondition", type="requestIsContainedInValue", value="CREATE,SAVE,DELETE"))
        if after else None,
        c("process", "close", name="Close dialog", type="closeDialog").add(
            g("settings", showSuccessMessages=True), g("execution", sequence=50),
            g("advanced", executionMappingIdentifier=A.exec_id(pid, "close")),
            g("serverSideCondition", type="requestIsContainedInValue", value="CREATE,SAVE,DELETE")),
    ]
    members += list(extra)
    return page(pid, title, members, modal=True, width=width)


def action_modal(pid, title, intro_plsql, key_items, fields, actions, width="640", init=None, goto=None, extra=()):
    """Modal without a table form: shows context (PL/SQL HTML), collects inputs and runs API actions.
    key_items: hidden protected items (names without page prefix). fields: (name, label, kind, required)."""
    P = f"P{pid}"
    modal = not goto
    body = "contentBody" if modal else "body"
    members = [] if modal else [head(title, "Create the document; it opens when created.", None, "fa-plus")]
    members += [A.region_static("buttons", "Buttons", 20 if modal else 30, None, slot="dialogFooter" if modal else "body",
                                template="@/buttons-container"),
               c("region", "inputs", name=title, type="staticContent").add(
                   g("layout", sequence=10, slot=body),
                   g("appearance", template="@/blank-with-attributes", templateOptions="#DEFAULT#", cssClasses="af-form"))]
    if intro_plsql:
        r = A.region_plsql("context", "Context", 5, intro_plsql, slot=body)
        members.append(r)
    seq = 1
    for k in key_items:
        members.append(plain_hidden(f"{P}_{k}", seq, "inputs"))
        seq += 1
    seq = 20
    for name, lbl, kind, req, extra_groups in fields:
        typ = {"textarea": "textarea", "number": "numberField", "date": "datePicker", "select": "selectList",
               "text": "textField"}[kind]
        groups = {"appearance": {"template": "@/required-floating" if req else "@/optional-floating", "templateOptions": "#DEFAULT#"},
                  "validation": {"valueRequired": req}}
        if kind == "date":
            groups["appearance"]["formatMask"] = "YYYY-MM-DD"
            groups["settings"] = {"showTime": False, "displayAs": "popup"}
        if kind == "textarea":
            groups["appearance"]["height"] = 3
            groups["validation"]["maxLength"] = 1000
        groups.update(extra_groups or {})
        members.append(A.item(f"{P}_{name}", typ, seq, "inputs", lbl, **groups))
        seq += 10
    if modal:
        members += [A.button("cancel", "CANCEL", "Cancel", 10, "buttons", slot="close", action="definedByDynamicAction"),
                    c("dynamicAction", "cancel-dialog", name="Cancel Dialog").add(
                        g("execution", sequence=10), g("when", event="click", selectionType="button", button="@cancel"),
                        c("action", "cancel", g("execution", sequence=10, fireOnInit=False), action="cancelDialog"))]
    bseq, pseq, names = 20, 10, []
    for ident, lbl, code, cond, confirm, hot in actions:
        names.append(ident.upper().replace("-", "_"))
        members.append(A.button(ident, ident.upper().replace("-", "_"), lbl, bseq, "buttons", slot="next", hot=hot,
                                condition=A.cond_expr(cond) if cond else None, confirm=confirm,
                                confirm_style=confirm_style(ident)))
        members.append(A.process_code("do-" + ident, lbl, pseq, guarded(code), when_button=ident,
                                      success=lbl + " completed."))
        bseq += 10
        pseq += 10
    if init:
        members.append(A.process_code("init-values", "Initial values", 5, init, point="beforeHeader"))
    if goto:
        # Created documents open directly instead of returning to the calling page.
        gpage, gitem = goto
        members.append(plain_hidden(f"{P}_NEW_ID", 90, "inputs", protect=False))
        members.append(A.branch_page("goto", "Open created document", 5, gpage, items={gitem: f"&{P}_NEW_ID."},
                                     clear=str(gpage)))
        names = []
    members.append(c("process", "close", name="Close dialog", type="closeDialog").add(
        g("settings", showSuccessMessages=True), g("execution", sequence=90),
        g("advanced", executionMappingIdentifier=A.exec_id(pid, "close")),
        g("serverSideCondition", type="requestIsContainedInValue", value=",".join(names) or "NONE")) if names else None)
    members += list(extra)
    return page(pid, title, members, modal=not goto, width=width)


def doc_page(pid, title, table, pk, specs, status_col, editable, actions=(), lines=None, doc_type=None,
             defaults=None, desc="", crumb=None, summary=None, extra=(), icon="fa-file-text-o", note=None, allow_create=True):
    """Document page: header form (editable while status in `editable`), action buttons calling APIs,
    lines report with modal line form, approval timeline, history and related documents.
    actions: (ident, label, plsql, condition, confirm, needs_note)."""
    P = f"P{pid}"
    K = f"{P}_{pk.upper()}"
    S = f"{P}_{status_col.upper()}"
    region = "header"
    ed = " or ".join(f":{S} = '{s}'" for s in editable) if editable else "1 = 0"
    members = [head(title, desc, crumb, icon)]
    if note:
        members.append(A.region_static("note", "Note", 6, f'<div class="af-callout af-callout--info"><div>{note}</div></div>'))
    if summary:
        members.append(A.region_plsql("summary", "Summary", 7, summary).add(A.cond_expr(f":{K} is not null")))
    members += [
        c("region", region, name=title, type="form").add(
            g("source", location="localDatabase", tableName=table),
            g("layout", sequence=10, slot="body"),
            g("appearance", template="@/standard", templateOptions=["#DEFAULT#", "t-Region--scrollBody"], cssClasses="af-form")),
        pk_item(P, pk, region),
        field(P, table, status_col, region, 2, kind="hidden"),
    ]
    members += items_for(P, table, specs, region, f"{P}_COMPANY_ID")
    members.append(A.region_static("actions", "Actions", 15, None, template="@/buttons-container"))
    # Dialogs opened from the action buttons (inspection, confirmations, advances) change the document: reload it.
    members.append(refresh_on_close("actions", "closed-actions", reload=True))
    needs_note = any(a[5] for a in actions)
    if needs_note:
        members.append(A.region_static("note-region", "Reason or comments", 16, None, template="@/blank-with-attributes")
                       .add(A.cond_expr(f":{K} is not null")))
        members.append(A.item(f"{P}_ACTION_NOTE", "textarea", 10, "note-region", "Reason or comments (needed to cancel, reject or hold)",
                              appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#", "height": 2},
                              validation={"valueRequired": False, "maxLength": 1000},
                              sessionState={"storage": "request"}))
    members += [
        A.button("save", "SAVE", "Save", 10, "actions", slot="next", hot=False, db_action="update",
                 condition=A.cond_expr(f":{K} is not null and ({ed})")),
        A.button("create", "CREATE", "Create", 20, "actions", slot="next", hot=True, db_action="insert",
                 condition=A.cond_expr(f":{K} is null")) if allow_create else None,
        c("process", "init-form", name="Initialize form", type="formInitialization", formRegion=f"@{region}").add(
            g("execution", sequence=10, point="beforeHeader"),
            g("advanced", executionMappingIdentifier=A.exec_id(pid, "init"))),
        c("process", "dml", name="Save header", type="formAutoRowProcessing", formRegion=f"@{region}").add(
            g("execution", sequence=10),
            g("advanced", executionMappingIdentifier=A.exec_id(pid, "dml")),
            g("successMessage", successMessage="Saved."),
            g("serverSideCondition", type="requestIsContainedInValue", value="CREATE,SAVE")),
    ]
    init = [f"if :{K} is null and :{P}_COMPANY_ID is null then select min(company_id) into :{P}_COMPANY_ID from AFD_PUR_MY_COMPANIES_V; end if;"]
    for col, expr in (defaults or {}).items():
        init.append(f"if :{K} is null and :{P}_{col.upper()} is null then {assign(P + '_' + col.upper(), expr)} end if;")
    members.append(A.process_code("defaults", "Defaults", 20, "\n".join(init), point="beforeHeader"))
    seq, pseq = 30, 30
    if any(len(a) > 6 for a in actions):
        members.append(plain_hidden(f"{P}_NEW_ID", 90, region, protect=False))
    for act in actions:
        ident, lbl, code, cond, confirm, note_needed = act[:6]
        if len(act) > 6:
            gpage, gitem = act[6]
            members.append(A.branch_page("goto-" + ident, "Open created document", 5, gpage,
                                         when_button=ident, items={gitem: f"&{P}_NEW_ID."}, clear=str(gpage)))
        bname = ident.upper().replace("-", "_")
        full = f":{K} is not null" + (f" and ({cond})" if cond else "")
        members.append(A.button(ident, bname, lbl, seq, "actions", slot="next", hot=False,
                                condition=A.cond_expr(full), confirm=confirm, confirm_style=confirm_style(ident),
                                validate=False))
        members.append(A.process_code("do-" + ident, lbl, pseq, guarded(code), when_button=ident,
                                      success=lbl + " completed."))
        seq += 10
        pseq += 10
    members.append(A.branch_page("stay", "Stay on document", 10, pid, items={K: f"&{K}."}))
    if lines:
        members += lines(P, K, S, ed)
    if doc_type:
        dt = doc_type if doc_type.startswith("case ") else f"'{doc_type}'"
        members.append(A.region_plsql("timeline", "Approvals and history", 60,
                                      f"return AFD_PUR_UI.timeline_html({dt}, :{K});",
                                      template="@/standard", css="af-timeline-region").add(A.cond_expr(f":{K} is not null")))
        members.append(A.region_plsql("related", "Related documents", 70,
                                      f"return AFD_PUR_UI.related_html({dt}, :{K});",
                                      template="@/standard").add(A.cond_expr(f":{K} is not null")))
    pt = print_type(doc_type)
    if pt:
        members.append(link_button("print", "Print", 79, "actions", 30055,
                                   items={"P30055_DOC_TYPE": pt, "P30055_DOC_ID": f"&{K}."}, icon="fa-print",
                                   condition=A.cond_expr(f":{K} is not null")))
    members += list(extra)
    return page(pid, title, members)


def lines_region(title, sql, spec, pk, line_page, line_pk, parent_item_name, K, ed, add_label="Add line",
                 seq=40, ident="lines", can_add=None, add_page=None, no_link=False):
    """Lines report under a document with an add button and reload after the line dialog closes."""
    def build(P, Kk, S, edc):
        link = (line_page, {f"P{line_page}_{line_pk.upper()}": f"\\#{line_pk.upper()}#\\",
                            f"P{line_page}_{parent_item_name.upper()}": f"&{Kk}."}) if not no_link else None
        r = ir(ident, title, seq, sql.replace(":KEY", ":" + Kk), spec, line_pk, link=link, pid=int(P[1:]),
               no_data="No lines yet.")
        r.add(A.cond_expr(f":{Kk} is not null"))
        add_cond = f"({edc})" + (f" and ({can_add})" if can_add else "")
        ap = add_page or line_page
        out = [r,
               A.button("add-" + ident, "ADD_" + ident.upper().replace("-", "_"), add_label, 10, ident,
                        slot="rightOfInteractiveReportSearchBar", hot=True, icon="fa-plus", action="redirectThisApp",
                        target={"page": ap, "items": {f"P{ap}_{parent_item_name.upper()}": f"&{Kk}."},
                                "clearCache": str(ap)},
                        condition=A.cond_expr(add_cond)),
               refresh_on_close(ident, ident="closed-" + ident, reload=True)]
        return out
    return build


def nav(ident, label, seq, page_id, parent="purchase", icon=None):
    NAV.append((ident, label, seq, page_id, parent, icon))


def note_or(P):
    return f"nvl(:{P}_ACTION_NOTE, 'Recorded from the Purchase page')"


def action_page_init(p, code):
    """Attach a before-header process to an already written page component and rewrite it."""
    p.add(A.process_code("init-values", "Initial values", 5, code, point="beforeHeader"))
    A.write_page(p)
    return p


# ========================================================================================= pages
MINE = "company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)"
CO = "(select company_name from AFD_PUR_MY_COMPANIES_V m where m.company_id = x.company_id) company_name"


def build(app_A, app_X):
    global A, X
    A, X = app_A, app_X
    PAGES.clear()
    NAV.clear()
    workspace()
    suppliers()
    requisitions()
    sourcing()
    orders()
    contracts()
    receiving()
    payables()
    setup()
    reports()
    return PAGES, NAV


# ----------------------------------------------------------------------------------------- workspace
def workspace():
    links = [(30010, "Approval inbox", "Decide on documents waiting for you.", "fa-check-square-o"),
             (30030, "Requisitions", "Request goods and services against budget.", "fa-file-text-o"),
             (30033, "Sourcing workbench", "Turn approved requisition lines into RFQs or orders.", "fa-random"),
             (30040, "RFQs and RFPs", "Invite suppliers, compare quotations and award.", "fa-gavel"),
             (30050, "Purchase orders", "Approve, issue, amend and track orders.", "fa-shopping-cart"),
             (30060, "Contracts and blankets", "Agreements, ceilings, releases and expiry.", "fa-handshake-o"),
             (30070, "Receipts", "Goods receipts and service entry.", "fa-truck"),
             (30073, "Inspection queue", "Accept or reject received goods.", "fa-search"),
             (30075, "Rejected goods and returns", "Return rejected goods to suppliers.", "fa-undo"),
             (30080, "Supplier invoices", "Two, three and four-way matching.", "fa-file-o"),
             (30083, "Invoice exceptions", "Resolve matching exceptions.", "fa-exclamation-triangle"),
             (30087, "Advances and payment requests", "Requests handed to Finance; no payments are made here.", "fa-money"),
             (30020, "Suppliers", "Onboarding, qualification, risk and contacts.", "fa-building-o"),
             (30110, "Purchase setup", "Items, warehouses, budgets, terms and access.", "fa-sliders"),
             (30200, "Reports and analytics", "Spend, scorecards, integration queue and history.", "fa-bar-chart")]
    grid = '<div class="af-cfg-grid">' + "".join(
        f'<a class="af-cfg-card" href="f?p=&APP_ID.:{p}:&SESSION."><span class="af-cfg-card__icon"><span class="fa {i}" aria-hidden="true"></span></span>'
        f'<span class="af-cfg-card__body"><strong>{esc(t)}</strong><span>{esc(d)}</span></span>'
        f'<span class="fa fa-angle-right af-cfg-card__go" aria-hidden="true"></span></a>' for p, t, d, i in links) + "</div>"
    page(30000, "Purchase", [
        head("Purchase", "Procure-to-pay workspace. Synthetic development records only; Finance postings and payments are not performed."),
        A.region_plsql("kpis", "Workbench", 10, "return AFD_PUR_UI.dashboard_html;"),
        A.region_static("areas", "Purchase areas", 20, grid),
        ir("notifications", "Recent notifications", 30,
           "select notification_id, created_at, category, title, message, doc_type from AFD_PUR_NOTIFICATIONS_V order by created_at desc fetch first 50 rows only",
           "notification_id::hidden|created_at:Created:text|category:Category:status|title:Title|message:Message|doc_type:Document",
           "notification_id", export=False, pid=30000, no_data="No notifications."),
    ])
    nav("purchase-home", "Purchase home", 10, 30000)

    list_page(30010, "Approval inbox", "Documents waiting for approval in your companies. You can act only where the approval rules allow it.",
              "select task_id, doc_label, doc_no, level_no, level_name, amount, currency_code, requested_by, created_at, due_at, status, "
              "can_act, overdue, '<a href=\"' || apex_escape.html_attribute(AFD_PUR_UI.doc_url(doc_type, doc_id)) || '\">Open document</a>' open_doc "
              "from AFD_APPROVAL_INBOX_V",
              "task_id::hidden|doc_label:Document|doc_no:Number|level_no:Level:num|level_name:Step|amount:Amount:money|currency_code:Currency|"
              "requested_by:Requested by|created_at:Requested|due_at:Due|status:Status:status|can_act:You can act|overdue:Overdue|open_doc:Open:html",
              "task_id", open_page=30011, open_item="P30011_TASK_ID", modal_open=True, icon="fa-check-square-o",
              default=["doc_label", "doc_no", "level_name", "amount", "currency_code", "requested_by", "status", "can_act", "open_doc"])
    action_modal(30011, "Approval decision",
                 """declare l clob;
begin
  for t in (select * from AFD_APPROVAL_INBOX_V where task_id = :P30011_TASK_ID) loop
    l := '<div class="af-doc-summary"><div><span>Document</span><strong>' || apex_escape.html(t.doc_label || ' ' || t.doc_no) || '</strong></div>'
      || '<div><span>Amount</span><strong>' || apex_escape.html(AFD_PUR_UI.money(t.amount, t.currency_code)) || '</strong></div>'
      || '<div><span>Step</span><strong>' || apex_escape.html('Level ' || t.level_no || ' - ' || t.level_name) || '</strong></div>'
      || '<div><span>Requested by</span><strong>' || apex_escape.html(t.requested_by) || '</strong></div></div>'
      || case when t.can_act = 'N' then '<div class="af-callout af-callout--warning"><div>You cannot act on this step '
              || '(segregation of duties, approval limit or the step is not current).</div></div>' end
      || '<p><a href="' || apex_escape.html_attribute(AFD_PUR_UI.doc_url(t.doc_type, t.doc_id)) || '" target="_top">Open the document</a></p>';
  end loop;
  return l;
end;""",
                 ["TASK_ID", "REQUEST_KEY"],
                 [("COMMENTS", "Comments (required to reject)", "textarea", False, None)],
                 [("approve", "Approve", "AFD_PUR.approval_decide(:P30011_TASK_ID, 'APPROVE', :P30011_COMMENTS, :P30011_REQUEST_KEY);",
                   "AFD_CORE.can_approve(:P30011_TASK_ID) = 'Y'", None, True),
                  ("reject", "Reject", "AFD_PUR.approval_decide(:P30011_TASK_ID, 'REJECT', :P30011_COMMENTS, :P30011_REQUEST_KEY);",
                   "AFD_CORE.can_approve(:P30011_TASK_ID) = 'Y'", "Reject this document?", False)],
                 init="-- New key on every render: a double submit of this rendering is refused, a later decision is not.\n"
                      ":P30011_REQUEST_KEY := 'APPROVAL:' || :P30011_TASK_ID || ':' || rawtohex(sys_guid());")
    nav("purchase-inbox", "Approval inbox", 20, 30010)


# ----------------------------------------------------------------------------------------- suppliers
def suppliers():
    list_page(30020, "Suppliers", "Supplier master, onboarding status and risk. Bank details store only the last four digits.",
              "select supplier_id, supplier_code, legal_name, trading_name, supplier_type, country_name, currency_code, lifecycle_status, "
              "risk_rating, open_checks, is_foreign, email, phone, " + CO + " from AFD_PUR_SUPPLIERS_V x",
              "supplier_id::hidden|supplier_code:Code|legal_name:Legal name|trading_name:Trading name|supplier_type:Type|country_name:Country|"
              "currency_code:Currency|lifecycle_status:Status:status|risk_rating:Risk:status|open_checks:Open checks:num|is_foreign:Foreign|"
              "email:Email|phone:Phone|company_name:Company",
              "supplier_id", open_page=30021, open_item="P30021_SUPPLIER_ID", create_page=30021, create_label="New supplier",
              icon="fa-building-o")
    sup_specs = ["company_id", ("supplier_code", {"kind": "display", "label": "Supplier code (automatic)"}), "legal_name", "trading_name",
                 "supplier_type", "country_code", "tax_registration_no", "registration_no", "currency_code", "payment_term_id",
                 "incoterm_code", "email", "phone", "website", "address_line1", "address_line2", "city_name", "state_name", "postal_code",
                 ("risk_rating", {"kind": "display", "label": "Risk rating (calculated)"}), ("blocked_reason", {"kind": "display"})]
    P = "P30021"
    K = "P30021_SUPPLIER_ID"

    def sup_lines(P, K, S, ed):
        out = []
        for ident, ttl, sql, spec, pk, lp, add in [
            ("checks", "Onboarding checks",
             "select check_id, check_name, is_mandatory, check_status, reference_no, expiry_date, verified_by, remarks from AFD_PUR_ONBOARDING_CHECKS where supplier_id = :KEY",
             "check_id::hidden|check_name:Check|is_mandatory:Mandatory|check_status:Status:status|reference_no:Evidence reference|expiry_date:Expires:date|verified_by:Verified by|remarks:Remarks",
             "check_id", 30022, False),
            ("contacts", "Contacts",
             "select contact_id, contact_name, job_title, email, phone, is_primary, status from AFD_PUR_SUPPLIER_CONTACTS where supplier_id = :KEY",
             "contact_id::hidden|contact_name:Name|job_title:Job title|email:Email|phone:Phone|is_primary:Primary|status:Status:status",
             "contact_id", 30023, True),
            ("banks", "Bank accounts (last four digits only)",
             "select b.supplier_bank_id, b.account_holder, '**** ' || b.account_last4 account_ref, b.currency_code, b.verification, b.status, "
             "(select bank_name from AFD_CFG_BANKS k where k.bank_id = b.bank_id) bank_name from AFD_PUR_SUPPLIER_BANKS b where b.supplier_id = :KEY",
             "supplier_bank_id::hidden|bank_name:Bank|account_holder:Account holder|account_ref:Account|currency_code:Currency|verification:Verification:status|status:Status:status",
             "supplier_bank_id", 30024, True),
            ("risks", "Risks",
             "select risk_id, risk_category, description, likelihood, impact, risk_score, mitigation, review_date, risk_status from AFD_PUR_SUPPLIER_RISKS where supplier_id = :KEY",
             "risk_id::hidden|risk_category:Category|description:Description|likelihood:Likelihood:num|impact:Impact:num|risk_score:Score:num|mitigation:Mitigation|review_date:Review:date|risk_status:Status:status",
             "risk_id", 30025, True),
            ("quals", "Qualifications (approved supplier list)",
             "select q.qualification_id, (select category_name from AFD_ITEM_CATEGORIES c where c.category_id = q.category_id) category_name, "
             "(select item_name from AFD_ITEMS i where i.item_id = q.item_id) item_name, q.qual_status, q.score, q.priority_rank, q.valid_from, q.valid_to "
             "from AFD_PUR_QUALIFICATIONS q where q.supplier_id = :KEY",
             "qualification_id::hidden|category_name:Category|item_name:Item|qual_status:Status:status|score:Score:num|priority_rank:Priority:num|valid_from:From:date|valid_to:To:date",
             "qualification_id", 30026, True)]:
            seq = {"checks": 40, "contacts": 42, "banks": 44, "risks": 46, "quals": 48}[ident]
            pkcol = {"checks": "check_id", "contacts": "contact_id", "banks": "supplier_bank_id", "risks": "risk_id", "quals": "qualification_id"}[ident]
            b = lines_region(ttl, sql, spec, pkcol, lp, pkcol, "supplier_id", K, "1 = 1", add_label="Add", seq=seq, ident=ident,
                             can_add=None if add else "1 = 0")
            out += b(P, K, S, "1 = 1")
        return out

    doc_page(30021, "Supplier", "AFD_PUR_SUPPLIERS", "supplier_id", sup_specs, "lifecycle_status",
             ["DRAFT", "ONBOARDING", "APPROVED", "BLOCKED", "INACTIVE"],
             actions=[("onboard", "Start onboarding", "AFD_PUR.supplier_start_onboarding(:P30021_SUPPLIER_ID);", ":P30021_LIFECYCLE_STATUS = 'DRAFT'", None, False),
                      ("approve", "Approve supplier", "AFD_PUR.supplier_approve(:P30021_SUPPLIER_ID);", ":P30021_LIFECYCLE_STATUS in ('ONBOARDING','BLOCKED')", "Approve this supplier for purchasing?", False),
                      ("block", "Block", "AFD_PUR.supplier_block(:P30021_SUPPLIER_ID, :P30021_ACTION_NOTE);", ":P30021_LIFECYCLE_STATUS = 'APPROVED'", "Block this supplier?", True),
                      ("unblock", "Unblock", "AFD_PUR.supplier_unblock(:P30021_SUPPLIER_ID);", ":P30021_LIFECYCLE_STATUS = 'BLOCKED'", None, False),
                      ("risk", "Recalculate risk", "AFD_PUR.supplier_refresh_risk(:P30021_SUPPLIER_ID);", None, None, False)],
             lines=sup_lines, doc_type="SUPPLIER", crumb=(30020, "Suppliers"), icon="fa-building-o",
             defaults={"currency_code": "(select base_currency from AFD_PUR_MY_COMPANIES_V where company_id = :P30021_COMPANY_ID)",
                       "supplier_code": "'(automatic)'"},
             desc="Identity fields lock once approved. Approval needs every mandatory onboarding check verified and, by default, a different approver.")
    action_modal(30022, "Verify onboarding check",
                 "declare l varchar2(400);\nbegin\n  select check_name || ' - currently ' || lower(check_status) into l from AFD_PUR_ONBOARDING_CHECKS where check_id = :P30022_CHECK_ID;\n  return '<p>' || apex_escape.html(l) || '</p>';\nexception when no_data_found then return null;\nend;",
                 ["CHECK_ID", "SUPPLIER_ID"],
                 [("REFERENCE", "Evidence reference", "text", False, {"validation": {"valueRequired": False, "maxLength": 100}}),
                  ("EXPIRY", "Expiry date", "date", False, None),
                  ("REMARKS", "Remarks", "textarea", False, None)],
                 [("verify", "Verified", "AFD_PUR.supplier_verify_check(:P30022_CHECK_ID, 'VERIFIED', :P30022_REFERENCE, to_date(:P30022_EXPIRY, 'YYYY-MM-DD'), :P30022_REMARKS);", None, None, True),
                  ("reject", "Rejected", "AFD_PUR.supplier_verify_check(:P30022_CHECK_ID, 'REJECTED', :P30022_REFERENCE, to_date(:P30022_EXPIRY, 'YYYY-MM-DD'), :P30022_REMARKS);", None, None, False),
                  ("waive", "Waive", "AFD_PUR.supplier_verify_check(:P30022_CHECK_ID, 'WAIVED', :P30022_REFERENCE, to_date(:P30022_EXPIRY, 'YYYY-MM-DD'), :P30022_REMARKS);", None, "Waive this check? Mandatory checks can be waived only by a Purchase administrator.", False)])
    sp = ("supplier_id", "AFD_PUR_SUPPLIERS", "supplier_id")
    modal_form(30023, "Supplier contact", "AFD_PUR_SUPPLIER_CONTACTS", "contact_id",
               ["contact_name", "job_title", "email", "phone", "is_primary", "status"], parent=sp)
    modal_form(30024, "Supplier bank account", "AFD_PUR_SUPPLIER_BANKS", "supplier_bank_id",
               [("bank_id", {"lov": ("select bank_name || nvl2(swift_bic, ' (' || swift_bic || ')', null) d, bank_id r from AFD_CFG_BANKS where status = 'ACTIVE' order by 1", False)}),
                "account_holder", ("account_last4", {"label": "Last four digits of the account"}), "currency_code",
                ("verification", {"kind": "display"}), "status"], parent=sp,
               note="Only the last four digits are stored: full account numbers need encryption, which this edition does not have. Changing details resets verification.")
    modal_form(30025, "Supplier risk", "AFD_PUR_SUPPLIER_RISKS", "risk_id",
               ["risk_category", "description", ("likelihood", {"label": "Likelihood (1-5)"}), ("impact", {"label": "Impact (1-5)"}),
                "mitigation", "review_date", "risk_status"], parent=sp,
               after="AFD_PUR.supplier_refresh_risk(:P30025_SUPPLIER_ID);")
    modal_form(30026, "Supplier qualification", "AFD_PUR_QUALIFICATIONS", "qualification_id",
               ["category_id", "item_id", "qual_status", "score", "priority_rank", "valid_from", "valid_to", "remarks",
                ("evaluated_by", {"kind": "hidden"})], parent=sp,
               defaults={"evaluated_by": ":APP_USER"})
    list_page(30027, "Approved supplier list", "Qualified suppliers by category or item, with status and risk.",
              "select qualification_id, supplier_code, legal_name, category_name, item_code, item_name, qual_status, score, priority_rank, "
              "valid_from, valid_to, lifecycle_status, risk_rating from AFD_PUR_ASL_V",
              "qualification_id::hidden|supplier_code:Code|legal_name:Supplier|category_name:Category|item_code:Item code|item_name:Item|"
              "qual_status:Qualification:status|score:Score:num|priority_rank:Priority:num|valid_from:From:date|valid_to:To:date|"
              "lifecycle_status:Supplier status:status|risk_rating:Risk:status", "qualification_id", crumb=(30020, "Suppliers"), icon="fa-list-ol")
    nav("purchase-suppliers", "Suppliers", 30, 30020)
    nav("purchase-asl", "Approved supplier list", 31, 30027)


# ----------------------------------------------------------------------------------------- requisitions
def requisitions():
    list_page(30030, "Requisitions", "Purchase requisitions with budget and approval status.",
              "select req_id, req_no, req_date, need_by_date, requester, purpose, priority, currency_code, total_amount, doc_status, "
              "budget_status, cost_center_name, department_name, line_count, " + CO + " from AFD_PUR_REQ_V x",
              "req_id::hidden|req_no:Number|req_date:Date:date|need_by_date:Needed by:date|requester:Requester|purpose:Purpose|priority:Priority:status|"
              "currency_code:Currency|total_amount:Total:money|doc_status:Status:status|budget_status:Budget:status|cost_center_name:Cost centre|"
              "department_name:Department|line_count:Lines:num|company_name:Company",
              "req_id", open_page=30031, open_item="P30031_REQ_ID", create_page=30031, create_label="New requisition",
              icon="fa-file-text-o", sort="req_id")
    lines = lines_region("Requisition lines",
        "select l.req_line_id, l.line_no, i.item_code, l.description, u.unit_code, l.quantity, l.est_unit_price, l.line_amount, l.need_by_date, "
        "l.ordered_qty, l.line_status from AFD_PUR_REQ_LINES l left join AFD_ITEMS i on i.item_id = l.item_id "
        "join AFD_CFG_UNITS u on u.unit_id = l.unit_id where l.req_id = :KEY",
        "req_line_id::hidden|line_no:Line:num|item_code:Item|description:Description|unit_code:Unit|quantity:Quantity:num|"
        "est_unit_price:Estimated price:money|line_amount:Amount:money|need_by_date:Needed by:date|ordered_qty:Ordered:num|line_status:Status:status",
        "req_line_id", 30032, "req_line_id", "req_id", None, None)
    doc_page(30031, "Requisition", "AFD_PUR_REQUISITIONS", "req_id",
             ["company_id", ("req_no", {"kind": "display", "label": "Number (automatic)"}), "req_date", "need_by_date",
              "branch_id", "department_id", "cost_center_id", "project_id", "priority", "currency_code", "requester",
              ("total_amount", {"kind": "display", "label": "Estimated total"}), ("budget_status", {"kind": "display", "label": "Budget check"}),
              "purpose"],
             "doc_status", ["DRAFT"],
             actions=[("submit", "Submit for approval", "AFD_PUR.req_submit(:P30031_REQ_ID, null, 'PR_SUBMIT:' || :P30031_REQ_ID || ':' || :P30031_REQUEST_KEY);",
                       ":P30031_DOC_STATUS = 'DRAFT'", "Submit this requisition? Budget is reserved and approval starts.", False),
                      ("reopen", "Reopen as draft", "AFD_PUR.req_reopen(:P30031_REQ_ID);", ":P30031_DOC_STATUS = 'REJECTED'", None, False),
                      ("close", "Close remaining lines", "AFD_PUR.req_close(:P30031_REQ_ID, :P30031_ACTION_NOTE);",
                       ":P30031_DOC_STATUS in ('APPROVED','PARTIALLY_ORDERED')", "Close the open quantity and release its budget?", True),
                      ("cancel", "Cancel requisition", "AFD_PUR.req_cancel(:P30031_REQ_ID, :P30031_ACTION_NOTE);",
                       ":P30031_DOC_STATUS in ('DRAFT','SUBMITTED','APPROVED','REJECTED')", "Cancel this requisition?", True)],
             lines=lines, doc_type="PURCHASE_REQUISITION", crumb=(30030, "Requisitions"), icon="fa-file-text-o",
             defaults={"requester": ":APP_USER", "req_date": "to_char(sysdate, 'YYYY-MM-DD')",
                       "currency_code": "(select base_currency from AFD_PUR_MY_COMPANIES_V where company_id = :P30031_COMPANY_ID)",
                       "req_no": "'(automatic)'"},
             desc="Lines can change only while the requisition is a draft. Submitting checks the budget and starts approval.")
    add_request_key(30031)
    modal_form(30032, "Requisition line", "AFD_PUR_REQ_LINES", "req_line_id",
               ["line_no", "item_id", "description", "unit_id", "quantity", "est_unit_price", "need_by_date", "warehouse_id",
                "cost_center_id", "project_id", "account_ref_id", "suggested_supplier_id"],
               parent=("req_id", "AFD_PUR_REQUISITIONS", "req_id"),
               defaults={"line_no": "(select nvl(max(line_no), 0) + 10 from AFD_PUR_REQ_LINES where req_id = :P30032_REQ_ID)"},
               after="AFD_PUR.req_recalc(:P30032_REQ_ID);",
               can_edit="AFD_PUR_UI.status_of('REQ', :P30032_REQ_ID) = 'DRAFT'",
               can_create="AFD_PUR_UI.status_of('REQ', :P30032_REQ_ID) = 'DRAFT'",
               delete=True, note="Leave cost objects empty to use the requisition header values.")
    # Sourcing workbench: approved open lines become an RFQ or a purchase order.
    P = "P30033"
    lov_lines = ("select r.req_no || ' / ' || l.line_no || ' - ' || l.description || ' (' || l.open_qty || ' ' || l.unit_code || ')' d, "
                 "l.req_line_id r from AFD_PUR_OPEN_REQ_LINES_V l join AFD_PUR_REQUISITIONS r on r.req_id = l.req_id "
                 "where l.company_id = :P30033_COMPANY_ID order by 1")
    members = [head("Sourcing workbench", "Approved requisition lines waiting for sourcing. Select lines to consolidate into one RFQ or one purchase order.",
                    None, "fa-random"),
               ir("report", "Open requisition lines", 10,
                  "select req_line_id, req_no, line_no, item_code, item_name, description, quantity, ordered_qty, open_qty, unit_code, "
                  "est_unit_price, currency_code, open_amount, need_by_date, priority, requester, line_status, suggested_supplier, category_name, "
                  + CO + " from AFD_PUR_OPEN_REQ_LINES_V x",
                  "req_line_id::hidden|req_no:Requisition|line_no:Line:num|item_code:Item|item_name:Item name|description:Description|quantity:Quantity:num|"
                  "ordered_qty:Ordered:num|open_qty:Open:num|unit_code:Unit|est_unit_price:Estimated price:money|currency_code:Currency|"
                  "open_amount:Open amount:money|need_by_date:Needed by:date|priority:Priority:status|requester:Requester|line_status:Status:status|"
                  "suggested_supplier:Suggested supplier|category_name:Category|company_name:Company", "req_line_id", pid=30033),
               c("region", "create", name="Create documents", type="staticContent").add(
                   g("layout", sequence=20, slot="body"),
                   g("appearance", template="@/standard", templateOptions="#DEFAULT#", cssClasses="af-form")),
               A.item(f"{P}_COMPANY_ID", "selectList", 10, "create", "Company",
                      appearance={"template": "@/required-floating", "templateOptions": "#DEFAULT#"},
                      validation={"valueRequired": True},
                      lov={"type": "sqlQuery", "sqlQuery": A.sql(MY_COMPANIES), "displayExtraValues": False, "displayNullValue": True,
                           "nullDisplayValue": "- Select -"}),
               A.item(f"{P}_LINES", "selectMany", 20, "create", "Requisition lines",
                      appearance={"template": "@/required-floating", "templateOptions": "#DEFAULT#"},
                      validation={"valueRequired": True},
                      lov={"type": "sqlQuery", "sqlQuery": A.sql(lov_lines)},
                      multipleValues={"type": "delimitedList", "separator": ":"},
                      cascadingLov={"parentItems": f"{P}_COMPANY_ID", "itemsToSubmit": f"{P}_COMPANY_ID", "parentRequired": True}),
               A.item(f"{P}_SUPPLIER_ID", "selectList", 30, "create", "Supplier (for a purchase order)",
                      appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#"},
                      lov={"type": "sqlQuery", "sqlQuery": A.sql(LOVS["supplier_id"][0].replace("{co}", f"{P}_COMPANY_ID")),
                           "displayExtraValues": False, "displayNullValue": True, "nullDisplayValue": "- Select -"},
                      cascadingLov={"parentItems": f"{P}_COMPANY_ID", "itemsToSubmit": f"{P}_COMPANY_ID", "parentRequired": True}),
               A.item(f"{P}_WAREHOUSE_ID", "selectList", 40, "create", "Ship-to warehouse",
                      appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#"},
                      lov={"type": "sqlQuery", "sqlQuery": A.sql(LOVS["warehouse_id"][0].replace("{co}", f"{P}_COMPANY_ID")),
                           "displayExtraValues": False, "displayNullValue": True, "nullDisplayValue": "- Select -"},
                      cascadingLov={"parentItems": f"{P}_COMPANY_ID", "itemsToSubmit": f"{P}_COMPANY_ID", "parentRequired": True}),
               A.item(f"{P}_TITLE", "textField", 50, "create", "RFQ title (for an RFQ)",
                      appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#"}, validation={"maxLength": 200}),
               A.item(f"{P}_DUE", "datePicker", 60, "create", "Quotation due date (for an RFQ)",
                      appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#", "formatMask": "YYYY-MM-DD"},
                      settings={"showTime": False, "displayAs": "popup"}),
               A.item(f"{P}_RFQ_TYPE", "selectList", 70, "create", "Request type",
                      appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#"},
                      lov={"type": "staticValues", "staticValues": "STATIC2:Request for quotation;RFQ,Request for proposal;RFP",
                           "displayExtraValues": False, "displayNullValue": False},
                      default={"type": "static", "staticValue": "RFQ"}),
               plain_hidden(f"{P}_NEW_ID", 90, "create", protect=False),
               A.button("make-po", "MAKE_PO", "Create purchase order", 10, "create", slot="next", hot=True),
               A.button("make-rfq", "MAKE_RFQ", "Create RFQ", 20, "create", slot="next"),
               A.process_code("do-po", "Create purchase order", 10,
                              guarded(f"if :{P}_SUPPLIER_ID is null then AFD_CORE.fail('Choose the supplier for the purchase order.'); end if;\n"
                                      f":{P}_NEW_ID := AFD_PUR.po_from_req_lines(:{P}_COMPANY_ID, :{P}_SUPPLIER_ID, :{P}_LINES, null, :{P}_WAREHOUSE_ID);"),
                              when_button="make-po", success="Purchase order created."),
               A.process_code("do-rfq", "Create RFQ", 20,
                              guarded(f"if :{P}_TITLE is null or :{P}_DUE is null then AFD_CORE.fail('Enter the RFQ title and quotation due date.'); end if;\n"
                                      f":{P}_NEW_ID := AFD_PUR_SRC.rfq_from_req_lines(:{P}_COMPANY_ID, :{P}_LINES, :{P}_TITLE, to_date(:{P}_DUE, 'YYYY-MM-DD'), nvl(:{P}_RFQ_TYPE, 'RFQ'));"),
                              when_button="make-rfq", success="RFQ created."),
               A.branch_page("to-po", "Open order", 10, 30051, when_button="make-po", items={"P30051_PO_ID": f"&{P}_NEW_ID."}, clear="30051"),
               A.branch_page("to-rfq", "Open RFQ", 20, 30041, when_button="make-rfq", items={"P30041_RFQ_ID": f"&{P}_NEW_ID."}, clear="30041")]
    page(30033, "Sourcing workbench", members)
    nav("purchase-reqs", "Requisitions", 40, 30030)
    nav("purchase-sourcing", "Sourcing workbench", 41, 30033)


def add_request_key(pid):
    """Hidden per-render request key so a double submit of the same action is refused (idempotency)."""
    P = f"P{pid}"
    comp = LAST_PAGES[pid]
    comp.add(plain_hidden(f"{P}_REQUEST_KEY", 91, "header", protect=False),
             A.process_code("request-key", "Request key", 30, f":{P}_REQUEST_KEY := rawtohex(sys_guid());", point="beforeHeader"))
    A.write_page(comp)


# ----------------------------------------------------------------------------------------- sourcing
def sourcing():
    list_page(30040, "RFQs and RFPs", "Requests for quotation or proposal, their quotations and award status.",
              "select rfq_id, rfq_no, rfq_type, title, issue_date, response_due_date, currency_code, evaluation_method, buyer, doc_status, "
              "(select count(*) from AFD_PUR_QUOTATIONS q where q.rfq_id = x.rfq_id and q.quote_status <> 'WITHDRAWN') quotes, " + CO +
              " from AFD_PUR_RFQS x where " + MINE,
              "rfq_id::hidden|rfq_no:Number|rfq_type:Type|title:Title|issue_date:Issued:date|response_due_date:Due:date|currency_code:Currency|"
              "evaluation_method:Evaluation|buyer:Buyer|doc_status:Status:status|quotes:Quotations:num|company_name:Company",
              "rfq_id", open_page=30041, open_item="P30041_RFQ_ID", create_page=30041, create_label="New RFQ", icon="fa-gavel", sort="rfq_id")
    K = "P30041_RFQ_ID"

    def rfq_lines(P, K, S, ed):
        out = lines_region("Lines",
            "select l.rfq_line_id, l.line_no, i.item_code, l.description, l.quantity, u.unit_code, l.need_by_date "
            "from AFD_PUR_RFQ_LINES l left join AFD_ITEMS i on i.item_id = l.item_id join AFD_CFG_UNITS u on u.unit_id = l.unit_id where l.rfq_id = :KEY",
            "rfq_line_id::hidden|line_no:Line:num|item_code:Item|description:Description|quantity:Quantity:num|unit_code:Unit|need_by_date:Needed by:date",
            "rfq_line_id", 30042, "rfq_line_id", "rfq_id", None, None, seq=40, ident="lines")(P, K, S, ed)
        out += lines_region("Invited suppliers",
            "select r.rfq_supplier_id, s.supplier_code, s.legal_name, s.country_code, r.response_status from AFD_PUR_RFQ_SUPPLIERS r "
            "join AFD_PUR_SUPPLIERS s on s.supplier_id = r.supplier_id where r.rfq_id = :KEY",
            "rfq_supplier_id::hidden|supplier_code:Code|legal_name:Supplier|country_code:Country|response_status:Response:status",
            "rfq_supplier_id", 30043, "rfq_supplier_id", "rfq_id", None, None, add_label="Invite supplier", seq=42, ident="invited")(
            P, K, S, f":{S} in ('DRAFT','ISSUED')")
        out += lines_region("Evaluation criteria",
            "select criterion_id, criterion_name, criterion_type, weight_pct, max_score from AFD_PUR_RFQ_CRITERIA where rfq_id = :KEY",
            "criterion_id::hidden|criterion_name:Criterion|criterion_type:Type|weight_pct:Weight %:num|max_score:Max score:num",
            "criterion_id", 30047, "criterion_id", "rfq_id", None, None, add_label="Add criterion", seq=44, ident="criteria")(P, K, S, ed)
        out += lines_region("Quotations",
            "select q.quote_id, s.legal_name, q.supplier_quote_ref, q.quote_date, q.valid_until, q.currency_code, q.total_amount, q.total_amount_base, "
            "q.technical_score, q.commercial_score, q.weighted_score, q.rank_no, q.quote_status from AFD_PUR_QUOTATIONS q "
            "join AFD_PUR_SUPPLIERS s on s.supplier_id = q.supplier_id where q.rfq_id = :KEY",
            "quote_id::hidden|legal_name:Supplier|supplier_quote_ref:Supplier ref.|quote_date:Date:date|valid_until:Valid until:date|currency_code:Currency|"
            "total_amount:Total:money|total_amount_base:Total (base):money|technical_score:Technical:num|commercial_score:Commercial:num|"
            "weighted_score:Weighted:num|rank_no:Rank:num|quote_status:Status:status",
            "quote_id", 30044, "quote_id", "rfq_id", None, None, add_label="Record quotation", seq=46, ident="quotes",
            add_page=30048)(P, K, S, f":{S} = 'ISSUED'")
        out += lines_region("Awards",
            "select a.award_id, l.line_no, l.description, s.legal_name, a.awarded_qty, a.unit_price, a.justification, a.award_status, "
            "(select o.po_no from AFD_PUR_ORDER_LINES pl join AFD_PUR_ORDERS o on o.po_id = pl.po_id where pl.po_line_id = a.po_line_id) po_no "
            "from AFD_PUR_AWARDS a join AFD_PUR_RFQ_LINES l on l.rfq_line_id = a.rfq_line_id join AFD_PUR_SUPPLIERS s on s.supplier_id = a.supplier_id "
            "where a.rfq_id = :KEY",
            "award_id::hidden|line_no:Line:num|description:Description|legal_name:Supplier|awarded_qty:Quantity:num|unit_price:Unit price:money|"
            "justification:Justification|award_status:Status:status|po_no:Purchase order",
            "award_id", 30034, "award_id", "rfq_id", None, None, seq=48, ident="awards", can_add="1 = 0")(P, K, S, "1 = 0")
        return out

    doc_page(30041, "RFQ", "AFD_PUR_RFQS", "rfq_id",
             ["company_id", ("rfq_no", {"kind": "display", "label": "Number (automatic)"}), "rfq_type", "title", "response_due_date", "currency_code",
              "incoterm_code", "evaluation_method", ("technical_weight", {"label": "Technical weight %"}),
              ("commercial_weight", {"label": "Commercial weight %"}), ("min_technical_score", {"label": "Minimum technical score"}),
              "buyer", ("issue_date", {"kind": "display"})],
             "doc_status", ["DRAFT"],
             actions=[("issue", "Issue to suppliers", "AFD_PUR_SRC.rfq_issue(:P30041_RFQ_ID);", ":P30041_DOC_STATUS = 'DRAFT'", "Issue this RFQ to the invited suppliers?", False),
                      ("close", "Close for responses", "AFD_PUR_SRC.rfq_close(:P30041_RFQ_ID);", ":P30041_DOC_STATUS = 'ISSUED'", "Close the RFQ? No more quotations can be recorded.", False),
                      ("evaluate", "Evaluate quotations", "AFD_PUR_SRC.rfq_evaluate(:P30041_RFQ_ID);", ":P30041_DOC_STATUS in ('CLOSED','EVALUATED')", None, False),
                      ("award-best", "Award best offers", "AFD_PUR_SRC.award_best(:P30041_RFQ_ID);", ":P30041_DOC_STATUS = 'EVALUATED'", "Award each line to the top-ranked eligible quotation and finalize the award?", False),
                      ("finalize", "Finalize award", "AFD_PUR_SRC.rfq_finalize_award(:P30041_RFQ_ID);", ":P30041_DOC_STATUS = 'EVALUATED'", "Finalize the award?", False),
                      ("cancel", "Cancel RFQ", "AFD_PUR_SRC.rfq_cancel(:P30041_RFQ_ID, :P30041_ACTION_NOTE);",
                       ":P30041_DOC_STATUS in ('DRAFT','ISSUED','CLOSED','EVALUATED')", "Cancel this RFQ? Requisition lines return to open.", True)],
             lines=rfq_lines, doc_type="PURCHASE_RFQ", crumb=(30040, "RFQs and RFPs"), icon="fa-gavel",
             defaults={"buyer": ":APP_USER", "rfq_no": "'(automatic)'",
                       "currency_code": "(select base_currency from AFD_PUR_MY_COMPANIES_V where company_id = :P30041_COMPANY_ID)"},
             extra=[link_button("compare", "Comparison matrix", 90, "actions", 30046, items={"P30046_RFQ_ID": f"&{K}."},
                                condition=A.cond_expr(f":{K} is not null and :P30041_DOC_STATUS in ('CLOSED','EVALUATED','AWARDED')")),
                    link_button("make-po", "Create orders from award", 91, "actions", 30036, items={"P30036_RFQ_ID": f"&{K}."},
                                condition=A.cond_expr(f":{K} is not null and :P30041_DOC_STATUS = 'AWARDED'"))],
             desc="Weighted evaluation needs technical criteria totalling 100%. Quotations are recorded only from invited suppliers.")
    modal_form(30042, "RFQ line", "AFD_PUR_RFQ_LINES", "rfq_line_id",
               ["line_no", "item_id", "description", "unit_id", "quantity", "need_by_date"],
               parent=("rfq_id", "AFD_PUR_RFQS", "rfq_id"),
               defaults={"line_no": "(select nvl(max(line_no), 0) + 10 from AFD_PUR_RFQ_LINES where rfq_id = :P30042_RFQ_ID)"},
               can_edit="AFD_PUR_UI.status_of('RFQ', :P30042_RFQ_ID) = 'DRAFT'",
               can_create="AFD_PUR_UI.status_of('RFQ', :P30042_RFQ_ID) = 'DRAFT'", delete=True)
    sup_lov = LOVS["supplier_id"][0].replace(":{co}", "(select company_id from AFD_PUR_RFQS where rfq_id = :P30043_RFQ_ID)")
    action_modal(30043, "Invite supplier", None, ["RFQ_ID", "RFQ_SUPPLIER_ID"],
                 [("SUPPLIER_ID", "Supplier", "select", True, {"lov": {"type": "sqlQuery", "sqlQuery": A.sql(sup_lov), "displayExtraValues": False,
                                                                       "displayNullValue": True, "nullDisplayValue": "- Select -"}})],
                 [("invite", "Invite", "AFD_PUR_SRC.rfq_invite(:P30043_RFQ_ID, :P30043_SUPPLIER_ID);", ":P30043_RFQ_SUPPLIER_ID is null", None, True)])
    # Quotation page.
    K = "P30044_QUOTE_ID"

    def quote_lines(P, K, S, ed):
        r = ir("qlines", "Quoted prices", 40,
               "select l.rfq_line_id, l.line_no, l.description, l.quantity rfq_qty, u.unit_code, ql.quantity quoted_qty, ql.unit_price, ql.discount_pct, "
               "ql.lead_time_days, ql.line_amount from AFD_PUR_QUOTATIONS q join AFD_PUR_RFQ_LINES l on l.rfq_id = q.rfq_id "
               "join AFD_CFG_UNITS u on u.unit_id = l.unit_id left join AFD_PUR_QUOTE_LINES ql on ql.quote_id = q.quote_id and ql.rfq_line_id = l.rfq_line_id "
               f"where q.quote_id = :{K}",
               "rfq_line_id::hidden|line_no:Line:num|description:Description|rfq_qty:Requested:num|unit_code:Unit|quoted_qty:Quoted quantity:num|"
               "unit_price:Unit price:money|discount_pct:Discount %:num|lead_time_days:Lead days:num|line_amount:Amount:money",
               "rfq_line_id", link=(30045, {"P30045_RFQ_LINE_ID": "\\#RFQ_LINE_ID#\\", "P30045_QUOTE_ID": f"&{K}."}), pid=30044,
               no_data="No lines.")
        r.add(A.cond_expr(f":{K} is not null"))
        s = ir("scores", "Technical scores", 45,
               "select c.criterion_id, c.criterion_name, c.weight_pct, c.max_score, round(avg(sc.score), 2) avg_score, count(sc.score_id) evaluators "
               "from AFD_PUR_QUOTATIONS q join AFD_PUR_RFQ_CRITERIA c on c.rfq_id = q.rfq_id and c.criterion_type = 'TECHNICAL' "
               f"left join AFD_PUR_QUOTE_SCORES sc on sc.quote_id = q.quote_id and sc.criterion_id = c.criterion_id where q.quote_id = :{K} "
               "group by c.criterion_id, c.criterion_name, c.weight_pct, c.max_score",
               "criterion_id::hidden|criterion_name:Criterion|weight_pct:Weight %:num|max_score:Max:num|avg_score:Average score:num|evaluators:Evaluators:num",
               "criterion_id", link=(30049, {"P30049_CRITERION_ID": "\\#CRITERION_ID#\\", "P30049_QUOTE_ID": f"&{K}."}), pid=30044,
               no_data="No technical criteria on this RFQ.")
        s.add(A.cond_expr(f":{K} is not null"))
        return [r, s, refresh_on_close("qlines", "closed-qlines", reload=True), refresh_on_close("scores", "closed-scores", reload=True)]

    doc_page(30044, "Quotation", "AFD_PUR_QUOTATIONS", "quote_id",
             [("rfq_id", {"kind": "hidden"}), ("company_id", {"kind": "hidden"}), ("supplier_id", {"kind": "hidden"}),
              "supplier_quote_ref", "quote_date", "valid_until", "incoterm_code", "payment_term_id", "lead_time_days",
              ("currency_code", {"kind": "display"}), ("total_amount", {"kind": "display", "label": "Total"}),
              ("total_amount_base", {"kind": "display", "label": "Total in base currency"}), ("rank_no", {"kind": "display", "label": "Rank"}),
              ("weighted_score", {"kind": "display", "label": "Weighted score"})],
             "quote_status", ["RECEIVED", "UNDER_EVALUATION"],
             actions=[("withdraw", "Withdraw quotation", "AFD_PUR_SRC.quote_withdraw(:P30044_QUOTE_ID, :P30044_ACTION_NOTE);",
                       ":P30044_QUOTE_STATUS in ('RECEIVED','UNDER_EVALUATION','TECH_REJECTED')", "Withdraw this quotation?", True)],
             lines=quote_lines, crumb=(30040, "RFQs and RFPs"), icon="fa-file-text", allow_create=False,
             summary="declare l clob;\nbegin\n  for q in (select r.rfq_no, r.title, r.rfq_id, s.legal_name from AFD_PUR_QUOTATIONS q join AFD_PUR_RFQS r on r.rfq_id = q.rfq_id "
                     "join AFD_PUR_SUPPLIERS s on s.supplier_id = q.supplier_id where q.quote_id = :P30044_QUOTE_ID) loop\n"
                     "    l := '<div class=\"af-doc-summary\"><div><span>RFQ</span><strong><a href=\"' || apex_escape.html_attribute(AFD_PUR_UI.doc_url('PURCHASE_RFQ', q.rfq_id)) || '\">'"
                     " || apex_escape.html(q.rfq_no) || '</a></strong></div><div><span>Title</span><strong>' || apex_escape.html(q.title) || '</strong></div>'"
                     " || '<div><span>Supplier</span><strong>' || apex_escape.html(q.legal_name) || '</strong></div></div>';\n  end loop;\n  return l;\nend;",
             desc="Enter a price for each line by opening it. Totals are converted to the base currency for comparison.")
    action_modal(30034, "Cancel award",
                 "declare l varchar2(1000);\nbegin\n  select s.legal_name || ': ' || a.awarded_qty || ' at ' || a.unit_price || ' (' || lower(a.award_status) || ')' into l\n"
                 "    from AFD_PUR_AWARDS a join AFD_PUR_SUPPLIERS s on s.supplier_id = a.supplier_id where a.award_id = :P30034_AWARD_ID;\n"
                 "  return '<p>' || apex_escape.html(l) || '</p>';\nexception when no_data_found then return null;\nend;",
                 ["AWARD_ID", "RFQ_ID"],
                 [("REASON", "Reason", "textarea", True, None)],
                 [("cancel-award", "Cancel award", "AFD_PUR_SRC.award_cancel(:P30034_AWARD_ID, :P30034_REASON);",
                   "AFD_PUR_UI.status_of('AWARD', :P30034_AWARD_ID) = 'AWARDED'", "Cancel this award?", True)])
    action_modal(30045, "Quoted price",
                 "declare l varchar2(1000);\nbegin\n  select line_no || ' - ' || description || ' (' || quantity || ')' into l from AFD_PUR_RFQ_LINES where rfq_line_id = :P30045_RFQ_LINE_ID;\n"
                 "  return '<p>' || apex_escape.html(l) || '</p>';\nexception when no_data_found then return null;\nend;",
                 ["QUOTE_ID", "RFQ_LINE_ID"],
                 [("UNIT_PRICE", "Unit price", "number", True, None), ("QTY", "Quoted quantity (empty = requested)", "number", False, None),
                  ("DISCOUNT", "Discount %", "number", False, None), ("LEAD", "Lead time (days)", "number", False, None),
                  ("TAX_ID", "Tax code", "select", False, {"lov": {"type": "sqlQuery", "sqlQuery": A.sql(LOVS["tax_id"][0].replace(":{co}",
                      "(select company_id from AFD_PUR_QUOTATIONS where quote_id = :P30045_QUOTE_ID)")), "displayExtraValues": False,
                      "displayNullValue": True, "nullDisplayValue": "- None -"}})],
                 [("save", "Save price", "AFD_PUR_SRC.quote_line(:P30045_QUOTE_ID, :P30045_RFQ_LINE_ID, :P30045_UNIT_PRICE, :P30045_QTY, nvl(:P30045_DISCOUNT, 0), :P30045_TAX_ID, :P30045_LEAD);",
                   None, None, True)],
                 init="for q in (select quantity, unit_price, discount_pct, lead_time_days, tax_id from AFD_PUR_QUOTE_LINES where quote_id = :P30045_QUOTE_ID and rfq_line_id = :P30045_RFQ_LINE_ID) loop\n"
                      "  :P30045_UNIT_PRICE := q.unit_price; :P30045_QTY := q.quantity; :P30045_DISCOUNT := q.discount_pct; :P30045_LEAD := q.lead_time_days; :P30045_TAX_ID := q.tax_id;\nend loop;")
    # Comparison matrix.
    page(30046, "Quotation comparison", [
        head("Quotation comparison", "Line-by-line prices converted to the RFQ currency. The lowest complete offer per line is highlighted.",
             (30040, "RFQs and RFPs"), "fa-columns"),
        plain_hidden("P30046_RFQ_ID", 1, "head"),
        ir("matrix", "Comparison", 10,
           "select quote_line_id, rfq_no, line_no, item_name, rfq_qty, supplier_name, quote_status, quote_currency, quoted_qty, unit_price, discount_pct, "
           "unit_price_rfq_cur, line_amount_rfq_cur, lead_time_days, case when is_lowest = 'Y' then '<span class=\"af-lowest\">Lowest</span>' end lowest, "
           "technical_score, commercial_score, weighted_score, rank_no, awarded_qty, valid_until, rfq_line_id "
           "from AFD_PUR_COMPARISON_V where rfq_id = :P30046_RFQ_ID and quote_line_id is not null",
           "quote_line_id::hidden|rfq_no:RFQ|line_no:Line:num|item_name:Item|rfq_qty:Requested:num|supplier_name:Supplier|quote_status:Quotation:status|"
           "quote_currency:Currency|quoted_qty:Quoted:num|unit_price:Unit price:money|discount_pct:Discount %:num|unit_price_rfq_cur:Unit price (RFQ cur.):money|"
           "line_amount_rfq_cur:Amount (RFQ cur.):money|lead_time_days:Lead days:num|lowest:Lowest:html|technical_score:Technical:num|"
           "commercial_score:Commercial:num|weighted_score:Weighted:num|rank_no:Rank:num|awarded_qty:Awarded:num|valid_until:Valid until:date|rfq_line_id::hidden",
           "quote_line_id", link=(30035, {"P30035_QUOTE_LINE_ID": "\\#QUOTE_LINE_ID#\\", "P30035_RFQ_LINE_ID": "\\#RFQ_LINE_ID#\\"}), pid=30046,
           default=["line_no", "item_name", "supplier_name", "quoted_qty", "unit_price_rfq_cur", "line_amount_rfq_cur", "lead_time_days", "lowest",
                    "weighted_score", "rank_no", "awarded_qty"]),
        refresh_on_close("matrix", "closed-matrix")])
    action_modal(30035, "Award line", None, ["QUOTE_LINE_ID", "RFQ_LINE_ID"],
                 [("QTY", "Quantity to award", "number", True, None),
                  ("JUSTIFICATION", "Justification (required when not the best offer)", "textarea", False, None)],
                 [("award", "Award", "AFD_PUR_SRC.award_line(:P30035_RFQ_LINE_ID, :P30035_QUOTE_LINE_ID, :P30035_QTY, :P30035_JUSTIFICATION);", None, None, True)],
                 init="if :P30035_QTY is null then select quantity into :P30035_QTY from AFD_PUR_QUOTE_LINES where quote_line_id = :P30035_QUOTE_LINE_ID; end if;")
    sup_award = ("select distinct s.legal_name d, s.supplier_id r from AFD_PUR_AWARDS a join AFD_PUR_SUPPLIERS s on s.supplier_id = a.supplier_id "
                 "where a.rfq_id = :P30036_RFQ_ID and a.award_status = 'AWARDED' order by 1")
    action_modal(30036, "Create orders from award", None, ["RFQ_ID"],
                 [("SUPPLIER_ID", "Awarded supplier", "select", True, {"lov": {"type": "sqlQuery", "sqlQuery": A.sql(sup_award),
                   "displayExtraValues": False, "displayNullValue": True, "nullDisplayValue": "- Select -"}})],
                 [("create-po", "Create purchase order", ":P30036_NEW_ID := AFD_PUR_SRC.po_from_awards(:P30036_RFQ_ID, :P30036_SUPPLIER_ID);", None, None, True)],
                 goto=(30051, "P30051_PO_ID"))
    modal_form(30047, "Evaluation criterion", "AFD_PUR_RFQ_CRITERIA", "criterion_id",
               ["criterion_name", "criterion_type", ("weight_pct", {"label": "Weight %"}), "max_score"],
               parent=("rfq_id", "AFD_PUR_RFQS", "rfq_id"),
               can_edit="AFD_PUR_UI.status_of('RFQ', :P30047_RFQ_ID) = 'DRAFT'",
               can_create="AFD_PUR_UI.status_of('RFQ', :P30047_RFQ_ID) = 'DRAFT'", delete=True)
    inv_lov = ("select s.legal_name d, s.supplier_id r from AFD_PUR_RFQ_SUPPLIERS r join AFD_PUR_SUPPLIERS s on s.supplier_id = r.supplier_id "
               "where r.rfq_id = :P30048_RFQ_ID and not exists (select 1 from AFD_PUR_QUOTATIONS q where q.rfq_id = r.rfq_id "
               "and q.supplier_id = r.supplier_id and q.quote_status <> 'WITHDRAWN') order by 1")
    action_modal(30048, "Record quotation", None, ["RFQ_ID"],
                 [("SUPPLIER_ID", "Invited supplier", "select", True, {"lov": {"type": "sqlQuery", "sqlQuery": A.sql(inv_lov), "displayExtraValues": False,
                                                                              "displayNullValue": True, "nullDisplayValue": "- Select -"}}),
                  ("QUOTE_DATE", "Quotation date", "date", True, None), ("VALID_UNTIL", "Valid until", "date", False, None),
                  ("CURRENCY", "Currency", "select", True, {"lov": {"type": "sqlQuery", "sqlQuery": A.sql(LOVS["currency_code"][0]),
                                                               "displayExtraValues": False, "displayNullValue": True, "nullDisplayValue": "- Select -"}}),
                  ("REF", "Supplier reference", "text", False, {"validation": {"valueRequired": False, "maxLength": 100}})],
                 [("record", "Record quotation", ":P30048_NEW_ID := AFD_PUR_SRC.quote_create(:P30048_RFQ_ID, :P30048_SUPPLIER_ID, "
                   "to_date(:P30048_QUOTE_DATE, 'YYYY-MM-DD'), :P30048_CURRENCY, to_date(:P30048_VALID_UNTIL, 'YYYY-MM-DD'), :P30048_REF);", None, None, True)],
                 init="if :P30048_CURRENCY is null then select currency_code into :P30048_CURRENCY from AFD_PUR_RFQS where rfq_id = :P30048_RFQ_ID; end if;\n"
                      "if :P30048_QUOTE_DATE is null then :P30048_QUOTE_DATE := to_char(sysdate, 'YYYY-MM-DD'); end if;",
                 goto=(30044, "P30044_QUOTE_ID"))
    crit_lov = "select criterion_name || ' (max ' || max_score || ')' d, criterion_id r from AFD_PUR_RFQ_CRITERIA where criterion_id = :P30049_CRITERION_ID"
    action_modal(30049, "Technical score", None, ["QUOTE_ID", "CRITERION_ID"],
                 [("SCORE", "Score", "number", True, None), ("REMARKS", "Remarks", "textarea", False, None)],
                 [("score", "Save score", "AFD_PUR_SRC.quote_score(:P30049_QUOTE_ID, :P30049_CRITERION_ID, :P30049_SCORE, :P30049_REMARKS);", None, None, True)])
    nav("purchase-rfq", "RFQs and RFPs", 42, 30040)


# ----------------------------------------------------------------------------------------- orders
def sel(lov_sql, null="- Select -"):
    """Select-list LOV group for action dialogs."""
    return {"lov": {"type": "sqlQuery", "sqlQuery": A.sql(lov_sql), "displayExtraValues": False,
                    "displayNullValue": True, "nullDisplayValue": null}}


def static_sel(pairs, null=None):
    d = {"type": "staticValues", "staticValues": "STATIC2:" + ",".join(f"{a};{b}" for a, b in pairs),
         "displayExtraValues": False, "displayNullValue": bool(null)}
    if null:
        d["nullDisplayValue"] = null
    return {"lov": d}


def after_save(pid, code):
    """Run a recalculation right after the header row is created or saved."""
    return A.process_code("after-save", "Recalculate", 20, guarded(code),
                          condition=g("serverSideCondition", type="requestIsContainedInValue", value="CREATE,SAVE"))


def orders():
    list_page(30050, "Purchase orders", "Orders with approval, receipt and invoice progress.",
              "select po_id, po_no, po_type, po_date, supplier_name, currency_code, total_amount, total_amount_base, doc_status, receipt_status, "
              "invoice_status, received_pct, invoiced_pct, next_due, revision_no, buyer, contract_no, is_import, " + CO + " from AFD_PUR_PO_V x",
              "po_id::hidden|po_no:Number|po_type:Type|po_date:Date:date|supplier_name:Supplier|currency_code:Currency|total_amount:Total:money|"
              "total_amount_base:Total (base):money|doc_status:Status:status|receipt_status:Receipt:status|invoice_status:Invoice:status|"
              "received_pct:Received %:num|invoiced_pct:Invoiced %:num|next_due:Next due:date|revision_no:Revision:num|buyer:Buyer|"
              "contract_no:Contract|is_import:Import|company_name:Company",
              "po_id", open_page=30051, open_item="P30051_PO_ID", create_page=30051, create_label="New order", sort="po_id",
              default=["po_no", "po_type", "po_date", "supplier_name", "currency_code", "total_amount", "doc_status", "receipt_status",
                       "invoice_status", "next_due", "company_name"])
    K = "P30051_PO_ID"
    S = "P30051_DOC_STATUS"

    def po_lines(P, K, S, ed):
        out = lines_region("Order lines",
            "select po_line_id, line_no, item_code, description, quantity, unit_code, unit_price, discount_pct, tax_code, line_net, need_by_date, "
            "received_qty, accepted_qty, rejected_qty, returned_qty, invoiced_qty, open_qty, inspection_required, line_status "
            "from AFD_PUR_PO_LINES_V where po_id = :KEY",
            "po_line_id::hidden|line_no:Line:num|item_code:Item|description:Description|quantity:Quantity:num|unit_code:Unit|unit_price:Unit price:money|"
            "discount_pct:Discount %:num|tax_code:Tax|line_net:Net amount:money|need_by_date:Needed by:date|received_qty:Received:num|"
            "accepted_qty:Accepted:num|rejected_qty:Rejected:num|returned_qty:Returned:num|invoiced_qty:Invoiced:num|open_qty:Open:num|"
            "inspection_required:Inspection|line_status:Status:status",
            "po_line_id", 30052, "po_line_id", "po_id", None, None)(P, K, S, ed)
        out += lines_region("Delivery schedule",
            "select sc.schedule_id, l.line_no, l.description, sc.schedule_no, sc.scheduled_date, sc.quantity, sc.received_qty "
            "from AFD_PUR_ORDER_SCHEDULES sc join AFD_PUR_ORDER_LINES l on l.po_line_id = sc.po_line_id where l.po_id = :KEY",
            "schedule_id::hidden|line_no:Line:num|description:Description|schedule_no:Delivery:num|scheduled_date:Date:date|quantity:Quantity:num|"
            "received_qty:Received:num",
            "schedule_id", 30053, "schedule_id", "po_id", None, None, add_label="Add delivery", seq=42, ident="schedules", no_link=True)(P, K, S, ed)
        out += lines_region("Import shipments",
            "select shipment_id, shipment_no, transport_mode, carrier_name, transport_doc_no, etd, eta, customs_status, shipment_status "
            "from AFD_PUR_SHIPMENTS where po_id = :KEY",
            "shipment_id::hidden|shipment_no:Shipment|transport_mode:Mode|carrier_name:Carrier|transport_doc_no:Transport document|etd:ETD:date|"
            "eta:ETA:date|customs_status:Customs:status|shipment_status:Status:status",
            "shipment_id", 30056, "shipment_id", "po_id", None, None, add_label="Add shipment", seq=44, ident="shipments")(
            P, K, S, f":{S} in ('APPROVED','ISSUED','AMENDMENT') and :P30051_IS_IMPORT = 'Y'")
        rev = ir("revisions", "Revisions", 46,
                 f"select revision_id, revision_no, reason, old_total, new_total, rev_status from AFD_PUR_ORDER_REVISIONS where po_id = :{K}",
                 "revision_id::hidden|revision_no:Revision:num|reason:Reason|old_total:Previous total:money|new_total:New total:money|rev_status:Status:status",
                 "revision_id", pid=30051, no_data="No amendments.")
        rev.add(A.cond_expr(f":{K} is not null"))
        return out + [rev]

    doc_page(30051, "Purchase order", "AFD_PUR_ORDERS", "po_id",
             ["company_id", ("po_no", {"kind": "display", "label": "Number (automatic)"}), "po_type", "supplier_id", "po_date",
              "currency_code", ("exchange_rate", {"kind": "display", "label": "Exchange rate to base"}), "payment_term_id", "incoterm_code",
              "incoterm_place", "ship_to_warehouse_id", "is_import", "buyer", "supplier_reference", "branch_id", "purchasing_org_id",
              ("subtotal", {"kind": "display"}), ("tax_amount", {"kind": "display", "label": "Tax"}),
              ("total_amount", {"kind": "display", "label": "Total"}), ("total_amount_base", {"kind": "display", "label": "Total in base currency"}),
              ("revision_no", {"kind": "display", "label": "Revision"}), ("receipt_status", {"kind": "display", "label": "Receipt status"}),
              ("invoice_status", {"kind": "display", "label": "Invoice status"}), "notes"],
             "doc_status", ["DRAFT", "AMENDMENT"],
             actions=[("submit", "Submit for approval", f"AFD_PUR.po_submit(:{K}, null, 'PO_SUBMIT:' || :{K} || ':' || :P30051_REQUEST_KEY);",
                       f":{S} = 'DRAFT'", "Submit this order? Budget is committed and approval starts.", False),
                      ("reopen", "Revise rejected order", f"AFD_PUR.po_reopen(:{K});", f":{S} = 'REJECTED'", None, False),
                      ("issue", "Issue to supplier", f"AFD_PUR.po_issue(:{K});", f":{S} = 'APPROVED'",
                       "Issue this order? No email is sent in this edition; print or download it for the supplier.", False),
                      ("amend", "Start amendment", f"AFD_PUR.po_start_amendment(:{K}, :P30051_ACTION_NOTE);", f":{S} in ('APPROVED','ISSUED')",
                       "Start an amendment? The current version is kept and the change needs approval.", True),
                      ("submit-amend", "Submit amendment", f"AFD_PUR.po_submit_amendment(:{K}, 'PO_AMEND:' || :{K} || ':' || :P30051_REQUEST_KEY);",
                       f":{S} = 'AMENDMENT'", "Submit the amendment for approval?", False),
                      ("withdraw-amend", "Withdraw amendment", f"AFD_PUR.po_withdraw_amendment(:{K});", f":{S} = 'AMENDMENT'",
                       "Discard the changes and restore the approved version?", False),
                      ("close", "Close order", f"AFD_PUR.po_close(:{K}, :P30051_ACTION_NOTE);", f":{S} = 'ISSUED'",
                       "Close the order? Open quantities are released.", True),
                      ("cancel", "Cancel order", f"AFD_PUR.po_cancel(:{K}, :P30051_ACTION_NOTE);",
                       f":{S} in ('DRAFT','SUBMITTED','APPROVED','ISSUED','REJECTED')", "Cancel this order?", True)],
             lines=po_lines, doc_type="PURCHASE_ORDER", crumb=(30050, "Purchase orders"), icon="fa-shopping-cart",
             defaults={"buyer": ":APP_USER", "po_date": "to_char(sysdate, 'YYYY-MM-DD')", "po_no": "'(automatic)'",
                       "currency_code": "(select base_currency from AFD_PUR_MY_COMPANIES_V where company_id = :P30051_COMPANY_ID)"},
             extra=[after_save(30051, f"AFD_PUR.po_recalc(:{K});"),
                    link_button("receive", "Receive", 81, "actions", 30069, items={"P30069_PO_ID": f"&{K}."}, icon="fa-truck",
                                condition=A.cond_expr(f":{K} is not null and :{S} = 'ISSUED'"))],
             desc="Lines and terms change only in draft or during an amendment. Amounts are recalculated in the order and base currency.")
    add_request_key(30051)
    modal_form(30052, "Order line", "AFD_PUR_ORDER_LINES", "po_line_id",
               ["line_no", "item_id", "description", "unit_id", "quantity", "unit_price", "discount_pct", "tax_id", "need_by_date",
                "warehouse_id", "cost_center_id", "project_id", "account_ref_id", "inspection_required",
                ("line_net", {"kind": "display", "label": "Net amount"})],
               parent=("po_id", "AFD_PUR_ORDERS", "po_id"),
               defaults={"line_no": "(select nvl(max(line_no), 0) + 10 from AFD_PUR_ORDER_LINES where po_id = :P30052_PO_ID)",
                         "inspection_required": "'N'"},
               after="AFD_PUR.po_recalc(:P30052_PO_ID);",
               can_edit="AFD_PUR_UI.status_of('PO', :P30052_PO_ID) in ('DRAFT','AMENDMENT')",
               can_create="AFD_PUR_UI.status_of('PO', :P30052_PO_ID) in ('DRAFT','AMENDMENT')",
               delete=True, note="During an amendment a quantity cannot go below what was already received or invoiced.")
    line_lov = ("select line_no || ' - ' || description || ' (' || quantity || ')' d, po_line_id r from AFD_PUR_ORDER_LINES "
                "where po_id = :P30053_PO_ID and line_status = 'OPEN' order by line_no")
    action_modal(30053, "Add delivery", None, ["PO_ID", "SCHEDULE_ID"],
                 [("PO_LINE_ID", "Order line", "select", True, sel(line_lov)), ("SCHED_DATE", "Delivery date", "date", True, None),
                  ("QTY", "Quantity", "number", True, None)],
                 [("add", "Add delivery", "AFD_PUR.po_add_schedule(:P30053_PO_LINE_ID, to_date(:P30053_SCHED_DATE, 'YYYY-MM-DD'), :P30053_QTY);",
                   None, None, True)])
    list_page(30054, "Delivery schedule", "Open quantities on issued orders by expected date. Late lines are shown first.",
              "select po_line_id || '-' || to_char(due_date, 'YYYYMMDD') row_key, po_id, po_no, supplier_name, line_no, item_name, due_date, "
              "scheduled_qty, received_qty, open_qty, delivery_state, " + CO + " from AFD_PUR_DELIVERY_V x",
              "row_key::hidden|po_id::hidden|po_no:Order|supplier_name:Supplier|line_no:Line:num|item_name:Item|due_date:Due:date|"
              "scheduled_qty:Scheduled:num|received_qty:Received:num|open_qty:Open:num|delivery_state:State:status|company_name:Company",
              "row_key", crumb=(30050, "Purchase orders"), icon="fa-calendar", sort="due_date")
    print_page()
    modal_form(30056, "Import shipment", "AFD_PUR_SHIPMENTS", "shipment_id",
               ["shipment_no", "transport_mode", "carrier_name", "transport_doc_no", "container_no", "port_of_loading", "port_of_discharge",
                "etd", "eta", "customs_entry_no", ("customs_status", {"kind": "display"}), ("shipment_status", {"kind": "display"})],
               parent=("po_id", "AFD_PUR_ORDERS", "po_id"),
               defaults={"shipment_no": "(select po_no from AFD_PUR_ORDERS where po_id = :P30056_PO_ID) || '-S' || "
                                        "(select count(*) + 1 from AFD_PUR_SHIPMENTS where po_id = :P30056_PO_ID)"},
               can_edit="AFD_PUR_UI.status_of('SHIPMENT', :P30056_SHIPMENT_ID) not in ('CLOSED','CANCELLED')",
               extra=[A.region_static("status-region", "Status update", 30, None, slot="contentBody", template="@/standard")
                      .add(A.cond_expr(":P30056_SHIPMENT_ID is not null")),
                      A.item("P30056_NEW_STATUS", "selectList", 10, "status-region", "New shipment status",
                             appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#"},
                             **static_sel([("Planned", "PLANNED"), ("In transit", "IN_TRANSIT"), ("Arrived", "ARRIVED"), ("Cleared", "CLEARED"),
                                           ("Closed", "CLOSED"), ("Cancelled", "CANCELLED")], "- Keep -")),
                      A.item("P30056_NEW_CUSTOMS", "selectList", 20, "status-region", "Customs status",
                             appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#"},
                             **static_sel([("Not filed", "NOT_FILED"), ("Filed", "FILED"), ("Assessed", "ASSESSED"), ("Cleared", "CLEARED"),
                                           ("Held", "HELD")], "- Keep -")),
                      A.button("set-status", "SET_STATUS", "Update status", 25, "buttons", slot="next",
                               condition=A.cond_expr(":P30056_SHIPMENT_ID is not null"), validate=False),
                      A.process_code("do-status", "Update status", 30,
                                     "declare st varchar2(30);\nbegin\n" + guarded(
                                         "select shipment_status into st from AFD_PUR_SHIPMENTS where shipment_id = :P30056_SHIPMENT_ID;\n"
                                         "AFD_PUR_RCV.shipment_status(:P30056_SHIPMENT_ID, coalesce(:P30056_NEW_STATUS, st), :P30056_NEW_CUSTOMS);") + "\nend;",
                                     when_button="set-status", success="Shipment status updated.")])
    list_page(30057, "Import shipments", "Shipments on import orders with transport and customs status.",
              "select s.shipment_id, s.po_id, o.po_no, s.shipment_no, s.transport_mode, s.carrier_name, s.transport_doc_no, s.container_no, "
              "s.port_of_loading, s.port_of_discharge, s.etd, s.eta, s.customs_entry_no, s.customs_status, s.shipment_status, "
              "(select company_name from AFD_PUR_MY_COMPANIES_V m where m.company_id = s.company_id) company_name "
              "from AFD_PUR_SHIPMENTS s join AFD_PUR_ORDERS o on o.po_id = s.po_id where s." + MINE,
              "shipment_id::hidden|po_id::hidden|po_no:Order|shipment_no:Shipment|transport_mode:Mode|carrier_name:Carrier|"
              "transport_doc_no:Transport document|container_no:Container|port_of_loading:Loading port|port_of_discharge:Discharge port|"
              "etd:ETD:date|eta:ETA:date|customs_entry_no:Customs entry|customs_status:Customs:status|shipment_status:Status:status|company_name:Company",
              "shipment_id", open_page=30056, open_item="P30056_SHIPMENT_ID", modal_open=True, crumb=(30050, "Purchase orders"),
              icon="fa-ship", sort="eta")
    nav("purchase-po", "Purchase orders", 50, 30050)
    nav("purchase-delivery", "Delivery schedule", 51, 30054)
    nav("purchase-shipments", "Import shipments", 52, 30057)


PRINTABLE = {"PURCHASE_REQUISITION", "PURCHASE_ORDER", "PURCHASE_RFQ", "PURCHASE_CONTRACT", "GOODS_RECEIPT", "SERVICE_ENTRY",
             "PURCHASE_RETURN", "PURCHASE_DEBIT_NOTE", "PURCHASE_CREDIT_NOTE", "SUPPLIER_INVOICE", "SUPPLIER_ADVANCE", "PAYMENT_REQUEST"}


def print_type(doc_type):
    """Document type passed to the print page; receipts and notes are refined from the record by AFD_PUR_PRINT."""
    if not doc_type:
        return None
    if doc_type.startswith("case "):
        return "GOODS_RECEIPT" if "GOODS_RECEIPT" in doc_type else "PURCHASE_DEBIT_NOTE" if "_NOTE" in doc_type else None
    return doc_type if doc_type in PRINTABLE else None


def print_page():
    """One print page for every Purchase document, rendered by AFD_PUR_PRINT with the shared AFD_PRINT renderer
    and the company's active Configuration document template (built-in layout when none is active)."""
    P = "P30055"
    lang_lov = ("select distinct t.language_code d, t.language_code r from AFD_CFG_DOCUMENT_TEMPLATES t "
                "where t.status = 'ACTIVE' and t.template_type in (:P30055_DOC_TYPE, case :P30055_DOC_TYPE "
                "when 'GOODS_RECEIPT' then 'SERVICE_ENTRY' when 'PURCHASE_DEBIT_NOTE' then 'PURCHASE_CREDIT_NOTE' end) "
                "and t.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V) order by 1")
    page(30055, "Purchase document print", [
        A.region_static("buttons", "Buttons", 5, None, template="@/buttons-container", css="af-no-print"),
        plain_hidden(f"{P}_DOC_TYPE", 1, "buttons"),
        plain_hidden(f"{P}_DOC_ID", 2, "buttons"),
        A.item(f"{P}_LANG", "selectList", 3, "buttons", "Template language",
               appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#"},
               **sel(lang_lov, "Session language")),
        A.region_plsql("back", "Back", 6,
                       "declare u varchar2(4000) := AFD_PUR_UI.doc_url(:P30055_DOC_TYPE, :P30055_DOC_ID);\nbegin\n"
                       "  if u is null then return null; end if;\n"
                       "  return '<a class=\"t-Button t-Button--noUI af-no-print\" href=\"' || apex_escape.html_attribute(u) "
                       "|| '\">Back to document</a>';\nend;", css="af-no-print"),
        A.region_plsql("doc", "Document", 10, "return AFD_PUR_PRINT.page_html(:P30055_DOC_TYPE, :P30055_DOC_ID, :P30055_LANG);",
                       items_to_submit=f"{P}_LANG"),
        A.region_plsql("placeholders", "Template placeholders", 20,
                       "begin\n  return '<p>Use these placeholders in the header, body or footer of a template for this document type "
                       "(Configuration, Document templates). Values are escaped; HTML in a template is shown as text.</p>' "
                       "|| AFD_PUR_PRINT.placeholders_html(:P30055_DOC_TYPE, :P30055_DOC_ID);\n"
                       "exception when others then\n  if sqlcode in (-20100, -20000) then return null; end if;\n  raise;\nend;",
                       template="@/collapsible", css="af-no-print"),
        A.button("print", "PRINT", "Print", 10, "buttons", slot="next", hot=True, icon="fa-print", action="definedByDynamicAction"),
        c("dynamicAction", "print-page", name="Print").add(
            g("execution", sequence=10), g("when", event="click", selectionType="button", button="@print"),
            c("action", "print", action="executeJsCode").add(g("settings", jsCode=A.js("window.print();")),
                                                             g("execution", sequence=10, fireOnInit=False))),
        c("dynamicAction", "language", name="Template language").add(
            g("execution", sequence=20), g("when", event="change", selectionType="items", items=f"{P}_LANG"),
            c("action", "refresh", g("affectedElements", selectionType="region", region="@doc"),
              g("execution", sequence=10, fireOnInit=False), action="refresh"))],
        template="@/minimal-no-navigation")


# ----------------------------------------------------------------------------------------- contracts
def contracts():
    refresh = ("for c in (select company_id from AFD_PUR_MY_COMPANIES_V) loop\n"
               "  AFD_PUR.contract_refresh_expiry(c.company_id);\nend loop;")
    list_page(30060, "Contracts and blanket agreements", "Agreements with ceilings, releases, notice periods and expiry.",
              "select contract_id, contract_no, contract_type, title, supplier_name, start_date, end_date, days_to_expiry, currency_code, "
              "ceiling_amount, released_amount, consumed_pct, expiry_state, doc_status, " + CO + " from AFD_PUR_CONTRACTS_V x",
              "contract_id::hidden|contract_no:Number|contract_type:Type|title:Title|supplier_name:Supplier|start_date:Start:date|end_date:End:date|"
              "days_to_expiry:Days to expiry:num|currency_code:Currency|ceiling_amount:Ceiling:money|released_amount:Released:money|"
              "consumed_pct:Consumed %:num|expiry_state:Expiry:status|doc_status:Status:status|company_name:Company",
              "contract_id", open_page=30061, open_item="P30061_CONTRACT_ID", create_page=30061, create_label="New contract",
              icon="fa-handshake-o", sort="end_date",
              extra=[A.button("refresh-expiry", "REFRESH_EXPIRY", "Check expiry", 20, "report", slot="rightOfInteractiveReportSearchBar",
                              icon="fa-refresh", validate=False),
                     A.process_code("do-refresh", "Check expiry", 10, guarded(refresh), when_button="refresh-expiry",
                                    success="Contract expiry checked; expired contracts were marked and notice reminders raised.")])
    K = "P30061_CONTRACT_ID"
    S = "P30061_DOC_STATUS"

    def ctr_lines(P, K, S, ed):
        out = lines_region("Contract lines",
            "select l.contract_line_id, l.line_no, i.item_code, l.description, u.unit_code, l.agreed_price, l.max_qty, l.released_qty, "
            "l.max_qty - l.released_qty remaining_qty from AFD_PUR_CONTRACT_LINES l left join AFD_ITEMS i on i.item_id = l.item_id "
            "join AFD_CFG_UNITS u on u.unit_id = l.unit_id where l.contract_id = :KEY",
            "contract_line_id::hidden|line_no:Line:num|item_code:Item|description:Description|unit_code:Unit|agreed_price:Agreed price:money|"
            "max_qty:Maximum quantity:num|released_qty:Released:num|remaining_qty:Remaining:num",
            "contract_line_id", 30062, "contract_line_id", "contract_id", None, None)(P, K, S, ed)
        rel = ir("releases", "Release orders", 44,
                 f"select po_id, po_no, po_date, doc_status, total_amount, currency_code from AFD_PUR_ORDERS where contract_id = :{K}",
                 "po_id::hidden|po_no:Order|po_date:Date:date|doc_status:Status:status|total_amount:Total:money|currency_code:Currency",
                 "po_id", link=(30051, {"P30051_PO_ID": "\\#PO_ID#\\"}), pid=30061, no_data="No release orders yet.")
        rel.add(A.cond_expr(f":{K} is not null"))
        return out + [rel]

    doc_page(30061, "Contract", "AFD_PUR_CONTRACTS", "contract_id",
             ["company_id", ("contract_no", {"kind": "display", "label": "Number (automatic)"}), "contract_type", "supplier_id", "title",
              "start_date", "end_date", "currency_code", ("ceiling_amount", {"label": "Ceiling amount (empty = no ceiling)"}),
              ("released_amount", {"kind": "display", "label": "Released so far"}), "payment_term_id", "incoterm_code",
              ("notice_days", {"label": "Expiry notice (days)"}), "auto_renew"],
             "doc_status", ["DRAFT", "REJECTED"],
             actions=[("submit", "Submit for approval", f"AFD_PUR.contract_submit(:{K}, 'CTR_SUBMIT:' || :{K} || ':' || :P30061_REQUEST_KEY);",
                       f":{S} in ('DRAFT','REJECTED')", "Submit this contract for approval?", False),
                      ("release", "Create release order", f":P30061_NEW_ID := AFD_PUR.contract_release(:{K});", f":{S} = 'ACTIVE'",
                       "Create a draft order for the remaining contract quantities?", False, (30051, "P30051_PO_ID")),
                      ("terminate", "Terminate", f"AFD_PUR.contract_terminate(:{K}, :P30061_ACTION_NOTE);", f":{S} in ('ACTIVE','SUSPENDED')",
                       "Terminate this contract? No further releases are possible.", True)],
             lines=ctr_lines, doc_type="PURCHASE_CONTRACT", crumb=(30060, "Contracts and blanket agreements"), icon="fa-handshake-o",
             defaults={"contract_no": "'(automatic)'", "start_date": "to_char(sysdate, 'YYYY-MM-DD')",
                       "currency_code": "(select base_currency from AFD_PUR_MY_COMPANIES_V where company_id = :P30061_COMPANY_ID)"},
             desc="Releases are draft orders at the agreed prices; the ceiling and maximum quantities are enforced when orders are approved.")
    add_request_key(30061)
    modal_form(30062, "Contract line", "AFD_PUR_CONTRACT_LINES", "contract_line_id",
               ["line_no", "item_id", "description", "unit_id", "agreed_price", ("max_qty", {"label": "Maximum quantity (empty = no limit)"}),
                ("released_qty", {"kind": "display", "label": "Released"})],
               parent=("contract_id", "AFD_PUR_CONTRACTS", "contract_id"),
               defaults={"line_no": "(select nvl(max(line_no), 0) + 10 from AFD_PUR_CONTRACT_LINES where contract_id = :P30062_CONTRACT_ID)"},
               can_edit="AFD_PUR_UI.status_of('CONTRACT', :P30062_CONTRACT_ID) in ('DRAFT','REJECTED')",
               can_create="AFD_PUR_UI.status_of('CONTRACT', :P30062_CONTRACT_ID) in ('DRAFT','REJECTED')",
               delete=True)
    nav("purchase-contracts", "Contracts and blankets", 60, 30060)


# ----------------------------------------------------------------------------------------- receiving
def receiving():
    po_lov = ("select po_no || ' - ' || supplier_name || ' (' || to_char(po_date, 'YYYY-MM-DD') || ')' d, po_id r from AFD_PUR_PO_V "
              "where doc_status = 'ISSUED' and receipt_status <> 'FULL' order by po_id desc")
    action_modal(30069, "Receive against order", None, [],
                 [("PO_ID", "Issued purchase order", "select", True, sel(po_lov)),
                  ("RECEIPT_DATE", "Receipt date", "date", True, None),
                  ("DELIVERY_NOTE", "Supplier delivery note", "text", False, {"validation": {"valueRequired": False, "maxLength": 50}})],
                 [("receive", "Create receipt", ":P30069_NEW_ID := AFD_PUR_RCV.receipt_from_po(:P30069_PO_ID, "
                   "to_date(:P30069_RECEIPT_DATE, 'YYYY-MM-DD'), :P30069_DELIVERY_NOTE);", None, None, True)],
                 init="if :P30069_RECEIPT_DATE is null then :P30069_RECEIPT_DATE := to_char(sysdate, 'YYYY-MM-DD'); end if;",
                 goto=(30071, "P30071_RECEIPT_ID"))
    list_page(30070, "Receipts", "Goods receipts and service entry sheets. Stock is not updated here: posted receipts wait for Inventory.",
              "select receipt_id, receipt_no, receipt_type, receipt_date, po_no, supplier_name, warehouse_name, delivery_note_no, total_qty, "
              "inspection_status, doc_status, " + CO + " from AFD_PUR_RECEIPTS_V x",
              "receipt_id::hidden|receipt_no:Number|receipt_type:Type|receipt_date:Date:date|po_no:Order|supplier_name:Supplier|"
              "warehouse_name:Warehouse|delivery_note_no:Delivery note|total_qty:Quantity:num|inspection_status:Inspection:status|"
              "doc_status:Status:status|company_name:Company",
              "receipt_id", open_page=30071, open_item="P30071_RECEIPT_ID", create_page=30069, create_label="Receive against order",
              icon="fa-truck", sort="receipt_id")
    K = "P30071_RECEIPT_ID"
    S = "P30071_DOC_STATUS"

    def rcv_lines(P, K, S, ed):
        out = lines_region("Receipt lines",
            "select rl.receipt_line_id, pl.line_no, pl.description, pl.quantity ordered_qty, u.unit_code, rl.received_qty, rl.accepted_qty, "
            "rl.rejected_qty, rl.returned_qty, rl.invoiced_qty, (select location_code from AFD_STORAGE_LOCATIONS x where x.location_id = rl.location_id) location_code, "
            "rl.lot_no, rl.inspection_required, rl.line_status from AFD_PUR_RECEIPT_LINES rl join AFD_PUR_ORDER_LINES pl on pl.po_line_id = rl.po_line_id "
            "join AFD_CFG_UNITS u on u.unit_id = pl.unit_id where rl.receipt_id = :KEY",
            "receipt_line_id::hidden|line_no:Order line:num|description:Description|ordered_qty:Ordered:num|unit_code:Unit|received_qty:Received:num|"
            "accepted_qty:Accepted:num|rejected_qty:Rejected:num|returned_qty:Returned:num|invoiced_qty:Invoiced:num|location_code:Location|"
            "lot_no:Lot|inspection_required:Inspection|line_status:Status:status",
            "receipt_line_id", 30072, "receipt_line_id", "receipt_id", None, None, can_add="1 = 0")(P, K, S, ed)
        insp = ir("inspections", "Inspections", 44,
                  "select x.inspection_id, x.inspection_no, pl.line_no, x.inspected_qty, x.accepted_qty, x.rejected_qty, x.rejection_reason, "
                  "x.disposition, x.inspector, x.inspected_at, x.doc_status from AFD_PUR_INSPECTIONS x "
                  "join AFD_PUR_RECEIPT_LINES rl on rl.receipt_line_id = x.receipt_line_id join AFD_PUR_ORDER_LINES pl on pl.po_line_id = rl.po_line_id "
                  f"where rl.receipt_id = :{K}",
                  "inspection_id::hidden|inspection_no:Inspection|line_no:Order line:num|inspected_qty:Inspected:num|accepted_qty:Accepted:num|"
                  "rejected_qty:Rejected:num|rejection_reason:Reason|disposition:Disposition:status|inspector:Inspector|inspected_at:When|"
                  "doc_status:Status:status", "inspection_id", pid=30071, no_data="No inspections recorded.")
        insp.add(A.cond_expr(f":{K} is not null"))
        lcs = ir("landed", "Landed costs", 46,
                 f"select landed_cost_id, lc_no, charge_type, currency_code, amount, amount_base, allocation_basis, doc_status from AFD_PUR_LANDED_COSTS where receipt_id = :{K}",
                 "landed_cost_id::hidden|lc_no:Number|charge_type:Charge:status|currency_code:Currency|amount:Amount:money|amount_base:Amount (base):money|"
                 "allocation_basis:Basis|doc_status:Status:status", "landed_cost_id",
                 link=(30079, {"P30079_LANDED_COST_ID": "\\#LANDED_COST_ID#\\"}), pid=30071, no_data="No landed costs.")
        lcs.add(A.cond_expr(f":{K} is not null"))
        return out + [insp, lcs]

    summary_rcv = ("declare l clob;\nbegin\n  for r in (select * from AFD_PUR_RECEIPTS_V where receipt_id = :P30071_RECEIPT_ID) loop\n"
                   "    l := '<div class=\"af-doc-summary\"><div><span>Purchase order</span><strong><a href=\"' || "
                   "apex_escape.html_attribute(AFD_PUR_UI.doc_url('PURCHASE_ORDER', r.po_id)) || '\">' || apex_escape.html(r.po_no) || '</a></strong></div>'"
                   " || '<div><span>Supplier</span><strong>' || apex_escape.html(r.supplier_name) || '</strong></div>'"
                   " || '<div><span>Type</span><strong>' || apex_escape.html(initcap(r.receipt_type)) || '</strong></div>'"
                   " || '<div><span>Status</span><strong>' || AFD_PUR_UI.status_badge(r.doc_status) || '</strong></div></div>';\n"
                   "  end loop;\n  return l;\nend;")
    doc_page(30071, "Receipt", "AFD_PUR_RECEIPTS", "receipt_id",
             [("company_id", {"kind": "hidden"}), ("po_id", {"kind": "hidden"}), ("supplier_id", {"kind": "hidden"}),
              ("receipt_no", {"kind": "display", "label": "Number"}), ("receipt_type", {"kind": "display", "label": "Type"}),
              "receipt_date", "warehouse_id", "delivery_note_no", "shipment_id", "branch_id",
              ("inspection_status", {"kind": "display", "label": "Inspection"}), "remarks"],
             "doc_status", ["DRAFT"],
             actions=[("post", "Post receipt", f"AFD_PUR_RCV.receipt_post(:{K}, null, 'GRN_POST:' || :{K} || ':' || :P30071_REQUEST_KEY);",
                       f":{S} = 'DRAFT'", "Post this receipt? Quantities update the order and lines needing inspection go to the queue.", False),
                      ("cancel", "Cancel receipt", f"AFD_PUR_RCV.receipt_cancel(:{K}, :P30071_ACTION_NOTE);", f":{S} in ('DRAFT','POSTED')",
                       "Cancel this receipt? Posted quantities are reversed if nothing was invoiced or returned.", True)],
             lines=rcv_lines, doc_type="case :P30071_RECEIPT_TYPE when 'SERVICE' then 'SERVICE_ENTRY' else 'GOODS_RECEIPT' end", crumb=(30070, "Receipts"), icon="fa-truck", allow_create=False, summary=summary_rcv,
             extra=[link_button("make-return", "Create return", 80, "actions", 30068, items={"P30068_RECEIPT_ID": f"&{K}."}, icon="fa-undo",
                                condition=A.cond_expr(f":{K} is not null and :{S} = 'POSTED'")),
                    link_button("add-landed", "Add landed cost", 81, "actions", 30079,
                                items={"P30079_RECEIPT_ID": f"&{K}.", "P30079_COMPANY_ID": "&P30071_COMPANY_ID."}, icon="fa-plus",
                                condition=A.cond_expr(f":{K} is not null and :{S} = 'POSTED'"))],
             desc="Adjust received quantities, locations and lots while the receipt is a draft. Posting updates the order; no stock is moved.")
    add_request_key(30071)
    loc_lov = LOVS["location_id"][0].replace(":{co}", "(select company_id from AFD_PUR_RECEIPTS where receipt_id = :P30072_RECEIPT_ID)")
    modal_form(30072, "Receipt line", "AFD_PUR_RECEIPT_LINES", "receipt_line_id",
               [("received_qty", {"label": "Received quantity"}), ("location_id", {"lov": (loc_lov, False)}), "lot_no", "inspection_required",
                ("accepted_qty", {"kind": "display", "label": "Accepted"}), ("rejected_qty", {"kind": "display", "label": "Rejected"}),
                ("line_status", {"kind": "display", "label": "Status"})],
               parent=("receipt_id", "AFD_PUR_RECEIPTS", "receipt_id"),
               can_edit="AFD_PUR_UI.status_of('RECEIPT', :P30072_RECEIPT_ID) = 'DRAFT'",
               can_create="1 = 0", delete=True,
               note="Received quantity cannot exceed the open order quantity plus the tolerance set for the company.")
    list_page(30073, "Inspection queue", "Posted receipt lines waiting for quality inspection.",
              "select receipt_line_id, receipt_no, receipt_date, po_no, supplier_name, line_no, item_name, received_qty, accepted_qty, rejected_qty, "
              "pending_qty, lot_no, " + CO + " from AFD_PUR_INSPECTION_QUEUE_V x",
              "receipt_line_id::hidden|receipt_no:Receipt|receipt_date:Date:date|po_no:Order|supplier_name:Supplier|line_no:Line:num|item_name:Item|"
              "received_qty:Received:num|accepted_qty:Accepted:num|rejected_qty:Rejected:num|pending_qty:Pending:num|lot_no:Lot|company_name:Company",
              "receipt_line_id", open_page=30074, open_item="P30074_RECEIPT_LINE_ID", modal_open=True, icon="fa-search", sort="receipt_date")
    action_modal(30074, "Record inspection",
                 "declare l varchar2(1000);\nbegin\n  select receipt_no || ' / line ' || line_no || ' - ' || item_name || ': ' || pending_qty || ' pending' into l\n"
                 "    from AFD_PUR_INSPECTION_QUEUE_V where receipt_line_id = :P30074_RECEIPT_LINE_ID;\n"
                 "  return '<p>' || apex_escape.html(l) || '</p>';\nexception when no_data_found then return '<p>This line is not waiting for inspection.</p>';\nend;",
                 ["RECEIPT_LINE_ID"],
                 [("ACCEPTED", "Accepted quantity", "number", True, None), ("REJECTED", "Rejected quantity", "number", True, None),
                  ("REASON", "Rejection reason", "textarea", False, None),
                  ("DISPOSITION", "Disposition of rejected goods", "select", False,
                   static_sel([("Return to supplier", "RETURN_TO_SUPPLIER"), ("Scrap", "SCRAP"), ("Rework", "REWORK"), ("Use as is", "USE_AS_IS")],
                              "- Select -"))],
                 [("inspect", "Record inspection", "AFD_PUR_RCV.inspect(:P30074_RECEIPT_LINE_ID, :P30074_ACCEPTED, :P30074_REJECTED, "
                   ":P30074_REASON, :P30074_DISPOSITION);", None, None, True)],
                 init="for q in (select pending_qty from AFD_PUR_INSPECTION_QUEUE_V where receipt_line_id = :P30074_RECEIPT_LINE_ID) loop\n"
                      "  if :P30074_ACCEPTED is null then :P30074_ACCEPTED := q.pending_qty; :P30074_REJECTED := 0; end if;\nend loop;")
    page(30075, "Rejected goods and returns", [
        head("Rejected goods and returns", "Rejected quantities awaiting return, and returns to suppliers.", None, "fa-undo"),
        ir("rejected", "Rejected goods", 10,
           "select receipt_line_id, receipt_id, receipt_no, po_no, supplier_name, item_name, rejected_qty, returned_qty, awaiting_return, "
           "disposition, rejection_reason, " + CO + " from AFD_PUR_REJECTED_GOODS_V x",
           "receipt_line_id::hidden|receipt_id::hidden|receipt_no:Receipt|po_no:Order|supplier_name:Supplier|item_name:Item|rejected_qty:Rejected:num|"
           "returned_qty:Returned:num|awaiting_return:Awaiting return:num|disposition:Disposition:status|rejection_reason:Reason|company_name:Company",
           "receipt_line_id", link=(30068, {"P30068_RECEIPT_ID": "\\#RECEIPT_ID#\\"}), pid=30075, no_data="No rejected goods."),
        ir("returns", "Returns", 20,
           "select t.return_id, t.return_no, t.return_date, s.legal_name supplier_name, o.po_no, t.reason, t.total_amount, t.doc_status, "
           "(select company_name from AFD_PUR_MY_COMPANIES_V m where m.company_id = t.company_id) company_name "
           "from AFD_PUR_RETURNS t join AFD_PUR_SUPPLIERS s on s.supplier_id = t.supplier_id join AFD_PUR_ORDERS o on o.po_id = t.po_id where t." + MINE,
           "return_id::hidden|return_no:Number|return_date:Date:date|supplier_name:Supplier|po_no:Order|reason:Reason|total_amount:Amount:money|"
           "doc_status:Status:status|company_name:Company",
           "return_id", link=(30076, {"P30076_RETURN_ID": "\\#RETURN_ID#\\"}), pid=30075, sort="return_id", no_data="No returns.")])
    rcpt_lov = ("select receipt_no || ' - ' || supplier_name || ' (' || po_no || ')' d, receipt_id r from AFD_PUR_RECEIPTS_V "
                "where doc_status = 'POSTED' order by receipt_id desc")
    action_modal(30068, "Create return", None, [],
                 [("RECEIPT_ID", "Posted receipt", "select", True, sel(rcpt_lov)), ("REASON", "Reason for the return", "textarea", True, None)],
                 [("create-return", "Create return", ":P30068_NEW_ID := AFD_PUR_RCV.return_from_receipt(:P30068_RECEIPT_ID, :P30068_REASON);",
                   None, None, True)],
                 goto=(30076, "P30076_RETURN_ID"))
    K = "P30076_RETURN_ID"
    S = "P30076_DOC_STATUS"
    ret_lines = lines_region("Return lines",
        "select x.return_line_id, pl.line_no, pl.description, x.quantity, x.unit_price, x.line_amount from AFD_PUR_RETURN_LINES x "
        "join AFD_PUR_RECEIPT_LINES rl on rl.receipt_line_id = x.receipt_line_id join AFD_PUR_ORDER_LINES pl on pl.po_line_id = rl.po_line_id "
        "where x.return_id = :KEY",
        "return_line_id::hidden|line_no:Order line:num|description:Description|quantity:Quantity:num|unit_price:Unit price:money|line_amount:Amount:money",
        "return_line_id", 30077, "return_line_id", "return_id", None, None, add_label="Return a line")
    doc_page(30076, "Purchase return", "AFD_PUR_RETURNS", "return_id",
             [("company_id", {"kind": "hidden"}), ("return_no", {"kind": "display", "label": "Number"}), "return_date", "reason",
              ("total_amount", {"kind": "display", "label": "Amount"})],
             "doc_status", ["DRAFT"],
             actions=[("post", "Post return", f"AFD_PUR_RCV.return_post(:{K}, 'RET_POST:' || :{K} || ':' || :P30076_REQUEST_KEY);", f":{S} = 'DRAFT'",
                       "Post this return? Order quantities are reduced and an Inventory event is queued.", False),
                      ("debit-note", "Create debit note", f":P30076_NEW_ID := AFD_PUR_AP.debit_note_from_return(:{K});",
                       f":{S} = 'POSTED' and AFD_PUR_UI.status_of('RETURN_NOTE', :{K}) = 'N'",
                       "Create a debit note to the supplier for this return?", False, (30086, "P30086_NOTE_ID")),
                      ("cancel", "Cancel return", f"AFD_PUR_RCV.return_cancel(:{K}, :P30076_ACTION_NOTE);", f":{S} in ('DRAFT','POSTED')",
                       "Cancel this return?", True)],
             lines=ret_lines, doc_type="PURCHASE_RETURN", crumb=(30075, "Rejected goods and returns"), icon="fa-undo", allow_create=False,
             desc="Rejected quantities are proposed automatically. Accepted goods can also be returned up to what remains on the receipt.")
    add_request_key(30076)
    rl_lov = ("select pl.line_no || ' - ' || pl.description || ' (received ' || rl.received_qty || ', rejected ' || rl.rejected_qty || ')' d, "
              "rl.receipt_line_id r from AFD_PUR_RETURNS t join AFD_PUR_RECEIPT_LINES rl on rl.receipt_id = t.receipt_id "
              "join AFD_PUR_ORDER_LINES pl on pl.po_line_id = rl.po_line_id where t.return_id = :P30077_RETURN_ID order by pl.line_no")
    action_modal(30077, "Return quantity", None, ["RETURN_ID", "RETURN_LINE_ID"],
                 [("RECEIPT_LINE_ID", "Receipt line", "select", True, sel(rl_lov)), ("QTY", "Quantity to return", "number", True, None)],
                 [("save", "Save", "AFD_PUR_RCV.return_line(:P30077_RETURN_ID, :P30077_RECEIPT_LINE_ID, :P30077_QTY);",
                   "AFD_PUR_UI.status_of('RETURN', :P30077_RETURN_ID) = 'DRAFT'", None, True)],
                 init="for x in (select receipt_line_id, quantity from AFD_PUR_RETURN_LINES where return_line_id = :P30077_RETURN_LINE_ID) loop\n"
                      "  :P30077_RECEIPT_LINE_ID := x.receipt_line_id; :P30077_QTY := x.quantity;\nend loop;")
    # Landed costs.
    list_page(30078, "Landed costs", "Freight, insurance, duty and other charges allocated to posted receipts.",
              "select x.landed_cost_id, x.lc_no, r.receipt_no, x.charge_type, x.currency_code, x.amount, x.amount_base, x.allocation_basis, "
              "x.reference_no, x.doc_status, (select legal_name from AFD_PUR_SUPPLIERS s where s.supplier_id = x.service_supplier_id) service_supplier, "
              + CO + " from AFD_PUR_LANDED_COSTS x join AFD_PUR_RECEIPTS r on r.receipt_id = x.receipt_id where x." + MINE,
              "landed_cost_id::hidden|lc_no:Number|receipt_no:Receipt|charge_type:Charge:status|currency_code:Currency|amount:Amount:money|"
              "amount_base:Amount (base):money|allocation_basis:Basis|reference_no:Reference|doc_status:Status:status|service_supplier:Service supplier|"
              "company_name:Company",
              "landed_cost_id", open_page=30079, open_item="P30079_LANDED_COST_ID", create_page=30079, create_label="New landed cost",
              icon="fa-ship", sort="landed_cost_id")
    K = "P30079_LANDED_COST_ID"
    S = "P30079_DOC_STATUS"
    alloc = lines_region("Allocation",
        "select a.allocation_id, pl.line_no, pl.description, a.basis_value, a.allocated_base from AFD_PUR_LC_ALLOCATIONS a "
        "join AFD_PUR_RECEIPT_LINES rl on rl.receipt_line_id = a.receipt_line_id join AFD_PUR_ORDER_LINES pl on pl.po_line_id = rl.po_line_id "
        "where a.landed_cost_id = :KEY",
        "allocation_id::hidden|line_no:Order line:num|description:Description|basis_value:Basis value:num|allocated_base:Allocated (base):money",
        "allocation_id", 30079, "allocation_id", "landed_cost_id", None, None, can_add="1 = 0", no_link=True)
    lc_rcpt = ("select receipt_no || ' - ' || supplier_name d, receipt_id r from AFD_PUR_RECEIPTS_V where company_id = :{co} "
               "and doc_status = 'POSTED' and receipt_type = 'GOODS' order by receipt_id desc")
    doc_page(30079, "Landed cost", "AFD_PUR_LANDED_COSTS", "landed_cost_id",
             ["company_id", ("lc_no", {"kind": "display", "label": "Number (automatic)"}), ("receipt_id", {"lov": (lc_rcpt, True)}),
              "charge_type", "service_supplier_id", "currency_code", "amount", "allocation_basis", "reference_no",
              ("exchange_rate", {"kind": "display", "label": "Exchange rate"}), ("amount_base", {"kind": "display", "label": "Amount in base currency"})],
             "doc_status", ["DRAFT"],
             actions=[("allocate", "Allocate", f"AFD_PUR_RCV.landed_cost_allocate(:{K});", f":{S} = 'DRAFT'",
                       "Allocate this charge across the receipt lines? An Inventory valuation event is queued.", False),
                      ("cancel", "Cancel", f"AFD_PUR_RCV.landed_cost_cancel(:{K}, :P30079_ACTION_NOTE);", f":{S} in ('DRAFT','ALLOCATED')",
                       "Cancel this landed cost?", True)],
             lines=alloc, doc_type="LANDED_COST", crumb=(30078, "Landed costs"), icon="fa-ship",
             defaults={"lc_no": "'(automatic)'", "allocation_basis": "'VALUE'",
                       "currency_code": "(select base_currency from AFD_PUR_MY_COMPANIES_V where company_id = :P30079_COMPANY_ID)"},
             desc="Charges are converted to the base currency at allocation and spread by value or quantity. Inventory valuation is queued, not posted.")
    nav("purchase-receive", "Receive against order", 69, 30069)
    nav("purchase-receipts", "Receipts", 70, 30070)
    nav("purchase-inspection", "Inspection queue", 71, 30073)
    nav("purchase-returns", "Rejected goods and returns", 72, 30075)
    nav("purchase-landed", "Landed costs", 73, 30078)


# ----------------------------------------------------------------------------------------- payables
def payables():
    list_page(30080, "Supplier invoices", "Invoices with two, three or four-way matching. Approved invoices wait for Finance; nothing is paid here.",
              "select invoice_id, invoice_no, supplier_invoice_no, supplier_name, po_no, invoice_date, due_date, currency_code, total_amount, "
              "supplier_total, advance_applied, net_payable, match_type, match_status, open_exceptions, doc_status, " + CO + " from AFD_PUR_INVOICES_V x",
              "invoice_id::hidden|invoice_no:Number|supplier_invoice_no:Supplier invoice|supplier_name:Supplier|po_no:Order|invoice_date:Date:date|"
              "due_date:Due:date|currency_code:Currency|total_amount:Total:money|supplier_total:Supplier total:money|advance_applied:Advance applied:money|"
              "net_payable:Net payable:money|match_type:Match:status|match_status:Match status:status|open_exceptions:Open exceptions:num|"
              "doc_status:Status:status|company_name:Company",
              "invoice_id", open_page=30081, open_item="P30081_INVOICE_ID", create_page=30092, create_label="Register invoice",
              icon="fa-file-o", sort="invoice_id",
              default=["invoice_no", "supplier_invoice_no", "supplier_name", "po_no", "invoice_date", "currency_code", "total_amount",
                       "match_type", "match_status", "open_exceptions", "doc_status", "company_name"])
    P = "P30092"
    sup = LOVS["supplier_id"][0].replace("{co}", f"{P}_COMPANY_ID")
    pos = ("select po_no || ' (' || currency_code || ' ' || to_char(total_amount, 'FM999G999G990D00') || ')' d, po_id r from AFD_PUR_ORDERS "
           f"where company_id = :{P}_COMPANY_ID and supplier_id = :{P}_SUPPLIER_ID and doc_status in ('ISSUED','CLOSED') order by po_id desc")
    cascade_co = {"cascadingLov": {"parentItems": f"{P}_COMPANY_ID", "itemsToSubmit": f"{P}_COMPANY_ID", "parentRequired": True}}
    action_modal(30092, "Register supplier invoice", None, [],
                 [("COMPANY_ID", "Company", "select", True, sel(MY_COMPANIES)),
                  ("SUPPLIER_ID", "Supplier", "select", True, dict(sel(sup), **cascade_co)),
                  ("PO_ID", "Purchase order (empty for a non-order invoice)", "select", False,
                   dict(sel(pos, "- No order -"), cascadingLov={"parentItems": f"{P}_COMPANY_ID,{P}_SUPPLIER_ID",
                                                                "itemsToSubmit": f"{P}_COMPANY_ID,{P}_SUPPLIER_ID", "parentRequired": True})),
                  ("SUPPLIER_INVOICE_NO", "Supplier invoice number", "text", True, {"validation": {"valueRequired": True, "maxLength": 50}}),
                  ("INVOICE_DATE", "Invoice date", "date", True, None),
                  ("CURRENCY", "Currency", "select", True, sel(LOVS["currency_code"][0])),
                  ("SUPPLIER_TOTAL", "Invoice total stated by the supplier", "number", True, None),
                  ("MATCH_TYPE", "Matching", "select", False,
                   static_sel([("Two-way (order)", "TWO_WAY"), ("Three-way (order and receipt)", "THREE_WAY"),
                               ("Four-way (order, receipt and inspection)", "FOUR_WAY")], "Company default"))],
                 [("register", "Register invoice", f":{P}_NEW_ID := AFD_PUR_AP.invoice_create(:{P}_COMPANY_ID, :{P}_SUPPLIER_ID, "
                   f":{P}_SUPPLIER_INVOICE_NO, to_date(:{P}_INVOICE_DATE, 'YYYY-MM-DD'), :{P}_CURRENCY, :{P}_SUPPLIER_TOTAL, :{P}_PO_ID, :{P}_MATCH_TYPE);\n"
                   f"if :{P}_PO_ID is not null then AFD_PUR_AP.invoice_lines_from_po(:{P}_NEW_ID); end if;", None, None, True)],
                 init=f"if :{P}_COMPANY_ID is null then select min(company_id) into :{P}_COMPANY_ID from AFD_PUR_MY_COMPANIES_V; end if;\n"
                      f"if :{P}_INVOICE_DATE is null then :{P}_INVOICE_DATE := to_char(sysdate, 'YYYY-MM-DD'); end if;\n"
                      f"if :{P}_CURRENCY is null then select max(base_currency) into :{P}_CURRENCY from AFD_PUR_MY_COMPANIES_V where company_id = :{P}_COMPANY_ID; end if;",
                 goto=(30081, "P30081_INVOICE_ID"),
                 extra=[set_on_change("supplier-currency", f"{P}_SUPPLIER_ID", f"{P}_CURRENCY",
                                      "select currency_code from AFD_PUR_SUPPLIERS where supplier_id = :P30092_SUPPLIER_ID "
                                      "and company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)", f"{P}_SUPPLIER_ID"),
                        set_on_change("order-currency", f"{P}_PO_ID", f"{P}_CURRENCY",
                                      "select currency_code from AFD_PUR_ORDERS where po_id = :P30092_PO_ID "
                                      "and company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)", f"{P}_PO_ID")])
    K = "P30081_INVOICE_ID"
    S = "P30081_DOC_STATUS"
    open_inv = f":{S} in ('DRAFT','EXCEPTION','MATCHED')"

    def inv_lines(P, K, S, ed):
        out = lines_region("Invoice lines",
            "select l.invoice_line_id, l.line_no, pl.line_no po_line, l.description, l.quantity, l.unit_price, t.tax_code, l.tax_rate, l.line_net, "
            "l.match_status from AFD_PUR_INVOICE_LINES l left join AFD_PUR_ORDER_LINES pl on pl.po_line_id = l.po_line_id "
            "left join AFD_CFG_TAX_CODES t on t.tax_id = l.tax_id where l.invoice_id = :KEY",
            "invoice_line_id::hidden|line_no:Line:num|po_line:Order line:num|description:Description|quantity:Quantity:num|unit_price:Unit price:money|"
            "tax_code:Tax|tax_rate:Tax %:num|line_net:Net amount:money|match_status:Match:status",
            "invoice_line_id", 30082, "invoice_line_id", "invoice_id", None, None)(P, K, S, ed)
        exc = ir("exceptions", "Matching exceptions", 42,
                 f"select exception_id, line_no, exception_label, expected_value, actual_value, variance, exc_status, resolved_by, resolution_note "
                 f"from AFD_PUR_EXCEPTIONS_V where invoice_id = :{K}",
                 "exception_id::hidden|line_no:Line:num|exception_label:Exception|expected_value:Expected:num|actual_value:Actual:num|variance:Variance:num|"
                 "exc_status:Status:status|resolved_by:Resolved by|resolution_note:Resolution",
                 "exception_id", link=(30084, {"P30084_EXCEPTION_ID": "\\#EXCEPTION_ID#\\"}), pid=30081, no_data="No matching exceptions.")
        exc.add(A.cond_expr(f":{K} is not null"))
        adv = ir("advances", "Advances applied", 44,
                 f"select x.application_id, a.advance_no, x.amount, x.app_status from AFD_PUR_ADVANCE_APPLICATIONS x "
                 f"join AFD_PUR_ADVANCES a on a.advance_id = x.advance_id where x.invoice_id = :{K}",
                 "application_id::hidden|advance_no:Advance|amount:Amount:money|app_status:Status:status", "application_id", pid=30081,
                 no_data="No advances applied.")
        adv.add(A.cond_expr(f":{K} is not null"))
        return out + [exc, adv, refresh_on_close("exceptions", "closed-exceptions", reload=True)]

    doc_page(30081, "Supplier invoice", "AFD_PUR_INVOICES", "invoice_id",
             [("company_id", {"kind": "hidden"}), ("supplier_id", {"kind": "hidden"}), ("po_id", {"kind": "hidden"}),
              ("invoice_no", {"kind": "display", "label": "Number"}), "supplier_invoice_no", "invoice_date", "due_date",
              ("currency_code", {"kind": "display", "label": "Currency"}), "supplier_total", "freight_amount", "match_type",
              ("match_status", {"kind": "display", "label": "Match status"}), ("subtotal", {"kind": "display"}),
              ("tax_amount", {"kind": "display", "label": "Tax"}), ("total_amount", {"kind": "display", "label": "Calculated total"}),
              ("advance_applied", {"kind": "display", "label": "Advance applied"}),
              ("total_amount_base", {"kind": "display", "label": "Total in base currency"}), "branch_id"],
             "doc_status", ["DRAFT", "EXCEPTION", "MATCHED", "ON_HOLD"],
             actions=[("load-lines", "Copy lines from order", f"AFD_PUR_AP.invoice_lines_from_po(:{K});",
                       f"{open_inv} and :P30081_PO_ID is not null", "Add the invoiceable order lines to this invoice?", False),
                      ("match", "Run matching", f"declare r varchar2(30);\nbegin\n  r := AFD_PUR_AP.invoice_match(:{K});\nend;", open_inv, None, False),
                      ("submit", "Submit for approval", f"AFD_PUR_AP.invoice_submit(:{K}, null, 'INV_SUBMIT:' || :{K} || ':' || :P30081_REQUEST_KEY);",
                       f":{S} = 'MATCHED'", "Submit this invoice for approval?", False),
                      ("hold", "Put on hold", f"AFD_PUR_AP.invoice_hold(:{K}, :P30081_ACTION_NOTE);", open_inv, None, True),
                      ("release-hold", "Release hold", f"AFD_PUR_AP.invoice_release_hold(:{K});", f":{S} = 'ON_HOLD'", None, False),
                      ("pay-request", "Request payment", f":P30081_NEW_ID := AFD_PUR_AP.payment_request_for_invoice(:{K});",
                       f":{S} in ('APPROVED','POSTING_PENDING')", "Create a payment request to Finance for the unpaid balance?", False,
                       (30090, "P30090_PAY_REQUEST_ID")),
                      ("cancel", "Cancel invoice", f"AFD_PUR_AP.invoice_cancel(:{K}, :P30081_ACTION_NOTE);",
                       f":{S} in ('DRAFT','EXCEPTION','MATCHED','ON_HOLD','REJECTED')", "Cancel this invoice?", True)],
             lines=inv_lines, doc_type="SUPPLIER_INVOICE", crumb=(30080, "Supplier invoices"), icon="fa-file-o", allow_create=False,
             summary="declare l clob;\nbegin\n  for i in (select * from AFD_PUR_INVOICES_V where invoice_id = :P30081_INVOICE_ID) loop\n"
                     "    l := '<div class=\"af-doc-summary\"><div><span>Supplier</span><strong>' || apex_escape.html(i.supplier_name) || '</strong></div>'"
                     " || '<div><span>Order</span><strong>' || case when i.po_id is not null then '<a href=\"' || "
                     "apex_escape.html_attribute(AFD_PUR_UI.doc_url('PURCHASE_ORDER', i.po_id)) || '\">' || apex_escape.html(i.po_no) || '</a>' else 'None' end || '</strong></div>'"
                     " || '<div><span>Net payable</span><strong>' || apex_escape.html(AFD_PUR_UI.money(i.net_payable, i.currency_code)) || '</strong></div>'"
                     " || '<div><span>Status</span><strong>' || AFD_PUR_UI.status_badge(i.doc_status) || '</strong></div></div>';\n"
                     "  end loop;\n  return l;\nend;",
             extra=[after_save(30081, f"AFD_PUR_AP.invoice_recalc(:{K});"),
                    link_button("apply-advance", "Apply advance", 82, "actions", 30089, items={"P30089_INVOICE_ID": f"&{K}."}, icon="fa-money",
                                condition=A.cond_expr(f":{K} is not null and {open_inv}"))],
             desc="Run matching after changing lines. Exceptions must be resolved or waived before submission. Approval queues a Finance posting event; no ledger entry is made.")
    add_request_key(30081)
    pol = ("select pl.line_no || ' - ' || pl.description || ' (' || pl.quantity || ' at ' || pl.unit_price || ')' d, pl.po_line_id r "
           "from AFD_PUR_ORDER_LINES pl join AFD_PUR_INVOICES i on i.po_id = pl.po_id where i.invoice_id = :P30082_INVOICE_ID order by pl.line_no")
    modal_form(30082, "Invoice line", "AFD_PUR_INVOICE_LINES", "invoice_line_id",
               ["line_no", ("po_line_id", {"label": "Order line", "lov": (pol, False)}), "description", "quantity", "unit_price", "tax_id",
                ("line_net", {"kind": "display", "label": "Net amount"}), ("match_status", {"kind": "display", "label": "Match"})],
               parent=("invoice_id", "AFD_PUR_INVOICES", "invoice_id"),
               defaults={"line_no": "(select nvl(max(line_no), 0) + 10 from AFD_PUR_INVOICE_LINES where invoice_id = :P30082_INVOICE_ID)"},
               after="AFD_PUR_AP.invoice_recalc(:P30082_INVOICE_ID);",
               can_edit="AFD_PUR_UI.status_of('INVOICE', :P30082_INVOICE_ID) in ('DRAFT','EXCEPTION','MATCHED')",
               can_create="AFD_PUR_UI.status_of('INVOICE', :P30082_INVOICE_ID) in ('DRAFT','EXCEPTION','MATCHED')",
               delete=True, note="Changing a line resets matching; run matching again on the invoice.")
    list_page(30083, "Invoice exceptions", "Matching exceptions across your companies. Quantity exceptions can be waived only by a Purchase administrator.",
              "select exception_id, invoice_id, invoice_no, supplier_invoice_no, supplier_name, match_type, line_no, exception_label, expected_value, "
              "actual_value, variance, exc_status, created_at, resolved_by, resolution_note from AFD_PUR_EXCEPTIONS_V",
              "exception_id::hidden|invoice_id::hidden|invoice_no:Invoice|supplier_invoice_no:Supplier invoice|supplier_name:Supplier|match_type:Match:status|"
              "line_no:Line:num|exception_label:Exception|expected_value:Expected:num|actual_value:Actual:num|variance:Variance:num|"
              "exc_status:Status:status|created_at:Raised|resolved_by:Resolved by|resolution_note:Resolution",
              "exception_id", open_page=30084, open_item="P30084_EXCEPTION_ID", modal_open=True, icon="fa-exclamation-triangle",
              crumb=(30080, "Supplier invoices"), sort="exception_id")
    action_modal(30084, "Resolve exception",
                 "declare l clob;\nbegin\n  for e in (select * from AFD_PUR_EXCEPTIONS_V where exception_id = :P30084_EXCEPTION_ID) loop\n"
                 "    l := '<div class=\"af-doc-summary\"><div><span>Invoice</span><strong><a href=\"' || apex_escape.html_attribute(AFD_PUR_UI.doc_url('SUPPLIER_INVOICE', e.invoice_id)) "
                 "|| '\" target=\"_top\">' || apex_escape.html(e.invoice_no) || '</a></strong></div><div><span>Exception</span><strong>' || apex_escape.html(e.exception_label) || '</strong></div>'"
                 " || '<div><span>Expected / actual</span><strong>' || apex_escape.html(e.expected_value || ' / ' || e.actual_value) || '</strong></div>'"
                 " || '<div><span>Status</span><strong>' || AFD_PUR_UI.status_badge(e.exc_status) || '</strong></div></div>';\n  end loop;\n  return l;\nend;",
                 ["EXCEPTION_ID"],
                 [("NOTE", "Resolution note", "textarea", True, None)],
                 [("resolve", "Mark resolved", "AFD_PUR_AP.exception_resolve(:P30084_EXCEPTION_ID, 'RESOLVED', :P30084_NOTE);",
                   "AFD_PUR_UI.status_of('EXCEPTION', :P30084_EXCEPTION_ID) = 'OPEN'", None, True),
                  ("waive", "Waive", "AFD_PUR_AP.exception_resolve(:P30084_EXCEPTION_ID, 'WAIVED', :P30084_NOTE);",
                   "AFD_PUR_UI.status_of('EXCEPTION', :P30084_EXCEPTION_ID) = 'OPEN'",
                   "Waive this exception? The variance is accepted as is.", False)])
    # Debit and credit notes.
    list_page(30085, "Debit and credit notes", "Supplier debit notes (returns, claims) and credit notes against invoices.",
              "select n.note_id, n.note_no, n.note_type, s.legal_name supplier_name, n.note_date, n.currency_code, n.total_amount, n.reason, n.doc_status, "
              "(select invoice_no from AFD_PUR_INVOICES i where i.invoice_id = n.invoice_id) invoice_no, "
              "(select return_no from AFD_PUR_RETURNS t where t.return_id = n.return_id) return_no, "
              "(select company_name from AFD_PUR_MY_COMPANIES_V m where m.company_id = n.company_id) company_name "
              "from AFD_PUR_NOTES n join AFD_PUR_SUPPLIERS s on s.supplier_id = n.supplier_id where n." + MINE,
              "note_id::hidden|note_no:Number|note_type:Type:status|supplier_name:Supplier|note_date:Date:date|currency_code:Currency|"
              "total_amount:Total:money|reason:Reason|doc_status:Status:status|invoice_no:Invoice|return_no:Return|company_name:Company",
              "note_id", open_page=30086, open_item="P30086_NOTE_ID", create_page=30086, create_label="New note", icon="fa-exchange",
              crumb=(30080, "Supplier invoices"), sort="note_id")
    K = "P30086_NOTE_ID"
    S = "P30086_DOC_STATUS"
    inv_lov = ("select invoice_no || ' / ' || supplier_invoice_no d, invoice_id r from AFD_PUR_INVOICES where company_id = :{co} "
               "and doc_status in ('APPROVED','POSTING_PENDING') order by invoice_id desc")
    doc_page(30086, "Debit or credit note", "AFD_PUR_NOTES", "note_id",
             ["company_id", ("note_no", {"kind": "display", "label": "Number (automatic)"}), "note_type", "supplier_id",
              ("invoice_id", {"label": "Invoice", "lov": (inv_lov, True)}), "note_date", "currency_code", "reason", "net_amount", "tax_amount",
              ("total_amount", {"kind": "display", "label": "Total"})],
             "doc_status", ["DRAFT"],
             actions=[("submit", "Submit for approval", f"AFD_PUR_AP.note_submit(:{K});", f":{S} = 'DRAFT'", "Submit this note for approval?", False),
                      ("cancel", "Cancel note", f"AFD_PUR_AP.note_cancel(:{K}, :P30086_ACTION_NOTE);", f":{S} in ('DRAFT','SUBMITTED','REJECTED')",
                       "Cancel this note?", True)],
             doc_type="case :P30086_NOTE_TYPE when 'CREDIT' then 'PURCHASE_CREDIT_NOTE' else 'PURCHASE_DEBIT_NOTE' end",
             crumb=(30085, "Debit and credit notes"), icon="fa-exchange",
             defaults={"note_no": "'(automatic)'", "note_type": "'CREDIT'", "note_date": "to_char(sysdate, 'YYYY-MM-DD')", "tax_amount": "0",
                       "currency_code": "(select base_currency from AFD_PUR_MY_COMPANIES_V where company_id = :P30086_COMPANY_ID)"},
             desc="Approved notes queue a Finance posting event. A credit note cannot exceed the invoice it adjusts.")
    # Advances.
    page(30087, "Advances and payment requests", [
        head("Advances and payment requests", "Supplier advances and payment requests handed to Finance. This edition makes no payments.", None, "fa-money"),
        ir("advances", "Supplier advances", 10,
           "select a.advance_id, a.advance_no, s.legal_name supplier_name, (select po_no from AFD_PUR_ORDERS o where o.po_id = a.po_id) po_no, "
           "a.currency_code, a.amount, a.paid_amount, a.applied_amount, a.payment_ref, a.doc_status, "
           "(select company_name from AFD_PUR_MY_COMPANIES_V m where m.company_id = a.company_id) company_name "
           "from AFD_PUR_ADVANCES a join AFD_PUR_SUPPLIERS s on s.supplier_id = a.supplier_id where a." + MINE,
           "advance_id::hidden|advance_no:Number|supplier_name:Supplier|po_no:Order|currency_code:Currency|amount:Amount:money|paid_amount:Paid (Finance):money|"
           "applied_amount:Applied:money|payment_ref:Payment reference|doc_status:Status:status|company_name:Company",
           "advance_id", link=(30088, {"P30088_ADVANCE_ID": "\\#ADVANCE_ID#\\"}), pid=30087, sort="advance_id", no_data="No advances."),
        A.button("new-advance", "NEW_ADVANCE", "New advance", 10, "advances", slot="rightOfInteractiveReportSearchBar", hot=True, icon="fa-plus",
                 action="redirectThisApp", target={"page": 30088, "clearCache": "30088"}),
        ir("requests", "Payment requests", 20,
           "select p.pay_request_id, p.request_no, s.legal_name supplier_name, (select invoice_no from AFD_PUR_INVOICES i where i.invoice_id = p.invoice_id) invoice_no, "
           "(select advance_no from AFD_PUR_ADVANCES a where a.advance_id = p.advance_id) advance_no, p.currency_code, p.amount, p.requested_date, p.doc_status, "
           "(select company_name from AFD_PUR_MY_COMPANIES_V m where m.company_id = p.company_id) company_name "
           "from AFD_PUR_PAYMENT_REQUESTS p join AFD_PUR_SUPPLIERS s on s.supplier_id = p.supplier_id where p." + MINE,
           "pay_request_id::hidden|request_no:Number|supplier_name:Supplier|invoice_no:Invoice|advance_no:Advance|currency_code:Currency|amount:Amount:money|"
           "requested_date:Requested:date|doc_status:Status:status|company_name:Company",
           "pay_request_id", link=(30090, {"P30090_PAY_REQUEST_ID": "\\#PAY_REQUEST_ID#\\"}), pid=30087, sort="pay_request_id",
           no_data="No payment requests.")])
    K = "P30088_ADVANCE_ID"
    S = "P30088_DOC_STATUS"
    po_adv = ("select po_no || ' (' || currency_code || ' ' || to_char(total_amount, 'FM999G999G990D00') || ')' d, po_id r from AFD_PUR_ORDERS "
              "where company_id = :{co} and doc_status in ('APPROVED','ISSUED') order by po_id desc")
    doc_page(30088, "Supplier advance", "AFD_PUR_ADVANCES", "advance_id",
             ["company_id", ("advance_no", {"kind": "display", "label": "Number (automatic)"}), "supplier_id",
              ("po_id", {"label": "Purchase order", "lov": (po_adv, True)}), "currency_code", "amount", "reason",
              ("paid_amount", {"kind": "display", "label": "Paid (confirmed by Finance)"}), ("applied_amount", {"kind": "display", "label": "Applied to invoices"}),
              ("payment_ref", {"kind": "display", "label": "Finance payment reference"})],
             "doc_status", ["DRAFT"],
             actions=[("submit", "Submit for approval", f"AFD_PUR_AP.advance_submit(:{K});", f":{S} = 'DRAFT'",
                       "Submit this advance? The limit from the payment terms is checked.", False),
                      ("pay-request", "Request payment", f":P30088_NEW_ID := AFD_PUR_AP.payment_request_for_advance(:{K});", f":{S} = 'APPROVED'",
                       "Create a payment request to Finance for this advance?", False, (30090, "P30090_PAY_REQUEST_ID"))],
             doc_type="SUPPLIER_ADVANCE", crumb=(30087, "Advances and payment requests"), icon="fa-money",
             defaults={"advance_no": "'(automatic)'",
                       "currency_code": "(select base_currency from AFD_PUR_MY_COMPANIES_V where company_id = :P30088_COMPANY_ID)"},
             extra=[set_on_change("supplier-currency", "P30088_SUPPLIER_ID", "P30088_CURRENCY_CODE",
                                  "select currency_code from AFD_PUR_SUPPLIERS where supplier_id = :P30088_SUPPLIER_ID "
                                  "and company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)", "P30088_SUPPLIER_ID"),
                    link_button("confirm-paid", "Record Finance confirmation", 85, "actions", 30093, items={"P30093_ADVANCE_ID": f"&{K}."},
                                condition=A.cond_expr(f":{K} is not null and :{S} = 'PAYMENT_PENDING'"))],
             desc="Advances are requested from Finance. Purchase records the Finance payment reference only when Finance confirms it; no payment is made here.")
    adv_lov = ("select a.advance_no || ' - available ' || (a.paid_amount - a.applied_amount) || ' ' || a.currency_code d, a.advance_id r "
               "from AFD_PUR_ADVANCES a join AFD_PUR_INVOICES i on i.supplier_id = a.supplier_id and i.currency_code = a.currency_code "
               "where i.invoice_id = :P30089_INVOICE_ID and a.doc_status = 'PAID' and a.paid_amount > a.applied_amount order by 1")
    action_modal(30089, "Apply advance", None, ["INVOICE_ID"],
                 [("ADVANCE_ID", "Paid advance", "select", True, sel(adv_lov)), ("AMOUNT", "Amount to apply", "number", True, None)],
                 [("apply", "Apply", "AFD_PUR_AP.advance_apply(:P30089_INVOICE_ID, :P30089_ADVANCE_ID, :P30089_AMOUNT);", None, None, True)])
    K = "P30090_PAY_REQUEST_ID"
    S = "P30090_DOC_STATUS"
    doc_page(30090, "Payment request", "AFD_PUR_PAYMENT_REQUESTS", "pay_request_id",
             [("company_id", {"kind": "hidden"}), ("request_no", {"kind": "display", "label": "Number"}),
              ("supplier_id", {"kind": "hidden"}), ("currency_code", {"kind": "display", "label": "Currency"}),
              ("amount", {"kind": "display", "label": "Amount"}), "requested_date", "remarks"],
             "doc_status", ["DRAFT"],
             actions=[("submit", "Submit for approval", f"AFD_PUR_AP.payment_request_submit(:{K});", f":{S} = 'DRAFT'", None, False),
                      ("send", "Send to Finance", f"AFD_PUR_AP.payment_request_send(:{K});", f":{S} = 'APPROVED'",
                       "Send to Finance? An integration event is queued for the Finance module; no payment is made.", False),
                      ("cancel", "Cancel request", f"AFD_PUR_AP.payment_request_cancel(:{K}, :P30090_ACTION_NOTE);",
                       f":{S} in ('DRAFT','SUBMITTED','APPROVED','REJECTED')", "Cancel this payment request?", True)],
             doc_type="PAYMENT_REQUEST", crumb=(30087, "Advances and payment requests"), icon="fa-paper-plane-o", allow_create=False,
             summary="declare l clob;\nbegin\n  for p in (select p.*, s.legal_name from AFD_PUR_PAYMENT_REQUESTS p join AFD_PUR_SUPPLIERS s on s.supplier_id = p.supplier_id "
                     "where p.pay_request_id = :P30090_PAY_REQUEST_ID and p.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V)) loop\n"
                     "    l := '<div class=\"af-doc-summary\"><div><span>Supplier</span><strong>' || apex_escape.html(p.legal_name) || '</strong></div>'"
                     " || '<div><span>Amount</span><strong>' || apex_escape.html(AFD_PUR_UI.money(p.amount, p.currency_code)) || '</strong></div>'"
                     " || '<div><span>For</span><strong>' || case when p.invoice_id is not null then '<a href=\"' || "
                     "apex_escape.html_attribute(AFD_PUR_UI.doc_url('SUPPLIER_INVOICE', p.invoice_id)) || '\">Supplier invoice</a>' else '<a href=\"' || "
                     "apex_escape.html_attribute(AFD_PUR_UI.doc_url('SUPPLIER_ADVANCE', p.advance_id)) || '\">Supplier advance</a>' end || '</strong></div>'"
                     " || '<div><span>Status</span><strong>' || AFD_PUR_UI.status_badge(p.doc_status) || '</strong></div></div>';\n"
                     "  end loop;\n  return l;\nend;",
             desc="Payment requests are instructions for the future Finance module. Sending queues an integration event; settlement happens in Finance.")
    action_modal(30093, "Record Finance confirmation",
                 "return '<div class=\"af-callout af-callout--warning\"><div>Use this only to record a payment that Finance has confirmed outside this "
                 "application. No payment is made and no bank is contacted.</div></div>';",
                 ["ADVANCE_ID"],
                 [("AMOUNT", "Amount confirmed by Finance", "number", True, None),
                  ("REF", "Finance payment reference", "text", True, {"validation": {"valueRequired": True, "maxLength": 100}})],
                 [("confirm", "Record confirmation", "AFD_PUR_AP.advance_confirm_paid(:P30093_ADVANCE_ID, :P30093_AMOUNT, :P30093_REF);",
                   None, "Record this Finance confirmation?", True)])
    nav("purchase-invoices", "Supplier invoices", 80, 30080)
    nav("purchase-exceptions", "Invoice exceptions", 81, 30083)
    nav("purchase-notes", "Debit and credit notes", 82, 30085)
    nav("purchase-advances", "Advances and payment requests", 83, 30087)


# ----------------------------------------------------------------------------------------- setup
def master(list_pid, form_pid, title, table, pk, specs, sql, spec, desc, icon="fa-sliders", default=None, extra_form=(),
           note=None, delete=False, form_title=None, crumb=(30110, "Purchase setup")):
    """Company master: list page (IR, download) and a modal form for create and edit."""
    list_page(list_pid, title, desc, sql, spec, pk, open_page=form_pid, open_item=f"P{form_pid}_{pk.upper()}",
              create_page=form_pid, create_label="Add", crumb=crumb, icon=icon, default=default, modal_open=True)
    modal_form(form_pid, form_title or title.rstrip("s"), table, pk, specs, note=note, extra=extra_form, delete=delete)


def setup():
    cards = [(30111, "Items", "Goods, services and assets bought.", "fa-cube"),
             (30113, "Item categories", "Category tree with default accounts.", "fa-sitemap"),
             (30129, "Unit conversions", "Purchase to base unit factors.", "fa-exchange"),
             (30115, "Warehouses", "Receiving and ship-to sites.", "fa-building"),
             (30117, "Storage locations", "Bins and areas inside warehouses.", "fa-th"),
             (30119, "Cost centres", "Budget and spend owners.", "fa-bullseye"),
             (30121, "Projects", "Project cost objects.", "fa-flag"),
             (30123, "Payment terms", "Net days, discounts and advance limits.", "fa-calendar-check-o"),
             (30125, "Account references", "Account codes handed to Finance.", "fa-book"),
             (30127, "Purchasing organizations", "Buying units within a company.", "fa-users"),
             (30100, "Budgets", "Budget amounts, control mode and consumption.", "fa-pie-chart"),
             (30135, "Supplier price lists", "Agreed prices by supplier and item.", "fa-tags"),
             (30140, "Purchase settings", "Matching, tolerances and approval rules per company.", "fa-cogs"),
             (30131, "Purchase access", "Who can request, buy, approve, receive and pay.", "fa-key"),
             (30142, "AI assistant readiness", "Read-only tool catalog and call log. No AI service is connected.", "fa-magic")]
    grid = '<div class="af-cfg-grid">' + "".join(
        f'<a class="af-cfg-card" href="f?p=&APP_ID.:{p}:&SESSION."><span class="af-cfg-card__icon"><span class="fa {i}" aria-hidden="true"></span></span>'
        f'<span class="af-cfg-card__body"><strong>{esc(t)}</strong><span>{esc(d)}</span></span>'
        f'<span class="fa fa-angle-right af-cfg-card__go" aria-hidden="true"></span></a>' for p, t, d, i in cards) + "</div>"
    page(30110, "Purchase setup", [
        head("Purchase setup", "Company masters used by Purchase. Companies, currencies, units, taxes and banks are maintained in Configuration.",
             None, "fa-sliders"),
        A.region_static("cards", "Setup areas", 10, grid)])
    st = "status:Status:status|company_name:Company"
    master(30111, 30112, "Items", "AFD_ITEMS", "item_id",
           ["company_id", "item_code", "item_name", "item_type", "category_id", "base_unit_id", "purchase_unit_id", "default_tax_id",
            "tariff_code", "origin_country", "inspection_required", "lot_controlled", "status", "description"],
           "select x.item_id, x.item_code, x.item_name, x.item_type, c.category_name, u.unit_code, x.tariff_code, x.inspection_required, "
           "x.lot_controlled, x.status, " + CO + " from AFD_ITEMS x left join AFD_ITEM_CATEGORIES c on c.category_id = x.category_id "
           "join AFD_CFG_UNITS u on u.unit_id = x.base_unit_id where x." + MINE,
           "item_id::hidden|item_code:Code|item_name:Name|item_type:Type|category_name:Category|unit_code:Base unit|tariff_code:Tariff code|"
           "inspection_required:Inspection|lot_controlled:Lots|" + st,
           "Items bought by each company. Stock balances belong to Inventory and are not shown here.", "fa-cube", form_title="Item")
    master(30113, 30114, "Item categories", "AFD_ITEM_CATEGORIES", "category_id",
           ["company_id", "category_code", "category_name", "parent_category_id", "item_class", "expense_account_id", "inventory_account_id", "status"],
           "select x.category_id, x.category_code, x.category_name, x.item_class, (select category_name from AFD_ITEM_CATEGORIES p "
           "where p.category_id = x.parent_category_id) parent_name, x.status, " + CO + " from AFD_ITEM_CATEGORIES x where x." + MINE,
           "category_id::hidden|category_code:Code|category_name:Name|item_class:Class|parent_name:Parent|" + st,
           "Category tree with default expense and inventory accounts.", "fa-sitemap", form_title="Item category")
    master(30129, 30130, "Unit conversions", "AFD_ITEM_UOM_CONVERSIONS", "conversion_id",
           ["company_id", ("item_id", {"label": "Item (empty = all items)"}), "from_unit_id", "to_unit_id", "factor", "status"],
           "select x.conversion_id, (select item_name from AFD_ITEMS i where i.item_id = x.item_id) item_name, f.unit_code from_unit, "
           "t.unit_code to_unit, x.factor, x.status, " + CO + " from AFD_ITEM_UOM_CONVERSIONS x join AFD_CFG_UNITS f on f.unit_id = x.from_unit_id "
           "join AFD_CFG_UNITS t on t.unit_id = x.to_unit_id where x." + MINE,
           "conversion_id::hidden|item_name:Item|from_unit:From|to_unit:To|factor:Factor:num|" + st,
           "One from-unit equals factor to-units, for an item or for all items.", "fa-exchange", form_title="Unit conversion")
    master(30115, 30116, "Warehouses", "AFD_WAREHOUSES", "warehouse_id",
           ["company_id", "warehouse_code", "warehouse_name", "warehouse_type", "branch_id", "country_code", "city_name", "status"],
           "select x.warehouse_id, x.warehouse_code, x.warehouse_name, x.warehouse_type, x.country_code, x.city_name, x.status, " + CO +
           " from AFD_WAREHOUSES x where x." + MINE,
           "warehouse_id::hidden|warehouse_code:Code|warehouse_name:Name|warehouse_type:Type|country_code:Country|city_name:City|" + st,
           "Receiving and ship-to sites.", "fa-building", form_title="Warehouse")
    master(30117, 30118, "Storage locations", "AFD_STORAGE_LOCATIONS", "location_id",
           ["company_id", "warehouse_id", "location_code", "location_name", "status"],
           "select x.location_id, w.warehouse_code, x.location_code, x.location_name, x.status, " + CO +
           " from AFD_STORAGE_LOCATIONS x join AFD_WAREHOUSES w on w.warehouse_id = x.warehouse_id where x." + MINE,
           "location_id::hidden|warehouse_code:Warehouse|location_code:Code|location_name:Name|" + st,
           "Bins and areas inside warehouses, used on receipt lines.", "fa-th", form_title="Storage location")
    master(30119, 30120, "Cost centres", "AFD_COST_CENTERS", "cost_center_id",
           ["company_id", "cost_center_code", "cost_center_name", "department_id", "status"],
           "select x.cost_center_id, x.cost_center_code, x.cost_center_name, (select department_name from AFD_SAAS_DEPARTMENTS d "
           "where d.department_id = x.department_id) department_name, x.status, " + CO + " from AFD_COST_CENTERS x where x." + MINE,
           "cost_center_id::hidden|cost_center_code:Code|cost_center_name:Name|department_name:Department|" + st,
           "Budget and spend owners.", "fa-bullseye", form_title="Cost centre")
    master(30121, 30122, "Projects", "AFD_PROJECTS", "project_id",
           ["company_id", "project_code", "project_name", "start_date", "end_date", "status"],
           "select x.project_id, x.project_code, x.project_name, x.start_date, x.end_date, x.status, " + CO + " from AFD_PROJECTS x where x." + MINE,
           "project_id::hidden|project_code:Code|project_name:Name|start_date:Start:date|end_date:End:date|" + st,
           "Project cost objects for requisitions and orders.", "fa-flag", form_title="Project")
    master(30123, 30124, "Payment terms", "AFD_PAYMENT_TERMS", "term_id",
           ["company_id", "term_code", "term_name", "net_days", "discount_days", ("discount_pct", {"label": "Early payment discount %"}),
            ("advance_pct", {"label": "Advance allowed %"}), "status"],
           "select x.term_id, x.term_code, x.term_name, x.net_days, x.discount_days, x.discount_pct, x.advance_pct, x.status, " + CO +
           " from AFD_PAYMENT_TERMS x where x." + MINE,
           "term_id::hidden|term_code:Code|term_name:Name|net_days:Net days:num|discount_days:Discount days:num|discount_pct:Discount %:num|"
           "advance_pct:Advance %:num|" + st,
           "Due dates on invoices and the advance limit on orders.", "fa-calendar-check-o", form_title="Payment term")
    master(30125, 30126, "Account references", "AFD_ACCOUNT_REFS", "account_ref_id",
           ["company_id", "account_code", "account_name", "account_class", "status"],
           "select x.account_ref_id, x.account_code, x.account_name, x.account_class, x.status, " + CO + " from AFD_ACCOUNT_REFS x where x." + MINE,
           "account_ref_id::hidden|account_code:Code|account_name:Name|account_class:Class|" + st,
           "Account codes carried on Finance integration events. The chart of accounts itself belongs to Finance.", "fa-book",
           form_title="Account reference")
    master(30127, 30128, "Purchasing organizations", "AFD_PURCHASING_ORGS", "purchasing_org_id",
           ["company_id", "org_code", "org_name", "branch_id", "status"],
           "select x.purchasing_org_id, x.org_code, x.org_name, x.status, " + CO + " from AFD_PURCHASING_ORGS x where x." + MINE,
           "purchasing_org_id::hidden|org_code:Code|org_name:Name|" + st,
           "Buying units within a company.", "fa-users", form_title="Purchasing organization")
    master(30100, 30101, "Budgets", "AFD_BUDGETS", "budget_id",
           ["company_id", "fy_id", "budget_code", "cost_center_id", "project_id", "account_ref_id", "currency_code", "budget_amount",
            "control_mode", "status"],
           "select budget_id, budget_code, fy_code, cost_center_name, project_name, currency_code, budget_amount, reserved, committed, actual, "
           "available, control_mode, status, " + CO + " from AFD_PUR_BUDGET_V x",
           "budget_id::hidden|budget_code:Code|fy_code:Year|cost_center_name:Cost centre|project_name:Project|currency_code:Currency|"
           "budget_amount:Budget:money|reserved:Reserved:money|committed:Committed:money|actual:Actual:money|available:Available:money|"
           "control_mode:Control:status|" + st,
           "Requisitions reserve, orders commit and invoices consume budget. Hard control blocks overspend; advisory control warns.",
           "fa-pie-chart", form_title="Budget",
           note="One active budget per company, year and cost object. Amounts are in the budget currency.")
    master(30131, 30132, "Purchase access", "AFD_SEC_USER_ACCESS", "access_id",
           ["company_id", ("user_name", {"label": "User name (as used to sign in)"}), "capability", ("role_id", {"label": "Approval role"}), "status"],
           "select x.access_id, x.user_name, x.capability, (select role_name from AFD_SAAS_ROLES r where r.role_id = x.role_id) role_name, "
           "x.status, " + CO + " from AFD_SEC_USER_ACCESS x where x.module_code = 'PURCHASE' and x." + MINE,
           "access_id::hidden|user_name:User|capability:Capability:status|role_name:Approval role|" + st,
           "Capabilities per user and company. Only a Purchase administrator of the company can change them.", "fa-key",
           form_title="Purchase access",
           extra_form=[A.process_code("normalize", "Normalize user name", 5, ":P30132_USER_NAME := upper(trim(:P30132_USER_NAME));")],
           note="Approval roles decide which approval levels the user can act on. Changes are recorded in the audit trail.")
    # Price lists.
    list_page(30135, "Supplier price lists", "Agreed prices by supplier, item and quantity break; the best active price defaults on orders.",
              "select x.price_list_id, x.price_list_code, s.legal_name supplier_name, x.currency_code, x.valid_from, x.valid_to, x.pl_status, "
              "(select count(*) from AFD_PUR_PRICE_LIST_LINES l where l.price_list_id = x.price_list_id) lines, " + CO +
              " from AFD_PUR_PRICE_LISTS x join AFD_PUR_SUPPLIERS s on s.supplier_id = x.supplier_id where x." + MINE,
              "price_list_id::hidden|price_list_code:Code|supplier_name:Supplier|currency_code:Currency|valid_from:From:date|valid_to:To:date|"
              "pl_status:Status:status|lines:Lines:num|company_name:Company",
              "price_list_id", open_page=30136, open_item="P30136_PRICE_LIST_ID", create_page=30136, create_label="New price list",
              crumb=(30110, "Purchase setup"), icon="fa-tags")
    K = "P30136_PRICE_LIST_ID"
    pl_lines = lines_region("Prices",
        "select l.pl_line_id, i.item_code, i.item_name, u.unit_code, l.min_qty, l.unit_price, l.discount_pct, l.lead_time_days "
        "from AFD_PUR_PRICE_LIST_LINES l join AFD_ITEMS i on i.item_id = l.item_id join AFD_CFG_UNITS u on u.unit_id = l.unit_id "
        "where l.price_list_id = :KEY",
        "pl_line_id::hidden|item_code:Item|item_name:Name|unit_code:Unit|min_qty:Minimum quantity:num|unit_price:Unit price:money|"
        "discount_pct:Discount %:num|lead_time_days:Lead days:num",
        "pl_line_id", 30137, "pl_line_id", "price_list_id", None, None, add_label="Add price")
    doc_page(30136, "Supplier price list", "AFD_PUR_PRICE_LISTS", "price_list_id",
             ["company_id", "supplier_id", "price_list_code", "currency_code", "valid_from", "valid_to"],
             "pl_status", ["DRAFT"],
             actions=[("activate", "Activate", f"AFD_PUR.price_list_activate(:{K});", ":P30136_PL_STATUS = 'DRAFT'",
                       "Activate this price list? Overlapping active lists for the supplier expire.", False)],
             lines=pl_lines, crumb=(30135, "Supplier price lists"), icon="fa-tags",
             defaults={"valid_from": "to_char(sysdate, 'YYYY-MM-DD')",
                       "currency_code": "(select base_currency from AFD_PUR_MY_COMPANIES_V where company_id = :P30136_COMPANY_ID)"},
             desc="Prices change only while the list is a draft.")
    modal_form(30137, "Price", "AFD_PUR_PRICE_LIST_LINES", "pl_line_id",
               ["item_id", "unit_id", ("min_qty", {"label": "Minimum quantity"}), "unit_price", "discount_pct", "lead_time_days"],
               parent=("price_list_id", "AFD_PUR_PRICE_LISTS", "price_list_id"),
               can_edit="AFD_PUR_UI.status_of('PRICE_LIST', :P30137_PRICE_LIST_ID) = 'DRAFT'",
               can_create="AFD_PUR_UI.status_of('PRICE_LIST', :P30137_PRICE_LIST_ID) = 'DRAFT'", delete=True)
    # Settings: one row per company, created with defaults on first use.
    list_page(30140, "Purchase settings", "Matching, tolerances, budget control and approval behaviour for each company.",
              "select x.company_id, (select company_name from AFD_PUR_MY_COMPANIES_V m where m.company_id = x.company_id) company_name, "
              "x.base_currency, x.default_match_type, x.price_tolerance_pct, x.qty_tolerance_pct, x.amount_tolerance, x.over_receipt_pct, "
              "x.budget_check, x.require_quote_count, x.approval_fallback, x.self_approval, x.contract_expiry_days "
              "from AFD_PUR_SETTINGS x where x." + MINE,
              "company_id::hidden|company_name:Company|base_currency:Base currency|default_match_type:Matching:status|price_tolerance_pct:Price tolerance %:num|"
              "qty_tolerance_pct:Quantity tolerance %:num|amount_tolerance:Amount tolerance:num|over_receipt_pct:Over-receipt %:num|budget_check:Budget check|"
              "require_quote_count:Quotations required:num|approval_fallback:No approval rule:status|self_approval:Self approval|"
              "contract_expiry_days:Expiry notice days:num",
              "company_id", open_page=30141, open_item="P30141_COMPANY_ID", modal_open=True, crumb=(30110, "Purchase setup"), icon="fa-cogs",
              extra=[A.button("defaults", "DEFAULTS", "Create missing defaults", 20, "report", slot="rightOfInteractiveReportSearchBar",
                              icon="fa-plus", validate=False),
                     A.process_code("do-defaults", "Create missing defaults", 10,
                                    guarded("for c in (select company_id from AFD_PUR_MY_COMPANIES_V) loop\n  AFD_PUR.ensure_settings(c.company_id);\nend loop;"),
                                    when_button="defaults", success="Settings checked for every company.")])
    modal_form(30141, "Purchase settings", "AFD_PUR_SETTINGS", "company_id",
               [("base_currency", {"kind": "display"}), "default_match_type", ("price_tolerance_pct", {"label": "Price tolerance %"}),
                ("qty_tolerance_pct", {"label": "Quantity tolerance %"}), "amount_tolerance", ("over_receipt_pct", {"label": "Over-receipt allowed %"}),
                "budget_check", ("require_quote_count", {"label": "Quotations required before ordering"}),
                ("approval_fallback", {"label": "When no approval rule matches"}),
                ("self_approval", {"label": "Allow approving own documents (single-user evaluation only; ignored while another approver or administrator exists)"}), "contract_expiry_days"],
               can_create="1 = 0",
               note="Self approval applies only while nobody else holds approver or administrator access to the company; "
                    "as soon as a second approver exists it is ignored and segregation of duties is enforced.")
    ai_page()
    nav("purchase-setup", "Purchase setup", 90, 30110)


def ai_page():
    """AI assistant readiness: status, the read-only tool catalog, a preview runner and the call log (metadata only).
    No AI service is connected; the preview runs the same secure interface an assistant would use."""
    P = "P30142"
    catalog = ("declare l clob := '<table class=\"af-print-table\"><thead><tr><th>Tool</th><th>Description</th><th>Access</th>"
               "<th>Needs</th><th>Status</th></tr></thead><tbody>';\nbegin\n"
               "  for t in (select * from AFD_AI_TOOLS order by module_code, tool_code) loop\n"
               "    l := l || '<tr><td><strong>' || apex_escape.html(t.tool_name) || '</strong><br><code>' || apex_escape.html(t.tool_code) "
               "|| '</code></td><td>' || apex_escape.html(t.description) || '</td><td>' || apex_escape.html(initcap(t.access_mode)) "
               "|| '</td><td>' || apex_escape.html(initcap(replace(t.required_capability, '_', ' '))) || '</td><td>' "
               "|| AFD_PUR_UI.status_badge(t.status) || '</td></tr>';\n"
               "  end loop;\n  return l || '</tbody></table>';\nend;")
    status = ("return '<div class=\"af-callout af-callout--info\"><div><strong>Assistant status: '"
              " || apex_escape.html(initcap(replace(AFD_AI.assistant_status, '_', ' '))) || '.</strong> '"
              " || apex_escape.html(AFD_AI.assistant_status_text) || '</div></div>';")
    result = ("begin\n  if :P30142_RESULT is null then return '<p>Choose a tool and a company, then run a preview.</p>'; end if;\n"
              "  return '<pre class=\"af-json\">' || apex_escape.html(:P30142_RESULT) || '</pre>';\nend;")
    tool_lov = ("select tool_name || ' (' || tool_code || ')' d, tool_code r from AFD_AI_TOOLS where status = 'ENABLED' "
                "and access_mode = 'READ' order by module_code, tool_code")
    co_lov = "select company_name d, company_id r from AFD_PUR_MY_COMPANIES_V order by 1"
    log_sql = ("select l.call_id, l.called_at, l.called_by, l.tool_code, l.channel, l.outcome, l.result_rows, l.duration_ms, l.message, "
               "(select company_name from AFD_PUR_MY_COMPANIES_V m where m.company_id = l.company_id) company_name "
               "from AFD_AI_CALL_LOG l where l.company_id in (select company_id from AFD_PUR_MY_COMPANIES_V) "
               "or (l.company_id is null and l.called_by = :APP_USER)")
    fld = {"appearance": {"template": "@/optional-floating", "templateOptions": "#DEFAULT#"}}
    page(30142, "AI assistant readiness", [
        head("AI assistant readiness", "Read-only tools an assistant could use later, with company access checks and a call log. "
             "No AI service is connected and nothing is sent outside the database.", (30110, "Purchase setup"), "fa-magic"),
        A.region_plsql("status", "Status", 5, status),
        A.region_plsql("catalog", "Tool catalog", 10, catalog, template="@/standard"),
        A.region_static("preview", "Preview a tool call", 20, None, template="@/standard", css="af-form"),
        A.item(f"{P}_TOOL", "selectList", 10, "preview", "Tool", **fld, **sel(tool_lov),
               validation={"valueRequired": True}),
        A.item(f"{P}_COMPANY", "selectList", 20, "preview", "Company", **fld, **sel(co_lov),
               validation={"valueRequired": True}),
        A.item(f"{P}_ARGS", "textarea", 30, "preview", "Arguments (JSON object)",
               appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#", "height": 3},
               validation={"maxLength": 4000}, default={"type": "static", "staticValue": "{}"}),
        plain_hidden(f"{P}_RESULT", 40, "preview", protect=False),
        A.button("run", "RUN", "Run preview", 10, "preview", slot="next", hot=True, icon="fa-play"),
        A.process_code("do-run", "Run preview", 10,
                       ":P30142_RESULT := dbms_lob.substr(AFD_AI.invoke(:P30142_TOOL, to_number(:P30142_COMPANY), "
                       "nvl(:P30142_ARGS, '{}'), 'PREVIEW'), 30000, 1);",
                       when_button="run"),
        A.region_plsql("result", "Result", 30, result, template="@/standard"),
        ir("log", "Call log", 40, log_sql,
           "call_id::hidden|called_at:Called:ts|called_by:User|tool_code:Tool|channel:Channel|outcome:Outcome:status|"
           "result_rows:Rows:num|duration_ms:Milliseconds:num|message:Message|company_name:Company",
           "call_id", sort="called_at", pid=30142)])


# ----------------------------------------------------------------------------------------- reports
def reports():
    page(30200, "Reports and analytics", [
        head("Reports and analytics", "Spend in base currency by supplier, item, category and month. Use Actions to group, chart, pivot or download.",
             None, "fa-bar-chart"),
        A.region_static("links", "More reports", 5,
                        '<p class="af-links">'
                        '<a href="f?p=&APP_ID.:30201:&SESSION.">Supplier scorecards</a> · '
                        '<a href="f?p=&APP_ID.:30202:&SESSION.">Integration queue</a> · '
                        '<a href="f?p=&APP_ID.:30203:&SESSION.">Document history</a> · '
                        '<a href="f?p=&APP_ID.:30204:&SESSION.">Notifications</a> · '
                        '<a href="f?p=&APP_ID.:30205:&SESSION.">Audit trail</a> · '
                        '<a href="f?p=&APP_ID.:30054:&SESSION.">Delivery schedule</a> · '
                        '<a href="f?p=&APP_ID.:30027:&SESSION.">Approved supplier list</a></p>'),
        ir("spend", "Spend", 10,
           "select po_line_id, po_no, po_date, to_char(po_month, 'YYYY-MM') po_month, doc_status, po_type, is_import, supplier_name, supplier_country, "
           "risk_rating, item_code, item_name, category_name, quantity, received_qty, invoiced_qty, currency_code, line_net_doc, line_net_base, "
           + CO + " from AFD_PUR_SPEND_V x",
           "po_line_id::hidden|po_no:Order|po_date:Date:date|po_month:Month|doc_status:Status:status|po_type:Type|is_import:Import|"
           "supplier_name:Supplier|supplier_country:Supplier country|risk_rating:Risk:status|item_code:Item|item_name:Item name|"
           "category_name:Category|quantity:Quantity:num|received_qty:Received:num|invoiced_qty:Invoiced:num|currency_code:Currency|"
           "line_net_doc:Net (order currency):money|line_net_base:Net (base currency):money|company_name:Company",
           "po_line_id", pid=30200, no_data="No approved spend yet.",
           default=["po_no", "po_month", "supplier_name", "item_name", "category_name", "quantity", "line_net_base", "company_name"])])
    P = "P30201"
    page(30201, "Supplier scorecards", [
        head("Supplier scorecards", "On-time delivery, quality acceptance and invoice accuracy for a period, calculated from Purchase records.",
             (30200, "Reports and analytics"), "fa-trophy"),
        c("region", "period", name="Period", type="staticContent").add(
            g("layout", sequence=8, slot="body"),
            g("appearance", template="@/standard", templateOptions="#DEFAULT#", cssClasses="af-form")),
        A.item(f"{P}_COMPANY_ID", "selectList", 10, "period", "Company", appearance={"template": "@/required-floating", "templateOptions": "#DEFAULT#"},
               validation={"valueRequired": True}, **sel(MY_COMPANIES)),
        A.item(f"{P}_FROM", "datePicker", 20, "period", "From", appearance={"template": "@/required-floating", "templateOptions": "#DEFAULT#",
               "formatMask": "YYYY-MM-DD"}, settings={"showTime": False, "displayAs": "popup"}, validation={"valueRequired": True}),
        A.item(f"{P}_TO", "datePicker", 30, "period", "To", appearance={"template": "@/required-floating", "templateOptions": "#DEFAULT#",
               "formatMask": "YYYY-MM-DD"}, settings={"showTime": False, "displayAs": "popup"}, validation={"valueRequired": True}),
        A.button("calculate", "CALCULATE", "Calculate scorecards", 10, "period", slot="next", hot=True, icon="fa-refresh"),
        A.process_code("do-calc", "Calculate", 10,
                       guarded(f"AFD_PUR_AP.refresh_scorecards(:{P}_COMPANY_ID, to_date(:{P}_FROM, 'YYYY-MM-DD'), to_date(:{P}_TO, 'YYYY-MM-DD'));"),
                       when_button="calculate", success="Scorecards calculated."),
        A.process_code("init-values", "Initial values", 5,
                       f"if :{P}_COMPANY_ID is null then select min(company_id) into :{P}_COMPANY_ID from AFD_PUR_MY_COMPANIES_V; end if;\n"
                       f"if :{P}_FROM is null then :{P}_FROM := to_char(trunc(sysdate, 'YYYY'), 'YYYY-MM-DD'); :{P}_TO := to_char(sysdate, 'YYYY-MM-DD'); end if;",
                       point="beforeHeader"),
        ir("scores", "Scorecards", 20,
           "select x.scorecard_id, s.supplier_code, s.legal_name, x.period_start, x.period_end, x.po_count, x.receipt_lines, x.on_time_pct, "
           "x.quality_accept_pct, x.invoice_exception_pct, x.spend_base, x.overall_score, x.computed_at, " + CO +
           " from AFD_PUR_SCORECARDS x join AFD_PUR_SUPPLIERS s on s.supplier_id = x.supplier_id where x." + MINE,
           "scorecard_id::hidden|supplier_code:Code|legal_name:Supplier|period_start:From:date|period_end:To:date|po_count:Orders:num|"
           "receipt_lines:Receipt lines:num|on_time_pct:On time %:num|quality_accept_pct:Quality accepted %:num|"
           "invoice_exception_pct:Invoice exceptions %:num|spend_base:Spend (base):money|overall_score:Score:num|computed_at:Calculated|company_name:Company",
           "scorecard_id", pid=30201, sort="overall_score", no_data="No scorecards calculated yet.")])
    list_page(30202, "Integration queue", "Events for Inventory and Finance waiting for those modules. Nothing is posted or settled until they process them.",
              "select event_id, created_at, source_module, target_module, event_type, source_doc_type, source_doc_no, status, created_by, "
              "dbms_lob.substr(payload, 400, 1) payload, " + CO + " from AFD_PUR_INTEGRATION_V x",
              "event_id::hidden|created_at:Created|source_module:From|target_module:To|event_type:Event|source_doc_type:Document type|"
              "source_doc_no:Document|status:Status:status|created_by:By|payload:Payload|company_name:Company",
              "event_id", crumb=(30200, "Reports and analytics"), icon="fa-exchange", sort="event_id")
    list_page(30203, "Document history", "Every status change and action on Purchase documents.",
              "select history_id, performed_at, doc_type, doc_no, action, from_status, to_status, remarks, performed_by, doc_id, "
              "'<a href=\"' || apex_escape.html_attribute(AFD_PUR_UI.doc_url(doc_type, doc_id)) || '\">Open</a>' open_doc, " + CO +
              " from AFD_PUR_HISTORY_V x",
              "history_id::hidden|performed_at:When|doc_type:Document type|doc_no:Document|action:Action|from_status:From:status|to_status:To:status|"
              "remarks:Remarks|performed_by:By|doc_id::hidden|open_doc:Open:html|company_name:Company",
              "history_id", crumb=(30200, "Reports and analytics"), icon="fa-history", sort="history_id")
    page(30204, "Notifications", [
        head("Notifications", "Messages for you and for your capabilities. No email is sent in this edition.", (30200, "Reports and analytics"), "fa-bell"),
        ir("report", "Notifications", 10,
           "select notification_id, created_at, category, title, message, doc_type, is_read, "
           "case when doc_id is not null then '<a href=\"' || apex_escape.html_attribute(AFD_PUR_UI.doc_url(doc_type, doc_id)) || '\">Open</a>' end open_doc, "
           + CO + " from AFD_PUR_NOTIFICATIONS_V x",
           "notification_id::hidden|created_at:Created|category:Category:status|title:Title|message:Message|doc_type:Document type|is_read:Read|"
           "open_doc:Open:html|company_name:Company", "notification_id", pid=30204, sort="notification_id", no_data="No notifications."),
        A.button("mark-read", "MARK_READ", "Mark all as read", 10, "report", slot="rightOfInteractiveReportSearchBar", icon="fa-check", validate=False),
        A.process_code("do-mark", "Mark all as read", 10,
                       guarded("update AFD_NOTIFICATIONS set is_read = 'Y'\n where is_read = 'N' and notification_id in (select notification_id from AFD_PUR_NOTIFICATIONS_V);"),
                       when_button="mark-read", success="Notifications marked as read.")])
    list_page(30205, "Audit trail", "Row changes on Purchase and shared tables for companies you administer.",
              "select x.audit_id, x.changed_at, x.table_name, x.row_pk, x.operation, x.row_version, x.changed_by, " + CO +
              " from AFD_AUDIT_TRAIL x where x." + MINE + " and AFD_CORE.has_access_y(x.company_id, 'ADMIN') = 'Y'",
              "audit_id::hidden|changed_at:When|table_name:Table|row_pk:Record|operation:Operation|row_version:Version:num|changed_by:By|"
              "company_name:Company", "audit_id", crumb=(30200, "Reports and analytics"), icon="fa-shield", sort="audit_id")
    nav("purchase-reports", "Reports and analytics", 95, 30200)
