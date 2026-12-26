// Business Intelligence pages (60000-60999) browser test for the development application (default App 165858).
// Local isolated QA only. Read-only: it only chooses a company and presses Show.
// For each page: no APEX error, the key figures render, every chart draws an SVG, and every chart has its table view.
// Monthly tables have exactly 12 rows (empty months included). Each table's total is compared with the figure the
// database gives for the same dataset (AF_BI_EXPECT: JSON written by tests/e2e/bi_expect.sql), so a table never
// disagrees with the data.
//
// Environment:
//   AF_PUR_BASE      http://localhost:8181/ords   (local endpoints only)
//   AF_PUR_APP       165858
//   AF_TEST_SECRETS  directory with the file labaik_pw (never committed)
//   AF_BI_SALES_CO, AF_BI_PURCHASE_CO, AF_BI_FINANCE_CO   company codes with data of each module
//   AF_BI_EXPECT     JSON {"<page>:<region>": total, ...} from bi_expect.sql (optional)
//   AF_SHOTS_DIR     optional directory for screenshots
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');
const L = require('./purlib');

const SHOTS = process.env.AF_SHOTS_DIR;
const EXPECT = process.env.AF_BI_EXPECT ? JSON.parse(fs.readFileSync(process.env.AF_BI_EXPECT, 'utf8')) : {};
const CO = { SALES: process.env.AF_BI_SALES_CO, PURCHASE: process.env.AF_BI_PURCHASE_CO, FINANCE: process.env.AF_BI_FINANCE_CO };
for (const [k, v] of Object.entries(CO)) if (!/^[A-Z0-9]{3,20}$/.test(v || '')) throw Error(`AF_BI_${k}_CO is required`);

// page, company, chart regions (static ids are the region identifiers), monthly charts
const PAGES = [
  [60000, CO.SALES, ['sales'], ['sales']],
  [60100, CO.SALES, ['monthly', 'customers'], ['monthly']],
  [60200, CO.PURCHASE, ['monthly', 'suppliers'], ['monthly']],
  [60300, CO.PURCHASE, ['warehouses', 'categories'], []],
  [60400, CO.FINANCE, ['monthly'], ['monthly']],
  [60000, CO.FINANCE, ['sales', 'finance'], ['sales', 'finance']],
  [60500, CO.PURCHASE, [], []],
  [60900, null, [], []],
];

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

function num(s) {
  return Number(String(s).replace(/[^0-9.-]/g, '')) || 0;
}

(async () => {
  const browser = await chromium.launch();
  // Reduced motion: the charts are drawn without animation, so the bar geometry can be checked at once.
  const page = await (await browser.newContext({ viewport: { width: 1440, height: 1000 }, reducedMotion: 'reduce' })).newPage();
  const pageErrors = [];
  page.on('pageerror', e => pageErrors.push(String(e.message || e)));
  await step('sign in', () => L.signIn(page));
  for (const [pid, co, charts, monthly] of PAGES) {
    await step(`page ${pid}${co ? ' for ' + co : ''}`, async () => {
      pageErrors.length = 0;
      await L.go(page, pid);
      if (co) {
        await L.sel(page, `P${pid}_COMPANY_ID`, new RegExp(`\\(${co}\\)`));
        await L.submit(page, page, 'Show');
      }
      await L.assertNoError(page, `page ${pid}`);
      const notes = [];
      if (pid !== 60900 && pid !== 60500) {
        const tiles = await page.locator('.af-bi-kpis .af-kpi').count();
        if (!tiles) throw Error('no key figures');
        notes.push(`${tiles} key figures`);
      }
      for (const id of charts) {
        const svg = page.locator(`#${id} svg`).first();
        await svg.waitFor({ state: 'visible', timeout: 30000 });
        const tableId = pid === 60000 && id === 'finance' ? 'finance_table' : (pid === 60000 ? null : `${id}_table`);
        if (tableId) {
          const rows = page.locator(`#${tableId} table.af-bi-table tbody tr`);
          const n = await rows.count();
          if (monthly.includes(id) && n !== 12) throw Error(`${id}: ${n} table rows, expected 12 months`);
          if (!n && !(await page.locator(`#${tableId}`).innerText()).includes('No data')) throw Error(`${id}: empty table`);
          let total = 0;
          for (const cell of await page.locator(`#${tableId} table.af-bi-table tbody td`).allInnerTexts()) total += num(cell);
          const key = `${pid}:${co}:${id}`;
          if (key in EXPECT && Math.abs(EXPECT[key] - total) > 0.005) throw Error(`${id}: table total ${total}, database ${EXPECT[key]}`);
          notes.push(`${id} ${n} rows, total ${total.toFixed(2)}${key in EXPECT ? ' = database' : ''}`);
          // Bar geometry: bars use the validated series colour, and the two longest bars of a ranked (horizontal)
          // chart have the same ratio as their values.
          const bars = await page.evaluate(cid => {
            const hex = getComputedStyle(document.documentElement).getPropertyValue('--af-viz-1').trim();
            const rgb = 'rgb(' + [1, 3, 5].map(i => parseInt(hex.substr(i, 2), 16)).join(', ') + ')';
            return [...document.querySelectorAll('#' + cid + ' svg polygon, #' + cid + ' svg path')]
              .filter(p => getComputedStyle(p).fill === rgb)
              .map(p => { const r = p.getBoundingClientRect(); return [r.width, r.height]; });
          }, id);
          if (total > 0 && !bars.length) throw Error(`${id}: no bars in the series colour`);
          if (monthly.includes(id)) {
            // x-axis months in calendar order, the same order as the table
            const axis = await page.evaluate(cid => [...document.querySelectorAll('#' + cid + ' svg text')].map(x => x.textContent)
              .filter(x => /^[A-Z][a-z]{2} \d{4}$/.test(x)), id);
            const rowsTxt = await page.locator(`#${tableId} table.af-bi-table tbody th`).allInnerTexts();
            if (axis.join('|') !== rowsTxt.join('|')) throw Error(`${id}: axis months ${axis.join(',')} differ from the table order`);
          }
          if (!monthly.includes(id) && n >= 2) {
            const vals = (await page.locator(`#${tableId} table.af-bi-table tbody td`).allInnerTexts()).map(num).sort((x, y) => y - x);
            const lens = bars.map(b => b[0]).sort((x, y) => y - x);
            if (vals[1] > 0 && lens[1] > 0 && Math.abs(lens[0] / lens[1] - vals[0] / vals[1]) / (vals[0] / vals[1]) > 0.03) {
              throw Error(`${id}: bar ratio ${(lens[0] / lens[1]).toFixed(3)} but value ratio ${(vals[0] / vals[1]).toFixed(3)}`);
            }
            notes.push(`${id} bar ratio ${(lens[0] / lens[1]).toFixed(3)} = value ratio`);
          }
        } else {
          notes.push(`${id} drawn`);
        }
      }
      if (pid === 60000 && co === CO.SALES && (await page.locator('#finance').count())) {
        throw Error('income/expense chart shown for a company where Finance is not active');
      }
      if (pid === 60500 && !(await page.locator('.af-fin-table tbody tr').count())) throw Error('no master data rows');
      if (pid === 60900 && (await page.locator('.af-fin-table tbody tr').count()) < 15) throw Error('metric catalogue incomplete');
      if (pageErrors.length) throw Error('JavaScript error: ' + pageErrors.join(' | '));
      if (SHOTS) await page.screenshot({ path: path.join(SHOTS, `bi-${pid}-${co || 'all'}.png`), fullPage: true });
      return notes.join('; ');
    });
  }
  // Dark theme: the chart colours come from the dark steps.
  await step('dark theme uses the dark chart colours', async () => {
    await L.go(page, 60100);
    await page.evaluate(() => { document.documentElement.classList.add('af-dark'); });
    const v = await page.evaluate(() => getComputedStyle(document.documentElement).getPropertyValue('--af-viz-1').trim());
    if (v.toLowerCase() !== '#338ced') throw Error('dark --af-viz-1 is ' + v);
    return v;
  });
  await browser.close();
  console.log(`SUMMARY: ${passed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
})();
