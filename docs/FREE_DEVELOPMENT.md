# Al Fattah ERP — Free APEX Development Edition (QA candidate)
Native APEX Accounts, owner-only, persistent development master tables. Use synthetic data only. This is not a multi-tenant, commercial or production release.

## Preserved Enterprise implementation
Original secure implementation is unchanged on `review/phase01-release-gates`, checkpoint `f3cc6c09b41ea951fac2d165f0ae4922596db57e`. All custom authentication, DBMS_CRYPTO, encryption and tenant-security code remains there. Never uncomment individual lines to migrate a live system: use the full Enterprise installer in a new approved schema and a reviewed mapping/import of development records.

## Installation
- Verify SHA256SUMS.txt. Extract the outer download only. Import the inner APEXlang ZIP unextracted.
- Generated SQL targets WKSP_LABAIK with isolated AFD_ names, without modifying the 521 existing objects. A separate schema is safer for actual data; this same-schema edition is owner-only synthetic development. Check available quota and ensure no AFD_ objects exist. Do not share the parsing schema with untrusted developers.
- SQL Workshop → SQL Scripts: upload 01_CREATE_DEVELOPMENT_TABLES.sql, run once and inspect all output. On ANY error stop; never rerun over partial objects. DDL commits implicitly.
- Only after success run 02_LOAD_REFERENCE_DATA.sql; each chunk checks expected preceding counts and rolls back on failure. Stop on any error. Then run 03_VERIFY_DEVELOPMENT.sql. Confirm all tables exist, reference counts match MANIFEST.json and all objects are valid.
- App Builder → Import: AL_FATTAH_ERP_FREE_DEVELOPMENT.zip, new unused application ID (suggested 260301), alias AL-FATTAH-DEV. Do not overwrite existing applications.
- In workspace administration create the dedicated end-user APEX account AFERP_DEV_OWNER (no developer/admin privileges), using a unique password entered privately. Do not use personal or customer data. Only this account is authorized by the app.
- Verify authenticated access, denial to other accounts, create/edit persistence across fresh sessions, lookup dependencies, duplicate and invalid data rejection, desktop/mobile forms, PWA install. No actual hosted execution has been certified by compiler validation alone.

## Scope and boundaries
The manifest lists persistent tables and page IDs. Real native reports and modal forms use selected original field metadata, relational keys, declarative checks and shared LOVs. Reference seed data originates from the existing repository (see docs/phase01/REFERENCE_DATA_SOURCES.md). Existing model-specific runtime hooks, approval execution, multi-tenant authorization, user provisioning, encrypted bank accounts, subscription/payment, real email, integrations, audit and background jobs are not enabled. Role definitions do not grant access. No hard deletes through the application. Deferred screens remain visible as clearly marked design previews. Existing ERP data is not copied. Template text is not rendered as HTML. Future page ranges remain reserved; only import approved module pages and corresponding AFD_ dependencies into the development app.

## Migration
Export synthetic development records using explicit primary-key and foreign-key mappings. Do not run Enterprise SQL over this schema or merely switch authentication. Review and migrate to a separate dedicated Oracle schema with the required DBMS_CRYPTO grants and Enterprise acceptance tests. Preserve the old app for rollback.

## Existing hosted app UI patch v1.2
For installed development app 165858, replace the existing static application file `css/aferp-theme-fix.css` with the exact current repository file `src/ui/css/aferp-theme-fix.css`. In application-level CSS File URLs keep the original base stylesheet and change the patch URL to `#APP_FILES#css/aferp-theme-fix.css?v=1.2`. Do not add a duplicate entry. On Page 9000, Header region HTML, replace only `Development · DEFERRED` with `Development · DEVICE SETTINGS`. Fresh generated imports include these same corrections in both base CSS bundles and in Page 9000. No database or authentication changes. Verify cards, buttons, labels, report hover and modal navigation in both themes. Hosted confirmation and any other manual edits are not automatically synchronized; record each edit in the source branch and export the installed app when exact comparison is needed.
