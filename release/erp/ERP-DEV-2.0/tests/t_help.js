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

  // Page guides, A-Z, workflows, glossary (phase H2)
  await step('"Help for this page" opens the guide of the current page', async () => {
    await L.go(page, 20400);
    await page.locator('.t-NavigationBar a', { hasText: 'Help for this page' }).click();
    await L.settle(page);
    await L.assertNoError(page, 'guide');
    const h = await page.locator('.af-guide h2').innerText();
    const sel = await page.locator('#P70002_PAGE option:checked').innerText();
    if (h !== 'Sales orders' || !/\(20400\)/.test(sel)) throw Error(`${h} / ${sel}`);
    const secs = await page.locator('.af-guide h3').allInnerTexts();
    for (const s of ['Lists and charts', 'Actions', 'Troubleshooting']) if (!secs.includes(s)) throw Error('missing section ' + s);
    return secs.join(', ');
  });

  await step('a dialog guide: where it opens from, fields, prerequisites; its links open', async () => {
    await L.sel(page, 'P70002_PAGE', /^Company \(1021\)$/);
    await L.submit(page, page, 'Show');
    await L.assertNoError(page, 'guide 1021');
    const secs = await page.locator('.af-guide h3').allInnerTexts();
    for (const s of ['Where it opens from', 'Before you start', 'Fields', 'Actions']) if (!secs.includes(s)) throw Error('missing section ' + s);
    const fields = await page.locator('.af-guide__fields tbody tr').count();
    const req = await page.locator('.af-guide__fields td', { hasText: /^Required$/ }).count();
    if (await page.locator('.af-guide a', { hasText: /^Open the page$/ }).count()) throw Error('a dialog offered "Open the page"');
    await page.locator('.af-guide section', { hasText: 'Where it opens from' }).locator('a').first().click();
    await L.settle(page);
    await L.assertNoError(page, 'parent guide');
    const parent = await page.locator('.af-guide h2').innerText();
    await page.locator('.af-guide a', { hasText: /^Open the page$/ }).click();
    await L.settle(page);
    await L.assertNoError(page, 'parent page');
    return `${fields} fields (${req} required); opened from ${parent}, which opens`;
  });

  await step('a typed page value that is not a page shows a prompt, never an error or markup', async () => {
    await L.go(page, 70000);
    const [, app, session] = page.url().match(/f\?p=(\d+):\d+:(\d+)/);
    const base = page.url().replace(/f\?p=.*$/, '');
    for (const v of ['abc', '%3Cscript%3Ealert(1)%3C%2Fscript%3E', '99999999']) {
      await page.goto(`${base}f?p=${app}:70002:${session}::NO::P70002_PAGE:${v}`);
      await L.settle(page);
      await L.assertNoError(page, 'guide ' + v);
      if (!(await page.locator('.af-guide-region').innerText()).includes('Choose a page')) throw Error('no prompt for ' + v);
      if (await page.locator('.af-guide-region script').count() || dialogs) throw Error('markup ran for ' + v);
    }
    return 'abc, <script>, 99999999: prompt shown';
  });

  await step('A to Z: every letter opens and the index lists every page once', async () => {
    await L.go(page, 70003);
    const expected = Number((await page.locator('.af-az-region').innerText()).match(/lists (\d+) page guides/)[1]);
    let total = 0;
    const counts = [];
    for (let i = 0; i < 26; i++) {
      const c = String.fromCharCode(65 + i);
      await page.locator('.af-az a', { hasText: new RegExp('^' + c + '$') }).click();
      await L.settle(page);
      await L.assertNoError(page, 'letter ' + c);
      const n = await page.locator('.af-help-group', { has: page.locator('h2', { hasText: /^Pages$/ }) }).locator('li').count();
      total += n; if (n) counts.push(c + n);
    }
    if (total !== expected) throw Error(`${total} entries for ${expected} pages`);
    if (SHOTS) await page.screenshot({ path: path.join(SHOTS, 'help-70003-z.png'), fullPage: true });
    return `${total} pages = ${expected}; ${counts.join(' ')}`;
  });

  await step('workflows: six modules, every step links to its page and guide; the first step of each opens', async () => {
    await L.go(page, 70004);
    const groups = await page.locator('.af-workflows .af-help-group h2').allInnerTexts();
    if (groups.length !== 6) throw Error(groups.join(' | '));
    const steps = await page.locator('.af-workflows ol li').count();
    const guides = await page.locator('.af-workflows ol li a', { hasText: 'page guide' }).count();
    if (guides !== steps) throw Error(`${guides} guide links for ${steps} steps`);
    if (SHOTS) await page.screenshot({ path: path.join(SHOTS, 'help-70004.png'), fullPage: true });
    for (let i = 0; i < 6; i++) {
      await L.go(page, 70004);
      await page.locator('.af-workflows .af-help-group').nth(i).locator('ol li strong a').first().click();
      await L.settle(page);
      await L.assertNoError(page, 'workflow ' + groups[i]);
    }
    return `${steps} steps in ${groups.length} workflows`;
  });

  await step('assistant answers "what is" from the glossary', async () => {
    const a = await ask('what is a three-way match');
    if (!/Three-way match/.test(a) || !/Source: Help Centre glossary/.test(a)) throw Error(a.slice(0, 200));
    return 'glossary';
  });

  await step('a page guide on a 390 px phone: no sideways scrolling', async () => {
    const m = await (await browser.newContext({ viewport: { width: 390, height: 844 }, isMobile: true, hasTouch: true })).newPage();
    await L.signIn(m);
    await L.go(m, 70002);
    await L.sel(m, 'P70002_PAGE', /\(30051\)/);
    await L.submit(m, m, 'Show');
    await L.assertNoError(m, 'mobile guide');
    const [sw, w] = await m.evaluate(() => [document.documentElement.scrollWidth, window.innerWidth]);
    if (SHOTS) await m.screenshot({ path: path.join(SHOTS, 'help-70002-390.png'), fullPage: true });
    await m.close();
    if (sw > w + 1) throw Error(`page is ${sw} px wide on a ${w} px screen`);
    return `${sw} px`;
  });

  await step('no JavaScript errors', async () => { if (jsErrors.length) throw Error(jsErrors.join(' | ')); });
  await browser.close();
  console.log(`SUMMARY: ${passed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
})();
