"""Inventory & Warehouse Management pages (40000-40999) for the integrated development application.

Native APEX components only, built with the same helpers as the Purchase pages (interactive reports with CSV/Excel
download, native form regions, modal dialogs and page processes that call the AFD_INV* packages). Every rule, access
check and stock change is enforced in the database: pages only hide actions that cannot apply, and the guard
triggers refuse anything posted around the Inventory APIs.

Masters are the shared ones (AFD_ITEMS, AFD_WAREHOUSES, AFD_STORAGE_LOCATIONS): the Inventory forms edit the same
rows as Purchase setup, with the Inventory fields added by the Inventory extension script. No master is duplicated.
"""
import contextlib, pathlib, re
from apxw import c, g
import purchase_pages as PUR

A = X = None
ROOT = pathlib.Path(__file__).resolve().parents[2]
INV_DDL_DIR = ROOT / "src" / "database" / "inventory" / "ddl"
PAGES = []
NAV = []
LAST = {}

MINE = "company_id in (select company_id from AFD_INV_MY_COMPANIES_V)"
CO = "(select company_name from AFD_INV_MY_COMPANIES_V m where m.company_id = x.company_id) company_name"
MY_COMPANIES = "select company_name || ' (' || company_code || ')' d, company_id r from AFD_INV_MY_COMPANIES_V order by 1"
ADMIN_COMPANIES = ("select company_name || ' (' || company_code || ')' d, company_id r from AFD_INV_MY_COMPANIES_V "
                   "where is_admin = 'Y' order by 1")

DOC_TYPES = [("OPENING_STOCK", "Opening stock"), ("MATERIAL_RECEIPT", "Material receipt"), ("MATERIAL_ISSUE", "Material issue"),
             ("MATERIAL_RETURN", "Material return"), ("STOCK_TRANSFER", "Stock transfer"), ("INTERNAL_MOVE", "Internal move"),
             ("STOCK_ADJUSTMENT", "Stock adjustment"), ("STOCK_WRITE_OFF", "Stock write-off"), ("DAMAGE_MOVEMENT", "Damage movement"),
             ("EXPIRY_MOVEMENT", "Expiry movement"), ("STOCK_RECLASSIFICATION", "Reclassification / batch split"),
             ("SUPPLIER_RETURN", "Supplier return"), ("COST_ADJUSTMENT", "Cost adjustment")]
STATUSES = ["AVAILABLE", "QUARANTINE", "REJECTED", "DAMAGED", "BLOCKED", "EXPIRED"]
INBOUND = ("OPENING_STOCK", "MATERIAL_RECEIPT", "MATERIAL_RETURN", "INV_GOODS_RECEIPT", "STOCK_ADJUSTMENT", "COUNT_ADJUSTMENT")
OUTBOUND = ("MATERIAL_ISSUE", "STOCK_TRANSFER", "STOCK_WRITE_OFF", "SUPPLIER_RETURN", "STOCK_ADJUSTMENT", "INTERNAL_MOVE",
            "DAMAGE_MOVEMENT", "EXPIRY_MOVEMENT", "STOCK_RECLASSIFICATION", "QUALITY_RELEASE", "COST_ADJUSTMENT")


def esc(s):
    return A.esc_html(s)


def in_list(item, values):
    return f":{item} in (" + ",".join(f"'{v}'" for v in values) + ")"


# ----------------------------------------------------------------------------------------- DDL model
def parse_inventory_ddl():
    """Inventory tables plus the Inventory columns added to the shared masters (merged into the Purchase model)."""
    old = PUR.DDL_DIR
    try:
        PUR.DDL_DIR = INV_DDL_DIR
        tables = PUR.parse_ddl()
    finally:
        PUR.DDL_DIR = old
    ext = (INV_DDL_DIR / "10_master_extensions.sql").read_text()
    for m in re.finditer(r"(?m)^alter table (\w+) add (\w+) (number|varchar2|char|date)(\(([^)]*)\))?(.*)$", ext):
        t, col, typ = m.group(1).upper(), m.group(2).lower(), m.group(3).lower()
        if col == "constraint":
            continue
        length = int(m.group(5).split()[0]) if m.group(5) and typ in ("varchar2", "char") else None
        tables.setdefault(t, {})[col] = dict(type=typ, len=length, notnull="not null" in m.group(6).lower(),
                                             default="default" in m.group(6).lower(), virtual=False, identity=False, values=None)
    for m in re.finditer(r"(?m)^alter table (\w+) add constraint \w+ check \((\w+) in \(([^)]*)\)\)\s*$", ext):
        t, col = m.group(1).upper(), m.group(2).lower()
        if col in tables.get(t, {}):
            tables[t][col]["values"] = re.findall(r"'([^']*)'", m.group(3))
    # Combined Y/N checks are not parsed column by column: one-character flags are Yes/No switches.
    for cols in tables.values():
        for name, info in cols.items():
            if info["type"] == "varchar2" and info["len"] == 1 and not info["values"]:
                info["values"] = ["Y", "N"]
    return tables


INV_DDL = parse_inventory_ddl()

INV_LOVS = {
    "company_id": (MY_COMPANIES, False),
    "warehouse_id": ("select warehouse_label d, warehouse_id r from AFD_INV_MY_WAREHOUSES_V where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "location_id": ("select location_label d, location_id r from AFD_INV_LOCATIONS_V where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "item_id": ("select item_label d, item_id r from AFD_INV_ITEMS_V where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "brand_id": ("select brand_name || ' (' || brand_code || ')' d, brand_id r from AFD_INV_BRANDS where company_id = :{co} and status = 'ACTIVE' order by 1", True),
    "product_group_id": ("select group_name || ' (' || group_code || ')' d, product_group_id r from AFD_INV_PRODUCT_GROUPS where company_id = :{co} and status = 'ACTIVE' order by 1", True),
}
INV_ALIASES = {"to_warehouse_id": "warehouse_id", "default_warehouse_id": "warehouse_id", "source_warehouse_id": "warehouse_id",
               "parent_location_id": "location_id", "from_location_id": "location_id", "to_location_id": "location_id",
               "sales_unit_id": "unit_id", "variant_of_item_id": "item_id"}


# ----------------------------------------------------------------------------------------- page shells
def head(title, desc, crumb=None, icon="fa-cubes"):
    crumbs = '<nav class="af-crumbs" aria-label="Breadcrumb"><a href="f?p=&APP_ID.:40000:&SESSION.">Inventory</a>'
    if crumb:
        crumbs += f'<span aria-hidden="true"> / </span><a href="f?p=&APP_ID.:{crumb[0]}:&SESSION.">{esc(crumb[1])}</a>'
    crumbs += '</nav>'
    return A.region_static("head", "Header", 5,
        f'<div class="af-page-head"><div class="af-page-head__icon"><span class="fa {icon}" aria-hidden="true"></span></div>'
        f'<div class="af-page-head__text">{crumbs}<h1>{esc(title)}</h1><p>{esc(desc)}</p></div></div>',
        css="af-head-region")


# No page-level stylesheet link: Inventory pages use the module stylesheet that the application-level
# CSS File URLs load (APP_CSS_URL, the root-level static file aferp-modules.css, as on the hosted
# application). A page-level link to css/aferp-modules would fail where only the root-level file exists.
APP_CSS_URL = "#APP_FILES#aferp-modules#MIN#.css"


def page(pid, title, members, modal=False, width="840", template=None, onload=None):
    assert 40000 <= pid <= 49999, pid
    p = A.app_page(pid, title, f"INV-{pid}", title, "AUTHENTICATED", group="workspace", members=[], modal=modal,
                   template=template, dialog_width=width, onload=onload)
    p.add(*[m for m in members if m is not None])
    A.write_page(p)
    PAGES.append((pid, title))
    LAST[pid] = p
    return p


def guarded(code, success=None):
    return ("begin\n  savepoint af_action;\n" + "\n".join("  " + x for x in code.strip().splitlines())
            + "\nexception when others then\n  rollback to af_action;\n  AFD_INV_UI.handle_error(sqlcode, sqlerrm);\nend;")


@contextlib.contextmanager
def inventory_helpers():
    """Use the Purchase page helpers with the Inventory header, alias, error handler, lookups and table model."""
    saved = {k: getattr(PUR, k) for k in ("head", "page", "guarded", "DDL", "LOVS", "ALIASES", "MY_COMPANIES")}
    ddl = dict(PUR.DDL)
    for t, cols in INV_DDL.items():
        ddl[t] = dict(ddl.get(t, {}), **cols)
    try:
        PUR.head, PUR.page, PUR.guarded = head, page, guarded
        PUR.DDL = ddl
        PUR.LOVS = dict(PUR.LOVS, **INV_LOVS)
        PUR.ALIASES = dict(PUR.ALIASES, **INV_ALIASES)
        PUR.MY_COMPANIES = MY_COMPANIES
        yield
    finally:
        for k, v in saved.items():
            setattr(PUR, k, v)


def nav(ident, label, seq, page_id, parent="inventory", icon=None):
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


def company_default(item):
    return f"if :{item} is null then select min(company_id) into :{item} from AFD_INV_MY_COMPANIES_V; end if;"


def request_key(P, region):
    """Hidden per-render request key: a double submit of the same rendering is refused by the database."""
    return [PUR.plain_hidden(f"{P}_REQUEST_KEY", 92, region, protect=False),
            A.process_code("request-key", "Request key", 3, f":{P}_REQUEST_KEY := rawtohex(sys_guid());", point="beforeHeader")]


def print_button(ident, seq, region, doc_type_expr, id_item, cond=None, label="Print"):
    return PUR.link_button(ident, label, seq, region, 40950, items={"P40950_DOC_TYPE": doc_type_expr, "P40950_DOC_ID": f"&{id_item}."},
                           icon="fa-print", condition=A.cond_expr(cond or f":{id_item} is not null"))


def set_condition(p, idents, expr):
    """Add a server-side condition to page items of an already built page and rewrite it."""
    found = 0
    for m in p.members:
        if getattr(m, "kind", None) == "pageItem" and m.ident in idents:
            m.add(A.cond_expr(expr))
            found += 1
    assert found == len(idents), (idents, found)


# ========================================================================================= build
def build(app_A, app_X):
    global A, X
    A, X = app_A, app_X
    PAGES.clear()
    NAV.clear()
    LAST.clear()
    with inventory_helpers():
        workspace()
        setup()
        stock()
        documents()
        workbenches()
        reservations()
        counting()
        replenishment()
        integration()
        reports()
        print_page()
    ids = [p for p, _ in PAGES]
    assert len(ids) == len(set(ids)), "duplicate Inventory page"
    return PAGES, NAV


# ----------------------------------------------------------------------------------------- workspace
AREAS = [(40002, "Approval inbox", "Inventory documents waiting for your decision.", "fa-check-square-o"),
         (40004, "Pending work", "Drafts, approvals, postings and transfers to receive.", "fa-tasks"),
         (40001, "Scan and find", "Barcode, SKU, batch, serial, location or document number.", "fa-barcode"),
         (40200, "Stock availability", "On hand, reserved, free and expected by warehouse.", "fa-cubes"),
         (40300, "Stock documents", "Opening, receipts, issues, transfers, adjustments and more.", "fa-file-text-o"),
         (40400, "Receiving", "Purchase receipts in stock, quality release and putaway.", "fa-truck"),
         (40401, "Putaway", "Stock waiting in receiving areas.", "fa-sign-in"),
         (40402, "Picking", "Allocated reservations ready to pick.", "fa-hand-pointer-o"),
         (40403, "Transfers", "Dispatched, in transit and received transfers.", "fa-exchange"),
         (40404, "Dispatch preparation", "Approved transfers and picked reservations.", "fa-paper-plane-o"),
         (40405, "Material requests", "Issue requests from departments and projects.", "fa-inbox"),
         (40500, "Reservations", "Reserve, allocate, pick, issue and release stock.", "fa-bookmark"),
         (40204, "Batches and expiry", "Batch status, quarantine, recall and trace.", "fa-tags"),
         (40206, "Serial numbers", "Where each serial is, its history and warranty.", "fa-barcode"),
         (40600, "Stock counts", "Cycle, full, item and location counts with variances.", "fa-list-ol"),
         (40700, "Replenishment", "Reorder alerts, requisition and transfer suggestions.", "fa-refresh"),
         (40800, "Purchase integration", "Receipt events, retries and reconciliation.", "fa-plug"),
         (40900, "Reports and analytics", "Valuation, ageing, ABC, turnover, expiry and more.", "fa-bar-chart"),
         (40100, "Inventory setup", "Items, warehouses, locations, access and settings.", "fa-sliders")]


def workspace():
    page(40000, "Inventory", [
        head("Inventory", "Inventory and warehouse workspace. Stock changes only through posted documents; "
             "no financial postings are made here (Finance receives value events)."),
        A.region_plsql("kpis", "Overview", 10, "return AFD_INV_UI.dashboard_html;"),
        A.region_plsql("warehouses", "Warehouses", 15, "return '<h2 class=\"af-section-title\">Warehouses</h2>' || AFD_INV_UI.warehouse_cards_html;"),
        A.region_static("areas", "Inventory areas", 20, cards(AREAS)),
    ])
    nav("inventory-home", "Inventory home", 10, 40000)

    # Scan and find: barcode, SKU, batch, serial, location or document. Camera scanning uses the browser's own
    # BarcodeDetector where it exists; typing or a keyboard-wedge scanner always works.
    P = "P40001"
    scan_js = """(function(){
  var btn=document.getElementById('af-scan-camera'),box=document.getElementById('af-scan-video-box'),msg=document.getElementById('af-scan-state');
  if(!btn)return;
  if(!('BarcodeDetector' in window)||!navigator.mediaDevices||!navigator.mediaDevices.getUserMedia){
    btn.disabled=true;msg.textContent='Camera scanning is not supported by this browser. Type the code or use a scanner.';return;}
  btn.addEventListener('click',function(){
    var video=document.createElement('video');video.setAttribute('playsinline','');video.className='af-scan-video';
    box.innerHTML='';box.appendChild(video);msg.textContent='Point the camera at the barcode.';
    var det=new BarcodeDetector(),stream=null,done=false;
    navigator.mediaDevices.getUserMedia({video:{facingMode:'environment'}}).then(function(s){stream=s;video.srcObject=s;return video.play();})
    .then(function tick(){ if(done)return;
      det.detect(video).then(function(codes){
        if(codes.length){done=true;stream.getTracks().forEach(function(t){t.stop();});
          apex.item('P40001_CODE').setValue(codes[0].rawValue);msg.textContent='Found '+codes[0].rawValue;apex.submit('FIND');}
        else{requestAnimationFrame(tick);} }).catch(function(){requestAnimationFrame(tick);}); })
    .catch(function(){msg.textContent='The camera could not be opened. Type the code instead.';});
  });
})();"""
    result = """declare l_kind varchar2(30); l_label varchar2(400); l_url varchar2(4000);
begin
  if :P40001_RESULT is null then return '<p class="af-muted">Scan or type a code, then press Find.</p>'; end if;
  l_kind := json_value(:P40001_RESULT, '$.kind');
  if l_kind = 'NONE' then return '<div class="af-callout af-callout--warning"><div>Nothing in your companies and warehouses matches this code.</div></div>'; end if;
  l_label := json_value(:P40001_RESULT, '$.label'); l_url := json_value(:P40001_RESULT, '$.url');
  return '<div class="af-callout af-callout--info"><div><strong>' || apex_escape.html(initcap(l_kind)) || '</strong> '
      || apex_escape.html(l_label) || ' <a class="t-Button t-Button--hot af-touch" href="' || apex_escape.html_attribute(l_url) || '">Open</a></div></div>';
end;"""
    page(40001, "Scan and find", [
        head("Scan and find", "Scan with the camera or a barcode scanner, or type a code: item barcode, SKU, item code, batch, serial, "
             "location or document number. Nothing is changed by a scan.", None, "fa-barcode"),
        form_region("scan", "Code", 10),
        A.item(f"{P}_CODE", "textField", 10, "scan", "Code", **REQ,
               advanced={"customAttributes": 'autocomplete="off" inputmode="text" autofocus'}),
        PUR.plain_hidden(f"{P}_RESULT", 20, "scan", protect=False),
        A.button("find", "FIND", "Find", 10, "scan", slot="next", hot=True, icon="fa-search"),
        A.region_static("camera", "Camera", 15,
                        '<button type="button" class="t-Button af-touch" id="af-scan-camera"><span class="fa fa-camera" aria-hidden="true"></span> '
                        'Scan with camera</button><p id="af-scan-state" role="status" class="af-muted"></p><div id="af-scan-video-box"></div>'),
        A.process_code("do-find", "Find", 10, guarded(f":{P}_RESULT := AFD_INV_UI.scan_lookup(:{P}_CODE);"), when_button="find"),
        A.region_plsql("result", "Result", 20, result, template="@/standard"),
    ], onload=scan_js)
    nav("inventory-scan", "Scan and find", 12, 40001)

    PUR.list_page(40002, "Approval inbox", "Inventory documents waiting for approval in your companies. You can act only where the approval rules allow it.",
                  "select task_id, doc_label, doc_no, doc_date, warehouse_code, level_no, level_name, amount, currency_code, requested_by, created_at, "
                  "due_at, status, can_act, overdue, '<a href=\"' || apex_escape.html_attribute(AFD_INV_UI.doc_url(doc_type, doc_id)) || '\">Open document</a>' open_doc "
                  "from AFD_INV_APPROVAL_INBOX_V",
                  "task_id::hidden|doc_label:Document|doc_no:Number|doc_date:Date:date|warehouse_code:Warehouse|level_no:Level:num|level_name:Step|"
                  "amount:Value:money|currency_code:Currency|requested_by:Requested by|created_at:Requested|due_at:Due|status:Status:status|"
                  "can_act:You can act|overdue:Overdue|open_doc:Open:html",
                  "task_id", open_page=40003, open_item="P40003_TASK_ID", modal_open=True, icon="fa-check-square-o",
                  default=["doc_label", "doc_no", "warehouse_code", "level_name", "amount", "requested_by", "status", "can_act", "open_doc"])
    PUR.action_modal(40003, "Approval decision",
                     """declare l clob;
begin
  for t in (select * from AFD_INV_APPROVAL_INBOX_V where task_id = :P40003_TASK_ID) loop
    l := '<div class="af-doc-summary"><div><span>Document</span><strong>' || apex_escape.html(t.doc_label || ' ' || t.doc_no) || '</strong></div>'
      || '<div><span>Warehouse</span><strong>' || apex_escape.html(t.warehouse_code) || '</strong></div>'
      || '<div><span>Value</span><strong>' || apex_escape.html(AFD_INV_UI.money(t.amount, t.currency_code)) || '</strong></div>'
      || '<div><span>Step</span><strong>' || apex_escape.html('Level ' || t.level_no || ' - ' || t.level_name) || '</strong></div>'
      || '<div><span>Requested by</span><strong>' || apex_escape.html(t.requested_by) || '</strong></div></div>'
      || case when t.can_act = 'N' then '<div class="af-callout af-callout--warning"><div>You cannot act on this step '
              || '(segregation of duties, approval limit or the step is not current).</div></div>' end
      || '<p><a href="' || apex_escape.html_attribute(AFD_INV_UI.doc_url(t.doc_type, t.doc_id)) || '" target="_top">Open the document</a></p>';
  end loop;
  return l;
end;""",
                     ["TASK_ID", "REQUEST_KEY"],
                     [("COMMENTS", "Comments (required to reject)", "textarea", False, None)],
                     [("approve", "Approve", "AFD_INV_DOC.approval_decide(:P40003_TASK_ID, 'APPROVE', :P40003_COMMENTS, :P40003_REQUEST_KEY);",
                       "AFD_CORE.can_approve(:P40003_TASK_ID) = 'Y'", None, True),
                      ("reject", "Reject", "AFD_INV_DOC.approval_decide(:P40003_TASK_ID, 'REJECT', :P40003_COMMENTS, :P40003_REQUEST_KEY);",
                       "AFD_CORE.can_approve(:P40003_TASK_ID) = 'Y'", "Reject this document?", False)],
                     init=":P40003_REQUEST_KEY := 'INV-APPROVAL:' || :P40003_TASK_ID || ':' || rawtohex(sys_guid());")
    nav("inventory-inbox", "Approval inbox", 14, 40002)

    PUR.list_page(40004, "Pending work", "Documents that need a next step from someone: submit, approve, post or receive.",
                  "select doc_id, doc_label, doc_no, doc_date, doc_status, warehouse_code, to_warehouse_code, source_doc_no, total_value, "
                  "requested_by, initcap(replace(next_action, '_', ' ')) next_action, " + CO + " from AFD_INV_PENDING_V x",
                  "doc_id::hidden|doc_label:Document|doc_no:Number|doc_date:Date:date|doc_status:Status:status|warehouse_code:Warehouse|"
                  "to_warehouse_code:To warehouse|source_doc_no:Source|total_value:Value:money|requested_by:Requested by|next_action:Next step|"
                  "company_name:Company",
                  "doc_id", open_page=40301, open_item="P40301_DOC_ID", icon="fa-tasks", sort="doc_id")
    nav("inventory-pending", "Pending work", 16, 40004)

    page(40005, "Inventory notifications", [
        head("Notifications", "Inventory messages for you and for your capabilities. No email is sent in this edition.", None, "fa-bell"),
        PUR.ir("report", "Notifications", 10,
               "select notification_id, created_at, category, title, message, doc_type, is_read, "
               "case when doc_id is not null then '<a href=\"' || apex_escape.html_attribute(AFD_INV_UI.doc_url(doc_type, doc_id)) || '\">Open</a>' end open_doc, "
               + CO + " from AFD_INV_NOTIFICATIONS_V x",
               "notification_id::hidden|created_at:Created|category:Category:status|title:Title|message:Message|doc_type:Document type|is_read:Read|"
               "open_doc:Open:html|company_name:Company", "notification_id", pid=40005, sort="notification_id", no_data="No notifications."),
        A.button("mark-read", "MARK_READ", "Mark all as read", 10, "report", slot="rightOfInteractiveReportSearchBar", icon="fa-check", validate=False),
        A.process_code("do-mark", "Mark all as read", 10,
                       guarded("update AFD_NOTIFICATIONS set is_read = 'Y'\n where is_read = 'N' and notification_id in (select notification_id from AFD_INV_NOTIFICATIONS_V);"),
                       when_button="mark-read", success="Notifications marked as read.")])
    nav("inventory-notifications", "Notifications", 18, 40005)


# ----------------------------------------------------------------------------------------- setup
def master(list_pid, form_pid, title, table, pk, specs, sql, spec, desc, icon="fa-sliders", default=None, extra_form=(),
           note=None, delete=False, form_title=None):
    PUR.list_page(list_pid, title, desc, sql, spec, pk, open_page=form_pid, open_item=f"P{form_pid}_{pk.upper()}",
                  create_page=form_pid, create_label="Add", crumb=(40100, "Inventory setup"), icon=icon, default=default, modal_open=True)
    return PUR.modal_form(form_pid, form_title or title.rstrip("s"), table, pk, specs, note=note, extra=extra_form, delete=delete)


def setup():
    rows = [(40101, "Items", "SKU, class, tracking, units, levels and lead time.", "fa-cube"),
            (40103, "Brands", "Item brands.", "fa-certificate"),
            (40105, "Product groups", "Groups for reporting and planning.", "fa-object-group"),
            (40107, "Item barcodes", "Several barcodes per item and unit.", "fa-barcode"),
            (40109, "Warehouses", "Operating status, capacity and special areas.", "fa-building"),
            (40111, "Locations", "Zones, aisles, racks, shelves, bins and special areas.", "fa-th"),
            (40113, "Item locations", "Default putaway bins and bin limits.", "fa-map-marker"),
            (40115, "Warehouse users", "Who can view, operate or manage each warehouse.", "fa-user-circle"),
            (40117, "Inventory access", "Who can request, receive, inspect, approve and administer.", "fa-key"),
            (40119, "Inventory settings", "Costing, negative stock, approvals, expiry and integration.", "fa-cogs"),
            (40121, "AI assistant readiness", "Read-only Inventory tools. No AI service is connected.", "fa-magic"),
            (30129, "Unit conversions", "Shared with Purchase: unit factors per item.", "fa-exchange"),
            (30113, "Item categories", "Shared with Purchase: the category tree.", "fa-sitemap")]
    page(40100, "Inventory setup", [
        head("Inventory setup", "Inventory masters. Items, warehouses and locations are the shared masters also used by Purchase; "
             "companies, units and currencies are maintained in Configuration.", None, "fa-sliders"),
        A.region_static("cards", "Setup areas", 10, cards(rows))])
    st = "status:Status:status|company_name:Company"
    master(40101, 40102, "Items", "AFD_ITEMS", "item_id",
           ["company_id", "item_code", "item_name", ("sku", {"label": "SKU"}), "item_type", "stock_class", "category_id", "brand_id",
            "product_group_id", "base_unit_id", "purchase_unit_id", "sales_unit_id", "lot_controlled",
            ("serial_tracked", {"label": "Serial numbers"}), ("expiry_tracked", {"label": "Expiry dates"}), "shelf_life_days",
            "storage_requirement", "picking_rule", "min_stock_qty", "max_stock_qty", "reorder_level", "reorder_qty", "safety_stock_qty",
            "lead_time_days", "default_warehouse_id", "inspection_required", "variant_of_item_id", "variant_attributes", "status", "description"],
           "select x.item_id, x.item_code, x.item_name, x.sku, x.stock_class, x.category_name, x.brand_name, x.base_unit, x.batch_tracked, "
           "x.serial_tracked, x.expiry_tracked, x.reorder_level, x.safety_stock_qty, x.lead_time_days, x.barcodes, x.variant_of_code, x.status, "
           + CO + " from AFD_INV_ITEMS_V x",
           "item_id::hidden|item_code:Code|item_name:Name|sku:SKU|stock_class:Class|category_name:Category|brand_name:Brand|base_unit:Base unit|"
           "batch_tracked:Batches|serial_tracked:Serials|expiry_tracked:Expiry|reorder_level:Reorder level:num|safety_stock_qty:Safety stock:num|"
           "lead_time_days:Lead days:num|barcodes:Barcodes|variant_of_code:Variant of|" + st,
           "Items of each company with their Inventory settings. The same item master is used by Purchase. Tracking, base unit and "
           "item type are locked once the item has stock movements.", "fa-cube", form_title="Item",
           note="Lot controlled = batch tracked. Service and non-stock items never create stock.")
    master(40103, 40104, "Brands", "AFD_INV_BRANDS", "brand_id", ["company_id", "brand_code", "brand_name", "status"],
           "select x.brand_id, x.brand_code, x.brand_name, x.status, " + CO + " from AFD_INV_BRANDS x where x." + MINE,
           "brand_id::hidden|brand_code:Code|brand_name:Name|" + st, "Brands used on items.", "fa-certificate", form_title="Brand")
    master(40105, 40106, "Product groups", "AFD_INV_PRODUCT_GROUPS", "product_group_id", ["company_id", "group_code", "group_name", "status"],
           "select x.product_group_id, x.group_code, x.group_name, x.status, " + CO + " from AFD_INV_PRODUCT_GROUPS x where x." + MINE,
           "product_group_id::hidden|group_code:Code|group_name:Name|" + st, "Product groups for reporting and planning.", "fa-object-group",
           form_title="Product group")
    master(40107, 40108, "Item barcodes", "AFD_INV_ITEM_BARCODES", "barcode_id",
           ["company_id", "item_id", "barcode", "barcode_type", ("unit_id", {"label": "Unit (empty = base unit)"}), "is_primary", "status"],
           "select x.barcode_id, i.item_code, i.item_name, x.barcode, x.barcode_type, (select unit_code from AFD_CFG_UNITS u where u.unit_id = x.unit_id) unit_code, "
           "x.is_primary, x.status, " + CO + " from AFD_INV_ITEM_BARCODES x join AFD_ITEMS i on i.item_id = x.item_id where x." + MINE,
           "barcode_id::hidden|item_code:Item|item_name:Item name|barcode:Barcode|barcode_type:Type|unit_code:Unit|is_primary:Primary|" + st,
           "Barcodes scanned on receiving, picking and counting. A barcode belongs to one item per company.", "fa-barcode", form_title="Item barcode")
    wh = master(40109, 40110, "Warehouses", "AFD_WAREHOUSES", "warehouse_id",
                ["company_id", "warehouse_code", "warehouse_name", "warehouse_type", "branch_id", "operating_status", "capacity_qty",
                 "capacity_unit", "country_code", "city_name", "status"],
                "select x.warehouse_id, x.warehouse_code, x.warehouse_name, x.warehouse_type, x.operating_status, x.capacity_qty, x.capacity_unit, "
                "x.city_name, x.status, (select count(*) from AFD_STORAGE_LOCATIONS l where l.warehouse_id = x.warehouse_id) locations, " + CO +
                " from AFD_WAREHOUSES x where x." + MINE,
                "warehouse_id::hidden|warehouse_code:Code|warehouse_name:Name|warehouse_type:Type|operating_status:Operating:status|"
                "capacity_qty:Capacity:num|capacity_unit:Capacity unit|city_name:City|locations:Locations:num|" + st,
                "Warehouses shared with Purchase. A warehouse that holds stock cannot be closed or deactivated.", "fa-building",
                form_title="Warehouse",
                note="Prepare special areas creates the receiving, dispatch, quarantine, rejected, damaged and transit areas the "
                     "stock engine uses; existing areas are kept.")
    wh.add(A.button("prepare", "PREPARE", "Prepare special areas", 25, "buttons", slot="next", validate=False,
                    condition=A.cond_expr(":P40110_WAREHOUSE_ID is not null")),
           A.process_code("do-prepare", "Prepare special areas", 5,
                          guarded("AFD_INV.prepare_warehouse(:P40110_WAREHOUSE_ID);"), when_button="prepare",
                          success="Special areas are ready."),
           c("process", "close-prepare", name="Close after prepare", type="closeDialog").add(
               g("settings", showSuccessMessages=True), g("execution", sequence=60),
               g("advanced", executionMappingIdentifier=A.exec_id(40110, "close-prepare")),
               g("serverSideCondition", whenButtonPressed="@prepare")))
    A.write_page(wh)
    master(40111, 40112, "Locations", "AFD_STORAGE_LOCATIONS", "location_id",
           ["company_id", "warehouse_id", "location_code", "location_name", "location_kind", "location_role", "parent_location_id",
            "stock_allowed", "allowed_storage", "capacity_qty", "pick_sequence", "status"],
           "select location_id, warehouse_code, location_code, location_name, location_kind, location_role, parent_code, stock_allowed, "
           "allowed_storage, capacity_qty, qty_on_hand, occupancy_pct, pick_sequence, status, " + CO + " from AFD_INV_LOCATIONS_V x",
           "location_id::hidden|warehouse_code:Warehouse|location_code:Code|location_name:Name|location_kind:Kind|location_role:Role:status|"
           "parent_code:Parent|stock_allowed:Holds stock|allowed_storage:Storage|capacity_qty:Capacity:num|qty_on_hand:On hand:num|"
           "occupancy_pct:Used %:num|pick_sequence:Pick order:num|" + st,
           "Warehouse structure: zones, aisles, racks, shelves and bins, plus special areas by role. A location that holds stock "
           "cannot be deactivated.", "fa-th", form_title="Location", default=None)
    master(40113, 40114, "Item locations", "AFD_INV_ITEM_LOCATIONS", "item_location_id",
           ["company_id", "item_id", "warehouse_id", "location_id", ("is_default", {"label": "Default putaway location"}), "min_qty", "max_qty"],
           "select x.item_location_id, i.item_code, i.item_name, w.warehouse_code, l.location_code, x.is_default, x.min_qty, x.max_qty, " + CO +
           " from AFD_INV_ITEM_LOCATIONS x join AFD_ITEMS i on i.item_id = x.item_id join AFD_WAREHOUSES w on w.warehouse_id = x.warehouse_id "
           "join AFD_STORAGE_LOCATIONS l on l.location_id = x.location_id where x." + MINE,
           "item_location_id::hidden|item_code:Item|item_name:Item name|warehouse_code:Warehouse|location_code:Location|is_default:Default|"
           "min_qty:Bin minimum:num|max_qty:Bin maximum:num|company_name:Company",
           "Default putaway locations and bin limits per item and warehouse.", "fa-map-marker", form_title="Item location", delete=True)
    master(40115, 40116, "Warehouse users", "AFD_INV_WAREHOUSE_USERS", "wh_user_id",
           ["company_id", "warehouse_id", ("user_name", {"label": "User name (as used to sign in)"}), "access_level", "status"],
           "select x.wh_user_id, w.warehouse_code, w.warehouse_name, x.user_name, x.access_level, x.status, " + CO +
           " from AFD_INV_WAREHOUSE_USERS x join AFD_WAREHOUSES w on w.warehouse_id = x.warehouse_id where x." + MINE,
           "wh_user_id::hidden|warehouse_code:Warehouse|warehouse_name:Warehouse name|user_name:User|access_level:Access:status|" + st,
           "When the company restricts warehouse access (Inventory settings), users see and operate only the warehouses listed here.",
           "fa-user-circle", form_title="Warehouse user",
           extra_form=[A.process_code("normalize", "Normalize user name", 5, ":P40116_USER_NAME := upper(trim(:P40116_USER_NAME));")])
    master(40117, 40118, "Inventory access", "AFD_SEC_USER_ACCESS", "access_id",
           [("company_id", {"lov": (ADMIN_COMPANIES, False)}), ("user_name", {"label": "User name (as used to sign in)"}),
            ("capability", {"kind": "static"}), ("role_id", {"label": "Approval role"}), "status",
            ("module_code", {"kind": "hidden"})],
           "select x.access_id, x.user_name, x.capability, (select role_name from AFD_SAAS_ROLES r where r.role_id = x.role_id) role_name, "
           "x.status, " + CO + " from AFD_SEC_USER_ACCESS x where x.module_code = 'INVENTORY' and x." + MINE,
           "access_id::hidden|user_name:User|capability:Capability:status|role_name:Approval role|" + st,
           "Inventory capabilities per user and company: Viewer, Requester (material requests), Receiver (warehouse operator), Inspector "
           "(quality release), Approver and Administrator. Only an Inventory administrator of the company can change them.", "fa-key",
           form_title="Inventory access",
           extra_form=[A.process_code("normalize", "Normalize user name", 5, ":P40118_USER_NAME := upper(trim(:P40118_USER_NAME));\n"
                                      ":P40118_MODULE_CODE := 'INVENTORY';"),
                       A.process_code("module", "Inventory module", 25, ":P40118_MODULE_CODE := 'INVENTORY';", point="beforeHeader")],
           note="Purchase-only capabilities (buyer, invoice clerk, supplier and contract manager) have no effect in Inventory.")
    acc = LAST[40118]
    for m in acc.members:
        if getattr(m, "kind", None) == "pageItem" and m.ident == "P40118_CAPABILITY":
            m.members = [x for x in m.members if getattr(x, "name", None) != "lov"]
            m.add(g("lov", type="staticValues",
                    staticValues="STATIC2:Viewer;VIEWER,Requester;REQUESTER,Receiver (warehouse operator);RECEIVER,Inspector;INSPECTOR,"
                                 "Approver;APPROVER,Administrator;ADMIN",
                    displayExtraValues=False, displayNullValue=True, nullDisplayValue="- Select -"))
    A.write_page(acc)
    PUR.list_page(40119, "Inventory settings", "Costing, negative stock, back-dating, approvals, expiry and Purchase integration for each company.",
                  "select x.company_id, (select company_name from AFD_INV_MY_COMPANIES_V m where m.company_id = x.company_id) company_name, "
                  "x.base_currency, x.costing_method, x.allow_negative_stock, x.backdate_days, x.purchase_integration, x.integration_start_at, "
                  "x.restrict_warehouse_access, x.count_mode, x.near_expiry_days, x.reservation_days, x.high_value_threshold, x.self_approval "
                  "from AFD_INV_SETTINGS x where x." + MINE,
                  "company_id::hidden|company_name:Company|base_currency:Valuation currency|costing_method:Costing:status|allow_negative_stock:Negative stock|"
                  "backdate_days:Back-dating days:num|purchase_integration:Purchase integration:status|integration_start_at:Integration start|"
                  "restrict_warehouse_access:Restricted warehouses|count_mode:Count mode|near_expiry_days:Near expiry days:num|"
                  "reservation_days:Reservation days:num|high_value_threshold:High value approval:money|self_approval:Self approval",
                  "company_id", open_page=40120, open_item="P40120_COMPANY_ID", modal_open=True, crumb=(40100, "Inventory setup"), icon="fa-cogs",
                  extra=[A.button("defaults", "DEFAULTS", "Create missing defaults", 20, "report", slot="rightOfInteractiveReportSearchBar",
                                  icon="fa-plus", validate=False),
                         A.process_code("do-defaults", "Create missing defaults", 10,
                                        guarded("for c in (select company_id from AFD_INV_MY_COMPANIES_V) loop\n  AFD_INV.ensure_settings(c.company_id);\nend loop;"),
                                        when_button="defaults", success="Settings checked for every company.")])
    PUR.modal_form(40120, "Inventory settings", "AFD_INV_SETTINGS", "company_id",
                   [("base_currency", {"kind": "display", "label": "Valuation currency"}), "costing_method",
                    ("allow_negative_stock", {"label": "Allow negative stock (not recommended)"}), "negative_policy_note",
                    ("backdate_days", {"label": "Back-dating allowed (days)"}), "purchase_integration",
                    ("restrict_warehouse_access", {"label": "Restrict users to their warehouses"}), "count_mode", "near_expiry_days",
                    ("reservation_days", {"label": "Reservation validity (days)"}), "approval_fallback",
                    ("high_value_threshold", {"label": "Documents above this value need approval"}),
                    ("appr_opening", {"label": "Approve opening stock"}), ("appr_issue", {"label": "Approve material issues"}),
                    ("appr_transfer", {"label": "Approve transfers"}), ("appr_adjustment", {"label": "Approve adjustments and reclassification"}),
                    ("appr_write_off", {"label": "Approve write-offs"}), ("appr_count_variance", {"label": "Approve count variances"}),
                    ("appr_reversal", {"label": "Approve reversals"}), "slow_moving_days", "non_moving_days",
                    ("self_approval", {"label": "Allow approving own documents (single-user evaluation only)"})],
                   can_create="1 = 0",
                   note="The costing method and valuation currency are fixed once stock has been posted. Purchase integration AUTO posts "
                        "Purchase receipts to stock when they are posted; MANUAL queues them for the Purchase integration page; OFF records "
                        "them as historical for later reconciliation.")
    ai_page()
    nav("inventory-setup", "Inventory setup", 90, 40100)


def ai_page():
    P = "P40121"
    catalog = ("declare l clob := '<table class=\"af-print-table\"><thead><tr><th>Tool</th><th>Description</th><th>Access</th>"
               "<th>Needs</th><th>Status</th></tr></thead><tbody>';\nbegin\n"
               "  for t in (select * from AFD_AI_TOOLS where module_code = 'INVENTORY' order by tool_code) loop\n"
               "    l := l || '<tr><td><strong>' || apex_escape.html(t.tool_name) || '</strong><br><code>' || apex_escape.html(t.tool_code) "
               "|| '</code></td><td>' || apex_escape.html(t.description) || '</td><td>' || apex_escape.html(initcap(t.access_mode)) "
               "|| '</td><td>' || apex_escape.html(initcap(replace(t.required_capability, '_', ' '))) || '</td><td>' "
               "|| AFD_INV_UI.status_badge(t.status) || '</td></tr>';\n"
               "  end loop;\n  return l || '</tbody></table>';\nend;")
    status = ("return '<div class=\"af-callout af-callout--info\"><div><strong>Assistant status: '"
              " || apex_escape.html(initcap(replace(AFD_AI.assistant_status, '_', ' '))) || '.</strong> '"
              " || apex_escape.html(AFD_AI.assistant_status_text) || ' Inventory tools only read stock data; an assistant can never "
              "post, adjust or reserve stock.</div></div>';")
    result = ("begin\n  if :P40121_RESULT is null then return '<p>Choose a tool and a company, then run a preview.</p>'; end if;\n"
              "  return '<pre class=\"af-json\">' || apex_escape.html(:P40121_RESULT) || '</pre>';\nend;")
    tool_lov = ("select tool_name || ' (' || tool_code || ')' d, tool_code r from AFD_AI_TOOLS where status = 'ENABLED' "
                "and access_mode = 'READ' and module_code = 'INVENTORY' order by tool_code")
    log_sql = ("select l.call_id, l.called_at, l.called_by, l.tool_code, l.channel, l.outcome, l.result_rows, l.duration_ms, l.message, "
               "(select company_name from AFD_INV_MY_COMPANIES_V m where m.company_id = l.company_id) company_name "
               "from AFD_AI_CALL_LOG l where l.tool_code in (select tool_code from AFD_AI_TOOLS where module_code = 'INVENTORY') "
               "and (l.company_id in (select company_id from AFD_INV_MY_COMPANIES_V) or (l.company_id is null and l.called_by = :APP_USER))")
    page(40121, "Inventory AI readiness", [
        head("AI assistant readiness", "Read-only Inventory tools an assistant could use later, with company and warehouse checks and a call "
             "log. No AI service is connected and nothing is sent outside the database.", (40100, "Inventory setup"), "fa-magic"),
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
                       ":P40121_RESULT := dbms_lob.substr(AFD_AI.invoke(:P40121_TOOL, to_number(:P40121_COMPANY), "
                       "nvl(:P40121_ARGS, '{}'), 'PREVIEW'), 30000, 1);", when_button="run"),
        A.region_plsql("result", "Result", 30, result, template="@/standard"),
        PUR.ir("log", "Call log", 40, log_sql,
               "call_id::hidden|called_at:Called:ts|called_by:User|tool_code:Tool|channel:Channel|outcome:Outcome:status|"
               "result_rows:Rows:num|duration_ms:Milliseconds:num|message:Message|company_name:Company",
               "call_id", sort="called_at", pid=40121)])


# ----------------------------------------------------------------------------------------- stock
def stock():
    P = "P40200"
    page(40200, "Stock availability", [
        head("Stock availability", "Quantities by item and warehouse. Free = available - reserved. Expected = open purchase order "
             "quantities and transfers on the way. Use Actions to filter, group, chart or download.", None, "fa-cubes"),
        form_region("filter", "Filter", 8),
        A.item(f"{P}_WAREHOUSE_ID", "selectList", 10, "filter", "Warehouse", **FLD,
               **sel("select warehouse_label d, warehouse_id r from AFD_INV_MY_WAREHOUSES_V order by 1", "All warehouses")),
        c("dynamicAction", "filter-change", name="Refresh on filter").add(
            g("execution", sequence=10), g("when", event="change", selectionType="items", items=f"{P}_WAREHOUSE_ID"),
            c("action", "refresh", g("affectedElements", selectionType="region", region="@report"),
              g("execution", sequence=10, fireOnInit=False), action="refresh")),
        PUR.ir("report", "Stock", 10,
               "select item_id, item_code, item_name, sku, warehouse_code, category_name, brand_name, stock_class, base_unit, on_hand_qty, "
               "available_qty, reserved_qty, free_qty, quarantine_qty, rejected_qty, damaged_qty, blocked_qty, expired_qty, in_transit_qty, "
               "expected_qty, avg_cost, stock_value, base_currency, stock_alert, last_receipt_at, last_issue_at, " + CO +
               " from AFD_INV_STOCK_V x where (:P40200_WAREHOUSE_ID is null or warehouse_id = :P40200_WAREHOUSE_ID)",
               "item_id::hidden|item_code:Item|item_name:Name|sku:SKU|warehouse_code:Warehouse|category_name:Category|brand_name:Brand|"
               "stock_class:Class|base_unit:Unit|on_hand_qty:On hand:num|available_qty:Available:num|reserved_qty:Reserved:num|free_qty:Free:num|"
               "quarantine_qty:Quarantine:num|rejected_qty:Rejected:num|damaged_qty:Damaged:num|blocked_qty:Blocked:num|expired_qty:Expired:num|"
               "in_transit_qty:In transit:num|expected_qty:Expected:num|avg_cost:Unit cost:num|stock_value:Value:money|base_currency:Currency|"
               "stock_alert:Alert:status|last_receipt_at:Last receipt|last_issue_at:Last issue|company_name:Company",
               "item_id", link=(40201, {"P40201_ITEM_ID": "\\#ITEM_ID#\\"}), pid=40200,
               default=["item_code", "item_name", "warehouse_code", "on_hand_qty", "reserved_qty", "free_qty", "quarantine_qty",
                        "in_transit_qty", "expected_qty", "stock_value", "stock_alert"])])
    for r in LAST[40200].members:
        if getattr(r, "ident", None) == "report":
            for m in r.members:
                if getattr(m, "name", None) == "source":
                    m.props["pageItemsToSubmit"] = f"{P}_WAREHOUSE_ID"
    A.write_page(LAST[40200])
    nav("inventory-stock", "Stock availability", 20, 40200)

    P = "P40201"
    page(40201, "Item availability", [
        head("Item availability", "One item across your warehouses: totals, stock by location and batch, recent movements and open reservations.",
             (40200, "Stock availability"), "fa-cube"),
        form_region("filter", "Item", 8),
        A.item(f"{P}_ITEM_ID", "selectList", 10, "filter", "Item", **FLD,
               **sel("select item_label || ' - ' || (select company_code from AFD_INV_MY_COMPANIES_V c where c.company_id = i.company_id) d, "
                     "item_id r from AFD_INV_ITEMS_V i where stock_class not in ('SERVICE','NON_STOCK') order by 1")),
        c("dynamicAction", "item-change", name="Show item").add(
            g("execution", sequence=10), g("when", event="change", selectionType="items", items=f"{P}_ITEM_ID"),
            c("action", "submit", action="submitPage", *[g("settings", requestButtonName="ITEM"), g("execution", sequence=10, fireOnInit=False)])),
        A.region_plsql("totals", "By warehouse", 10, "return AFD_INV_UI.availability_html(:P40201_ITEM_ID);", template="@/standard")
            .add(A.cond_expr(f":{P}_ITEM_ID is not null")),
        PUR.ir("balances", "By location and batch", 20,
               "select balance_id, warehouse_code, location_code, location_role, batch_no, expiry_date, expiry_state, batch_status, stock_status, "
               "qty_on_hand, allocated_qty, unallocated_qty, base_unit from AFD_INV_BALANCES_V where item_id = :P40201_ITEM_ID",
               "balance_id::hidden|warehouse_code:Warehouse|location_code:Location|location_role:Role|batch_no:Batch|expiry_date:Expiry:date|"
               "expiry_state:Expiry state:status|batch_status:Batch status:status|stock_status:Stock status:status|qty_on_hand:On hand:num|"
               "allocated_qty:Allocated:num|unallocated_qty:Unallocated:num|base_unit:Unit", "balance_id", pid=40201, export=True)
            .add(A.cond_expr(f":{P}_ITEM_ID is not null")),
        PUR.ir("moves", "Recent movements", 30,
               "select movement_id, posted_at, doc_no, doc_type, movement_type, warehouse_code, location_code, batch_no, stock_status, qty_in, "
               "qty_out, unit_cost, value_base, posted_by, doc_id from AFD_INV_LEDGER_V where item_id = :P40201_ITEM_ID",
               "movement_id::hidden|posted_at:Posted|doc_no:Document|doc_type:Document type|movement_type:Movement:status|warehouse_code:Warehouse|"
               "location_code:Location|batch_no:Batch|stock_status:Status:status|qty_in:In:num|qty_out:Out:num|unit_cost:Unit cost:num|"
               "value_base:Value:money|posted_by:By|doc_id::hidden",
               "movement_id", link=(40301, {"P40301_DOC_ID": "\\#DOC_ID#\\"}), sort="movement_id", pid=40201)
            .add(A.cond_expr(f":{P}_ITEM_ID is not null")),
        PUR.ir("res", "Open reservations", 40,
               "select reservation_id, reservation_no, warehouse_code, batch_no, reserved_qty, allocated_qty, open_qty, res_status, source_module, "
               "source_ref, expires_at from AFD_INV_RESERVATIONS_V where item_id = :P40201_ITEM_ID and res_status = 'ACTIVE'",
               "reservation_id::hidden|reservation_no:Reservation|warehouse_code:Warehouse|batch_no:Batch|reserved_qty:Reserved:num|"
               "allocated_qty:Allocated:num|open_qty:Open:num|res_status:Status:status|source_module:From|source_ref:Reference|expires_at:Expires",
               "reservation_id", link=(40502, {"P40502_RESERVATION_ID": "\\#RESERVATION_ID#\\"}), pid=40201, no_data="No open reservations.")
            .add(A.cond_expr(f":{P}_ITEM_ID is not null")),
    ])

    PUR.list_page(40202, "Stock by location", "Every stock position: warehouse, location, batch and stock status.",
                  "select balance_id, warehouse_code, location_code, location_role, item_code, item_name, batch_no, expiry_date, expiry_state, "
                  "batch_status, stock_status, qty_on_hand, allocated_qty, unallocated_qty, base_unit, updated_at, " + CO + " from AFD_INV_BALANCES_V x",
                  "balance_id::hidden|warehouse_code:Warehouse|location_code:Location|location_role:Role|item_code:Item|item_name:Item name|"
                  "batch_no:Batch|expiry_date:Expiry:date|expiry_state:Expiry state:status|batch_status:Batch status:status|stock_status:Stock status:status|"
                  "qty_on_hand:On hand:num|allocated_qty:Allocated:num|unallocated_qty:Unallocated:num|base_unit:Unit|updated_at:Updated|company_name:Company",
                  "balance_id", crumb=(40200, "Stock availability"), icon="fa-th")
    nav("inventory-positions", "Stock by location", 21, 40202, parent="inventory-stock")

    PUR.list_page(40203, "Stock ledger", "Every posted stock movement in base units with value. The ledger is append-only: corrections are "
                  "posted as reversals.",
                  "select movement_id, posting_date, posted_at, doc_type, doc_no, movement_type, warehouse_code, location_code, item_code, item_name, "
                  "batch_no, serial_numbers, stock_status, qty_in, qty_out, unit_code, doc_qty, unit_cost, value_base, currency_code, running_qty, "
                  "running_value, source_module, source_doc_type, posted_by, doc_id, " + CO + " from AFD_INV_LEDGER_V x",
                  "movement_id::hidden|posting_date:Date:date|posted_at:Posted|doc_type:Document type|doc_no:Document|movement_type:Movement:status|"
                  "warehouse_code:Warehouse|location_code:Location|item_code:Item|item_name:Item name|batch_no:Batch|serial_numbers:Serials|"
                  "stock_status:Status:status|qty_in:In:num|qty_out:Out:num|unit_code:Unit|doc_qty:Document quantity:num|unit_cost:Unit cost:num|"
                  "value_base:Value:money|currency_code:Currency|running_qty:Running quantity:num|running_value:Running value:money|"
                  "source_module:Source|source_doc_type:Source type|posted_by:By|doc_id::hidden|company_name:Company",
                  "movement_id", open_page=40301, open_item="P40301_DOC_ID", crumb=(40200, "Stock availability"), icon="fa-book", sort="movement_id",
                  default=["posting_date", "doc_no", "movement_type", "warehouse_code", "item_code", "batch_no", "qty_in", "qty_out",
                           "value_base", "running_qty"])
    # The ledger opens the document, not the movement.
    for r in LAST[40203].members:
        if getattr(r, "ident", None) == "report":
            for m in r.members:
                if getattr(m, "name", None) == "link":
                    m.props["target"] = {"page": 40301, "items": {"P40301_DOC_ID": "\\#DOC_ID#\\"}}
    A.write_page(LAST[40203])
    nav("inventory-ledger", "Stock ledger", 22, 40203, parent="inventory-stock")

    batches()
    serials()
    PUR.list_page(40208, "Expected incoming", "Open purchase order quantities not yet received and transfers on the way, by date.",
                  "select x.source_type, x.source_no, x.expected_date, i.item_code, i.item_name, w.warehouse_code, x.expected_qty, " + CO +
                  " from AFD_INV_EXPECTED_V x join AFD_ITEMS i on i.item_id = x.item_id join AFD_WAREHOUSES w on w.warehouse_id = x.warehouse_id",
                  "source_type:Source:status|source_no:Document|expected_date:Expected:date|item_code:Item|item_name:Item name|"
                  "warehouse_code:Warehouse|expected_qty:Quantity:num|company_name:Company",
                  "source_no", crumb=(40200, "Stock availability"), icon="fa-calendar")
    nav("inventory-expected", "Expected incoming", 23, 40208, parent="inventory-stock")
    P = "P40210"
    page(40210, "Stock valuation", [
        head("Stock valuation", "Stock value by warehouse, category and item at the company costing method (FIFO layers or moving average). "
             "No accounting entries are made: Finance receives value events.", (40200, "Stock availability"), "fa-money"),
        PUR.ir("report", "Valuation", 10,
               "select item_id, warehouse_id, warehouse_code, category_name, item_code, item_name, on_hand_qty, in_transit_qty, avg_cost, stock_value, "
               "base_currency, costing_method, " + CO + " from AFD_INV_VALUATION_V x",
               "item_id::hidden|warehouse_id::hidden|warehouse_code:Warehouse|category_name:Category|item_code:Item|item_name:Item name|"
               "on_hand_qty:On hand:num|in_transit_qty:In transit:num|avg_cost:Unit cost:num|stock_value:Value:money|base_currency:Currency|"
               "costing_method:Costing|company_name:Company", "item_id", pid=40210),
        form_region("print", "Print a valuation statement", 20),
        A.item(f"{P}_WAREHOUSE_ID", "selectList", 10, "print", "Warehouse", **REQ,
               **sel("select warehouse_label d, warehouse_id r from AFD_INV_MY_WAREHOUSES_V order by 1")),
        A.button("print", "PRINT", "Print valuation", 10, "print", slot="next", icon="fa-print"),
        A.branch_page("to-print", "Print", 10, 40950, when_button="print",
                      items={"P40950_DOC_TYPE": "STOCK_VALUATION", "P40950_DOC_ID": f"&{P}_WAREHOUSE_ID."}, clear="40950")])
    nav("inventory-valuation", "Stock valuation", 24, 40210, parent="inventory-stock")


def batches():
    PUR.list_page(40204, "Batches", "Batches with expiry, status and stock. Quarantined, blocked or recalled batches cannot be issued.",
                  "select batch_id, item_code, item_name, batch_no, supplier_batch_no, mfg_date, receipt_date, expiry_date, days_to_expiry, "
                  "expiry_state, batch_status, qty_on_hand, available_qty, source_doc_no, " + CO + " from AFD_INV_BATCHES_V x",
                  "batch_id::hidden|item_code:Item|item_name:Item name|batch_no:Batch|supplier_batch_no:Supplier batch|mfg_date:Manufactured:date|"
                  "receipt_date:Received:date|expiry_date:Expiry:date|days_to_expiry:Days to expiry:num|expiry_state:Expiry state:status|"
                  "batch_status:Status:status|qty_on_hand:On hand:num|available_qty:Available:num|source_doc_no:First receipt|company_name:Company",
                  "batch_id", open_page=40205, open_item="P40205_BATCH_ID", icon="fa-tags", sort="expiry_date")
    nav("inventory-batches", "Batches and expiry", 25, 40204, parent="inventory-stock")
    P = "P40205"
    summary = """declare l clob;
begin
  for b in (select * from AFD_INV_BATCHES_V where batch_id = :P40205_BATCH_ID) loop
    l := '<div class="af-doc-summary"><div><span>Item</span><strong>' || apex_escape.html(b.item_code || ' ' || b.item_name) || '</strong></div>'
      || '<div><span>Batch</span><strong>' || apex_escape.html(b.batch_no) || '</strong></div>'
      || '<div><span>Status</span><strong>' || AFD_INV_UI.status_badge(b.batch_status) || '</strong></div>'
      || '<div><span>Expiry</span><strong>' || nvl(to_char(b.expiry_date, 'YYYY-MM-DD'), '-') || ' ' || AFD_INV_UI.status_badge(b.expiry_state) || '</strong></div>'
      || '<div><span>On hand</span><strong>' || AFD_INV_UI.qty(b.qty_on_hand) || '</strong></div>'
      || '<div><span>Available</span><strong>' || AFD_INV_UI.qty(b.available_qty) || '</strong></div></div>'
      || case when b.status_reason is not null then '<p>' || apex_escape.html(b.status_reason) || '</p>' end;
  end loop;
  return nvl(l, '<p class="af-muted">This batch is not in your companies.</p>');
end;"""
    page(40205, "Batch", [
        head("Batch", "Batch status, dates and the full trace of where the batch went (recall support).", (40204, "Batches"), "fa-tags"),
        PUR.plain_hidden(f"{P}_BATCH_ID", 1, "summary"),
        A.region_plsql("summary", "Summary", 7, summary),
        form_region("status", "Change status", 10),
        A.item(f"{P}_STATUS", "selectList", 10, "status", "New status", **REQ,
               **static_sel([("Released", "RELEASED"), ("Quarantine", "QUARANTINE"), ("Blocked", "BLOCKED"), ("Recalled", "RECALLED")])),
        A.item(f"{P}_REASON", "textarea", 20, "status", "Reason", **REQ),
        A.button("set-status", "SET_STATUS", "Change status", 10, "status", slot="next", hot=True,
                 condition=A.cond_expr(f"AFD_INV_UI.status_of('BATCH', :{P}_BATCH_ID) is not null"),
                 confirm="Change the batch status? Quarantined, blocked and recalled batches cannot be issued.", confirm_style="warning"),
        A.process_code("do-status", "Change status", 10,
                       guarded(f"AFD_INV.batch_status(:{P}_BATCH_ID, :{P}_STATUS, :{P}_REASON);"), when_button="set-status",
                       success="Batch status changed."),
        form_region("dates", "Dates", 20),
        date_item(f"{P}_MFG", 10, "dates", "Manufacture date"),
        date_item(f"{P}_EXPIRY", 20, "dates", "Expiry date"),
        A.item(f"{P}_SUPPLIER_BATCH", "textField", 30, "dates", "Supplier batch number", **FLD, validation={"maxLength": 60}),
        A.button("save-dates", "SAVE_DATES", "Save dates", 10, "dates", slot="next",
                 condition=A.cond_expr(f"AFD_INV_UI.status_of('BATCH', :{P}_BATCH_ID) is not null")),
        A.process_code("do-dates", "Save dates", 20,
                       guarded(f"AFD_INV.batch_dates(:{P}_BATCH_ID, to_date(:{P}_MFG, 'YYYY-MM-DD'), to_date(:{P}_EXPIRY, 'YYYY-MM-DD'), :{P}_SUPPLIER_BATCH);"),
                       when_button="save-dates", success="Batch dates saved."),
        A.process_code("init-values", "Current values", 5,
                       f"for b in (select * from AFD_INV_BATCHES_V where batch_id = :{P}_BATCH_ID) loop\n"
                       f"  :{P}_STATUS := b.batch_status; :{P}_MFG := to_char(b.mfg_date, 'YYYY-MM-DD');\n"
                       f"  :{P}_EXPIRY := to_char(b.expiry_date, 'YYYY-MM-DD'); :{P}_SUPPLIER_BATCH := b.supplier_batch_no;\nend loop;",
                       point="beforeHeader"),
        PUR.ir("stock", "Where it is now", 30,
               "select balance_id, warehouse_code, location_code, stock_status, qty_on_hand, allocated_qty from AFD_INV_BALANCES_V "
               "where batch_id = :P40205_BATCH_ID and qty_on_hand <> 0",
               "balance_id::hidden|warehouse_code:Warehouse|location_code:Location|stock_status:Status:status|qty_on_hand:On hand:num|allocated_qty:Allocated:num",
               "balance_id", pid=40205, no_data="No stock of this batch."),
        PUR.ir("trace", "Trace (every movement)", 40,
               "select movement_id, posted_at, doc_type, doc_no, movement_type, warehouse_code, location_code, stock_status, qty_in, qty_out, "
               "source_module, source_doc_type, posted_by, doc_id from AFD_INV_LEDGER_V where batch_id = :P40205_BATCH_ID",
               "movement_id::hidden|posted_at:Posted|doc_type:Document type|doc_no:Document|movement_type:Movement:status|warehouse_code:Warehouse|"
               "location_code:Location|stock_status:Status:status|qty_in:In:num|qty_out:Out:num|source_module:Source|source_doc_type:Source type|"
               "posted_by:By|doc_id::hidden", "movement_id", link=(40301, {"P40301_DOC_ID": "\\#DOC_ID#\\"}), sort="movement_id", pid=40205),
        A.region_static("print-region", "Print", 50, None, template="@/buttons-container"),
        print_button("print", 10, "print-region", "BATCH_TRACE", f"{P}_BATCH_ID", label="Print batch trace"),
        A.branch_page("stay", "Stay", 10, 40205, items={f"{P}_BATCH_ID": f"&{P}_BATCH_ID."}),
    ])


def serials():
    PUR.list_page(40206, "Serial numbers", "Each serial number, where it is and its warranty. A serial can never be in two places.",
                  "select serial_id, item_code, item_name, serial_no, batch_no, warehouse_code, location_code, stock_status, serial_status, "
                  "warranty_start, warranty_end, warranty_state, last_doc_no, last_movement, last_moved_at, " + CO + " from AFD_INV_SERIALS_V x",
                  "serial_id::hidden|item_code:Item|item_name:Item name|serial_no:Serial|batch_no:Batch|warehouse_code:Warehouse|location_code:Location|"
                  "stock_status:Stock status:status|serial_status:Serial status:status|warranty_start:Warranty from:date|warranty_end:Warranty to:date|"
                  "warranty_state:Warranty:status|last_doc_no:Last document|last_movement:Last movement|last_moved_at:Moved|company_name:Company",
                  "serial_id", open_page=40207, open_item="P40207_SERIAL_ID", icon="fa-barcode")
    nav("inventory-serials", "Serial numbers", 26, 40206, parent="inventory-stock")
    P = "P40207"
    summary = """declare l clob;
begin
  for s in (select * from AFD_INV_SERIALS_V where serial_id = :P40207_SERIAL_ID) loop
    l := '<div class="af-doc-summary"><div><span>Item</span><strong>' || apex_escape.html(s.item_code || ' ' || s.item_name) || '</strong></div>'
      || '<div><span>Serial</span><strong>' || apex_escape.html(s.serial_no) || '</strong></div>'
      || '<div><span>Status</span><strong>' || AFD_INV_UI.status_badge(s.serial_status) || '</strong></div>'
      || '<div><span>Where</span><strong>' || apex_escape.html(nvl(s.warehouse_code || ' / ' || s.location_code, '-')) || '</strong></div>'
      || '<div><span>Warranty</span><strong>' || nvl(to_char(s.warranty_end, 'YYYY-MM-DD'), '-') || ' ' || AFD_INV_UI.status_badge(s.warranty_state) || '</strong></div></div>';
  end loop;
  return nvl(l, '<p class="af-muted">This serial number is not in your companies.</p>');
end;"""
    page(40207, "Serial number", [
        head("Serial number", "Location, history and warranty of one serial number.", (40206, "Serial numbers"), "fa-barcode"),
        PUR.plain_hidden(f"{P}_SERIAL_ID", 1, "summary"),
        A.region_plsql("summary", "Summary", 7, summary),
        form_region("warranty", "Warranty", 10),
        date_item(f"{P}_START", 10, "warranty", "Warranty start"),
        date_item(f"{P}_END", 20, "warranty", "Warranty end"),
        A.button("save", "SAVE", "Save warranty", 10, "warranty", slot="next", hot=True),
        A.process_code("do-save", "Save warranty", 10,
                       guarded(f"AFD_INV.serial_warranty(:{P}_SERIAL_ID, to_date(:{P}_START, 'YYYY-MM-DD'), to_date(:{P}_END, 'YYYY-MM-DD'));"),
                       when_button="save", success="Warranty saved."),
        A.process_code("init-values", "Current values", 5,
                       f"for s in (select * from AFD_INV_SERIALS_V where serial_id = :{P}_SERIAL_ID) loop\n"
                       f"  :{P}_START := to_char(s.warranty_start, 'YYYY-MM-DD'); :{P}_END := to_char(s.warranty_end, 'YYYY-MM-DD');\nend loop;",
                       point="beforeHeader"),
        PUR.ir("history", "History", 20,
               "select movement_id, posted_at, posting_date, movement_type, doc_type, doc_no, warehouse_code, location_code, stock_status, qty_base, "
               "posted_by, doc_id from AFD_INV_SERIAL_HISTORY_V where serial_id = :P40207_SERIAL_ID",
               "movement_id::hidden|posted_at:Posted|posting_date:Date:date|movement_type:Movement:status|doc_type:Document type|doc_no:Document|"
               "warehouse_code:Warehouse|location_code:Location|stock_status:Status:status|qty_base:Quantity:num|posted_by:By|doc_id::hidden",
               "movement_id", link=(40301, {"P40301_DOC_ID": "\\#DOC_ID#\\"}), sort="movement_id", pid=40207),
        A.branch_page("stay", "Stay", 10, 40207, items={f"{P}_SERIAL_ID": f"&{P}_SERIAL_ID."}),
    ])


# ----------------------------------------------------------------------------------------- documents
DOC_LIST_SQL = ("select doc_id, doc_label, doc_no, doc_date, doc_status, warehouse_code, to_warehouse_code, purpose, reference_no, "
                "source_doc_no, reversal_of_no, reversed_by_no, line_count, total_qty, total_value, base_currency, requested_by, posted_at, "
                + CO + " from AFD_INV_DOCS_V x")
DOC_LIST_SPEC = ("doc_id::hidden|doc_label:Type|doc_no:Number|doc_date:Date:date|doc_status:Status:status|warehouse_code:Warehouse|"
                 "to_warehouse_code:To warehouse|purpose:Purpose|reference_no:Reference|source_doc_no:Source|reversal_of_no:Reverses|"
                 "reversed_by_no:Reversed by|line_count:Lines:num|total_qty:Quantity:num|total_value:Value:money|base_currency:Currency|"
                 "requested_by:Requested by|posted_at:Posted|company_name:Company")
DOC_LIST_DEFAULT = ["doc_no", "doc_date", "doc_status", "warehouse_code", "reference_no", "line_count", "total_value", "requested_by"]


def documents():
    PUR.list_page(40300, "Stock documents", "Every Inventory document. Drafts can be edited; posted documents are corrected by reversal.",
                  DOC_LIST_SQL, DOC_LIST_SPEC, "doc_id", open_page=40301, open_item="P40301_DOC_ID", create_page=40303,
                  create_label="New document", icon="fa-file-text-o", sort="doc_id",
                  default=["doc_label", "doc_no", "doc_date", "doc_status", "warehouse_code", "to_warehouse_code", "total_value", "requested_by"])
    nav("inventory-docs", "Stock documents", 30, 40300)
    lists = [(40310, "Opening stock", ["OPENING_STOCK"], "Initial quantities and costs when Inventory starts.", "OPENING_STOCK", "fa-flag-o"),
             (40311, "Material receipts", ["MATERIAL_RECEIPT"], "Receipts without a purchase order (production, samples, other).", "MATERIAL_RECEIPT", "fa-download"),
             (40312, "Goods receipts from Purchase", ["INV_GOODS_RECEIPT"], "Created by posting Purchase receipts; quantities and costs come from Purchase.", None, "fa-truck"),
             (40313, "Material issues", ["MATERIAL_ISSUE"], "Issues to departments, projects, maintenance and consumption.", "MATERIAL_ISSUE", "fa-upload"),
             (40314, "Material returns", ["MATERIAL_RETURN"], "Returns from departments back to stock.", "MATERIAL_RETURN", "fa-reply"),
             (40315, "Stock transfers", ["STOCK_TRANSFER"], "Between warehouses: dispatched, in transit, then received.", "STOCK_TRANSFER", "fa-exchange"),
             (40316, "Internal moves", ["INTERNAL_MOVE"], "Moves between locations of one warehouse, including putaway and picking.", "INTERNAL_MOVE", "fa-arrows"),
             (40317, "Stock adjustments", ["STOCK_ADJUSTMENT"], "Positive and negative quantity corrections with a reason.", "STOCK_ADJUSTMENT", "fa-sliders"),
             (40318, "Write-offs", ["STOCK_WRITE_OFF"], "Stock removed as lost, scrapped or destroyed.", "STOCK_WRITE_OFF", "fa-trash-o"),
             (40319, "Damage and expiry movements", ["DAMAGE_MOVEMENT", "EXPIRY_MOVEMENT"], "Stock moved to damaged or expired status.", "DAMAGE_MOVEMENT", "fa-exclamation-triangle"),
             (40320, "Reclassifications", ["STOCK_RECLASSIFICATION"], "Status changes and batch splits.", "STOCK_RECLASSIFICATION", "fa-random"),
             (40321, "Supplier returns", ["SUPPLIER_RETURN"], "Stock returned to suppliers (Purchase returns post here automatically).", "SUPPLIER_RETURN", "fa-undo"),
             (40322, "Quality releases", ["QUALITY_RELEASE"], "Quarantine stock accepted or rejected by inspection.", None, "fa-check-circle"),
             (40323, "Cost adjustments", ["COST_ADJUSTMENT"], "Value changes without quantity (landed cost, revaluation).", "COST_ADJUSTMENT", "fa-money"),
             (40324, "Reversals", ["STOCK_REVERSAL"], "Reversals of posted documents.", None, "fa-history")]
    for pid, title, types, desc, create, icon in lists:
        where = " where doc_type in (" + ",".join(f"'{t}'" for t in types) + ")"
        p = PUR.list_page(pid, title, desc, DOC_LIST_SQL + where, DOC_LIST_SPEC, "doc_id", open_page=40301, open_item="P40301_DOC_ID",
                          crumb=(40300, "Stock documents"), icon=icon, sort="doc_id", default=DOC_LIST_DEFAULT,
                          extra=[PUR.link_button("create", f"New {title.lower().rstrip('s')}" if not title.endswith("ss") else "New",
                                                 10, "report", 40303, items={"P40303_DOC_TYPE": create}, hot=True, icon="fa-plus",
                                                 slot="rightOfInteractiveReportSearchBar")] if create else [])
        nav(f"inventory-docs-{pid}", title, pid - 40300, pid, parent="inventory-docs")
    new_doc()
    doc_page()
    line_page()
    receive_modal()


def new_doc():
    P = "P40303"
    types = ",".join(f"{label};{code}" for code, label in DOC_TYPES)
    wh_lov = f"select warehouse_label d, warehouse_id r from AFD_INV_MY_WAREHOUSES_V where company_id = :{P}_COMPANY_ID and status = 'ACTIVE' order by 1"
    page(40303, "New stock document", [
        head("New stock document", "Choose the document type and warehouse; lines are added on the document.", (40300, "Stock documents"), "fa-plus"),
        form_region("inputs", "Document", 10),
        A.item(f"{P}_COMPANY_ID", "selectList", 10, "inputs", "Company", **REQ, **sel(MY_COMPANIES)),
        A.item(f"{P}_DOC_TYPE", "selectList", 20, "inputs", "Document type", **REQ,
               lov={"type": "staticValues", "staticValues": "STATIC2:" + types, "displayExtraValues": False,
                    "displayNullValue": True, "nullDisplayValue": "- Select -"}),
        A.item(f"{P}_WAREHOUSE_ID", "selectList", 30, "inputs", "Warehouse", **REQ, **sel(wh_lov, cascade=f"{P}_COMPANY_ID")),
        A.item(f"{P}_TO_WAREHOUSE_ID", "selectList", 40, "inputs", "To warehouse (transfers)", **FLD, **sel(wh_lov, cascade=f"{P}_COMPANY_ID")),
        date_item(f"{P}_DOC_DATE", 50, "inputs", "Document date", req=True),
        A.item(f"{P}_PURPOSE", "selectList", 60, "inputs", "Purpose", **FLD,
               **static_sel([("Consumption", "CONSUMPTION"), ("Production", "PRODUCTION"), ("Maintenance", "MAINTENANCE"), ("Project", "PROJECT"),
                             ("Sample", "SAMPLE"), ("Putaway", "PUTAWAY"), ("Picking", "PICKING"), ("Replenishment", "REPLENISHMENT"),
                             ("Dispatch", "DISPATCH"), ("Other", "OTHER")], "- None -")),
        A.item(f"{P}_REASON_CODE", "textField", 70, "inputs", "Reason code (adjustments, write-offs, damage)", **FLD, validation={"maxLength": 30}),
        A.item(f"{P}_REFERENCE", "textField", 80, "inputs", "Reference", **FLD, validation={"maxLength": 60}),
        A.item(f"{P}_REMARKS", "textarea", 90, "inputs", "Remarks", appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#", "height": 2},
               validation={"maxLength": 2000}),
        PUR.plain_hidden(f"{P}_NEW_ID", 99, "inputs", protect=False),
        A.button("create", "CREATE", "Create document", 10, "inputs", slot="next", hot=True, icon="fa-plus"),
        A.process_code("init-values", "Initial values", 5,
                       company_default(f"{P}_COMPANY_ID") + f"\nif :{P}_DOC_DATE is null then :{P}_DOC_DATE := to_char(sysdate, 'YYYY-MM-DD'); end if;",
                       point="beforeHeader"),
        A.process_code("do-create", "Create document", 10,
                       guarded(f":{P}_NEW_ID := AFD_INV_DOC.create_doc(:{P}_COMPANY_ID, :{P}_DOC_TYPE, :{P}_WAREHOUSE_ID, :{P}_TO_WAREHOUSE_ID,\n"
                               f"  to_date(:{P}_DOC_DATE, 'YYYY-MM-DD'), :{P}_PURPOSE, :{P}_REFERENCE, :{P}_REMARKS, :{P}_REASON_CODE);"),
                       when_button="create", success="Document created."),
        A.branch_page("goto", "Open created document", 5, 40301, when_button="create", items={"P40301_DOC_ID": f"&{P}_NEW_ID."}, clear="40301"),
    ])


def doc_page():
    P = "P40301"
    K = f"{P}_DOC_ID"
    T = f"{P}_DOC_TYPE"
    region = "header"
    can = lambda a: f"AFD_INV_UI.can('{a}', :{K}) = 'Y'"
    summary = """declare l clob; l_check varchar2(4000);
begin
  for d in (select * from AFD_INV_DOCS_V where doc_id = :P40301_DOC_ID) loop
    l := '<div class="af-doc-summary"><div><span>Document</span><strong>' || apex_escape.html(d.doc_label) || '</strong></div>'
      || '<div><span>Number</span><strong>' || apex_escape.html(d.doc_no) || '</strong></div>'
      || '<div><span>Status</span><strong>' || AFD_INV_UI.status_badge(d.doc_status) || '</strong></div>'
      || '<div><span>Warehouse</span><strong>' || apex_escape.html(d.warehouse_code || case when d.to_warehouse_code is not null then ' → ' || d.to_warehouse_code end) || '</strong></div>'
      || '<div><span>Lines</span><strong>' || d.line_count || '</strong></div>'
      || '<div><span>Value</span><strong>' || apex_escape.html(AFD_INV_UI.money(case when d.doc_status in ('DRAFT','REJECTED','SUBMITTED','APPROVED')
                                                                                 then AFD_INV_DOC.estimated_value(d.doc_id) else d.total_value end, d.base_currency)) || '</strong></div></div>';
    if d.doc_status in ('DRAFT','REJECTED','APPROVED') and d.line_count > 0 then
      begin l_check := AFD_INV_DOC.check_doc(d.doc_id); exception when others then l_check := null; end;
      if l_check is not null then
        l := l || '<div class="af-callout af-callout--warning"><div><strong>Before posting:</strong> ' || apex_escape.html(l_check) || '</div></div>';
      end if;
    end if;
    if d.source_module = 'PURCHASE' then
      l := l || '<div class="af-callout af-callout--info"><div>Created from Purchase. Quantities and costs come from the Purchase '
             || 'document; correct them there (returns, cancellation or landed cost).</div></div>';
    end if;
  end loop;
  return nvl(l, '<p class="af-muted">This document is not in your companies or warehouses.</p>');
end;"""
    ddl = PUR.DDL["AFD_INV_DOCS"]
    co = f"{P}_COMPANY_ID"
    wh_lov = (f"select warehouse_label d, warehouse_id r from AFD_INV_MY_WAREHOUSES_V where company_id = :{co} order by 1", False)
    members = [
        head("Stock document", "Header, lines, approvals and history. Lines change only while the document is a draft; posted "
             "documents are corrected by a reversal.", (40300, "Stock documents"), "fa-file-text-o"),
        A.region_plsql("summary", "Summary", 7, summary).add(A.cond_expr(f":{K} is not null")),
        c("region", region, name="Document", type="form").add(
            g("source", location="localDatabase", tableName="AFD_INV_DOCS"),
            g("layout", sequence=10, slot="body"),
            g("appearance", template="@/standard", templateOptions=["#DEFAULT#", "t-Region--scrollBody"], cssClasses="af-form")),
        PUR.pk_item(P, "doc_id", region),
        PUR.field(P, "AFD_INV_DOCS", "doc_status", region, 2, kind="hidden"),
        PUR.field(P, "AFD_INV_DOCS", "doc_type", region, 3, kind="hidden"),
        PUR.field(P, "AFD_INV_DOCS", "company_id", region, 4, kind="hidden"),
        PUR.field(P, "AFD_INV_DOCS", "doc_no", region, 20, kind="display", label="Number"),
        PUR.field(P, "AFD_INV_DOCS", "doc_date", region, 30, new_row=False),
        PUR.field(P, "AFD_INV_DOCS", "warehouse_id", region, 40, lov=wh_lov, co_item=co, new_row=True),
        PUR.field(P, "AFD_INV_DOCS", "to_warehouse_id", region, 50, lov=wh_lov, co_item=co, new_row=False)
            .add(A.cond_expr(f":{T} = 'STOCK_TRANSFER'")),
        PUR.field(P, "AFD_INV_DOCS", "purpose", region, 60, new_row=True)
            .add(A.cond_expr(in_list(T, ("MATERIAL_ISSUE", "MATERIAL_RETURN", "MATERIAL_RECEIPT", "INTERNAL_MOVE", "STOCK_TRANSFER")))),
        PUR.field(P, "AFD_INV_DOCS", "reason_code", region, 70, new_row=False)
            .add(A.cond_expr(in_list(T, ("STOCK_ADJUSTMENT", "STOCK_WRITE_OFF", "DAMAGE_MOVEMENT", "STOCK_RECLASSIFICATION", "COST_ADJUSTMENT",
                                         "SUPPLIER_RETURN", "EXPIRY_MOVEMENT")))),
        PUR.field(P, "AFD_INV_DOCS", "reference_no", region, 80, new_row=True),
        PUR.field(P, "AFD_INV_DOCS", "cost_center_id", region, 90, co_item=co, new_row=True)
            .add(A.cond_expr(in_list(T, ("MATERIAL_ISSUE", "MATERIAL_RETURN", "STOCK_WRITE_OFF")))),
        PUR.field(P, "AFD_INV_DOCS", "project_id", region, 100, co_item=co, new_row=False)
            .add(A.cond_expr(in_list(T, ("MATERIAL_ISSUE", "MATERIAL_RETURN")))),
        PUR.field(P, "AFD_INV_DOCS", "requested_by", region, 85, kind="display", new_row=False),
        PUR.field(P, "AFD_INV_DOCS", "source_doc_no", region, 120, kind="display", label="Source document", new_row=True)
            .add(A.cond_expr(f":{P}_SOURCE_DOC_NO is not null")),
        PUR.field(P, "AFD_INV_DOCS", "remarks", region, 130, kind="textarea"),
        A.region_static("actions", "Actions", 15, None, template="@/buttons-container"),
        PUR.refresh_on_close("actions", "closed-actions", reload=True),
        A.region_static("note-region", "Reason or comments", 16, None, template="@/blank-with-attributes")
            .add(A.cond_expr(f"{can('CANCEL')} or {can('REVERSE')} or {can('REOPEN')}")),
        A.item(f"{P}_ACTION_NOTE", "textarea", 10, "note-region", "Reason (needed to cancel or reverse)",
               appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#", "height": 2},
               validation={"valueRequired": False, "maxLength": 1000}, sessionState={"storage": "request"}),
        PUR.plain_hidden(f"{P}_NEW_ID", 90, region, protect=False),
        *request_key(P, region),
        A.button("save", "SAVE", "Save", 10, "actions", slot="next", db_action="update", condition=A.cond_expr(can("EDIT"))),
        c("process", "init-form", name="Initialize form", type="formInitialization", formRegion=f"@{region}").add(
            g("execution", sequence=10, point="beforeHeader"),
            g("advanced", executionMappingIdentifier=A.exec_id(40301, "init"))),
        c("process", "dml", name="Save header", type="formAutoRowProcessing", formRegion=f"@{region}").add(
            g("execution", sequence=10),
            g("advanced", executionMappingIdentifier=A.exec_id(40301, "dml")),
            g("successMessage", successMessage="Saved."),
            g("serverSideCondition", type="requestIsContainedInValue", value="SAVE")),
    ]
    actions = [
        ("submit", "Submit", f"AFD_INV_DOC.submit(:{K}, null, 'INV-SUBMIT:' || :{K} || ':' || :{P}_REQUEST_KEY);", can("SUBMIT"),
         "Submit this document? It goes to approval when the company policy needs one, otherwise it is ready to post.", None),
        ("post", "Post", f"AFD_INV_DOC.post(:{K}, 'INV-POST:' || :{K} || ':' || :{P}_REQUEST_KEY);", can("POST"),
         "Post this document? Stock and the ledger change now.", None),
        ("putaway", "Create putaway", f":{P}_NEW_ID := AFD_INV_DOC.putaway_from(:{K});", can("PUTAWAY"),
         "Create an internal move that puts this stock away to its default locations?", (40301, K)),
        ("fill-expired", "Add expired stock", f"AFD_INV_DOC.fill_expired(:{K});", can("FILL_EXPIRED"), None, None),
        ("reopen", "Back to draft", f"AFD_INV_DOC.reopen(:{K});", can("REOPEN"), "Return this document to draft? Approvals restart.", None),
        ("cancel", "Cancel document", f"AFD_INV_DOC.cancel(:{K}, :{P}_ACTION_NOTE);", can("CANCEL"), "Cancel this document?", None),
        ("reverse", "Reverse", f":{P}_NEW_ID := AFD_INV_DOC.reverse(:{K}, :{P}_ACTION_NOTE, 'INV-REVERSE:' || :{K} || ':' || :{P}_REQUEST_KEY);",
         can("REVERSE"), "Create a reversal of this posted document? The reversal is a draft that is approved and posted like any document.",
         (40301, K)),
    ]
    seq = 30
    for ident, lbl, code, cond, confirm, goto in actions:
        members.append(A.button(ident, ident.upper().replace("-", "_"), lbl, seq, "actions", slot="next", hot=ident == "post",
                                condition=A.cond_expr(f":{K} is not null and {cond}"), confirm=confirm,
                                confirm_style=PUR.confirm_style(ident), validate=False))
        members.append(A.process_code("do-" + ident, lbl, seq, guarded(code), when_button=ident, success=lbl + " completed."))
        if goto:
            members.append(A.branch_page("goto-" + ident, "Open created document", 5, 40301, when_button=ident,
                                         items={K: f"&{P}_NEW_ID."}, clear="40301"))
        seq += 10
    members += [
        PUR.link_button("receive", "Receive transfer", 100, "actions", 40304, items={"P40304_DOC_ID": f"&{K}."}, icon="fa-sign-in",
                        condition=A.cond_expr(f":{K} is not null and {can('RECEIVE')}")),
        print_button("print", 110, "actions", f"&{T}.", K),
        print_button("print-dispatch", 115, "actions", "DISPATCH_NOTE", K, label="Dispatch note",
                     cond=f":{T} = 'STOCK_TRANSFER' and :{P}_DOC_STATUS in ('DISPATCHED','PARTIALLY_RECEIVED','RECEIVED')"),
        print_button("print-receipt", 116, "actions", "TRANSFER_RECEIPT", K, label="Transfer receipt",
                     cond=f":{T} = 'STOCK_TRANSFER' and :{P}_DOC_STATUS in ('PARTIALLY_RECEIVED','RECEIVED')"),
        A.branch_page("stay", "Stay on document", 10, 40301, items={K: f"&{K}."}),
    ]
    # Lines.
    lines = PUR.ir("lines", "Lines", 40,
                   "select line_id, line_no, item_code, item_name, quantity, unit_code, qty_base, from_location, to_location, batch_no, expiry_date, "
                   "to_batch_no, from_status, to_status, serial_numbers, unit_cost, line_value, received_qty, open_transit_qty, reason "
                   f"from AFD_INV_DOC_LINES_V where doc_id = :{K}",
                   "line_id::hidden|line_no:Line:num|item_code:Item|item_name:Item name|quantity:Quantity:num|unit_code:Unit|qty_base:Base quantity:num|"
                   "from_location:From location|to_location:To location|batch_no:Batch|expiry_date:Expiry:date|to_batch_no:New batch|"
                   "from_status:From status:status|to_status:To status:status|serial_numbers:Serials|unit_cost:Unit cost:num|line_value:Value:money|"
                   "received_qty:Received:num|open_transit_qty:In transit:num|reason:Reason",
                   "line_id", link=(40302, {"P40302_LINE_ID": "\\#LINE_ID#\\", "P40302_DOC_ID": f"&{K}."}), pid=40301, no_data="No lines yet.",
                   default=["line_no", "item_code", "item_name", "quantity", "unit_code", "from_location", "to_location", "batch_no",
                            "serial_numbers", "unit_cost", "line_value"])
    lines.add(A.cond_expr(f":{K} is not null"))
    members += [lines,
                A.button("add-line", "ADD_LINE", "Add line", 10, "lines", slot="rightOfInteractiveReportSearchBar", hot=True, icon="fa-plus",
                         action="redirectThisApp", target={"page": 40302, "items": {"P40302_DOC_ID": f"&{K}."}, "clearCache": "40302"},
                         condition=A.cond_expr(can("EDIT"))),
                PUR.refresh_on_close("lines", ident="closed-lines", reload=True)]
    moves = PUR.ir("moves", "Stock movements", 50,
                   "select movement_id, posted_at, movement_type, warehouse_code, location_code, item_code, batch_no, serial_numbers, stock_status, "
                   f"qty_in, qty_out, unit_cost, value_base, posted_by from AFD_INV_LEDGER_V where doc_id = :{K}",
                   "movement_id::hidden|posted_at:Posted|movement_type:Movement:status|warehouse_code:Warehouse|location_code:Location|item_code:Item|"
                   "batch_no:Batch|serial_numbers:Serials|stock_status:Status:status|qty_in:In:num|qty_out:Out:num|unit_cost:Unit cost:num|"
                   "value_base:Value:money|posted_by:By", "movement_id", pid=40301, no_data="Nothing posted yet.", sort="movement_id")
    moves.add(A.cond_expr(f":{K} is not null and :{P}_DOC_STATUS in ('POSTED','DISPATCHED','PARTIALLY_RECEIVED','RECEIVED','REVERSED')"))
    members += [moves,
                A.region_plsql("timeline", "Approvals and history", 60, f"return AFD_INV_UI.timeline_html(:{T}, :{K});",
                               template="@/standard", css="af-timeline-region").add(A.cond_expr(f":{K} is not null")),
                A.region_plsql("related", "Related documents", 70, f"return AFD_INV_UI.related_html(:{K});",
                               template="@/standard").add(A.cond_expr(f":{K} is not null"))]
    page(40301, "Stock document", members)


def line_page():
    P = "P40302"
    T = f"{P}_DOC_TYPE"
    loc = (f"select location_label d, location_id r from AFD_INV_LOCATIONS_V where warehouse_id = :{P}_WH and status = 'ACTIVE' "
           "and stock_allowed = 'Y' order by pick_sequence nulls last, 1", False)
    to_loc = (f"select location_label d, location_id r from AFD_INV_LOCATIONS_V where warehouse_id = nvl(:{P}_TO_WH, :{P}_WH) "
              "and status = 'ACTIVE' and stock_allowed = 'Y' order by pick_sequence nulls last, 1", False)
    status_lov = ("select initcap(column_value) d, column_value r from table(sys.odcivarchar2list("
                  + ",".join(f"'{s}'" for s in STATUSES) + "))", False)
    items = (f"select item_label d, item_id r from AFD_INV_ITEMS_V where company_id = :{P}_COMPANY_ID and status = 'ACTIVE' "
             "and stock_class not in ('SERVICE','NON_STOCK') order by 1", False)
    p = PUR.modal_form(40302, "Document line", "AFD_INV_DOC_LINES", "line_id",
                       ["line_no", ("item_id", {"lov": items}), "unit_id", ("quantity", {"help_text": "Negative quantity on an adjustment removes stock."}),
                        ("from_location_id", {"lov": loc, "label": "From location (empty = picked by FEFO/FIFO)"}),
                        ("to_location_id", {"lov": to_loc, "label": "To location (empty = default location)"}),
                        ("batch_no", {"label": "Batch number"}), "supplier_batch_no", "mfg_date", "expiry_date",
                        ("to_batch_no", {"label": "New batch number (split)"}),
                        ("from_status", {"lov": status_lov}), ("to_status", {"lov": status_lov}),
                        ("unit_cost", {"label": "Unit cost (per document unit)"}),
                        ("line_value", {"label": "Value change (cost adjustment)"}),
                        ("serial_numbers", {"kind": "textarea", "label": "Serial numbers (comma or new line separated)"}),
                        "reason"],
                       parent=("doc_id", "AFD_INV_DOCS", "doc_id"),
                       defaults={"line_no": f"(select nvl(max(line_no), 0) + 10 from AFD_INV_DOC_LINES where doc_id = :{P}_DOC_ID)"},
                       can_edit=f"AFD_INV_UI.can('EDIT', :{P}_DOC_ID) = 'Y'", can_create=f"AFD_INV_UI.can('EDIT', :{P}_DOC_ID) = 'Y'",
                       delete=True, width="900",
                       note="Quantities are in the chosen unit and are converted to the item's base unit when posted. Batch, serial and "
                            "expiry details are needed only for items tracked that way.",
                       extra=[PUR.plain_hidden(f"{P}_DOC_TYPE", 4, "record"), PUR.plain_hidden(f"{P}_WH", 5, "record"),
                              PUR.plain_hidden(f"{P}_TO_WH", 6, "record"),
                              A.process_code("context", "Document context", 25,
                                             f"select doc_type, warehouse_id, to_warehouse_id into :{T}, :{P}_WH, :{P}_TO_WH\n"
                                             f"  from AFD_INV_DOCS_V where doc_id = :{P}_DOC_ID;", point="beforeHeader"),
                              PUR.set_on_change("unit-default", f"{P}_ITEM_ID", f"{P}_UNIT_ID",
                                                f"select base_unit_id from AFD_ITEMS where item_id = :{P}_ITEM_ID", f"{P}_ITEM_ID"),
                              A.region_plsql("avail", "Availability", 30, f"return AFD_INV_UI.availability_html(:{P}_ITEM_ID, :{P}_WH);",
                                             slot="contentBody", items_to_submit=f"{P}_ITEM_ID,{P}_WH"),
                              c("dynamicAction", "avail-refresh", name="Refresh availability").add(
                                  g("execution", sequence=40), g("when", event="change", selectionType="items", items=f"{P}_ITEM_ID"),
                                  c("action", "refresh", g("affectedElements", selectionType="region", region="@avail"),
                                    g("execution", sequence=10, fireOnInit=False), action="refresh"))])
    inbound = in_list(T, INBOUND)
    set_condition(p, [f"{P}_FROM_LOCATION_ID"], in_list(T, ("MATERIAL_ISSUE", "STOCK_TRANSFER", "INTERNAL_MOVE", "STOCK_ADJUSTMENT",
                                                             "STOCK_WRITE_OFF", "DAMAGE_MOVEMENT", "EXPIRY_MOVEMENT", "STOCK_RECLASSIFICATION",
                                                             "SUPPLIER_RETURN", "QUALITY_RELEASE", "COST_ADJUSTMENT")))
    set_condition(p, [f"{P}_TO_LOCATION_ID"], f":{T} <> 'MATERIAL_ISSUE' and :{T} <> 'STOCK_WRITE_OFF' and :{T} <> 'SUPPLIER_RETURN'")
    set_condition(p, [f"{P}_SUPPLIER_BATCH_NO", f"{P}_MFG_DATE", f"{P}_EXPIRY_DATE"], inbound)
    set_condition(p, [f"{P}_TO_BATCH_NO"], f":{T} = 'STOCK_RECLASSIFICATION'")
    set_condition(p, [f"{P}_FROM_STATUS"], in_list(T, ("STOCK_WRITE_OFF", "SUPPLIER_RETURN", "INTERNAL_MOVE", "DAMAGE_MOVEMENT",
                                                       "STOCK_RECLASSIFICATION", "QUALITY_RELEASE")))
    set_condition(p, [f"{P}_TO_STATUS"], in_list(T, ("STOCK_RECLASSIFICATION", "QUALITY_RELEASE")))
    set_condition(p, [f"{P}_UNIT_COST"], in_list(T, ("OPENING_STOCK", "MATERIAL_RECEIPT", "MATERIAL_RETURN", "STOCK_ADJUSTMENT")))
    set_condition(p, [f"{P}_LINE_VALUE"], f":{T} = 'COST_ADJUSTMENT'")
    A.write_page(p)


def receive_modal():
    P = "P40304"
    lines = (f"select line_no || ' - ' || item_code || ' ' || item_name || ' (' || AFD_INV_UI.qty(open_transit_qty) || ' in transit)' d, "
             f"line_id r from AFD_INV_DOC_LINES_V where doc_id = :{P}_DOC_ID and open_transit_qty > 0 order by line_no")
    locs = (f"select location_label d, location_id r from AFD_INV_LOCATIONS_V where status = 'ACTIVE' and stock_allowed = 'Y' "
            f"and warehouse_id = (select to_warehouse_id from AFD_INV_DOCS_V where doc_id = :{P}_DOC_ID) order by pick_sequence nulls last, 1")
    PUR.action_modal(40304, "Receive transfer",
                     f"""declare l clob;
begin
  for d in (select * from AFD_INV_DOCS_V where doc_id = :{P}_DOC_ID) loop
    l := '<p>' || apex_escape.html(d.doc_no || ': ' || d.warehouse_code || ' → ' || d.to_warehouse_code) || '. Leave the line empty to receive '
      || 'everything still in transit; enter a quantity for a partial receipt.</p>';
  end loop;
  return l;
end;""",
                     ["DOC_ID", "REQUEST_KEY"],
                     [("LINE_ID", "Line (empty = all lines)", "select", False, sel(lines, "All lines in transit")),
                      ("QTY", "Quantity to receive (base unit; empty = all in transit)", "number", False, None),
                      ("TO_LOCATION_ID", "Receiving location (empty = default)", "select", False, sel(locs, "Default location"))],
                     [("receive", "Receive", f"AFD_INV_DOC.receive_transfer(:{P}_DOC_ID, :{P}_LINE_ID, :{P}_QTY, :{P}_TO_LOCATION_ID, :{P}_REQUEST_KEY);",
                       f"AFD_INV_UI.can('RECEIVE', :{P}_DOC_ID) = 'Y'", None, True)],
                     init=f":{P}_REQUEST_KEY := 'INV-TRANSFER-RECEIVE:' || :{P}_DOC_ID || ':' || rawtohex(sys_guid());")


# ----------------------------------------------------------------------------------------- workbenches
def workbenches():
    page(40400, "Receiving", [
        head("Receiving", "Purchase receipts reach stock automatically when posted in Purchase (receiving area, or quarantine when inspection "
             "is required). Release inspected stock, then put it away.", None, "fa-truck"),
        A.region_static("links", "Links", 6,
                        '<p class="af-links"><a href="f?p=&APP_ID.:30070:&SESSION.">Purchase receipts</a> · '
                        '<a href="f?p=&APP_ID.:30073:&SESSION.">Purchase inspection queue</a> · '
                        '<a href="f?p=&APP_ID.:40401:&SESSION.">Putaway</a> · <a href="f?p=&APP_ID.:40208:&SESSION.">Expected incoming</a> · '
                        '<a href="f?p=&APP_ID.:40311:&SESSION.">Material receipts</a></p>'),
        PUR.ir("receipts", "Goods receipts in stock", 10,
               DOC_LIST_SQL + " where doc_type in ('INV_GOODS_RECEIPT','QUALITY_RELEASE','SUPPLIER_RETURN') and source_module = 'PURCHASE'",
               DOC_LIST_SPEC, "doc_id", link=(40301, {"P40301_DOC_ID": "\\#DOC_ID#\\"}), sort="doc_id", pid=40400,
               default=["doc_label", "doc_no", "doc_date", "doc_status", "warehouse_code", "source_doc_no", "total_qty", "total_value"]),
        PUR.ir("quarantine", "Stock in quarantine", 20,
               "select balance_id, warehouse_code, location_code, item_code, item_name, batch_no, expiry_date, qty_on_hand, base_unit, " + CO +
               " from AFD_INV_BALANCES_V x where stock_status = 'QUARANTINE' and qty_on_hand > 0",
               "balance_id::hidden|warehouse_code:Warehouse|location_code:Location|item_code:Item|item_name:Item name|batch_no:Batch|"
               "expiry_date:Expiry:date|qty_on_hand:Quantity:num|base_unit:Unit|company_name:Company",
               "balance_id", pid=40400, no_data="Nothing in quarantine."),
    ])
    nav("inventory-receiving", "Receiving", 40, 40400)
    PUR.list_page(40401, "Putaway", "Stock still in receiving or staging areas. Open the receipt and use Create putaway, or create an "
                  "internal move.",
                  "select x.company_id || '-' || x.location_id || '-' || x.item_id || '-' || x.batch_no || '-' || x.stock_status row_key, "
                  "x.warehouse_code, x.location_code, x.item_code, x.item_name, x.batch_no, x.stock_status, x.qty_on_hand, x.unallocated_qty, "
                  "x.default_bin, x.last_receipt_doc_id, (select doc_no from AFD_INV_DOCS_V d where d.doc_id = x.last_receipt_doc_id) receipt_no, "
                  + CO + " from AFD_INV_PUTAWAY_V x",
                  "row_key::hidden|warehouse_code:Warehouse|location_code:In location|item_code:Item|item_name:Item name|batch_no:Batch|"
                  "stock_status:Status:status|qty_on_hand:Quantity:num|unallocated_qty:Free:num|default_bin:Default bin|last_receipt_doc_id::hidden|"
                  "receipt_no:Receipt|company_name:Company",
                  "row_key", icon="fa-sign-in", note="Putaway moves are internal moves: they change locations, never quantities or values.",
                  extra=[PUR.link_button("new-move", "New internal move", 10, "report", 40303, items={"P40303_DOC_TYPE": "INTERNAL_MOVE",
                                         "P40303_PURPOSE": "PUTAWAY"}, hot=True, icon="fa-plus", slot="rightOfInteractiveReportSearchBar")])
    for r in LAST[40401].members:
        if getattr(r, "ident", None) == "report":
            r.members = [m for m in r.members if getattr(m, "name", None) != "link"]
            r.add(g("link", linkColumn="customTarget", target={"page": 40301, "items": {"P40301_DOC_ID": "\\#LAST_RECEIPT_DOC_ID#\\"}},
                    linkIcon='<span class="fa fa-sign-in" aria-hidden="true" title="Open receipt"></span><span class="u-vh">Open receipt</span>'))
    A.write_page(LAST[40401])
    nav("inventory-putaway", "Putaway", 41, 40401)
    PUR.list_page(40402, "Picking", "Active reservations with allocated stock, ready to pick to the dispatch area or to issue.",
                  "select reservation_id, reservation_no, item_code, item_name, warehouse_code, batch_no, reserved_qty, allocated_qty, open_qty, "
                  "picked_lines, source_module, source_ref, expires_at, " + CO + " from AFD_INV_RESERVATIONS_V x where res_status = 'ACTIVE' and allocated_qty > 0",
                  "reservation_id::hidden|reservation_no:Reservation|item_code:Item|item_name:Item name|warehouse_code:Warehouse|batch_no:Batch|"
                  "reserved_qty:Reserved:num|allocated_qty:Allocated:num|open_qty:Open:num|picked_lines:Picked lines:num|source_module:From|"
                  "source_ref:Reference|expires_at:Expires|company_name:Company",
                  "reservation_id", open_page=40502, open_item="P40502_RESERVATION_ID", icon="fa-hand-pointer-o")
    nav("inventory-picking", "Picking", 42, 40402)
    PUR.list_page(40403, "Transfers", "Transfers between warehouses with dispatch and receipt times, quantities sent and received.",
                  "select doc_id, doc_no, doc_date, doc_status, warehouse_code, to_warehouse_code, qty_sent, qty_received, qty_sent - qty_received in_transit, "
                  "total_value, dispatched_at, received_at, lead_time_hours, " + CO + " from AFD_INV_TRANSFERS_V x",
                  "doc_id::hidden|doc_no:Number|doc_date:Date:date|doc_status:Status:status|warehouse_code:From|to_warehouse_code:To|qty_sent:Sent:num|"
                  "qty_received:Received:num|in_transit:In transit:num|total_value:Value:money|dispatched_at:Dispatched|received_at:Received|"
                  "lead_time_hours:Hours:num|company_name:Company",
                  "doc_id", open_page=40301, open_item="P40301_DOC_ID", icon="fa-exchange", sort="doc_id",
                  extra=[PUR.link_button("new-transfer", "New transfer", 10, "report", 40303, items={"P40303_DOC_TYPE": "STOCK_TRANSFER"},
                                         hot=True, icon="fa-plus", slot="rightOfInteractiveReportSearchBar")])
    nav("inventory-transfers", "Transfers", 43, 40403)
    page(40404, "Dispatch preparation", [
        head("Dispatch preparation", "Approved transfers ready to dispatch and reservations already picked to the dispatch area.", None, "fa-paper-plane-o"),
        PUR.ir("transfers", "Transfers to dispatch", 10,
               DOC_LIST_SQL + " where doc_type = 'STOCK_TRANSFER' and doc_status in ('APPROVED','SUBMITTED','DRAFT')",
               DOC_LIST_SPEC, "doc_id", link=(40301, {"P40301_DOC_ID": "\\#DOC_ID#\\"}), sort="doc_id", pid=40404, no_data="No transfers waiting.",
               default=["doc_no", "doc_date", "doc_status", "warehouse_code", "to_warehouse_code", "line_count", "total_qty"]),
        PUR.ir("picked", "Picked reservations", 20,
               "select reservation_id, reservation_no, item_code, item_name, warehouse_code, allocated_qty, open_qty, picked_lines, source_ref, " + CO +
               " from AFD_INV_RESERVATIONS_V x where res_status = 'ACTIVE' and picked_lines > 0",
               "reservation_id::hidden|reservation_no:Reservation|item_code:Item|item_name:Item name|warehouse_code:Warehouse|allocated_qty:Allocated:num|"
               "open_qty:Open:num|picked_lines:Picked lines:num|source_ref:Reference|company_name:Company",
               "reservation_id", link=(40502, {"P40502_RESERVATION_ID": "\\#RESERVATION_ID#\\"}), pid=40404, no_data="Nothing picked."),
    ])
    nav("inventory-dispatch", "Dispatch preparation", 44, 40404)
    PUR.list_page(40405, "Material requests", "Material issue requests from departments and projects. Requesters create and submit; "
                  "the warehouse posts the issue.",
                  "select doc_id, doc_no, doc_date, doc_status, warehouse_code, purpose, requested_by, line_count, total_qty, total_value, posted_at, remarks, "
                  + CO + " from AFD_INV_MATERIAL_REQ_V x",
                  "doc_id::hidden|doc_no:Number|doc_date:Date:date|doc_status:Status:status|warehouse_code:Warehouse|purpose:Purpose|"
                  "requested_by:Requested by|line_count:Lines:num|total_qty:Quantity:num|total_value:Value:money|posted_at:Issued|remarks:Remarks|company_name:Company",
                  "doc_id", open_page=40301, open_item="P40301_DOC_ID", icon="fa-inbox", sort="doc_id",
                  extra=[PUR.link_button("new-request", "New material request", 10, "report", 40303,
                                         items={"P40303_DOC_TYPE": "MATERIAL_ISSUE", "P40303_PURPOSE": "CONSUMPTION"},
                                         hot=True, icon="fa-plus", slot="rightOfInteractiveReportSearchBar")])
    nav("inventory-requests", "Material requests", 45, 40405)
    P = "P40406"
    page(40406, "Location contents", [
        head("Location contents", "Everything stored in one location.", (40111, "Locations"), "fa-th"),
        form_region("filter", "Location", 8),
        A.item(f"{P}_LOCATION_ID", "selectList", 10, "filter", "Location", **FLD,
               **sel("select location_label d, location_id r from AFD_INV_LOCATIONS_V order by 1")),
        c("dynamicAction", "loc-change", name="Show location").add(
            g("execution", sequence=10), g("when", event="change", selectionType="items", items=f"{P}_LOCATION_ID"),
            c("action", "submit", action="submitPage", *[g("settings", requestButtonName="LOC"), g("execution", sequence=10, fireOnInit=False)])),
        PUR.ir("report", "Contents", 10,
               "select balance_id, item_code, item_name, batch_no, expiry_date, stock_status, qty_on_hand, allocated_qty, base_unit "
               "from AFD_INV_BALANCES_V where location_id = :P40406_LOCATION_ID and qty_on_hand <> 0",
               "balance_id::hidden|item_code:Item|item_name:Item name|batch_no:Batch|expiry_date:Expiry:date|stock_status:Status:status|"
               "qty_on_hand:On hand:num|allocated_qty:Allocated:num|base_unit:Unit", "balance_id", pid=40406, no_data="This location is empty.")
            .add(A.cond_expr(f":{P}_LOCATION_ID is not null")),
    ])


# ----------------------------------------------------------------------------------------- reservations
def reservations():
    PUR.list_page(40500, "Reservations", "Stock reserved for a purpose (a future Sales order, a project, a transfer). Reserved stock is not "
                  "free for other issues.",
                  "select reservation_id, reservation_no, item_code, item_name, warehouse_code, batch_no, reserved_qty, allocated_qty, consumed_qty, "
                  "released_qty, open_qty, res_status, source_module, source_ref, expires_at, is_due, created_by, created_at, " + CO +
                  " from AFD_INV_RESERVATIONS_V x",
                  "reservation_id::hidden|reservation_no:Number|item_code:Item|item_name:Item name|warehouse_code:Warehouse|batch_no:Batch|"
                  "reserved_qty:Reserved:num|allocated_qty:Allocated:num|consumed_qty:Issued:num|released_qty:Released:num|open_qty:Open:num|"
                  "res_status:Status:status|source_module:From|source_ref:Reference|expires_at:Expires|is_due:Expired|created_by:By|created_at:Created|company_name:Company",
                  "reservation_id", open_page=40502, open_item="P40502_RESERVATION_ID", create_page=40501, create_label="New reservation",
                  icon="fa-bookmark", sort="reservation_id",
                  extra=[A.button("expire", "EXPIRE", "Release expired", 20, "report", slot="rightOfInteractiveReportSearchBar", icon="fa-clock-o",
                                  validate=False, confirm="Release every reservation past its expiry date?", confirm_style="warning"),
                         A.process_code("do-expire", "Release expired", 10,
                                        guarded("declare n number := 0;\nbegin\n  for c in (select company_id from AFD_INV_MY_COMPANIES_V where is_operator = 'Y' or is_admin = 'Y') loop\n"
                                                "    n := n + AFD_INV.expire_reservations(c.company_id);\n  end loop;\n"
                                                "  apex_application.g_print_success_message := n || ' reservation(s) released.';\nend;"),
                                        when_button="expire")])
    nav("inventory-reservations", "Reservations", 50, 40500)
    P = "P40501"
    wh = f"select warehouse_label d, warehouse_id r from AFD_INV_MY_WAREHOUSES_V where company_id = :{P}_COMPANY_ID and status = 'ACTIVE' order by 1"
    it = (f"select item_label d, item_id r from AFD_INV_ITEMS_V where company_id = :{P}_COMPANY_ID and status = 'ACTIVE' "
          "and stock_class not in ('SERVICE','NON_STOCK') order by 1")
    page(40501, "New reservation", [
        head("New reservation", "Reserve free stock. Without partial reservation the request is refused when not enough is free.",
             (40500, "Reservations"), "fa-bookmark"),
        form_region("inputs", "Reservation", 10),
        A.item(f"{P}_COMPANY_ID", "selectList", 10, "inputs", "Company", **REQ, **sel(MY_COMPANIES)),
        A.item(f"{P}_ITEM_ID", "selectList", 20, "inputs", "Item", **REQ, **sel(it, cascade=f"{P}_COMPANY_ID")),
        A.item(f"{P}_WAREHOUSE_ID", "selectList", 30, "inputs", "Warehouse", **REQ, **sel(wh, cascade=f"{P}_COMPANY_ID")),
        A.item(f"{P}_QTY", "numberField", 40, "inputs", "Quantity (base unit)", **REQ),
        A.item(f"{P}_BATCH_NO", "textField", 50, "inputs", "Batch (empty = any)", **FLD, validation={"maxLength": 60}),
        A.item(f"{P}_REF", "textField", 60, "inputs", "Reference (order, project, customer reference)", **FLD, validation={"maxLength": 200}),
        date_item(f"{P}_EXPIRES", 70, "inputs", "Expires on (empty = company default)"),
        A.item(f"{P}_PARTIAL", "switch", 80, "inputs", "Reserve what is free when not enough",
               settings={"useDefaults": False, "onValue": "Y", "onLabel": "Yes", "offValue": "N", "offLabel": "No"},
               default={"type": "static", "staticValue": "N"}),
        PUR.plain_hidden(f"{P}_NEW_ID", 99, "inputs", protect=False),
        PUR.plain_hidden(f"{P}_REQUEST_KEY", 98, "inputs", protect=False),
        A.process_code("init-values", "Initial values", 5,
                       company_default(f"{P}_COMPANY_ID") + f"\n:{P}_REQUEST_KEY := 'INV-RESERVE:' || rawtohex(sys_guid());", point="beforeHeader"),
        A.region_plsql("avail", "Availability", 20, f"return AFD_INV_UI.availability_html(:{P}_ITEM_ID, :{P}_WAREHOUSE_ID);",
                       items_to_submit=f"{P}_ITEM_ID,{P}_WAREHOUSE_ID", template="@/standard"),
        c("dynamicAction", "avail-refresh", name="Refresh availability").add(
            g("execution", sequence=10), g("when", event="change", selectionType="items", items=f"{P}_ITEM_ID,{P}_WAREHOUSE_ID"),
            c("action", "refresh", g("affectedElements", selectionType="region", region="@avail"), g("execution", sequence=10, fireOnInit=False),
              action="refresh")),
        A.button("reserve", "RESERVE", "Reserve", 10, "inputs", slot="next", hot=True, icon="fa-bookmark"),
        A.process_code("do-reserve", "Reserve", 10,
                       guarded(f"declare l_batch number;\nbegin\n  if :{P}_BATCH_NO is not null then\n"
                               f"    l_batch := AFD_INV.find_batch(:{P}_COMPANY_ID, :{P}_ITEM_ID, :{P}_BATCH_NO);\n"
                               f"    if l_batch is null then AFD_CORE.fail('Batch ' || :{P}_BATCH_NO || ' does not exist for this item.'); end if;\n  end if;\n"
                               f"  :{P}_NEW_ID := AFD_INV.reserve(p_item_id => :{P}_ITEM_ID, p_warehouse_id => :{P}_WAREHOUSE_ID, p_qty => :{P}_QTY,\n"
                               f"    p_source_ref => :{P}_REF, p_expires_at => case when :{P}_EXPIRES is not null then from_tz(cast(to_date(:{P}_EXPIRES, 'YYYY-MM-DD') + 1 as timestamp), 'UTC') end,\n"
                               f"    p_batch_id => l_batch, p_partial => nvl(:{P}_PARTIAL, 'N'), p_request_key => :{P}_REQUEST_KEY);\nend;"),
                       when_button="reserve", success="Stock reserved."),
        A.branch_page("goto", "Open reservation", 5, 40502, when_button="reserve", items={"P40502_RESERVATION_ID": f"&{P}_NEW_ID."}, clear="40502"),
    ])
    P = "P40502"
    R = f"{P}_RESERVATION_ID"
    can = lambda a: f"AFD_INV_UI.res_can('{a}', :{R}) = 'Y'"
    summary = """declare l clob;
begin
  for r in (select * from AFD_INV_RESERVATIONS_V where reservation_id = :P40502_RESERVATION_ID) loop
    l := '<div class="af-doc-summary"><div><span>Reservation</span><strong>' || apex_escape.html(r.reservation_no) || '</strong></div>'
      || '<div><span>Status</span><strong>' || AFD_INV_UI.status_badge(r.res_status) || '</strong></div>'
      || '<div><span>Item</span><strong>' || apex_escape.html(r.item_code || ' ' || r.item_name) || '</strong></div>'
      || '<div><span>Warehouse</span><strong>' || apex_escape.html(r.warehouse_code) || '</strong></div>'
      || '<div><span>Reserved / allocated / issued / released</span><strong>' || AFD_INV_UI.qty(r.reserved_qty) || ' / ' || AFD_INV_UI.qty(r.allocated_qty)
      || ' / ' || AFD_INV_UI.qty(r.consumed_qty) || ' / ' || AFD_INV_UI.qty(r.released_qty) || '</strong></div>'
      || '<div><span>Open</span><strong>' || AFD_INV_UI.qty(r.open_qty) || '</strong></div>'
      || '<div><span>Reference</span><strong>' || apex_escape.html(nvl(r.source_ref, '-')) || '</strong></div>'
      || '<div><span>Expires</span><strong>' || nvl(to_char(r.expires_at, 'YYYY-MM-DD'), '-') || '</strong></div></div>';
  end loop;
  return nvl(l, '<p class="af-muted">This reservation is not in your companies or warehouses.</p>');
end;"""
    members = [head("Reservation", "Allocate the reservation to locations and batches, pick it to the dispatch area, issue it or release it.",
                    (40500, "Reservations"), "fa-bookmark"),
               PUR.plain_hidden(R, 1, "summary"),
               A.region_plsql("summary", "Summary", 7, summary),
               A.region_static("actions", "Actions", 10, None, template="@/buttons-container"),
               form_region("inputs", "Quantities and reason", 12),
               A.item(f"{P}_QTY", "numberField", 10, "inputs", "Quantity (empty = everything open)", **FLD),
               A.item(f"{P}_NOTE", "textarea", 20, "inputs", "Reason (needed to release or cancel)",
                      appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#", "height": 2}, validation={"maxLength": 1000}),
               PUR.plain_hidden(f"{P}_NEW_ID", 90, "inputs", protect=False),
               *request_key(P, "inputs")]
    acts = [("allocate", "Allocate", f"AFD_INV.allocate(:{R}, :{P}_QTY);", can("ALLOCATE"), None, None),
            ("pick", "Pick to dispatch", f":{P}_NEW_ID := AFD_INV_DOC.pick_reservation(:{R}, 'INV-PICK:' || :{R} || ':' || :{P}_REQUEST_KEY);",
             can("PICK"), "Create and post a picking move of the allocated stock to the dispatch area?", True),
            ("issue", "Issue", f":{P}_NEW_ID := AFD_INV_DOC.issue_reservation(:{R}, :{P}_QTY, null, 'INV-RES-ISSUE:' || :{R} || ':' || :{P}_REQUEST_KEY);",
             can("ISSUE"), "Issue the reserved stock? A material issue is created and posted.", True),
            ("release", "Release", f"AFD_INV.release(:{R}, :{P}_QTY, :{P}_NOTE);", can("RELEASE"), "Release this reserved quantity?", None),
            ("cancel", "Cancel reservation", f"AFD_INV.cancel_reservation(:{R}, :{P}_NOTE);", can("CANCEL"), "Cancel this reservation?", None)]
    seq = 10
    for ident, lbl, code, cond, confirm, goto in acts:
        members += [A.button(ident, ident.upper(), lbl, seq, "actions", slot="next", hot=ident == "allocate", condition=A.cond_expr(cond),
                             confirm=confirm, confirm_style=PUR.confirm_style(ident), validate=False),
                    A.process_code("do-" + ident, lbl, seq, guarded(code), when_button=ident, success=lbl + " completed.")]
        if goto:
            members.append(A.branch_page("goto-" + ident, "Open document", 5, 40301, when_button=ident, items={"P40301_DOC_ID": f"&{P}_NEW_ID."},
                                         clear="40301"))
        seq += 10
    members += [
        PUR.ir("alloc", "Allocations", 20,
               f"select allocation_id, location_code, batch_no, serial_no, qty, picked, alloc_status, created_at from AFD_INV_ALLOCATIONS_V where reservation_id = :{R}",
               "allocation_id::hidden|location_code:Location|batch_no:Batch|serial_no:Serial|qty:Quantity:num|picked:Picked|alloc_status:Status:status|created_at:Allocated",
               "allocation_id", pid=40502, no_data="Not allocated yet."),
        PUR.ir("docs", "Documents", 30,
               DOC_LIST_SQL + f" where source_doc_type = 'STOCK_RESERVATION' and source_doc_id = :{R}",
               DOC_LIST_SPEC, "doc_id", link=(40301, {"P40301_DOC_ID": "\\#DOC_ID#\\"}), pid=40502, no_data="No picking or issue documents yet.",
               default=["doc_label", "doc_no", "doc_date", "doc_status", "total_qty", "total_value"]),
        A.branch_page("stay", "Stay", 10, 40502, items={R: f"&{R}."})]
    page(40502, "Reservation", members)


# ----------------------------------------------------------------------------------------- counting
def counting():
    PUR.list_page(40600, "Stock counts", "Physical, cycle, item and location counts. A freeze count snapshots the stock when it starts; "
                  "variances are posted once as a count adjustment.",
                  "select count_id, count_no, warehouse_code, count_type, count_mode, blind_count, location_code, category_name, item_code, assigned_to, "
                  "count_status, snapshot_at, line_count, counted_lines, variance_lines, variance_value, adjustment_no, adjustment_status, created_by, " + CO +
                  " from AFD_INV_COUNTS_V x",
                  "count_id::hidden|count_no:Number|warehouse_code:Warehouse|count_type:Type|count_mode:Mode|blind_count:Blind|location_code:Location|"
                  "category_name:Category|item_code:Item|assigned_to:Assigned to|count_status:Status:status|snapshot_at:Snapshot|line_count:Lines:num|"
                  "counted_lines:Counted:num|variance_lines:Variances:num|variance_value:Variance value:money|adjustment_no:Adjustment|"
                  "adjustment_status:Adjustment status:status|created_by:By|company_name:Company",
                  "count_id", open_page=40602, open_item="P40602_COUNT_ID", create_page=40601, create_label="New count", icon="fa-list-ol",
                  sort="count_id")
    nav("inventory-counts", "Stock counts", 60, 40600)
    P = "P40601"
    co = f"{P}_COMPANY_ID"
    page(40601, "New stock count", [
        head("New stock count", "The count starts immediately: a sheet is created from the stock in scope.", (40600, "Stock counts"), "fa-list-ol"),
        form_region("inputs", "Count", 10),
        A.item(f"{P}_COMPANY_ID", "selectList", 10, "inputs", "Company", **REQ, **sel(MY_COMPANIES)),
        A.item(f"{P}_WAREHOUSE_ID", "selectList", 20, "inputs", "Warehouse", **REQ,
               **sel(f"select warehouse_label d, warehouse_id r from AFD_INV_MY_WAREHOUSES_V where company_id = :{co} and status = 'ACTIVE' order by 1", cascade=co)),
        A.item(f"{P}_TYPE", "selectList", 30, "inputs", "Count type", **REQ,
               **static_sel([("Cycle count", "CYCLE"), ("Full physical count", "FULL"), ("One item", "ITEM"), ("One location", "LOCATION")])),
        A.item(f"{P}_MODE", "selectList", 40, "inputs", "Mode", **FLD,
               **static_sel([("Freeze stock while counting", "FREEZE"), ("Count while operating (snapshot)", "SNAPSHOT")], "Company default")),
        A.item(f"{P}_BLIND", "switch", 50, "inputs", "Blind count (counters do not see the expected quantity)",
               settings={"useDefaults": False, "onValue": "Y", "onLabel": "Yes", "offValue": "N", "offLabel": "No"},
               default={"type": "static", "staticValue": "Y"}),
        A.item(f"{P}_LOCATION_ID", "selectList", 60, "inputs", "Location (location count)", **FLD,
               **sel(f"select location_label d, location_id r from AFD_INV_LOCATIONS_V where warehouse_id = :{P}_WAREHOUSE_ID order by 1", cascade=f"{P}_WAREHOUSE_ID")),
        A.item(f"{P}_ITEM_ID", "selectList", 70, "inputs", "Item (item count)", **FLD,
               **sel(f"select item_label d, item_id r from AFD_INV_ITEMS_V where company_id = :{co} and stock_class not in ('SERVICE','NON_STOCK') order by 1", cascade=co)),
        A.item(f"{P}_CATEGORY_ID", "selectList", 80, "inputs", "Category (optional filter)", **FLD,
               **sel(f"select category_name d, category_id r from AFD_ITEM_CATEGORIES where company_id = :{co} order by 1", cascade=co)),
        A.item(f"{P}_ASSIGNED", "textField", 90, "inputs", "Assigned to (user name)", **FLD, validation={"maxLength": 255}),
        A.item(f"{P}_REMARKS", "textarea", 100, "inputs", "Remarks", appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#", "height": 2},
               validation={"maxLength": 1000}),
        PUR.plain_hidden(f"{P}_NEW_ID", 99, "inputs", protect=False),
        A.process_code("init-values", "Initial values", 5, company_default(co), point="beforeHeader"),
        A.button("start", "START", "Start count", 10, "inputs", slot="next", hot=True, icon="fa-play"),
        A.process_code("do-start", "Start count", 10,
                       guarded(f":{P}_NEW_ID := AFD_INV_CNT.start_count(:{co}, :{P}_WAREHOUSE_ID, :{P}_TYPE, :{P}_LOCATION_ID, :{P}_ITEM_ID, :{P}_CATEGORY_ID,\n"
                               f"  :{P}_MODE, nvl(:{P}_BLIND, 'N'), upper(trim(:{P}_ASSIGNED)), :{P}_REMARKS);"),
                       when_button="start", success="Count started."),
        A.branch_page("goto", "Open count", 5, 40602, when_button="start", items={"P40602_COUNT_ID": f"&{P}_NEW_ID."}, clear="40602"),
    ])
    P = "P40602"
    K = f"{P}_COUNT_ID"
    can = lambda a: f"AFD_INV_UI.count_can('{a}', :{K}) = 'Y'"
    summary = """declare l clob;
begin
  for k in (select * from AFD_INV_COUNTS_V where count_id = :P40602_COUNT_ID) loop
    l := '<div class="af-doc-summary"><div><span>Count</span><strong>' || apex_escape.html(k.count_no) || '</strong></div>'
      || '<div><span>Status</span><strong>' || AFD_INV_UI.status_badge(k.count_status) || '</strong></div>'
      || '<div><span>Warehouse</span><strong>' || apex_escape.html(k.warehouse_code) || '</strong></div>'
      || '<div><span>Type</span><strong>' || apex_escape.html(initcap(k.count_type) || ' · ' || initcap(k.count_mode) || case when k.blind_count = 'Y' then ' · blind' end) || '</strong></div>'
      || '<div><span>Counted</span><strong>' || k.counted_lines || ' / ' || k.line_count || '</strong></div>'
      || case when k.count_status in ('SUBMITTED','POSTED') then '<div><span>Variances</span><strong>' || k.variance_lines || ' · '
              || apex_escape.html(AFD_INV_UI.money(k.variance_value, null)) || '</strong></div>' end
      || case when k.adjustment_no is not null then '<div><span>Adjustment</span><strong><a href="' || apex_escape.html_attribute(AFD_INV_UI.doc_url('COUNT_ADJUSTMENT', k.adjustment_doc_id))
              || '">' || apex_escape.html(k.adjustment_no) || '</a> ' || AFD_INV_UI.status_badge(k.adjustment_status) || '</strong></div>' end
      || '</div>';
    if k.count_mode = 'FREEZE' and k.count_status in ('IN_PROGRESS','SUBMITTED','RECOUNT') then
      l := l || '<div class="af-callout af-callout--info"><div>Stock in this count''s scope is frozen until the count is posted or cancelled.</div></div>';
    end if;
  end loop;
  return nvl(l, '<p class="af-muted">This count is not in your companies or warehouses.</p>');
end;"""
    members = [head("Stock count", "Enter counted quantities, submit, ask for recounts where needed, then post the variance.", (40600, "Stock counts"), "fa-list-ol"),
               PUR.plain_hidden(K, 1, "summary"),
               A.region_plsql("summary", "Summary", 7, summary),
               A.region_static("actions", "Actions", 10, None, template="@/buttons-container"),
               A.region_static("note-region", "Reason", 12, None, template="@/blank-with-attributes"),
               A.item(f"{P}_NOTE", "textarea", 10, "note-region", "Reason (needed to cancel)",
                      appearance={"template": "@/optional-floating", "templateOptions": "#DEFAULT#", "height": 2}, validation={"maxLength": 1000}),
               PUR.plain_hidden(f"{P}_NEW_ID", 90, "note-region", protect=False)]
    acts = [("submit", "Submit count", f"AFD_INV_CNT.submit(:{K});", can("SUBMIT"), "Submit the counted quantities? Uncounted lines count as zero.", None),
            ("recount", "Request recount", f"AFD_INV_CNT.request_recount(:{K});", can("RECOUNT"), "Ask for a recount of the lines with a variance?", None),
            ("post", "Post variances", f":{P}_NEW_ID := AFD_INV_CNT.post_count(:{K});", can("POST"),
             "Create the count adjustment for the variances? It is approved and posted like any adjustment.", True),
            ("cancel", "Cancel count", f"AFD_INV_CNT.cancel_count(:{K}, :{P}_NOTE);", can("CANCEL"), "Cancel this count? Frozen stock is released.", None)]
    seq = 10
    for ident, lbl, code, cond, confirm, goto in acts:
        members += [A.button(ident, ident.upper(), lbl, seq, "actions", slot="next", hot=ident == "submit", condition=A.cond_expr(cond),
                             confirm=confirm, confirm_style=PUR.confirm_style(ident), validate=False),
                    A.process_code("do-" + ident, lbl, seq, guarded(code), when_button=ident, success=lbl + " completed.")]
        if goto:
            members.append(A.branch_page("goto-" + ident, "Open adjustment", 5, 40301, when_button=ident, items={"P40301_DOC_ID": f"&{P}_NEW_ID."},
                                         clear="40301"))
        seq += 10
    members += [
        print_button("print-sheet", 80, "actions", "STOCK_COUNT", K, label="Count sheet"),
        print_button("print-var", 90, "actions", "COUNT_VARIANCE", K, label="Variance report",
                     cond=f"AFD_INV_UI.status_of('COUNT', :{K}) in ('SUBMITTED','POSTED','RECOUNT')"),
        PUR.ir("lines", "Count sheet", 20,
               "select count_line_id, location_code, item_code, item_name, unit_code, batch_no, "
               "case when blind_count = 'Y' and count_status in ('IN_PROGRESS','RECOUNT') then null else snapshot_qty end expected_qty, "
               "counted_qty, recount_qty, final_qty, "
               "case when blind_count = 'Y' and count_status in ('IN_PROGRESS','RECOUNT') then null else variance_qty end variance_qty, "
               "case when blind_count = 'Y' and count_status in ('IN_PROGRESS','RECOUNT') then null else variance_value end variance_value, "
               f"line_status, counted_by, counted_at from AFD_INV_COUNT_LINES_V where count_id = :{K}",
               "count_line_id::hidden|location_code:Location|item_code:Item|item_name:Item name|unit_code:Unit|batch_no:Batch|expected_qty:Expected:num|"
               "counted_qty:Counted:num|recount_qty:Recount:num|final_qty:Final:num|variance_qty:Variance:num|variance_value:Variance value:money|"
               "line_status:Status:status|counted_by:Counted by|counted_at:Counted at",
               "count_line_id", link=(40603, {"P40603_COUNT_LINE_ID": "\\#COUNT_LINE_ID#\\", "P40603_COUNT_ID": f"&{K}."}), pid=40602,
               no_data="No lines in this count."),
        A.button("add-line", "ADD_LINE", "Add found item", 10, "lines", slot="rightOfInteractiveReportSearchBar", icon="fa-plus",
                 action="redirectThisApp", target={"page": 40604, "items": {"P40604_COUNT_ID": f"&{K}."}, "clearCache": "40604"},
                 condition=A.cond_expr(can("ENTER"))),
        PUR.refresh_on_close("lines", ident="closed-lines", reload=True),
        A.branch_page("stay", "Stay", 10, 40602, items={K: f"&{K}."})]
    page(40602, "Stock count", members)
    P = "P40603"
    PUR.action_modal(40603, "Enter count",
                     f"""declare l clob;
begin
  for x in (select * from AFD_INV_COUNT_LINES_V where count_line_id = :{P}_COUNT_LINE_ID) loop
    l := '<p><strong>' || apex_escape.html(x.item_code || ' ' || x.item_name) || '</strong> in ' || apex_escape.html(x.location_code)
      || case when x.batch_no is not null then ', batch ' || apex_escape.html(x.batch_no) end || ' (' || apex_escape.html(x.unit_code) || ')'
      || case when x.blind_count = 'N' then '. Expected ' || AFD_INV_UI.qty(x.snapshot_qty) end || '.</p>';
  end loop;
  return l;
end;""",
                     ["COUNT_LINE_ID", "COUNT_ID"],
                     [("QTY", "Counted quantity", "number", True, None)],
                     [("save", "Save count", f"AFD_INV_CNT.enter_count(:{P}_COUNT_LINE_ID, :{P}_QTY);",
                       f"AFD_INV_UI.count_can('ENTER', :{P}_COUNT_ID) = 'Y'", None, True)])
    P = "P40604"
    PUR.action_modal(40604, "Add found item",
                     "return '<p>Record stock found in a location that is not on the count sheet.</p>';",
                     ["COUNT_ID"],
                     [("ITEM_ID", "Item", "select", True,
                       sel(f"select item_label d, item_id r from AFD_INV_ITEMS_V where company_id = (select company_id from AFD_INV_COUNTS_V where count_id = :{P}_COUNT_ID) "
                           "and stock_class not in ('SERVICE','NON_STOCK') order by 1")),
                      ("LOCATION_ID", "Location", "select", True,
                       sel(f"select location_label d, location_id r from AFD_INV_LOCATIONS_V where warehouse_id = (select warehouse_id from AFD_INV_COUNTS_V where count_id = :{P}_COUNT_ID) order by 1")),
                      ("BATCH_NO", "Batch number", "text", False, {"validation": {"maxLength": 60}}),
                      ("QTY", "Counted quantity (base unit)", "number", True, None)],
                     [("add", "Add", f"declare n number;\nbegin\n  n := AFD_INV_CNT.add_line(:{P}_COUNT_ID, :{P}_ITEM_ID, :{P}_LOCATION_ID, :{P}_BATCH_NO, :{P}_QTY);\nend;",
                       f"AFD_INV_UI.count_can('ENTER', :{P}_COUNT_ID) = 'Y'", None, True)])


# ----------------------------------------------------------------------------------------- replenishment
def replenishment():
    P = "P40700"
    page(40700, "Replenishment", [
        head("Replenishment", "Reorder status from reorder level, safety stock, min/max and lead time. Recommendations are reviewed by people: "
             "approved purchase suggestions become a draft Purchase requisition, transfer suggestions a draft transfer. Nothing is ordered "
             "or sent automatically.", None, "fa-refresh"),
        form_region("calc", "Calculate", 5),
        A.item(f"{P}_COMPANY_ID", "selectList", 10, "calc", "Company", **REQ, **sel(MY_COMPANIES)),
        A.item(f"{P}_WAREHOUSE_ID", "selectList", 20, "calc", "Warehouse", **FLD,
               **sel(f"select warehouse_label d, warehouse_id r from AFD_INV_MY_WAREHOUSES_V where company_id = :{P}_COMPANY_ID order by 1",
                     "All warehouses", cascade=f"{P}_COMPANY_ID")),
        A.process_code("init-values", "Initial values", 5, company_default(f"{P}_COMPANY_ID"), point="beforeHeader"),
        A.button("calculate", "CALCULATE", "Calculate recommendations", 10, "calc", slot="next", hot=True, icon="fa-calculator"),
        A.process_code("do-calc", "Calculate", 10,
                       guarded(f"declare n number;\nbegin\n  n := AFD_INV_RPL.calculate(:{P}_COMPANY_ID, :{P}_WAREHOUSE_ID);\n"
                               "  apex_application.g_print_success_message := n || ' recommendation(s) created or refreshed.';\nend;"),
                       when_button="calculate"),
        PUR.ir("recs", "Recommendations", 10,
               "select rec_id, rec_type, alert_level, item_code, item_name, warehouse_code, source_warehouse_code, available_qty, on_order_qty, "
               "in_transit_qty, reserved_qty, reorder_level, safety_stock_qty, max_stock_qty, suggested_qty, rec_status, req_no, transfer_no, "
               "decided_by, decided_at, calc_at, " + CO + " from AFD_INV_REPLENISHMENT_V x",
               "rec_id::hidden|rec_type:Type:status|alert_level:Alert:status|item_code:Item|item_name:Item name|warehouse_code:Warehouse|"
               "source_warehouse_code:Transfer from|available_qty:Available:num|on_order_qty:On order:num|in_transit_qty:In transit:num|"
               "reserved_qty:Reserved:num|reorder_level:Reorder level:num|safety_stock_qty:Safety:num|max_stock_qty:Maximum:num|"
               "suggested_qty:Suggested:num|rec_status:Status:status|req_no:Requisition|transfer_no:Transfer|decided_by:Decided by|"
               "decided_at:Decided|calc_at:Calculated|company_name:Company",
               "rec_id", link=(40701, {"P40701_REC_ID": "\\#REC_ID#\\"}), sort="rec_id", pid=40700, no_data="No recommendations. Calculate to create them.",
               default=["rec_type", "alert_level", "item_code", "item_name", "warehouse_code", "source_warehouse_code", "available_qty",
                        "suggested_qty", "rec_status", "req_no", "transfer_no"]),
        PUR.refresh_on_close("recs", ident="closed-recs", reload=True),
        form_region("req", "Create a Purchase requisition", 20),
        A.item(f"{P}_REC_IDS", "selectMany", 10, "req", "Approved purchase recommendations",
               appearance={"template": "@/required-floating", "templateOptions": "#DEFAULT#"}, validation={"valueRequired": False},
               lov={"type": "sqlQuery", "sqlQuery": A.sql(f"select item_code || ' ' || item_name || ' @ ' || warehouse_code || ': ' || AFD_INV_UI.qty(suggested_qty) d, "
                                                           f"rec_id r from AFD_INV_REPLENISHMENT_V where company_id = :{P}_COMPANY_ID and rec_type = 'PURCHASE' "
                                                           "and rec_status = 'APPROVED' order by 1")},
               multipleValues={"type": "delimitedList", "separator": ":"},
               cascadingLov={"parentItems": f"{P}_COMPANY_ID", "itemsToSubmit": f"{P}_COMPANY_ID", "parentRequired": True}),
        PUR.plain_hidden(f"{P}_NEW_ID", 90, "req", protect=False),
        A.button("make-req", "MAKE_REQ", "Create draft requisition", 10, "req", slot="next", icon="fa-file-text-o"),
        A.process_code("do-req", "Create requisition", 20,
                       guarded(f"if :{P}_REC_IDS is null then AFD_CORE.fail('Choose at least one approved purchase recommendation.'); end if;\n"
                               f":{P}_NEW_ID := AFD_INV_RPL.to_requisition(:{P}_COMPANY_ID, replace(:{P}_REC_IDS, ':', ','));"),
                       when_button="make-req", success="Draft requisition created in Purchase."),
        A.branch_page("to-req", "Open requisition", 5, 30031, when_button="make-req", items={"P30031_REQ_ID": f"&{P}_NEW_ID."}, clear="30031"),
        PUR.ir("status", "Reorder status", 30,
               "select item_id || '-' || warehouse_id row_key, item_code, item_name, warehouse_code, free_qty, reserved_qty, in_transit_qty, on_order_qty, "
               "reorder_level, reorder_qty, safety_stock_qty, min_stock_qty, max_stock_qty, lead_time_days, alert_level, suggested_qty, " + CO +
               " from AFD_INV_REORDER_V x",
               "row_key::hidden|item_code:Item|item_name:Item name|warehouse_code:Warehouse|free_qty:Free:num|reserved_qty:Reserved:num|"
               "in_transit_qty:In transit:num|on_order_qty:On order:num|reorder_level:Reorder level:num|reorder_qty:Reorder quantity:num|"
               "safety_stock_qty:Safety:num|min_stock_qty:Minimum:num|max_stock_qty:Maximum:num|lead_time_days:Lead days:num|"
               "alert_level:Alert:status|suggested_qty:Suggested:num|company_name:Company",
               "row_key", pid=40700, no_data="No items with reorder settings."),
    ])
    for r in LAST[40700].members:
        if getattr(r, "ident", None) in ("recs",):
            pass
    nav("inventory-replenishment", "Replenishment", 70, 40700)
    P = "P40701"
    PUR.action_modal(40701, "Recommendation",
                     f"""declare l clob;
begin
  for r in (select * from AFD_INV_REPLENISHMENT_V where rec_id = :{P}_REC_ID) loop
    l := '<div class="af-doc-summary"><div><span>Type</span><strong>' || apex_escape.html(initcap(r.rec_type)) || '</strong></div>'
      || '<div><span>Item</span><strong>' || apex_escape.html(r.item_code || ' ' || r.item_name) || '</strong></div>'
      || '<div><span>Warehouse</span><strong>' || apex_escape.html(r.warehouse_code) || '</strong></div>'
      || '<div><span>Alert</span><strong>' || AFD_INV_UI.status_badge(r.alert_level) || '</strong></div>'
      || '<div><span>Suggested</span><strong>' || AFD_INV_UI.qty(r.suggested_qty) || '</strong></div>'
      || case when r.source_warehouse_code is not null then '<div><span>From</span><strong>' || apex_escape.html(r.source_warehouse_code) || '</strong></div>' end
      || '<div><span>Status</span><strong>' || AFD_INV_UI.status_badge(r.rec_status) || '</strong></div></div>';
  end loop;
  return l;
end;""",
                     ["REC_ID", "NEW_ID"],
                     [("REMARKS", "Remarks", "textarea", False, None)],
                     [("approve", "Approve", f"AFD_INV_RPL.decide(:{P}_REC_ID, 'APPROVE', :{P}_REMARKS);",
                       f"AFD_INV_UI.status_of('REC', :{P}_REC_ID) = 'NEW' and AFD_INV_UI.status_of('REC_TYPE', :{P}_REC_ID) <> 'OVERSTOCK'", None, True),
                      ("reject", "Reject", f"AFD_INV_RPL.decide(:{P}_REC_ID, 'REJECT', :{P}_REMARKS);",
                       f"AFD_INV_UI.status_of('REC', :{P}_REC_ID) in ('NEW','APPROVED')", "Reject this recommendation?", False),
                      ("dismiss", "Dismiss", f"AFD_INV_RPL.decide(:{P}_REC_ID, 'DISMISS', :{P}_REMARKS);",
                       f"AFD_INV_UI.status_of('REC', :{P}_REC_ID) in ('NEW','APPROVED')", None, False),
                      ("transfer", "Create draft transfer", f":{P}_NEW_ID := AFD_INV_RPL.to_transfer(:{P}_REC_ID);",
                       f"AFD_INV_UI.status_of('REC', :{P}_REC_ID) = 'APPROVED' and AFD_INV_UI.status_of('REC_TYPE', :{P}_REC_ID) = 'TRANSFER'",
                       "Create a draft stock transfer for this recommendation?", False)])


# ----------------------------------------------------------------------------------------- Purchase integration
def integration():
    P = "P40800"
    page(40800, "Purchase integration", [
        head("Purchase integration", "Purchase receipts, inspections, returns and landed costs reach stock through integration events, each "
             "processed exactly once. Receipts posted before the integration started are brought in only by an explicit, audited reconciliation.",
             None, "fa-plug"),
        form_region("ops", "Company", 5),
        A.item(f"{P}_COMPANY_ID", "selectList", 10, "ops", "Company", **REQ, **sel(ADMIN_COMPANIES)),
        A.process_code("init-values", "Initial values", 5,
                       f"if :{P}_COMPANY_ID is null then select min(company_id) into :{P}_COMPANY_ID from AFD_INV_MY_COMPANIES_V where is_admin = 'Y'; end if;",
                       point="beforeHeader"),
        A.button("retry", "RETRY", "Retry waiting events", 10, "ops", slot="next", icon="fa-repeat"),
        A.process_code("do-retry", "Retry waiting", 10,
                       guarded(f"declare n number;\nbegin\n  n := AFD_INV_PUR.retry_waiting(:{P}_COMPANY_ID);\n"
                               "  apex_application.g_print_success_message := n || ' event(s) processed.';\nend;"), when_button="retry"),
        PUR.ir("events", "Events from Purchase", 10,
               "select event_id, created_at, event_type, source_doc_type, source_doc_no, event_status, proc_status, proc_mode, message, inv_doc_no, "
               "inv_doc_status, attempts, processed_at, " + CO + " from AFD_INV_EVENTS_V x",
               "event_id::hidden|created_at:Created|event_type:Event|source_doc_type:Purchase document type|source_doc_no:Purchase document|"
               "event_status:Event status:status|proc_status:Inventory:status|proc_mode:Mode:status|message:Message|inv_doc_no:Stock document|"
               "inv_doc_status:Stock status:status|attempts:Attempts:num|processed_at:Processed|company_name:Company",
               "event_id", link=(40801, {"P40801_EVENT_ID": "\\#EVENT_ID#\\"}), sort="event_id", pid=40800),
        PUR.refresh_on_close("events", ident="closed-events", reload=True),
        PUR.ir("recon", "Receipt reconciliation", 20,
               "select receipt_line_id, receipt_no, receipt_date, receipt_status, item_code, item_name, pur_received_base, pur_returned_base, "
               "inv_received_base, inv_returned_base, recon_state, receipt_id, " + CO + " from AFD_INV_RECEIPT_RECON_V x",
               "receipt_line_id::hidden|receipt_no:Receipt|receipt_date:Date:date|receipt_status:Receipt status:status|item_code:Item|item_name:Item name|"
               "pur_received_base:Received (Purchase):num|pur_returned_base:Returned (Purchase):num|inv_received_base:Received (stock):num|"
               "inv_returned_base:Returned (stock):num|recon_state:State:status|receipt_id::hidden|company_name:Company",
               "receipt_line_id", pid=40800, sort="receipt_line_id"),
        A.region_plsql("preview", "Historical receipts not in stock", 30,
                       f"""declare l clob; n pls_integer := 0;
begin
  l := '<p>Receipts posted while the integration was off or before it started. Bringing one in creates a draft goods receipt, once per receipt, with an audit record; it enters stock when that draft is approved and posted.</p>'
    || '<table class="af-table"><thead><tr><th>Receipt</th><th>Date</th><th class="u-tR">Lines</th><th class="u-tR">Quantity</th></tr></thead><tbody>';
  for r in (select * from AFD_INV_PUR_RECON_V where company_id = :{P}_COMPANY_ID order by receipt_date, receipt_id) loop
    n := n + 1;
    l := l || '<tr><td>' || apex_escape.html(r.receipt_no) || '</td><td>' || to_char(r.receipt_date, 'YYYY-MM-DD') || '</td><td class="u-tR">'
           || r.lines || '</td><td class="u-tR">' || AFD_INV_UI.qty(r.qty) || '</td></tr>';
  end loop;
  if n = 0 then l := l || '<tr><td colspan="4" class="af-muted">Nothing to reconcile.</td></tr>'; end if;
  return l || '</tbody></table>';
end;""", template="@/standard", items_to_submit=f"{P}_COMPANY_ID"),
        A.region_static("rec-actions", "Reconcile", 31, None, template="@/buttons-container"),
        PUR.link_button("reconcile", "Bring a receipt into stock", 10, "rec-actions", 40802, items={"P40802_COMPANY_ID": f"&{P}_COMPANY_ID."},
                        icon="fa-check", condition=A.cond_expr(f"AFD_INV_UI.status_of('RECON_PENDING', :{P}_COMPANY_ID) = 'Y'")),
        PUR.refresh_on_close("rec-actions", ident="closed-rec", reload=True),
    ])
    nav("inventory-integration", "Purchase integration", 80, 40800)
    P = "P40801"
    PUR.action_modal(40801, "Integration event",
                     f"""declare l clob;
begin
  for e in (select * from AFD_INV_EVENTS_V where event_id = :{P}_EVENT_ID) loop
    l := '<div class="af-doc-summary"><div><span>Event</span><strong>' || apex_escape.html(e.event_type) || '</strong></div>'
      || '<div><span>Purchase document</span><strong>' || apex_escape.html(e.source_doc_no) || '</strong></div>'
      || '<div><span>Inventory</span><strong>' || AFD_INV_UI.status_badge(nvl(e.proc_status, 'PENDING')) || '</strong></div>'
      || '<div><span>Attempts</span><strong>' || nvl(e.attempts, 0) || '</strong></div></div>'
      || case when e.message is not null then '<p>' || apex_escape.html(e.message) || '</p>' end
      || case when e.inv_doc_no is not null then '<p>Stock document: ' || apex_escape.html(e.inv_doc_no) || '</p>' end;
  end loop;
  return l;
end;""",
                     ["EVENT_ID"], [],
                     [("retry", "Retry", f"AFD_INV_PUR.retry_event(:{P}_EVENT_ID);",
                       f"AFD_INV_UI.status_of('EVENT', :{P}_EVENT_ID) in ('WAITING','FAILED')", None, True)])
    P = "P40802"
    PUR.action_modal(40802, "Bring a receipt into stock",
                     "return '<p>A draft goods receipt is created from the receipt as it stands in Purchase (received less returned). Check it, then "
                     "submit, approve and post it like any stock document. This is recorded in the audit trail and can be done only once per receipt.</p>';",
                     ["COMPANY_ID"],
                     [("RECEIPT_ID", "Receipt", "select", True,
                       sel(f"select receipt_no || ' - ' || to_char(receipt_date, 'YYYY-MM-DD') d, receipt_id r from AFD_INV_PUR_RECON_V "
                           f"where company_id = :{P}_COMPANY_ID order by receipt_date")),
                      ("REASON", "Reason", "textarea", True, None)],
                     [("apply", "Bring into stock", f"declare n number;\nbegin\n  n := AFD_INV_PUR.reconcile_apply(:{P}_COMPANY_ID, :{P}_RECEIPT_ID, :{P}_REASON);\nend;",
                       None, "Create a draft goods receipt for this historical receipt?", True)])


# ----------------------------------------------------------------------------------------- reports
def reports():
    rows = [(40210, "Valuation", "Stock value by warehouse, category and item.", "fa-money"),
            (40901, "Ageing", "On-hand quantity by age band.", "fa-hourglass-half"),
            (40902, "Slow, non-moving and dead stock", "Idle days since the last issue.", "fa-pause-circle-o"),
            (40903, "ABC analysis", "Items by share of issue value.", "fa-sort-amount-desc"),
            (40904, "Turnover", "Issue value against stock value; days of cover.", "fa-retweet"),
            (40905, "Trends", "Monthly inbound and outbound value and quantity.", "fa-line-chart"),
            (40906, "Expiry", "Near-expiry and expired stock.", "fa-calendar-times-o"),
            (40907, "Exceptions and reconciliation", "Negative balances and ledger-to-balance checks.", "fa-balance-scale"),
            (40908, "Warehouse occupancy", "Locations used and capacity.", "fa-building-o"),
            (40909, "Transfer performance", "Dispatch to receipt times and quantities.", "fa-exchange"),
            (40910, "In transit", "Stock between warehouses.", "fa-truck"),
            (40911, "Finance value events", "Stock value changes handed to Finance (no postings made).", "fa-bank"),
            (40912, "Document history", "Every action on Inventory documents.", "fa-history"),
            (40913, "Audit trail", "Row changes on Inventory tables.", "fa-shield"),
            (40914, "KPI definitions", "How each figure is calculated.", "fa-info-circle"),
            (40203, "Stock ledger", "Every posted movement.", "fa-book"),
            (40800, "Purchase receipt reconciliation", "Purchase against stock, per receipt line.", "fa-plug"),
            (40204, "Batch trace", "Open a batch to trace it.", "fa-tags")]
    page(40900, "Inventory reports", [
        head("Reports and analytics", "Reports on live Inventory data. Use Actions on any report to filter, group, chart, pivot or download "
             "(CSV, Excel, PDF); download needs export permission.", None, "fa-bar-chart"),
        A.region_static("cards", "Reports", 10, cards(rows))])
    nav("inventory-reports", "Reports and analytics", 95, 40900)
    crumb = (40900, "Reports and analytics")

    def rep(pid, title, desc, sql, spec, pk, icon, **kw):
        PUR.list_page(pid, title, desc, sql, spec, pk, crumb=crumb, icon=icon, **kw)

    rep(40901, "Stock ageing", "Quantity on hand by age of receipt (FIFO receipt layers), with value and average age.",
        "select x.item_id || '-' || x.warehouse_id row_key, x.warehouse_code, x.item_code, x.item_name, x.qty_0_30, x.qty_31_60, x.qty_61_90, "
        "x.qty_91_180, x.qty_over_180, x.qty_total, x.value_total, x.avg_age_days, " + CO + " from AFD_INV_AGEING_V x",
        "row_key::hidden|warehouse_code:Warehouse|item_code:Item|item_name:Item name|qty_0_30:0-30 days:num|qty_31_60:31-60:num|qty_61_90:61-90:num|"
        "qty_91_180:91-180:num|qty_over_180:Over 180:num|qty_total:Total:num|value_total:Value:money|avg_age_days:Average age (days):num|company_name:Company",
        "row_key", "fa-hourglass-half")
    rep(40902, "Slow, non-moving and dead stock", "Classes from idle days since the last issue (company settings: slow-moving and non-moving days; "
        "dead = no issue ever).",
        "select x.item_id || '-' || x.warehouse_id row_key, x.warehouse_code, x.item_code, x.item_name, x.on_hand_qty, x.stock_value, "
        "x.last_issue_date, x.last_receipt_date, x.idle_days, x.movement_class, " + CO + " from AFD_INV_MOVEMENT_CLASS_V x",
        "row_key::hidden|warehouse_code:Warehouse|item_code:Item|item_name:Item name|on_hand_qty:On hand:num|stock_value:Value:money|"
        "last_issue_date:Last issue:date|last_receipt_date:Last receipt:date|idle_days:Idle days:num|movement_class:Class:status|company_name:Company",
        "row_key", "fa-pause-circle-o")
    rep(40903, "ABC analysis", "Items ranked by issue value over the last 365 days: A = first 80 %, B = next 15 %, C = the rest.",
        "select x.item_id, x.item_code, x.item_name, x.issue_value, x.cum_pct, x.abc_class, " + CO + " from AFD_INV_ABC_V x",
        "item_id::hidden|item_code:Item|item_name:Item name|issue_value:Issue value:money|cum_pct:Cumulative %:num|abc_class:Class:status|company_name:Company",
        "item_id", "fa-sort-amount-desc", sort="issue_value")
    rep(40904, "Stock turnover", "Turnover = issue value (365 days) / current stock value. Days of cover = on hand / average daily issue.",
        "select x.item_id, x.item_code, x.item_name, x.stock_value, x.on_hand_qty, x.issue_value_365, x.issue_qty_365, x.turnover_ratio, "
        "x.days_of_cover, " + CO + " from AFD_INV_TURNOVER_V x",
        "item_id::hidden|item_code:Item|item_name:Item name|stock_value:Stock value:money|on_hand_qty:On hand:num|issue_value_365:Issued value (365 d):money|"
        "issue_qty_365:Issued quantity:num|turnover_ratio:Turnover:num|days_of_cover:Days of cover:num|company_name:Company",
        "item_id", "fa-retweet")
    rep(40905, "Inventory trends", "Monthly inbound and outbound movements by warehouse.",
        "select x.warehouse_id || '-' || x.period row_key, x.period, x.warehouse_code, x.inbound_qty, x.outbound_qty, x.inbound_value, "
        "x.outbound_value, x.movements, " + CO + " from AFD_INV_TRENDS_V x",
        "row_key::hidden|period:Month|warehouse_code:Warehouse|inbound_qty:In quantity:num|outbound_qty:Out quantity:num|inbound_value:In value:money|"
        "outbound_value:Out value:money|movements:Movements:num|company_name:Company",
        "row_key", "fa-line-chart", sort="period")
    rep(40906, "Expiry", "Batches expired or expiring within the company's near-expiry days. Expired stock cannot be issued; move it with an "
        "expiry movement and write it off or return it.",
        "select x.batch_id || '-' || x.warehouse_id || '-' || x.location_code || '-' || x.stock_status row_key, x.warehouse_code, x.location_code, "
        "x.item_code, x.item_name, x.batch_no, x.expiry_date, x.days_to_expiry, x.expiry_state, x.stock_status, x.qty_on_hand, x.est_value, "
        "x.batch_id, " + CO + " from AFD_INV_NEAR_EXPIRY_V x",
        "row_key::hidden|warehouse_code:Warehouse|location_code:Location|item_code:Item|item_name:Item name|batch_no:Batch|expiry_date:Expiry:date|"
        "days_to_expiry:Days left:num|expiry_state:State:status|stock_status:Stock status:status|qty_on_hand:On hand:num|est_value:Value:money|"
        "batch_id::hidden|company_name:Company",
        "row_key", "fa-calendar-times-o", sort="expiry_date",
        extra=[PUR.link_button("new-expiry", "New expiry movement", 10, "report", 40303, items={"P40303_DOC_TYPE": "EXPIRY_MOVEMENT"},
                               icon="fa-plus", slot="rightOfInteractiveReportSearchBar")])
    P = "P40907"
    page(40907, "Exceptions and reconciliation", [
        head("Exceptions and reconciliation", "Negative balances (only possible where a company allows negative stock) and the check that the "
             "ledger, balances, positions, cost layers, serials and reservations agree.", crumb, "fa-balance-scale"),
        form_region("co", "Company", 5),
        A.item(f"{P}_COMPANY_ID", "selectList", 10, "co", "Company", **REQ, **sel(MY_COMPANIES)),
        A.process_code("init-values", "Initial values", 5, company_default(f"{P}_COMPANY_ID"), point="beforeHeader"),
        c("dynamicAction", "co-change", name="Refresh").add(
            g("execution", sequence=10), g("when", event="change", selectionType="items", items=f"{P}_COMPANY_ID"),
            c("action", "submit", action="submitPage", *[g("settings", requestButtonName="CO"), g("execution", sequence=10, fireOnInit=False)])),
        A.region_plsql("check", "Reconciliation", 10,
                       f"""declare j clob; l clob;
  procedure row(p_label varchar2, p_key varchar2) is
    v varchar2(20) := json_value(j, '$.' || p_key);
  begin
    l := l || '<tr><td>' || apex_escape.html(p_label) || '</td><td>' || AFD_INV_UI.status_badge(case when v = '0' then 'MATCHED' else 'DIFFERENCE' end)
           || '</td><td class="u-tR">' || apex_escape.html(v) || '</td></tr>';
  end;
begin
  if :{P}_COMPANY_ID is null then return null; end if;
  j := AFD_INV.reconcile_json(:{P}_COMPANY_ID);
  l := '<table class="af-table"><thead><tr><th>Check</th><th>Result</th><th class="u-tR">Differences</th></tr></thead><tbody>';
  row('Ledger against stock balances', 'ledger_vs_balances');
  row('Stock balances against item positions', 'balances_vs_positions');
  row('Ledger value against stock value', 'ledger_vs_value');
  row('Cost layers against stock value (FIFO)', 'layers_vs_value');
  row('Serial numbers against stock balances', 'serials_vs_balances');
  row('Reservations against reserved quantities', 'reservations_vs_positions');
  return l || '</tbody></table><p><strong>' || case when json_value(j, '$.reconciled') = 'true' then 'Everything reconciles.'
                                                     else 'Differences found: investigate before relying on the figures.' end || '</strong></p>';
end;""", template="@/standard", items_to_submit=f"{P}_COMPANY_ID"),
        PUR.ir("negative", "Negative balances", 20,
               "select balance_id, warehouse_code, location_code, item_code, item_name, batch_no, stock_status, qty_on_hand, base_unit, updated_at "
               f"from AFD_INV_NEGATIVE_V where company_id = :{P}_COMPANY_ID",
               "balance_id::hidden|warehouse_code:Warehouse|location_code:Location|item_code:Item|item_name:Item name|batch_no:Batch|"
               "stock_status:Status:status|qty_on_hand:Quantity:num|base_unit:Unit|updated_at:Updated", "balance_id", pid=40907, no_data="No negative balances."),
        PUR.ir("detail", "Item and warehouse check", 30,
               "select item_id || '-' || warehouse_id row_key, warehouse_code, item_code, item_name, costing_method, position_qty, balance_qty, ledger_qty, "
               "layer_qty, position_value, ledger_value, layer_value, case when position_qty = balance_qty and balance_qty = ledger_qty "
               "and position_value = ledger_value then 'MATCHED' else 'DIFFERENCE' end check_state "
               f"from AFD_INV_RECON_V where company_id = :{P}_COMPANY_ID",
               "row_key::hidden|warehouse_code:Warehouse|item_code:Item|item_name:Item name|costing_method:Costing|position_qty:Position quantity:num|"
               "balance_qty:Balance quantity:num|ledger_qty:Ledger quantity:num|layer_qty:Layer quantity:num|position_value:Position value:money|"
               "ledger_value:Ledger value:money|layer_value:Layer value:money|check_state:Check:status", "row_key", pid=40907),
    ])
    rep(40908, "Warehouse occupancy", "Locations holding stock and capacity used (where capacity is recorded).",
        "select x.warehouse_id, x.warehouse_code, x.warehouse_name, x.locations, x.occupied_locations, x.qty_on_hand, x.capacity_qty, x.capacity_pct, "
        "x.stock_value, " + CO + " from AFD_INV_OCCUPANCY_V x",
        "warehouse_id::hidden|warehouse_code:Warehouse|warehouse_name:Name|locations:Locations:num|occupied_locations:Used:num|qty_on_hand:On hand:num|"
        "capacity_qty:Capacity:num|capacity_pct:Capacity used %:num|stock_value:Value:money|company_name:Company",
        "warehouse_id", "fa-building-o")
    rep(40909, "Transfer performance", "Hours from dispatch to the last receipt and quantity received against sent.",
        "select x.doc_id, x.doc_no, x.warehouse_code, x.to_warehouse_code, x.doc_status, x.dispatched_at, x.received_at, x.lead_time_hours, x.qty_sent, "
        "x.qty_received, round(100 * x.qty_received / nullif(x.qty_sent, 0), 1) fill_pct, " + CO + " from AFD_INV_TRANSFERS_V x",
        "doc_id::hidden|doc_no:Transfer|warehouse_code:From|to_warehouse_code:To|doc_status:Status:status|dispatched_at:Dispatched|received_at:Received|"
        "lead_time_hours:Hours:num|qty_sent:Sent:num|qty_received:Received:num|fill_pct:Received %:num|company_name:Company",
        "doc_id", "fa-exchange", open_page=40301, open_item="P40301_DOC_ID")
    rep(40910, "Stock in transit", "Stock dispatched from one warehouse and not yet received by the other.",
        "select x.item_id || '-' || x.warehouse_id row_key, x.warehouse_code, x.item_code, x.item_name, x.in_transit_qty, x.base_unit, x.avg_cost, " + CO +
        " from AFD_INV_STOCK_V x where x.in_transit_qty <> 0",
        "row_key::hidden|warehouse_code:Receiving warehouse|item_code:Item|item_name:Item name|in_transit_qty:In transit:num|base_unit:Unit|"
        "avg_cost:Unit cost:num|company_name:Company", "row_key", "fa-truck")
    rep(40911, "Finance value events", "Stock value changes recorded for Finance. Finance is not installed: nothing is posted to any ledger.",
        "select x.event_id, x.created_at, x.event_type, x.source_doc_type, x.source_doc_no, x.status, x.created_by, "
        "json_value(x.payload, '$.total_value' returning number) total_value, json_value(x.payload, '$.currency') currency_code, "
        "dbms_lob.substr(x.payload, 400, 1) payload, " + CO + " from AFD_INTEGRATION_EVENTS x where x.source_module = 'INVENTORY' "
        "and x.target_module = 'FINANCE' and x." + MINE,
        "event_id::hidden|created_at:Created|event_type:Event|source_doc_type:Document type|source_doc_no:Document|status:Status:status|created_by:By|"
        "total_value:Value:money|currency_code:Currency|payload:Payload|company_name:Company", "event_id", "fa-bank", sort="event_id")
    rep(40912, "Inventory document history", "Every status change and action on Inventory documents.",
        "select history_id, performed_at, doc_type, doc_no, action, from_status, to_status, remarks, performed_by, doc_id, "
        "'<a href=\"' || apex_escape.html_attribute(AFD_INV_UI.doc_url(doc_type, doc_id)) || '\">Open</a>' open_doc, " + CO + " from AFD_INV_HISTORY_V x",
        "history_id::hidden|performed_at:When|doc_type:Document type|doc_no:Document|action:Action|from_status:From:status|to_status:To:status|"
        "remarks:Remarks|performed_by:By|doc_id::hidden|open_doc:Open:html|company_name:Company", "history_id", "fa-history", sort="history_id")
    rep(40913, "Inventory audit trail", "Row changes on Inventory tables and shared masters for companies you administer in Inventory.",
        "select x.audit_id, x.changed_at, x.table_name, x.row_pk, x.operation, x.row_version, x.changed_by, " + CO +
        " from AFD_AUDIT_TRAIL x where x." + MINE + " and AFD_INV.has_cap_y(x.company_id, 'ADMIN') = 'Y' and (x.table_name like 'AFD\\_INV\\_%' escape '\\' "
        "or x.table_name in ('AFD_ITEMS','AFD_WAREHOUSES','AFD_STORAGE_LOCATIONS','AFD_SEC_USER_ACCESS'))",
        "audit_id::hidden|changed_at:When|table_name:Table|row_pk:Record|operation:Operation|row_version:Version:num|changed_by:By|company_name:Company",
        "audit_id", "fa-shield", sort="audit_id")
    kpi = [("Stock value", "Sum of stock value over item positions (FIFO: remaining cost layers; moving average: quantity x average cost), "
            "in the company valuation currency. In-transit stock is valued at the receiving warehouse."),
           ("On hand", "Available + quarantine + rejected + damaged + blocked + expired quantity in base units (in transit excluded)."),
           ("Free", "Available - reserved. Only free stock can be issued or newly reserved."),
           ("Expected", "Open purchase order quantity not yet received (issued orders) plus quantity in transit to the warehouse."),
           ("Low stock / out of stock", "Below reorder level (or minimum) after safety stock; out of stock = free quantity 0 or less."),
           ("Near expiry", "Batches with stock whose expiry date is within the company's near-expiry days; expired = expiry date passed."),
           ("Ageing", "On-hand quantity split by the receipt date of the remaining cost layers: 0-30, 31-60, 61-90, 91-180, over 180 days."),
           ("Slow, non-moving, dead", "Idle days since the last issue: slow from the company's slow-moving days, non-moving from its "
            "non-moving days, dead when the item was never issued."),
           ("ABC class", "Items ordered by issue value of the last 365 days: A up to 80 % cumulative, B up to 95 %, C the rest."),
           ("Turnover", "Issue value of the last 365 days divided by current stock value. Days of cover = on hand / (issued quantity / 365)."),
           ("Occupancy", "Locations holding stock / active stock locations; capacity used = on hand / recorded capacity."),
           ("Transfer lead time", "Hours from dispatch to the last receipt of the transfer."),
           ("Count variance", "Final counted quantity (recount when entered) - snapshot quantity, valued at the snapshot unit cost."),
           ("Reconciliation", "Ledger totals = stock balances = item positions; ledger value = position value; FIFO layer value = position value; "
            "serials in stock = serial-tracked balances; active reservations = reserved quantities.")]
    page(40914, "Inventory KPI definitions", [
        head("KPI definitions", "How the Inventory figures are calculated. Every figure comes from posted documents and the stock ledger.", crumb, "fa-info-circle"),
        A.region_static("defs", "Definitions", 10,
                        '<dl class="af-defs">' + "".join(f"<dt>{esc(k)}</dt><dd>{esc(v)}</dd>" for k, v in kpi) + "</dl>")])


def print_page():
    P = "P40950"
    lang_lov = ("select distinct t.language_code d, t.language_code r from AFD_CFG_DOCUMENT_TEMPLATES t "
                "where t.status = 'ACTIVE' and t.template_type = :P40950_DOC_TYPE "
                "and t.company_id in (select company_id from AFD_INV_MY_COMPANIES_V) order by 1")
    page(40950, "Inventory print", [
        A.region_static("buttons", "Buttons", 5, None, template="@/buttons-container", css="af-no-print"),
        PUR.plain_hidden(f"{P}_DOC_TYPE", 1, "buttons"),
        PUR.plain_hidden(f"{P}_DOC_ID", 2, "buttons"),
        A.item(f"{P}_LANG", "selectList", 3, "buttons", "Template language", **FLD, **sel(lang_lov, "Session language")),
        A.region_plsql("back", "Back", 6,
                       "declare u varchar2(4000);\nbegin\n"
                       "  u := case when :P40950_DOC_TYPE = 'STOCK_VALUATION' then apex_page.get_url(p_page => 40210)\n"
                       "            when :P40950_DOC_TYPE in ('STOCK_COUNT','COUNT_VARIANCE') then AFD_INV_UI.doc_url('STOCK_COUNT', :P40950_DOC_ID)\n"
                       "            when :P40950_DOC_TYPE = 'BATCH_TRACE' then AFD_INV_UI.doc_url('BATCH', :P40950_DOC_ID)\n"
                       "            else apex_page.get_url(p_page => 40301, p_items => 'P40301_DOC_ID', p_values => :P40950_DOC_ID) end;\n"
                       "  return '<a class=\"t-Button t-Button--noUI af-no-print\" href=\"' || apex_escape.html_attribute(u) || '\">Back</a>';\nend;",
                       css="af-no-print"),
        A.region_plsql("doc", "Document", 10, "return AFD_INV_PRINT.page_html(:P40950_DOC_TYPE, :P40950_DOC_ID, :P40950_LANG);",
                       items_to_submit=f"{P}_LANG"),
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
