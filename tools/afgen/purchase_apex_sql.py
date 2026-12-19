#!/usr/bin/env python3
"""SUPERSEDED (PURCHASE-DEV-1.1): do not use its output for App Builder imports.

The file this tool writes starts import_begin with expressions instead of literals (workspace id from
wwv_flow_application_install.get_workspace_id, p_is_apexlang ...). App Builder cannot read the header
(Imported File Workspace ID, Application and Version are blank); APEX 26.2.0 imported it anyway, but
apex.oracle.com (APEX 26.2.2) rejects it with "File is not a valid Oracle APEX component import file".
The hosted route now uses a genuine native component export retargeted to the owner's ids:
tools/apex-retarget (export_reference_components.sh, apex_retarget.js) and A07. Kept for history only.

Builds the Purchase APEX component installation script (SQL) for App Builder > Import.

App Builder imports APEXlang only as a whole application (a ZIP with application.apx) and rejects
single .apx files, and the PL/SQL API does the same. SQLcl `apex import -files` is the supported
partial APEXlang import: its APEXlang compiler turns the selected files into PL/SQL blocks that
start with wwv_flow_imp.import_begin(p_is_apexlang_comp_import => true) and refer to every
existing component by name (wwv_imp_util.load_component_id / get_reference_id), never by id.

This tool takes those compiler-generated blocks, exactly as SQLcl sent them to the database
(captured with a SQL trace while importing into a throwaway reference copy; see
capture_apexlang_plsql.sh), and writes them as a component export file that App Builder imports
into an existing application. Nothing in the blocks is edited except the application id default in
import_begin, which is pinned to the target application when the installer does not set one.

usage: purchase_apex_sql.py <trace files in time order ...> --app 165858 --out <file.sql>
"""
import argparse
import hashlib
import re
import sys
from pathlib import Path


def statements(trace_files):
    """Top-level (dep=0) statements from Oracle 10046 trace files, in execution order."""
    out = []
    for fn in trace_files:
        lines = Path(fn).read_text(encoding="utf-8", errors="strict").split("\n")
        i = 0
        while i < len(lines):
            m = re.match(r"^PARSING IN CURSOR #\d+ len=(\d+) dep=(\d+)", lines[i])
            if m:
                j = i + 1
                buf = []
                while j < len(lines) and lines[j] != "END OF STMT":
                    buf.append(lines[j])
                    j += 1
                text = "\n".join(buf)
                if m.group(2) == "0":
                    # len= is the statement length in bytes: a mismatch means a truncated capture
                    if len(text.encode("utf-8")) != int(m.group(1)):
                        sys.exit(f"{fn}: statement length mismatch ({len(text.encode('utf-8'))} vs {m.group(1)})")
                    out.append(text)
                i = j
            i += 1
    return out


def fold_constants(b):
    """Replace the compiler's constant CASE expressions (rejected by App Builder's parser) with the
    value each one always evaluates to. Only these exact literal forms are folded."""
    # case when 'X' = 'Y' then A else B end, with literal X, Y, A, B
    def lit(m):
        x, y, a, c = m.group(1), m.group(2), m.group(3), m.group(4)
        return f"=> {a if x == y else c}"
    b = re.sub(r"=>\s*case when ('(?:[^'\n]|'')*') = ('(?:[^'\n]|'')*') then ('(?:[^'\n]|'')*') else ('(?:[^'\n]|'')*') end", lit, b)
    # authorization reference: 'name' is never MUST_NOT_BE_PUBLIC_USER here, and
    # `case when false then '!' end` is null, so the value is the referenced scheme id as text.
    def auth(m):
        if m.group(1) == "'MUST_NOT_BE_PUBLIC_USER'":
            sys.exit("unexpected MUST_NOT_BE_PUBLIC_USER authorization")
        return f"=> {m.group(2)}"
    b = re.sub(r"=>\s*case when ('(?:[^'\n]|'')*') = 'MUST_NOT_BE_PUBLIC_USER' then 'MUST_NOT_BE_PUBLIC_USER' else "
               r"case when false then '!' end \|\| (to_char\( wwv_imp_util\.get_reference_id\( \d+, wwv_flow_t_varchar2\( '[^'\n]*' \), p_has_to_exist=> true \) \)) end",
               auth, b)
    # import_end: case when true then false else nvl(...) end  ->  false
    b = re.sub(r"=>\s*case when true then false else nvl\( wwv_flow_application_install\.get_auto_install_sup_obj, false \) end", "=> false", b)
    return b


def normalise(block, is_first):
    """App Builder's import accepts only plain `begin <API calls> end;` blocks (its parser rejects the
    compiler's declare section, IF statement and exception handler). Remove exactly those wrappers;
    every API call is kept unchanged. The wrappers only carried the source location for error
    messages (l_source) and a no-op `if not true then remove_flow`."""
    b, n = re.subn(r"\Adeclare\n\s*l_source varchar2\(4000\);\n\s*LF constant varchar2\(1\) := chr\(10\);\nbegin\n", "begin\n", block)
    if n != 1:
        sys.exit("unexpected block header")
    if is_first:
        b, n = re.subn(r"\nif not true then\n\s*wwv_flow_imp\.remove_flow\(wwv_flow\.g_flow_id\);\nend if;\n", "\n", b)
        if n != 1:
            sys.exit("first block: no-op remove_flow guard not found")
    b = re.sub(r"(?m)^l_source := (?:'[^'\n]*'|null);\n", "", b)
    b, n = re.subn(r"\nexception\n\s*when others then\n(?:\s*--[^\n]*\n)?\s*wwv_imp_util\.apexlang_exception_handler\( p_source => l_source \);\nend;\s*\Z", "\nend;", b)
    if n != 1:
        sys.exit("unexpected block exception handler")
    b = fold_constants(b)
    if re.search(r"\bl_source\b|\bLF\b|\bremove_flow\b|^\s*(if|declare|exception)\b|=>\s*case\b", b, re.M | re.I):
        sys.exit("block still contains compiler wrapper code")
    return b


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("traces", nargs="+")
    ap.add_argument("--app", type=int, required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--manifest", default="", help="file with the imported APEXlang file names, one per line")
    a = ap.parse_args()

    blocks = [s for s in statements(a.traces) if re.match(r"\s*declare\s+l_source varchar2\(4000\);", s)]
    if not blocks:
        sys.exit("no APEXlang import blocks found in the trace")
    first, last = blocks[0], blocks[-1]
    if "wwv_flow_imp.import_begin" not in first or not re.search(r"p_is_apexlang_comp_import\s*=>\s*true", first):
        sys.exit("first block is not a component-mode import_begin")
    if "wwv_flow_imp.import_end" not in last:
        sys.exit("last block does not end the import")
    if sum("wwv_flow_imp.import_begin" in b for b in blocks) != 1 or sum("wwv_flow_imp.import_end" in b for b in blocks) != 1:
        sys.exit("expected exactly one import_begin and one import_end (one SQLcl import per capture)")
    if re.search(r"wwv_flow_imp\.remove_flow", first) and not re.search(r"if not true then\s+wwv_flow_imp\.remove_flow", first):
        sys.exit("capture would remove the application: refusing")
    for b in blocks:
        if re.search(r"\b(165858|965858)\b", b):
            sys.exit("a block contains an application id literal; capture is not portable")

    blocks = [normalise(b, k == 0) for k, b in enumerate(blocks)]
    pinned, n = re.subn(r"p_default_application_id(\s*)=>\s*wwv_flow_application_install\.get_application_id,",
                        rf"p_default_application_id\1=> nvl(wwv_flow_application_install.get_application_id, {a.app}),",
                        blocks[0], count=1)
    if n != 1:
        sys.exit("could not find the application id default in import_begin")
    blocks[0] = pinned

    pages = sorted({int(p) for b in blocks for p in re.findall(r"l_source := 'pages/p(\d+)-", b)} |
                   {int(p) for p in re.findall(r"wwv_flow_imp_page\.create_page\(\s*p_id\s*=>\s*(\d+)", "\n".join(blocks))})
    files = Path(a.manifest).read_text().split() if a.manifest else []
    body = "\n/\n".join(blocks) + "\n/\n"
    digest = hashlib.sha256(body.encode("utf-8")).hexdigest()

    head = f"""prompt --application/set_environment
set define off verify off feedback off
whenever sqlerror exit sql.sqlcode rollback
--------------------------------------------------------------------------------
--
-- Al Fattah ERP — Purchase Management APEX components (component installation)
--
-- Import with App Builder > Import > "Application, Page or Component Export"
-- into the EXISTING application {a.app}. Nothing else in the application is changed:
-- the blocks below create or replace only the components named in the manifest
-- and look up every other component (templates, page groups, authorizations,
-- lists) by name in the target application.
--
-- The blocks are the PL/SQL generated by the Oracle APEXlang compiler (SQLcl
-- `apex import -files`) from the repository's APEXlang files, unchanged except
-- for the application id default in import_begin and the removal of the compiler's
-- error-location wrapper (declare/l_source/exception handler and a no-op
-- "if not true then remove_flow") and the folding of constant CASE expressions to
-- the value they always have; App Builder's import parser accepts neither.
-- Do not edit.
--
--   Application:     {a.app}
--   Export Type:     Component Export
--   Manifest
--     LIST: navigation-menu (Purchase entries)
""" + "".join(f"--     PAGE: {p}\n" for p in pages) + f"""--   Manifest End
--   Blocks:          {len(blocks)}
--   Body SHA-256:    {digest}
--
--------------------------------------------------------------------------------
"""
    if files:
        head += "-- Source files:\n" + "".join(f"--   {f}\n" for f in files) + "--------------------------------------------------------------------------------\n"
    tail = "begin\n  commit;\nend;\n/\nset verify on feedback on define on\nprompt  ...done\n"
    Path(a.out).write_text(head + body + tail, encoding="utf-8")
    print(f"{a.out}: {len(blocks)} blocks, {len(pages)} pages, {len(head + body + tail)} characters, body sha256 {digest}")


if __name__ == "__main__":
    main()
