#!/usr/bin/env node
// Generates a fail-stop SQLcl candidate from existing sources; does not execute or certify Oracle.
import fs from 'node:fs';
import path from 'node:path';
function withoutTestHooks(name, source) {
  const cfg = {
    saas_captcha: ["issue_for_test", "verify_for_test"],
    saas_otp: ["issue_for_test", "verify_for_test"],
    saas_ctx: ["set_test_context", "clear_test_context"]
  };
  const names = cfg[name];
  if (!names) {
    if (/\b(?:issue_for_test|verify_for_test|set_test_context|clear_test_context)\b/i.test(source)) throw Error("Unexpected test API dependency: "+name);
    return source;
  }
  const bodyMarker = new RegExp("^create or replace package body "+name+"\\s+as\\s*$","im");
  const m=bodyMarker.exec(source);
  if(!m) throw Error("Package body marker not found: "+name);
  let spec=source.slice(0,m.index), body=source.slice(m.index);
  for(const n of names){
    const declaration=new RegExp("^  (?:function|procedure) "+n+"\\b[\\s\\S]*?;\\s*\\n","im");
    const impl=new RegExp("^  (?:function|procedure) "+n+"\\b[\\s\\S]*?^  end "+n+";\\s*\\n","im");
    if(!declaration.test(spec)||!impl.test(body)) throw Error("Test hook layout changed: "+name+"."+n);
    spec=spec.replace(declaration,"");
    body=body.replace(impl,"");
  }
  if(name==="saas_otp"){
    const helper=/^  procedure assert_not_web is[\s\S]*?^  end assert_not_web;\s*\n/im;
    if(!helper.test(body))throw Error("OTP test guard layout changed");
    body=body.replace(helper,"");
  }
  if(name==="saas_ctx"){
    const mode=/^  g_test_mode\s+boolean\s*:=\s*false;/im;
    if(!mode.test(body)||/g_test_mode\s*:=/i.test(body.replace(mode,"")))throw Error("Context test state unexpectedly writable");
    body=body.replace(mode,"  g_test_mode constant boolean := false;");
  }
  const out=spec+body;
  if(/\b(?:issue_for_test|verify_for_test|set_test_context|clear_test_context)\b/i.test(out))throw Error("Residual test API: "+name);
  return out;
}
function splitPackage(name, sql) {
  const re=new RegExp("^create or replace package body "+name+"\\s+as\\s*$","im");
  const m=re.exec(sql);
  if(!m||!/^create or replace package\s+/i.test(sql.trim()))throw Error("Unexpected package layout "+name);
  const spec=sql.slice(0,m.index),body=sql.slice(m.index);
  if(!/\/\s*$/.test(spec)||!/\/\s*$/.test(body))throw Error("Missing SQLcl terminator "+name);
  return [spec,body];
}
function installerGuard(schema){
  if(!/^[A-Z][A-Z0-9_]{0,29}$/.test(schema)||!/^(?:WKSP_)?AFERP(?:_|$)/.test(schema))throw Error("Use an explicitly provisioned AFERP, WKSP_AFERP or suffixed dedicated schema.");
  return `whenever sqlerror exit sql.sqlcode rollback
set define off
set serveroutput on size unlimited
declare
  l_count number;
begin
  if sys_context('USERENV','SESSION_USER') <> '${schema}' or
     sys_context('USERENV','CURRENT_SCHEMA') <> '${schema}' then
    raise_application_error(-20991, 'Wrong target schema; installation refused.');
  end if;
  select count(*) into l_count from user_objects;
  if l_count <> 0 then
    raise_application_error(-20992, 'Target is not empty; use a fresh isolated schema.');
  end if;
end;
/
`;
}
const argv=process.argv.slice(2);
const opt=n=>{const i=argv.indexOf(n);return i>=0?argv[i+1]:undefined;};
const schema=opt('--schema'), output=opt('--output'), mode=opt('--mode');
if(!schema||!output||!['qa','hardened'].includes(mode))throw Error('Usage: node scripts/build_phase01_sql.mjs --schema AFERP_QA --mode qa|hardened --output NEW_DIRECTORY [--root REPO]');
const root=path.resolve(opt('--root')||'.');
const out=path.resolve(output);
const guard=installerGuard(schema);
if(fs.existsSync(out))throw Error('Output already exists; use a new directory.');
const read=p=>fs.readFileSync(path.join(root,p),'utf8');
const db='src/database/';
const files=fs.readdirSync(path.join(root,db,'packages')).filter(n=>/^saas_\w+\.sql$/.test(n)).sort();
if(files.length<24)throw Error('Missing package source files.');
const parts=files.map(f=>{
  const name=f.slice(0,-4), source=read(db+'packages/'+f);
  return splitPackage(name,mode==='hardened'?withoutTestHooks(name,source):source);
});
const verify=`begin
  for r in (select object_name, object_type from user_objects where status <> 'VALID') loop
    dbms_output.put_line('INVALID ' || r.object_type || ' ' || r.object_name);
  end loop;
  for r in (select name, type, line, text from user_errors where attribute = 'ERROR' order by name, sequence) loop
    dbms_output.put_line(r.name || ' ' || r.type || ' ' || r.line || ': ' || r.text);
  end loop;
  declare l_count number; begin
    select count(*) into l_count from user_objects where status <> 'VALID';
    if l_count > 0 then raise_application_error(-20993, 'Invalid objects found. Installation stopped.'); end if;
  end;
end;
/
`;
const install=[
  '-- UNVALIDATED PHASE 01 SQLcl candidate; do not use on existing ERP or production.',
  guard,
  read(db+'generated/010_tables.sql'),read(db+'generated/020_constraints.sql'),
  ...parts.map(p=>p[0]),
  read(db+'generated/030_views.sql'),read(db+'install/050_extra_ddl.sql'),
  ...parts.map(p=>p[1]),read(db+'generated/040_triggers.sql'),
  'begin dbms_utility.compile_schema(schema => user, compile_all => false); end;\n/',
  verify,
  'begin saas_ctx.begin_system; saas_crypto.ensure_secrets; saas_ctx.end_system; commit; exception when others then saas_ctx.end_system; rollback; raise; end;\n/'
].join('\n\n')+'\n';
const seedFiles=['300_reference_data.sql','100_platform_core.sql','110_security_model.sql','200_subscription.sql','210_email_templates.sql','220_help_content.sql','400_page_registry.sql'];
const seedGuard=`whenever sqlerror exit sql.sqlcode rollback
set define off
set serveroutput on size unlimited
begin
  if sys_context('USERENV','SESSION_USER') <> '${schema}' or sys_context('USERENV','CURRENT_SCHEMA') <> '${schema}' then
    raise_application_error(-20991, 'Wrong schema');
  end if;
end;
/
`;
const seed=seedGuard+seedFiles.map(f=>read(db+'seed/'+f)).join('\n\n')+'\n';
const checks=`declare l_n number;
begin
  if saas_util.setting('DESTRUCTIVE_JOBS_ENABLED','MISSING') <> 'N'
     or saas_util.setting('LIVE_PAYMENTS_ENABLED','MISSING') <> 'N'
     or saas_util.setting('AI_PAID_USAGE_ENABLED','MISSING') <> 'N'
     or saas_util.setting('EMAIL_PROVIDER','MISSING') <> 'LOG_ONLY' then
    raise_application_error(-20994, 'Unsafe QA configuration');
  end if;
  if saas_util.setting('ENVIRONMENT_TYPE','MISSING') not in ('DEV','TEST') then
    raise_application_error(-20994, 'Only DEV or TEST is permitted');
  end if;
  select count(*) into l_n from user_scheduler_jobs where enabled = 'TRUE' and job_name like 'AFERP%';
  if l_n <> 0 then raise_application_error(-20994, 'QA scheduler jobs must not be enabled'); end if;
  select count(*) into l_n from saas_scheduled_tasks where is_destructive='Y' and status <> 'DISABLED';
  if l_n <> 0 then raise_application_error(-20994, 'Destructive task metadata must remain disabled'); end if;
  select count(*) into l_n from saas_page_registry where page_id between 1010 and 1570 and mod(page_id,10)=0;
  if l_n <> 57 then raise_application_error(-20995, 'Missing configuration registry entries'); end if;
  select count(*) into l_n from saas_page_registry where page_id between 8000 and 8200 and mod(page_id,10)=0;
  if l_n <> 21 then raise_application_error(-20995, 'Regenerate platform pages and registry before install'); end if;
end;
/
`;
const registry=read(db+'seed/400_page_registry.sql');
for(let i=8000;i<=8200;i+=10)if(!new RegExp('select '+i+' page_id\\b').test(registry))throw Error('Missing generated registry ID '+i+'; regenerate application first.');
fs.mkdirSync(out,{recursive:true});
const write=(n,v)=>fs.writeFileSync(path.join(out,n),v,'utf8');
write('01_INSTALL_DATABASE.sql',install);
write('02_SEED_DATA.sql',seed);
write('03_VERIFY_INSTALLATION.sql',seedGuard+verify+checks);
write('INSTALL_SQLCL.sql','whenever sqlerror exit sql.sqlcode rollback\n@@01_INSTALL_DATABASE.sql\n@@02_SEED_DATA.sql\n@@03_VERIFY_INSTALLATION.sql\n');
if(mode==='qa')write('04_RUNTIME_TESTS_DEV_ONLY.sql',read(db+'tests/runtime_tests.sql'));
write('MANIFEST.json',JSON.stringify({status:'UNVALIDATED_QA_SQLCL_CANDIDATE',schema,mode,packages:files.length,production_ready:false,notes:['Fresh dedicated schema only. Oracle DDL auto-commits; dispose of a failed QA schema.','Do not run these SQLcl drivers via browser SQL Workshop; fail-stop semantics required.','No live SMTP, paid AI, payments or scheduler activation.','Hardened mode excludes known test APIs and runtime harness; this is not security certification.']},null,2)+'\n');
console.log('Candidate files created; Oracle execution and verification still required.');
