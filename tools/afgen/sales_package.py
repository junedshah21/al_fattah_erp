#!/usr/bin/env python3
"""Assemble the Sales & Distribution incremental installation package (SALES-DEV-1.0) for Application 165858.

usage: sales_package.py <output-dir> --reference <dir with reference_f165858.sql, reference_a07.txt and
                        A08_REFERENCE_COMPONENTS.txt> [--release <repository release folder>]

Builds the database scripts (sales_install.py) and the APEXlang application (build_free_development.py), then
collects into <output-dir>/AL_FATTAH_SALES_<version>/:

  README.md, INSTALLATION.md, TEST_RESULTS.md   release index, hosted installation guide, actual test results
  docs/                     architecture, object and page inventories, preservation, security, known limitations
                            (docs/sales)
  sql/                      S00..S99 database scripts (S05 records the invalid-object baseline); A05 APEX preflight, A06
                            preservation snapshot, A07 target component ids and A08 per-page diagnostic (all four read
                            only); A08_REFERENCE_COMPONENTS.txt
  apex/APEX_COMPONENT_RETARGET.html
                            offline generator: reads the owner's A07 output and writes the native component file for
                            the owner's own workspace and application (tools/apex-retarget)
  apex/generator/           its inputs and command-line version: the genuine native component export of the reference
                            application (SQLcl apex export-components of pages 20000-29999, page 2 and the Navigation
                            Menu), the reference A07 output, apex_retarget.js
  apex/app/                 complete generated APEXlang application (input folder for SQLcl, local route; ZIP only)
  apex/IMPORT_FILES.txt     the only APEX files imported on the local route
  static-files/             module stylesheet aferp-modules.css (Inventory rules kept, Sales rules added) and the
                            reference .min file, root level as on the hosted application
  tests/                    browser and database test scripts (local QA instances only)
  SHA256SUMS.txt            checksums of every file above

and a ZIP of that folder next to it. With --release, the folder is also published (without apex/app) into the
repository release folder together with the ZIP. Nothing else is written into the repository.
"""
import hashlib, pathlib, re, shutil, subprocess, sys, zipfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "afgen"))
import sales_install  # noqa: E402

VERSION = sales_install.VERSION
INV_CSS = ROOT / "release" / "inventory" / "INVENTORY-DEV-1.2" / "static-files" / "aferp-modules.css"
APP_DIR = ROOT / "apex" / "aferp-free-development"
OWNED = (20000, 29999)
# Sales pages, the navigation menu (Sales entries), page 2 (module directory card) and the static files (module
# stylesheet with the Sales rules). Application attributes and the theme are NOT imported: the application CSS File
# URLs already load aferp-modules since INVENTORY-DEV-1.2, and authentication settings stay as they are.
IMPORT_FILES = ["pages/p2*.apx", "shared-components/lists/navigation-menu.apx", "pages/p00002-eval-2.apx",
                "shared-components/static-files.apx", "shared-components/static-files/**/*"]
DOCS = {"README.md": "docs/sales/README.md", "INSTALLATION.md": "docs/sales/INSTALLATION.md",
        "TEST_RESULTS.md": "docs/sales/TEST_RESULTS.md"}
DOC_DIR = ROOT / "docs" / "sales"
TESTS = ["tests/e2e/purlib.js", "tests/e2e/t_sales_flow.js", "tests/e2e/t_sales_crawl.js", "tests/e2e/t_sales_isolation.js",
         "tests/e2e/sales_isolation_fixture.sql", "tests/e2e/purchase_isolation_fixture.sql", "tests/e2e/inventory_isolation_fixture.sql", "tests/e2e/t_purchase_isolation.js", "tests/e2e/t_inventory_isolation.js", "tests/e2e/make_qa_multiuser_copy.py", "tests/e2e/t_appbuilder_import.js",
         "tests/e2e/t_appbuilder_static_css.js", "tests/e2e/sqlworkshop.js", "tests/e2e/t_retarget_html.js",
         "tests/e2e/t_purchase_flow.js", "tests/e2e/t_purchase_crawl.js", "tests/e2e/t_inventory_flow.js",
         "tests/e2e/t_inventory_crawl.js", "tests/e2e/t_config_crawl.js", "tools/afgen/sales_apex_expect.py",
         "tests/db/sal_concurrency.sh", "tests/db/check_page_sql.py", "tests/preservation/clean_room_row_compare.sql"]
APEX_SQL = ["A05_APEX_PREFLIGHT_READ_ONLY.sql", "A06_PRESERVATION_SNAPSHOT_READ_ONLY.sql", "A07_TARGET_COMPONENT_IDS_READ_ONLY.sql",
            "A08_PAGE_DIAGNOSTIC_READ_ONLY.sql"]


def check_expectations(a05: str, a08: str, pages: int):
    """A05 and A08 must carry the generated expected values (tools/afgen/sales_apex_expect.py), consistent
    with each other and covering every generated page."""
    e = dict(re.findall(r"^  e\((\d+)\) := 'SIG=(\d+)", a08, re.M))
    es = dict(re.findall(r"^  es\((\d+)\) := (\d+);", a05, re.M))
    if len(e) != pages:
        raise SystemExit(f"A08: {len(e)} expected pages, the generated application has {pages}; run sales_apex_expect.py")
    kept = {p: s for p, s in e.items() if not OWNED[0] <= int(p) <= OWNED[1] and int(p) != 2}
    if es != kept:
        raise SystemExit("A05 page signatures differ from A08 (pages outside 20000-29999 except 2); run sales_apex_expect.py")
    if "c_css_bytes :=" not in a05:
        raise SystemExit("A05: module stylesheet values missing; run sales_apex_expect.py")
    return len(es)


def check_components(path: pathlib.Path, matched):
    """The reference export must be a literal native component export of 165858 with exactly the generated
    Sales pages, page 2 and the Navigation Menu list."""
    text = path.read_text(encoding="utf-8")
    head = text[:20000]
    if "--   Application:     165858" not in head or "Export Type:     Component Export" not in head:
        raise SystemExit(f"{path.name}: not a component export of application 165858")
    if "p_is_apexlang" in text or "p_default_workspace_id=>wwv" in head:
        raise SystemExit(f"{path.name}: APEXlang-generated, not a native export")
    if len(re.findall(r"^--     LIST: \d+$", head, re.M)) != 1:
        raise SystemExit(f"{path.name}: the Navigation Menu list is not in the manifest")
    pages = sorted(int(x) for x in re.findall(r"^--     PAGE: (\d+)$", head, re.M))
    want = sorted(int(re.match(r"pages/p0*(\d+)-", m).group(1)) for m in matched if m.startswith("pages/"))
    if pages != want:
        raise SystemExit(f"{path.name}: manifest pages differ from the generated application "
                         f"(missing {sorted(set(want) - set(pages))}, extra {sorted(set(pages) - set(want))})")
    if any(OWNED[0] <= p <= OWNED[1] for p in pages) is False:
        raise SystemExit(f"{path.name}: no Sales page")
    return len(pages)


def sha_lines(folder: pathlib.Path):
    return [f"{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.relative_to(folder).as_posix()}"
            for p in sorted(folder.rglob("*")) if p.is_file() and p.name != "SHA256SUMS.txt" and p.suffix != ".zip"]


def main(out_root: pathlib.Path, reference: pathlib.Path, release: pathlib.Path | None):
    pkg = out_root / f"AL_FATTAH_SALES_{VERSION}"
    if pkg.exists():
        shutil.rmtree(pkg)
    (pkg / "sql").mkdir(parents=True)
    sales_install.build(pkg / "sql")
    for n in APEX_SQL:
        shutil.copy(ROOT / "src/apex/sales" / n, pkg / "sql")
    if sales_install.GATE_PROC not in (ROOT / "src/apex/sales/A05_APEX_PREFLIGHT_READ_ONLY.sql").read_text():
        raise SystemExit("A05: the invalid-object gate differs from sales_install.GATE_PROC; update A05")
    # No script may name the development schema anywhere but in the parsing-schema check.
    for f in sorted((pkg / "sql").glob("S*.sql")):
        for line in f.read_text().splitlines():
            if "WKSP_" in line and "WKSP_LABAIK" not in line:
                raise SystemExit(f"{f.name}: unexpected schema name: {line.strip()[:100]}")
    print(f"Database scripts: {len(list((pkg / 'sql').glob('S*.sql')))}")

    subprocess.run([sys.executable, str(ROOT / "tools/afgen/build_free_development.py"), str(out_root / "_build")],
                   check=True, stdout=subprocess.DEVNULL)
    shutil.copytree(APP_DIR, pkg / "apex" / "app")
    matched = sorted({p.relative_to(APP_DIR).as_posix() for g in IMPORT_FILES for p in APP_DIR.glob(g) if p.is_file()})
    sal_pages = [m for m in matched if re.match(r"pages/p2\d{4}-", m)]
    if len(sal_pages) != 118 or "pages/p00002-eval-2.apx" not in matched or any(m.startswith("pages/") and not (m in sal_pages or m == "pages/p00002-eval-2.apx") for m in matched):
        raise SystemExit(f"generated application: {len(sal_pages)} Sales pages (expected 118), page 2 missing or another page matched")
    (pkg / "apex" / "IMPORT_FILES.txt").write_text(
        "# Files imported into Application 165858 on the local SQLcl route (apex import -files, one quoted list;\n"
        "# SQLcl needs each path prefixed with the absolute path of the apex/app folder):\n"
        + " ".join(IMPORT_FILES) + "\n\n# Expanded (" + str(len(matched)) + " files):\n" + "\n".join(matched) + "\n")
    ref_sql, ref_a07 = reference / "reference_f165858.sql", reference / "reference_a07.txt"
    n = check_components(ref_sql, [m for m in matched if m.startswith("pages/")])
    if "p_css_file_urls" in ref_sql.read_text(encoding="utf-8"):
        raise SystemExit(f"{ref_sql.name}: a page has a page-level stylesheet link; Sales pages use the application-level link")
    pages_total = len(list((APP_DIR / "pages").glob("*.apx")))
    k = check_expectations((ROOT / "src/apex/sales/A05_APEX_PREFLIGHT_READ_ONLY.sql").read_text(),
                           (ROOT / "src/apex/sales/A08_PAGE_DIAGNOSTIC_READ_ONLY.sql").read_text(), pages_total)
    print(f"Expected values: A08 {pages_total} pages, A05 {k} preserved pages")
    shutil.copy(reference / "A08_REFERENCE_COMPONENTS.txt", pkg / "sql" / "A08_REFERENCE_COMPONENTS.txt")
    gen = pkg / "apex" / "generator"
    gen.mkdir()
    shutil.copy(ref_sql, gen / ref_sql.name)
    shutil.copy(ref_a07, gen / ref_a07.name)
    shutil.copy(ROOT / "tools/apex-retarget/apex_retarget.js", gen / "apex_retarget.js")
    subprocess.run(["node", str(ROOT / "tools/apex-retarget/apex_retarget.js"), "html", "--template", str(ref_sql), "--source", str(ref_a07),
                    "--owned", f"{OWNED[0]}-{OWNED[1]}", "--title", f"Sales and Distribution Management {VERSION}",
                    "--out", str(pkg / "apex" / "APEX_COMPONENT_RETARGET.html")], check=True, stdout=subprocess.DEVNULL)
    print(f"Native reference export: {n} pages + Navigation Menu")

    css = pkg / "static-files"
    css.mkdir(parents=True)
    for name in ("aferp-modules.css", "aferp-modules.min.css"):
        src = ROOT / "src/ui/css" / name
        for d in ("", "css/"):
            if src.read_bytes() != (APP_DIR / "shared-components/static-files" / (d + name)).read_bytes():
                raise SystemExit(f"{d}{name}: generated static file differs from src/ui/css; rebuild")
        shutil.copy(src, css / name)
    # The new stylesheet must keep every line of the INVENTORY-DEV-1.2 file (Sales only adds rules).
    have = (css / "aferp-modules.css").read_text().splitlines()
    missing = [l for l in INV_CSS.read_text().splitlines() if l.strip() and l not in have]
    if missing:
        raise SystemExit(f"aferp-modules.css lost {len(missing)} line(s) of the INVENTORY-DEV-1.2 file, e.g. {missing[0][:80]}")
    print(f"Module stylesheet: every line of the INVENTORY-DEV-1.2 file kept ({len(have)} lines now)")

    for dst, src in DOCS.items():
        shutil.copy(ROOT / src, pkg / dst)
    (pkg / "docs").mkdir()
    for p in sorted(DOC_DIR.glob("*.md")):
        if p.name not in ("README.md", "INSTALLATION.md", "TEST_RESULTS.md"):
            shutil.copy(p, pkg / "docs" / p.name)
    (pkg / "tests").mkdir()
    for t in TESTS:
        shutil.copy(ROOT / t, pkg / "tests" / pathlib.Path(t).name)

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
        # Repository copy: everything except the full generated application (it is in the ZIP and rebuilt from source).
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
