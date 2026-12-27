const { execFileSync } = require('child_process');
const path = require('path');
// Local test configuration (never committed): AF_TEST_SECRETS is a directory with the files
// devuser_pw (password of the test workspace owner) and aferp_pw (schema password for dbhelper.py).
const S = process.env.AF_TEST_SECRETS || path.join(__dirname, '.local');
const SHOTS = process.env.AF_SHOTS_DIR || path.join(__dirname, 'shots');
const BASE = process.env.AF_BASE_URL || 'http://localhost:8181/ords/r/aferp/al-fattah-erp';
const APP_URL = process.env.AF_F_URL || 'http://localhost:8181/ords/f?p=260101';
function db(...args) { return execFileSync(process.env.AF_PYTHON || 'python3', ['-I', path.join(__dirname, 'dbhelper.py'), ...args]).toString().trim(); }
// APEX login can perform several redirects after wwv_flow.accept. A response alone
// is not proof that the new document or authenticated session is ready.
async function apexState(page, expected = {}) {
  for (let attempt = 0; attempt < 5; attempt++) {
    let handle;
    try {
      handle = await page.waitForFunction(({pageId, email}) => {
        const env = window.apex?.env;
        const sessionId = String(env?.APP_SESSION || '');
        const currentPage = String(env?.APP_PAGE_ID || '');
        const user = String(env?.APP_USER || '').toLowerCase();
        if (document.readyState === 'loading' || !/^\d+$/.test(sessionId) || sessionId === '0' || !currentPage) return false;
        if (pageId && currentPage !== String(pageId)) return false;
        if (email && (user !== email.toLowerCase() || currentPage === '9999')) return false;
        return {sessionId, pageId:currentPage};
      }, expected, {timeout:15000});
      return await handle.jsonValue();
    } catch (e) {
      if (!/Execution context was destroyed|Cannot find context|navigation|JSHandle is disposed/i.test(e.message) || attempt === 4) throw e;
    } finally {
      if (handle) await handle.dispose().catch(() => {});
    }
  }
  throw Error('APEX document did not stabilize');
}
async function session(page) { return (await apexState(page)).sessionId; }
async function solveCaptcha(page, purpose, item) {
  // Bind the generated answer to the login document, not a stale pre-redirect session.
  const state = purpose === 'LOGIN' ? await apexState(page,{pageId:9999}) : await apexState(page);
  const ans = db('captcha', purpose, state.sessionId);
  await page.locator('#' + item).fill(ans);
}
async function login(page, email, pw) {
  let stage = 'open login';
  try {
    await page.goto(BASE + '/login', { waitUntil: 'domcontentloaded' });
    await apexState(page,{pageId:9999});
    stage = 'fill login and CAPTCHA';
    await page.locator('#P9999_USERNAME').fill(email);
    await page.locator('#P9999_PASSWORD').fill(pw);
    await solveCaptcha(page, 'LOGIN', 'P9999_CAPTCHA');
    stage = 'submit login';
    await submit(page, '#af-login-btn');
    stage = 'verify authenticated document';
    // Exact synthetic identity and non-login page required. Do not retry credentials.
    return await apexState(page,{email});
  } catch (e) {
    throw Error('APEX login failed at '+stage+' ('+e.name+')');
  }
}
async function submit(page, sel) {
  await Promise.all([page.waitForResponse(r => r.url().includes('wwv_flow.accept'), { timeout: 60000 }), page.locator(sel).click()]);
  await page.waitForLoadState('domcontentloaded');
  await apexState(page);
}
async function messages(page) {
  return page.$$eval('.t-Alert-body, .t-Alert-title, .a-Notification-item, .t-Form-error, .apex-page-error', es => es.map(e => e.innerText.trim()).filter(Boolean));
}
module.exports = { submit, messages, db, session, solveCaptcha, login, BASE, APP_URL, S, SHOTS };
