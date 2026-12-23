// End-to-end Inventory workflows through the browser, on the synthetic AFPDEMO company only
// (load P60 and I60 demo data first). Every step uses the real pages and dialogs; the records created are
// persistent synthetic development data.
//   1. Stock adjustment: create -> line -> submit -> approval inbox -> approve -> post -> ledger + availability
//   2. Material issue: create -> line -> submit -> post (no approval) -> print -> reverse (draft reversal)
//   3. Stock transfer: create -> line -> submit -> post (dispatch) -> partial receipt -> receive the rest
//   4. Stock count: start item count -> enter count -> submit -> post variances -> approve -> post adjustment
//   5. Reservation: reserve -> allocate -> release
//   6. Scan and find: barcode lookup opens the item availability page
//   7. CSV export of stock availability; mobile viewport and dark theme render without errors
// Environment: see purlib.js (AF_PUR_BASE, AF_PUR_APP, AF_PUR_USER, AF_TEST_SECRETS). Local endpoints only.
const { chromium } = require('playwright');
const fs = require('fs');
const L = require('./purlib');

const CO = /\(AFPDEMO\)/;
const WH = /^WH-MAIN/;
const WH2 = /^WH-BR2/;
const PAPER = /^OF-PAPER-A4/;
const CAB = /^FG-CAB-01/;
const stamp = new Date().toISOString().replace(/\D/g, '').slice(0, 14);
const results = [];

async function step(name, fn) {
  const t = Date.now();
  try {
    const info = await fn();
    results.push({ name, ok: true, info: info || '' });
    console.log(`PASS ${name}${info ? ' :: ' + info : ''} (${Date.now() - t} ms)`);
  } catch (e) {
    results.push({ name, ok: false, info: String(e.message || e).slice(0, 600) });
    console.log(`FAIL ${name} :: ${String(e.message || e).slice(0, 600)}`);
    throw e;
  }
}

async function status(page) {
  return page.evaluate(() => (document.querySelector('.af-doc-summary') || {}).innerText || '');
}
async function expectStatus(page, re) {
  const s = await status(page);
  if (!re.test(s)) throw Error(`status ${re} expected, summary: ${s.replace(/\s+/g, ' ').slice(0, 200)}`);
}

async function newDoc(page, type, ref, { to, purpose, reason } = {}) {
  await L.go(page, 40303);
  await L.sel(page, 'P40303_COMPANY_ID', CO);
  await L.sel(page, 'P40303_DOC_TYPE', type);
  await L.sel(page, 'P40303_WAREHOUSE_ID', WH);
  if (to) await L.sel(page, 'P40303_TO_WAREHOUSE_ID', to);
  if (purpose) await L.sel(page, 'P40303_PURPOSE', purpose);
  if (reason) await L.fill(page, 'P40303_REASON_CODE', reason);
  await L.fill(page, 'P40303_REFERENCE', ref);
  await L.submit(page, page, 'Create document');
  const id = await L.val(page, 'P40301_DOC_ID');
  if (!id) throw Error('document not created');
  return { id, no: await L.display(page, 'P40301_DOC_NO') };
}

async function addLine(page, item, qty, { toLoc, cost } = {}) {
  const frame = await L.openDialog(page, L.button(page, 'Add line'));
  await L.sel(frame, 'P40302_ITEM_ID', item);
  await frame.waitForTimeout(800);   // base unit is filled in from the item
  if (!(await L.val(frame, 'P40302_UNIT_ID'))) throw Error('unit not defaulted from the item');
  await L.fill(frame, 'P40302_QUANTITY', qty);
  if (toLoc) await L.sel(frame, 'P40302_TO_LOCATION_ID', toLoc);
  if (cost !== undefined) await L.fill(frame, 'P40302_UNIT_COST', cost);
  await L.dialogAction(page, frame, 'Create');
}

async function approveInInbox(page, docNo) {
  await L.go(page, 40002);
  await L.searchReport(page, docNo);
  const row = page.locator('tr').filter({ hasText: docNo });
  if (!(await row.count())) throw Error('no approval task for ' + docNo);
  const frame = await L.openDialog(page, row.first().locator('a').first());
  await L.fill(frame, 'P40003_COMMENTS', 'Browser test approval');
  await L.dialogAction(page, frame, 'Approve', { reload: false });
}

async function openDoc(page, docNo) {
  // Opened from the documents list: the record link carries the session-state checksum.
  await L.go(page, 40300);
  await L.searchReport(page, docNo);
  const link = await L.openRow(page, docNo);
  await Promise.all([page.waitForEvent('load'), link.click()]);
  await L.settle(page);
  await L.assertNoError(page, 'open ' + docNo);
}

async function freeQty(page, itemCode, whCode) {
  // Availability: read the free quantity of the item in the warehouse from the stock availability report.
  await L.go(page, 40200);
  await L.searchReport(page, itemCode);
  return page.evaluate(([item, wh]) => {
    const row = [...document.querySelectorAll('table.a-IRR-table tr')].find(r => r.querySelector('td') && r.innerText.includes(item) && r.innerText.includes(wh));
    const th = [...document.querySelectorAll('table.a-IRR-table th')].find(h => h.innerText.trim() === 'Free');
    const cell = row && th && row.querySelector(`td[headers="${th.id}"]`);
    return cell ? Number(cell.innerText.trim().replace(/,/g, '')) : null;
  }, [itemCode, whCode]);
}

(async () => {
  const browser = await chromium.launch();
  const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, acceptDownloads: true });
  const page = await context.newPage();
  const jsErrors = [];
  page.on('pageerror', e => jsErrors.push(String(e).slice(0, 200)));
  page.on('dialog', d => d.accept());
  const ctx = {};
  try {
    await step('sign in', () => L.signIn(page).then(() => ''));

    await step('1 adjustment with approval', async () => {
      const before = await freeQty(page, 'OF-PAPER-A4', 'WH-MAIN');
      const d = await newDoc(page, /^Stock adjustment/, 'E2E-ADJ-' + stamp, { reason: 'FOUND' });
      await addLine(page, PAPER, 3, { toLoc: /A-01/, cost: 4.2 });
      await L.submit(page, page, 'Submit', { confirm: true });
      await expectStatus(page, /Submitted/i);
      await approveInInbox(page, d.no);
      await openDoc(page, d.no);
      await expectStatus(page, /Approved/i);
      await L.submit(page, page, 'Post', { confirm: true });
      await expectStatus(page, /Posted/i);
      const moves = await page.locator('table.a-IRR-table').filter({ hasText: 'OF-PAPER-A4' }).count();
      if (!moves) throw Error('no ledger moves shown');
      const after = await freeQty(page, 'OF-PAPER-A4', 'WH-MAIN');
      if (before === null || after === null || Math.abs(after - before - 3) > 1e-6) throw Error(`free quantity ${before} -> ${after}, expected +3`);
      return `${d.no} posted; free ${before} -> ${after}`;
    });

    await step('2 material issue, print and reversal', async () => {
      const d = await newDoc(page, /^Material issue/, 'E2E-ISS-' + stamp, { purpose: 'Consumption' });
      await addLine(page, PAPER, 2);
      await L.submit(page, page, 'Submit', { confirm: true });
      await expectStatus(page, /Approved/i);
      await L.submit(page, page, 'Post', { confirm: true });
      await expectStatus(page, /Posted/i);
      // Print preview (opens the print page in the same tab).
      const link = page.locator('a,button').filter({ hasText: /^\s*Print\s*$/ }).first();
      await Promise.all([page.waitForEvent('load'), link.click()]);
      await L.settle(page);
      await L.assertNoError(page, 'print');
      const txt = await page.evaluate(() => document.body.innerText);
      if (!txt.includes(d.no)) throw Error('print page does not show ' + d.no);
      await openDoc(page, d.no);
      await page.fill('#P40301_ACTION_NOTE', 'Browser test reversal');
      await L.submit(page, page, 'Reverse', { confirm: true });
      await expectStatus(page, /Draft/i);
      const rev = await L.display(page, 'P40301_DOC_NO');
      return `${d.no} posted and printed; reversal ${rev} created as draft`;
    });

    await step('3 transfer with partial receipt', async () => {
      const d = await newDoc(page, /^Stock transfer/, 'E2E-TRF-' + stamp, { to: WH2, purpose: 'Replenishment' });
      await addLine(page, PAPER, 10);
      await L.submit(page, page, 'Submit', { confirm: true });
      await L.submit(page, page, 'Post', { confirm: true });
      await expectStatus(page, /Dispatched/i);
      let frame = await L.openDialog(page, page.locator('a,button').filter({ hasText: /Receive transfer/ }).first());
      await L.fill(frame, 'P40304_QTY', 4);
      await L.dialogAction(page, frame, 'Receive');
      await expectStatus(page, /Partially received/i);
      frame = await L.openDialog(page, page.locator('a,button').filter({ hasText: /Receive transfer/ }).first());
      await L.dialogAction(page, frame, 'Receive');
      await expectStatus(page, /Received/i);
      return `${d.no} dispatched, received 4 then 6`;
    });

    await step('4 item count with variance approval', async () => {
      await L.go(page, 40601);
      await L.sel(page, 'P40601_COMPANY_ID', CO);
      await L.sel(page, 'P40601_WAREHOUSE_ID', WH);
      await L.sel(page, 'P40601_TYPE', /One item/);
      await L.sel(page, 'P40601_MODE', /snapshot/i);
      await page.evaluate(() => apex.item('P40601_BLIND').setValue('N'));
      await L.sel(page, 'P40601_ITEM_ID', CAB);
      await L.submit(page, page, 'Start count');
      const countId = await L.val(page, 'P40602_COUNT_ID');
      const rows = page.locator('table.a-IRR-table tr').filter({ hasText: 'FG-CAB-01' });
      const n = await rows.count();
      if (!n) throw Error('count sheet is empty');
      for (let i = 0; i < n; i++) {
        const r = page.locator('table.a-IRR-table tr').filter({ hasText: 'FG-CAB-01' }).nth(i);
        const expected = await r.evaluate(tr => {
          const th = [...document.querySelectorAll('table.a-IRR-table th')].find(h => h.innerText.trim() === 'Expected');
          const td = th && tr.querySelector(`td[headers="${th.id}"]`);
          return td ? Number(td.innerText.trim().replace(/,/g, '')) : NaN;
        });
        if (Number.isNaN(expected)) throw Error('expected quantity not shown on a non-blind count');
        const frame = await L.openDialog(page, r.locator('a').first());
        await L.fill(frame, 'P40603_QTY', i === 0 ? expected + 1 : expected);
        await L.dialogAction(page, frame, 'Save count');
      }
      await L.submit(page, page, 'Submit count', { confirm: true });
      await L.submit(page, page, 'Post variances', { confirm: true });
      // Posting the variances creates a stock adjustment, opened on the document page.
      const adjId = await L.val(page, 'P40301_DOC_ID');
      if (!adjId) throw Error('variance adjustment not opened');
      const adjNo = await L.display(page, 'P40301_DOC_NO');
      if (/Submitted/i.test(await status(page))) {
        await approveInInbox(page, adjNo);
        await openDoc(page, adjNo);
      }
      if (/Approved/i.test(await status(page))) await L.submit(page, page, 'Post', { confirm: true });
      await expectStatus(page, /Posted/i);
      return `count ${countId}: ${n} line(s), variance +1 posted by ${adjNo}`;
    });

    await step('5 reservation allocate and release', async () => {
      await L.go(page, 40501);
      await L.sel(page, 'P40501_COMPANY_ID', CO);
      await L.sel(page, 'P40501_ITEM_ID', PAPER);
      await L.sel(page, 'P40501_WAREHOUSE_ID', WH);
      await L.fill(page, 'P40501_QTY', 5);
      await L.fill(page, 'P40501_REF', 'E2E-RES-' + stamp);
      await L.submit(page, page, 'Reserve');
      const id = await L.val(page, 'P40502_RESERVATION_ID');
      if (!id) throw Error('reservation not opened');
      await L.submit(page, page, 'Allocate');
      const s1 = await status(page);
      if (!/Allocated/i.test(s1)) throw Error('not allocated: ' + s1.replace(/\s+/g, ' ').slice(0, 200));
      await L.submit(page, page, 'Release', { confirm: true });
      const s2 = await status(page);
      if (!/Released/i.test(s2)) throw Error('not released: ' + s2.replace(/\s+/g, ' ').slice(0, 200));
      return `reservation ${id} allocated and released`;
    });

    await step('6 scan and find by barcode', async () => {
      await L.go(page, 40001);
      await page.fill('#P40001_CODE', '2990000000017');
      await L.submit(page, page, 'Find');
      const result = await page.locator('.af-callout').first().innerText();
      if (!/OF-PAPER-A4/.test(result)) throw Error('scan result: ' + result);
      await Promise.all([page.waitForEvent('load'), page.locator('.af-callout a').filter({ hasText: 'Open' }).first().click()]);
      await L.settle(page);
      await L.assertNoError(page, 'scan result link');
      const pid = await page.evaluate(() => apex.env.APP_PAGE_ID);
      if (String(pid) !== '40201') throw Error('scan did not open item availability (page ' + pid + ')');
      const txt = await page.evaluate(() => document.body.innerText);
      if (!txt.includes('OF-PAPER-A4')) throw Error('item availability does not show the scanned item');
      return 'barcode 2990000000017 -> OF-PAPER-A4 availability';
    });

    await step('7 CSV export of availability', async () => {
      await L.go(page, 40200);
      await page.locator('button.a-IRR-button--actions:visible').first().click();
      await page.getByRole('menuitem', { name: /Download/ }).click();
      const dlg = page.locator('.ui-dialog:visible');
      await dlg.waitFor({ timeout: 20000 });
      const csv = dlg.locator('[data-format="CSV"], label:has-text("CSV"), a:has-text("CSV")').first();
      if (await csv.count()) await csv.click();
      const [dl] = await Promise.all([page.waitForEvent('download', { timeout: 60000 }),
                                      dlg.getByRole('button', { name: /Download/ }).click()]);
      const file = await dl.path();
      const body = fs.readFileSync(file, 'utf8');
      if (!/OF-PAPER-A4/.test(body)) throw Error('CSV does not contain the demo item');
      return `${dl.suggestedFilename()} (${body.split('\n').length} lines)`;
    });

    await step('9 Purchase receipt waiting for a batch: complete and post the inventory receipt', async () => {
      // Needs a draft goods receipt created from Purchase (t_purchase_flow.js receives batch-tracked steel without a batch).
      await L.go(page, 40312);
      const row = page.locator('table.a-IRR-table tr').filter({ hasText: /DRAFT/ }).first();
      if (!(await row.count())) throw Error('SKIPPED: no draft goods receipt from Purchase; run t_purchase_flow.js first');
      await Promise.all([page.waitForEvent('load'), row.locator('a').first().click()]);
      await L.settle(page);
      const no = await L.display(page, 'P40301_DOC_NO');
      const summary = await page.evaluate(() => (document.querySelector('.af-doc-summary') || {}).parentElement?.innerText || '');
      if (!/batch/i.test(summary)) throw Error('no batch warning on the draft: ' + summary.replace(/\s+/g, ' ').slice(0, 200));
      const lines = page.locator('table.a-IRR-table tr').filter({ hasText: 'RM-STL-304' });
      const frame = await L.openDialog(page, lines.first().locator('a').first());
      await L.fill(frame, 'P40302_BATCH_NO', 'HT-E2E-' + stamp.slice(-6));
      await L.dialogAction(page, frame, 'Save');
      await L.submit(page, page, 'Submit', { confirm: true });
      if (/Submitted/i.test(await status(page))) { await approveInInbox(page, no); await openDoc(page, no); }
      await L.submit(page, page, 'Post', { confirm: true });
      await expectStatus(page, /Posted/i);
      const moves = await page.locator('table.a-IRR-table').filter({ hasText: 'RM-STL-304' }).count();
      if (!moves) throw Error('no ledger moves after posting');
      return `${no} completed with a batch and posted`;
    });

    await step('8 mobile viewport and dark theme', async () => {
      const m = await browser.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true, colorScheme: 'dark' });
      const mp = await m.newPage();
      const errs = [];
      mp.on('pageerror', e => errs.push(String(e).slice(0, 200)));
      const sess = L.session();
      for (const pid of [40000, 40001, 40200, 40401, 40402, 40403, 40602]) {
        await mp.context().addCookies(await context.cookies());
        await mp.goto(`${L.BASE}/f?p=${L.APP}:${pid}:${sess}`, { waitUntil: 'domcontentloaded' });
        await L.settle(mp);
        await L.assertNoError(mp, `mobile ${pid}`);
        const over = await mp.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
        if (over > 8) throw Error(`page ${pid} scrolls sideways by ${over}px on a phone`);
      }
      const camera = await mp.goto(`${L.BASE}/f?p=${L.APP}:40001:${sess}`).then(() => mp.locator('text=/camera/i').count());
      await m.close();
      if (errs.length) throw Error('JS errors: ' + errs.join(' | '));
      return `7 pages at 390px in dark colour scheme; camera control present: ${camera > 0}`;
    });
  } catch (e) {
    // reported by step()
  }
  if (jsErrors.length) console.log('JS errors: ' + [...new Set(jsErrors)].join(' | '));
  const bad = results.filter(r => !r.ok);
  console.log(`SUMMARY: ${results.length - bad.length} passed, ${bad.length} failed`);
  await browser.close();
  process.exit(bad.length ? 1 : 0);
})();
