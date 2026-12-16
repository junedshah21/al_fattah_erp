#!/usr/bin/env python3
"""Regenerate all generated artifacts.  Usage: python3 tools/afgen/build.py"""
import pathlib, sys
HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
ROOT = HERE.parents[1]
import ddl  # noqa: E402

def write(path: pathlib.Path, text: str):
    path.parent.mkdir(parents=True, exist_ok=True)
    old = path.read_text() if path.exists() else None
    if old != text:
        path.write_text(text)
        print("wrote", path.relative_to(ROOT))

def check_model():
    """Fail the build when a column's allowed values do not fit the column."""
    import re, model
    bad = []
    for e in model.ENTITIES:
        for c in e.cols:
            m = re.match(r"VARCHAR2\((\d+)", c.type or "")
            if not (m and c.values):
                continue
            for v in c.values:
                code = v[0] if isinstance(v, tuple) else v
                if isinstance(code, str) and len(code) > int(m.group(1)):
                    bad.append(f"{e.table}.{c.name}: '{code}' exceeds {c.type}")
    if bad:
        raise SystemExit("model check failed:\n  " + "\n  ".join(bad))

def main():
    check_model()
    for name, text in ddl.emit_all().items():
        write(ROOT / "src/database/generated" / name, text)
    try:
        import apexgen  # noqa
        apexgen.main(ROOT)
    except ModuleNotFoundError as ex:
        if ex.name != "apexgen":
            raise
    try:
        import docgen  # noqa
        docgen.main(ROOT)
    except ModuleNotFoundError as ex:
        if ex.name != "docgen":
            raise

if __name__ == "__main__":
    main()
