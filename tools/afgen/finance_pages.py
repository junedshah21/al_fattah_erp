"""Finance & Accounting pages (50000-50999) for the integrated development application.

Native APEX components only, built with the Purchase and Sales page helpers: interactive reports with CSV/Excel download,
native forms on the Finance master tables, modal dialogs and page processes that call the AFD_FIN* packages.

Every accounting rule is enforced in the database. Journals, vouchers, allocations, statements and closing are written
only through the APIs (guard triggers refuse anything else); pages only hide actions that cannot apply
(AFD_FIN_UI.can) and show the database's message when an action is refused. Nothing on these pages makes a real
payment, contacts a bank or files a tax return: vouchers record payments made outside the system, bank statements are
imported from text, tax pages summarise the ledger.
"""
import contextlib, copy, pathlib
from apxw import c, g
import purchase_pages as PUR
import sales_pages as SAL

A = X = None
ROOT = pathlib.Path(__file__).resolve().parents[2]
FIN_DDL_DIR = ROOT / "src" / "database" / "finance" / "ddl"
PAGES = []
NAV = []
LAST = {}

MINE = "company_id in (select company_id from AFD_FIN_MY_COMPANIES_V)"
CO = "(select legal_name from AFD_FIN_MY_COMPANIES_V m where m.company_id = x.company_id) company_name"
MY_COMPANIES = "select legal_name || ' (' || company_code || ')' d, company_id r from AFD_FIN_MY_COMPANIES_V order by 1"
H = "apex_escape.html"


def esc(s):
    return A.esc_html(s)


# ----------------------------------------------------------------------------------------- table model
def parse_fin_ddl():
    old = PUR.DDL_DIR
    try:
        PUR.DDL_DIR = FIN_DDL_DIR
        tables = PUR.parse_ddl()
    finally:
        PUR.DDL_DIR = old
    for cols in tables.values():
        for info in cols.values():
            if info["type"] in ("varchar2", "char") and info["len"] == 1 and not info["values"]:
                info["values"] = ["Y", "N"]
    # A check that combines the list with another condition is not parsed as a list of values.
    tables["AFD_FIN_ASSET_CATEGORIES"]["dep_method"]["values"] = ["SLM", "WDV"]
    # Chart of accounts: the Configuration table with the columns Finance adds (10_master_extensions.sql).
    acc = copy.deepcopy(PUR.DDL["AFD_ACCOUNT_REFS"])   # never change the Purchase model (its pages keep their lists)

    def col(t, ln=None, nn=False, dflt=False, values=None):
        return dict(type=t, len=ln, notnull=nn, default=dflt, virtual=False, identity=False, values=values)
    acc.update(parent_id=col("number"),
               account_type=col("varchar2", 20, values=["ASSET", "LIABILITY", "EQUITY", "REVENUE", "COGS", "EXPENSE", "OTHER_INCOME", "OTHER_EXPENSE"]),
               normal_balance=col("varchar2", 1, values=["D", "C"]),
               posting_flag=col("varchar2", 1, True, True, ["Y", "N"]),
               control_type=col("varchar2", 12, True, True, ["NONE", "AR", "AP", "BANK", "CASH", "INVENTORY", "GRNI", "TAX", "ADVANCE", "RETAINED"]),
               cash_flow_category=col("varchar2", 12, values=["OPERATING", "INVESTING", "FINANCING", "CASH"]),
               contra_flag=col("varchar2", 1, True, True, ["Y", "N"]),
               currency_code=col("char", 3),
               allow_manual=col("varchar2", 1, True, True, ["Y", "N"]),
               intercompany_flag=col("varchar2", 1, True, True, ["Y", "N"]),
               description=col("varchar2", 1000))
    acc["account_class"]["values"] = ["GENERAL", "ASSET", "BANK", "CASH", "RECEIVABLE", "INVENTORY", "ADVANCE", "TAX_INPUT", "ACCUM_DEP",
                                      "PROVISION", "LIABILITY", "AP", "GRNI", "TAX_OUTPUT", "EQUITY", "REVENUE", "OTHER_INCOME", "COGS",
                                      "PRICE_VARIANCE", "FREIGHT", "CUSTOMS", "EXPENSE", "OTHER_EXPENSE"]
    tables["AFD_ACCOUNT_REFS"] = acc
    return tables


FIN_DDL = parse_fin_ddl()

POSTING_ACCOUNTS = ("select account_code || ' ' || account_name d, account_ref_id r from AFD_ACCOUNT_REFS where company_id = :{co} "
                    "and status = 'ACTIVE' and nvl(posting_flag, 'Y') = 'Y' order by account_code")
FIN_LOVS = {
    "company_id": (MY_COMPANIES, False),
    "account_ref_id": (POSTING_ACCOUNTS, True),
    "parent_id": ("select account_code || ' ' || account_name d, account_ref_id r from AFD_ACCOUNT_REFS where company_id = :{co} "
                  "and nvl(posting_flag, 'Y') = 'N' order by account_code", True),
    "asset_category_id": ("select category_name || ' (' || category_code || ')' d, asset_category_id r from AFD_FIN_ASSET_CATEGORIES "
                          "where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "bank_account_id": ("select account_name || ' (' || account_code || ', ' || currency_code || ')' d, bank_account_id r "
                        "from AFD_FIN_BANK_ACCOUNTS where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "wht_section_id": ("select section_code || ' - ' || section_name || ' ' || rate_pct || '%' d, wht_section_id r from AFD_FIN_WHT_SECTIONS "
                       "where company_id = :{co} and status = 'ACTIVE' order by 1", True),
}
FIN_ALIASES = {"asset_account_id": "account_ref_id", "accum_dep_account_id": "account_ref_id", "dep_expense_account_id": "account_ref_id",
               "expense_account_id": "account_ref_id", "source_account_id": "account_ref_id"}


# ----------------------------------------------------------------------------------------- page shells
def head(title, desc, crumb=None, icon="fa-university"):
    crumbs = '<nav class="af-crumbs" aria-label="Breadcrumb"><a href="f?p=&APP_ID.:50000:&SESSION.">Finance</a>'
    if crumb:
        crumbs += f'<span aria-hidden="true"> / </span><a href="f?p=&APP_ID.:{crumb[0]}:&SESSION.">{esc(crumb[1])}</a>'
    crumbs += '</nav>'
    return A.region_static("head", "Header", 5,
        f'<div class="af-page-head"><div class="af-page-head__icon"><span class="fa {icon}" aria-hidden="true"></span></div>'
        f'<div class="af-page-head__text">{crumbs}<h1>{esc(title)}</h1><p>{esc(desc)}</p></div></div>',
        css="af-head-region")


# Capabilities a user needs for the Create / Save / Remove buttons of a native form page (the same as the database
# check of the table: the trigger refuses the write anyway; the buttons are not offered to users who cannot use them).
_CAPS = {
    "FIN_CONTROLLER": (50021, 50056, 50058, 50061, 50071, 50072),
    "ADMIN": (50081,),
}
PAGE_CAP = {pid: caps for caps, pids in _CAPS.items() for pid in pids}


def cap_expr(caps):
    return "(" + " or ".join(f"AFD_FIN.company_ids_csv('{x}') is not null" for x in caps.split(",")) + ")"


def page(pid, title, members, modal=False, width="840", template=None, onload=None):
    assert 50000 <= pid <= 50999, pid
    p = A.app_page(pid, title, f"FIN-{pid}", title, "AUTHENTICATED", group="workspace", members=[], modal=modal,
                   template=template, dialog_width=width, onload=onload)
    p.add(*[m for m in members if m is not None])
    if pid in PAGE_CAP:
        SAL.gate_write_buttons(p, cap_expr(PAGE_CAP[pid]))
    A.write_page(p)
    PAGES.append((pid, title))
    LAST[pid] = p
    return p


def guarded(code, success=None):
    return ("begin\n  savepoint af_action;\n" + "\n".join("  " + x for x in code.strip().splitlines())
            + "\nexception when others then\n  rollback to af_action;\n  AFD_FIN_UI.handle_error(sqlcode, sqlerrm);\nend;")


@contextlib.contextmanager
def fin_helpers():
    """Use the Purchase page helpers with the Finance header, page, error handler, lookups and table model."""
    saved = {k: getattr(PUR, k) for k in ("head", "page", "guarded", "DDL", "LOVS", "ALIASES", "MY_COMPANIES", "ir")}
    plsql_cond = A.cond_expr

    def cond_expr(expr):
        # PL/SQL expressions cannot contain subqueries (PLS-00405): evaluate those as SQL expressions.
        if "select " in expr.lower():
            return g("serverSideCondition", type="expression", language="sql", sqlExpression=expr)
        return plsql_cond(expr)
    ddl = dict(PUR.DDL)
    ddl.update(SAL.SAL_DDL)
    ddl.update(FIN_DDL)
    try:
        PUR.head, PUR.page, PUR.guarded = head, page, guarded
        sales_ir = SAL.sales_ir(saved["ir"])

        def fin_ir(ident, title, seq, sql, spec, pk, *args, **kw):
            # Users with several companies need the company: keep it among the default columns.
            if not kw.get("default"):
                shown = SAL.default_columns(spec)
                if "company_name" in [x for x, _ in PUR.cols(spec)] and "company_name" not in shown:
                    shown = shown + ["company_name"]
                kw["default"] = shown
            return sales_ir(ident, title, seq, sql, spec, pk, *args, **kw)
        PUR.ir = fin_ir
        PUR.DDL = ddl
        PUR.LOVS = dict(PUR.LOVS, **FIN_LOVS)
        PUR.ALIASES = dict(PUR.ALIASES, **FIN_ALIASES)
        PUR.MY_COMPANIES = MY_COMPANIES
        A.cond_expr = cond_expr
        yield
    finally:
        A.cond_expr = plsql_cond
        for k, v in saved.items():
            setattr(PUR, k, v)


def nav(ident, label, seq, page_id, parent="finance", icon=None):
    NAV.append((ident, label, seq, page_id, parent, icon))


FLD, REQ, sel, static_sel = SAL.FLD, SAL.REQ, SAL.sel, SAL.static_sel


def cap(co_item, caps):
    return "(" + " or ".join(f"AFD_FIN.has_cap_y(:{co_item}, '{x}') = 'Y'" for x in caps.split(",")) + ")"


def company_default(item):
    return f"if :{item} is null then select min(company_id) into :{item} from AFD_FIN_MY_COMPANIES_V; end if;"


def rk(P, tag, key_item):
    return f"'FIN-{tag}:' || :{key_item} || ':' || :{P}_REQUEST_KEY"


def kv(label, expr):
    return f"'<div><span>{label}</span><strong>' || {expr} || '</strong></div>'"


def summary(view, key_col, K, pairs, extra=""):
    body = " || ".join(kv(lbl, e) for lbl, e in pairs)
    return (f"declare l clob;\nbegin\n  for d in (select * from {view} where {key_col} = :{K}) loop\n"
            f"    l := '<div class=\"af-doc-summary\">' || {body} || '</div>';\n{extra}  end loop;\n"
            "  return nvl(l, '<p class=\"af-muted\">This record is not available to you.</p>');\nend;")


def money(expr, cur="null"):
    return f"{H}(AFD_FIN_UI.money({expr}, {cur}))"


def visible_guard(view, key_col, K):
    return SAL.visible_guard(view, key_col, K)


def action_buttons(P, K, actions, start=30, region="actions"):
    """actions: (ident, label, plsql, condition, confirm, hot)."""
    out, seq = [], start
    for ident, lbl, code, cond, confirm, hot in actions:
        out.append(A.button(ident, ident.upper().replace("-", "_"), lbl, seq, region, slot="next", hot=hot,
                            condition=A.cond_expr(f":{K} is not null and {cond}"), confirm=confirm,
                            confirm_style=PUR.confirm_style(ident), validate=False))
        # an action that reports its own result (g_print_success_message) shows only that
        own = "g_print_success_message" in code
        out.append(A.process_code("do-" + ident, lbl, seq, guarded(code), when_button=ident, success=None if own else lbl + " completed."))
        seq += 10
    return out


def modal_link(ident, label, seq, region, target, items, cond, icon=None):
    return PUR.link_button(ident, label, seq, region, target, items=items, icon=icon, condition=A.cond_expr(cond))


def item(name, typ, seq, region, label, span=None, new_row=True, **groups):
    """A.item with an optional column span and same-row placement (merged into the item's own layout group)."""
    it = A.item(name, typ, seq, region, label, **groups)
    for x in it.members:
        if getattr(x, "name", None) == "layout":
            if span:
                x.props["columnSpan"] = span
            if not new_row:
                x.props["startNewRow"] = False
    return it


def filter_region(P, fields, seq=10, title="Filter", button="Show"):
    """A filter form whose values stay in session state; the report regions below read them."""
    out = [SAL.form_region("filter", title, seq)]
    s = 10
    for name, lbl, kind, req, extra in fields:
        typ = {"date": "datePicker", "select": "selectList", "text": "textField", "number": "numberField"}[kind]
        groups = {"appearance": {"template": "@/required-floating" if req else "@/optional-floating", "templateOptions": "#DEFAULT#"}}
        if kind == "date":
            groups["appearance"]["formatMask"] = "YYYY-MM-DD"
            groups["settings"] = {"showTime": False, "displayAs": "popup"}
        groups.update(extra or {})
        it = item(f"{P}_{name}", typ, s, "filter", lbl, span=3, new_row=(s == 10), **groups)
        out.append(it)
        s += 10
    out.append(A.button("show", "SHOW", button, 10, "filter", slot="next", hot=True, icon="fa-refresh"))
    return out


def fy_start(co_item):
    return (f"nvl((select max(start_date) from AFD_CFG_FINANCIAL_YEARS where company_id = :{co_item} "
            "and trunc(sysdate) between start_date and end_date), trunc(sysdate, 'YYYY'))")


def date_defaults(P, co_item="COMPANY_ID", frm="DATE_FROM", to="DATE_TO"):
    return (company_default(f"{P}_{co_item}") + "\n"
            f"if :{P}_{frm} is null then select to_char({fy_start(P + '_' + co_item)}, 'YYYY-MM-DD') into :{P}_{frm} from dual; end if;\n"
            f"if :{P}_{to} is null then :{P}_{to} := to_char(trunc(sysdate), 'YYYY-MM-DD'); end if;")


def d(item):
    return f"to_date(:{item}, 'YYYY-MM-DD')"


def cards(rows):
    return SAL.cards(rows)


def master(list_pid, form_pid, title, table, pk, specs, sql, spec, desc, icon="fa-sliders", extra_form=(), note=None):
    PUR.list_page(list_pid, title, desc, sql, spec, pk, open_page=form_pid, open_item=f"P{form_pid}_{pk.upper()}",
                  create_page=form_pid, create_label="Add", crumb=(50010, "Finance setup"), icon=icon, modal_open=True)
    PUR.modal_form(form_pid, title, table, pk, specs, extra=extra_form, note=note)


def new_doc(pid, title, fields, code, goto, init="", intro=None):
    """Create a record on its own page and open it."""
    P = f"P{pid}"
    PUR.action_modal(pid, title, intro, ["REQUEST_KEY"], fields, [("create", "Create", code, None, None, True)],
                     init=company_default(f"{P}_COMPANY_ID") + "\n" + init + f"\n:{P}_REQUEST_KEY := 'FIN-NEW{pid}:' || rawtohex(sys_guid());",
                     goto=goto)


# ========================================================================================= build
def build(app_A, app_X):
    global A, X
    A, X = app_A, app_X
    PUR.A, PUR.X, SAL.A, SAL.X = A, X, A, X
    PAGES.clear()
    NAV.clear()
    LAST.clear()
    with fin_helpers():
        workspace()
        setup()
        journals()
        vouchers()
        receivables_payables()
        bank()
        integration()
        closing()
        assets()
        reports()
    ids = [p for p, _ in PAGES]
    assert len(ids) == len(set(ids)), "duplicate Finance page"
    return PAGES, NAV


# ----------------------------------------------------------------------------------------- workspace
AREAS = [(50050, "Approval inbox", "Journals and payments waiting for your decision.", "fa-check-square-o"),
         (50100, "Journals", "Manual, accrual, adjustment and opening journals; reversals.", "fa-book"),
         (50200, "Payments and receipts", "Record payments, receipts, contra and petty cash vouchers.", "fa-money"),
         (50210, "Receivables and payables", "Open items, settlement, allocation and write-off.", "fa-exchange"),
         (50300, "Bank and cash", "Bank accounts, statement import, matching and reconciliation.", "fa-university"),
         (50400, "Integration monitor", "Business events from Purchase, Inventory and Sales and their journals.", "fa-plug"),
         (50500, "Period close", "Closing checklist, period close and lock, revaluation, year close.", "fa-calendar-check-o"),
         (50600, "Fixed assets", "Asset register, capitalisation, depreciation and disposal.", "fa-building-o"),
         (50800, "Financial reports", "Trial balance, ledger, profit and loss, balance sheet, cash flow, ageing.", "fa-bar-chart"),
         (50010, "Finance setup", "Chart of accounts, account roles, settings, activation and access.", "fa-sliders")]


def workspace():
    page(50000, "Finance", [
        head("Finance", "General ledger, receivables, payables, bank and closing. Postings come from business events and "
             "from the documents on these pages; nothing here makes a real payment or files a tax return."),
        A.region_plsql("kpis", "Overview", 10, "return AFD_FIN_UI.dashboard_html;"),
        A.region_static("areas", "Finance areas", 20, cards(AREAS)),
    ])
    nav("fin-home", "Finance home", 10, 50000)

    PUR.list_page(50050, "Finance approval inbox", "Journals and vouchers waiting for approval in your companies. Nobody approves their "
                  "own document unless the company allows self-approval.",
                  "select task_id, doc_label, doc_no, level_no, level_name, amount, currency_code, requested_by, created_at, due_at, status, "
                  "can_act, overdue, '<a href=\"' || apex_escape.html_attribute(AFD_FIN_UI.doc_url(doc_type, doc_id)) || '\">Open document</a>' open_doc, "
                  + CO + " from AFD_FIN_APPROVALS_V x",
                  "task_id::hidden|doc_label:Document|doc_no:Number|level_no:Level:num|level_name:Step|amount:Value:money|currency_code:Currency|"
                  "requested_by:Requested by|created_at:Requested|due_at:Due|status:Status:status|can_act:You can act|overdue:Overdue|"
                  "open_doc:Open:html|company_name:Company",
                  "task_id", open_page=50051, open_item="P50051_TASK_ID", modal_open=True, icon="fa-check-square-o",
                  default=["doc_label", "doc_no", "level_name", "amount", "currency_code", "requested_by", "status", "can_act", "open_doc", "company_name"])
    PUR.action_modal(50051, "Finance approval decision",
                     """declare l clob;
begin
  for t in (select * from AFD_FIN_APPROVALS_V where task_id = :P50051_TASK_ID) loop
    l := '<div class="af-doc-summary"><div><span>Document</span><strong>' || apex_escape.html(t.doc_label || ' ' || t.doc_no) || '</strong></div>'
      || '<div><span>Value</span><strong>' || apex_escape.html(AFD_FIN_UI.money(t.amount, t.currency_code)) || '</strong></div>'
      || '<div><span>Step</span><strong>' || apex_escape.html('Level ' || t.level_no || ' - ' || t.level_name) || '</strong></div>'
      || '<div><span>Requested by</span><strong>' || apex_escape.html(t.requested_by) || '</strong></div></div>'
      || case when t.can_act = 'N' then '<div class="af-callout af-callout--warning"><div>You cannot act on this step '
              || '(segregation of duties, approval limit or the step is not current).</div></div>' end
      || '<p><a href="' || apex_escape.html_attribute(AFD_FIN_UI.doc_url(t.doc_type, t.doc_id)) || '" target="_top">Open the document</a></p>';
  end loop;
  return l;
end;""",
                     ["TASK_ID", "REQUEST_KEY"],
                     [("COMMENTS", "Comments (required to reject)", "textarea", False, None)],
                     [("approve", "Approve", "AFD_FIN_GL.approval_decide(:P50051_TASK_ID, 'APPROVE', :P50051_COMMENTS, :P50051_REQUEST_KEY);",
                       "AFD_CORE.can_approve(:P50051_TASK_ID) = 'Y'", None, True),
                      ("reject", "Reject", "AFD_FIN_GL.approval_decide(:P50051_TASK_ID, 'REJECT', :P50051_COMMENTS, :P50051_REQUEST_KEY);",
                       "AFD_CORE.can_approve(:P50051_TASK_ID) = 'Y'", "Reject this document?", False)],
                     init=":P50051_REQUEST_KEY := 'FIN-APPROVAL:' || :P50051_TASK_ID || ':' || rawtohex(sys_guid());")
    nav("fin-inbox", "Approval inbox", 12, 50050)


# ----------------------------------------------------------------------------------------- setup
SETUP_CARDS = [(50020, "Chart of accounts", "Account hierarchy, types, control accounts and cash flow classes.", "fa-sitemap"),
               (50030, "Account roles", "Which account each posting role uses (company-wide or per category, warehouse, tax or party).", "fa-random"),
               (50040, "Bank and cash accounts", "Bank, cash and petty cash accounts and their ledger accounts.", "fa-university"),
               (50055, "Tax rules", "GST and VAT components, input credit eligibility and reverse charge per tax code.", "fa-percent"),
               (50057, "Withholding sections", "TDS and TCS sections with rates and thresholds.", "fa-scissors"),
               (50060, "Asset categories", "Fixed asset classes with accounts and depreciation method.", "fa-building-o"),
               (50070, "Recurring journals", "Monthly, quarterly and yearly journal templates.", "fa-repeat"),
               (50080, "Finance access", "Finance capabilities of each user per company.", "fa-key")]


def setup():
    P = "P50010"
    co = f"{P}_COMPANY_ID"
    page(50010, "Finance setup", [
        head("Finance setup", "Set up and activate Finance for a company. Business events before the go-live date stay historical "
             "and are never posted automatically.", None, "fa-sliders"),
        SAL.form_region("pick", "Company", 10),
        A.item(co, "selectList", 10, "pick", "Company", **REQ, **sel(MY_COMPANIES)),
        A.process_code("init-values", "Initial values", 5, company_default(co), point="beforeHeader"),
        c("dynamicAction", "show", name="Show company").add(
            g("execution", sequence=10), g("when", event="change", selectionType="items", items=co),
            c("action", "submit", action="submitPage", *[g("settings", requestButtonName="SHOW"), g("execution", sequence=10, fireOnInit=False)])),
        A.region_plsql("status", "Setup status", 20, f"return AFD_FIN_UI.setup_html(:{co});", template="@/standard"),
        A.region_static("actions", "Actions", 25, None, template="@/buttons-container"),
        PUR.plain_hidden(f"{P}_SUSPEND_REASON", 90, "pick", protect=False),
        A.button("template", "TEMPLATE", "Add standard chart of accounts", 10, "actions", slot="next",
                 condition=A.cond_expr(cap(co, "FIN_CONTROLLER")),
                 confirm="Add the standard chart of accounts and map the account roles? Existing accounts are kept; only missing codes are added.",
                 confirm_style="warning", validate=False),
        A.process_code("do-template", "Add template", 10,
                       guarded(f"declare n number; begin n := AFD_FIN.apply_coa_template(:{co}); "
                               "apex_application.g_print_success_message := n || ' account(s) added; account roles mapped.'; end;"),
                       when_button="template"),
        modal_link("settings", "Settings", 20, "actions", 50011, {f"P50011_COMPANY_ID": f"&{co}."}, cap(co, "FIN_CONTROLLER"), "fa-cog"),
        A.button("activate", "ACTIVATE", "Activate Finance", 30, "actions", slot="next", hot=True,
                 condition=A.cond_expr(cap(co, "FIN_CONTROLLER") + f" and nvl((select finance_status from AFD_FIN_MY_COMPANIES_V where company_id = :{co}), 'SETUP') <> 'ACTIVE'"),
                 confirm="Activate Finance for this company? From now on new business events are posted automatically.",
                 confirm_style="warning", validate=False),
        A.process_code("do-activate", "Activate", 20, guarded(f"AFD_FIN.activate(:{co});"), when_button="activate",
                       success="Finance is active for this company."),
        modal_link("suspend", "Suspend", 40, "actions", 50012, {"P50012_COMPANY_ID": f"&{co}."},
                   cap(co, "FIN_CONTROLLER") + f" and (select finance_status from AFD_FIN_MY_COMPANIES_V where company_id = :{co}) = 'ACTIVE'",
                   "fa-pause"),
        PUR.refresh_on_close("actions", "closed-actions", reload=True),
        A.region_static("cards", "Setup areas", 40, cards(SETUP_CARDS)),
        A.branch_page("again", "Show", 10, 50010, items={co: f"&{co}."}),
    ])
    nav("fin-setup", "Finance setup", 90, 50010)

    P = "P50011"
    pairs_appr = [("Never", "NEVER"), ("Always", "ALWAYS"), ("Above an amount", "ABOVE")]
    PUR.action_modal(50011, "Finance settings",
                     "return '<p class=\"af-muted\">The go-live date cannot change once Finance is active. Amounts are in the base currency.</p>';",
                     ["COMPANY_ID"],
                     [("GO_LIVE_DATE", "Go-live date (first day posted automatically)", "date", True, None),
                      ("JOURNAL_APPROVAL", "Journal approval", "select", True, static_sel(pairs_appr)),
                      ("JOURNAL_APPROVAL_AMOUNT", "Journal approval above (amount)", "number", False, None),
                      ("VOUCHER_APPROVAL", "Payment approval", "select", True, static_sel(pairs_appr)),
                      ("VOUCHER_APPROVAL_AMOUNT", "Payment approval above (amount)", "number", False, None),
                      ("SELF_APPROVAL", "Allow self-approval", "select", True, static_sel([("No", "N"), ("Yes", "Y")])),
                      ("ROUNDING_TOLERANCE", "Rounding tolerance", "number", True, None),
                      ("BUDGET_CONTROL", "Budget control on journals", "select", True, static_sel([("Off", "OFF"), ("Warn", "WARN"), ("Block", "BLOCK")])),
                      ("MATCH_DAYS", "Bank matching window (days)", "number", True, None)],
                     [("save", "Save settings",
                       f"AFD_FIN.save_settings(:{P}_COMPANY_ID, to_date(:{P}_GO_LIVE_DATE, 'YYYY-MM-DD'), :{P}_JOURNAL_APPROVAL, "
                       f"to_number(:{P}_JOURNAL_APPROVAL_AMOUNT), :{P}_VOUCHER_APPROVAL, to_number(:{P}_VOUCHER_APPROVAL_AMOUNT), :{P}_SELF_APPROVAL, "
                       f"to_number(:{P}_ROUNDING_TOLERANCE), :{P}_BUDGET_CONTROL, to_number(:{P}_MATCH_DAYS));",
                       cap(f"{P}_COMPANY_ID", "FIN_CONTROLLER"), None, True)],
                     init=f"""AFD_FIN.ensure_settings(:{P}_COMPANY_ID);
for s in (select * from AFD_FIN_SETTINGS where company_id = :{P}_COMPANY_ID and :{P}_COMPANY_ID in (select company_id from AFD_FIN_MY_COMPANIES_V)) loop
  :{P}_GO_LIVE_DATE := to_char(s.go_live_date, 'YYYY-MM-DD'); :{P}_JOURNAL_APPROVAL := s.journal_approval;
  :{P}_JOURNAL_APPROVAL_AMOUNT := s.journal_approval_amount; :{P}_VOUCHER_APPROVAL := s.voucher_approval;
  :{P}_VOUCHER_APPROVAL_AMOUNT := s.voucher_approval_amount; :{P}_SELF_APPROVAL := s.self_approval;
  :{P}_ROUNDING_TOLERANCE := s.rounding_tolerance; :{P}_BUDGET_CONTROL := s.budget_control; :{P}_MATCH_DAYS := s.match_days;
end loop;""")
    PUR.action_modal(50012, "Suspend Finance", "return '<p>Suspending stops automatic posting for this company. Events wait until Finance is active again.</p>';",
                     ["COMPANY_ID"], [("REASON", "Reason", "textarea", True, None)],
                     [("suspend", "Suspend", "AFD_FIN.suspend(:P50012_COMPANY_ID, :P50012_REASON);", cap("P50012_COMPANY_ID", "FIN_CONTROLLER"),
                       "Suspend Finance for this company?", True)])

    st = "status:Status:status|company_name:Company"
    # chart of accounts
    PUR.list_page(50020, "Chart of accounts", "The company's accounts (shared with Purchase and Inventory). Headers group accounts; "
                  "only posting accounts take entries. Control accounts are posted by the system only.",
                  f"select x.*, {CO} from AFD_FIN_ACCOUNTS_V x",
                  "account_ref_id::hidden|account_code:Code|account_name:Name|account_type:Type:status|account_class:Class|posting_flag:Posting|"
                  "control_type:Control:status|normal_balance:Normal balance|cash_flow_category:Cash flow|allow_manual:Manual entries|"
                  "account_path:Path|account_level:Level:num|" + st,
                  "account_ref_id", open_page=50021, open_item="P50021_ACCOUNT_REF_ID", create_page=50021, create_label="Add account",
                  crumb=(50010, "Finance setup"), icon="fa-sitemap", modal_open=True,
                  default=["account_code", "account_name", "account_type", "posting_flag", "control_type", "normal_balance", "cash_flow_category", "status", "company_name"])
    PUR.modal_form(50021, "Account", "AFD_ACCOUNT_REFS", "account_ref_id",
                   ["company_id", "account_code", "account_name", ("parent_id", {"label": "Parent (header) account"}), "account_type",
                    ("normal_balance", {"kind": "static", "req": True}), ("account_class", {"kind": "static"}),
                    ("posting_flag", {"label": "Posting account (takes entries)"}), "control_type", "cash_flow_category",
                    ("allow_manual", {"label": "Allowed in manual journals"}), ("contra_flag", {"label": "Contra account"}),
                    ("currency_code", {"label": "Currency (blank = any)"}), "status", "description"],
                   note="Control accounts (receivables, payables, bank, inventory, GRNI, tax) should not allow manual journals. "
                        "Changing a type or control class of an account that already has postings changes the statements of past periods.")
    # account roles (posting profiles)
    PUR.list_page(50030, "Account roles", "Each posting rule uses an account role; this list shows the account each role uses. "
                  "The most specific active mapping wins (party, tax code, warehouse, item category, then company-wide).",
                  "select x.profile_id, x.role_code, r.role_name, r.role_group, r.required_flag, a.account_code || ' ' || a.account_name account_label, "
                  "(select category_name from AFD_ITEM_CATEGORIES c where c.category_id = x.item_category_id) item_category, "
                  "(select warehouse_name from AFD_WAREHOUSES w where w.warehouse_id = x.warehouse_id) warehouse_name, "
                  "(select tax_code from AFD_CFG_TAX_CODES t where t.tax_id = x.tax_id) tax_code, x.party_type, "
                  "x.effective_from, x.effective_to, x.status, " + CO + " from AFD_FIN_POSTING_PROFILES x "
                  "join AFD_FIN_ROLE_CATALOG r on r.role_code = x.role_code join AFD_ACCOUNT_REFS a on a.account_ref_id = x.account_ref_id where x." + MINE,
                  "profile_id::hidden|role_code:Role|role_name:Description|role_group:Group|required_flag:Required|account_label:Account|"
                  "item_category:Item category|warehouse_name:Warehouse|tax_code:Tax code|party_type:Party type|effective_from:From:date|"
                  "effective_to:To:date|" + st,
                  "profile_id", crumb=(50010, "Finance setup"), icon="fa-random", modal_open=True,
                  extra=[PUR.link_button("map", "Map a role", 10, "report", 50031, hot=True, icon="fa-plus",
                                         slot="rightOfInteractiveReportSearchBar",
                                         condition=A.cond_expr("AFD_FIN.company_ids_csv('FIN_CONTROLLER') is not null")),
                         PUR.refresh_on_close("report", "closed-map")],
                  default=["role_code", "role_name", "account_label", "item_category", "warehouse_name", "tax_code", "effective_from", "status", "company_name"])
    P = "P50031"
    PUR.action_modal(50031, "Map an account role",
                     "return '<p class=\"af-muted\">A new mapping for the same role and scope replaces the current one from its effective date.</p>';",
                     [], [("COMPANY_ID", "Company", "select", True, sel(MY_COMPANIES)),
                          ("ROLE_CODE", "Account role", "select", True, sel("select role_code || ' - ' || role_name d, role_code r from AFD_FIN_ROLE_CATALOG order by role_group, role_code")),
                          ("ACCOUNT_ID", "Account", "select", True, sel(POSTING_ACCOUNTS.replace("{co}", f"{P}_COMPANY_ID"), cascade=f"{P}_COMPANY_ID")),
                          ("ITEM_CATEGORY_ID", "Only for item category", "select", False,
                           sel(f"select category_name d, category_id r from AFD_ITEM_CATEGORIES where company_id = :{P}_COMPANY_ID and status = 'ACTIVE' order by 1",
                               null="- Any -", cascade=f"{P}_COMPANY_ID")),
                          ("WAREHOUSE_ID", "Only for warehouse", "select", False,
                           sel(f"select warehouse_name d, warehouse_id r from AFD_WAREHOUSES where company_id = :{P}_COMPANY_ID and status = 'ACTIVE' order by 1",
                               null="- Any -", cascade=f"{P}_COMPANY_ID")),
                          ("TAX_ID", "Only for tax code", "select", False,
                           sel(f"select tax_code || ' - ' || tax_name d, tax_id r from AFD_CFG_TAX_CODES where company_id = :{P}_COMPANY_ID and status = 'ACTIVE' order by 1",
                               null="- Any -", cascade=f"{P}_COMPANY_ID")),
                          ("EFFECTIVE_FROM", "Effective from", "date", False, None)],
                     [("map", "Save mapping",
                       f"AFD_FIN.set_profile(:{P}_COMPANY_ID, :{P}_ROLE_CODE, :{P}_ACCOUNT_ID, :{P}_ITEM_CATEGORY_ID, :{P}_WAREHOUSE_ID, :{P}_TAX_ID, "
                       f"null, null, to_date(:{P}_EFFECTIVE_FROM, 'YYYY-MM-DD'));", None, None, True)],
                     init=company_default(f"{P}_COMPANY_ID"))
    # bank and cash accounts
    P = "P50041"
    PUR.action_modal(50041, "Add bank or cash account", None, [],
                     [("COMPANY_ID", "Company", "select", True, sel(MY_COMPANIES)),
                      ("CODE", "Code", "text", True, None), ("NAME", "Name", "text", True, None),
                      ("KIND", "Kind", "select", True, static_sel([("Bank", "BANK"), ("Cash", "CASH"), ("Petty cash", "PETTY_CASH")])),
                      ("CURRENCY", "Currency (blank = base currency)", "select", False,
                       sel("select currency_code || ' - ' || currency_name d, currency_code r from AFD_CFG_CURRENCIES where status = 'ACTIVE' order by 1", null="- Base currency -")),
                      ("ACCOUNT_ID", "Ledger account", "select", True,
                       sel(f"select account_code || ' ' || account_name d, account_ref_id r from AFD_ACCOUNT_REFS where company_id = :{P}_COMPANY_ID "
                           "and status = 'ACTIVE' and posting_flag = 'Y' and control_type in ('BANK','CASH') order by 1", cascade=f"{P}_COMPANY_ID")),
                      ("BANK_ID", "Bank", "select", False, sel("select bank_name d, bank_id r from AFD_CFG_BANKS where status = 'ACTIVE' order by 1")),
                      ("LAST4", "Account number (last 4 digits only)", "text", False, None),
                      ("IFSC", "IFSC", "text", False, None)],
                     [("create", "Add",
                       f"declare n number; begin n := AFD_FIN_APAR.bank_account_create(:{P}_COMPANY_ID, :{P}_CODE, :{P}_NAME, :{P}_KIND, :{P}_CURRENCY, "
                       f":{P}_ACCOUNT_ID, :{P}_BANK_ID, :{P}_LAST4, :{P}_IFSC); end;", None, None, True)],
                     init=company_default(f"{P}_COMPANY_ID"))
    # tax rules, withholding sections, asset categories
    master(50055, 50056, "Tax rules", "AFD_FIN_TAX_RULES", "tax_rule_id",
               ["company_id", "tax_id", "tax_component", ("itc_eligible", {"label": "Input tax credit allowed"}), ("reverse_charge", {"label": "Reverse charge"})],
               "select x.tax_rule_id, (select tax_code || ' - ' || tax_name from AFD_CFG_TAX_CODES t where t.tax_id = x.tax_id) tax_label, "
               f"x.tax_component, x.itc_eligible, x.reverse_charge, {CO} from AFD_FIN_TAX_RULES x where x.{MINE}",
               "tax_rule_id::hidden|tax_label:Tax code|tax_component:Component:status|itc_eligible:Input credit|reverse_charge:Reverse charge|company_name:Company",
               "How Finance treats each tax code: the component decides the input and output tax accounts; without input credit the tax "
               "is a cost; reverse charge books the tax payable by the buyer. Not a statutory determination: confirm with a tax professional.",
               "fa-percent")
    master(50057, 50058, "Withholding sections", "AFD_FIN_WHT_SECTIONS", "wht_section_id",
               ["company_id", "section_code", "section_name", "wht_kind", ("rate_pct", {"label": "Rate %"}), "threshold_amount",
                "effective_from", "effective_to", "status"],
               f"select x.*, {CO} from AFD_FIN_WHT_SECTIONS x where x.{MINE}",
               "wht_section_id::hidden|section_code:Section|section_name:Name|wht_kind:Kind:status|rate_pct:Rate %:num|threshold_amount:Threshold:money|"
               "effective_from:From:date|effective_to:To:date|" + st,
               "TDS deducted from payments and TCS collected on receipts. Synthetic rates: confirm every rate and threshold before real use.",
               "fa-scissors")
    master(50060, 50061, "Asset categories", "AFD_FIN_ASSET_CATEGORIES", "asset_category_id",
               ["company_id", "category_code", "category_name", ("asset_account_id", {"label": "Asset (cost) account"}),
                ("accum_dep_account_id", {"label": "Accumulated depreciation account"}), ("dep_expense_account_id", {"label": "Depreciation expense account"}),
                ("dep_method", {"label": "Method (SLM straight line, WDV written down value)"}), ("useful_life_months", {"label": "Useful life (months)"}),
                ("residual_pct", {"label": "Residual value %"}), ("wdv_rate_pct", {"label": "WDV rate % per year"}), "status"],
               "select x.asset_category_id, x.category_code, x.category_name, x.dep_method, x.useful_life_months, x.residual_pct, x.wdv_rate_pct, "
               "(select account_code from AFD_ACCOUNT_REFS a where a.account_ref_id = x.asset_account_id) asset_account, x.status, "
               f"{CO} from AFD_FIN_ASSET_CATEGORIES x where x.{MINE}",
               "asset_category_id::hidden|category_code:Code|category_name:Name|dep_method:Method:status|useful_life_months:Life (months):num|"
               "residual_pct:Residual %:num|wdv_rate_pct:WDV %:num|asset_account:Asset account|" + st,
               "Each category sets the accounts and the default depreciation of its assets.", "fa-building-o")
    # readable labels for coded values
    relabel(50021, "NORMAL_BALANCE", [("Debit", "D"), ("Credit", "C")])
    relabel(50021, "CONTROL_TYPE", [("None", "NONE"), ("Receivables (AR)", "AR"), ("Payables (AP)", "AP"), ("Bank", "BANK"), ("Cash", "CASH"),
                                    ("Inventory", "INVENTORY"), ("Goods received not invoiced (GRNI)", "GRNI"), ("Tax", "TAX"),
                                    ("Advances", "ADVANCE"), ("Retained earnings", "RETAINED")])
    relabel(50021, "ACCOUNT_TYPE", [("Asset", "ASSET"), ("Liability", "LIABILITY"), ("Equity", "EQUITY"), ("Revenue", "REVENUE"),
                                    ("Cost of sales", "COGS"), ("Expense", "EXPENSE"), ("Other income", "OTHER_INCOME"), ("Other expense", "OTHER_EXPENSE")])
    relabel(50021, "ACCOUNT_CLASS", [(lbl, code) for code, lbl in ACCOUNT_CLASSES])
    relabel(50056, "TAX_COMPONENT", [("CGST", "CGST"), ("SGST", "SGST"), ("UTGST", "UTGST"), ("IGST", "IGST"), ("Cess", "CESS"), ("GST", "GST"),
                                     ("VAT", "VAT"), ("TDS", "TDS"), ("TCS", "TCS"), ("Other", "OTHER")])
    relabel(50058, "WHT_KIND", [("TDS (deducted from payments)", "TDS"), ("TCS (collected on receipts)", "TCS")])
    relabel(50061, "DEP_METHOD", [("Straight line (SLM)", "SLM"), ("Written down value (WDV)", "WDV")])
    # recurring journals
    recurring()
    # Finance access
    master(50080, 50081, "Finance access", "AFD_SEC_USER_ACCESS", "access_id",
               [("company_id", {"lov": ("select legal_name || ' (' || company_code || ')' d, company_id r from AFD_FIN_MY_COMPANIES_V m "
                                        "where AFD_FIN.has_cap_y(m.company_id, 'ADMIN') = 'Y' order by 1", False)}),
                ("user_name", {"label": "User name (as used to sign in)"}), ("capability", {"kind": "static"}), ("role_id", {"label": "Approval role"}),
                "status", ("module_code", {"kind": "hidden"})],
               "select x.access_id, x.user_name, x.capability, (select role_name from AFD_SAAS_ROLES r where r.role_id = x.role_id) role_name, "
               "x.status, " + CO + " from AFD_SEC_USER_ACCESS x where x.module_code = 'FINANCE' and x." + MINE,
               "access_id::hidden|user_name:User|capability:Capability:status|role_name:Approval role|" + st,
               "Finance capabilities per user and company. Only a Finance administrator of the company can change them, and nobody can "
               "raise their own access.", "fa-key",
               extra_form=[A.process_code("normalize", "Normalize user name", 5, ":P50081_USER_NAME := upper(trim(:P50081_USER_NAME));\n"
                                          ":P50081_MODULE_CODE := 'FINANCE';"),
                           A.process_code("module", "Finance module", 25, ":P50081_MODULE_CODE := 'FINANCE';", point="beforeHeader")])
    SAL.set_lov_static(LAST[50081], "P50081_CAPABILITY",
                       [("Viewer", "VIEWER"), ("Accountant", "ACCOUNTANT"), ("Cashier", "CASHIER"), ("Receivables clerk", "AR_CLERK"),
                        ("Approver", "APPROVER"), ("Financial controller", "FIN_CONTROLLER"), ("Administrator", "ADMIN")])
    A.write_page(LAST[50081])


ACCOUNT_CLASSES = [("GENERAL", "General"), ("ASSET", "Asset"), ("BANK", "Bank"), ("CASH", "Cash"), ("RECEIVABLE", "Receivable"),
                   ("INVENTORY", "Inventory"), ("ADVANCE", "Advance"), ("TAX_INPUT", "Input tax"), ("ACCUM_DEP", "Accumulated depreciation"),
                   ("PROVISION", "Provision"), ("LIABILITY", "Liability"), ("AP", "Payables"), ("GRNI", "Goods received not invoiced"),
                   ("TAX_OUTPUT", "Output tax"), ("EQUITY", "Equity"), ("REVENUE", "Revenue"), ("OTHER_INCOME", "Other income"),
                   ("COGS", "Cost of sales"), ("PRICE_VARIANCE", "Price variance"), ("FREIGHT", "Freight"), ("CUSTOMS", "Customs"),
                   ("EXPENSE", "Expense"), ("OTHER_EXPENSE", "Other expense")]


def relabel(pid, name, pairs):
    """Static list with readable labels; the stored codes must be exactly the table's allowed values."""
    item = f"P{pid}_{name}"
    p = LAST[pid]
    found = [m for m in p.members if getattr(m, "kind", None) == "pageItem" and m.ident == item]
    for r in p.members:
        found += [m for m in getattr(r, "members", []) if getattr(m, "kind", None) == "pageItem" and m.ident == item]
    assert found, item
    SAL.set_lov_static(p, item, pairs)
    A.write_page(p)


def recurring():
    P = "P50070"
    co = f"{P}_COMPANY_ID"
    PUR.list_page(50070, "Recurring journals", "Templates posted on their next run date. Running twice for the same date posts once.",
                  f"select x.recurring_id, x.template_name, x.frequency, x.next_run_date, x.end_date, x.auto_reverse, x.currency_code, x.status, "
                  "(select count(*) from AFD_FIN_RECURRING_LINES l where l.recurring_id = x.recurring_id) line_count, "
                  "(select sum(debit) from AFD_FIN_RECURRING_LINES l where l.recurring_id = x.recurring_id) total_debit, "
                  f"{CO} from AFD_FIN_RECURRING x where x.{MINE}",
                  "recurring_id::hidden|template_name:Template|frequency:Frequency:status|next_run_date:Next run:date|end_date:Ends:date|"
                  "auto_reverse:Auto reverse|currency_code:Currency|line_count:Lines:num|total_debit:Amount:money|status:Status:status|company_name:Company",
                  "recurring_id", open_page=50071, open_item="P50071_RECURRING_ID", create_page=50071, create_label="Add template",
                  crumb=(50010, "Finance setup"), icon="fa-repeat",
                  extra=[SAL.form_region("run", "Run due journals", 20),
                         item(co, "selectList", 10, "run", "Company", span=4, **REQ, **sel(MY_COMPANIES)),
                         item(f"{P}_AS_OF", "datePicker", 20, "run", "Run up to", span=3, new_row=False,
                              appearance={"template": "@/required-floating", "templateOptions": "#DEFAULT#", "formatMask": "YYYY-MM-DD"},
                              settings={"showTime": False, "displayAs": "popup"}),
                         A.process_code("run-defaults", "Defaults", 5, company_default(co) + f"\nif :{P}_AS_OF is null then :{P}_AS_OF := to_char(trunc(sysdate), 'YYYY-MM-DD'); end if;",
                                        point="beforeHeader"),
                         A.button("run-recurring", "RUN_RECURRING", "Post due recurring journals", 10, "run", slot="next", hot=True,
                                  condition=A.cond_expr(cap(co, "ACCOUNTANT,FIN_CONTROLLER"))),
                         A.process_code("do-run-recurring", "Run recurring", 10,
                                        guarded(f"declare n number; begin n := AFD_FIN_GL.run_recurring(:{co}, {d(P + '_AS_OF')}); "
                                                "apex_application.g_print_success_message := n || ' journal(s) posted.'; end;"),
                                        when_button="run-recurring"),
                         A.button("run-reversals", "RUN_REVERSALS", "Post due automatic reversals", 20, "run", slot="next",
                                  condition=A.cond_expr(cap(co, "ACCOUNTANT,FIN_CONTROLLER"))),
                         A.process_code("do-run-reversals", "Run reversals", 20,
                                        guarded(f"declare n number; begin n := AFD_FIN_GL.run_auto_reversals(:{co}, {d(P + '_AS_OF')}); "
                                                "apex_application.g_print_success_message := n || ' reversal(s) posted.'; end;"),
                                        when_button="run-reversals")])
    # template page: header form and lines
    P = "P50071"
    K = f"{P}_RECURRING_ID"
    region = "header"
    t = "AFD_FIN_RECURRING"
    page(50071, "Recurring journal template", [
        head("Recurring journal template", "Lines must balance; the journal is posted on each run date in the template currency.",
             (50070, "Recurring journals"), "fa-repeat"),
        *SAL.doc_form(P, t, "recurring_id", region, "Template"),
        *PUR.items_for(P, t, ["company_id", "template_name", "frequency", "next_run_date", "end_date",
                              ("auto_reverse", {"label": "Reverse on the next day"}), "currency_code", "status"], region, f"{P}_COMPANY_ID", 20),
        A.region_static("actions", "Actions", 15, None, template="@/buttons-container"),
        A.button("save", "SAVE", "Save", 10, "actions", slot="next", db_action="update", hot=True, condition=A.cond_expr(f":{K} is not null")),
        A.button("create", "CREATE", "Create", 10, "actions", slot="next", db_action="insert", hot=True, condition=A.cond_expr(f":{K} is null")),
        *SAL.form_processes(50071, region, allow_insert=True),
        A.process_code("defaults", "Defaults", 20, company_default(f"{P}_COMPANY_ID"), point="beforeHeader"),
        SAL.lines_ir("lines", "Lines", 40,
                     "select l.recurring_line_id, l.line_no, a.account_code || ' ' || a.account_name account_label, l.debit, l.credit, "
                     "(select cost_center_name from AFD_COST_CENTERS cc where cc.cost_center_id = l.cost_center_id) cost_center, l.description "
                     f"from AFD_FIN_RECURRING_LINES l join AFD_ACCOUNT_REFS a on a.account_ref_id = l.account_ref_id where l.recurring_id = :{K} "
                     f"and l.{MINE}",
                     "recurring_line_id::hidden|line_no:Line:num|account_label:Account|debit:Debit:money|credit:Credit:money|cost_center:Cost centre|description:Description",
                     "recurring_line_id", K, 50071, link=(50072, {"P50072_RECURRING_LINE_ID": "\\#RECURRING_LINE_ID#\\"})),
        SAL.add_button("add-line", "Add line", "lines", 50072, {"P50072_RECURRING_ID": f"&{K}."}, f":{K} is not null"),
        PUR.refresh_on_close("lines"),
        A.branch_page("stay", "Stay", 10, 50071, items={K: f"&{K}."}),
    ])
    PUR.modal_form(50072, "Recurring journal line", "AFD_FIN_RECURRING_LINES", "recurring_line_id",
                   [("line_no", {"span": 3}), "account_ref_id", "debit", "credit", "cost_center_id", "description"],
                   parent=("recurring_id", "AFD_FIN_RECURRING", "recurring_id"),
                   defaults={"line_no": "(select nvl(max(line_no), 0) + 1 from AFD_FIN_RECURRING_LINES where recurring_id = :P50072_RECURRING_ID)"},
                   delete=True)


# ----------------------------------------------------------------------------------------- journals
def journals():
    PUR.list_page(50100, "Journals", "Every journal: manual entries, system journals from business events, vouchers, depreciation and "
                  "closing. Posted journals never change; corrections are reversals.",
                  f"select x.*, {CO} from AFD_FIN_JOURNALS_V x",
                  "journal_id::hidden|journal_no:Number|journal_date:Date:date|journal_type:Type:status|description:Description|"
                  "period_name:Period|currency_code:Currency|total_debit_base:Amount (base):money|doc_status:Status:status|source_module:Source|"
                  "source_doc_no:Source document|line_count:Lines:num|created_by:Created by|posted_by:Posted by|company_name:Company",
                  "journal_id", open_page=50101, open_item="P50101_JOURNAL_ID", create_page=50102, create_label="New journal",
                  icon="fa-book", sort="journal_id",
                  default=["journal_no", "journal_date", "journal_type", "description", "total_debit_base", "doc_status", "source_doc_no", "company_name"])
    nav("fin-journals-group", "Journals", 20, 50100)
    nav("fin-journals", "All journals", 10, 50100, parent="fin-journals-group")
    nav("fin-recurring", "Recurring journals", 25, 50070, parent="fin-journals-group")
    P = "P50102"
    new_doc(50102, "New journal",
                      [("COMPANY_ID", "Company", "select", True, sel(MY_COMPANIES)),
                       ("JOURNAL_TYPE", "Type", "select", True, static_sel([("Manual", "MANUAL"), ("Adjustment", "ADJUSTMENT"),
                                                                            ("Accrual (reversed automatically)", "ACCRUAL"), ("Opening balances", "OPENING")])),
                       ("JOURNAL_DATE", "Date", "date", True, None),
                       ("CURRENCY_CODE", "Currency (blank = base currency)", "select", False, sel("select currency_code || ' - ' || currency_name d, currency_code r from AFD_CFG_CURRENCIES where status = 'ACTIVE' order by 1", null="- Base currency -")),
                       ("EXCHANGE_RATE", "Exchange rate to the base currency (blank = rate table)", "number", False, None),
                       ("DESCRIPTION", "Description", "text", True, None),
                       ("AUTO_REVERSE_DATE", "Reverse automatically on (accruals)", "date", False, None)],
                      f":{P}_NEW_ID := AFD_FIN_GL.journal_create(:{P}_COMPANY_ID, :{P}_JOURNAL_TYPE, to_date(:{P}_JOURNAL_DATE, 'YYYY-MM-DD'), "
                      f":{P}_CURRENCY_CODE, to_number(:{P}_EXCHANGE_RATE), :{P}_DESCRIPTION, to_date(:{P}_AUTO_REVERSE_DATE, 'YYYY-MM-DD'), null, :{P}_REQUEST_KEY);",
                      (50101, "P50101_JOURNAL_ID"),
                      init=f"if :{P}_JOURNAL_DATE is null then :{P}_JOURNAL_DATE := to_char(trunc(sysdate), 'YYYY-MM-DD'); end if;\n"
                           f"if :{P}_JOURNAL_TYPE is null then :{P}_JOURNAL_TYPE := 'MANUAL'; end if;")
    # journal document
    P = "P50101"
    K = f"{P}_JOURNAL_ID"
    cn = lambda a: f"AFD_FIN_UI.can('{a}', 'JOURNAL', :{K}) = 'Y'"
    body = summary("AFD_FIN_JOURNALS_V", "journal_id", K, [
        ("Journal", f"{H}(nvl(d.journal_no, 'Draft ' || d.journal_id))"),
        ("Status", "AFD_FIN_UI.status_badge(d.doc_status)"),
        ("Type", f"{H}(initcap(d.journal_type))"),
        ("Date", "to_char(d.journal_date, 'YYYY-MM-DD')"),
        ("Period", f"{H}(d.period_name) || ' ' || AFD_FIN_UI.status_badge(d.period_status)"),
        ("Currency", f"{H}(d.currency_code || case when d.exchange_rate <> 1 then ' @ ' || d.exchange_rate end)"),
        ("Debit (base)", money("case when d.doc_status in ('POSTED','REVERSED') then d.total_debit_base else d.draft_debit_base end")),
        ("Credit (base)", money("case when d.doc_status in ('POSTED','REVERSED') then d.total_credit_base else d.draft_credit_base end")),
        ("Description", f"{H}(d.description)"),
        ("Source", f"case when d.source_doc_id is not null then '<a href=\"' || apex_escape.html_attribute(AFD_FIN_UI.doc_url(d.source_doc_type, d.source_doc_id)) "
                   f"|| '\">' || {H}(initcap(d.source_module) || ' ' || d.source_doc_no) || '</a>' else {H}(nvl(d.source_module, 'Manual')) end"),
        ("Reversal", "case when d.reversed_by is not null then '<a href=\"' || apex_escape.html_attribute(AFD_FIN_UI.doc_url('JOURNAL', d.reversed_by)) || '\">reversed</a>' "
                     "when d.reversal_of is not null then '<a href=\"' || apex_escape.html_attribute(AFD_FIN_UI.doc_url('JOURNAL', d.reversal_of)) || '\">reverses a journal</a>' else '-' end"),
    ], extra="    if d.doc_status in ('DRAFT','REJECTED') and d.draft_debit_base <> d.draft_credit_base then\n"
             "      l := l || '<div class=\"af-callout af-callout--warning\"><div>Debits and credits differ by ' || "
             f"{H}(AFD_FIN_UI.money(d.draft_debit_base - d.draft_credit_base)) || '. The journal can be submitted only when it balances.</div></div>';\n    end if;\n")
    page(50101, "Journal", [
        head("Journal", "Lines, approval and posting of one journal.", (50100, "Journals"), "fa-book"),
        visible_guard("AFD_FIN_JOURNALS_V", "journal_id", K),
        A.region_plsql("summary", "Summary", 7, body),
        A.region_static("actions", "Actions", 15, None, template="@/buttons-container"),
        PUR.plain_hidden(K, 1, "actions"),
        *SAL.request_key(P, "actions"),
        *SAL.note_region(P, cn("CANCEL"), "Reason (needed to cancel)"),
        *action_buttons(P, K, [
            ("submit", "Submit and post", f"declare s varchar2(30); begin s := AFD_FIN_GL.journal_submit(:{K}, {rk(P, 'JSUB', K)}); "
             "apex_application.g_print_success_message := case s when 'POSTED' then 'Journal posted.' else 'Journal sent for approval.' end; end;",
             cn("SUBMIT"), "Submit this journal? It is posted now unless an approval is required.", True),
            ("cancel", "Cancel journal", f"AFD_FIN_GL.journal_cancel(:{K}, :{P}_ACTION_NOTE);", cn("CANCEL"), "Cancel this journal?", False)]),
        modal_link("reverse", "Reverse", 60, "actions", 50106, {"P50106_JOURNAL_ID": f"&{K}."}, f":{K} is not null and {cn('REVERSE')}", "fa-undo"),
        PUR.refresh_on_close("actions", "closed-actions", reload=True),
        SAL.lines_ir("lines", "Lines", 40,
                     "select l.line_id, l.line_no, a.account_code || ' ' || a.account_name account_label, l.debit, l.credit, l.debit_base, l.credit_base, "
                     "(select cost_center_name from AFD_COST_CENTERS cc where cc.cost_center_id = l.cost_center_id) cost_center, "
                     "(select project_name from AFD_PROJECTS pj where pj.project_id = l.project_id) project_name, l.role_code, "
                     "AFD_FIN_APAR.party_label(l.party_type, l.party_id) party_label, l.description "
                     f"from AFD_FIN_JOURNAL_LINES l join AFD_ACCOUNT_REFS a on a.account_ref_id = l.account_ref_id where l.journal_id = :{K} and l.{MINE}",
                     "line_id::hidden|line_no:Line:num|account_label:Account|debit:Debit:money|credit:Credit:money|debit_base:Debit (base):money|"
                     "credit_base:Credit (base):money|cost_center:Cost centre|project_name:Project|party_label:Party|role_code:Role|description:Description",
                     "line_id", K, 50101, link=(50105, {"P50105_LINE_ID": "\\#LINE_ID#\\"}),
                     default=["line_no", "account_label", "debit", "credit", "debit_base", "credit_base", "cost_center", "party_label", "description"]),
        SAL.add_button("add-line", "Add line", "lines", 50103, {"P50103_JOURNAL_ID": f"&{K}."}, f":{K} is not null and {cn('EDIT')}"),
        PUR.refresh_on_close("lines", "closed-lines", reload=True),
        A.region_plsql("timeline", "Approvals and history", 80, f"return AFD_FIN_UI.timeline_html('JOURNAL', :{K});",
                       template="@/standard", css="af-timeline-region").add(A.cond_expr(f":{K} is not null")),
        A.branch_page("stay", "Stay on journal", 10, 50101, items={K: f"&{K}."}),
    ])
    P = "P50103"
    jco = f"(select company_id from AFD_FIN_JOURNALS where journal_id = :{P}_JOURNAL_ID)"
    PUR.action_modal(50103, "Journal line",
                     f"return '<p class=\"af-muted\">Enter a debit or a credit in the journal currency. Control accounts (receivables, payables, bank, "
                     "inventory, tax) are not offered: the system posts them.</p>';",
                     ["JOURNAL_ID"],
                     [("ACCOUNT_ID", "Account", "select", True,
                       sel(f"select account_code || ' ' || account_name d, account_ref_id r from AFD_ACCOUNT_REFS where company_id = {jco} "
                           "and status = 'ACTIVE' and posting_flag = 'Y' and allow_manual = 'Y' order by account_code")),
                      ("DEBIT", "Debit", "number", False, None), ("CREDIT", "Credit", "number", False, None),
                      ("DESCRIPTION", "Description", "text", False, None),
                      ("COST_CENTER_ID", "Cost centre", "select", False,
                       sel(f"select cost_center_name || ' (' || cost_center_code || ')' d, cost_center_id r from AFD_COST_CENTERS where company_id = {jco} and status = 'ACTIVE' order by 1")),
                      ("PROJECT_ID", "Project", "select", False,
                       sel(f"select project_name || ' (' || project_code || ')' d, project_id r from AFD_PROJECTS where company_id = {jco} and status = 'ACTIVE' order by 1"))],
                     [("add", "Add line",
                       f"declare n number; begin n := AFD_FIN_GL.journal_add_line(:{P}_JOURNAL_ID, :{P}_ACCOUNT_ID, nvl(to_number(:{P}_DEBIT), 0), "
                       f"nvl(to_number(:{P}_CREDIT), 0), :{P}_DESCRIPTION, :{P}_COST_CENTER_ID, :{P}_PROJECT_ID); end;",
                       f"AFD_FIN_UI.can('EDIT', 'JOURNAL', :{P}_JOURNAL_ID) = 'Y'", None, True)])
    PUR.action_modal(50105, "Journal line",
                     """declare l clob;
begin
  for x in (select l.*, a.account_code || ' ' || a.account_name account_label from AFD_FIN_JOURNAL_LINES l
              join AFD_ACCOUNT_REFS a on a.account_ref_id = l.account_ref_id
             where l.line_id = :P50105_LINE_ID and l.company_id in (select company_id from AFD_FIN_MY_COMPANIES_V)) loop
    l := '<div class="af-doc-summary"><div><span>Account</span><strong>' || apex_escape.html(x.account_label) || '</strong></div>'
      || '<div><span>Debit</span><strong>' || apex_escape.html(AFD_FIN_UI.money(x.debit)) || '</strong></div>'
      || '<div><span>Credit</span><strong>' || apex_escape.html(AFD_FIN_UI.money(x.credit)) || '</strong></div>'
      || '<div><span>Description</span><strong>' || apex_escape.html(x.description) || '</strong></div></div>';
  end loop;
  return nvl(l, '<p class="af-muted">This line is not available to you.</p>');
end;""",
                     ["LINE_ID"], [],
                     [("remove", "Remove line", "AFD_FIN_GL.journal_delete_line(:P50105_LINE_ID);",
                       "AFD_FIN_UI.can('EDIT', 'JOURNAL', (select journal_id from AFD_FIN_JOURNAL_LINES where line_id = :P50105_LINE_ID)) = 'Y'",
                       "Remove this line?", False)])
    P = "P50106"
    PUR.action_modal(50106, "Reverse journal",
                     "return '<p>A reversal journal with the opposite entries is posted on the date you choose. The original journal is not changed.</p>';",
                     ["JOURNAL_ID"], [("REVERSAL_DATE", "Reversal date", "date", True, None), ("REASON", "Reason", "textarea", True, None)],
                     [("reverse", "Reverse", f"declare n number; begin n := AFD_FIN_GL.journal_reverse(:{P}_JOURNAL_ID, to_date(:{P}_REVERSAL_DATE, 'YYYY-MM-DD'), "
                       f":{P}_REASON, 'FIN-JREV:' || :{P}_JOURNAL_ID); end;", f"AFD_FIN_UI.can('REVERSE', 'JOURNAL', :{P}_JOURNAL_ID) = 'Y'",
                       "Post the reversal?", True)],
                     init=f"if :{P}_REVERSAL_DATE is null then :{P}_REVERSAL_DATE := to_char(trunc(sysdate), 'YYYY-MM-DD'); end if;")


# ----------------------------------------------------------------------------------------- vouchers
PARTY_LOV = ("select legal_name || ' (' || supplier_code || ')' d, supplier_id r from AFD_PUR_SUPPLIERS where company_id = :{co} "
             "and :{pt} = 'SUPPLIER' union all select legal_name || ' (' || customer_code || ')', customer_id from AFD_SAL_CUSTOMERS "
             "where company_id = :{co} and :{pt} = 'CUSTOMER' order by 1")


def vouchers():
    PUR.list_page(50200, "Payments and receipts", "Vouchers record payments made and money received outside the system (no payment is "
                  "executed here). A posted voucher becomes an open item that settles invoices.",
                  f"select x.*, {CO} from AFD_FIN_VOUCHERS_V x",
                  "voucher_id::hidden|voucher_no:Number|voucher_date:Date:date|voucher_type:Type:status|purpose:Purpose:status|party_label:Party|"
                  "bank_name:Bank or cash|currency_code:Currency|amount:Amount:money|wht_amount:Withheld:money|net_amount:Net:money|"
                  "reference_no:Reference|doc_status:Status:status|source_module:Source|narration:Narration|company_name:Company",
                  "voucher_id", open_page=50201, open_item="P50201_VOUCHER_ID", create_page=50202, create_label="New voucher",
                  icon="fa-money", sort="voucher_id",
                  default=["voucher_no", "voucher_date", "voucher_type", "purpose", "party_label", "bank_name", "currency_code", "amount", "doc_status", "company_name"])
    nav("fin-vouchers", "Payments and receipts", 30, 50200)
    P = "P50202"
    co = f"{P}_COMPANY_ID"
    new_doc(50202, "New payment or receipt",
                      [("COMPANY_ID", "Company", "select", True, sel(MY_COMPANIES)),
                       ("VOUCHER_TYPE", "Type", "select", True, static_sel([("Payment", "PAYMENT"), ("Receipt", "RECEIPT"), ("Contra (bank to bank or cash)", "CONTRA"), ("Petty cash expense", "PETTY_CASH")])),
                       ("PURPOSE", "Purpose", "select", True, static_sel([("Settle invoices", "SETTLEMENT"), ("Advance", "ADVANCE"), ("On account", "ON_ACCOUNT"),
                                                                         ("Refund", "REFUND"), ("Expense", "EXPENSE"), ("Income", "INCOME"), ("Transfer", "TRANSFER")])),
                       ("VOUCHER_DATE", "Date", "date", True, None),
                       ("BANK_ACCOUNT_ID", "Bank or cash account", "select", True, sel(FIN_LOVS["bank_account_id"][0].replace("{co}", co), cascade=co)),
                       ("TO_BANK_ACCOUNT_ID", "To bank or cash account (contra)", "select", False, sel(FIN_LOVS["bank_account_id"][0].replace("{co}", co), cascade=co)),
                       ("PARTY_TYPE", "Party type", "select", False, static_sel([("Supplier", "SUPPLIER"), ("Customer", "CUSTOMER")], "- None -")),
                       ("PARTY_ID", "Party", "select", False, sel(PARTY_LOV.replace("{co}", co).replace("{pt}", f"{P}_PARTY_TYPE"), cascade=f"{co},{P}_PARTY_TYPE")),
                       ("CURRENCY_CODE", "Currency (blank = the bank account's currency)", "select", False, sel("select currency_code || ' - ' || currency_name d, currency_code r from AFD_CFG_CURRENCIES where status = 'ACTIVE' order by 1", null="- Bank account currency -")),
                       ("EXCHANGE_RATE", "Exchange rate (blank = rate table)", "number", False, None),
                       ("AMOUNT", "Amount", "number", True, None),
                       ("WHT_SECTION_ID", "TDS / TCS section", "select", False, sel(FIN_LOVS["wht_section_id"][0].replace("{co}", co), cascade=co)),
                       ("EXPENSE_ACCOUNT_ID", "Expense or income account (expense, income, petty cash)", "select", False,
                        sel(f"select account_code || ' ' || account_name d, account_ref_id r from AFD_ACCOUNT_REFS where company_id = :{co} and status = 'ACTIVE' "
                            "and posting_flag = 'Y' and allow_manual = 'Y' order by account_code", cascade=co)),
                       ("COST_CENTER_ID", "Cost centre", "select", False,
                        sel(f"select cost_center_name d, cost_center_id r from AFD_COST_CENTERS where company_id = :{co} and status = 'ACTIVE' order by 1", cascade=co)),
                       ("REFERENCE", "Reference (cheque, UTR, receipt no.)", "text", False, None),
                       ("NARRATION", "Narration", "text", False, None)],
                      f":{P}_NEW_ID := AFD_FIN_APAR.voucher_create(:{co}, :{P}_VOUCHER_TYPE, :{P}_PURPOSE, to_date(:{P}_VOUCHER_DATE, 'YYYY-MM-DD'), "
                      f":{P}_BANK_ACCOUNT_ID, :{P}_PARTY_TYPE, :{P}_PARTY_ID, :{P}_CURRENCY_CODE, to_number(:{P}_EXCHANGE_RATE), to_number(:{P}_AMOUNT), "
                      f":{P}_WHT_SECTION_ID, :{P}_EXPENSE_ACCOUNT_ID, :{P}_COST_CENTER_ID, :{P}_REFERENCE, :{P}_NARRATION, :{P}_TO_BANK_ACCOUNT_ID, null, :{P}_REQUEST_KEY);",
                      (50201, "P50201_VOUCHER_ID"),
                      init=f"if :{P}_VOUCHER_DATE is null then :{P}_VOUCHER_DATE := to_char(trunc(sysdate), 'YYYY-MM-DD'); end if;",
                      intro="return '<p class=\"af-muted\">Record a payment made or money received outside the system. A payment to a supplier or a "
                            "refund to a customer may need approval before posting. Nothing is sent to a bank.</p>';")
    P = "P50201"
    K = f"{P}_VOUCHER_ID"
    cn = lambda a: f"AFD_FIN_UI.can('{a}', 'VOUCHER', :{K}) = 'Y'"
    body = summary("AFD_FIN_VOUCHERS_V", "voucher_id", K, [
        ("Voucher", f"{H}(nvl(d.voucher_no, 'Draft ' || d.voucher_id))"),
        ("Status", "AFD_FIN_UI.status_badge(d.doc_status)"),
        ("Type", f"{H}(initcap(d.voucher_type) || ' - ' || lower(replace(d.purpose, '_', ' ')))"),
        ("Date", "to_char(d.voucher_date, 'YYYY-MM-DD')"),
        ("Party", f"{H}(nvl(d.party_label, '-'))"),
        ("Bank or cash", f"{H}(d.bank_name || ' (' || d.bank_code || ')')"),
        ("Amount", money("d.amount", "d.currency_code")),
        ("Withheld (TDS/TCS)", money("d.wht_amount", "d.currency_code")),
        ("Net", money("d.net_amount", "d.currency_code")),
        ("Reference", f"{H}(nvl(d.reference_no, '-'))"),
        ("Journal", "case when d.journal_id is not null then '<a href=\"' || apex_escape.html_attribute(AFD_FIN_UI.doc_url('JOURNAL', d.journal_id)) || '\">open journal</a>' else '-' end"),
        ("Source", f"case when d.source_doc_id is not null then '<a href=\"' || apex_escape.html_attribute(AFD_FIN_UI.doc_url(d.source_doc_type, d.source_doc_id)) "
                   f"|| '\">' || {H}(initcap(d.source_module) || ' ' || lower(replace(d.source_doc_type, '_', ' '))) || '</a>' else '-' end"),
    ], extra="    if d.source_module is not null and d.doc_status = 'DRAFT' then\n"
             "      l := l || '<div class=\"af-callout af-callout--info\"><div>Prepared from a ' || apex_escape.html(initcap(d.source_module)) || "
             "' request. Check the bank and the amount, then post it once the payment has been made.</div></div>';\n    end if;\n")
    page(50201, "Payment or receipt", [
        head("Payment or receipt", "Post, cancel or reverse a voucher; see its settlement.", (50200, "Payments and receipts"), "fa-money"),
        visible_guard("AFD_FIN_VOUCHERS_V", "voucher_id", K),
        A.region_plsql("summary", "Summary", 7, body),
        A.region_static("actions", "Actions", 15, None, template="@/buttons-container"),
        PUR.plain_hidden(K, 1, "actions"),
        *SAL.request_key(P, "actions"),
        *SAL.note_region(P, cn("CANCEL"), "Reason (needed to cancel)"),
        *action_buttons(P, K, [
            ("submit", "Post", f"declare s varchar2(30); begin s := AFD_FIN_APAR.voucher_submit(:{K}, {rk(P, 'VSUB', K)}); "
             "apex_application.g_print_success_message := case s when 'POSTED' then 'Voucher posted.' else 'Voucher sent for approval.' end; end;",
             cn("SUBMIT"), "Post this voucher? Confirm that the money has actually moved.", True),
            ("cancel", "Cancel voucher", f"AFD_FIN_APAR.voucher_cancel(:{K}, :{P}_ACTION_NOTE);", cn("CANCEL"), "Cancel this voucher?", False)]),
        modal_link("reverse", "Reverse", 60, "actions", 50206, {"P50206_VOUCHER_ID": f"&{K}."}, f":{K} is not null and {cn('REVERSE')}", "fa-undo"),
        PUR.refresh_on_close("actions", "closed-actions", reload=True),
        SAL.lines_ir("alloc", "Settlement", 40,
                     "select a.allocation_id, a.allocation_date, a.settled_doc_no, a.settling_doc_no, a.amount, a.currency_code, a.fx_difference_base, a.alloc_status "
                     f"from AFD_FIN_ALLOCATIONS_V a where a.neg_item_id in (select open_item_id from AFD_FIN_OPEN_ITEMS where doc_id = :{K} and doc_type like 'FIN_%') "
                     f"or a.pos_item_id in (select open_item_id from AFD_FIN_OPEN_ITEMS where doc_id = :{K} and doc_type like 'FIN_%')",
                     "allocation_id::hidden|allocation_date:Date:date|settled_doc_no:Settled document|settling_doc_no:Settled by|amount:Amount:money|"
                     "currency_code:Currency|fx_difference_base:Exchange difference (base):money|alloc_status:Status:status",
                     "allocation_id", K, 50201, no_data="Not allocated yet."),
        A.region_plsql("timeline", "Approvals and history", 80, f"return AFD_FIN_UI.timeline_html('VOUCHER', :{K});",
                       template="@/standard", css="af-timeline-region").add(A.cond_expr(f":{K} is not null")),
        A.branch_page("stay", "Stay on voucher", 10, 50201, items={K: f"&{K}."}),
    ])
    P = "P50206"
    PUR.action_modal(50206, "Reverse voucher",
                     "return '<p>Reverses the posted voucher and its settlement. A voucher matched to a bank statement line cannot be reversed.</p>';",
                     ["VOUCHER_ID"], [("REVERSAL_DATE", "Reversal date", "date", True, None), ("REASON", "Reason", "textarea", True, None)],
                     [("reverse", "Reverse", f"AFD_FIN_APAR.voucher_reverse(:{P}_VOUCHER_ID, to_date(:{P}_REVERSAL_DATE, 'YYYY-MM-DD'), :{P}_REASON);",
                       f"AFD_FIN_UI.can('REVERSE', 'VOUCHER', :{P}_VOUCHER_ID) = 'Y'", "Reverse this voucher?", True)],
                     init=f"if :{P}_REVERSAL_DATE is null then :{P}_REVERSAL_DATE := to_char(trunc(sysdate), 'YYYY-MM-DD'); end if;")


# ----------------------------------------------------------------------------------------- receivables and payables
def receivables_payables():
    PUR.list_page(50210, "Receivables and payables", "Open items of customers and suppliers. Receivables and supplier advances are positive "
                  "for customers; supplier invoices are positive for suppliers. Settle an item against an opposite item of the same party and currency.",
                  f"select x.*, {CO} from AFD_FIN_OPEN_ITEMS_V x",
                  "open_item_id::hidden|party_type:Party type:status|party_code:Code|party_name:Party|item_kind:Kind:status|doc_no:Document|"
                  "doc_date:Date:date|due_date:Due:date|currency_code:Currency|amount:Amount:money|open_amount:Open:money|open_amount_base:Open (base):money|"
                  "days_overdue:Days overdue:num|ageing_bucket:Ageing:status|item_status:Status:status|company_name:Company",
                  "open_item_id", open_page=50211, open_item="P50211_OPEN_ITEM_ID", icon="fa-exchange", modal_open=True,
                  default=["party_type", "party_name", "doc_no", "doc_date", "due_date", "currency_code", "amount", "open_amount", "ageing_bucket", "item_status", "company_name"])
    nav("fin-open-items", "Receivables and payables", 40, 50210)
    P = "P50211"
    K = f"{P}_OPEN_ITEM_ID"
    PUR.action_modal(50211, "Settle open item",
                     f"""declare l clob;
begin
  for i in (select * from AFD_FIN_OPEN_ITEMS_V where open_item_id = :{K}) loop
    l := '<div class="af-doc-summary"><div><span>Party</span><strong>' || apex_escape.html(i.party_name) || '</strong></div>'
      || '<div><span>Document</span><strong>' || apex_escape.html(i.doc_no || ' (' || initcap(i.item_kind) || ')') || '</strong></div>'
      || '<div><span>Open</span><strong>' || apex_escape.html(AFD_FIN_UI.money(i.open_amount, i.currency_code)) || '</strong></div>'
      || '<div><span>Due</span><strong>' || to_char(i.due_date, 'YYYY-MM-DD') || '</strong></div></div>';
  end loop;
  return nvl(l, '<p class="af-muted">This item is not available to you.</p>');
end;""",
                     ["OPEN_ITEM_ID", "REQUEST_KEY"],
                     [("COUNTER_ID", "Settle against", "select", False,
                       sel(f"select o.doc_no || ' - ' || to_char(o.doc_date, 'YYYY-MM-DD') || ' - open ' || AFD_FIN_UI.money(o.open_amount, o.currency_code) d, o.open_item_id r "
                           f"from AFD_FIN_OPEN_ITEMS_V o join AFD_FIN_OPEN_ITEMS i on i.open_item_id = :{K} "
                           "where o.company_id = i.company_id and o.party_type = i.party_type and o.party_id = i.party_id and o.currency_code = i.currency_code "
                           "and o.item_status in ('OPEN','PARTIAL') and sign(o.open_amount) = -sign(i.open_amount) order by o.due_date")),
                      ("AMOUNT", "Amount to settle (blank = the smaller open amount)", "number", False, None),
                      ("SETTLE_DATE", "Date", "date", True, None),
                      ("REASON", "Reason (write-off only)", "textarea", False, None)],
                     [("allocate", "Settle",
                       f"""declare l_pos number; l_neg number; l_amt number; l_a number; l_b number; n number;
begin
  if :{P}_COUNTER_ID is null then raise_application_error(-20000, 'Choose the item to settle against.'); end if;
  select open_amount into l_a from AFD_FIN_OPEN_ITEMS where open_item_id = :{K};
  select open_amount into l_b from AFD_FIN_OPEN_ITEMS where open_item_id = :{P}_COUNTER_ID;
  if l_a > 0 then l_pos := :{K}; l_neg := :{P}_COUNTER_ID; else l_pos := :{P}_COUNTER_ID; l_neg := :{K}; end if;
  l_amt := nvl(to_number(:{P}_AMOUNT), least(abs(l_a), abs(l_b)));
  n := AFD_FIN_APAR.allocate(l_pos, l_neg, l_amt, to_date(:{P}_SETTLE_DATE, 'YYYY-MM-DD'), :{P}_REQUEST_KEY);
end;""", f"(select item_status from AFD_FIN_OPEN_ITEMS_V where open_item_id = :{K}) in ('OPEN','PARTIAL')", None, True),
                      ("write-off", "Write off the open amount",
                       f"declare n number; begin n := AFD_FIN_APAR.write_off(:{K}, to_date(:{P}_SETTLE_DATE, 'YYYY-MM-DD'), :{P}_REASON, :{P}_REQUEST_KEY || ':WO'); end;",
                       f"(select item_status from AFD_FIN_OPEN_ITEMS_V where open_item_id = :{K}) in ('OPEN','PARTIAL') and AFD_FIN.has_cap_y("
                       f"(select company_id from AFD_FIN_OPEN_ITEMS_V where open_item_id = :{K}), 'FIN_CONTROLLER') = 'Y'",
                       "Write off the open amount? A journal to bad debts or other income is posted.", False)],
                     init=f"if :{P}_SETTLE_DATE is null then :{P}_SETTLE_DATE := to_char(trunc(sysdate), 'YYYY-MM-DD'); end if;\n"
                          f":{P}_REQUEST_KEY := 'FIN-ALLOC:' || :{K} || ':' || rawtohex(sys_guid());")
    PUR.list_page(50220, "Allocations", "Settlements between open items, with the realised exchange difference of each.",
                  f"select x.*, {CO} from AFD_FIN_ALLOCATIONS_V x",
                  "allocation_id::hidden|allocation_date:Date:date|party_type:Party type:status|settled_doc_no:Settled document|settling_doc_no:Settled by|"
                  "currency_code:Currency|amount:Amount:money|fx_difference_base:Exchange difference (base):money|alloc_status:Status:status|company_name:Company",
                  "allocation_id", open_page=50221, open_item="P50221_ALLOCATION_ID", crumb=(50210, "Receivables and payables"), icon="fa-link",
                  modal_open=True, sort="allocation_id",
                  default=["allocation_date", "party_type", "settled_doc_no", "settling_doc_no", "currency_code", "amount", "fx_difference_base",
                           "alloc_status", "company_name"])
    P = "P50221"
    PUR.action_modal(50221, "Undo allocation", "return '<p>Undoing an allocation reopens both items and reverses its exchange difference.</p>';",
                     ["ALLOCATION_ID"], [("UNDO_DATE", "Date", "date", True, None), ("REASON", "Reason", "textarea", True, None)],
                     [("undo", "Undo allocation", f"AFD_FIN_APAR.unallocate(:{P}_ALLOCATION_ID, to_date(:{P}_UNDO_DATE, 'YYYY-MM-DD'), :{P}_REASON);",
                       f"(select alloc_status from AFD_FIN_ALLOCATIONS_V where allocation_id = :{P}_ALLOCATION_ID) = 'ACTIVE'", "Undo this allocation?", True)],
                     init=f"if :{P}_UNDO_DATE is null then :{P}_UNDO_DATE := to_char(trunc(sysdate), 'YYYY-MM-DD'); end if;")


# ----------------------------------------------------------------------------------------- bank
MY_STATEMENTS = "(select * from AFD_FIN_BANK_STATEMENTS where company_id in (select company_id from AFD_FIN_MY_COMPANIES_V))"


def bank():
    PUR.list_page(50300, "Bank and cash", "Bank, cash and petty cash accounts with their book balance today.",
                  "select x.bank_account_id, x.account_code, x.account_name, x.account_kind, x.currency_code, "
                  "(select account_code || ' ' || account_name from AFD_ACCOUNT_REFS a where a.account_ref_id = x.account_ref_id) ledger_account, "
                  "AFD_FIN_BANK.book_balance(x.bank_account_id, trunc(sysdate)) book_balance, x.status, "
                  f"{CO} from AFD_FIN_BANK_ACCOUNTS x where x.{MINE}",
                  "bank_account_id::hidden|account_code:Code|account_name:Name|account_kind:Kind:status|currency_code:Currency|ledger_account:Ledger account|"
                  "book_balance:Book balance:money|status:Status:status|company_name:Company",
                  "bank_account_id", icon="fa-university", modal_open=True,
                  extra=[PUR.link_button("add", "Add account", 10, "report", 50041, hot=True, icon="fa-plus", slot="rightOfInteractiveReportSearchBar",
                                         condition=A.cond_expr("AFD_FIN.company_ids_csv('FIN_CONTROLLER') is not null")),
                         PUR.refresh_on_close("report", "closed-add"),
                         A.region_static("links", "Bank work", 30, cards([
                             (50305, "Bank statements", "Import statements, match lines to the books.", "fa-file-text-o"),
                             (50310, "Bank reconciliation", "Reconciliation statement for an account and date.", "fa-balance-scale")]))])
    nav("fin-bank-group", "Bank and cash", 50, 50300)
    nav("fin-bank", "Bank and cash accounts", 10, 50300, parent="fin-bank-group")
    nav("fin-statements", "Bank statements", 20, 50305, parent="fin-bank-group")
    nav("fin-brs", "Bank reconciliation", 30, 50310, parent="fin-bank-group")
    PUR.list_page(50305, "Bank statements", "Statements imported from the bank's file (no bank connection). Matching links each statement "
                  "line to a posted bank entry.",
                  "select t.statement_id, t.statement_ref, b.account_code || ' ' || b.account_name bank_label, t.date_from, t.date_to, t.opening_balance, "
                  "t.closing_balance, t.stmt_status, (select count(*) from AFD_FIN_BANK_STMT_LINES l where l.statement_id = t.statement_id) line_count, "
                  "(select count(*) from AFD_FIN_BANK_STMT_LINES l where l.statement_id = t.statement_id and l.match_status = 'UNMATCHED') unmatched, "
                  "(select legal_name from AFD_FIN_MY_COMPANIES_V m where m.company_id = t.company_id) company_name "
                  "from AFD_FIN_BANK_STATEMENTS t join AFD_FIN_BANK_ACCOUNTS b on b.bank_account_id = t.bank_account_id "
                  "where t.company_id in (select company_id from AFD_FIN_MY_COMPANIES_V)",
                  "statement_id::hidden|statement_ref:Statement|bank_label:Bank account|date_from:From:date|date_to:To:date|opening_balance:Opening:money|"
                  "closing_balance:Closing:money|line_count:Lines:num|unmatched:Unmatched:num|stmt_status:Status:status|company_name:Company",
                  "statement_id", open_page=50301, open_item="P50301_STATEMENT_ID", crumb=(50300, "Bank and cash"), icon="fa-file-text-o",
                  sort="statement_id",
                  extra=[PUR.link_button("import", "Import statement", 10, "report", 50302, hot=True, icon="fa-upload", slot="rightOfInteractiveReportSearchBar",
                                         condition=A.cond_expr("AFD_FIN.company_ids_csv('CASHIER') is not null or AFD_FIN.company_ids_csv('ACCOUNTANT') is not null")),
                         PUR.refresh_on_close("report", "closed-import")])
    P = "P50302"
    PUR.action_modal(50302, "Import bank statement",
                     "return '<p class=\"af-muted\">Paste the statement lines, one per line: <code>YYYY-MM-DD,description,reference,amount</code> "
                     "(receipts positive, payments negative). The opening balance plus the lines must equal the closing balance.</p>';",
                     ["REQUEST_KEY"],
                     [("BANK_ACCOUNT_ID", "Bank account", "select", True,
                       sel("select b.account_name || ' (' || b.account_code || ', ' || b.currency_code || ')' d, b.bank_account_id r from AFD_FIN_BANK_ACCOUNTS b "
                           "where b.company_id in (select company_id from AFD_FIN_MY_COMPANIES_V) and b.status = 'ACTIVE' and b.account_kind = 'BANK' order by 1")),
                      ("STATEMENT_REF", "Statement reference", "text", True, None),
                      ("DATE_FROM", "From", "date", True, None), ("DATE_TO", "To", "date", True, None),
                      ("OPENING", "Opening balance", "number", True, None), ("CLOSING", "Closing balance", "number", True, None),
                      ("LINES", "Lines", "textarea", True, {"validation": {"valueRequired": True, "maxLength": 32000}, "appearance": {"template": "@/required-floating", "templateOptions": "#DEFAULT#", "height": 8}})],
                     [("import", "Import",
                       f"declare n number; begin n := AFD_FIN_BANK.statement_import(:{P}_BANK_ACCOUNT_ID, :{P}_STATEMENT_REF, to_date(:{P}_DATE_FROM, 'YYYY-MM-DD'), "
                       f"to_date(:{P}_DATE_TO, 'YYYY-MM-DD'), to_number(:{P}_OPENING), to_number(:{P}_CLOSING), :{P}_LINES, :{P}_REQUEST_KEY); end;", None, None, True)],
                     init=f":{P}_REQUEST_KEY := 'FIN-STMT:' || rawtohex(sys_guid());", width="760")
    P = "P50301"
    K = f"{P}_STATEMENT_ID"
    page(50301, "Bank statement", [
        head("Bank statement", "Match statement lines to posted bank entries; exclude lines that will never be in the books.",
             (50305, "Bank statements"), "fa-file-text-o"),
        visible_guard(MY_STATEMENTS, "statement_id", K),
        A.region_plsql("summary", "Summary", 7, summary(MY_STATEMENTS, "statement_id", K, [
            ("Statement", f"{H}(d.statement_ref)"), ("Status", "AFD_FIN_UI.status_badge(d.stmt_status)"),
            ("Period", "to_char(d.date_from, 'YYYY-MM-DD') || ' to ' || to_char(d.date_to, 'YYYY-MM-DD')"),
            ("Opening", money("d.opening_balance")), ("Closing", money("d.closing_balance"))])),
        A.region_static("actions", "Actions", 15, None, template="@/buttons-container"),
        PUR.plain_hidden(K, 1, "actions"),
        *action_buttons(P, K, [("auto-match", "Match automatically",
                                f"declare n number; begin n := AFD_FIN_BANK.auto_match(:{K}); apex_application.g_print_success_message := n || ' line(s) matched.'; end;",
                                "(select count(*) from AFD_FIN_BANK_STMT_LINES where statement_id = :" + K + " and match_status = 'UNMATCHED') > 0", None, True)]),
        SAL.lines_ir("lines", "Statement lines", 40,
                     f"select x.* from AFD_FIN_BANK_LINES_V x where x.statement_id = :{K}",
                     "stmt_line_id::hidden|line_no:Line:num|txn_date:Date:date|description:Description|reference_no:Reference|amount:Amount:money|"
                     "match_status:Status:status|matched_journal_no:Journal|matched_by:Matched by|match_note:Note",
                     "stmt_line_id", K, 50301, link=(50303, {"P50303_STMT_LINE_ID": "\\#STMT_LINE_ID#\\"})),
        PUR.refresh_on_close("lines", "closed-lines", reload=True),
        A.branch_page("stay", "Stay", 10, 50301, items={K: f"&{K}."}),
    ])
    P = "P50303"
    K = f"{P}_STMT_LINE_ID"
    bank_of = f"(select t.bank_account_id from AFD_FIN_BANK_STMT_LINES s join AFD_FIN_BANK_STATEMENTS t on t.statement_id = s.statement_id where s.stmt_line_id = :{K})"
    PUR.action_modal(50303, "Statement line",
                     f"""declare l clob;
begin
  for s in (select * from AFD_FIN_BANK_LINES_V where stmt_line_id = :{K}) loop
    l := '<div class="af-doc-summary"><div><span>Date</span><strong>' || to_char(s.txn_date, 'YYYY-MM-DD') || '</strong></div>'
      || '<div><span>Amount</span><strong>' || apex_escape.html(AFD_FIN_UI.money(s.amount)) || '</strong></div>'
      || '<div><span>Description</span><strong>' || apex_escape.html(s.description) || '</strong></div>'
      || '<div><span>Reference</span><strong>' || apex_escape.html(s.reference_no) || '</strong></div>'
      || '<div><span>Status</span><strong>' || AFD_FIN_UI.status_badge(s.match_status) || '</strong></div></div>';
  end loop;
  return nvl(l, '<p class="af-muted">This line is not available to you.</p>');
end;""",
                     ["STMT_LINE_ID"],
                     [("JOURNAL_LINE_ID", "Book entry", "select", False,
                       sel("select j.journal_no || ' ' || to_char(j.journal_date, 'YYYY-MM-DD') || ' ' || to_char(l.debit - l.credit, 'FM999G999G999G990D00') "
                           "|| ' ' || substr(j.description, 1, 60) d, l.line_id r from AFD_FIN_JOURNAL_LINES l join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id "
                           f"join AFD_FIN_BANK_ACCOUNTS b on b.account_ref_id = l.account_ref_id and b.bank_account_id = {bank_of} "
                           "where j.doc_status in ('POSTED','REVERSED') and not exists (select 1 from AFD_FIN_BANK_STMT_LINES m where m.matched_line_id = l.line_id) "
                           "order by j.journal_date desc fetch first 200 rows only")),
                      ("NOTE", "Note (needed to exclude or undo)", "textarea", False, None)],
                     [("match", "Match", f"AFD_FIN_BANK.match_line(:{K}, :{P}_JOURNAL_LINE_ID, :{P}_NOTE);",
                       f"(select match_status from AFD_FIN_BANK_LINES_V where stmt_line_id = :{K}) = 'UNMATCHED'", None, True),
                      ("exclude", "Exclude", f"AFD_FIN_BANK.exclude_line(:{K}, :{P}_NOTE);",
                       f"(select match_status from AFD_FIN_BANK_LINES_V where stmt_line_id = :{K}) = 'UNMATCHED'", "Exclude this line from matching?", False),
                      ("unmatch", "Undo match", f"AFD_FIN_BANK.unmatch_line(:{K}, :{P}_NOTE);",
                       f"(select match_status from AFD_FIN_BANK_LINES_V where stmt_line_id = :{K}) in ('MATCHED','EXCLUDED')", "Undo the match?", False)])
    P = "P50310"
    co = f"{P}_COMPANY_ID"
    page(50310, "Bank reconciliation", [
        head("Bank reconciliation", "Book balance against the last imported bank balance, with unpresented and uncredited entries.",
             (50300, "Bank and cash"), "fa-balance-scale"),
        *filter_region(P, [("BANK_ACCOUNT_ID", "Bank account", "select", True,
                            sel("select b.account_name || ' (' || b.account_code || ')' d, b.bank_account_id r from AFD_FIN_BANK_ACCOUNTS b "
                                "where b.company_id in (select company_id from AFD_FIN_MY_COMPANIES_V) and b.account_kind = 'BANK' order by 1")),
                           ("AS_OF", "As of", "date", True, None)]),
        A.process_code("defaults", "Defaults", 5,
                       f"if :{P}_AS_OF is null then :{P}_AS_OF := to_char(trunc(sysdate), 'YYYY-MM-DD'); end if;\n"
                       f"if :{P}_BANK_ACCOUNT_ID is null then select min(bank_account_id) into :{P}_BANK_ACCOUNT_ID from AFD_FIN_BANK_ACCOUNTS "
                       "where company_id in (select company_id from AFD_FIN_MY_COMPANIES_V) and account_kind = 'BANK'; end if;", point="beforeHeader"),
        A.region_plsql("brs", "Reconciliation", 20, f"return AFD_FIN_UI.brs_html(:{P}_BANK_ACCOUNT_ID, {d(P + '_AS_OF')});", template="@/standard"),
        PUR.ir("open", "Book entries not on a statement", 30,
               "select j.journal_no, j.journal_date, j.description, l.debit - l.credit amount from AFD_FIN_JOURNAL_LINES l "
               "join AFD_FIN_JOURNALS j on j.journal_id = l.journal_id join AFD_FIN_BANK_ACCOUNTS b on b.account_ref_id = l.account_ref_id "
               f"where b.bank_account_id = :{P}_BANK_ACCOUNT_ID and j.doc_status in ('POSTED','REVERSED') and j.journal_date <= {d(P + '_AS_OF')} "
               "and b.company_id in (select company_id from AFD_FIN_MY_COMPANIES_V) "
               "and not exists (select 1 from AFD_FIN_BANK_STMT_LINES m where m.matched_line_id = l.line_id)",
               "journal_no:Journal|journal_date:Date:date|description:Description|amount:Amount:money", "journal_no", pid=50310),
        A.branch_page("again", "Show", 10, 50310),
    ])


# ----------------------------------------------------------------------------------------- integration monitor
def integration():
    P = "P50400"
    co = f"{P}_COMPANY_ID"
    PUR.list_page(50400, "Integration monitor", "Every business event addressed to Finance and what Finance did with it. Historical events "
                  "(before the go-live date) are posted only one by one, after review, by a financial controller.",
                  f"select x.*, '<a href=\"' || apex_escape.html_attribute(AFD_FIN_UI.doc_url(x.source_doc_type, x.source_doc_id)) || '\">' "
                  f"|| apex_escape.html(x.source_doc_no) || '</a>' source_link, {CO} from AFD_FIN_EVENT_MONITOR_V x",
                  "event_id:Event:num|created_at:Created|source_module:Source:status|event_type:Event type|source_doc_type:Document type|"
                  "source_link:Document:html|fin_status:Finance status:status|journal_no:Journal|amount_base:Amount (base):money|attempts:Attempts:num|"
                  "last_error:Error|handled_note:Note|outbox_status:Outbox:status|processed_by:Processed by|processed_at:Processed|company_name:Company",
                  "event_id", open_page=50401, open_item="P50401_EVENT_ID", icon="fa-plug", modal_open=True, sort="event_id",
                  default=["event_id", "created_at", "source_module", "event_type", "source_link", "fin_status", "journal_no", "amount_base", "last_error", "company_name"],
                  extra=[SAL.form_region("run", "Process events", 20),
                         item(co, "selectList", 10, "run", "Company", span=4, **REQ, **sel(MY_COMPANIES)),
                         A.process_code("run-defaults", "Defaults", 5, company_default(co), point="beforeHeader"),
                         A.button("process", "PROCESS", "Process pending events", 10, "run", slot="next", hot=True,
                                  condition=A.cond_expr(cap(co, "ACCOUNTANT,FIN_CONTROLLER"))),
                         A.process_code("do-process", "Process", 10,
                                        guarded(f"declare n number; begin n := AFD_FIN_ENG.process_pending(:{co}); "
                                                "apex_application.g_print_success_message := n || ' event(s) processed.'; end;"),
                                        when_button="process"),
                         A.region_plsql("hist", "Historical events", 25,
                                        f"declare o json_object_t; begin if :{co} is null or AFD_FIN.has_cap_y(:{co}, 'ACCOUNTANT') = 'N' and AFD_FIN.has_cap_y(:{co}, 'FIN_CONTROLLER') = 'N' then return null; end if;\n"
                                        f"o := json_object_t.parse(AFD_FIN_ENG.historical_preview(:{co}));\n"
                                        "if o.get_number('historical_events') = 0 then return null; end if;\n"
                                        "return '<div class=\"af-callout af-callout--info\"><div>' || o.get_number('historical_events') || ' historical event(s) before the go-live date ' "
                                        "|| apex_escape.html(o.get_string('go_live_date')) || ' wait for review. Open each one to preview its journal, then post it with a reason or mark it not applicable.</div></div>';\nend;")])
    nav("fin-monitor", "Integration monitor", 60, 50400)
    P = "P50401"
    K = f"{P}_EVENT_ID"
    eco = f"(select company_id from AFD_FIN_EVENT_MONITOR_V where event_id = :{K})"
    est = f"(select fin_status from AFD_FIN_EVENT_MONITOR_V where event_id = :{K})"
    PUR.action_modal(50401, "Business event",
                     f"""declare l clob;
begin
  for e in (select * from AFD_FIN_EVENT_MONITOR_V where event_id = :{K}) loop
    l := '<div class="af-doc-summary"><div><span>Event</span><strong>' || e.event_id || ' ' || apex_escape.html(e.event_type) || '</strong></div>'
      || '<div><span>Source</span><strong>' || apex_escape.html(initcap(e.source_module) || ' ' || e.source_doc_no) || '</strong></div>'
      || '<div><span>Finance status</span><strong>' || AFD_FIN_UI.status_badge(e.fin_status) || '</strong></div>'
      || case when e.journal_id is not null then '<div><span>Journal</span><strong><a href="' || apex_escape.html_attribute(AFD_FIN_UI.doc_url('JOURNAL', e.journal_id))
              || '" target="_top">' || apex_escape.html(e.journal_no) || '</a></strong></div>' end
      || case when e.last_error is not null then '<div><span>Error</span><strong>' || apex_escape.html(e.last_error) || '</strong></div>' end
      || case when e.handled_note is not null then '<div><span>Note</span><strong>' || apex_escape.html(e.handled_note) || '</strong></div>' end
      || '</div>';
    if e.fin_status in ('PENDING','FAILED','HISTORICAL') and (AFD_FIN.has_cap_y(e.company_id, 'ACCOUNTANT') = 'Y' or AFD_FIN.has_cap_y(e.company_id, 'FIN_CONTROLLER') = 'Y') then
      l := l || '<h3 class="af-section-title">Preview (nothing is kept)</h3>'
             || AFD_FIN_UI.preview_html(AFD_FIN_ENG.preview(e.event_id, to_date(:P50401_POSTING_DATE, 'YYYY-MM-DD')));
    end if;
  end loop;
  return nvl(l, '<p class="af-muted">This event is not available to you.</p>');
end;""",
                     ["EVENT_ID"],
                     [("POSTING_DATE", "Posting date (blank = the event date; the period must be open)", "date", False, None),
                      ("REASON", "Reason (needed to post a historical event or mark not applicable)", "textarea", False, None)],
                     [("retry", "Process again", f"AFD_FIN_ENG.retry_event(:{K}, to_date(:{P}_POSTING_DATE, 'YYYY-MM-DD'));",
                       f"{est} in ('FAILED','PENDING') and ({cap_co(eco, 'ACCOUNTANT,FIN_CONTROLLER')})", None, True),
                      ("historical", "Post historical event", f"AFD_FIN_ENG.historical_apply(:{K}, :{P}_REASON, to_date(:{P}_POSTING_DATE, 'YYYY-MM-DD'));",
                       f"{est} = 'HISTORICAL' and {cap_co(eco, 'FIN_CONTROLLER')}",
                       "Post this historical event? Do not post events already contained in the opening balances.", True),
                      ("not-applicable", "Mark not applicable", f"AFD_FIN_ENG.mark_not_applicable(:{K}, :{P}_REASON);",
                       f"{est} in ('FAILED','PENDING','HISTORICAL') and {cap_co(eco, 'FIN_CONTROLLER')}", "Mark this event not applicable? Nothing will be posted for it.", False)],
                     width="900")


def cap_co(co_expr, caps):
    return "(" + " or ".join(f"AFD_FIN.has_cap_y({co_expr}, '{x}') = 'Y'" for x in caps.split(",")) + ")"


# ----------------------------------------------------------------------------------------- closing
def closing():
    PUR.list_page(50500, "Period close", "Accounting periods generated from the financial years. Run the checklist, then close and lock "
                  "each period; a closed year cannot be reopened.",
                  f"select x.*, {CO} from AFD_FIN_PERIODS_V x",
                  "period_id::hidden|fy_code:Year|period_no:No.:num|period_name:Period|start_date:From:date|end_date:To:date|status:Status:status|"
                  "posted_journals:Posted journals:num|open_journals:Unposted journals:num|blocking_checks:Blocking findings:num|fy_status:Year status:status|company_name:Company",
                  "period_id", open_page=50501, open_item="P50501_PERIOD_ID", icon="fa-calendar-check-o",
                  extra=[PUR.link_button("year-close", "Year close", 10, "report", 50503, icon="fa-lock", slot="rightOfInteractiveReportSearchBar",
                                         condition=A.cond_expr("AFD_FIN.company_ids_csv('FIN_CONTROLLER') is not null")),
                         PUR.refresh_on_close("report", "closed-year")])
    nav("fin-close", "Period close", 70, 50500)
    P = "P50501"
    K = f"{P}_PERIOD_ID"
    pco = f"(select company_id from AFD_FIN_PERIODS_V where period_id = :{K})"
    pst = f"(select status from AFD_FIN_PERIODS_V where period_id = :{K})"
    ctl = cap_co(pco, "FIN_CONTROLLER")
    page(50501, "Accounting period", [
        head("Accounting period", "Closing checklist and period actions.", (50500, "Period close"), "fa-calendar-check-o"),
        visible_guard("AFD_FIN_PERIODS_V", "period_id", K),
        A.region_plsql("summary", "Summary", 7, summary("AFD_FIN_PERIODS_V", "period_id", K, [
            ("Period", f"{H}(d.period_name || ' (' || d.fy_code || ')')"), ("Status", "AFD_FIN_UI.status_badge(d.status)"),
            ("Dates", "to_char(d.start_date, 'YYYY-MM-DD') || ' to ' || to_char(d.end_date, 'YYYY-MM-DD')"),
            ("Posted journals", "d.posted_journals"), ("Unposted journals", "d.open_journals"), ("Blocking findings", "d.blocking_checks")])),
        A.region_static("actions", "Actions", 15, None, template="@/buttons-container"),
        PUR.plain_hidden(K, 1, "actions"),
        *SAL.note_region(P, ctl, "Reason (needed to reopen; recorded for close and lock)"),
        *action_buttons(P, K, [
            ("checks", "Run checklist", f"declare n number; begin n := AFD_FIN_CLOSE.run_checks(:{K}); "
             "apex_application.g_print_success_message := n || ' blocking finding(s).'; end;",
             f"{pst} = 'OPEN' and {cap_co(pco, 'ACCOUNTANT,FIN_CONTROLLER')}", None, True),
            ("revalue", "Revalue foreign currency", f"declare n number; begin n := AFD_FIN_CLOSE.revalue(:{K}); end;",
             f"{pst} = 'OPEN' and {ctl}", "Post the unrealised exchange difference for this period end?", False),
            ("depreciate", "Run depreciation", f"declare n number; c number; begin select company_id into c from AFD_FIN_PERIODS_V where period_id = :{K}; n := AFD_FIN_CLOSE.depreciation_run(c, :{K}); "
             "apex_application.g_print_success_message := n || ' asset(s) depreciated.'; end;",
             f"{pst} = 'OPEN' and {ctl}", "Post depreciation for this period?", False),
            ("close", "Close period", f"AFD_FIN_CLOSE.close_period(:{K}, :{P}_ACTION_NOTE);", f"{pst} = 'OPEN' and {ctl}",
             "Close this period? No further postings will be accepted in it.", False),
            ("lock", "Lock period", f"AFD_FIN_CLOSE.lock_period(:{K}, :{P}_ACTION_NOTE);", f"{pst} = 'CLOSED' and {ctl}",
             "Lock this period? Only a Finance administrator can reopen it.", False),
            ("reopen", "Reopen period", f"AFD_FIN_CLOSE.reopen_period(:{K}, :{P}_ACTION_NOTE);", f"{pst} in ('CLOSED','LOCKED') and {ctl}",
             "Reopen this period?", False)]),
        SAL.lines_ir("checks", "Closing checklist", 40,
                     "select c.close_check_id, c.check_code, c.check_result, c.detail, c.checked_by, c.checked_at from AFD_FIN_CLOSE_CHECKS c "
                     f"where c.period_id = :{K} and c.{MINE}",
                     "close_check_id::hidden|check_code:Check|check_result:Result:status|detail:Detail|checked_by:By|checked_at:When",
                     "close_check_id", K, 50501, link=(50502, {"P50502_CLOSE_CHECK_ID": "\\#CLOSE_CHECK_ID#\\"}), no_data="Run the checklist."),
        PUR.refresh_on_close("checks", "closed-checks", reload=True),
        SAL.lines_ir("history", "Period actions", 60,
                     f"select a.period_action_id, a.action_code, a.from_status, a.to_status, a.reason, a.created_by, a.created_at from AFD_FIN_PERIOD_ACTIONS a where a.period_id = :{K} and a.{MINE}",
                     "period_action_id::hidden|action_code:Action:status|from_status:From:status|to_status:To:status|reason:Reason|created_by:By|created_at:When",
                     "period_action_id", K, 50501, no_data="No action yet."),
        A.branch_page("stay", "Stay", 10, 50501, items={K: f"&{K}."}),
    ])
    P = "P50502"
    PUR.action_modal(50502, "Waive a closing finding", "return '<p>A warning may be waived with a reason. Integrity findings (trial balance, "
                     "subledgers, unposted journals, pending events) cannot be waived: fix them.</p>';",
                     ["CLOSE_CHECK_ID"], [("REASON", "Reason", "textarea", True, None)],
                     [("waive", "Waive", f"AFD_FIN_CLOSE.waive_check(:{P}_CLOSE_CHECK_ID, :{P}_REASON);",
                       f"(select check_result from AFD_FIN_CLOSE_CHECKS where close_check_id = :{P}_CLOSE_CHECK_ID) in ('WARNING','BLOCKING')", "Waive this finding?", True)])
    P = "P50503"
    PUR.action_modal(50503, "Year close", "return '<p>Closes the financial year: every earlier period must be closed. Revenue, cost and expense "
                     "balances move to retained earnings on the last day; the year cannot be reopened afterwards.</p>';",
                     [], [("FY_ID", "Financial year", "select", True,
                           sel("select y.fy_name || ' (' || y.fy_code || ') - ' || m.legal_name d, y.fy_id r from AFD_CFG_FINANCIAL_YEARS y "
                               "join AFD_FIN_MY_COMPANIES_V m on m.company_id = y.company_id where y.status <> 'CLOSED' order by y.start_date")),
                          ("REASON", "Reason (for example the board approval)", "textarea", True, None)],
                     [("close-year", "Close the year", f"declare n number; begin n := AFD_FIN_CLOSE.year_close(:{P}_FY_ID, :{P}_REASON); end;",
                       None, "Close this financial year? This cannot be undone.", True)])


# ----------------------------------------------------------------------------------------- fixed assets
def assets():
    PUR.list_page(50600, "Fixed assets", "Asset register with cost, accumulated depreciation and book value.",
                  "select x.asset_id, x.asset_code, x.asset_name, (select category_name from AFD_FIN_ASSET_CATEGORIES c where c.asset_category_id = x.asset_category_id) category_name, "
                  "x.acquisition_date, x.capitalisation_date, x.acquisition_cost, x.accumulated_dep, x.acquisition_cost - x.accumulated_dep book_value, "
                  f"x.dep_method, x.useful_life_months, x.asset_status, {CO} from AFD_FIN_ASSETS x where x.{MINE}",
                  "asset_id::hidden|asset_code:Code|asset_name:Name|category_name:Category|acquisition_date:Acquired:date|capitalisation_date:Capitalised:date|"
                  "acquisition_cost:Cost:money|accumulated_dep:Accumulated depreciation:money|book_value:Book value:money|dep_method:Method:status|"
                  "useful_life_months:Life (months):num|asset_status:Status:status|company_name:Company",
                  "asset_id", open_page=50601, open_item="P50601_ASSET_ID", create_page=50602, create_label="New asset", icon="fa-building-o")
    nav("fin-assets", "Fixed assets", 80, 50600)
    P = "P50602"
    co = f"{P}_COMPANY_ID"
    new_doc(50602, "New fixed asset",
                      [("COMPANY_ID", "Company", "select", True, sel(MY_COMPANIES)),
                       ("NAME", "Asset name", "text", True, None),
                       ("CATEGORY_ID", "Category", "select", True, sel(FIN_LOVS["asset_category_id"][0].replace("{co}", co), cascade=co)),
                       ("ACQUISITION_DATE", "Acquisition date", "date", True, None),
                       ("COST", "Cost (base currency)", "number", True, None),
                       ("RESIDUAL", "Residual value (blank = category %)", "number", False, None),
                       ("LIFE", "Useful life in months (blank = category)", "number", False, None),
                       ("COST_CENTER_ID", "Cost centre", "select", False,
                        sel(f"select cost_center_name d, cost_center_id r from AFD_COST_CENTERS where company_id = :{co} and status = 'ACTIVE' order by 1", cascade=co))],
                      f":{P}_NEW_ID := AFD_FIN_CLOSE.asset_create(:{co}, :{P}_NAME, :{P}_CATEGORY_ID, to_date(:{P}_ACQUISITION_DATE, 'YYYY-MM-DD'), "
                      f"to_number(:{P}_COST), to_number(:{P}_RESIDUAL), to_number(:{P}_LIFE), :{P}_COST_CENTER_ID);",
                      (50601, "P50601_ASSET_ID"),
                      init=f"if :{P}_ACQUISITION_DATE is null then :{P}_ACQUISITION_DATE := to_char(trunc(sysdate), 'YYYY-MM-DD'); end if;")
    P = "P50601"
    K = f"{P}_ASSET_ID"
    page(50601, "Fixed asset", [
        head("Fixed asset", "Capitalise, depreciate and dispose of an asset.", (50600, "Fixed assets"), "fa-building-o"),
        A.process_code("visible", "Access check", 1,
                       f"if :{K} is not null then\n  declare n pls_integer;\n  begin\n"
                       f"    select count(*) into n from AFD_FIN_ASSETS where asset_id = :{K} and company_id in (select company_id from AFD_FIN_MY_COMPANIES_V);\n"
                       "    if n = 0 then raise_application_error(-20100, 'This asset is not available to you.'); end if;\n"
                       "  end;\nend if;", point="beforeHeader"),
        A.region_plsql("summary", "Summary", 7, summary(
            "(select a.*, c.category_name from AFD_FIN_ASSETS a join AFD_FIN_ASSET_CATEGORIES c on c.asset_category_id = a.asset_category_id "
            "where a.company_id in (select company_id from AFD_FIN_MY_COMPANIES_V))", "asset_id", K, [
                ("Asset", f"{H}(nvl(d.asset_code, 'Draft') || ' ' || d.asset_name)"), ("Status", "AFD_FIN_UI.status_badge(d.asset_status)"),
                ("Category", f"{H}(d.category_name)"), ("Acquired", "to_char(d.acquisition_date, 'YYYY-MM-DD')"),
                ("Capitalised", "nvl(to_char(d.capitalisation_date, 'YYYY-MM-DD'), '-')"), ("Cost", money("d.acquisition_cost")),
                ("Residual value", money("d.residual_value")), ("Accumulated depreciation", money("d.accumulated_dep")),
                ("Book value", money("d.acquisition_cost - d.accumulated_dep")),
                ("Method", f"{H}(d.dep_method || ', ' || d.useful_life_months || ' months')"),
                ("Monthly depreciation", money("case when d.asset_status = 'CAPITALISED' then AFD_FIN_CLOSE.monthly_depreciation(d.asset_id) end"))])),
        A.region_static("actions", "Actions", 15, None, template="@/buttons-container"),
        PUR.plain_hidden(K, 1, "actions"),
        modal_link("capitalise", "Capitalise", 10, "actions", 50603, {"P50603_ASSET_ID": f"&{K}."},
                   f":{K} is not null and AFD_FIN_UI.can('CAPITALISE', 'FIXED_ASSET', :{K}) = 'Y'", "fa-check"),
        modal_link("dispose", "Dispose", 20, "actions", 50604, {"P50604_ASSET_ID": f"&{K}."},
                   f":{K} is not null and AFD_FIN_UI.can('DISPOSE', 'FIXED_ASSET', :{K}) = 'Y'", "fa-trash-o"),
        PUR.refresh_on_close("actions", "closed-actions", reload=True),
        SAL.lines_ir("dep", "Depreciation", 40,
                     "select x.dep_id, p.period_name, x.amount, x.dep_status, j.journal_no from AFD_FIN_DEPRECIATION x "
                     "join AFD_CFG_ACCOUNTING_PERIODS p on p.period_id = x.period_id left join AFD_FIN_JOURNALS j on j.journal_id = x.journal_id "
                     f"where x.asset_id = :{K} and x.{MINE}",
                     "dep_id::hidden|period_name:Period|amount:Amount:money|dep_status:Status:status|journal_no:Journal",
                     "dep_id", K, 50601, no_data="No depreciation yet."),
        A.region_plsql("timeline", "History", 80, f"return AFD_FIN_UI.timeline_html('FIXED_ASSET', :{K});",
                       template="@/standard", css="af-timeline-region").add(A.cond_expr(f":{K} is not null")),
        A.branch_page("stay", "Stay", 10, 50601, items={K: f"&{K}."}),
    ])
    aco = "(select company_id from AFD_FIN_ASSETS where asset_id = :{K})"
    P = "P50603"
    PUR.action_modal(50603, "Capitalise asset", "return '<p>Capitalising starts depreciation. Choose the account that held the cost until now "
                     "(for example capital work in progress), or leave it blank when the supplier invoice was already coded to the asset account.</p>';",
                     ["ASSET_ID"], [("CAP_DATE", "Capitalisation date", "date", True, None),
                                    ("SOURCE_ACCOUNT_ID", "Credit account (blank = already in the asset account)", "select", False,
                                     sel(POSTING_ACCOUNTS.replace(":{co}", aco.replace("{K}", f"{P}_ASSET_ID"))))],
                     [("capitalise", "Capitalise", f"AFD_FIN_CLOSE.asset_capitalise(:{P}_ASSET_ID, to_date(:{P}_CAP_DATE, 'YYYY-MM-DD'), :{P}_SOURCE_ACCOUNT_ID);",
                       f"AFD_FIN_UI.can('CAPITALISE', 'FIXED_ASSET', :{P}_ASSET_ID) = 'Y'", None, True)],
                     init=f"if :{P}_CAP_DATE is null then :{P}_CAP_DATE := to_char(trunc(sysdate), 'YYYY-MM-DD'); end if;")
    P = "P50604"
    PUR.action_modal(50604, "Dispose of asset", "return '<p>Removes the cost and accumulated depreciation and posts the gain or loss on disposal.</p>';",
                     ["ASSET_ID"], [("DISPOSAL_DATE", "Disposal date", "date", True, None), ("PROCEEDS", "Proceeds (0 when scrapped)", "number", True, None),
                                    ("PROCEEDS_ACCOUNT_ID", "Account receiving the proceeds", "select", True,
                                     sel(POSTING_ACCOUNTS.replace(":{co}", aco.replace("{K}", f"{P}_ASSET_ID"))))],
                     [("dispose", "Dispose", f"AFD_FIN_CLOSE.asset_dispose(:{P}_ASSET_ID, to_date(:{P}_DISPOSAL_DATE, 'YYYY-MM-DD'), to_number(:{P}_PROCEEDS), :{P}_PROCEEDS_ACCOUNT_ID);",
                       f"AFD_FIN_UI.can('DISPOSE', 'FIXED_ASSET', :{P}_ASSET_ID) = 'Y'", "Dispose of this asset?", True)],
                     init=f"if :{P}_DISPOSAL_DATE is null then :{P}_DISPOSAL_DATE := to_char(trunc(sysdate), 'YYYY-MM-DD'); end if;")


# ----------------------------------------------------------------------------------------- reports
REPORT_CARDS = [(50801, "Trial balance", "Opening, movement and closing balance of every account.", "fa-list-ol"),
                (50802, "General ledger", "Entries of one account with running balance and drill-down to documents.", "fa-book"),
                (50803, "Profit and loss", "Revenue, cost of sales, expenses and net profit for a period.", "fa-line-chart"),
                (50804, "Balance sheet", "Assets, liabilities and equity at a date.", "fa-balance-scale"),
                (50805, "Cash flow", "Cash movements by operating, investing and financing activity.", "fa-tint"),
                (50806, "Receivables ageing", "Customer balances by days overdue.", "fa-hourglass-half"),
                (50807, "Payables ageing", "Supplier balances by days overdue.", "fa-hourglass-o"),
                (50808, "Goods received not invoiced", "Open GRNI per purchase order line.", "fa-truck"),
                (50809, "Tax summary", "Output and input tax by component and period (not a statutory return).", "fa-percent"),
                (50810, "Budget against actual", "Budgets with Purchase commitments and actual consumption.", "fa-pie-chart"),
                (50811, "Day book", "Posted journals by date.", "fa-calendar"),
                (50812, "Party ledger", "All entries of one customer or supplier.", "fa-user"),
                (50813, "Finance history", "Every action on Finance documents.", "fa-history")]


def statement_page(pid, title, desc, icon, fn, dates=True):
    P = f"P{pid}"
    fields = [("COMPANY_ID", "Company", "select", True, sel(MY_COMPANIES))]
    if dates:
        fields += [("DATE_FROM", "From", "date", True, None), ("DATE_TO", "To", "date", True, None)]
        call = f"return AFD_FIN_UI.{fn}(:{P}_COMPANY_ID, {d(P + '_DATE_FROM')}, {d(P + '_DATE_TO')});"
        init = date_defaults(P)
    else:
        fields += [("AS_OF", "As of", "date", True, None)]
        call = f"return AFD_FIN_UI.{fn}(:{P}_COMPANY_ID, {d(P + '_AS_OF')});"
        init = company_default(f"{P}_COMPANY_ID") + f"\nif :{P}_AS_OF is null then :{P}_AS_OF := to_char(trunc(sysdate), 'YYYY-MM-DD'); end if;"
    page(pid, title, [
        head(title, desc, (50800, "Financial reports"), icon),
        *filter_region(P, fields),
        A.process_code("defaults", "Defaults", 5, init, point="beforeHeader"),
        A.region_plsql("statement", title, 20, call, template="@/standard", css="af-fin-report"),
        A.branch_page("again", "Show", 10, pid),
    ])


def reports():
    page(50800, "Financial reports", [
        head("Financial reports", "Statements from posted journals in the base currency, with drill-down to the ledger and the source documents.",
             None, "fa-bar-chart"),
        A.region_static("cards", "Reports", 10, cards(REPORT_CARDS))])
    nav("fin-reports", "Financial reports", 85, 50800)
    statement_page(50801, "Trial balance", "Debits and credits of every account; each account opens its ledger.", "fa-list-ol", "trial_balance_html")
    statement_page(50803, "Profit and loss", "Revenue and expenses of the period; year-end closing entries are excluded.", "fa-line-chart", "profit_loss_html")
    statement_page(50804, "Balance sheet", "Cumulative balances at the date, with the profit not yet closed to retained earnings.",
                   "fa-balance-scale", "balance_sheet_html", dates=False)
    statement_page(50805, "Cash flow", "Direct method: each cash or bank entry is classified by the accounts on the other side of its journal.",
                   "fa-tint", "cash_flow_html")
    # general ledger with running balance
    P = "P50802"
    co = f"{P}_COMPANY_ID"
    rng = f"journal_date between {d(P + '_DATE_FROM')} and {d(P + '_DATE_TO')}"
    page(50802, "General ledger", [
        head("General ledger", "Entries of one account with the running balance; open the journal or the source document of any line.",
             (50800, "Financial reports"), "fa-book"),
        *filter_region(P, [("COMPANY_ID", "Company", "select", True, sel(MY_COMPANIES)),
                           ("ACCOUNT_ID", "Account", "select", True, sel(POSTING_ACCOUNTS.replace("{co}", co), cascade=co)),
                           ("DATE_FROM", "From", "date", True, None), ("DATE_TO", "To", "date", True, None)]),
        A.process_code("defaults", "Defaults", 5, date_defaults(P), point="beforeHeader"),
        A.region_plsql("opening", "Opening balance", 15,
                       f"declare o number; c number; begin if :{P}_ACCOUNT_ID is null then return '<p class=\"af-muted\">Choose an account.</p>'; end if;\n"
                       f"select nvl(sum(case when journal_date < {d(P + '_DATE_FROM')} then net_base end), 0), nvl(sum(net_base), 0) into o, c from AFD_FIN_LEDGER_V "
                       f"where company_id = :{co} and account_ref_id = :{P}_ACCOUNT_ID and journal_date <= {d(P + '_DATE_TO')};\n"
                       "return '<div class=\"af-doc-summary\"><div><span>Opening balance (debit positive)</span><strong>' || apex_escape.html(AFD_FIN_UI.money(o)) "
                       "|| '</strong></div><div><span>Closing balance</span><strong>' || apex_escape.html(AFD_FIN_UI.money(c)) || '</strong></div></div>';\nend;"),
        PUR.ir("ledger", "Entries", 20,
               "select x.line_id, x.journal_date, x.journal_no, x.journal_type, x.journal_description, x.description, x.debit_base, x.credit_base, "
               f"(select nvl(sum(net_base), 0) from AFD_FIN_LEDGER_V o where o.company_id = :{co} and o.account_ref_id = :{P}_ACCOUNT_ID "
               f"and o.journal_date < {d(P + '_DATE_FROM')}) + sum(x.net_base) over (order by x.journal_date, x.journal_id, x.line_id) running_balance, "
               "x.currency_code, x.debit, x.credit, AFD_FIN_APAR.party_label(x.party_type, x.party_id) party_label, x.source_module, "
               "'<a href=\"' || apex_escape.html_attribute(AFD_FIN_UI.doc_url('JOURNAL', x.journal_id)) || '\">' || apex_escape.html(x.journal_no) || '</a>' journal_link, "
               "case when x.source_doc_id is not null then '<a href=\"' || apex_escape.html_attribute(AFD_FIN_UI.doc_url(x.source_doc_type, x.source_doc_id)) "
               "|| '\">' || apex_escape.html(x.source_doc_no) || '</a>' end source_link "
               f"from AFD_FIN_LEDGER_V x where x.company_id = :{co} and x.account_ref_id = :{P}_ACCOUNT_ID and x.{rng}",
               "line_id::hidden|journal_date:Date:date|journal_link:Journal:html|journal_type:Type:status|journal_description:Journal description|"
               "description:Line description|debit_base:Debit:money|credit_base:Credit:money|running_balance:Balance:money|party_label:Party|"
               "source_link:Source document:html|currency_code:Currency|debit:Debit (currency):money|credit:Credit (currency):money|source_module:Source|journal_no:Journal number",
               "line_id", pid=50802,
               default=["journal_date", "journal_link", "journal_description", "description", "debit_base", "credit_base", "running_balance", "party_label", "source_link"]),
        A.branch_page("again", "Show", 10, 50802),
    ])
    for pid, title, pt, icon in ((50806, "Receivables ageing", "CUSTOMER", "fa-hourglass-half"), (50807, "Payables ageing", "SUPPLIER", "fa-hourglass-o")):
        P = f"P{pid}"
        page(pid, title, [
            head(title, "Open items by days past due in the base currency; open the items to settle them.", (50800, "Financial reports"), icon),
            *filter_region(P, [("COMPANY_ID", "Company", "select", True, sel(MY_COMPANIES))]),
            A.process_code("defaults", "Defaults", 5, company_default(f"{P}_COMPANY_ID"), point="beforeHeader"),
            A.region_plsql("ageing", title, 20, f"return AFD_FIN_UI.ageing_html(:{P}_COMPANY_ID, '{pt}');", template="@/standard"),
            PUR.link_button("items", "Open items", 20, "filter", 50210, icon="fa-exchange"),
            A.branch_page("again", "Show", 10, pid),
        ])
    PUR.list_page(50808, "Goods received not invoiced", "Value received and not yet invoiced per purchase order line (base currency). "
                  "Negative lines are invoices of goods received before Finance went live: include them in the opening balances.",
                  f"select x.*, {CO} from AFD_FIN_GRNI_V x",
                  "po_line_id::hidden|po_no:Order|line_no:Line:num|supplier_name:Supplier|open_qty:Open quantity:num|open_value_base:Open value:money|"
                  "first_date:First receipt:date|last_date:Last entry:date|age_days:Age (days):num|company_name:Company",
                  "po_line_id", crumb=(50800, "Financial reports"), icon="fa-truck")
    PUR.list_page(50809, "Tax summary", "Output and input tax posted per component and period, from the ledger. This is a summary for review, "
                  "not a statutory return; nothing is filed.",
                  "select x.company_id || '-' || x.period_id || '-' || x.role_code id, p.period_name, x.role_code, x.account_code || ' ' || x.account_name account_label, "
                  "sum(x.debit_base) debit_base, sum(x.credit_base) credit_base, sum(x.tax_base_amount) tax_amount, count(*) entries, "
                  "(select legal_name from AFD_FIN_MY_COMPANIES_V m where m.company_id = x.company_id) company_name "
                  "from AFD_FIN_TAX_LEDGER_V x join AFD_CFG_ACCOUNTING_PERIODS p on p.period_id = x.period_id "
                  "group by x.company_id, x.period_id, p.period_name, p.start_date, x.role_code, x.account_code, x.account_name",
                  "id::hidden|period_name:Period|role_code:Tax role|account_label:Account|debit_base:Debit:money|credit_base:Credit:money|"
                  "tax_amount:Tax amount:money|entries:Entries:num|company_name:Company",
                  "id", crumb=(50800, "Financial reports"), icon="fa-percent")
    PUR.list_page(50810, "Budget against actual", "Budgets with reservations, commitments and actual consumption recorded by Purchase and Finance.",
                  "select x.*, (select account_code || ' ' || account_name from AFD_ACCOUNT_REFS a where a.account_ref_id = x.account_ref_id) account_label, "
                  "(select cost_center_name from AFD_COST_CENTERS c where c.cost_center_id = x.cost_center_id) cost_center, "
                  f"{CO} from AFD_FIN_BUDGET_V x",
                  "budget_id::hidden|budget_code:Budget|fy_code:Year|account_label:Account|cost_center:Cost centre|currency_code:Currency|"
                  "budget_amount:Budget:money|reserved_amount:Reserved:money|committed_amount:Committed:money|actual_amount:Actual:money|"
                  "available_amount:Available:money|actual_pct:Used %:num|control_mode:Control:status|status:Status:status|company_name:Company",
                  "budget_id", crumb=(50800, "Financial reports"), icon="fa-pie-chart")
    PUR.list_page(50811, "Day book", "Posted journals in date order.",
                  f"select x.*, {CO} from AFD_FIN_JOURNALS_V x where x.doc_status in ('POSTED','REVERSED')",
                  "journal_id::hidden|journal_date:Date:date|journal_no:Number|journal_type:Type:status|description:Description|"
                  "total_debit_base:Amount:money|source_module:Source|source_doc_no:Source document|posted_by:Posted by|doc_status:Status:status|company_name:Company",
                  "journal_id", open_page=50101, open_item="P50101_JOURNAL_ID", crumb=(50800, "Financial reports"), icon="fa-calendar", sort="journal_id")
    P = "P50812"
    co = f"{P}_COMPANY_ID"
    page(50812, "Party ledger", [
        head("Party ledger", "Every receivable or payable entry of one customer or supplier with the running balance.", (50800, "Financial reports"), "fa-user"),
        *filter_region(P, [("COMPANY_ID", "Company", "select", True, sel(MY_COMPANIES)),
                           ("PARTY_TYPE", "Party type", "select", True, static_sel([("Customer", "CUSTOMER"), ("Supplier", "SUPPLIER")])),
                           ("PARTY_ID", "Party", "select", True, sel(PARTY_LOV.replace("{co}", co).replace("{pt}", f"{P}_PARTY_TYPE"), cascade=f"{co},{P}_PARTY_TYPE"))]),
        A.process_code("defaults", "Defaults", 5, company_default(co) + f"\nif :{P}_PARTY_TYPE is null then :{P}_PARTY_TYPE := 'CUSTOMER'; end if;", point="beforeHeader"),
        PUR.ir("entries", "Entries", 20,
               "select x.line_id, x.journal_date, x.journal_no, x.account_code || ' ' || x.account_name account_label, x.journal_description, "
               "x.debit_base, x.credit_base, sum(x.net_base) over (order by x.journal_date, x.journal_id, x.line_id) running_balance, x.currency_code, x.debit, x.credit, "
               "'<a href=\"' || apex_escape.html_attribute(AFD_FIN_UI.doc_url('JOURNAL', x.journal_id)) || '\">' || apex_escape.html(x.journal_no) || '</a>' journal_link "
               f"from AFD_FIN_LEDGER_V x join AFD_ACCOUNT_REFS a on a.account_ref_id = x.account_ref_id where x.company_id = :{co} and x.party_type = :{P}_PARTY_TYPE "
               f"and x.party_id = :{P}_PARTY_ID and a.control_type in ('AR','AP','ADVANCE')",
               "line_id::hidden|journal_date:Date:date|journal_link:Journal:html|account_label:Account|journal_description:Description|debit_base:Debit:money|"
               "credit_base:Credit:money|running_balance:Balance:money|currency_code:Currency|debit:Debit (currency):money|credit:Credit (currency):money|journal_no:Journal number",
               "line_id", pid=50812),
        A.branch_page("again", "Show", 10, 50812),
    ])
    PUR.list_page(50813, "Finance history", "Every status change and action on Finance documents.",
                  f"select x.*, {CO} from AFD_FIN_HISTORY_V x",
                  "history_id::hidden|performed_at:When|doc_type:Document type|doc_no:Number|action:Action:status|from_status:From:status|"
                  "to_status:To:status|remarks:Remarks|performed_by:By|company_name:Company",
                  "history_id", crumb=(50800, "Financial reports"), icon="fa-history", sort="history_id")
