// Browser company, representative and approval isolation test for Sales with two separate synthetic users
// (local isolated QA instance only, on the QA copy AF_PUR_APP=965858 built by make_qa_multiuser_copy.py).
// Fixtures: purchase_isolation_fixture.sql then sales_isolation_fixture.sql.
//   QA_NORTH: restricted sales representative of AFPQAN; QA_SOUTH: Sales administrator of AFPQAS.
//   1. North sees no data of the other company on any Sales list, report or setup page
//   2. Representative restriction: North sees its own customer, not the other representative's customer or its order
//   3. Company select lists offer only the user's own company
//   4. Another company's customer and quotation cannot be opened with their links, nor printed by URL
//   5. Another representative's customer cannot be opened by changing the link of North's own customer
//   6. A tampered select-list value (another company's customer) is refused when creating a quotation
//   7. A representative has no access to setup, pricing administration or credit decisions
//   8. Self-approval is off: South cannot approve the quotation it submitted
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
const refused = txt => /checksum|session state protection|not authorized|not in your companies|not have access|session has ended|no data found|not available to you|access denied|insufficient privileges/i.test(txt);
const USERS = {
  north: { user: 'QA_NORTH', pwFile: 'qa_north_pw', company: 'QA North Trading (synthetic)' },
  south: { user: 'QA_SOUTH', pwFile: 'qa_south_pw', company: 'QA South Industries (synthetic)' },
};
const FOREIGN = /QA South Industries|AFPQAS|QAS-CUST|QAS-RFQ|QAS-ITEM|AFSDEMO|Western Pump|Deccan Agro|Harbor Fluid|Metro Building|Sunrise Farm|E2E Customer/;
const OTHER_REP = /QAN-OTHER|QAN-OTHER-PO/;

(async () => {
  if (L.APP === '165858') throw Error('Run on the QA copy (AF_PUR_APP=965858): 165858 admits only its owner account.');
  const browser = await chromium.launch();
  const info = {};

  // --- South: collect links and ids for the tampering checks; self-approval.
  {
    const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 } });
    const page = await ctx.newPage();
    page.on('dialog', d => d.accept());
    await L.signIn(page, USERS.south);
    info.southSession = L.session();
    await check('South sees its own customer and quotation', async () => {
      await L.go(page, 20100);
      const href = await page.locator('.a-IRR tr').filter({ hasText: 'QAS-CUST' }).locator('td a').first().getAttribute('href');
      info.southCustomerUrl = new URL(href, page.url()).href;
      info.southCustomerId = (href.match(/p20101_customer_id=(\d+)/i) || [])[1];
      await L.go(page, 20310);
      const qh = await page.locator('.a-IRR tr').filter({ hasText: 'QAS-CUST' }).locator('td a').first().getAttribute('href');
      info.southQuoteUrl = new URL(qh, page.url()).href;
      info.southQuoteId = (qh.match(/p20311_quote_id=(\d+)/i) || [])[1];
      if (!info.southCustomerId || !info.southQuoteId) throw Error('ids not found');
      return `customer ${info.southCustomerId}, quotation ${info.southQuoteId}`;
    });
    await check('South cannot approve the quotation it submitted (self-approval off)', async () => {
      await L.go(page, 20050);
      const row = page.locator('table.a-IRR-table tr').filter({ hasText: /Quotation/i }).first();
      if (!(await row.count())) throw Error('own approval step not in the inbox');
      const frame = await L.openDialog(page, row.locator('a').first());
      if (await frame.locator('button:visible', { hasText: /^\s*Approve\s*$/ }).count()) throw Error('Approve button offered');
      return 'no Approve button';
    });
    await ctx.close();
  }

  // --- North: restricted representative of the other company.
  const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 } });
  const page = await ctx.newPage();
  const jsErrors = [];
  page.on('pageerror', e => jsErrors.push(String(e.message || e)));
  page.on('dialog', d => d.accept());
  await L.signIn(page, USERS.north);
  const north = L.session();

  const pages = [[20000, 'Sales home'], [20001, 'customer 360'], [20050, 'approval inbox'], [20060, 'history'], [20100, 'customers'],
                 [20300, 'enquiries'], [20310, 'quotations'], [20320, 'contracts'], [20400, 'orders'], [20403, 'backorders'],
                 [20406, 'credit control'], [20407, 'exposure'], [20500, 'pick lists'], [20510, 'deliveries'], [20600, 'invoices'],
                 [20610, 'notes'], [20620, 'GST queue'], [20700, 'returns'], [20802, 'commission'], [20810, 'targets'],
                 [20901, 'revenue'], [20902, 'GST summary'], [20903, 'exposure ageing'], [20904, 'sales register'],
                 [20905, 'margin'], [20906, 'dispatch register'], [20907, 'returns analysis'], [20201, 'price lists'],
                 [20211, 'price history']];
  for (const [pid, what] of pages) {
    await check(`North sees no other company's or representative's data: ${what}`, async () => {
      await page.goto(`${L.BASE}/f?p=${L.APP}:${pid}:${north}`, { waitUntil: 'domcontentloaded' });
      await L.settle(page);
      const txt = await page.locator('body').innerText();
      const m = txt.match(FOREIGN) || txt.match(OTHER_REP);
      if (m) throw Error('visible: ' + m[0]);
      const e = await L.errors(page);
      if (e.length && !refused(e.join(' '))) throw Error('error: ' + e.join(' | '));
      if (pid === 20100 && !/QAN-MINE/.test(txt)) throw Error('own customer missing');
      return pid === 20100 ? 'own customer listed, the other representative\'s hidden' : (e.length ? 'refused' : 'none');
    });
  }

  await check('North company select lists contain only its own company', async () => {
    const out = [];
    for (const [pid, id] of [[20107, 'P20107_COMPANY_ID'], [20304, 'P20304_COMPANY_ID'], [20314, 'P20314_COMPANY_ID'], [20408, 'P20408_COMPANY_ID']]) {
      await L.go(page, pid);
      const opts = await page.locator('#' + id + ' option').evaluateAll(os => os.filter(o => o.value).map(o => o.text));
      if (opts.length !== 1 || !opts[0].startsWith(USERS.north.company)) throw Error(`${id}: ${JSON.stringify(opts)}`);
      out.push(pid);
    }
    return 'pages ' + out.join(', ');
  });

  await check('North customer select list offers only its own customer', async () => {
    await L.go(page, 20314);
    await L.sel(page, 'P20314_COMPANY_ID', /QA North/);
    await page.waitForTimeout(1000);
    const opts = await page.locator('#P20314_CUSTOMER_ID option').evaluateAll(os => os.filter(o => o.value).map(o => o.text));
    if (!opts.some(o => /QAN-MINE/.test(o))) throw Error('own customer missing: ' + JSON.stringify(opts));
    if (opts.some(o => OTHER_REP.test(o) || FOREIGN.test(o))) throw Error('foreign customer offered: ' + JSON.stringify(opts));
    info.northCompanyId = await page.locator('#P20314_COMPANY_ID').inputValue();
    return JSON.stringify(opts);
  });

  for (const [what, key] of [['customer', 'southCustomerUrl'], ['quotation', 'southQuoteUrl']]) {
    await check(`North cannot open South's ${what} with South's link`, async () => {
      await page.goto(info[key].replace(info.southSession, north), { waitUntil: 'domcontentloaded' });
      const body = await page.locator('body').innerText();
      if (/QAS-CUST|QAS-RFQ|QA South/.test(body)) throw Error('South data shown');
      if (!refused(body)) throw Error('no refusal shown: ' + body.slice(0, 200));
      return 'refused';
    });
  }

  await check("North cannot print South's quotation by URL", async () => {
    await page.goto(`${L.BASE}/f?p=${L.APP}:20950:${north}::NO::P20950_DOC_TYPE,P20950_DOC_ID:SALES_QUOTATION,${info.southQuoteId}`,
                    { waitUntil: 'domcontentloaded' });
    const body = await page.locator('body').innerText();
    if (/QAS-CUST|QAS-RFQ|QA South/.test(body)) throw Error('South quotation printed');
    if (!refused(body)) throw Error('no refusal: ' + body.slice(0, 200));
    return 'refused';
  });

  await check("North cannot open the other representative's customer by editing its own customer link", async () => {
    await L.go(page, 20100);
    const href = await page.locator('.a-IRR tr').filter({ hasText: 'QAN-MINE' }).locator('td a').first().getAttribute('href');
    const own = new URL(href, page.url()).href;
    const ownId = (href.match(/p20101_customer_id=(\d+)/i) || [])[1];
    const tampered = own.replace(/p20101_customer_id=\d+/i, 'p20101_customer_id=' + (Number(ownId) + 1));
    await page.goto(tampered, { waitUntil: 'domcontentloaded' });
    const body = await page.locator('body').innerText();
    if (OTHER_REP.test(body)) throw Error('other representative\'s customer shown');
    if (!refused(body)) throw Error('no refusal: ' + body.slice(0, 200));
    return 'refused (checksum)';
  });

  await check("North cannot create a quotation for South's customer by tampering the select list", async () => {
    await L.go(page, 20314);
    await L.sel(page, 'P20314_COMPANY_ID', /QA North/);
    await page.waitForTimeout(800);
    await page.evaluate(id => {
      const s = document.getElementById('P20314_CUSTOMER_ID');
      const o = document.createElement('option'); o.value = id; o.text = 'tampered'; s.appendChild(o); s.value = id;
    }, info.southCustomerId);
    const res = await L.submit(page, page, 'Create', { frame: true });
    const id = await L.val(page, 'P20311_QUOTE_ID').catch(() => '');
    if (id) throw Error('quotation created: ' + id);
    const body = await page.locator('body').innerText();
    if (!/not in the list of values|invalid|not authorized|not have access|customer/i.test(body + JSON.stringify(res || ''))) throw Error('no refusal');
    return 'refused';
  });

  await check('A representative has no setup, Sales access, pricing administration or credit decisions', async () => {
    const out = [];
    for (const pid of [20190, 20192, 20202, 20205]) {
      await page.goto(`${L.BASE}/f?p=${L.APP}:${pid}:${north}`, { waitUntil: 'domcontentloaded' });
      await L.settle(page);
      const body = await page.locator('body').innerText();
      const buttons = await page.locator('button:visible').allInnerTexts();
      const writable = buttons.some(b => /^\s*(Save|Create|Apply changes|Add line)\s*$/i.test(b));
      if (writable && !refused(body)) throw Error(`page ${pid} offers ${buttons.join(', ')}`);
      out.push(`${pid}:${refused(body) ? 'refused' : 'read-only'}`);
    }
    return out.join(', ');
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
