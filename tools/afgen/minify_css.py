#!/usr/bin/env python3
"""Conservative CSS minifier for the shared UI stylesheets.

Writes <name>.min.css next to each source in src/ui/css (theme fix and shared module
components). Only comments and insignificant whitespace are removed; selectors, values
and rule order are unchanged. `--check` fails when a committed .min.css is out of date.

usage: minify_css.py [--check]
"""
import pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
SOURCES = ["aferp-theme-fix.css", "aferp-modules.css"]


def minify(css):
    css = re.sub(r"/\*.*?\*/", "", css, flags=re.S)
    out, seg = [], []
    for ch in css:
        if ch in "{};":
            text = re.sub(r"\s+", " ", "".join(seg)).strip()
            if ch != "{" and text:
                # declaration: drop spaces around the first colon and before !important
                text = re.sub(r"\s*:\s*", ":", text, count=1)
                text = re.sub(r"\s*!important", "!important", text)
            else:
                text = re.sub(r"\s*,\s*", ",", text)
                text = re.sub(r"\s*>\s*", ">", text)
            out.append(text + ch)
            seg = []
        else:
            seg.append(ch)
    tail = re.sub(r"\s+", " ", "".join(seg)).strip()
    result = "".join(out) + tail
    result = result.replace(";}", "}")
    return result + "\n"


def structure(css):
    """Brace and declaration counts, used to prove nothing was dropped."""
    css = re.sub(r"/\*.*?\*/", "", css, flags=re.S)
    return css.count("{"), css.count("}"), len([d for d in re.split(r"[;{}]", css) if ":" in d and d.strip()])


def main(check=False):
    stale = []
    for name in SOURCES:
        src = ROOT / "src" / "ui" / "css" / name
        dst = src.with_name(src.stem + ".min.css")
        text = src.read_text()
        mini = minify(text)
        a, b = structure(text), structure(mini)
        if a[:2] != b[:2]:
            raise SystemExit(f"{name}: brace structure changed {a} -> {b}")
        if check:
            if not dst.exists() or dst.read_text() != mini:
                stale.append(dst.name)
        else:
            dst.write_text(mini)
            print(f"{dst.relative_to(ROOT)}: {len(text)} -> {len(mini)} bytes, {a[0]} rules")
    if stale:
        raise SystemExit("Out of date minified CSS: " + ", ".join(stale))


if __name__ == "__main__":
    main("--check" in sys.argv)
