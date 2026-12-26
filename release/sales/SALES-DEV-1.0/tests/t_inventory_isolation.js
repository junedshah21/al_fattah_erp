// Browser company-isolation and authorization test for Inventory with two separate synthetic users
// (local isolated QA instance only, on the QA copy AF_PUR_APP=965858 built by make_qa_multiuser_copy.py).
// Fixtures: purchase_isolation_fixture.sql then inventory_isolation_fixture.sql (companies AFPQAN / AFPQAS,
// users QA_NORTH / QA_SOUTH with Inventory grants in their own company only).
//   1. Each user sees only its own company's stock, documents, warehouses, items, approvals and audit rows
//   2. Company select lists offer only the user's own company
//   3. Another company's document cannot be opened with its link, nor printed by URL
//   4. Scanning another company's barcode finds nothing
//   5. A tampered select-list value (another company's warehouse or company) is refused
//   6. The AI preview cannot be pointed at another company
//   7. Self-approval is off by default: a user cannot approve its own stock adjustment
const { chromium } = require('playwright');
const L = require('./purlib');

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
const refused = txt => /checksum|session state protection|not authorized|not in your companies|not have access|session has ended|no data found|not available to you/i.test(txt);
const USERS = {
  north: { user: 'QA_NORTH', pwFile: 'qa_north_pw', company: 'QA North Trading (synthetic)' },
  south: { user: 'QA_SOUTH', pwFile: 'qa_south_pw', company: 'QA South Industries (synthetic)' },
};
const FOREIGN = /QA South Industries|AFPQAS|QAS-STK|QA-INV-ADJ-AFPQAS|Purchase Demo|OF-PAPER-A4|WH-MAIN|WH-BR2/;

(async () => {
  if (L.APP === '165858') throw Error('Run on the QA copy (AF_PUR_APP=965858): 165858 admits only its owner account.');
  const browser = await chromium.launch();
  const info = {};

  {
    const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 } });
    const page = await ctx.newPage();
    await L.signIn(page, USERS.south);
    await check('South sees its own adjustment and opening stock', async () => {
      await L.go(page, 40300);
      const txt = await page.locator('.a-IRR').first().innerText();
      if (!/Stock Adjustment/.test(txt) || !/Opening Stock/.test(txt) || !/QA_SOUTH/.test(txt)) throw Error('own documents not listed');
      const href = await page.locator('.a-IRR tr').filter({ hasText: 'Stock Adjustment' }).locator('td a').first().getAttribute('href');
      info.southDocUrl = new URL(href, page.url()).href;
      info.southSession = L.session();
      info.southDocId = (href.match(/p40301_doc_id=(\d+)/i) || [])[1];
      return 'document ' + info.southDocId;
    });
    await check('South ids for tampering: company and warehouse', async () => {
      await L.go(page, 40303);
      const co = await page.locator('#P40303_COMPANY_ID option').evaluateAll(os => os.filter(o => o.value).map(o => [o.value, o.text]));
      if (co.length !== 1 || !co[0][1].startsWith(USERS.south.company)) throw Error(JSON.stringify(co));
      info.southCompanyId = co[0][0];
      await L.sel(page, 'P40303_COMPANY_ID', /QA South/);
      const wh = await page.locator('#P40303_WAREHOUSE_ID option').evaluateAll(os => os.filter(o => o.value).map(o => [o.value, o.text]));
      info.southWarehouseId = wh[0][0];
      return `company ${info.southCompanyId}, warehouse ${info.southWarehouseId}`;
    });
    await ctx.close();
  }

  const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 } });
  const page = await ctx.newPage();
  const jsErrors = [];
  page.on('pageerror', e => jsErrors.push(String(e.message || e)));
  await L.signIn(page, USERS.north);
  const north = L.session();

  for (const [pid, what] of [[40000, 'home'], [40200, 'stock availability'], [40203, 'stock ledger'], [40300, 'documents'],
                             [40002, 'approval inbox'], [40101, 'items'], [40109, 'warehouses'], [40111, 'locations'],
                             [40117, 'Inventory access'], [40119, 'settings'], [40210, 'valuation'], [40500, 'reservations'],
                             [40600, 'counts'], [40700, 'replenishment'], [40800, 'Purchase integration'], [40907, 'reconciliation'],
                             [40911, 'Finance value events'], [40913, 'audit trail']]) {
    await check(`North sees no other company's data: ${what}`, async () => {
      await L.go(page, pid);
      const txt = await page.locator('main, #main, body').first().innerText();
      const m = txt.match(FOREIGN);
      if (m) throw Error('foreign data visible: ' + m[0]);
      if (pid === 40300 && !/QA_NORTH/.test(txt)) throw Error('own documents missing');
      if (/QA_SOUTH|AFERP_DEV_OWNER/.test(txt)) throw Error('documents of other users visible');
      return pid === 40300 ? 'own documents listed' : 'none';
    });
  }

  await check('North company select lists contain only its own company', async () => {
    const out = [];
    for (const [pid, id] of [[40303, 'P40303_COMPANY_ID'], [40501, 'P40501_COMPANY_ID'], [40601, 'P40601_COMPANY_ID'], [40121, 'P40121_COMPANY']]) {
      await L.go(page, pid);
      const opts = await page.locator('#' + id + ' option').evaluateAll(os => os.filter(o => o.value).map(o => o.text));
      if (opts.length !== 1 || !opts[0].startsWith(USERS.north.company)) throw Error(`${id}: ${JSON.stringify(opts)}`);
      out.push(pid);
    }
    return 'pages ' + out.join(', ');
  });

  await check("North cannot open South's document with South's link", async () => {
    await page.goto(info.southDocUrl.replace(info.southSession, north), { waitUntil: 'domcontentloaded' });
    const body = await page.locator('body').innerText();
    if (/QAS-STK|QA_SOUTH/.test(body)) throw Error('South document shown');
    if (!refused(body)) throw Error('no refusal shown: ' + body.slice(0, 200));
    return 'refused';
  });

  await check("North cannot print South's document by URL", async () => {
    await page.goto(`${L.BASE}/f?p=${L.APP}:40950:${north}::NO::P40950_DOC_TYPE,P40950_DOC_ID:STOCK_ADJUSTMENT,${info.southDocId}`,
                    { waitUntil: 'domcontentloaded' });
    const body = await page.locator('body').innerText();
    if (/QAS-STK|QA_SOUTH|QA South/.test(body)) throw Error('South document printed');
    if (!refused(body)) throw Error('no refusal: ' + body.slice(0, 200));
    return 'refused';
  });

  await check("Scanning South's barcode finds nothing for North", async () => {
    await L.go(page, 40001);
    await page.fill('#P40001_CODE', 'QA-BC-AFPQAS');
    await L.submit(page, page, 'Find');
    const txt = await page.locator('.af-callout').first().innerText();
    if (!/Nothing in your companies/.test(txt)) throw Error('scan result: ' + txt);
    await page.fill('#P40001_CODE', 'QA-BC-AFPQAN');
    await L.submit(page, page, 'Find');
    const own = await page.locator('.af-callout').first().innerText();
    if (!/QAN-STK/.test(own)) throw Error('own barcode not found: ' + own);
    return 'foreign: nothing; own: found';
  });

  await check("North cannot create a document in South's warehouse by tampering the select list", async () => {
    await L.go(page, 40303);
    await L.sel(page, 'P40303_DOC_TYPE', /^Stock adjustment/);
    await page.evaluate(id => {
      const s = document.getElementById('P40303_WAREHOUSE_ID');
      const o = document.createElement('option'); o.value = id; o.text = 'tampered'; s.appendChild(o); s.value = id;
    }, info.southWarehouseId);
    const res = await L.submit(page, page, 'Create document', { frame: true });
    const id = await L.val(page, 'P40301_DOC_ID').catch(() => '');
    if (id) throw Error('document created: ' + id);
    const body = await page.locator('body').innerText();
    if (!/not in the list of values|invalid|not authorized|not have access|warehouse/i.test(body + JSON.stringify(res || ''))) throw Error('no refusal');
    return 'refused';
  });

  await check('North cannot query South through the AI preview by changing the submitted company', async () => {
    await L.go(page, 40121);
    const tools = await page.locator('#P40121_TOOL option').evaluateAll(os => os.filter(o => o.value).map(o => o.value));
    await page.selectOption('#P40121_TOOL', tools[0]);
    await page.evaluate(id => {
      const s = document.getElementById('P40121_COMPANY');
      const o = document.createElement('option'); o.value = id; o.text = 'tampered'; s.appendChild(o); s.value = id;
    }, info.southCompanyId);
    const res = await L.submit(page, page, 'Run preview', { frame: true });
    const body = await page.locator('body').innerText();
    const pre = await page.locator('pre.af-json').innerText().catch(() => '');
    if (pre && /\{/.test(pre)) {
      const j = JSON.parse(pre);
      if (j.outcome !== 'DENIED' || (j.rows && j.rows.length)) throw Error('not denied: ' + pre.slice(0, 200));
      return 'DENIED by the database interface';
    }
    if (!/not in the list of values|invalid|not authorized|checksum/i.test(body + JSON.stringify(res || ''))) throw Error('no refusal shown');
    return 'refused by APEX list validation';
  });

  await check("North's own adjustment cannot be approved by North (self-approval off by default)", async () => {
    await L.go(page, 40002);
    const txt = await page.locator('.a-IRR').first().innerText();
    if (!/QA_NORTH|QA-INV-ADJ-AFPQAN|ADJ-/.test(txt)) throw Error('own approval step not in inbox: ' + txt.slice(0, 200));
    const link = await L.openRow(page, 'ADJ-');
    const frame = await L.openDialog(page, link);
    if (await frame.locator('button:visible', { hasText: /^\s*Approve\s*$/ }).count()) throw Error('Approve button offered');
    const ftxt = await frame.locator('body').innerText();
    return /cannot/i.test(ftxt) ? 'no Approve button; segregation notice shown' : 'no Approve button';
  });

  await check('no JavaScript errors', async () => {
    if (jsErrors.length) throw Error([...new Set(jsErrors)].join(' | ').slice(0, 400));
    return '0';
  });

  await browser.close();
  const failed = results.filter(r => !r.ok).length;
  console.log(`SUMMARY: ${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
})().catch(e => { console.log('ABORTED ' + (e.stack || e)); process.exit(2); });
