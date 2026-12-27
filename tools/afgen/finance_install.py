#!/usr/bin/env python3
"""Build the additive Finance & Accounting installation scripts (ERP-DEV-2.0) for the Free APEX persistent edition.

Reads the plain DDL / package sources of src/database/finance (and the shared AFD_CORE / AFD_AI packages that Finance
extends) and writes guarded SQL*Plus / SQL Workshop scripts, with the safety model of SALES-DEV-1.0
(tools/afgen/sales_install.py), reused here with the Finance names:

  F00_PREFLIGHT_READ_ONLY.sql        read-only checks: Configuration / Purchase / Inventory / Sales installed and valid
  F05_INVALID_OBJECT_BASELINE.sql    records once, before any change, the pre-existing unrelated invalid objects
  F10_MASTER_EXTENSIONS.sql          capability superset with the Finance roles; chart-of-accounts columns (additive)
  F20_FINANCE_TABLES.sql             guarded CREATE TABLE / INDEX of the AFD_FIN_* tables
  F30_SHARED_INTEGRATION.sql         module-aware AFD_CORE and AFD_AI; ledger-master access triggers
  F31_PACKAGES_AND_VIEWS.sql         Finance specifications, views, guard triggers, bodies (dependency order)
  F35_AUDIT_TRIGGERS.sql             row audit + access triggers of the AFD_FIN_* tables
  F40_REFERENCE_DATA.sql             account roles, document types, component registration (insert-if-missing)
  F50_SOURCE_INTEGRATION_CHECK.sql   read-only: the Purchase / Inventory / Sales columns and events Finance reads
  F60_SYNTHETIC_DEMO_DATA.sql        optional fictional demo setup for the synthetic companies (never posts history)
  F80_FUNCTIONAL_TESTS.sql           automated database tests (rolled back)
  F90_POST_INSTALL_VERIFY.sql        read-only verification (includes the invalid-object gate)
  F99_ROLLBACK_EMPTY_INSTALL.sql     removes Finance objects only while they hold no data
Nothing is posted during installation: Finance stays in SETUP for every company until a financial controller sets a
go-live date, maps the account roles and activates it; events created before go-live are posted only one at a time
after review (AFD_FIN_ENG.historical_apply).

Known limitation: re-running Purchase P35 re-creates the audit triggers of the ledger masters (AFD_ACCOUNT_REFS,
AFD_COST_CENTERS, AFD_PROJECTS, AFD_BUDGETS) with the Purchase-only ADMIN check; re-run F30 afterwards.

usage: finance_install.py <output-dir>
"""
import pathlib, re, sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import purchase_install as PI  # noqa: E402
import inventory_install as II  # noqa: E402
import sales_install as SI  # noqa: E402

ROOT = pathlib.Path(__file__).resolve().parents[2]
SRC = ROOT / "src" / "database" / "finance"
# Business Intelligence (read-only AFD_BI package and views, phase G) installs with the Finance packages it reads.
BI = ROOT / "src" / "database" / "analytics"
# Help Centre and the deterministic assistant (AFD_ASSIST, phase H): read-only, installed after AFD_BI it reads.
HELP = ROOT / "src" / "database" / "assistant"
# Optional page-header extension slot of the global page (AFD_UI_EXT): a standard body that shows nothing.
UI = ROOT / "src" / "database" / "ui"
PUR = ROOT / "src" / "database" / "purchase"
SCHEMA = PI.SCHEMA
VERSION = "ERP-DEV-2.0"

HEADER = PI.HEADER.replace("purchase_install.py (" + PI.VERSION + ")", "finance_install.py (" + VERSION + ")")
if HEADER == PI.HEADER:
    raise SystemExit("header marker not found")

REQUIRED_TABLES = list(dict.fromkeys(SI.REQUIRED_TABLES + [
    "AFD_SAL_INVOICES", "AFD_SAL_INVOICE_LINES", "AFD_SAL_NOTES", "AFD_SAL_INV_LINKS", "AFD_SAL_DELIVERY_LINES",
    "AFD_PUR_INVOICES", "AFD_PUR_INVOICE_LINES", "AFD_PUR_NOTES", "AFD_PUR_RECEIPTS", "AFD_PUR_RECEIPT_LINES",
    "AFD_PUR_ORDERS", "AFD_PUR_ORDER_LINES", "AFD_PUR_ADVANCE_APPLICATIONS", "AFD_PUR_RETURN_LINES",
    "AFD_ACCOUNT_REFS", "AFD_CFG_ACCOUNTING_PERIODS", "AFD_CFG_FINANCIAL_YEARS", "AFD_INTEGRATION_EVENTS",
    "AFD_BUDGETS", "AFD_BUDGET_CONSUMPTION"]))
REQUIRED_PACKAGES = SI.REQUIRED_PACKAGES + ["AFD_SAL", "AFD_PUR_AP"]

# Setup tables a financial controller maintains from forms; the settings row is created on first use by any user.
CONTROLLER = ["AFD_FIN_POSTING_PROFILES", "AFD_FIN_TAX_RULES", "AFD_FIN_WHT_SECTIONS", "AFD_FIN_ASSET_CATEGORIES",
              "AFD_FIN_BUDGET_LINES", "AFD_FIN_RECURRING", "AFD_FIN_RECURRING_LINES", "AFD_FIN_BANK_ACCOUNTS"]
ROW_CAPABILITY = {"AFD_FIN_SETTINGS": "case when inserting then 'VIEWER' else 'FIN_CONTROLLER' end"}
ROW_CAPABILITY.update({t: "'FIN_CONTROLLER'" for t in CONTROLLER})
# Every other Finance table is written only by the Finance packages (guard triggers of 95_afd_fin_guards.sql); the
# audit trigger still refuses a direct write by a user without Finance access to the row's company.
DEFAULT_CAP = "'FIN_CONTROLLER'"
LEDGER_MASTERS = ["AFD_ACCOUNT_REFS", "AFD_COST_CENTERS", "AFD_PROJECTS", "AFD_BUDGETS"]

# Source columns Finance reads (checked by F50, read only).
SOURCE_COLUMNS = {
    "AFD_INTEGRATION_EVENTS": ["EVENT_ID", "COMPANY_ID", "TARGET_MODULE", "EVENT_TYPE", "SOURCE_MODULE", "SOURCE_DOC_TYPE",
                               "SOURCE_DOC_ID", "SOURCE_DOC_NO", "PAYLOAD", "STATUS", "CREATED_AT", "PROCESSED_AT"],
    "AFD_INV_DOCS": ["DOC_ID", "DOC_NO", "DOC_TYPE", "DOC_DATE", "SOURCE_MODULE", "REVERSAL_OF_DOC_ID", "SUPPLIER_ID",
                     "COST_CENTER_ID", "PROJECT_ID"],
    "AFD_INV_LEDGER": ["DOC_ID", "ITEM_ID", "UNIT_ID", "DOC_QTY", "VALUE_BASE", "SOURCE_MODULE", "SOURCE_LINE_ID", "POSTING_DATE"],
    "AFD_PUR_INVOICES": ["INVOICE_ID", "INVOICE_NO", "SUPPLIER_INVOICE_NO", "SUPPLIER_ID", "INVOICE_DATE", "DUE_DATE", "CURRENCY_CODE",
                         "EXCHANGE_RATE", "TAX_AMOUNT", "FREIGHT_AMOUNT", "TOTAL_AMOUNT", "MATCH_TYPE"],
    "AFD_PUR_INVOICE_LINES": ["INVOICE_LINE_ID", "INVOICE_ID", "LINE_NO", "PO_LINE_ID", "QUANTITY", "UNIT_PRICE", "LINE_NET",
                              "TAX_RATE", "TAX_ID", "DESCRIPTION"],
    "AFD_PUR_ORDER_LINES": ["PO_LINE_ID", "PO_ID", "ITEM_ID", "QUANTITY", "UNIT_ID", "LINE_NET", "ACCOUNT_REF_ID",
                            "COST_CENTER_ID", "PROJECT_ID"],
    "AFD_PUR_ORDERS": ["PO_ID", "PO_NO", "SUPPLIER_ID", "CURRENCY_CODE", "EXCHANGE_RATE"],
    "AFD_PUR_RECEIPTS": ["RECEIPT_ID", "RECEIPT_NO", "PO_ID", "SUPPLIER_ID", "RECEIPT_DATE"],
    "AFD_PUR_RECEIPT_LINES": ["RECEIPT_LINE_ID", "PO_LINE_ID"],
    "AFD_PUR_NOTES": ["NOTE_ID", "NOTE_NO", "NOTE_TYPE", "NOTE_DATE", "SUPPLIER_ID", "INVOICE_ID", "RETURN_ID", "CURRENCY_CODE",
                      "TAX_AMOUNT", "TOTAL_AMOUNT", "REASON"],
    "AFD_PUR_RETURN_LINES": ["RETURN_ID", "RECEIPT_LINE_ID", "QUANTITY", "LINE_AMOUNT"],
    "AFD_PUR_ADVANCE_APPLICATIONS": ["ADVANCE_ID", "INVOICE_ID", "AMOUNT"],
    "AFD_SAL_INVOICES": ["INVOICE_ID", "INVOICE_NO", "INVOICE_DATE", "DUE_DATE", "CUSTOMER_ID", "CURRENCY_CODE", "EXCHANGE_RATE",
                         "CGST_AMOUNT", "SGST_AMOUNT", "IGST_AMOUNT", "CESS_AMOUNT", "VAT_AMOUNT", "ROUND_OFF", "TOTAL_AMOUNT",
                         "TOTAL_AMOUNT_BASE"],
    "AFD_SAL_INVOICE_LINES": ["INVOICE_ID", "LINE_KIND", "ITEM_ID", "TAXABLE_AMOUNT"],
    "AFD_SAL_NOTES": ["NOTE_ID", "NOTE_NO", "NOTE_KIND", "NOTE_DATE", "REASON_CODE", "CUSTOMER_ID", "INVOICE_ID", "CURRENCY_CODE",
                      "EXCHANGE_RATE", "TAXABLE_AMOUNT", "CGST_AMOUNT", "SGST_AMOUNT", "IGST_AMOUNT", "CESS_AMOUNT", "VAT_AMOUNT",
                      "TOTAL_AMOUNT", "TOTAL_AMOUNT_BASE"],
    "AFD_SAL_INV_LINKS": ["INV_DOC_ID", "SALES_LINE_ID", "SALES_DOC_TYPE", "LINK_KIND"],
    "AFD_SAL_DELIVERY_LINES": ["DELIVERY_LINE_ID", "DELIVERY_ID"],
}
SOURCE_API = {
    ("AFD_INV", "IS_STOCK_ITEM"): ["P_ITEM_ID"],
    ("AFD_CORE", "CONVERT_QTY"): ["P_COMPANY_ID", "P_ITEM_ID", "P_FROM_UNIT", "P_TO_UNIT", "P_QTY"],
    ("AFD_CORE", "FX_RATE"): ["P_COMPANY_ID", "P_FROM", "P_TO", "P_DATE"],
    ("AFD_PUR_AP", "ADVANCE_CONFIRM_PAID"): ["P_ADVANCE_ID", "P_AMOUNT", "P_PAYMENT_REF"],
}


def fin(text):
    """Renames the Sales installation control objects and steps of the shared gate code to the Finance ones."""
    t = (text.replace("AFD_SAL_INSTALL_", "AFD_FIN_INSTALL_")
             .replace("AFD\\_SAL\\_INSTALL\\_", "AFD\\_FIN\\_INSTALL\\_")
             .replace("AFD\\_SAL\\_%", "AFD\\_FIN\\_%")
             .replace("'SALES'", "'FINANCE'")
             .replace(SI.VERSION, VERSION)
             .replace("Sales objects already existed", "Finance objects already existed"))
    t = re.sub(r"\bS(\d\d)(?=\b|_)", r"F\1", t)
    for bad in ("AFD_SAL_INSTALL", "'SALES'", "SALES-DEV", "S05", "S10", "S90"):
        if bad in t:
            raise SystemExit(f"renaming left {bad}")
    return t


GATE_PROC = fin(SI.GATE_PROC)
RECOMPILE = II.RECOMPILE


def gate(step):
    return fin(SI.gate(step))


def need_baseline(step):
    return fin(SI.need_baseline(step))


def inline_baseline(text, step):
    return fin(SI.inline_baseline(text, step))


def block_with_baseline(block, step):
    return fin(SI.block_with_baseline(block, step))


def baseline_script():
    return fin(SI.baseline_script()).replace(SI.HEADER, HEADER)


F00_INVALID = fin(SI.I00_INVALID)


def fin_triggers(tables):
    out = []
    for table, pk, has_co, has_audit in tables:
        if not has_audit:
            continue
        if not has_co:
            raise SystemExit(f"{table}: audited table without company_id")
        check = (f"  if updating and AFD_CORE.differs(:new.company_id, :old.company_id) then\n"
                 f"    raise_application_error(-20100, 'Records cannot be moved to another company.');\n  end if;\n"
                 f"  if not AFD_FIN.engine_active then\n"
                 f"    AFD_CORE.check_row_access(l_co, {ROW_CAPABILITY.get(table, DEFAULT_CAP)}, 'FINANCE');\n  end if;\n")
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


def ledger_master_triggers():
    """Audit triggers of the ledger masters: writable by a Purchase administrator (as before) or a Finance administrator
    / financial controller (AFD_CORE.check_ledger_master_access)."""
    tables = []
    for s in PI.statements(PUR / "ddl" / "10_shared_foundations.sql"):
        st = PI.strip_comments(s)
        if re.match(r"create table", st, re.I):
            info = PI.table_info(st)
            if info[0] in LEDGER_MASTERS:
                tables.append(info)
    if sorted(t[0] for t in tables) != sorted(LEDGER_MASTERS):
        raise SystemExit("ledger master tables not found in the Purchase sources")
    trig = PI.triggers(tables)
    trig = "".join(t + "/\n" for t in trig.split("/\n") if "_AUD\n" in t)
    old = "AFD_CORE.check_row_access(l_co, 'ADMIN');"
    if trig.count(old) != len(LEDGER_MASTERS):
        raise SystemExit("unexpected ledger master trigger text")
    return trig.replace(old, "AFD_CORE.check_ledger_master_access(l_co);")


def shared_integration():
    parts = [HEADER, need_baseline("F30"),
             "-- Shared packages extended for Finance (Finance settings, numbering prefixes, ledger-master access). Purchase,\n"
             "-- Inventory and Sales behaviour is unchanged; their regression tests are part of the release.\n"]
    core = PI.statements(PUR / "packages" / "10_afd_core.sql")
    ai = PI.statements(PUR / "packages" / "16_afd_ai.sql")
    specs = [s for s in core + ai if not re.search(r"package\s+body", PI.strip_comments(s)[:60], re.I)]
    bodies = [s for s in core + ai if re.search(r"package\s+body", PI.strip_comments(s)[:60], re.I)]
    if len(specs) != 2 or len(bodies) != 2:
        raise SystemExit("AFD_CORE / AFD_AI sources not found")
    for s in specs + bodies:
        parts.append(s.rstrip() + "\n/\n")
    parts.append(ledger_master_triggers())
    parts.append(RECOMPILE)
    return "".join(parts)


def integration_check():
    pl = PI.plsql_list
    lines = []
    for (pkg, sub), args in sorted(SOURCE_API.items()):
        lines.append(f"  api('{pkg}', '{sub}', sys.odcivarchar2list({pl(args)}));")
    for tab, cols in sorted(SOURCE_COLUMNS.items()):
        lines.append(f"  cols('{tab}', sys.odcivarchar2list({pl(cols)}));")
    return HEADER + f"""-- Source integration check ({VERSION}). Read only. Finance reads the business events of Purchase, Inventory and
-- Sales from AFD_INTEGRATION_EVENTS and the documents they name; it never changes those documents. This script checks
-- that every column and subprogram Finance reads exists, and lists the events waiting for Finance.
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
  for r in (select source_module, event_type, status, count(*) cnt from AFD_INTEGRATION_EVENTS where target_module = 'FINANCE'
             group by source_module, event_type, status order by 1, 2, 3) loop
    dbms_output.put_line('INFO  ' || r.source_module || ' ' || r.event_type || ' ' || r.status || ': ' || r.cnt);
  end loop;
  dbms_output.put_line(case when bad = 0 then 'RESULT: the source interface read by Finance is present. Nothing was posted.'
                            else 'RESULT: ' || bad || ' difference(s). Do not activate Finance; send this output.' end);
end;
/
"""


def verify(tables, pkgs, views, trigs):
    names = [t[0] for t in tables]
    audit = [t[0] for t in tables if t[3]]
    pl = PI.plsql_list
    return f"""-- Post-install verification for the Finance & Accounting module ({VERSION}). Read-only.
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
  line(n = {len(names)}, 'finance tables ' || n || ' of {len(names)}');
  select count(*) into n from user_constraints where table_name = 'AFD_SEC_USER_ACCESS' and constraint_name = 'AFD_SECACC_CAP_CK'
     and search_condition_vc like '%FIN_CONTROLLER%';
  line(n = 1, 'access capabilities include the Finance roles: ' || n);
  select count(*) into n from user_tab_columns where table_name = 'AFD_ACCOUNT_REFS'
     and column_name in ('PARENT_ID','ACCOUNT_TYPE','NORMAL_BALANCE','POSTING_FLAG','CONTROL_TYPE','ALLOW_MANUAL');
  line(n = 6, 'chart of accounts columns: ' || n || ' of 6');
  select count(*) into n from user_objects where object_type = 'PACKAGE BODY' and status = 'VALID' and object_name in ({pl(pkgs)});
  line(n = {len(pkgs)}, 'valid finance package bodies ' || n || ' of {len(pkgs)}');
  select count(*) into n from user_objects where object_type = 'VIEW' and status = 'VALID' and object_name in ({pl(views)});
  line(n = {len(views)}, 'valid finance views ' || n || ' of {len(views)}');
  select count(*) into n from user_triggers where status = 'ENABLED' and trigger_name in ({pl(trigs)});
  line(n = {len(trigs)}, 'enabled finance guard triggers ' || n || ' of {len(trigs)}');
  select count(*) into n from user_triggers where status = 'ENABLED'
     and (trigger_name in (select table_name || '_BU' from user_tables where table_name in ({pl(audit)}))
       or trigger_name in (select table_name || '_AUD' from user_tables where table_name in ({pl(audit)})));
  line(n = {2 * len(audit)}, 'enabled finance audit triggers ' || n || ' of {2 * len(audit)}');
  select count(*) into n from user_source where type = 'TRIGGER' and name in ({pl([t + '_AUD' for t in LEDGER_MASTERS])})
     and upper(text) like '%CHECK_LEDGER_MASTER_ACCESS%';
  line(n = {len(LEDGER_MASTERS)}, 'ledger-master triggers with Finance access: ' || n || ' of {len(LEDGER_MASTERS)} (re-run F30 after a Purchase P35 re-run)');
  select count(*) into n from user_objects where status = 'INVALID' and object_name like 'AFD\\_%' escape '\\';
  line(n = 0, 'invalid AFD objects: ' || n);
  for r in (select object_type, object_name from user_objects where status = 'INVALID' and object_name like 'AFD\\_%' escape '\\') loop
    dbms_output.put_line('      invalid ' || r.object_type || ' ' || r.object_name);
  end loop;
  invalid_gate('F90', true, l_gate);
  line(l_gate = 0, 'invalid-object gate: ' || l_gate || ' blocking object(s) (newly invalid, invalid ERP object, or needed by ERP objects)');
  select count(*) into n from AFD_FIN_ROLE_CATALOG;
  line(n >= 45, 'account role catalogue: ' || n);
  select count(*) into n from AFD_CFG_DOCUMENT_TYPES where document_type in ('JOURNAL','FIN_PAYMENT','FIN_RECEIPT','FIN_CONTRA','PETTY_CASH','FIXED_ASSET');
  line(n = 6, 'finance document types: ' || n || ' of 6');
  select count(*) into n from AFD_SCHEMA_COMPONENTS where component_code = 'FINANCE' and version_label = '{VERSION}';
  line(n = 1, 'component registration: ' || n);
  select count(*) into n from AFD_FIN_SETTINGS where finance_status = 'ACTIVE';
  dbms_output.put_line('INFO  companies with Finance active: ' || n || ' (activation is a separate, owner-authorised step)');
  select count(*) into n from AFD_FIN_JOURNALS where doc_status = 'POSTED';
  dbms_output.put_line('INFO  posted journals: ' || n);
  select count(*) into n from AFD_FIN_EVENT_LOG where fin_status = 'HISTORICAL';
  dbms_output.put_line('INFO  historical events awaiting review (never posted automatically): ' || n);
  dbms_output.put_line(case when bad = 0 then 'RESULT: Finance database layer verified.' else 'RESULT: ' || bad || ' check(s) failed.' end);
end;
/
"""


def rollback(tables, pkgs, views, trigs):
    pkgs = [x for x in pkgs if x != "AFD_UI_EXT"]  # page 0 depends on it on every page
    names = [t[0] for t in tables]
    pl = PI.plsql_list
    return HEADER + f"""-- Removes the Finance database objects ONLY while every Finance table is empty (other than the settings, role
-- catalogue and close checklist). It never deletes journals, vouchers or any other record: if a Finance table holds
-- rows it stops and changes nothing. The chart-of-accounts columns and capability superset (F10), the document types
-- and AFD_CORE / AFD_AI (F30) are kept: they are backward compatible and inert without Finance. AFD_UI_EXT is kept
-- too: the global page (page 0) uses it on every page, and its standard body shows nothing.
declare
  n number; used varchar2(4000);
begin
  for t in (select table_name from user_tables where table_name in ({pl(names)})
               and table_name not in ('AFD_FIN_SETTINGS','AFD_FIN_ROLE_CATALOG')) loop
    execute immediate 'select count(*) from ' || t.table_name || ' where rownum = 1' into n;
    if n > 0 then used := used || t.table_name || ' '; end if;
  end loop;
  if used is not null then
    raise_application_error(-20003, 'Rollback refused: these tables hold data: ' || used ||
      '. Keep the objects (they are inert without the Finance pages) or export the data and contact the owner.');
  end if;
  select count(*), max(c.table_name) into n, used from user_constraints c join user_constraints p on p.constraint_name = c.r_constraint_name
   where c.constraint_type = 'R' and p.table_name in ({pl(names)}) and c.table_name not in ({pl(names)});
  if n > 0 then
    raise_application_error(-20003, 'Rollback refused: table ' || used || ' (not a Finance table) references Finance tables. Nothing was changed.');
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
  for c in (select table_name, constraint_name from user_constraints where constraint_type = 'R' and table_name in ({pl(names)})) loop
    execute immediate 'alter table ' || c.table_name || ' drop constraint ' || c.constraint_name;
  end loop;
  for t in (select table_name from user_tables where table_name in ({pl(names)})) loop
    execute immediate 'drop table ' || t.table_name || ' purge';
  end loop;
  delete from AFD_SCHEMA_COMPONENTS where component_code = 'FINANCE';
  commit;
  select count(*) into n from user_tables where table_name in ({pl(names)});
  if n = 0 then
    for t in (select table_name from user_tables where table_name in ('AFD_FIN_INSTALL_BASELINE_OBJ','AFD_FIN_INSTALL_BASELINE')
               order by case table_name when 'AFD_FIN_INSTALL_BASELINE_OBJ' then 1 else 2 end) loop
      execute immediate 'drop table ' || t.table_name || ' purge';
    end loop;
  end if;
  dbms_output.put_line(case when n = 0 then 'Finance database objects removed.' else n || ' table(s) could not be removed.' end);
end;
/
"""


def build(out):
    out.mkdir(parents=True, exist_ok=True)
    files = {}
    req = ",".join(f"'{t}'" for t in REQUIRED_TABLES)
    reqp = ",".join(f"'{t}'" for t in REQUIRED_PACKAGES)
    files["F00_PREFLIGHT_READ_ONLY.sql"] = f"""-- Read-only preflight for the Finance & Accounting module ({VERSION}). Changes nothing.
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
  if missing is null then dbms_output.put_line('OK: Configuration, Purchase, Inventory and Sales tables present.');
  else dbms_output.put_line('STOP: missing tables (install Configuration, Purchase, Inventory and Sales first): ' || missing); end if;
  missing := null;
  for r in (select column_value t from table(sys.odcivarchar2list({reqp}))) loop
    select count(*) into n from user_objects where object_name = r.t and object_type = 'PACKAGE BODY' and status = 'VALID';
    if n = 0 then missing := missing || r.t || ' '; end if;
  end loop;
  if missing is null then dbms_output.put_line('OK: Purchase, Inventory and Sales packages present and valid.');
  else dbms_output.put_line('STOP: missing or invalid packages: ' || missing); end if;
  for r in (select component_code, version_label from AFD_SCHEMA_COMPONENTS order by installed_at) loop
    dbms_output.put_line('Installed component: ' || r.component_code || ' ' || r.version_label);
  end loop;
  select count(*) into n from user_objects where object_name like 'AFD\\_FIN\\_%' escape '\\'
     and object_name not like 'AFD\\_FIN\\_INSTALL\\_%' escape '\\';
  dbms_output.put_line('Existing Finance objects: ' || n || case when n > 0 then ' (re-run keeps them; only missing objects are created)' end);
  select count(*) into n from user_objects where status = 'INVALID';
  dbms_output.put_line('Invalid objects in schema before install: ' || n);
  for r in (select (select count(*) from AFD_SAAS_COMPANIES) cos, (select count(*) from AFD_ACCOUNT_REFS) accts,
                   (select count(*) from AFD_CFG_ACCOUNTING_PERIODS) pers,
                   (select count(*) from AFD_INTEGRATION_EVENTS where target_module = 'FINANCE') evs from dual) loop
    dbms_output.put_line('Companies: ' || r.cos || ', accounts: ' || r.accts || ', accounting periods: ' || r.pers
                         || ', business events addressed to Finance: ' || r.evs || ' (none is posted by the installation)');
  end loop;
end;
/
{F00_INVALID}"""
    files["F05_INVALID_OBJECT_BASELINE.sql"] = baseline_script()
    body = [HEADER, need_baseline("F10"), f"""declare n number; begin
  select count(*) into n from user_tables where table_name in ({req});
  if n <> {len(REQUIRED_TABLES)} then raise_application_error(-20002, 'Configuration, Purchase, Inventory or Sales tables missing; run F00 preflight.'); end if;
end;
/
"""]
    for s in PI.statements(SRC / "ddl" / "10_master_extensions.sql"):
        if re.match(r"declare\b", PI.strip_comments(s), re.I):
            body.append(block_with_baseline(s, "F10"))
        else:
            body.append(II.guarded_any(s))
    files["F10_MASTER_EXTENSIONS.sql"] = inline_baseline("".join(body), "F10") + RECOMPILE + gate("F10")
    tables, body = [], [HEADER, need_baseline("F20")]
    for s in PI.statements(SRC / "ddl" / "20_finance_tables.sql"):
        st = PI.strip_comments(s)
        if re.match(r"create table", st, re.I):
            tables.append(PI.table_info(st))
        body.append(II.guarded_any(s))
    files["F20_FINANCE_TABLES.sql"] = inline_baseline("".join(body), "F20") + RECOMPILE + gate("F20")
    files["F30_SHARED_INTEGRATION.sql"] = shared_integration() + gate("F30")
    g = II.ordered([SRC / "packages", BI / "packages", HELP / "packages", UI / "packages"])
    files["F31_PACKAGES_AND_VIEWS.sql"] = (HEADER + need_baseline("F31") + "".join(g["spec"] + g["view"] + g["trigger"] + g["body"])
                                           + RECOMPILE + gate("F31"))
    files["F35_AUDIT_TRIGGERS.sql"] = HEADER + need_baseline("F35") + fin_triggers(tables) + RECOMPILE + gate("F35")
    for p in sorted((SRC / "data").glob("F*.sql")):
        step = p.name[:3].upper()
        files[p.name.upper().replace(".SQL", ".sql")] = HEADER + need_baseline(step) + p.read_text() + gate(step)
    files["F50_SOURCE_INTEGRATION_CHECK.sql"] = integration_check()
    for p in [*sorted((SRC / "tests").glob("*.sql")), *sorted((BI / "tests").glob("*.sql")), *sorted((HELP / "tests").glob("*.sql"))]:
        files[p.name.upper().replace(".SQL", ".sql")] = p.read_text()
    pkgs, views, trigs = [], [], []
    for p in [*sorted((SRC / "packages").glob("*.sql")), *sorted((BI / "packages").glob("*.sql")), *sorted((HELP / "packages").glob("*.sql")),
              *sorted((UI / "packages").glob("*.sql"))]:
        txt = p.read_text()
        pkgs += [n.upper() for n in re.findall(r"create or replace package body\s+(\w+)", txt, re.I)]
        views += [n.upper() for n in re.findall(r"create or replace (?:force )?view\s+(\w+)", txt, re.I)]
        trigs += [n.upper() for n in re.findall(r"create or replace trigger\s+(\w+)", txt, re.I)]
    files["F90_POST_INSTALL_VERIFY.sql"] = verify(tables, pkgs, views, trigs)
    files["F99_ROLLBACK_EMPTY_INSTALL.sql"] = rollback(tables, pkgs, views, trigs)
    for n, t in files.items():
        (out / n).write_text(t)
    return files, tables, pkgs, views, trigs


if __name__ == "__main__":
    files, tables, pkgs, views, trigs = build(pathlib.Path(sys.argv[1]).resolve())
    print(f"Finance install: {len(files)} scripts, {len(tables)} tables, {len(pkgs)} packages, {len(views)} views, {len(trigs)} guard triggers")
