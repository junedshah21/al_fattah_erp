// Phase 01 screen-level browser smoke check. Reuses existing login and CAPTCHA harness.
// Isolated local QA only. No mutations, production login, emails or exports.
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');
const { login, session, BASE, APP_URL, S } = require('./lib');
const screens = Array.from({length:57}, (_,i)=>1010+i*10);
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
  const visualPages = new Set([1010,1020,1060,1130,1250,1340,1460,1490,1570]);
  if (visualDir) fs.mkdirSync(visualDir,{recursive:false});
  const themeResults = [];
  try {
    const ctx = await browser.newContext({viewport:{width:1440,height:900}});
    const page = await ctx.newPage();
    let pageErrors = [];
    page.on('pageerror', e => pageErrors.push(String(e)));
    await login(page,email,password);
    const sess = await session(page);
    if (!sess || await page.evaluate(()=>String(window.apex?.env?.APP_PAGE_ID)) === '9999') throw Error('Synthetic owner sign-in did not complete');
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
            return {pageId:String(window.apex?.env?.APP_PAGE_ID||''), title:document.title.trim(), fatal,
              overflow:document.documentElement.scrollWidth-document.documentElement.clientWidth};
          });
          if (!res || !res.ok()) reasons.push('HTTP failure');
          if (state.pageId !== String(id)) reasons.push('Expected page did not render');
          if (!state.title) reasons.push('Missing document title');
          if (state.fatal) reasons.push('Visible error notification');
          if (state.overflow>8) reasons.push('Document horizontal overflow: '+state.overflow+'px');
          if (pageErrors.length) reasons.push('JavaScript exception');
          if (visualDir && visualPages.has(id) && !reasons.length) {
            for (const theme of ['LIGHT','DARK']) {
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
    if(output) fs.writeFileSync(output,JSON.stringify({scope:'read-only navigation and responsive smoke checks, not individual CRUD acceptance',results,themeResults},null,2)+'\n',{flag:'wx'});
    if(visualDir) console.log('THEME: '+themeResults.filter(x=>x.pass).length+' / '+themeResults.length+' checks; screenshots require visual review');
    console.log('RESULT: '+(results.length-failed)+' passed, '+failed+' failed; '+results.length+' screen/viewport combinations');
    process.exitCode = failed || results.length !== 114 ? 1 : 0;
  } finally {
    await browser.close();
  }
})().catch(e=>{console.error('Smoke run failed:',e.message);process.exitCode=1;});
