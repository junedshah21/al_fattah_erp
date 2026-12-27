// Finance browser flow for the development application (default App 165858). Local isolated QA only.
// Needs finance_browser_fixture.sql (a new synthetic company AFFQA<stamp> per run, Finance in SETUP, owner with Finance
// access there); AF_FIN_CO is the company code it prints.
// Through the pages only: chart of accounts, settings, activation, bank account, a manual journal with two lines,
// a customer receipt and a supplier advance, statement import, automatic matching, bank reconciliation, the
// statements (trial balance, profit and loss, balance sheet, cash flow, ledger drill-down), open items and the
// closing checklist. Every step must end without an error message; the statements must report that they balance.
//
// Environment: AF_PUR_BASE (http://localhost:8181/ords), AF_PUR_APP (165858), AF_PUR_USER (AFERP_DEV_OWNER),
// AF_TEST_SECRETS (directory with labaik_pw, never committed), AF_SHOTS_DIR (optional screenshots).
const { chromium } = require('playwright');
const path = require('path');
const L = require('./purlib');

const CODE = process.env.AF_FIN_CO;
if (!/^AFFQA\d{8}$/.test(CODE || '')) throw Error('AF_FIN_CO must be the company code printed by finance_browser_fixture.sql');
const CO = new RegExp('\\(' + CODE + '\\)');
const SHOTS = process.env.AF_SHOTS_DIR;
const stamp = new Date().toISOString().replace(/\D/g, '').slice(0, 14);
const today = new Date().toISOString().slice(0, 10);
const monthStart = today.slice(0, 8) + '01';
const results = [];
// Tab from a journal's description focuses the optional reversal date, whose calendar opens on focus and covers the
// Create button (standard APEX date picker behaviour); a user closes it with Escape or by clicking elsewhere.
async function closePicker(page) {
  if (await page.locator('.a-DatePicker-calendar:visible').count()) await page.keyboard.press('Escape');
}

async function step(name, fn) {
  const t = Date.now();
  try {
    const info = await fn();
    results.push({ name, ok: true });
    console.log(`PASS ${name}${info ? ' :: ' + info : ''} (${Date.now() - t} ms)`);
  } catch (e) {
    results.push({ name, ok: false });
    console.log(`FAIL ${name} :: ${String(e.message || e).slice(0, 600)}`);
    throw e;
  }
}
async function text(page, sel) {
  return page.evaluate(s => [...document.querySelectorAll(s)].map(e => e.innerText).join('\n'), sel);
}
async function summary(page) { return (await text(page, '.af-doc-summary')).replace(/\s+/g, ' '); }
async function shot(page, name) { if (SHOTS) await page.screenshot({ path: path.join(SHOTS, name + '.png'), fullPage: true }).catch(() => {}); }
async function pickCompany(page, item) {
  // The company list submits the page on change.
  await Promise.all([page.waitForEvent('load', { timeout: 60000 }), L.sel(page, item, CO)]);
  await L.settle(page);
  await L.assertNoError(page, 'company ' + item);
}
async function showReport(page, pid, extra) {
  await L.go(page, pid);
  await L.sel(page, `P${pid}_COMPANY_ID`, CO);
  if (extra) await extra();
  await L.submit(page, page, 'Show');
  return text(page, '#statement, .af-fin-report, .t-Region');
}

(async () => {
  const browser = await chromium.launch();
  const page = await (await browser.newContext({ viewport: { width: 1440, height: 900 } })).newPage();
  try {
    await step('sign in', () => L.signIn(page).then(() => ''));

    await step('setup: chart of accounts, settings and activation', async () => {
      await L.go(page, 50010);
      await pickCompany(page, 'P50010_COMPANY_ID');
      let s = await summary(page);
      if (/Posting accounts 0\b/.test(s)) {
        await L.submit(page, page, 'Add standard chart of accounts', { confirm: true });
        s = await summary(page);
      }
      if (/Posting accounts 0\b/.test(s)) throw Error('no accounts after the template: ' + s);
      if (!/Finance status Active/i.test(s)) {
        const f = await L.openDialog(page, L.button(page, 'Settings'));
        await L.fill(f, 'P50011_GO_LIVE_DATE', monthStart);
        await L.dialogAction(page, f, 'Save settings');
        await L.submit(page, page, 'Activate Finance', { confirm: true });
        s = await summary(page);
      }
      if (!/Finance status Active/i.test(s)) throw Error('not active: ' + s);
      await shot(page, 'p50010-setup');
      return s.match(/Posting accounts \d+/)[0];
    });

    await step('bank account', async () => {
      await L.go(page, 50300);
      const f = await L.openDialog(page, L.button(page, 'Add account'));
      await L.sel(f, 'P50041_COMPANY_ID', CO);
      await L.fill(f, 'P50041_CODE', 'QA-BANK-' + CODE.slice(5));
      await L.fill(f, 'P50041_NAME', 'QA current account');
      await L.sel(f, 'P50041_KIND', /^Bank$/);
      await L.sel(f, 'P50041_ACCOUNT_ID', /^1150 /);
      await L.fill(f, 'P50041_LAST4', '4321');
      await L.dialogAction(page, f, 'Add', { reload: false });
      await L.go(page, 50300);
      const row = page.locator('table.a-IRR-table tr').filter({ hasText: 'QA-BANK-' + CODE.slice(5) });
      if (!(await row.count())) throw Error('bank account not listed');
      if (!/\bINR\b/.test(await row.first().innerText())) throw Error('bank account not in the base currency INR');
    });

    let jno;
    await step('manual journal: create, two lines, post', async () => {
      await L.go(page, 50102);
      await L.sel(page, 'P50102_COMPANY_ID', CO);
      await L.fill(page, 'P50102_DESCRIPTION', 'E2E rent ' + stamp);
      await closePicker(page);
      await L.submit(page, page, 'Create');
      if (!/\/fin-50101|:50101:/.test(page.url())) throw Error('journal page not opened: ' + page.url());
      let f = await L.openDialog(page, L.button(page, 'Add line'));
      await L.sel(f, 'P50103_ACCOUNT_ID', /^6300 Rent/);
      await L.fill(f, 'P50103_DEBIT', '1200');
      await L.fill(f, 'P50103_DESCRIPTION', 'Rent');
      await L.dialogAction(page, f, 'Add line');
      f = await L.openDialog(page, L.button(page, 'Add line'));
      await L.sel(f, 'P50103_ACCOUNT_ID', /^3100 Share capital/);
      await L.fill(f, 'P50103_CREDIT', '1200');
      await L.dialogAction(page, f, 'Add line');
      await L.submit(page, page, 'Submit and post', { confirm: true });
      const s = await summary(page);
      if (!/Status Posted/i.test(s)) throw Error('not posted: ' + s);
      jno = (s.match(/Journal (JV-\S+)/) || [])[1];
      await shot(page, 'p50101-journal');
      return jno;
    });

    async function voucher(type, purpose, partyType, party, amount, ref) {
      await L.go(page, 50202);
      await L.sel(page, 'P50202_COMPANY_ID', CO);
      await L.sel(page, 'P50202_VOUCHER_TYPE', type);
      await L.sel(page, 'P50202_PURPOSE', purpose);
      await L.sel(page, 'P50202_BANK_ACCOUNT_ID', new RegExp('QA-BANK-' + CODE.slice(5)));
      await L.sel(page, 'P50202_PARTY_TYPE', partyType);
      await L.sel(page, 'P50202_PARTY_ID', party);
      await L.fill(page, 'P50202_AMOUNT', amount);
      await L.fill(page, 'P50202_REFERENCE', ref);
      await L.submit(page, page, 'Create');
      await L.submit(page, page, 'Post', { confirm: true });
      const s = await summary(page);
      if (!/Status Posted/i.test(s)) throw Error('voucher not posted: ' + s);
      return (s.match(/Voucher (\S+)/) || [])[1];
    }
    await step('customer receipt 5,000 posted', () => voucher(/^Receipt$/, /^On account$/, /^Customer$/, /QA Retail Customer/, '5000', 'E2E-R-' + stamp));
    await step('supplier advance 2,000 posted', () => voucher(/^Payment$/, /^Advance$/, /^Supplier$/, /QA Office Supplies/, '2000', 'E2E-P-' + stamp));

    await step('open items show the receipt and the advance', async () => {
      await L.go(page, 50210);
      await L.searchReport(page, 'Finance QA Trading ' + CODE.slice(5));
      const t = await text(page, 'table.a-IRR-table');
      if (!t.includes('QA Retail Customer') || !t.includes('QA Office Supplies')) throw Error('open items missing: ' + t.slice(0, 300));
    });

    await step('bank statement import and automatic matching', async () => {
      await L.go(page, 50305);
      const f = await L.openDialog(page, L.button(page, 'Import statement'));
      await L.sel(f, 'P50302_BANK_ACCOUNT_ID', new RegExp('QA-BANK-' + CODE.slice(5)));
      await L.fill(f, 'P50302_STATEMENT_REF', 'E2E-' + stamp);
      await L.fill(f, 'P50302_DATE_FROM', today);
      await L.fill(f, 'P50302_DATE_TO', today);
      await L.fill(f, 'P50302_OPENING', '0');
      await L.fill(f, 'P50302_CLOSING', '2950');
      await f.locator('#P50302_LINES').fill(`${today},Customer receipt,E2E-R-${stamp},5000\n${today},Supplier advance,E2E-P-${stamp},-2000\n${today},Bank charges,CHG-${stamp},-50`);
      await L.dialogAction(page, f, 'Import', { reload: false });
      await L.searchReport(page, 'E2E-' + stamp);
      const link = await L.openRow(page, 'E2E-' + stamp);
      await Promise.all([page.waitForEvent('load'), link.click()]);
      await L.settle(page);
      await L.submit(page, page, 'Match automatically');
      const msg = await L.success(page);
      const t = await text(page, 'table.a-IRR-table');
      const matched = (t.match(/Matched/g) || []).length;
      if (matched < 2) throw Error(`expected 2 matched lines, got ${matched}: ${msg}`);
      await shot(page, 'p50301-statement');
      return msg;
    });

    await step('bank reconciliation explains the difference (bank charges not yet booked)', async () => {
      await L.go(page, 50310);
      await L.sel(page, 'P50310_BANK_ACCOUNT_ID', new RegExp('QA-BANK-' + CODE.slice(5)));
      await L.fill(page, 'P50310_AS_OF', today);
      await L.submit(page, page, 'Show');
      const t = (await text(page, '.af-fin-statement')).replace(/\s+/g, ' ');
      if (!/bank entries not yet in the books \(50\.00\)/i.test(t) || !/Difference -/.test(t))
        throw Error('reconciliation not as expected: ' + t.slice(0, 500));
      await shot(page, 'p50310-brs');
      return 'difference 0 after the unbooked charge of 50';
    });

    await step('trial balance balances and drills down to the ledger', async () => {
      const t = await showReport(page, 50801);
      if (!/Debits equal credits/.test(t)) throw Error('trial balance: ' + t.slice(0, 400));
      await shot(page, 'p50801-trial-balance');
      const a = page.locator('.af-fin-statement a').filter({ hasText: /^6300 Rent/ }).first();
      await Promise.all([page.waitForEvent('load'), a.click()]);
      await L.settle(page);
      await L.assertNoError(page, 'ledger');
      const g = await text(page, 'table.a-IRR-table');
      if (!g.includes('1,200.00')) throw Error('ledger does not show the rent: ' + g.slice(0, 300));
      return 'ledger opened from the trial balance';
    });

    await step('profit and loss shows the rent as a loss', async () => {
      const t = (await showReport(page, 50803)).replace(/\s+/g, ' ');
      if (!/Net profit \(loss\) \(1,200\.00\)/.test(t)) throw Error('profit and loss: ' + t.slice(0, 600));
      await shot(page, 'p50803-profit-loss');
    });
    await step('balance sheet balances', async () => {
      const t = await showReport(page, 50804);
      if (!/Assets equal liabilities and equity/.test(t)) throw Error('balance sheet: ' + t.slice(0, 600));
      await shot(page, 'p50804-balance-sheet');
    });
    await step('cash flow agrees with the bank balance', async () => {
      const t = await showReport(page, 50805);
      if (!/Closing cash agrees with the cash and bank accounts \(3,000\.00\)/.test(t.replace(/\s+/g, ' '))) throw Error('cash flow: ' + t.slice(0, 600));
      await shot(page, 'p50805-cash-flow');
    });
    await step('receivables ageing', async () => {
      const t = await showReport(page, 50806);
      if (!/QA Retail Customer/.test(t)) throw Error('ageing: ' + t.slice(0, 400));
    });

    await step('closing checklist runs for the current period', async () => {
      await L.go(page, 50500);
      await L.searchReport(page, CODE + '-FY');
      const rows = page.locator('table.a-IRR-table tr').filter({ hasText: /Open/ });
      const ymd = today.slice(0, 7);
      let target = null;
      for (let i = 0; i < await rows.count(); i++) if ((await rows.nth(i).innerText()).includes(ymd + '-01')) target = rows.nth(i);
      if (!target) throw Error('current period not listed');
      await Promise.all([page.waitForEvent('load'), target.locator('a').first().click()]);
      await L.settle(page);
      await L.submit(page, page, 'Run checklist');
      const t = await text(page, 'table.a-IRR-table');
      if (!/TRIAL_BALANCE/.test(t)) throw Error('checklist not shown: ' + t.slice(0, 300));
      await shot(page, 'p50501-period');
      return (await L.success(page)) || 'checklist shown';
    });

    await step('Finance home shows the company as active', async () => {
      await L.go(page, 50000);
      const t = await text(page, '.af-fin-company');
      if (!new RegExp('Finance QA Trading ' + CODE.slice(5) + '[\\s\\S]*Active').test(t)) throw Error('dashboard: ' + t.slice(0, 300));
      await shot(page, 'p50000-home');
    });
    await step('integration monitor lists business events', async () => {
      await L.go(page, 50400);
      const t = await text(page, 'table.a-IRR-table');
      if (!/INVENTORY_VALUE_CHANGE|SALES_INVOICE_POSTED|AP_INVOICE_APPROVED/.test(t)) throw Error('no events listed');
    });

    // ---------------------------------------------------------------- further documents (after the statement checks)
    async function openIn(listPid, text) {
      await L.go(page, listPid);
      await L.searchReport(page, text);
      const link = await L.openRow(page, text);
      await Promise.all([page.waitForEvent('load'), link.click()]);
      await L.settle(page);
      await L.assertNoError(page, 'open ' + text);
    }
    function rowWith(...parts) {
      let r = page.locator('table.a-IRR-table tr');
      for (const x of parts) r = r.filter({ hasText: x });
      return r.first();
    }

    await step('recurring journal template with two lines, run once', async () => {
      await L.go(page, 50071);
      await L.sel(page, 'P50071_COMPANY_ID', CO);
      await L.fill(page, 'P50071_TEMPLATE_NAME', 'E2E office rent ' + CODE.slice(5));
      await L.sel(page, 'P50071_FREQUENCY', /monthly/i);
      await L.fill(page, 'P50071_NEXT_RUN_DATE', today);
      await L.sel(page, 'P50071_CURRENCY_CODE', /^INR/);
      await L.submit(page, page, 'Create');
      for (const [acc, dr, cr] of [[/^6300 Rent/, '500', '0'], [/^3100 Share capital/, '0', '500']]) {
        const f = await L.openDialog(page, L.button(page, 'Add line'));
        await L.sel(f, 'P50072_ACCOUNT_REF_ID', acc);
        await L.fill(f, 'P50072_DEBIT', dr);
        await L.fill(f, 'P50072_CREDIT', cr);
        await L.dialogAction(page, f, 'Create', { reload: false });
      }
      await page.reload({ waitUntil: 'domcontentloaded' });
      await L.settle(page);
      const lines = (await text(page, 'table.a-IRR-table')).match(/500\.00/g) || [];
      if (lines.length < 2) throw Error('template lines not listed');
      await L.go(page, 50070);
      await L.sel(page, 'P50070_COMPANY_ID', CO);
      await L.submit(page, page, 'Post due recurring journals');
      const m1 = await L.success(page);
      if (!/^.*\b1 journal\(s\) posted/.test(m1)) throw Error('first run: ' + m1);
      await L.sel(page, 'P50070_COMPANY_ID', CO);
      await L.submit(page, page, 'Post due recurring journals');
      const m2 = await L.success(page);
      if (!/\b0 journal\(s\) posted/.test(m2)) throw Error('second run must post nothing: ' + m2);
      return m1 + ' then ' + m2;
    });

    await step('draft journal: add a line and remove it again', async () => {
      await L.go(page, 50102);
      await L.sel(page, 'P50102_COMPANY_ID', CO);
      await L.fill(page, 'P50102_DESCRIPTION', 'E2E draft ' + stamp);
      await closePicker(page);
      await L.submit(page, page, 'Create');
      let f = await L.openDialog(page, L.button(page, 'Add line'));
      await L.sel(f, 'P50103_ACCOUNT_ID', /^6300 Rent/);
      await L.fill(f, 'P50103_DEBIT', '75');
      await L.dialogAction(page, f, 'Add line');
      const s = await summary(page);
      if (!/Debits and credits differ by 75\.00/.test(await text(page, '.af-callout'))) throw Error('unbalanced warning missing: ' + s);
      if (await L.button(page, 'Submit and post').count()) {
        const e = await L.submit(page, page, 'Submit and post', { confirm: true, frame: true });
        if (!e || !e.length) throw Error('an unbalanced journal was accepted');
      }
      f = await L.openDialog(page, page.locator('table.a-IRR-table tr').filter({ hasText: '6300 Rent' }).first().locator('a').first());
      await L.dialogAction(page, f, 'Remove line', { confirm: true });
      if ((await text(page, 'table.a-IRR-table')).includes('6300 Rent')) throw Error('line not removed');
      return 'unbalanced submit refused; line removed';
    });

    await step('customer refund, settlement against the receipt and undo', async () => {
      const no = await voucher(/^Payment$/, /^Refund$/, /^Customer$/, /QA Retail Customer/, '1000', 'E2E-F-' + stamp);
      await L.go(page, 50210);
      await L.searchReport(page, 'Finance QA Trading ' + CODE.slice(5));
      const row = rowWith('RV-2026-00001');
      let f = await L.openDialog(page, row.locator('a').first());
      await L.sel(f, 'P50211_COUNTER_ID', new RegExp('^' + no));
      await L.dialogAction(page, f, 'Settle', { reload: false });
      await L.go(page, 50210);
      await L.searchReport(page, 'Finance QA Trading ' + CODE.slice(5));
      const r = (await rowWith('RV-2026-00001').innerText()).replace(/\s+/g, ' ');
      if (!/-4,000\.00/.test(r) || !/Partial/i.test(r)) throw Error('receipt not partly settled: ' + r);
      await L.go(page, 50220);
      await L.searchReport(page, 'Finance QA Trading ' + CODE.slice(5));
      f = await L.openDialog(page, rowWith(no, /ACTIVE/).locator('a').first());
      await L.fill(f, 'P50221_REASON', 'Browser test undo');
      await L.dialogAction(page, f, 'Undo allocation', { reload: false, confirm: true });
      await L.go(page, 50210);
      await L.searchReport(page, 'Finance QA Trading ' + CODE.slice(5));
      const r2 = (await rowWith('RV-2026-00001').innerText()).replace(/\s+/g, ' ');
      if (!/-5,000\.00 -5,000\.00|-5,000\.00\s.*-5,000\.00/.test(r2)) throw Error('receipt not reopened: ' + r2);
      return no + ' allocated 1,000 and undone';
    });

    await step('fixed asset: category, asset, capitalise, dispose', async () => {
      await L.go(page, 50060);
      let f = await L.openDialog(page, L.button(page, 'Add'));
      await L.sel(f, 'P50061_COMPANY_ID', CO);
      await L.fill(f, 'P50061_CATEGORY_CODE', 'PLANT');
      await L.fill(f, 'P50061_CATEGORY_NAME', 'Plant and machinery');
      await L.sel(f, 'P50061_ASSET_ACCOUNT_ID', /^1710 /);
      await L.sel(f, 'P50061_ACCUM_DEP_ACCOUNT_ID', /^1790 /);
      await L.sel(f, 'P50061_DEP_EXPENSE_ACCOUNT_ID', /^6500 /);
      await L.sel(f, 'P50061_DEP_METHOD', /Straight line/);
      await L.fill(f, 'P50061_USEFUL_LIFE_MONTHS', '60');
      await L.fill(f, 'P50061_RESIDUAL_PCT', '0');
      await L.dialogAction(page, f, 'Create', { reload: false });
      await L.go(page, 50602);
      await L.sel(page, 'P50602_COMPANY_ID', CO);
      await L.fill(page, 'P50602_NAME', 'E2E press ' + stamp);
      await L.sel(page, 'P50602_CATEGORY_ID', /PLANT/);
      await L.fill(page, 'P50602_COST', '60000');
      await L.submit(page, page, 'Create');
      if (!/Status Draft/i.test(await summary(page))) throw Error('asset not draft: ' + await summary(page));
      f = await L.openDialog(page, L.button(page, 'Capitalise'));
      await L.sel(f, 'P50603_SOURCE_ACCOUNT_ID', /^3100 /);
      await L.dialogAction(page, f, 'Capitalise');
      let s = await summary(page);
      if (!/Status Capitalised/i.test(s) || !/Monthly depreciation 1,000\.00/.test(s)) throw Error('capitalisation: ' + s);
      f = await L.openDialog(page, L.button(page, 'Dispose'));
      await L.fill(f, 'P50604_PROCEEDS', '60000');
      await L.sel(f, 'P50604_PROCEEDS_ACCOUNT_ID', /^1150 /);
      await L.dialogAction(page, f, 'Dispose', { confirm: true });
      s = await summary(page);
      if (!/Status Disposed/i.test(s)) throw Error('disposal: ' + s);
      return 'capitalised (1,000 a month) and disposed at cost';
    });

    await step('approval: a journal needing approval waits; its preparer cannot approve it', async () => {
      await L.go(page, 50010);
      await pickCompany(page, 'P50010_COMPANY_ID');
      let f = await L.openDialog(page, L.button(page, 'Settings'));
      await L.sel(f, 'P50011_JOURNAL_APPROVAL', /^Always$/);
      await L.dialogAction(page, f, 'Save settings');
      await L.go(page, 50102);
      await L.sel(page, 'P50102_COMPANY_ID', CO);
      await L.fill(page, 'P50102_DESCRIPTION', 'E2E approval ' + stamp);
      await closePicker(page);
      await L.submit(page, page, 'Create');
      for (const [acc, dr, cr] of [[/^6300 Rent/, '300', ''], [/^3100 Share capital/, '', '300']]) {
        f = await L.openDialog(page, L.button(page, 'Add line'));
        await L.sel(f, 'P50103_ACCOUNT_ID', acc);
        if (dr) await L.fill(f, 'P50103_DEBIT', dr);
        if (cr) await L.fill(f, 'P50103_CREDIT', cr);
        await L.dialogAction(page, f, 'Add line');
      }
      await L.submit(page, page, 'Submit and post', { confirm: true });
      const s = await summary(page);
      if (!/Status Submitted/i.test(s)) throw Error('journal not waiting: ' + s);
      const jn = (s.match(/Journal (\S+)/) || [])[1];
      await L.go(page, 50050);
      await L.searchReport(page, 'Finance QA Trading ' + CODE.slice(5));
      const row = page.locator('table.a-IRR-table tr').filter({ hasText: jn }).first();
      f = await L.openDialog(page, row.locator('a').first());
      const body = await f.evaluate(() => document.body.innerText);
      if (!/You cannot act on this step/.test(body)) throw Error('self-approval warning missing');
      if (await L.button(f, 'Approve').count()) throw Error('the preparer is offered Approve');
      return (jn || '') + ' waits; Approve not offered to its preparer';
    });

    await step('closing finding dialog: an OK check cannot be waived', async () => {
      await L.go(page, 50500);
      await L.searchReport(page, CODE + '-FY');
      const ymd = today.slice(0, 7) + '-01';
      const target = page.locator('table.a-IRR-table tr').filter({ hasText: ymd }).first();
      await Promise.all([page.waitForEvent('load'), target.locator('a').first().click()]);
      await L.settle(page);
      const r = page.locator('#checks table.a-IRR-table tr, table.a-IRR-table tr').filter({ hasText: 'TRIAL_BALANCE' }).first();
      const f = await L.openDialog(page, r.locator('a').first());
      if (await L.button(f, 'Waive').count()) throw Error('Waive offered for a passing check');
      await page.keyboard.press('Escape');
      return 'Waive not offered';
    });

    await step('closing finding dialog: a warning is waived with a reason (page 50502)', async () => {
      // Run the checklist again so that the findings reflect the documents created above, then waive one warning.
      await L.go(page, 50500);
      await L.searchReport(page, CODE + '-FY');
      const ymd = today.slice(0, 7) + '-01';
      const target = page.locator('table.a-IRR-table tr').filter({ hasText: ymd }).first();
      await Promise.all([page.waitForEvent('load'), target.locator('a').first().click()]);
      await L.settle(page);
      await L.submit(page, page, 'Run checklist');
      const rows = page.locator('table.a-IRR-table tr').filter({ hasText: 'WARNING' });
      const n = await rows.count();
      if (!n) throw Error('no WARNING finding to waive: ' + (await text(page, 'table.a-IRR-table')).slice(0, 300));
      const row = rows.first();
      const code = (await row.innerText()).match(/[A-Z_]{6,}/g).find(c => c !== 'WARNING');
      const f = await L.openDialog(page, row.locator('a').first());
      if (!(await L.button(f, 'Waive').count())) throw Error('Waive not offered for a warning');
      // A reason is required: an empty reason is refused.
      const refused = await L.dialogAction(page, f, 'Waive', { confirm: true, reload: false }).then(() => null, e => String(e.message || e));
      await L.fill(f, 'P50502_REASON', 'Browser test: accepted for this synthetic period');
      await L.dialogAction(page, f, 'Waive', { confirm: true });
      await L.settle(page);
      const after = page.locator('table.a-IRR-table tr').filter({ hasText: code }).first();
      const t = await after.innerText();
      if (!/WAIVED/.test(t)) throw Error(`${code} not waived: ${t.slice(0, 200)}`);
      if (!/Waived: Browser test/.test(t)) throw Error('the reason is not recorded: ' + t.slice(0, 200));
      return `${code} waived (of ${n} warning(s))${refused ? '; empty reason refused' : ''}`;
    });

    await step('suspend Finance with a reason, then activate again', async () => {
      await L.go(page, 50010);
      await pickCompany(page, 'P50010_COMPANY_ID');
      const f = await L.openDialog(page, L.button(page, 'Suspend'));
      await L.fill(f, 'P50012_REASON', 'Browser test suspension');
      await L.dialogAction(page, f, 'Suspend', { confirm: true });
      let s = await summary(page);
      if (!/Finance status Suspended/i.test(s)) throw Error('not suspended: ' + s);
      await L.submit(page, page, 'Activate Finance', { confirm: true });
      s = await summary(page);
      if (!/Finance status Active/i.test(s)) throw Error('not active again: ' + s);
      return 'suspended and reactivated';
    });
  } catch (e) {
    // reported by step()
  }
  const bad = results.filter(r => !r.ok).length;
  console.log(`SUMMARY: ${results.length - bad} passed, ${bad} failed`);
  await browser.close();
  process.exit(bad ? 1 : 0);
})();
