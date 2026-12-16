// Generated form-opening and read-only controls smoke acceptance. No DML.
// All 32 generic CRUD entries, 3 secondary lists, 2 read-only reference detail dialogs.
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');
const { login, BASE, APP_URL, S } = require('./lib');
const cases = [
  {
    "page": 1020,
    "form": 1021,
    "kind": "crud"
  },
  {
    "page": 1030,
    "form": 1031,
    "kind": "crud"
  },
  {
    "page": 1040,
    "form": 1041,
    "kind": "crud"
  },
  {
    "page": 1050,
    "form": 1051,
    "kind": "crud"
  },
  {
    "page": 1060,
    "form": 1061,
    "kind": "readonly"
  },
  {
    "page": 1070,
    "form": 1071,
    "kind": "crud"
  },
  {
    "page": 1080,
    "form": 1081,
    "kind": "crud"
  },
  {
    "page": 1090,
    "form": 1091,
    "kind": "crud"
  },
  {
    "page": 1095,
    "form": 1096,
    "kind": "crud"
  },
  {
    "page": 1100,
    "form": 1101,
    "kind": "crud"
  },
  {
    "page": 1110,
    "form": 1111,
    "kind": "readonly"
  },
  {
    "page": 1120,
    "form": 1121,
    "kind": "crud"
  },
  {
    "page": 1150,
    "form": 1151,
    "kind": "crud"
  },
  {
    "page": 1155,
    "form": 1156,
    "kind": "crud"
  },
  {
    "page": 1160,
    "form": 1161,
    "kind": "crud"
  },
  {
    "page": 1165,
    "form": 1166,
    "kind": "crud"
  },
  {
    "page": 1170,
    "form": 1171,
    "kind": "crud"
  },
  {
    "page": 1190,
    "form": 1191,
    "kind": "crud"
  },
  {
    "page": 1200,
    "form": 1201,
    "kind": "crud"
  },
  {
    "page": 1210,
    "form": 1211,
    "kind": "crud"
  },
  {
    "page": 1220,
    "form": 1221,
    "kind": "crud"
  },
  {
    "page": 1230,
    "form": 1231,
    "kind": "crud"
  },
  {
    "page": 1240,
    "form": 1241,
    "kind": "crud"
  },
  {
    "page": 1250,
    "form": 1251,
    "kind": "crud"
  },
  {
    "page": 1260,
    "form": 1261,
    "kind": "crud"
  },
  {
    "page": 1270,
    "form": 1271,
    "kind": "crud"
  },
  {
    "page": 1280,
    "form": 1281,
    "kind": "crud"
  },
  {
    "page": 1290,
    "form": 1291,
    "kind": "crud"
  },
  {
    "page": 1300,
    "form": 1301,
    "kind": "crud"
  },
  {
    "page": 1320,
    "form": 1321,
    "kind": "crud"
  },
  {
    "page": 1330,
    "form": 1331,
    "kind": "crud"
  },
  {
    "page": 1340,
    "form": 1341,
    "kind": "crud"
  },
  {
    "page": 1350,
    "form": 1351,
    "kind": "crud"
  },
  {
    "page": 1360,
    "form": 1361,
    "kind": "crud"
  },
  {
    "page": 1380,
    "form": 1381,
    "kind": "crud"
  },
  {
    "page": 1400,
    "form": 1401,
    "kind": "crud"
  },
  {
    "page": 1560,
    "form": 1561,
    "kind": "crud"
  }
];
const local = value => {
  const u=new URL(value);
  return u.protocol==='http:' && ['localhost','127.0.0.1','[::1]'].includes(u.hostname);
};
async function modal(page, id) {
  for(let i=0;i<60;i++) {
    for(const frame of page.frames()) {
      if(frame===page.mainFrame()) continue;
      try {
        if(await frame.evaluate(pid=>String(window.apex?.env?.APP_PAGE_ID)===String(pid),id)) {
          await frame.waitForLoadState('domcontentloaded');
          return frame;
        }
      } catch (_) { /* frame may be navigating */ }
    }
    await page.waitForTimeout(250);
  }
  throw Error('Expected modal did not open');
}
(async()=>{
  if(!local(BASE)||!local(APP_URL))throw Error('Only isolated QA endpoints allowed');
  const email=process.env.AF_SCREEN_TEST_EMAIL||'demo.owner@example.com';
  if(!email.endsWith('@example.com'))throw Error('Synthetic owner required');
  const password=fs.readFileSync(path.join(S,'devuser_pw'),'utf8').trim();
  const browser=await chromium.launch();
  const results=[];
  const visualDir=process.env.AF_VISUAL_DIR;
  if(visualDir)fs.mkdirSync(visualDir,{recursive:true});
  try {
    const ctx=await browser.newContext({viewport:{width:1440,height:900}});
    const page=await ctx.newPage();
    const {sessionId}=await login(page,email,password);
    let errors=[];
    page.on('pageerror',e=>errors.push(e.name));
    for(const c of cases) {
      let reasons=[];
      let layoutChecks=[];
      errors=[];
      try {
        const res=await page.goto(APP_URL+':'+c.page+':'+sessionId,{waitUntil:'networkidle',timeout:30000});
        if(!res?.ok())throw Error('List navigation failed');
        const listId=await page.evaluate(()=>String(window.apex?.env?.APP_PAGE_ID||''));
        if(listId!==String(c.page))throw Error('Expected list did not render');
        if(c.kind==='readonly') {
          if(await page.getByRole('button',{name:'Create',exact:true}).count())reasons.push('Read-only list exposes create');
          await page.locator('.a-IRR-table td.a-IRR-linkCol a').first().click({timeout:10000});
        } else {
          await page.getByRole('button',{name:'Create',exact:true}).click({timeout:10000});
        }
        const frame=await modal(page,c.form);
        const state=await frame.evaluate(()=>{
          const visible=e=>e.getClientRects().length>0;
          const fatal=[...document.querySelectorAll('.t-Alert--danger,.apex-page-error,.a-Notification--error')].some(visible);
          const controls=[...document.querySelectorAll('button,input[type=submit]')].filter(visible).map(e=>(e.innerText||e.value||'').trim());
          const fields=[...document.querySelectorAll('input:not([type=hidden]),select,textarea')].filter(e=>visible(e)&&!e.disabled&&!e.readOnly).length;
          return {fatal,controls,fields};
        });
        if(state.fatal)reasons.push('Visible modal error');
        if(c.kind==='readonly') {
          if(state.controls.some(x=>['Create','Save changes','Delete'].includes(x)))reasons.push('Read-only modal exposes write controls');
        } else {
          if(!state.controls.includes('Create'))reasons.push('Missing create action');
          if(state.fields===0)reasons.push('No editable visible fields');
        }
        if(c.form===1156){
          const role=frame.locator('#P1156_ROLE_ID');
          const perm=frame.locator('#P1156_PERMISSION_CODE');
          if(await role.count()!==1||await perm.count()!==1)reasons.push('Missing role or permission LOV');
          else{
            const state=await frame.evaluate(()=>{
              const r=document.querySelector('#P1156_ROLE_ID'),p=document.querySelector('#P1156_PERMISSION_CODE');
              return {role:r.tagName,permission:p.tagName,roleChoices:[...r.options||[]].filter(o=>o.value).length,
                permissionChoices:[...p.options||[]].filter(o=>o.value).length};
            });
            if(state.role!=='SELECT'||state.permission!=='SELECT'||!state.roleChoices||!state.permissionChoices)
              reasons.push('Role permission controls must be populated native select lists');
          }
        }
        // Test every actual form dialog at desktop and mobile widths before closing it.
        for(const vp of [{name:'desktop',width:1440,height:900},{name:'mobile',width:390,height:844}]){
          await page.setViewportSize({width:vp.width,height:vp.height});
          await frame.evaluate(()=>new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve))));
          const layout=await frame.evaluate(()=>{
            const root=document.documentElement;
            const visible=e=>e.getClientRects().length>0;
            const fields=[...document.querySelectorAll('input:not([type=hidden]):not([type=button]):not([type=submit]),select,textarea')].filter(e=>visible(e)&&!e.disabled&&!e.readOnly);
            const unnamed=fields.filter(e=>!(e.labels?.length||e.getAttribute('aria-label')||e.getAttribute('aria-labelledby')||e.getAttribute('title'))).length;
            return {overflow:root.scrollWidth-root.clientWidth,fields:fields.length,unnamed};
          });
          layoutChecks.push({viewport:vp.name,...layout});
          if(layout.overflow>8)reasons.push(vp.name+' modal horizontal overflow: '+layout.overflow+'px');
          if(layout.unnamed)reasons.push(vp.name+' visible editable fields missing accessible names: '+layout.unnamed);
          if(visualDir){
            await page.screenshot({path:path.join(visualDir,c.form+'-modal-'+vp.name+'.png'),animations:'disabled',mask:[frame.locator('input[type=password]'),frame.locator('input[type=hidden]'),page.locator('input[type=password]'),page.locator('input[type=hidden]')]});
          }
        }
        await page.setViewportSize({width:1440,height:900});
        if(errors.length)reasons.push('JavaScript exception');
        await frame.getByRole('button',{name:'Cancel',exact:true}).click({timeout:10000});
        for(let i=0;i<40&&!frame.isDetached();i++)await page.waitForTimeout(250);
        if(!frame.isDetached())reasons.push('Cancel did not close modal');
      } catch(e) {reasons.push('List/form navigation or readiness failure: '+e.name);}
      await page.setViewportSize({width:1440,height:900});
      if(layoutChecks.length!==2)reasons.push('Incomplete desktop/mobile modal layout checks');
      results.push({...c,pass:!reasons.length,reasons,layoutChecks});
      console.log((reasons.length?'FAIL ':'PASS ')+c.page+' / '+c.form+' '+c.kind+(reasons.length?' | '+reasons.join('; '):''));
    }
    const failed=results.filter(r=>!r.pass).length;
    const output=process.env.AF_FORM_TEST_RESULT;
    if(output)fs.writeFileSync(output,JSON.stringify({scope:'modal opening, controls, accessibility naming, desktop/mobile layouts, screenshots and cancel; no CRUD writes',results},null,2)+'\n',{flag:'wx'});
    console.log('RESULT: '+(results.length-failed)+' passed, '+failed+' failed; '+results.length+' generated form checks');
    process.exitCode=failed||results.length!==37?1:0;
  } finally {await browser.close();}
})().catch(e=>{console.error('Form smoke run failed:',e.message);process.exitCode=1;});
