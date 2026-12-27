// Drives SQL Workshop > SQL Scripts in a LOCAL APEX instance exactly as an owner does on apex.oracle.com:
// upload a script, Run, open the results in Detail view and read the counts and statement output.
// Used to prove that installer scripts work in the hosted SQL Workshop context (APEX session of a developer,
// statements executed by the APEX engine), which differs from SQL*Plus or SQLcl.
// Localhost only. Credentials are read from files and never printed.
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');

const BASE = process.env.AF_PUR_BASE || 'http://localhost:8181/ords';
{
  const u = new URL(BASE);
  if (u.protocol !== 'http:' || !['localhost', '127.0.0.1'].includes(u.hostname)) throw Error('Local QA endpoints only');
}

async function open({ workspace, user, pwFile }) {
  const browser = await chromium.launch();
  const page = await (await browser.newContext({ viewport: { width: 1400, height: 1000 } })).newPage();
  await page.goto(`${BASE}/apex`, { waitUntil: 'networkidle' });
  await page.fill('#F4550_P1_COMPANY', workspace);
  await page.fill('#F4550_P1_USERNAME', user);
  await page.fill('#F4550_P1_PASSWORD', fs.readFileSync(pwFile, 'utf8').trim());
  await Promise.all([page.waitForNavigation({ waitUntil: 'networkidle' }), page.keyboard.press('Enter')]);
  const session = new URL(page.url()).searchParams.get('session');
  if (!session) throw Error('workspace sign-in failed');
  return { browser, page, session };
}

const text = async page => (await page.locator('body').innerText()).replace(/[ \t]+/g, ' ');

// Uploads `file` as script `name` (replacing an earlier upload of the same name) and runs it.
async function runScript(ctx, file, baseName) {
  let name = baseName;
  const { page, session } = ctx;
  const list = `${BASE}/r/apex/sql-workshop/sql-scripts?session=${session}`;
  await page.goto(list, { waitUntil: 'networkidle' });
  // each run uploads a uniquely named copy, so the run always uses this file
  name = `${name.slice(0, 40)}_${Date.now().toString(36)}`;
  await page.getByRole('button', { name: /Upload/ }).first().click();
  let fr;
  for (let i = 0; i < 60; i++) {
    fr = page.frames().find(f => /upload-script/.test(f.url()));
    if (fr && await fr.locator('#P1017_FILE_input').count()) break;
    await page.waitForTimeout(500);
  }
  if (!fr) throw Error('upload dialog did not open');
  await fr.setInputFiles('#P1017_FILE_input', file);
  await fr.fill('#P1017_SCRIPT_NAME', name);
  await fr.getByRole('button', { name: 'Upload' }).click();
  await page.waitForTimeout(3000);
  await page.goto(list, { waitUntil: 'networkidle' });
  const row = page.locator('tr', { has: page.locator(`a:text-is("${name}")`) }).first();
  if (!await row.count()) throw Error(`script ${name} not listed after upload: ` + (await text(page)).slice(0, 300));
  await Promise.all([page.waitForNavigation({ waitUntil: 'networkidle' }), row.locator('a:has-text("Run")').first().click()]);
  const t0 = Date.now();
  await Promise.all([
    page.waitForURL(/\/results\?/, { timeout: 1800000 }),
    page.getByRole('button', { name: 'Run', exact: true }).first().click(),
  ]);
  await page.waitForLoadState('networkidle', { timeout: 1800000 });
  // status may still be "Executing" for long scripts
  for (let i = 0; i < 360 && /Status:\s*(Executing|Submitted)/i.test(await text(page)); i++) {
    await page.waitForTimeout(5000);
    await page.reload({ waitUntil: 'networkidle' });
  }
  const t0name = name;
  const result = { name: t0name, seconds: Math.round((Date.now() - t0) / 1000) };
  // Detail view with all rows shows each statement's feedback (DBMS_OUTPUT and error text)
  await page.getByLabel('Detail').check().catch(() => {});
  const rowsSel = page.locator('select').filter({ hasText: '100000' }).first();
  if (await rowsSel.count()) await rowsSel.selectOption('100000').catch(() => {});
  await Promise.all([page.waitForLoadState('networkidle'), page.getByRole('button', { name: 'Go' }).first().click().catch(() => {})]);
  await page.waitForTimeout(1500);
  result.detail = await text(page);
  const num = label => Number(((result.detail.match(new RegExp(`${label}\\s+(\\d+)`)) || [])[1]) ?? NaN);
  result.status = (result.detail.match(/Status:\s*(\w+)/) || [])[1];
  result.processed = num('Statements Processed'); result.successful = num('Successful'); result.errors = num('With Errors');
  return result;
}

module.exports = { open, runScript, BASE };

// CLI: node sqlworkshop.js <workspace> <user> <password-file> <script> [<script> ...]
// Stops at the first script with errors, as the installation guide tells the owner to do.
if (require.main === module) {
  (async () => {
    const [workspace, user, pwFile, ...files] = process.argv.slice(2);
    if (!files.length) { console.log('usage: node sqlworkshop.js <workspace> <user> <password-file> <script>...'); process.exit(2); }
    const outDir = process.env.AF_SQLWS_OUT;
    const ctx = await open({ workspace, user, pwFile });
    let failed = 0;
    try {
      for (const f of files) {
        const name = path.basename(f, '.sql');
        const r = await runScript(ctx, f, name);
        if (outDir) { fs.mkdirSync(outDir, { recursive: true }); fs.writeFileSync(path.join(outDir, name + '.txt'), r.detail); }
        const ok = r.status === 'Complete' && r.errors === 0;
        console.log(`${ok ? 'PASS' : 'FAIL'} ${name}: status ${r.status}, statements ${r.processed}, successful ${r.successful}, with errors ${r.errors} (${r.seconds} s)`);
        if (!ok) { failed++; break; }
      }
    } catch (e) {
      failed++; console.log('FAIL ' + String(e.message || e).slice(0, 500));
    }
    await ctx.browser.close();
    process.exit(failed ? 1 : 0);
  })();
}
