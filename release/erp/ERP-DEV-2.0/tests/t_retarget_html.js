// Owner path of the hosted component import, step "offline generation": opens APEX_COMPONENT_RETARGET.html from
// the local disk in Chromium with every network request blocked, pastes the A07 output of the target, generates
// and downloads the component file.
//   1. the page works offline: 0 network requests, 0 page errors
//   2. an incomplete paste is refused and no file is offered
//   3. a complete paste produces a file; the sha256 shown equals the downloaded file's sha256
// usage: node t_retarget_html.js <APEX_COMPONENT_RETARGET.html> <A07 output file> <output component file>
const { chromium } = require('playwright');
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');

const [html, a07, out] = process.argv.slice(2);
if (!html || !a07 || !out) { console.log('usage: node t_retarget_html.js <html> <a07.txt> <out.sql>'); process.exit(2); }
const results = [];
const check = (name, ok, info) => { results.push(ok); console.log(`${ok ? 'PASS' : 'FAIL'} ${name}${info ? ' :: ' + info : ''}`); };

(async () => {
  const browser = await chromium.launch();
  const ctx = await browser.newContext({ acceptDownloads: true });
  const page = await ctx.newPage();
  const requests = [], pageErrors = [];
  await ctx.route('**/*', r => { if (!r.request().url().startsWith('file:')) { requests.push(r.request().url()); return r.abort(); } return r.continue(); });
  page.on('pageerror', e => pageErrors.push(String(e)));
  await page.goto('file://' + path.resolve(html));
  const text = fs.readFileSync(a07, 'utf8');
  const body = text.slice(text.indexOf('AFTARGET|1'), text.lastIndexOf('END|') + 12).replace(/\s+$/, '');

  await page.fill('#target', body.split('\n').slice(0, 20).join('\n'));
  await page.click('#gen');
  await page.waitForTimeout(1500);
  const refused = await page.locator('#status').innerText();
  const offered = await page.locator('#dl').isEnabled().catch(() => false);
  check('incomplete A07 paste is refused without a file', !offered && /refus|incomplete|missing|error|not/i.test(refused), refused.slice(0, 160));

  await page.fill('#target', body);
  await page.click('#gen');
  await page.waitForFunction(() => !document.getElementById('dl').disabled && /sha256 [0-9a-f]{64}/.test(document.getElementById('sha').textContent),
                             null, { timeout: 120000 });
  const shown = (await page.locator('#sha').innerText()).replace(/^sha256\s+/, '').trim();
  const [dl] = await Promise.all([page.waitForEvent('download'), page.click('#dl')]);
  await dl.saveAs(out);
  const sha = crypto.createHash('sha256').update(fs.readFileSync(out)).digest('hex');
  const report = await page.locator('#report').innerText().catch(() => '');
  check('component file generated and downloaded', fs.statSync(out).size > 100000, `${dl.suggestedFilename()} ${fs.statSync(out).size} bytes`);
  check('sha256 shown on the page equals the downloaded file', shown === sha, sha);
  check('page worked offline', requests.length === 0 && pageErrors.length === 0, `${requests.length} network requests, ${pageErrors.length} page errors`);
  console.log(report.split('\n').filter(l => l && !/^Id: /.test(l)).slice(0, 12).join('\n'));
  await browser.close();
  const failed = results.filter(x => !x).length;
  console.log(`SUMMARY: ${results.length - failed} passed, ${failed} failed`);
  process.exit(failed ? 1 : 0);
})().catch(e => { console.log('ABORTED ' + e.message); process.exit(2); });
