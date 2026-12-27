// End-to-end Purchase workflows through the browser, on the synthetic AFPDEMO company only.
//   1. Requisition -> approval -> sourcing workbench -> purchase order -> approval -> issue -> print
//   2. Goods receipt -> post -> supplier invoice -> matching -> approval -> payment request -> Finance outbox
//   3. Requisition -> RFQ -> invite -> quotation -> evaluate -> award -> order from award
//   4. Receipt with inspection -> rejection -> return -> debit note (foreign-currency supplier)
//   5. Advance limit, advance via Finance request and recorded confirmation, price exception, advance applied
// Every step uses the real pages and dialogs; records created are persistent synthetic development data.
const { chromium } = require('playwright');
const L = require('./purlib');

const CO = /\(AFPDEMO\)/;
const stamp = new Date().toISOString().replace(/\D/g, '').slice(0, 14);
const results = [];
const plus = d => { const x = new Date(); x.setDate(x.getDate() + d); return x.toISOString().slice(0, 10); };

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

async function approveAll(page, docNo) {
  let n = 0;
  for (let i = 0; i < 4; i++) {
    await L.go(page, 30010);
    await L.searchReport(page, docNo);
    const row = page.locator('tr').filter({ hasText: docNo });
    if (!(await row.count())) break;
    const frame = await L.openDialog(page, row.first().locator('a').first());
    await L.dialogAction(page, frame, 'Approve', { reload: false });
    n++;
  }
  if (!n) throw Error('no approval task found for ' + docNo);
  return n;
}

async function openFromList(page, listPid, text) {
  await L.go(page, listPid);
  await L.searchReport(page, text);
  const link = await L.openRow(page, text);
  await Promise.all([page.waitForEvent('load'), link.click()]);
  await L.settle(page);
  await L.assertNoError(page, `open ${text}`);
}

async function newRequisition(page, item, unit, qty, price, purpose) {
  await L.go(page, 30031);
  await L.sel(page, 'P30031_COMPANY_ID', CO);
  await L.fill(page, 'P30031_NEED_BY_DATE', plus(14));
  await L.sel(page, 'P30031_COST_CENTER_ID', /CC-OPS/);
  await L.fill(page, 'P30031_PURPOSE', purpose);
  await L.submit(page, page, 'Create');
  const id = await L.val(page, 'P30031_REQ_ID');
  if (!id) throw Error('requisition not created');
  const frame = await L.openDialog(page, L.button(page, 'Add line'));
  await L.sel(frame, 'P30032_ITEM_ID', item);
  await L.fill(frame, 'P30032_DESCRIPTION', purpose + ' line');
  await L.sel(frame, 'P30032_UNIT_ID', unit);
  await L.fill(frame, 'P30032_QUANTITY', qty);
  await L.fill(frame, 'P30032_EST_UNIT_PRICE', price);
  await L.dialogAction(page, frame, 'Create');
  const reqNo = await L.display(page, 'P30031_REQ_NO');
  await L.submit(page, page, 'Submit for approval', { confirm: true });
  return reqNo;
}

(async () => {
  const browser = await chromium.launch();
  const page = await (await browser.newContext({ viewport: { width: 1440, height: 900 } })).newPage();
  const jsErrors = [];
  page.on('pageerror', e => jsErrors.push(String(e).slice(0, 200)));
  const ctx = {};
  try {
    await step('sign in', async () => { await L.signIn(page); });

    // ------------------------------------------------------------------ 1. requisition to issued order
    await step('create requisition with a line (dialog) and submit', async () => {
      ctx.reqNo = await newRequisition(page, /IT-LAP-14/, /\(EA\)/, 3, 2500, `E2E laptops ${stamp}`);
      return `${ctx.reqNo} status ${await L.val(page, 'P30031_DOC_STATUS')}`;
    });
    await step('approve requisition from the inbox (dialog)', async () => {
      const st0 = await L.val(page, 'P30031_DOC_STATUS');
      const n = st0 === 'SUBMITTED' ? await approveAll(page, ctx.reqNo) : 0;
      await openFromList(page, 30030, ctx.reqNo);
      const st = await L.val(page, 'P30031_DOC_STATUS');
      if (st !== 'APPROVED') throw Error('status ' + st);
      return `${n} approval(s); APPROVED; budget ${await L.display(page, 'P30031_BUDGET_STATUS')}`;
    });
    await step('sourcing workbench creates a purchase order', async () => {
      await L.go(page, 30033);
      await L.sel(page, 'P30033_COMPANY_ID', CO);
      await L.selMany(page, 'P30033_LINES', new RegExp(ctx.reqNo));
      await L.sel(page, 'P30033_SUPPLIER_ID', /Alpha Office/);
      await L.sel(page, 'P30033_WAREHOUSE_ID', /WH-MAIN/);
      await L.submit(page, page, 'Create purchase order');
      ctx.poNo = await L.display(page, 'P30051_PO_NO');
      const total = await L.display(page, 'P30051_TOTAL_AMOUNT');
      ctx.poTotal = Number(String(total).replace(/[^0-9.]/g, ''));
      if (!/^PO-/.test(ctx.poNo)) throw Error('no order opened: ' + ctx.poNo);
      return `${ctx.poNo} total ${total}`;
    });
    await step('submit, approve and issue the order', async () => {
      await L.submit(page, page, 'Submit for approval', { confirm: true });
      const n = await approveAll(page, ctx.poNo);
      await openFromList(page, 30050, ctx.poNo);
      if (await L.val(page, 'P30051_DOC_STATUS') !== 'APPROVED') throw Error('status ' + await L.val(page, 'P30051_DOC_STATUS'));
      await L.submit(page, page, 'Issue to supplier', { confirm: true });
      const st = await L.val(page, 'P30051_DOC_STATUS');
      if (st !== 'ISSUED') throw Error('status ' + st);
      const timeline = await page.locator('.af-timeline-region, [id*=timeline]').first().innerText().catch(() => '');
      return `${n} approval level(s); ISSUED; timeline ${/approv/i.test(timeline) ? 'shows approval' : 'missing approval'}`;
    });
    await step('print the order', async () => {
      await Promise.all([page.waitForEvent('load'), L.button(page, 'Print').click()]);
      await L.settle(page);
      await L.assertNoError(page, 'print');
      const txt = await page.locator('.af-print-doc').innerText();
      if (!txt.includes(ctx.poNo)) throw Error('print does not show ' + ctx.poNo);
      return 'printable document rendered';
    });

    // ------------------------------------------------------------------ 2. receipt to payment request
    await step('receive against the order and post the receipt', async () => {
      await openFromList(page, 30050, ctx.poNo);
      await Promise.all([page.waitForEvent('load'), L.button(page, 'Receive').click()]);
      await L.settle(page);
      await L.submit(page, page, 'Create receipt');
      ctx.grnNo = await L.display(page, 'P30071_RECEIPT_NO');
      await L.submit(page, page, 'Post receipt', { confirm: true });
      const st = await L.val(page, 'P30071_DOC_STATUS');
      if (st !== 'POSTED') throw Error('status ' + st);
      return `${ctx.grnNo} POSTED`;
    });
    await step('register supplier invoice against the order', async () => {
      await L.go(page, 30092);
      await L.sel(page, 'P30092_COMPANY_ID', CO);
      await L.sel(page, 'P30092_SUPPLIER_ID', /Alpha Office/);
      await L.sel(page, 'P30092_PO_ID', new RegExp(ctx.poNo));
      await L.fill(page, 'P30092_SUPPLIER_INVOICE_NO', `ALPHA-${stamp}`);
      await L.fill(page, 'P30092_SUPPLIER_TOTAL', ctx.poTotal);
      await L.submit(page, page, 'Register invoice');
      ctx.invNo = await L.display(page, 'P30081_INVOICE_NO');
      return `${ctx.invNo} total ${await L.display(page, 'P30081_TOTAL_AMOUNT')}`;
    });
    await step('duplicate supplier invoice number is refused', async () => {
      await L.go(page, 30092);
      await L.sel(page, 'P30092_COMPANY_ID', CO);
      await L.sel(page, 'P30092_SUPPLIER_ID', /Alpha Office/);
      await L.fill(page, 'P30092_SUPPLIER_INVOICE_NO', `ALPHA ${stamp}`);
      await L.fill(page, 'P30092_SUPPLIER_TOTAL', 10);
      for (let i = 0; i < 40 && (await L.val(page, 'P30092_CURRENCY')) !== 'AED'; i++) await page.waitForTimeout(250);
      if (await L.val(page, 'P30092_CURRENCY') !== 'AED') throw Error('currency not defaulted from supplier: ' + await L.val(page, 'P30092_CURRENCY'));
      const e = (await L.submit(page, page, 'Register invoice', { frame: true })) || [];
      const dup = e.find(x => /Duplicate invoice/.test(x));
      if (!dup) throw Error('expected the duplicate-invoice refusal, got: ' + (e.join(' | ') || 'no error (accepted)'));
      return dup.replace(/^.*occurred\s*/, '');
    });
    await step('run matching, submit and approve the invoice', async () => {
      await openFromList(page, 30080, ctx.invNo);
      await L.submit(page, page, 'Run matching');
      const st = await L.val(page, 'P30081_DOC_STATUS');
      if (st !== 'MATCHED') throw Error('matching result ' + st);
      await L.submit(page, page, 'Submit for approval', { confirm: true });
      const n = (await L.val(page, 'P30081_DOC_STATUS')) === 'SUBMITTED' ? await approveAll(page, ctx.invNo) : 0;
      await openFromList(page, 30080, ctx.invNo);
      const st2 = await L.val(page, 'P30081_DOC_STATUS');
      if (!['APPROVED', 'POSTING_PENDING'].includes(st2)) throw Error('status ' + st2);
      return `MATCHED; ${n} approval(s); ${st2}`;
    });
    await step('payment request to Finance (no payment executed)', async () => {
      await L.submit(page, page, 'Request payment', { confirm: true });
      ctx.payNo = await L.display(page, 'P30090_REQUEST_NO');
      await L.submit(page, page, 'Submit for approval');
      if (await L.val(page, 'P30090_DOC_STATUS') === 'SUBMITTED') await approveAll(page, ctx.payNo);
      await L.go(page, 30087);
      await L.searchReport(page, ctx.payNo, '.af-ir-requests');
      const link = await L.openRow(page, ctx.payNo, '.af-ir-requests');
      await Promise.all([page.waitForEvent('load'), link.click()]);
      await L.settle(page);
      await L.submit(page, page, 'Send to Finance', { confirm: true });
      const st = await L.val(page, 'P30090_DOC_STATUS');
      if (st !== 'SENT_TO_FINANCE') throw Error('status ' + st);
      await L.go(page, 30202);
      await L.searchReport(page, ctx.payNo);
      const rows = await page.locator('tr').filter({ hasText: ctx.payNo }).count();
      if (!rows) throw Error('no integration event for ' + ctx.payNo);
      return `${ctx.payNo} SENT_TO_FINANCE; integration event PENDING in queue`;
    });

    // ------------------------------------------------------------------ 3. RFQ to order
    await step('requisition for sourcing by RFQ', async () => {
      ctx.req2 = await newRequisition(page, /OF-PAPER-A4/, /\(EA\)/, 40, 30, `E2E paper RFQ ${stamp}`);
      if (await L.val(page, 'P30031_DOC_STATUS') === 'SUBMITTED') await approveAll(page, ctx.req2);
      return ctx.req2;
    });
    await step('create RFQ from the workbench and invite suppliers (dialog)', async () => {
      await L.go(page, 30033);
      await L.sel(page, 'P30033_COMPANY_ID', CO);
      await L.selMany(page, 'P30033_LINES', new RegExp(ctx.req2));
      await L.fill(page, 'P30033_TITLE', `E2E paper RFQ ${stamp}`);
      await L.fill(page, 'P30033_DUE', plus(7));
      await L.submit(page, page, 'Create RFQ');
      ctx.rfqNo = await L.display(page, 'P30041_RFQ_NO');
      // Weighted evaluation: 30% technical (one criterion, dialog 30047), 70% commercial.
      await L.sel(page, 'P30041_EVALUATION_METHOD', /weight/i);
      await L.fill(page, 'P30041_TECHNICAL_WEIGHT', 30);
      await L.fill(page, 'P30041_COMMERCIAL_WEIGHT', 70);
      await L.submit(page, page, 'Save');
      const c = await L.openDialog(page, L.button(page, 'Add criterion'));
      await L.fill(c, 'P30047_CRITERION_NAME', 'Delivery reliability');
      await L.sel(c, 'P30047_CRITERION_TYPE', /Technical/i);
      await L.fill(c, 'P30047_WEIGHT_PCT', 100);
      await L.fill(c, 'P30047_MAX_SCORE', 10);
      await L.dialogAction(page, c, 'Create');
      if (!(await page.locator('.af-ir-criteria tr').filter({ hasText: 'Delivery reliability' }).count())) throw Error('criterion not listed');
      for (const s of [/Alpha Office/, /Gamma Facility/]) {
        const f = await L.openDialog(page, L.button(page, 'Invite supplier'));
        await L.sel(f, 'P30043_SUPPLIER_ID', s);
        await L.dialogAction(page, f, 'Invite');
      }
      await L.submit(page, page, 'Issue to suppliers', { confirm: true });
      const st = await L.val(page, 'P30041_DOC_STATUS');
      if (st !== 'ISSUED') throw Error('status ' + st);
      return `${ctx.rfqNo} weighted 30/70 with 1 technical criterion; ISSUED to 2 suppliers`;
    });
    await step('record two quotations with prices and technical scores (dialogs)', async () => {
      const prices = { Alpha: 28.5, Gamma: 26.75 };
      const scores = { Alpha: 5, Gamma: 9 };
      for (const [name, price] of Object.entries(prices)) {
        await openFromList(page, 30040, ctx.rfqNo);
        await Promise.all([page.waitForEvent('load'), L.button(page, 'Record quotation').click()]);
        await L.settle(page);
        await L.sel(page, 'P30048_SUPPLIER_ID', new RegExp(name));
        await L.fill(page, 'P30048_VALID_UNTIL', plus(30));
        await L.fill(page, 'P30048_REF', `Q-${name}-${stamp}`);
        await L.submit(page, page, 'Record quotation');
        const row = page.locator('.af-ir-qlines tr, #qlines tr').filter({ hasText: /\d/ }).locator('a').first();
        const f = await L.openDialog(page, row);
        await L.fill(f, 'P30045_UNIT_PRICE', price);
        await L.dialogAction(page, f, 'Save price');
        // Technical score (dialog 30049).
        const sc = await L.openDialog(page, await L.openRow(page, 'Delivery reliability', '.af-ir-scores'));
        await L.fill(sc, 'P30049_SCORE', scores[name]);
        await L.dialogAction(page, sc, 'Save score');
      }
      return 'Alpha 28.50 (score 5/10), Gamma 26.75 (score 9/10)';
    });
    await step('close, evaluate, compare, award and finalize', async () => {
      await openFromList(page, 30040, ctx.rfqNo);
      await L.submit(page, page, 'Close for responses', { confirm: true });
      await L.submit(page, page, 'Evaluate quotations');
      await Promise.all([page.waitForEvent('load'), L.button(page, 'Comparison matrix').click()]);
      await L.settle(page);
      await L.assertNoError(page, 'comparison');
      const lowest = await page.locator('tr').filter({ has: page.locator('.af-lowest') }).first().innerText();
      if (!/Gamma/.test(lowest)) throw Error('lowest offer not Gamma: ' + lowest);
      await openFromList(page, 30040, ctx.rfqNo);
      await L.submit(page, page, 'Award best offers', { confirm: true });
      // "Award best offers" finalizes the award itself; "Finalize award" is only for manual line awards.
      if (await L.val(page, 'P30041_DOC_STATUS') === 'EVALUATED') await L.submit(page, page, 'Finalize award', { confirm: true });
      const st = await L.val(page, 'P30041_DOC_STATUS');
      if (st !== 'AWARDED') throw Error('status ' + st);
      return 'lowest = Gamma; AWARDED';
    });
    await step('create purchase order from the award', async () => {
      await Promise.all([page.waitForEvent('load'), L.button(page, 'Create orders from award').click()]);
      await L.settle(page);
      await L.sel(page, 'P30036_SUPPLIER_ID', /Gamma/);
      await L.submit(page, page, 'Create purchase order');
      ctx.po2 = await L.display(page, 'P30051_PO_NO');
      const total = await L.display(page, 'P30051_TOTAL_AMOUNT');
      if (!/^PO-/.test(ctx.po2)) throw Error('no order');
      return `${ctx.po2} (DRAFT) total ${total}`;
    });
    await step('split delivery schedule on the draft order (dialog) and over-scheduling refused', async () => {
      for (const [qty, days] of [[25, 10], [15, 20]]) {
        const f = await L.openDialog(page, L.button(page, 'Add delivery'));
        await L.sel(f, 'P30053_PO_LINE_ID', /\d/);
        await L.fill(f, 'P30053_SCHED_DATE', plus(days));
        await L.fill(f, 'P30053_QTY', qty);
        await L.dialogAction(page, f, 'Add delivery');
      }
      const rows = await page.locator('.af-ir-schedules tr').filter({ hasText: /\d{4}/ }).count();
      if (rows < 2) throw Error('schedules listed: ' + rows);
      const f = await L.openDialog(page, L.button(page, 'Add delivery'));
      await L.sel(f, 'P30053_PO_LINE_ID', /\d/);
      await L.fill(f, 'P30053_SCHED_DATE', plus(30));
      await L.fill(f, 'P30053_QTY', 1);
      await L.button(f, 'Add delivery').click();
      let e = [];
      for (let i = 0; i < 40 && !e.length; i++) { await page.waitForTimeout(250); e = await L.errors(f).catch(() => []); }
      if (!e.some(x => /exceed the line quantity/.test(x))) throw Error('over-scheduling not refused: ' + e.join(' | '));
      await L.button(f, 'Cancel').click();
      return `${ctx.po2}: deliveries 25 + 15 scheduled; 41st unit refused`;
    });

    // ------------------------------------------------------------------ 4. inspection, rejection, return, debit note
    await step('order for inspected goods, approve and issue', async () => {
      ctx.req3 = await newRequisition(page, /RM-STL-304/, /\(KG\)/, 100, 12, `E2E steel ${stamp}`);
      if (await L.val(page, 'P30031_DOC_STATUS') === 'SUBMITTED') await approveAll(page, ctx.req3);
      await L.go(page, 30033);
      await L.sel(page, 'P30033_COMPANY_ID', CO);
      await L.selMany(page, 'P30033_LINES', new RegExp(ctx.req3));
      await L.sel(page, 'P30033_SUPPLIER_ID', /Beta Metals/);   // EUR supplier, 20% advance terms
      await L.sel(page, 'P30033_WAREHOUSE_ID', /WH-MAIN/);
      await L.submit(page, page, 'Create purchase order');
      ctx.po3 = await L.display(page, 'P30051_PO_NO');
      await L.submit(page, page, 'Submit for approval', { confirm: true });
      await approveAll(page, ctx.po3);
      await openFromList(page, 30050, ctx.po3);
      await L.submit(page, page, 'Issue to supplier', { confirm: true });
      return ctx.po3;
    });
    await step('receive, inspect with rejection (dialog)', async () => {
      await Promise.all([page.waitForEvent('load'), L.button(page, 'Receive').click()]);
      await L.settle(page);
      await L.submit(page, page, 'Create receipt');
      ctx.grn3 = await L.display(page, 'P30071_RECEIPT_NO');
      await L.submit(page, page, 'Post receipt', { confirm: true });
      await L.go(page, 30073);
      await L.searchReport(page, ctx.grn3);
      const f = await L.openDialog(page, await L.openRow(page, ctx.grn3));
      await L.fill(f, 'P30074_ACCEPTED', 90);
      await L.fill(f, 'P30074_REJECTED', 10);
      await L.fill(f, 'P30074_REASON', 'Surface scratches (synthetic test)');
      await L.sel(f, 'P30074_DISPOSITION', /Return to supplier/);
      await L.dialogAction(page, f, 'Record inspection', { reload: false });
      return `${ctx.grn3}: 90 accepted, 10 rejected`;
    });
    await step('return rejected goods and raise a debit note', async () => {
      await L.go(page, 30075);
      await L.searchReport(page, ctx.grn3, '.af-ir-rejected');
      const link = await L.openRow(page, ctx.grn3, '.af-ir-rejected');
      await Promise.all([page.waitForEvent('load'), link.click()]);
      await L.settle(page);
      await L.fill(page, 'P30068_REASON', 'Rejected at inspection (synthetic test)');
      await L.submit(page, page, 'Create return');
      ctx.retNo = await L.display(page, 'P30076_RETURN_NO');
      await L.submit(page, page, 'Post return', { confirm: true });
      if (await L.val(page, 'P30076_DOC_STATUS') !== 'POSTED') throw Error('return not posted');
      await L.submit(page, page, 'Create debit note', { confirm: true });
      ctx.dnNo = await L.display(page, 'P30086_NOTE_NO');
      const total = await L.display(page, 'P30086_TOTAL_AMOUNT');
      return `${ctx.retNo} POSTED; debit note ${ctx.dnNo} total ${total}`;
    });

    // ------------------------------------------------------------------ 5. advance, matching exception, advance applied
    await step('advance above the payment-terms limit is refused', async () => {
      await L.go(page, 30088);
      await L.sel(page, 'P30088_COMPANY_ID', CO);
      await L.sel(page, 'P30088_SUPPLIER_ID', /Alpha Office/);
      await L.sel(page, 'P30088_PO_ID', new RegExp(ctx.poNo));
      await L.fill(page, 'P30088_AMOUNT', 100);
      await L.fill(page, 'P30088_REASON', 'Advance on NET30 order (synthetic negative test)');
      await L.submit(page, page, 'Create');
      const no = await L.display(page, 'P30088_ADVANCE_NO');
      const e = (await L.submit(page, page, 'Submit for approval', { confirm: true, frame: true })) || [];
      if (!e.some(x => /exceed 0%/.test(x))) throw Error('advance on NET30 terms was not refused: ' + e.join(' | '));
      if (await L.val(page, 'P30088_DOC_STATUS') !== 'DRAFT') throw Error('status changed');
      return `${no} stays DRAFT: ${e[0].replace(/^.*occurred\s*/, '')}`;
    });
    await step('supplier advance requested from Finance and confirmation recorded (dialog; no payment made)', async () => {
      await L.go(page, 30088);
      await L.sel(page, 'P30088_COMPANY_ID', CO);
      await L.sel(page, 'P30088_SUPPLIER_ID', /Beta Metals/);
      for (let i = 0; i < 40 && (await L.val(page, 'P30088_CURRENCY_CODE')) !== 'EUR'; i++) await page.waitForTimeout(250);
      if (await L.val(page, 'P30088_CURRENCY_CODE') !== 'EUR') throw Error('currency not defaulted from supplier');
      await L.sel(page, 'P30088_PO_ID', new RegExp(ctx.po3));
      await L.fill(page, 'P30088_AMOUNT', 50);    // within 20% of the 315.00 EUR order
      await L.fill(page, 'P30088_REASON', 'Advance against steel order (synthetic test)');
      await L.submit(page, page, 'Create');
      ctx.advNo = await L.display(page, 'P30088_ADVANCE_NO');
      if (!/^ADV|-/.test(ctx.advNo)) throw Error('advance not created: ' + ctx.advNo);
      await L.submit(page, page, 'Submit for approval', { confirm: true });
      if (await L.val(page, 'P30088_DOC_STATUS') === 'SUBMITTED') await approveAll(page, ctx.advNo);
      await L.go(page, 30087);
      await L.searchReport(page, ctx.advNo, '.af-ir-advances');
      let link = await L.openRow(page, ctx.advNo, '.af-ir-advances');
      await Promise.all([page.waitForEvent('load'), link.click()]);
      await L.settle(page);
      if (await L.val(page, 'P30088_DOC_STATUS') !== 'APPROVED') throw Error('advance status ' + await L.val(page, 'P30088_DOC_STATUS'));
      await L.submit(page, page, 'Request payment', { confirm: true });
      const reqNo = await L.display(page, 'P30090_REQUEST_NO');
      await L.submit(page, page, 'Submit for approval');
      if (await L.val(page, 'P30090_DOC_STATUS') === 'SUBMITTED') await approveAll(page, reqNo);
      await L.go(page, 30087);
      await L.searchReport(page, reqNo, '.af-ir-requests');
      link = await L.openRow(page, reqNo, '.af-ir-requests');
      await Promise.all([page.waitForEvent('load'), link.click()]);
      await L.settle(page);
      await L.submit(page, page, 'Send to Finance', { confirm: true });
      await L.go(page, 30087);
      await L.searchReport(page, ctx.advNo, '.af-ir-advances');
      link = await L.openRow(page, ctx.advNo, '.af-ir-advances');
      await Promise.all([page.waitForEvent('load'), link.click()]);
      await L.settle(page);
      if (await L.val(page, 'P30088_DOC_STATUS') !== 'PAYMENT_PENDING') throw Error('advance not pending payment');
      const f = await L.openDialog(page, L.button(page, 'Record Finance confirmation'));
      await L.fill(f, 'P30093_AMOUNT', 50);
      await L.fill(f, 'P30093_REF', `FIN-REF-${stamp}`);
      await L.dialogAction(page, f, 'Record confirmation', { confirm: true });
      await L.settle(page);
      const st = await L.val(page, 'P30088_DOC_STATUS');
      if (st !== 'PAID') throw Error('advance status ' + st);
      return `${ctx.advNo}: request ${reqNo} sent to Finance; confirmation recorded; PAID 50 EUR`;
    });
    await step('invoice price variance raises an exception that is resolved (dialogs)', async () => {
      await L.go(page, 30092);
      await L.sel(page, 'P30092_COMPANY_ID', CO);
      await L.sel(page, 'P30092_SUPPLIER_ID', /Beta Metals/);
      await L.sel(page, 'P30092_PO_ID', new RegExp(ctx.po3));
      await L.fill(page, 'P30092_SUPPLIER_INVOICE_NO', `BETA-STEEL-${stamp}`);
      await L.fill(page, 'P30092_SUPPLIER_TOTAL', 321.3);   // 90 KG at 3.40 EUR + 5% tax
      await L.submit(page, page, 'Register invoice');
      ctx.inv2 = await L.display(page, 'P30081_INVOICE_NO');
      let f = await L.openDialog(page, await L.openRow(page, /RM-STL|steel/i, '.af-ir-lines'));
      if (await L.val(f, 'P30082_QUANTITY') !== '90') throw Error('invoiceable quantity ' + await L.val(f, 'P30082_QUANTITY'));
      await L.fill(f, 'P30082_UNIT_PRICE', 3.4);    // order price 3.00 EUR
      await L.dialogAction(page, f, 'Save');
      await L.submit(page, page, 'Run matching');
      if (await L.val(page, 'P30081_DOC_STATUS') !== 'EXCEPTION') throw Error('no exception raised');
      const exc = await page.locator('.af-ir-exceptions tr').filter({ hasText: /OPEN|Open/ }).count();
      f = await L.openDialog(page, await L.openRow(page, /Price/i, '.af-ir-exceptions'));
      await L.fill(f, 'P30084_NOTE', 'Supplier price increase confirmed by buyer (synthetic test)');
      await L.dialogAction(page, f, 'Mark resolved');
      await L.settle(page);
      const st = await L.val(page, 'P30081_DOC_STATUS');
      if (st !== 'MATCHED') throw Error('status after resolution ' + st);
      return `${ctx.inv2}: ${exc} open exception(s) raised; resolved; MATCHED (overridden)`;
    });
    await step('apply the paid advance and request the balance from Finance', async () => {
      const f = await L.openDialog(page, L.button(page, 'Apply advance'));
      await L.sel(f, 'P30089_ADVANCE_ID', new RegExp(ctx.advNo));
      await L.fill(f, 'P30089_AMOUNT', 50);
      await L.dialogAction(page, f, 'Apply');
      await L.settle(page);
      const applied = await L.display(page, 'P30081_ADVANCE_APPLIED');
      if (!/50/.test(applied)) throw Error('advance applied ' + applied);
      await L.submit(page, page, 'Submit for approval', { confirm: true });
      if (await L.val(page, 'P30081_DOC_STATUS') === 'SUBMITTED') await approveAll(page, ctx.inv2);
      await openFromList(page, 30080, ctx.inv2);
      await L.submit(page, page, 'Request payment', { confirm: true });
      const amt = await L.display(page, 'P30090_AMOUNT');
      if (!/271\.30?\b/.test(amt)) throw Error('payment request amount ' + amt + ' (expected 321.30 - 50)');
      return `advance 50 applied; payment request for ${amt}`;
    });
  } catch (e) {
    await page.screenshot({ path: (process.env.AF_SHOTS_DIR || '.') + '/flow-failure.png', fullPage: true }).catch(() => {});
  }
  const failed = results.filter(r => !r.ok).length;
  if (jsErrors.length) console.log('JS errors: ' + [...new Set(jsErrors)].join(' | '));
  console.log(`SUMMARY: ${results.length - failed} passed, ${failed} failed; JS errors ${jsErrors.length}`);
  console.log('RECORDS: ' + JSON.stringify(ctx));
  await browser.close();
  process.exit(failed || jsErrors.length ? 1 : 0);
})();
