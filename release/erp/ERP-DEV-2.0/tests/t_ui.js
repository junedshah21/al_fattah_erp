// Global interface (phase B) browser test for the development application (default App 165858).
// Local isolated QA only; read-only (opens pages, never saves).
//
// Checks: functional navigation groups and the current entry on detail pages, breadcrumbs, compact form layout on
// a page and in a dialog, the filter action beside its fields, mobile layout without horizontal scrolling,
// motion only without a reduced-motion preference, the refresh skeleton, the dark theme, and page timings.
//
// Environment:
//   AF_PUR_BASE, AF_PUR_APP, AF_TEST_SECRETS   as for the other browser tests
//   AF_SHOTS_DIR       optional directory for screenshots
//   AF_UI_TIMINGS      optional file for the page timing lines (JSON)
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');
const L = require('./purlib');

const SHOTS = process.env.AF_SHOTS_DIR;
let passed = 0, failed = 0;
async function step(name, fn) {
  const t = Date.now();
  try {
    const note = await fn();
    passed++;
    console.log(`PASS ${name}${note ? ' :: ' + note : ''} (${Date.now() - t} ms)`);
  } catch (e) {
    failed++;
    console.log(`FAIL ${name} :: ${String(e.message || e).split('\n').slice(0, 3).join(' ')}`);
  }
}

// Rows of visible form fields in a region: [[width, ...], ...] grouped by their top position.
async function fieldRows(ctx, itemId) {
  return ctx.evaluate(id => {
    const reg = document.getElementById(id).closest('.t-Region-body, .t-DialogRegion-body, .t-Form--region, form');
    const els = [...reg.querySelectorAll('.t-Form-fieldContainer')].filter(e => e.getClientRects().length && e.offsetWidth);
    const rows = {};
    for (const e of els) {
      const r = e.getBoundingClientRect();
      const k = Math.round(r.top / 8);
      (rows[k] = rows[k] || []).push(Math.round(r.width));
    }
    return { regionWidth: Math.round(reg.getBoundingClientRect().width), rows: Object.values(rows) };
  }, itemId);
}

(async () => {
  const browser = await chromium.launch();
  const ctx = await browser.newContext({ viewport: { width: 1440, height: 1000 }, reducedMotion: 'no-preference' });
  const page = await ctx.newPage();
  const jsErrors = [];
  page.on('pageerror', e => jsErrors.push(String(e.message || e)));
  await step('sign in', async () => { await L.signIn(page); });

  await step('module menus are in functional groups', async () => {
    await L.go(page, 30000);
    await page.evaluate(() => apex.jQuery('#t_TreeNav').treeView('expandAll'));
    const labels = (await page.locator('#t_TreeNav .a-TreeView-label').allTextContents()).map(s => s.trim());
    const want = ['Overview', 'Suppliers', 'Requisitions and sourcing', 'Orders', 'Receiving and quality', 'Invoicing and payment',
      'Customers and credit', 'Orders and fulfilment', 'Billing and returns', 'Warehouse operations', 'Planning and control',
      'Accounting', 'Control and close'];
    const missing = want.filter(w => !labels.includes(w));
    if (missing.length) throw Error('missing groups: ' + missing.join(', '));
    return `${want.length} groups present`;
  });

  await step('a detail page highlights its menu entry and group', async () => {
    await L.go(page, 30021);
    const cur = (await page.locator('#t_TreeNav .a-TreeView-label.is-current').allTextContents()).map(s => s.trim());
    if (!cur.includes('Suppliers')) throw Error('current entries: ' + cur.join(', '));
    const top = await page.locator('#t_TreeNav .a-TreeView-content.is-current--top').first().innerText();
    if (!/Purchase/.test(top)) throw Error('top entry: ' + top);
    return 'Purchase > Suppliers > Suppliers';
  });

  await step('breadcrumbs: module pages and the admin preview pages', async () => {
    const t1 = (await page.locator('.af-crumbs').textContent()).replace(/\s+/g, ' ').trim();
    if (t1 !== 'Purchase / Suppliers') throw Error('supplier crumbs: ' + t1);
    await L.go(page, 8010);
    const a = page.locator('.af-crumbs a');
    if ((await a.count()) !== 1 || (await a.textContent()).trim() !== 'Admin preview') throw Error('admin crumbs: ' + await page.locator('.af-crumbs').textContent());
    await a.click();
    await L.settle(page);
    await L.assertNoError(page, 'admin preview home');
    return `"${t1}"; Admin preview link opens`;
  });

  await step('page form: four fields across at 1440 px, nothing stretched over the whole form', async () => {
    await L.go(page, 30021);
    const { regionWidth, rows } = await fieldRows(page, 'P30021_LEGAL_NAME');
    const widest = Math.max(...rows.flat());
    const perRow = Math.max(...rows.map(r => r.length));
    if (perRow < 4) throw Error(`at most ${perRow} fields per row`);
    if (widest > regionWidth * 0.6) throw Error(`a field is ${widest} px of ${regionWidth}`);
    if (SHOTS) await page.screenshot({ path: path.join(SHOTS, 'ui-30021-1440.png'), fullPage: true });
    return `${rows.length} rows, up to ${perRow} fields, widest ${widest} of ${regionWidth} px`;
  });

  await step('dialog form: two columns in a 640 px dialog', async () => {
    await L.go(page, 1020);
    await page.getByRole('button', { name: /^Create/ }).first().click();
    const frame = await (await page.locator('iframe').first().elementHandle()).contentFrame();
    await frame.locator('#P1021_COMPANY_CODE').waitFor();
    const { regionWidth, rows } = await fieldRows(frame, 'P1021_COMPANY_CODE');
    const two = rows.filter(r => r.length === 2).length;
    if (two < 5) throw Error(`only ${two} rows with two fields`);
    if (SHOTS) await page.screenshot({ path: path.join(SHOTS, 'ui-1021-dialog.png') });
    await page.keyboard.press('Escape');
    return `${two} of ${rows.length} rows hold two fields (dialog body ${regionWidth} px)`;
  });

  await step('filter action sits after the fields, inside the filter', async () => {
    await L.go(page, 50801);
    const r = await page.evaluate(() => {
      const b = document.querySelector('button#show, button[id$="_show"], .t-Region button.t-Button--hot');
      const body = b.closest('.t-Region-body');
      const last = [...body.querySelectorAll('.t-Form-fieldContainer')].pop().getBoundingClientRect();
      const br = b.getBoundingClientRect();
      return { inBody: !!body, left: Math.round(br.left - last.right), dy: Math.round(Math.abs((br.top + br.bottom) / 2 - (last.top + last.bottom) / 2)) };
    });
    if (!r.inBody || r.left < 0 || r.left > 40 || r.dy > 8) throw Error(JSON.stringify(r));
    return `${r.left} px after the last field, centred within ${r.dy} px`;
  });

  await step('page entry motion: short, transform and opacity only', async () => {
    await L.go(page, 50801);
    const a = await page.evaluate(() => {
      const s = getComputedStyle(document.querySelector('.t-Body-contentInner .t-Region'));
      return { name: s.animationName, dur: parseFloat(s.animationDuration) };
    });
    if (a.name !== 'af-ui-rise' || a.dur > 0.25) throw Error(JSON.stringify(a));
    return `${a.name} ${a.dur}s`;
  });

  await step('a report refresh shows the skeleton, then removes it', async () => {
    await L.go(page, 50810);
    const r = await page.evaluate(() => new Promise(res => {
      const id = document.querySelector('.a-IRR-container').id.replace(/_ir$/, '');
      const seen = { during: false, busy: false };
      apex.jQuery(document).one('apexbeforerefresh', () => setTimeout(() => {
        const x = document.querySelector('.af-refreshing'); seen.during = !!x; seen.busy = !!(x && x.getAttribute('aria-busy'));
      }, 0));
      apex.jQuery(document).one('apexafterrefresh', () => setTimeout(() => res({ ...seen, after: !!document.querySelector('.af-refreshing') }), 0));
      apex.region(id).refresh();
    }));
    if (!r.during || !r.busy || r.after) throw Error(JSON.stringify(r));
    return 'shown with aria-busy during the refresh, gone after';
  });

  await step('navigation progress bar is hidden until the browser leaves the page', async () => {
    const vis = await page.evaluate(() => getComputedStyle(document.querySelector('.af-ui-progress')).visibility);
    if (vis !== 'hidden') throw Error('visible at rest');
    const shown = await page.evaluate(() => { document.documentElement.classList.add('af-busy');
      const v = getComputedStyle(document.querySelector('.af-ui-progress')).visibility; document.documentElement.classList.remove('af-busy'); return v; });
    if (shown !== 'visible') throw Error('not shown while busy');
    return 'hidden at rest, shown while busy';
  });

  await step('dark theme switches surfaces and stays readable', async () => {
    await L.go(page, 60000);
    const r = await page.evaluate(() => {
      AF.applyTheme('DARK');
      const lum = c => { const m = c.match(/\d+(\.\d+)?/g).map(Number); return (0.2126 * m[0] + 0.7152 * m[1] + 0.0722 * m[2]) / 255; };
      const body = getComputedStyle(document.body).backgroundColor;
      const text = getComputedStyle(document.querySelector('h1')).color;
      const out = { dark: document.documentElement.classList.contains('af-dark'), bg: lum(body), fg: lum(text) };
      return out;
    });
    if (SHOTS) await page.screenshot({ path: path.join(SHOTS, 'ui-60000-dark.png'), fullPage: true });
    await page.evaluate(() => AF.applyTheme('SYSTEM'));
    if (!r.dark || r.bg > 0.2 || r.fg < 0.6) throw Error(JSON.stringify(r));
    return `background luminance ${r.bg.toFixed(2)}, heading ${r.fg.toFixed(2)}`;
  });

  // Reduced motion and mobile: a separate context.
  const mctx = await browser.newContext({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 2, isMobile: true, hasTouch: true, reducedMotion: 'reduce' });
  const m = await mctx.newPage();
  m.on('pageerror', e => jsErrors.push('mobile: ' + String(e.message || e)));
  await step('mobile: sign in', async () => { await L.signIn(m); });
  for (const pid of [30021, 50801, 20400, 40200, 60000, 70100]) {
    await step(`mobile ${pid}: no horizontal scrolling, fields one per row, no motion`, async () => {
      await L.go(m, pid);
      const r = await m.evaluate(() => {
        const sw = document.documentElement.scrollWidth, w = window.innerWidth;
        const f = [...document.querySelectorAll('.t-Form-fieldContainer')].filter(e => e.offsetWidth);
        const tops = f.map(e => Math.round(e.getBoundingClientRect().top));
        const side = tops.length - new Set(tops).size;
        const reg = document.querySelector('.t-Body-contentInner .t-Region');
        return { over: sw - w, side, anim: reg ? getComputedStyle(reg).animationName : 'none' };
      });
      if (SHOTS) await m.screenshot({ path: path.join(SHOTS, `ui-${pid}-mobile.png`), fullPage: true });
      if (r.over > 1 || r.side > 0 || r.anim !== 'none') throw Error(JSON.stringify(r));
      return 'fits 390 px';
    });
  }

  await step('page timings (navigation timing of the browser)', async () => {
    const out = [];
    for (const pid of [1, 2, 1000, 20000, 30000, 40000, 50000, 60000, 70000, 30021, 50801, 20400]) {
      await L.go(page, pid);
      const t = await page.evaluate(() => { const n = performance.getEntriesByType('navigation')[0];
        return { ttfb: Math.round(n.responseStart - n.requestStart), dcl: Math.round(n.domContentLoadedEventEnd - n.startTime), load: Math.round(n.loadEventEnd - n.startTime), bytes: n.transferSize }; });
      out.push({ page: pid, ...t });
    }
    if (process.env.AF_UI_TIMINGS) fs.writeFileSync(process.env.AF_UI_TIMINGS, JSON.stringify(out, null, 1));
    const worst = out.reduce((a, b) => (b.load > a.load ? b : a));
    if (worst.load > 5000) throw Error('slow page ' + JSON.stringify(worst));
    return `slowest load ${worst.load} ms (page ${worst.page})`;
  });

  await step('no JavaScript errors', async () => { if (jsErrors.length) throw Error(jsErrors.join(' | ')); });
  await browser.close();
  console.log(`SUMMARY: ${passed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
})();
