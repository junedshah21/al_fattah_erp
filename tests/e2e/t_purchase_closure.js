// Browser tests for the Purchase closure work (local isolated QA instance only, synthetic AFPDEMO data):
//   1. Configurable print templates: template chosen from Configuration document templates, built-in fallback,
//      language selector, placeholder catalog, print media, protected URL parameters
//   2. AI assistant readiness page: status (no AI service connected), catalog, preview calls, call log
//   3. Interactive report downloads: CSV and Excel files are produced and contain the report rows
const { chromium } = require('playwright');
const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFileSync } = require('child_process');
const L = require('./purlib');

const SHOTS = process.env.AF_SHOTS_DIR;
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
const shot = async (page, name) => { if (SHOTS) await page.screenshot({ path: path.join(SHOTS, name), fullPage: true }); };
const pageId = page => Number((page.url().match(/[?&]p=\d+:(\d+)/) || page.url().match(/pur-(\d+)/) || [])[1]);

// Open the first row of a list page that belongs to the synthetic demo company.
async function openDemoRow(page, listPid) {
  await L.go(page, listPid);
  await L.searchReport(page, 'Purchase Demo');
  let link;
  if (await page.locator('.a-IRR-table tr').filter({ hasText: 'Purchase Demo' }).count()) {
    link = await L.openRow(page, 'Purchase Demo');
  } else {
    // The company column is not in this report's default view: take the first row of the synthetic demo data
    // (the isolation fixture rows say "Isolation test").
    await L.searchReport(page, '');
    const row = page.locator('.a-IRR-table tr').filter({ has: page.locator('td a') })
      .filter({ hasNotText: /Isolation test|QA North|QA South/ }).first();
    await row.waitFor({ state: 'visible', timeout: 20000 });
    link = row.locator('a').first();
  }
  await Promise.all([page.waitForEvent('load'), link.click()]);
  await L.settle(page);
  await L.assertNoError(page, `row of ${listPid}`);
}

async function clickPrint(page) {
  await Promise.all([page.waitForEvent('load'), L.button(page, 'Print').click()]);
  await L.settle(page);
  await L.assertNoError(page, 'print page');
  if (pageId(page) !== 30055) throw Error('Print did not open page 30055: ' + page.url());
}

async function download(page, format) {
  // Actions menu -> Download -> format -> Download.
  await page.locator('button.a-IRR-button--actions:visible').first().click();
  await page.getByRole('menuitem', { name: /^Download/ }).first().click();
  const dlg = page.locator('.ui-dialog:visible').last();
  await dlg.waitFor({ state: 'visible', timeout: 15000 });
  await dlg.getByText(new RegExp('^\\s*' + format + '\\s*$', 'i')).first().click();
  const [dl] = await Promise.all([page.waitForEvent('download', { timeout: 60000 }),
                                  dlg.getByRole('button', { name: /^Download$/ }).click()]);
  const file = path.join(os.tmpdir(), `af-dl-${process.pid}-${Date.now()}-${dl.suggestedFilename()}`);
  await dl.saveAs(file);
  await page.keyboard.press('Escape').catch(() => {});
  return { file, name: dl.suggestedFilename() };
}

(async () => {
  const browser = await chromium.launch();
  const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 }, acceptDownloads: true });
  const page = await ctx.newPage();
  const jsErrors = [];
  page.on('pageerror', e => jsErrors.push(String(e.message || e)));
  await L.signIn(page);
  const ctx2 = { poNo: null };

  // 1. Print templates.
  await check('order prints with the active Configuration template (DEMO-PO)', async () => {
    await openDemoRow(page, 30050);
    ctx2.poNo = (await L.val(page, 'P30051_PO_NO')) || '';
    await clickPrint(page);
    const tpl = await page.locator('article.af-print-doc').getAttribute('data-template');
    if (tpl !== 'DEMO-PO v1 en') throw Error('template used: ' + tpl);
    const txt = await page.locator('article.af-print-doc').innerText();
    if (!/Please supply the goods below/.test(txt)) throw Error('template header text missing');
    if (ctx2.poNo && !txt.includes(ctx2.poNo)) throw Error('order number missing: ' + ctx2.poNo);
    if (!/synthetic demonstration company/i.test(txt)) throw Error('template footer missing');
    const label = await page.locator('.af-print-template').innerText();
    if (!/Demo purchase order \(synthetic\) \(DEMO-PO, version 1, en\)/.test(label)) throw Error('label: ' + label);
    if (!(await page.locator('table.af-print-table td').count())) throw Error('no order lines');
    return `${ctx2.poNo} -> ${tpl}`;
  });

  await check('print page offers template languages, placeholders and a way back', async () => {
    const opts = await page.locator('#P30055_LANG option').allInnerTexts();
    if (!opts.some(o => /Session language/.test(o)) || !opts.includes('en')) throw Error('options: ' + opts.join(','));
    await page.selectOption('#P30055_LANG', 'en');
    await page.waitForTimeout(2500);
    const tpl = await page.locator('article.af-print-doc').getAttribute('data-template');
    if (tpl !== 'DEMO-PO v1 en') throw Error('after language refresh: ' + tpl);
    const ph = await page.locator('body').innerText();
    if (!/\{\{supplier_name\}\}/.test(ph) || !/\{\{lines\}\}/.test(ph)) throw Error('placeholder catalog missing');
    const back = page.locator('a', { hasText: 'Back to document' });
    if (!(await back.count())) throw Error('no back link');
    await page.emulateMedia({ media: 'print' });
    const hidden = await page.locator('#P30055_LANG').isVisible();
    await shot(page, 'closure-print-po-template.png');
    await page.emulateMedia({ media: 'screen' });
    if (hidden) throw Error('screen-only controls are printed');
    await Promise.all([page.waitForEvent('load'), back.first().click()]);
    if (pageId(page) !== 30051) throw Error('back went to ' + page.url());
    return `languages: ${opts.join(', ')}; controls hidden in print media`;
  });

  await check('requisition prints with its own template (DEMO-PR)', async () => {
    await openDemoRow(page, 30030);
    await clickPrint(page);
    const tpl = await page.locator('article.af-print-doc').getAttribute('data-template');
    if (tpl !== 'DEMO-PR v1 en') throw Error('template used: ' + tpl);
    const txt = await page.locator('article.af-print-doc').innerText();
    if (!/Not an order to a supplier/.test(txt)) throw Error('footer missing');
    return tpl;
  });

  await check('documents without a template use the built-in layout (goods receipt)', async () => {
    await openDemoRow(page, 30070);
    await clickPrint(page);
    const tpl = await page.locator('article.af-print-doc').getAttribute('data-template');
    if (tpl !== 'built-in') throw Error('template used: ' + tpl);
    const label = await page.locator('.af-print-template').innerText();
    if (!/Built-in layout/.test(label)) throw Error('label: ' + label);
    await shot(page, 'closure-print-receipt-builtin.png');
    return tpl;
  });

  await check('supplier invoice record prints', async () => {
    await openDemoRow(page, 30080);
    await clickPrint(page);
    const txt = await page.locator('article.af-print-doc').innerText();
    if (!/Supplier invoice record/.test(txt)) throw Error('title missing');
    return 'built-in layout';
  });

  await check('print parameters cannot be changed in the URL', async () => {
    await page.goto(`${L.BASE}/f?p=${L.APP}:30055:${L.session()}::NO::P30055_DOC_TYPE,P30055_DOC_ID:PURCHASE_ORDER,1`,
                    { waitUntil: 'domcontentloaded' });
    const body = await page.locator('body').innerText();
    if (!/checksum|session state protection|not authorized|session has ended/i.test(body)) throw Error('URL tampering not refused');
    if (await page.locator('article.af-print-doc').count()) throw Error('a document was rendered');
    return 'refused by session state protection';
  });

  // 2. AI assistant readiness.
  await check('AI readiness page states that no AI service is connected', async () => {
    await L.go(page, 30142);
    const txt = await page.locator('body').innerText();
    if (!/Assistant status: Not Connected/i.test(txt)) throw Error('status text missing');
    if (!/No AI service is connected/i.test(txt)) throw Error('explanation missing');
    for (const t of ['PUR_OPEN_APPROVALS', 'PUR_DOCUMENT_SUMMARY', 'PUR_SUPPLIER_OVERVIEW', 'PUR_SPEND_SUMMARY', 'PUR_OVERDUE_DELIVERIES']) {
      if (!txt.includes(t)) throw Error('catalog misses ' + t);
    }
    if (/api[_-]?key|sk-[a-z0-9]{8}/i.test(await page.content())) throw Error('credential-like text on page');
    return '5 read-only tools listed';
  });

  async function preview(tool, args) {
    await L.sel(page, 'P30142_TOOL', new RegExp('\\(' + tool + '\\)'));
    await L.sel(page, 'P30142_COMPANY', /Purchase Demo/);
    await page.fill('#P30142_ARGS', args);
    await L.submit(page, page, 'Run preview');
    await L.assertNoError(page, 'AI preview');
    return page.locator('pre.af-json').innerText();
  }
  await check('AI preview runs a read-only tool for an authorized company', async () => {
    const out = await preview('PUR_SPEND_SUMMARY', '{"days":365}');
    const j = JSON.parse(out);
    if (j.outcome !== 'OK' || !Array.isArray(j.rows)) throw Error(out.slice(0, 200));
    return `${j.rows.length} supplier rows`;
  });
  await check('AI preview refuses invalid arguments and the call log records outcomes only', async () => {
    const out = await preview('PUR_DOCUMENT_SUMMARY', '{"doc_type":"PURCHASE_ORDER"}');
    const j = JSON.parse(out);
    if (j.outcome !== 'INVALID_INPUT' || j.rows.length) throw Error(out.slice(0, 200));
    const log = await page.locator('body').innerText();
    if (!/INVALID_INPUT|Invalid Input/i.test(log) || !/PUR_SPEND_SUMMARY/.test(log)) throw Error('call log does not show the calls');
    await shot(page, 'closure-ai-readiness.png');
    return 'INVALID_INPUT logged';
  });

  // 3. Downloads.
  await check('purchase order list downloads as CSV', async () => {
    await L.go(page, 30050);
    await L.searchReport(page, 'Purchase Demo');
    const { file, name } = await download(page, 'CSV');
    const csv = fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, '');
    fs.unlinkSync(file);
    const lines = csv.split(/\r?\n/).filter(Boolean);
    if (!/Number/.test(lines[0]) || !/Supplier/.test(lines[0])) throw Error('header: ' + lines[0].slice(0, 200));
    if (lines.length < 2 || !/PO-\d{4}-\d+/.test(csv)) throw Error('no order rows');
    if (/<script|ORA-\d{5}/i.test(csv)) throw Error('unexpected content');
    return `${name}: ${lines.length - 1} rows`;
  });
  await check('purchase order list downloads as Excel (xlsx)', async () => {
    const { file, name } = await download(page, 'Excel');
    const buf = fs.readFileSync(file);
    if (buf.slice(0, 2).toString() !== 'PK') { fs.unlinkSync(file); throw Error('not an xlsx zip: ' + name); }
    let text = '';
    for (const part of ['xl/sharedStrings.xml', 'xl/worksheets/sheet1.xml']) {
      try { text += execFileSync('unzip', ['-p', file, part]).toString(); } catch (e) { /* part may be absent */ }
    }
    fs.unlinkSync(file);
    if (!/PO-\d{4}-\d+/.test(text) || !/Supplier/.test(text)) throw Error('workbook does not contain the order rows');
    return name;
  });
  await check('supplier list downloads as CSV', async () => {
    await L.go(page, 30020);
    const { file, name } = await download(page, 'CSV');
    const csv = fs.readFileSync(file, 'utf8');
    fs.unlinkSync(file);
    if (!/\(synthetic\)/.test(csv)) throw Error('supplier rows missing');
    return name;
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
