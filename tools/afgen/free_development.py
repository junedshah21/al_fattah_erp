"""Hosted native-auth development schema and CRUD pages.
Separate from Enterprise. Only AFD_ objects. Owner-only development, not SaaS.
The explicit field allowlist excludes secrets and runtime/commercial operations.
"""
import copy, re, pathlib
from core import Col, GLOBAL
from apxw import c,g

# Original entity keys, explicit editable columns. All existing crypto source stays untouched.
SPECS = {
  1: ("SAAS_TENANTS","workspace_slug org_name org_size website contact_name contact_email contact_phone country_code language_code time_zone currency_code date_format number_format address_line1 address_line2 city_name state_name postal_code"),
  2: ("SAAS_COMPANIES","company_code legal_name trading_name company_type registration_no tax_registration_no country_code address_line1 address_line2 city_name state_name postal_code phone email website base_currency fy_start_month incorporation_date time_zone"),
  3: ("SAAS_BRANCHES","branch_code branch_name branch_type country_code address_line1 address_line2 city_name state_name postal_code contact_person email phone time_zone region_id is_head_office"),
  4: ("SAAS_DEPARTMENTS","branch_id department_code department_name parent_department_id description"),
  5: ("SAAS_BUSINESS_UNITS","bu_code bu_name parent_bu_id description"),
  6: ("CFG_COUNTRIES","country_code iso3_code numeric_code country_name official_name dialing_code default_currency requires_subdivision postal_code_regex measurement_system"),
  7: ("CFG_SUBDIVISIONS","country_code subdivision_code subdivision_name subdivision_type"),
  8: ("CFG_CITIES","country_code subdivision_id city_name latitude longitude geonames_id"),
  9: ("CFG_REGIONS","company_id region_code region_name parent_region_id description"),
  95: ("CFG_REGION_LOCATIONS","region_id country_code subdivision_id city_id branch_id"),
  10: ("CFG_COMPANY_CURRENCIES","currency_code is_base display_decimals"),
  11: ("CFG_LANGUAGES","language_code locale_code language_name native_name text_direction ui_available"),
  12: ("CFG_UNITS","unit_code unit_name category symbol unit_system base_unit_code conversion_factor conversion_offset"),
  15: ("SAAS_ROLES","role_code role_name scope_level description"),
  19: ("CFG_APPROVAL_WORKFLOWS","workflow_code workflow_name document_type branch_id routing_mode effective_from effective_to"),
  20: ("CFG_APPROVAL_LEVELS","workflow_id level_no level_name approval_type required_approvers min_amount max_amount escalation_hours escalate_to_role_id"),
  21: ("CFG_APPROVAL_LIMITS","role_id document_type currency_code min_amount max_amount effective_from effective_to"),
  24: ("CFG_FIN_APPROVAL_RULES","rule_code document_type financial_scope currency_code threshold_amount workflow_id require_dual_control description"),
  25: ("CFG_FINANCIAL_YEARS","fy_code fy_name start_date end_date"),
  26: ("CFG_ACCOUNTING_PERIODS","fy_id period_no period_name start_date end_date"),
  27: ("CFG_TAX_CODES","country_code tax_code tax_name tax_type tax_rate effective_from effective_to registration_id"),
  28: ("CFG_EXCHANGE_RATES","from_currency to_currency effective_date exchange_rate rate_type rate_source"),
  29: ("CFG_BANKS","bank_code bank_name country_code swift_bic website"),
  33: ("CFG_DOCUMENT_SEQUENCES","branch_id document_type prefix suffix format_mask padding reset_rule current_value"),
  34: ("CFG_REGIONAL_PREFERENCES","language_code locale_code time_zone date_format time_format number_format decimal_places measurement_system week_start_day"),
  36: ("CFG_DOCUMENT_TEMPLATES","template_code template_type template_name language_code version_no use_company_branding header_text body_template footer_text"),
  100: ("CFG_CURRENCIES","currency_code numeric_code currency_name symbol minor_units"),
  101: ("CFG_TIME_ZONES","tz_name country_code utc_offset is_primary"),
  102: ("SAAS_MODULES","module_code module_name phase_no release_status required_feature description icon_class display_order"),
  103: ("CFG_DOCUMENT_TYPES","document_type type_name module_code is_financial"),
}
READONLY={6,11,100,101,102,103}
LABELS={
 "SAAS_TENANTS":"org_name","SAAS_COMPANIES":"legal_name","SAAS_BRANCHES":"branch_name",
 "SAAS_DEPARTMENTS":"department_name","SAAS_BUSINESS_UNITS":"bu_name","CFG_COUNTRIES":"country_name",
 "CFG_SUBDIVISIONS":"subdivision_name","CFG_CITIES":"city_name","CFG_REGIONS":"region_name",
 "CFG_CURRENCIES":"currency_name","CFG_LANGUAGES":"language_name","CFG_TIME_ZONES":"tz_name",
 "SAAS_ROLES":"role_name","CFG_APPROVAL_WORKFLOWS":"workflow_name","CFG_FINANCIAL_YEARS":"fy_name",
 "CFG_DOCUMENT_TYPES":"type_name","SAAS_MODULES":"module_name",
}
# Original columns whose relationship was represented by a LOV, not an FK.
EXTRA_FK={"CFG_REGIONS":{"company_id":"SAAS_COMPANIES"},"CFG_REGION_LOCATIONS":{"branch_id":"SAAS_BRANCHES"}}
OWNER="AFERP_DEV_OWNER"
def quote(v): return "'"+str(v).replace("'","''")+"'"
def table_name(n): return "AFD_"+n
def page_id(n): return 1095 if n==95 else (1600+(n-100)*10 if n>=100 else 1000+n*10)
def prepare(A,X,C):
    original={name:C.E[name] for name,_ in SPECS.values()}
    entities={}
    lovs={}
    for n,(name,fieldlist) in SPECS.items():
        src=original[name]; e=copy.deepcopy(src)
        e.table=table_name(name); e.scope=GLOBAL; e.tenant_nullable=False
        e.audit=False; e.view=False; e.trigger=False; e.resource="DEV.MASTER"
        e.cols=[copy.deepcopy(src.col(k)) for k in fieldlist.split()]
        if src.scope in ("COMPANY","BRANCH") and not any(x.name=="company_id" for x in e.cols):
            e.cols.insert(0,Col("company_id","NUMBER",label="Company",req=True,fk="SAAS_COMPANIES"))
        if name=="SAAS_TENANTS":
            e.status_values=("ACTIVE","INACTIVE"); e.status_default="ACTIVE"
        if name=="CFG_APPROVAL_LIMITS":
            next(x for x in e.cols if x.name=="role_id").req=True
        if name=="CFG_REGIONAL_PREFERENCES":
            e.uniques=[("company_id",)]; e.global_uniques=[]
        else:
            e.uniques=[tuple((["company_id"] if src.scope in ("COMPANY","BRANCH") else [])+list(u)) for u in src.uniques]
            e.global_uniques=[tuple(x for x in u if x!="tenant_id") for u in src.global_uniques]
        fields={x.name for x in e.cols}|{e.pk}
        e.uniques=[u for u in e.uniques if set(u)<=fields]
        e.global_uniques=[u for u in e.global_uniques if set(u)<=fields]
        # Original rule references user_id, deliberately omitted for definition-only role limits.
        e.checks=[(key,val) for key,val in src.checks if not (name=="CFG_APPROVAL_LIMITS" and key=="WHO")]
        for col in e.cols:
            if col.sensitive or col.base_type in ("BLOB","RAW"): raise ValueError("Unsafe field "+name+"."+col.name)
            col.fk=col.fk or EXTRA_FK.get(name,{}).get(col.name)
            if col.fk:
                target=original[col.fk]
                ident="DEV_"+col.fk
                label=LABELS.get(col.fk,target.pk)
                lovs[ident]=f"select {label} d, {target.pk} r from {table_name(col.fk)}"+(" where status='ACTIVE'" if target.status_values and "ACTIVE" in target.status_values else "")+" order by 1"
                col.lov=ident; col.lov_sql=None
                if col.cascade_parent:
                    if col.cascade_parent not in fields: col.cascade_parent=None
                    elif col.cascade_parent=="country_code":
                        X.CASCADE_SQL[ident]=f"select {label} d,{target.pk} r from {table_name(col.fk)} where country_code=:"+"{parent} order by 1"
                    else: col.cascade_parent=None
            elif col.lov and col.lov not in ("COMPANY_TYPES","MONTHS","DATE_FORMATS"):
                col.lov=None
            col.on_delete=None # never cascade deletes in the development edition
        entities[n]=e
    # Only known lookup tables and purely static SQL from the original UI.
    for key in ("COMPANY_TYPES","MONTHS","DATE_FORMATS"):
        if key in X.LOV_SQL: lovs[key]=X.LOV_SQL[key]
    X.LOV_SQL.update(lovs)
    # Use real base tables, not Enterprise secure views/triggers.
    X.ddl.view_name=lambda e:e.table.lower()
    original_cond=A.cond_expr
    def owner_cond(expr):
        expr=re.sub(r"saas_authz\.page_perm_y\(:APP_PAGE_ID,\s*'[A-Z_]+'\)\s*=\s*'Y'",
                    "upper(:APP_USER) = '"+OWNER+"'",expr)
        return original_cond(expr)
    A.cond_expr=owner_cond
    for ident,q in sorted(lovs.items()):
        A.write(f"shared-components/lovs/{X.lov_ident(ident)}.apx", A.render(
          c("lov",X.lov_ident(ident),name=ident.replace("_"," ")).add(
            g("source",type="sqlQuery",sqlQuery=A.sql(q)),g("columnMapping",**{"return":"R","display":"D"}))))
    # All native CRUD button/report schemes are owner-only, not tenant-role claims.
    path=A.APP/"shared-components/authorizations.apx"
    extra=[]
    for ident in ("page-create","page-edit","page-manage","page-export"):
        extra.append(c("authorization",ident,name=ident,type="plSqlFunctionBody").add(
            g("settings",plsqlFunctionBody=A.plsql("return apex_authentication.is_authenticated and upper(:APP_USER) = '"+OWNER+"';")),
            g("error",errorMessage="Development owner access required."),
            g("advanced",evaluationType="perPageView")))
    path.write_text(path.read_text()+"\n"+A.render_all(extra))
    return entities

def pages(A,X,C,entities,banner):
    for n,e in entities.items():
        pid=page_id(n)
        if n<58 and n!=95:
            row=next(s for s in C.SCREENS if s[0]==n)
            title,desc=row[2],row[6]; sec=C.SEC[row[1]]
        else:
            title=e.plural; desc="Reference or related master maintained by the development edition."
            sec=C.SEC["ref"]
        if n==15: desc="Role definitions for future ERP design only; APEX account access is not granted by these rows."
        if n in (19,20,21,24): desc="Persistent workflow definitions. Approval execution is reserved for Enterprise."
        if n==33: desc="Persistent numbering setup. Transaction numbering allocation is not enabled."
        if n==36: desc="Stored template text only. No rendering or delivery is enabled."
        if n in READONLY:
            cols=X.report_columns(e,include_audit=False)
            for name,d in cols:
                if name==e.pk: d.pop("type",None)
            p=A.app_page(pid,title,"DEV-"+str(pid),title,"AUTHENTICATED",group="configuration",
                members=[banner(title,desc,"PERSISTENT REFERENCE",sec[3],sec[2]),
                  X.ir_region("report",title,10,"select "+", ".join(X.select_list(e,cols))+" from "+e.table.lower(),
                    cols,e.pk,export=False,page_id=pid)])
        else:
            p=X.list_page(pid,pid+1,e,title,desc,sec[2],sec[3],"DEV.MASTER",export=False,
                          note="Development records are persistent. Use synthetic data only; no commercial execution.")
        A.write_page(p)
        if n not in READONLY:
            A.write_page(X.form_page(pid+1,e,e.label,"DEV.MASTER",allow_delete=False))
    return len(entities)

def write_sql(ROOT,out,entities):
    """Ordered additive installer; no drops or modifications of existing objects."""
    lookup={name:entities[n] for n,(name,_) in SPECS.items()}
    ddls=[]
    for n,e in entities.items():
        defs=[]
        if not e.natural_pk: defs.append(e.pk+" number generated by default on null as identity")
        for col in e.cols:
            d=col.name+" "+col.type
            if col.default is not None: d+=" default"+(" on null" if col.req else "")+" "+col.default
            if col.req: d+=" not null"
            if col.values:
                vals=[v[0] if isinstance(v,tuple) else v for v in col.values]
                d+=" check ("+col.name+" in ("+",".join(quote(v) for v in vals)+"))"
            if col.check: d+=" check ("+col.check+")"
            defs.append(d)
        if e.status_values:
            defs.append("status varchar2(20 char) default on null "+quote(e.status_default)+" not null check (status in ("+",".join(quote(v) for v in e.status_values)+"))")
        defs.append("primary key ("+e.pk+")")
        for u in dict.fromkeys(e.uniques+e.global_uniques): defs.append("unique ("+",".join(u)+")")
        for key,val in e.checks: defs.append("check ("+val+")")
        ddls.append("create table "+e.table+" ("+", ".join(defs)+")")
    # All references added after tables exist, including self-references.
    for e in entities.values():
        for col in e.cols:
            if col.fk:
                target=lookup[col.fk]
                ddls.append("alter table "+e.table+" add foreign key ("+col.name+") references "+target.table+" ("+(col.fk_col or target.pk)+")")
    guard="""declare
  n number;
begin
  if sys_context('USERENV','CURRENT_SCHEMA') <> 'WKSP_LABAIK' then
    raise_application_error(-20001,'Wrong parsing schema. This build targets WKSP_LABAIK only.');
  end if;
  select count(*) into n from user_objects where object_name like 'AFD\\_%' escape '\\';
  if n<>0 then raise_application_error(-20002,'Existing AFD objects found. Stop; never overwrite or rerun.'); end if;
"""
    (out/"01_CREATE_DEVELOPMENT_TABLES.sql").write_text("-- Additive owner-only development edition; existing objects preserved.\n"+guard+
       "\n".join("  execute immediate "+quote(d)+";" for d in ddls)+"\nend;\n/\n")
    # Reference data reused from original checked-in source, without Enterprise install/session hooks.
    rows=[]
    seednames={SPECS[n][0].lower() for n in (6,7,8,11,12,100,101,102,103)}
    for name in ("100_platform_core.sql","300_reference_data.sql"):
        path=ROOT/"src/database/seed"/name
        for line in path.read_text().splitlines():
            m=re.match(r"^\s*insert into (\w+) \(([^)]+)\) values \((.*)\);\s*$",line,re.I)
            if not m or m[1].lower() not in seednames: continue
            tab,columns,values=m.groups()
            if columns.startswith("tenant_id, "):
                assert values.startswith("null, "),line[:100]
                columns=columns[len("tenant_id, "):]; values=values[len("null, "):]
            rows.append((tab.upper(),f"insert into {table_name(tab.upper())} ({columns}) values ({values});"))
    # Respect actual FKs (currency before country; country before subdivision/city/timezone).
    order={x:i for i,x in enumerate(("SAAS_MODULES","CFG_DOCUMENT_TYPES","CFG_CURRENCIES","CFG_COUNTRIES","CFG_SUBDIVISIONS","CFG_LANGUAGES","CFG_TIME_ZONES","CFG_CITIES","CFG_UNITS"))}
    rows.sort(key=lambda x:order[x[0]])
    counts={t:sum(a==t for a,_ in rows) for t in order}
    assert all(v>0 for v in counts.values()),counts
    # Every chunk is separately guarded and atomic. A failed or out-of-order chunk
    # cannot be followed by a later successful chunk on a partially seeded schema.
    seen={t:0 for t in order}; blocks=[]
    for i in range(0,len(rows),100):
        chunk=rows[i:i+100]
        guard=["declare n number;","begin",
          "  if sys_context('USERENV','CURRENT_SCHEMA') <> 'WKSP_LABAIK' then raise_application_error(-20001,'Wrong schema.'); end if;"]
        for t in order:
            guard.append(f"  select count(*) into n from {table_name(t)}; if n<>{seen[t]} then raise_application_error(-20002,'Seed order or prior failure: {t}'); end if;")
        guard.extend("  "+sql for _,sql in chunk)
        guard.extend(["  commit;","exception when others then rollback; raise;","end;","/"])
        blocks.append("\n".join(guard))
        for t,_ in chunk: seen[t]+=1
    (out/"02_LOAD_REFERENCE_DATA.sql").write_text("-- Run only after successful stage 01. Stop on any error; do not rerun.\n"+"\n".join(blocks)+"\n")
    (out/"03_VERIFY_DEVELOPMENT.sql").write_text("select object_name,object_type,status from user_objects where object_name like 'AFD\\_%' escape '\\' order by object_type,object_name;\n"+
       "\nunion all\n".join("select "+quote(e.table)+" table_name,count(*) row_count from "+e.table for e in entities.values())+";\n")
    return counts
