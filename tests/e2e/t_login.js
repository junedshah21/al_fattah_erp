const { chromium } = require('playwright'); const L = require('./lib');
const fs = require('fs');
(async () => {
  const pw = fs.readFileSync(L.S + '/devuser_pw', 'utf8').trim();
  const b = await chromium.launch(); const page = await b.newPage({ viewport: { width: 1440, height: 900 } });
  const errs = []; page.on('pageerror', e => errs.push(String(e)));
  // 1 wrong captcha is rejected
  await page.goto(L.BASE + '/login', { waitUntil: 'networkidle' });
  await page.fill('#P9999_USERNAME', 'demo.owner@example.com'); await page.fill('#P9999_PASSWORD', pw);
  await page.fill('#P9999_CAPTCHA', 'WRONG1');
  await L.submit(page, '#af-login-btn');
  console.log('wrong captcha ->', page.url().replace(L.BASE, ''), JSON.stringify(await L.messages(page)));
  // 2 wrong password with correct captcha
  await L.login(page, 'demo.owner@example.com', pw + 'x');
  console.log('wrong password ->', page.url().replace(L.BASE, ''), JSON.stringify(await L.messages(page)));
  await page.waitForTimeout(12000);
  // 3 correct
  await L.login(page, 'demo.owner@example.com', pw);
  console.log('correct -> url:', page.url().replace(L.BASE, ''), 'title:', await page.title());
  await page.screenshot({ path: L.SHOTS + '/after_login.png', fullPage: true });
  console.log('errors:', JSON.stringify(errs));
  await b.close();
})();
