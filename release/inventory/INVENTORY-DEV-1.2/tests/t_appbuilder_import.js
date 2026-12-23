// Verifies the hosted installation route on a LOCAL THROWAWAY COPY of the application:
// App Builder > Import > "Application, Page or Component Export" with the Purchase component file.
// It signs in to App Builder as a local QA developer account, uploads the file, selects the copy
// as the target, checks the confirmation page names only that copy, and confirms.
// It refuses to target the main application 165858 and works on localhost only.
//
// Environment: AF_AB_FILE (component .sql file), AF_AB_TARGET (copy application id, never 165858),
// AF_AB_WORKSPACE (default LABAIK), AF_AB_USER (default QA_APPBUILDER), AF_AB_PWFILE (password file; default
// qa_appbuilder_pw in AF_TEST_SECRETS), AF_AB_EXPECT_WS (workspace id the file header must carry),
// AF_SHOTS_DIR (screenshots). Credentials are read from files and never printed.
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');

const BASE = process.env.AF_PUR_BASE || 'http://localhost:8181/ords';
const FILE = process.env.AF_AB_FILE;
const TARGET = String(process.env.AF_AB_TARGET || '');
const WS = process.env.AF_AB_WORKSPACE || 'LABAIK';
const USER = process.env.AF_AB_USER || 'QA_APPBUILDER';
const SECRETS = process.env.AF_TEST_SECRETS || path.join(__dirname, '.local');
const PWFILE = process.env.AF_AB_PWFILE || path.join(SECRETS, 'qa_appbuilder_pw');
const SHOTS = process.env.AF_SHOTS_DIR || path.join(__dirname, 'shots');
{
  const u = new URL(BASE);
  if (u.protocol !== 'http:' || !['localhost', '127.0.0.1'].includes(u.hostname)) throw Error('Local QA endpoints only');
  if (!/^\d+$/.test(TARGET) || TARGET === '165858') throw Error('AF_AB_TARGET must be a throwaway copy, never 165858');
  if (!FILE || !fs.existsSync(FILE)) throw Error('AF_AB_FILE not found');
}

(async () => {
  fs.mkdirSync(SHOTS, { recursive: true });
  const browser = await chromium.launch();
  const page = await (await browser.newContext({ viewport: { width: 1400, height: 1000 } })).newPage();
  const text = async () => (await page.locator('body').innerText()).replace(/\s+/g, ' ');
  const shot = n => page.screenshot({ path: path.join(SHOTS, `appbuilder_${n}.png`), fullPage: true, timeout: 120000 }).catch(() => {});
  let result = 'FAIL';
  try {
    await page.goto(`${BASE}/apex`, { waitUntil: 'networkidle' });
    await page.fill('#F4550_P1_COMPANY', WS);
    await page.fill('#F4550_P1_USERNAME', USER);
    await page.fill('#F4550_P1_PASSWORD', fs.readFileSync(PWFILE, 'utf8').trim());
    await Promise.all([page.waitForNavigation({ waitUntil: 'networkidle' }), page.keyboard.press('Enter')]);
    const sess = new URL(page.url()).searchParams.get('session');
    if (!sess) throw Error('App Builder sign-in failed');
    console.log('PASS signed in to App Builder');

    await page.goto(`${BASE}/r/apex/app-builder/import?p460_file_type=FLOW_EXPORT&clear=460&session=${sess}`, { waitUntil: 'networkidle' });
    await page.setInputFiles('input[type=file]', FILE);
    await page.waitForTimeout(1500);
    await Promise.all([page.waitForLoadState('networkidle'), page.locator('button:has-text("Next")').first().click()]);
    await page.waitForTimeout(2000);
    await shot('1_recognised');
    const t1 = await text();
    if (!/Import Application Components/.test(t1)) throw Error('file not recognised as a component export: ' + t1.slice(0, 300));
    console.log('PASS file recognised: "Import Application Components"');
    // APEX 26.2.2 (apex.oracle.com) refuses a component file whose header metadata App Builder cannot read.
    // APEX 26.2.0 shows the fields blank and continues, so the fields are checked explicitly here.
    const meta = {
      workspaceId: (t1.match(/Imported File Workspace ID\s+(\d+)/) || [])[1],
      application: (t1.match(/Imported File Application\s+(\d+)/) || [])[1],
      version: (t1.match(/Imported File Version\s+(\d{4}\.\d{2}\.\d{2})/) || [])[1],
    };
    if (!meta.workspaceId || !meta.application || !meta.version) throw Error('App Builder cannot read the file header (workspace id, application or version blank): ' + JSON.stringify(meta));
    if (process.env.AF_AB_EXPECT_WS && meta.workspaceId !== process.env.AF_AB_EXPECT_WS) throw Error('file workspace id ' + meta.workspaceId + ' is not the expected ' + process.env.AF_AB_EXPECT_WS);
    console.log(`PASS file header read by App Builder: workspace id ${meta.workspaceId}, application ${meta.application}, version ${meta.version}`);

    await page.selectOption('#P598_NEW_FLOW_ID', TARGET);
    await page.waitForLoadState('networkidle');
    await page.waitForTimeout(1500);
    await shot('2_confirm');
    const t2 = await text();
    const body = t2.split('Replace Components').slice(1).join(' ');  // breadcrumbs above the heading show the last edited app
    if (!new RegExp(`Application ${TARGET}\\b`).test(body) || /Application 165858\b/.test(body)) throw Error('confirmation does not name only the copy: ' + body.slice(0, 300));
    console.log(`PASS confirmation names application ${TARGET} only`);

    const before = page.url(); const t0 = Date.now();
    await page.locator('button:has-text("Replace Application Components")').first().click();
    await page.waitForURL(u => String(u) !== before, { timeout: 900000 });
    await page.waitForLoadState('domcontentloaded', { timeout: 900000 });
    await page.waitForTimeout(2000);
    await shot('3_result');
    const t3 = await text();
    if (!/Application components successfully imported/.test(t3)) throw Error('import failed: ' + t3.slice(0, 400));
    console.log(`PASS "Application components successfully imported." (${Math.round((Date.now() - t0) / 1000)} s)`);
    result = 'PASS';
  } catch (e) {
    console.log('FAIL ' + String(e.message || e).slice(0, 600));
  } finally {
    console.log(`SUMMARY: App Builder component import into ${TARGET}: ${result}`);
    await browser.close();
    process.exitCode = result === 'PASS' ? 0 : 1;
  }
})();
