// Emulates hosted installation step 5 on a LOCAL THROWAWAY COPY of the application:
// App Builder > Shared Components > Static Application Files > Create File, directory "css",
// uploading src/ui/css/aferp-modules.css and aferp-modules.min.css, exactly as the owner does by hand.
// It refuses to target the main application 165858 and works on localhost only.
//
// Environment: AF_AB_TARGET (copy application id, never 165858), AF_AB_WORKSPACE (default LABAIK),
// AF_AB_USER (default QA_APPBUILDER), AF_TEST_SECRETS (directory with qa_appbuilder_pw),
// AF_SHOTS_DIR (screenshots). Credentials are read from files and never printed.
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');

const BASE = process.env.AF_PUR_BASE || 'http://localhost:8181/ords';
const TARGET = String(process.env.AF_AB_TARGET || '');
const WS = process.env.AF_AB_WORKSPACE || 'LABAIK';
const USER = process.env.AF_AB_USER || 'QA_APPBUILDER';
const SECRETS = process.env.AF_TEST_SECRETS || path.join(__dirname, '.local');
const SHOTS = process.env.AF_SHOTS_DIR || path.join(__dirname, 'shots');
const CSS_DIR = path.join(__dirname, '..', '..', 'src', 'ui', 'css');
const FILES = ['aferp-modules.css', 'aferp-modules.min.css'];
{
  const u = new URL(BASE);
  if (u.protocol !== 'http:' || !['localhost', '127.0.0.1'].includes(u.hostname)) throw Error('Local QA endpoints only');
  if (!/^\d+$/.test(TARGET) || TARGET === '165858') throw Error('AF_AB_TARGET must be a throwaway copy, never 165858');
  for (const f of FILES) if (!fs.existsSync(path.join(CSS_DIR, f))) throw Error('missing ' + f);
}

(async () => {
  fs.mkdirSync(SHOTS, { recursive: true });
  const browser = await chromium.launch();
  const page = await (await browser.newContext({ viewport: { width: 1400, height: 1000 } })).newPage();
  const text = async () => (await page.locator('body').innerText()).replace(/\s+/g, ' ');
  let failed = 0;
  try {
    await page.goto(`${BASE}/apex`, { waitUntil: 'networkidle' });
    await page.fill('#F4550_P1_COMPANY', WS);
    await page.fill('#F4550_P1_USERNAME', USER);
    await page.fill('#F4550_P1_PASSWORD', fs.readFileSync(path.join(SECRETS, 'qa_appbuilder_pw'), 'utf8').trim());
    await Promise.all([page.waitForNavigation({ waitUntil: 'networkidle' }), page.keyboard.press('Enter')]);
    const sess = new URL(page.url()).searchParams.get('session');
    if (!sess) throw Error('App Builder sign-in failed');
    console.log('PASS signed in to App Builder');
    const listUrl = `${BASE}/r/apex/app-builder/static-application-files?fb_flow_id=${TARGET}&session=${sess}`;

    for (const f of FILES) {
      await page.goto(listUrl, { waitUntil: 'networkidle' });
      if ((await text()).includes(`css/${f}`)) { console.log(`PASS css/${f} already present (no upload needed)`); continue; }
      await page.getByRole('button', { name: 'Create File' }).first().click();
      const frame = await (async () => {
        for (let i = 0; i < 40; i++) {
          const fr = page.frames().find(x => /file-editor/.test(x.url()));
          if (fr && await fr.locator('#P118_DIRECTORY').count()) return fr;
          await page.waitForTimeout(500);
        }
        throw Error('Create File dialog did not open');
      })();
      await frame.fill('#P118_DIRECTORY', 'css');
      await frame.setInputFiles('#P118_CONTENT_input', path.join(CSS_DIR, f));
      await page.waitForTimeout(1000);
      await frame.click('#CREATE');
      await page.waitForTimeout(4000);
      await page.goto(listUrl, { waitUntil: 'networkidle' });
      if ((await text()).includes(`css/${f}`)) console.log(`PASS uploaded css/${f}`);
      else { failed++; console.log(`FAIL css/${f} not listed after upload`); }
    }
    await page.screenshot({ path: path.join(SHOTS, 'appbuilder_static_css.png'), fullPage: true }).catch(() => {});
  } catch (e) {
    failed++; console.log('FAIL ' + e.message);
  }
  await browser.close();
  console.log(failed ? 'RESULT: FAIL' : 'RESULT: PASS');
  process.exit(failed ? 1 : 0);
})();
