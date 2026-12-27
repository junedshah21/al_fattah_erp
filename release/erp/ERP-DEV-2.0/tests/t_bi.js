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

// page, company, charts: [region id, form, table region id or null]. Forms: line (12 months), funnel (stages),
// rank (horizontal bars, longest first), bucket (vertical bars in a fixed order).
const PAGES = [
  [60000, CO.SALES, [['sales', 'line', null], ['purchase', 'line', null], ['stock', 'line', null]]],
  [60100, CO.SALES, [['monthly', 'line', 'monthly_table'], ['funnel', 'funnel', 'funnel_table'], ['customers', 'rank', 'customers_table']]],
  [60200, CO.PURCHASE, [['monthly', 'line', 'monthly_table'], ['funnel', 'funnel', 'funnel_table'], ['suppliers', 'rank', 'suppliers_table']]],
  [60300, CO.PURCHASE, [['movement', 'line', 'movement_table'], ['warehouses', 'rank', 'warehouses_table'], ['categories', 'rank', 'categories_table']]],
  [60400, CO.FINANCE, [['monthly', 'line', 'monthly_table'], ['receivables', 'bucket', 'receivables_table'], ['payables', 'bucket', 'payables_table']]],
  [60000, CO.FINANCE, [['sales', 'line', null], ['finance', 'line', 'finance_table']]],
  [60500, CO.PURCHASE, []],
  [60900, null, []],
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
      for (const [id, form, tableId] of charts) {
        const svg = page.locator(`#${id} svg`).first();
        await svg.waitFor({ state: 'visible', timeout: 30000 });
        // marks drawn in the first series colour (fill for bars and funnel slices, stroke for lines)
        const marks = await page.evaluate(([cid, form]) => {
          const hex = getComputedStyle(document.documentElement).getPropertyValue('--af-viz-1').trim();
          const rgb = 'rgb(' + [1, 3, 5].map(i => parseInt(hex.substr(i, 2), 16)).join(', ') + ')';
          const els = [...document.querySelectorAll('#' + cid + ' svg polygon, #' + cid + ' svg path, #' + cid + ' svg polyline')];
          const lines = els.filter(p => getComputedStyle(p).stroke === rgb && getComputedStyle(p).fill === 'none').length;
          const fills = els.filter(p => getComputedStyle(p).fill === rgb).map(p => { const r = p.getBoundingClientRect(); return [r.width, r.height]; });
          return { lines, fills };
        }, [id, form]);
        if (!tableId) {
          if (form === 'line' && !marks.lines) throw Error(`${id}: no line in the series colour`);
          notes.push(`${id} ${form} drawn`);
          continue;
        }
        const rows = page.locator(`#${tableId} table.af-bi-table tbody tr`);
        const n = await rows.count();
        if (form === 'line' && n !== 12) throw Error(`${id}: ${n} table rows, expected 12 months`);
        if (!n && !(await page.locator(`#${tableId}`).innerText()).includes('No data')) throw Error(`${id}: empty table`);
        let total = 0;
        const cells = (await page.locator(`#${tableId} table.af-bi-table tbody td`).allInnerTexts()).map(num);
        for (const x of cells) total += x;
        const key = `${pid}:${co}:${id}`;
        if (key in EXPECT && Math.abs(EXPECT[key] - total) > 0.005) throw Error(`${id}: table total ${total}, database ${EXPECT[key]}`);
        notes.push(`${id} ${form}: ${n} rows, total ${total.toFixed(2)}${key in EXPECT ? ' = database' : ''}`);
        if (form === 'line') {
          if (total > 0 && !marks.lines) throw Error(`${id}: no line in the series colour`);
          // a narrow chart wraps "Jan 2026" into two text nodes: read the month labels from the joined axis text
          const axis = await page.evaluate(cid => [...document.querySelectorAll('#' + cid + ' svg text')].map(x => x.textContent)
            .join(' ').match(/[A-Z][a-z]{2} \d{4}/g) || [], id);
          const rowsTxt = await page.locator(`#${tableId} table.af-bi-table tbody th`).allInnerTexts();
          if (axis.join('|') !== rowsTxt.join('|')) throw Error(`${id}: axis months ${axis.join(',')} differ from the table order`);
        }
        if (form === 'funnel') {
          const stages = cells.filter(x => x > 0).length;
          if (marks.fills.length < stages) throw Error(`${id}: ${marks.fills.length} slices for ${stages} non-empty stages`);
          notes.push(`${id} ${stages} slices`);
        }
        if ((form === 'rank' || form === 'bucket') && total > 0) {
          if (!marks.fills.length) throw Error(`${id}: no bars in the series colour`);
          const vals = cells.filter(x => x > 0).sort((x, y) => y - x);
          const lens = marks.fills.map(b => (form === 'rank' ? b[0] : b[1])).sort((x, y) => y - x);
          if (vals.length >= 2 && Math.abs(lens[0] / lens[1] - vals[0] / vals[1]) / (vals[0] / vals[1]) > 0.03) {
            throw Error(`${id}: bar ratio ${(lens[0] / lens[1]).toFixed(3)} but value ratio ${(vals[0] / vals[1]).toFixed(3)}`);
          }
          if (vals.length >= 2) notes.push(`${id} bar ratio ${(lens[0] / lens[1]).toFixed(3)} = value ratio`);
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
  // Drill-down: a table label and a chart point open the record they show.
  await step('drill-down: top customer in the table opens Customer 360 for that customer', async () => {
    await L.go(page, 60100);
    await L.sel(page, 'P60100_COMPANY_ID', new RegExp(`\\(${CO.SALES}\\)`));
    await L.submit(page, page, 'Show');
    const a = page.locator('#customers_table table.af-bi-table tbody th a').first();
    const name = (await a.innerText()).trim();
    await a.click();
    await L.settle(page);
    await L.assertNoError(page, 'Customer 360');
    const sel = await page.locator('#P20001_CUSTOMER_ID option:checked').innerText();
    if (!sel.includes(name.replace(/ \(synthetic\)$/, ''))) throw Error(`opened ${sel} for ${name}`);
    return `${name} -> Customer 360`;
  });
  await step('drill-down: a bar of the top customers chart opens Customer 360', async () => {
    await L.go(page, 60100);
    await L.sel(page, 'P60100_COMPANY_ID', new RegExp(`\\(${CO.SALES}\\)`));
    await L.submit(page, page, 'Show');
    await page.locator('#customers svg').first().waitFor();
    await page.locator('#customers').scrollIntoViewIfNeeded();
    const bar = await page.evaluate(() => {
      const hex = getComputedStyle(document.documentElement).getPropertyValue('--af-viz-1').trim();
      const rgb = 'rgb(' + [1, 3, 5].map(i => parseInt(hex.substr(i, 2), 16)).join(', ') + ')';
      const b = [...document.querySelectorAll('#customers svg path, #customers svg polygon')].filter(p => getComputedStyle(p).fill === rgb)
        .map(p => p.getBoundingClientRect()).sort((x, y) => y.width - x.width)[0];
      return { x: b.left + b.width / 2, y: b.top + b.height / 2 };
    });
    await Promise.all([page.waitForURL(/20001|customer-360/i, { timeout: 15000 }), page.mouse.click(bar.x, bar.y)]);
    await L.settle(page);
    await L.assertNoError(page, 'Customer 360 from chart');
    return 'opened ' + (await page.locator('h1').first().innerText());
  });
  await step('drill-down: a month of the income chart table opens the Profit and loss of that month', async () => {
    await L.go(page, 60400);
    await L.sel(page, 'P60400_COMPANY_ID', new RegExp(`\\(${CO.FINANCE}\\)`));
    await L.submit(page, page, 'Show');
    const a = page.locator('#monthly_table table.af-bi-table tbody th a').last();
    const month = (await a.innerText()).trim();
    await a.click();
    await L.settle(page);
    await L.assertNoError(page, 'Profit and loss');
    const [from, to] = await page.evaluate(() => [apex.item('P50803_DATE_FROM').getValue(), apex.item('P50803_DATE_TO').getValue()]);
    // the period is the first to the last day of that month, whatever the date format
    const d = new Date(Date.UTC(new Date(month + ' 1').getFullYear(), new Date(month + ' 1').getMonth(), 1));
    const last = new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth() + 1, 0)).getUTCDate();
    const mon = d.toLocaleString('en', { month: 'short', timeZone: 'UTC' }), yr = String(d.getUTCFullYear());
    const has = (s, day) => s.includes(yr) && (s.toLowerCase().includes(mon.toLowerCase())
      || s.includes(String(d.getUTCMonth() + 1).padStart(2, '0'))) && new RegExp('(^|\\D)0?' + day + '(\\D|$)').test(s.replace(yr, ''));
    if (!has(from, 1) || !has(to, last)) throw Error(`${month}: ${from} to ${to}`);
    return `${month} -> ${from} to ${to}`;
  });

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
