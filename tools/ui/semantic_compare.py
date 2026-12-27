#!/usr/bin/env python3
"""Semantic preservation check for the global layout pass.

usage: semantic_compare.py <baseline app dir> <new app dir> [--allow prop,prop,...] [--pages lo-hi]
                          [--changed id,id,...]

--changed names pages whose content changes on purpose (for example page 0, which gains a region); they are listed
as intended changes instead of failures, and every other page must still pass the check.

Compares every page file of the baseline application with the same file in the new build. Lines that set an allowed
layout property (default: the grid position columnSpan, startNewRow
and slot, and the sequence of a button) and breadcrumb trails in page headers are set aside on both sides;
everything else must be identical:
items, sources, validations, processes, branches, authorization, conditions, SQL and PL/SQL. Exit status 1 when any
page differs in anything else or when a baseline page is missing.

The Navigation Menu is compared entry by entry: every baseline entry must still exist with the same label, icon and
target; new entries must be groups (isCurrent never) that open a page of one of their entries.
"""
import pathlib, re, sys

ALLOW = ["columnSpan", "startNewRow", "slot"]
CRUMB = re.compile(r'<nav class="af-crumbs" aria-label="Breadcrumb">.*?</nav>')


def strip(text, allow):
    """Set aside allowed grid-position lines, and the sequence of buttons (a button moved into its region's body
    takes the position after the last field); every other line, item and process sequences included, is kept."""
    rx = re.compile(r"^\s*(" + "|".join(map(re.escape, allow)) + r"):\s")
    out, in_button = [], False
    text = CRUMB.sub("", text)
    for ln in text.splitlines():
        if re.match(r"^\s*button \S+ \($", ln):
            in_button = True
        elif re.match(r"^\s*[A-Za-z]+ \S+ \($", ln):
            in_button = False
        if rx.match(ln) or (in_button and re.match(r"^\s*sequence:\s", ln)):
            continue
        out.append(ln)
    return out


ENTRY = re.compile(r"^    entry (\S+) \($(.*?)^    \)$", re.M | re.S)


def nav_entries(app):
    f = app / "shared-components" / "lists" / "navigation-menu.apx"
    out = {}
    for ident, body in ENTRY.findall(f.read_text()):
        get = lambda k: (re.search(rf"^\s+{k}: (.*)$", body, re.M) or [None, None])[1]
        out[ident] = {"label": get("label"), "icon": get("imageIconCssClasses"), "page": get("page"),
                      "url": get("url"), "parent": get("parentEntry"), "current": get("type")}
    return out


def compare_nav(base, new):
    a, b = nav_entries(base), nav_entries(new)
    msgs = []
    for k, v in a.items():
        w = b.get(k)
        if w is None:
            msgs.append(f"navigation entry {k} missing")
        elif any(v[x] != w[x] for x in ("label", "icon", "page", "url")):
            msgs.append(f"navigation entry {k} changed label, icon or target")
    for k in b.keys() - a.keys():
        w = b[k]
        kids = [x for x in b.values() if x["parent"] == "@" + k]
        if w["current"] != "never" or not kids or w["page"] not in {x["page"] for x in kids}:
            msgs.append(f"new navigation entry {k} is not a group of existing entries")
    print(f"navigation: {len(a)} baseline entries kept; {len(b.keys() - a.keys())} group entries added")
    return msgs


def main(argv):
    base, new = pathlib.Path(argv[0]), pathlib.Path(argv[1])
    allow = ALLOW
    lo, hi = 0, 10 ** 9
    if "--allow" in argv:
        allow = argv[argv.index("--allow") + 1].split(",")
    intended = set()
    if "--changed" in argv:
        intended = {int(x) for x in argv[argv.index("--changed") + 1].split(",")}
    if "--pages" in argv:
        lo, hi = map(int, argv[argv.index("--pages") + 1].split("-"))
    same = changed = 0
    bad = []
    for f in sorted((base / "pages").glob("*.apx")):
        pid = int(re.match(r"p0*(\d+)-", f.name).group(1))
        if not lo <= pid <= hi:
            continue
        g = new / "pages" / f.name
        if not g.exists():
            bad.append(f"{f.name}: missing in the new build")
            continue
        a, b = f.read_text(), g.read_text()
        if a == b:
            same += 1
        elif strip(a, allow) == strip(b, allow):
            changed += 1
        elif pid in intended:
            print(f"  intended content change: {f.name}")
        else:
            bad.append(f"{f.name}: differs in more than {', '.join(allow)}")
    nav_msgs = compare_nav(base, new)
    bad += nav_msgs
    print(f"identical {same}; layout-only changes {changed}; other differences {len(bad) - len(nav_msgs)}; "
          f"navigation problems {len(nav_msgs)}")
    for x in bad:
        print("  " + x)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
