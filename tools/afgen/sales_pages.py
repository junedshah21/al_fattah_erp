"""Sales & Distribution pages (20000-20999) for the integrated development application.

Native APEX components only, built with the same helpers as the Purchase and Inventory pages: interactive reports with
CSV/Excel download, native form regions on the AFD_SAL tables, modal dialogs and page processes that call the AFD_SAL*
packages. Every rule, access check, credit check, stock movement and tax calculation is enforced in the database: pages
only hide actions that cannot apply (AFD_SAL_UI.can), and the guard triggers refuse anything posted around the APIs.

Stock is never changed here directly: reservations, issues and returns go through the existing Inventory APIs. Finance
receives events in the shared outbox; no ledger, receivable or bank balance is posted by these pages. E-invoice and
e-way bill pages prepare development payloads only and record references entered by a user; no government service
is called.
"""
import contextlib, pathlib, re
from apxw import c, g
import purchase_pages as PUR

A = X = None
ROOT = pathlib.Path(__file__).resolve().parents[2]
SAL_DDL_DIR = ROOT / "src" / "database" / "sales" / "ddl"
PAGES = []
NAV = []
LAST = {}

MINE = "company_id in (select company_id from AFD_SAL_MY_COMPANIES_V)"
CO = "(select company_name from AFD_SAL_MY_COMPANIES_V m where m.company_id = x.company_id) company_name"
MY_COMPANIES = "select company_name || ' (' || company_code || ')' d, company_id r from AFD_SAL_MY_COMPANIES_V order by 1"
ADMIN_COMPANIES = ("select company_name || ' (' || company_code || ')' d, company_id r from AFD_SAL_MY_COMPANIES_V "
                   "where is_admin = 'Y' order by 1")
CAPABILITIES = [("Viewer", "VIEWER"), ("Sales representative", "SALES_REP"), ("Customer manager", "CUSTOMER_MANAGER"),
                ("Pricing manager", "PRICING_MANAGER"), ("Credit controller", "CREDIT_CONTROLLER"), ("Dispatcher", "DISPATCHER"),
                ("Billing clerk", "BILLING_CLERK"), ("Approver", "APPROVER"), ("Administrator", "ADMIN")]


def esc(s):
    return A.esc_html(s)


def in_list(item, values):
    return f":{item} in (" + ",".join(f"'{v}'" for v in values) + ")"


# ----------------------------------------------------------------------------------------- DDL model
def parse_sales_ddl():
    old = PUR.DDL_DIR
    try:
        PUR.DDL_DIR = SAL_DDL_DIR
        tables = PUR.parse_ddl()
    finally:
        PUR.DDL_DIR = old
    for cols in tables.values():
        for name, info in cols.items():
            if info["type"] in ("varchar2", "char") and info["len"] == 1 and not info["values"]:
                info["values"] = ["Y", "N"]
    return tables


SAL_DDL = parse_sales_ddl()

CUSTOMER_LOV = ("select customer_label || case when lifecycle_status <> 'ACTIVE' then ' - ' || lower(replace(lifecycle_status, '_', ' ')) end d, "
                "customer_id r from AFD_SAL_CUSTOMERS_V where company_id = :{co} and lifecycle_status not in ('INACTIVE','REJECTED') order by 1")
SAL_LOVS = {
    "company_id": (MY_COMPANIES, False),
    "customer_id": (CUSTOMER_LOV, True),
    "rep_id": ("select rep_label d, rep_id r from AFD_SAL_REPS_V where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "team_id": ("select team_name || ' (' || team_code || ')' d, team_id r from AFD_SAL_TEAMS where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "org_id": ("select org_name || ' (' || org_code || ')' d, org_id r from AFD_SAL_ORGS where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "territory_id": ("select territory_name || ' (' || territory_code || ')' d, territory_id r from AFD_SAL_TERRITORIES where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "channel_id": ("select channel_name || ' (' || channel_code || ')' d, channel_id r from AFD_SAL_CHANNELS where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "price_list_id": ("select list_name || ' (' || list_code || ', ' || currency_code || ')' d, price_list_id r from AFD_SAL_PRICE_LISTS where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "customer_group_id": ("select category_name || ' (' || category_code || ')' d, category_id r from AFD_SAL_CUST_CATEGORIES where company_id = :{co} and category_kind = 'GROUP' and status = 'ACTIVE' order by 1", True),
    "invoice_id": ("select invoice_no || ' - ' || customer_label d, invoice_id r from AFD_SAL_INVOICES_V where company_id = :{co} and doc_status = 'POSTED' order by invoice_id desc", True),
    "contract_id": ("select contract_no || ' - ' || customer_label d, contract_id r from AFD_SAL_CONTRACTS_V where company_id = :{co} order by contract_id desc", True),
    "order_id": ("select order_no || ' - ' || customer_label d, order_id r from AFD_SAL_ORDERS_V where company_id = :{co} order by order_id desc", True),
    "warehouse_id": ("select warehouse_name || ' (' || warehouse_code || ')' d, warehouse_id r from AFD_WAREHOUSES where company_id = :{co} and status = 'ACTIVE' order by 1", True),
}
SAL_ALIASES = {"partner_rep_id": "rep_id", "parent_territory_id": "territory_id", "sales_tax_id": "tax_id",
               "default_warehouse_id": "warehouse_id", "default_payment_term_id": "payment_term_id", "min_price_currency": "currency_code"}
CUST_CATEGORY_LOV = ("select category_name || ' (' || category_code || ')' d, category_id r from AFD_SAL_CUST_CATEGORIES "
                     "where company_id = :{co} and category_kind = 'CATEGORY' and status = 'ACTIVE' order by 1", True)


def addr_lov(customer_item, kind=None):
    kinds = "('BILLING','BOTH')" if kind == "BILLING" else "('SHIPPING','BOTH')" if kind == "SHIPPING" else "('BILLING','SHIPPING','BOTH')"
    return (f"select address_name || ' - ' || address_line1 || ', ' || city_name || nvl2(state_code, ' (' || state_code || ')', null) d, "
            f"address_id r from AFD_SAL_CUST_ADDRESSES where customer_id = :{customer_item} and status = 'ACTIVE' "
            f"and address_type in {kinds} order by is_default desc, 1", False)


def contact_lov(customer_item):
    return (f"select contact_name || nvl2(designation, ' - ' || designation, null) d, contact_id r from AFD_SAL_CUST_CONTACTS "
            f"where customer_id = :{customer_item} and status = 'ACTIVE' order by is_primary desc, 1", False)


def sellable_items(co_item):
    return (f"select item_name || ' (' || item_code || ')' d, item_id r from AFD_ITEMS i where company_id = :{co_item} and status = 'ACTIVE' "
            "and not exists (select 1 from AFD_SAL_ITEM_TAX t where t.item_id = i.item_id and t.is_sellable = 'N') order by 1", False)


# ----------------------------------------------------------------------------------------- page shells
def head(title, desc, crumb=None, icon="fa-line-chart"):
    crumbs = '<nav class="af-crumbs" aria-label="Breadcrumb"><a href="f?p=&APP_ID.:20000:&SESSION.">Sales</a>'
    if crumb:
        crumbs += f'<span aria-hidden="true"> / </span><a href="f?p=&APP_ID.:{crumb[0]}:&SESSION.">{esc(crumb[1])}</a>'
    crumbs += '</nav>'
    return A.region_static("head", "Header", 5,
        f'<div class="af-page-head"><div class="af-page-head__icon"><span class="fa {icon}" aria-hidden="true"></span></div>'
        f'<div class="af-page-head__text">{crumbs}<h1>{esc(title)}</h1><p>{esc(desc)}</p></div></div>',
        css="af-head-region")


# No page-level stylesheet link: Sales pages use the module stylesheet that the application-level CSS File URLs load
# (the root-level static file aferp-modules.css, as on the hosted application). See inventory_pages.APP_CSS_URL.
# Capabilities a user needs for the Create / Save / Remove buttons of a page, the same as the database guards of the
# table the page writes (the guards refuse the write anyway; the buttons are not offered to users who cannot use them).
# The check is "the capability in at least one of the user's companies"; the guard checks the record's own company.
_CAPS = {
    "ADMIN": (20151, 20152, 20153, 20154, 20155, 20156, 20157, 20158, 20159, 20160, 20163, 20164, 20165, 20166, 20167, 20168,
              20190, 20191, 20192, 20193, 20810, 20811),
    "PRICING_MANAGER": (20201, 20202, 20203, 20205, 20206, 20207, 20208, 20209),
    "CUSTOMER_MANAGER,SALES_REP": (20100, 20102, 20103, 20107),
    "CUSTOMER_MANAGER": (20161, 20162),
    "SALES_REP": (20300, 20302, 20304, 20310, 20312, 20314, 20320, 20322, 20324, 20400, 20402, 20408),
    "SALES_REP,CUSTOMER_MANAGER,CREDIT_CONTROLLER": (20404, 20406),
    "DISPATCHER": (20503, 20512, 20513, 20514, 20517),
    "BILLING_CLERK": (20614,),
    "SALES_REP,DISPATCHER": (20700, 20704),
}
PAGE_CAP = {pid: caps for caps, pids in _CAPS.items() for pid in pids}
WRITE_BUTTONS = ("CREATE", "SAVE", "DELETE")


def cap_expr(caps):
    return "(" + " or ".join(f"AFD_SAL.company_ids_csv('{x}') is not null" for x in caps.split(",")) + ")"


def gate_write_buttons(comp, expr):
    """AND the capability expression into the condition of every Create / Save / Remove button of the page."""
    n = 0
    for m in comp.members:
        if not hasattr(m, "kind"):
            continue
        if m.kind == "button" and m.props.get("buttonName") in WRITE_BUTTONS:
            conds = [x for x in m.members if getattr(x, "name", None) == "serverSideCondition"]
            if conds and conds[0].props.get("type") == "expression":
                conds[0].props["plsqlExpression"] = f"({conds[0].props['plsqlExpression']}) and {expr}"
            elif conds:
                raise ValueError(f"button {m.ident}: unsupported condition type {conds[0].props.get('type')}")
            else:
                m.add(A.cond_expr(expr))
            n += 1
        n += gate_write_buttons(m, expr)
    return n


def page(pid, title, members, modal=False, width="840", template=None, onload=None):
    assert 20000 <= pid <= 29999, pid
    p = A.app_page(pid, title, f"SAL-{pid}", title, "AUTHENTICATED", group="workspace", members=[], modal=modal,
                   template=template, dialog_width=width, onload=onload)
    p.add(*[m for m in members if m is not None])
    if pid in PAGE_CAP:
        gate_write_buttons(p, cap_expr(PAGE_CAP[pid]))
    A.write_page(p)
    PAGES.append((pid, title))
    LAST[pid] = p
    return p


def guarded(code, success=None):
    return ("begin\n  savepoint af_action;\n" + "\n".join("  " + x for x in code.strip().splitlines())
            + "\nexception when others then\n  rollback to af_action;\n  AFD_SAL_UI.handle_error(sqlcode, sqlerrm);\nend;")


# Columns a report always shows when no explicit default is given: the first eight, then every status column and the
# document totals that follow them (a reader should not have to open Actions > Columns to see a status or a total).
ALWAYS_SHOW = ("total_amount", "line_total", "open_invoiced_amount")


def default_columns(spec):
    vis = [a for a, d in PUR.cols(spec) if d.get("type", "plainText") != "hidden"]
    shown = vis[:8]
    shown += [a for a in vis[8:] if (a.endswith("status") or a in ALWAYS_SHOW) and a not in shown]
    return shown


def sales_ir(orig):
    def ir(ident, title, seq, sql, spec, pk, link=None, export=True, default=None, sort=None, no_data=None, pid=0, static_id=None):
        return orig(ident, title, seq, sql, spec, pk, link=link, export=export, default=default or default_columns(spec), sort=sort,
                    no_data=no_data, pid=pid, static_id=static_id)
    return ir


@contextlib.contextmanager
def sales_helpers():
    """Use the Purchase page helpers with the Sales header, alias, error handler, lookups and table model."""
    saved = {k: getattr(PUR, k) for k in ("head", "page", "guarded", "DDL", "LOVS", "ALIASES", "MY_COMPANIES", "ir")}
    ddl = dict(PUR.DDL)
    ddl.update(SAL_DDL)
    try:
        PUR.head, PUR.page, PUR.guarded = head, page, guarded
        PUR.ir = sales_ir(saved["ir"])
        PUR.DDL = ddl
        PUR.LOVS = dict(PUR.LOVS, **SAL_LOVS)
        PUR.ALIASES = dict(PUR.ALIASES, **SAL_ALIASES)
        PUR.MY_COMPANIES = MY_COMPANIES
        yield
    finally:
        for k, v in saved.items():
            setattr(PUR, k, v)


def nav(ident, label, seq, page_id, parent="sales", icon=None):
    NAV.append((ident, label, seq, page_id, parent, icon))


def cards(rows):
    return '<div class="af-cfg-grid">' + "".join(
        f'<a class="af-cfg-card" href="f?p=&APP_ID.:{p}:&SESSION."><span class="af-cfg-card__icon"><span class="fa {i}" aria-hidden="true"></span></span>'
        f'<span class="af-cfg-card__body"><strong>{esc(t)}</strong><span>{esc(d)}</span></span>'
        f'<span class="fa fa-angle-right af-cfg-card__go" aria-hidden="true"></span></a>' for p, t, d, i in rows) + "</div>"


FLD = {"appearance": {"template": "@/optional-floating", "templateOptions": "#DEFAULT#"}}
REQ = {"appearance": {"template": "@/required-floating", "templateOptions": "#DEFAULT#"}, "validation": {"valueRequired": True}}


def sel(lov_sql, null="- Select -", cascade=None):
    d = PUR.sel(lov_sql, null)
    if cascade:
        d["cascadingLov"] = {"parentItems": cascade, "itemsToSubmit": cascade, "parentRequired": True}
    return d


def static_sel(pairs, null=None):
    return PUR.static_sel(pairs, null)


def form_region(ident, title, seq, slot="body"):
    return c("region", ident, name=title, type="staticContent").add(
        g("layout", sequence=seq, slot=slot),
        g("appearance", template="@/standard", templateOptions="#DEFAULT#", cssClasses="af-form"))


def date_item(name, seq, region, label, req=False):
    return A.item(name, "datePicker", seq, region, label,
                  appearance={"template": "@/required-floating" if req else "@/optional-floating", "templateOptions": "#DEFAULT#",
                              "formatMask": "YYYY-MM-DD"},
                  settings={"showTime": False, "displayAs": "popup"}, validation={"valueRequired": req})


def text_item(name, seq, region, label, req=False, maxlen=200):
    return A.item(name, "textField", seq, region, label, **(REQ if req else FLD), **({"validation": {"maxLength": maxlen}} if not req else {}))


def area_item(name, seq, region, label, req=False, maxlen=1000):
    return A.item(name, "textarea", seq, region, label,
                  appearance={"template": "@/required-floating" if req else "@/optional-floating", "templateOptions": "#DEFAULT#", "height": 2},
                  validation={"valueRequired": req, "maxLength": maxlen})


def num_item(name, seq, region, label, req=False):
    return A.item(name, "numberField", seq, region, label, **(REQ if req else FLD))


def company_default(item):
    return f"if :{item} is null then select min(company_id) into :{item} from AFD_SAL_MY_COMPANIES_V; end if;"


def request_key(P, region):
    """Hidden per-render request key: a double submit of the same rendering is refused by the database."""
    return [PUR.plain_hidden(f"{P}_REQUEST_KEY", 92, region, protect=False),
            A.process_code("request-key", "Request key", 3, f":{P}_REQUEST_KEY := rawtohex(sys_guid());", point="beforeHeader")]


def rk(P, tag, key_item):
    """Idempotency key of one action on one document for this rendering."""
    return f"'SAL-{tag}:' || :{key_item} || ':' || :{P}_REQUEST_KEY"


def print_button(ident, seq, region, doc_type_expr, id_item, cond=None, label="Print"):
    return PUR.link_button(ident, label, seq, region, 20950, items={"P20950_DOC_TYPE": doc_type_expr, "P20950_DOC_ID": f"&{id_item}."},
                           icon="fa-print", condition=A.cond_expr(cond or f":{id_item} is not null"))


def set_condition(p, idents, expr):
    found = 0
    for m in p.members:
        if getattr(m, "kind", None) == "pageItem" and m.ident in idents:
            m.add(A.cond_expr(expr))
            found += 1
    assert found == len(idents), (idents, found)


def set_lov(p, ident, lov_sql, null="- Select -", cascade=None):
    """Replace the list of values of an item of an already built page."""
    for m in p.members:
        if getattr(m, "kind", None) == "pageItem" and m.ident == ident:
            m.members = [x for x in m.members if getattr(x, "name", None) not in ("lov", "cascadingLov")]
            d = sel(lov_sql, null, cascade)
            for k, v in d.items():
                m.add(g(k, **v))
            return
    raise KeyError(ident)


def doc_form(P, table, pk, region, title, seq=10):
    return [c("region", region, name=title, type="form").add(
                g("source", location="localDatabase", tableName=table),
                g("layout", sequence=seq, slot="body"),
                g("appearance", template="@/standard", templateOptions=["#DEFAULT#", "t-Region--scrollBody"], cssClasses="af-form")),
            PUR.pk_item(P, pk, region)]


def form_processes(pid, region, allow_insert=False):
    return [c("process", "init-form", name="Initialize form", type="formInitialization", formRegion=f"@{region}").add(
                g("execution", sequence=10, point="beforeHeader"),
                g("advanced", executionMappingIdentifier=A.exec_id(pid, "init"))),
            c("process", "dml", name="Save header", type="formAutoRowProcessing", formRegion=f"@{region}").add(
                g("execution", sequence=10),
                g("advanced", executionMappingIdentifier=A.exec_id(pid, "dml")),
                g("successMessage", successMessage="Saved."),
                g("serverSideCondition", type="requestIsContainedInValue", value="SAVE,CREATE" if allow_insert else "SAVE"))]


def action_buttons(P, K, actions, start=30, region="actions"):
    """actions: (ident, label, plsql, condition, confirm, goto (page, item) or None, hot)."""
    out, seq = [], start
    gotos = []
    for a in actions:
        ident, lbl, code, cond, confirm, goto = a[:6]
        hot = a[6] if len(a) > 6 else False
        out.append(A.button(ident, ident.upper().replace("-", "_"), lbl, seq, region, slot="next", hot=hot,
                            condition=A.cond_expr(f":{K} is not null and {cond}"), confirm=confirm,
                            confirm_style=PUR.confirm_style(ident), validate=False))
        out.append(A.process_code("do-" + ident, lbl, seq, guarded(code), when_button=ident, success=lbl + " completed."))
        if goto:
            gotos.append(A.branch_page("goto-" + ident, "Open created document", 5, goto[0], when_button=ident,
                                       items={goto[1]: f"&{P}_NEW_ID."}, clear=str(goto[0])))
        seq += 10
    return out + gotos


def note_region(P, cond, label="Reason or comments (needed to cancel, hold, reject or close)"):
    return [A.region_static("note-region", "Reason or comments", 16, None, template="@/blank-with-attributes").add(A.cond_expr(cond)),
            A.item(f"{P}_ACTION_NOTE", "textarea", 10, "note-region", label,
                   appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#", "height": 2},
                   validation={"valueRequired": False, "maxLength": 1000}, sessionState={"storage": "request"})]


def timeline(doc_type, K, seq=60):
    return [A.region_plsql("timeline", "Approvals and history", seq, f"return AFD_SAL_UI.timeline_html('{doc_type}', :{K});",
                           template="@/standard", css="af-timeline-region").add(A.cond_expr(f":{K} is not null")),
            A.region_plsql("related", "Related documents", seq + 10, f"return AFD_SAL_UI.related_html('{doc_type}', :{K});",
                           template="@/standard").add(A.cond_expr(f":{K} is not null"))]


def lines_ir(ident, title, seq, sql, spec, pk, K, pid, link=None, default=None, no_data="No lines yet.", cond=None):
    r = PUR.ir(ident, title, seq, sql, spec, pk, link=link, pid=pid, no_data=no_data, default=default)
    r.add(A.cond_expr(cond or f":{K} is not null"))
    return r


def add_button(ident, label, region, target_page, items, cond):
    return A.button(ident, ident.upper().replace("-", "_"), label, 10, region, slot="rightOfInteractiveReportSearchBar", hot=True,
                    icon="fa-plus", action="redirectThisApp",
                    target={"page": target_page, "items": items, "clearCache": str(target_page)}, condition=A.cond_expr(cond))


def can(doc_type, K):
    return lambda a: f"AFD_SAL_UI.can('{a}', '{doc_type}', :{K}) = 'Y'"


def summary_region(sql_body, K):
    return A.region_plsql("summary", "Summary", 7, sql_body).add(A.cond_expr(f":{K} is not null"))


def kv(label, expr):
    """One label/value pair of a document summary (expr is PL/SQL returning escaped HTML)."""
    return f"'<div><span>{label}</span><strong>' || {expr} || '</strong></div>'"


def summary(view, key_col, K, pairs, extra=""):
    body = " || ".join(kv(lbl, e) for lbl, e in pairs)
    return (f"declare l clob;\nbegin\n  for d in (select * from {view} where {key_col} = :{K}) loop\n"
            f"    l := '<div class=\"af-doc-summary\">' || {body} || '</div>';\n{extra}  end loop;\n"
            "  return nvl(l, '<p class=\"af-muted\">This document is not available to you.</p>');\nend;")


H = "apex_escape.html"


def money(amount, cur):
    return f"{H}(AFD_SAL_UI.money({amount}, {cur}))"


def stay(pid, K):
    return A.branch_page("stay", "Stay on document", 10, pid, items={K: f"&{K}."})


# ========================================================================================= build
def build(app_A, app_X):
    global A, X
    A, X = app_A, app_X
    PAGES.clear()
    NAV.clear()
    LAST.clear()
    with sales_helpers():
        workspace()
        customers()
        credit()
        setup()
        pricing()
        enquiries()
        quotations()
        contracts()
        orders()
        fulfilment()
        billing()
        returns()
        incentives()
        reports()
        print_page()
    ids = [p for p, _ in PAGES]
    assert len(ids) == len(set(ids)), "duplicate Sales page"
    return PAGES, NAV


# ----------------------------------------------------------------------------------------- workspace
AREAS = [(20050, "Approval inbox", "Sales documents waiting for your decision.", "fa-check-square-o"),
         (20001, "Customer 360", "Profile, credit, open documents and history of one customer.", "fa-address-card-o"),
         (20100, "Customers", "Register, approve, hold, block and assign customers.", "fa-users"),
         (20300, "Enquiries", "Leads and customer requests before a quotation.", "fa-question-circle-o"),
         (20310, "Quotations", "Quotations, revisions, approval, acceptance and conversion.", "fa-file-text-o"),
         (20320, "Contracts", "Rate contracts and blanket orders with releases.", "fa-handshake-o"),
         (20400, "Sales orders", "Orders, credit checks, stock reservation and amendments.", "fa-shopping-basket"),
         (20403, "Backorders", "Ordered quantities waiting for stock.", "fa-hourglass-half"),
         (20406, "Credit control", "Credit requests, overrides, exposure and ageing.", "fa-credit-card"),
         (20500, "Picking", "Pick lists, picked quantities and exceptions.", "fa-hand-pointer-o"),
         (20510, "Deliveries", "Authorize, pack, dispatch and record proof of delivery.", "fa-truck"),
         (20600, "Invoices", "GST tax invoices, export invoices and posting.", "fa-file-text"),
         (20610, "Credit and debit notes", "Corrections to posted invoices.", "fa-exchange"),
         (20620, "E-invoice and e-way bill", "Readiness payloads and references entered by users.", "fa-qrcode"),
         (20700, "Returns", "Receive, inspect, restock, credit or replace.", "fa-undo"),
         (20200, "Pricing", "Price lists, discounts, item tax and price checks.", "fa-tags"),
         (20800, "Commission and targets", "Commission accruals, approval, targets and forecast.", "fa-trophy"),
         (20900, "Reports", "Revenue, margin, GST, backlog, exposure and more.", "fa-bar-chart"),
         (20150, "Sales setup", "Organisation, representatives, territories, settings and access.", "fa-sliders")]


def workspace():
    page(20000, "Sales", [
        head("Sales", "Sales and distribution workspace. Figures are live from posted documents; nothing here posts a financial "
             "ledger, records a payment or calls a government service."),
        A.region_plsql("kpis", "Overview", 10, "return AFD_SAL_UI.dashboard_html;"),
        A.region_static("areas", "Sales areas", 20, cards(AREAS)),
    ])
    nav("sales-home", "Sales home", 10, 20000)

    P = "P20001"
    page(20001, "Customer 360", [
        head("Customer 360", "One customer at a glance: profile, credit position, open documents and recent history.", None, "fa-address-card-o"),
        form_region("pick", "Customer", 10),
        A.item(f"{P}_COMPANY_ID", "selectList", 10, "pick", "Company", **REQ, **sel(MY_COMPANIES)),
        A.item(f"{P}_CUSTOMER_ID", "selectList", 20, "pick", "Customer", **FLD,
               **sel(CUSTOMER_LOV.replace("{co}", f"{P}_COMPANY_ID"), cascade=f"{P}_COMPANY_ID")),
        A.process_code("init-values", "Initial values", 5, company_default(f"{P}_COMPANY_ID"), point="beforeHeader"),
        c("dynamicAction", "show", name="Show customer").add(
            g("execution", sequence=10), g("when", event="change", selectionType="items", items=f"{P}_CUSTOMER_ID"),
            c("action", "submit", action="submitPage", *[g("settings", requestButtonName="SHOW"), g("execution", sequence=10, fireOnInit=False)])),
        A.region_plsql("view", "Customer", 20, f"return AFD_SAL_UI.customer_360_html(:{P}_CUSTOMER_ID);",
                       template="@/standard").add(A.cond_expr(f":{P}_CUSTOMER_ID is not null")),
        A.region_plsql("credit", "Credit", 30, f"return AFD_SAL_UI.credit_html(:{P}_CUSTOMER_ID);",
                       template="@/standard").add(A.cond_expr(f":{P}_CUSTOMER_ID is not null")),
        PUR.link_button("open", "Open customer record", 10, "pick", 20101, items={"P20101_CUSTOMER_ID": f"&{P}_CUSTOMER_ID."},
                        icon="fa-external-link", condition=A.cond_expr(f":{P}_CUSTOMER_ID is not null")),
        A.branch_page("again", "Show", 10, 20001, items={f"{P}_COMPANY_ID": f"&{P}_COMPANY_ID.", f"{P}_CUSTOMER_ID": f"&{P}_CUSTOMER_ID."}),
    ])
    nav("sales-360", "Customer 360", 12, 20001)

    PUR.list_page(20050, "Sales approval inbox", "Sales documents waiting for approval in your companies. You can act only where the "
                  "approval rules allow it; nobody approves their own document unless the company allows self-approval.",
                  "select task_id, doc_label, doc_no, level_no, level_name, amount, currency_code, requested_by, created_at, due_at, status, "
                  "can_act, overdue, '<a href=\"' || apex_escape.html_attribute(AFD_SAL_UI.doc_url(doc_type, doc_id)) || '\">Open document</a>' open_doc, "
                  + CO + " from AFD_SAL_APPROVALS_V x",
                  "task_id::hidden|doc_label:Document|doc_no:Number|level_no:Level:num|level_name:Step|amount:Value:money|currency_code:Currency|"
                  "requested_by:Requested by|created_at:Requested|due_at:Due|status:Status:status|can_act:You can act|overdue:Overdue|"
                  "open_doc:Open:html|company_name:Company",
                  "task_id", open_page=20051, open_item="P20051_TASK_ID", modal_open=True, icon="fa-check-square-o",
                  default=["doc_label", "doc_no", "level_name", "amount", "currency_code", "requested_by", "status", "can_act", "open_doc"])
    PUR.action_modal(20051, "Sales approval decision",
                     """declare l clob;
begin
  for t in (select * from AFD_SAL_APPROVALS_V where task_id = :P20051_TASK_ID) loop
    l := '<div class="af-doc-summary"><div><span>Document</span><strong>' || apex_escape.html(t.doc_label || ' ' || t.doc_no) || '</strong></div>'
      || '<div><span>Value</span><strong>' || apex_escape.html(AFD_SAL_UI.money(t.amount, t.currency_code)) || '</strong></div>'
      || '<div><span>Step</span><strong>' || apex_escape.html('Level ' || t.level_no || ' - ' || t.level_name) || '</strong></div>'
      || '<div><span>Requested by</span><strong>' || apex_escape.html(t.requested_by) || '</strong></div></div>'
      || case when t.can_act = 'N' then '<div class="af-callout af-callout--warning"><div>You cannot act on this step '
              || '(segregation of duties, approval limit or the step is not current).</div></div>' end
      || '<p><a href="' || apex_escape.html_attribute(AFD_SAL_UI.doc_url(t.doc_type, t.doc_id)) || '" target="_top">Open the document</a></p>';
  end loop;
  return l;
end;""",
                     ["TASK_ID", "REQUEST_KEY"],
                     [("COMMENTS", "Comments (required to reject)", "textarea", False, None)],
                     [("approve", "Approve", "AFD_SAL_DOC.approval_decide(:P20051_TASK_ID, 'APPROVE', :P20051_COMMENTS, :P20051_REQUEST_KEY);",
                       "AFD_CORE.can_approve(:P20051_TASK_ID) = 'Y'", None, True),
                      ("reject", "Reject", "AFD_SAL_DOC.approval_decide(:P20051_TASK_ID, 'REJECT', :P20051_COMMENTS, :P20051_REQUEST_KEY);",
                       "AFD_CORE.can_approve(:P20051_TASK_ID) = 'Y'", "Reject this document?", False)],
                     init=":P20051_REQUEST_KEY := 'SAL-APPROVAL:' || :P20051_TASK_ID || ':' || rawtohex(sys_guid());")
    nav("sales-inbox", "Approval inbox", 14, 20050)

    PUR.list_page(20060, "Sales document history", "Every status change and action on Sales documents.",
                  "select history_id, performed_at, doc_type, doc_no, action, from_status, to_status, remarks, performed_by, " + CO +
                  " from AFD_SAL_HISTORY_V x",
                  "history_id::hidden|performed_at:When|doc_type:Document type|doc_no:Number|action:Action:status|from_status:From:status|"
                  "to_status:To:status|remarks:Remarks|performed_by:By|company_name:Company",
                  "history_id", crumb=(20900, "Reports"), icon="fa-history", sort="history_id")


# ----------------------------------------------------------------------------------------- customers
CUSTOMER_SPEC = ("customer_id::hidden|customer_code:Code|legal_name:Legal name|trading_name:Trading name|customer_type:Type|"
                 "category_name:Category|group_name:Group|state_code:State|gst_reg_type:GST registration|gstin:GSTIN|pan:PAN|currency_code:Currency|"
                 "credit_limit:Credit limit:money|credit_days:Credit days:num|risk_class:Risk:status|territory_name:Territory|rep_name:Representative|"
                 "partner_name:Partner|channel_name:Channel|lifecycle_status:Status:status|hold_reason:Hold reason|company_name:Company")


def customers():
    PUR.list_page(20100, "Customers", "Customers of your companies. Restricted representatives see only their own customers. A new customer "
                  "is a draft until it is submitted and approved; credit and tax identity of an approved customer change only through approval.",
                  "select x.*, " + CO + " from AFD_SAL_CUSTOMERS_V x", CUSTOMER_SPEC, "customer_id",
                  open_page=20101, open_item="P20101_CUSTOMER_ID", create_page=20107, create_label="New customer", icon="fa-users",
                  default=["customer_code", "legal_name", "customer_type", "state_code", "gstin", "credit_limit", "rep_name", "lifecycle_status"])
    nav("sales-customers", "Customers", 20, 20100)

    pid, P = 20101, "P20101"
    K = f"{P}_CUSTOMER_ID"
    S = f"{P}_LIFECYCLE_STATUS"
    region = "header"
    cn = can("CUSTOMER", K)
    co = f"{P}_COMPANY_ID"
    editable = f":{S} in ('DRAFT','REJECTED')"
    T = "AFD_SAL_CUSTOMERS"
    f = lambda col, seq, **kw: PUR.field(P, T, col, region, seq, co_item=co, **kw)
    sm = summary("AFD_SAL_CUSTOMERS_V", "customer_id", K, [
        ("Code", f"{H}(nvl(d.customer_code, 'assigned on submission'))"), ("Status", "AFD_SAL_UI.status_badge(d.lifecycle_status)"),
        ("Representative", f"{H}(d.rep_name)"), ("Territory", f"{H}(d.territory_name)"),
        ("Credit limit", money("d.credit_limit", "d.currency_code")), ("Approved by", f"{H}(d.approved_by)")],
        "    if d.hold_reason is not null then l := l || '<div class=\"af-callout af-callout--warning\"><div><strong>On hold:</strong> ' "
        "|| apex_escape.html(d.hold_reason) || '</div></div>'; end if;\n")
    members = [head("Customer", "Legal and tax identity, commercial terms, credit, addresses, contacts and documents. Approved customers "
                    "keep their identity and credit terms locked; use the actions to change them through approval.", (20100, "Customers"), "fa-user"),
               summary_region(sm, K)]
    members += doc_form(P, T, "customer_id", region, "Customer")
    members += [
        f("lifecycle_status", 2, kind="hidden"),
        f("company_id", 3, kind="hidden"),
        f("customer_code", 10, kind="display", label="Code"), f("customer_type", 15, new_row=False),
        f("legal_name", 20), f("trading_name", 25, new_row=False),
        f("category_id", 30, lov=CUST_CATEGORY_LOV), f("group_id", 35, lov=SAL_LOVS["customer_group_id"], new_row=False, label="Customer group"),
        f("country_code", 40), f("state_code", 45, new_row=False, label="State code (GST, 2 digits)"),
        f("state_name", 50), f("gst_reg_type", 55, new_row=False, label="GST registration type"),
        f("gstin", 60, label="GSTIN"), f("pan", 65, new_row=False, label="PAN"),
        f("other_tax_no", 70, label="Other tax number (VAT, TRN)"), f("currency_code", 75, new_row=False),
        f("payment_term_id", 80), f("incoterm_code", 85, new_row=False),
        f("credit_limit", 90, label="Credit limit (customer currency)"), f("credit_days", 95, new_row=False),
        f("risk_class", 100), f("price_list_id", 105, new_row=False, label="Customer price list"),
        f("rep_id", 110, label="Representative"), f("partner_rep_id", 115, new_row=False, label="Partner / agent"),
        f("territory_id", 120), f("channel_id", 125, new_row=False),
        f("email", 130), f("phone", 135, new_row=False),
        f("website", 140), f("remarks", 150, kind="textarea"),
        A.region_static("actions", "Actions", 15, None, template="@/buttons-container"),
        PUR.refresh_on_close("actions", "closed-actions", reload=True),
        *note_region(P, f":{K} is not null and ({cn('HOLD')} or {cn('RELEASE')} or {cn('BLOCK')} or {cn('DEACTIVATE')} or {cn('REACTIVATE')})"),
        PUR.plain_hidden(f"{P}_NEW_ID", 90, region, protect=False),
        *request_key(P, region),
        A.button("save", "SAVE", "Save", 10, "actions", slot="next", db_action="update", condition=A.cond_expr(f":{K} is not null and {cn('EDIT')}")),
        *form_processes(pid, region),
    ]
    members += action_buttons(P, K, [
        ("submit", "Submit for approval", f"AFD_SAL.customer_submit(:{K}, {rk(P, 'CUS-SUBMIT', K)});", cn("SUBMIT"),
         "Submit this customer for approval? The customer code is assigned now.", None, True),
        ("hold", "Put on hold", f"AFD_SAL.customer_hold(:{K}, :{P}_ACTION_NOTE);", cn("HOLD"), "Put this customer on hold? New orders are blocked.", None),
        ("release", "Release hold", f"AFD_SAL.customer_release(:{K}, nvl(:{P}_ACTION_NOTE, 'Released'));", cn("RELEASE"), None, None),
        ("block", "Block", f"AFD_SAL.customer_block(:{K}, :{P}_ACTION_NOTE);", cn("BLOCK"), "Block this customer?", None),
        ("deactivate", "Deactivate", f"AFD_SAL.customer_deactivate(:{K}, :{P}_ACTION_NOTE);", cn("DEACTIVATE"), "Deactivate this customer?", None),
        ("reactivate", "Reactivate (needs approval)", f"AFD_SAL.customer_reactivate(:{K}, nvl(:{P}_ACTION_NOTE, 'Reactivated'));", cn("REACTIVATE"),
         "Reactivate this customer? It goes through approval again.", None),
    ])
    members += [
        PUR.link_button("reassign", "Reassign", 100, "actions", 20106, items={"P20106_CUSTOMER_ID": f"&{K}."}, icon="fa-random",
                        condition=A.cond_expr(f":{K} is not null and {cn('REASSIGN')}")),
        PUR.link_button("credit-request", "Request credit change", 110, "actions", 20404, items={"P20404_CUSTOMER_ID": f"&{K}.",
                        "P20404_KIND": "LIMIT_CHANGE"}, icon="fa-credit-card", condition=A.cond_expr(f":{K} is not null and {cn('CREDIT_REQUEST')}")),
        PUR.link_button("view-360", "Customer 360", 120, "actions", 20001, items={"P20001_CUSTOMER_ID": f"&{K}.", "P20001_COMPANY_ID": f"&{co}."},
                        icon="fa-address-card-o", condition=A.cond_expr(f":{K} is not null")),
        stay(pid, K),
    ]
    ed_child = f"{editable} or {cn('EDIT')} or AFD_SAL.has_cap_y(:{co}, 'CUSTOMER_MANAGER') = 'Y'"
    members += [
        lines_ir("addresses", "Addresses", 40,
                 f"select address_id, address_type, address_name, address_line1, address_line2, city_name, state_code, postal_code, country_code, gstin, "
                 f"is_default, status from AFD_SAL_CUST_ADDRESSES where customer_id = :{K} and AFD_SAL.customer_visible(:{K}) = 'Y'",
                 "address_id::hidden|address_type:Type|address_name:Name|address_line1:Address|address_line2:Address 2|city_name:City|state_code:State|"
                 "postal_code:Postal code|country_code:Country|gstin:GSTIN|is_default:Default|status:Status:status",
                 "address_id", K, pid, link=(20102, {"P20102_ADDRESS_ID": "\\#ADDRESS_ID#\\", "P20102_CUSTOMER_ID": f"&{K}."}),
                 no_data="No addresses yet. A customer needs at least one address before it is submitted."),
        add_button("add-address", "Add address", "addresses", 20102, {"P20102_CUSTOMER_ID": f"&{K}."}, ed_child),
        PUR.refresh_on_close("addresses", ident="closed-addresses", reload=True),
        lines_ir("contacts", "Contacts", 45,
                 f"select contact_id, contact_name, designation, email, phone, is_primary, status from AFD_SAL_CUST_CONTACTS where customer_id = :{K} and AFD_SAL.customer_visible(:{K}) = 'Y'",
                 "contact_id::hidden|contact_name:Name|designation:Designation|email:Email|phone:Phone|is_primary:Primary|status:Status:status",
                 "contact_id", K, pid, link=(20103, {"P20103_CONTACT_ID": "\\#CONTACT_ID#\\", "P20103_CUSTOMER_ID": f"&{K}."}),
                 no_data="No contacts yet."),
        add_button("add-contact", "Add contact", "contacts", 20103, {"P20103_CUSTOMER_ID": f"&{K}."}, ed_child),
        PUR.refresh_on_close("contacts", ident="closed-contacts", reload=True),
        lines_ir("documents", "Documents", 50,
                 f"select document_id, doc_kind, title, file_name, round(file_size / 1024) size_kb, valid_to, remarks, created_by, created_at, "
                 f"'<a href=\"' || apex_escape.html_attribute(apex_page.get_url(p_page => 20105, p_items => 'P20105_DOCUMENT_ID', p_values => document_id)) "
                 f"|| '\">Download</a>' download from AFD_SAL_CUST_DOCUMENTS where customer_id = :{K} and AFD_SAL.customer_visible(:{K}) = 'Y'",
                 "document_id::hidden|doc_kind:Kind:status|title:Title|file_name:File|size_kb:Size (KB):num|valid_to:Valid to:date|remarks:Remarks|"
                 "created_by:Uploaded by|created_at:Uploaded|download:Download:html",
                 "document_id", K, pid, no_data="No documents yet."),
        add_button("add-document", "Upload document", "documents", 20104, {"P20104_CUSTOMER_ID": f"&{K}."},
                   f"AFD_SAL.has_cap_y(:{co}, 'CUSTOMER_MANAGER') = 'Y' or AFD_SAL.has_cap_y(:{co}, 'SALES_REP') = 'Y'"),
        PUR.refresh_on_close("documents", ident="closed-documents", reload=True),
        lines_ir("assignments", "Assignment history", 55,
                 f"select a.assignment_id, a.valid_from, a.valid_to, (select rep_label from AFD_SAL_REPS_V r where r.rep_id = a.rep_id) rep, "
                 f"(select territory_name from AFD_SAL_TERRITORIES t where t.territory_id = a.territory_id) territory, "
                 f"(select rep_label from AFD_SAL_REPS_V r where r.rep_id = a.partner_rep_id) partner, a.reason, a.created_by "
                 f"from AFD_SAL_CUST_ASSIGNMENTS a where a.customer_id = :{K} and AFD_SAL.customer_visible(:{K}) = 'Y'",
                 "assignment_id::hidden|valid_from:From:date|valid_to:To:date|rep:Representative|territory:Territory|partner:Partner|reason:Reason|created_by:By",
                 "assignment_id", K, pid, no_data="No reassignments."),
        A.region_plsql("credit", "Credit position", 57, f"return AFD_SAL_UI.credit_html(:{K});", template="@/standard")
            .add(A.cond_expr(f":{K} is not null and :{S} not in ('DRAFT','PENDING_APPROVAL','REJECTED')")),
        *timeline("CUSTOMER", K, 60),
    ]
    page(pid, "Customer", members)
    new_customer()

    PUR.modal_form(20102, "Customer address", "AFD_SAL_CUST_ADDRESSES", "address_id",
                   ["address_type", "address_name", "address_line1", "address_line2", "city_name", "state_name",
                    ("state_code", {"label": "State code (GST, 2 digits)"}), "postal_code", "country_code", ("gstin", {"label": "GSTIN of this place (optional)"}),
                    ("is_default", {"label": "Default address"}), "status"],
                   parent=("customer_id", "AFD_SAL_CUSTOMERS", "customer_id"),
                   defaults={"address_type": "'BOTH'", "country_code": "(select country_code from AFD_SAL_CUSTOMERS where customer_id = :P20102_CUSTOMER_ID)",
                             "state_code": "(select state_code from AFD_SAL_CUSTOMERS where customer_id = :P20102_CUSTOMER_ID)",
                             "is_default": "'N'", "status": "'ACTIVE'"},
                   note="The ship-to state decides intra-state (CGST + SGST) or inter-state (IGST) supply.", width="760")
    PUR.modal_form(20103, "Customer contact", "AFD_SAL_CUST_CONTACTS", "contact_id",
                   ["contact_name", "designation", "email", "phone", ("is_primary", {"label": "Primary contact"}), "status"],
                   parent=("customer_id", "AFD_SAL_CUSTOMERS", "customer_id"), defaults={"is_primary": "'N'", "status": "'ACTIVE'"},
                   width="640", delete=True)

    P = "P20104"
    page(20104, "Upload customer document", [
        A.region_static("buttons", "Buttons", 20, None, slot="dialogFooter", template="@/buttons-container"),
        form_region("inputs", "Document", 10, slot="contentBody"),
        PUR.plain_hidden(f"{P}_CUSTOMER_ID", 1, "inputs"),
        A.item(f"{P}_DOC_KIND", "selectList", 10, "inputs", "Kind", **REQ,
               **static_sel([("GST certificate", "GST_CERTIFICATE"), ("PAN", "PAN"), ("Agreement", "AGREEMENT"), ("KYC", "KYC"),
                             ("Purchase order", "PURCHASE_ORDER"), ("Credit application", "CREDIT_APPLICATION"), ("Other", "OTHER")])),
        text_item(f"{P}_TITLE", 20, "inputs", "Title", req=True),
        date_item(f"{P}_VALID_TO", 30, "inputs", "Valid to"),
        A.item(f"{P}_FILE", "fileUpload", 40, "inputs", "File",
               display={"displayAs": "inlineDropzone", "dropzoneTitle": "Drop a file here or browse", "dropzoneDesc": "PDF or image, up to 5 MB"},
               storage={"type": "appTempFiles", "purgeFileAt": "endOfRequest",
                        "fileTypes": "application/pdf,image/png,image/jpeg,image/webp", "maxFileSize": 5120},
               appearance={"template": "@/optional-above", "templateOptions": "#DEFAULT#"}),
        area_item(f"{P}_REMARKS", 50, "inputs", "Remarks"),
        A.button("cancel", "CANCEL", "Cancel", 10, "buttons", slot="close", action="definedByDynamicAction"),
        c("dynamicAction", "cancel-dialog", name="Cancel Dialog").add(
            g("execution", sequence=10), g("when", event="click", selectionType="button", button="@cancel"),
            c("action", "cancel", g("execution", sequence=10, fireOnInit=False), action="cancelDialog")),
        A.button("upload", "UPLOAD", "Upload", 20, "buttons", slot="next", hot=True, icon="fa-upload"),
        A.validation_fn("file-required", "File required", 10, f"return :{P}_FILE is not null;", "Choose a file to upload.",
                        item_name=f"{P}_FILE", when_button="upload"),
        A.process_code("do-upload", "Upload", 10, guarded(
            f"for f in (select blob_content, mime_type, filename, dbms_lob.getlength(blob_content) bytes from apex_application_temp_files where name = :{P}_FILE) loop\n"
            f"  insert into AFD_SAL_CUST_DOCUMENTS (company_id, customer_id, doc_kind, title, file_name, mime_type, file_size, content, valid_to, remarks)\n"
            f"  select company_id, customer_id, :{P}_DOC_KIND, :{P}_TITLE, f.filename, f.mime_type, f.bytes, f.blob_content,\n"
            f"         to_date(:{P}_VALID_TO, 'YYYY-MM-DD'), :{P}_REMARKS\n"
            f"    from AFD_SAL_CUSTOMERS where customer_id = :{P}_CUSTOMER_ID;\n"
            "end loop;"), when_button="upload", success="Document uploaded."),
        c("process", "close", name="Close dialog", type="closeDialog").add(
            g("settings", showSuccessMessages=True), g("execution", sequence=50),
            g("advanced", executionMappingIdentifier=A.exec_id(20104, "close")),
            g("serverSideCondition", whenButtonPressed="@upload")),
    ], modal=True, width="640")

    # Download: the row is read through the guard-checked view of the customer; a customer outside the user's
    # access returns nothing.
    P = "P20105"
    page(20105, "Customer document download", [
        A.region_static("body", "Download", 10, '<p>The download starts automatically. If it does not, the document is not available to you.</p>'),
        PUR.plain_hidden(f"{P}_DOCUMENT_ID", 1, "body"),
        A.process_code("download", "Download", 10,
                       f"for d in (select x.content, x.mime_type, x.file_name, x.file_size from AFD_SAL_CUST_DOCUMENTS x\n"
                       f"           where x.document_id = :{P}_DOCUMENT_ID and AFD_SAL.customer_visible(x.customer_id) = 'Y') loop\n"
                       "  sys.owa_util.mime_header(nvl(d.mime_type, 'application/octet-stream'), false);\n"
                       "  sys.htp.p('Content-Length: ' || d.file_size);\n"
                       "  sys.htp.p('Content-Disposition: attachment; filename=\"' || replace(replace(d.file_name, '\"', ''), chr(10), '') || '\"');\n"
                       "  sys.htp.p('X-Content-Type-Options: nosniff');\n"
                       "  sys.owa_util.http_header_close;\n"
                       "  sys.wpg_docload.download_file(d.content);\n"
                       "  apex_application.stop_apex_engine;\n"
                       "end loop;", point="beforeHeader"),
    ])

    P = "P20106"
    PUR.action_modal(20106, "Reassign customer",
                     f"return AFD_SAL_UI.customer_360_html(:{P}_CUSTOMER_ID);",
                     ["CUSTOMER_ID", "COMPANY_ID"],
                     [("REP_ID", "Representative", "select", True, sel(SAL_LOVS["rep_id"][0].replace("{co}", f"{P}_COMPANY_ID"))),
                      ("TERRITORY_ID", "Territory", "select", False, sel(SAL_LOVS["territory_id"][0].replace("{co}", f"{P}_COMPANY_ID"))),
                      ("PARTNER_REP_ID", "Partner / agent", "select", False, sel(SAL_LOVS["rep_id"][0].replace("{co}", f"{P}_COMPANY_ID"))),
                      ("REASON", "Reason", "textarea", True, None)],
                     [("reassign", "Reassign", f"AFD_SAL.customer_reassign(:{P}_CUSTOMER_ID, :{P}_REP_ID, :{P}_TERRITORY_ID, :{P}_PARTNER_REP_ID, :{P}_REASON);",
                       None, "Reassign this customer? The history keeps the previous assignment.", True)],
                     init=f"select company_id, rep_id, territory_id, partner_rep_id into :{P}_COMPANY_ID, :{P}_REP_ID, :{P}_TERRITORY_ID, :{P}_PARTNER_REP_ID\n"
                          f"  from AFD_SAL_CUSTOMERS_V where customer_id = :{P}_CUSTOMER_ID;")


def new_customer():
    P = "P20107"
    page(20107, "New customer", [
        head("New customer", "Legal and tax identity first; terms, addresses and contacts are added on the customer record before it is "
             "submitted for approval. Use synthetic data only in this development edition.", (20100, "Customers"), "fa-user-plus"),
        form_region("inputs", "Customer", 10),
        A.item(f"{P}_COMPANY_ID", "selectList", 10, "inputs", "Company", **REQ, **sel(MY_COMPANIES)),
        text_item(f"{P}_LEGAL_NAME", 20, "inputs", "Legal name", req=True),
        A.item(f"{P}_CUSTOMER_TYPE", "selectList", 30, "inputs", "Customer type", **REQ,
               **static_sel([("Domestic", "DOMESTIC"), ("Export", "EXPORT"), ("SEZ unit", "SEZ")])),
        A.item(f"{P}_COUNTRY_CODE", "selectList", 40, "inputs", "Country", **REQ, **sel(PUR.LOVS["country_code"][0])),
        text_item(f"{P}_STATE_CODE", 50, "inputs", "State code (GST, 2 digits)", maxlen=2),
        A.item(f"{P}_GST_REG_TYPE", "selectList", 60, "inputs", "GST registration type", **REQ,
               **static_sel([(v.replace("_", " ").title(), v) for v in SAL_DDL["AFD_SAL_CUSTOMERS"]["gst_reg_type"]["values"]])),
        text_item(f"{P}_GSTIN", 70, "inputs", "GSTIN (registered customers)", maxlen=15),
        text_item(f"{P}_PAN", 80, "inputs", "PAN", maxlen=10),
        A.item(f"{P}_CURRENCY_CODE", "selectList", 90, "inputs", "Currency", **sel(PUR.LOVS["currency_code"][0], null="Company base currency")),
        PUR.plain_hidden(f"{P}_NEW_ID", 99, "inputs", protect=False),
        A.button("create", "CREATE", "Create customer", 10, "inputs", slot="next", hot=True, icon="fa-plus"),
        A.process_code("init-values", "Initial values", 5,
                       company_default(f"{P}_COMPANY_ID") + f"\nif :{P}_COUNTRY_CODE is null then :{P}_COUNTRY_CODE := 'IN'; end if;\n"
                       f"if :{P}_CUSTOMER_TYPE is null then :{P}_CUSTOMER_TYPE := 'DOMESTIC'; end if;\n"
                       f"if :{P}_GST_REG_TYPE is null then :{P}_GST_REG_TYPE := 'REGULAR'; end if;", point="beforeHeader"),
        A.process_code("do-create", "Create customer", 10, guarded(
            f"insert into AFD_SAL_CUSTOMERS (company_id, legal_name, customer_type, country_code, state_code, gst_reg_type, gstin, pan, currency_code)\n"
            f"values (:{P}_COMPANY_ID, trim(:{P}_LEGAL_NAME), :{P}_CUSTOMER_TYPE, :{P}_COUNTRY_CODE, :{P}_STATE_CODE, :{P}_GST_REG_TYPE,\n"
            f"        :{P}_GSTIN, :{P}_PAN, coalesce(:{P}_CURRENCY_CODE, AFD_CORE.base_currency(:{P}_COMPANY_ID)))\n"
            f"returning customer_id into :{P}_NEW_ID;"), when_button="create", success="Customer created as a draft."),
        A.branch_page("goto", "Open created customer", 5, 20101, when_button="create", items={"P20101_CUSTOMER_ID": f"&{P}_NEW_ID."}, clear="20101"),
    ])


# ----------------------------------------------------------------------------------------- credit
def credit():
    rq_spec = ("request_id::hidden|request_no:Number|request_kind:Kind:status|customer_label:Customer|order_no:Order|current_limit:Current limit:money|"
               "requested_limit:Requested limit:money|current_days:Current days:num|requested_days:Requested days:num|exposure:Exposure:money|"
               "order_amount:Order amount:money|reason:Reason|req_status:Status:status|requested_by:Requested by|decided_by:Decided by|"
               "decided_at:Decided|valid_to:Valid to:date|company_name:Company")
    PUR.list_page(20406, "Credit control", "Credit override and limit-change requests. A credit controller decides; nobody decides "
                  "their own request. Exposure counts open orders and posted invoices not yet credited; no payment or receivable is recorded here.",
                  "select x.*, " + CO + " from AFD_SAL_CREDIT_REQUESTS_V x", rq_spec, "request_id",
                  open_page=20405, open_item="P20405_REQUEST_ID", create_page=20404, create_label="New credit request", icon="fa-credit-card",
                  sort="request_id",
                  extra=[PUR.link_button("exposure", "Customer exposure", 20, "report", 20407, icon="fa-tachometer",
                                         slot="rightOfInteractiveReportSearchBar"),
                         PUR.link_button("ageing", "Exposure ageing", 30, "report", 20903, icon="fa-hourglass-half",
                                         slot="rightOfInteractiveReportSearchBar")])
    nav("sales-credit", "Credit control", 45, 20406)

    P = "P20404"
    PUR.action_modal(20404, "New credit request",
                     f"return case when :{P}_CUSTOMER_ID is not null then AFD_SAL_UI.credit_html(:{P}_CUSTOMER_ID, 0, :{P}_ORDER_ID) end;",
                     ["REQUEST_KEY"],
                     [("COMPANY_ID", "Company", "select", True, sel(MY_COMPANIES)),
                      ("CUSTOMER_ID", "Customer", "select", True, sel(CUSTOMER_LOV.replace("{co}", f"{P}_COMPANY_ID"), cascade=f"{P}_COMPANY_ID")),
                      ("KIND", "Request", "select", True, static_sel([("Override for one order", "OVERRIDE"), ("Change the credit limit or days", "LIMIT_CHANGE")])),
                      ("ORDER_ID", "Order (overrides)", "select", False,
                       sel(f"select order_no || ' - ' || doc_status d, order_id r from AFD_SAL_ORDERS_V where customer_id = :{P}_CUSTOMER_ID "
                           "and doc_status in ('DRAFT','SUBMITTED','APPROVED','REJECTED') order by order_id desc", cascade=f"{P}_CUSTOMER_ID")),
                      ("REQUESTED_LIMIT", "Requested limit (customer currency)", "number", False, None),
                      ("REQUESTED_DAYS", "Requested credit days", "number", False, None),
                      ("REASON", "Reason", "textarea", True, None)],
                     [("create", "Submit request",
                       f":{P}_NEW_ID := AFD_SAL.credit_request(:{P}_CUSTOMER_ID, :{P}_KIND, :{P}_ORDER_ID, :{P}_REQUESTED_LIMIT, :{P}_REQUESTED_DAYS, "
                       f":{P}_REASON, :{P}_REQUEST_KEY);", None, None, True)],
                     init=company_default(f"{P}_COMPANY_ID") + f"\nif :{P}_CUSTOMER_ID is not null then select company_id into :{P}_COMPANY_ID "
                          f"from AFD_SAL_CUSTOMERS_V where customer_id = :{P}_CUSTOMER_ID; end if;\n"
                          f"if :{P}_ORDER_ID is not null then :{P}_KIND := 'OVERRIDE'; end if;\n"
                          f":{P}_REQUEST_KEY := 'SAL-CRQ:' || rawtohex(sys_guid());",
                     goto=(20405, "P20405_REQUEST_ID"))

    P = "P20405"
    K = f"{P}_REQUEST_ID"
    intro = f"""declare l clob;
begin
  for r in (select * from AFD_SAL_CREDIT_REQUESTS_V where request_id = :{K}) loop
    l := '<div class="af-doc-summary"><div><span>Request</span><strong>' || apex_escape.html(r.request_no) || '</strong></div>'
      || '<div><span>Kind</span><strong>' || apex_escape.html(initcap(replace(r.request_kind, '_', ' '))) || '</strong></div>'
      || '<div><span>Status</span><strong>' || AFD_SAL_UI.status_badge(r.req_status) || '</strong></div>'
      || '<div><span>Customer</span><strong>' || apex_escape.html(r.customer_label) || '</strong></div>'
      || '<div><span>Order</span><strong>' || apex_escape.html(nvl(r.order_no, '-')) || '</strong></div>'
      || '<div><span>Requested by</span><strong>' || apex_escape.html(r.requested_by) || '</strong></div>'
      || '<div><span>Current limit / days</span><strong>' || r.current_limit || ' / ' || r.current_days || '</strong></div>'
      || '<div><span>Requested limit / days</span><strong>' || nvl(to_char(r.requested_limit), '-') || ' / ' || nvl(to_char(r.requested_days), '-') || '</strong></div>'
      || '<div><span>Exposure at request</span><strong>' || r.exposure || '</strong></div></div>'
      || '<p><strong>Reason:</strong> ' || apex_escape.html(r.reason) || '</p>'
      || case when r.decision_note is not null then '<p><strong>Decision:</strong> ' || apex_escape.html(r.decision_note || ' (' || r.decided_by || ')') || '</p>' end
      || AFD_SAL_UI.credit_html(r.customer_id, 0, r.order_id);
  end loop;
  return nvl(l, '<p class="af-muted">This request is not available to you.</p>');
end;"""
    # Loaded before rendering from the guarded view; the API checks the capability and the requester again.
    decidable = (f":{P}_REQ_STATUS = 'PENDING' and AFD_SAL.has_cap_y(:{P}_COMPANY_ID, 'CREDIT_CONTROLLER') = 'Y' "
                 f"and :{P}_REQUESTED_BY <> :APP_USER")
    page(20405, "Credit request", [
        head("Credit request", "Decide on a credit override or limit change. Approving an override lets that order be confirmed once; "
             "a limit change updates the customer's credit terms.", (20406, "Credit control"), "fa-credit-card"),
        A.region_plsql("context", "Request", 10, intro, template="@/standard"),
        form_region("decide", "Decision", 20),
        PUR.plain_hidden(K, 1, "decide"),
        area_item(f"{P}_NOTE", 10, "decide", "Decision note (required)"),
        date_item(f"{P}_VALID_TO", 20, "decide", "Override valid to (optional)"),
        A.button("approve", "APPROVE", "Approve", 10, "decide", slot="next", hot=True, condition=A.cond_expr(decidable),
                 confirm="Approve this credit request?", confirm_style="warning"),
        A.button("reject", "REJECT", "Reject", 20, "decide", slot="next", condition=A.cond_expr(decidable),
                 confirm="Reject this credit request?", confirm_style="danger"),
        A.button("cancel-req", "CANCEL_REQ", "Withdraw request", 30, "decide", slot="next",
                 condition=A.cond_expr(f":{P}_REQ_STATUS = 'PENDING' and :{P}_REQUESTED_BY = :APP_USER"),
                 confirm="Withdraw this request?", confirm_style="danger"),
        PUR.plain_hidden(f"{P}_COMPANY_ID", 2, "decide"),
        PUR.plain_hidden(f"{P}_REQ_STATUS", 3, "decide"),
        PUR.plain_hidden(f"{P}_REQUESTED_BY", 4, "decide"),
        A.process_code("load", "Load request", 5,
                       f"select max(company_id), max(req_status), max(requested_by) into :{P}_COMPANY_ID, :{P}_REQ_STATUS, :{P}_REQUESTED_BY\n"
                       f"  from AFD_SAL_CREDIT_REQUESTS_V where request_id = :{K};", point="beforeHeader"),
        A.process_code("do-approve", "Approve", 10, guarded(f"AFD_SAL.credit_decide(:{K}, 'APPROVE', :{P}_NOTE, to_date(:{P}_VALID_TO, 'YYYY-MM-DD'));"),
                       when_button="approve", success="Request approved."),
        A.process_code("do-reject", "Reject", 20, guarded(f"AFD_SAL.credit_decide(:{K}, 'REJECT', :{P}_NOTE);"),
                       when_button="reject", success="Request rejected."),
        A.process_code("do-cancel", "Withdraw", 30, guarded(f"AFD_SAL.credit_cancel(:{K});"), when_button="cancel-req", success="Request withdrawn."),
        A.branch_page("stay", "Stay", 10, 20405, items={K: f"&{K}."}),
    ])

    PUR.list_page(20407, "Customer credit exposure", "Credit limit, live exposure (open orders and invoices not yet credited) and available "
                  "credit in the company currency. No payment is recorded in this edition, so exposure is provisional.",
                  "select x.*, " + CO + " from AFD_SAL_CREDIT_V x",
                  "customer_id::hidden|customer_label:Customer|lifecycle_status:Status:status|risk_class:Risk:status|currency_code:Currency|"
                  "credit_limit:Limit:money|credit_days:Days:num|credit_limit_base:Limit (base):money|exposure_base:Exposure (base):money|"
                  "available_base:Available (base):money|base_currency:Base currency|rate_note:Note|company_name:Company",
                  "customer_id", open_page=20101, open_item="P20101_CUSTOMER_ID", crumb=(20406, "Credit control"), icon="fa-tachometer")


# ----------------------------------------------------------------------------------------- shared document helpers
def visible_guard(view, key_col, K):
    """Before rendering: a document outside the user's companies or customers is refused (the views apply both)."""
    return A.process_code("visible", "Access check", 1,
                          f"if :{K} is not null then\n  declare n pls_integer;\n  begin\n"
                          f"    select count(*) into n from {view} where {key_col} = :{K};\n"
                          "    if n = 0 then raise_application_error(-20100, 'This document is not available to you.'); end if;\n"
                          "  end;\nend if;", point="beforeHeader")


def line_no_default(table, parent_col, parent_item):
    return f"(select nvl(max(line_no), 0) + 1 from {table} where {parent_col} = :{parent_item})"


def translate_lines(table, parent_col, id_col, parent_item, text_item, out_var="l_lines"):
    """PL/SQL fragment: turn "line_no:qty, ..." typed by a user into "<line id>:qty, ..." for the conversion APIs."""
    return (f"for x in (select trim(column_value) v from table(apex_string.split(:{text_item}, ',')) where trim(column_value) is not null) loop\n"
            "  if not regexp_like(x.v, '^[0-9]+ *: *[0-9]+(\\.[0-9]+)?$') then\n"
            "    raise_application_error(-20000, 'Write each line as \"line number:quantity\", separated by commas (for example 1:5, 2:10).');\n"
            "  end if;\n"
            "  declare l_id number;\n  begin\n"
            f"    select {id_col} into l_id from {table} where {parent_col} = :{parent_item}\n"
            "       and line_no = to_number(trim(substr(x.v, 1, instr(x.v, ':') - 1)));\n"
            f"    {out_var} := {out_var} || case when {out_var} is not null then ',' end || l_id || ':' || trim(substr(x.v, instr(x.v, ':') + 1));\n"
            "  exception when no_data_found then\n"
            "    raise_application_error(-20000, 'Line ' || trim(substr(x.v, 1, instr(x.v, ':') - 1)) || ' is not on this document.');\n"
            "  end;\nend loop;")


def document(pid, title, desc, crumb, icon, table, pk, doc_type, view, fields, summary_body, actions, links=(), regions=(),
             print_type=None, after=None, note_label=None, timeline_type=None, keep_items=()):
    """Sales document page: summary, header form (saved only while can('EDIT')), API actions, related regions,
    approvals timeline and related documents. actions: (ident, label, plsql, condition, confirm, goto, hot, needs_note)."""
    P = f"P{pid}"
    K = f"{P}_{pk.upper()}"
    region = "header"
    cn = can(doc_type, K)
    members = [head(title, desc, crumb, icon), visible_guard(view, pk, K), summary_region(summary_body, K)]
    members += doc_form(P, table, pk, region, title)
    members += [PUR.field(P, table, "doc_status", region, 2, kind="hidden"),
                PUR.field(P, table, "company_id", region, 3, kind="hidden")]
    for col in keep_items:
        members.append(PUR.field(P, table, col, region, 4, kind="hidden"))
    members += PUR.items_for(P, table, fields, region, f"{P}_COMPANY_ID", 20)
    note_conds = [a[3] for a in actions if len(a) > 7 and a[7]]
    members += [A.region_static("actions", "Actions", 15, None, template="@/buttons-container"),
                PUR.refresh_on_close("actions", "closed-actions", reload=True),
                PUR.plain_hidden(f"{P}_NEW_ID", 90, region, protect=False),
                *request_key(P, region),
                A.button("save", "SAVE", "Save", 10, "actions", slot="next", db_action="update",
                         condition=A.cond_expr(f":{K} is not null and {cn('EDIT')}")),
                *form_processes(pid, region)]
    if note_conds:
        members += note_region(P, " or ".join(f"({x})" for x in note_conds), note_label or
                               "Reason or comments (needed to cancel, amend, close or reject)")
    if after:
        members.append(A.process_code("after-save", "Recalculate", 20, guarded(after), when_button="save"))
    members += action_buttons(P, K, [a[:7] for a in actions])
    seq = 200
    for lk in links:
        ident, lbl, target, items, cond, icon_ = lk
        members.append(PUR.link_button(ident, lbl, seq, "actions", target, items=items, icon=icon_,
                                       condition=A.cond_expr(f":{K} is not null and {cond}")))
        seq += 10
    if print_type:
        members.append(print_button("print", 290, "actions", print_type, K, cond=f":{K} is not null and {cn('PRINT')}"))
    members.append(stay(pid, K))
    members += list(regions)
    tl = timeline_type or f"'{doc_type}'"
    members += [A.region_plsql("timeline", "Approvals and history", 80, f"return AFD_SAL_UI.timeline_html({tl}, :{K});",
                               template="@/standard", css="af-timeline-region").add(A.cond_expr(f":{K} is not null")),
                A.region_plsql("related", "Related documents", 90, f"return AFD_SAL_UI.related_html({tl}, :{K});",
                               template="@/standard").add(A.cond_expr(f":{K} is not null"))]
    return page(pid, title, members)


def money_cols(prefix=""):
    return "taxable_amount:Taxable:money|tax_amount:Tax:money|total_amount:Total:money"


# ----------------------------------------------------------------------------------------- setup
def master(list_pid, form_pid, title, table, pk, specs, sql, spec, desc, icon="fa-sliders", default=None, extra_form=(), note=None,
           can_create=None, delete=False, list_extra=()):
    PUR.list_page(list_pid, title, desc, sql, spec, pk, open_page=form_pid, open_item=f"P{form_pid}_{pk.upper()}",
                  create_page=form_pid, create_label="Add", crumb=(20150, "Sales setup"), icon=icon, default=default,
                  modal_open=True, extra=list(list_extra))
    PUR.modal_form(form_pid, title, table, pk, specs, extra=extra_form, note=note, can_create=can_create, delete=delete,
                   defaults=None)


SETUP_CARDS = [(20151, "Customer categories and groups", "Classify customers; groups drive price lists and discounts.", "fa-folder-open-o"),
               (20153, "Sales organisations", "Selling units of each company and branch.", "fa-sitemap"),
               (20155, "Sales teams", "Teams under a sales organisation.", "fa-users"),
               (20157, "Representatives", "Employees, agents, brokers, dealers and distributors with their discount limit.", "fa-id-badge"),
               (20159, "Territories", "Regions and states served.", "fa-map-o"),
               (20161, "Territory assignments", "Representatives assigned to territories.", "fa-map-marker"),
               (20163, "Sales channels", "Direct, dealer, distributor, online, export and more.", "fa-random"),
               (20165, "Credit policies", "Tolerance and overdue rules per risk class.", "fa-shield"),
               (20167, "Commission rules", "Percentage or per-unit commission by representative, item, category or customer.", "fa-percent"),
               (20190, "Sales settings", "Approval thresholds, credit check, reservation, GST and numbering behaviour.", "fa-cogs"),
               (20192, "Sales access", "Sales capabilities of each user per company.", "fa-key"),
               (20990, "AI assistant readiness", "Read-only Sales tools, disabled until an assistant is connected.", "fa-magic")]


def setup():
    page(20150, "Sales setup", [
        head("Sales setup", "Organisation, representatives, territories, channels, credit and commission policies, settings and access.",
             None, "fa-sliders"),
        A.region_static("cards", "Setup areas", 10, cards(SETUP_CARDS))])
    nav("sales-setup", "Sales setup", 90, 20150)
    st = "status:Status:status|company_name:Company"
    master(20151, 20152, "Customer categories and groups", "AFD_SAL_CUST_CATEGORIES", "category_id",
           ["company_id", "category_kind", "category_code", "category_name", "description", "status"],
           f"select x.*, {CO} from AFD_SAL_CUST_CATEGORIES x where x.{MINE}",
           "category_id::hidden|category_kind:Kind:status|category_code:Code|category_name:Name|description:Description|" + st,
           "Categories describe a customer (industry, size); groups are used by group price lists and discount rules.", "fa-folder-open-o")
    master(20153, 20154, "Sales organisations", "AFD_SAL_ORGS", "org_id",
           ["company_id", "branch_id", "org_code", "org_name", "currency_code", "status"],
           f"select x.*, (select branch_name from AFD_SAAS_BRANCHES b where b.branch_id = x.branch_id) branch_name, {CO} from AFD_SAL_ORGS x where x.{MINE}",
           "org_id::hidden|org_code:Code|org_name:Name|branch_name:Branch|currency_code:Currency|" + st,
           "Sales organisations group teams under a company and, optionally, a branch.", "fa-sitemap")
    master(20155, 20156, "Sales teams", "AFD_SAL_TEAMS", "team_id",
           ["company_id", "org_id", "team_code", "team_name", "department_id", ("manager_user", {"label": "Manager (user name)"}), "status"],
           f"select x.*, (select org_name from AFD_SAL_ORGS o where o.org_id = x.org_id) org_name, {CO} from AFD_SAL_TEAMS x where x.{MINE}",
           "team_id::hidden|team_code:Code|team_name:Name|org_name:Organisation|manager_user:Manager|" + st,
           "Teams roll up representatives for targets and reports.", "fa-users")
    master(20157, 20158, "Representatives", "AFD_SAL_REPS", "rep_id",
           ["company_id", "rep_code", "rep_name", "rep_type", ("user_name", {"label": "User name (employees who sign in)"}), "team_id",
            "email", "phone", ("max_discount_pct", {"label": "Maximum discount % (blank = company limit)"}),
            ("default_commission_pct", {"label": "Default commission %"}), "status"],
           f"select x.*, {CO} from AFD_SAL_REPS_V x where x.{MINE}",
           "rep_id::hidden|rep_code:Code|rep_name:Name|rep_type:Type:status|user_name:User|team_name:Team|email:Email|phone:Phone|"
           "max_discount_pct:Max discount %:num|default_commission_pct:Commission %:num|" + st,
           "A representative linked to a user name sees only their own customers when the company restricts representative access. "
           "Only a customer manager or administrator maintains representatives.", "fa-id-badge",
           extra_form=[A.process_code("normalize", "Normalize user name", 5, ":P20158_USER_NAME := upper(trim(:P20158_USER_NAME));")])
    master(20159, 20160, "Territories", "AFD_SAL_TERRITORIES", "territory_id",
           ["company_id", "territory_code", "territory_name", ("parent_territory_id", {"label": "Parent territory"}), "country_code",
            ("state_code", {"label": "State code (GST)"}), "status"],
           f"select x.*, (select territory_name from AFD_SAL_TERRITORIES p where p.territory_id = x.parent_territory_id) parent_name, {CO} "
           f"from AFD_SAL_TERRITORIES x where x.{MINE}",
           "territory_id::hidden|territory_code:Code|territory_name:Name|parent_name:Parent|country_code:Country|state_code:State|" + st,
           "Territories group customers by region for assignment, targets and reports.", "fa-map-o")
    master(20161, 20162, "Territory assignments", "AFD_SAL_TERRITORY_REPS", "assignment_id",
           ["company_id", "territory_id", ("rep_id", {"label": "Representative"}), "role_code", "valid_from", "valid_to"],
           f"select x.assignment_id, (select territory_name from AFD_SAL_TERRITORIES t where t.territory_id = x.territory_id) territory_name, "
           f"(select rep_label from AFD_SAL_REPS_V r where r.rep_id = x.rep_id) rep_label, x.role_code, x.valid_from, x.valid_to, {CO} "
           f"from AFD_SAL_TERRITORY_REPS x where x.{MINE}",
           "assignment_id::hidden|territory_name:Territory|rep_label:Representative|role_code:Role:status|valid_from:From:date|valid_to:To:date|company_name:Company",
           "Who covers each territory and since when.", "fa-map-marker", delete=True)
    master(20163, 20164, "Sales channels", "AFD_SAL_CHANNELS", "channel_id",
           ["company_id", "channel_code", "channel_name", "channel_kind", "status"],
           f"select x.*, {CO} from AFD_SAL_CHANNELS x where x.{MINE}",
           "channel_id::hidden|channel_code:Code|channel_name:Name|channel_kind:Kind:status|" + st,
           "Channels classify sales for reports and pricing.", "fa-random")
    master(20165, 20166, "Credit policies", "AFD_SAL_CREDIT_POLICIES", "policy_id",
           ["company_id", "risk_class", ("tolerance_pct", {"label": "Tolerance above the limit %"}),
            ("block_overdue", {"label": "Hold orders when invoices are overdue"}), ("overdue_grace_days", {"label": "Grace days"}),
            ("require_advance_pct", {"label": "Advance expected %"}), "remarks"],
           f"select x.*, {CO} from AFD_SAL_CREDIT_POLICIES x where x.{MINE}",
           "policy_id::hidden|risk_class:Risk class:status|tolerance_pct:Tolerance %:num|block_overdue:Overdue hold|"
           "overdue_grace_days:Grace days:num|require_advance_pct:Advance %:num|remarks:Remarks|company_name:Company",
           "How the credit check treats each risk class. Exposure is provisional: receivables and payments come from Finance, "
           "which is not connected in this edition.", "fa-shield")
    master(20167, 20168, "Commission rules", "AFD_SAL_COMMISSION_RULES", "rule_id",
           ["company_id", "rule_code", "rule_name", "beneficiary_type", ("rep_id", {"label": "Representative (blank = all of the type)"}),
            "scope", "item_id", ("category_id", {"label": "Item category"}), "customer_id", "calc_method",
            ("rate", {"label": "Rate (% or amount per unit)"}), "priority", "valid_from", "valid_to", "status"],
           f"select x.*, (select rep_label from AFD_SAL_REPS_V r where r.rep_id = x.rep_id) rep_label, {CO} from AFD_SAL_COMMISSION_RULES x where x.{MINE}",
           "rule_id::hidden|rule_code:Code|rule_name:Name|beneficiary_type:Beneficiary:status|rep_label:Representative|scope:Scope:status|"
           "calc_method:Method|rate:Rate:num|priority:Priority:num|valid_from:From:date|valid_to:To:date|" + st,
           "Commission accrues when an invoice is posted and reverses with credit notes and cancellations. Accruals are liabilities "
           "sent to Finance as events; nothing is paid here.", "fa-percent")

    PUR.list_page(20190, "Sales settings", "Approvals, credit check, reservation, picking, GST and document behaviour for each company.",
                  "select x.company_id, (select company_name from AFD_SAL_MY_COMPANIES_V m where m.company_id = x.company_id) company_name, "
                  "x.base_currency, x.tax_regime, x.company_gstin, x.quote_approval, x.quote_approval_amount, x.order_approval, x.order_approval_amount, "
                  "x.credit_check, x.restrict_rep_access, x.reserve_on_confirm, x.allow_backorder, x.require_picking, x.einvoice_enabled, "
                  "x.eway_threshold, x.self_approval from AFD_SAL_SETTINGS x where x." + MINE,
                  "company_id::hidden|company_name:Company|base_currency:Base currency|tax_regime:Tax regime|company_gstin:GSTIN|"
                  "quote_approval:Quotation approval|quote_approval_amount:Above:money|order_approval:Order approval|order_approval_amount:Above:money|"
                  "credit_check:Credit check:status|restrict_rep_access:Restricted reps|reserve_on_confirm:Reserve on confirm|"
                  "allow_backorder:Backorders|require_picking:Picking required|einvoice_enabled:E-invoice readiness|eway_threshold:E-way threshold:money|"
                  "self_approval:Self approval",
                  "company_id", open_page=20191, open_item="P20191_COMPANY_ID", modal_open=True, crumb=(20150, "Sales setup"), icon="fa-cogs",
                  extra=[A.button("defaults", "DEFAULTS", "Create missing defaults", 20, "report", slot="rightOfInteractiveReportSearchBar",
                                  icon="fa-plus", validate=False),
                         A.process_code("do-defaults", "Create missing defaults", 10,
                                        guarded("for c in (select company_id from AFD_SAL_MY_COMPANIES_V where is_admin = 'Y') loop\n"
                                                "  AFD_SAL.ensure_settings(c.company_id);\nend loop;"),
                                        when_button="defaults", success="Settings checked for every company you administer.")])
    PUR.modal_form(20191, "Sales settings", "AFD_SAL_SETTINGS", "company_id",
                   [("base_currency", {"kind": "display", "label": "Base currency"}), "tax_regime",
                    ("company_gstin", {"label": "Company GSTIN"}), ("company_state_code", {"label": "Company state code (GST)"}),
                    ("company_pan", {"label": "Company PAN"}), ("lut_reference", {"label": "LUT reference (zero-rated exports)"}),
                    ("gstin_validation", {"label": "GSTIN validation"}),
                    ("quote_approval", {"label": "Quotation approval"}), ("quote_approval_amount", {"label": "Quotations above (base currency)"}),
                    ("order_approval", {"label": "Order approval"}), ("order_approval_amount", {"label": "Orders above (base currency)"}),
                    ("invoice_approval", {"label": "Approve invoices before posting"}), ("return_approval", {"label": "Approve returns"}),
                    ("note_approval", {"label": "Approve credit and debit notes"}), "approval_fallback",
                    ("max_rep_discount_pct", {"label": "Representative discount limit %"}), ("credit_check", {"label": "Credit check"}),
                    ("restrict_rep_access", {"label": "Representatives see only their customers"}),
                    ("reserve_on_confirm", {"label": "Reserve stock when an order is confirmed"}),
                    ("allow_backorder", {"label": "Allow backorders"}), ("require_picking", {"label": "Pick before delivery"}),
                    ("reservation_days", {"label": "Reservation validity (days)"}), ("quote_validity_days", {"label": "Quotation validity (days)"}),
                    ("return_window_days", {"label": "Return window (days)"}), ("invoice_round_off", {"label": "Invoice round-off"}),
                    ("einvoice_enabled", {"label": "Prepare e-invoice payloads (no government call)"}),
                    ("eway_threshold", {"label": "E-way bill threshold (consignment value)"}),
                    ("default_warehouse_id", {"label": "Default dispatch warehouse"}), ("default_payment_term_id", {"label": "Default payment term"}),
                    "invoice_terms", ("self_approval", {"label": "Allow approving own documents (single-user evaluation only)"})],
                   can_create="1 = 0", note="Only an administrator of the company can change these settings. E-invoice and e-way bill "
                   "options prepare development payloads only; IRNs and e-way bill numbers are entered by a user after registration outside this system.")
    master(20192, 20193, "Sales access", "AFD_SEC_USER_ACCESS", "access_id",
           [("company_id", {"lov": (ADMIN_COMPANIES, False)}), ("user_name", {"label": "User name (as used to sign in)"}),
            ("capability", {"kind": "static"}), ("role_id", {"label": "Approval role"}), "status", ("module_code", {"kind": "hidden"})],
           "select x.access_id, x.user_name, x.capability, (select role_name from AFD_SAAS_ROLES r where r.role_id = x.role_id) role_name, "
           "x.status, " + CO + " from AFD_SEC_USER_ACCESS x where x.module_code = 'SALES' and x." + MINE,
           "access_id::hidden|user_name:User|capability:Capability:status|role_name:Approval role|" + st,
           "Sales capabilities per user and company. Only a Sales administrator of the company can change them, and nobody can "
           "raise their own access.", "fa-key",
           extra_form=[A.process_code("normalize", "Normalize user name", 5, ":P20193_USER_NAME := upper(trim(:P20193_USER_NAME));\n"
                                      ":P20193_MODULE_CODE := 'SALES';"),
                       A.process_code("module", "Sales module", 25, ":P20193_MODULE_CODE := 'SALES';", point="beforeHeader")])
    acc = LAST[20193]
    set_lov_static(acc, "P20193_CAPABILITY", CAPABILITIES)
    A.write_page(acc)
    ai_page()


def set_lov_static(p, ident, pairs):
    for m in p.members:
        if getattr(m, "kind", None) == "pageItem" and m.ident == ident:
            m.members = [x for x in m.members if getattr(x, "name", None) != "lov"]
            m.add(g("lov", type="staticValues", staticValues="STATIC2:" + ",".join(f"{a};{b}" for a, b in pairs),
                    displayExtraValues=False, displayNullValue=True, nullDisplayValue="- Select -"))
            return
    raise KeyError(ident)


def ai_page():
    P = "P20990"
    catalog = ("declare l clob := '<table class=\"af-print-table\"><thead><tr><th>Tool</th><th>Description</th><th>Access</th>"
               "<th>Needs</th><th>Status</th></tr></thead><tbody>';\nbegin\n"
               "  for t in (select * from AFD_AI_TOOLS where module_code = 'SALES' order by tool_code) loop\n"
               "    l := l || '<tr><td><strong>' || apex_escape.html(t.tool_name) || '</strong><br><code>' || apex_escape.html(t.tool_code) "
               "|| '</code></td><td>' || apex_escape.html(t.description) || '</td><td>' || apex_escape.html(initcap(t.access_mode)) "
               "|| '</td><td>' || apex_escape.html(initcap(replace(t.required_capability, '_', ' '))) || '</td><td>' "
               "|| AFD_SAL_UI.status_badge(t.status) || '</td></tr>';\n"
               "  end loop;\n  return l || '</tbody></table>';\nend;")
    status = ("return '<div class=\"af-callout af-callout--info\"><div><strong>Assistant status: '"
              " || apex_escape.html(initcap(replace(AFD_AI.assistant_status, '_', ' '))) || '.</strong> '"
              " || apex_escape.html(AFD_AI.assistant_status_text) || ' Sales tools only read data the user may already see; an assistant "
              "can never create, approve, price, post or send a Sales document.</div></div>';")
    result = (f"begin\n  if :{P}_RESULT is null then return '<p>Choose a tool and a company, then run a preview.</p>'; end if;\n"
              f"  return '<pre class=\"af-json\">' || apex_escape.html(:{P}_RESULT) || '</pre>';\nend;")
    tool_lov = ("select tool_name || ' (' || tool_code || ')' d, tool_code r from AFD_AI_TOOLS where status = 'ENABLED' "
                "and access_mode = 'READ' and module_code = 'SALES' order by tool_code")
    log_sql = ("select l.call_id, l.called_at, l.called_by, l.tool_code, l.channel, l.outcome, l.result_rows, l.duration_ms, l.message, "
               "(select company_name from AFD_SAL_MY_COMPANIES_V m where m.company_id = l.company_id) company_name "
               "from AFD_AI_CALL_LOG l where l.tool_code in (select tool_code from AFD_AI_TOOLS where module_code = 'SALES') "
               "and (l.company_id in (select company_id from AFD_SAL_MY_COMPANIES_V) or (l.company_id is null and l.called_by = :APP_USER))")
    page(20990, "Sales AI readiness", [
        head("AI assistant readiness", "Read-only Sales tools an assistant could use later, with company and customer checks and a call log. "
             "No AI service is connected and nothing is sent outside the database.", (20150, "Sales setup"), "fa-magic"),
        A.region_plsql("status", "Status", 5, status),
        A.region_plsql("catalog", "Tool catalog", 10, catalog, template="@/standard"),
        A.region_static("preview", "Preview a tool call", 20, None, template="@/standard", css="af-form"),
        A.item(f"{P}_TOOL", "selectList", 10, "preview", "Tool", **FLD, **sel(tool_lov), validation={"valueRequired": True}),
        A.item(f"{P}_COMPANY", "selectList", 20, "preview", "Company", **FLD, **sel(MY_COMPANIES), validation={"valueRequired": True}),
        A.item(f"{P}_ARGS", "textarea", 30, "preview", "Arguments (JSON object)",
               appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#", "height": 3},
               validation={"maxLength": 4000}, default={"type": "static", "staticValue": "{}"}),
        PUR.plain_hidden(f"{P}_RESULT", 40, "preview", protect=False),
        A.button("run", "RUN", "Run preview", 10, "preview", slot="next", hot=True, icon="fa-play"),
        A.process_code("do-run", "Run preview", 10,
                       f":{P}_RESULT := dbms_lob.substr(AFD_AI.invoke(:{P}_TOOL, to_number(:{P}_COMPANY), "
                       f"nvl(:{P}_ARGS, '{{}}'), 'PREVIEW'), 30000, 1);", when_button="run"),
        A.region_plsql("result", "Result", 30, result, template="@/standard"),
        PUR.ir("log", "Call log", 40, log_sql,
               "call_id::hidden|called_at:Called:ts|called_by:User|tool_code:Tool|channel:Channel|outcome:Outcome:status|"
               "result_rows:Rows:num|duration_ms:Milliseconds:num|message:Message|company_name:Company",
               "call_id", sort="called_at", pid=20990)])


# ----------------------------------------------------------------------------------------- pricing
PRICING_CARDS = [(20201, "Price lists", "Standard, group, customer and promotional price lists.", "fa-list-alt"),
                 (20205, "Discount rules", "Quantity and value discounts by customer, group, item or category.", "fa-percent"),
                 (20207, "Item sales tax", "HSN/SAC, sales tax code, cess, minimum price and sellable flag per item.", "fa-balance-scale"),
                 (20210, "Price check", "The price, discount and limits that would apply to a customer today.", "fa-search"),
                 (20211, "Price history", "Every price change with old and new values.", "fa-history")]


def pricing():
    page(20200, "Pricing", [
        head("Pricing", "Price lists, discount rules, item tax and price checks. Prices are copied onto each document line when it is "
             "priced, so later changes never alter issued quotations, orders or invoices.", None, "fa-tags"),
        A.region_static("cards", "Pricing areas", 10, cards(PRICING_CARDS))])
    nav("sales-pricing", "Pricing", 80, 20200)
    PUR.list_page(20201, "Price lists", "Price lists by scope and priority. A customer list wins over a group list, which wins over the standard list.",
                  f"select x.*, (select category_name from AFD_SAL_CUST_CATEGORIES g where g.category_id = x.customer_group_id) group_name, "
                  f"(select customer_label from AFD_SAL_CUSTOMERS_V c where c.customer_id = x.customer_id) customer_label, "
                  f"(select count(*) from AFD_SAL_PRICE_LINES l where l.price_list_id = x.price_list_id) line_count, {CO} "
                  f"from AFD_SAL_PRICE_LISTS x where x.{MINE}",
                  "price_list_id::hidden|list_code:Code|list_name:Name|list_scope:Scope:status|group_name:Group|customer_label:Customer|"
                  "currency_code:Currency|tax_inclusive:Tax inclusive|priority:Priority:num|valid_from:From:date|valid_to:To:date|line_count:Lines:num|"
                  "status:Status:status|company_name:Company",
                  "price_list_id", open_page=20202, open_item="P20202_PRICE_LIST_ID", create_page=20202, create_label="New price list",
                  crumb=(20200, "Pricing"), icon="fa-list-alt")
    P = "P20202"
    K = f"{P}_PRICE_LIST_ID"
    region = "header"
    co = f"{P}_COMPANY_ID"
    T = "AFD_SAL_PRICE_LISTS"
    pm = f"AFD_SAL.has_cap_y(:{co}, 'PRICING_MANAGER') = 'Y'"
    members = [head("Price list", "Header and price lines. Only a pricing manager changes prices; every change is kept in the price history.",
                    (20201, "Price lists"), "fa-list-alt")]
    members += doc_form(P, T, "price_list_id", region, "Price list")
    members += PUR.items_for(P, T, ["company_id", "list_code", "list_name", "list_scope", "customer_group_id", "customer_id", "currency_code",
                                    ("tax_inclusive", {"label": "Prices include tax"}), ("priority", {"label": "Priority (lower wins)"}),
                                    "valid_from", "valid_to", "status", "remarks"], region, co, 20)
    members += [A.region_static("actions", "Actions", 15, None, template="@/buttons-container"),
                A.button("save", "SAVE", "Save", 10, "actions", slot="next", db_action="update", condition=A.cond_expr(f":{K} is not null and {pm}")),
                A.button("create", "CREATE", "Create", 20, "actions", slot="next", hot=True, db_action="insert", condition=A.cond_expr(f":{K} is null")),
                *form_processes(20202, region, allow_insert=True),
                A.process_code("defaults", "Defaults", 20, f"if :{K} is null then\n  {company_default(co)}\n"
                               f"  if :{P}_LIST_SCOPE is null then :{P}_LIST_SCOPE := 'STANDARD'; end if;\n"
                               f"  if :{P}_STATUS is null then :{P}_STATUS := 'DRAFT'; end if;\n"
                               f"  if :{P}_TAX_INCLUSIVE is null then :{P}_TAX_INCLUSIVE := 'N'; end if;\n"
                               f"  if :{P}_PRIORITY is null then :{P}_PRIORITY := 100; end if;\n"
                               f"  if :{P}_CURRENCY_CODE is null then select max(base_currency) into :{P}_CURRENCY_CODE from AFD_SAL_MY_COMPANIES_V where company_id = :{co}; end if;\n"
                               "end if;", point="beforeHeader"),
                A.branch_page("stay", "Stay", 10, 20202, items={K: f"&{K}."}),
                lines_ir("lines", "Price lines", 40,
                         f"select price_line_id, item_code, item_name, unit_code, min_qty, unit_price, min_price, max_discount_pct, valid_from, valid_to, status "
                         f"from AFD_SAL_PRICE_LINES_V where price_list_id = :{K}",
                         "price_line_id::hidden|item_code:Item|item_name:Item name|unit_code:Unit|min_qty:From quantity:num|unit_price:Price:money|"
                         "min_price:Minimum price:money|max_discount_pct:Max discount %:num|valid_from:From:date|valid_to:To:date|status:Status:status",
                         "price_line_id", K, 20202, link=(20203, {"P20203_PRICE_LINE_ID": "\\#PRICE_LINE_ID#\\", "P20203_PRICE_LIST_ID": f"&{K}."})),
                add_button("add-line", "Add price", "lines", 20203, {"P20203_PRICE_LIST_ID": f"&{K}."}, f":{K} is not null and {pm}"),
                PUR.refresh_on_close("lines", ident="closed-lines", reload=True)]
    p = page(20202, "Price list", members)
    set_condition(p, [f"{P}_COMPANY_ID"], f":{K} is null")
    A.write_page(p)
    PUR.modal_form(20203, "Price line", "AFD_SAL_PRICE_LINES", "price_line_id",
                   [("item_id", {"lov": sellable_items(f"P20203_COMPANY_ID")}), "unit_id", ("min_qty", {"label": "From quantity"}),
                    ("unit_price", {"label": "Price (in the list currency)"}), ("min_price", {"label": "Minimum selling price"}),
                    ("max_discount_pct", {"label": "Maximum discount %"}), "valid_from", "valid_to", "status"],
                   parent=("price_list_id", "AFD_SAL_PRICE_LISTS", "price_list_id"),
                   defaults={"min_qty": "1", "status": "'ACTIVE'"}, width="720",
                   extra=[PUR.set_on_change("unit-from-item", "P20203_ITEM_ID", "P20203_UNIT_ID",
                                            "select nvl(sales_unit_id, base_unit_id) from AFD_ITEMS where item_id = :P20203_ITEM_ID", "P20203_ITEM_ID")])
    PUR.list_page(20205, "Discount rules", "Automatic discounts. The best matching rule applies; a representative's own discount comes on top "
                  "within their limit, and anything beyond the limits needs approval.",
                  f"select x.*, (select customer_label from AFD_SAL_CUSTOMERS_V c where c.customer_id = x.customer_id) customer_label, "
                  f"(select item_name from AFD_ITEMS i where i.item_id = x.item_id) item_name, {CO} from AFD_SAL_DISCOUNT_RULES x where x.{MINE}",
                  "rule_id::hidden|rule_code:Code|rule_name:Name|scope:Scope:status|customer_label:Customer|item_name:Item|basis:Basis|"
                  "min_value:From:num|discount_pct:Discount %:num|is_promotion:Promotion|valid_from:From:date|valid_to:To:date|status:Status:status|company_name:Company",
                  "rule_id", open_page=20206, open_item="P20206_RULE_ID", create_page=20206, create_label="Add", modal_open=True,
                  crumb=(20200, "Pricing"), icon="fa-percent")
    PUR.modal_form(20206, "Discount rule", "AFD_SAL_DISCOUNT_RULES", "rule_id",
                   ["company_id", "rule_code", "rule_name", "scope", "customer_id", "customer_group_id", "item_id",
                    ("category_id", {"label": "Item category"}), ("basis", {"label": "Basis"}), ("min_value", {"label": "From quantity or value"}),
                    "discount_pct", ("is_promotion", {"label": "Promotion"}), "valid_from", "valid_to", "status"],
                   defaults={"scope": "'ALL'", "basis": "'QTY'", "min_value": "0", "is_promotion": "'N'", "status": "'ACTIVE'"})
    PUR.list_page(20207, "Item sales tax", "Sales HSN/SAC, tax code, cess, minimum price and whether an item may be sold.",
                  "select x.item_id, i.item_code, i.item_name, x.hsn_sac_code, (select tax_code from AFD_CFG_TAX_CODES t where t.tax_id = x.sales_tax_id) tax_code, "
                  "x.cess_pct, x.min_sell_price, x.min_price_currency, x.is_sellable, x.exempt_reason, " + CO +
                  " from AFD_SAL_ITEM_TAX x join AFD_ITEMS i on i.item_id = x.item_id where x." + MINE,
                  "item_id::hidden|item_code:Item|item_name:Item name|hsn_sac_code:HSN/SAC|tax_code:Tax code|cess_pct:Cess %:num|"
                  "min_sell_price:Minimum price:money|min_price_currency:Currency|is_sellable:Sellable|exempt_reason:Exemption|company_name:Company",
                  "item_id", open_page=20208, open_item="P20208_ITEM_ID", create_page=20209, create_label="Add item", modal_open=True,
                  crumb=(20200, "Pricing"), icon="fa-balance-scale")
    PUR.modal_form(20208, "Item sales tax", "AFD_SAL_ITEM_TAX", "item_id",
                   [("hsn_sac_code", {"label": "HSN/SAC code"}), ("sales_tax_id", {"label": "Sales tax code"}), ("cess_pct", {"label": "Cess %"}),
                    ("min_sell_price", {"label": "Minimum selling price"}), ("min_price_currency", {"label": "Currency of the minimum price"}),
                    ("is_sellable", {"label": "Can be sold"}), ("exempt_reason", {"label": "Exemption reason (nil-rated or exempt supplies)"})],
                   can_create="1 = 0", company_from="select company_id from AFD_ITEMS where item_id = :P20208_ITEM_ID")
    P = "P20209"
    PUR.action_modal(20209, "Add item sales tax", None, [],
                     [("COMPANY_ID", "Company", "select", True, sel(MY_COMPANIES)),
                      ("ITEM_ID", "Item", "select", True, sel("select item_name || ' (' || item_code || ')' d, item_id r from AFD_ITEMS i "
                                                              f"where company_id = :{P}_COMPANY_ID and status = 'ACTIVE' and not exists "
                                                              "(select 1 from AFD_SAL_ITEM_TAX t where t.item_id = i.item_id) order by 1",
                                                              cascade=f"{P}_COMPANY_ID")),
                      ("HSN", "HSN/SAC code", "text", False, None),
                      ("TAX_ID", "Sales tax code", "select", False, sel(SAL_LOVS.get("tax_id", PUR.LOVS["tax_id"])[0].replace("{co}", f"{P}_COMPANY_ID"),
                                                                       cascade=f"{P}_COMPANY_ID"))],
                     [("add", "Add", f"insert into AFD_SAL_ITEM_TAX (item_id, company_id, hsn_sac_code, sales_tax_id, is_sellable)\n"
                                     f"values (:{P}_ITEM_ID, :{P}_COMPANY_ID, :{P}_HSN, :{P}_TAX_ID, 'Y');", None, None, True)],
                     init=company_default(f"{P}_COMPANY_ID"))
    P = "P20210"
    page(20210, "Price check", [
        head("Price check", "The price, rule discount, minimum price and discount limit that would apply to this customer and quantity today. "
             "Nothing is saved.", (20200, "Pricing"), "fa-search"),
        form_region("inputs", "Check", 10),
        A.item(f"{P}_COMPANY_ID", "selectList", 10, "inputs", "Company", **REQ, **sel(MY_COMPANIES)),
        A.item(f"{P}_CUSTOMER_ID", "selectList", 20, "inputs", "Customer", **REQ,
               **sel(CUSTOMER_LOV.replace("{co}", f"{P}_COMPANY_ID"), cascade=f"{P}_COMPANY_ID")),
        A.item(f"{P}_ITEM_ID", "selectList", 30, "inputs", "Item", **REQ, **sel(sellable_items(f"{P}_COMPANY_ID")[0], cascade=f"{P}_COMPANY_ID")),
        A.item(f"{P}_UNIT_ID", "selectList", 40, "inputs", "Unit", **REQ, **sel(PUR.LOVS["unit_id"][0])),
        num_item(f"{P}_QTY", 50, "inputs", "Quantity", req=True),
        A.item(f"{P}_CURRENCY", "selectList", 60, "inputs", "Currency", **REQ, **sel(PUR.LOVS["currency_code"][0])),
        PUR.set_on_change("unit-from-item", f"{P}_ITEM_ID", f"{P}_UNIT_ID",
                          f"select nvl(sales_unit_id, base_unit_id) from AFD_ITEMS where item_id = :{P}_ITEM_ID", f"{P}_ITEM_ID"),
        PUR.set_on_change("cur-from-customer", f"{P}_CUSTOMER_ID", f"{P}_CURRENCY",
                          f"select currency_code from AFD_SAL_CUSTOMERS_V where customer_id = :{P}_CUSTOMER_ID", f"{P}_CUSTOMER_ID"),
        PUR.plain_hidden(f"{P}_RESULT", 90, "inputs", protect=False),
        A.button("check", "CHECK", "Check price", 10, "inputs", slot="next", hot=True, icon="fa-search"),
        A.process_code("init-values", "Initial values", 5, company_default(f"{P}_COMPANY_ID") + f"\nif :{P}_QTY is null then :{P}_QTY := 1; end if;",
                       point="beforeHeader"),
        A.process_code("do-check", "Check price", 10, guarded(
            f":{P}_RESULT := dbms_lob.substr(AFD_SAL_PRICE.quote_price_json(:{P}_COMPANY_ID, :{P}_CUSTOMER_ID, :{P}_ITEM_ID, :{P}_UNIT_ID, "
            f"to_number(:{P}_QTY), :{P}_CURRENCY), 4000, 1);"), when_button="check"),
        A.region_plsql("result", "Result", 20,
                       f"declare l clob;\nbegin\n  if :{P}_RESULT is null then return '<p>Choose a customer and item, then check the price.</p>'; end if;\n"
                       f"  for r in (select * from json_table(:{P}_RESULT, '$' columns (price number path '$.price', list_price number path '$.list_price',\n"
                       "             src varchar2(30) path '$.source', price_list varchar2(30) path '$.price_list', min_price number path '$.min_price',\n"
                       "             max_disc number path '$.max_discount_pct', incl varchar2(1) path '$.tax_inclusive', rule_pct number path '$.rule_discount_pct'))) loop\n"
                       "    l := '<div class=\"af-doc-summary\">' || '<div><span>Price</span><strong>' || nvl(to_char(r.price), 'no price') || '</strong></div>'\n"
                       "      || '<div><span>List price</span><strong>' || nvl(to_char(r.list_price), '-') || '</strong></div>'\n"
                       "      || '<div><span>Source</span><strong>' || apex_escape.html(nvl(r.src, '-')) || '</strong></div>'\n"
                       "      || '<div><span>Price list</span><strong>' || apex_escape.html(nvl(r.price_list, '-')) || '</strong></div>'\n"
                       "      || '<div><span>Rule discount</span><strong>' || nvl(r.rule_pct, 0) || '%</strong></div>'\n"
                       "      || '<div><span>Minimum price</span><strong>' || nvl(to_char(r.min_price), '-') || '</strong></div>'\n"
                       "      || '<div><span>Maximum discount</span><strong>' || nvl(to_char(r.max_disc), '-') || '%</strong></div>'\n"
                       "      || '<div><span>Tax inclusive</span><strong>' || apex_escape.html(nvl(r.incl, 'N')) || '</strong></div></div>';\n"
                       "  end loop;\n  return l;\nend;", template="@/standard"),
    ])
    PUR.list_page(20211, "Price history", "Every created, changed and deleted price line with old and new values.",
                  "select h.history_id, h.changed_at, (select list_code from AFD_SAL_PRICE_LISTS l where l.price_list_id = h.price_list_id) list_code, "
                  "i.item_code, i.item_name, h.change_kind, h.old_price, h.new_price, h.old_min_price, h.new_min_price, h.old_valid_from, h.new_valid_from, "
                  "h.old_valid_to, h.new_valid_to, h.changed_by, (select company_name from AFD_SAL_MY_COMPANIES_V m where m.company_id = h.company_id) company_name "
                  "from AFD_SAL_PRICE_HISTORY h join AFD_ITEMS i on i.item_id = h.item_id where h.company_id in (select company_id from AFD_SAL_MY_COMPANIES_V)",
                  "history_id::hidden|changed_at:Changed:ts|list_code:Price list|item_code:Item|item_name:Item name|change_kind:Change:status|"
                  "old_price:Old price:money|new_price:New price:money|old_min_price:Old minimum:money|new_min_price:New minimum:money|"
                  "old_valid_from:Old from:date|new_valid_from:New from:date|old_valid_to:Old to:date|new_valid_to:New to:date|changed_by:By|company_name:Company",
                  "history_id", crumb=(20200, "Pricing"), icon="fa-history", sort="history_id")


# ----------------------------------------------------------------------------------------- enquiries
def new_doc_modal(pid, title, fields, code, goto, init="", intro=None):
    """Create a document on its own page and open it (full page, not a dialog)."""
    P = f"P{pid}"
    PUR.action_modal(pid, title, intro, ["REQUEST_KEY"], fields, [("create", "Create", code, None, None, True)],
                     init=company_default(f"{P}_COMPANY_ID") + "\n" + init + f"\n:{P}_REQUEST_KEY := 'SAL-NEW{pid}:' || rawtohex(sys_guid());",
                     goto=goto)


def co_field(P):
    return ("COMPANY_ID", "Company", "select", True, sel(MY_COMPANIES))


def cust_field(P, active_only=False, label="Customer"):
    q = CUSTOMER_LOV.replace("{co}", f"{P}_COMPANY_ID")
    if active_only:
        q = q.replace("lifecycle_status not in ('INACTIVE','REJECTED')", "lifecycle_status = 'ACTIVE'")
    return ("CUSTOMER_ID", label, "select", True, sel(q, cascade=f"{P}_COMPANY_ID"))


def enquiries():
    PUR.list_page(20300, "Enquiries", "Customer and prospect enquiries before a quotation. Probability-weighted values are pipeline, never revenue.",
                  f"select x.*, {CO} from AFD_SAL_ENQUIRIES_V x",
                  "enquiry_id::hidden|enquiry_no:Number|enquiry_date:Date:date|party_name:Customer or prospect|contact_name:Contact|source:Source|"
                  "rep_name:Representative|requirement:Requirement|required_by:Required by:date|currency_code:Currency|expected_value:Expected value:money|"
                  "probability_pct:Probability %:num|expected_close:Expected close:date|doc_status:Status:status|lost_reason:Lost reason|"
                  "line_count:Lines:num|quote_no:Quotation|company_name:Company",
                  "enquiry_id", open_page=20301, open_item="P20301_ENQUIRY_ID", create_page=20304, create_label="New enquiry",
                  icon="fa-question-circle-o", sort="enquiry_id",
                  default=["enquiry_no", "enquiry_date", "party_name", "requirement", "expected_value", "probability_pct", "doc_status", "quote_no"])
    nav("sales-enquiries", "Enquiries", 30, 20300)
    P = "P20304"
    new_doc_modal(20304, "New enquiry",
                  [co_field(P), ("CUSTOMER_ID", "Customer (leave blank for a prospect)", "select", False,
                                 sel(CUSTOMER_LOV.replace("{co}", f"{P}_COMPANY_ID"), cascade=f"{P}_COMPANY_ID")),
                   ("PROSPECT", "Prospect name", "text", False, None), ("CONTACT", "Contact name", "text", False, None),
                   ("SOURCE", "Source", "select", True, static_sel([(v.title(), v) for v in SAL_DDL["AFD_SAL_ENQUIRIES"]["source"]["values"]])),
                   ("REQUIREMENT", "Requirement", "textarea", True, None),
                   ("CURRENCY", "Currency", "select", False, sel(PUR.LOVS["currency_code"][0], null="Company base currency"))],
                  f"insert into AFD_SAL_ENQUIRIES (company_id, customer_id, prospect_name, contact_name, source, requirement, currency_code)\n"
                  f"values (:{P}_COMPANY_ID, :{P}_CUSTOMER_ID, :{P}_PROSPECT, :{P}_CONTACT, :{P}_SOURCE, :{P}_REQUIREMENT,\n"
                  f"        coalesce(:{P}_CURRENCY, AFD_CORE.base_currency(:{P}_COMPANY_ID)))\n"
                  f"returning enquiry_id into :{P}_NEW_ID;",
                  (20301, "P20301_ENQUIRY_ID"),
                  init=f"if :{P}_SOURCE is null then :{P}_SOURCE := 'DIRECT'; end if;")
    pid, P = 20301, "P20301"
    K = f"{P}_ENQUIRY_ID"
    cn = can("SALES_ENQUIRY", K)
    sm = summary("AFD_SAL_ENQUIRIES_V", "enquiry_id", K, [
        ("Number", f"{H}(d.enquiry_no)"), ("Status", "AFD_SAL_UI.status_badge(d.doc_status)"), ("Customer or prospect", f"{H}(d.party_name)"),
        ("Representative", f"{H}(d.rep_name)"), ("Expected value", money("d.expected_value", "d.currency_code")),
        ("Quotation", f"{H}(nvl(d.quote_no, '-'))")])
    document(pid, "Enquiry", "Requirement, expected value and lines. Quote it for a customer, or record why it was lost.",
             (20300, "Enquiries"), "fa-question-circle-o", "AFD_SAL_ENQUIRIES", "enquiry_id", "SALES_ENQUIRY", "AFD_SAL_ENQUIRIES_V",
             [("enquiry_no", {"kind": "display", "label": "Number"}), "enquiry_date", "customer_id", "prospect_name", "contact_name",
              "contact_email", "contact_phone", "source", ("rep_id", {"label": "Representative"}), "territory_id", "requirement", "required_by",
              "currency_code", "expected_value", ("probability_pct", {"label": "Probability %"}), "expected_close"],
             sm,
             [("cancel", "Cancel enquiry", f"AFD_SAL_DOC.enquiry_cancel(:{K}, :{P}_ACTION_NOTE);", cn("EDIT"), "Cancel this enquiry?", None, False, True),
              ("reopen", "Reopen", f"AFD_SAL_DOC.enquiry_reopen(:{K});", cn("REOPEN"), None, None)],
             links=[("quote", "Create quotation", 20305, {"P20305_ENQUIRY_ID": f"&{K}."}, cn("EDIT"), "fa-file-text-o"),
                    ("lost", "Mark lost", 20303, {"P20303_ENQUIRY_ID": f"&{K}."}, cn("LOST"), "fa-thumbs-o-down")],
             regions=[lines_ir("lines", "Enquiry lines", 40,
                               f"select l.enquiry_line_id, l.line_no, (select item_code from AFD_ITEMS i where i.item_id = l.item_id) item_code, l.description, "
                               f"(select unit_code from AFD_CFG_UNITS u where u.unit_id = l.unit_id) unit_code, l.quantity, l.target_price, l.required_by "
                               f"from AFD_SAL_ENQUIRY_LINES l where l.enquiry_id = :{K} and exists (select 1 from AFD_SAL_ENQUIRIES_V v where v.enquiry_id = l.enquiry_id)",
                               "enquiry_line_id::hidden|line_no:Line:num|item_code:Item|description:Description|unit_code:Unit|quantity:Quantity:num|"
                               "target_price:Target price:money|required_by:Required by:date",
                               "enquiry_line_id", K, pid, link=(20302, {"P20302_ENQUIRY_LINE_ID": "\\#ENQUIRY_LINE_ID#\\", "P20302_ENQUIRY_ID": f"&{K}."})),
                      add_button("add-line", "Add line", "lines", 20302, {"P20302_ENQUIRY_ID": f"&{K}."}, cn("EDIT")),
                      PUR.refresh_on_close("lines", ident="closed-lines", reload=True)])
    PUR.modal_form(20302, "Enquiry line", "AFD_SAL_ENQUIRY_LINES", "enquiry_line_id",
                   [("item_id", {"label": "Item (optional for new requirements)", "req": False}), "description", "unit_id", "quantity",
                    "target_price", "required_by", ("line_no", {"kind": "hidden"})],
                   parent=("enquiry_id", "AFD_SAL_ENQUIRIES", "enquiry_id"),
                   defaults={"line_no": line_no_default("AFD_SAL_ENQUIRY_LINES", "enquiry_id", "P20302_ENQUIRY_ID")},
                   width="720", delete=True,
                   extra=[PUR.set_on_change("unit-from-item", "P20302_ITEM_ID", "P20302_UNIT_ID",
                                            "select nvl(sales_unit_id, base_unit_id) from AFD_ITEMS where item_id = :P20302_ITEM_ID", "P20302_ITEM_ID"),
                          PUR.set_on_change("desc-from-item", "P20302_ITEM_ID", "P20302_DESCRIPTION",
                                            "select item_name from AFD_ITEMS where item_id = :P20302_ITEM_ID", "P20302_ITEM_ID")])
    P = "P20303"
    PUR.action_modal(20303, "Mark enquiry lost", None, ["ENQUIRY_ID"],
                     [("REASON", "Reason", "select", True,
                       static_sel([(v.replace("_", " ").title(), v) for v in SAL_DDL["AFD_SAL_ENQUIRIES"]["lost_reason"]["values"]])),
                      ("REMARKS", "Remarks", "textarea", False, None)],
                     [("lost", "Mark lost", f"AFD_SAL_DOC.enquiry_lost(:{P}_ENQUIRY_ID, :{P}_REASON, :{P}_REMARKS);", None,
                       "Mark this enquiry as lost?", True)])
    P = "P20305"
    PUR.action_modal(20305, "Quote enquiry",
                     f"return '<p>Lines with an item are copied to a new draft quotation and priced from the customer''s price list.</p>';",
                     ["ENQUIRY_ID", "COMPANY_ID", "REQUEST_KEY"],
                     [cust_field(P, active_only=True, label="Customer (active)")],
                     [("quote", "Create quotation", f":{P}_NEW_ID := AFD_SAL_DOC.enquiry_to_quote(:{P}_ENQUIRY_ID, :{P}_CUSTOMER_ID, :{P}_REQUEST_KEY);",
                       None, None, True)],
                     init=f"select company_id, customer_id into :{P}_COMPANY_ID, :{P}_CUSTOMER_ID from AFD_SAL_ENQUIRIES_V where enquiry_id = :{P}_ENQUIRY_ID;\n"
                          f":{P}_REQUEST_KEY := 'SAL-ENQ-QUOTE:' || :{P}_ENQUIRY_ID || ':' || rawtohex(sys_guid());",
                     goto=(20311, "P20311_QUOTE_ID"))


# ----------------------------------------------------------------------------------------- quotations
QUOTE_LINES_SPEC = ("line_id::hidden|line_no:Line:num|item_code:Item|description:Description|unit_code:Unit|quantity:Quantity:num|"
                    "ordered_qty:Ordered:num|price_source:Price source:status|list_price:List price:money|unit_price:Price:money|"
                    "discount_pct:Discount %:num|rule_discount_pct:Rule discount %:num|hsn_sac_code:HSN/SAC|tax_rate:Tax %:num|"
                    "taxable_amount:Taxable:money|tax_amount:Tax:money|line_total:Total:money|needs_approval:Needs approval|approval_reason:Approval reason")


def lines_sql(table, line_pk, parent_col, K, view, extra_cols=""):
    return (f"select l.{line_pk} line_id, l.*, (select item_code from AFD_ITEMS i where i.item_id = l.item_id) item_code, "
            f"(select unit_code from AFD_CFG_UNITS u where u.unit_id = l.unit_id) unit_code{extra_cols} from {table} l "
            f"where l.{parent_col} = :{K} and exists (select 1 from {view} v where v.{parent_col} = l.{parent_col})")


def priced_line_modal(pid, title, table, pk, parent, parent_item, extra_specs, after, note):
    P = f"P{pid}"
    specs = [("item_id", {"lov": sellable_items(f"{P}_COMPANY_ID")}), "description", "unit_id", "quantity",
             ("unit_price", {"label": "Price (blank = price list)", "req": False}), ("discount_pct", {"label": "Your discount %"})] + extra_specs + \
            [("price_source", {"kind": "hidden"}), ("list_price", {"kind": "hidden"}), ("line_no", {"kind": "hidden"})]
    PUR.modal_form(pid, title, table, pk, specs, parent=parent,
                   defaults={"line_no": line_no_default(table, parent[0], parent_item)},
                   after=after, note=note, width="760", delete=True,
                   extra=[A.process_code("price-source", "Price source", 5,
                                         f":{P}_PRICE_SOURCE := case when :{P}_UNIT_PRICE is null then 'LIST'\n"
                                         f"  when :{P}_LIST_PRICE is not null and to_number(:{P}_UNIT_PRICE) = to_number(:{P}_LIST_PRICE) then 'LIST'\n"
                                         "  else 'MANUAL' end;",
                                         condition=g("serverSideCondition", type="requestIsContainedInValue", value="CREATE,SAVE")),
                          PUR.set_on_change("unit-from-item", f"{P}_ITEM_ID", f"{P}_UNIT_ID",
                                            f"select nvl(sales_unit_id, base_unit_id) from AFD_ITEMS where item_id = :{P}_ITEM_ID", f"{P}_ITEM_ID")])


def quotations():
    PUR.list_page(20310, "Quotations", "Quotations with revisions, approval, customer acceptance and conversion to orders. Open quotations are "
                  "pipeline, not revenue.",
                  f"select x.*, {CO} from AFD_SAL_QUOTES_V x",
                  "quote_id::hidden|quote_ref:Number|quote_date:Date:date|valid_to:Valid to:date|customer_label:Customer|rep_name:Representative|"
                  "currency_code:Currency|supply_type:Supply|taxable_amount:Taxable:money|tax_amount:Tax:money|total_amount:Total:money|"
                  "doc_status:Status:status|is_expired:Expired|acceptance_ref:Acceptance|approval_reason:Approval reason|company_name:Company",
                  "quote_id", open_page=20311, open_item="P20311_QUOTE_ID", create_page=20314, create_label="New quotation",
                  icon="fa-file-text-o", sort="quote_id",
                  default=["quote_ref", "quote_date", "valid_to", "customer_label", "currency_code", "total_amount", "doc_status", "is_expired"])
    nav("sales-quotes", "Quotations", 32, 20310)
    P = "P20314"
    new_doc_modal(20314, "New quotation", [co_field(P), cust_field(P, active_only=True), ("REFERENCE", "Customer reference (RFQ)", "text", False, None)],
                  f":{P}_NEW_ID := AFD_SAL_DOC.quote_create(:{P}_COMPANY_ID, :{P}_CUSTOMER_ID, null, :{P}_REFERENCE, :{P}_REQUEST_KEY);",
                  (20311, "P20311_QUOTE_ID"))
    pid, P = 20311, "P20311"
    K = f"{P}_QUOTE_ID"
    C = f"{P}_CUSTOMER_ID"
    cn = can("SALES_QUOTATION", K)
    sm = summary("AFD_SAL_QUOTES_V", "quote_id", K, [
        ("Number", f"{H}(nvl(d.quote_ref, 'draft'))"), ("Status", "AFD_SAL_UI.status_badge(d.doc_status)"), ("Customer", f"{H}(d.customer_label)"),
        ("Valid to", "to_char(d.valid_to, 'YYYY-MM-DD') || case when d.is_expired = 'Y' then ' (expired)' end"),
        ("Supply", f"{H}(nvl(d.supply_type, '-') || nvl2(d.place_of_supply, ' / ' || d.place_of_supply, null))"),
        ("Taxable", money("d.taxable_amount", "d.currency_code")), ("Tax", money("d.tax_amount", "d.currency_code")),
        ("Total", money("d.total_amount", "d.currency_code"))],
        "    if d.approval_reason is not null then l := l || '<div class=\"af-callout af-callout--warning\"><div><strong>Needs approval:</strong> ' "
        "|| apex_escape.html(d.approval_reason) || '</div></div>'; end if;\n")
    document(pid, "Quotation", "Lines are priced from the customer's price list unless a price is entered; discounts beyond the limits and "
             "prices below the minimum need approval. Accepted quotations convert to orders in full or in part.",
             (20310, "Quotations"), "fa-file-text-o", "AFD_SAL_QUOTES", "quote_id", "SALES_QUOTATION", "AFD_SAL_QUOTES_V",
             [("quote_no", {"kind": "display", "label": "Number"}), ("revision_no", {"kind": "display", "label": "Revision"}),
              ("currency_code", {"kind": "display"}), "valid_to", ("contact_id", {"lov": contact_lov(C)}), ("bill_to_id", {"lov": addr_lov(C, "BILLING"), "label": "Bill to"}),
              ("ship_to_id", {"lov": addr_lov(C, "SHIPPING"), "label": "Ship to"}), ("rep_id", {"label": "Representative"}),
              ("price_list_id", {"label": "Price list (blank = automatic)"}), ("price_includes_tax", {"label": "Prices include tax"}),
              "payment_term_id", "incoterm_code", "customer_reference", "delivery_terms", "commercial_terms", "remarks"],
             sm,
             [("recalc", "Recalculate", f"AFD_SAL_DOC.quote_recalc(:{K});", cn("EDIT"), None, None),
              ("submit", "Submit", f"AFD_SAL_DOC.quote_submit(:{K}, null, {rk(P, 'QTN-SUBMIT', K)});", cn("SUBMIT"),
               "Submit this quotation? It is approved automatically when within the limits.", None, True),
              ("customer-reject", "Customer declined", f"AFD_SAL_DOC.quote_customer_reject(:{K}, :{P}_ACTION_NOTE);", cn("CUSTOMER_REJECT"),
               "Record that the customer declined this quotation?", None, False, True),
              ("revise", "Revise", f":{P}_NEW_ID := AFD_SAL_DOC.quote_revise(:{K}, :{P}_ACTION_NOTE);", cn("REVISE"),
               "Create a new revision? This quotation is superseded.", (20311, K), False, True),
              ("cancel", "Cancel quotation", f"AFD_SAL_DOC.quote_cancel(:{K}, :{P}_ACTION_NOTE);", cn("CANCEL"), "Cancel this quotation?", None, False, True)],
             links=[("accept", "Customer accepted", 20315, {"P20315_QUOTE_ID": f"&{K}."}, cn("ACCEPT"), "fa-thumbs-o-up"),
                    ("convert", "Create order", 20313, {"P20313_QUOTE_ID": f"&{K}."}, cn("CONVERT"), "fa-shopping-basket")],
             print_type="SALES_QUOTATION", after=f"AFD_SAL_DOC.quote_recalc(:{K});", keep_items=["customer_id"],
             regions=[lines_ir("lines", "Quotation lines", 40, lines_sql("AFD_SAL_QUOTE_LINES", "quote_line_id", "quote_id", K, "AFD_SAL_QUOTES_V"),
                               QUOTE_LINES_SPEC, "line_id", K, pid,
                               link=(20312, {"P20312_QUOTE_LINE_ID": "\\#LINE_ID#\\", "P20312_QUOTE_ID": f"&{K}."}),
                               default=["line_no", "item_code", "description", "quantity", "unit_code", "unit_price", "discount_pct",
                                        "taxable_amount", "tax_amount", "line_total", "ordered_qty", "needs_approval"]),
                      add_button("add-line", "Add line", "lines", 20312, {"P20312_QUOTE_ID": f"&{K}."}, cn("EDIT")),
                      PUR.refresh_on_close("lines", ident="closed-lines", reload=True)])
    priced_line_modal(20312, "Quotation line", "AFD_SAL_QUOTE_LINES", "quote_line_id", ("quote_id", "AFD_SAL_QUOTES", "quote_id"), "P20312_QUOTE_ID",
                      ["delivery_date"], "AFD_SAL_DOC.quote_recalc(:P20312_QUOTE_ID);",
                      "Leave the price blank to use the price list. Tax, HSN/SAC and amounts are calculated when the line is saved.")
    P = "P20313"
    PUR.action_modal(20313, "Convert quotation to order",
                     f"""declare l clob := '<table class="af-print-table"><thead><tr><th>Line</th><th>Item</th><th>Quoted</th><th>Ordered</th><th>Open</th></tr></thead><tbody>';
begin
  for x in (select l.line_no, i.item_code, l.description, l.quantity, l.ordered_qty from AFD_SAL_QUOTE_LINES l join AFD_ITEMS i on i.item_id = l.item_id
             where l.quote_id = :{P}_QUOTE_ID and exists (select 1 from AFD_SAL_QUOTES_V v where v.quote_id = l.quote_id) order by l.line_no) loop
    l := l || '<tr><td>' || x.line_no || '</td><td>' || apex_escape.html(x.item_code || ' ' || x.description) || '</td><td>' || x.quantity
           || '</td><td>' || x.ordered_qty || '</td><td>' || (x.quantity - x.ordered_qty) || '</td></tr>';
  end loop;
  return l || '</tbody></table><p>Leave the lines blank to order everything still open, or write line:quantity pairs (for example 1:5, 2:10).</p>';
end;""",
                     ["QUOTE_ID", "REQUEST_KEY"],
                     [("LINES", "Lines to order (blank = all open quantities)", "text", False, None),
                      ("CUSTOMER_PO", "Customer purchase order number", "text", False, None)],
                     [("convert", "Create order", "declare l_lines varchar2(4000);\nbegin\n" +
                       "\n".join("  " + x for x in translate_lines("AFD_SAL_QUOTE_LINES", "quote_id", "quote_line_id", f"{P}_QUOTE_ID", f"{P}_LINES").splitlines()) +
                       f"\n  :{P}_NEW_ID := AFD_SAL_DOC.quote_to_order(:{P}_QUOTE_ID, l_lines, :{P}_CUSTOMER_PO, :{P}_REQUEST_KEY);\nend;",
                       None, None, True)],
                     init=f":{P}_REQUEST_KEY := 'SAL-QTN-ORDER:' || :{P}_QUOTE_ID || ':' || rawtohex(sys_guid());",
                     goto=(20401, "P20401_ORDER_ID"))
    P = "P20315"
    PUR.action_modal(20315, "Record customer acceptance", None, ["QUOTE_ID"],
                     [("REFERENCE", "Customer reference (purchase order, e-mail or letter)", "text", True, None),
                      ("ACCEPTED_ON", "Accepted on", "date", True, None)],
                     [("accept", "Record acceptance", f"AFD_SAL_DOC.quote_accept(:{P}_QUOTE_ID, :{P}_REFERENCE, to_date(:{P}_ACCEPTED_ON, 'YYYY-MM-DD'));",
                       None, None, True)],
                     init=f"if :{P}_ACCEPTED_ON is null then :{P}_ACCEPTED_ON := to_char(sysdate, 'YYYY-MM-DD'); end if;")


# ----------------------------------------------------------------------------------------- contracts
def contracts():
    PUR.list_page(20320, "Contracts and blanket orders", "Rate contracts and blanket orders. Releases create orders at the contract price and "
                  "can never exceed the contracted quantity or value.",
                  f"select x.*, {CO} from AFD_SAL_CONTRACTS_V x",
                  "contract_id::hidden|contract_no:Number|contract_type:Type:status|revision_no:Revision:num|customer_label:Customer|"
                  "customer_reference:Reference|currency_code:Currency|valid_from:From:date|valid_to:To:date|max_value:Maximum value:money|"
                  "released_value:Released value:money|contract_qty:Contracted quantity:num|released_qty:Released quantity:num|doc_status:Status:status|company_name:Company",
                  "contract_id", open_page=20321, open_item="P20321_CONTRACT_ID", create_page=20324, create_label="New contract",
                  icon="fa-handshake-o", sort="contract_id")
    nav("sales-contracts", "Contracts", 34, 20320)
    P = "P20324"
    new_doc_modal(20324, "New contract",
                  [co_field(P), cust_field(P, active_only=True),
                   ("TYPE", "Type", "select", True, static_sel([("Blanket order", "BLANKET"), ("Rate contract", "CONTRACT")])),
                   ("VALID_FROM", "Valid from", "date", True, None), ("VALID_TO", "Valid to", "date", True, None),
                   ("REFERENCE", "Customer reference", "text", False, None)],
                  f"for c in (select * from AFD_SAL_CUSTOMERS where customer_id = :{P}_CUSTOMER_ID and company_id = :{P}_COMPANY_ID\n"
                  "           and AFD_SAL.customer_visible(customer_id) = 'Y') loop\n"
                  f"  insert into AFD_SAL_CONTRACTS (company_id, contract_type, customer_id, customer_reference, rep_id, currency_code, valid_from,\n"
                  f"                                 valid_to, payment_term_id, incoterm_code)\n"
                  f"  values (c.company_id, :{P}_TYPE, c.customer_id, :{P}_REFERENCE, c.rep_id, c.currency_code, to_date(:{P}_VALID_FROM, 'YYYY-MM-DD'),\n"
                  f"          to_date(:{P}_VALID_TO, 'YYYY-MM-DD'), c.payment_term_id, c.incoterm_code)\n"
                  f"  returning contract_id into :{P}_NEW_ID;\n"
                  "end loop;\n"
                  f"if :{P}_NEW_ID is null then raise_application_error(-20000, 'Choose a customer of this company.'); end if;",
                  (20321, "P20321_CONTRACT_ID"),
                  init=f"if :{P}_TYPE is null then :{P}_TYPE := 'BLANKET'; end if;\n"
                       f"if :{P}_VALID_FROM is null then :{P}_VALID_FROM := to_char(sysdate, 'YYYY-MM-DD'); end if;\n"
                       f"if :{P}_VALID_TO is null then :{P}_VALID_TO := to_char(add_months(sysdate, 12) - 1, 'YYYY-MM-DD'); end if;")
    pid, P = 20321, "P20321"
    K = f"{P}_CONTRACT_ID"
    cn = can("SALES_CONTRACT", K)
    sm = summary("AFD_SAL_CONTRACTS_V", "contract_id", K, [
        ("Number", f"{H}(nvl(d.contract_no, 'draft'))"), ("Status", "AFD_SAL_UI.status_badge(d.doc_status)"), ("Customer", f"{H}(d.customer_label)"),
        ("Valid", "to_char(d.valid_from, 'YYYY-MM-DD') || ' to ' || to_char(d.valid_to, 'YYYY-MM-DD')"),
        ("Maximum value", money("d.max_value", "d.currency_code")), ("Released", money("d.released_value", "d.currency_code")),
        ("Quantity released", "d.released_qty || ' of ' || d.contract_qty")])
    document(pid, "Contract", "Contracted items, quantities and prices. Releases create sales orders at these prices.",
             (20320, "Contracts and blanket orders"), "fa-handshake-o", "AFD_SAL_CONTRACTS", "contract_id", "SALES_CONTRACT", "AFD_SAL_CONTRACTS_V",
             [("contract_no", {"kind": "display", "label": "Number"}), ("revision_no", {"kind": "display", "label": "Revision"}),
              "contract_type", "customer_reference", ("rep_id", {"label": "Representative"}), "valid_from", "valid_to",
              ("max_value", {"label": "Maximum value (blank = no value cap)"}), "payment_term_id", "incoterm_code", "terms"],
             sm,
             [("submit", "Submit", f"AFD_SAL_DOC.contract_submit(:{K}, null, {rk(P, 'SCT-SUBMIT', K)});", cn("SUBMIT"),
               "Submit this contract for approval?", None, True),
              ("amend", "Amend", f"AFD_SAL_DOC.contract_amend(:{K}, :{P}_ACTION_NOTE);", cn("AMEND"),
               "Amend this contract? Releases stop until the amendment is approved.", None, False, True),
              ("close", "Close", f"AFD_SAL_DOC.contract_close(:{K}, :{P}_ACTION_NOTE);", cn("CANCEL") + f" and :{P}_DOC_STATUS = 'ACTIVE'",
               "Close this contract? No further releases are possible.", None, False, True),
              ("cancel", "Cancel contract", f"AFD_SAL_DOC.contract_cancel(:{K}, :{P}_ACTION_NOTE);", cn("CANCEL"), "Cancel this contract?", None, False, True)],
             links=[("release", "Release order", 20323, {"P20323_CONTRACT_ID": f"&{K}."}, cn("RELEASE"), "fa-shopping-basket")],
             regions=[lines_ir("lines", "Contract lines", 40,
                               lines_sql("AFD_SAL_CONTRACT_LINES", "contract_line_id", "contract_id", K, "AFD_SAL_CONTRACTS_V",
                                         ", l.contract_qty - l.released_qty open_qty"),
                               "line_id::hidden|line_no:Line:num|item_code:Item|unit_code:Unit|contract_qty:Contracted:num|released_qty:Released:num|"
                               "open_qty:Open:num|unit_price:Price:money|discount_pct:Discount %:num|remarks:Remarks",
                               "line_id", K, pid,
                               link=(20322, {"P20322_CONTRACT_LINE_ID": "\\#LINE_ID#\\", "P20322_CONTRACT_ID": f"&{K}."})),
                      add_button("add-line", "Add line", "lines", 20322, {"P20322_CONTRACT_ID": f"&{K}."}, cn("EDIT")),
                      PUR.refresh_on_close("lines", ident="closed-lines", reload=True)])
    PUR.modal_form(20322, "Contract line", "AFD_SAL_CONTRACT_LINES", "contract_line_id",
                   [("item_id", {"lov": sellable_items("P20322_COMPANY_ID")}), "unit_id", ("contract_qty", {"label": "Contracted quantity"}),
                    ("unit_price", {"label": "Contract price"}), "discount_pct", ("tax_id", {"label": "Tax code (blank = item default)"}),
                    "remarks", ("line_no", {"kind": "hidden"})],
                   parent=("contract_id", "AFD_SAL_CONTRACTS", "contract_id"),
                   defaults={"line_no": line_no_default("AFD_SAL_CONTRACT_LINES", "contract_id", "P20322_CONTRACT_ID")},
                   width="720", delete=True,
                   extra=[PUR.set_on_change("unit-from-item", "P20322_ITEM_ID", "P20322_UNIT_ID",
                                            "select nvl(sales_unit_id, base_unit_id) from AFD_ITEMS where item_id = :P20322_ITEM_ID", "P20322_ITEM_ID")])
    P = "P20323"
    PUR.action_modal(20323, "Release order from contract",
                     f"""declare l clob := '<table class="af-print-table"><thead><tr><th>Line</th><th>Item</th><th>Contracted</th><th>Released</th><th>Open</th></tr></thead><tbody>';
begin
  for x in (select l.line_no, i.item_code, i.item_name, l.contract_qty, l.released_qty from AFD_SAL_CONTRACT_LINES l join AFD_ITEMS i on i.item_id = l.item_id
             where l.contract_id = :{P}_CONTRACT_ID and exists (select 1 from AFD_SAL_CONTRACTS_V v where v.contract_id = l.contract_id) order by l.line_no) loop
    l := l || '<tr><td>' || x.line_no || '</td><td>' || apex_escape.html(x.item_code || ' ' || x.item_name) || '</td><td>' || x.contract_qty
           || '</td><td>' || x.released_qty || '</td><td>' || (x.contract_qty - x.released_qty) || '</td></tr>';
  end loop;
  return l || '</tbody></table>';
end;""",
                     ["CONTRACT_ID", "REQUEST_KEY"],
                     [("LINES", "Lines to release as line:quantity (for example 1:5, 2:10)", "text", True, None),
                      ("CUSTOMER_PO", "Customer purchase order number", "text", False, None)],
                     [("release", "Create release order", "declare l_lines varchar2(4000);\nbegin\n" +
                       "\n".join("  " + x for x in translate_lines("AFD_SAL_CONTRACT_LINES", "contract_id", "contract_line_id", f"{P}_CONTRACT_ID", f"{P}_LINES").splitlines()) +
                       f"\n  :{P}_NEW_ID := AFD_SAL_DOC.contract_release(:{P}_CONTRACT_ID, l_lines, :{P}_CUSTOMER_PO, :{P}_REQUEST_KEY);\nend;",
                       None, None, True)],
                     init=f":{P}_REQUEST_KEY := 'SAL-SCT-RELEASE:' || :{P}_CONTRACT_ID || ':' || rawtohex(sys_guid());",
                     goto=(20401, "P20401_ORDER_ID"))


# ----------------------------------------------------------------------------------------- orders
ORDER_LINES_SPEC = ("order_line_id::hidden|line_no:Line:num|item_code:Item|description:Description|unit_code:Unit|quantity:Quantity:num|"
                    "warehouse_code:Warehouse|requested_date:Requested:date|price_source:Price source:status|list_price:List price:money|"
                    "unit_price:Price:money|discount_pct:Discount %:num|rule_discount_pct:Rule discount %:num|hsn_sac_code:HSN/SAC|tax_rate:Tax %:num|"
                    "taxable_amount:Taxable:money|tax_amount:Tax:money|line_total:Total:money|reserved_qty:Reserved:num|picked_qty:Picked:num|"
                    "dispatched_qty:Dispatched:num|invoiced_qty:Invoiced:num|returned_qty:Returned:num|cancelled_qty:Cancelled:num|"
                    "open_qty:Open:num|backorder_qty:Backorder:num|line_status:Status:status|needs_approval:Needs approval|approval_reason:Approval reason")


def orders():
    PUR.list_page(20400, "Sales orders", "Orders with approval, credit check, stock reservation, dispatch and invoicing progress.",
                  f"select x.*, {CO} from AFD_SAL_ORDERS_V x",
                  "order_id::hidden|order_no:Number|order_date:Date:date|order_type:Type:status|customer_label:Customer|customer_po_no:Customer PO|"
                  "rep_name:Representative|currency_code:Currency|supply_type:Supply|taxable_amount:Taxable:money|tax_amount:Tax:money|"
                  "total_amount:Total:money|credit_status:Credit:status|doc_status:Status:status|revision_no:Revision:num|ordered_qty:Ordered:num|"
                  "dispatched_qty:Dispatched:num|invoiced_qty:Invoiced:num|requested_date:Requested:date|company_name:Company",
                  "order_id", open_page=20401, open_item="P20401_ORDER_ID", create_page=20408, create_label="New order",
                  icon="fa-shopping-basket", sort="order_id",
                  default=["order_no", "order_date", "customer_label", "customer_po_no", "total_amount", "credit_status", "doc_status",
                           "ordered_qty", "dispatched_qty", "invoiced_qty"])
    nav("sales-orders", "Sales orders", 40, 20400)
    P = "P20408"
    new_doc_modal(20408, "New sales order",
                  [co_field(P), cust_field(P, active_only=True),
                   ("ORDER_TYPE", "Order type", "select", True, static_sel([("Direct", "DIRECT"), ("Export", "EXPORT"), ("Service", "SERVICE")])),
                   ("CUSTOMER_PO", "Customer purchase order number", "text", False, None)],
                  f":{P}_NEW_ID := AFD_SAL_DOC.order_create(:{P}_COMPANY_ID, :{P}_CUSTOMER_ID, :{P}_ORDER_TYPE, :{P}_CUSTOMER_PO, null, :{P}_REQUEST_KEY);",
                  (20401, "P20401_ORDER_ID"), init=f"if :{P}_ORDER_TYPE is null then :{P}_ORDER_TYPE := 'DIRECT'; end if;",
                  intro="return '<p>Orders from quotations and contracts are created from those documents so that their prices and quantities carry over.</p>';")
    pid, P = 20401, "P20401"
    K = f"{P}_ORDER_ID"
    C = f"{P}_CUSTOMER_ID"
    cn = can("SALES_ORDER", K)
    sm = summary("AFD_SAL_ORDERS_V", "order_id", K, [
        ("Number", f"{H}(d.order_no || case when d.revision_no > 0 then ' R' || d.revision_no end)"),
        ("Status", "AFD_SAL_UI.status_badge(d.doc_status)"), ("Customer", f"{H}(d.customer_label)"),
        ("Credit", "AFD_SAL_UI.status_badge(d.credit_status)"),
        ("Supply", f"{H}(nvl(d.supply_type, '-') || nvl2(d.place_of_supply, ' / ' || d.place_of_supply, null))"),
        ("Taxable", money("d.taxable_amount", "d.currency_code")), ("Tax", money("d.tax_amount", "d.currency_code")),
        ("Total", money("d.total_amount", "d.currency_code")),
        ("Dispatched / invoiced", "d.dispatched_qty || ' / ' || d.invoiced_qty || ' of ' || d.ordered_qty")],
        "    if d.approval_reason is not null and d.doc_status in ('DRAFT','SUBMITTED','REJECTED','AMENDMENT') then\n"
        "      l := l || '<div class=\"af-callout af-callout--warning\"><div><strong>Needs approval:</strong> ' || apex_escape.html(d.approval_reason) || '</div></div>';\n"
        "    end if;\n")
    credit_region = (f"declare l_amt number;\nbegin\n  select total_amount_base into l_amt from AFD_SAL_ORDERS_V where order_id = :{K};\n"
                     f"  return AFD_SAL_UI.credit_html(:{C}, case when :{P}_DOC_STATUS in ('DRAFT','SUBMITTED','APPROVED','REJECTED','AMENDMENT') then l_amt else 0 end, :{K});\n"
                     "exception when no_data_found then return null;\nend;")
    document(pid, "Sales order", "Lines are priced from the price list unless a price is entered. Confirming checks credit and reserves stock "
             "through Inventory; dispatch and invoicing follow from the delivery and invoice pages.",
             (20400, "Sales orders"), "fa-shopping-basket", "AFD_SAL_ORDERS", "order_id", "SALES_ORDER", "AFD_SAL_ORDERS_V",
             [("order_no", {"kind": "display", "label": "Number"}), ("order_type", {"kind": "display"}), ("currency_code", {"kind": "display"}),
              ("order_date", {"kind": "display"}), "customer_po_no", "customer_po_date", ("contact_id", {"lov": contact_lov(C)}),
              ("bill_to_id", {"lov": addr_lov(C, "BILLING"), "label": "Bill to"}), ("ship_to_id", {"lov": addr_lov(C, "SHIPPING"), "label": "Ship to"}),
              ("rep_id", {"label": "Representative"}), ("partner_rep_id", {"label": "Partner / agent"}), "channel_id",
              ("price_list_id", {"label": "Price list (blank = automatic)"}), ("price_includes_tax", {"label": "Prices include tax"}),
              "payment_term_id", "incoterm_code", ("warehouse_id", {"label": "Dispatch warehouse"}), "requested_date", "delivery_terms", "remarks"],
             sm,
             [("recalc", "Recalculate", f"AFD_SAL_DOC.order_recalc(:{K});", cn("EDIT"), None, None),
              ("submit", "Submit", f"AFD_SAL_DOC.order_submit(:{K}, null, {rk(P, 'SO-SUBMIT', K)});", cn("SUBMIT"),
               "Submit this order? Credit is checked and it is approved automatically when within the limits.", None, True),
              ("submit-amendment", "Submit amendment", f"AFD_SAL_DOC.order_submit_amendment(:{K}, {rk(P, 'SO-AMEND', K)});", cn("SUBMIT_AMENDMENT"),
               "Submit the amended order?", None, True),
              ("confirm", "Confirm order", f"AFD_SAL_DOC.order_confirm(:{K}, {rk(P, 'SO-CONFIRM', K)});", cn("CONFIRM"),
               "Confirm this order? Stock is reserved when the company reserves on confirmation.", None, True),
              ("reopen", "Back to draft", f"AFD_SAL_DOC.order_reopen(:{K});", cn("REOPEN"), "Return this order to draft? Approvals restart.", None),
              ("reserve", "Reserve stock", f"AFD_SAL_FUL.reserve_order(:{K});", cn("RESERVE"), None, None),
              ("release-stock", "Release reservations", f"AFD_SAL_FUL.release_order(:{K}, nvl(:{P}_ACTION_NOTE, 'Released from the order page'));",
               cn("RESERVE"), "Release the stock reserved for this order?", None),
              ("invoice", "Invoice services", f":{P}_NEW_ID := AFD_SAL_BILL.invoice_from_order(:{K}, {rk(P, 'SO-INVOICE', K)});", cn("INVOICE"),
               "Create a draft invoice for the open service lines of this order? Goods are invoiced from their deliveries.", (20601, "P20601_INVOICE_ID")),
              ("amend", "Amend", f"AFD_SAL_DOC.order_amend(:{K}, :{P}_ACTION_NOTE);", cn("AMEND"),
               "Amend this order? A revision is kept and the changes go through approval again.", None, False, True),
              ("close", "Close", f"AFD_SAL_DOC.order_close(:{K}, :{P}_ACTION_NOTE);", cn("CLOSE"),
               "Close this order? Open quantities are cancelled and their reservations released.", None, False, True),
              ("cancel", "Cancel order", f"AFD_SAL_DOC.order_cancel(:{K}, :{P}_ACTION_NOTE);", cn("CANCEL"), "Cancel this order?", None, False, True)],
             links=[("credit-override", "Request credit override", 20404, {"P20404_CUSTOMER_ID": f"&{C}.", "P20404_ORDER_ID": f"&{K}."},
                     cn("CREDIT_OVERRIDE"), "fa-credit-card"),
                    ("pick", "Create pick list", 20503, {"P20503_ORDER_ID": f"&{K}."}, cn("PICK"), "fa-hand-pointer-o"),
                    ("deliver", "Create delivery", 20517, {"P20517_ORDER_ID": f"&{K}."}, cn("DELIVER"), "fa-truck")],
             print_type="SALES_ORDER", after=f"AFD_SAL_DOC.order_recalc(:{K});", keep_items=["customer_id"],
             regions=[lines_ir("lines", "Order lines", 40,
                               f"select x.* from AFD_SAL_ORDER_LINES_V x where x.order_id = :{K}", ORDER_LINES_SPEC, "order_line_id", K, pid,
                               link=(20402, {"P20402_ORDER_LINE_ID": "\\#ORDER_LINE_ID#\\", "P20402_ORDER_ID": f"&{K}."}),
                               default=["line_no", "item_code", "description", "quantity", "unit_code", "unit_price", "discount_pct", "taxable_amount",
                                        "tax_amount", "line_total", "reserved_qty", "dispatched_qty", "invoiced_qty", "line_status"]),
                      add_button("add-line", "Add line", "lines", 20402, {"P20402_ORDER_ID": f"&{K}."}, cn("EDIT")),
                      PUR.refresh_on_close("lines", ident="closed-lines", reload=True),
                      A.region_plsql("availability", "Stock availability", 45, f"return AFD_SAL_UI.availability_html(:{K});", template="@/standard")
                          .add(A.cond_expr(f":{K} is not null")),
                      A.region_plsql("credit", "Credit position", 50, credit_region, template="@/standard").add(A.cond_expr(f":{K} is not null")),
                      lines_ir("revisions", "Revisions", 55,
                               f"select r.revision_id, r.revision_no, r.reason, r.created_by, r.created_at from AFD_SAL_ORDER_REVISIONS r "
                               f"where r.order_id = :{K} and exists (select 1 from AFD_SAL_ORDERS_V v where v.order_id = r.order_id)",
                               "revision_id::hidden|revision_no:Revision:num|reason:Reason|created_by:By|created_at:When:ts", "revision_id", K, pid,
                               no_data="No amendments.")])
    priced_line_modal(20402, "Order line", "AFD_SAL_ORDER_LINES", "order_line_id", ("order_id", "AFD_SAL_ORDERS", "order_id"), "P20402_ORDER_ID",
                      [("warehouse_id", {"label": "Warehouse (blank = order warehouse)"}), "requested_date"],
                      "AFD_SAL_DOC.order_recalc(:P20402_ORDER_ID);",
                      "Leave the price blank to use the price list. During an amendment a quantity can be reduced, but not below what is "
                      "already dispatched or invoiced.")
    PUR.list_page(20403, "Backorders", "Confirmed order quantities that are not yet reserved or picked, with free stock in the order warehouse.",
                  f"select x.*, {CO} from AFD_SAL_BACKLOG_V x",
                  "order_line_id::hidden|order_no:Order|customer_label:Customer|line_no:Line:num|item_label:Item|unit_code:Unit|warehouse_code:Warehouse|"
                  "requested_date:Requested:date|open_qty:Open:num|reserved_qty:Reserved:num|picked_qty:Picked:num|backorder_qty:Backorder:num|"
                  "free_base_qty:Free stock (base unit):num|company_name:Company",
                  "order_line_id", icon="fa-hourglass-half", crumb=(20400, "Sales orders"))
    nav("sales-backorders", "Backorders", 42, 20403)


# ----------------------------------------------------------------------------------------- fulfilment
def wh_lov(P, order_item):
    return sel(f"select warehouse_name || ' (' || warehouse_code || ')' d, warehouse_id r from AFD_WAREHOUSES w where status = 'ACTIVE' "
               f"and company_id = (select company_id from AFD_SAL_ORDERS_V o where o.order_id = :{order_item}) order by 1")


def fulfilment():
    P = "P20503"
    PUR.action_modal(20503, "Create pick list", f"return AFD_SAL_UI.availability_html(:{P}_ORDER_ID);", ["ORDER_ID", "REQUEST_KEY"],
                     [("WAREHOUSE_ID", "Warehouse", "select", True, wh_lov(P, f"{P}_ORDER_ID"))],
                     [("create", "Create pick list",
                       f":{P}_NEW_ID := AFD_SAL_FUL.create_pick_list(:{P}_ORDER_ID, :{P}_WAREHOUSE_ID, :{P}_REQUEST_KEY);", None, None, True)],
                     init=f"select warehouse_id into :{P}_WAREHOUSE_ID from AFD_SAL_ORDERS_V where order_id = :{P}_ORDER_ID;\n"
                          f":{P}_REQUEST_KEY := 'SAL-PICK:' || :{P}_ORDER_ID || ':' || rawtohex(sys_guid());",
                     goto=(20501, "P20501_PICK_LIST_ID"))
    P = "P20517"
    PUR.action_modal(20517, "Create delivery", f"return AFD_SAL_UI.availability_html(:{P}_ORDER_ID);", ["ORDER_ID", "REQUEST_KEY"],
                     [("WAREHOUSE_ID", "Warehouse", "select", True, wh_lov(P, f"{P}_ORDER_ID")),
                      ("PICK_LIST_ID", "Pick list (when picking is used)", "select", False,
                       sel(f"select pick_no || ' - ' || doc_status d, pick_list_id r from AFD_SAL_PICK_LISTS_V where order_id = :{P}_ORDER_ID "
                           "and doc_status in ('PICKED','PARTIALLY_PICKED') order by pick_list_id desc"))],
                     [("create", "Create delivery",
                       f":{P}_NEW_ID := AFD_SAL_FUL.create_delivery(:{P}_ORDER_ID, :{P}_WAREHOUSE_ID, :{P}_PICK_LIST_ID, :{P}_REQUEST_KEY);",
                       None, None, True)],
                     init=f"select warehouse_id into :{P}_WAREHOUSE_ID from AFD_SAL_ORDERS_V where order_id = :{P}_ORDER_ID;\n"
                          f":{P}_REQUEST_KEY := 'SAL-DLV:' || :{P}_ORDER_ID || ':' || rawtohex(sys_guid());",
                     goto=(20511, "P20511_DELIVERY_ID"))

    PUR.list_page(20500, "Pick lists", "Pick lists created from confirmed orders. Picking issues nothing: stock leaves only when a delivery is dispatched.",
                  f"select x.*, {CO} from AFD_SAL_PICK_LISTS_V x",
                  "pick_list_id::hidden|pick_no:Number|pick_date:Date:date|order_no:Order|customer_label:Customer|warehouse_code:Warehouse|"
                  "assigned_to:Assigned to|doc_status:Status:status|line_count:Lines:num|exception_count:Exceptions:num|company_name:Company",
                  "pick_list_id", open_page=20501, open_item="P20501_PICK_LIST_ID", icon="fa-hand-pointer-o", sort="pick_list_id")
    nav("sales-picking", "Picking", 50, 20500)
    pid, P = 20501, "P20501"
    K = f"{P}_PICK_LIST_ID"
    cn = can("PICK_LIST", K)
    sm = summary("AFD_SAL_PICK_LISTS_V", "pick_list_id", K, [
        ("Number", f"{H}(d.pick_no)"), ("Status", "AFD_SAL_UI.status_badge(d.doc_status)"), ("Order", f"{H}(d.order_no)"),
        ("Customer", f"{H}(d.customer_label)"), ("Warehouse", f"{H}(d.warehouse_code)"), ("Exceptions", "d.exception_count")])
    page(pid, "Pick list", [
        head("Pick list", "Confirm the quantity picked for each line with batches and serials, or record an exception. Picked stock stays "
             "reserved for the order until the delivery is dispatched.", (20500, "Pick lists"), "fa-hand-pointer-o"),
        visible_guard("AFD_SAL_PICK_LISTS_V", "pick_list_id", K),
        A.region_static("actions", "Actions", 15, None, template="@/buttons-container"),
        PUR.plain_hidden(K, 1, "actions"),
        PUR.plain_hidden(f"{P}_NEW_ID", 2, "actions", protect=False),
        PUR.plain_hidden(f"{P}_ORDER_ID", 3, "actions"),
        PUR.plain_hidden(f"{P}_WAREHOUSE_ID", 4, "actions"),
        *request_key(P, "actions"),
        A.process_code("load", "Load", 2, f"select order_id, warehouse_id into :{P}_ORDER_ID, :{P}_WAREHOUSE_ID from AFD_SAL_PICK_LISTS_V where pick_list_id = :{K};",
                       point="beforeHeader"),
        summary_region(sm, K),
        *note_region(P, cn("CANCEL"), "Reason (needed to cancel)"),
        *action_buttons(P, K, [
            ("deliver", "Create delivery", f":{P}_NEW_ID := AFD_SAL_FUL.create_delivery(:{P}_ORDER_ID, :{P}_WAREHOUSE_ID, :{K}, {rk(P, 'PCK-DLV', K)});",
             cn("DELIVER"), "Create a delivery for the picked quantities?", (20511, "P20511_DELIVERY_ID"), True),
            ("cancel", "Cancel pick list", f"AFD_SAL_FUL.pick_cancel(:{K}, :{P}_ACTION_NOTE);", cn("CANCEL"), "Cancel this pick list?", None)]),
        print_button("print", 290, "actions", "PICK_LIST", K),
        PUR.link_button("order", "Open order", 280, "actions", 20401, items={"P20401_ORDER_ID": f"&{P}_ORDER_ID."}, icon="fa-shopping-basket"),
        PUR.refresh_on_close("actions", "closed-actions", reload=True),
        stay(pid, K),
        lines_ir("lines", "Lines to pick", 40,
                 f"select p.pick_line_id, ol.line_no, i.item_code, i.item_name, u.unit_code, p.qty_to_pick, p.picked_qty, p.scanned_batches, "
                 f"p.scanned_serials, p.verify_status, p.exception_kind, p.exception_note, p.line_status "
                 f"from AFD_SAL_PICK_LINES p join AFD_SAL_ORDER_LINES ol on ol.order_line_id = p.order_line_id join AFD_ITEMS i on i.item_id = ol.item_id "
                 f"join AFD_CFG_UNITS u on u.unit_id = ol.unit_id where p.pick_list_id = :{K} "
                 f"and exists (select 1 from AFD_SAL_PICK_LISTS_V v where v.pick_list_id = p.pick_list_id)",
                 "pick_line_id::hidden|line_no:Order line:num|item_code:Item|item_name:Item name|unit_code:Unit|qty_to_pick:To pick:num|"
                 "picked_qty:Picked:num|scanned_batches:Batches|scanned_serials:Serials|verify_status:Verified:status|exception_kind:Exception:status|"
                 "exception_note:Exception note|line_status:Status:status",
                 "pick_line_id", K, pid, link=(20502, {"P20502_PICK_LINE_ID": "\\#PICK_LINE_ID#\\", "P20502_PICK_LIST_ID": f"&{K}."})),
        PUR.refresh_on_close("lines", ident="closed-lines", reload=True),
        A.region_plsql("timeline", "History", 80, f"return AFD_SAL_UI.timeline_html('PICK_LIST', :{K});", template="@/standard", css="af-timeline-region"),
        A.region_plsql("related", "Related documents", 90, f"return AFD_SAL_UI.related_html('PICK_LIST', :{K});", template="@/standard"),
    ])
    P = "P20502"
    pl = f"AFD_SAL_UI.can('CONFIRM', 'PICK_LIST', :{P}_PICK_LIST_ID) = 'Y'"
    PUR.action_modal(20502, "Pick line",
                     f"""declare l clob;
begin
  for x in (select p.qty_to_pick, p.picked_qty, i.item_code, i.item_name, i.lot_controlled, i.serial_tracked
              from AFD_SAL_PICK_LINES p join AFD_SAL_ORDER_LINES ol on ol.order_line_id = p.order_line_id join AFD_ITEMS i on i.item_id = ol.item_id
             where p.pick_line_id = :{P}_PICK_LINE_ID and exists (select 1 from AFD_SAL_PICK_LISTS_V v where v.pick_list_id = p.pick_list_id)) loop
    l := '<div class="af-doc-summary"><div><span>Item</span><strong>' || apex_escape.html(x.item_code || ' ' || x.item_name) || '</strong></div>'
      || '<div><span>To pick</span><strong>' || x.qty_to_pick || '</strong></div><div><span>Picked</span><strong>' || x.picked_qty || '</strong></div>'
      || '<div><span>Tracking</span><strong>' || case when x.serial_tracked = 'Y' then 'Serials required' when x.lot_controlled = 'Y' then 'Batches required' else 'None' end
      || '</strong></div></div>';
  end loop;
  return l;
end;""",
                     ["PICK_LINE_ID", "PICK_LIST_ID", "REQUEST_KEY"],
                     [("QTY", "Quantity picked (total for the line)", "number", False, None),
                      ("BATCHES", "Batches (comma separated)", "text", False, None),
                      ("SERIALS", "Serial numbers (comma separated)", "textarea", False, None),
                      ("EXC_KIND", "Exception", "select", False, static_sel([(v.replace("_", " ").title(), v) for v in
                                                                            SAL_DDL["AFD_SAL_PICK_LINES"]["exception_kind"]["values"]], "- None -")),
                      ("EXC_NOTE", "Exception note", "textarea", False, None)],
                     [("confirm", "Confirm picked quantity",
                       f"AFD_SAL_FUL.pick_confirm(:{P}_PICK_LINE_ID, to_number(:{P}_QTY), :{P}_BATCHES, :{P}_SERIALS, :{P}_REQUEST_KEY);", pl, None, True),
                      ("exception", "Record exception", f"AFD_SAL_FUL.pick_exception(:{P}_PICK_LINE_ID, :{P}_EXC_KIND, :{P}_EXC_NOTE);", pl, None, False)],
                     init=f"select picked_qty, scanned_batches, scanned_serials into :{P}_QTY, :{P}_BATCHES, :{P}_SERIALS from AFD_SAL_PICK_LINES "
                          f"where pick_line_id = :{P}_PICK_LINE_ID;\n:{P}_REQUEST_KEY := 'SAL-PICKCONF:' || :{P}_PICK_LINE_ID || ':' || rawtohex(sys_guid());",
                     width="720")

    PUR.list_page(20510, "Deliveries", "Delivery notes. Stock is issued through Inventory exactly once, when a delivery is dispatched; a dispatched "
                  "delivery is corrected only by a reversal.",
                  f"select x.*, {CO} from AFD_SAL_DELIVERIES_V x",
                  "delivery_id::hidden|delivery_no:Number|delivery_date:Date:date|order_no:Order|customer_label:Customer|warehouse_code:Warehouse|"
                  "transporter_name:Transporter|transport_mode:Mode|vehicle_no:Vehicle|lr_no:LR no.|total_qty:Quantity:num|package_count:Packages:num|"
                  "total_value:Value:money|cogs_value:Cost:money|doc_status:Status:status|dispatched_at:Dispatched:ts|pod_date:POD:date|"
                  "eway_status:E-way bill:status|eway_bill_no:E-way bill no.|company_name:Company",
                  "delivery_id", open_page=20511, open_item="P20511_DELIVERY_ID", icon="fa-truck", sort="delivery_id",
                  default=["delivery_no", "delivery_date", "order_no", "customer_label", "warehouse_code", "total_qty", "doc_status", "eway_status", "pod_date"])
    nav("sales-deliveries", "Deliveries", 52, 20510)
    pid, P = 20511, "P20511"
    K = f"{P}_DELIVERY_ID"
    cn = can("DELIVERY_NOTE", K)
    sm = summary("AFD_SAL_DELIVERIES_V", "delivery_id", K, [
        ("Number", f"{H}(d.delivery_no)"), ("Status", "AFD_SAL_UI.status_badge(d.doc_status)"), ("Order", f"{H}(d.order_no)"),
        ("Customer", f"{H}(d.customer_label)"), ("Warehouse", f"{H}(d.warehouse_code)"), ("Quantity", "d.total_qty"),
        ("Packages", "d.package_count"), ("E-way bill", f"AFD_SAL_UI.status_badge(d.eway_status) || ' ' || {H}(d.eway_bill_no)"),
        ("Proof of delivery", f"{H}(nvl(d.pod_received_by || ' ' || to_char(d.pod_date, 'YYYY-MM-DD'), '-'))")])
    document(pid, "Delivery", "Authorize, pack, dispatch and record proof of delivery. Dispatch issues the stock through Inventory once; the "
             "e-way bill is prepared as a development payload and its number is entered after registration outside this system.",
             (20510, "Deliveries"), "fa-truck", "AFD_SAL_DELIVERIES", "delivery_id", "DELIVERY_NOTE", "AFD_SAL_DELIVERIES_V",
             [("delivery_no", {"kind": "display", "label": "Number"}), ("delivery_date", {"kind": "display"}),
              ("warehouse_id", {"kind": "display"}), "scheduled_date", "transporter_name", ("transporter_id", {"label": "Transporter GSTIN / ID"}),
              "transport_mode", "vehicle_no", ("lr_no", {"label": "LR / AWB number"}), ("lr_date", {"label": "LR date"}), "tracking_ref",
              ("distance_km", {"label": "Distance (km)"}), "remarks"],
             sm,
             [("authorize", "Authorize", f"AFD_SAL_FUL.delivery_authorize(:{K});", cn("AUTHORIZE"), "Authorize this delivery for packing and dispatch?", None, True),
              ("packed", "Packing complete", f"AFD_SAL_FUL.delivery_packed(:{K});", cn("PACKED"), None, None),
              ("dispatch", "Dispatch", f"AFD_SAL_FUL.delivery_dispatch(:{K}, {rk(P, 'DC-DISPATCH', K)});", cn("DISPATCH"),
               "Dispatch this delivery? The stock is issued from the warehouse now.", None, True),
              ("eway", "Prepare e-way bill payload", f":{P}_NEW_ID := AFD_SAL_BILL.ewaybill_prepare(:{K});", cn("EWAY"),
               "Prepare the e-way bill payload? Nothing is sent to the government portal.", None),
              ("invoice", "Create invoice", f":{P}_NEW_ID := AFD_SAL_BILL.invoice_from_delivery(:{K}, {rk(P, 'DC-INVOICE', K)});", cn("INVOICE"),
               "Create a draft invoice for the goods on this delivery that are not yet invoiced?", (20601, "P20601_INVOICE_ID")),
              ("refresh", "Check reversal", f"AFD_SAL_FUL.delivery_reversal_refresh(:{K});", cn("REFRESH"), None, None),
              ("reverse", "Reverse dispatch", f"AFD_SAL_FUL.delivery_reverse(:{K}, :{P}_ACTION_NOTE, {rk(P, 'DC-REVERSE', K)});", cn("REVERSE"),
               "Reverse this dispatch? The stock comes back through an Inventory reversal; invoices must be cancelled first.", None, False, True),
              ("cancel", "Cancel delivery", f"AFD_SAL_FUL.delivery_cancel(:{K}, :{P}_ACTION_NOTE);", cn("CANCEL"), "Cancel this delivery?", None, False, True)],
             links=[("pod", "Record proof of delivery", 20515, {"P20515_DELIVERY_ID": f"&{K}."}, cn("POD"), "fa-check"),
                    ("eway-record", "Record e-way bill number", 20516, {"P20516_DELIVERY_ID": f"&{K}."}, cn("EWAY_RECORD"), "fa-pencil"),
                    ("return", "Create return", 20704, {"P20704_DELIVERY_ID": f"&{K}."}, cn("RETURN"), "fa-undo"),
                    ("print-packing", "Packing list", 20950, {"P20950_DOC_TYPE": "PACKING_LIST", "P20950_DOC_ID": f"&{K}."},
                     f":{P}_DOC_STATUS in ('PACKED','DISPATCHED','DELIVERED')", "fa-print")],
             print_type="DELIVERY_NOTE",
             regions=[lines_ir("lines", "Delivery lines", 40,
                               f"select dl.delivery_line_id, dl.line_no, i.item_code, i.item_name, u.unit_code, dl.quantity, dl.qty_base, dl.batch_numbers, "
                               f"dl.serial_numbers, dl.cogs_value, dl.invoiced_qty, dl.returned_qty, dl.line_status "
                               f"from AFD_SAL_DELIVERY_LINES dl join AFD_ITEMS i on i.item_id = dl.item_id join AFD_CFG_UNITS u on u.unit_id = dl.unit_id "
                               f"where dl.delivery_id = :{K} and exists (select 1 from AFD_SAL_DELIVERIES_V v where v.delivery_id = dl.delivery_id)",
                               "delivery_line_id::hidden|line_no:Line:num|item_code:Item|item_name:Item name|unit_code:Unit|quantity:Quantity:num|"
                               "qty_base:Base quantity:num|batch_numbers:Batches|serial_numbers:Serials|cogs_value:Cost:money|invoiced_qty:Invoiced:num|"
                               "returned_qty:Returned:num|line_status:Status:status",
                               "delivery_line_id", K, pid,
                               link=(20512, {"P20512_DELIVERY_LINE_ID": "\\#DELIVERY_LINE_ID#\\", "P20512_DELIVERY_ID": f"&{K}."})),
                      PUR.refresh_on_close("lines", ident="closed-lines", reload=True),
                      lines_ir("packages", "Packages", 50,
                               f"select p.package_id, p.package_no, p.package_type, p.length_cm || ' x ' || p.width_cm || ' x ' || p.height_cm dims, "
                               f"p.net_weight_kg, p.gross_weight_kg, p.marks, (select nvl(sum(quantity), 0) from AFD_SAL_PACKAGE_LINES pl where pl.package_id = p.package_id) qty "
                               f"from AFD_SAL_PACKAGES p where p.delivery_id = :{K} and exists (select 1 from AFD_SAL_DELIVERIES_V v where v.delivery_id = p.delivery_id)",
                               "package_id::hidden|package_no:Package|package_type:Type|dims:Size (cm)|net_weight_kg:Net kg:num|gross_weight_kg:Gross kg:num|"
                               "marks:Marks|qty:Quantity packed:num",
                               "package_id", K, pid, link=(20513, {"P20513_PACKAGE_ID": "\\#PACKAGE_ID#\\", "P20513_DELIVERY_ID": f"&{K}."}),
                               no_data="No packages."),
                      add_button("add-package", "Add package", "packages", 20513, {"P20513_DELIVERY_ID": f"&{K}."}, cn("PACK")),
                      PUR.refresh_on_close("packages", ident="closed-packages", reload=True),
                      lines_ir("contents", "Package contents", 55,
                               f"select pl.package_line_id, p.package_no, dl.line_no, i.item_code, pl.quantity from AFD_SAL_PACKAGE_LINES pl "
                               f"join AFD_SAL_PACKAGES p on p.package_id = pl.package_id join AFD_SAL_DELIVERY_LINES dl on dl.delivery_line_id = pl.delivery_line_id "
                               f"join AFD_ITEMS i on i.item_id = dl.item_id where p.delivery_id = :{K} "
                               f"and exists (select 1 from AFD_SAL_DELIVERIES_V v where v.delivery_id = p.delivery_id)",
                               "package_line_id::hidden|package_no:Package|line_no:Delivery line:num|item_code:Item|quantity:Quantity:num",
                               "package_line_id", K, pid,
                               link=(20514, {"P20514_PACKAGE_LINE_ID": "\\#PACKAGE_LINE_ID#\\", "P20514_DELIVERY_ID": f"&{K}."}),
                               no_data="Nothing packed yet."),
                      add_button("add-content", "Pack items", "contents", 20514, {"P20514_DELIVERY_ID": f"&{K}."}, cn("PACK")),
                      PUR.refresh_on_close("contents", ident="closed-contents", reload=True)])
    PUR.modal_form(20512, "Delivery line", "AFD_SAL_DELIVERY_LINES", "delivery_line_id",
                   [("line_no", {"kind": "display", "label": "Line"}), ("quantity", {"label": "Quantity to deliver (can only be reduced)"})],
                   parent=("delivery_id", "AFD_SAL_DELIVERIES", "delivery_id"), can_create="1 = 0",
                   can_edit="AFD_SAL_UI.can('EDIT_LINES', 'DELIVERY_NOTE', :P20512_DELIVERY_ID) = 'Y'", delete=True, width="560",
                   note="Reduce the quantity when less is shipped, or remove the line. Increase it by creating another delivery for the open quantity.")
    PUR.modal_form(20513, "Package", "AFD_SAL_PACKAGES", "package_id",
                   ["package_no", "package_type", ("length_cm", {"label": "Length (cm)"}), ("width_cm", {"label": "Width (cm)"}),
                    ("height_cm", {"label": "Height (cm)"}), ("net_weight_kg", {"label": "Net weight (kg)"}),
                    ("gross_weight_kg", {"label": "Gross weight (kg)"}), "marks"],
                   parent=("delivery_id", "AFD_SAL_DELIVERIES", "delivery_id"),
                   defaults={"package_type": "'CARTON'",
                             "package_no": "(select 'PKG-' || (count(*) + 1) from AFD_SAL_PACKAGES where delivery_id = :P20513_DELIVERY_ID)"},
                   can_edit="AFD_SAL_UI.can('PACK', 'DELIVERY_NOTE', :P20513_DELIVERY_ID) = 'Y'", delete=True, width="720")
    PUR.modal_form(20514, "Package contents", "AFD_SAL_PACKAGE_LINES", "package_line_id",
                   [("package_id", {"lov": ("select package_no d, package_id r from AFD_SAL_PACKAGES where delivery_id = :P20514_DELIVERY_ID order by 1", False),
                                    "label": "Package"}),
                    ("delivery_line_id", {"lov": ("select dl.line_no || ' - ' || i.item_code || ' (' || dl.quantity || ')' d, dl.delivery_line_id r "
                                                  "from AFD_SAL_DELIVERY_LINES dl join AFD_ITEMS i on i.item_id = dl.item_id "
                                                  "where dl.delivery_id = :P20514_DELIVERY_ID order by dl.line_no", False), "label": "Delivery line"}),
                    "quantity"],
                   extra=[PUR.plain_hidden("P20514_DELIVERY_ID", 2, "record")],
                   company_from="select company_id from AFD_SAL_DELIVERIES where delivery_id = :P20514_DELIVERY_ID",
                   can_edit="AFD_SAL_UI.can('PACK', 'DELIVERY_NOTE', :P20514_DELIVERY_ID) = 'Y'", delete=True, width="640")
    P = "P20515"
    PUR.action_modal(20515, "Proof of delivery", None, ["DELIVERY_ID"],
                     [("RECEIVED_BY", "Received by", "text", True, None), ("POD_DATE", "Received on", "date", True, None),
                      ("REMARKS", "Remarks (condition, shortages)", "textarea", False, None)],
                     [("record", "Record proof of delivery",
                       f"AFD_SAL_FUL.delivery_pod(:{P}_DELIVERY_ID, :{P}_RECEIVED_BY, to_date(:{P}_POD_DATE, 'YYYY-MM-DD'), :{P}_REMARKS);", None, None, True)],
                     init=f"if :{P}_POD_DATE is null then :{P}_POD_DATE := to_char(sysdate, 'YYYY-MM-DD'); end if;")
    P = "P20516"
    PUR.action_modal(20516, "Record e-way bill",
                     "return '<div class=\"af-callout af-callout--info\"><div>Enter the e-way bill number generated on the government portal. "
                     "This system does not call the portal and does not generate numbers.</div></div>';",
                     ["DELIVERY_ID"],
                     [("EWB_NO", "E-way bill number (12 digits)", "text", True, None), ("EWB_DATE", "E-way bill date", "date", True, None)],
                     [("record", "Record", f"AFD_SAL_BILL.ewaybill_record(:{P}_DELIVERY_ID, :{P}_EWB_NO, to_date(:{P}_EWB_DATE, 'YYYY-MM-DD'));",
                       None, "Record this e-way bill number against the delivery?", True)])


# ----------------------------------------------------------------------------------------- billing
def billing():
    PUR.list_page(20600, "Sales invoices", "Tax invoices with CGST, SGST, IGST and cess by line, export invoices under LUT or with tax, and "
                  "their posting. Posting sends events to the Finance outbox; no ledger, receivable or payment is recorded here.",
                  f"select x.*, {CO} from AFD_SAL_INVOICES_V x",
                  "invoice_id::hidden|invoice_ref:Number|invoice_date:Date:date|invoice_type:Type:status|customer_label:Customer|customer_gstin:GSTIN|"
                  "order_no:Order|currency_code:Currency|supply_type:Supply|place_of_supply:Place of supply|taxable_amount:Taxable:money|"
                  "cgst_amount:CGST:money|sgst_amount:SGST:money|igst_amount:IGST:money|cess_amount:Cess:money|tax_amount:Tax:money|"
                  "round_off:Round-off:money|total_amount:Total:money|total_amount_base:Total (base):money|credited_amount:Credited:money|"
                  "debited_amount:Debited:money|open_invoiced_amount:Net invoiced:money|due_date:Due:date|doc_status:Status:status|"
                  "einv_status:E-invoice:status|irn:IRN|company_name:Company",
                  "invoice_id", open_page=20601, open_item="P20601_INVOICE_ID", icon="fa-file-text", sort="invoice_id",
                  default=["invoice_ref", "invoice_date", "customer_label", "supply_type", "taxable_amount", "tax_amount", "total_amount",
                           "doc_status", "einv_status"])
    nav("sales-invoices", "Invoices", 60, 20600)
    pid, P = 20601, "P20601"
    K = f"{P}_INVOICE_ID"
    cn = can("SALES_INVOICE", K)
    sm = summary("AFD_SAL_INVOICES_V", "invoice_id", K, [
        ("Number", f"{H}(d.invoice_ref)"), ("Status", "AFD_SAL_UI.status_badge(d.doc_status)"), ("Customer", f"{H}(d.customer_label)"),
        ("GSTIN", f"{H}(nvl(d.customer_gstin, 'unregistered'))"),
        ("Supply", f"{H}(d.supply_type || nvl2(d.place_of_supply, ' / ' || d.place_of_supply, null))"),
        ("Taxable", money("d.taxable_amount", "d.currency_code")),
        ("CGST / SGST / IGST", f"{H}(d.cgst_amount || ' / ' || d.sgst_amount || ' / ' || d.igst_amount)"),
        ("Cess", money("d.cess_amount", "d.currency_code")), ("Round-off", money("d.round_off", "d.currency_code")),
        ("Total", money("d.total_amount", "d.currency_code")), ("E-invoice", "AFD_SAL_UI.status_badge(d.einv_status)"),
        ("IRN", f"{H}(nvl(d.irn, '-'))")],
        "    if d.einv_status in ('PENDING_PREPARATION','PREPARED','VALIDATION_FAILED') then\n"
        "      l := l || '<div class=\"af-callout af-callout--info\"><div>E-invoice readiness only: the payload is prepared for review; the IRN is '"
        "|| 'entered after registration on the government portal. This system never generates or registers an IRN.</div></div>';\n"
        "    end if;\n")
    document(pid, "Sales invoice", "Draft invoices take their lines, prices and tax from the order and delivery; only quantities can be reduced "
             "and charges added. Posting fixes the number and sends the revenue, tax and cost events to the Finance outbox.",
             (20600, "Sales invoices"), "fa-file-text", "AFD_SAL_INVOICES", "invoice_id", "SALES_INVOICE", "AFD_SAL_INVOICES_V",
             [("invoice_no", {"kind": "display", "label": "Number"}), ("invoice_type", {"kind": "display"}), ("invoice_date", {"kind": "display"}),
              ("currency_code", {"kind": "display"}), "payment_term_id", "due_date", ("export_port", {"label": "Port of export"}),
              ("shipping_bill_no", {"label": "Shipping bill number"}), ("shipping_bill_date", {"label": "Shipping bill date"}), "terms", "remarks"],
             sm,
             [("recalc", "Recalculate", f"AFD_SAL_BILL.invoice_recalc(:{K});", cn("EDIT"), None, None),
              ("submit", "Submit", f"AFD_SAL_BILL.invoice_submit(:{K}, null, {rk(P, 'INV-SUBMIT', K)});", cn("SUBMIT"),
               "Submit this invoice? It is approved automatically unless the company approves invoices.", None, True),
              ("post", "Post invoice", f"AFD_SAL_BILL.invoice_post(:{K}, {rk(P, 'INV-POST', K)});", cn("POST"),
               "Post this invoice? The number is fixed and Finance events are created; a posted invoice is corrected by notes or cancellation.",
               None, True),
              ("einvoice", "Prepare e-invoice payload", f":{P}_NEW_ID := AFD_SAL_BILL.einvoice_prepare(:{K});", cn("EINVOICE"),
               "Prepare the e-invoice payload for review? Nothing is sent to the government portal.", None),
              ("cancel", "Cancel invoice", f"AFD_SAL_BILL.invoice_cancel(:{K}, :{P}_ACTION_NOTE);", cn("CANCEL"),
               "Cancel this invoice? A posted invoice is reversed in the Finance outbox and its quantities become invoiceable again.",
               None, False, True)],
             links=[("irn", "Record IRN", 20604, {"P20604_INVOICE_ID": f"&{K}."}, cn("IRN"), "fa-pencil"),
                    ("credit-note", "Create credit note", 20614, {"P20614_INVOICE_ID": f"&{K}.", "P20614_KIND": "CREDIT"}, cn("CREDIT_NOTE"), "fa-minus-circle"),
                    ("debit-note", "Create debit note", 20614, {"P20614_INVOICE_ID": f"&{K}.", "P20614_KIND": "DEBIT"}, cn("DEBIT_NOTE"), "fa-plus-circle"),
                    ("return", "Create return", 20704, {"P20704_INVOICE_ID": f"&{K}."}, cn("RETURN"), "fa-undo")],
             print_type="SALES_INVOICE", after=f"AFD_SAL_BILL.invoice_recalc(:{K});",
             regions=[lines_ir("lines", "Invoice lines", 40,
                               lines_sql("AFD_SAL_INVOICE_LINES", "invoice_line_id", "invoice_id", K, "AFD_SAL_INVOICES_V"),
                               "line_id::hidden|line_no:Line:num|line_kind:Kind:status|charge_kind:Charge|item_code:Item|description:Description|"
                               "hsn_sac_code:HSN/SAC|unit_code:Unit|quantity:Quantity:num|unit_price:Price:money|discount_pct:Discount %:num|"
                               "taxable_amount:Taxable:money|tax_rate:Tax %:num|cgst_amount:CGST:money|sgst_amount:SGST:money|igst_amount:IGST:money|"
                               "cess_amount:Cess:money|tax_amount:Tax:money|line_total:Total:money|credited_qty:Credited:num|returned_qty:Returned:num",
                               "line_id", K, pid, link=(20602, {"P20602_INVOICE_LINE_ID": "\\#LINE_ID#\\", "P20602_INVOICE_ID": f"&{K}."}),
                               default=["line_no", "item_code", "description", "hsn_sac_code", "quantity", "unit_price", "taxable_amount", "tax_rate",
                                        "cgst_amount", "sgst_amount", "igst_amount", "line_total"]),
                      add_button("add-charge", "Add charge", "lines", 20602, {"P20602_INVOICE_ID": f"&{K}."}, cn("EDIT")),
                      PUR.refresh_on_close("lines", ident="closed-lines", reload=True),
                      lines_ir("gst", "E-invoice preparation", 60,
                               f"select r.request_id, r.attempt_no, r.req_status, r.error_count, r.errors, r.reference_no, r.reference_date, r.recorded_by, r.created_at "
                               f"from AFD_SAL_GST_REQUESTS_V r where r.doc_type = 'SALES_INVOICE' and r.doc_id = :{K}",
                               "request_id::hidden|attempt_no:Attempt:num|req_status:Status:status|error_count:Errors:num|errors:Validation messages|"
                               "reference_no:IRN|reference_date:Ack date:date|recorded_by:Recorded by|created_at:Prepared:ts",
                               "request_id", K, pid, link=(20621, {"P20621_REQUEST_ID": "\\#REQUEST_ID#\\"}), no_data="Not prepared.")])
    PUR.modal_form(20602, "Invoice line", "AFD_SAL_INVOICE_LINES", "invoice_line_id",
                   [("line_kind", {"kind": "hidden"}), ("charge_kind", {"label": "Charge (charge lines)"}), "description",
                    ("quantity", {"label": "Quantity (goods lines can only be reduced)"}), ("unit_price", {"label": "Amount per unit (charge lines)"}),
                    ("tax_id", {"label": "Tax code (charge lines)"}), ("hsn_sac_code", {"label": "SAC (charge lines)"}),
                    ("line_no", {"kind": "hidden"})],
                   parent=("invoice_id", "AFD_SAL_INVOICES", "invoice_id"),
                   defaults={"line_no": line_no_default("AFD_SAL_INVOICE_LINES", "invoice_id", "P20602_INVOICE_ID"), "line_kind": "'CHARGE'",
                             "charge_kind": "'FREIGHT'", "quantity": "1"},
                   after="AFD_SAL_BILL.invoice_recalc(:P20602_INVOICE_ID);",
                   can_edit="AFD_SAL_UI.can('EDIT', 'SALES_INVOICE', :P20602_INVOICE_ID) = 'Y'",
                   can_create="AFD_SAL_UI.can('EDIT', 'SALES_INVOICE', :P20602_INVOICE_ID) = 'Y'", delete=True, width="720",
                   note="Freight, packing, insurance and handling are added as charge lines with their own tax code. Goods lines keep the "
                        "price, discount and tax of the order; reduce their quantity when less is to be billed.")
    P = "P20604"
    PUR.action_modal(20604, "Record IRN",
                     "return '<div class=\"af-callout af-callout--info\"><div>Enter the IRN and acknowledgement returned by the government "
                     "e-invoice portal after you registered the prepared payload there. This system never generates an IRN.</div></div>';",
                     ["INVOICE_ID"],
                     [("IRN", "IRN (64 characters)", "text", True, None), ("ACK_NO", "Acknowledgement number", "text", True, None),
                      ("ACK_DATE", "Acknowledgement date", "date", True, None)],
                     [("record", "Record", f"AFD_SAL_BILL.einvoice_record(:{P}_INVOICE_ID, trim(:{P}_IRN), trim(:{P}_ACK_NO), to_date(:{P}_ACK_DATE, 'YYYY-MM-DD'));",
                       None, "Record this IRN against the invoice? It cannot be changed afterwards.", True)])

    note_type = f"case when :P20611_NOTE_KIND = 'DEBIT' then 'SALES_DEBIT_NOTE' else 'CREDIT_NOTE' end"
    PUR.list_page(20610, "Credit and debit notes", "Corrections to posted invoices: returns, price differences, tax adjustments, discounts and shortages. "
                  "A note can never credit more than was invoiced.",
                  f"select x.*, {CO} from AFD_SAL_NOTES_V x",
                  "note_id::hidden|note_ref:Number|note_kind:Kind:status|note_date:Date:date|reason_code:Reason:status|customer_label:Customer|"
                  "invoice_no:Invoice|currency_code:Currency|supply_type:Supply|taxable_amount:Taxable:money|tax_amount:Tax:money|"
                  "total_amount:Total:money|doc_status:Status:status|posted_at:Posted:ts|company_name:Company",
                  "note_id", open_page=20611, open_item="P20611_NOTE_ID", icon="fa-exchange", sort="note_id")
    nav("sales-notes", "Credit and debit notes", 62, 20610)
    pid, P = 20611, "P20611"
    K = f"{P}_NOTE_ID"
    cn = can("CREDIT_NOTE", K)
    sm = summary("AFD_SAL_NOTES_V", "note_id", K, [
        ("Number", f"{H}(d.note_ref)"), ("Kind", f"{H}(initcap(d.note_kind) || ' note')"), ("Status", "AFD_SAL_UI.status_badge(d.doc_status)"),
        ("Customer", f"{H}(d.customer_label)"), ("Invoice", f"{H}(d.invoice_no)"), ("Taxable", money("d.taxable_amount", "d.currency_code")),
        ("Tax", money("d.tax_amount", "d.currency_code")), ("Total", money("d.total_amount", "d.currency_code"))])
    document(pid, "Credit or debit note", "Lines refer to the invoice lines they correct. Tax follows the original invoice's supply type.",
             (20610, "Credit and debit notes"), "fa-exchange", "AFD_SAL_NOTES", "note_id", "CREDIT_NOTE", "AFD_SAL_NOTES_V",
             [("note_no", {"kind": "display", "label": "Number"}), ("note_date", {"kind": "display"}), ("currency_code", {"kind": "display"}),
              "reason_code", "remarks"],
             sm,
             [("submit", "Submit", f"AFD_SAL_BILL.note_submit(:{K}, {rk(P, 'NOTE-SUBMIT', K)});", cn("SUBMIT"), "Submit this note?", None, True),
              ("post", "Post note", f"AFD_SAL_BILL.note_post(:{K}, {rk(P, 'NOTE-POST', K)});", cn("POST"),
               "Post this note? Finance events are created and the invoice's credited amounts change.", None, True),
              ("cancel", "Cancel note", f"AFD_SAL_BILL.note_cancel(:{K}, :{P}_ACTION_NOTE);", cn("CANCEL"), "Cancel this note?", None, False, True)],
             print_type=f"&{P}_PRINT_TYPE.", keep_items=["note_kind"], timeline_type=note_type,
             regions=[PUR.plain_hidden(f"{P}_PRINT_TYPE", 95, "header", protect=False),
                      A.process_code("print-type", "Print type", 30, f":{P}_PRINT_TYPE := {note_type};", point="beforeHeader"),
                      lines_ir("lines", "Note lines", 40,
                               f"select nl.note_line_id, nl.line_no, il.line_no invoice_line_no, nl.description, nl.quantity, nl.unit_price, nl.taxable_amount, "
                               f"nl.tax_rate, nl.tax_only, nl.cgst_amount, nl.sgst_amount, nl.igst_amount, nl.cess_amount, nl.tax_amount, nl.line_total "
                               f"from AFD_SAL_NOTE_LINES nl join AFD_SAL_INVOICE_LINES il on il.invoice_line_id = nl.invoice_line_id where nl.note_id = :{K} "
                               f"and exists (select 1 from AFD_SAL_NOTES_V v where v.note_id = nl.note_id)",
                               "note_line_id::hidden|line_no:Line:num|invoice_line_no:Invoice line:num|description:Description|quantity:Quantity:num|"
                               "unit_price:Price:money|taxable_amount:Taxable:money|tax_rate:Tax %:num|tax_only:Tax only|cgst_amount:CGST:money|"
                               "sgst_amount:SGST:money|igst_amount:IGST:money|cess_amount:Cess:money|tax_amount:Tax:money|line_total:Total:money",
                               "note_line_id", K, pid, link=(20613, {"P20613_NOTE_LINE_ID": "\\#NOTE_LINE_ID#\\", "P20613_NOTE_ID": f"&{K}."})),
                      add_button("add-line", "Add line", "lines", 20612, {"P20612_NOTE_ID": f"&{K}."}, cn("EDIT")),
                      PUR.refresh_on_close("lines", ident="closed-lines", reload=True)])
    P = "P20612"
    PUR.action_modal(20612, "Add note line", None, ["NOTE_ID"],
                     [("INVOICE_LINE_ID", "Invoice line", "select", True,
                       sel(f"select il.line_no || ' - ' || il.description || ' (qty ' || il.quantity || ', credited ' || il.credited_qty || ', '"
                           " || il.line_total || ')' d, il.invoice_line_id r from AFD_SAL_INVOICE_LINES il join AFD_SAL_NOTES n on n.invoice_id = il.invoice_id "
                           f"where n.note_id = :{P}_NOTE_ID and exists (select 1 from AFD_SAL_NOTES_V v where v.note_id = n.note_id) order by il.line_no")),
                      ("QTY", "Quantity (for quantity corrections)", "number", False, None),
                      ("AMOUNT", "Taxable amount (for value corrections)", "number", False, None),
                      ("TAX_ONLY", "Tax only correction", "select", True, static_sel([("No", "N"), ("Yes", "Y")])),
                      ("DESCRIPTION", "Description", "text", False, None)],
                     [("add", "Add line", f"AFD_SAL_BILL.note_add_line(:{P}_NOTE_ID, :{P}_INVOICE_LINE_ID, to_number(:{P}_QTY), to_number(:{P}_AMOUNT), "
                       f":{P}_TAX_ONLY, :{P}_DESCRIPTION);", f"AFD_SAL_UI.can('EDIT', 'CREDIT_NOTE', :{P}_NOTE_ID) = 'Y'", None, True)],
                     init=f"if :{P}_TAX_ONLY is null then :{P}_TAX_ONLY := 'N'; end if;", width="720")
    P = "P20613"
    PUR.action_modal(20613, "Note line",
                     f"""declare l clob;
begin
  for x in (select nl.* from AFD_SAL_NOTE_LINES nl where nl.note_line_id = :{P}_NOTE_LINE_ID
             and exists (select 1 from AFD_SAL_NOTES_V v where v.note_id = nl.note_id)) loop
    l := '<div class="af-doc-summary"><div><span>Description</span><strong>' || apex_escape.html(x.description) || '</strong></div>'
      || '<div><span>Quantity</span><strong>' || nvl(to_char(x.quantity), '-') || '</strong></div>'
      || '<div><span>Taxable</span><strong>' || x.taxable_amount || '</strong></div>'
      || '<div><span>Tax</span><strong>' || x.tax_amount || '</strong></div></div>';
  end loop;
  return l;
end;""", ["NOTE_LINE_ID", "NOTE_ID"], [],
                     [("remove", "Remove line", f"AFD_SAL_BILL.note_remove_line(:{P}_NOTE_LINE_ID);",
                       f"AFD_SAL_UI.can('EDIT', 'CREDIT_NOTE', :{P}_NOTE_ID) = 'Y'", "Remove this line?", False)])
    P = "P20614"
    PUR.action_modal(20614, "New credit or debit note",
                     f"return AFD_SAL_UI.related_html('SALES_INVOICE', :{P}_INVOICE_ID);", ["INVOICE_ID", "KIND", "REQUEST_KEY"],
                     [("REASON", "Reason", "select", True, static_sel([(v.replace("_", " ").title(), v) for v in
                                                                      SAL_DDL["AFD_SAL_NOTES"]["reason_code"]["values"] if v != "RETURN"])),
                      ("REMARKS", "Remarks", "textarea", False, None)],
                     [("create", "Create note", f":{P}_NEW_ID := AFD_SAL_BILL.note_create(:{P}_INVOICE_ID, :{P}_KIND, :{P}_REASON, :{P}_REMARKS, :{P}_REQUEST_KEY);",
                       None, None, True)],
                     init=f":{P}_REQUEST_KEY := 'SAL-NOTE:' || :{P}_INVOICE_ID || ':' || rawtohex(sys_guid());",
                     goto=(20611, "P20611_NOTE_ID"))

    PUR.list_page(20620, "E-invoice and e-way bill readiness", "Payloads prepared for review and the references entered by users after "
                  "registration on the government portals. No portal is called and no IRN or e-way bill number is generated here.",
                  f"select x.*, {CO} from AFD_SAL_GST_REQUESTS_V x",
                  "request_id::hidden|request_kind:Kind:status|doc_type:Document type|doc_no:Document|attempt_no:Attempt:num|schema_version:Schema|"
                  "req_status:Status:status|error_count:Errors:num|errors:Validation messages|reference_no:Reference|reference_date:Reference date:date|"
                  "recorded_by:Recorded by|created_at:Prepared:ts|company_name:Company",
                  "request_id", open_page=20621, open_item="P20621_REQUEST_ID", modal_open=True, icon="fa-qrcode", sort="request_id")
    nav("sales-gst", "E-invoice and e-way bill", 64, 20620)
    P = "P20621"
    page(20621, "Prepared GST payload", [
        A.region_plsql("payload", "Payload", 10,
                       f"""declare l clob;
begin
  for r in (select q.*, v.errors from AFD_SAL_GST_REQUESTS q join AFD_SAL_GST_REQUESTS_V v on v.request_id = q.request_id where q.request_id = :{P}_REQUEST_ID) loop
    l := '<div class="af-callout af-callout--warning"><div>Development payload for review only. It is not registered with any government portal.</div></div>'
      || '<div class="af-doc-summary"><div><span>Kind</span><strong>' || apex_escape.html(r.request_kind) || '</strong></div>'
      || '<div><span>Document</span><strong>' || apex_escape.html(r.doc_no) || '</strong></div>'
      || '<div><span>Status</span><strong>' || AFD_SAL_UI.status_badge(r.req_status) || '</strong></div>'
      || '<div><span>Schema</span><strong>' || apex_escape.html(r.schema_version) || '</strong></div></div>';
    for e in (select log_kind, field_path, message from AFD_SAL_GST_LOG where request_id = r.request_id order by log_id) loop
      l := l || '<p><strong>' || apex_escape.html(e.log_kind) || '</strong> ' || apex_escape.html(e.field_path) || ': ' || apex_escape.html(e.message) || '</p>';
    end loop;
    l := l || '<pre class="af-json">' || apex_escape.html(dbms_lob.substr(r.payload, 30000, 1)) || '</pre>';
  end loop;
  return nvl(l, '<p class="af-muted">This payload is not available to you.</p>');
end;""", slot="contentBody"),
        A.region_static("hold", "Hidden", 20, None, slot="contentBody"),
        PUR.plain_hidden(f"{P}_REQUEST_ID", 1, "hold")], modal=True, width="900")


# ----------------------------------------------------------------------------------------- returns
def returns():
    PUR.list_page(20700, "Sales returns", "Customer returns against dispatched deliveries and posted invoices: receipt into quarantine, "
                  "inspection, restocking, credit notes and replacements. A return can never exceed what was dispatched and not yet returned.",
                  f"select x.*, {CO} from AFD_SAL_RETURNS_V x",
                  "return_id::hidden|return_no:Number|return_date:Date:date|customer_label:Customer|invoice_no:Invoice|delivery_no:Delivery|"
                  "warehouse_code:Warehouse|reason_code:Reason:status|reason_text:Details|return_qty:Quantity:num|received_qty:Received:num|"
                  "doc_status:Status:status|credit_note_no:Credit note|replacement_order_no:Replacement order|company_name:Company",
                  "return_id", open_page=20701, open_item="P20701_RETURN_ID", create_page=20704, create_label="New return",
                  icon="fa-undo", sort="return_id")
    nav("sales-returns", "Returns", 70, 20700)
    P = "P20704"
    PUR.action_modal(20704, "New sales return", None, ["REQUEST_KEY"],
                     [co_field(P), cust_field(P),
                      ("INVOICE_ID", "Posted invoice", "select", False,
                       sel(f"select invoice_ref || ' - ' || to_char(invoice_date, 'YYYY-MM-DD') d, invoice_id r from AFD_SAL_INVOICES_V "
                           f"where customer_id = :{P}_CUSTOMER_ID and doc_status = 'POSTED' order by invoice_id desc", cascade=f"{P}_CUSTOMER_ID")),
                      ("DELIVERY_ID", "Dispatched delivery", "select", False,
                       sel(f"select delivery_no || ' - ' || to_char(delivery_date, 'YYYY-MM-DD') d, delivery_id r from AFD_SAL_DELIVERIES_V "
                           f"where customer_id = :{P}_CUSTOMER_ID and doc_status in ('DISPATCHED','DELIVERED') order by delivery_id desc",
                           cascade=f"{P}_CUSTOMER_ID")),
                      ("WAREHOUSE_ID", "Receiving warehouse", "select", True,
                       sel(f"select warehouse_name || ' (' || warehouse_code || ')' d, warehouse_id r from AFD_WAREHOUSES where company_id = :{P}_COMPANY_ID "
                           "and status = 'ACTIVE' order by 1", cascade=f"{P}_COMPANY_ID")),
                      ("REASON", "Reason", "select", True, static_sel([(v.replace("_", " ").title(), v) for v in
                                                                      SAL_DDL["AFD_SAL_RETURNS"]["reason_code"]["values"]])),
                      ("REASON_TEXT", "Details", "textarea", False, None)],
                     [("create", "Create return",
                       f":{P}_NEW_ID := AFD_SAL_RET.return_create(:{P}_CUSTOMER_ID, :{P}_INVOICE_ID, :{P}_DELIVERY_ID, :{P}_WAREHOUSE_ID, :{P}_REASON, "
                       f":{P}_REASON_TEXT, :{P}_REQUEST_KEY);", None, None, True)],
                     init=company_default(f"{P}_COMPANY_ID") + "\n"
                          f"if :{P}_INVOICE_ID is not null then select company_id, customer_id into :{P}_COMPANY_ID, :{P}_CUSTOMER_ID from AFD_SAL_INVOICES_V where invoice_id = :{P}_INVOICE_ID; end if;\n"
                          f"if :{P}_DELIVERY_ID is not null then select company_id, customer_id, warehouse_id into :{P}_COMPANY_ID, :{P}_CUSTOMER_ID, :{P}_WAREHOUSE_ID "
                          f"from AFD_SAL_DELIVERIES_V where delivery_id = :{P}_DELIVERY_ID; end if;\n"
                          f":{P}_REQUEST_KEY := 'SAL-RET:' || rawtohex(sys_guid());",
                     goto=(20701, "P20701_RETURN_ID"))
    pid, P = 20701, "P20701"
    K = f"{P}_RETURN_ID"
    cn = can("SALES_RETURN", K)
    sm = summary("AFD_SAL_RETURNS_V", "return_id", K, [
        ("Number", f"{H}(d.return_no)"), ("Status", "AFD_SAL_UI.status_badge(d.doc_status)"), ("Customer", f"{H}(d.customer_label)"),
        ("Invoice", f"{H}(nvl(d.invoice_no, '-'))"), ("Delivery", f"{H}(nvl(d.delivery_no, '-'))"), ("Warehouse", f"{H}(d.warehouse_code)"),
        ("Received", "d.received_qty || ' of ' || d.return_qty"), ("Credit note", f"{H}(nvl(d.credit_note_no, '-'))"),
        ("Replacement", f"{H}(nvl(d.replacement_order_no, '-'))")])
    document(pid, "Sales return", "Returned goods are received into quarantine through Inventory, then inspected: accepted stock is restocked, "
             "damaged and rejected stock stays out of available stock. Credit notes and replacement orders follow from the inspection.",
             (20700, "Sales returns"), "fa-undo", "AFD_SAL_RETURNS", "return_id", "SALES_RETURN", "AFD_SAL_RETURNS_V",
             [("return_no", {"kind": "display", "label": "Number"}), ("return_date", {"kind": "display"}), ("warehouse_id", {"label": "Receiving warehouse"}),
              "reason_code", "reason_text", ("close_remarks", {"kind": "display", "label": "Closing remarks"})],
             sm,
             [("submit", "Submit", f"AFD_SAL_RET.return_submit(:{K}, {rk(P, 'SRN-SUBMIT', K)});", cn("SUBMIT"), "Submit this return?", None, True),
              ("receive", "Receive all", f"AFD_SAL_RET.return_receive(:{K}, null, {rk(P, 'SRN-RECEIVE', K)});", cn("RECEIVE"),
               "Receive every open quantity of this return into quarantine?", None, True),
              ("refresh", "Check receipt", f"AFD_SAL_RET.return_refresh(:{K});", cn("REFRESH"), None, None),
              ("credit", "Create credit note", f":{P}_NEW_ID := AFD_SAL_BILL.note_from_return(:{K}, {rk(P, 'SRN-CREDIT', K)});", cn("CREDIT"),
               "Create a draft credit note for the received lines marked for credit?", (20611, "P20611_NOTE_ID")),
              ("replace", "Create replacement order", f":{P}_NEW_ID := AFD_SAL_RET.return_replace(:{K}, {rk(P, 'SRN-REPLACE', K)});", cn("REPLACE"),
               "Create a replacement order for the received lines marked for replacement?", (20401, "P20401_ORDER_ID")),
              ("close", "Close return", f"AFD_SAL_RET.return_close(:{K}, :{P}_ACTION_NOTE);", cn("CLOSE"), "Close this return?", None, False, True),
              ("cancel", "Cancel return", f"AFD_SAL_RET.return_cancel(:{K}, :{P}_ACTION_NOTE);", cn("CANCEL"), "Cancel this return?", None, False, True)],
             links=[("receive-part", "Receive part", 20705, {"P20705_RETURN_ID": f"&{K}."}, cn("RECEIVE"), "fa-sign-in")],
             print_type="SALES_RETURN",
             regions=[lines_ir("lines", "Return lines", 40,
                               lines_sql("AFD_SAL_RETURN_LINES", "return_line_id", "return_id", K, "AFD_SAL_RETURNS_V"),
                               "line_id::hidden|line_no:Line:num|item_code:Item|unit_code:Unit|quantity:Quantity:num|batch_no:Batch|serial_numbers:Serials|"
                               "disposition:Disposition:status|received_qty:Received:num|accepted_qty:Accepted:num|damaged_qty:Damaged:num|"
                               "rejected_qty:Rejected:num|credited_qty:Credited:num|replaced_qty:Replaced:num|inspection_note:Inspection note",
                               "line_id", K, pid, link=(20703, {"P20703_RETURN_LINE_ID": "\\#LINE_ID#\\", "P20703_RETURN_ID": f"&{K}."}),
                               default=["line_no", "item_code", "unit_code", "quantity", "disposition", "received_qty", "accepted_qty",
                                        "damaged_qty", "rejected_qty", "credited_qty", "replaced_qty"]),
                      add_button("add-line", "Add line", "lines", 20702, {"P20702_RETURN_ID": f"&{K}."}, cn("EDIT")),
                      PUR.refresh_on_close("lines", ident="closed-lines", reload=True)])
    P = "P20702"
    PUR.action_modal(20702, "Add return line", None, ["RETURN_ID"],
                     [("DELIVERY_LINE_ID", "Delivered line", "select", True,
                       sel(f"select d.delivery_no || ' line ' || dl.line_no || ' - ' || i.item_code || ' (returnable ' "
                           f"|| AFD_SAL_RET.returnable_qty(dl.delivery_line_id) || ')' d, dl.delivery_line_id r "
                           f"from AFD_SAL_DELIVERY_LINES dl join AFD_SAL_DELIVERIES d on d.delivery_id = dl.delivery_id join AFD_ITEMS i on i.item_id = dl.item_id "
                           f"join AFD_SAL_RETURNS_V r on r.return_id = :{P}_RETURN_ID and r.customer_id = d.customer_id "
                           "where dl.line_status = 'DISPATCHED' and (d.delivery_id = r.delivery_id or (r.delivery_id is null and (r.invoice_id is null "
                           "or exists (select 1 from AFD_SAL_INVOICE_LINES il where il.invoice_id = r.invoice_id and il.delivery_line_id = dl.delivery_line_id)))) "
                           "order by d.delivery_id desc, dl.line_no")),
                      ("QTY", "Quantity returned", "number", True, None),
                      ("DISPOSITION", "Settle by", "select", True, static_sel([("Credit note", "CREDIT"), ("Replacement", "REPLACE"), ("Nothing", "NONE")])),
                      ("BATCH", "Batch", "text", False, None), ("SERIALS", "Serial numbers (comma separated)", "textarea", False, None)],
                     [("add", "Add line", f"AFD_SAL_RET.return_add_line(:{P}_RETURN_ID, :{P}_DELIVERY_LINE_ID, to_number(:{P}_QTY), :{P}_DISPOSITION, "
                       f":{P}_BATCH, :{P}_SERIALS);", f"AFD_SAL_UI.can('EDIT', 'SALES_RETURN', :{P}_RETURN_ID) = 'Y'", None, True)],
                     init=f"if :{P}_DISPOSITION is null then :{P}_DISPOSITION := 'CREDIT'; end if;", width="720")
    P = "P20703"
    PUR.action_modal(20703, "Return line",
                     f"""declare l clob;
begin
  for x in (select rl.*, i.item_code, i.item_name from AFD_SAL_RETURN_LINES rl join AFD_ITEMS i on i.item_id = rl.item_id
             where rl.return_line_id = :{P}_RETURN_LINE_ID and exists (select 1 from AFD_SAL_RETURNS_V v where v.return_id = rl.return_id)) loop
    l := '<div class="af-doc-summary"><div><span>Item</span><strong>' || apex_escape.html(x.item_code || ' ' || x.item_name) || '</strong></div>'
      || '<div><span>Returned</span><strong>' || x.quantity || '</strong></div><div><span>Received</span><strong>' || x.received_qty || '</strong></div>'
      || '<div><span>Accepted / damaged / rejected</span><strong>' || x.accepted_qty || ' / ' || x.damaged_qty || ' / ' || x.rejected_qty || '</strong></div></div>';
  end loop;
  return l;
end;""", ["RETURN_LINE_ID", "RETURN_ID", "REQUEST_KEY"],
                     [("ACCEPTED", "Accepted (restock)", "number", False, None), ("DAMAGED", "Damaged", "number", False, None),
                      ("REJECTED", "Rejected", "number", False, None), ("NOTE", "Inspection note", "textarea", False, None)],
                     [("inspect", "Record inspection",
                       f"AFD_SAL_RET.return_inspect(:{P}_RETURN_LINE_ID, to_number(:{P}_ACCEPTED), to_number(:{P}_DAMAGED), to_number(:{P}_REJECTED), "
                       f":{P}_NOTE, :{P}_REQUEST_KEY);", f"AFD_SAL_UI.can('INSPECT', 'SALES_RETURN', :{P}_RETURN_ID) = 'Y'",
                       "Record this inspection? Accepted stock becomes available; damaged and rejected stock is moved out of quarantine as such.", True),
                      ("remove", "Remove line", f"AFD_SAL_RET.return_remove_line(:{P}_RETURN_LINE_ID);",
                       f"AFD_SAL_UI.can('EDIT', 'SALES_RETURN', :{P}_RETURN_ID) = 'Y'", "Remove this line?", False)],
                     init=f":{P}_REQUEST_KEY := 'SAL-INSPECT:' || :{P}_RETURN_LINE_ID || ':' || rawtohex(sys_guid());", width="720")
    P = "P20705"
    PUR.action_modal(20705, "Receive part of a return", None, ["RETURN_ID", "REQUEST_KEY"],
                     [("LINES", "Lines received as line:quantity (for example 1:2, 2:1)", "text", True, None)],
                     [("receive", "Receive", "declare l_lines varchar2(4000);\nbegin\n" +
                       "\n".join("  " + x for x in translate_lines("AFD_SAL_RETURN_LINES", "return_id", "return_line_id", f"{P}_RETURN_ID", f"{P}_LINES").splitlines()) +
                       f"\n  AFD_SAL_RET.return_receive(:{P}_RETURN_ID, l_lines, :{P}_REQUEST_KEY);\nend;",
                       f"AFD_SAL_UI.can('RECEIVE', 'SALES_RETURN', :{P}_RETURN_ID) = 'Y'", None, True)],
                     init=f":{P}_REQUEST_KEY := 'SAL-RCV:' || :{P}_RETURN_ID || ':' || rawtohex(sys_guid());")


# ----------------------------------------------------------------------------------------- commission, targets, forecast
def incentives():
    page(20800, "Commission and targets", [
        head("Commission and targets", "Commission accruals from posted invoices, approval by period, targets against actual revenue, and a "
             "forecast that separates confirmed revenue from backlog and pipeline.", None, "fa-trophy"),
        A.region_static("cards", "Areas", 8, cards([
            (20802, "Commission accruals", "Accrued, approved and reversed commission by representative.", "fa-percent"),
            (20810, "Targets", "Targets by representative, team, territory or item with achievement.", "fa-bullseye"),
            (20820, "Forecast", "Confirmed revenue, committed backlog and unconfirmed pipeline for a month.", "fa-line-chart")]))])
    nav("sales-incentives", "Commission and targets", 75, 20800)
    PUR.list_page(20802, "Commission accruals", "Commission is a liability sent to Finance as an event when approved; nothing is paid here.",
                  f"select x.*, {CO} from AFD_SAL_COMMISSIONS_V x",
                  "commission_id::hidden|period_month:Month:date|rep_code:Rep|rep_name:Representative|rep_type:Type|rule_code:Rule|source_type:Source:status|"
                  "invoice_no:Invoice|basis_amount_base:Basis:money|quantity:Quantity:num|commission_base:Commission:money|entry_kind:Entry|"
                  "entry_status:Status:status|approved_by:Approved by|approved_at:Approved:ts|company_name:Company",
                  "commission_id", crumb=(20800, "Commission and targets"), icon="fa-percent", sort="commission_id",
                  extra=[PUR.link_button("approve", "Approve a period", 20, "report", 20801, icon="fa-check", slot="rightOfInteractiveReportSearchBar",
                                         condition=A.cond_expr("AFD_SAL.company_ids_csv('APPROVER') is not null")),
                         PUR.refresh_on_close("report", "closed-approve", reload=True)])
    P = "P20801"
    PUR.action_modal(20801, "Approve commission", None, [],
                     [co_field(P),
                      ("REP_ID", "Representative", "select", True, sel(SAL_LOVS["rep_id"][0].replace("{co}", f"{P}_COMPANY_ID"), cascade=f"{P}_COMPANY_ID")),
                      ("MONTH", "Month (any day in it)", "date", True, None)],
                     [("approve", "Approve", f"AFD_SAL_COM.approve_period(:{P}_COMPANY_ID, :{P}_REP_ID, to_date(:{P}_MONTH, 'YYYY-MM-DD'));", None,
                       "Approve the calculated commission of this representative for the month? A liability event is sent to Finance.", True)],
                     init=company_default(f"{P}_COMPANY_ID") + f"\nif :{P}_MONTH is null then :{P}_MONTH := to_char(add_months(trunc(sysdate, 'MM'), -1), 'YYYY-MM-DD'); end if;")
    PUR.list_page(20810, "Sales targets", "Targets in the company currency; actuals come from posted invoices net of credit notes.",
                  f"select x.*, {CO} from AFD_SAL_TARGETS_V x",
                  "target_id::hidden|period_type:Period|period_start:From:date|dimension:Dimension:status|dimension_label:For|target_amount_base:Target:money|"
                  "actual_amount_base:Actual:money|achievement_pct:Achievement %:num|target_qty:Target quantity:num|actual_qty:Actual quantity:num|"
                  "remarks:Remarks|company_name:Company",
                  "target_id", open_page=20811, open_item="P20811_TARGET_ID", create_page=20811, create_label="Add target", modal_open=True,
                  crumb=(20800, "Commission and targets"), icon="fa-bullseye")
    PUR.modal_form(20811, "Sales target", "AFD_SAL_TARGETS", "target_id",
                   ["company_id", "period_type", ("period_start", {"label": "Period start (first day)"}), "dimension", ("rep_id", {"label": "Representative"}),
                    "team_id", "territory_id", "item_id", ("target_amount_base", {"label": "Target amount (base currency)"}), "target_qty", "remarks"],
                   defaults={"period_type": "'MONTH'"},
                   can_create="AFD_SAL.company_ids_csv('APPROVER') is not null",
                   can_edit="AFD_SAL.has_cap_y(:P20811_COMPANY_ID, 'APPROVER') = 'Y'", delete=True)
    P = "P20820"
    page(20820, "Sales forecast", [
        head("Sales forecast", "Only confirmed revenue is revenue. Backlog is ordered but not yet invoiced; pipeline is open quotations and is "
             "never counted as revenue.", (20800, "Commission and targets"), "fa-line-chart"),
        form_region("inputs", "Month", 10),
        A.item(f"{P}_COMPANY_ID", "selectList", 10, "inputs", "Company", **REQ, **sel(MY_COMPANIES)),
        date_item(f"{P}_MONTH", 20, "inputs", "Month (any day in it)", req=True),
        A.button("show", "SHOW", "Show", 10, "inputs", slot="next", hot=True),
        A.process_code("init-values", "Initial values", 5, company_default(f"{P}_COMPANY_ID") +
                       f"\nif :{P}_MONTH is null then :{P}_MONTH := to_char(trunc(sysdate, 'MM'), 'YYYY-MM-DD'); end if;", point="beforeHeader"),
        A.region_plsql("result", "Forecast", 20,
                       f"""declare l clob; j clob;
begin
  j := AFD_SAL_COM.forecast_json(:{P}_COMPANY_ID, to_date(:{P}_MONTH, 'YYYY-MM-DD'));
  for r in (select * from json_table(j, '$' columns (m varchar2(7) path '$.month', cur varchar2(3) path '$.currency',
              rev number path '$.confirmed_revenue', backlog number path '$.committed_backlog', pipe number path '$.unconfirmed_pipeline',
              note varchar2(400) path '$.note'))) loop
    l := '<div class="af-doc-summary"><div><span>Month</span><strong>' || apex_escape.html(r.m) || '</strong></div>'
      || '<div><span>Confirmed revenue</span><strong>' || apex_escape.html(AFD_SAL_UI.money(r.rev, r.cur)) || '</strong></div>'
      || '<div><span>Committed backlog (not revenue)</span><strong>' || apex_escape.html(AFD_SAL_UI.money(r.backlog, r.cur)) || '</strong></div>'
      || '<div><span>Unconfirmed pipeline (not revenue)</span><strong>' || apex_escape.html(AFD_SAL_UI.money(r.pipe, r.cur)) || '</strong></div></div>'
      || '<p class="af-muted">' || apex_escape.html(r.note) || '</p>';
  end loop;
  return l;
exception when others then
  return '<div class="af-callout af-callout--warning"><div>' || apex_escape.html(regexp_replace(sqlerrm, '^ORA-[0-9]+: ', '')) || '</div></div>';
end;""", template="@/standard", items_to_submit=f"{P}_COMPANY_ID,{P}_MONTH"),
        A.branch_page("again", "Show", 10, 20820, items={f"{P}_COMPANY_ID": f"&{P}_COMPANY_ID.", f"{P}_MONTH": f"&{P}_MONTH."}),
    ])


# ----------------------------------------------------------------------------------------- reports
REPORT_CARDS = [(20901, "Revenue", "Posted invoices net of credit notes by customer, representative, territory and item.", "fa-bar-chart"),
                (20904, "Sales register", "Every invoice and note with GST break-up.", "fa-book"),
                (20902, "GST summary", "Taxable value and tax by month, supply type, HSN/SAC and rate.", "fa-balance-scale"),
                (20905, "Margin by item", "Revenue against cost of goods issued.", "fa-line-chart"),
                (20903, "Exposure ageing", "Invoices not yet credited by days past due (provisional: payments are not recorded here).", "fa-hourglass-half"),
                (20906, "Dispatch register", "Deliveries with transport and e-way bill details.", "fa-truck"),
                (20907, "Returns analysis", "Returned, accepted, damaged and rejected quantities by reason.", "fa-undo"),
                (20403, "Backorders", "Confirmed quantities waiting for stock.", "fa-hourglass-half"),
                (20407, "Credit exposure", "Limit, exposure and available credit per customer.", "fa-tachometer"),
                (20060, "Document history", "Every action on Sales documents.", "fa-history")]


def reports():
    page(20900, "Sales reports", [
        head("Sales reports", "Every report reads posted documents of your companies and customers and can be downloaded as CSV or Excel. "
             "Receivables, collections and bank balances belong to Finance and are not shown as settled here.", None, "fa-bar-chart"),
        A.region_static("cards", "Reports", 10, cards(REPORT_CARDS))])
    nav("sales-reports", "Reports", 85, 20900)
    crumb = (20900, "Sales reports")
    PUR.list_page(20901, "Revenue", "Revenue in the company currency from posted invoices, less posted credit notes, plus debit notes.",
                  "select rownum rid, x.source_type, x.doc_no, x.doc_date, c.customer_label, r.rep_name, "
                  "(select territory_name from AFD_SAL_TERRITORIES t where t.territory_id = x.territory_id) territory_name, "
                  "(select item_code || ' ' || item_name from AFD_ITEMS i where i.item_id = x.item_id) item_label, x.quantity, x.amount_base, x.cogs_value_base, "
                  "x.amount_base - nvl(x.cogs_value_base, 0) margin_base, " + CO +
                  " from AFD_SAL_REVENUE_V x left join AFD_SAL_CUSTOMERS_V c on c.customer_id = x.customer_id left join AFD_SAL_REPS r on r.rep_id = x.rep_id",
                  "rid::hidden|source_type:Source:status|doc_no:Document|doc_date:Date:date|customer_label:Customer|rep_name:Representative|"
                  "territory_name:Territory|item_label:Item|quantity:Quantity:num|amount_base:Revenue:money|cogs_value_base:Cost:money|"
                  "margin_base:Margin:money|company_name:Company", "rid", crumb=crumb, icon="fa-bar-chart")
    PUR.list_page(20902, "GST summary", "Outward supplies by month, supply type, HSN/SAC and rate, from posted invoices and notes.",
                  f"select rownum rid, x.*, {CO} from AFD_SAL_GST_SUMMARY_V x where x.{MINE}",
                  "rid::hidden|period_month:Month:date|doc_kind:Document:status|supply_type:Supply|hsn_sac_code:HSN/SAC|tax_rate:Rate %:num|"
                  "quantity:Quantity:num|taxable_amount:Taxable:money|cgst_amount:CGST:money|sgst_amount:SGST:money|igst_amount:IGST:money|"
                  "cess_amount:Cess:money|vat_amount:VAT:money|documents:Documents:num|company_name:Company", "rid", crumb=crumb, icon="fa-balance-scale")
    PUR.list_page(20903, "Exposure ageing", "Posted invoices not yet credited, by days past due. Payments are recorded in Finance, which is not "
                  "connected in this edition, so these amounts are provisional exposure, not settled receivables.",
                  f"select rownum rid, x.*, {CO} from AFD_SAL_EXPOSURE_AGEING_V x where x.{MINE}",
                  "rid::hidden|customer_label:Customer|invoice_no:Invoice|invoice_date:Date:date|due_date:Due:date|currency_code:Currency|"
                  "open_invoiced_amount:Net invoiced:money|open_invoiced_base:Net invoiced (base):money|days_past_due:Days past due:num|"
                  "ageing_bucket:Bucket:status|company_name:Company", "rid", crumb=crumb, icon="fa-hourglass-half")
    PUR.list_page(20904, "Sales register", "Posted and cancelled invoices and notes with the GST break-up.",
                  "select 'I' || x.invoice_id rid, 'Invoice' doc_kind, x.invoice_no doc_no, x.invoice_date doc_date, x.customer_label, x.customer_gstin, "
                  "x.supply_type, x.place_of_supply, x.taxable_amount, x.cgst_amount, x.sgst_amount, x.igst_amount, x.cess_amount, x.total_amount, "
                  "x.currency_code, x.doc_status, " + CO + " from AFD_SAL_INVOICES_V x where x.doc_status in ('POSTED','CANCELLED') union all "
                  "select 'N' || x.note_id, initcap(x.note_kind) || ' note', x.note_no, x.note_date, x.customer_label, null, x.supply_type, null, "
                  "x.taxable_amount, null, null, null, null, x.total_amount, x.currency_code, x.doc_status, " + CO +
                  " from AFD_SAL_NOTES_V x where x.doc_status in ('POSTED','CANCELLED')",
                  "rid::hidden|doc_kind:Document|doc_no:Number|doc_date:Date:date|customer_label:Customer|customer_gstin:GSTIN|supply_type:Supply|"
                  "place_of_supply:Place of supply|taxable_amount:Taxable:money|cgst_amount:CGST:money|sgst_amount:SGST:money|igst_amount:IGST:money|"
                  "cess_amount:Cess:money|total_amount:Total:money|currency_code:Currency|doc_status:Status:status|company_name:Company",
                  "rid", crumb=crumb, icon="fa-book")
    PUR.list_page(20905, "Margin by item", "Revenue against the cost of goods issued for the same documents, in the company currency.",
                  "select x.item_id, i.item_code, i.item_name, sum(x.quantity) quantity, sum(x.amount_base) revenue, sum(nvl(x.cogs_value_base, 0)) cost, "
                  "sum(x.amount_base) - sum(nvl(x.cogs_value_base, 0)) margin, case when sum(x.amount_base) <> 0 then "
                  "round(100 * (sum(x.amount_base) - sum(nvl(x.cogs_value_base, 0))) / sum(x.amount_base), 2) end margin_pct, "
                  "(select company_name from AFD_SAL_MY_COMPANIES_V m where m.company_id = x.company_id) company_name "
                  "from AFD_SAL_REVENUE_V x join AFD_ITEMS i on i.item_id = x.item_id group by x.company_id, x.item_id, i.item_code, i.item_name",
                  "item_id::hidden|item_code:Item|item_name:Item name|quantity:Quantity:num|revenue:Revenue:money|cost:Cost:money|margin:Margin:money|"
                  "margin_pct:Margin %:num|company_name:Company", "item_id", crumb=crumb, icon="fa-line-chart")
    PUR.list_page(20906, "Dispatch register", "Dispatched deliveries with transport, proof of delivery and e-way bill details.",
                  f"select x.*, {CO} from AFD_SAL_DELIVERIES_V x where x.doc_status in ('DISPATCHED','DELIVERED','REVERSAL_PENDING','REVERSED')",
                  "delivery_id::hidden|delivery_no:Delivery|dispatched_at:Dispatched:ts|order_no:Order|customer_label:Customer|warehouse_code:Warehouse|"
                  "transporter_name:Transporter|transport_mode:Mode|vehicle_no:Vehicle|lr_no:LR no.|distance_km:Km:num|total_qty:Quantity:num|"
                  "total_value:Value:money|cogs_value:Cost:money|pod_received_by:Received by|pod_date:POD date:date|eway_bill_no:E-way bill|"
                  "eway_status:E-way status:status|doc_status:Status:status|company_name:Company",
                  "delivery_id", open_page=20511, open_item="P20511_DELIVERY_ID", crumb=crumb, icon="fa-truck")
    PUR.list_page(20907, "Returns analysis", "Returned quantities by reason, item and outcome of inspection.",
                  "select rl.return_line_id, r.return_no, r.return_date, r.customer_label, r.reason_code, i.item_code, i.item_name, rl.quantity, "
                  "rl.received_qty, rl.accepted_qty, rl.damaged_qty, rl.rejected_qty, rl.disposition, rl.credited_qty, rl.replaced_qty, r.doc_status, "
                  "(select company_name from AFD_SAL_MY_COMPANIES_V m where m.company_id = r.company_id) company_name "
                  "from AFD_SAL_RETURN_LINES rl join AFD_SAL_RETURNS_V r on r.return_id = rl.return_id join AFD_ITEMS i on i.item_id = rl.item_id",
                  "return_line_id::hidden|return_no:Return|return_date:Date:date|customer_label:Customer|reason_code:Reason:status|item_code:Item|"
                  "item_name:Item name|quantity:Returned:num|received_qty:Received:num|accepted_qty:Accepted:num|damaged_qty:Damaged:num|"
                  "rejected_qty:Rejected:num|disposition:Disposition:status|credited_qty:Credited:num|replaced_qty:Replaced:num|doc_status:Status:status|"
                  "company_name:Company", "return_line_id", crumb=crumb, icon="fa-undo")


# ----------------------------------------------------------------------------------------- print
PRINT_BACK = {"SALES_QUOTATION": (20311, "P20311_QUOTE_ID"), "SALES_ORDER": (20401, "P20401_ORDER_ID"),
              "PICK_LIST": (20501, "P20501_PICK_LIST_ID"), "DELIVERY_NOTE": (20511, "P20511_DELIVERY_ID"),
              "PACKING_LIST": (20511, "P20511_DELIVERY_ID"), "SALES_INVOICE": (20601, "P20601_INVOICE_ID"),
              "CREDIT_NOTE": (20611, "P20611_NOTE_ID"), "SALES_DEBIT_NOTE": (20611, "P20611_NOTE_ID"), "SALES_RETURN": (20701, "P20701_RETURN_ID")}


def print_page():
    P = "P20950"
    lang_lov = ("select distinct t.language_code d, t.language_code r from AFD_CFG_DOCUMENT_TEMPLATES t "
                f"where t.status = 'ACTIVE' and t.template_type = :{P}_DOC_TYPE "
                "and t.company_id in (select company_id from AFD_SAL_MY_COMPANIES_V) order by 1")
    back = "case :P20950_DOC_TYPE " + " ".join(
        f"when '{k}' then apex_page.get_url(p_page => {v[0]}, p_items => '{v[1]}', p_values => :P20950_DOC_ID)" for k, v in PRINT_BACK.items()) + \
        " else apex_page.get_url(p_page => 20000) end"
    page(20950, "Sales print", [
        A.region_static("buttons", "Buttons", 5, None, template="@/buttons-container", css="af-no-print"),
        PUR.plain_hidden(f"{P}_DOC_TYPE", 1, "buttons"),
        PUR.plain_hidden(f"{P}_DOC_ID", 2, "buttons"),
        A.item(f"{P}_LANG", "selectList", 3, "buttons", "Template language", **FLD, **sel(lang_lov, "Session language")),
        A.region_plsql("back", "Back", 6,
                       f"declare u varchar2(4000);\nbegin\n  u := {back};\n"
                       "  return '<a class=\"t-Button t-Button--noUI af-no-print\" href=\"' || apex_escape.html_attribute(u) || '\">Back</a>';\nend;",
                       css="af-no-print"),
        A.region_plsql("doc", "Document", 10, f"return AFD_SAL_PRINT.page_html(:{P}_DOC_TYPE, :{P}_DOC_ID, :{P}_LANG);", items_to_submit=f"{P}_LANG"),
        A.button("print", "PRINT", "Print or save as PDF", 10, "buttons", slot="next", hot=True, icon="fa-print", action="definedByDynamicAction"),
        c("dynamicAction", "print-page", name="Print").add(
            g("execution", sequence=10), g("when", event="click", selectionType="button", button="@print"),
            c("action", "print", action="executeJsCode").add(g("settings", jsCode=A.js("window.print();")),
                                                             g("execution", sequence=10, fireOnInit=False))),
        c("dynamicAction", "language", name="Template language").add(
            g("execution", sequence=20), g("when", event="change", selectionType="items", items=f"{P}_LANG"),
            c("action", "refresh", g("affectedElements", selectionType="region", region="@doc"),
              g("execution", sequence=10, fireOnInit=False), action="refresh"))],
        template="@/minimal-no-navigation")
