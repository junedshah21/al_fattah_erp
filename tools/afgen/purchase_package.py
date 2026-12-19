#!/usr/bin/env python3
"""Assemble the Purchase incremental installation package for Application 165858.

usage: purchase_package.py <output-dir> --reference <dir with reference_f165858.sql and reference_a07.txt>

Builds the database scripts (purchase_install.py) and the APEXlang application
(build_free_development.py), then collects into <output-dir>/AL_FATTAH_PURCHASE_<version>/:

  README.md                 installation guide (docs/PURCHASE_INSTALLATION.md)
  PROGRESS.md, TEST_RESULTS.md
  sql/                      P00..P99 database scripts; A05 APEX preflight, A06 preservation snapshot and
                            A07 target component ids (all three read only)
  apex/APEX_COMPONENT_RETARGET.html
                            offline generator: reads the owner's A07 output and writes the native component
                            file for the owner's own workspace and application (tools/apex-retarget)
  apex/generator/           its inputs and command-line version: the genuine native component export of the
                            reference application (SQLcl apex export-components; tools/apex-retarget/
                            export_reference_components.sh), the reference A07 output, apex_retarget.js
  apex/app/                 complete generated APEXlang application (input folder for SQLcl, local route)
  apex/IMPORT_FILES.txt     the only APEX files imported into Application 165858 on the local route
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
         "tests/e2e/t_appbuilder_import.js", "tests/e2e/t_appbuilder_static_css.js", "tests/e2e/sqlworkshop.js"]


def check_components(path: pathlib.Path, matched):
    """The reference export must be a literal native component export of 165858 with exactly the generated
    Purchase pages, page 2 and the Navigation Menu list."""
    head = path.read_text(encoding="utf-8")[:20000]
    if "--   Application:     165858" not in head or "Export Type:     Component Export" not in head:
        raise SystemExit(f"{path.name}: not a component export of application 165858")
    if "p_is_apexlang" in path.read_text(encoding="utf-8") or "p_default_workspace_id=>wwv" in head:
        raise SystemExit(f"{path.name}: APEXlang-generated, not a native export")
    if len(re.findall(r"^--     LIST: \d+$", head, re.M)) != 1:
        raise SystemExit(f"{path.name}: the Navigation Menu list is not in the manifest")
    pages = sorted(int(x) for x in re.findall(r"^--     PAGE: (\d+)$", head, re.M))
    want = sorted(int(re.match(r"pages/p0*(\d+)-", m).group(1)) for m in matched if m.startswith("pages/"))
    if pages != want:
        raise SystemExit(f"{path.name}: manifest pages differ from the generated application "
                         f"(missing {sorted(set(want) - set(pages))}, extra {sorted(set(pages) - set(want))})")
    return len(pages)


def main(out_root: pathlib.Path, reference: pathlib.Path):
    pkg = out_root / f"AL_FATTAH_PURCHASE_{VERSION}"
    if pkg.exists():
        shutil.rmtree(pkg)
    (pkg / "sql").mkdir(parents=True)
    purchase_install.build(pkg / "sql")
    shutil.copy(ROOT / "src/apex/purchase/A05_APEX_PREFLIGHT_READ_ONLY.sql", pkg / "sql")
    shutil.copy(ROOT / "src/apex/purchase/A06_PRESERVATION_SNAPSHOT_READ_ONLY.sql", pkg / "sql")
    shutil.copy(ROOT / "src/apex/purchase/A07_TARGET_COMPONENT_IDS_READ_ONLY.sql", pkg / "sql")

    subprocess.run([sys.executable, str(ROOT / "tools/afgen/build_free_development.py"), str(out_root / "_build")],
                   check=True, stdout=subprocess.DEVNULL)
    shutil.copytree(APP_DIR, pkg / "apex" / "app")
    matched = sorted({p.relative_to(APP_DIR).as_posix() for g in IMPORT_FILES for p in APP_DIR.glob(g)})
    if not any(m.startswith("pages/p3") for m in matched) or "pages/p00002-eval-2.apx" not in matched:
        raise SystemExit("generated application is missing Purchase pages or page 2")
    (pkg / "apex" / "IMPORT_FILES.txt").write_text(
        "# Files imported into Application 165858 (SQLcl -files argument, one quoted list):\n"
        + " ".join(IMPORT_FILES) + "\n\n# Expanded (" + str(len(matched)) + " files):\n" + "\n".join(matched) + "\n")
    ref_sql, ref_a07 = reference / "reference_f165858.sql", reference / "reference_a07.txt"
    n = check_components(ref_sql, matched)
    gen = pkg / "apex" / "generator"
    gen.mkdir()
    shutil.copy(ref_sql, gen / ref_sql.name)
    shutil.copy(ref_a07, gen / ref_a07.name)
    shutil.copy(ROOT / "tools/apex-retarget/apex_retarget.js", gen / "apex_retarget.js")
    tool = ROOT / "tools/apex-retarget/apex_retarget.js"
    subprocess.run(["node", str(tool), "html", "--template", str(ref_sql), "--source", str(ref_a07), "--owned", "30000-30999",
                    "--title", f"Purchase Management {VERSION}", "--out", str(pkg / "apex" / "APEX_COMPONENT_RETARGET.html")],
                   check=True, stdout=subprocess.DEVNULL)
    print(f"Native reference export: {n} pages + Navigation Menu")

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
    if len(args) != 3 or args[1] != "--reference":
        raise SystemExit(__doc__)
    main(pathlib.Path(args[0]).resolve(), pathlib.Path(args[2]).resolve())
