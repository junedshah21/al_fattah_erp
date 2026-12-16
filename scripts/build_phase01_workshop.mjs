#!/usr/bin/env node
// Source-derived, staged SQL Workshop candidate. Run each file separately, in order,
// only in the exact fresh dedicated schema named in the hardened manifest.
import fs from 'node:fs';
import path from 'node:path';
const argv=process.argv.slice(2);
const arg=n=>argv[argv.indexOf(n)+1];
if(!argv.includes('--input')||!argv.includes('--output'))throw Error('Use --input HARDENED_SQL_DIR --output NEW_DIRECTORY');
const input=path.resolve(arg('--input')),output=path.resolve(arg('--output'));
const read=n=>fs.readFileSync(path.join(input,n),'utf8');
const manifest=JSON.parse(read('MANIFEST.json'));
const schema=manifest.schema;
if(manifest.mode!=='hardened'||!/^(?:WKSP_)?AFERP(?:_[A-Z0-9_]+)?$/.test(schema)||schema.length>30)throw Error('Hardened, dedicated AFERP schema required');
if(fs.existsSync(output))throw Error('Output directory must not exist');
function statements(sql){
  const out=[];let buf=[],pl=false;
  for(const line of sql.split(/\r?\n/)){
    const t=line.trim();
    if(!buf.length){
      if(!t||t.startsWith('--')||/^(whenever sqlerror exit sql\.sqlcode rollback|set define off|set serveroutput on size unlimited)$/i.test(t))continue;
      if(!/^(create |alter |comment |begin\b|declare\b|commit;)/i.test(t))throw Error('Unsupported statement boundary: '+t.slice(0,80));
      pl=/^(begin\b|declare\b|create or replace (?:package|trigger|procedure|function)\b)/i.test(t);
    }
    if(pl&&t==='/'){out.push(buf.join('\n').trim());buf=[];continue;}
    buf.push(line);
    if(!pl&&t.endsWith(';')){out.push(buf.join('\n').trim().slice(0,-1));buf=[];}
  }
  if(buf.length)throw Error('Unterminated source statement');
  return out;
}
const install=statements(read('01_INSTALL_DATABASE.sql'));
const seed=statements(read('02_SEED_DATA.sql'));
const verify=statements(read('03_VERIFY_INSTALLATION.sql'));
if(!install[0]?.includes('Target is not empty')||!seed[0]?.includes('Wrong schema')||!verify[0]?.includes('Wrong schema'))throw Error('Unexpected SQLcl guard layout');
install.shift();seed.shift();verify.shift();
if(!/^create table saas_install_info \(/i.test(install[0]))throw Error('First table must be installation marker');
const bytes=s=>Buffer.byteLength(s,'utf8');
function chunks(arr,budget=70000){
  const out=[];let curr=[],size=0;
  for(const s of arr){
    if(bytes(s)>budget)throw Error('Individual source statement too large for staged candidate');
    if(curr.length&&size+bytes(s)>budget){out.push(curr);curr=[];size=0;}
    curr.push(s);size+=bytes(s);
  }
  if(curr.length)out.push(curr);
  return out;
}
const stages=chunks(install).map(a=>({name:'database',sql:a}));
const startSeed='begin saas_ctx.begin_system; saas_audit.suppress_for_install(true); end;';
const endSeed='begin saas_audit.suppress_for_install(false); saas_ctx.end_system; end;';
let current=null;
for(const stmt of seed){
  if(stmt===startSeed){if(current)throw Error('Nested seed component');current=[];}
  else if(stmt.toLowerCase()==='commit'){
    if(!current||!current.length||!current.at(-1).includes('saas_util.mark_installed'))throw Error('Unexpected seed component end');
    const name=current.at(-1).match(/saas_util\.mark_installed\('([^']+)'/)?.[1];
    if(!name)throw Error('Missing seed component name');
    const parts=chunks(current);
    for(let i=0;i<parts.length;i++)stages.push({name:name.toLowerCase(),sql:[startSeed,...parts[i],...(i===parts.length-1?[]:[endSeed])]});
    current=null;
  }else if(current)current.push(stmt);
  else if(stmt.startsWith('begin')&&stmt.includes('merge into saas_page_registry')&&stmt.includes('saas_ctx.end_system;')&&stmt.includes('commit;')){
    if(bytes(stmt)>250000)throw Error('Page registry statement exceeds size guard');
    stages.push({name:'page_registry',sql:[stmt]});
  }else throw Error('Unexpected seed statement outside component');
}
if(current)throw Error('Unterminated seed component');
stages.push({name:'verify',sql:verify});
const first=stages[0].sql.shift();
const q=s=>"'"+s.replace(/'/g,"''")+"'";
function clob(s){
  const arr=Array.from(s),segments=[];
  for(let i=0;i<arr.length;i+=650)segments.push('to_clob('+q(arr.slice(i,i+650).join(''))+')');
  return segments.join('\n      || ');
}
function execute(s,index){
  return '  run_stmt('+clob(s)+', '+index+');\n';
}
const marker=i=>'WORKSHOP_STAGE_'+String(i).padStart(3,'0');
fs.mkdirSync(output,{recursive:true});
const files=[];
for(let j=0;j<stages.length;j++){
  const index=j+1,stage=stages[j],code=marker(index),prev=marker(index-1);
  let sql='-- AL FATTAH ERP Phase 01 | staged browser SQL Workshop QA candidate\n-- Exact schema: '+schema+' | Stage '+index+' of '+stages.length+'\n-- Run this single block only. Stop on any error; never resume a STARTED stage.\n';
  sql+="declare\n  l_count number;\n  l_step number := 0;\n  procedure run_stmt(p_sql clob,p_step number) is\n  begin\n    l_step:=p_step;\n    execute immediate p_sql;\n  exception when others then\n    -- Some forward-referencing package bodies compile later. Final verification rejects invalid objects.\n    if sqlcode=-24344 and regexp_like(dbms_lob.substr(p_sql,120,1),'^create or replace (force view|package|trigger)','i') then\n      null;\n    else raise;\n    end if;\n  end;\nbegin\n";
  sql+="  if sys_context('USERENV','CURRENT_USER') <> "+q(schema)+" or sys_context('USERENV','CURRENT_SCHEMA') <> "+q(schema)+" then raise_application_error(-20991,'Wrong dedicated schema.'); end if;\n";
  if(index===1){
    sql+="  select count(*) into l_count from user_objects;\n  if l_count<>0 then raise_application_error(-20992,'Target is not empty.'); end if;\n"+execute(first,0);
  }else{
    sql+="  execute immediate 'select count(*) from saas_install_info where component_code=:1 and component_version=''DONE''' into l_count using "+q(prev)+";\n  if l_count<>1 then raise_application_error(-20992,'Prior stage not complete.'); end if;\n";
    sql+="  execute immediate 'select count(*) from saas_install_info where component_code=:1' into l_count using "+q(code)+";\n  if l_count<>0 then raise_application_error(-20992,'Stage already started or completed.'); end if;\n";
  }
  sql+="  execute immediate 'insert into saas_install_info(component_code,component_version) values(:1,''STARTED'')' using "+q(code)+";\n  commit;\n";
  stage.sql.forEach((s,i)=>sql+=execute(s,i+1));
  sql+="  execute immediate 'update saas_install_info set component_version=''DONE'' where component_code=:1' using "+q(code)+";\n  commit;\n  dbms_output.put_line('PASS "+code+"');\nexception when others then\n  rollback;\n  dbms_output.put_line('FAILED "+code+" statement '||l_step||': '||sqlerrm);\n  raise;\nend;\n/\n";
  const filename=String(index).padStart(3,'0')+'_'+stage.name+'.sql';
  fs.writeFileSync(path.join(output,filename),sql,'utf8');files.push({file:filename,statements:stage.sql.length+(index===1?1:0),bytes:bytes(sql)});
}
fs.writeFileSync(path.join(output,'WORKSHOP_MANIFEST.json'),JSON.stringify({schema,mode:'hardened',status:'BROWSER_WORKSHOP_CANDIDATE_NOT_RUNTIME_VERIFIED',files},null,2)+'\n');
console.log('Generated '+files.length+' guarded staged SQL Workshop scripts; runtime acceptance required.');
