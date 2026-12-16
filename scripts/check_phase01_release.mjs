#!/usr/bin/env node
// Offline structural preflight only. Does not prove Oracle compilation, runtime security, email delivery, or ZIP validity.
import fs from "node:fs";
import path from "node:path";
function checkPhase01(paths, readText) {
  const files = new Set(paths);
  const pages = [...files].filter(p=>/^apex\/aferp-configuration\/pages\/p\d{5}-.+\.apx$/.test(p));
  const ids = new Set(pages.map(p=>Number(p.match(/\/p(\d{5})-/)[1])));
  const missing = [], review = [];
  const cfg = Array.from({length:57},(_,i)=>1010+i*10);
  const absent = cfg.filter(id=>!ids.has(id));
  if(absent.length) missing.push("Missing configuration entry pages: "+absent.join(", "));
  const core = [0,1,1000,9100,9101,9102,9103,9104,9105,9110,9111,9112,9113,9130,9200,9210,9300,9900,9999];
  const absentCore = core.filter(id=>!ids.has(id));
  if(absentCore.length) missing.push("Missing core/authentication pages: "+absentCore.join(", "));
  const platform = [...ids].filter(id=>id>=8000&&id<9000).sort((a,b)=>a-b);
  if(!ids.has(8000)||platform.length<21) missing.push("Platform administration: dashboard 8000 and at least 21 distinct platform-range pages required for the agreed dashboard + 20 screen scope; found "+platform.length+". Verify actual functional screen mapping separately.");
  const required = ["AL_FATTAH_ERP_CONFIGURATION_V1_APEXLANG.zip","01_INSTALL_DATABASE.sql","02_MASTER_DATA.sql","03_SUBSCRIPTION_SEED.sql","04_ENVIRONMENT_CONFIGURATION.sql","05_ADMIN_INITIALIZATION.sql","06_VERIFY_INSTALLATION.sql","07_RUNTIME_TESTS.sql"];
  const artifacts = required.filter(n=>[...files].some(p=>p.split("/").pop()===n));
  const missingArtifacts=required.filter(n=>!artifacts.includes(n));
  if(missingArtifacts.length) missing.push("Missing named installation artifacts: "+missingArtifacts.join(", "));
  const hookSpecs = [["src/database/packages/saas_captcha.sql",/\b(?:issue_for_test|verify_for_test)\b/i],["src/database/packages/saas_otp.sql",/\b(?:issue_for_test|verify_for_test)\b/i],["src/database/packages/saas_ctx.sql",/\b(?:set_test_context|clear_test_context)\b/i]];
  for(const [p,re] of hookSpecs){
    if(!files.has(p)){missing.push("Missing security package source: "+p);continue;}
    const source=readText(p);
    const spec=source.split(/create\s+or\s+replace\s+package\s+body/i)[0];
    if(re.test(spec)) review.push("Test-only callable API in package specification: "+p+". Production installer must omit these APIs or demonstrate a separately reviewed, enforced isolation boundary; web-context checks alone are not release evidence.");
  }
  return {page_files:pages.length,unique_page_ids:ids.size,config_entry_pages:57-absent.length,platform_range_pages:platform.length,required_artifacts_present:artifacts.length,missing,review,ready_for_manual_review:missing.length===0&&review.length===0};
}
function selfTest() {
 const page=id=>`apex/aferp-configuration/pages/p${String(id).padStart(5,"0")}-fixture.apx`;
 const hooks=["src/database/packages/saas_captcha.sql","src/database/packages/saas_otp.sql","src/database/packages/saas_ctx.sql"];
 const artifacts=["AL_FATTAH_ERP_CONFIGURATION_V1_APEXLANG.zip","01_INSTALL_DATABASE.sql","02_MASTER_DATA.sql","03_SUBSCRIPTION_SEED.sql","04_ENVIRONMENT_CONFIGURATION.sql","05_ADMIN_INITIALIZATION.sql","06_VERIFY_INSTALLATION.sql","07_RUNTIME_TESTS.sql"].map(n=>"release/"+n);
 const pages=[0,1,1000,9100,9101,9102,9103,9104,9105,9110,9111,9112,9113,9130,9200,9210,9300,9900,9999,...Array.from({length:57},(_,i)=>1010+i*10),...Array.from({length:21},(_,i)=>8000+i)].map(page);
 const all=[...pages,...hooks,...artifacts];
 const assert=(ok,msg)=>{if(!ok)throw Error(msg)};
 assert(checkPhase01(all,()=>"create or replace package sample as end;").ready_for_manual_review,"complete fixture");
 assert(!checkPhase01(all.filter(p=>p!==page(1570)),()=> "").ready_for_manual_review,"missing configuration page");
 assert(!checkPhase01(all.filter(p=>p!==page(8000)),()=> "").ready_for_manual_review,"missing platform dashboard");
 assert(!checkPhase01(all.filter(p=>p!==artifacts[0]),()=> "").ready_for_manual_review,"missing ZIP");
 assert(!checkPhase01(all,()=>"create or replace package x as function issue_for_test return number;").ready_for_manual_review,"test API exposure");
 assert(checkPhase01(all,()=>"create or replace package x as end; create or replace package body x as function issue_for_test return number is begin return 1; end; end;").ready_for_manual_review,"private body not public spec");
 return 6;
}
if(process.argv.includes("--self-test")) {
  console.log("Passed "+selfTest()+" synthetic checks");
} else {
  const root=path.resolve(process.argv[2]||".");
  const walk=(dir)=>fs.readdirSync(dir,{withFileTypes:true}).flatMap(e=>{
    const p=path.join(dir,e.name);
    if(e.isSymbolicLink() || [".git","node_modules",".venv","__pycache__"].includes(e.name)) return [];
    return e.isDirectory()?walk(p):e.isFile()?[path.relative(root,p).split(path.sep).join("/")]:[];
  });
  const result=checkPhase01(walk(root),p=>fs.readFileSync(path.join(root,p),"utf8"));
  console.log(JSON.stringify(result,null,2));
  process.exitCode=result.ready_for_manual_review?0:1;
}
