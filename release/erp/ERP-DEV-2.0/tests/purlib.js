// Helpers for browser tests of the Purchase pages in the development application (default App 165858).
// Local isolated QA only. Credentials are read from AF_TEST_SECRETS/labaik_pw and never printed.
const fs = require('fs');
const path = require('path');

const BASE = process.env.AF_PUR_BASE || 'http://localhost:8181/ords';
const APP = process.env.AF_PUR_APP || '165858';
const USER = process.env.AF_PUR_USER || 'AFERP_DEV_OWNER';
const SECRETS = process.env.AF_TEST_SECRETS || path.join(__dirname, '.local');
{
  const u = new URL(BASE);
  if (u.protocol !== 'http:' || !['localhost', '127.0.0.1'].includes(u.hostname)) throw Error('Local QA endpoints only');
}

let SESSION = null;
const url = pid => `${BASE}/f?p=${APP}:${pid}:${SESSION}`;

// user / pwFile select another synthetic account (pwFile is a file name inside AF_TEST_SECRETS).
async function signIn(page, { user = USER, pwFile = 'labaik_pw' } = {}) {
  if (!/^[a-z0-9_]+$/i.test(pwFile)) throw Error('pwFile must be a plain file name');
  const pw = fs.readFileSync(path.join(SECRETS, pwFile), 'utf8').trim();
  // Wait for "load": APEX binds the Sign in button in its page scripts; clicking earlier can do nothing.
  await page.goto(`${BASE}/f?p=${APP}:9999`, { waitUntil: 'load' });
  await page.fill('#P9999_USERNAME', user);
  await page.fill('#P9999_PASSWORD', pw);
  await Promise.all([page.waitForURL(x => !/:9999|\/login/.test(String(x)), { timeout: 60000 }),
                     page.getByRole('button', { name: /sign in/i }).click()]);
  await page.waitForLoadState('domcontentloaded');
  SESSION = await page.evaluate(() => window.apex?.env?.APP_SESSION);
  if (!SESSION || SESSION === '0') throw Error('Sign-in failed');
  return SESSION;
}

async function settle(ctx) {
  await ctx.waitForLoadState('domcontentloaded');
  await ctx.waitForLoadState('networkidle', { timeout: 15000 }).catch(() => {});
}

async function go(page, pid) {
  await page.goto(url(pid), { waitUntil: 'domcontentloaded' });
  await settle(page);
  await assertNoError(page, `page ${pid}`);
}

// Visible error alerts or inline item errors on the page (or dialog frame).
async function errors(ctx) {
  return ctx.evaluate(() => {
    const vis = e => e.getClientRects().length > 0 && e.textContent.trim();
    const sel = '.t-Alert--danger,.apex-page-error,.a-Notification--error,.t-Form-error,.a-Form-error';
    const list = [...document.querySelectorAll(sel)].filter(vis).map(e => e.innerText.trim().replace(/\s+/g, ' ').slice(0, 300));
    const body = document.body ? document.body.innerText : '';
    const ora = body.match(/ORA-\d{5}[^\n]{0,160}|PLS-\d{5}[^\n]{0,120}/);
    if (ora) list.push(ora[0]);
    return [...new Set(list)];
  });
}
async function assertNoError(ctx, where) {
  const e = await errors(ctx);
  if (e.length) throw Error(`${where}: ${e.join(' | ')}`);
}
async function success(ctx) {
  return ctx.evaluate(() => [...document.querySelectorAll('#t_Alert_Success,.t-Alert--success,.a-Notification--success')]
    .filter(e => e.getClientRects().length).map(e => e.innerText.trim().replace(/\s+/g, ' ')).join(' | '));
}

// Choose the option whose label matches a pattern (select lists and cascading LOVs).
async function sel(ctx, id, pattern) {
  const loc = ctx.locator('#' + id);
  await loc.waitFor({ state: 'attached', timeout: 20000 });
  const re = pattern instanceof RegExp ? pattern : new RegExp(pattern.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'i');
  let value = null;
  for (let i = 0; i < 40 && value === null; i++) {
    value = await loc.evaluate((el, src) => {
      const r = new RegExp(src.s, src.f);
      const o = [...el.options].find(o => o.value && r.test(o.text));
      return o ? o.value : null;
    }, { s: re.source, f: re.flags });
    if (value === null) await new Promise(r => setTimeout(r, 250));   // cascading LOV still refreshing
  }
  if (value === null) throw Error(`${id}: no option matching ${re}`);
  await loc.selectOption(value);
  await new Promise(r => setTimeout(r, 400));
  return value;
}

// Multi-value combobox (a-select): type a search term and pick the matching choice from the list box.
async function selMany(ctx, id, pattern, search) {
  const input = ctx.locator(`#${id} input.apex-item-text`);
  await input.waitFor({ state: 'visible', timeout: 20000 });
  await input.click();
  await input.fill(search || pattern.source.replace(/\\/g, ''));
  const opt = ctx.getByRole('option', { name: pattern }).first();
  await opt.waitFor({ state: 'visible', timeout: 20000 });
  await opt.click();
  await input.press('Escape').catch(() => {});
  const v = await ctx.evaluate(i => apex.item(i).getValue(), id);
  if (!v || (Array.isArray(v) && !v.length)) throw Error(`${id}: nothing selected`);
  return v;
}

async function fill(ctx, id, value) {
  const dp = ctx.locator(`#${id}_input`);
  const target = (await dp.count()) ? dp : ctx.locator('#' + id);
  await target.fill(String(value));
  await target.press('Tab').catch(() => {});
  // Tab can focus a date field whose calendar opens on focus (standard APEX date picker). APEX draws the calendar in
  // the top window, where it can cover a dialog's buttons; a user closes it with Escape before going on.
  const top = typeof ctx.page === 'function' ? ctx.page() : ctx;
  if (await top.locator('.a-DatePicker-calendar:visible').count()) await top.keyboard.press('Escape');
}

async function val(ctx, id) {
  return ctx.evaluate(i => (window.apex && apex.item(i).getValue()) || (document.getElementById(i) || {}).value || '', id);
}
async function display(ctx, id) {
  return ctx.evaluate(i => ((document.getElementById(i + '_DISPLAY') || document.getElementById(i) || {}).textContent || '').trim(), id);
}

// The OK button of an apex.message.confirm popup (labelled OK or with the action name).
function confirmButton(ctx) {
  return ctx.locator('.ui-dialog .ui-dialog-buttonpane button.ui-button--hot:visible, ' +
                     '.ui-dialog .js-confirmBtn:visible, .ui-dialog button:has-text("OK"):visible').first();
}

// APEX may draw the popup in the dialog frame or in the top window: click whichever appears.
async function clickConfirm(page, ctx) {
  for (let i = 0; i < 60; i++) {
    for (const c of ctx === page ? [page] : [ctx, page]) {
      const b = confirmButton(c);
      if (await b.count().catch(() => 0)) { await b.click(); return; }
    }
    await new Promise(r => setTimeout(r, 200));
  }
  throw Error('confirmation popup did not appear');
}

function button(ctx, label) {
  const re = label instanceof RegExp ? label : new RegExp('^\\s*' + label.replace(/[.*+?^${}()|[\]\\]/g, '\\$&') + '\\s*$', 'i');
  return ctx.locator('button:visible').filter({ hasText: re }).first();
}

// Click a submitting button and wait for the page that results. Accepts APEX confirmation dialogs.
async function submit(page, ctx, label, { confirm = false, frame = false } = {}) {
  // frame = true: an error is expected; returns the messages instead of throwing.
  const b = button(ctx, label);
  await b.waitFor({ state: 'visible', timeout: 20000 });
  const nav = page.waitForEvent('load', { timeout: 90000 });
  await b.click();
  if (confirm) {
    await clickConfirm(page, ctx);
  }
  // Success reloads the page; errors are shown in place without a reload.
  const errShown = (async () => {
    for (let i = 0; i < 360; i++) {
      await new Promise(r => setTimeout(r, 250));
      const e = await errors(ctx).catch(() => []);
      if (e.length) return e;
    }
    return null;
  })();
  const outcome = await Promise.race([nav.then(() => 'load'), errShown]);
  if (outcome !== 'load') {
    if (frame) return outcome;
    throw Error(`after "${label}": ${outcome ? outcome.join(' | ') : 'no response'}`);
  }
  await settle(page);
  if (frame) return errors(page);
  await assertNoError(page, `after "${label}"`);
}

// Open a dialog with a click and return its frame once it is loaded.
async function openDialog(page, clickable) {
  const before = await page.locator('.ui-dialog iframe').count();
  await clickable.click();
  const ifr = page.locator('.ui-dialog iframe').nth(before);
  await ifr.waitFor({ state: 'attached', timeout: 30000 });
  const handle = await ifr.elementHandle();
  let frame = await handle.contentFrame();
  for (let i = 0; i < 60 && (!frame || !(await frame.evaluate(() => !!(window.apex && apex.env && apex.env.APP_PAGE_ID)).catch(() => false))); i++) {
    await new Promise(r => setTimeout(r, 250));
    frame = await handle.contentFrame();
  }
  await settle(frame);
  await assertNoError(frame, 'dialog');
  return frame;
}

// Press a button in a dialog. The dialog closes and the opener reloads or refreshes.
async function dialogAction(page, frame, label, { reload = true, confirm = false } = {}) {
  const b = button(frame, label);
  await b.waitFor({ state: 'visible', timeout: 20000 });
  const nav = reload ? page.waitForEvent('load', { timeout: 90000 }) : null;
  await b.click();
  if (confirm) {
    await clickConfirm(page, frame);
  }
  // If the dialog stays open the action failed: report its message.
  const closed = await page.locator('.ui-dialog iframe').last().waitFor({ state: 'detached', timeout: 60000 }).then(() => true).catch(() => false);
  if (!closed) {
    const e = await errors(frame).catch(() => []);
    throw Error(`dialog "${label}" did not close: ${e.join(' | ') || 'no message'}`);
  }
  if (nav) await nav;
  await settle(page);
  await assertNoError(page, `after dialog "${label}"`);
}

// Open the record link of the report row that contains text.
async function openRow(page, text, region) {
  const scope = region ? page.locator(region) : page;
  const row = scope.locator('tr').filter({ hasText: text }).first();
  await row.waitFor({ state: 'visible', timeout: 20000 });
  return row.locator('a').first();
}

async function searchReport(page, text, region) {
  const scope = region ? page.locator(region) : page;
  // Interactive report searches persist as filters in the session: remove earlier ones first.
  for (let i = 0; i < 10; i++) {
    const rm = scope.locator('.a-IRR-controlsContainer button.a-IRR-button--remove:visible').first();
    if (!(await rm.count())) break;
    await rm.click();
    await page.waitForTimeout(1200);
  }
  const box = scope.locator('input.a-IRR-search-field:visible').first();
  if (await box.count()) {
    await box.fill(text);
    await box.press('Enter');
    await page.waitForTimeout(1500);
    await settle(page);
  }
}

module.exports = { BASE, APP, url, signIn, go, settle, errors, assertNoError, success, sel, selMany, fill, val, display,
                   button, submit, openDialog, dialogAction, openRow, searchReport, session: () => SESSION };
