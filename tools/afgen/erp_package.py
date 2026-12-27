#!/usr/bin/env python3
"""Assemble the integrated incremental installation package ERP-DEV-2.0 for Application 165858.

usage: erp_package.py <output-dir> --reference <dir with reference_f165858.sql, reference_a07.txt and
                      A08_REFERENCE_COMPONENTS.txt> [--release <repository release folder>]

Starting point: the hosted application at SALES-DEV-1.0 (426 pages: Configuration and platform 113, Purchase 101,
Inventory 94, Sales 118). Sales is not installed again. The release adds Finance & Accounting (pages 50000-50999),
Business Intelligence (60000-60999), the Help Centre and ERP Assistant (70000-70999) and the global layout and
navigation changes of existing pages. It builds the database scripts (finance_install.py) and the APEXlang
application (build_free_development.py), then collects into <output-dir>/AL_FATTAH_ERP_<version>/:

  README.md, INSTALLATION.md, TEST_RESULTS.md   release index, hosted installation guide, actual test results
  docs/                     finance, ui, analytics and help documents of this release
  sql/                      F00..F99 database scripts (F05 records the invalid-object baseline), the optional test
                            scripts F80, B80, H80, H82; A05 APEX preflight, A06 preservation snapshot, A07 target
                            component ids and A08 per-page diagnostic (all four read only); A08_REFERENCE_COMPONENTS.txt
  apex/APEX_COMPONENT_RETARGET.html
                            offline generator: reads the owner's A07 output and writes the native component file for
                            the owner's own workspace and application (tools/apex-retarget)
  apex/generator/           its inputs and command-line version: the genuine native component export of the reference
                            application (pages 50000-79999, the existing pages this release changes, the Navigation
                            Menu and the Navigation Bar), the reference A07 output, apex_retarget.js
  apex/app/                 complete generated APEXlang application (input folder for SQLcl, local route; ZIP only)
  apex/IMPORT_FILES.txt     the only APEX files imported on the local route
  static-files/             module stylesheet aferp-modules.css and .min.css (every Inventory and Sales rule kept)
  tests/                    browser and database test scripts (local QA instances only)
  SHA256SUMS.txt            checksums of every file above

and a ZIP of that folder next to it. With --release, the folder is also published (without apex/app) into the
repository release folder together with the ZIP. Nothing else is written into the repository.
"""
import hashlib, pathlib, re, shutil, subprocess, sys, zipfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "afgen"))
import finance_install  # noqa: E402

VERSION = finance_install.VERSION
SAL_CSS = ROOT / "release" / "sales" / "SALES-DEV-1.0" / "static-files" / "aferp-modules.css"
SAL_ZIP = ROOT / "release" / "sales" / "SALES-DEV-1.0" / "AL_FATTAH_SALES_SALES-DEV-1.0.zip"
APP_DIR = ROOT / "apex" / "aferp-free-development"
NEW = (50000, 79999)
MAX_SCRIPT = 500000          # APEX default "Maximum Script Size" of SQL Workshop > SQL Scripts (bytes)
LISTS = ["shared-components/lists/navigation-menu.apx", "shared-components/lists/navigation-bar.apx"]
STATIC = ["shared-components/static-files.apx", "shared-components/static-files/**/*"]
DOCS = {"README.md": "docs/release/ERP-DEV-2.0/README.md", "INSTALLATION.md": "docs/release/ERP-DEV-2.0/INSTALLATION.md",
        "TEST_RESULTS.md": "docs/release/ERP-DEV-2.0/TEST_RESULTS.md"}
DOC_DIRS = ["docs/finance", "docs/ui", "docs/analytics", "docs/help"]
TESTS = ["tests/e2e/lib.js", "tests/e2e/purlib.js", "tests/e2e/sqlworkshop.js", "tests/e2e/t_appbuilder_import.js",
         "tests/e2e/t_appbuilder_static_css.js", "tests/e2e/t_retarget_html.js", "tests/e2e/t_finance_flow.js",
         "tests/e2e/t_finance_crawl.js", "tests/e2e/finance_browser_fixture.sql", "tests/e2e/t_bi.js", "tests/e2e/bi_expect.sql",
         "tests/e2e/t_help.js", "tests/e2e/t_ui.js", "tests/e2e/t_config_crawl.js", "tests/e2e/t_purchase_crawl.js",
         "tests/e2e/t_inventory_crawl.js", "tests/e2e/t_sales_crawl.js", "tests/e2e/t_purchase_flow.js",
         "tests/e2e/t_inventory_flow.js", "tests/e2e/t_sales_flow.js", "tests/e2e/t_purchase_isolation.js",
         "tests/e2e/t_inventory_isolation.js", "tests/e2e/t_sales_isolation.js", "tests/e2e/purchase_isolation_fixture.sql",
         "tests/e2e/inventory_isolation_fixture.sql", "tests/e2e/sales_isolation_fixture.sql",
         "tests/db/fin_concurrency.sh", "tests/db/check_page_sql.py", "tests/preservation/clean_room_row_compare.sql",
         "tools/afgen/erp_apex_expect.py"]
APEX_SQL = ["A05_APEX_PREFLIGHT_READ_ONLY.sql", "A06_PRESERVATION_SNAPSHOT_READ_ONLY.sql",
            "A07_TARGET_COMPONENT_IDS_READ_ONLY.sql", "A08_PAGE_DIAGNOSTIC_READ_ONLY.sql"]
# Words that must not appear in any file of the public release (the confidential feature lives elsewhere).
PRIVATE_MARKERS = ["AFD_PRIVATE_SIGNATURE", "AFD_PS99", "PRIVATE_SIGNATURE"]


def pid(name: str) -> int:
    return int(re.match(r"p0*(\d+)-", name).group(1))


def baseline_pages():
    """Page files of the SALES-DEV-1.0 release (its ZIP holds the generated application)."""
    with zipfile.ZipFile(SAL_ZIP) as z:
        return {pid(pathlib.PurePosixPath(n).name): z.read(n) for n in z.namelist()
                if re.search(r"/apex/app/pages/p\d+-[^/]*\.apx$", n)}


def check_expectations(changed, pages_total):
    a05 = (ROOT / "src/apex/erp/A05_APEX_PREFLIGHT_READ_ONLY.sql").read_text()
    a07 = (ROOT / "src/apex/erp/A07_TARGET_COMPONENT_IDS_READ_ONLY.sql").read_text()
    a08 = (ROOT / "src/apex/erp/A08_PAGE_DIAGNOSTIC_READ_ONLY.sql").read_text()
    e = {int(p): s for p, s in re.findall(r"^  e\((\d+)\) := 'SIG=(\d+)", a08, re.M)}
    es = {int(p): s for p, s in re.findall(r"^  es\((\d+)\) := (\d+);", a05, re.M)}
    bs = {int(p) for p in re.findall(r"^  bs\((\d+)\) := \d+;", a05, re.M)}
    if len(e) != pages_total:
        raise SystemExit(f"A08: {len(e)} expected pages, the generated application has {pages_total}; run erp_apex_expect.py")
    if es != {p: s for p, s in e.items() if not NEW[0] <= p <= NEW[1]}:
        raise SystemExit("A05 page signatures differ from A08 (pages outside 50000-79999); run erp_apex_expect.py")
    if bs != set(changed):
        raise SystemExit("A05 SALES-DEV-1.0 signatures do not cover exactly the replaced pages; run erp_apex_expect.py")
    m = re.search(r"c_detail_pages constant varchar2\(4000\) := '([^']*)'", a07)
    if not m or [int(x) for x in m.group(1).split(":") if x] != sorted(changed):
        raise SystemExit("A07 c_detail_pages differs from the replaced pages; run erp_apex_expect.py")
    if "c_css_bytes :=" not in a05 or finance_install.GATE_PROC not in a05:
        raise SystemExit("A05: stylesheet values or the invalid-object gate (finance_install.GATE_PROC) out of date")
    return len(es)


def check_components(path: pathlib.Path, want):
    text = path.read_text(encoding="utf-8")
    head = text[:60000]
    if "--   Application:     165858" not in head or "Export Type:     Component Export" not in head:
        raise SystemExit(f"{path.name}: not a component export of application 165858")
    if "p_is_apexlang" in text or "p_default_workspace_id=>wwv" in head:
        raise SystemExit(f"{path.name}: APEXlang-generated, not a native export")
    if len(re.findall(r"^--     LIST: \d+$", head, re.M)) != 2:
        raise SystemExit(f"{path.name}: the manifest does not hold exactly the two navigation lists")
    pages = sorted(int(x) for x in re.findall(r"^--     PAGE: (\d+)$", head, re.M))
    if pages != sorted(want):
        raise SystemExit(f"{path.name}: manifest pages differ from the generated application "
                         f"(missing {sorted(set(want) - set(pages))}, extra {sorted(set(pages) - set(want))})")
    # New pages use the application-level stylesheet link only. Existing pages keep their own attributes unchanged
    # (A08 fingerprints them, the page-level CSS link included).
    for block in text.split("\nprompt --application/pages/page_")[1:]:
        page = int(block[:5])
        if NEW[0] <= page <= NEW[1] and "p_css_file_urls" in block:
            raise SystemExit(f"{path.name}: new page {page} has a page-level stylesheet link")
    return len(pages)


def sha_lines(folder: pathlib.Path):
    return [f"{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.relative_to(folder).as_posix()}"
            for p in sorted(folder.rglob("*")) if p.is_file() and p.name != "SHA256SUMS.txt" and p.suffix != ".zip"]


def scan_public(pkg: pathlib.Path):
    """No file of the public release may carry the confidential feature or Arabic text."""
    for p in sorted(pkg.rglob("*")):
        if not p.is_file() or p.suffix in (".png", ".ico", ".woff2", ".zip"):
            continue
        t = p.read_bytes().decode("utf-8", errors="replace")
        hit = [m for m in PRIVATE_MARKERS if m in t.upper()]
        if hit or re.search("[\u0600-\u06ff\u0750-\u077f\ufb50-\ufdff\ufe70-\ufeff]", t):
            raise SystemExit(f"{p.relative_to(pkg)}: confidential marker or Arabic text in the public release ({hit})")


def main(out_root: pathlib.Path, reference: pathlib.Path, release: pathlib.Path | None):
    pkg = out_root / f"AL_FATTAH_ERP_{VERSION}"
    if pkg.exists():
        shutil.rmtree(pkg)
    (pkg / "sql").mkdir(parents=True)
    finance_install.build(pkg / "sql")
    for n in APEX_SQL:
        shutil.copy(ROOT / "src/apex/erp" / n, pkg / "sql")
    for f in sorted((pkg / "sql").glob("*.sql")):
        if f.stat().st_size >= MAX_SCRIPT:
            raise SystemExit(f"{f.name}: {f.stat().st_size} bytes; SQL Workshop accepts scripts below {MAX_SCRIPT} bytes")
        for line in f.read_text().splitlines():
            if "WKSP_" in line and "WKSP_LABAIK" not in line:
                raise SystemExit(f"{f.name}: unexpected schema name: {line.strip()[:100]}")
    print(f"Database scripts: {len(list((pkg / 'sql').glob('F*.sql')))} F scripts, largest "
          f"{max(f.stat().st_size for f in (pkg / 'sql').glob('*.sql'))} bytes")

    subprocess.run([sys.executable, str(ROOT / "tools/afgen/build_free_development.py"), str(out_root / "_build")],
                   check=True, stdout=subprocess.DEVNULL)
    shutil.copytree(APP_DIR, pkg / "apex" / "app")
    build = {pid(p.name): p for p in (APP_DIR / "pages").glob("*.apx")}
    base = baseline_pages()
    if len(base) != 426 or set(base) - set(build):
        raise SystemExit(f"SALES-DEV-1.0: {len(base)} pages; missing from this build: {sorted(set(base) - set(build))}")
    new = sorted(set(build) - set(base))
    if any(not NEW[0] <= p <= NEW[1] for p in new):
        raise SystemExit(f"new pages outside {NEW}")
    changed = sorted(p for p in base if base[p] != build[p].read_bytes())
    files = sorted(f"pages/{build[p].name}" for p in new + changed) + LISTS
    files += sorted({p.relative_to(APP_DIR).as_posix() for g in STATIC for p in APP_DIR.glob(g) if p.is_file()})
    (pkg / "apex" / "IMPORT_FILES.txt").write_text(
        "# Files imported into Application 165858 on the local SQLcl route (apex import -files, one quoted list;\n"
        "# SQLcl needs each path prefixed with the absolute path of the apex/app folder). New pages " + str(len(new))
        + ", changed existing pages " + str(len(changed)) + ", the two navigation lists and the static files.\n\n"
        + "\n".join(files) + "\n")
    ref_sql, ref_a07 = reference / "reference_f165858.sql", reference / "reference_a07.txt"
    n = check_components(ref_sql, new + changed)
    k = check_expectations(changed, len(build))
    print(f"Pages: {len(build)} in the build; {len(new)} new; {len(changed)} existing pages changed; A05 checks {k} existing pages")
    shutil.copy(reference / "A08_REFERENCE_COMPONENTS.txt", pkg / "sql" / "A08_REFERENCE_COMPONENTS.txt")
    gen = pkg / "apex" / "generator"
    gen.mkdir()
    shutil.copy(ref_sql, gen / ref_sql.name)
    shutil.copy(ref_a07, gen / ref_a07.name)
    shutil.copy(ROOT / "tools/apex-retarget/apex_retarget.js", gen / "apex_retarget.js")
    subprocess.run(["node", str(ROOT / "tools/apex-retarget/apex_retarget.js"), "html", "--template", str(ref_sql), "--source", str(ref_a07),
                    "--owned", f"{NEW[0]}-{NEW[1]}", "--title", f"Al Fattah ERP {VERSION}",
                    "--out", str(pkg / "apex" / "APEX_COMPONENT_RETARGET.html")], check=True, stdout=subprocess.DEVNULL)
    print(f"Native reference export: {n} pages + Navigation Menu + Navigation Bar")

    css = pkg / "static-files"
    css.mkdir(parents=True)
    for name in ("aferp-modules.css", "aferp-modules.min.css"):
        src = ROOT / "src/ui/css" / name
        for d in ("", "css/"):
            if src.read_bytes() != (APP_DIR / "shared-components/static-files" / (d + name)).read_bytes():
                raise SystemExit(f"{d}{name}: generated static file differs from src/ui/css; rebuild")
        shutil.copy(src, css / name)
    have = (css / "aferp-modules.css").read_text().splitlines()
    missing = [l for l in SAL_CSS.read_text().splitlines() if l.strip() and l not in have]
    if missing:
        raise SystemExit(f"aferp-modules.css lost {len(missing)} line(s) of the SALES-DEV-1.0 file, e.g. {missing[0][:80]}")
    print(f"Module stylesheet: every line of the SALES-DEV-1.0 file kept ({len(have)} lines now)")

    for dst, src in DOCS.items():
        shutil.copy(ROOT / src, pkg / dst)
    for d in DOC_DIRS:
        (pkg / d).mkdir(parents=True)
        for p in sorted((ROOT / d).glob("*.md")):
            shutil.copy(p, pkg / d / p.name)
    (pkg / "tests").mkdir()
    for t in TESTS:
        shutil.copy(ROOT / t, pkg / "tests" / pathlib.Path(t).name)
    scan_public(pkg)

    sums = sha_lines(pkg)
    (pkg / "SHA256SUMS.txt").write_text("\n".join(sums) + "\n")
    z = out_root / f"{pkg.name}.zip"
    with zipfile.ZipFile(z, "w", zipfile.ZIP_DEFLATED) as zf:
        for p in sorted(pkg.rglob("*")):
            if p.is_file():
                zf.write(p, p.relative_to(out_root).as_posix())
    shutil.rmtree(out_root / "_build", ignore_errors=True)
    zsha = hashlib.sha256(z.read_bytes()).hexdigest()
    print(f"{pkg} ({len(sums)} files)\n{z} ({z.stat().st_size} bytes, sha256 {zsha})")

    if release:
        if release.exists():
            shutil.rmtree(release)
        shutil.copytree(pkg, release, ignore=lambda d, names: ["app"] if pathlib.Path(d) == pkg / "apex" else [])
        shutil.copy(z, release / z.name)
        rs = sha_lines(release) + [f"{zsha}  {z.name}"]
        (release / "SHA256SUMS.txt").write_text("\n".join(sorted(rs, key=lambda l: l[66:])) + "\n")
        print(f"{release} ({len(rs)} files with the ZIP)")


if __name__ == "__main__":
    args = sys.argv[1:]
    if len(args) not in (3, 5) or args[1] != "--reference" or (len(args) == 5 and args[3] != "--release"):
        raise SystemExit(__doc__)
    main(pathlib.Path(args[0]).resolve(), pathlib.Path(args[2]).resolve(),
         pathlib.Path(args[4]).resolve() if len(args) == 5 else None)
