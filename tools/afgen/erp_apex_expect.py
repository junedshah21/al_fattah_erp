#!/usr/bin/env python3
"""Generate the expected values of the read-only APEX checks A05, A07 and A08 of the ERP-DEV-2.0 release.

usage: erp_apex_expect.py --main <A08 output> --baseline-app <SALES-DEV-1.0 apex/app folder> [--native <A08 output>]
                          [--reference-out <file>]

  --main          A08 output (src/apex/erp/A08_PAGE_DIAGNOSTIC_READ_ONLY.sql with c_list_all = true) of the reference
                  application built from this commit (tools/afgen/build_free_development.py, all 506 pages installed).
                  Every page in it becomes the expectation "this release".
  --baseline-app  the apex/app folder of the SALES-DEV-1.0 release ZIP. Pages whose files differ from this build are the
                  existing pages that the import replaces: they go into c_detail_pages of A07 (their regions, items and
                  buttons are checked by name before a component file is written).
  --native        A08 output of an application that received this release through the App Builder component import
                  (the hosted route). For the pages in NATIVE only, its value is accepted as well, with the reason given
                  there, and only when it differs from --main in the PAGE attributes alone.
  --reference-out writes the component listing (COMP lines) of --main.

The SALES-DEV-1.0 values ("before the import") are read from the generated block of the Sales release's A08
(src/apex/sales/A08_PAGE_DIAGNOSTIC_READ_ONLY.sql), which was generated from the SALES-DEV-1.0 reference build; its
documented earlier build of page 9000 (Configuration Development 1.1) is carried over. The INVENTORY-DEV-1.2 version
of page 2 is not: this release requires SALES-DEV-1.0. Nothing else is accepted.
"""
import pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
SALES_A08 = ROOT / "src/apex/sales/A08_PAGE_DIAGNOSTIC_READ_ONLY.sql"
A05 = ROOT / "src/apex/erp/A05_APEX_PREFLIGHT_READ_ONLY.sql"
A07 = ROOT / "src/apex/erp/A07_TARGET_COMPONENT_IDS_READ_ONLY.sql"
A08 = ROOT / "src/apex/erp/A08_PAGE_DIAGNOSTIC_READ_ONLY.sql"
MODULE_CSS = "aferp-modules.css"
NEW = (50000, 79999)          # Finance 50000-50999, BI 60000-60999, Help Centre 70000-70999
CARRIED = {9000}              # documented earlier builds carried over from the Sales release
# Pages whose App Builder import differs from the reference build in page attributes only, with the reason.
NATIVE = {
    0: "ERP-DEV-2.0 imported through App Builder: the component export does not name a page template for the global "
       "page, so App Builder gives it the theme default (Standard) when it creates the page again. The global page is "
       "never shown by itself; its regions are the same",
}
BEFORE_LABEL = "SALES-DEV-1.0 version (before the ERP-DEV-2.0 import, which replaces this page)"


def label(page: int) -> str:
    if 50000 <= page <= 50999:
        return "ERP-DEV-2.0 Finance page"
    if 60000 <= page <= 60999:
        return "ERP-DEV-2.0 Business Intelligence page"
    if 70000 <= page <= 70999:
        return "ERP-DEV-2.0 Help Centre page"
    return "ERP-DEV-2.0 build"


def read(path: pathlib.Path):
    pages, comps, files = {}, [], {}
    text = path.read_text(encoding="utf-8")
    for line in text.splitlines():
        m = re.match(r"PAGE\|(\d+)\|.*\|(SIG=\d+(?:;[A-Z]+=\d+:\d+)*)$", line.strip())   # OK, DIFFERS and NOT IN lines
        if m:
            pages[int(m.group(1))] = m.group(2)
        elif line.startswith("COMP|"):
            comps.append(line.rstrip())
        elif line.startswith("FILE|"):
            _, name, size, h = line.strip().split("|")
            files[name] = (int(size), int(h))
    if not pages or "END|" not in text:
        raise SystemExit(f"{path}: not a complete A08 output")
    return pages, comps, files


def sales_values():
    text = SALES_A08.read_text(encoding="utf-8")
    e = {int(p): s for p, s in re.findall(r"^  e\((\d+)\) := '([^']*)';", text, re.M)}
    v = {int(p): (s, l.replace("''", "'")) for p, s, l in
         re.findall(r"^  v\((\d+)\) := '([^']*)'; vl\(\d+\) := '((?:[^']|'')*)';", text, re.M)}
    if len(e) != 426:
        raise SystemExit(f"{SALES_A08.name}: {len(e)} expected pages, SALES-DEV-1.0 has 426")
    return e, {p: v[p] for p in CARRIED}


def page_files(folder: pathlib.Path):
    return {int(re.match(r"p0*(\d+)-", p.name).group(1)): p.read_bytes() for p in (folder / "pages").glob("*.apx")}


def replace_block(path: pathlib.Path, begin: str, end: str, body: str):
    text = path.read_text(encoding="utf-8")
    m = re.search(rf"(?m)^([ \t]*){re.escape(begin)}[^\n]*\n(.*?)^[ \t]*{re.escape(end)}", text, re.S)
    if not m:
        raise SystemExit(f"{path.name}: markers {begin!r} .. {end!r} not found")
    path.write_text(text[:m.start(2)] + body + text[m.end(2):], encoding="utf-8")


def plsql_str(s: str) -> str:
    if any(ord(c) > 126 for c in s):
        raise SystemExit(f"non-ASCII text in a generated literal: {s!r}")
    return "'" + s.replace("'", "''") + "'"


def sig(s: str) -> int:
    return int(re.match(r"SIG=(\d+)", s).group(1))


def detail_pages(baseline_app: pathlib.Path, build_app: pathlib.Path):
    a, b = page_files(baseline_app), page_files(build_app)
    if len(a) != 426:
        raise SystemExit(f"{baseline_app}: {len(a)} pages, SALES-DEV-1.0 has 426")
    gone = sorted(set(a) - set(b))
    if gone:
        raise SystemExit(f"pages of SALES-DEV-1.0 missing from this build: {gone}")
    return sorted(p for p in a if a[p] != b[p])


def main(argv):
    args = dict(zip(argv[::2], argv[1::2]))
    if "--main" not in args or "--baseline-app" not in args or len(argv) % 2:
        raise SystemExit(__doc__)
    pages, comps, files = read(pathlib.Path(args["--main"]))
    if not comps:
        raise SystemExit("--main: no COMP lines; run A08 with c_list_all = true on the reference application")
    if MODULE_CSS not in files:
        raise SystemExit(f"--main: the reference application has no root-level {MODULE_CSS}")
    before, earlier = sales_values()
    missing = sorted(set(before) - set(pages))
    if missing:
        raise SystemExit(f"--main lacks SALES-DEV-1.0 pages {missing}")
    added = sorted(set(pages) - set(before))
    if any(not NEW[0] <= p <= NEW[1] for p in added):
        raise SystemExit(f"new pages outside {NEW}: {[p for p in added if not NEW[0] <= p <= NEW[1]]}")
    changed = detail_pages(pathlib.Path(args["--baseline-app"]), ROOT / "apex/aferp-free-development")

    lines = []
    for p in sorted(pages):
        lines.append(f"  e({p}) := {plsql_str(pages[p])}; el({p}) := {plsql_str(label(p))};")
    for p in sorted(before):
        if before[p] != pages[p]:
            lines.append(f"  v({p}) := {plsql_str(before[p])}; vl({p}) := {plsql_str(BEFORE_LABEL)};")
    for p, (s, l) in sorted(earlier.items()):
        if s not in (pages[p], before[p]):
            lines.append(f"  w({p}) := {plsql_str(s)}; wl({p}) := {plsql_str(l)};")
    if "--native" in args:
        native, _, _ = read(pathlib.Path(args["--native"]))
        for p, reason in sorted(NATIVE.items()):
            if p in earlier:
                raise SystemExit(f"page {p}: both an earlier build and a native-import variant")
            if native[p] == pages[p]:
                continue
            kinds = lambda s: dict(x.split("=", 1) for x in s.split(";"))
            a, b = kinds(native[p]), kinds(pages[p])
            if set(a) != set(b) or [k for k in a if a[k] != b[k]] != ["PAGE"]:
                raise SystemExit(f"page {p}: the App Builder import differs from the build beyond the page attributes")
            lines.append(f"  w({p}) := {plsql_str(native[p])}; wl({p}) := {plsql_str(reason)};")
    replace_block(A08, "-- BEGIN expected", "-- END expected", "\n".join(lines) + "\n")

    kept = [p for p in sorted(pages) if not NEW[0] <= p <= NEW[1]]
    lines = [f"  es({p}) := {sig(pages[p])};" for p in kept]
    sig_changed = [p for p in kept if sig(before[p]) != sig(pages[p])]
    lines += [f"  bs({p}) := {sig(before[p])};" for p in kept if p in changed or p in sig_changed]
    for p, (s, l) in sorted(earlier.items()):
        if sig(s) not in (sig(pages[p]), sig(before[p])):
            lines.append(f"  vs({p}) := {sig(s)}; vls({p}) := {plsql_str(l)};")
    size, h = files[MODULE_CSS]
    lines.append(f"  c_css_bytes := {size}; c_css_hash := {h};")
    replace_block(A05, "-- BEGIN expected", "-- END expected", "\n".join(lines) + "\n")

    detail = ":" + ":".join(str(p) for p in changed) + ":"
    if len(detail) > 4000:
        raise SystemExit("c_detail_pages longer than 4000 characters")
    replace_block(A07, "-- BEGIN detail pages", "-- END detail pages",
                  f"  c_detail_pages constant varchar2(4000) := '{detail}';\n")

    if "--reference-out" in args:
        head = ["# A08 reference component listing: every component of every page of the ERP-DEV-2.0 build",
                "# (COMP|page|kind|key|hash). Compare the COMP lines A08 prints for a differing page with these."]
        pathlib.Path(args["--reference-out"]).write_text("\n".join(head + comps) + "\n", encoding="utf-8")
    unseen = [p for p in sig_changed if p not in changed]
    if unseen:
        raise SystemExit(f"pages with a changed signature but identical files: {unseen}")
    print(f"A08: {len(pages)} pages ({len(added)} new), {sum(1 for p in before if before[p] != pages[p])} with a different "
          f"SALES-DEV-1.0 value, {len(earlier)} earlier build(s); A05: {len(kept)} existing pages, {len(changed)} replaced "
          f"({len(sig_changed)} with a different signature); A07: {len(changed)} detail pages; "
          f"{MODULE_CSS} {size} bytes, hash {h}")


if __name__ == "__main__":
    main(sys.argv[1:])
