// End-to-end Sales workflows through the browser, on the synthetic AFSDEMO company only (load the S60 demo data
// first). Every step uses the real pages and dialogs; the records created are persistent synthetic development data
// (customer names end with "(synthetic E2E)"; tax numbers are synthetic and only satisfy the format checks).
//   A0. Stock for the walkthrough through an Inventory stock adjustment when repeated runs have used the demo stock
//   A. Customer onboarding: create -> address, contact, document upload -> credit terms -> submit -> approve
//   B. Pricing: price check for the new customer
//   C. Quotation -> approval when needed -> customer acceptance -> partial conversion to an order -> excess refused
//   D. Order -> submit -> confirm (credit check, stock reservation) -> delivery -> package -> dispatch -> POD
//      -> e-way bill payload -> invoice -> post -> e-invoice payload -> print -> second invoice refused
//   E. Return -> approval -> receive -> inspect -> credit note -> approval -> post
//   F. Enquiry -> line -> quotation from the enquiry
//   G. Blanket contract -> line -> submit -> release order -> confirm -> pick list -> pick -> delivery from the pick list
//   H. Credit limit request: the requester cannot decide it; withdraw
//   I. Debit note for a price difference, commission period approval, forecast, revenue report CSV
//   J. Mobile viewport and dark colour scheme: no errors, no sideways scrolling
// Environment: see purlib.js (AF_PUR_BASE, AF_PUR_APP, AF_PUR_USER, AF_TEST_SECRETS). Local endpoints only.
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');
const L = require('./purlib');

const CO = /\(AFSDEMO\)/;
const PUMP = /\(FG-PUMP-1HP\)/;
const VALVE = /\(FG-VALVE-50\)/;
const WH = /\(WH-MUM\)/;
const stamp = new Date().toISOString().replace(/\D/g, '').slice(0, 14);
const results = [];
const ctx = {};

async function step(name, fn) {
  const t = Date.now();
  try {
    const info = await fn();
    results.push({ name, ok: true, info: info || '' });
    console.log(`PASS ${name}${info ? ' :: ' + info : ''} (${Date.now() - t} ms)`);
    return true;
  } catch (e) {
    results.push({ name, ok: false, info: String(e.message || e).slice(0, 600) });
    console.log(`FAIL ${name} :: ${String(e.message || e).slice(0, 600)}`);
    throw e;
  }
}
// AF_SAL_CHAINS=F,G runs only those chains (for diagnosis); by default every chain runs.
const ONLY = (process.env.AF_SAL_CHAINS || '').split(',').filter(Boolean);
async function chain(name, fn) {
  if (ONLY.length && !ONLY.some(x => name.split('-').includes(x) || name === x)) return;
  try { await fn(); } catch (e) { console.log(`     (chain ${name} stopped)`); }
}

async function summary(page) {
  return page.evaluate(() => (document.querySelector('.af-doc-summary') || {}).innerText || '');
}
async function expectStatus(page, re) {
  const s = await summary(page);
  if (!re.test(s)) throw Error(`status ${re} expected, summary: ${s.replace(/\s+/g, ' ').slice(0, 240)}`);
  return s;
}
function field(s, label) {
  const m = s.replace(/\r/g, '').match(new RegExp(label + '\\s*\\n\\s*([^\\n]+)'));
  return m ? m[1].trim() : '';
}

// Synthetic GSTIN with a correct check character (state code + PAN + entity + Z + check).
function gstin(state, pan) {
  const cs = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ';
  const body = state + pan + '1Z';
  let sum = 0;
  for (let i = 0; i < 14; i++) {
    const p = cs.indexOf(body[i]) * (i % 2 ? 2 : 1);
    sum += Math.floor(p / 36) + (p % 36);
  }
  return body + cs[(36 - (sum % 36)) % 36];
}

async function openFromList(page, listPid, text, also) {
  // also: a second text the row must contain (numbers repeat across companies)
  await L.go(page, listPid);
  await L.searchReport(page, text);
  const link = also ? page.locator('table.a-IRR-table tr').filter({ hasText: text }).filter({ hasText: also }).first().locator('a').first()
                    : await L.openRow(page, text);
  await Promise.all([page.waitForEvent('load'), link.click()]);
  await L.settle(page);
  await L.assertNoError(page, `open ${text}`);
}

async function approveAll(page, docNo) {
  // Approve every pending step of the document in the Sales approval inbox (self-approval is allowed in the
  // single-user demo company only), then return to the document page (its URL carries the session checksum).
  const back = page.url();
  for (let i = 0; i < 4; i++) {
    await L.go(page, 20050);
    await L.searchReport(page, docNo);
    const row = page.locator('table.a-IRR-table tr').filter({ hasText: docNo });
    if (!(await row.count())) break;
    const frame = await L.openDialog(page, row.first().locator('a').first());
    await L.fill(frame, 'P20051_COMMENTS', 'Browser test approval');
    await L.dialogAction(page, frame, 'Approve', { reload: false });
  }
  await page.goto(back, { waitUntil: 'domcontentloaded' });
  await L.settle(page);
  await L.assertNoError(page, 'back to ' + docNo);
}

// Submit an order, approve it if approval is required, and confirm it unless the submission already confirmed it
// (a release against an active contract within its quantities is confirmed on submission).
async function submitAndConfirm(page) {
  await L.submit(page, page, 'Submit', { confirm: true });
  let s = await summary(page);
  const no = field(s, 'Number');
  if (/Submitted/i.test(s)) { await approveAll(page, no); s = await summary(page); }
  if (!/Confirmed/i.test(s)) await L.submit(page, page, 'Confirm order', { confirm: true });
  return { no, s: await expectStatus(page, /Confirmed/i) };
}

// Free quantity of an item in a warehouse, from the Inventory stock availability report.
async function freeQty(page, itemCode, whCode) {
  await L.go(page, 40200);
  await L.searchReport(page, itemCode);
  return page.evaluate(([item, wh]) => {
    const row = [...document.querySelectorAll('table.a-IRR-table tr')].find(r => r.querySelector('td') && r.innerText.includes(item) && r.innerText.includes(wh));
    const th = [...document.querySelectorAll('table.a-IRR-table th')].find(h => h.innerText.trim() === 'Free');
    const cell = row && th && row.querySelector(`td[headers="${th.id}"]`);
    return cell ? Number(cell.innerText.trim().replace(/,/g, '')) : 0;
  }, [itemCode, whCode]);
}

// Bring synthetic stock up through the Inventory pages (stock adjustment: create, line, submit, approve, post), so that
// repeated runs do not exhaust the demo stock. Sales never writes stock itself.
async function topUpStock(page, itemCode, itemRe, qty) {
  await L.go(page, 40303);
  await L.sel(page, 'P40303_COMPANY_ID', CO);
  await L.sel(page, 'P40303_DOC_TYPE', /^Stock adjustment/);
  await L.sel(page, 'P40303_WAREHOUSE_ID', /^WH-MUM/);
  await L.fill(page, 'P40303_REASON_CODE', 'FOUND');
  await L.fill(page, 'P40303_REFERENCE', 'E2E-SAL-TOPUP-' + stamp);
  await L.submit(page, page, 'Create document');
  const no = await L.display(page, 'P40301_DOC_NO');
  const f = await L.openDialog(page, L.button(page, 'Add line'));
  await L.sel(f, 'P40302_ITEM_ID', itemRe);
  await f.waitForTimeout(800);
  await L.fill(f, 'P40302_QUANTITY', qty);
  await L.sel(f, 'P40302_TO_LOCATION_ID', /A-01/);
  await L.fill(f, 'P40302_UNIT_COST', 6500);
  await L.dialogAction(page, f, 'Create');
  await L.submit(page, page, 'Submit', { confirm: true });
  if (/Submitted/i.test(await summary(page))) {
    await L.go(page, 40002);
    await L.searchReport(page, no);
    const row = page.locator('tr').filter({ hasText: no });
    const fr = await L.openDialog(page, row.first().locator('a').first());
    await L.fill(fr, 'P40003_COMMENTS', 'Browser test stock top-up');
    await L.dialogAction(page, fr, 'Approve', { reload: false });
  }
  await openFromList(page, 40300, no, 'WH-MUM');
  await L.submit(page, page, 'Post', { confirm: true });
  await expectStatus(page, /Posted/i);
  return no;
}

// Notes are numbered when posted; the approval inbox shows a draft note as "Draft note <id>".
async function submitApprovePostNote(page) {
  const id = await L.val(page, 'P20611_NOTE_ID');
  await L.submit(page, page, 'Submit', { confirm: true });
  let s = await summary(page);
  if (/Submitted/i.test(s)) { await approveAll(page, 'Draft note ' + id); s = await summary(page); }
  if (!/Posted/i.test(s)) await L.submit(page, page, 'Post note', { confirm: true });
}

async function linkDialog(page, label) {
  const b = L.button(page, label);
  await b.waitFor({ state: 'visible', timeout: 20000 });
  return L.openDialog(page, b);
}

// The text of the cell under a column heading in the report row that contains rowText; the heading and the row are
// matched inside the same interactive report (pages show several reports).
async function readReportCell(page, region, rowText, heading) {
  return page.evaluate(([reg, txt, head]) => {
    const scope = document.querySelector(`#${reg}`) || document;
    for (const ir of scope.querySelectorAll('.a-IRR')) {
      const th = [...ir.querySelectorAll('table.a-IRR-table th')].find(h => h.innerText.trim() === head);
      const row = [...ir.querySelectorAll('table.a-IRR-table tr')].find(r => r.querySelector('td') && r.innerText.includes(txt));
      const cell = row && th && row.querySelector(`td[headers="${th.id}"]`);
      if (cell) return cell.innerText.trim();
    }
    return null;
  }, [region, rowText, heading]);
}

(async () => {
  const browser = await chromium.launch();
  const context = await browser.newContext({ viewport: { width: 1440, height: 900 }, acceptDownloads: true });
  const page = await context.newPage();
  const jsErrors = [];
  page.on('pageerror', e => jsErrors.push(String(e).slice(0, 200)));
  page.on('dialog', d => d.accept());
  await step('sign in', () => L.signIn(page).then(() => ''));

  await chain('A-E', async () => {
    await step('A0 stock for the walkthrough (Inventory adjustment when the demo stock is low)', async () => {
      const free = await freeQty(page, 'FG-PUMP-1HP', 'WH-MUM');
      if (free >= 3) return `FG-PUMP-1HP free in WH-MUM: ${free}`;
      const no = await topUpStock(page, 'FG-PUMP-1HP', /^FG-PUMP-1HP/, 10);
      const after = await freeQty(page, 'FG-PUMP-1HP', 'WH-MUM');
      if (after < free + 10) throw Error(`free quantity ${after} after posting ${no}`);
      return `free was ${free}; ${no} posted 10 through Inventory; free now ${after}`;
    });
    await step('A1 new customer as a draft', async () => {
      await L.go(page, 20107);
      await L.sel(page, 'P20107_COMPANY_ID', CO);
      ctx.custName = `E2E Customer ${stamp} (synthetic E2E)`;
      await L.fill(page, 'P20107_LEGAL_NAME', ctx.custName);
      await L.sel(page, 'P20107_CUSTOMER_TYPE', /Domestic/);
      await L.fill(page, 'P20107_STATE_CODE', '27');
      await L.sel(page, 'P20107_GST_REG_TYPE', /^Regular/);
      const letters = 'ABCDEFGHJKLMNPRSTUVWXYZ';
      ctx.pan = 'AFE' + 'C' + letters[Number(stamp.slice(-2)) % letters.length] + stamp.slice(-6, -2) + 'K';
      ctx.gstin = gstin('27', ctx.pan);
      await L.fill(page, 'P20107_GSTIN', ctx.gstin);
      await L.fill(page, 'P20107_PAN', ctx.pan);
      await L.submit(page, page, 'Create customer');
      ctx.custId = await L.val(page, 'P20101_CUSTOMER_ID');
      if (!ctx.custId) throw Error('customer page did not open');
      await expectStatus(page, /Draft/i);
      return `customer ${ctx.custId}, GSTIN ${ctx.gstin}`;
    });
    await step('A2 address, contact and document', async () => {
      let f = await L.openDialog(page, L.button(page, 'Add address'));
      await L.sel(f, 'P20102_ADDRESS_TYPE', /Both/);
      await L.fill(f, 'P20102_ADDRESS_NAME', 'Head office');
      await L.fill(f, 'P20102_ADDRESS_LINE1', '12 Synthetic Industrial Estate');
      await L.fill(f, 'P20102_CITY_NAME', 'Pune');
      await L.fill(f, 'P20102_POSTAL_CODE', '411001');
      await f.evaluate(() => apex.item('P20102_IS_DEFAULT').setValue('Y'));
      await L.dialogAction(page, f, 'Create');
      f = await L.openDialog(page, L.button(page, 'Add contact'));
      await L.fill(f, 'P20103_CONTACT_NAME', 'Synthetic Buyer');
      await L.fill(f, 'P20103_EMAIL', 'buyer@example.invalid');
      await L.dialogAction(page, f, 'Create');
      f = await L.openDialog(page, L.button(page, 'Upload document'));
      await L.sel(f, 'P20104_DOC_KIND', /GST certificate/);
      await L.fill(f, 'P20104_TITLE', 'GST registration (synthetic)');
      const pdf = path.join(require('os').tmpdir(), `e2e-gst-${stamp}.pdf`);
      fs.writeFileSync(pdf, '%PDF-1.4\n% synthetic test document\n1 0 obj<<>>endobj\ntrailer<<>>\n%%EOF\n');
      await f.locator('#P20104_FILE input[type=file], input[type=file]#P20104_FILE, input[type=file]').first().setInputFiles(pdf);
      await L.dialogAction(page, f, 'Upload');
      fs.unlinkSync(pdf);
      const rows = await page.locator('#documents table.a-IRR-table tr, table.a-IRR-table tr').filter({ hasText: 'GST registration (synthetic)' }).count();
      if (!rows) throw Error('uploaded document not listed');
      return 'address, contact and a PDF document added';
    });
    await step('A3 credit terms, submit and approve', async () => {
      await L.fill(page, 'P20101_CREDIT_LIMIT', '1000000');
      await L.fill(page, 'P20101_CREDIT_DAYS', '30');
      await L.submit(page, page, 'Save');
      await L.submit(page, page, 'Submit for approval', { confirm: true });
      ctx.custCode = await L.display(page, 'P20101_CUSTOMER_CODE');
      if (!/^CUS-/.test(ctx.custCode)) throw Error('customer code not assigned: ' + ctx.custCode);
      if (/Pending/i.test(await summary(page))) await approveAll(page, ctx.custCode);
      await expectStatus(page, /Active/i);
      return `${ctx.custCode} active`;
    });
    await step('B price check', async () => {
      await L.go(page, 20210);
      await L.sel(page, 'P20210_COMPANY_ID', CO);
      await L.sel(page, 'P20210_CUSTOMER_ID', new RegExp(ctx.custCode));
      await L.sel(page, 'P20210_ITEM_ID', PUMP);
      await page.waitForTimeout(800);
      await L.fill(page, 'P20210_QTY', '2');
      await L.submit(page, page, 'Check price');
      const s = await summary(page);
      const price = Number(field(s, 'Price').replace(/,/g, ''));
      if (!(price > 0)) throw Error('no price: ' + s.replace(/\s+/g, ' '));
      ctx.listPrice = price;
      return `pump list price ${price} (${field(s, 'Price list')})`;
    });
    await step('C1 quotation with a priced line', async () => {
      await L.go(page, 20314);
      await L.sel(page, 'P20314_COMPANY_ID', CO);
      await L.sel(page, 'P20314_CUSTOMER_ID', new RegExp(ctx.custCode));
      await L.fill(page, 'P20314_REFERENCE', 'RFQ-E2E-' + stamp);
      await L.submit(page, page, 'Create');
      ctx.quoteId = await L.val(page, 'P20311_QUOTE_ID');
      const f = await L.openDialog(page, L.button(page, 'Add line'));
      await L.sel(f, 'P20312_ITEM_ID', PUMP);
      await f.waitForTimeout(800);
      if (!(await L.val(f, 'P20312_UNIT_ID'))) throw Error('unit not defaulted from the item');
      await L.fill(f, 'P20312_QUANTITY', '3');
      await L.dialogAction(page, f, 'Create');
      const total = await readReportCell(page, 'lines', 'FG-PUMP-1HP', 'Total');
      const tax = await readReportCell(page, 'lines', 'FG-PUMP-1HP', 'Tax');
      if (!total || Number(total.replace(/,/g, '')) <= 0) throw Error('line not priced');
      const s = await summary(page);
      if (!/INTRA/.test(s)) throw Error('intra-state supply expected (state 27): ' + s.replace(/\s+/g, ' '));
      return `quote ${ctx.quoteId}: line total ${total}, tax ${tax}, intra-state`;
    });
    await step('C2 submit, approve, customer acceptance', async () => {
      await L.submit(page, page, 'Submit', { confirm: true });
      ctx.quoteNo = field(await summary(page), 'Number');
      if (/Submitted/i.test(await summary(page))) await approveAll(page, ctx.quoteNo);
      await expectStatus(page, /Approved/i);
      const f = await linkDialog(page, 'Customer accepted');
      await L.fill(f, 'P20315_REFERENCE', 'PO-E2E-' + stamp);
      await L.dialogAction(page, f, 'Record acceptance');
      await expectStatus(page, /Accepted/i);
      return `${ctx.quoteNo} accepted`;
    });
    await step('C3 partial conversion and excess refused', async () => {
      await page.goto(L.url(20311).replace(/:(\d+)$/, ':$1'), { waitUntil: 'domcontentloaded' }).catch(() => {});
      await openFromList(page, 20310, ctx.quoteNo);
      const b = L.button(page, 'Create order');
      await b.waitFor({ state: 'visible', timeout: 20000 });
      await Promise.all([page.waitForEvent('load'), b.click()]);
      await L.settle(page);
      await L.fill(page, 'P20313_LINES', '1:5');
      const err = await L.submit(page, page, 'Create order', { frame: true });
      if (!err || !err.join(' ').match(/remain|exceed|more than|only/i)) throw Error('excess conversion was not refused: ' + (err || []).join(' | '));
      await L.fill(page, 'P20313_LINES', '1:2');
      await L.fill(page, 'P20313_CUSTOMER_PO', 'PO-E2E-' + stamp);
      await L.submit(page, page, 'Create order');
      ctx.orderId = await L.val(page, 'P20401_ORDER_ID');
      if (!ctx.orderId) throw Error('order did not open');
      return `order ${ctx.orderId} for 2 of 3; excess refused: ${err[0].slice(0, 90)}`;
    });
    await step('D1 order submit and confirm with reservation', async () => {
      const r = await submitAndConfirm(page);
      ctx.orderNo = r.no;
      const s = r.s;
      const reserved = await readReportCell(page, 'lines', 'FG-PUMP-1HP', 'Reserved');
      if (Number(reserved) !== 2) throw Error('reserved ' + reserved + ', expected 2');
      return `${ctx.orderNo} confirmed, credit ${field(s, 'Credit')}, 2 reserved`;
    });
    await step('D2 delivery, package, dispatch, proof of delivery', async () => {
      const cb = L.button(page, 'Create delivery');
      await Promise.all([page.waitForEvent('load'), cb.click()]);
      await L.settle(page);
      await L.sel(page, 'P20517_WAREHOUSE_ID', WH);
      await L.submit(page, page, 'Create delivery');
      if (!(await L.val(page, 'P20511_DELIVERY_ID'))) throw Error('delivery page did not open');
      let f;
      ctx.deliveryId = await L.val(page, 'P20511_DELIVERY_ID');
      await L.fill(page, 'P20511_TRANSPORTER_NAME', 'Synthetic Roadways');
      await L.sel(page, 'P20511_TRANSPORT_MODE', /Road/);
      await L.fill(page, 'P20511_VEHICLE_NO', 'MH12AB' + stamp.slice(-4));
      await L.fill(page, 'P20511_DISTANCE_KM', '150');
      await L.submit(page, page, 'Save');
      await L.submit(page, page, 'Authorize', { confirm: true });
      f = await L.openDialog(page, L.button(page, 'Add package'));
      await L.fill(f, 'P20513_GROSS_WEIGHT_KG', '42');
      await L.dialogAction(page, f, 'Create');
      f = await L.openDialog(page, L.button(page, 'Pack items'));
      await L.sel(f, 'P20514_PACKAGE_ID', /PKG-1/);
      await L.sel(f, 'P20514_DELIVERY_LINE_ID', /FG-PUMP-1HP/);
      await L.fill(f, 'P20514_QUANTITY', '2');
      await L.dialogAction(page, f, 'Create');
      await L.submit(page, page, 'Packing complete');
      await expectStatus(page, /Packed/i);
      await L.submit(page, page, 'Dispatch', { confirm: true });
      const s = await expectStatus(page, /Dispatched/i);
      ctx.deliveryNo = field(s, 'Number');
      f = await linkDialog(page, 'Record proof of delivery');
      await L.fill(f, 'P20515_RECEIVED_BY', 'Synthetic Store Keeper');
      await L.dialogAction(page, f, 'Record proof of delivery');
      await expectStatus(page, /Delivered/i);
      return `${ctx.deliveryNo} dispatched and delivered`;
    });
    await step('D3 e-way bill payload is development-only', async () => {
      const b = L.button(page, 'Prepare e-way bill payload');
      if (!(await b.count())) return 'not required for this consignment value (below the threshold)';
      await L.submit(page, page, 'Prepare e-way bill payload', { confirm: true });
      const s = await summary(page);
      if (!/Prepared/i.test(s)) throw Error('e-way bill not prepared: ' + s.replace(/\s+/g, ' '));
      if (/\b\d{12}\b/.test(field(s, 'E-way bill'))) throw Error('an e-way bill number appeared without being recorded');
      return 'payload prepared; no number generated';
    });
    await step('D4 invoice from the delivery, post, e-invoice payload', async () => {
      const b = L.button(page, 'Create invoice');
      await b.waitFor({ state: 'visible', timeout: 20000 });
      await Promise.all([page.waitForEvent('load'), b.click().then(() => L.clickConfirmIfAny?.(page))]).catch(() => {});
      await L.settle(page);
      if (!(await L.val(page, 'P20601_INVOICE_ID'))) {
        // confirmation popup
        const ok = page.locator('.ui-dialog button.ui-button--hot:visible, .ui-dialog .js-confirmBtn:visible').first();
        if (await ok.count()) await Promise.all([page.waitForEvent('load'), ok.click()]);
        await L.settle(page);
      }
      ctx.invoiceId = await L.val(page, 'P20601_INVOICE_ID');
      if (!ctx.invoiceId) throw Error('invoice did not open');
      let s = await summary(page);
      if (!/CGST/.test(s)) throw Error('GST break-up missing: ' + s.replace(/\s+/g, ' '));
      await L.submit(page, page, 'Submit', { confirm: true });
      s = await summary(page);
      const no = field(s, 'Number');
      if (/Submitted/i.test(s)) { await approveAll(page, no); s = await summary(page); }
      // Without an approval step the submission posts the invoice; after an approval it is posted here.
      if (!/Posted/i.test(s)) await L.submit(page, page, 'Post invoice', { confirm: true });
      s = await expectStatus(page, /Posted/i);
      ctx.invoiceNo = field(s, 'Number');
      const cgst = field(s, 'CGST / SGST / IGST');
      const eb = L.button(page, 'Prepare e-invoice payload');
      let einv = 'not applicable';
      if (await eb.count()) {
        await L.submit(page, page, 'Prepare e-invoice payload', { confirm: true });
        s = await summary(page);
        einv = field(s, 'E-invoice');
        if (field(s, 'IRN') !== '-') throw Error('an IRN appeared without being recorded');
      }
      return `${ctx.invoiceNo} posted; CGST/SGST/IGST ${cgst}; e-invoice ${einv}; no IRN generated`;
    });
    await step('D5 print and no second invoice for the same goods', async () => {
      const pb = page.locator('button:visible, a:visible').filter({ hasText: /^\s*Print\s*$/ }).first();
      await Promise.all([page.waitForEvent('load'), pb.click()]);
      await L.settle(page);
      await L.assertNoError(page, 'print');
      const text = await page.evaluate(() => document.body.innerText);
      if (!text.includes(ctx.invoiceNo) || !/GSTIN/i.test(text)) throw Error('printed invoice lacks the number or GSTIN');
      await openFromList(page, 20510, ctx.deliveryNo);
      if (await L.button(page, 'Create invoice').count()) throw Error('Create invoice still offered on a fully invoiced delivery');
      return 'printed; fully invoiced delivery offers no second invoice';
    });
    await step('E1 return from the invoice, approve, receive, inspect', async () => {
      await openFromList(page, 20600, ctx.invoiceNo);
      const b = L.button(page, 'Create return');
      await Promise.all([page.waitForEvent('load'), b.click()]);
      await L.settle(page);
      await L.sel(page, 'P20704_WAREHOUSE_ID', WH);
      await L.sel(page, 'P20704_REASON', /Defective/);
      await L.fill(page, 'P20704_REASON_TEXT', 'Synthetic return for the browser test');
      await L.submit(page, page, 'Create return');
      ctx.returnId = await L.val(page, 'P20701_RETURN_ID');
      if (!ctx.returnId) throw Error('return did not open');
      let f = await L.openDialog(page, L.button(page, 'Add line'));
      await L.sel(f, 'P20702_DELIVERY_LINE_ID', /FG-PUMP-1HP/);
      await L.fill(f, 'P20702_QTY', '5');
      const tooMany = await (async () => {
        await L.button(f, 'Add line').click();
        await page.waitForTimeout(2500);
        return L.errors(f);
      })();
      if (!tooMany.length) throw Error('returning more than was dispatched was accepted');
      await L.fill(f, 'P20702_QTY', '1');
      await L.dialogAction(page, f, 'Add line');
      await L.submit(page, page, 'Submit', { confirm: true });
      let s = await summary(page);
      ctx.returnNo = field(s, 'Number');
      if (/Submitted/i.test(s)) await approveAll(page, ctx.returnNo);
      await L.submit(page, page, 'Receive all', { confirm: true });
      await expectStatus(page, /Received/i);
      const row = page.locator('table.a-IRR-table tr').filter({ hasText: 'FG-PUMP-1HP' }).first();
      f = await L.openDialog(page, row.locator('a').first());
      await L.fill(f, 'P20703_ACCEPTED', '1');
      await L.fill(f, 'P20703_DAMAGED', '0');
      await L.fill(f, 'P20703_REJECTED', '0');
      await L.fill(f, 'P20703_NOTE', 'Synthetic inspection: serviceable');
      await L.dialogAction(page, f, 'Record inspection', { confirm: true });
      const acc = await readReportCell(page, 'lines', 'FG-PUMP-1HP', 'Accepted');
      if (Number(acc) !== 1) throw Error('accepted ' + acc);
      return `${ctx.returnNo}: excess refused (${tooMany[0].slice(0, 70)}), 1 received and accepted`;
    });
    await step('E2 credit note from the return, approve, post', async () => {
      await L.submit(page, page, 'Create credit note', { confirm: true });
      ctx.noteId = await L.val(page, 'P20611_NOTE_ID');
      if (!ctx.noteId) throw Error('credit note did not open');
      await submitApprovePostNote(page);
      const s = await expectStatus(page, /Posted/i);
      return `${field(s, 'Number')} posted for ${field(s, 'Total')}`;
    });
  });

  await chain('F', async () => {
    await step('F enquiry to quotation', async () => {
      await L.go(page, 20304);
      await L.sel(page, 'P20304_COMPANY_ID', CO);
      await L.fill(page, 'P20304_PROSPECT', 'Synthetic Prospect ' + stamp);
      await L.sel(page, 'P20304_SOURCE', /Exhibition/);
      await L.fill(page, 'P20304_REQUIREMENT', 'Ten gate valves for a synthetic project');
      await L.submit(page, page, 'Create');
      const id = await L.val(page, 'P20301_ENQUIRY_ID');
      const enqNo = field(await summary(page), 'Number');
      const f = await L.openDialog(page, L.button(page, 'Add line'));
      await L.sel(f, 'P20302_ITEM_ID', VALVE);
      await f.waitForTimeout(800);
      await L.fill(f, 'P20302_QUANTITY', '10');
      await L.fill(f, 'P20302_TARGET_PRICE', '950');   // used when no price list of the customer covers the item
      await L.dialogAction(page, f, 'Create');
      const b = L.button(page, 'Create quotation');
      await Promise.all([page.waitForEvent('load'), b.click()]);
      await L.settle(page);
      await L.sel(page, 'P20305_CUSTOMER_ID', /CUS-2026-00001/);
      await L.submit(page, page, 'Create quotation');
      const qid = await L.val(page, 'P20311_QUOTE_ID');
      if (!qid) throw Error('quotation did not open');
      const qlines = await page.locator('table.a-IRR-table tr').filter({ hasText: 'FG-VALVE-50' }).count();
      if (!qlines) throw Error('enquiry line not copied to the quotation');
      await L.go(page, 20300);
      await L.searchReport(page, enqNo);   // once quoted, the list shows the customer instead of the prospect
      const quoted = await page.locator('table.a-IRR-table tr').filter({ hasText: /quoted/i }).count();
      if (!quoted) throw Error('enquiry not marked quoted');
      return `${enqNo} quoted as quotation ${qid} with its line`;
    });
  });

  await chain('G', async () => {
    await step('G1 blanket contract with a line, submitted', async () => {
      await L.go(page, 20324);
      await L.sel(page, 'P20324_COMPANY_ID', CO);
      await L.sel(page, 'P20324_CUSTOMER_ID', /CUS-2026-00004/);
      await L.fill(page, 'P20324_REFERENCE', 'BLANKET-E2E-' + stamp);
      await L.submit(page, page, 'Create');
      ctx.contractId = await L.val(page, 'P20321_CONTRACT_ID');
      const f = await L.openDialog(page, L.button(page, 'Add line'));
      await L.sel(f, 'P20322_ITEM_ID', VALVE);
      await f.waitForTimeout(800);
      await L.fill(f, 'P20322_CONTRACT_QTY', '20');
      await L.fill(f, 'P20322_UNIT_PRICE', '900');
      await L.dialogAction(page, f, 'Create');
      await L.submit(page, page, 'Submit', { confirm: true });
      let s = await summary(page);
      ctx.contractNo = field(s, 'Number');
      if (/Submitted/i.test(s)) await approveAll(page, ctx.contractNo);
      await expectStatus(page, /Active/i);
      return `${ctx.contractNo} active`;
    });
    await step('G2 release order, excess refused', async () => {
      const b = L.button(page, 'Release order');
      await Promise.all([page.waitForEvent('load'), b.click()]);
      await L.settle(page);
      await L.fill(page, 'P20323_LINES', '1:25');
      const err = await L.submit(page, page, 'Create release order', { frame: true });
      if (!err || !err.length) throw Error('release above the contracted quantity was accepted');
      await L.fill(page, 'P20323_LINES', '1:4');
      await L.submit(page, page, 'Create release order');
      ctx.relOrderId = await L.val(page, 'P20401_ORDER_ID');
      if (!ctx.relOrderId) throw Error('release order did not open');
      const { no } = await submitAndConfirm(page);
      ctx.relOrderNo = no;
      return `${no} released at the contract price and confirmed; excess refused (${err[0].slice(0, 70)})`;
    });
    await step('G3 pick list, pick, delivery from the pick list', async () => {
      const b = L.button(page, 'Create pick list');
      await Promise.all([page.waitForEvent('load'), b.click()]);
      await L.settle(page);
      await L.sel(page, 'P20503_WAREHOUSE_ID', WH);
      await L.submit(page, page, 'Create pick list');
      if (!(await L.val(page, 'P20501_PICK_LIST_ID'))) throw Error('pick list did not open');
      const row = page.locator('table.a-IRR-table tr').filter({ hasText: 'FG-VALVE-50' }).first();
      const f = await L.openDialog(page, row.locator('a').first());
      await L.fill(f, 'P20502_QTY', '4');
      await L.dialogAction(page, f, 'Confirm picked quantity');
      await expectStatus(page, /Picked/i);
      await L.submit(page, page, 'Create delivery', { confirm: true });
      if (!(await L.val(page, 'P20511_DELIVERY_ID'))) throw Error('delivery did not open from the pick list');
      const qty = await readReportCell(page, 'lines', 'FG-VALVE-50', 'Quantity');
      if (Number(qty) !== 4) throw Error('delivery quantity ' + qty);
      return 'picked 4 and a draft delivery for 4 created from the pick list';
    });
  });

  await chain('H', async () => {
    await step('H credit request: requester cannot decide; withdraw', async () => {
      await L.go(page, 20404);
      await L.sel(page, 'P20404_COMPANY_ID', CO);
      await L.sel(page, 'P20404_CUSTOMER_ID', /CUS-2026-00002/);
      await L.sel(page, 'P20404_KIND', /credit limit/);
      await L.fill(page, 'P20404_REQUESTED_LIMIT', '2500000');
      await L.fill(page, 'P20404_REASON', 'Synthetic seasonal increase ' + stamp);
      await L.submit(page, page, 'Submit request');
      if (await L.button(page, 'Approve').count()) throw Error('the requester can approve their own credit request');
      await L.submit(page, page, 'Withdraw request', { confirm: true });
      const t = await page.evaluate(() => document.body.innerText);
      if (!/Cancelled/i.test(t)) throw Error('request not withdrawn');
      return 'no Approve button for the requester; withdrawn';
    });
  });

  await chain('I', async () => {
    await step('I1 debit note for a price difference', async () => {
      if (!ctx.invoiceNo) throw Error('SKIPPED: needs the invoice of chain D');
      await openFromList(page, 20600, ctx.invoiceNo);
      const b = L.button(page, 'Create debit note');
      await Promise.all([page.waitForEvent('load'), b.click()]);
      await L.settle(page);
      await L.sel(page, 'P20614_REASON', /Price Diff/);
      await L.submit(page, page, 'Create note');
      const f = await L.openDialog(page, L.button(page, 'Add line'));
      await L.sel(f, 'P20612_INVOICE_LINE_ID', /Monoblock pump/);
      await L.fill(f, 'P20612_AMOUNT', '100');
      await L.dialogAction(page, f, 'Add line');
      await submitApprovePostNote(page);
      const s = await expectStatus(page, /Posted/i);
      return `${field(s, 'Number')}: taxable 100 plus tax ${field(s, 'Tax')}`;
    });
    await step('I2 forecast keeps pipeline apart from revenue', async () => {
      await L.go(page, 20820);
      await L.sel(page, 'P20820_COMPANY_ID', CO);
      await L.submit(page, page, 'Show');
      const s = await summary(page);
      if (!/Confirmed revenue/.test(s) || !/not revenue/.test(s)) throw Error('forecast labels missing: ' + s.replace(/\s+/g, ' '));
      return s.replace(/\s+/g, ' ').slice(0, 200);
    });
    await step('I3 revenue report CSV export', async () => {
      await L.go(page, 20901);
      await page.locator('button.a-IRR-button--actions, button:has-text("Actions")').first().click();
      await page.getByRole('menuitem', { name: /Download/ }).first().click();
      const dlg = page.locator('.ui-dialog:visible').last();
      await dlg.waitFor({ timeout: 20000 });
      const csv = dlg.locator('[data-format="CSV"], label:has-text("CSV"), a:has-text("CSV")').first();
      if (await csv.count()) await csv.click();
      const [dl] = await Promise.all([page.waitForEvent('download', { timeout: 60000 }), dlg.getByRole('button', { name: /Download/ }).click()]);
      const body = fs.readFileSync(await dl.path(), 'utf8');
      if (!/INV-/.test(body)) throw Error('CSV has no invoice rows');
      return `${dl.suggestedFilename()} (${body.split('\n').length} lines)`;
    });
  });

  await chain('J', async () => {
    await step('J mobile viewport and dark theme', async () => {
      const m = await browser.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true, colorScheme: 'dark' });
      await m.addCookies(await context.cookies());
      const mp = await m.newPage();
      const errs = [];
      mp.on('pageerror', e => errs.push(String(e).slice(0, 200)));
      const sess = L.session();
      const pids = [20000, 20001, 20100, 20310, 20400, 20510, 20600, 20700, 20900, 20901, 20150, 20200];
      for (const pid of pids) {
        await mp.goto(`${L.BASE}/f?p=${L.APP}:${pid}:${sess}`, { waitUntil: 'domcontentloaded' });
        await L.settle(mp);
        await L.assertNoError(mp, `mobile ${pid}`);
        const over = await mp.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
        if (over > 8) throw Error(`page ${pid} scrolls sideways by ${over}px on a phone`);
      }
      if (process.env.AF_SHOTS_DIR) await mp.screenshot({ path: path.join(process.env.AF_SHOTS_DIR, 'sales-mobile-dark.png'), fullPage: true });
      await m.close();
      if (errs.length) throw Error('JS errors: ' + errs.join(' | '));
      return `${pids.length} pages at 390px in dark colour scheme`;
    });
  });

  if (jsErrors.length) console.log('JS errors: ' + [...new Set(jsErrors)].join(' | '));
  const bad = results.filter(r => !r.ok);
  console.log(`SUMMARY: ${results.length - bad.length} passed, ${bad.length} failed`);
  await browser.close();
  process.exit(bad.length ? 1 : 0);
})();
