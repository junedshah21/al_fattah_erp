# Al Fattah ERP — Phase 01 owner handover (QA)

## Start here
This is an independent editable APEX 26.2 application for your own acceptance testing. It is not a certified commercial release. Preserve the existing ERP and its data. Use a new workspace and a new empty parsing schema, never the existing schema. The browser-only installer is an additional, unverified installation candidate.

## Contents
- `AL_FATTAH_ERP_CONFIGURATION_QA_CANDIDATE.zip`: 150-page APEXlang application source with Configuration, platform administration, shared components and branded static assets.
- `01_INSTALL_DATABASE.sql`, `02_SEED_DATA.sql`, `03_VERIFY_INSTALLATION.sql`, `INSTALL_SQLCL.sql`: hardened SQLcl candidate for the exact AFERP_QA schema.
- `SQL_WORKSHOP_WKSP_AFERP/`: separately generated staged browser SQL candidate for the exact fresh WKSP_AFERP schema. Do not run the SQLcl installer and browser installer on the same schema. Browser execution has not been accepted on hosted Oracle APEX.
- `INSTALLATION.md`, `DATA_DICTIONARY.md`, `ERD.md`, `SCREEN_ACCEPTANCE_REGISTER.md`, acceptance evidence notes, and SHA256 checksums.

## Choose only one installation route

### A. Verified installation method — SQLcl
Use a DBA-provisioned empty AFERP_QA schema with the direct grants in INSTALLATION.md. Run INSTALL_SQLCL.sql and stop on errors. The latest tested Oracle checkpoint installed in this type of isolated schema. If you use a different new schema, regenerate the installer from the reviewed source with its exact schema name. Never simply replace the legacy schema name or bypass the guard.

### B. Browser-only SQL Workshop candidate
1. Provision a fresh workspace with a separate, empty parsing schema named WKSP_AFERP. Hosted service privileges, script size and quota must be checked first. If the hosted service assigns a different schema, regenerate the candidate with that exact newly provisioned AFERP-family schema. Do not disable the schema guard.
2. In SQL Workshop → SQL Scripts, upload each numbered SQL file from SQL_WORKSHOP_WKSP_AFERP. Run one file at a time in numeric order in the matching schema. Read its execution result before continuing. Each script uses one fail-stop PL/SQL block, checks the target and preceding stage, and records STARTED/DONE.
3. If a stage reports any error or remains STARTED, stop. Do not rerun the script, change its marker, or continue in the partially installed schema. Recreate a disposable empty schema after diagnosing the error. Oracle DDL commits independently.
4. The final verify stage must succeed, with no invalid objects. This route is newly generated and not yet verified against Oracle SQL Workshop. A hosting privilege or parser limitation is possible. Use the SQLcl route if the hosted environment cannot run these stages.

## Import the application
In the fresh workspace, use App Builder → Import, choose the APEXlang ZIP, select a new unused application ID and the matching new parsing schema. APEX 26.2 supports APEXlang import; SQLcl is an alternative. Never replace application 20260113 or any existing app. Verify the new app contains 150 pages and uses the intended parsing schema. Keep the original app alias if not conflicting, or use a new alias.

## First administrator and email
Follow INSTALLATION.md for the one-time database-only administrator initialization. Do not share the initialization token or password. Public signup, reset and invitations require verified email delivery for real use. The shipped provider is LOG_ONLY: an email is queued/simulated, not sent. Configure an approved sender and perform a separate delivery test before any real users register. Do not enable destructive tasks, paid AI, live payments, or outbound automations. Change the example.invalid base URL only to your own new application URL after import.

## Acceptance evidence and known gaps
Verified baseline run 49780937873: 189 Oracle regression assertions passed, real hardened installation and both APEX imports, 114/114 Configuration screen/viewport checks, 36/36 theme-state checks, and 38/38 existing detailed browser assertions. All 21 tenant-owner platform route denials passed. Four SUPER_ADMIN report checks failed. Newer run 49782375657 repeated 114/114 screen checks, 36/36 theme checks, 37/37 generated form-opening checks and 38/38 existing detailed browser assertions. That newer run failed the support-consent fixture block, because the synthetic staff author did not have a valid tenant membership FK; fixture correction and empty-report diagnostic correction are in the handover source but require retesting. No visual design certification or complete CRUD acceptance is implied.

The Midnight Emerald branding, responsive screens, light/dark theme, navigation, icons, forms, dashboard and original Claude implementation are retained. Screenshots from actual synthetic browser run 49782375657 are available in GitHub artifact 16992724163. Review these and adjust visual details in App Builder/Theme Roller as desired. Other language metadata is not a fully translated UI.

## Release boundary
This is for owner-side isolated testing. The public repository's historical credential exposure still requires provider-side revocation and repository review; never rely on deletion from current source alone. No production merge, payment activation, actual external email, paid AI, or destructive deletion has been approved. The final owner testing checklist includes role/tenant isolation, individual create/edit/export workflows, four Admin report checks, corrected consent assertions, actual external email delivery and hosted installation acceptance.
