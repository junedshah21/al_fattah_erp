// Configuration workflows in a real browser, as the workspace owner. Every check prints PASS/FAIL.
const { chromium } = require('playwright');
const fs = require('fs');
const { login, session, submit, messages, db, BASE, S } = require('./lib');
const results = [];
function check(name, ok, info = '') { results.push([name, !!ok]); console.log((ok ? 'PASS ' : 'FAIL ') + name + (info ? ' | ' + info : '')); }
const APP = require('./lib').APP_URL;
async function open(page, pid, sess) { await page.goto(`${APP}:${pid}:${sess}`, { waitUntil: 'networkidle' }); }
async function dialog(page, pid) {
  for (let i = 0; i < 60; i++) {
    for (const f of page.frames()) {
      if (f === page.mainFrame()) continue;
      try { const id = await f.evaluate(() => window.apex && apex.env && apex.env.APP_PAGE_ID); if (+id === pid) { await f.waitForLoadState('networkidle'); return f; } } catch (e) { }
    }
    await page.waitForTimeout(250);
  }
  throw new Error('dialog ' + pid + ' did not open');
}
async function dlgSubmit(page, f, text) {
  await f.click(`button:has-text("${text}")`);
  for (let i = 0; i < 80; i++) { if (f.isDetached()) break; await page.waitForTimeout(250); }
  await page.waitForLoadState('networkidle', { timeout: 10000 }).catch(() => {}); await page.waitForTimeout(800);
  return f.isDetached();
}
async function irText(page) { return page.innerText('.a-IRR-tableContainer').catch(() => ''); }
async function openRow(page, text) {
  const row = page.locator('.a-IRR-table tr', { hasText: text }).first();
  await row.locator('td.a-IRR-linkCol a').click();
}
(async () => {
  const localOnly = value => { const u = new URL(value); return u.protocol === 'http:' && ['localhost','127.0.0.1','[::1]'].includes(u.hostname); };
  if (!localOnly(BASE) || !localOnly(APP)) throw Error('Isolated local QA only');
  const tenantId = db('sql', "select tenant_id from saas_tenants where contact_email='demo.owner@example.com' and provisioning_key like 'TEST-%'");
  if (!/^\d+$/.test(tenantId)) throw Error('Exactly one synthetic workspace is required');
  const pw = fs.readFileSync(S + '/devuser_pw', 'utf8').trim();
  const browser = await chromium.launch();
  const page = await (await browser.newContext({ viewport: { width: 1440, height: 900 } })).newPage();
  const errs = []; page.on('pageerror', e => errs.push(String(e)));
  const {sessionId:sess} = await login(page, 'demo.owner@example.com', pw);
  const stamp = Date.now().toString().slice(-6);

  // Home must show the existing module catalogue, with no links to planned modules.
  await open(page,1,sess);
  const moduleCards=page.locator('.af-module-directory .af-module-card');
  await moduleCards.first().waitFor({state:'visible',timeout:15000});
  check('module catalogue: ten seeded modules rendered',await moduleCards.count()===10);
  check('module catalogue: Configuration landing link available',await page.locator('[data-module="CONFIG"] a').count()===1);
  check('module catalogue: unreleased modules are not clickable',await page.locator('.af-module-card:not([data-module="CONFIG"]) a').count()===0);
  const originalViewport=page.viewportSize();
  await page.setViewportSize({width:390,height:844});
  const moduleLayout=await page.locator('.af-module-grid').evaluate(el=>({
    columns:getComputedStyle(el).gridTemplateColumns.split(' ').length,
    width:el.clientWidth,scroll:el.scrollWidth
  }));
  check('module catalogue: mobile single-column without internal overflow',moduleLayout.columns===1&&moduleLayout.scroll<=moduleLayout.width+2);
  await page.setViewportSize(originalViewport);

  // 1 settings (screen 18)
  await open(page, 1180, sess);
  await openRow(page, 'session timeout');
  let f = await dialog(page, 1181);
  await f.fill('#P1181_NUM', '45');
  check('settings: save closes dialog', await dlgSubmit(page, f, 'Save'));
  let t = await irText(page);
  check('settings: new value and CUSTOM source shown', /45/.test(t) && /Customized/.test(t));
  check('settings: stored server-side', db('sql', `select setting_value from saas_tenant_settings where tenant_id = ${tenantId} and setting_code = 'SESSION_TIMEOUT_MINUTES'`) === '45');
  await openRow(page, 'session timeout'); f = await dialog(page, 1181);
  await f.fill('#P1181_NUM', '999999');
  await f.click('button:has-text("Save")'); await page.waitForTimeout(2500);
  const m1 = await f.$$eval('.t-Alert-body, .a-Notification-item, .t-Form-error', es => es.map(e => e.innerText.trim()).join(' / ')).catch(() => '');
  check('settings: out-of-range value rejected server-side', /valid value/i.test(m1), m1.slice(0, 100));
  await f.fill('#P1181_NUM', '60'); await dlgSubmit(page, f, 'Save');

  // 2 organization profile (screen 1)
  await open(page, 1010, sess);
  const phone = '+971 4 555 ' + stamp.slice(-4);
  await page.fill('#P1010_CONTACT_PHONE', phone);
  await page.fill('#P1010_WEBSITE', 'http://insecure.example.com');
  await submit(page, 'button:has-text("Save profile")');
  check('profile: http website rejected', (await messages(page)).join(' ').match(/https/i));
  await page.fill('#P1010_WEBSITE', 'https://www.example.com');
  await submit(page, 'button:has-text("Save profile")');
  check('profile: saved', (await messages(page)).join(' ').includes('Organization profile saved'));
  check('profile: value persisted', db('sql', `select contact_phone from saas_tenants where tenant_id = ${tenantId}`) === phone);

  // 3 invitations (screen 14) + public acceptance
  const invitee = `e2e.invitee.${stamp}@example.com`;
  await open(page, 1140, sess);
  await page.click('button:has-text("Invite")');
  f = await dialog(page, 1141);
  await f.fill('#P1141_EMAIL', invitee);
  await f.fill('#P1141_FULL_NAME', 'Invited Colleague');
  await f.selectOption('#P1141_ROLE', { index: 1 });
  check('invite: sent', await dlgSubmit(page, f, 'Send invitation'));
  t = await irText(page);
  check('invite: listed as PENDING', t.includes(invitee) && /PENDING/.test(t));
  const link = db('inbox', 'USER_INVITATION', invitee);
  check('invite: email queued with acceptance link', /accept-invitation\?p9130_token=/.test(link));
  check('invite: token stored only as hash', db('sql', `select count(*) from saas_user_invitations where email = '${invitee}' and token_hash is not null`) === '1');
  const guest = await (await browser.newContext()).newPage();
  await guest.goto(BASE + '/accept-invitation?p9130_token=not-a-real-token', { waitUntil: 'networkidle' });
  check('accept: invalid token refused', (await guest.innerText('body')).includes('not valid'));
  const invitationUrl = new URL(link);
  if (!invitationUrl.pathname.endsWith('/accept-invitation') || !invitationUrl.searchParams.has('p9130_token')) throw Error('Invalid synthetic invitation link');
  const local = BASE + '/accept-invitation' + invitationUrl.search;
  await guest.goto(local, { waitUntil: 'networkidle' });
  check('accept: org shown', (await guest.innerText('body')).includes('Demo Trading'));
  await guest.fill('#P9130_PASSWORD', 'short');
  await guest.fill('#P9130_CONFIRM', 'short');
  await submit(guest, 'button:has-text("Accept invitation")');
  check('accept: weak password rejected', (await messages(guest)).join(' ').match(/at least/i));
  const invPw = 'Inv!' + stamp + 'xQ9-tree';
  await guest.fill('#P9130_PASSWORD', invPw); await guest.fill('#P9130_CONFIRM', invPw);
  await submit(guest, 'button:has-text("Accept invitation")');
  check('accept: joined', (await guest.innerText('body')).includes('You have joined the workspace'));
  await guest.goto(local, { waitUntil: 'networkidle' });
  check('accept: link cannot be reused', (await guest.innerText('body')).includes('not valid'));
  await guest.context().close();

  // 4 users (screen 13): suspend and reactivate the new member
  await open(page, 1130, sess);
  t = await irText(page);
  check('users: new member listed ACTIVE', t.includes(invitee));
  await openRow(page, invitee);
  f = await dialog(page, 1131);
  page.once('dialog', d => d.accept());
  await f.click('button:has-text("Suspend")');
  await page.waitForTimeout(500);
  const conf = await f.$('.ui-dialog .js-confirmBtn, button.js-confirmBtn');
  if (conf) { await conf.click(); } else { const pc = await page.$('button.js-confirmBtn'); if (pc) await pc.click(); }
  for (let i = 0; i < 60 && !f.isDetached(); i++) await page.waitForTimeout(250);
  await page.waitForTimeout(1000);
  check('users: member suspended', db('sql', `select tu.status from saas_tenant_users tu join saas_users u on u.user_id = tu.user_id where u.email = '${invitee}'`) === 'SUSPENDED');
  await open(page, 1130, sess);
  await openRow(page, 'demo.owner@example.com');
  f = await dialog(page, 1131);
  check('users: owner cannot be suspended (no button)', (await f.$$('button:has-text("Suspend")')).length === 0);
  await f.click('button:has-text("Close")');
  await open(page, 1130, sess);
  await openRow(page, invitee);
  f = await dialog(page, 1131);
  check('users: member reactivated', await dlgSubmit(page, f, 'Reactivate') &&
        db('sql', `select tu.status from saas_tenant_users tu join saas_users u on u.user_id = tu.user_id where u.email = '${invitee}'`) === 'ACTIVE');

  // 5 API keys (screen 37)
  await open(page, 1370, sess);
  await page.click('button:has-text("Create key")');
  f = await dialog(page, 1371);
  await f.fill('#P1371_NAME', 'E2E key ' + stamp);
  await f.evaluate(() => apex.item('P1371_SCOPES').setValue(['ORG.COMPANY:READ']));
  await f.click('button:has-text("Create key")');
  await page.waitForTimeout(3000); f = await dialog(page, 1371);
  const key = (await f.innerText('body').catch(() => ''));
  const km = key.match(/af_[A-Za-z0-9]+\.[A-Za-z0-9_-]{20,}|[A-Za-z0-9]{6,}\.[A-Za-z0-9_-]{20,}/);
  check('api: key shown once after create', !!km, km ? 'One-time credential detected (redacted)' : 'One-time credential missing');
  check('api: only a hash is stored', km && db('sql', `select count(*) from cfg_api_clients where secret_hash like '%${km[0].split('.')[1]}%'`) === '0');
  await f.click('button:has-text("Close")');
  await open(page, 1370, sess);
  t = await irText(page);
  check('api: listed ACTIVE', t.includes('E2E key ' + stamp) && /ACTIVE/.test(t));
  await openRow(page, 'E2E key ' + stamp);
  f = await dialog(page, 1372);
  check('api: full key not shown again', km && !(await f.innerText('body')).includes(km[0]));
  page.once('dialog', d => d.accept());
  await f.click('button:has-text("Revoke key")'); await page.waitForTimeout(500);
  const c2 = await page.$('button.js-confirmBtn'); if (c2) await c2.click();
  for (let i = 0; i < 60 && !f.isDetached(); i++) await page.waitForTimeout(250);
  check('api: revoked', db('sql', `select status from cfg_api_clients where client_name = 'E2E key ${stamp}'`) === 'REVOKED');

  // 6 support request (screen 57)
  await open(page, 1570, sess);
  await page.click('button:has-text("New request")');
  f = await dialog(page, 1571);
  await f.selectOption('#P1571_CATEGORY', 'CONFIGURATION');
  await f.selectOption('#P1571_PRIORITY', 'NORMAL');
  await f.fill('#P1571_SUBJECT', 'E2E question ' + stamp);
  await f.fill('#P1571_DESCRIPTION', 'How do I add a second branch?');
  check('support: request created', await dlgSubmit(page, f, 'Send request'));
  check('support: listed', (await irText(page)).includes('E2E question ' + stamp));
  await openRow(page, 'E2E question ' + stamp);
  f = await dialog(page, 1572);
  await f.fill('#P1572_REPLY', 'Adding more detail.');
  check('support: reply sent', await dlgSubmit(page, f, 'Send reply'));
  check('support: reply stored', db('sql', `select count(*) from saas_support_replies r join saas_support_requests q on q.ticket_id = r.ticket_id where q.subject = 'E2E question ${stamp}'`) === '1');

  // 7 plan change request (screen 49)
  await open(page, 1490, sess);
  await page.click('a:has-text("Request this plan") >> nth=1');
  f = await dialog(page, 1491);
  await f.selectOption('#P1491_PERIOD', 'YEARLY');
  check('plans: request sent', await dlgSubmit(page, f, 'Send request'));
  check('plans: recorded as billing request, plan unchanged',
        db('sql', `select count(*) from saas_support_requests where tenant_id = ${tenantId} and category = 'BILLING' and subject like 'Plan change request: Starter%'`) !== '0' &&
        db('sql', `select p.plan_code from saas_subscriptions s join saas_plans p on p.plan_id = s.plan_id where s.tenant_id = ${tenantId} and s.is_current = 'Y'`) === 'TRIAL');

  // 8 generic CRUD (screen 4: departments): create, edit, deactivate, duplicate check
  const code = 'E2E' + stamp;
  await open(page, 1040, sess);
  await page.click('button:has-text("Create")');
  f = await dialog(page, 1041);
  await f.fill('#P1041_DEPARTMENT_CODE', code); await f.fill('#P1041_DEPARTMENT_NAME', 'E2E Department');
  check('crud: create', await dlgSubmit(page, f, 'Create'));
  check('crud: listed', (await irText(page)).includes(code));
  await page.click('button:has-text("Create")');
  f = await dialog(page, 1041);
  await f.fill('#P1041_DEPARTMENT_CODE', code); await f.fill('#P1041_DEPARTMENT_NAME', 'Duplicate');
  await f.click('button:has-text("Create")'); await page.waitForTimeout(2500);
  const dup = await f.$$eval('.t-Alert-body, .a-Notification-item, .t-Form-error', es => es.map(e => e.innerText).join(' ')).catch(() => '');
  check('crud: duplicate rejected', /already exists/i.test(dup), dup.slice(0, 100));
  await f.click('button:has-text("Cancel")'); await page.waitForTimeout(800);
  await openRow(page, code);
  f = await dialog(page, 1041);
  await f.fill('#P1041_DEPARTMENT_NAME', 'E2E Department (renamed)');
  await f.selectOption('#P1041_STATUS', 'INACTIVE');
  check('crud: edit + deactivate', await dlgSubmit(page, f, 'Save changes'));
  check('crud: stored with audit stamp', db('sql', `select status || ':' || nvl2(updated_by, 'Y', 'N') from saas_departments where department_code = '${code}'`) === 'INACTIVE:Y');
  check('crud: audit trail recorded', +db('sql', `select count(*) from saas_audit_log where entity_name = 'SAAS_DEPARTMENTS' and entity_id = (select to_char(department_id) from saas_departments where department_code = '${code}')`) >= 2);


  // Additional real CRUD acceptance, isolated synthetic workspace only.
  // The model supplies native controls; every successful write is independently read from Oracle.
  const cases = [
    {p:1050,f:1051,t:'saas_business_units',key:'bu_code',name:'bu_name',fields:{BU_NAME:'QA business unit',DESCRIPTION:'Synthetic acceptance record',STATUS:'ACTIVE'},status:'INACTIVE'},
    {p:1090,f:1091,t:'cfg_regions',key:'region_code',name:'region_name',fields:{REGION_NAME:'QA region',DESCRIPTION:'Synthetic acceptance record',STATUS:'ACTIVE'},status:'INACTIVE'},
    {p:1120,f:1121,t:'cfg_units',key:'unit_code',name:'unit_name',fields:{UNIT_NAME:'QA count unit',CATEGORY:'COUNT',UNIT_SYSTEM:'METRIC',BASE_UNIT_CODE:'EA',CONVERSION_FACTOR:'1',CONVERSION_OFFSET:'0',STATUS:'ACTIVE'},status:'INACTIVE',bad:{CONVERSION_FACTOR:'-1'}},
    {p:1250,f:1251,t:'cfg_financial_years',key:'fy_code',name:'fy_name',fields:{FY_NAME:'QA financial year',START_DATE:'2035-04-01',END_DATE:'2036-03-31',STATUS:'DRAFT'},status:'DRAFT',bad:{END_DATE:'2035-03-31'}},
    {p:1270,f:1271,t:'cfg_tax_codes',key:'tax_code',name:'tax_name',fields:{COUNTRY_CODE:'IN',TAX_NAME:'QA tax',TAX_TYPE:'GST',TAX_RATE:'10',EFFECTIVE_FROM:'2035-04-01',STATUS:'ACTIVE'},status:'INACTIVE',bad:{TAX_RATE:'101'}},
    {p:1290,f:1291,t:'cfg_banks',key:'bank_code',name:'bank_name',fields:{BANK_NAME:'QA synthetic bank',COUNTRY_CODE:'IN',STATUS:'ACTIVE'},status:'INACTIVE',bad:{SWIFT_BIC:'INVALID'}}
  ];
  async function putFields(frame, c, values) {
    for(const [k,v] of Object.entries(values)) {
      const id='P'+c.f+'_'+k;
      const item=frame.locator('#'+id);
      await item.waitFor({state:'visible',timeout:10000});
      const tag=await item.evaluate(el=>el.tagName);
      if(tag==='SELECT') await item.selectOption(v);
      else {
        await frame.evaluate(({id,v})=>apex.item(id).setValue(v),{id,v});
        const actual=await frame.evaluate(id=>String(apex.item(id).getValue()),id);
        if(actual!==v) throw Error('Unexpected item value '+id);
      }
    }
  }
  async function selectRow(code) {
    const row=page.locator('.a-IRR-table tr',{hasText:code}).first();
    if(!(await row.count())){
      const search=page.locator('.a-IRR-search-field:visible').first();
      await search.fill(code);
      await page.locator('.a-IRR-button--search:visible').first().click();
    }
    await row.waitFor({state:'visible',timeout:15000});
    await row.locator('td.a-IRR-linkCol a').click();
  }
  for(const c of cases) {
    const tag='master '+c.p;
    const code='QA'+c.p+stamp;
    const where="tenant_id="+tenantId+" and "+c.key+"='"+code+"'";
    const count=()=>db('sql',"select count(*) from "+c.t+" where "+where);
    const stored=()=>db('sql',"select "+c.name+"||':'||status from "+c.t+" where "+where);
    const original=c.fields[c.name.toUpperCase()];
    const renamed=original+' updated';
    const openCreate=async()=>{await open(page,c.p,sess);await page.getByRole('button',{name:'Create',exact:true}).click();return dialog(page,c.f)};
    try {
      if(count()!=='0')throw Error('Synthetic record collision');
      let frame=await openCreate();
      await putFields(frame,c,{[c.key.toUpperCase()]:code,...c.fields});
      if(c.bad){
        await putFields(frame,c,c.bad);
        await frame.getByRole('button',{name:'Create',exact:true}).click();
        const error=frame.locator('.t-Alert--danger:visible,.a-Notification--error:visible,.t-Form-error:visible,.apex-page-error:visible').first();
        await error.waitFor({state:'visible',timeout:15000});
        check(tag+' invalid input rejected',count()==='0');
        // Reset optional bad values as well as values overwritten by the invalid case.
        const reset={};for(const k of Object.keys(c.bad))reset[k]=c.fields[k]||'';
        await putFields(frame,c,reset);
      }
      check(tag+' create closes modal',await dlgSubmit(page,frame,'Create'));
      check(tag+' create persisted',count()==='1'&&stored()===original+':'+c.fields.STATUS);
      await open(page,c.p,sess);
      await selectRow(code);
      frame=await dialog(page,c.f);
      check(tag+' edit reload shows saved name',await frame.locator('#P'+c.f+'_'+c.name.toUpperCase()).inputValue()===original);
      await putFields(frame,c,{[c.name.toUpperCase()]:renamed,STATUS:c.status});
      check(tag+' update closes modal',await dlgSubmit(page,frame,'Save changes'));
      check(tag+' update persisted',count()==='1'&&stored()===renamed+':'+c.status);
      await open(page,c.p,sess);
      await selectRow(code);
      frame=await dialog(page,c.f);
      check(tag+' second reopen retains saved value',await frame.locator('#P'+c.f+'_'+c.name.toUpperCase()).inputValue()===renamed);
      await frame.getByRole('button',{name:'Cancel',exact:true}).click();
      for(let i=0;i<40&&!frame.isDetached();i++)await page.waitForTimeout(250);
      check(tag+' cancel closes modal',frame.isDetached());
    }catch(e){
      check(tag+' workflow completed',false,e.name);
      // No direct DML or cleanup against the application. The whole isolated DB is discarded.
      await open(page,1000,sess).catch(()=>{});
    }
  }

  check('no JavaScript errors', errs.length === 0, errs.slice(0, 3).join(' / '));
  const failed = results.filter(r => !r[1]).length;
  console.log(`\n${results.length - failed} passed, ${failed} failed`);
  await browser.close();
  process.exit(failed ? 1 : 0);
})().catch(e => { console.error('ERROR', e.message); process.exit(2); });
