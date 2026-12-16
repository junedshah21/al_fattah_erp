# Al Fattah ERP — LABAIK hosted evaluation

## Scope and safety
A separate 84-page editable APEXlang application for Oracle APEX 26.2.x on apex.oracle.com, using the existing WKSP_LABAIK parsing schema. It creates **zero schema tables, triggers, packages, grants or scheduler jobs**, and does not reference existing business tables. Original Midnight Emerald assets and navigation style are reused; the full SaaS application remains unchanged on its own branch. This is a reduced evaluation, not a production ERP.

- 57 Configuration screens derived from the original screen catalogue.
- 15 sample master editors with synthetic code/name/status, add/update/remove in app/session-scoped APEX collections. These are illustrative, not original full business-rule forms, not durable records. Data can disappear when the session ends.
- 21 read-only Administration design pages, not real platform management.
- Oracle APEX Accounts authentication and a separate exact-user application authorization gate. Only AFERP_EVAL_OWNER may access protected pages. No seeded password.
- No public signup, password reset, CAPTCHA/OTP, customer enrollment, API keys, bank encryption, external mail, payments, automation, deletion jobs or real commercial backend. No replacements with insecure cryptography.
- No real data or sensitive information. Oracle free hosted workspace is for learning/evaluation only.

## Installation (no SQL Workshop scripts needed)
1. Sign in to apex.oracle.com with workspace LABAIK. Export your original application as a precaution. Do not delete or overwrite it.
2. In Workspace Administration > Manage Users and Groups, create a new **end user** named AFERP_EVAL_OWNER. Use your own strong unique password privately. Set workspace administrator and developer privileges to No; ensure account is unlocked. Do not reuse an existing user of that name without checking it. If your workspace does not allow creating end users, stop.
3. Extract the downloaded outer artifact ZIP. In App Builder > Import, upload AL_FATTAH_ERP_LABAIK_EVALUATION.zip (do not extract this inner ZIP).
4. Choose a new unused app ID, suggested 260201, parsing schema WKSP_LABAIK. Alias AL-FATTAH-EVAL. If ID or alias already exists, choose a new one. Never replace 20260113 or any other existing app.
5. Install and verify Shared Components > Authentication Schemes shows Oracle APEX Accounts (Evaluation) as current. Security Attributes > Authorization must show Evaluation Owner Only. Do not remove the authorization gate.
6. Run the app and sign in using the new end-user account. Test Home, Configuration and Admin preview, Light/Dark themes, session sample editors. A different authenticated workspace user must be denied access; an anonymous direct protected-page URL must lead to login. Test session isolation in a separate browser session.
7. Customize the new app in Page Designer or Theme Roller. Do not connect real tables or enable original protected workflows in this evaluation. Full version requires a suitable separate database with DBMS_CRYPTO.

## Acceptance
Official SQLcl APEXlang source validation, if successful in the linked workflow, verifies the generated source format. It is NOT actual import or browser acceptance. Hosted login, session collection operations, page rendering, quota and full visual review remain owner acceptance checks. The original 189-regression/full application evidence belongs to a different candidate and does not certify this variant.

## Mobile PWA (edition 1.2)
The application includes mobile-specific bottom navigation (Home, Modules, Admin, More), a compact dashboard, touch-sized input controls, contained report scrolling, safe-area spacing, and a device settings page. The new App settings page 9000 provides installation via Oracle APEX's native installation action, theme preferences, network indication and sign-out. PWA is configured as installable with standalone display and branded colors; inspect the native app icon and manifest after import. Do not enable rejoin sessions, push notifications or custom offline caching. This is online-only evaluation; session samples may expire and are not synchronized or stored offline. On Android use Chrome's Install app, on iOS use Safari Add to Home Screen. Test installed mode, login and logout, expired session and unauthorized access, screen widths 360/390/430, light/dark modes, bottom navigation, forms and report scrolling on your devices. Source validation is not actual device acceptance.

## Modular foundation 1.2
Page 2 is the module directory. All 83 prior page IDs are retained; Configuration remains 1000–1999 and Administration 8000–8999. Reserved Inventory 20000–29999, Purchase 30000–39999, Sales 40000–49999, Finance 50000–59999, Manufacturing 60000–69999, Quality 70000–79999, HR 80000–89999, CRM 90000–99999, AI and Analytics 100000–109999 match the full ERP registry. Uninstalled modules are noninteractive cards, not business functions. To integrate a future module, install its separately reviewed schema dependencies and page components using reserved IDs, update the module directory and native navigation, and test authorization, theme, mobile layout, and all write operations. The evaluation owner-only gate must not be weakened.
Configuration pages now place their related links after main content and show source-derived field design with required/optional flags and control types when available. Sensitive inputs are omitted. These specifications are not connected forms. Fifteen sample editors gain Load selected, with session-only data. No additional live CRUD is enabled. No hosted/device acceptance is claimed. A successful current-edition build and real authenticated page acceptance are required before calling it final.
