#!/usr/bin/env python3
"""Build the additive Inventory installation scripts (INVENTORY-DEV-1.1) for the Free APEX persistent edition.

Reads plain DDL / package sources from src/database/inventory (and the shared Purchase packages that Inventory
extends) and writes guarded SQL*Plus / SQL Workshop scripts:

  I00_PREFLIGHT_READ_ONLY.sql      read-only checks (schema, Purchase release installed, invalid objects listed and
                                   classified: unrelated, invalid ERP object, or needed by ERP objects)
  I05_INVALID_OBJECT_BASELINE.sql  records, once and before any change, the schema's pre-existing unrelated invalid
                                   objects (two AFD_INV_INSTALL_* control tables); refuses while an ERP object is
                                   invalid or depends on an invalid object
  I10_MASTER_EXTENSIONS.sql        guarded ALTER TABLE ... ADD of new columns/constraints on shared masters
  I20_INVENTORY_TABLES.sql         guarded CREATE TABLE / INDEX of the AFD_INV_* tables
  I30_SHARED_INTEGRATION.sql       module-aware AFD_CORE, AFD_AI, access-grant guard, Purchase approval inbox
                                   view and shared-master audit triggers (reviewed, additive behaviour changes)
  I31_PACKAGES_AND_VIEWS.sql       Inventory specifications, views, guard triggers, bodies (dependency order)
  I35_AUDIT_TRIGGERS.sql           row audit + access triggers of the AFD_INV_* tables
  I40_REFERENCE_DATA.sql           document types, AI tool catalog, component registration (insert-if-missing)
  I50_PURCHASE_INTEGRATION.sql     outbox trigger + company settings (no historical backfill)
  I60_SYNTHETIC_DEMO_DATA.sql      optional fictional demo data through the business APIs
  I80_FUNCTIONAL_TESTS.sql         automated database tests (rolled back)
  I90_POST_INSTALL_VERIFY.sql      read-only verification (includes the invalid-object gate)
Every installation script from I10 on starts by requiring the recorded baseline and ends with the invalid-object
gate: it stops when an invalid object is not in the baseline, an ERP (AFD_) object is invalid, or an ERP object
depends, directly or through other objects, on an invalid object. Unrelated objects are never compiled or changed.
  I99_ROLLBACK_EMPTY_INSTALL.sql   removes Inventory objects only while they hold no data

usage: inventory_install.py <output-dir>
"""
import pathlib, re, sys

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import purchase_install as PI  # noqa: E402

ROOT = pathlib.Path(__file__).resolve().parents[2]
SRC = ROOT / "src" / "database" / "inventory"
PUR = ROOT / "src" / "database" / "purchase"
SCHEMA = PI.SCHEMA
VERSION = "INVENTORY-DEV-1.1"

HEADER = PI.HEADER.replace("purchase_install.py (" + PI.VERSION + ")", "inventory_install.py (" + VERSION + ")")

# Objects that must exist before Inventory is installed (Configuration + Purchase release).
REQUIRED_TABLES = PI.REQUIRED + ["AFD_ITEMS", "AFD_ITEM_CATEGORIES", "AFD_WAREHOUSES", "AFD_STORAGE_LOCATIONS",
                                 "AFD_ITEM_UOM_CONVERSIONS", "AFD_INTEGRATION_EVENTS", "AFD_APPROVAL_TASKS", "AFD_DOC_HISTORY",
                                 "AFD_SEC_USER_ACCESS", "AFD_AUDIT_TRAIL", "AFD_PUR_RECEIPTS", "AFD_PUR_RECEIPT_LINES",
                                 "AFD_PUR_ORDERS", "AFD_PUR_ORDER_LINES", "AFD_PUR_REQUISITIONS", "AFD_PUR_REQ_LINES",
                                 "AFD_PUR_LC_ALLOCATIONS", "AFD_AI_TOOLS", "AFD_SCHEMA_COMPONENTS"]
REQUIRED_PACKAGES = ["AFD_CORE", "AFD_PRINT", "AFD_AI", "AFD_PUR", "AFD_PUR_RCV", "AFD_PUR_UI"]

# Row capability (Inventory module) for direct writes from forms; skipped while the posting engine runs.
ROW_CAPABILITY = {"AFD_INV_SETTINGS": "case when inserting then 'VIEWER' else 'ADMIN' end",
                  "AFD_INV_BRANDS": "'ADMIN'", "AFD_INV_PRODUCT_GROUPS": "'ADMIN'", "AFD_INV_ITEM_BARCODES": "'ADMIN'",
                  "AFD_INV_ITEM_LOCATIONS": "'ADMIN'", "AFD_INV_WAREHOUSE_USERS": "'ADMIN'"}
DEFAULT_CAP = "'VIEWER'"

RECOMPILE = """
begin
  -- Compiles ERP (AFD_) objects only. Objects of other applications in the schema are never compiled or changed.
  for pass in 1 .. 4 loop
    for r in (select object_name, object_type from user_objects
               where status = 'INVALID' and object_name like 'AFD\\_%' escape '\\'
                 and object_type in ('PACKAGE','PACKAGE BODY','VIEW','TRIGGER','FUNCTION','PROCEDURE','TYPE','TYPE BODY')
               order by case object_type when 'TYPE' then 0 when 'PACKAGE' then 1 when 'VIEW' then 2 when 'TYPE BODY' then 3
                                         when 'PACKAGE BODY' then 3 else 4 end) loop
      begin
        execute immediate 'alter ' || case r.object_type when 'PACKAGE BODY' then 'package' when 'TYPE BODY' then 'type'
                                             else lower(r.object_type) end
          || ' "' || r.object_name || '" compile' || case when r.object_type like '% BODY' then ' body' end;
      exception when others then null; -- reported by the gate below
      end;
    end loop;
  end loop;
  for r in (select object_name, object_type from user_objects where status = 'INVALID' and object_name like 'AFD\\_%' escape '\\') loop
    dbms_output.put_line('INVALID ' || r.object_type || ' ' || r.object_name);
  end loop;
end;
/
"""

# Invalid-object baseline and gate (INVENTORY-DEV-1.1). ERP objects are the AFD_ objects of the schema; every
# other object belongs to something else and is only read here. Dependencies are followed through
# USER_DEPENDENCIES from every AFD_ object down to the objects it needs (directly or through other objects).
CLASSIFY = """with need as (
      select distinct d.referenced_type rtype, d.referenced_name rname
        from user_dependencies d
       where d.referenced_owner = sys_context('USERENV','CURRENT_SCHEMA')
       start with d.name like 'AFD\\_%' escape '\\'
       connect by nocycle prior d.referenced_name = d.name and prior d.referenced_type = d.type
              and prior d.referenced_owner = sys_context('USERENV','CURRENT_SCHEMA'))
    select o.object_type, o.object_name, to_char(o.last_ddl_time, 'YYYY-MM-DD HH24:MI') ddl,
           case when o.object_name like 'AFD\\_%' escape '\\' then 'Y' else 'N' end is_erp,
           case when exists (select 1 from need where need.rname = o.object_name
                              and (need.rtype = o.object_type or need.rtype || ' BODY' = o.object_type)) then 'Y' else 'N' end erp_needs,
           case when exists (select 1 from user_dependencies d where d.name = o.object_name and d.type = o.object_type
                              and d.referenced_owner = sys_context('USERENV','CURRENT_SCHEMA')
                              and d.referenced_name like 'AFD\\_%' escape '\\') then 'Y' else 'N' end refs_erp,
           (select count(*) from user_errors e where e.name = o.object_name and e.type = o.object_type) errs,
           ora_hash(o.object_type || ':' || o.object_name) h
      from user_objects o
     where o.status = 'INVALID'
     order by o.object_type, o.object_name"""

GATE_PROC = """  -- Invalid-object gate: p_stops counts blocking objects. Reads only; the baseline tables are read dynamically.
  procedure invalid_gate(p_step varchar2, p_list boolean, p_stops out pls_integer) is
    l_have number := 0; l_base number; l_kind varchar2(30); l_at varchar2(40); l_rel varchar2(30); l_in number;
    l_inv pls_integer := 0; l_known pls_integer := 0; l_cur sys_refcursor; l_t varchar2(30); l_nm varchar2(128);
    procedure stop(p_text varchar2) is begin dbms_output.put_line('STOP  ' || p_text); p_stops := p_stops + 1; end;
  begin
    p_stops := 0;
    select count(*) into l_have from user_tables where table_name in ('AFD_INV_INSTALL_BASELINE','AFD_INV_INSTALL_BASELINE_OBJ');
    if l_have = 2 then
      execute immediate q'[select count(*), max(baseline_kind), max(to_char(captured_at, 'YYYY-MM-DD HH24:MI:SS TZH:TZM')),
                                  max(invalid_count), max(release_label)
                             from AFD_INV_INSTALL_BASELINE where baseline_code = 'INVENTORY']'
        into l_have, l_kind, l_at, l_base, l_rel;
    else l_have := 0;
    end if;
    if l_have = 0 then
      stop(p_step || ': the invalid-object baseline is not recorded. Run I05_INVALID_OBJECT_BASELINE.sql first.');
      return;
    end if;
    for r in (#CLASSIFY#) loop
      l_inv := l_inv + 1;
      execute immediate q'[select count(*) from AFD_INV_INSTALL_BASELINE_OBJ
                            where baseline_code = 'INVENTORY' and object_type = :1 and object_name = :2]'
        into l_in using r.object_type, r.object_name;
      if r.is_erp = 'Y' then
        stop('invalid ERP object ' || r.object_type || ' ' || r.object_name || ' (' || r.errs || ' error(s))');
      elsif r.erp_needs = 'Y' then
        stop('ERP objects depend on the invalid object ' || r.object_type || ' ' || r.object_name
             || case when l_in > 0 then ' (in the baseline, but ERP objects need it)' end);
      elsif l_in = 0 then
        stop('newly invalid object (not in the baseline): ' || r.object_type || ' ' || r.object_name || ' (' || r.errs || ' error(s))'
             || case when r.refs_erp = 'Y' then '. It uses ERP objects: if it became invalid because they changed, compile it in SQL Workshop > '
                  || 'Object Browser (its code is not changed), then run this script again' end);
      else
        l_known := l_known + 1;
        if p_list then
          dbms_output.put_line('OK    pre-existing unrelated invalid object (baseline): ' || r.object_type || ' ' || r.object_name
                               || case when r.refs_erp = 'Y' then ' [it uses ERP objects; left unchanged]' end);
        end if;
      end if;
    end loop;
    open l_cur for q'[select b.object_type, b.object_name from AFD_INV_INSTALL_BASELINE_OBJ b
                       where b.baseline_code = 'INVENTORY'
                         and not exists (select 1 from user_objects o where o.object_type = b.object_type
                                            and o.object_name = b.object_name and o.status = 'INVALID')
                       order by 1, 2]';
    loop
      fetch l_cur into l_t, l_nm;
      exit when l_cur%notfound;
      dbms_output.put_line('INFO  baseline object no longer invalid (compiled or removed by its owner): ' || l_t || ' ' || l_nm);
    end loop;
    close l_cur;
    dbms_output.put_line('GATE  ' || p_step || ': ' || case when p_stops = 0 then 'OK' else 'STOP' end || ' - invalid objects now: ' || l_inv
      || '; in the baseline: ' || l_known || ' of ' || l_base || ' (recorded ' || l_at || ', ' || l_kind || ', ' || l_rel || ')'
      || case when p_stops > 0 then '; blocking: ' || p_stops end);
  end;
""".replace("#CLASSIFY#", CLASSIFY)


def gate(step):
    """End-of-script gate: raises (stopping SQL*Plus; an error on the SQL Workshop results page) when blocking."""
    return f"""declare
  l_stops pls_integer;
{GATE_PROC}begin
  invalid_gate('{step}', false, l_stops);
  if l_stops > 0 then
    raise_application_error(-20005, 'Invalid-object gate failed after {step}: ' || l_stops
      || ' blocking object(s), listed above. Do not run the next script; send this output.');
  end if;
end;
/
"""


def inline_baseline(text, step):
    """Adds the baseline requirement to every guarded block of a script. SQL Workshop runs the remaining statements
    of a script after an error, so each block of I10 and I20 refuses on its own when I05 has not been run."""
    check = ("declare n number; begin\n"
             "  select count(*) into n from user_tables where table_name = 'AFD_INV_INSTALL_BASELINE';\n"
             "  if n = 1 then\n"
             "    execute immediate q'[select count(*) from AFD_INV_INSTALL_BASELINE where baseline_code = 'INVENTORY']' into n;\n"
             "  end if;\n"
             f"  if n = 0 then raise_application_error(-20004, '{step}: the invalid-object baseline is not recorded. "
             "Run I05_INVALID_OBJECT_BASELINE.sql first.'); end if;\n")
    k = text.count("declare n number; begin\n")
    if k == 0:
        raise SystemExit(f"{step}: no guarded blocks found")
    return text.replace("declare n number; begin\n", check)


def need_baseline(step):
    """Start-of-script check: the baseline must be recorded before anything is changed."""
    return f"""declare n number; begin
  select count(*) into n from user_tables where table_name in ('AFD_INV_INSTALL_BASELINE','AFD_INV_INSTALL_BASELINE_OBJ');
  if n = 2 then
    execute immediate q'[select count(*) from AFD_INV_INSTALL_BASELINE where baseline_code = 'INVENTORY']' into n;
  else n := 0;
  end if;
  if n = 0 then
    raise_application_error(-20004, '{step}: the invalid-object baseline is not recorded. Run I05_INVALID_OBJECT_BASELINE.sql first.');
  end if;
end;
/
"""


# I00 (read only): every invalid object of the schema, classified.
I00_INVALID = """declare
  l_n pls_integer := 0; l_unrel pls_integer := 0; l_erp pls_integer := 0; l_need pls_integer := 0; l_fp number := 0;
begin
  for r in (#CLASSIFY#) loop
    l_n := l_n + 1;
    l_fp := l_fp + r.h;
    if r.is_erp = 'Y' then
      l_erp := l_erp + 1;
      dbms_output.put_line('STOP  invalid ERP object: ' || r.object_type || ' ' || r.object_name || ' (' || r.errs || ' error(s))');
    elsif r.erp_needs = 'Y' then
      l_need := l_need + 1;
      dbms_output.put_line('STOP  ERP objects depend on the invalid object ' || r.object_type || ' ' || r.object_name);
    else
      l_unrel := l_unrel + 1;
      dbms_output.put_line('INFO  unrelated invalid object: ' || r.object_type || ' ' || r.object_name || ' (' || r.errs
                           || ' error(s), last DDL ' || r.ddl || ')' || case when r.refs_erp = 'Y' then ' [it uses ERP objects]' end);
    end if;
  end loop;
  dbms_output.put_line('Invalid objects: ' || l_n || ' (unrelated: ' || l_unrel || '; invalid ERP objects: ' || l_erp
                       || '; needed by ERP objects: ' || l_need || '); list fingerprint ' || l_fp);
  dbms_output.put_line(case when l_erp + l_need = 0
    then 'OK: no invalid ERP object and no ERP dependency on an invalid object. I05 records the ' || l_unrel
         || ' unrelated object(s) above as the baseline; the installation leaves them unchanged.'
    else 'STOP: ' || (l_erp + l_need) || ' invalid object(s) affect the ERP. Do not run I05 or I10; send this output.' end);
end;
/
""".replace("#CLASSIFY#", CLASSIFY)


def baseline_script():
    tables = [
        """create table AFD_INV_INSTALL_BASELINE (
  baseline_code  varchar2(30)  not null,
  release_label  varchar2(30)  not null,
  baseline_kind  varchar2(30)  not null,
  invalid_count  number        not null,
  fingerprint    number,
  captured_at    timestamp with time zone default systimestamp not null,
  captured_by    varchar2(255),
  constraint AFD_INV_INSTALL_BL_PK primary key (baseline_code),
  constraint AFD_INV_INSTALL_BL_KIND_CK check (baseline_kind in ('BEFORE_INSTALL','EXISTING_INSTALL'))
)""",
        """create table AFD_INV_INSTALL_BASELINE_OBJ (
  baseline_code    varchar2(30)  not null,
  object_type      varchar2(30)  not null,
  object_name      varchar2(128) not null,
  error_count      number,
  last_ddl_time    varchar2(20),
  uses_erp_objects varchar2(1),
  constraint AFD_INV_INSTALL_BLO_PK primary key (baseline_code, object_type, object_name),
  constraint AFD_INV_INSTALL_BLO_FK foreign key (baseline_code) references AFD_INV_INSTALL_BASELINE (baseline_code)
)"""]
    return (HEADER + f"""-- Invalid-object baseline ({VERSION}). Run once, after I00 and before I10. It changes nothing in the schema
-- except creating the two installation control tables AFD_INV_INSTALL_BASELINE and AFD_INV_INSTALL_BASELINE_OBJ
-- and writing into them. It records the invalid objects that exist before the installation and are unrelated to
-- the ERP; the scripts I10..I60, A05 and I90 then accept those objects only and stop on any other invalid object.
-- It refuses to record while an ERP (AFD_) object is invalid or depends, directly or through other objects, on an
-- invalid object. A recorded baseline is never changed: running this script again only compares against it.
"""
            + "".join(PI.guarded(t) for t in tables)
            + f"""declare
  l_n number; l_stops pls_integer; l_bad pls_integer := 0; l_cnt pls_integer := 0; l_fp number := 0; l_kind varchar2(30);
{GATE_PROC}begin
  select count(*) into l_n from AFD_INV_INSTALL_BASELINE where baseline_code = 'INVENTORY';
  if l_n > 0 then
    dbms_output.put_line('Baseline already recorded; it is never changed. Comparing the schema with it:');
    invalid_gate('I05', true, l_stops);
    if l_stops > 0 then
      raise_application_error(-20005, 'Invalid-object gate failed: ' || l_stops || ' blocking object(s), listed above. Send this output.');
    end if;
    return;
  end if;
  for r in ({CLASSIFY}) loop
    if r.is_erp = 'Y' then
      l_bad := l_bad + 1;
      dbms_output.put_line('STOP  invalid ERP object: ' || r.object_type || ' ' || r.object_name);
    elsif r.erp_needs = 'Y' then
      l_bad := l_bad + 1;
      dbms_output.put_line('STOP  ERP objects depend on the invalid object ' || r.object_type || ' ' || r.object_name);
    end if;
  end loop;
  if l_bad > 0 then
    raise_application_error(-20006, 'Baseline not recorded: ' || l_bad || ' invalid object(s) affect the ERP, listed above. '
      || 'Do not run I10; send this output.');
  end if;
  select count(*) into l_n from user_objects
   where object_name like 'AFD\\_INV\\_%' escape '\\' and object_name not like 'AFD\\_INV\\_INSTALL\\_%' escape '\\';
  l_kind := case when l_n = 0 then 'BEFORE_INSTALL' else 'EXISTING_INSTALL' end;
  insert into AFD_INV_INSTALL_BASELINE (baseline_code, release_label, baseline_kind, invalid_count, captured_by)
  values ('INVENTORY', '{VERSION}', l_kind, 0,
          coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')));
  for r in ({CLASSIFY}) loop
    insert into AFD_INV_INSTALL_BASELINE_OBJ (baseline_code, object_type, object_name, error_count, last_ddl_time, uses_erp_objects)
    values ('INVENTORY', r.object_type, r.object_name, r.errs, r.ddl, r.refs_erp);
    l_cnt := l_cnt + 1;
    l_fp := l_fp + r.h;
    dbms_output.put_line('RECORDED  ' || r.object_type || ' ' || r.object_name || ' (' || r.errs || ' error(s), last DDL ' || r.ddl || ')'
                         || case when r.refs_erp = 'Y' then ' [it uses ERP objects]' end);
  end loop;
  update AFD_INV_INSTALL_BASELINE set invalid_count = l_cnt, fingerprint = l_fp where baseline_code = 'INVENTORY';
  commit;
  dbms_output.put_line('Baseline recorded: ' || l_cnt || ' pre-existing unrelated invalid object(s); list fingerprint ' || l_fp
                       || ' (I00 prints the same fingerprint for the same list); ' || l_kind || '.');
  if l_kind = 'EXISTING_INSTALL' then
    dbms_output.put_line('NOTE  Inventory objects already existed: the baseline describes the schema now, not before the first installation.');
  end if;
  invalid_gate('I05', false, l_stops);
end;
/
""")


def guarded_alter(sql):
    body = PI.strip_comments(sql)
    m = re.match(r"alter table (\w+) add constraint (\w+)", body, re.I)
    if m:
        t, k = m.group(1).upper(), m.group(2).upper()
        test = f"select count(*) into n from user_constraints where table_name = '{t}' and constraint_name = '{k}';"
        what = f"constraint {k} on {t}"
    else:
        m = re.match(r"alter table (\w+) add (\w+) ", body, re.I)
        if not m:
            raise SystemExit("Unsupported ALTER statement:\n" + body[:200])
        t, c = m.group(1).upper(), m.group(2).upper()
        if re.search(r"\bnot null\b", body, re.I) and not re.search(r"\bdefault\b", body, re.I):
            raise SystemExit(f"{t}.{c}: a new NOT NULL column needs a default")
        test = f"select count(*) into n from user_tab_columns where table_name = '{t}' and column_name = '{c}';"
        what = f"column {t}.{c}"
    if "~'" in body:
        raise SystemExit(f"{what}: quote delimiter clash")
    return (f"declare n number; begin\n  {test}\n  if n = 0 then\n    execute immediate q'~{body}~';\n"
            f"    dbms_output.put_line('added {what}');\n"
            f"  else dbms_output.put_line('kept existing {what}'); end if;\nend;\n/\n")


def guarded_any(sql):
    st = PI.strip_comments(sql)
    if re.match(r"alter table", st, re.I):
        return guarded_alter(sql)
    return PI.guarded(sql)


def inv_triggers(tables):
    out = []
    for table, pk, has_co, has_audit in tables:
        if not has_audit:
            continue
        check = (f"  if updating and AFD_CORE.differs(:new.company_id, :old.company_id) then\n"
                 f"    raise_application_error(-20100, 'Records cannot be moved to another company.');\n  end if;\n"
                 f"  if not AFD_INV.engine_active then\n"
                 f"    AFD_CORE.check_row_access(l_co, {ROW_CAPABILITY.get(table, DEFAULT_CAP)}, 'INVENTORY');\n  end if;\n")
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


def ordered(dirs):
    groups = {"spec": [], "view": [], "trigger": [], "body": []}
    for d in dirs:
        for p in sorted(d.glob("*.sql")):
            for st in PI.statements(p):
                head = PI.strip_comments(st).lower()
                if re.match(r"create\s+or\s+replace\s+package\s+body\b", head):
                    kind = "body"
                elif re.match(r"create\s+or\s+replace\s+package\b", head):
                    kind = "spec"
                elif re.match(r"create\s+or\s+replace\s+(force\s+)?view\b", head):
                    kind = "view"
                elif re.match(r"create\s+or\s+replace\s+trigger\b", head):
                    kind = "trigger"
                else:
                    raise SystemExit(f"{p.name}: unexpected statement: {head[:60]}")
                groups[kind].append(f"prompt {p.name}\n{st.rstrip()}\n/\n")
    return groups


def names_in(path, kind):
    return re.findall(rf"create or replace (?:force )?{kind}\s+(?!body\b)(\w+)", path.read_text(), re.I)


def shared_integration():
    """The reviewed Purchase-shared objects Inventory extends, re-created from their (updated) sources."""
    parts = [HEADER, "-- Shared objects extended for Inventory (module-aware access checks; Purchase behaviour unchanged).\n"]
    core = PI.statements(PUR / "packages" / "10_afd_core.sql")
    ai = PI.statements(PUR / "packages" / "16_afd_ai.sql")
    guards = [s for s in PI.statements(PUR / "packages" / "60_afd_pur_guards.sql")
              if re.search(r"create or replace trigger AFD_SEC_USER_ACCESS_GUARD\b", s, re.I)]
    inbox = [s for s in PI.statements(PUR / "packages" / "70_afd_pur_views.sql")
             if re.search(r"create or replace view AFD_APPROVAL_INBOX_V\b", s, re.I)]
    if len(guards) != 1 or len(inbox) != 1:
        raise SystemExit("shared objects not found in Purchase sources")
    specs = [s for s in core + ai if not re.search(r"package\s+body", PI.strip_comments(s)[:60], re.I)]
    bodies = [s for s in core + ai if re.search(r"package\s+body", PI.strip_comments(s)[:60], re.I)]
    for s in specs + inbox + guards + bodies:
        parts.append(s.rstrip() + "\n/\n")
    # Shared-master audit triggers (now writable by an administrator of Purchase or Inventory).
    tables = []
    for s in PI.statements(PUR / "ddl" / "10_shared_foundations.sql"):
        st = PI.strip_comments(s)
        if re.match(r"create table", st, re.I):
            info = PI.table_info(st)
            if info[0] in PI.SHARED_MASTERS:
                tables.append(info)
    if len(tables) != len(PI.SHARED_MASTERS):
        raise SystemExit("shared master tables not found")
    trig = PI.triggers(tables)
    trig = "".join(t + "/\n" for t in trig.split("/\n") if "_AUD\n" in t)
    parts.append(trig)
    parts.append(RECOMPILE)
    return "".join(parts)


def verify(tables, pkgs, views, trigs):
    names = [t[0] for t in tables]
    audit = [t[0] for t in tables if t[3]]
    pl = PI.plsql_list
    return f"""-- Post-install verification for the Inventory module ({VERSION}). Read-only.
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
  line(n = {len(names)}, 'inventory tables ' || n || ' of {len(names)}');
  select count(*) into n from user_tab_columns where table_name = 'AFD_ITEMS' and column_name in
    ('SKU','STOCK_CLASS','SERIAL_TRACKED','EXPIRY_TRACKED','REORDER_LEVEL','SAFETY_STOCK_QTY','PICKING_RULE');
  line(n = 7, 'item master extensions ' || n || ' of 7');
  select count(*) into n from user_tab_columns where table_name = 'AFD_STORAGE_LOCATIONS' and column_name in ('LOCATION_ROLE','LOCATION_KIND','PARENT_LOCATION_ID');
  line(n = 3, 'location hierarchy extensions ' || n || ' of 3');
  select count(*) into n from user_objects where object_type = 'PACKAGE BODY' and status = 'VALID' and object_name in ({pl(pkgs)});
  line(n = {len(pkgs)}, 'valid inventory package bodies ' || n || ' of {len(pkgs)}');
  select count(*) into n from user_objects where object_type = 'VIEW' and status = 'VALID' and object_name in ({pl(views)});
  line(n = {len(views)}, 'valid inventory views ' || n || ' of {len(views)}');
  select count(*) into n from user_triggers where status = 'ENABLED' and trigger_name in ({pl(trigs)});
  line(n = {len(trigs)}, 'enabled inventory guard triggers ' || n || ' of {len(trigs)}');
  select count(*) into n from user_triggers where status = 'ENABLED'
     and (trigger_name in (select table_name || '_BU' from user_tables where table_name in ({pl(audit)}))
       or trigger_name in (select table_name || '_AUD' from user_tables where table_name in ({pl(audit)})));
  line(n = {2 * len(audit)}, 'enabled inventory audit triggers ' || n || ' of {2 * len(audit)}');
  select count(*) into n from user_triggers where trigger_name = 'AFD_INV_PURCHASE_EVENTS' and status = 'ENABLED';
  line(n = 1, 'Purchase integration trigger enabled: ' || n);
  select count(*) into n from user_objects where status = 'INVALID' and object_name like 'AFD\\_%' escape '\\';
  line(n = 0, 'invalid AFD objects: ' || n);
  for r in (select object_type, object_name from user_objects where status = 'INVALID' and object_name like 'AFD\\_%' escape '\\') loop
    dbms_output.put_line('      invalid ' || r.object_type || ' ' || r.object_name);
  end loop;
  invalid_gate('I90', true, l_gate);
  line(l_gate = 0, 'invalid-object gate: ' || l_gate || ' blocking object(s) (newly invalid, invalid ERP object, or needed by ERP objects)');
  select count(*) into n from AFD_CFG_DOCUMENT_TYPES where module_code = 'INVENTORY';
  line(n >= 19, 'inventory document types: ' || n);
  select count(*) into n from AFD_AI_TOOLS where module_code = 'INVENTORY' and access_mode = 'READ';
  line(n >= 12, 'AI assistant inventory tools (read-only metadata): ' || n);
  select count(*) into n from AFD_AI_TOOLS where module_code = 'INVENTORY' and access_mode <> 'READ';
  line(n = 0, 'AI tools able to change stock: ' || n);
  line(AFD_AI.assistant_status = 'NOT_CONNECTED', 'AI assistant status: ' || AFD_AI.assistant_status || ' (no AI service connected)');
  select count(*) into n from AFD_SCHEMA_COMPONENTS where component_code in ('INVENTORY','INVENTORY_PURCHASE_LINK');
  line(n >= 2, 'component registration: ' || n);
  select count(*) into n from AFD_INV_SETTINGS;
  dbms_output.put_line('INFO  companies with inventory settings: ' || n);
  select count(*) into n from AFD_INV_LEDGER;
  dbms_output.put_line('INFO  stock movements: ' || n);
  dbms_output.put_line(case when bad = 0 then 'RESULT: Inventory database layer verified.' else 'RESULT: ' || bad || ' check(s) failed.' end);
end;
/
"""


def rollback(tables, pkgs, views, trigs):
    names = [t[0] for t in tables]
    pl = PI.plsql_list
    return HEADER + f"""-- Removes the Inventory database objects ONLY while every Inventory table is empty. It never deletes stock or
-- documents: if any AFD_INV_* table has rows it stops and changes nothing. Columns added to the shared masters
-- (I10) are kept: they are nullable or defaulted and inert without Inventory. Configuration and Purchase data and
-- objects are never touched (AFD_CORE keeps its backward-compatible module-aware version).
declare
  n number; used varchar2(4000);
begin
  for t in (select table_name from user_tables where table_name in ({pl(names)}) and table_name <> 'AFD_INV_SETTINGS') loop
    execute immediate 'select count(*) from ' || t.table_name || ' where rownum = 1' into n;
    if n > 0 then used := used || t.table_name || ' '; end if;
  end loop;
  if used is not null then
    raise_application_error(-20003, 'Rollback refused: these tables hold data: ' || used ||
      '. Keep the objects (they are inert without the Inventory pages) or export the data and contact the owner.');
  end if;
  for r in (select trigger_name from user_triggers where trigger_name in ({pl(trigs + ['AFD_INV_PURCHASE_EVENTS'])})) loop
    execute immediate 'drop trigger ' || r.trigger_name;
  end loop;
  -- row and audit triggers of the Inventory tables (I35) call AFD_INV, which is dropped below
  for r in (select trigger_name from user_triggers where table_name in ({pl(names)})
               and (trigger_name = table_name || '_BU' or trigger_name = table_name || '_AUD')) loop
    execute immediate 'drop trigger ' || r.trigger_name;
  end loop;
  for v in (select view_name from user_views where view_name in ({pl(views)})) loop
    execute immediate 'drop view ' || v.view_name;
  end loop;
  for p in (select object_name from user_objects where object_type = 'PACKAGE' and object_name in ({pl(pkgs + ['AFD_INV_STOCK'])})) loop
    execute immediate 'drop package ' || p.object_name;
  end loop;
  for c in (select table_name, constraint_name from user_constraints
             where table_name = 'AFD_ITEMS' and constraint_name in ('AFD_ITEM_BRD_FK','AFD_ITEM_PGR_FK')) loop
    execute immediate 'alter table ' || c.table_name || ' drop constraint ' || c.constraint_name;
  end loop;
  delete from AFD_INV_SETTINGS;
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
  delete from AFD_AI_TOOLS where module_code = 'INVENTORY';
  delete from AFD_SCHEMA_COMPONENTS where component_code in ('INVENTORY','INVENTORY_PURCHASE_LINK');
  commit;
  select count(*) into n from user_tables where table_name in ({pl(names)});
  if n = 0 then
    -- installation control tables (I05): removed with the installation, so a new installation records a new baseline
    for t in (select table_name from user_tables where table_name in ('AFD_INV_INSTALL_BASELINE_OBJ','AFD_INV_INSTALL_BASELINE')
               order by case table_name when 'AFD_INV_INSTALL_BASELINE_OBJ' then 1 else 2 end) loop
      execute immediate 'drop table ' || t.table_name || ' purge';
    end loop;
  end if;
  dbms_output.put_line(case when n = 0 then 'Inventory database objects removed.' else n || ' table(s) could not be removed.' end);
end;
/
"""


def build(out):
    out.mkdir(parents=True, exist_ok=True)
    files = {}
    req = ",".join(f"'{t}'" for t in REQUIRED_TABLES)
    reqp = ",".join(f"'{t}'" for t in REQUIRED_PACKAGES)
    files["I00_PREFLIGHT_READ_ONLY.sql"] = f"""-- Read-only preflight for the Inventory module ({VERSION}). Changes nothing.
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
  if missing is null then dbms_output.put_line('OK: Configuration and Purchase tables present.');
  else dbms_output.put_line('STOP: missing tables (install Configuration and Purchase first): ' || missing); end if;
  missing := null;
  for r in (select column_value t from table(sys.odcivarchar2list({reqp}))) loop
    select count(*) into n from user_objects where object_name = r.t and object_type = 'PACKAGE BODY' and status = 'VALID';
    if n = 0 then missing := missing || r.t || ' '; end if;
  end loop;
  if missing is null then dbms_output.put_line('OK: Purchase packages present and valid.');
  else dbms_output.put_line('STOP: missing or invalid packages: ' || missing); end if;
  for r in (select component_code, version_label from AFD_SCHEMA_COMPONENTS order by installed_at) loop
    dbms_output.put_line('Installed component: ' || r.component_code || ' ' || r.version_label);
  end loop;
  select count(*) into n from user_objects where object_name like 'AFD\\_INV\\_%' escape '\\'
     and object_name not like 'AFD\\_INV\\_INSTALL\\_%' escape '\\';
  dbms_output.put_line('Existing Inventory objects: ' || n || case when n > 0 then ' (re-run keeps them; only missing objects are created)' end);
  select count(*) into n from user_objects where status = 'INVALID';
  dbms_output.put_line('Invalid objects in schema before install: ' || n);
  select count(*) into n from AFD_INTEGRATION_EVENTS where target_module = 'INVENTORY';
  dbms_output.put_line('Purchase events addressed to Inventory so far: ' || n || ' (they stay HISTORICAL; reconcile explicitly)');
  for r in (select (select count(*) from AFD_ITEMS) items, (select count(*) from AFD_WAREHOUSES) whs,
                   (select count(*) from AFD_STORAGE_LOCATIONS) locs from dual) loop
    dbms_output.put_line('Items: ' || r.items || ', warehouses: ' || r.whs || ', locations: ' || r.locs);
  end loop;
end;
/
{I00_INVALID}"""
    files["I05_INVALID_OBJECT_BASELINE.sql"] = baseline_script()
    body = [HEADER, need_baseline("I10"), f"""declare n number; begin
  select count(*) into n from user_tables where table_name in ({req});
  if n <> {len(REQUIRED_TABLES)} then raise_application_error(-20002, 'Configuration or Purchase tables missing; run I00 preflight.'); end if;
end;
/
"""]
    for s in PI.statements(SRC / "ddl" / "10_master_extensions.sql"):
        body.append(guarded_any(s))
    files["I10_MASTER_EXTENSIONS.sql"] = inline_baseline("".join(body), "I10") + RECOMPILE + gate("I10")
    tables, body = [], [HEADER, need_baseline("I20")]
    for s in PI.statements(SRC / "ddl" / "20_inventory_tables.sql"):
        st = PI.strip_comments(s)
        if re.match(r"create table", st, re.I):
            tables.append(PI.table_info(st))
        body.append(guarded_any(s))
    files["I20_INVENTORY_TABLES.sql"] = inline_baseline("".join(body), "I20") + RECOMPILE + gate("I20")
    files["I30_SHARED_INTEGRATION.sql"] = shared_integration().replace(HEADER, HEADER + need_baseline("I30"), 1) + gate("I30")
    g = ordered([SRC / "packages"])
    files["I31_PACKAGES_AND_VIEWS.sql"] = (HEADER + need_baseline("I31") + "".join(g["spec"] + g["view"] + g["trigger"] + g["body"])
                                           + RECOMPILE + gate("I31"))
    files["I35_AUDIT_TRIGGERS.sql"] = HEADER + need_baseline("I35") + inv_triggers(tables) + RECOMPILE + gate("I35")
    for p in sorted((SRC / "data").glob("*.sql")):
        step = p.name[:3].upper()
        files[p.name.upper().replace(".SQL", ".sql")] = HEADER + need_baseline(step) + p.read_text() + gate(step)
    files["I50_PURCHASE_INTEGRATION.sql"] = (HEADER + need_baseline("I50") + (SRC / "integration" / "50_purchase_integration.sql").read_text()
                                             + RECOMPILE + gate("I50"))
    for p in sorted((SRC / "tests").glob("*.sql")):
        files[p.name.upper().replace(".SQL", ".sql")] = p.read_text()
    pkgs, views, trigs = [], [], []
    for p in sorted((SRC / "packages").glob("*.sql")):
        txt = p.read_text()
        pkgs += [n.upper() for n in re.findall(r"create or replace package body\s+(\w+)", txt, re.I)]
        views += [n.upper() for n in re.findall(r"create or replace (?:force )?view\s+(\w+)", txt, re.I)]
        trigs += [n.upper() for n in re.findall(r"create or replace trigger\s+(\w+)", txt, re.I)]
    files["I90_POST_INSTALL_VERIFY.sql"] = verify(tables, pkgs, views, trigs)
    files["I99_ROLLBACK_EMPTY_INSTALL.sql"] = rollback(tables, [p for p in pkgs], views, trigs)
    for n, t in files.items():
        (out / n).write_text(t)
    return files, tables


if __name__ == "__main__":
    files, tables = build(pathlib.Path(sys.argv[1]).resolve())
    print(f"Inventory install: {len(files)} scripts, {len(tables)} tables")
