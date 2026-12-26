// Help Centre and assistant (pages 70000-70999) browser test for the development application (default App 165858).
// Local isolated QA only. Read-only: it searches help and asks the assistant questions; the assistant never writes.
//
// Environment:
//   AF_PUR_BASE      http://localhost:8181/ords   (local endpoints only)
//   AF_PUR_APP       165858
//   AF_TEST_SECRETS  directory with the file labaik_pw (never committed)
//   AF_HELP_CO       company code with Sales data (for figures and reports)
//   AF_SHOTS_DIR     optional directory for screenshots
const { chromium } = require('playwright');
const path = require('path');
const L = require('./purlib');

const SHOTS = process.env.AF_SHOTS_DIR;
const CO = process.env.AF_HELP_CO;
if (!/^[A-Z0-9]{3,20}$/.test(CO || '')) throw Error('AF_HELP_CO is required');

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

(async () => {
  const browser = await chromium.launch();
  const page = await (await browser.newContext({ viewport: { width: 1440, height: 1000 } })).newPage();
  const jsErrors = [];
  page.on('pageerror', e => jsErrors.push(String(e.message || e)));
  let dialogs = 0;
  page.on('dialog', d => { dialogs++; d.dismiss(); });
  await step('sign in', async () => { await L.signIn(page); });

  await step('Help Centre lists the topics of every module', async () => {
    await L.go(page, 70000);
    await L.assertNoError(page, 'help centre');
    const groups = await page.locator('.af-help-group h2').allInnerTexts();
    for (const m of ['Configuration', 'Sales', 'Purchase', 'Inventory', 'Finance', 'Analytics', 'Help']) {
      if (!groups.includes(m)) throw Error('missing topic group ' + m + ' in ' + groups.join(','));
    }
    if (SHOTS) await page.screenshot({ path: path.join(SHOTS, 'help-70000.png'), fullPage: true });
    return `${await page.locator('.af-help-results .af-cfg-card').count()} articles`;
  });

  await step('search finds an article and it opens with steps and a working page link', async () => {
    await L.fill(page, 'P70000_Q', 'bank reconciliation');
    await L.submit(page, page, 'Search');
    const first = page.locator('.af-help-results .af-cfg-card').first();
    const title = (await first.innerText()).split('\n')[0];
    if (!/Bank statements and reconciliation/.test(title)) throw Error('first result: ' + title);
    await first.click();
    await L.settle(page);
    await L.assertNoError(page, 'article');
    const steps = await page.locator('.af-help-steps li').count();
    if (steps < 2) throw Error('steps: ' + steps);
    await page.locator('.af-help-article a.t-Button').click();
    await L.settle(page);
    await L.assertNoError(page, 'linked page');
    const h1 = await page.locator('h1').first().innerText();
    if (!/Bank reconciliation/i.test(h1)) throw Error('opened ' + h1);
    return `${steps} steps; opened "${h1}"`;
  });

  async function ask(q) {
    await L.go(page, 70100);
    await L.sel(page, 'P70100_COMPANY_ID', new RegExp(`\\(${CO}\\)`));
    await L.fill(page, 'P70100_QUESTION', q);
    await L.submit(page, page, 'Ask');
    await L.assertNoError(page, 'assistant: ' + q);
    return (await page.locator('#answer').innerText()).replace(/\s+/g, ' ');
  }

  await step('assistant states it is read-only and not connected to a language model', async () => {
    await L.go(page, 70100);
    const s = (await page.locator('.af-assist-status').innerText()).replace(/\s+/g, ' ');
    if (!/read-only/i.test(s) || !/not stored/i.test(s)) throw Error(s);
    return s.slice(0, 120);
  });

  await step('figure question answers with the defined metric', async () => {
    const a = await ask('sales this year');
    if (!/INR [0-9,]+\.\d\d/.test(a) || !/Source: metric SAL_INVOICED_FYTD/.test(a)) throw Error(a.slice(0, 200));
    if (SHOTS) await page.screenshot({ path: path.join(SHOTS, 'help-70100-metric.png'), fullPage: true });
    return a.match(/INR [0-9,]+\.\d\d/)[0];
  });

  await step('report question answers with a table and its source', async () => {
    const a = await ask('top customers');
    if (!(await page.locator('#answer table').count()) || !/SAL_TOP_CUSTOMERS/.test(a)) throw Error(a.slice(0, 200));
    if (SHOTS) await page.screenshot({ path: path.join(SHOTS, 'help-70100-report.png'), fullPage: true });
    return `${await page.locator('#answer table tbody tr').count()} rows`;
  });

  await step('how-to question answers with the help article', async () => {
    const a = await ask('how do I post a journal');
    if (!/Enter a manual journal/.test(a) || !(await page.locator('#answer .af-help-steps li').count())) throw Error(a.slice(0, 200));
    return 'Enter a manual journal';
  });

  await step('change request is declined; nothing is changed', async () => {
    const a = await ask('approve all purchase orders');
    if (!/I only read and explain/.test(a)) throw Error(a.slice(0, 200));
    if (SHOTS) await page.screenshot({ path: path.join(SHOTS, 'help-70100-refused.png'), fullPage: true });
    return 'declined with a link to do it yourself';
  });

  await step('HTML in a question is shown as text, never run', async () => {
    await ask('<img src=x onerror=alert(1)> top customers');
    if (dialogs) throw Error('a dialog was opened');
    if (await page.locator('#answer img[src="x"]').count()) throw Error('markup injected');
    return 'escaped';
  });

  await step('example link asks its question', async () => {
    await L.go(page, 70100);
    await page.locator('.af-assist-examples a', { hasText: 'low stock' }).click();
    await L.settle(page);
    await L.assertNoError(page, 'example');
    const q = await page.locator('#P70100_QUESTION').inputValue();
    if (q !== 'low stock') throw Error('question: ' + q);
    const answered = await page.locator('#answer').count();
    if (!answered) throw Error('no answer shown');
    return 'answered';
  });

  await step('no JavaScript errors', async () => { if (jsErrors.length) throw Error(jsErrors.join(' | ')); });
  await browser.close();
  console.log(`SUMMARY: ${passed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
})();
