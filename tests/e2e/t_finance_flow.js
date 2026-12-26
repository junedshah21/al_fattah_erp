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
  } catch (e) {
    // reported by step()
  }
  const bad = results.filter(r => !r.ok).length;
  console.log(`SUMMARY: ${results.length - bad} passed, ${bad} failed`);
  await browser.close();
  process.exit(bad ? 1 : 0);
})();
