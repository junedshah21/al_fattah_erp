// E2E: self-service registration (4 steps + email OTP + server-side CAPTCHA), then first sign-in.
const { chromium } = require('playwright');
const { submit, messages, db, session, solveCaptcha, BASE, S } = require('./lib');
const assert = (c, m) => { if (!c) { console.log('FAIL: ' + m); process.exitCode = 1; } else console.log('PASS: ' + m); };
(async () => {
  const stamp = Date.now();
  const email = `e2e.reg.${stamp}@example.com`;
  const pw = 'Correct-Horse-' + stamp + '!';
  const browser = await chromium.launch();
  const page = await (await browser.newContext({ viewport: { width: 1280, height: 900 } })).newPage();
  const errs = []; page.on('pageerror', e => errs.push(String(e)));
  // guard: step pages refuse to open out of order
  await page.goto(BASE + '/register-verify', { waitUntil: 'networkidle' });
  assert(/register$|register\?/.test(page.url()) || (await page.title()).startsWith('Create Account'), 'step guard redirects to step 1');
  await page.goto(BASE + '/register', { waitUntil: 'networkidle' });
  // step 1 validation: weak password + mismatch
  await page.fill('#P9101_FULL_NAME', 'E2E Registrant');
  await page.fill('#P9101_EMAIL', email);
  await page.fill('#P9101_PASSWORD', 'short');
  await page.fill('#P9101_CONFIRM', 'short');
  await submit(page, '#af-next');
  let m = await messages(page);
  assert(m.length > 0 && (await page.title()).startsWith('Create Account'), 'weak password rejected: ' + m.join(' | '));
  await page.fill('#P9101_PASSWORD', pw);
  await page.fill('#P9101_CONFIRM', pw);
  await submit(page, '#af-next');
  assert((await page.title()).startsWith('Business Details'), 'step 1 -> step 2');
  await page.screenshot({ path: require('./lib').SHOTS + '/reg-step2.png' });
  // step 2
  await page.fill('#P9102_ORG_NAME', 'E2E Holdings ' + stamp);
  await page.fill('#P9102_COMPANY_NAME', 'E2E Trading LLC');
  await page.selectOption('#P9102_COUNTRY', 'AE');
  await page.selectOption('#P9102_INDUSTRY', 'TRADING');
  await page.selectOption('#P9102_SIZE', '1-10');
  await submit(page, '#af-next');
  assert((await page.title()).startsWith('Verify It Is You'), 'step 2 -> step 3: ' + (await messages(page)).join('|'));
  await page.screenshot({ path: require('./lib').SHOTS + '/reg-step3.png' });
  // step 3: wrong captcha first
  await page.check('#P9103_TERMS'); await page.check('#P9103_PRIVACY');
  await page.fill('#P9103_CAPTCHA', 'WRONG1');
  await submit(page, '#af-send');
  m = await messages(page);
  assert((await page.title()).startsWith('Verify It Is You') && m.some(x => /security check/i.test(x)), 'wrong CAPTCHA rejected');
  await page.check('#P9103_TERMS').catch(() => {}); await page.check('#P9103_PRIVACY').catch(() => {});
  await solveCaptcha(page, 'REGISTER', 'P9103_CAPTCHA');
  await submit(page, '#af-send');
  assert((await page.title()).startsWith('Enter Verification Code'), 'CAPTCHA ok -> code page: ' + (await messages(page)).join('|'));
  const sess = await session(page);
  const queued = db('sql', `select count(*) from saas_email_queue where template_code = 'REGISTRATION_OTP' and lower(to_address) = '${email}'`);
  assert(Number(queued) >= 1, 'verification email queued (' + queued + ')');
  await page.screenshot({ path: require('./lib').SHOTS + '/reg-step4.png' });
  // wrong code, then right one
  await page.fill('#P9104_CODE', '000000');
  await submit(page, '#af-verify');
  m = await messages(page);
  assert((await page.title()).startsWith('Enter Verification Code') && m.length > 0, 'wrong OTP rejected: ' + m.join('|'));
  const code = db('otp', 'REGISTRATION', sess);
  await page.fill('#P9104_CODE', code);
  await submit(page, '#af-verify');
  assert((await page.title()).startsWith('Workspace Ready'), 'OTP ok -> workspace provisioned: ' + (await messages(page)).join('|'));
  const body = await page.innerText('body');
  assert(/90-day Premium Trial|Free Forever/.test(body), 'plan offer shown');
  await page.screenshot({ path: require('./lib').SHOTS + '/reg-done.png' });
  const t = db('sql', `select t.org_name || '|' || c.country_code || '|' || c.base_currency || '|' || s.status || '|' || p.plan_code
     from saas_users u join saas_tenant_users tu on tu.user_id = u.user_id join saas_tenants t on t.tenant_id = tu.tenant_id
     join saas_companies c on c.tenant_id = t.tenant_id join saas_subscriptions s on s.tenant_id = t.tenant_id
     join saas_plans p on p.plan_id = s.plan_id where s.is_current = 'Y' and u.email_canonical = '${email}'`);
  assert(t.includes('|AE|AED|') , 'tenant/company/subscription created: ' + t);
  // first sign-in with the new account
  const { login } = require('./lib');
  await login(page, email, pw);
  assert(!/login/.test(page.url()), 'new user can sign in -> ' + (await page.title()));
  require('fs').writeFileSync(S + '/last_user.json', JSON.stringify({ email, pw }));
  console.log('page errors:', errs);
  await browser.close();
})();
