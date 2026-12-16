// Sign in as a given account and screenshot a list of pages: node t_shots.js <email> <pwfile|pw> <page,page,...> [w] [h] [dark]
const { chromium } = require('playwright');
const fs = require('fs');
const { login, session, BASE, S } = require('./lib');
(async () => {
  const [email, pwArg, pages, w, h, dark] = process.argv.slice(2);
  const pw = fs.existsSync(pwArg) ? fs.readFileSync(pwArg, 'utf8').trim() : pwArg;
  const browser = await chromium.launch();
  const ctx = await browser.newContext({ viewport: { width: +(w || 1440), height: +(h || 900) }, colorScheme: dark ? 'dark' : 'light' });
  const page = await ctx.newPage();
  const errs = []; page.on('pageerror', e => errs.push(String(e))); page.on('console', m => { if (m.type() === 'error') errs.push(m.text()); });
  await login(page, email, pw);
  const sess = await session(page);
  for (const p of pages.split(',')) {
    const [pid, open] = p.split(':');
    await page.goto(`${BASE}/home?session=${sess}`.replace('/home', '/r-' + pid).replace('/r-' + pid, ''), { waitUntil: 'networkidle' }).catch(() => {});
    await page.goto(`${require('./lib').APP_URL}:${pid}:${sess}`, { waitUntil: 'networkidle' });
    if (open) { await page.click(open).catch(e => console.log('click failed', e.message)); await page.waitForTimeout(1500); }
    const file = `${require('./lib').SHOTS}/p${pid}${dark ? '-dark' : ''}${w && +w < 800 ? '-m' : ''}.png`;
    await page.screenshot({ path: file, fullPage: !open });
    const t = await page.title(); const alerts = await page.$$eval('.t-Alert-body,.a-Notification-item,.t-Alert--danger', es => es.map(e => e.innerText.trim()).filter(Boolean));
    console.log(pid, '|', t, '|', alerts.join(' / ').slice(0, 200));
  }
  console.log('errors:', errs.slice(0, 10));
  await browser.close();
})();
