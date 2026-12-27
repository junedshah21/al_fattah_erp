"""Navigation pass (phase B): functional groups, current-entry highlighting and breadcrumbs.

regroup(nav)            puts the long module menus into functional groups. Each group opens its first screen; every
                        existing entry keeps its identifier, label, icon and target, and only moves under its group.
mark_current(nav, app)  makes each entry current on the pages whose breadcrumb points to it (a supplier page
                        highlights Suppliers), in addition to its own target page.
add_crumbs(nav, app)    gives full pages without a breadcrumb one built from the menu tree.
"""
import re
from apxw import Comp, Group, c, g

# module -> [(group ident, label, icon, [entry idents])]; groups of one entry are not made.
GROUPS = {
    "purchase": [
        ("purchase-g-overview", "Overview", "fa-dashboard", ["purchase-home", "purchase-inbox", "purchase-reports"]),
        ("purchase-g-suppliers", "Suppliers", "fa-users", ["purchase-suppliers", "purchase-asl"]),
        ("purchase-g-sourcing", "Requisitions and sourcing", "fa-search",
         ["purchase-reqs", "purchase-sourcing", "purchase-rfq", "purchase-contracts"]),
        ("purchase-g-orders", "Orders", "fa-file-text-o", ["purchase-po", "purchase-delivery", "purchase-shipments"]),
        ("purchase-g-receiving", "Receiving and quality", "fa-truck",
         ["purchase-receive", "purchase-receipts", "purchase-inspection", "purchase-returns", "purchase-landed"]),
        ("purchase-g-invoicing", "Invoicing and payment", "fa-money",
         ["purchase-invoices", "purchase-exceptions", "purchase-notes", "purchase-advances"]),
    ],
    "sales": [
        ("sales-g-overview", "Overview", "fa-dashboard", ["sales-home", "sales-360", "sales-inbox", "sales-reports"]),
        ("sales-g-customers", "Customers and credit", "fa-users", ["sales-customers", "sales-credit"]),
        ("sales-g-presales", "Enquiries, quotations and pricing", "fa-tags",
         ["sales-enquiries", "sales-quotes", "sales-contracts", "sales-pricing"]),
        ("sales-g-orders", "Orders and fulfilment", "fa-truck",
         ["sales-orders", "sales-backorders", "sales-picking", "sales-deliveries"]),
        ("sales-g-billing", "Billing and returns", "fa-file-text-o",
         ["sales-invoices", "sales-notes", "sales-gst", "sales-returns"]),
    ],
    "inventory": [
        ("inventory-g-overview", "Overview", "fa-dashboard",
         ["inventory-home", "inventory-scan", "inventory-inbox", "inventory-pending", "inventory-notifications",
          "inventory-reports"]),
        ("inventory-g-operations", "Warehouse operations", "fa-truck",
         ["inventory-receiving", "inventory-putaway", "inventory-picking", "inventory-transfers", "inventory-dispatch"]),
        ("inventory-g-planning", "Planning and control", "fa-calendar-check-o",
         ["inventory-requests", "inventory-reservations", "inventory-counts", "inventory-replenishment"]),
    ],
    "finance": [
        ("fin-g-overview", "Overview", "fa-dashboard", ["fin-home", "fin-inbox", "fin-reports"]),
        ("fin-g-accounting", "Accounting", "fa-book", ["fin-journals-group", "fin-vouchers", "fin-open-items"]),
        ("fin-g-control", "Control and close", "fa-check-square-o", ["fin-monitor", "fin-close"]),
    ],
}


def _group(comp, name):
    for m in comp.members:
        if isinstance(m, Group) and m.name == name:
            return m
    return None


def entries(nav):
    return [m for m in nav.members if isinstance(m, Comp) and m.kind == "entry"]


def target(e):
    lk = _group(e, "link")
    t = lk.props.get("target") if lk else None
    return t.get("page") if isinstance(t, dict) and isinstance(t.get("page"), int) else None


def parent(e):
    lay = _group(e, "layout")
    p = lay.props.get("parentEntry") if lay else None
    return p[1:] if p else None


def _is_group(e):
    cur = _group(e, "isCurrent")
    return cur is not None and cur.props.get("type") == "never"


def regroup(nav):
    by_id = {e.ident: e for e in entries(nav)}
    made = 0
    for module, groups in GROUPS.items():
        for gid, label, icon, members in groups:
            kids = [by_id[m] for m in members if m in by_id and parent(by_id[m]) == module]
            if len(kids) != len(members):
                raise SystemExit(f"ui_nav: group {gid} expects {members} directly under {module}")
            seq = min(int(_group(k, "layout").props["sequence"]) for k in kids)
            grp = c("entry", gid, label=label)
            grp.add(g("icon", imageIconCssClasses=icon), g("layout", sequence=seq, parentEntry=f"@{module}"),
                    g("link", target={"page": target(kids[0])}),
                    g("isCurrent", type="never"))
            nav.members.insert(nav.members.index(kids[0]), grp)
            for k in kids:
                _group(k, "layout").props["parentEntry"] = f"@{gid}"
            made += 1
    return made


def _crumb_pages(text):
    m = re.search(r'af-crumbs" aria-label="Breadcrumb">(.*?)</nav>', text)
    return [int(x) for x in re.findall(r"f\?p=&APP_ID\.:(\d+):", m.group(1))] if m else []


def mark_current(nav, app):
    """isCurrent = the entry's own page plus every page whose last breadcrumb link is that page."""
    by_page = {}
    for e in entries(nav):
        p = target(e)
        if p is not None and _group(e, "isCurrent") is None:
            by_page.setdefault(p, []).append(e)
    owned = {p: {p} for p in by_page}
    for f in (app / "pages").glob("*.apx"):
        pid = int(f.name.split("-")[0][1:])
        crumbs = [p for p in _crumb_pages(f.read_text()) if p in by_page]
        if crumbs and pid not in by_page:
            owned[crumbs[-1]].add(pid)
    n = 0
    for p, es in by_page.items():
        if len(owned[p]) > 1:
            for e in es:
                e.add(g("isCurrent", type="pages", pages=sorted(owned[p])))
                n += 1
    return n


def add_crumbs(nav, app, esc):
    """Breadcrumb for a full page that is a menu target without one: its menu ancestors that open another page."""
    es = {e.ident: e for e in entries(nav)}
    first = {}
    for e in entries(nav):
        if target(e) is not None and not _is_group(e):
            first.setdefault(target(e), e)
    done = []
    for f in sorted((app / "pages").glob("*.apx")):
        text = f.read_text()
        pid = int(f.name.split("-")[0][1:])
        if "af-crumbs" in text or "pageMode: modalDialog" in text or pid not in first:
            continue
        if text.count('<div class="af-page-head__text"><h1>') != 1:
            continue
        chain, e = [], first[pid]
        while parent(e):
            e = es[parent(e)]
            if target(e) not in (None, pid) and not _is_group(e):
                chain.append(e)
        chain.reverse()
        if not chain:
            continue
        sep = '<span aria-hidden="true"> / </span>'
        nav_html = ('<nav class="af-crumbs" aria-label="Breadcrumb">'
                    + sep.join(f'<a href="f?p=&APP_ID.:{target(x)}:&SESSION.">{esc(x.props["label"])}</a>' for x in chain)
                    + "</nav>")
        f.write_text(text.replace('<div class="af-page-head__text"><h1>', '<div class="af-page-head__text">' + nav_html + "<h1>"))
        done.append(pid)
    return done
