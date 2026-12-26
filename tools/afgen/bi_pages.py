"""Business Intelligence pages 60000-60999 of Application 165858 (ERP-DEV-2.0, phase G).

Executive dashboard, one analytics page per module, the Configuration overview and the metric definitions. Every
figure comes from the read-only AFD_BI package (src/database/analytics); the metrics are defined in
docs/analytics/METRIC_DEFINITIONS.md. Charts are native APEX chart regions; each chart's series and the table view
under it run the same dataset SQL (AFD_BI.dataset_sql), so a chart never disagrees with its table.

Chart colours follow the validated categorical slots of the design system (--af-viz-1, --af-viz-2 in
aferp-modules.css, with separate light and dark steps); they are read when the chart is initialised.
"""
from apxw import c, g
import finance_pages as FIN
import sales_pages as SAL

A = X = None
PAGES = []
NAV = []

COMPANIES = ("select legal_name || ' (' || company_code || ')' d, company_id r from AFD_BI_COMPANIES_V "
             "where {flag} = 'Y' order by 1")

# Reads the validated series colours from the page's CSS custom properties (light or dark theme), keeps bars thin and
# switches the chart animation off for users who ask for reduced motion.
CHART_INIT = """function(options) {
  var s = getComputedStyle(document.documentElement), colors = [];
  ['--af-viz-1', '--af-viz-2'].forEach(function (v) { var x = s.getPropertyValue(v).trim(); if (x) { colors.push(x); } });
  options.styleDefaults = options.styleDefaults || {};
  if (colors.length) { options.styleDefaults.colors = colors; }
  options.styleDefaults.barGapRatio = 0.45;
  options.styleDefaults.maxBarWidth = 28;
  if (window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches) {
    options.animationOnDisplay = 'none';
    options.animationOnDataChange = 'none';
  }
  return options;
}"""


def esc(s):
    return A.esc_html(s)


def head(title, desc, crumb=True, icon="fa-bar-chart"):
    crumbs = ('<nav class="af-crumbs" aria-label="Breadcrumb"><a href="f?p=&APP_ID.:60000:&SESSION.">Analytics</a></nav>'
              if crumb else "")
    return A.region_static("head", "Header", 5,
        f'<div class="af-page-head"><div class="af-page-head__icon"><span class="fa {icon}" aria-hidden="true"></span></div>'
        f'<div class="af-page-head__text">{crumbs}<h1>{esc(title)}</h1><p>{esc(desc)}</p></div></div>',
        css="af-head-region")


def page(pid, title, members):
    assert 60000 <= pid <= 60999, pid
    p = A.app_page(pid, title, f"BI-{pid}", title, "AUTHENTICATED", group="workspace", members=[])
    p.add(*[m for m in members if m is not None])
    A.write_page(p)
    PAGES.append((pid, title))
    return p


def company_filter(P, flag):
    init = (f"if :{P}_COMPANY_ID is null then select min(company_id) into :{P}_COMPANY_ID from AFD_BI_COMPANIES_V "
            f"where {flag} = 'Y'; end if;")
    return [*FIN.filter_region(P, [("COMPANY_ID", "Company", "select", True, SAL.sel(COMPANIES.format(flag=flag)))]),
            A.process_code("defaults", "Defaults", 5, init, point="beforeHeader"),
            A.branch_page("again", "Show", 10, int(P[1:]))]


def kpis(P, seq, modules):
    return A.region_plsql("kpis", "Key figures", seq, f"return AFD_BI.kpis_html(:{P}_COMPANY_ID, '{modules}');",
                          template="@/standard", css="af-bi-kpis")


def chart(ident, title, seq, P, series, horizontal=False, condition=None, height=300, y_title=None):
    """series: [(name, dataset)]; one series has no legend (its title names it)."""
    r = c("region", ident, name=title, type="chart")
    r.add(g("layout", sequence=seq, slot="body"),
          g("appearance", template="@/standard", templateOptions="#DEFAULT#", cssClasses="af-bi-chart"),
          g("advanced", htmlDomId=ident),
          g("chart", type="bar"),
          g("chartLayout", height=height),
          g("chartAppearance", orientation="horizontal") if horizontal else None,
          g("legend", show=len(series) > 1, position="top" if len(series) > 1 else None),
          # The datasets already return the same labels in order (all 12 months); gap filling would re-sort them as text.
          g("multiSeriesChartData", fillGapsInChartData=False) if len(series) > 1 else None,
          g("componentAdvanced", initJavaScriptFunction=A.js(CHART_INIT)),
          g("serverSideCondition", type="expression", language="plsql", plsqlExpression=condition) if condition else None)
    for i, (name, dataset) in enumerate(series):
        r.add(c("series", f"s{i + 1}", name=name).add(
            g("execution", sequence=10 * (i + 1)),
            g("source", type="functionBody", language="plsql",
              plsqlFunctionBody=A.plsql(f"return AFD_BI.dataset_sql('{dataset}', '{P}_COMPANY_ID');"),
              pageItemsToSubmit=f"{P}_COMPANY_ID"),
            g("columnMapping", label="LABEL", value="VALUE")))
    r.add(c("axis", "x", name="x").add(g("majorTicks", show="auto")),
          c("axis", "y", name="y", title=y_title).add(g("value", format="decimal", decimalPlaces=0, formatScaling="auto"),
                                                    g("majorTicks", show="auto")))
    return r


def table(ident, title, seq, P, datasets, headers, label_header, condition=None):
    """Table view of a chart (the accessible reading of the same data)."""
    r = A.region_plsql(ident, title, seq,
                       f"return AFD_BI.table_html('{datasets}', '{headers}', :{P}_COMPANY_ID, '{label_header}');",
                       template="@/standard", css="af-bi-table-region")
    r.add(g("advanced", htmlDomId=ident))
    if condition:
        r.add(g("serverSideCondition", type="expression", language="plsql", plsqlExpression=condition))
    return r


def see(module, P):
    return f"AFD_BI.can_see('{module}', :{P}_COMPANY_ID) = 'Y'"


def fin_active(P):
    return f"AFD_BI.finance_active(:{P}_COMPANY_ID) = 'Y'"


CARDS = [(60100, "Sales analytics", "Invoiced per month, top customers, open orders.", "fa-line-chart"),
         (60200, "Purchase analytics", "Ordered per month, top suppliers, approvals and exceptions.", "fa-shopping-cart"),
         (60300, "Inventory analytics", "Stock value by warehouse and by category.", "fa-cubes"),
         (60400, "Finance analytics", "Income and expenses per month from the ledger.", "fa-university"),
         (60500, "Configuration overview", "Master data recorded for each company.", "fa-cogs"),
         (60900, "Metric definitions", "How every figure is calculated.", "fa-info-circle")]


def executive():
    P = "P60000"
    page(60000, "Executive dashboard", [
        head("Executive dashboard", "Key figures of every module you can see in the company, in its base currency. "
             "Point at a figure to read its definition; select it to open the module analytics.", crumb=False, icon="fa-tachometer"),
        *company_filter(P, "'Y'"),
        kpis(P, 20, "SALES,PURCHASE,INVENTORY,FINANCE"),
        chart("sales", "Invoiced per month (last 12 months)", 30, P, [("Invoiced", "SALES_MONTHLY")], condition=see("SALES", P)),
        chart("finance", "Income and expenses per month (last 12 months)", 40, P,
              [("Income", "FIN_INCOME"), ("Expenses", "FIN_EXPENSE")], condition=fin_active(P)),
        table("finance_table", "Income and expenses: table", 45, P, "FIN_INCOME,FIN_EXPENSE", "Income,Expenses", "Month",
              condition=fin_active(P)),
        A.region_static("cards", "Analytics", 50, SAL.cards(CARDS)),
    ])
    NAV.append(("bi-home", "Executive dashboard", 10, 60000, "analytics", "fa-tachometer"))


def module_page(pid, title, desc, icon, module, flag, charts):
    P = f"P{pid}"
    members = [head(title, desc, icon=icon), *company_filter(P, flag), kpis(P, 20, module)]
    seq = 30
    for ident, ctitle, sets, heads, label, horizontal in charts:
        names = [(h, s) for h, s in zip(heads.split(","), sets.split(","))]
        cond = fin_active(P) if module == "FINANCE" else see(module, P)
        members.append(chart(ident, ctitle, seq, P, names, horizontal=horizontal, condition=cond))
        members.append(table(f"{ident}_table", f"{ctitle}: table", seq + 5, P, sets, heads, label, condition=cond))
        seq += 10
    page(pid, title, members)


def modules():
    module_page(60100, "Sales analytics", "Posted sales invoices and open orders.", "fa-line-chart", "SALES", "sales_flag", [
        ("monthly", "Invoiced per month (last 12 months)", "SALES_MONTHLY", "Invoiced", "Month", False),
        ("customers", "Top customers (last 12 months)", "TOP_CUSTOMERS", "Invoiced", "Customer", True)])
    module_page(60200, "Purchase analytics", "Approved and issued purchase orders.", "fa-shopping-cart", "PURCHASE", "purchase_flag", [
        ("monthly", "Ordered per month (last 12 months)", "PURCHASE_MONTHLY", "Ordered", "Month", False),
        ("suppliers", "Top suppliers (last 12 months)", "TOP_SUPPLIERS", "Ordered", "Supplier", True)])
    module_page(60300, "Inventory analytics", "Stock on hand and in transit at the Inventory costing.", "fa-cubes", "INVENTORY",
                "inventory_flag", [
        ("warehouses", "Stock value by warehouse", "STOCK_BY_WAREHOUSE", "Stock value", "Warehouse", True),
        ("categories", "Stock value by category", "STOCK_BY_CATEGORY", "Stock value", "Category", True)])
    module_page(60400, "Finance analytics", "Income and expenses from posted journals; closing journals excluded.", "fa-university",
                "FINANCE", "finance_flag", [
        ("monthly", "Income and expenses per month (last 12 months)", "FIN_INCOME,FIN_EXPENSE", "Income,Expenses", "Month", False)])
    P = "P60500"
    page(60500, "Configuration overview", [
        head("Configuration overview", "Master data recorded for the company.", icon="fa-cogs"),
        *company_filter(P, "'Y'"),
        A.region_plsql("overview", "Master data", 20, f"return AFD_BI.overview_html(:{P}_COMPANY_ID);", template="@/standard")])
    page(60900, "Metric definitions", [
        head("Metric definitions", "How every figure on the dashboards is calculated. Amounts are in the company's base currency.",
             icon="fa-info-circle"),
        A.region_plsql("catalog", "Metrics", 10, "return AFD_BI.catalog_html;", template="@/standard")])
    for ident, label, seq, pid in [("bi-sales", "Sales analytics", 20, 60100), ("bi-purchase", "Purchase analytics", 30, 60200),
                                   ("bi-inventory", "Inventory analytics", 40, 60300), ("bi-finance", "Finance analytics", 50, 60400),
                                   ("bi-config", "Configuration overview", 60, 60500), ("bi-metrics", "Metric definitions", 90, 60900)]:
        NAV.append((ident, label, seq, pid, "analytics", None))


def build(app_A, app_X):
    global A, X
    A, X = app_A, app_X
    PAGES.clear()
    NAV.clear()
    executive()
    modules()
    return list(PAGES), list(NAV)
