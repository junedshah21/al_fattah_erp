// E2E: forgot password (generic response, CAPTCHA, email OTP), session revocation, sign-in with the new password.
const { chromium } = require('playwright');
const fs = require('fs');
const { submit, messages, db, session, solveCaptcha, login, BASE, S } = require('./lib');
const assert = (c, m) => { if (!c) { console.log('FAIL: ' + m); process.exitCode = 1; } else console.log('PASS: ' + m); };
(async () => {
  const { email, pw } = JSON.parse(fs.readFileSync(S + '/last_user.json'));
  const newPw = 'Another-Long-Phrase-' + Date.now() + '#';
  const browser = await chromium.launch();
  const mk = async () => (await browser.newContext({ viewport: { width: 1280, height: 900 } })).newPage();
  // A: an existing signed-in session that must be revoked by the reset
  const a = await mk();
  await login(a, email, pw);
  assert(/Home/.test(await a.title()), 'session A signed in');
  // B: unknown email gets the same response as a known one (no account enumeration)
  const b = await mk();
  await b.goto(BASE + '/forgot-password', { waitUntil: 'networkidle' });
  await b.fill('#P9110_EMAIL', 'nobody.' + Date.now() + '@example.com');
  await solveCaptcha(b, 'FORGOT_PASSWORD', 'P9110_CAPTCHA');
  await submit(b, '#af-send');
  const unknownTitle = await b.title(); const unknownText = (await b.innerText('.af-callout')).replace(/\d+:\d+|\d+/g, '#');
  // C: the real flow
  const c = await mk();
  const errs = []; c.on('pageerror', e => errs.push(String(e)));
  await c.goto(BASE + '/forgot-password', { waitUntil: 'networkidle' });
  await c.fill('#P9110_EMAIL', email);
  await c.fill('#P9110_CAPTCHA', 'XXXXXX');
  await submit(c, '#af-send');
  assert((await messages(c)).some(x => /security check/i.test(x)), 'wrong CAPTCHA rejected on reset');
  await solveCaptcha(c, 'FORGOT_PASSWORD', 'P9110_CAPTCHA');
  await submit(c, '#af-send');
  const knownText = (await c.innerText('.af-callout')).replace(/\d+:\d+|\d+/g, '#');
  assert(unknownTitle === await c.title() && unknownText === knownText, 'identical response for unknown and known email');
  await c.screenshot({ path: require('./lib').SHOTS + '/reset-code.png' });
  // direct jump to the new-password step is refused before the code is verified
  const cs = await session(c);
  await c.goto(BASE + '/reset-new?session=' + cs, { waitUntil: 'networkidle' });
  assert(!/reset-new/.test(c.url()), 'new-password step guarded before OTP -> ' + c.url());
  assert(await session(c) === cs, 'same session kept');
  await c.goto(BASE + '/reset-code?session=' + cs, { waitUntil: 'networkidle' });
  await c.fill('#P9111_CODE', '123456');
  await submit(c, '#af-verify');
  assert((await messages(c)).length > 0, 'wrong reset code rejected');
  const code = db('otp', 'PASSWORD_RESET', await session(c));
  await c.fill('#P9111_CODE', code);
  await submit(c, '#af-verify');
  assert(/reset-new/.test(c.url()), 'code ok -> new password');
  await c.fill('#P9112_PASSWORD', newPw); await c.fill('#P9112_CONFIRM', newPw + 'x');
  await submit(c, '#af-save');
  assert((await messages(c)).length > 0 && /reset-new/.test(c.url()), 'mismatch rejected: ' + (await messages(c)).slice(-1));
  await c.fill('#P9112_PASSWORD', newPw); await c.fill('#P9112_CONFIRM', newPw);
  await submit(c, '#af-save');
  assert(/reset-done/.test(c.url()), 'password changed: ' + (await messages(c)).join('|'));
  await c.screenshot({ path: require('./lib').SHOTS + '/reset-done.png' });
  // A is now signed out
  await a.reload({ waitUntil: 'networkidle' });
  assert(/login/i.test(a.url()) || /Sign in/i.test(await a.title()), 'session A revoked -> ' + a.url());
  // old password no longer works, new one does
  const d = await mk();
  await login(d, email, pw);
  assert(!/Home/.test(await d.title()), 'old password rejected');
  await d.waitForTimeout(12000);   // APEX login throttle after a failed attempt
  await login(d, email, newPw);
  assert(/Home/.test(await d.title()), 'new password signs in');
  fs.writeFileSync(S + '/last_user.json', JSON.stringify({ email, pw: newPw }));
  const leaks = db('sql', `select count(*) from saas_email_queue where to_address = '${email}' and template_code like 'PASSWORD%' and status not in ('QUEUED','SENT','FAILED','SUPPRESSED','HANDED_OFF','PURGED','EXPIRED')`);
  console.log('page errors:', errs);
  await browser.close();
})();
