#!/usr/bin/env python3
"""Generate the expected page values of the read-only APEX checks A05 and A08 (Sales release).

usage: inventory_apex_expect.py --main <A08 output> --earlier <page>=<A08 output> [...] [--reference-out <file>]

  --main     A08 output of the reference application built from this commit (tools/afgen/build_free_development.py,
             all pages installed), run with c_list_all = true. Every page in it becomes the expectation.
  --earlier  A08 output of a documented earlier build, for one page. The page's values from that output are
             accepted as well, with the label of EARLIER below. Only the pages listed in EARLIER are allowed.
  --reference-out
             writes the component listing (COMP lines) of --main, used to identify a differing component.

The values are written between the generated markers of src/apex/sales/A08_PAGE_DIAGNOSTIC_READ_ONLY.sql
(all kinds, every page) and src/apex/sales/A05_APEX_PREFLIGHT_READ_ONLY.sql (the page signature SIG of the
pages outside 20000-29999 except page 2, which the import replaces, and the content hash of the module stylesheet).
Nothing is accepted that is not in these outputs: the earlier builds are fixed in EARLIER with their reason.
"""
import pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
A08 = ROOT / "src/apex/sales/A08_PAGE_DIAGNOSTIC_READ_ONLY.sql"
A05 = ROOT / "src/apex/sales/A05_APEX_PREFLIGHT_READ_ONLY.sql"
MODULE_CSS = "aferp-modules.css"

# Documented earlier builds that an installed application may still carry. Each entry is one page.
EARLIER = {
    9000: "Configuration Development 1.1 build (commit c49104a): header text 'Development - DEFERRED'; "
          "the 1.2 build shows 'DEVICE SETTINGS'. Not changed by this import",
    2: "INVENTORY-DEV-1.2 version, before the Sales import (the import replaces page 2)",
}


def label(page: int) -> str:
    if page == 2:
        return "Sales version (after the Sales import)"
    if 20000 <= page <= 29999:
        return "SALES-DEV-1.0 page"
    if 40000 <= page <= 49999:
        return "INVENTORY-DEV-1.2 page"
    if 30000 <= page <= 39999:
        return "PURCHASE-DEV-1.1 page"
    return "Configuration and platform page (Development 1.2 build)"


def read(path: pathlib.Path):
    pages, comps, files = {}, [], {}
    for line in path.read_text(encoding="utf-8").splitlines():
        m = re.match(r"PAGE\|(\d+)\|[^|]*\|[^|]*\|(SIG=\d+(?:;[A-Z]+=\d+:\d+)*)$", line.strip())
        if m:
            pages[int(m.group(1))] = m.group(2)
        elif line.startswith("COMP|"):
            comps.append(line.rstrip())
        elif line.startswith("FILE|"):
            _, name, size, h = line.strip().split("|")
            files[name] = (int(size), int(h))
    if not pages or "END|" not in path.read_text(encoding="utf-8"):
        raise SystemExit(f"{path}: not a complete A08 output")
    return pages, comps, files


def replace_block(path: pathlib.Path, begin: str, end: str, body: str):
    text = path.read_text(encoding="utf-8")
    m = re.search(rf"(?m)^(\s*){re.escape(begin)}.*\n(.*?)^\s*{re.escape(end)}", text, re.S)
    if not m:
        raise SystemExit(f"{path.name}: markers {begin!r} .. {end!r} not found")
    start, stop = m.start(2), m.end(2)
    path.write_text(text[:start] + body + text[stop:], encoding="utf-8")


def plsql_str(s: str) -> str:
    if any(ord(c) > 126 for c in s):
        raise SystemExit(f"non-ASCII text in a generated literal: {s!r}")
    return "'" + s.replace("'", "''") + "'"


def main(argv):
    main_out, earlier, ref_out = None, {}, None
    i = 0
    while i < len(argv):
        if argv[i] == "--main":
            main_out = pathlib.Path(argv[i + 1]); i += 2
        elif argv[i] == "--earlier":
            page, _, f = argv[i + 1].partition("="); earlier[int(page)] = pathlib.Path(f); i += 2
        elif argv[i] == "--reference-out":
            ref_out = pathlib.Path(argv[i + 1]); i += 2
        else:
            raise SystemExit(__doc__)
    if not main_out:
        raise SystemExit(__doc__)
    pages, comps, files = read(main_out)
    if not comps:
        raise SystemExit(f"{main_out}: no COMP lines; run A08 with c_list_all = true on the reference application")
    if MODULE_CSS not in files:
        raise SystemExit(f"{main_out}: the reference application has no root-level {MODULE_CSS}")
    variants = {}
    for page, f in earlier.items():
        if page not in EARLIER:
            raise SystemExit(f"page {page}: no documented earlier build (EARLIER)")
        other, _, _ = read(f)
        if page not in other:
            raise SystemExit(f"{f}: page {page} not found")
        if other[page] == pages[page]:
            raise SystemExit(f"{f}: page {page} is identical to the current build; nothing to accept")
        variants[page] = other[page]

    # A08: every page, every kind.
    lines = []
    for p in sorted(pages):
        lines.append(f"  e({p}) := {plsql_str(pages[p])}; el({p}) := {plsql_str(label(p))};")
    for p in sorted(variants):
        lines.append(f"  v({p}) := {plsql_str(variants[p])}; vl({p}) := {plsql_str(EARLIER[p])};")
    replace_block(A08, "-- BEGIN expected", "-- END expected", "\n".join(lines) + "\n")

    # A05: page signature of the preserved pages (outside 20000-29999, except page 2) and the stylesheet hash.
    sig = lambda s: int(re.match(r"SIG=(\d+)", s).group(1))
    kept = [p for p in sorted(pages) if not 20000 <= p <= 29999 and p != 2]
    lines = [f"  es({p}) := {sig(pages[p])};" for p in kept]
    for p in sorted(variants):
        if p in kept:
            lines.append(f"  vs({p}) := {sig(variants[p])}; vls({p}) := {plsql_str(EARLIER[p])};")
    size, h = files[MODULE_CSS]
    lines.append(f"  c_css_bytes := {size}; c_css_hash := {h};")
    replace_block(A05, "-- BEGIN expected", "-- END expected", "\n".join(lines) + "\n")

    if ref_out:
        head = ["# A08 reference component listing: every component of every page of the repository build",
                "# (COMP|page|kind|key|hash). Compare the COMP lines A08 prints for a differing page with these."]
        ref_out.write_text("\n".join(head + comps) + "\n", encoding="utf-8")
    cfg = [p for p in kept if p < 30000]
    pur = [p for p in kept if 30000 <= p < 40000]
    inv = [p for p in kept if p >= 40000]
    print(f"A08: {len(pages)} pages, {len(variants)} earlier build(s); A05: {len(kept)} pages "
          f"(Configuration/platform {len(cfg)}, signature {sum(sig(pages[p]) for p in cfg)}; "
          f"Purchase {len(pur)}, signature {sum(sig(pages[p]) for p in pur)}; "
          f"Inventory {len(inv)}, signature {sum(sig(pages[p]) for p in inv)}; total {sum(sig(pages[p]) for p in kept)}); "
          f"{MODULE_CSS} {size} bytes, hash {h}" + (f"; reference listing {len(comps)} components" if ref_out else ""))


if __name__ == "__main__":
    main(sys.argv[1:])
