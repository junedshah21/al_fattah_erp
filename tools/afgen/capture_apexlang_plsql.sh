#!/usr/bin/env bash
# Captures the PL/SQL that the Oracle APEXlang compiler (SQLcl `apex import -files`) generates for
# the Purchase components, by importing them into a THROWAWAY reference copy of the application on a
# local development database while a SQL trace is active for that one SQLcl session.
# The resulting trace is the input of purchase_apex_sql.py. Never point this at a hosted or shared
# database: it creates a logon trigger for the duration of the import and imports into COPY_APP.
#
# Required environment (local development only; no credential is stored in the repository):
#   SQLCL        path to the SQLcl `sql` launcher
#   DB_CONTAINER docker container running the database (e.g. affdb)
#   SYS_PW_FILE  file holding the local SYS password
#   APP_PW_FILE  file holding the parsing-schema password
#   APP_SCHEMA   parsing schema (e.g. WKSP_LABAIK); WORKSPACE (e.g. LABAIK)
#   COPY_APP     throwaway application id to import into (e.g. 965858); COPY_ALIAS its alias
#   APP_DIR      generated APEXlang application directory; OUT_DIR where the trace is written
# usage: capture_apexlang_plsql.sh "<files list as given to apex import -files>"
set -euo pipefail
FILES=$1
: "${SQLCL:?}" "${DB_CONTAINER:?}" "${SYS_PW_FILE:?}" "${APP_PW_FILE:?}" "${APP_SCHEMA:?}" "${WORKSPACE:?}"
: "${COPY_APP:?}" "${COPY_ALIAS:?}" "${APP_DIR:?}" "${OUT_DIR:?}"
case "$COPY_APP" in 165858) echo "refusing: COPY_APP must be a throwaway copy, not the main application" >&2; exit 1;; esac
TAG="AFAPXLANG$(date +%s)"
sys() {
  docker exec -i "$DB_CONTAINER" bash -c "sqlplus -s -l 'sys/\"$(cat "$SYS_PW_FILE")\"@localhost/FREEPDB1 as sysdba'"
}
sys <<SQL
create or replace trigger sys.af_apexlang_capture after logon on database
begin
  if user = '$APP_SCHEMA' and lower(sys_context('userenv', 'client_program_name')) not like '%ords%' then
    execute immediate 'alter session set max_dump_file_size = unlimited';
    execute immediate 'alter session set tracefile_identifier = ''$TAG''';
    execute immediate 'alter session set events ''10046 trace name context forever, level 1''';
  end if;
end;
/
exit
SQL
cleanup() { sys <<<"drop trigger sys.af_apexlang_capture;
exit" >/dev/null; }
trap cleanup EXIT
(cd "$APP_DIR" && "$SQLCL" -S /nolog <<SQL
connect $APP_SCHEMA/"$(cat "$APP_PW_FILE")"@//localhost:1521/FREEPDB1
apex import -input "$APP_DIR" -id $COPY_APP -alias $COPY_ALIAS -workspace $WORKSPACE -files "$FILES"
exit
SQL
)
mkdir -p "$OUT_DIR"
for f in $(docker exec "$DB_CONTAINER" bash -c "ls -tr /opt/oracle/diag/rdbms/free/FREE/trace/*${TAG}*.trc"); do
  docker cp "$DB_CONTAINER:$f" "$OUT_DIR/" >/dev/null
  echo "$OUT_DIR/$(basename "$f")"
done
