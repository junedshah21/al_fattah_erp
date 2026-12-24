# Al Fattah ERP — Phase 01 QA installation guide

## Status and target
Use only a new disposable schema and workspace. The legacy ERP application and its parsing schema must remain untouched. Oracle runtime run 49769177229 verified the earlier Phase 01 source checkpoint with Oracle Free 26ai, APEX 26.2, 166 passing assertions, separate hardened installation and a real import of 150 application pages. Subsequent changes require their own successful runtime and browser evidence. This guide is not production approval.

The downloadable candidate includes a source APEXlang ZIP, SQLcl installation files, seed data, verification SQL and SHA256 checksums. Verify the downloaded files against SHA256SUMS.txt before use. Do not execute a release built for another schema: the SQL installer has an exact session-user/current-schema guard and requires a new empty schema.

## 1. Provision a fresh isolated environment
Use a new dedicated Oracle APEX workspace and database schema. Have the database administrator provision privileges appropriate to the application. The isolated reference run used CREATE SESSION, TABLE, VIEW, PROCEDURE, TRIGGER, SEQUENCE, TYPE, JOB and direct EXECUTE grants on DBMS_CRYPTO, UTL_COMPRESS and DBMS_XMLGEN. Do not grant DBA to the application schema. Validate hosted-workspace restrictions with the hosting administrator before installation.

For a different schema, regenerate the installer from the same reviewed source using:
```sh
python3 tools/afgen/build.py
node scripts/build_phase01_sql.mjs --schema AFERP_QA --mode hardened --output /path/to/new/sql-candidate
```
Replace AFERP_QA with the exact newly provisioned schema. Do not rename or reuse a populated schema. The hardened builder excludes known development CAPTCHA, OTP and tenant-context helper entry points. Keep the DEV test harness isolated and never import it into the hardened schema.

## 2. Install database with SQLcl
Connect using the authorized new schema account, without embedding credentials in a shell command, source file, or shared log. From the candidate SQL directory run:
```sql
@INSTALL_SQLCL.sql
```
This executes 01_INSTALL_DATABASE.sql, 02_SEED_DATA.sql and 03_VERIFY_INSTALLATION.sql in order. Review every error and the final object validity results. Oracle DDL commits implicitly: on failed installation, stop and have the administrator recreate a disposable empty schema rather than rerunning over partial objects.

**SQL Workshop:** the verified installation route is SQLcl, not browser SQL Scripts. SQL Workshop does not provide the same verified fail-stop driver semantics. Do not simply remove WHENEVER/SET/@@ commands and run the combined script in an existing workspace. Browser-only installation is a separate outstanding acceptance requirement.

## 3. Import APEXlang
Create a new APEX workspace bound to the new parsing schema. In SQLcl, set the new workspace, schema and a unique application ID using the documented APEX_APPLICATION_INSTALL API. Use Oracle SQLcl `apex import -input <path-to-APEXlang-ZIP>` with the intended application ID. The verified disposable import used application ID 260101; do not use an ID already assigned in your environment. Check that the imported application is associated with the new parsing schema and has the expected 150 pages.

## 4. Noncommercial environment safeguards
In the new QA schema, verify ENVIRONMENT_TYPE is DEV or TEST; EMAIL_PROVIDER is LOG_ONLY; DESTRUCTIVE_JOBS_ENABLED, LIVE_PAYMENTS_ENABLED and AI_PAID_USAGE_ENABLED are N. Do not enable scheduler execution, payment processing, paid AI, SMTP or automatic deletion. Example.invalid addresses and base URL are placeholders; they are not deployment endpoints.

## 5. Initialize the first administrator
From the authorized database-only session, invoke saas_platform.issue_admin_init_token with the intended administrator email, retain the returned token privately, and commit. The token is temporary and single-use. Do not paste a token, password or recovery information into chat, repository or CI logs. Open page 9900 in the newly installed application and redeem the token using a new strong password. Never seed a default password. Confirm administrator access and ordinary tenant denial.

## 6. Acceptance before release
Require the exact source checkpoint, successful Oracle runtime evidence, actual import evidence, 57 entry screens tested on desktop and mobile, applicable form workflows and negative authorization, 21 admin route checks, review of genuine screenshots, and separate real email delivery verification. Read CONFIGURATION_ACCEPTANCE_MATRIX.md and PHASE01_QA_CONTINUATION.md. Browser smoke tests are not equivalent to complete CRUD acceptance. Keep the production release on HOLD until all required gates pass.
