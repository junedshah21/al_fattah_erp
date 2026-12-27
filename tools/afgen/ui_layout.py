"""Global page layout pass (phase B), applied to every generated page in apexgen.write_page.

size(page) lays out the visible items of every region on one column system and packs them left to right on the
12-column grid, in their sequence:

  cell  = 3 columns (four cells across) in regions at least 1000 px wide, 4 (three across) from 780 px, else 6
          (two across); the width is the dialog width for modal pages and 1200 px for normal pages, times the
          region's own column span;
  span  = one cell; two cells for notes, text longer than 200 characters and labels longer than a cell;
          the whole row for option lists and uploads. A new row starts when the row is full.

Hidden items and regions that place items in explicit columns are left exactly as they are. Only layout.columnSpan and layout.startNewRow are written (see tools/ui/semantic_compare.py,
which checks that nothing else changes).
"""
from apxw import Comp, Group


def groups(comp):
    out = {}
    for m in comp.members:
        if isinstance(m, Group):
            out.setdefault(m.name, {}).update({k: v for k, v in m.props.items() if v is not None})
    return out


def kids(comp, kind=None):
    for m in comp.members:
        if isinstance(m, Comp):
            if kind is None or m.kind == kind:
                yield m
            yield from kids(m, kind)


PAGE_WIDTH = 1200
ACTION_BUTTONS = ("SHOW", "SEARCH", "ASK", "FILTER", "APPLY", "GO")
MULTI = ("selectMany", "richTextEditor", "fileUpload", "shuttle", "checkbox", "radioGroup")


def _prop(comp, group, key):
    for m in comp.members:
        if isinstance(m, Group) and m.name == group and m.props.get(key) is not None:
            return m.props[key]
    return None


def _layout(comp):
    for m in comp.members:
        if isinstance(m, Group) and m.name == "layout":
            return m
    lg = Group("layout")
    comp.members.append(lg)
    return lg


def unit_for(width):
    """Columns of one grid cell: four cells across a page, three in a wide dialog, two in a narrow one."""
    return 3 if width >= 1000 else 4 if width >= 780 else 6


def span_of(item, width):
    """Span on the 12-column grid: one cell, two cells for long text and notes, the whole row for option lists."""
    typ = item.props.get("type")
    if typ in MULTI:
        return 12
    unit = unit_for(width)
    label = str(_prop(item, "label", "label") or "")
    ml = _prop(item, "validation", "maxLength")
    try:
        ml = int(ml) if ml is not None else None
    except ValueError:
        ml = None
    cells = 1
    if typ == "textarea" or (typ in ("textField", "displayOnly") and ml is not None and ml > 200):
        cells = 2
    cell_px = width * unit / 12.0
    if len(label) * 7.2 + 40 > cell_px:                 # a floating label longer than one cell
        cells = max(cells, 2)
    return min(12, unit * cells)


def size(page):
    pg = groups(page)
    modal = pg.get("appearance", {}).get("pageMode") == "modalDialog"
    container = int(pg.get("dialog", {}).get("width") or 720) - 48 if modal else PAGE_WIDTH
    region_span = {}
    for r in kids(page, "region"):
        sp = _prop(r, "layout", "columnSpan")
        region_span[f"@{r.ident}"] = int(sp) if sp else 12
    items = list(kids(page, "pageItem"))
    by_region = {}
    for it in items:
        by_region.setdefault(_prop(it, "layout", "region"), []).append(it)
    changed = 0
    for region, its in by_region.items():
        if any(_prop(i, "layout", "column") is not None for i in its):
            continue
        its = sorted(its, key=lambda i: float(_prop(i, "layout", "sequence") or 0))
        width = container * region_span.get(str(region), 12) / 12.0
        used = 12                                       # forces the first visible item onto a new row
        for it in its:
            if it.props.get("type") == "hidden":
                continue
            new_row = _prop(it, "layout", "startNewRow")
            s = span_of(it, width)
            lg = _layout(it)
            if new_row is not True and used + s <= 12:
                lg.props["startNewRow"] = False
                used += s
            else:
                used = s
                lg.props["startNewRow"] = None           # default: start a new row
            lg.props["columnSpan"] = str(s)
            changed += 1
        # A filter or search form's action button sits right after its last field, not in the region header.
        btns = [b for b in kids(page, "button") if _prop(b, "layout", "region") == region]
        if len(btns) == 1 and btns[0].props.get("buttonName") in ACTION_BUTTONS and _prop(btns[0], "layout", "slot") == "next":
            unit = unit_for(width)
            lg = _layout(btns[0])
            lg.props["slot"] = "regionBody"
            lg.props["sequence"] = 10000
            lg.props["columnSpan"] = str(unit if unit < 6 else 6)
            if used + int(lg.props["columnSpan"]) <= 12:
                lg.props["startNewRow"] = False
            changed += 1
    return changed
