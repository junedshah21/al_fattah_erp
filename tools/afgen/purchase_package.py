#!/usr/bin/env python3
"""Assemble the Purchase incremental installation package for Application 165858.

usage: purchase_package.py <output-dir> [--components PURCHASE_COMPONENTS_165858.sql]

Builds the database scripts (purchase_install.py) and the APEXlang application
(build_free_development.py), then collects into <output-dir>/AL_FATTAH_PURCHASE_<version>/:

  README.md                 installation guide (docs/PURCHASE_INSTALLATION.md)
  PROGRESS.md, TEST_RESULTS.md
  sql/                      P00..P99 database scripts, A05 APEX preflight and A06 preservation snapshot (read only)
  apex/app/                 complete generated APEXlang application (input folder for SQLcl)
  apex/IMPORT_FILES.txt     the only APEX files imported into Application 165858
  apex/PURCHASE_COMPONENTS_165858.sql
                            the same components as one App Builder component-import file (built by
                            purchase_apex_sql.py from the SQLcl APEXlang compiler output; --components)
  static-files/css/         module stylesheet (normal and minified) for manual upload
  tests/                    browser test scripts (local QA instances only)
  SHA256SUMS.txt            checksums of every file above

and a ZIP of that folder next to it. Nothing is written into the repository.
"""
import hashlib, pathlib, re, shutil, subprocess, sys, zipfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "afgen"))
import purchase_install  # noqa: E402

VERSION = purchase_install.VERSION
APP_DIR = ROOT / "apex" / "aferp-free-development"
# Purchase pages, the navigation menu (Purchase entries) and page 2 (module directory card).
IMPORT_FILES = ["pages/p30*.apx", "shared-components/lists/navigation-menu.apx", "pages/p00002-eval-2.apx"]
DOCS = {"README.md": "docs/PURCHASE_INSTALLATION.md", "PROGRESS.md": "docs/PURCHASE_PROGRESS.md",
        "TEST_RESULTS.md": "docs/PURCHASE_TEST_RESULTS.md"}
TESTS = ["tests/e2e/purlib.js", "tests/e2e/t_purchase_flow.js", "tests/e2e/t_purchase_crawl.js",
         "tests/e2e/t_purchase_security.js", "tests/e2e/t_purchase_ui.js", "tests/e2e/t_purchase_closure.js",
         "tests/e2e/t_purchase_isolation.js", "tests/e2e/purchase_isolation_fixture.sql", "tests/e2e/make_qa_multiuser_copy.py",
         "tests/e2e/t_appbuilder_import.js", "tests/e2e/t_appbuilder_static_css.js"]


def check_components(path: pathlib.Path, matched):
    """The App Builder file must target 165858 and contain exactly the generated Purchase pages and page 2."""
    head = path.read_text(encoding="utf-8")[:20000]
    if "--   Application:     165858" not in head:
        raise SystemExit(f"{path.name}: not built for application 165858 (use purchase_apex_sql.py --app 165858)")
    pages = sorted(int(x) for x in re.findall(r"^--     PAGE: (\d+)$", head, re.M))
    want = sorted(int(re.match(r"pages/p0*(\d+)-", m).group(1)) for m in matched if m.startswith("pages/"))
    if pages != want:
        raise SystemExit(f"{path.name}: manifest pages differ from the generated application "
                         f"(missing {sorted(set(want) - set(pages))}, extra {sorted(set(pages) - set(want))})")
    return len(pages)


def main(out_root: pathlib.Path, components: pathlib.Path = None):
    pkg = out_root / f"AL_FATTAH_PURCHASE_{VERSION}"
    if pkg.exists():
        shutil.rmtree(pkg)
    (pkg / "sql").mkdir(parents=True)
    purchase_install.build(pkg / "sql")
    shutil.copy(ROOT / "src/apex/purchase/A05_APEX_PREFLIGHT_READ_ONLY.sql", pkg / "sql")
    shutil.copy(ROOT / "src/apex/purchase/A06_PRESERVATION_SNAPSHOT_READ_ONLY.sql", pkg / "sql")

    subprocess.run([sys.executable, str(ROOT / "tools/afgen/build_free_development.py"), str(out_root / "_build")],
                   check=True, stdout=subprocess.DEVNULL)
    shutil.copytree(APP_DIR, pkg / "apex" / "app")
    matched = sorted({p.relative_to(APP_DIR).as_posix() for g in IMPORT_FILES for p in APP_DIR.glob(g)})
    if not any(m.startswith("pages/p3") for m in matched) or "pages/p00002-eval-2.apx" not in matched:
        raise SystemExit("generated application is missing Purchase pages or page 2")
    (pkg / "apex" / "IMPORT_FILES.txt").write_text(
        "# Files imported into Application 165858 (SQLcl -files argument, one quoted list):\n"
        + " ".join(IMPORT_FILES) + "\n\n# Expanded (" + str(len(matched)) + " files):\n" + "\n".join(matched) + "\n")
    if components:
        n = check_components(components, matched)
        shutil.copy(components, pkg / "apex" / "PURCHASE_COMPONENTS_165858.sql")
        print(f"App Builder component file: {n} pages")

    css = pkg / "static-files" / "css"
    css.mkdir(parents=True)
    for n in ("aferp-modules.css", "aferp-modules.min.css"):
        src = ROOT / "src/ui/css" / n
        if src.read_bytes() != (APP_DIR / "shared-components/static-files/css" / n).read_bytes():
            raise SystemExit(f"{n}: generated static file differs from src/ui/css; rebuild")
        shutil.copy(src, css / n)

    for dst, src in DOCS.items():
        shutil.copy(ROOT / src, pkg / dst)
    (pkg / "tests").mkdir()
    for t in TESTS:
        shutil.copy(ROOT / t, pkg / "tests" / pathlib.Path(t).name)

    sums = []
    for p in sorted(pkg.rglob("*")):
        if p.is_file():
            sums.append(f"{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.relative_to(pkg).as_posix()}")
    (pkg / "SHA256SUMS.txt").write_text("\n".join(sums) + "\n")

    z = out_root / f"{pkg.name}.zip"
    with zipfile.ZipFile(z, "w", zipfile.ZIP_DEFLATED) as zf:
        for p in sorted(pkg.rglob("*")):
            if p.is_file():
                zf.write(p, p.relative_to(out_root).as_posix())
    shutil.rmtree(out_root / "_build", ignore_errors=True)
    print(f"{pkg} ({len(sums)} files)\n{z} ({z.stat().st_size} bytes, sha256 {hashlib.sha256(z.read_bytes()).hexdigest()})")


if __name__ == "__main__":
    args = sys.argv[1:]
    comp = None
    if "--components" in args:
        i = args.index("--components")
        comp = pathlib.Path(args[i + 1]).resolve()
        del args[i:i + 2]
    main(pathlib.Path(args[0]).resolve(), comp)
