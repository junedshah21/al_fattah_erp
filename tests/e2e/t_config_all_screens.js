// Phase 01 screen-level browser smoke check. Reuses existing login and CAPTCHA harness.
// Isolated local QA only. No mutations, production login, emails or exports.
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');
const { login, session, BASE, APP_URL, S } = require('./lib');
// Expected entry page headings from apex_pages_config.py SCREENS; deliberate catalogue changes must update this contract.
const expectedTitles = new Map([
  [
    1010,
    "Organization Profile"
  ],
  [
    1020,
    "Legal Entities / Companies"
  ],
  [
    1030,
    "Branches & Locations"
  ],
  [
    1040,
    "Departments"
  ],
  [
    1050,
    "Business Units"
  ],
  [
    1060,
    "Countries"
  ],
  [
    1070,
    "States & Provinces"
  ],
  [
    1080,
    "Cities"
  ],
  [
    1090,
    "Regions & Zones"
  ],
  [
    1100,
    "Currencies"
  ],
  [
    1110,
    "Languages"
  ],
  [
    1120,
    "Units of Measurement"
  ],
  [
    1130,
    "User Management"
  ],
  [
    1140,
    "User Invitations"
  ],
  [
    1150,
    "Roles & Permissions"
  ],
  [
    1160,
    "Company & Branch Access"
  ],
  [
    1170,
    "Access Policies"
  ],
  [
    1180,
    "Security Settings"
  ],
  [
    1190,
    "Approval Workflows"
  ],
  [
    1200,
    "Approval Levels"
  ],
  [
    1210,
    "Approval Limits"
  ],
  [
    1220,
    "Approver Assignments"
  ],
  [
    1230,
    "Delegation Management"
  ],
  [
    1240,
    "Financial Approval Rules"
  ],
  [
    1250,
    "Financial Years"
  ],
  [
    1260,
    "Accounting Periods"
  ],
  [
    1270,
    "Tax Configuration"
  ],
  [
    1280,
    "Exchange Rates"
  ],
  [
    1290,
    "Banks & Financial Institutions"
  ],
  [
    1300,
    "Company Bank Accounts"
  ],
  [
    1310,
    "General Settings"
  ],
  [
    1320,
    "Module Settings"
  ],
  [
    1330,
    "Document Numbering"
  ],
  [
    1340,
    "Regional Preferences"
  ],
  [
    1350,
    "Notification Settings"
  ],
  [
    1360,
    "Document Templates"
  ],
  [
    1370,
    "API Management"
  ],
  [
    1380,
    "Integration Settings"
  ],
  [
    1390,
    "Email Configuration"
  ],
  [
    1400,
    "Webhooks"
  ],
  [
    1410,
    "Scheduled Tasks"
  ],
  [
    1420,
    "Activity Logs"
  ],
  [
    1430,
    "Login History"
  ],
  [
    1440,
    "Audit Trail"
  ],
  [
    1450,
    "User Access Reports"
  ],
  [
    1460,
    "System Error Logs"
  ],
  [
    1470,
    "Performance Monitoring"
  ],
  [
    1480,
    "Current Subscription"
  ],
  [
    1490,
    "Available Plans"
  ],
  [
    1500,
    "Usage & Limits"
  ],
  [
    1510,
    "Billing History"
  ],
  [
    1520,
    "Payment Methods"
  ],
  [
    1530,
    "Getting Started"
  ],
  [
    1540,
    "Tutorial Videos"
  ],
  [
    1550,
    "Knowledge Base"
  ],
  [
    1560,
    "AI Assistant Settings"
  ],
  [
    1570,
    "Support Requests"
  ]
]);
const screens = [...expectedTitles.keys()];
const local = value => {
  const u = new URL(value);
  return u.protocol === 'http:' && ['localhost','127.0.0.1','[::1]'].includes(u.hostname);
};
(async () => {
  if (!local(BASE) || !local(APP_URL)) throw Error('Only local isolated QA endpoints are permitted');
  const email = process.env.AF_SCREEN_TEST_EMAIL || 'demo.owner@example.com';
  if (!email.endsWith('@example.com')) throw Error('Synthetic QA account required');
  const password = fs.readFileSync(path.join(S,'devuser_pw'),'utf8').trim();
  const browser = await chromium.launch();
  const results = [];
  const visualDir = process.env.AF_VISUAL_DIR;
  const themeSamplePages = new Set([1010,1020,1060,1130,1250,1340,1460,1490,1570]);
  if (visualDir) fs.mkdirSync(visualDir,{recursive:false});
  const themeResults = [];
  try {
    const ctx = await browser.newContext({viewport:{width:1440,height:900}});
    const page = await ctx.newPage();
    let pageErrors = [];
    page.on('pageerror', e => pageErrors.push(String(e)));
    const {sessionId:sess} = await login(page,email,password);
    // All 57 entry pages plus the three related master lists must be reachable via UI.
    const directoryIds=[...screens,1095,1155,1165].sort((a,b)=>a-b);
    await page.goto(APP_URL+':1000:'+sess,{waitUntil:'networkidle',timeout:30000});
    const links=page.locator('.af-config-directory a[data-config-page]');
    const actual=await links.evaluateAll(els=>els.map(el=>Number(el.dataset.configPage)).sort((a,b)=>a-b));
    if(JSON.stringify(actual)!==JSON.stringify(directoryIds))throw Error('Configuration directory link coverage mismatch');
    for(const id of [1095,1155,1165]){
      await page.goto(APP_URL+':1000:'+sess,{waitUntil:'networkidle',timeout:30000});
      await page.locator('[data-config-page="'+id+'"]').click();
      await page.waitForFunction(pid=>String(window.apex?.env?.APP_PAGE_ID)===String(pid),id,{timeout:15000});
      if(await page.locator('.t-Alert--danger:visible,.apex-page-error:visible').count())throw Error('Related master navigation failed');
    }
    console.log('PASS Configuration directory: 60 permission-filtered links; three related master routes opened');

    for (const viewport of [{name:'desktop',width:1440,height:900},{name:'mobile',width:390,height:844}]) {
      await page.setViewportSize({width:viewport.width,height:viewport.height});
      for (const id of screens) {
        pageErrors = [];
        let reasons = [];
        try {
          const res = await page.goto(APP_URL+':'+id+':'+sess,{waitUntil:'domcontentloaded',timeout:30000});
          await page.waitForLoadState('networkidle',{timeout:15000});
          const state = await page.evaluate(()=>{
            const fatal = [...document.querySelectorAll('.t-Alert--danger,.apex-page-error,.a-Notification--error')]
              .some(el => el.getClientRects().length>0 && el.textContent.trim());
            return {pageId:String(window.apex?.env?.APP_PAGE_ID||''), title:document.title.trim(),
              headings:[...document.querySelectorAll('h1')].filter(e=>e.getClientRects().length>0).map(e=>e.textContent.trim()), fatal,
              overflow:document.documentElement.scrollWidth-document.documentElement.clientWidth};
          });
          if (!res || !res.ok()) reasons.push('HTTP failure');
          if (state.pageId !== String(id)) reasons.push('Expected page did not render');
          if (!state.title) reasons.push('Missing document title');
          const expected=expectedTitles.get(id);
          if (!state.title.includes(expected) && !state.headings.includes(expected)) reasons.push('Unexpected title or heading');
          if (state.fatal) reasons.push('Visible error notification');
          if (state.overflow>8) reasons.push('Document horizontal overflow: '+state.overflow+'px');
          if (pageErrors.length) reasons.push('JavaScript exception');
          if (visualDir && !reasons.length) {
            for (const theme of themeSamplePages.has(id)?['LIGHT','DARK']:['LIGHT']) {
              const ok = await page.evaluate(mode=>{
                if (typeof window.AF?.applyTheme !== 'function') return false;
                window.AF.applyTheme(mode);
                const root=document.documentElement;
                return root.getAttribute('data-af-theme')===mode && root.classList.contains('af-dark')===(mode==='DARK');
              },theme);
              themeResults.push({page:id,viewport:viewport.name,theme,pass:ok});
              if(!ok) { reasons.push('Theme state failed: '+theme); continue; }
              await page.screenshot({path:path.join(visualDir,id+'-'+viewport.name+'-'+theme.toLowerCase()+'.png'),animations:'disabled',mask:[page.locator('input[type=password]'),page.locator('input[type=hidden]')]});
            }
            await page.evaluate(()=>window.AF?.applyTheme('SYSTEM'));
          }
        } catch (e) {
          reasons.push('Navigation or readiness failure: '+e.name);
        }
        results.push({page:id,viewport:viewport.name,pass:!reasons.length,reasons});
        console.log((reasons.length?'FAIL ':'PASS ')+viewport.name+' '+id+(reasons.length?' | '+reasons.join('; '):''));
      }
    }
    const failed = results.filter(r=>!r.pass).length;
    const output = process.env.AF_SCREEN_TEST_RESULT;
    if(output) fs.writeFileSync(output,JSON.stringify({scope:'all Configuration entry pages, expected titles, desktop/mobile visual evidence; not individual CRUD acceptance',results,themeResults},null,2)+'\n',{flag:'wx'});
    if(visualDir) console.log('THEME: '+themeResults.filter(x=>x.pass).length+' / '+themeResults.length+' checks; expected 132 screenshot/theme checks; screenshots require visual review');
    console.log('RESULT: '+(results.length-failed)+' passed, '+failed+' failed; '+results.length+' screen/viewport combinations');
    process.exitCode = failed || results.length !== 114 || (visualDir && (themeResults.length!==132 || themeResults.some(x=>!x.pass))) ? 1 : 0;
  } finally {
    await browser.close();
  }
})().catch(e=>{console.error('Smoke run failed:',e.message);process.exitCode=1;});
