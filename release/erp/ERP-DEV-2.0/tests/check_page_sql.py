#!/usr/bin/env python3
"""Compile every SQL query and PL/SQL fragment of generated APEX pages in the database, without running them.

Usage: check_page_sql.py <pages-dir> <first-page> <last-page> > check.sql
Then run check.sql in the parsing schema (for example WKSP_LABAIK). Each fragment is parsed with DBMS_SQL.PARSE:
queries are parsed only, and PL/SQL fragments are wrapped in an anonymous block that is compiled but never executed
(DBMS_SQL.EXECUTE is not called; bind variables become local variables so that the block is compiled in full). Invalid columns, views or package calls are reported as FAIL lines with the page,
the fragment kind and the Oracle error. The last line is "SUMMARY: <n> fragments, <m> failed".

This catches errors in dialogs and conditional regions that a browser crawl cannot reach with demonstration data.
"""
import pathlib, re, sys

pages_dir, lo, hi = pathlib.Path(sys.argv[1]), int(sys.argv[2]), int(sys.argv[3])
frags = []
for f in sorted(pages_dir.glob("p*.apx")):
    m = re.match(r"p(\d+)-", f.name)
    if not m or not lo <= int(m.group(1)) <= hi:
        continue
    pid = int(m.group(1))
    lines = f.read_text().splitlines()
    i = 0
    while i < len(lines):
        line = lines[i]
        fm = re.match(r"\s*(plsqlCode|plsqlFunctionBody|sqlQuery|plsqlExpression):\s*(.*)$", line)
        if fm:
            kind, rest = fm.group(1), fm.group(2).strip()
            context = " ".join(x.strip() for x in lines[max(0, i - 4):i])
            if rest == "" and i + 1 < len(lines) and lines[i + 1].strip().startswith("```"):
                j = i + 2
                body = []
                while not lines[j].strip().startswith("```"):
                    body.append(lines[j])
                    j += 1
                code = "\n".join(body)
                i = j
            else:
                code = rest
            frags.append((pid, kind, "functionBodyReturningBoolean" in context, code))
        i += 1


def wrap(kind, boolean, code):
    """PL/SQL blocks with bind variables are only compiled when they are executed, so binds are replaced by
    local variables of an enclosing block: the block is then compiled in full by DBMS_SQL.PARSE."""
    code = code.strip()
    if kind == "sqlQuery":
        return code
    names = sorted(set(re.findall(r":([A-Za-z][A-Za-z0-9_$#]*)", code)))
    code = re.sub(r":([A-Za-z][A-Za-z0-9_$#]*)", lambda m: "b_" + m.group(1).replace("$", "_").replace("#", "_"), code)
    decl = "".join(f" b_{n.replace('$', '_').replace('#', '_')} varchar2(32767);" for n in names)
    if kind == "plsqlExpression":
        return f"declare{decl} l_b boolean; begin l_b := ({code}); end;"
    if kind == "plsqlFunctionBody":
        rt = "boolean" if boolean else "clob"
        return f"declare{decl} function af_f return {rt} is begin\n{code}\nend; begin null; end;"
    return f"declare{decl} begin\n{code}\nend;"


out = ["set serveroutput on size unlimited", "set define off", "declare",
       "  c integer := dbms_sql.open_cursor; n pls_integer := 0; bad pls_integer := 0;",
       "  procedure chk(p_page in number, p_kind in varchar2, p_text in clob) is",
       "  begin",
       "    n := n + 1;",
       "    dbms_sql.parse(c, p_text, dbms_sql.native);",
       "  exception when others then",
       "    bad := bad + 1;",
       "    dbms_output.put_line('FAIL page ' || p_page || ' ' || p_kind || ': ' || substr(sqlerrm, 1, 300) || ' :: '",
       "      || substr(replace(replace(p_text, chr(10), ' '), '  ', ' '), 1, 160));",
       "  end;",
       "begin"]
for pid, kind, boolean, code in frags:
    text = wrap(kind, boolean, code)
    for delim in "~^|#!@":
        if delim + "'" not in text:
            break
    else:
        raise SystemExit(f"no quote delimiter for page {pid}")
    out.append(f"  chk({pid}, '{kind}', q'{delim}{text}{delim}');")
out += ["  dbms_sql.close_cursor(c);",
        "  dbms_output.put_line('SUMMARY: ' || n || ' fragments, ' || bad || ' failed');",
        "end;", "/"]
print("\n".join(out))
