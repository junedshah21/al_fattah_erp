// Configuration and platform pages regression crawl for the development application (default App 165858).
// Local isolated QA only. Opens every non-modal page below 20000 of the generated application (the global page 0 and
// the login page 9999 excepted) and reports error regions, ORA/PLS text and JavaScript errors. Read-only: it submits
// nothing. Used to show that a module release (Purchase, Inventory, Sales) leaves the Configuration pages working.
// Environment: see purlib.js (AF_PUR_BASE, AF_PUR_APP, AF_PUR_USER, AF_TEST_SECRETS).
const { chromium } = require('playwright');
const fs = require('fs');
const path = require('path');
const L = require('./purlib');

const pagesDir = path.join(__dirname, '..', '..', 'apex', 'aferp-free-development', 'pages');
const ids = fs.readdirSync(pagesDir)
  .map(f => [f, Number((f.match(/^p0*(\d+)-/) || [])[1])])
  .filter(([f, id]) => id > 0 && id < 20000 && id !== 9999 && !/pageMode: modalDialog/.test(fs.readFileSync(path.join(pagesDir, f), 'utf8')))
  .map(([, id]) => id).sort((a, b) => a - b);

(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage();
  const js = [];
  page.on('pageerror', e => js.push(String(e).slice(0, 150)));
  await L.signIn(page);
  let bad = 0;
  for (const pid of ids) {
    try { await L.go(page, pid); } catch (e) { bad++; console.log('FAIL', pid, String(e.message).slice(0, 200)); }
  }
  if (js.length) console.log('JS errors: ' + [...new Set(js)].join(' | '));
  console.log(`SUMMARY: ${ids.length} Configuration pages opened, ${bad} with problems, ${js.length} JavaScript errors`);
  await browser.close();
  process.exit(bad || js.length ? 1 : 0);
})();
