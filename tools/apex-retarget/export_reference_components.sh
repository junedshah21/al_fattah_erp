#!/usr/bin/env bash
# Exports a module's components from the REFERENCE application (a local development instance, never
# apex.oracle.com) as a genuine Oracle APEX component export, using SQLcl "apex export-components",
# and writes the reference A07 output next to it. Both are inputs of apex_retarget.js.
#
#   export_reference_components.sh <out dir> <schema> <password file> <connect> <app id> \
#       <first page> <last page> "<extra pages, e.g. 2>" "<list static ids, e.g. navigation-menu>"
#
# The password is read from a file (mode 600) and passed to SQLcl through a temporary script that is
# deleted on exit; it is never printed. Requires SQLcl on PATH as "sql" (or set SQLCL=/path/to/sql).
# A07=<path> selects the module's A07 script (default: the Purchase copy; the script is the same for every module).
set -euo pipefail
[ $# -eq 9 ] || { sed -n 2,9p "$0"; exit 2; }
out=$1 schema=$2 pwfile=$3 conn=$4 app=$5 first=$6 last=$7 extra=$8 lists=$9
sql=${SQLCL:-sql}
here=$(cd "$(dirname "$0")" && pwd)
a07=${A07:-$(cd "$here/../.." && pwd)/src/apex/purchase/A07_TARGET_COMPONENT_IDS_READ_ONLY.sql}
[[ $schema =~ ^[A-Za-z][A-Za-z0-9_$#]*$ && $app =~ ^[0-9]+$ && $first =~ ^[0-9]+$ && $last =~ ^[0-9]+$ ]] || { echo "bad arguments" >&2; exit 2; }
mkdir -p "$out"; out=$(cd "$out" && pwd)
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT; chmod 700 "$tmp"
pw=$(cat "$pwfile")

# 1. Component list: pages of the module range, extra pages, and the named lists (by static id).
{
  printf 'connect %s/"%s"@%s\n' "$schema" "$pw" "$conn"
  printf 'set heading off feedback off pagesize 0 linesize 4000 trimspool on\n'
  printf "select 'PAGE:' || page_id from apex_application_pages where application_id = %s and (page_id between %s and %s" "$app" "$first" "$last"
  for p in $extra; do [[ $p =~ ^[0-9]+$ ]] && printf ' or page_id = %s' "$p"; done
  printf ') order by page_id;\n'
  for l in $lists; do [[ $l =~ ^[a-z0-9_-]+$ ]] && printf "select 'LIST:' || list_id from apex_application_lists where application_id = %s and static_id = '%s';\n" "$app" "$l"; done
  printf 'exit\n'
} > "$tmp/list.sql"
comps=$("$sql" -S /nolog @"$tmp/list.sql" 2>&1 | tr -d " \r\t" | grep -E '^(PAGE|LIST):[0-9]+$' | tr '\n' ' ')
[ -n "$comps" ] || { echo "no components found" >&2; exit 1; }

# 2. Native component export and the reference A07 output.
sed "s/c_app          constant number         := 165858;/c_app          constant number         := $app;/" "$a07" > "$tmp/a07.sql"
{
  printf 'connect %s/"%s"@%s\n' "$schema" "$pw" "$conn"
  printf 'cd %s\n' "$tmp"
  printf 'apex export-components -applicationid %s -expcomponents "%s"\n' "$app" "$comps"
  printf 'set serveroutput on size unlimited\nspool %s/reference_a07.txt\n@%s/a07.sql\nspool off\nexit\n' "$tmp" "$tmp"
} > "$tmp/exp.sql"
"$sql" -S /nolog @"$tmp/exp.sql" >/dev/null
[ -s "$tmp/f$app.sql" ] || { echo "export failed" >&2; exit 1; }
mv "$tmp/f$app.sql" "$out/reference_f$app.sql"
mv "$tmp/reference_a07.txt" "$out/reference_a07.txt"
echo "components: $(echo "$comps" | wc -w)"
echo "written: $out/reference_f$app.sql $out/reference_a07.txt"
