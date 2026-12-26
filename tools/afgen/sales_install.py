#!/usr/bin/env python3
"""Build the additive Sales & Distribution installation scripts (SALES-DEV-1.0) for the Free APEX persistent edition.

Reads the plain DDL / package sources of src/database/sales (and the shared AFD_CORE / AFD_AI packages that Sales
extends) and writes guarded SQL*Plus / SQL Workshop scripts. The safety model is the one of INVENTORY-DEV-1.2
(tools/afgen/inventory_install.py), reused here with the Sales names:

  S00_PREFLIGHT_READ_ONLY.sql        read-only checks: schema, Configuration / Purchase / Inventory installed and valid,
                                     legacy SALES_* tables listed (never used), invalid objects listed and classified
  S05_INVALID_OBJECT_BASELINE.sql    records once, before any change, the pre-existing unrelated invalid objects
                                     (AFD_SAL_INSTALL_BASELINE / _OBJ); refuses while an ERP object is invalid
  S10_MASTER_EXTENSIONS.sql          the access-grant capability check becomes a superset with the Sales capabilities
  S20_SALES_TABLES.sql               guarded CREATE TABLE / INDEX of the AFD_SAL_* tables
  S30_SHARED_INTEGRATION.sql         module-aware AFD_CORE and AFD_AI (Sales settings, numbering prefixes, AI provider)
  S31_PACKAGES_AND_VIEWS.sql         Sales specifications, views, guard triggers, bodies (dependency order)
  S35_AUDIT_TRIGGERS.sql             row audit + access triggers of the AFD_SAL_* tables
  S40_REFERENCE_DATA.sql             document types, AI tool catalog, component registration (insert-if-missing)
  S50_INVENTORY_INTEGRATION_CHECK.sql read-only: every Inventory API, argument and table Sales uses exists as expected
  S55_FINANCE_EVENTS_CHECK.sql       read-only: the integration outbox Sales writes to is present and idempotent
  S60_SYNTHETIC_DEMO_DATA.sql        optional fictional demo data through the business APIs (rerunnable)
  S80_FUNCTIONAL_TESTS.sql           automated database tests (rolled back)
  S90_POST_INSTALL_VERIFY.sql        read-only verification (includes the invalid-object gate)
  S99_ROLLBACK_EMPTY_INSTALL.sql     removes Sales objects only while they hold no data
Every installation script from S10 on starts by requiring the recorded baseline and ends with the invalid-object gate.

usage: sales_install.py <output-dir>
"""
import pathlib, re, sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import purchase_install as PI  # noqa: E402
import inventory_install as II  # noqa: E402

ROOT = pathlib.Path(__file__).resolve().parents[2]
SRC = ROOT / "src" / "database" / "sales"
PUR = ROOT / "src" / "database" / "purchase"
SCHEMA = PI.SCHEMA
VERSION = "SALES-DEV-1.0"

HEADER = PI.HEADER.replace("purchase_install.py (" + PI.VERSION + ")", "sales_install.py (" + VERSION + ")")
if HEADER == PI.HEADER:
    raise SystemExit("header marker not found")

REQUIRED_TABLES = list(dict.fromkeys(II.REQUIRED_TABLES + ["AFD_INV_SETTINGS", "AFD_INV_DOCS", "AFD_INV_DOC_LINES", "AFD_INV_LEDGER",
                                        "AFD_INV_RESERVATIONS", "AFD_INV_BATCHES", "AFD_CFG_DOCUMENT_TYPES",
                                        "AFD_CFG_DOCUMENT_SEQUENCES", "AFD_CFG_UNITS", "AFD_SAAS_COMPANIES"]))
REQUIRED_PACKAGES = II.REQUIRED_PACKAGES + ["AFD_INV", "AFD_INV_DOC", "AFD_INV_UI"]

# Row capability (Sales module) for direct writes from forms; skipped while the Sales engine runs. The guard triggers
# of 95_afd_sal_guards.sql add the document rules (status, representative restriction, approval, limits).
ADMIN = ["AFD_SAL_CUST_CATEGORIES", "AFD_SAL_ORGS", "AFD_SAL_TEAMS", "AFD_SAL_REPS", "AFD_SAL_TERRITORIES",
         "AFD_SAL_TERRITORY_REPS", "AFD_SAL_CHANNELS", "AFD_SAL_CREDIT_POLICIES", "AFD_SAL_COMMISSION_RULES", "AFD_SAL_TARGETS"]
PRICING = ["AFD_SAL_PRICE_LISTS", "AFD_SAL_PRICE_LINES", "AFD_SAL_DISCOUNT_RULES", "AFD_SAL_ITEM_TAX"]
ROW_CAPABILITY = {"AFD_SAL_SETTINGS": "case when inserting then 'VIEWER' else 'ADMIN' end"}
ROW_CAPABILITY.update({t: "'ADMIN'" for t in ADMIN})
ROW_CAPABILITY.update({t: "'PRICING_MANAGER'" for t in PRICING})
DEFAULT_CAP = "'VIEWER'"

# The Inventory interface Sales calls (checked by S50 against USER_ARGUMENTS / USER_TAB_COLUMNS, read only).
INV_API = {
    ("AFD_INV", "ASSERT_WH"): ["P_WAREHOUSE_ID"],
    ("AFD_INV", "IS_STOCK_ITEM"): ["P_ITEM_ID"],
    ("AFD_INV", "FREE_QTY"): ["P_ITEM_ID", "P_WAREHOUSE_ID"],
    ("AFD_INV", "LOCATION_FOR_ROLE"): ["P_WAREHOUSE_ID", "P_ROLE"],
    ("AFD_INV", "FIND_BATCH"): ["P_COMPANY_ID", "P_ITEM_ID", "P_BATCH_NO"],
    ("AFD_INV", "WH_LABEL"): ["P_WAREHOUSE_ID"],
    ("AFD_INV", "RESERVE"): ["P_ITEM_ID", "P_WAREHOUSE_ID", "P_QTY", "P_UNIT_ID", "P_SOURCE_MODULE", "P_SOURCE_DOC_TYPE",
                             "P_SOURCE_DOC_ID", "P_SOURCE_LINE_ID", "P_SOURCE_REF", "P_PARTIAL", "P_REQUEST_KEY"],
    ("AFD_INV", "ALLOCATE"): ["P_RESERVATION_ID", "P_QTY"],
    ("AFD_INV", "RELEASE"): ["P_RESERVATION_ID", "P_QTY", "P_REASON"],
    ("AFD_INV", "CANCEL_RESERVATION"): ["P_RESERVATION_ID", "P_REASON"],
    ("AFD_INV_DOC", "CREATE_DOC"): ["P_COMPANY_ID", "P_DOC_TYPE", "P_WAREHOUSE_ID", "P_DOC_DATE", "P_REFERENCE", "P_REASON_CODE"],
    ("AFD_INV_DOC", "ADD_LINE"): ["P_DOC_ID", "P_ITEM_ID", "P_QUANTITY", "P_UNIT_ID", "P_TO_LOCATION_ID", "P_BATCH_NO", "P_UNIT_COST",
                                  "P_SERIALS", "P_FROM_STATUS", "P_TO_STATUS"],
    ("AFD_INV_DOC", "SUBMIT"): ["P_DOC_ID", "P_ROW_VERSION", "P_REQUEST_KEY"],
    ("AFD_INV_DOC", "POST"): ["P_DOC_ID", "P_REQUEST_KEY"],
    ("AFD_INV_DOC", "REVERSE"): ["P_DOC_ID", "P_REASON", "P_REQUEST_KEY"],
    ("AFD_INV_DOC", "PICK_RESERVATION"): ["P_RESERVATION_ID", "P_REQUEST_KEY"],
    ("AFD_INV_DOC", "ISSUE_RESERVATION"): ["P_RESERVATION_ID", "P_QTY", "P_REFERENCE", "P_REQUEST_KEY"],
}
INV_COLUMNS = {
    "AFD_INV_LEDGER": ["DOC_ID", "MOVEMENT_TYPE", "VALUE_BASE", "ITEM_ID"],
    "AFD_INV_DOCS": ["DOC_ID", "DOC_NO", "DOC_STATUS", "DOC_TYPE"],
    "AFD_INV_DOC_LINES": ["LINE_ID", "DOC_ID", "BATCH_NO", "SERIAL_NUMBERS"],
    "AFD_INV_RESERVATIONS": ["RESERVATION_ID", "RES_STATUS", "SOURCE_MODULE", "SOURCE_LINE_ID", "REQUEST_KEY"],
    "AFD_INTEGRATION_EVENTS": ["COMPANY_ID", "TARGET_MODULE", "EVENT_TYPE", "SOURCE_MODULE", "SOURCE_DOC_TYPE", "SOURCE_DOC_ID", "IDEMPOTENCY_KEY", "PAYLOAD", "STATUS"],
}


def sal(text):
    """Renames the Inventory installation control objects and steps of the shared gate code to the Sales ones."""
    t = (text.replace("AFD_INV_INSTALL_", "AFD_SAL_INSTALL_")
             .replace("AFD\\_INV\\_INSTALL\\_", "AFD\\_SAL\\_INSTALL\\_")
             .replace("AFD\\_INV\\_%", "AFD\\_SAL\\_%")
             .replace("'INVENTORY'", "'SALES'")
             .replace(II.VERSION, VERSION)
             .replace("Inventory objects already existed", "Sales objects already existed"))
    t = re.sub(r"\bI(\d\d)(?=\b|_)", r"S\1", t)
    for bad in ("AFD_INV_INSTALL", "'INVENTORY'", "INVENTORY-DEV", "I05", "I10", "I90"):
        if bad in t:
            raise SystemExit(f"renaming left {bad}")
    return t


GATE_PROC = sal(II.GATE_PROC)
RECOMPILE = II.RECOMPILE


def gate(step):
    return sal(II.gate(step))


def need_baseline(step):
    return sal(II.need_baseline(step))


def inline_baseline(text, step):
    """Each guarded block of S10 / S20 refuses on its own when S05 has not been run (SQL Workshop continues after an
    error). Only the injected check is Sales-specific; the DDL text itself is not rewritten."""
    check = ("declare n number; begin\n"
             "  select count(*) into n from user_tables where table_name = 'AFD_SAL_INSTALL_BASELINE';\n"
             "  if n = 1 then\n"
             "    execute immediate q'[select count(*) from AFD_SAL_INSTALL_BASELINE where baseline_code = 'SALES']' into n;\n"
             "  end if;\n"
             f"  if n = 0 then raise_application_error(-20004, '{step}: the invalid-object baseline is not recorded. "
             "Run S05_INVALID_OBJECT_BASELINE.sql first.'); end if;\n")
    if text.count("declare n number; begin\n") == 0:
        raise SystemExit(f"{step}: no guarded blocks found")
    return text.replace("declare n number; begin\n", check)


def baseline_script():
    return sal(II.baseline_script()).replace(II.HEADER, HEADER)


I00_INVALID = sal(II.I00_INVALID)


def block_with_baseline(block, step):
    """An anonymous block (S10) gets the baseline requirement as its first statement."""
    check = ("  select count(*) into n from user_tables where table_name = 'AFD_SAL_INSTALL_BASELINE';\n"
             "  if n = 1 then\n"
             "    execute immediate q'[select count(*) from AFD_SAL_INSTALL_BASELINE where baseline_code = 'SALES']' into n;\n"
             "  end if;\n"
             f"  if n = 0 then raise_application_error(-20004, '{step}: the invalid-object baseline is not recorded. "
             "Run S05_INVALID_OBJECT_BASELINE.sql first.'); end if;\n")
    body = PI.strip_comments(block).rstrip()
    if not re.match(r"declare\s+n number;", body, re.I) or "\nbegin\n" not in body:
        raise SystemExit(f"{step}: unsupported anonymous block")
    return body.replace("\nbegin\n", "\nbegin\n" + check, 1) + "\n/\n"


def sal_triggers(tables):
    out = []
    for table, pk, has_co, has_audit in tables:
        if not has_audit:
            continue
        if not has_co:
            raise SystemExit(f"{table}: audited table without company_id")
        check = (f"  if updating and AFD_CORE.differs(:new.company_id, :old.company_id) then\n"
                 f"    raise_application_error(-20100, 'Records cannot be moved to another company.');\n  end if;\n"
                 f"  if not AFD_SAL.engine_active then\n"
                 f"    AFD_CORE.check_row_access(l_co, {ROW_CAPABILITY.get(table, DEFAULT_CAP)}, 'SALES');\n  end if;\n")
        out.append(f"""create or replace trigger {table}_BU
before update on {table} for each row
begin
  :new.row_version := :old.row_version + 1;
  :new.created_by := :old.created_by;
  :new.created_at := :old.created_at;
  :new.updated_by := coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER'));
  :new.updated_at := systimestamp;
end;
/
create or replace trigger {table}_AUD
after insert or update or delete on {table} for each row
declare
  l_op varchar2(1) := case when inserting then 'I' when updating then 'U' else 'D' end;
  l_pk number := case when deleting then :old.{pk} else :new.{pk} end;
  l_co number := case when deleting then :old.company_id else :new.company_id end;
  l_rv number := case when deleting then :old.row_version else :new.row_version end;
begin
{check}  insert into AFD_AUDIT_TRAIL (table_name, row_pk, company_id, operation, row_version, changed_by)
  values ('{table}', l_pk, l_co, l_op, l_rv,
          coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')));
end;
/
""")
    return "".join(out)


def shared_integration():
    """AFD_CORE and AFD_AI re-created from their (updated, backward-compatible) sources."""
    parts = [HEADER, need_baseline("S30"),
             "-- Shared packages extended for Sales (Sales settings, numbering prefixes, Sales ADMIN for shared masters, AI\n"
             "-- provider). Purchase and Inventory behaviour is unchanged; their regression tests are part of the release.\n"]
    core = PI.statements(PUR / "packages" / "10_afd_core.sql")
    ai = PI.statements(PUR / "packages" / "16_afd_ai.sql")
    specs = [s for s in core + ai if not re.search(r"package\s+body", PI.strip_comments(s)[:60], re.I)]
    bodies = [s for s in core + ai if re.search(r"package\s+body", PI.strip_comments(s)[:60], re.I)]
    if len(specs) != 2 or len(bodies) != 2:
        raise SystemExit("AFD_CORE / AFD_AI sources not found")
    for s in specs + bodies:
        parts.append(s.rstrip() + "\n/\n")
    parts.append(RECOMPILE)
    return "".join(parts)


def integration_check():
    pl = PI.plsql_list
    lines = []
    for (pkg, sub), args in sorted(INV_API.items()):
        lines.append(f"  api('{pkg}', '{sub}', sys.odcivarchar2list({pl(args)}));")
    for tab, cols in sorted(INV_COLUMNS.items()):
        if tab == "AFD_INTEGRATION_EVENTS":
            continue
        lines.append(f"  cols('{tab}', sys.odcivarchar2list({pl(cols)}));")
    return HEADER + f"""-- Inventory integration check ({VERSION}). Read only. Sales keeps no stock ledger of its own: reservations,
-- picks, issues, reversals and return receipts go through the Inventory packages AFD_INV and AFD_INV_DOC. This script
-- checks that every Inventory subprogram, argument and column Sales uses exists as Sales expects (INVENTORY-DEV-1.2).
set serveroutput on size unlimited
declare
  bad pls_integer := 0;
  procedure api(p_pkg varchar2, p_sub varchar2, p_args sys.odcivarchar2list) is
    n number;
  begin
    select count(*) into n from user_procedures where object_name = p_pkg and procedure_name = p_sub;
    if n = 0 then
      dbms_output.put_line('ERROR ' || p_pkg || '.' || p_sub || ' is missing'); bad := bad + 1; return;
    end if;
    for a in (select column_value arg from table(p_args)) loop
      select count(*) into n from user_arguments where package_name = p_pkg and object_name = p_sub and argument_name = a.arg;
      if n = 0 then
        dbms_output.put_line('ERROR ' || p_pkg || '.' || p_sub || ' has no argument ' || a.arg); bad := bad + 1;
      end if;
    end loop;
    dbms_output.put_line('OK    ' || p_pkg || '.' || p_sub);
  end;
  procedure cols(p_tab varchar2, p_cols sys.odcivarchar2list) is
    n number;
  begin
    for c in (select column_value col from table(p_cols)) loop
      select count(*) into n from user_tab_columns where table_name = p_tab and column_name = c.col;
      if n = 0 then dbms_output.put_line('ERROR ' || p_tab || '.' || c.col || ' is missing'); bad := bad + 1; end if;
    end loop;
    dbms_output.put_line('OK    ' || p_tab || ' columns');
  end;
begin
{chr(10).join(lines)}
  for r in (select object_name, object_type from user_objects where object_name in ('AFD_INV','AFD_INV_DOC') and status <> 'VALID') loop
    dbms_output.put_line('ERROR ' || r.object_type || ' ' || r.object_name || ' is invalid'); bad := bad + 1;
  end loop;
  dbms_output.put_line(case when bad = 0 then 'RESULT: the Inventory interface used by Sales is present.'
                            else 'RESULT: ' || bad || ' difference(s). Do not use Sales stock functions; send this output.' end);
end;
/
"""


def finance_check():
    cols = INV_COLUMNS["AFD_INTEGRATION_EVENTS"]
    return HEADER + f"""-- Finance event check ({VERSION}). Read only. Sales does not post to any ledger: it writes accounting events
-- (COGS, invoice, credit/debit note, return receipt, commission liability, advance reference) to the shared
-- integration outbox AFD_INTEGRATION_EVENTS through AFD_CORE.emit, each with a unique idempotency key, for a future
-- Finance module to consume. This script checks the outbox and lists the Sales events written so far.
set serveroutput on size unlimited
declare
  n number; bad pls_integer := 0;
begin
  for c in (select column_value col from table(sys.odcivarchar2list({PI.plsql_list(cols)}))) loop
    select count(*) into n from user_tab_columns where table_name = 'AFD_INTEGRATION_EVENTS' and column_name = c.col;
    if n = 0 then dbms_output.put_line('ERROR AFD_INTEGRATION_EVENTS.' || c.col || ' is missing'); bad := bad + 1; end if;
  end loop;
  select count(*) into n from user_ind_columns ic join user_indexes i on i.index_name = ic.index_name
   where ic.table_name = 'AFD_INTEGRATION_EVENTS' and ic.column_name = 'IDEMPOTENCY_KEY' and i.uniqueness = 'UNIQUE';
  if n = 0 then dbms_output.put_line('ERROR the idempotency key of AFD_INTEGRATION_EVENTS is not unique'); bad := bad + 1;
  else dbms_output.put_line('OK    idempotency key is unique'); end if;
  select count(*) into n from user_procedures where object_name = 'AFD_CORE' and procedure_name = 'EMIT';
  if n = 0 then dbms_output.put_line('ERROR AFD_CORE.EMIT is missing'); bad := bad + 1; end if;
  for r in (select event_type, status, count(*) cnt from AFD_INTEGRATION_EVENTS where source_module = 'SALES'
             group by event_type, status order by 1, 2) loop
    dbms_output.put_line('INFO  ' || r.event_type || ' ' || r.status || ': ' || r.cnt);
  end loop;
  dbms_output.put_line(case when bad = 0 then 'RESULT: the Finance event outbox is ready. No ledger is posted by Sales.'
                            else 'RESULT: ' || bad || ' problem(s); send this output.' end);
end;
/
"""


def verify(tables, pkgs, views, trigs):
    names = [t[0] for t in tables]
    audit = [t[0] for t in tables if t[3]]
    pl = PI.plsql_list
    return f"""-- Post-install verification for the Sales & Distribution module ({VERSION}). Read-only.
set serveroutput on size unlimited
declare
  n number; bad pls_integer := 0; l_gate pls_integer;
  procedure line(p_ok boolean, p_text varchar2) is
  begin
    dbms_output.put_line(case when p_ok then 'OK    ' else 'ERROR ' end || p_text);
    if not p_ok then bad := bad + 1; end if;
  end;
{GATE_PROC}begin
  select count(*) into n from user_tables where table_name in ({pl(names)});
  line(n = {len(names)}, 'sales tables ' || n || ' of {len(names)}');
  select count(*) into n from user_constraints where table_name = 'AFD_SEC_USER_ACCESS' and constraint_name = 'AFD_SECACC_CAP_CK'
     and search_condition_vc like '%BILLING_CLERK%';
  line(n = 1, 'access capabilities include the Sales roles: ' || n);
  select count(*) into n from user_objects where object_type = 'PACKAGE BODY' and status = 'VALID' and object_name in ({pl(pkgs)});
  line(n = {len(pkgs)}, 'valid sales package bodies ' || n || ' of {len(pkgs)}');
  select count(*) into n from user_objects where object_type = 'VIEW' and status = 'VALID' and object_name in ({pl(views)});
  line(n = {len(views)}, 'valid sales views ' || n || ' of {len(views)}');
  select count(*) into n from user_triggers where status = 'ENABLED' and trigger_name in ({pl(trigs)});
  line(n = {len(trigs)}, 'enabled sales guard triggers ' || n || ' of {len(trigs)}');
  select count(*) into n from user_triggers where status = 'ENABLED'
     and (trigger_name in (select table_name || '_BU' from user_tables where table_name in ({pl(audit)}))
       or trigger_name in (select table_name || '_AUD' from user_tables where table_name in ({pl(audit)})));
  line(n = {2 * len(audit)}, 'enabled sales audit triggers ' || n || ' of {2 * len(audit)}');
  select count(*) into n from user_objects where status = 'INVALID' and object_name like 'AFD\\_%' escape '\\';
  line(n = 0, 'invalid AFD objects: ' || n);
  for r in (select object_type, object_name from user_objects where status = 'INVALID' and object_name like 'AFD\\_%' escape '\\') loop
    dbms_output.put_line('      invalid ' || r.object_type || ' ' || r.object_name);
  end loop;
  invalid_gate('S90', true, l_gate);
  line(l_gate = 0, 'invalid-object gate: ' || l_gate || ' blocking object(s) (newly invalid, invalid ERP object, or needed by ERP objects)');
  select count(*) into n from AFD_CFG_DOCUMENT_TYPES where document_type in
    ('CUSTOMER','SALES_ENQUIRY','SALES_QUOTATION','SALES_CONTRACT','SALES_ORDER','CREDIT_REQUEST','PICK_LIST','DELIVERY_NOTE',
     'SALES_INVOICE','CREDIT_NOTE','SALES_DEBIT_NOTE','SALES_RETURN','SALES_ADVANCE');
  line(n = 13, 'sales document types: ' || n || ' of 13');
  select count(*) into n from AFD_AI_TOOLS where module_code = 'SALES' and access_mode = 'READ';
  line(n >= 12, 'AI assistant sales tools (read-only metadata): ' || n);
  select count(*) into n from AFD_AI_TOOLS where module_code = 'SALES' and access_mode <> 'READ';
  line(n = 0, 'AI tools able to change sales data: ' || n);
  line(AFD_AI.assistant_status = 'NOT_CONNECTED', 'AI assistant status: ' || AFD_AI.assistant_status || ' (no AI service connected)');
  select count(*) into n from AFD_SCHEMA_COMPONENTS where component_code in ('SALES','SALES_INVENTORY_LINK') and version_label = '{VERSION}';
  line(n = 2, 'component registration: ' || n);
  select count(*) into n from user_triggers where table_name like 'SALES\\_%' escape '\\'
     and trigger_name like 'AFD\\_SAL\\_%' escape '\\';
  line(n = 0, 'Sales triggers on legacy SALES_* tables: ' || n || ' (legacy tables are never used)');
  select count(*) into n from AFD_SAL_SETTINGS;
  dbms_output.put_line('INFO  companies with sales settings: ' || n);
  select count(*) into n from AFD_SAL_ORDERS;
  dbms_output.put_line('INFO  sales orders: ' || n);
  select count(*) into n from AFD_INTEGRATION_EVENTS where source_module = 'SALES';
  dbms_output.put_line('INFO  Finance events written by Sales (outbox, not posted): ' || n);
  dbms_output.put_line(case when bad = 0 then 'RESULT: Sales database layer verified.' else 'RESULT: ' || bad || ' check(s) failed.' end);
end;
/
"""


def rollback(tables, pkgs, views, trigs):
    names = [t[0] for t in tables]
    pl = PI.plsql_list
    return HEADER + f"""-- Removes the Sales database objects ONLY while every Sales table is empty. It never deletes customers, orders,
-- invoices or any other document: if any AFD_SAL_* table (other than the per-company settings) has rows it stops and
-- changes nothing. The capability superset (S10), the document types and AFD_CORE / AFD_AI (S30) are kept: they are
-- backward compatible and inert without Sales. Configuration, Purchase and Inventory data and objects are never touched.
declare
  n number; used varchar2(4000);
begin
  for t in (select table_name from user_tables where table_name in ({pl(names)}) and table_name <> 'AFD_SAL_SETTINGS') loop
    execute immediate 'select count(*) from ' || t.table_name || ' where rownum = 1' into n;
    if n > 0 then used := used || t.table_name || ' '; end if;
  end loop;
  if used is not null then
    raise_application_error(-20003, 'Rollback refused: these tables hold data: ' || used ||
      '. Keep the objects (they are inert without the Sales pages) or export the data and contact the owner.');
  end if;
  -- A table outside Sales that references a Sales table (added later by someone else) keeps everything as it is.
  select count(*), max(c.table_name) into n, used from user_constraints c join user_constraints p on p.constraint_name = c.r_constraint_name
   where c.constraint_type = 'R' and p.table_name in ({pl(names)}) and c.table_name not in ({pl(names)});
  if n > 0 then
    raise_application_error(-20003, 'Rollback refused: table ' || used || ' (not a Sales table) references Sales tables. Nothing was changed.');
  end if;
  for r in (select trigger_name from user_triggers where trigger_name in ({pl(trigs)})) loop
    execute immediate 'drop trigger ' || r.trigger_name;
  end loop;
  for r in (select trigger_name from user_triggers where table_name in ({pl(names)})
               and (trigger_name = table_name || '_BU' or trigger_name = table_name || '_AUD')) loop
    execute immediate 'drop trigger ' || r.trigger_name;
  end loop;
  for v in (select view_name from user_views where view_name in ({pl(views)})) loop
    execute immediate 'drop view ' || v.view_name;
  end loop;
  for p in (select object_name from user_objects where object_type = 'PACKAGE' and object_name in ({pl(pkgs)})) loop
    execute immediate 'drop package ' || p.object_name;
  end loop;
  -- Dynamic, so that the script can be run again after an interrupted run (the table may already be gone).
  for t in (select table_name from user_tables where table_name = 'AFD_SAL_SETTINGS') loop
    execute immediate 'delete from AFD_SAL_SETTINGS';
  end loop;
  -- Foreign keys between Sales tables first: customers and price lists reference each other, so no drop order exists.
  for c in (select table_name, constraint_name from user_constraints where constraint_type = 'R' and table_name in ({pl(names)})) loop
    execute immediate 'alter table ' || c.table_name || ' drop constraint ' || c.constraint_name;
  end loop;
  for pass in 1 .. 10 loop
    n := 0;
    for t in (select table_name from user_tables where table_name in ({pl(names)})) loop
      begin
        execute immediate 'drop table ' || t.table_name || ' purge';
        n := n + 1;
      exception when others then
        if sqlcode <> -2449 then raise; end if;
      end;
    end loop;
    exit when n = 0;
  end loop;
  delete from AFD_AI_TOOLS where module_code = 'SALES';
  delete from AFD_SCHEMA_COMPONENTS where component_code in ('SALES','SALES_INVENTORY_LINK');
  commit;
  select count(*) into n from user_tables where table_name in ({pl(names)});
  if n = 0 then
    for t in (select table_name from user_tables where table_name in ('AFD_SAL_INSTALL_BASELINE_OBJ','AFD_SAL_INSTALL_BASELINE')
               order by case table_name when 'AFD_SAL_INSTALL_BASELINE_OBJ' then 1 else 2 end) loop
      execute immediate 'drop table ' || t.table_name || ' purge';
    end loop;
  end if;
  dbms_output.put_line(case when n = 0 then 'Sales database objects removed.' else n || ' table(s) could not be removed.' end);
end;
/
"""


def build(out):
    out.mkdir(parents=True, exist_ok=True)
    files = {}
    req = ",".join(f"'{t}'" for t in REQUIRED_TABLES)
    reqp = ",".join(f"'{t}'" for t in REQUIRED_PACKAGES)
    files["S00_PREFLIGHT_READ_ONLY.sql"] = f"""-- Read-only preflight for the Sales & Distribution module ({VERSION}). Changes nothing.
set serveroutput on size unlimited
declare
  n number; missing varchar2(4000);
begin
  dbms_output.put_line('Schema: ' || sys_context('USERENV','CURRENT_SCHEMA'));
  for r in (select version_no from apex_release) loop dbms_output.put_line('APEX release: ' || r.version_no); end loop;
  if sys_context('USERENV','CURRENT_SCHEMA') <> '{SCHEMA}' then dbms_output.put_line('STOP: run these scripts as {SCHEMA}.'); end if;
  for r in (select column_value t from table(sys.odcivarchar2list({req}))) loop
    select count(*) into n from user_tables where table_name = r.t;
    if n = 0 then missing := missing || r.t || ' '; end if;
  end loop;
  if missing is null then dbms_output.put_line('OK: Configuration, Purchase and Inventory tables present.');
  else dbms_output.put_line('STOP: missing tables (install Configuration, Purchase and Inventory first): ' || missing); end if;
  missing := null;
  for r in (select column_value t from table(sys.odcivarchar2list({reqp}))) loop
    select count(*) into n from user_objects where object_name = r.t and object_type = 'PACKAGE BODY' and status = 'VALID';
    if n = 0 then missing := missing || r.t || ' '; end if;
  end loop;
  if missing is null then dbms_output.put_line('OK: Purchase and Inventory packages present and valid.');
  else dbms_output.put_line('STOP: missing or invalid packages: ' || missing); end if;
  for r in (select component_code, version_label from AFD_SCHEMA_COMPONENTS order by installed_at) loop
    dbms_output.put_line('Installed component: ' || r.component_code || ' ' || r.version_label);
  end loop;
  select count(*) into n from user_objects where object_name like 'AFD\\_SAL\\_%' escape '\\'
     and object_name not like 'AFD\\_SAL\\_INSTALL\\_%' escape '\\';
  dbms_output.put_line('Existing Sales objects: ' || n || case when n > 0 then ' (re-run keeps them; only missing objects are created)' end);
  for r in (select table_name from user_tables where table_name like 'SALES\\_%' escape '\\' order by 1) loop
    dbms_output.put_line('INFO  legacy table ' || r.table_name || ' exists; Sales does not read, change or reuse it.');
  end loop;
  select count(*) into n from user_objects where status = 'INVALID';
  dbms_output.put_line('Invalid objects in schema before install: ' || n);
  for r in (select (select count(*) from AFD_SAAS_COMPANIES) cos, (select count(*) from AFD_ITEMS) items,
                   (select count(*) from AFD_WAREHOUSES) whs, (select count(*) from AFD_INV_LEDGER) moves from dual) loop
    dbms_output.put_line('Companies: ' || r.cos || ', items: ' || r.items || ', warehouses: ' || r.whs || ', stock movements: ' || r.moves);
  end loop;
end;
/
{I00_INVALID}"""
    files["S05_INVALID_OBJECT_BASELINE.sql"] = baseline_script()
    body = [HEADER, need_baseline("S10"), f"""declare n number; begin
  select count(*) into n from user_tables where table_name in ({req});
  if n <> {len(REQUIRED_TABLES)} then raise_application_error(-20002, 'Configuration, Purchase or Inventory tables missing; run S00 preflight.'); end if;
end;
/
"""]
    for s in PI.statements(SRC / "ddl" / "10_master_extensions.sql"):
        if re.match(r"declare\b", PI.strip_comments(s), re.I):
            body.append(block_with_baseline(s, "S10"))
        else:
            body.append(II.guarded_any(s))
    files["S10_MASTER_EXTENSIONS.sql"] = inline_baseline("".join(body), "S10") + RECOMPILE + gate("S10")
    tables, body = [], [HEADER, need_baseline("S20")]
    for s in PI.statements(SRC / "ddl" / "20_sales_tables.sql"):
        st = PI.strip_comments(s)
        if re.match(r"create table", st, re.I):
            tables.append(PI.table_info(st))
        body.append(II.guarded_any(s))
    files["S20_SALES_TABLES.sql"] = inline_baseline("".join(body), "S20") + RECOMPILE + gate("S20")
    files["S30_SHARED_INTEGRATION.sql"] = shared_integration() + gate("S30")
    g = II.ordered([SRC / "packages"])
    files["S31_PACKAGES_AND_VIEWS.sql"] = (HEADER + need_baseline("S31") + "".join(g["spec"] + g["view"] + g["trigger"] + g["body"])
                                           + RECOMPILE + gate("S31"))
    files["S35_AUDIT_TRIGGERS.sql"] = HEADER + need_baseline("S35") + sal_triggers(tables) + RECOMPILE + gate("S35")
    for p in sorted((SRC / "data").glob("S*.sql")):
        step = p.name[:3].upper()
        files[p.name.upper().replace(".SQL", ".sql")] = HEADER + need_baseline(step) + p.read_text() + gate(step)
    files["S50_INVENTORY_INTEGRATION_CHECK.sql"] = integration_check()
    files["S55_FINANCE_EVENTS_CHECK.sql"] = finance_check()
    for p in sorted((SRC / "tests").glob("*.sql")):
        files[p.name.upper().replace(".SQL", ".sql")] = p.read_text()
    pkgs, views, trigs = [], [], []
    for p in sorted((SRC / "packages").glob("*.sql")):
        txt = p.read_text()
        pkgs += [n.upper() for n in re.findall(r"create or replace package body\s+(\w+)", txt, re.I)]
        views += [n.upper() for n in re.findall(r"create or replace (?:force )?view\s+(\w+)", txt, re.I)]
        trigs += [n.upper() for n in re.findall(r"create or replace trigger\s+(\w+)", txt, re.I)]
    files["S90_POST_INSTALL_VERIFY.sql"] = verify(tables, pkgs, views, trigs)
    files["S99_ROLLBACK_EMPTY_INSTALL.sql"] = rollback(tables, pkgs, views, trigs)
    for n, t in files.items():
        (out / n).write_text(t)
    return files, tables, pkgs, views, trigs


if __name__ == "__main__":
    files, tables, pkgs, views, trigs = build(pathlib.Path(sys.argv[1]).resolve())
    print(f"Sales install: {len(files)} scripts, {len(tables)} tables, {len(pkgs)} packages, {len(views)} views, {len(trigs)} guard triggers")
