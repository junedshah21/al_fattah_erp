/* Al Fattah ERP — client behaviour for Oracle APEX pages.
   Progressive enhancement only: every rule that matters (authentication, CAPTCHA,
   OTP, password policy, authorization, plan limits) is enforced on the server.
   Uses only documented APEX JavaScript APIs (apex.server, apex.item, apex.message). */
(function (win, doc) {
  "use strict";
  var AF = win.AF = win.AF || {};
  var root = doc.documentElement;
  var media = win.matchMedia ? win.matchMedia("(prefers-color-scheme: dark)") : null;

  /* ---------- theme (LIGHT / DARK / SYSTEM) ---------- */
  function resolveDark(mode) {
    return mode === "DARK" || (mode === "SYSTEM" && media && media.matches);
  }
  AF.applyTheme = function (mode) {
    mode = (mode || "SYSTEM").toUpperCase();
    root.classList.toggle("af-dark", resolveDark(mode));
    root.setAttribute("data-af-theme", mode);
    try { win.localStorage.setItem("af-theme", mode); } catch (e) { /* storage disabled */ }
  };
  AF.setTheme = function (mode) {
    AF.applyTheme(mode);
    if (win.apex && apex.server && win.apex.env && apex.env.APP_USER && apex.env.APP_USER !== "nobody") {
      apex.server.process("AF_SET_THEME", { x01: mode }, { dataType: "text" });
    }
  };
  (function initTheme() {
    var mode = root.getAttribute("data-af-theme");
    if (!mode) { try { mode = win.localStorage.getItem("af-theme"); } catch (e) { mode = null; } }
    AF.applyTheme(mode || "SYSTEM");
    if (media && media.addEventListener) {
      media.addEventListener("change", function () { AF.applyTheme(root.getAttribute("data-af-theme")); });
    }
  })();

  /* ---------- password strength (advisory; the server applies the policy) ---------- */
  AF.passwordScore = function (pw) {
    if (!pw) { return 0; }
    var classes = [/[a-z]/, /[A-Z]/, /[0-9]/, /[^A-Za-z0-9]/].filter(function (r) { return r.test(pw); }).length;
    var score = 0;
    if (pw.length >= 12) { score++; }
    if (pw.length >= 16) { score++; }
    if (classes >= 3) { score++; }
    if (classes === 4 || pw.length >= 20) { score++; }
    if (/(.)\1{2,}/.test(pw) || /^(password|qwerty|letmein|welcome|admin)/i.test(pw)) { score = Math.min(score, 1); }
    return Math.max(1, Math.min(4, score));
  };
  function bindPasswordMeters() {
    doc.querySelectorAll("input.af-pw").forEach(function (input) {
      if (input.dataset.afBound) { return; }
      input.dataset.afBound = "1";
      var meter = doc.createElement("div");
      meter.className = "af-pw-meter";
      meter.setAttribute("aria-hidden", "true");
      meter.innerHTML = "<span></span><span></span><span></span><span></span>";
      var hint = doc.createElement("div");
      hint.className = "af-pw-hint";
      hint.setAttribute("aria-live", "polite");
      var labels = ["", "Weak", "Fair", "Good", "Strong"];
      var host = input.closest(".t-Form-inputContainer") || input.parentNode;
      host.appendChild(meter);
      host.appendChild(hint);
      input.addEventListener("input", function () {
        var s = input.value ? AF.passwordScore(input.value) : 0;
        meter.setAttribute("data-score", String(s));
        hint.textContent = s ? "Strength: " + labels[s] + " (12+ characters; the server checks the full policy)" : "";
      });
    });
  }

  /* ---------- one-time code inputs ---------- */
  function bindOtp() {
    doc.querySelectorAll(".af-otp input").forEach(function (input) {
      if (input.dataset.afBound) { return; }
      input.dataset.afBound = "1";
      input.setAttribute("inputmode", "numeric");
      input.setAttribute("autocomplete", "one-time-code");
      input.setAttribute("maxlength", "6");
      input.addEventListener("input", function () { input.value = input.value.replace(/\D/g, "").slice(0, 6); });
    });
  }

  /* ---------- countdowns: <span data-af-countdown="120" data-af-done="Code expired"> ---------- */
  function bindCountdowns() {
    doc.querySelectorAll("[data-af-countdown]").forEach(function (el) {
      if (el.dataset.afBound) { return; }
      el.dataset.afBound = "1";
      var left = parseInt(el.getAttribute("data-af-countdown"), 10) || 0;
      var target = el.getAttribute("data-af-enable");          // optional element id enabled at zero
      function fmt(s) { var m = Math.floor(s / 60), r = s % 60; return m + ":" + (r < 10 ? "0" : "") + r; }
      function tick() {
        if (left <= 0) {
          el.textContent = el.getAttribute("data-af-done") || "0:00";
          if (target) { var t = doc.getElementById(target); if (t) { t.disabled = false; t.classList.remove("is-disabled"); t.removeAttribute("aria-disabled"); } }
          return;
        }
        el.textContent = fmt(left);
        left--;
        win.setTimeout(tick, 1000);
      }
      if (target) { var t = doc.getElementById(target); if (t && left > 0) { t.disabled = true; t.setAttribute("aria-disabled", "true"); } }
      tick();
    });
  }

  /* ---------- CAPTCHA refresh (server issues a new single-use challenge) ---------- */
  AF.refreshCaptcha = function (purpose, imgId, answerItem, mode) {
    if (!win.apex || !apex.server) { return; }
    apex.server.process("AF_CAPTCHA_REFRESH", { x01: purpose, x02: mode || "IMAGE" }, { dataType: "json" })
      .done(function (r) {
        var img = doc.getElementById(imgId);
        if (r && r.image && img) { img.src = r.image; }
        var prompt = doc.getElementById(imgId + "_prompt");
        if (prompt) { prompt.textContent = (r && r.prompt) || ""; }
        if (answerItem && apex.item(answerItem)) { apex.item(answerItem).setValue(""); apex.item(answerItem).setFocus(); }
        var live = doc.getElementById(imgId + "_live");
        if (live) { live.textContent = "A new challenge was loaded."; }
      });
  };

  /* ---------- pricing billing toggle ---------- */
  function bindBilling() {
    doc.querySelectorAll("[data-af-billing-toggle]").forEach(function (group) {
      if (group.dataset.afBound) { return; }
      group.dataset.afBound = "1";
      var scope = doc.querySelector(group.getAttribute("data-af-billing-toggle")) || doc.body;
      group.querySelectorAll("button[data-billing]").forEach(function (btn) {
        btn.addEventListener("click", function () {
          group.querySelectorAll("button").forEach(function (b) { b.setAttribute("aria-pressed", String(b === btn)); });
          scope.setAttribute("data-billing", btn.getAttribute("data-billing"));
        });
      });
    });
  }

  AF.init = function () {
    bindPasswordMeters();
    bindOtp();
    bindCountdowns();
    bindBilling();
  };
  if (doc.readyState === "loading") { doc.addEventListener("DOMContentLoaded", AF.init); } else { AF.init(); }
  if (win.apex && apex.jQuery) { apex.jQuery(win).on("theme42ready apexafterrefresh", AF.init); }
})(window, document);
