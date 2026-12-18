#!/usr/bin/env python3
"""Assemble the Purchase incremental installation package for Application 165858.

usage: purchase_package.py <output-dir>

Builds the database scripts (purchase_install.py) and the APEXlang application
(build_free_development.py), then collects into <output-dir>/AL_FATTAH_PURCHASE_<version>/:

  README.md                 installation guide (docs/PURCHASE_INSTALLATION.md)
  PROGRESS.md, TEST_RESULTS.md
  sql/                      P00..P99 database scripts and A05 APEX preflight (read only)
  apex/app/                 complete generated APEXlang application (input folder for SQLcl)
  apex/IMPORT_FILES.txt     the only APEX files imported into Application 165858
  static-files/css/         module stylesheet (normal and minified) for manual upload
  tests/                    browser test scripts (local QA instances only)
  SHA256SUMS.txt            checksums of every file above

and a ZIP of that folder next to it. Nothing is written into the repository.
"""
import hashlib, pathlib, shutil, subprocess, sys, zipfile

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
         "tests/e2e/t_purchase_security.js", "tests/e2e/t_purchase_ui.js"]


def main(out_root: pathlib.Path):
    pkg = out_root / f"AL_FATTAH_PURCHASE_{VERSION}"
    if pkg.exists():
        shutil.rmtree(pkg)
    (pkg / "sql").mkdir(parents=True)
    purchase_install.build(pkg / "sql")
    shutil.copy(ROOT / "src/apex/purchase/A05_APEX_PREFLIGHT_READ_ONLY.sql", pkg / "sql")

    subprocess.run([sys.executable, str(ROOT / "tools/afgen/build_free_development.py"), str(out_root / "_build")],
                   check=True, stdout=subprocess.DEVNULL)
    shutil.copytree(APP_DIR, pkg / "apex" / "app")
    matched = sorted({p.relative_to(APP_DIR).as_posix() for g in IMPORT_FILES for p in APP_DIR.glob(g)})
    if not any(m.startswith("pages/p3") for m in matched) or "pages/p00002-eval-2.apx" not in matched:
        raise SystemExit("generated application is missing Purchase pages or page 2")
    (pkg / "apex" / "IMPORT_FILES.txt").write_text(
        "# Files imported into Application 165858 (SQLcl -files argument, one quoted list):\n"
        + " ".join(IMPORT_FILES) + "\n\n# Expanded (" + str(len(matched)) + " files):\n" + "\n".join(matched) + "\n")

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
    main(pathlib.Path(sys.argv[1]).resolve())
