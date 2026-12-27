// Browser company-isolation test with two separate synthetic users (local isolated QA instance only).
// Fixture: purchase_isolation_fixture.sql (companies AFPQAN / AFPQAS, one submitted requisition each) and the
// non-developer APEX accounts QA_NORTH / QA_SOUTH whose passwords are in AF_TEST_SECRETS/qa_north_pw, qa_south_pw.
//   1. Each user sees only their own company in lists, select lists and the approval inbox
//   2. Another company's records cannot be opened through URLs (own checksum or none)
//   3. Another company cannot be queried through the AI preview by changing the submitted value
//   4. A normal company (self-approval off by default) cannot approve its own requisition; the synthetic demo
//      company's self-approval setting has no effect on these users
const { chromium } = require('playwright');
const path = require('path');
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
const refused = txt => /checksum|session state protection|not authorized|not found or is not in your companies|session has ended|no data found/i.test(txt);
const USERS = {
  north: { user: 'QA_NORTH', pwFile: 'qa_north_pw', company: 'QA North Trading (synthetic)', own: 'AFPQAN', other: 'AFPQAS' },
  south: { user: 'QA_SOUTH', pwFile: 'qa_south_pw', company: 'QA South Industries (synthetic)', own: 'AFPQAS', other: 'AFPQAN' },
};
const FOREIGN = /QA South Industries|AFPQAS|Purchase Demo|Alpha Office Supplies|PO-2026-00001/;

(async () => {
  const browser = await chromium.launch();
  const info = {};

  // The real development application admits only its owner account: the QA users are refused at sign-in there.
  // The rest of this test runs on the isolated copy (AF_PUR_APP=965858) built by make_qa_multiuser_copy.py.
  const ownerOnlyApp = process.env.AF_OWNER_ONLY_APP || '165858';
  if (L.APP === ownerOnlyApp) throw Error('Run the two-user steps on the QA copy (AF_PUR_APP=965858), not ' + ownerOnlyApp);
  await check(`application ${ownerOnlyApp} refuses both QA users at sign-in (owner-only development app)`, async () => {
    const fs = require('fs');
    for (const u of [USERS.north, USERS.south]) {
      const c = await browser.newContext();
      const p = await c.newPage();
      await p.goto(`${L.BASE}/f?p=${ownerOnlyApp}:9999`, { waitUntil: 'domcontentloaded' });
      await p.fill('#P9999_USERNAME', u.user);
      await p.fill('#P9999_PASSWORD', fs.readFileSync(path.join(process.env.AF_TEST_SECRETS, u.pwFile), 'utf8').trim());
      await p.getByRole('button', { name: /sign in/i }).click();
      await p.waitForLoadState('load');
      await p.waitForTimeout(1500);
      const body = await p.locator('body').innerText();
      const sess = await p.evaluate(() => window.apex?.env?.APP_PAGE_ID);
      await c.close();
      if (!/dedicated development account/i.test(body) || String(sess) !== '9999') throw Error(u.user + ' was not refused');
    }
    return 'both refused';
  });

  // South first: collect the identifiers North will try to reach.
  {
    const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 } });
    const page = await ctx.newPage();
    await L.signIn(page, USERS.south);
    await check('South signs in and sees only its own requisition', async () => {
      await L.go(page, 30030);
      const txt = await page.locator('.a-IRR').first().innerText();
      if (!/Isolation test requisition of AFPQAS/.test(txt)) throw Error('own requisition not listed');
      if (/AFPQAN|Laptops for new operations/.test(txt)) throw Error('other company rows visible');
      const href = await page.locator('.a-IRR tr').filter({ hasText: 'AFPQAS' }).locator('td a').first().getAttribute('href');
      info.southReqUrl = new URL(href, page.url()).href;
      info.southSession = L.session();
      return new URL(info.southReqUrl).pathname.split('/').pop();
    });
    await check('South company id is taken from its own AI preview list', async () => {
      await L.go(page, 30142);
      const opts = await page.locator('#P30142_COMPANY option').evaluateAll(os => os.filter(o => o.value).map(o => [o.value, o.text]));
      if (opts.length !== 1 || !opts[0][1].startsWith(USERS.south.company)) throw Error(JSON.stringify(opts));
      info.southCompanyId = opts[0][0];
      return `1 company in list`;
    });
    await ctx.close();
  }

  const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 } });
  const page = await ctx.newPage();
  const jsErrors = [];
  page.on('pageerror', e => jsErrors.push(String(e.message || e)));
  await L.signIn(page, USERS.north);
  const north = L.session();

  for (const [pid, what] of [[30030, 'requisitions'], [30050, 'purchase orders'], [30020, 'suppliers'], [30070, 'receipts'],
                             [30080, 'supplier invoices'], [30010, 'approval inbox'], [30131, 'Purchase access'], [30140, 'settings']]) {
    await check(`North sees no other company's data: ${what}`, async () => {
      await L.go(page, pid);
      const txt = await page.locator('main, #main, body').first().innerText();
      const m = txt.match(FOREIGN);
      if (m) throw Error('foreign data visible: ' + m[0]);
      return pid === 30030 ? (/AFPQAN/.test(txt) ? 'own requisition listed' : 'empty') : 'none';
    });
  }

  await check('North company select lists contain only its own company', async () => {
    await L.go(page, 30031);
    const opts = await page.locator('#P30031_COMPANY_ID option').evaluateAll(os => os.filter(o => o.value).map(o => o.text));
    if (opts.length !== 1 || !opts[0].startsWith(USERS.north.company)) throw Error(JSON.stringify(opts));
    await L.go(page, 30142);
    const ai = await page.locator('#P30142_COMPANY option').evaluateAll(os => os.filter(o => o.value).map(o => o.text));
    if (ai.length !== 1 || !ai[0].startsWith(USERS.north.company)) throw Error('AI list: ' + JSON.stringify(ai));
    return opts[0];
  });

  await check("North cannot open South's requisition with South's link", async () => {
    const u = info.southReqUrl.replace(info.southSession, north);
    await page.goto(u, { waitUntil: 'domcontentloaded' });
    const body = await page.locator('body').innerText();
    if (/AFPQAS/.test(body)) throw Error('South requisition shown');
    if (!refused(body)) throw Error('no refusal shown: ' + body.slice(0, 200));
    return 'refused';
  });

  await check("North cannot print South's requisition by URL", async () => {
    const id = (info.southReqUrl.match(/P30031_REQ_ID[:=,]*[^0-9]*(\d+)/i) || info.southReqUrl.match(/(\d+)(?:&|$)/) || [])[1];
    await page.goto(`${L.BASE}/f?p=${L.APP}:30055:${north}::NO::P30055_DOC_TYPE,P30055_DOC_ID:PURCHASE_REQUISITION,${id || 1}`,
                    { waitUntil: 'domcontentloaded' });
    const body = await page.locator('body').innerText();
    if (await page.locator('article.af-print-doc').count()) throw Error('a document was printed');
    if (!refused(body)) throw Error('no refusal: ' + body.slice(0, 200));
    return 'refused';
  });

  await check('North cannot query South through the AI preview by changing the submitted company', async () => {
    await L.go(page, 30142);
    await L.sel(page, 'P30142_TOOL', /\(PUR_SPEND_SUMMARY\)/);
    await page.evaluate(id => {
      const s = document.getElementById('P30142_COMPANY');
      const o = document.createElement('option'); o.value = id; o.text = 'tampered'; s.appendChild(o); s.value = id;
    }, info.southCompanyId);
    await page.fill('#P30142_ARGS', '{"days":730}');
    const res = await L.submit(page, page, 'Run preview', { frame: true });
    const body = await page.locator('body').innerText();
    const pre = await page.locator('pre.af-json').innerText().catch(() => '');
    if (pre) {
      const j = JSON.parse(pre);
      if (j.outcome !== 'DENIED' || j.rows.length) throw Error('not denied: ' + pre.slice(0, 200));
      return 'DENIED by the database interface';
    }
    if (!/not in the list of values|invalid|not authorized|checksum/i.test(body + JSON.stringify(res || ''))) throw Error('no refusal shown');
    return 'refused by APEX list validation';
  });

  await check("North's own requisition cannot be approved by North (self-approval off by default)", async () => {
    await L.go(page, 30010);
    const txt = await page.locator('.a-IRR').first().innerText();
    if (!/QA_NORTH/.test(txt)) throw Error('own approval step not in inbox: ' + txt.slice(0, 200));
    const link = await L.openRow(page, 'QA_NORTH');
    const frame = await L.openDialog(page, link);
    const ftxt = await frame.locator('body').innerText();
    if (!/You cannot act on this step/.test(ftxt)) throw Error('no segregation notice');
    if (await frame.locator('button:visible', { hasText: /^\s*Approve\s*$/ }).count()) throw Error('Approve button offered');
    if (SHOTS) await page.screenshot({ path: path.join(SHOTS, 'isolation-north-own-approval.png') });
    return 'no Approve button; segregation notice shown';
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
