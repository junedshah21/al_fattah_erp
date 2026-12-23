// Emulates hosted installation step 5 on a LOCAL THROWAWAY COPY of the application:
// App Builder > Shared Components > Static Application Files > Create File, directory "css",
// uploading src/ui/css/aferp-modules.css and aferp-modules.min.css, exactly as the owner does by hand.
// It refuses to target the main application 165858 and works on localhost only.
//
// Environment: AF_AB_TARGET (copy application id, never 165858), AF_AB_WORKSPACE (default LABAIK),
// AF_AB_USER (default QA_APPBUILDER), AF_AB_PWFILE (password file; default qa_appbuilder_pw in AF_TEST_SECRETS),
// AF_TEST_SECRETS,
// AF_SHOTS_DIR (screenshots), AF_AB_REPLACE=yes (a file that is already present is opened and its content
// replaced with the new version, then Save Changes: the upgrade step of a later module release),
// AF_AB_DIR (static file directory, default "css"; "" uploads at the root level, as on the hosted application),
// AF_AB_FILES (comma-separated file names, default both; "aferp-modules.css" alone lets APEX generate the .min file).
// Credentials are read from files and never printed.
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
const FILES = (process.env.AF_AB_FILES || 'aferp-modules.css,aferp-modules.min.css').split(',').map(s => s.trim()).filter(Boolean);
const DIR = process.env.AF_AB_DIR === undefined ? 'css' : process.env.AF_AB_DIR;
const served = f => (DIR ? DIR + '/' : '') + f;
const REPLACE = process.env.AF_AB_REPLACE === 'yes';
{
  const u = new URL(BASE);
  if (u.protocol !== 'http:' || !['localhost', '127.0.0.1'].includes(u.hostname)) throw Error('Local QA endpoints only');
  if (!/^\d+$/.test(TARGET) || TARGET === '165858') throw Error('AF_AB_TARGET must be a throwaway copy, never 165858');
  for (const f of FILES) if (!fs.existsSync(path.join(CSS_DIR, f))) throw Error('missing ' + f);
}

// True when the list shows exactly this file name (css/x.css does not count as the root-level x.css).
const listed = (body, name) => new RegExp(`(^|[\\s|])${name.replace(/[./]/g, '\\$&')}(?=[\\s|]|$)`).test(body);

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
    await page.fill('#F4550_P1_PASSWORD', fs.readFileSync(process.env.AF_AB_PWFILE || path.join(SECRETS, 'qa_appbuilder_pw'), 'utf8').trim());
    await Promise.all([page.waitForNavigation({ waitUntil: 'networkidle' }), page.keyboard.press('Enter')]);
    const sess = new URL(page.url()).searchParams.get('session');
    if (!sess) throw Error('App Builder sign-in failed');
    console.log('PASS signed in to App Builder');
    const listUrl = `${BASE}/r/apex/app-builder/static-application-files?fb_flow_id=${TARGET}&session=${sess}`;

    for (const f of FILES) {
      await page.goto(listUrl, { waitUntil: 'networkidle' });
      if (listed(await text(), served(f))) {
        if (!REPLACE) { console.log(`PASS ${served(f)} already present (no upload needed)`); continue; }
        // Upgrade: open the file, replace the editor content with the new version and save.
        const want = fs.readFileSync(path.join(CSS_DIR, f), 'utf8');
        await Promise.all([page.waitForNavigation({ waitUntil: 'networkidle' }),
                           page.locator('a').filter({ hasText: new RegExp(`^\\s*${served(f).replace(/[./]/g, '\\$&')}\\s*$`) }).first().click()]);
        await page.waitForFunction(() => window.monaco && monaco.editor.getModels().length > 0, null, { timeout: 30000 });
        await page.evaluate(v => monaco.editor.getModels()[0].setValue(v), want);
        // Save Changes stays on the editor page (APEX also regenerates <name>.min.css when <name>.css is saved).
        await page.getByRole('button', { name: 'Save Changes' }).first().click();
        await page.waitForLoadState('networkidle').catch(() => {});
        await page.waitForTimeout(3000);
        const after = await text();
        if (/error has occurred|ORA-\d{5}/i.test(after)) { failed++; console.log(`FAIL ${served(f)}: ${after.slice(0, 300)}`); continue; }
        console.log(`PASS replaced ${served(f)} (${Buffer.byteLength(want)} bytes)`);
        continue;
      }
      await page.getByRole('button', { name: 'Create File' }).first().click();
      const frame = await (async () => {
        for (let i = 0; i < 40; i++) {
          const fr = page.frames().find(x => /file-editor/.test(x.url()));
          if (fr && await fr.locator('#P118_DIRECTORY').count()) return fr;
          await page.waitForTimeout(500);
        }
        throw Error('Create File dialog did not open');
      })();
      await frame.fill('#P118_DIRECTORY', DIR);
      await frame.setInputFiles('#P118_CONTENT_input', path.join(CSS_DIR, f));
      await page.waitForTimeout(1000);
      await frame.click('#CREATE');
      await page.waitForTimeout(4000);
      await page.goto(listUrl, { waitUntil: 'networkidle' });
      if (listed(await text(), served(f))) console.log(`PASS uploaded ${served(f)}`);
      else { failed++; console.log(`FAIL ${served(f)} not listed after upload`); }
    }
    await page.screenshot({ path: path.join(SHOTS, 'appbuilder_static_css.png'), fullPage: true }).catch(() => {});
  } catch (e) {
    failed++; console.log('FAIL ' + e.message);
  }
  await browser.close();
  console.log(failed ? 'RESULT: FAIL' : 'RESULT: PASS');
  process.exit(failed ? 1 : 0);
})();
