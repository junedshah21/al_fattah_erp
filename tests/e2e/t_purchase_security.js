// Browser security checks for the Purchase pages (local isolated QA instance only).
//   1. Pages and dialogs need a signed-in session
//   2. Protected items cannot be set through the URL without a valid checksum
//   3. A valid checksum does not authorize a different record id
//   4. User-entered text is escaped (no script execution) in forms, reports, summaries and timelines
//   5. Sign-out ends the session
//   6. Clickjacking protection header is sent
// Tenant isolation is enforced in the database and covered by P80 (row-level company authorization section).
// The XSS probe record is a draft requisition on the synthetic AFPDEMO company and is cancelled at the end.
const { chromium } = require('playwright');
const L = require('./purlib');

const stamp = new Date().toISOString().replace(/\D/g, '').slice(0, 14);
const results = [];
async function check(name, fn) {
  try {
    const info = await fn();
    results.push({ name, ok: true });
    console.log(`PASS ${name}${info ? ' :: ' + info : ''}`);
  } catch (e) {
    results.push({ name, ok: false });
    console.log(`FAIL ${name} :: ${String(e.message || e).slice(0, 500)}`);
  }
}
const alias = process.env.AF_PUR_ALIAS || 'al-fattah-dev';
const ws = process.env.AF_PUR_WS || 'labaik';
const friendly = pid => `${L.BASE}/r/${ws}/${alias}/pur-${pid}`;
const isLogin = async p => /\/login\b|:9999\b/.test(p.url()) || (await p.locator('#P9999_USERNAME').count()) > 0;
const refused = txt => /session has ended|checksum|session state protection|not authorized|access denied|insufficient privileges/i.test(txt);

(async () => {
  const browser = await chromium.launch();

  // 1. No session.
  await check('pages and dialogs redirect to sign-in without a session', async () => {
    const anon = await (await browser.newContext()).newPage();
    const seen = [];
    for (const target of [friendly(30000), friendly(30050), friendly(30051), friendly(30084), friendly(30202),
                          `${L.BASE}/f?p=${L.APP}:30140`, `${L.BASE}/f?p=${L.APP}:30131:0`]) {
      await anon.goto(target, { waitUntil: 'domcontentloaded' });
      await anon.waitForLoadState('load').catch(() => {});
      const onLogin = await isLogin(anon);
      const body = await anon.locator('body').innerText();
      if (!onLogin && !refused(body)) throw Error('no sign-in for ' + target + ' -> ' + anon.url());
      if (/AFPDEMO|PO-20\d\d-|PR-20\d\d-/.test(body)) throw Error('Purchase data visible without a session at ' + target);
      seen.push(onLogin ? 'login' : 'refused');
    }
    await anon.context().close();
    return `${seen.length} URLs -> ${[...new Set(seen)].join(', ')}`;
  });

  const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 } });
  const page = await ctx.newPage();
  const xss = [];
  await page.exposeFunction('__afXss', where => xss.push(where));
  await page.addInitScript(() => { window.__xssHit = w => window.__afXss(w || location.href); });
  await L.signIn(page);
  const sess = L.session();

  // 2. Protected item through the URL.
  await check('protected item cannot be set through the URL', async () => {
    const out = [];
    for (const [pid, item] of [[30051, 'P30051_PO_ID'], [30031, 'P30031_REQ_ID'], [30081, 'P30081_INVOICE_ID'], [30131, 'P30131_ACCESS_ID']]) {
      await page.goto(`${L.BASE}/f?p=${L.APP}:${pid}:${sess}::NO::${item}:1`, { waitUntil: 'domcontentloaded' });
      const body = await page.locator('body').innerText();
      if (!refused(body)) throw Error(`${item} accepted from the URL: ${page.url()}`);
      out.push(pid);
    }
    return `refused on ${out.join(', ')}`;
  });

  // 3. Valid checksum, different id.
  await check('checksummed link cannot be redirected to another record', async () => {
    await L.go(page, 30050);
    const href = await page.locator('.af-report a[href*="cs="]').first().getAttribute('href');
    if (!href) throw Error('no checksummed link found on the order list');
    const u = new URL(href, page.url());
    const key = [...u.searchParams.keys()].find(k => /^p30051_po_id$/i.test(k));
    if (!key) throw Error('unexpected link format ' + href);
    const orig = u.searchParams.get(key);
    u.searchParams.set(key, String(Number(orig) + 1));
    await page.goto(u.href, { waitUntil: 'domcontentloaded' });
    const body = await page.locator('body').innerText();
    if (!refused(body)) throw Error('tampered id accepted: ' + u.href);
    return `id ${orig} -> ${Number(orig) + 1} refused`;
  });

  // 4. Stored XSS probe.
  let reqNo = null;
  await check('user text is escaped in forms, reports, summaries and history (no script runs)', async () => {
    const payload = `<img src=x onerror="__xssHit('img')"><script>__xssHit('script')</script>"'><svg onload=__xssHit('svg')> XSS-${stamp}`;
    // Positive control: the detector must see a deliberately injected handler.
    await L.go(page, 30031);
    await page.evaluate(() => { const d = document.createElement('div'); d.innerHTML = '<img src=x onerror="__xssHit(\'control\')">'; document.body.appendChild(d); });
    for (let i = 0; i < 20 && !xss.length; i++) await page.waitForTimeout(100);
    if (!xss.includes('control')) throw Error('detector control did not fire');
    xss.length = 0;
    await L.go(page, 30031);
    await L.sel(page, 'P30031_COMPANY_ID', /\(AFPDEMO\)/);
    await L.sel(page, 'P30031_COST_CENTER_ID', /CC-OPS/);
    await L.fill(page, 'P30031_PURPOSE', payload);
    await L.submit(page, page, 'Create');
    reqNo = await L.display(page, 'P30031_REQ_NO');
    const visits = [];
    const visit = async (label, fn) => { await fn(); await page.waitForTimeout(600); visits.push(label); };
    await visit('requisition form', async () => { await page.reload({ waitUntil: 'domcontentloaded' }); await L.settle(page); });
    await visit('requisition list', async () => { await L.go(page, 30030); await L.searchReport(page, `XSS-${stamp}`); });
    const listText = await page.locator('.af-report').first().innerText();
    if (!listText.includes('<img src=x')) throw Error('payload not shown as text in the report');
    await visit('purchase workspace', async () => { await L.go(page, 30000); });
    await visit('document history report', async () => { await L.go(page, 30203); });
    await visit('audit trail report', async () => { await L.go(page, 30205); });
    if (xss.length) throw Error('script executed: ' + xss.join(', '));
    return `${reqNo}: detector control fired; payload rendered as text on ${visits.length} views`;
  });
  await check('XSS probe record cancelled', async () => {
    if (!reqNo) throw Error('no probe record');
    await L.go(page, 30030);
    await L.searchReport(page, reqNo);
    const link = await L.openRow(page, reqNo);
    await Promise.all([page.waitForEvent('load'), link.click()]);
    await L.settle(page);
    await L.fill(page, 'P30031_ACTION_NOTE', 'Security test probe (synthetic)');
    await L.submit(page, page, 'Cancel requisition', { confirm: true });
    const st = await L.val(page, 'P30031_DOC_STATUS');
    if (st !== 'CANCELLED') throw Error('status ' + st);
    if (xss.length) throw Error('script executed: ' + xss.join(', '));
    return `${reqNo} CANCELLED`;
  });

  // 6. Clickjacking header.
  await check('pages send clickjacking protection', async () => {
    const r = await page.request.get(L.url(30000));
    const h = r.headers();
    const xfo = h['x-frame-options'];
    const csp = h['content-security-policy'] || '';
    if (!/sameorigin|deny/i.test(xfo || '') && !/frame-ancestors/i.test(csp)) throw Error('no X-Frame-Options or frame-ancestors');
    return `X-Frame-Options: ${xfo || '(none)'}${csp ? '; CSP present' : ''}`;
  });

  // 5. Sign-out.
  await check('sign-out ends the session', async () => {
    const old = L.url(30050);
    await L.go(page, 30000);
    await Promise.all([page.waitForEvent('load'), page.getByRole('link', { name: /sign out/i }).first().click()]);
    await page.goto(old, { waitUntil: 'domcontentloaded' });
    await page.waitForLoadState('load').catch(() => {});
    const onLogin = await isLogin(page);
    const body = await page.locator('body').innerText();
    if (!onLogin && !refused(body)) throw Error('old session still valid: ' + page.url());
    if (/PO-20\d\d-/.test(body)) throw Error('order data visible after sign-out');
    return 'old session URL -> sign-in';
  });

  await browser.close();
  const failed = results.filter(r => !r.ok).length;
  console.log(`SUMMARY: ${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
})();
