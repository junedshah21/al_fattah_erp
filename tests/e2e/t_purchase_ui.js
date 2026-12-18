// UI regression, mobile and PWA checks for the Purchase pages (local isolated QA instance only).
// For desktop and phone, in light and dark theme, each key page is checked for:
//   errors, horizontal page overflow, theme applied, heading and table-text contrast (WCAG ratio).
// Then PWA: manifest link and content, service worker registration, viewport and mobile navigation.
// Screenshots go to AF_SHOTS_DIR (not committed).
const { chromium, devices } = require('playwright');
const path = require('path');
const L = require('./purlib');

const SHOTS = process.env.AF_SHOTS_DIR;
const results = [];
function rec(name, ok, info) {
  results.push({ name, ok });
  console.log(`${ok ? 'PASS' : 'FAIL'} ${name}${info ? ' :: ' + info : ''}`);
}

// Pages: [id, how to reach]. 'row:<list>' opens the first record of that list.
const PAGES = [[30000, 'go'], [30010, 'go'], [30030, 'go'], [30031, 'row:30030'], [30050, 'go'], [30051, 'row:30050'],
               [30040, 'go'], [30041, 'row:30040'], [30070, 'go'], [30080, 'go'], [30081, 'row:30080'], [30087, 'go'],
               [30110, 'go'], [30119, 'go'], [30140, 'go'], [30200, 'go'], [30202, 'go']];

async function metrics(page) {
  return page.evaluate(() => {
    const parse = c => { const m = c.match(/[\d.]+/g); return m ? m.map(Number) : [0, 0, 0, 0]; };
    const lum = ([r, g, b]) => { const f = v => { v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; }; return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b); };
    const bgOf = el => {
      for (let e = el; e; e = e.parentElement) {
        const c = parse(getComputedStyle(e).backgroundColor);
        if (c.length < 4 || c[3] > 0.5) return c.slice(0, 3);
      }
      return [255, 255, 255];
    };
    const ratio = el => {
      if (!el) return null;
      const a = lum(parse(getComputedStyle(el).color).slice(0, 3)), b = lum(bgOf(el));
      return Math.round(((Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05)) * 100) / 100;
    };
    const vis = s => [...document.querySelectorAll(s)].find(e => e.getClientRects().length && e.textContent.trim());
    const over = document.documentElement.scrollWidth - window.innerWidth;
    let culprit = null;
    if (over > 1) {
      const el = [...document.querySelectorAll('body *')].find(e => { const r = e.getBoundingClientRect(); return r.right > window.innerWidth + 1 && r.width > 0 && getComputedStyle(e).position !== 'fixed'; });
      culprit = el ? (el.id ? '#' + el.id : el.tagName.toLowerCase() + '.' + [...el.classList].slice(0, 2).join('.')) : null;
    }
    return {
      over, culprit,
      theme: document.documentElement.getAttribute('data-af-theme'),
      modulesCss: [...document.styleSheets].some(x => /aferp-modules/.test(x.href || '') && (() => { try { return x.cssRules.length > 20; } catch (e) { return false; } })()),
      bodyLum: lum(bgOf(document.querySelector('.t-Body-content') || document.body)),
      heading: ratio(vis('h1, .t-Breadcrumb-label, h2')),
      cell: ratio(vis('.a-IRR-table td, .af-doc-summary strong, .t-Form-label, label')),
      link: ratio(vis('.a-IRR-table td a, .t-Body-content a:not(.t-Button)')),
    };
  });
}

async function reach(page, pid, how) {
  if (how === 'go') return L.go(page, pid);
  const list = Number(how.split(':')[1]);
  await L.go(page, list);
  const a = page.locator('.af-report a[href*="cs="], .af-report a[href*="pur-"]').first();
  await Promise.all([page.waitForEvent('load'), a.click()]);
  await L.settle(page);
  await L.assertNoError(page, `record page ${pid}`);
}

(async () => {
  const browser = await chromium.launch();
  const modes = [
    { name: 'desktop-light', ctx: { viewport: { width: 1440, height: 900 }, colorScheme: 'light' }, theme: 'LIGHT' },
    { name: 'desktop-dark', ctx: { viewport: { width: 1440, height: 900 }, colorScheme: 'dark' }, theme: 'DARK' },
    { name: 'phone-light', ctx: { ...devices['iPhone 13'], colorScheme: 'light' }, theme: 'LIGHT' },
    { name: 'phone-dark', ctx: { ...devices['iPhone 13'], colorScheme: 'dark' }, theme: 'DARK' },
  ];
  for (const m of modes) {
    const ctx = await browser.newContext(m.ctx);
    // The development build stores the choice under af-dev-theme; the Configuration build under af-theme.
    await ctx.addInitScript(t => { try { localStorage.setItem('af-dev-theme', t); localStorage.setItem('af-theme', t); } catch (e) {} }, m.theme);
    const page = await ctx.newPage();
    const jsErr = [];
    page.on('pageerror', e => jsErr.push(String(e).slice(0, 160)));
    await L.signIn(page);
    const problems = [];
    let minHead = 99, minCell = 99, minLink = 99;
    for (const [pid, how] of PAGES) {
      try {
        await reach(page, pid, how);
        const r = await metrics(page);
        if (r.over > 1) problems.push(`${pid}: page wider than viewport by ${r.over}px (${r.culprit})`);
        if (r.theme !== m.theme) problems.push(`${pid}: theme ${r.theme}`);
        if (!r.modulesCss) problems.push(`${pid}: module stylesheet aferp-modules.css not loaded (upload the static file)`);
        if (m.theme === 'DARK' && r.bodyLum > 0.2) problems.push(`${pid}: dark theme background too light`);
        if (m.theme === 'LIGHT' && r.bodyLum < 0.6) problems.push(`${pid}: light theme background too dark`);
        if (r.heading !== null) { minHead = Math.min(minHead, r.heading); if (r.heading < 3) problems.push(`${pid}: heading contrast ${r.heading}`); }
        if (r.cell !== null) { minCell = Math.min(minCell, r.cell); if (r.cell < 4.5) problems.push(`${pid}: text contrast ${r.cell}`); }
        if (r.link !== null) { minLink = Math.min(minLink, r.link); if (r.link < 4.5) problems.push(`${pid}: link contrast ${r.link}`); }
        if (SHOTS) await page.screenshot({ path: path.join(SHOTS, `ui-${m.name}-${pid}.png`), fullPage: false });
      } catch (e) {
        problems.push(`${pid}: ${String(e.message || e).slice(0, 200)}`);
      }
    }
    if (jsErr.length) problems.push('JS errors: ' + [...new Set(jsErr)].join(' | '));
    rec(`${m.name}: ${PAGES.length} pages`, !problems.length,
        problems.length ? problems.join(' ; ') : `no errors or overflow; min contrast heading ${minHead}, text ${minCell}, links ${minLink}`);

    if (m.name === 'phone-light') {
      // Mobile navigation reaches the Purchase menu.
      try {
        await L.go(page, 30000);
        const toggle = page.locator('#t_Button_navControl');
        await toggle.click();
        const entry = page.locator('#t_TreeNav').getByText('Purchase', { exact: true }).first();
        await entry.waitFor({ state: 'visible', timeout: 10000 });
        rec('phone: navigation menu opens and lists Purchase', true);
      } catch (e) { rec('phone: navigation menu opens and lists Purchase', false, String(e.message || e).slice(0, 200)); }
    }
    if (m.name === 'desktop-light') {
      // Print view of an order renders for paper.
      try {
        await reach(page, 30051, 'row:30050');
        const pr = page.locator('a, button').filter({ hasText: /^\s*Print\s*$/i }).first();
        const [popup] = await Promise.all([page.waitForEvent('popup', { timeout: 5000 }).catch(() => null), pr.click()]);
        const pp = popup || page;
        await pp.waitForLoadState('load');
        await pp.emulateMedia({ media: 'print' });
        const txt = await pp.locator('body').innerText();
        if (!/PURCHASE ORDER|Purchase order/i.test(txt) || /ORA-\d{5}/.test(txt)) throw Error('print view content');
        if (SHOTS) await pp.screenshot({ path: path.join(SHOTS, 'ui-print-po.png'), fullPage: true });
        rec('order print view renders (print media)', true);
      } catch (e) { rec('order print view renders (print media)', false, String(e.message || e).slice(0, 200)); }

      // PWA.
      try {
        await L.go(page, 30000);
        const href = await page.locator('link[rel="manifest"]').first().getAttribute('href');
        if (!href) throw Error('no manifest link');
        const res = await page.request.get(new URL(href, page.url()).href);
        if (res.status() !== 200) throw Error('manifest HTTP ' + res.status());
        const man = JSON.parse(await res.text());
        for (const k of ['name', 'start_url', 'display']) if (!man[k]) throw Error('manifest missing ' + k);
        if (!(man.icons || []).length) throw Error('manifest has no icons');
        const viewport = await page.locator('meta[name="viewport"]').count();
        if (!viewport) throw Error('no viewport meta');
        let sw = 0;
        for (let i = 0; i < 20 && !sw; i++) {
          sw = await page.evaluate(async () => (navigator.serviceWorker ? (await navigator.serviceWorker.getRegistrations()).length : -1));
          if (!sw) await page.waitForTimeout(500);
        }
        if (sw < 1) throw Error('service worker not registered (' + sw + ')');
        rec('PWA: manifest, icons, viewport and service worker', true, `"${man.name}", display ${man.display}, ${man.icons.length} icon(s), ${sw} service worker registration(s)`);
      } catch (e) { rec('PWA: manifest, icons, viewport and service worker', false, String(e.message || e).slice(0, 200)); }
    }
    await ctx.close();
  }
  await browser.close();
  const failed = results.filter(r => !r.ok).length;
  console.log(`SUMMARY: ${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
})();
