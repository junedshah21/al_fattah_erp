# Phase 01 QA continuation and acceptance

Reviewed base: 6859f027035be56542fd3ef0844e42105a462bc6 (Claude workspace checkpoint).
This branch is not a production release. Keep main and the original ERP unchanged.

## Implemented in this increment

- Platform page generator: dashboard 8000 and 20 read-only operational reports 8010–8200.
- Existing app-wide page registry protection, explicit super-admin before-header check, and independent super-admin query predicate on reports.
- Explicit report column allowlists; no raw secrets, OTPs, contact details, email payloads, or unrestricted business data exports.
- Report projections and 124 column references checked against the base DDL. This is a static check, not SQL execution.
- QA candidate packaging utility with manifest and SHA-256 hashes.
- Offline release preflight. Six synthetic structural checks passed in review; five QA bundle fixture checks passed locally.

## Developer acceptance sequence

In a checkout of this branch, run:
```sh
node scripts/check_phase01_release.mjs --self-test
python3 scripts/prepare_phase01_qa.py --self-test
python3 tools/afgen/build.py
python3 scripts/prepare_phase01_qa.py --output /path/to/new/qa-candidate
node scripts/check_phase01_release.mjs .
```

The last command is expected to fail until actual final release artifacts and test-helper isolation are addressed. Do not mark it green by renaming a QA candidate. The packaging utility does not execute SQL or validate the resulting ZIP against Oracle. The source SQL is grouped, not a confirmed installation sequence.

## Outstanding before release

1. Run the actual generator with the repository dependencies, verify the page registry, and use target-version SQLcl to validate the entire APEXlang tree.
2. Compile/install in a fresh, explicitly identified isolated Oracle schema. Verify zero invalid application objects and test rollback/recovery.
3. Complete platform write workflows through audited, role-checked service APIs, including versioned pricing and limits, support access, trial/retention settings, approved deletion-preview generation, reference-data maintenance, and administration. The current platform increment only reads selected operational metadata. Do not enable destructive execution.
4. Test platform sign-in, dashboard/report access, direct URLs, AJAX/report refresh, all lesser platform roles, tenant administrators, anonymous sessions and revoked administrator access. Verify that no report data appears when authorization fails.
5. Verify all 57 configuration workflows individually, including cross-tenant reads/writes, manipulated item IDs, concurrency and exports. Prior Claude-reported browser tests are not new verification of this branch.
6. Separate development authentication/test-context helpers from the production package interface and review effective privileges. Run dev tests with isolated synthetic accounts only.
7. Test actual authorized email delivery and recovery; LOG_ONLY and dev inbox helpers are not real email delivery.
8. Verify responsive UI, actual locale/RTL readiness, keyboard navigation and performance on supported browsers. Review legal policies, dataset licensing, cost and privacy requirements.
9. Build the genuine browser-compatible installation SQL, clean-schema guard, master/subscription seeds, secure administrator bootstrap, installation verification and runtime test scripts. Validate actual App Builder import of final ZIP. Preserve a verified release manifest and rollback procedure.
10. Keep live payments, paid AI, production deletion and unapproved outbound automation disabled. Use a private commercial repository and complete historical credential remediation.

No production deployment, real customer data, paid API execution or destructive job is authorized by this branch.

## Continuation after initial review (16 December 2026)

GitHub Actions run 49761679027 completed successfully: the real source generator emitted 150 APEX page files (149 registry entries, excluding global page 0), all 57 configuration entry pages and 21 platform-range pages. Six structural assertions and five packaging fixture checks passed in the runner. The subsequent run 49761955111 also passed after the additional administration workflows.

The platform area now includes grouped navigation cards, filtered trial/inactivity policy reports, guarded deletion preview and cancellation, and a versioned USD price-draft action. Price activation, resource-limit publication, payment processing, and deletion execution are not exposed. Other administrative mutation workflows remain pending.

The SQLcl candidate builder generates fresh-schema installation, ordered seed and verification scripts. Its hardened mode strips the known test APIs from the CAPTCHA, OTP and context packages, makes the context test switch constant false, and excludes the dev runtime harness. This is a source transformation, not a compiled production-security guarantee.

The candidate workflow builds a downloadable QA archive. It must not be imported into the legacy application or production. Run SQLcl with a dedicated empty AFERP_QA schema, appropriate direct grants, a compatible Oracle/APEX version and SMTP still disabled (LOG_ONLY). For a different schema, regenerate with the exact schema argument. Browser SQL Workshop compatibility and final App Builder ZIP import are not yet established. Oracle DDL auto-commits; discard a failed disposable QA schema rather than trying to rerun over partially installed objects.

To initialize a QA platform administrator after a successful install, the authorized schema owner must issue a one-time initialization token using the existing saas_platform.issue_admin_init_token API from a controlled database session, commit the transaction, and redeem it on page 9900. Never log, share or commit the actual token or password.

Actual SQLcl/Oracle runtime, APEX validator/import, real email delivery, production isolation and full functional acceptance remain required. No independent runtime tests were executed in this continuation.

## Subsequent platform management increment

- Plan information editing uses optimistic row-version checks; no billing, entitlement, activation or trial duration fields can be changed by this action.
- Security acknowledgment and abuse-event review change only allowed states and record transactional audit entries.
- Global reference administration now includes currencies, languages, time zones, subdivisions and cities; tenant-specific extensions are excluded.
- System health includes actual scheduler execution history and sanitized application error metadata.
- Added nine focused Oracle test scenarios (PA-01 through PA-09) to the existing DEV/TEST runtime harness. These are authored, not executed in Oracle.
- SQLcl installation verification now fails closed on missing or enabled payment/AI/deletion settings, non-LOG_ONLY email and enabled AFERP scheduler jobs.
- Known remaining scope: publish/versioned quota and feature workflows, policy editing, tenant/customer account lifecycle administration, approved scoped support workflows, remaining global-master editing and other applicable administration writes. Do not substitute generic direct DML for these controls.
- The existing scoped support-grant API needs specific review: its insert omits the required admin_user_id column and a working authorized support-access context has not been demonstrated. Do not enable the flow until its authorization and row ownership contract is resolved.
- Current execution environment has no SQLcl, SQL*Plus, Docker or access to Claude's Oracle container; local GitHub network access is unavailable. GitHub Actions verifies source generation and QA packaging only. No claim of actual APEXlang validator or Oracle runtime success is made for these changes.

## Official APEXlang validator evidence

GitHub Actions run 49763088454 on commit c084d877ded6b84cfa73882fd0b15b82c57caaee downloaded the official Oracle SQLcl 26.3.2 archive and verified the published checksum. The generated 150-page source tree was checked with the documented SQLcl /nolog apex validate command. The actual output was "Validation successful." This supersedes the earlier source-validator availability blocker. Database compile, application import, ORDS/browser tests and genuine email delivery are still outstanding. The official Oracle APEX 26.2 guide supports the offline validation command: https://docs.oracle.com/en/database/oracle/apex/26.2/htmdb/creating-an-application-with-APEXlang.html .

Latest downloadable QA package (code commit 0323fbde6c3e12164254f1e8fe8d216ffed7a9c4): https://github.com/junedshah21/al_fattah_erp/actions/runs/49762864322/artifacts/16981563082 . The subsequent documentation and validation workflow changes did not alter application or DB source. The ZIP and SQL remain non-production candidates; import has not been tested.

## Named ticket consent and isolated runtime continuation

- Replaced the previously incomplete support-grant API with explicit tenant-owner consent for one named active SUPER_ADMIN and one ticket belonging to that workspace. The old ambiguous API fails closed. Grants are read-only, expire in 1–72 hours, and can be revoked by the consenting workspace owner; every ticket-detail query checks the current grant, staff identity, active role and expiry. No broad workspace impersonation, support config writes or customer data access are enabled.
- Added consent controls and grant history to existing page 1570 and a consented-ticket excerpt report to page 8150. Seven focused Oracle runtime assertions (CONS-01 through CONS-07) were authored, not yet executed.
- Offline build run 49764405117 succeeded and published QA artifact 16980834614. Official SQLcl validation run 49764405030 on source commit 3421fe5b34f8322e2d30852d9411893be03d27f2 printed "Validation successful."
- Added a disposable Oracle Free + APEX 26.2 runtime workflow. First run 49764079996 successfully built the SQL candidate, pulled verified APEX and the Oracle image, and started the DB, but failed the APEX registry validation (ORA-20990). No application schema installation or regression was reached. Revised workflow commit 495c7c1d6e39162594abb7fbee4a6cee48f3274f makes the temporary APEX installer directory writable for installer logs. Run 49764116778 is a separate test of that earlier candidate, not evidence for the later support changes. The exact underlying first failure has not been established from the available logs. Re-run the workflow on the final source checkpoint after diagnosing any infrastructure failures.
- No real customer data or production credentials, no exposed database ports, no live SMTP, paid AI, payments, destructive execution or merge. The runtime workflow uses disposable local container credentials and cleans up its database.

## Protective administration and actual import validation continuation

- Full Oracle Free runtime run 49765646523 passed database startup and the XML DB prerequisite check, resolving the previously observed slim-image dependency failure. At the latest observation, APEX installation was still in progress; no application database compile or runtime result has been verified.
- Added guarded tenant preservation holds (no removal action) and customer session revocation (excludes own account and active platform administrators; does not change customer password, account status or memberships). Six focused PROT runtime assertions are authored, not executed.
- Future destructive execution now refuses missing, future-dated or stale previews and premature eligibility; the tenant row is locked before checking legal hold. Destructive jobs and actual deletion remain disabled. This is a source safeguard, not validated destructive execution.
- Source generation and official Oracle SQLcl validation passed for application code 60c92415f34b5a6d7abc0fa66e4fbb5b1a2d51fd (runs 49766429680 and 49766429694; validator printed "Validation successful"). Subsequent commits affect tests, workflow and database PL/SQL, not APEX page source.
- Runtime workflow now installs a second dedicated hardened schema, verifies known test-only public procedures are absent, creates a private disposable APEX workspace and imports the generated QA ZIP using Oracle SQLcl, and checks the actual imported page count. Uses the documented APEX workspace and import APIs, not production infrastructure. Run 49766677727 was queued and is not evidence of successful installation; its source predates the final lifecycle guard change 478e245df37d34770f2c079e1b635b2f52de4ab2. Re-run on final reviewed SHA before accepting.
- Remaining work includes actual successful DB regression, hardened installation, ZIP import, authenticated browser and responsive testing, real email delivery, remaining advanced admin write workflows, and browser SQL Workshop compatibility. This is still a QA candidate. No production activation or merge.

## Verified database and application import milestone

Oracle runtime run 49769177229 (commit fdcfe09f919ff0ccc8fd396b9bcafbfc58872a95) completed successfully. Actual Oracle Free 26ai and APEX 26.2 install, fresh DEV schema installation, complete regression, separate hardened schema installation, absence of known test-only public APIs and SQLcl ZIP import of 150 pages into application 260101 all passed. Regression summary: 166 passed, 0 failed, 0 skipped; 165 distinct expected assertions observed, no missing IDs. EML-01 through EML-05 passed after disabling SQL*Plus substitution in the test script; LOG_ONLY is simulation, not external delivery. This supersedes previous incomplete regression observations.

The subsequent browser-only additions do not modify application or database business source. Added a disposable synthetic fixture provisioner and ORDS 26.3.2 loopback-only setup, separate DEV workspace/application 260102, and CI execution of 114 configuration page/viewport smoke checks plus 42 platform route authorization checks. Those browser checks are not yet verified. The hardened application is never used with the DEV CAPTCHA test harness. No production credentials, live email, paid AI, payment or deletion activation. Detailed individual form/workflow tests and international visual acceptance, advanced administrative workflows, and final commercial release remain pending.

## Catalogue maintenance and reused browser workflows

- Added versioned email subject/heading drafts preserving active template body, language and classification. DRAFT is not selected by active delivery resolution; no email is queued by the action. Added optimistic-concurrency feature-note and retention-description editing without changing entitlements, approved days, actions, or policy activation. Six CAT runtime assertions authored.
- Reused Claude's original detailed Configuration workflow script, replacing hardcoded tenant ID and invitation path, and redacting credential-related output. DEV DB helper now rejects schemas outside AFERP_QA/AFERP_DEV and unsafe environment or delivery/commercial flags. The new restriction intentionally excludes the legacy schema.
- Actual official SQLcl validation run 49774998685 passed on APEX source commit 8578998a0892c9f50f9ae35e3a725675666f9bd7. Offline package build 49775056341 passed with 150 page files, 57 Configuration entries, 21 Platform pages, and the five strict evidence-checker fixtures. QA artifact 16985944539.
- The earlier successful 166 Oracle runtime checks and hardened application import remain valid evidence for checkpoint fdcfe09f, not the new catalogue maintenance changes. Runtime workflow 49774331981 is in progress for the prior application checkpoint. Run 49775092109 is queued for the new checkpoint including six new tests and reuse of the detailed Configuration workflow. No new runtime or browser pass is claimed.
- Remaining scope: browser execution and bug fixes, per-screen functional acceptance, actual external email delivery, advanced entitlement/quota publication and policy schedule controls requiring reviewed commercial semantics, and final install/release approval. No production merge or deployment.

## International reference integrity and browser-runner diagnosis

- Runtime run 49774331981 passed the DEV install, all 166 baseline regression checks, hardened install, hardened APEX import, and separate DEV browser application import. The ORDS/browser setup reached Playwright installation but failed with "Playwright does not support chromium on ubuntu26.04-x64". No authenticated browser tests ran. The Ubuntu 24.04 runner is now explicitly pinned for Playwright 1.56.1. Corrected run 49776415856 was queued at last check.
- Reviewed the actual reference seed: 249 country/territory records, 176 currency records, 5,046 subdivisions, 69 languages, 419 time zones, 1,282 cities, 42 units. English is the only enabled UI translation in this release. Other language records are metadata, not translated applications.
- Corrected UAE postal-code metadata in both refdata.py and the generated seed. The old nationwide five-plus-five-digit pattern is not appropriate for the varied addressing practices, including Abu Dhabi Onwani (https://pages.dmt.gov.ae/en/onwani). The optional national regex is now null; this does not claim that no UAE local postal codes exist. Added six INTREF runtime assertions. The newer source is not covered by the earlier 166-check runtime result.
- Latest offline candidate build 49776351571 passed; artifact 16988550221 contains the current SQLcl QA package and installation guide. Browser testing, remaining advanced commercial admin functions, full screen-level functional acceptance, real external email delivery and final release approval remain open.

## Subscription transition continuation

Added server-side trusted-context checks for low-level subscription creation, blocked paid/custom activation while live payments are disabled, rejected repeat trial activation, serialized transitions using the existing current-subscription lock, and extended downgrade blockers to monthly/lifetime transactions. The trial-to-Free-Forever self-service action now requires the current workspace owner, eligible trial/grace status, no pending retention action, and quota eligibility. Repeating a successful free downgrade is idempotent. Added explicit confirmation and escaped quota preview to existing page 1480. No new pages, automatic downgrade, commercial charge or deletion activation.

Nine TRANS runtime assertions authored. Latest source checkpoint 7b97e60f27961a29ab01f507a6b076211b0240f3 passed offline package build 49777305191 and official SQLcl validation 49777305251 ("Validation successful"). Package artifact 16987362595. Consolidated Ubuntu 24.04 runtime workflow 49777435187 queued on 7eeb5f43bd4444a5d51de27ab2f8cbc50065afc9. Earlier browser run 49775653245 remained in progress at last observation; no new browser acceptance evidence is available. Baseline 166 passed checks do not certify newer subscription, CAT or INTREF changes. Continue with runtime and browser evidence, advanced commercial admin controls, real external email verification and final release acceptance. No production merge or activation.

## Verified 172-check checkpoint and technical release documentation

Run 49775653245, source a6d39b33a3c3926878a4870042f3c059fb182da0, passed 172 Oracle runtime checks (171 distinct expected IDs, zero failures/skips/missing IDs), hardened schema installation and both APEX imports. Browser setup failed before browser tests at the previously identified Ubuntu 26.04/Playwright compatibility error. Corrected run 49776415856 was cancelled by the workflow queue; consolidated run 49777435187 on the newer subscription and international source is in progress, with no new browser result observed.

Added a source-derived database dictionary of 106 tables, 1,456 column declarations and 197 foreign keys; added an explicit acceptance register for all 57 Configuration entry screens. The documentation does not imply live acceptance. Both documents are now included in the QA packaging workflow. No application logic change was made in this documentation increment. Remaining gates: latest runtime regression, authenticated browser/visual and individual functional acceptance, advanced Admin publishing, external email and final commercial release approval. Do not merge or deploy.

## Verified 187-check checkpoint and outstanding browser acceptance

Run 49777435187 (7eeb5f43bd4444a5d51de27ab2f8cbc50065afc9) passed actual Oracle installation, 187 runtime checks (186 distinct expected IDs, zero failures/skips/missing IDs), hardened installation, both APEX imports, and ORDS/Chromium setup on Ubuntu 24.04. INTREF-01..06 and TRANS-01..09 passed. All three browser suites stopped at a navigation-related execution-context error before completing their checks. The shared login helper now waits for a stable document, checks the exact authenticated synthetic identity, and returns the session snapshot to all three callers. Corrected runtime/browser run 49780937873 is in progress. No browser pass is claimed.

The newer read-only consented support conversation view and page 8150 report restrict customer-visible replies to named, unexpired grants; no internal notes or write rights. Four additional CONS assertions authored. Source validation 49781286072 passed; offline package 49781387489 passed, artifact 16991125994. The latest support changes require fresh Oracle execution. Two lifecycle assertions also remain subject to the corrected runtime run. The latest package is a QA candidate, not the final production installer. Preserve the 187-check baseline and do not enable production or commercial execution.

## Owner import handover

Verified run 49780937873: 189/189 Oracle assertions, 114/114 configuration screen/viewport checks, 36/36 theme-state checks, 38/38 existing detailed workflows, and all 21 tenant-owner denials. Four authorized admin report checks remained unsuccessful. Run 49782375657 additionally passed all 37 generated modal checks and repeated the screen/theme/detailed checks; the support fixture block failed (182 pass, 1 fail, 11 missing expected IDs). The fixture used a staff author without a tenant membership required by SUPPORT_REPLIES_AUTHOR_USER_ID_FK. Corrected the synthetic author without granting administrator membership; broadened empty report recognition and added diagnostic flags, not bypassing access checks. Retest remains outstanding.

Owner opted to perform remaining acceptance in a fresh hosted APEX workspace. Handover build 49786686299 on source 3fd7ad26209b44e96349268fbd52033cf881c7b6 succeeded, artifact 16992779362. Includes 150-page editable APEXlang ZIP, hardened SQLcl installer, 46 staged SQL Workshop candidate scripts for the exact new WKSP_AFERP schema, START_HERE.md, documentation and recursive SHA256 checksums. Browser-only installer is structurally generated, not executed on Oracle; no claim of hosted privilege compatibility. User must not use a legacy workspace/schema or disable safeguards. Actual synthetic browser evidence artifact 16992724163. No production merge or activation.
