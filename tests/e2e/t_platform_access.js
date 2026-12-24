// Local-only platform route authorization smoke tests. Reuses Claude's QA login helper.
// Requires two synthetic accounts: a tenant owner and a separately provisioned super-admin.
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');
const { login, session, BASE, APP_URL, S } = require('./lib');
const platform = Array.from({length:21},(_,i)=>8000+i*10);
const local = value => {
  const u=new URL(value);
  return u.protocol==='http:' && ['localhost','127.0.0.1','[::1]'].includes(u.hostname);
};
(async()=>{
  if(!local(BASE)||!local(APP_URL))throw Error('Local QA endpoints only');
  const owner=process.env.AF_SCREEN_TEST_EMAIL||'demo.owner@example.com';
  const admin=process.env.AF_PLATFORM_TEST_EMAIL||'aferp.test.admin@example.com';
  if(!owner.endsWith('@example.com')||!admin.endsWith('@example.com')||owner===admin)throw Error('Separate synthetic identities required');
  const browser=await chromium.launch();
  const results=[];
  try {
    for(const account of [{email:owner,file:'devuser_pw',allowed:false},{email:admin,file:'platform_pw',allowed:true}]) {
      const ctx=await browser.newContext({viewport:{width:1440,height:900}});
      try {
        const page=await ctx.newPage();
        let errors=[];
        page.on('pageerror',e=>errors.push(e.name));
        const pw=fs.readFileSync(path.join(S,account.file),'utf8').trim();
        const {sessionId:sess}=await login(page,account.email,pw);
        for(const id of platform) {
          errors=[];
          let passed=false,reason='';
          try {
            const response=await page.goto(APP_URL+':'+id+':'+sess,{waitUntil:'networkidle',timeout:30000});
            const state=await page.evaluate(()=>{
              const visible=el=>el.getClientRects().length>0;
              const denied=[...document.querySelectorAll('.t-Alert--danger,.apex-page-error,.a-Notification--error,.t-Alert-body')]
                .some(el=>visible(el)&&/not authorized|access denied|not permitted|authorization|not have permission|access.*restricted/i.test(el.textContent));
              return {id:String(window.apex?.env?.APP_PAGE_ID||''),denied,
                report:[...document.querySelectorAll('.a-IRR-table,.af-kpis,.af-cfg-grid,.a-IRR-noDataMsg')].some(visible),
                emptyReport:[...document.querySelectorAll('.a-IRR-noDataMsg')].some(visible),
                fatal:[...document.querySelectorAll('.t-Alert--danger,.apex-page-error,.a-Notification--error')].some(visible)};
            });
            // Reject ambiguous redirects, generic crashes and error pages as evidence of denial.
            if(account.allowed)passed=!!response?.ok()&&state.id===String(id)&&state.report&&!state.fatal&&!errors.length;
            else passed=state.denied&&!state.report&&!errors.length;
            reason=passed?'':'Expected '+(account.allowed?'authorized report':'explicit denial without report content')+'; page='+state.id+'; http='+String(response?.status()||0)+'; report='+state.report+'; empty='+state.emptyReport+'; fatal='+state.fatal+'; denied='+state.denied+'; JS errors='+errors.length;
          }catch(e){reason='Navigation failed: '+e.name;}
          const role=account.allowed?'SUPER_ADMIN':'TENANT_OWNER';
          results.push({id,role,passed,reason});
          console.log((passed?'PASS ':'FAIL ')+role+' '+id+(reason?' | '+reason:''));
        }
      }finally{await ctx.close();}
    }
    const failures=results.filter(x=>!x.passed).length;
    const output=process.env.AF_PLATFORM_TEST_RESULT;
    if(output)fs.writeFileSync(output,JSON.stringify({scope:'direct URL read authorization smoke tests only',results},null,2)+'\n',{flag:'wx'});
    console.log('RESULT: '+(results.length-failures)+' passed, '+failures+' failed');
    process.exitCode=failures||results.length!==42?1:0;
  }finally{await browser.close();}
})().catch(e=>{console.error('Platform smoke run failed:',e.message);process.exitCode=1;});
