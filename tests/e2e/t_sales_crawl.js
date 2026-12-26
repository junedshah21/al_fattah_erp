// Sales module browser smoke crawl for the development application (default App 165858).
// Local isolated QA only: signs in with an Oracle APEX account, opens every Sales page reachable
// from the navigation and follows checksummed links (records and dialogs) one level deep.
// Read-only: it never clicks buttons that submit. Reports page errors, error regions and ORA text.
// Stylesheets: every stylesheet request must succeed (no 4xx/5xx), and every Sales page must have the
// module stylesheet aferp-modules applied with its Sales rules (.af-credit) and the Inventory rules kept (.af-wh-card).
// Every generated Sales page must be reached (directly, through a checksummed link or a dialog).
//
// Environment:
//   AF_PUR_BASE   http://localhost:8181/ords   (local endpoints only)
//   AF_PUR_APP    165858
//   AF_PUR_USER   AFERP_DEV_OWNER
//   AF_TEST_SECRETS directory with the file labaik_pw (never committed)
//   AF_SHOTS_DIR  optional directory for screenshots
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');

const BASE = process.env.AF_PUR_BASE || 'http://localhost:8181/ords';
const APP = process.env.AF_PUR_APP || '165858';
const USER = process.env.AF_PUR_USER || 'AFERP_DEV_OWNER';
const SECRETS = process.env.AF_TEST_SECRETS || path.join(__dirname, '.local');
const SHOTS = process.env.AF_SHOTS_DIR;
const DEPTH = Number(process.env.AF_CRAWL_DEPTH || 3);
const u = new URL(BASE);
if (u.protocol !== 'http:' || !['localhost', '127.0.0.1'].includes(u.hostname)) throw Error('Local QA endpoints only');

const START = [20000,20001,20050,20060,20100,20107,20150,20151,20153,20155,20157,20159,20161,20163,20165,20167,20190,20192,20200,20201,20202,20205,20207,20210,20211,20300,20304,20310,20314,20320,20324,20400,20403,20406,20404,20407,20408,20500,20510,20600,20610,20620,20700,20704,20800,20802,20810,20820,20900,20901,20902,20903,20904,20905,20906,20907,20990];
const ALL = [20000,20001,20050,20051,20060,20100,20101,20102,20103,20104,20105,20106,20107,20150,20151,20152,20153,20154,20155,20156,20157,20158,20159,20160,20161,20162,20163,20164,20165,20166,20167,20168,20190,20191,20192,20193,20200,20201,20202,20203,20205,20206,20207,20208,20209,20210,20211,20300,20301,20302,20303,20304,20305,20310,20311,20312,20313,20314,20315,20320,20321,20322,20323,20324,20400,20401,20402,20403,20404,20405,20406,20407,20408,20500,20501,20502,20503,20510,20511,20512,20513,20514,20515,20516,20517,20600,20601,20602,20604,20610,20611,20612,20613,20614,20620,20621,20700,20701,20702,20703,20704,20705,20800,20801,20802,20810,20811,20820,20900,20901,20902,20903,20904,20905,20906,20907,20950,20990];

async function pageState(page) {
  return page.evaluate(() => {
    const visible = el => el.getClientRects().length > 0 && el.textContent.trim();
    const errs = [...document.querySelectorAll('.t-Alert--danger,.apex-page-error,.a-Notification--error,#t_Alert_Notification .t-Alert--warning')]
      .filter(visible).map(e => e.innerText.trim().slice(0, 300));
    const body = document.body ? document.body.innerText : '';
    const ora = (body.match(/(ORA-\d{5}[^\n]{0,160}|PLS-\d{5}[^\n]{0,160}|checksum[^\n]{0,120}|Error processing[^\n]{0,160})/gi) || []).slice(0, 3);
    // Module stylesheet: loaded and carrying the Inventory rules (same-origin sheets are readable).
    let moduleCss = null;
    for (const s of document.styleSheets) {
      if (!/aferp-modules/.test(s.href || '')) continue;
      let rules = '';
      try { rules = [...s.cssRules].map(r => r.selectorText || '').join(' '); } catch (e) { rules = ''; }
      moduleCss = { href: s.href.replace(/^.*\/files\//, 'files/'), inv: /\.af-wh-card/.test(rules) && /\.af-credit/.test(rules) };
      if (moduleCss.inv) break;
    }
    return { pageId: String(window.apex?.env?.APP_PAGE_ID || ''), title: document.title, errs, ora, moduleCss };
  });
}

function linksIn(raw) {
  // Record links are plain hrefs; dialog links are "#action$a-dialog-open?url=<encoded url>" inside JavaScript.
  let html = raw.replace(/\\u([0-9a-fA-F]{4})/g, (_, h) => String.fromCharCode(parseInt(h, 16))).replace(/&amp;/g, '&');
  html = html.replace(/a-dialog-open\?url=([^&'"]+)/g, (_, x) => ' ' + decodeURIComponent(x) + ' ');
  const out = new Set();
  for (const m of html.matchAll(/\/ords\/r\/[a-z0-9_-]+\/[a-z0-9_-]+\/sal-20\d{3}[^"'\s<>]*/gi)) out.add(m[0]);
  return [...out];
}

(async () => {
  const pw = fs.readFileSync(path.join(SECRETS, 'labaik_pw'), 'utf8').trim();
  const browser = await chromium.launch();
  const ctx = await browser.newContext({ viewport: { width: 1440, height: 900 } });
  const page = await ctx.newPage();
  let pageErrors = [];
  let cssFailures = [];
  page.on('pageerror', e => pageErrors.push(String(e).slice(0, 200)));
  page.on('response', r => { if (r.request().resourceType() === 'stylesheet' && r.status() >= 400) cssFailures.push(r.status() + ' ' + r.url().replace(/^.*\/ords\//, '')); });
  // A missing stylesheet can also end as an aborted request (Chromium reports a 404 stylesheet as net::ERR_ABORTED).
  page.on('requestfailed', r => { if (r.resourceType() === 'stylesheet') cssFailures.push((r.failure()?.errorText || 'failed') + ' ' + r.url().replace(/^.*\/ords\//, '')); });
  const cssSources = new Map();   // where the module stylesheet came from -> pages
  // Wait for "load": APEX binds the Sign in button in its page scripts; clicking earlier can do nothing.
  await page.goto(`${BASE}/f?p=${APP}:9999`, { waitUntil: 'load' });
  await page.fill('#P9999_USERNAME', USER);
  await page.fill('#P9999_PASSWORD', pw);
  await Promise.all([page.waitForURL(x => !/:9999|\/login/.test(String(x)), { timeout: 60000 }),
                     page.getByRole('button', { name: /sign in/i }).click()]);
  await page.waitForLoadState('domcontentloaded');
  const sess = await page.evaluate(() => window.apex?.env?.APP_SESSION);
  if (!sess || sess === '0') throw Error('Sign-in failed');
  const seen = new Map();   // page id -> result
  const queue = START.map(id => ({ url: `${BASE}/f?p=${APP}:${id}:${sess}`, from: 'nav', depth: 0 }));
  const visitedUrls = new Set();
  while (queue.length) {
    const job = queue.shift();
    const target = new URL(job.url, `${BASE}/`).href;
    if (visitedUrls.has(target)) continue;
    visitedUrls.add(target);
    pageErrors = [];
    cssFailures = [];
    let res, st;
    try {
      res = await page.goto(target, { waitUntil: 'domcontentloaded', timeout: 45000 });
      await page.waitForLoadState('networkidle', { timeout: 15000 }).catch(() => {});
      st = await pageState(page);
    } catch (e) {
      st = { pageId: '?', errs: [String(e).slice(0, 200)], ora: [] };
    }
    const pid = st.pageId;
    if (!/^20\d{3}$/.test(pid)) continue;
    const key = pid;
    const problems = [...st.errs, ...st.ora, ...pageErrors.map(e => 'JS: ' + e)];
    if (res && res.status() >= 400) problems.push('HTTP ' + res.status());
    for (const f of cssFailures) problems.push('stylesheet ' + f);
    if (!st.moduleCss) problems.push('module stylesheet aferp-modules not loaded');
    else if (!st.moduleCss.inv) problems.push('module stylesheet loaded without the Sales and Inventory rules: ' + st.moduleCss.href);
    else cssSources.set(st.moduleCss.href.replace(/\/v\d+\//, '/'), (cssSources.get(st.moduleCss.href.replace(/\/v\d+\//, '/')) || 0) + 1);
    if (!seen.has(key) || problems.length) {
      seen.set(key, { pid, from: job.from, problems: [...new Set(problems)], title: st.title });
      if (SHOTS && !problems.length) await page.screenshot({ path: path.join(SHOTS, `p${pid}.png`), fullPage: true }).catch(() => {});
    }
    if (job.depth < DEPTH) {
      const html = await page.content();
      const perPage = new Map();
      for (const l of linksIn(html)) {
        const m = l.match(/sal-(20\d{3})\b/) || l.match(/f\?p=\d+:(20\d{3})\b/);
        if (!m) continue;
        const tp = m[1];
        if (seen.has(tp) && !l.includes('cs=')) continue;
        const n = perPage.get(tp) || 0;
        if (n >= 1) continue;          // one record per target page from each page
        perPage.set(tp, n + 1);
        queue.push({ url: l, from: pid, depth: job.depth + 1 });
      }
    }
  }
  const results = [...seen.values()].sort((a, b) => a.pid - b.pid);
  const bad = results.filter(r => r.problems.length);
  for (const r of results) console.log(`${r.problems.length ? 'FAIL' : 'OK  '} ${r.pid} ${r.title}${r.problems.length ? ' :: ' + r.problems.join(' | ') : ''}`);
  for (const [src, n] of cssSources) console.log(`INFO module stylesheet with the Sales and Inventory rules: ${src} (${n} page loads)`);
  const missing = ALL.filter(id => !seen.has(String(id)));
  for (const id of missing) console.log(`MISS ${id} not reached by the crawl`);
  console.log(`SUMMARY: ${results.length} of ${ALL.length} Sales pages opened, ${bad.length} with problems, ${missing.length} not reached`);
  await browser.close();
  process.exit(bad.length || missing.length ? 1 : 0);
})();
