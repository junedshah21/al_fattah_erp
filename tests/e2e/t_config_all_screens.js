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
        } catch (e) {
          reasons.push('Navigation or readiness failure: '+e.name);
        }
        results.push({page:id,viewport:viewport.name,pass:!reasons.length,reasons});
        console.log((reasons.length?'FAIL ':'PASS ')+viewport.name+' '+id+(reasons.length?' | '+reasons.join('; '):''));
      }
    }
    const failed = results.filter(r=>!r.pass).length;
    const output = process.env.AF_SCREEN_TEST_RESULT;
    if(output) fs.writeFileSync(output,JSON.stringify({scope:'read-only navigation and responsive smoke checks, not individual CRUD acceptance',results},null,2)+'\n',{flag:'wx'});
    console.log('RESULT: '+(results.length-failed)+' passed, '+failed+' failed; '+results.length+' screen/viewport combinations');
    process.exitCode = failed || results.length !== 114 ? 1 : 0;
  } finally {
    await browser.close();
  }
})().catch(e=>{console.error('Smoke run failed:',e.message);process.exitCode=1;});
