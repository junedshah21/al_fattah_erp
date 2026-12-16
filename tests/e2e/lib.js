const { execFileSync } = require('child_process');
const path = require('path');
// Local test configuration (never committed): AF_TEST_SECRETS is a directory with the files
// devuser_pw (password of the test workspace owner) and aferp_pw (schema password for dbhelper.py).
const S = process.env.AF_TEST_SECRETS || path.join(__dirname, '.local');
const SHOTS = process.env.AF_SHOTS_DIR || path.join(__dirname, 'shots');
const BASE = process.env.AF_BASE_URL || 'http://localhost:8181/ords/r/aferp/al-fattah-erp';
const APP_URL = process.env.AF_F_URL || 'http://localhost:8181/ords/f?p=260101';
function db(...args) { return execFileSync(process.env.AF_PYTHON || 'python3', ['-I', path.join(__dirname, 'dbhelper.py'), ...args]).toString().trim(); }
async function session(page) { return page.evaluate(() => apex.env.APP_SESSION); }
async function solveCaptcha(page, purpose, item) {
  const sess = await session(page);
  const ans = db('captcha', purpose, sess);
  await page.fill('#' + item, ans);
}
async function login(page, email, pw) {
  await page.goto(BASE + '/login', { waitUntil: 'networkidle' });
  await page.fill('#P9999_USERNAME', email);
  await page.fill('#P9999_PASSWORD', pw);
  await solveCaptcha(page, 'LOGIN', 'P9999_CAPTCHA');
  await submit(page, '#af-login-btn');
}
async function submit(page, sel) {
  await Promise.all([page.waitForResponse(r => r.url().includes('wwv_flow.accept'), { timeout: 60000 }), page.click(sel)]);
  await page.waitForLoadState('networkidle');
  await page.waitForTimeout(300);
}
async function messages(page) {
  return page.$$eval('.t-Alert-body, .t-Alert-title, .a-Notification-item, .t-Form-error, .apex-page-error', es => es.map(e => e.innerText.trim()).filter(Boolean));
}
module.exports = { submit, messages, db, session, solveCaptcha, login, BASE, APP_URL, S, SHOTS };
