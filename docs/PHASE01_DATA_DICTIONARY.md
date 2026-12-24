# Phase 01 — database data dictionary

Source: generated `010_tables.sql` and `020_constraints.sql`. This is a source-derived schema reference, not a live database inspection or a production certification. It documents column declarations and foreign keys without any data or credential values. For exact constraints and defaults, consult the authoritative SQL.

**106 tables · 197 foreign keys**

## Table index

| Table | Columns | Purpose |
|---|---:|---|
| [saas_install_info](#saas_install_info) | 5 | Installation marker and version history. Used by installation guards. |
| [saas_secrets](#saas_secrets) | 4 | Server-side cryptographic keys generated at install time. Never exposed through views, pages or exports. |
| [saas_system_settings](#saas_system_settings) | 13 | Platform-wide configurable policy values (CAPTCHA, OTP, password, retention, email). |
| [saas_messages](#saas_messages) | 10 | Centralized, translatable application and error messages (code + language). |
| [saas_page_registry](#saas_page_registry) | 13 | Central page ID registry. Drives page-level authorization: every protected page maps to a permission. |
| [saas_page_ranges](#saas_page_ranges) | 11 | Reserved, non-overlapping page ID ranges per ERP module/phase. |
| [saas_error_log](#saas_error_log) | 16 | Sanitized application errors. internal_detail is visible to platform administrators only. |
| [saas_tenants](#saas_tenants) | 37 | Tenant = independent customer organization. Root of the TENANT -> COMPANY -> BRANCH hierarchy. |
| [saas_tenant_settings](#saas_tenant_settings) | 9 | Tenant preferences. Allowed codes and types come from SAAS_SETTING_DEFINITIONS. |
| [saas_setting_definitions](#saas_setting_definitions) | 13 | Definitions of tenant-level settings: type, default and allowed values. |
| [saas_companies](#saas_companies) | 30 | Legal entity belonging to a tenant. |
| [saas_branches](#saas_branches) | 24 | Operating location of a company. |
| [saas_departments](#saas_departments) | 15 | Department hierarchy within a company; circular parents are rejected. |
| [saas_business_units](#saas_business_units) | 14 | Reusable organizational reporting structure. |
| [saas_users](#saas_users) | 24 | Global user accounts (one per verified email). Password hashes are never exposed by any view. |
| [saas_tenant_users](#saas_tenant_users) | 12 | Membership of a global user in a tenant. |
| [saas_user_companies](#saas_user_companies) | 11 | Companies a member may work in. |
| [saas_user_branches](#saas_user_branches) | 12 | Branches a member may work in (must belong to an authorized company). |
| [saas_user_invitations](#saas_user_invitations) | 20 | User invitations. Only a keyed hash of the invitation token is stored. |
| [saas_user_sessions](#saas_user_sessions) | 14 | Server-side workspace context per APEX session. The only trusted source of tenant/company/branch. |
| [saas_pending_registrations](#saas_pending_registrations) | 26 | Registration wizard state. No workspace is created before email verification. |
| [saas_captcha_challenges](#saas_captcha_challenges) | 15 | Server-side CAPTCHA challenges. Only an HMAC of the answer is stored; the rendered image is purged after use. |
| [saas_otp_challenges](#saas_otp_challenges) | 14 | Email OTP challenges. Only a keyed HMAC of the code is stored. |
| [saas_password_reset](#saas_password_reset) | 10 | Password reset flow. Unknown emails create a decoy row (user_id null) so responses are identical. |
| [saas_login_history](#saas_login_history) | 11 | Authentication events. IP addresses are stored hashed plus a privacy-masked display form. |
| [saas_platform_admins](#saas_platform_admins) | 11 | Platform operators. Independent of tenant administration. |
| [saas_admin_init_tokens](#saas_admin_init_tokens) | 7 | One-time platform administrator initialization tokens (hash only). |
| [saas_support_access](#saas_support_access) | 15 | Explicit, scoped, time-limited and audited platform support access to a tenant. |
| [saas_permissions](#saas_permissions) | 12 | Permission catalog: resource x action. |
| [saas_roles](#saas_roles) | 14 | Roles. tenant_id null rows are platform role templates copied into each tenant at provisioning. |
| [saas_role_permissions](#saas_role_permissions) | 9 | Permissions granted to a role. Grants are limited to permissions the granting user holds. |
| [saas_user_roles](#saas_user_roles) | 15 | Role assignment with optional company/branch scope and validity window. |
| [saas_access_policies](#saas_access_policies) | 18 | Deny-style access restrictions evaluated after role permissions. |
| [saas_plans](#saas_plans) | 16 | Subscription plans. Prices, limits and features are versioned in child tables. |
| [saas_plan_prices](#saas_plan_prices) | 15 | Versioned prices. Subscriptions keep the price_id they were sold at, so price changes never alter contracts. |
| [saas_plan_limits](#saas_plan_limits) | 10 | Resource limits per plan version. NULL limit_value = unlimited/custom. |
| [saas_features](#saas_features) | 11 | Feature catalog. release_status prevents advertising unreleased modules. |
| [saas_plan_features](#saas_plan_features) | 10 | Plan Feature |
| [saas_subscriptions](#saas_subscriptions) | 19 | Tenant subscriptions. Exactly one current row per tenant (function-based unique index). |
| [saas_usage](#saas_usage) | 6 | Metered counters (transactions, storage). Record counts are measured live from the owning tables. |
| [saas_trial_history](#saas_trial_history) | 11 | Minimum trial eligibility history. Survives tenant deletion (tenant reference set to null). |
| [saas_addons](#saas_addons) | 13 | Purchasable add-ons (architecture only; not sold in Phase 01). |
| [saas_coupons](#saas_coupons) | 14 | Coupon architecture (disabled in Phase 01). No public discounts are shown. |
| [saas_payment_providers](#saas_payment_providers) | 10 | Payment provider integration status. LIVE is blocked by a check constraint until separately approved. |
| [saas_payments](#saas_payments) | 15 | Payment records from a provider. No raw card data is ever stored. |
| [saas_payment_events](#saas_payment_events) | 8 | Idempotent provider webhook events (signature verified before processing). |
| [saas_billing_invoices](#saas_billing_invoices) | 17 | Subscription invoices. Phase 01 issues none (live payments disabled). |
| [saas_email_templates](#saas_email_templates) | 18 | Platform-authored email templates. Only #PLACEHOLDER# substitution with escaping; no code execution. |
| [saas_email_queue](#saas_email_queue) | 23 | Outbound email queue. Sensitive bodies are AES-256 encrypted and purged after hand-off or expiry. |
| [saas_email_logs](#saas_email_logs) | 5 | Email lifecycle events (never message bodies). |
| [saas_notification_settings](#saas_notification_settings) | 15 | Which events notify whom, through which channel and template. |
| [saas_notifications](#saas_notifications) | 10 | In-app notification center items. |
| [saas_activity_log](#saas_activity_log) | 8 | Genuine authenticated user activity (used for inactivity policies). |
| [saas_audit_log](#saas_audit_log) | 11 | Row-level change audit written by generated triggers. Sensitive columns are never recorded. |
| [saas_security_events](#saas_security_events) | 9 | Security events (lockouts, replay attempts, privilege escalation attempts, abuse signals). |
| [saas_retention_policy](#saas_retention_policy) | 12 | Configurable lifecycle schedules (trial expiry, free inactivity). Day offsets are relative to the policy anchor. |
| [saas_policy_executions](#saas_policy_executions) | 6 | Idempotency record: each policy step runs at most once per tenant per lifecycle cycle. |
| [saas_deletion_queue](#saas_deletion_queue) | 17 | Protected deletion queue. Execution requires a dry-run, explicit approval and the destructive-jobs switch. |
| [saas_deletion_history](#saas_deletion_history) | 6 | Permanent record of completed deletions (counts only, no business data). |
| [saas_abuse_events](#saas_abuse_events) | 8 | Registration and trial abuse signals. Signals are reviewed, not used alone to block customers. |
| [saas_rate_limits](#saas_rate_limits) | 5 | Fixed-window rate limit counters keyed by HMAC of the subject (IP/email). |
| [saas_disposable_domains](#saas_disposable_domains) | 7 | Locally maintained disposable email domain list. |
| [cfg_countries](#cfg_countries) | 16 | ISO 3166-1 countries. |
| [cfg_subdivisions](#cfg_subdivisions) | 12 | ISO 3166-2 subdivisions plus tenant extensions. |
| [cfg_cities](#cfg_cities) | 14 | Cities (GeoNames-derived seed) plus tenant extensions. Subdivision is optional. |
| [cfg_regions](#cfg_regions) | 13 | Regions and zones: global (platform) or tenant/company specific. |
| [cfg_region_locations](#cfg_region_locations) | 12 | Locations associated with a region (country, state, city or branch). |
| [cfg_currencies](#cfg_currencies) | 11 | ISO 4217 currencies. |
| [cfg_company_currencies](#cfg_company_currencies) | 12 | Currencies enabled for a company. |
| [cfg_languages](#cfg_languages) | 12 | Languages (BCP 47). ui_available marks genuinely translated UIs. |
| [cfg_time_zones](#cfg_time_zones) | 10 | IANA time zone identifiers. |
| [cfg_units](#cfg_units) | 16 | Units of measurement with conversion to the category base unit (value_base = value * factor + offset). |
| [cfg_financial_years](#cfg_financial_years) | 13 | Financial years per company. Overlapping non-draft years are rejected. |
| [cfg_accounting_periods](#cfg_accounting_periods) | 16 | Accounting periods within a financial year. |
| [cfg_period_close_history](#cfg_period_close_history) | 8 | Period open/close history. |
| [cfg_tax_codes](#cfg_tax_codes) | 17 | Tax configuration (VAT, GST, Sales Tax, ...). No country's compliance is claimed. |
| [cfg_exchange_rates](#cfg_exchange_rates) | 15 | Exchange rates per company, effective-dated. |
| [cfg_banks](#cfg_banks) | 13 | Banks and financial institutions (tenant-maintained; platform rows optional). |
| [cfg_company_bank_accounts](#cfg_company_bank_accounts) | 21 | Company bank accounts. Account number and IBAN are encrypted; only masked values are displayed. |
| [cfg_document_types](#cfg_document_types) | 10 | Business document types available to workflow and numbering. |
| [cfg_approval_workflows](#cfg_approval_workflows) | 17 | Approval workflow definitions. |
| [cfg_approval_levels](#cfg_approval_levels) | 18 | Approval levels of a workflow. |
| [cfg_approval_limits](#cfg_approval_limits) | 17 | Amount ranges a role or user may approve, per document type and currency. |
| [cfg_approver_assignments](#cfg_approver_assignments) | 17 | Approvers (role or user) per workflow level. |
| [cfg_delegations](#cfg_delegations) | 15 | Approval delegation. Never grants more than the delegating user holds. |
| [cfg_fin_approval_rules](#cfg_fin_approval_rules) | 17 | Financial routing rules: amount thresholds to workflows. |
| [saas_approval_requests](#saas_approval_requests) | 18 | Runtime approval requests created by business modules (synthetic in Phase 01 tests). |
| [saas_approval_actions](#saas_approval_actions) | 15 | Approval history (approve / reject / return), including delegation. |
| [saas_modules](#saas_modules) | 13 | ERP modules and their release status. Unreleased modules cannot be enabled. |
| [cfg_module_settings](#cfg_module_settings) | 10 | Tenant module enablement and parameters; entitlement checked against plan and release status. |
| [cfg_document_sequences](#cfg_document_sequences) | 19 | Concurrency-safe document numbering (row lock). branch_key = branch_id or 0 for company-wide. |
| [cfg_regional_preferences](#cfg_regional_preferences) | 19 | Regional formatting preferences per company. |
| [cfg_document_templates](#cfg_document_templates) | 18 | Business document templates (quotation, order, invoice ...). Only safe #PLACEHOLDER# markup is rendered. |
| [cfg_integrations](#cfg_integrations) | 17 | Integration provider settings. Secrets are never stored here: credential_ref names an APEX Web Credential. |
| [cfg_api_clients](#cfg_api_clients) | 15 | API credential lifecycle. Only a masked key prefix and a keyed hash of the secret are stored. |
| [cfg_webhooks](#cfg_webhooks) | 15 | Outbound webhook endpoints. HTTPS only; private/loopback targets rejected; deliveries disabled until approved. |
| [cfg_webhook_deliveries](#cfg_webhook_deliveries) | 10 | Webhook delivery history. |
| [saas_scheduled_tasks](#saas_scheduled_tasks) | 18 | Scheduler job registry. Destructive tasks cannot be enabled without recorded owner approval. |
| [saas_task_runs](#saas_task_runs) | 7 | Execution history of scheduled tasks. |
| [saas_kb_articles](#saas_kb_articles) | 16 | Platform-authored help articles for implemented functionality. |
| [saas_tutorials](#saas_tutorials) | 13 | Tutorial video library. Entries stay UNAVAILABLE until genuine content exists. |
| [saas_support_requests](#saas_support_requests) | 17 | Customer support tickets, private to the tenant and platform support staff. |
| [saas_support_replies](#saas_support_replies) | 12 | Ticket conversation. Internal notes are visible to platform staff only. |
| [saas_attachments](#saas_attachments) | 16 | Tenant file attachments (counted against storage limits). Downloads are authorized server-side. |
| [cfg_ai_settings](#cfg_ai_settings) | 16 | AI provider preparation. Paid AI usage is blocked until the platform enables it. |
| [saas_onboarding](#saas_onboarding) | 11 | Onboarding wizard position. Completion percentage is computed from real configuration data. |

## saas_install_info

Installation marker and version history. Used by installation guards.

Primary key: `component_code`.

| Column | Declaration |
|---|---|
| `component_code` | `varchar2(60 char) not null` |
| `component_version` | `varchar2(30 char) not null` |
| `installed_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `installed_by` | `varchar2(128 char) default on null user not null` |
| `notes` | `varchar2(4000 char)` |

## saas_secrets

Server-side cryptographic keys generated at install time. Never exposed through views, pages or exports.

Primary key: `secret_code`.

| Column | Declaration |
|---|---|
| `secret_code` | `varchar2(60 char) not null` |
| `secret_value` | `raw(64) not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `rotated_at` | `timestamp` |

## saas_system_settings

Platform-wide configurable policy values (CAPTCHA, OTP, password, retention, email).

Primary key: `setting_code`.

| Column | Declaration |
|---|---|
| `setting_code` | `varchar2(80 char) not null` |
| `setting_value` | `varchar2(4000 char)` |
| `data_type` | `varchar2(20 char) default on null 'STRING' not null` |
| `category` | `varchar2(40 char) not null` |
| `description` | `varchar2(1000 char)` |
| `min_value` | `number` |
| `max_value` | `number` |
| `is_secret` | `varchar2(1 char) default on null 'N' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

## saas_messages

Centralized, translatable application and error messages (code + language).

Primary key: `message_id`.

| Column | Declaration |
|---|---|
| `message_id` | `number generated by default on null as identity (start with 1000) not null` |
| `message_code` | `varchar2(30 char) not null` |
| `language_code` | `varchar2(20 char) default on null 'en' not null` |
| `message_text` | `varchar2(1000 char) not null` |
| `severity` | `varchar2(10 char) default on null 'ERROR' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

## saas_page_registry

Central page ID registry. Drives page-level authorization: every protected page maps to a permission.

Primary key: `page_id`.

| Column | Declaration |
|---|---|
| `page_id` | `number(10) not null` |
| `page_name` | `varchar2(200 char) not null` |
| `page_area` | `varchar2(40 char) not null` |
| `module_code` | `varchar2(30 char) not null` |
| `screen_no` | `number(3)` |
| `permission_code` | `varchar2(80 char)` |
| `access_type` | `varchar2(20 char) not null` |
| `is_modal` | `varchar2(1 char) default on null 'N' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

## saas_page_ranges

Reserved, non-overlapping page ID ranges per ERP module/phase.

Primary key: `range_code`.

| Column | Declaration |
|---|---|
| `range_code` | `varchar2(30 char) not null` |
| `module_name` | `varchar2(100 char) not null` |
| `phase_no` | `number(3)` |
| `page_from` | `number(10) not null` |
| `page_to` | `number(10) not null` |
| `notes` | `varchar2(400 char)` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

## saas_error_log

Sanitized application errors. internal_detail is visible to platform administrators only.

Primary key: `error_id`.

| Column | Declaration |
|---|---|
| `error_id` | `number generated by default on null as identity (start with 1000) not null` |
| `reference_code` | `varchar2(20 char) not null` |
| `occurred_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `severity` | `varchar2(10 char) default on null 'ERROR' not null` |
| `tenant_id` | `number` |
| `user_id` | `number` |
| `app_id` | `number` |
| `page_id` | `number` |
| `component` | `varchar2(200 char)` |
| `error_code` | `varchar2(30 char)` |
| `public_message` | `varchar2(1000 char)` |
| `internal_detail` | `clob` |
| `resolved_by` | `varchar2(255 char)` |
| `resolved_at` | `timestamp` |
| `resolution_note` | `varchar2(1000 char)` |
| `status` | `varchar2(20 char) default on null 'OPEN' not null` |

## saas_tenants

Tenant = independent customer organization. Root of the TENANT -> COMPANY -> BRANCH hierarchy.

Primary key: `tenant_id`.

| Column | Declaration |
|---|---|
| `tenant_id` | `number generated by default on null as identity (start with 1000) not null` |
| `workspace_slug` | `varchar2(63 char) not null` |
| `org_name` | `varchar2(200 char) not null` |
| `logo_blob` | `blob` |
| `logo_mime` | `varchar2(100 char)` |
| `logo_filename` | `varchar2(255 char)` |
| `industry_code` | `varchar2(40 char)` |
| `org_size` | `varchar2(20 char)` |
| `website` | `varchar2(300 char)` |
| `contact_name` | `varchar2(200 char)` |
| `contact_email` | `varchar2(320 char)` |
| `contact_phone` | `varchar2(40 char)` |
| `country_code` | `char(2 char)` |
| `language_code` | `varchar2(20 char)` |
| `time_zone` | `varchar2(64 char)` |
| `currency_code` | `char(3 char)` |
| `date_format` | `varchar2(30 char) default 'YYYY-MM-DD'` |
| `number_format` | `varchar2(30 char) default '1,234.56'` |
| `address_line1` | `varchar2(200 char)` |
| `address_line2` | `varchar2(200 char)` |
| `city_name` | `varchar2(120 char)` |
| `state_name` | `varchar2(120 char)` |
| `postal_code` | `varchar2(20 char)` |
| `owner_user_id` | `number` |
| `provisioning_key` | `varchar2(64 char)` |
| `onboarding_completed_at` | `timestamp` |
| `last_activity_at` | `timestamp` |
| `suspended_at` | `timestamp` |
| `legal_hold` | `varchar2(1 char) default on null 'N' not null` |
| `legal_hold_reason` | `varchar2(400 char)` |
| `deleted_at` | `timestamp` |
| `status` | `varchar2(20 char) default on null 'PROVISIONING' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `TENANTS_COUNTRY_CODE_FK`: (country_code) → `cfg_countries` (country_code).
- `TENANTS_LANGUAGE_CODE_FK`: (language_code) → `cfg_languages` (language_code).
- `TENANTS_TIME_ZONE_FK`: (time_zone) → `cfg_time_zones` (tz_name).
- `TENANTS_CURRENCY_CODE_FK`: (currency_code) → `cfg_currencies` (currency_code).
- `TENANTS_OWNER_USER_ID_FK`: (owner_user_id) → `saas_users` (user_id).

## saas_tenant_settings

Tenant preferences. Allowed codes and types come from SAAS_SETTING_DEFINITIONS.

Primary key: `tenant_setting_id`.

| Column | Declaration |
|---|---|
| `tenant_setting_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `setting_code` | `varchar2(80 char) not null` |
| `setting_value` | `varchar2(4000 char)` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `TENANT_SETTINGS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `TENANT_SETTINGS_SETTING_CODE_FK`: (setting_code) → `saas_setting_definitions` (setting_code).

## saas_setting_definitions

Definitions of tenant-level settings: type, default and allowed values.

Primary key: `setting_code`.

| Column | Declaration |
|---|---|
| `setting_code` | `varchar2(80 char) not null` |
| `category` | `varchar2(40 char) not null` |
| `label` | `varchar2(200 char) not null` |
| `data_type` | `varchar2(20 char) not null` |
| `default_value` | `varchar2(4000 char)` |
| `allowed_values` | `varchar2(4000 char)` |
| `description` | `varchar2(1000 char)` |
| `display_order` | `number(5) default 100` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

## saas_companies

Legal entity belonging to a tenant.

Primary key: `company_id`.

| Column | Declaration |
|---|---|
| `company_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_code` | `varchar2(30 char) not null` |
| `legal_name` | `varchar2(200 char) not null` |
| `trading_name` | `varchar2(200 char)` |
| `company_type` | `varchar2(30 char)` |
| `registration_no` | `varchar2(60 char)` |
| `tax_registration_no` | `varchar2(60 char)` |
| `country_code` | `char(2 char) not null` |
| `address_line1` | `varchar2(200 char)` |
| `address_line2` | `varchar2(200 char)` |
| `city_name` | `varchar2(120 char)` |
| `state_name` | `varchar2(120 char)` |
| `postal_code` | `varchar2(20 char)` |
| `phone` | `varchar2(40 char)` |
| `email` | `varchar2(320 char)` |
| `website` | `varchar2(300 char)` |
| `logo_blob` | `blob` |
| `logo_mime` | `varchar2(100 char)` |
| `logo_filename` | `varchar2(255 char)` |
| `base_currency` | `char(3 char) not null` |
| `fy_start_month` | `number(2) default on null 1 not null` |
| `incorporation_date` | `date` |
| `time_zone` | `varchar2(64 char)` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `COMPANIES_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `COMPANIES_COUNTRY_CODE_FK`: (country_code) → `cfg_countries` (country_code).
- `COMPANIES_BASE_CURRENCY_FK`: (base_currency) → `cfg_currencies` (currency_code).
- `COMPANIES_TIME_ZONE_FK`: (time_zone) → `cfg_time_zones` (tz_name).

## saas_branches

Operating location of a company.

Primary key: `branch_id`.

| Column | Declaration |
|---|---|
| `branch_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_id` | `number not null` |
| `branch_code` | `varchar2(30 char) not null` |
| `branch_name` | `varchar2(200 char) not null` |
| `branch_type` | `varchar2(30 char) default 'OFFICE'` |
| `country_code` | `char(2 char) not null` |
| `address_line1` | `varchar2(200 char)` |
| `address_line2` | `varchar2(200 char)` |
| `city_name` | `varchar2(120 char)` |
| `state_name` | `varchar2(120 char)` |
| `postal_code` | `varchar2(20 char)` |
| `contact_person` | `varchar2(200 char)` |
| `email` | `varchar2(320 char)` |
| `phone` | `varchar2(40 char)` |
| `time_zone` | `varchar2(64 char)` |
| `region_id` | `number` |
| `is_head_office` | `varchar2(1 char) default on null 'N' not null` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `BRANCHES_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `BRANCHES_COMPANY_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `BRANCHES_COUNTRY_CODE_FK`: (country_code) → `cfg_countries` (country_code).
- `BRANCHES_TIME_ZONE_FK`: (time_zone) → `cfg_time_zones` (tz_name).
- `BRANCHES_REGION_ID_FK`: (region_id) → `cfg_regions` (region_id).

## saas_departments

Department hierarchy within a company; circular parents are rejected.

Primary key: `department_id`.

| Column | Declaration |
|---|---|
| `department_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_id` | `number not null` |
| `branch_id` | `number` |
| `department_code` | `varchar2(30 char) not null` |
| `department_name` | `varchar2(200 char) not null` |
| `parent_department_id` | `number` |
| `head_user_id` | `number` |
| `description` | `varchar2(1000 char)` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `DEPARTMENTS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `DEPARTMENTS_COMPANY_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `DEPARTMENTS_BRANCH_ID_FK`: (tenant_id, company_id, branch_id) → `saas_branches` (tenant_id, company_id, branch_id).
- `DEPARTMENTS_PARENT_DEPARTMENT_ID_FK`: (tenant_id, company_id, parent_department_id) → `saas_departments` (tenant_id, company_id, department_id).
- `DEPARTMENTS_HEAD_USER_ID_FK`: (tenant_id, head_user_id) → `saas_tenant_users` (tenant_id, user_id).

## saas_business_units

Reusable organizational reporting structure.

Primary key: `business_unit_id`.

| Column | Declaration |
|---|---|
| `business_unit_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_id` | `number not null` |
| `bu_code` | `varchar2(30 char) not null` |
| `bu_name` | `varchar2(200 char) not null` |
| `manager_user_id` | `number` |
| `parent_bu_id` | `number` |
| `description` | `varchar2(1000 char)` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `BUSINESS_UNITS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `BUSINESS_UNITS_COMPANY_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `BUSINESS_UNITS_MANAGER_USER_ID_FK`: (tenant_id, manager_user_id) → `saas_tenant_users` (tenant_id, user_id).
- `BUSINESS_UNITS_PARENT_BU_ID_FK`: (tenant_id, company_id, parent_bu_id) → `saas_business_units` (tenant_id, company_id, business_unit_id).

## saas_users

Global user accounts (one per verified email). Password hashes are never exposed by any view.

Primary key: `user_id`.

| Column | Declaration |
|---|---|
| `user_id` | `number generated by default on null as identity (start with 1000) not null` |
| `email` | `varchar2(320 char) not null` |
| `email_canonical` | `varchar2(320 char) not null` |
| `full_name` | `varchar2(200 char) not null` |
| `phone` | `varchar2(40 char)` |
| `password_hash` | `varchar2(400 char)` |
| `password_changed_at` | `timestamp` |
| `email_verified_at` | `timestamp` |
| `failed_login_count` | `number(5) default on null 0 not null` |
| `locked_until` | `timestamp` |
| `last_login_at` | `timestamp` |
| `language_code` | `varchar2(20 char) default 'en'` |
| `theme_pref` | `varchar2(10 char) default 'SYSTEM'` |
| `last_tenant_id` | `number` |
| `last_company_id` | `number` |
| `last_branch_id` | `number` |
| `mfa_enabled` | `varchar2(1 char) default on null 'N' not null` |
| `is_test_user` | `varchar2(1 char) default on null 'N' not null` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

## saas_tenant_users

Membership of a global user in a tenant.

Primary key: `membership_id`.

| Column | Declaration |
|---|---|
| `membership_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `user_id` | `number not null` |
| `is_owner` | `varchar2(1 char) default on null 'N' not null` |
| `joined_at` | `timestamp` |
| `last_activity_at` | `timestamp` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `TENANT_USERS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `TENANT_USERS_USER_ID_FK`: (user_id) → `saas_users` (user_id).

## saas_user_companies

Companies a member may work in.

Primary key: `user_company_id`.

| Column | Declaration |
|---|---|
| `user_company_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `user_id` | `number not null` |
| `company_id` | `number not null` |
| `is_default` | `varchar2(1 char) default on null 'N' not null` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `USER_COMPANIES_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `USER_COMPANIES_USER_ID_FK`: (tenant_id, user_id) → `saas_tenant_users` (tenant_id, user_id).
- `USER_COMPANIES_COMPANY_ID_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).

## saas_user_branches

Branches a member may work in (must belong to an authorized company).

Primary key: `user_branch_id`.

| Column | Declaration |
|---|---|
| `user_branch_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `user_id` | `number not null` |
| `company_id` | `number not null` |
| `branch_id` | `number not null` |
| `is_default` | `varchar2(1 char) default on null 'N' not null` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `USER_BRANCHES_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `USER_BRANCHES_USER_ID_FK`: (tenant_id, user_id) → `saas_tenant_users` (tenant_id, user_id).
- `USER_BRANCHES_COMPANY_ID_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `USER_BRANCHES_BRANCH_ID_FK`: (tenant_id, company_id, branch_id) → `saas_branches` (tenant_id, company_id, branch_id).

## saas_user_invitations

User invitations. Only a keyed hash of the invitation token is stored.

Primary key: `invitation_id`.

| Column | Declaration |
|---|---|
| `invitation_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `email` | `varchar2(320 char) not null` |
| `full_name` | `varchar2(200 char)` |
| `role_id` | `number not null` |
| `company_ids` | `varchar2(1000 char)` |
| `branch_ids` | `varchar2(1000 char)` |
| `token_hash` | `raw(32)` |
| `expires_at` | `timestamp not null` |
| `invited_by_user_id` | `number` |
| `accepted_user_id` | `number` |
| `accepted_at` | `timestamp` |
| `send_count` | `number(3) default on null 0 not null` |
| `last_sent_at` | `timestamp` |
| `status` | `varchar2(20 char) default on null 'PENDING' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `USER_INVITATIONS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `USER_INVITATIONS_ROLE_ID_FK`: (tenant_id, role_id) → `saas_roles` (tenant_id, role_id).
- `USER_INVITATIONS_INVITED_BY_USER_ID_FK`: (tenant_id, invited_by_user_id) → `saas_tenant_users` (tenant_id, user_id).
- `USER_INVITATIONS_ACCEPTED_USER_ID_FK`: (tenant_id, accepted_user_id) → `saas_tenant_users` (tenant_id, user_id).

## saas_user_sessions

Server-side workspace context per APEX session. The only trusted source of tenant/company/branch.

Primary key: `session_row_id`.

| Column | Declaration |
|---|---|
| `session_row_id` | `number generated by default on null as identity (start with 1000) not null` |
| `apex_session_id` | `number not null` |
| `app_id` | `number` |
| `user_id` | `number not null` |
| `tenant_id` | `number` |
| `company_id` | `number` |
| `branch_id` | `number` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `last_seen_at` | `timestamp` |
| `revoked_at` | `timestamp` |
| `revoke_reason` | `varchar2(200 char)` |
| `ip_hash` | `raw(32)` |
| `user_agent` | `varchar2(400 char)` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |

Foreign keys:

- `USER_SESSIONS_USER_ID_FK`: (user_id) → `saas_users` (user_id).
- `USER_SESSIONS_TENANT_ID_FK`: (tenant_id) → `saas_tenants` (tenant_id) on delete set null.

## saas_pending_registrations

Registration wizard state. No workspace is created before email verification.

Primary key: `pending_id`.

| Column | Declaration |
|---|---|
| `pending_id` | `number generated by default on null as identity (start with 1000) not null` |
| `apex_session_id` | `number not null` |
| `email` | `varchar2(320 char)` |
| `email_canonical` | `varchar2(320 char)` |
| `full_name` | `varchar2(200 char)` |
| `password_hash` | `varchar2(400 char)` |
| `org_name` | `varchar2(200 char)` |
| `company_name` | `varchar2(200 char)` |
| `country_code` | `char(2 char)` |
| `industry_code` | `varchar2(40 char)` |
| `business_size` | `varchar2(20 char)` |
| `language_code` | `varchar2(20 char)` |
| `mobile` | `varchar2(40 char)` |
| `terms_accepted_at` | `timestamp` |
| `privacy_accepted_at` | `timestamp` |
| `terms_version` | `varchar2(20 char)` |
| `existing_account` | `varchar2(1 char) default on null 'N' not null` |
| `current_step` | `number(2) default on null 1 not null` |
| `expires_at` | `timestamp not null` |
| `verified_at` | `timestamp` |
| `provisioning_key` | `varchar2(64 char)` |
| `provisioned_tenant_id` | `number` |
| `provisioned_user_id` | `number` |
| `ip_hash` | `raw(32)` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `status` | `varchar2(20 char) default on null 'DRAFT' not null` |

## saas_captcha_challenges

Server-side CAPTCHA challenges. Only an HMAC of the answer is stored; the rendered image is purged after use.

Primary key: `challenge_id`.

| Column | Declaration |
|---|---|
| `challenge_id` | `raw(16) not null` |
| `purpose` | `varchar2(30 char) not null` |
| `mode_code` | `varchar2(12 char) default on null 'IMAGE' not null` |
| `apex_session_id` | `number not null` |
| `answer_hash` | `raw(32) not null` |
| `image_blob` | `blob` |
| `prompt_text` | `varchar2(400 char)` |
| `attempts` | `number(3) default on null 0 not null` |
| `max_attempts` | `number(3) not null` |
| `issued_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `expires_at` | `timestamp not null` |
| `passed_at` | `timestamp` |
| `consumed_at` | `timestamp` |
| `ip_hash` | `raw(32)` |
| `status` | `varchar2(20 char) default on null 'ISSUED' not null` |

## saas_otp_challenges

Email OTP challenges. Only a keyed HMAC of the code is stored.

Primary key: `otp_id`.

| Column | Declaration |
|---|---|
| `otp_id` | `number generated by default on null as identity (start with 1000) not null` |
| `purpose` | `varchar2(30 char) not null` |
| `subject_ref` | `number not null` |
| `apex_session_id` | `number not null` |
| `email_hash` | `raw(32) not null` |
| `code_hash` | `raw(32) not null` |
| `attempts` | `number(3) default on null 0 not null` |
| `max_attempts` | `number(3) not null` |
| `issued_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `expires_at` | `timestamp not null` |
| `verified_at` | `timestamp` |
| `consumed_at` | `timestamp` |
| `email_id` | `number` |
| `status` | `varchar2(20 char) default on null 'ISSUED' not null` |

## saas_password_reset

Password reset flow. Unknown emails create a decoy row (user_id null) so responses are identical.

Primary key: `reset_id`.

| Column | Declaration |
|---|---|
| `reset_id` | `number generated by default on null as identity (start with 1000) not null` |
| `user_id` | `number` |
| `email_hash` | `raw(32) not null` |
| `apex_session_id` | `number not null` |
| `requested_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `authorized_at` | `timestamp` |
| `auth_expires_at` | `timestamp` |
| `completed_at` | `timestamp` |
| `ip_hash` | `raw(32)` |
| `status` | `varchar2(20 char) default on null 'OTP_PENDING' not null` |

Foreign keys:

- `PASSWORD_RESET_USER_ID_FK`: (user_id) → `saas_users` (user_id) on delete cascade.

## saas_login_history

Authentication events. IP addresses are stored hashed plus a privacy-masked display form.

Primary key: `login_id`.

| Column | Declaration |
|---|---|
| `login_id` | `number generated by default on null as identity (start with 1000) not null` |
| `user_id` | `number` |
| `tenant_id` | `number` |
| `email_hash` | `raw(32)` |
| `event_type` | `varchar2(20 char) not null` |
| `failure_reason` | `varchar2(60 char)` |
| `occurred_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `ip_hash` | `raw(32)` |
| `ip_masked` | `varchar2(60 char)` |
| `user_agent` | `varchar2(400 char)` |
| `apex_session_id` | `number` |

## saas_platform_admins

Platform operators. Independent of tenant administration.

Primary key: `admin_id`.

| Column | Declaration |
|---|---|
| `admin_id` | `number generated by default on null as identity (start with 1000) not null` |
| `user_id` | `number not null` |
| `admin_role` | `varchar2(20 char) not null` |
| `mfa_required` | `varchar2(1 char) default on null 'Y' not null` |
| `granted_by` | `varchar2(255 char)` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `PLATFORM_ADMINS_USER_ID_FK`: (user_id) → `saas_users` (user_id).

## saas_admin_init_tokens

One-time platform administrator initialization tokens (hash only).

Primary key: `token_id`.

| Column | Declaration |
|---|---|
| `token_id` | `number generated by default on null as identity (start with 1000) not null` |
| `email` | `varchar2(320 char) not null` |
| `token_hash` | `raw(32) not null` |
| `issued_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `expires_at` | `timestamp not null` |
| `used_at` | `timestamp` |
| `status` | `varchar2(20 char) default on null 'ISSUED' not null` |

## saas_support_access

Explicit, scoped, time-limited and audited platform support access to a tenant.

Primary key: `grant_id`.

| Column | Declaration |
|---|---|
| `grant_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `admin_user_id` | `number not null` |
| `reason` | `varchar2(1000 char) not null` |
| `access_scope` | `varchar2(20 char) default on null 'READ_ONLY' not null` |
| `ticket_id` | `number` |
| `approved_by` | `varchar2(255 char)` |
| `expires_at` | `timestamp not null` |
| `revoked_at` | `timestamp` |
| `status` | `varchar2(20 char) default on null 'REQUESTED' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `SUPPORT_ACCESS_TENANT_ID_FK`: (tenant_id) → `saas_tenants` (tenant_id) on delete cascade.
- `SUPPORT_ACCESS_ADMIN_USER_ID_FK`: (admin_user_id) → `saas_users` (user_id).
- `SUPPORT_ACCESS_TICKET_ID_FK`: (ticket_id) → `saas_support_requests` (ticket_id).

## saas_permissions

Permission catalog: resource x action.

Primary key: `permission_code`.

| Column | Declaration |
|---|---|
| `permission_code` | `varchar2(80 char) not null` |
| `resource_code` | `varchar2(60 char) not null` |
| `action_code` | `varchar2(20 char) not null` |
| `resource_name` | `varchar2(200 char) not null` |
| `area_code` | `varchar2(40 char) not null` |
| `is_platform` | `varchar2(1 char) default on null 'N' not null` |
| `is_sensitive` | `varchar2(1 char) default on null 'N' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

## saas_roles

Roles. tenant_id null rows are platform role templates copied into each tenant at provisioning.

Primary key: `role_id`.

| Column | Declaration |
|---|---|
| `role_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number` |
| `role_code` | `varchar2(40 char) not null` |
| `role_name` | `varchar2(200 char) not null` |
| `scope_level` | `varchar2(10 char) default on null 'TENANT' not null` |
| `description` | `varchar2(1000 char)` |
| `is_system` | `varchar2(1 char) default on null 'N' not null` |
| `is_owner_role` | `varchar2(1 char) default on null 'N' not null` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `ROLES_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).

## saas_role_permissions

Permissions granted to a role. Grants are limited to permissions the granting user holds.

Primary key: `role_permission_id`.

| Column | Declaration |
|---|---|
| `role_permission_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number` |
| `role_id` | `number not null` |
| `permission_code` | `varchar2(80 char) not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `ROLE_PERMISSIONS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `ROLE_PERMISSIONS_ROLE_ID_FK`: (role_id) → `saas_roles` (role_id) on delete cascade.
- `ROLE_PERMISSIONS_PERMISSION_CODE_FK`: (permission_code) → `saas_permissions` (permission_code).

## saas_user_roles

Role assignment with optional company/branch scope and validity window.

Primary key: `user_role_id`.

| Column | Declaration |
|---|---|
| `user_role_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `user_id` | `number not null` |
| `role_id` | `number not null` |
| `company_id` | `number` |
| `branch_id` | `number` |
| `valid_from` | `date` |
| `valid_to` | `date` |
| `granted_by` | `varchar2(255 char)` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `USER_ROLES_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `USER_ROLES_USER_ID_FK`: (tenant_id, user_id) → `saas_tenant_users` (tenant_id, user_id).
- `USER_ROLES_ROLE_ID_FK`: (tenant_id, role_id) → `saas_roles` (tenant_id, role_id).
- `USER_ROLES_COMPANY_ID_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `USER_ROLES_BRANCH_ID_FK`: (tenant_id, company_id, branch_id) → `saas_branches` (tenant_id, company_id, branch_id).

## saas_access_policies

Deny-style access restrictions evaluated after role permissions.

Primary key: `policy_id`.

| Column | Declaration |
|---|---|
| `policy_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `policy_code` | `varchar2(40 char) not null` |
| `policy_name` | `varchar2(200 char) not null` |
| `policy_type` | `varchar2(20 char) not null` |
| `target_type` | `varchar2(10 char) not null` |
| `target_user_id` | `number` |
| `target_role_id` | `number` |
| `resource_code` | `varchar2(60 char)` |
| `valid_from` | `date` |
| `valid_to` | `date` |
| `description` | `varchar2(1000 char)` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `ACCESS_POLICIES_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `ACCESS_POLICIES_TARGET_USER_ID_FK`: (tenant_id, target_user_id) → `saas_tenant_users` (tenant_id, user_id).
- `ACCESS_POLICIES_TARGET_ROLE_ID_FK`: (tenant_id, target_role_id) → `saas_roles` (tenant_id, role_id).

## saas_plans

Subscription plans. Prices, limits and features are versioned in child tables.

Primary key: `plan_id`.

| Column | Declaration |
|---|---|
| `plan_id` | `number generated by default on null as identity (start with 1000) not null` |
| `plan_code` | `varchar2(30 char) not null` |
| `plan_name` | `varchar2(100 char) not null` |
| `plan_type` | `varchar2(10 char) not null` |
| `tagline` | `varchar2(300 char)` |
| `description` | `varchar2(2000 char)` |
| `display_order` | `number(5) default on null 100 not null` |
| `is_public` | `varchar2(1 char) default on null 'Y' not null` |
| `highlight_label` | `varchar2(40 char)` |
| `trial_days` | `number(4)` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

## saas_plan_prices

Versioned prices. Subscriptions keep the price_id they were sold at, so price changes never alter contracts.

Primary key: `price_id`.

| Column | Declaration |
|---|---|
| `price_id` | `number generated by default on null as identity (start with 1000) not null` |
| `plan_id` | `number not null` |
| `version_no` | `number(5) default on null 1 not null` |
| `billing_period` | `varchar2(10 char) not null` |
| `currency_code` | `char(3 char) default on null 'USD' not null` |
| `amount` | `number(12,2)` |
| `is_custom` | `varchar2(1 char) default on null 'N' not null` |
| `effective_from` | `date not null` |
| `effective_to` | `date` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `PLAN_PRICES_PLAN_ID_FK`: (plan_id) → `saas_plans` (plan_id).
- `PLAN_PRICES_CURRENCY_CODE_FK`: (currency_code) → `cfg_currencies` (currency_code).

## saas_plan_limits

Resource limits per plan version. NULL limit_value = unlimited/custom.

Primary key: `plan_limit_id`.

| Column | Declaration |
|---|---|
| `plan_limit_id` | `number generated by default on null as identity (start with 1000) not null` |
| `plan_id` | `number not null` |
| `version_no` | `number(5) default on null 1 not null` |
| `limit_code` | `varchar2(30 char) not null` |
| `limit_value` | `number(14)` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `PLAN_LIMITS_PLAN_ID_FK`: (plan_id) → `saas_plans` (plan_id).

## saas_features

Feature catalog. release_status prevents advertising unreleased modules.

Primary key: `feature_code`.

| Column | Declaration |
|---|---|
| `feature_code` | `varchar2(40 char) not null` |
| `feature_name` | `varchar2(200 char) not null` |
| `module_code` | `varchar2(30 char)` |
| `release_status` | `varchar2(12 char) default on null 'RELEASED' not null` |
| `description` | `varchar2(1000 char)` |
| `display_order` | `number(5) default on null 100 not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `FEATURES_MODULE_CODE_FK`: (module_code) → `saas_modules` (module_code).

## saas_plan_features

Plan Feature

Primary key: `plan_feature_id`.

| Column | Declaration |
|---|---|
| `plan_feature_id` | `number generated by default on null as identity (start with 1000) not null` |
| `plan_id` | `number not null` |
| `feature_code` | `varchar2(40 char) not null` |
| `included` | `varchar2(1 char) default on null 'Y' not null` |
| `note` | `varchar2(200 char)` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `PLAN_FEATURES_PLAN_ID_FK`: (plan_id) → `saas_plans` (plan_id).
- `PLAN_FEATURES_FEATURE_CODE_FK`: (feature_code) → `saas_features` (feature_code).

## saas_subscriptions

Tenant subscriptions. Exactly one current row per tenant (function-based unique index).

Primary key: `subscription_id`.

| Column | Declaration |
|---|---|
| `subscription_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `plan_id` | `number not null` |
| `price_id` | `number` |
| `limits_version` | `number(5) default on null 1 not null` |
| `billing_period` | `varchar2(10 char) default on null 'NONE' not null` |
| `start_date` | `date not null` |
| `end_date` | `date` |
| `grace_end_date` | `date` |
| `is_current` | `varchar2(1 char) default on null 'Y' not null` |
| `auto_renew` | `varchar2(1 char) default on null 'N' not null` |
| `cancelled_at` | `timestamp` |
| `source` | `varchar2(20 char) default 'SIGNUP'` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `SUBSCRIPTIONS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `SUBSCRIPTIONS_PLAN_ID_FK`: (plan_id) → `saas_plans` (plan_id).
- `SUBSCRIPTIONS_PRICE_ID_FK`: (price_id) → `saas_plan_prices` (price_id).

## saas_usage

Metered counters (transactions, storage). Record counts are measured live from the owning tables.

Primary key: `usage_id`.

| Column | Declaration |
|---|---|
| `usage_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `metric_code` | `varchar2(30 char) not null` |
| `period_key` | `varchar2(10 char) not null` |
| `used_value` | `number(18) default on null 0 not null` |
| `updated_at` | `timestamp` |

Foreign keys:

- `USAGE_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).

## saas_trial_history

Minimum trial eligibility history. Survives tenant deletion (tenant reference set to null).

Primary key: `trial_id`.

| Column | Declaration |
|---|---|
| `trial_id` | `number generated by default on null as identity (start with 1000) not null` |
| `user_id` | `number` |
| `email_key` | `raw(32) not null` |
| `tenant_id` | `number` |
| `activated_at` | `timestamp not null` |
| `expires_at` | `timestamp not null` |
| `converted_at` | `timestamp` |
| `converted_plan_code` | `varchar2(30 char)` |
| `data_deleted_at` | `timestamp` |
| `abuse_flags` | `varchar2(400 char)` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |

Foreign keys:

- `TRIAL_HISTORY_USER_ID_FK`: (user_id) → `saas_users` (user_id) on delete set null.
- `TRIAL_HISTORY_TENANT_ID_FK`: (tenant_id) → `saas_tenants` (tenant_id) on delete set null.

## saas_addons

Purchasable add-ons (architecture only; not sold in Phase 01).

Primary key: `addon_id`.

| Column | Declaration |
|---|---|
| `addon_id` | `number generated by default on null as identity (start with 1000) not null` |
| `addon_code` | `varchar2(30 char) not null` |
| `addon_name` | `varchar2(200 char) not null` |
| `limit_code` | `varchar2(30 char)` |
| `limit_increment` | `number(14)` |
| `monthly_price` | `number(12,2)` |
| `currency_code` | `char(3 char) default 'USD'` |
| `status` | `varchar2(20 char) default on null 'DRAFT' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `ADDONS_CURRENCY_CODE_FK`: (currency_code) → `cfg_currencies` (currency_code).

## saas_coupons

Coupon architecture (disabled in Phase 01). No public discounts are shown.

Primary key: `coupon_id`.

| Column | Declaration |
|---|---|
| `coupon_id` | `number generated by default on null as identity (start with 1000) not null` |
| `coupon_code` | `varchar2(40 char) not null` |
| `description` | `varchar2(400 char)` |
| `percent_off` | `number(5,2)` |
| `valid_from` | `date` |
| `valid_to` | `date` |
| `max_redemptions` | `number(9)` |
| `redemptions` | `number(9) default on null 0 not null` |
| `status` | `varchar2(20 char) default on null 'DRAFT' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

## saas_payment_providers

Payment provider integration status. LIVE is blocked by a check constraint until separately approved.

Primary key: `provider_code`.

| Column | Declaration |
|---|---|
| `provider_code` | `varchar2(30 char) not null` |
| `provider_name` | `varchar2(100 char) not null` |
| `credential_ref` | `varchar2(200 char)` |
| `notes` | `varchar2(1000 char)` |
| `status` | `varchar2(20 char) default on null 'NOT_CONFIGURED' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

## saas_payments

Payment records from a provider. No raw card data is ever stored.

Primary key: `payment_id`.

| Column | Declaration |
|---|---|
| `payment_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `invoice_id` | `number` |
| `provider_code` | `varchar2(30 char)` |
| `provider_ref` | `varchar2(200 char)` |
| `amount` | `number(12,2) not null` |
| `currency_code` | `char(3 char) not null` |
| `paid_at` | `timestamp` |
| `method_summary` | `varchar2(60 char)` |
| `status` | `varchar2(20 char) default on null 'PENDING' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `PAYMENTS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `PAYMENTS_INVOICE_ID_FK`: (tenant_id, invoice_id) → `saas_billing_invoices` (tenant_id, invoice_id).
- `PAYMENTS_PROVIDER_CODE_FK`: (provider_code) → `saas_payment_providers` (provider_code).

## saas_payment_events

Idempotent provider webhook events (signature verified before processing).

Primary key: `event_id`.

| Column | Declaration |
|---|---|
| `event_id` | `number generated by default on null as identity (start with 1000) not null` |
| `provider_code` | `varchar2(30 char) not null` |
| `provider_event_id` | `varchar2(200 char) not null` |
| `event_type` | `varchar2(100 char)` |
| `tenant_id` | `number` |
| `received_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `payload_digest` | `raw(32)` |
| `status` | `varchar2(20 char) default on null 'RECEIVED' not null` |

## saas_billing_invoices

Subscription invoices. Phase 01 issues none (live payments disabled).

Primary key: `invoice_id`.

| Column | Declaration |
|---|---|
| `invoice_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `invoice_no` | `varchar2(40 char) not null` |
| `subscription_id` | `number` |
| `period_start` | `date` |
| `period_end` | `date` |
| `amount` | `number(12,2) not null` |
| `currency_code` | `char(3 char) not null` |
| `issued_at` | `timestamp` |
| `pdf_blob` | `blob` |
| `pdf_mime` | `varchar2(60 char)` |
| `status` | `varchar2(20 char) default on null 'DRAFT' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `BILLING_INVOICES_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `BILLING_INVOICES_SUBSCRIPTION_ID_FK`: (tenant_id, subscription_id) → `saas_subscriptions` (tenant_id, subscription_id).

## saas_email_templates

Platform-authored email templates. Only #PLACEHOLDER# substitution with escaping; no code execution.

Primary key: `template_id`.

| Column | Declaration |
|---|---|
| `template_id` | `number generated by default on null as identity (start with 1000) not null` |
| `template_code` | `varchar2(40 char) not null` |
| `language_code` | `varchar2(20 char) default on null 'en' not null` |
| `version_no` | `number(5) default on null 1 not null` |
| `template_name` | `varchar2(200 char) not null` |
| `category` | `varchar2(30 char) not null` |
| `subject` | `varchar2(300 char) not null` |
| `heading` | `varchar2(300 char)` |
| `body_html` | `clob not null` |
| `body_text` | `clob not null` |
| `cta_label` | `varchar2(100 char)` |
| `is_sensitive` | `varchar2(1 char) default on null 'N' not null` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `EMAIL_TEMPLATES_LANGUAGE_CODE_FK`: (language_code) → `cfg_languages` (language_code).

## saas_email_queue

Outbound email queue. Sensitive bodies are AES-256 encrypted and purged after hand-off or expiry.

Primary key: `email_id`.

| Column | Declaration |
|---|---|
| `email_id` | `number generated by default on null as identity (start with 1000) not null` |
| `idempotency_key` | `varchar2(100 char) not null` |
| `template_code` | `varchar2(40 char) not null` |
| `language_code` | `varchar2(20 char) default on null 'en' not null` |
| `tenant_id` | `number` |
| `user_id` | `number` |
| `to_address` | `varchar2(320 char) not null` |
| `subject` | `varchar2(300 char) not null` |
| `body_html_enc` | `blob` |
| `body_text_enc` | `blob` |
| `contains_secret` | `varchar2(1 char) default on null 'N' not null` |
| `priority` | `number(2) default on null 5 not null` |
| `attempts` | `number(3) default on null 0 not null` |
| `max_attempts` | `number(3) default on null 5 not null` |
| `next_attempt_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `expires_at` | `timestamp` |
| `provider_code` | `varchar2(30 char)` |
| `provider_ref` | `varchar2(100 char)` |
| `last_error` | `varchar2(1000 char)` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `handed_off_at` | `timestamp` |
| `purged_at` | `timestamp` |
| `status` | `varchar2(20 char) default on null 'QUEUED' not null` |

## saas_email_logs

Email lifecycle events (never message bodies).

Primary key: `log_id`.

| Column | Declaration |
|---|---|
| `log_id` | `number generated by default on null as identity (start with 1000) not null` |
| `email_id` | `number not null` |
| `event_type` | `varchar2(30 char) not null` |
| `detail` | `varchar2(1000 char)` |
| `logged_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |

Foreign keys:

- `EMAIL_LOGS_EMAIL_ID_FK`: (email_id) → `saas_email_queue` (email_id) on delete cascade.

## saas_notification_settings

Which events notify whom, through which channel and template.

Primary key: `notif_setting_id`.

| Column | Declaration |
|---|---|
| `notif_setting_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `event_code` | `varchar2(40 char) not null` |
| `recipient_type` | `varchar2(20 char) not null` |
| `recipient_role_id` | `number` |
| `recipient_user_id` | `number` |
| `channel_code` | `varchar2(10 char) not null` |
| `template_code` | `varchar2(40 char)` |
| `frequency` | `varchar2(20 char) default on null 'IMMEDIATE' not null` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `NOTIFICATION_SETTINGS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `NOTIFICATION_SETTINGS_RECIPIENT_ROLE_ID_FK`: (tenant_id, recipient_role_id) → `saas_roles` (tenant_id, role_id).
- `NOTIFICATION_SETTINGS_RECIPIENT_USER_ID_FK`: (tenant_id, recipient_user_id) → `saas_tenant_users` (tenant_id, user_id).

## saas_notifications

In-app notification center items.

Primary key: `notification_id`.

| Column | Declaration |
|---|---|
| `notification_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number` |
| `user_id` | `number not null` |
| `category` | `varchar2(30 char) not null` |
| `severity` | `varchar2(10 char) default on null 'INFO' not null` |
| `title` | `varchar2(200 char) not null` |
| `body` | `varchar2(1000 char)` |
| `link_page` | `number` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `read_at` | `timestamp` |

Foreign keys:

- `NOTIFICATIONS_TENANT_ID_FK`: (tenant_id) → `saas_tenants` (tenant_id) on delete cascade.
- `NOTIFICATIONS_USER_ID_FK`: (user_id) → `saas_users` (user_id) on delete cascade.

## saas_activity_log

Genuine authenticated user activity (used for inactivity policies).

Primary key: `activity_id`.

| Column | Declaration |
|---|---|
| `activity_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number` |
| `company_id` | `number` |
| `user_id` | `number` |
| `activity_type` | `varchar2(30 char) not null` |
| `page_id` | `number` |
| `description` | `varchar2(1000 char)` |
| `occurred_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |

## saas_audit_log

Row-level change audit written by generated triggers. Sensitive columns are never recorded.

Primary key: `audit_id`.

| Column | Declaration |
|---|---|
| `audit_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number` |
| `company_id` | `number` |
| `branch_id` | `number` |
| `entity_name` | `varchar2(128 char) not null` |
| `entity_id` | `varchar2(100 char) not null` |
| `operation` | `varchar2(1 char) not null` |
| `changed_fields` | `clob` |
| `performed_by` | `varchar2(255 char) not null` |
| `performed_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `apex_session_id` | `number` |

## saas_security_events

Security events (lockouts, replay attempts, privilege escalation attempts, abuse signals).

Primary key: `event_id`.

| Column | Declaration |
|---|---|
| `event_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number` |
| `user_id` | `number` |
| `event_type` | `varchar2(40 char) not null` |
| `severity` | `varchar2(10 char) default on null 'INFO' not null` |
| `detail` | `varchar2(2000 char)` |
| `ip_hash` | `raw(32)` |
| `occurred_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `status` | `varchar2(20 char) default on null 'OPEN' not null` |

## saas_retention_policy

Configurable lifecycle schedules (trial expiry, free inactivity). Day offsets are relative to the policy anchor.

Primary key: `policy_step_id`.

| Column | Declaration |
|---|---|
| `policy_step_id` | `number generated by default on null as identity (start with 1000) not null` |
| `policy_code` | `varchar2(30 char) not null` |
| `day_offset` | `number(5) not null` |
| `action_code` | `varchar2(30 char) not null` |
| `template_code` | `varchar2(40 char)` |
| `description` | `varchar2(400 char)` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

## saas_policy_executions

Idempotency record: each policy step runs at most once per tenant per lifecycle cycle.

Primary key: `execution_id`.

| Column | Declaration |
|---|---|
| `execution_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `policy_step_id` | `number not null` |
| `cycle_key` | `varchar2(40 char) not null` |
| `executed_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `result` | `varchar2(400 char)` |

Foreign keys:

- `POLICY_EXECUTIONS_TENANT_ID_FK`: (tenant_id) → `saas_tenants` (tenant_id) on delete cascade.
- `POLICY_EXECUTIONS_POLICY_STEP_ID_FK`: (policy_step_id) → `saas_retention_policy` (policy_step_id).

## saas_deletion_queue

Protected deletion queue. Execution requires a dry-run, explicit approval and the destructive-jobs switch.

Primary key: `deletion_id`.

| Column | Declaration |
|---|---|
| `deletion_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number` |
| `tenant_ref` | `varchar2(100 char) not null` |
| `reason_code` | `varchar2(30 char) not null` |
| `eligible_at` | `timestamp not null` |
| `dry_run_report` | `clob` |
| `dry_run_at` | `timestamp` |
| `approved_by` | `varchar2(255 char)` |
| `approved_at` | `timestamp` |
| `executed_at` | `timestamp` |
| `blocked_reason` | `varchar2(400 char)` |
| `status` | `varchar2(20 char) default on null 'PENDING_REVIEW' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `DELETION_QUEUE_TENANT_ID_FK`: (tenant_id) → `saas_tenants` (tenant_id) on delete set null.

## saas_deletion_history

Permanent record of completed deletions (counts only, no business data).

Primary key: `history_id`.

| Column | Declaration |
|---|---|
| `history_id` | `number generated by default on null as identity (start with 1000) not null` |
| `deletion_id` | `number` |
| `tenant_ref` | `varchar2(100 char) not null` |
| `deleted_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `rows_deleted` | `clob` |
| `performed_by` | `varchar2(255 char) not null` |

## saas_abuse_events

Registration and trial abuse signals. Signals are reviewed, not used alone to block customers.

Primary key: `abuse_id`.

| Column | Declaration |
|---|---|
| `abuse_id` | `number generated by default on null as identity (start with 1000) not null` |
| `event_type` | `varchar2(30 char) not null` |
| `subject_hash` | `raw(32)` |
| `ip_hash` | `raw(32)` |
| `score` | `number(5) default on null 1 not null` |
| `detail` | `varchar2(1000 char)` |
| `occurred_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `status` | `varchar2(20 char) default on null 'NEW' not null` |

## saas_rate_limits

Fixed-window rate limit counters keyed by HMAC of the subject (IP/email).

Primary key: `rate_id`.

| Column | Declaration |
|---|---|
| `rate_id` | `number generated by default on null as identity (start with 1000) not null` |
| `scope_code` | `varchar2(30 char) not null` |
| `bucket_key` | `raw(32) not null` |
| `window_start` | `timestamp not null` |
| `hit_count` | `number(9) default on null 0 not null` |

## saas_disposable_domains

Locally maintained disposable email domain list.

Primary key: `domain_name`.

| Column | Declaration |
|---|---|
| `domain_name` | `varchar2(253 char) not null` |
| `source` | `varchar2(200 char)` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

## cfg_countries

ISO 3166-1 countries.

Primary key: `country_code`.

| Column | Declaration |
|---|---|
| `country_code` | `char(2 char) not null` |
| `iso3_code` | `char(3 char) not null` |
| `numeric_code` | `char(3 char)` |
| `country_name` | `varchar2(200 char) not null` |
| `official_name` | `varchar2(300 char)` |
| `dialing_code` | `varchar2(10 char)` |
| `default_currency` | `char(3 char)` |
| `requires_subdivision` | `varchar2(1 char) default on null 'N' not null` |
| `postal_code_regex` | `varchar2(200 char)` |
| `measurement_system` | `varchar2(10 char) default 'METRIC'` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `COUNTRIES_DEFAULT_CURRENCY_FK`: (default_currency) → `cfg_currencies` (currency_code).

## cfg_subdivisions

ISO 3166-2 subdivisions plus tenant extensions.

Primary key: `subdivision_id`.

| Column | Declaration |
|---|---|
| `subdivision_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number` |
| `country_code` | `char(2 char) not null` |
| `subdivision_code` | `varchar2(10 char) not null` |
| `subdivision_name` | `varchar2(200 char) not null` |
| `subdivision_type` | `varchar2(60 char)` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `SUBDIVISIONS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `SUBDIVISIONS_COUNTRY_CODE_FK`: (country_code) → `cfg_countries` (country_code).

## cfg_cities

Cities (GeoNames-derived seed) plus tenant extensions. Subdivision is optional.

Primary key: `city_id`.

| Column | Declaration |
|---|---|
| `city_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number` |
| `country_code` | `char(2 char) not null` |
| `subdivision_id` | `number` |
| `city_name` | `varchar2(200 char) not null` |
| `latitude` | `number(9,6)` |
| `longitude` | `number(9,6)` |
| `geonames_id` | `number` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `CITIES_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `CITIES_COUNTRY_CODE_FK`: (country_code) → `cfg_countries` (country_code).
- `CITIES_SUBDIVISION_ID_FK`: (subdivision_id) → `cfg_subdivisions` (subdivision_id).

## cfg_regions

Regions and zones: global (platform) or tenant/company specific.

Primary key: `region_id`.

| Column | Declaration |
|---|---|
| `region_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number` |
| `company_id` | `number` |
| `region_code` | `varchar2(30 char) not null` |
| `region_name` | `varchar2(200 char) not null` |
| `parent_region_id` | `number` |
| `description` | `varchar2(1000 char)` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `REGIONS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `REGIONS_PARENT_REGION_ID_FK`: (parent_region_id) → `cfg_regions` (region_id).

## cfg_region_locations

Locations associated with a region (country, state, city or branch).

Primary key: `region_location_id`.

| Column | Declaration |
|---|---|
| `region_location_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number` |
| `region_id` | `number not null` |
| `country_code` | `char(2 char)` |
| `subdivision_id` | `number` |
| `city_id` | `number` |
| `branch_id` | `number` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `REGION_LOCATIONS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `REGION_LOCATIONS_REGION_ID_FK`: (region_id) → `cfg_regions` (region_id) on delete cascade.
- `REGION_LOCATIONS_COUNTRY_CODE_FK`: (country_code) → `cfg_countries` (country_code).
- `REGION_LOCATIONS_SUBDIVISION_ID_FK`: (subdivision_id) → `cfg_subdivisions` (subdivision_id).
- `REGION_LOCATIONS_CITY_ID_FK`: (city_id) → `cfg_cities` (city_id).

## cfg_currencies

ISO 4217 currencies.

Primary key: `currency_code`.

| Column | Declaration |
|---|---|
| `currency_code` | `char(3 char) not null` |
| `numeric_code` | `char(3 char)` |
| `currency_name` | `varchar2(200 char) not null` |
| `symbol` | `varchar2(10 char)` |
| `minor_units` | `number(1) default on null 2 not null` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

## cfg_company_currencies

Currencies enabled for a company.

Primary key: `company_currency_id`.

| Column | Declaration |
|---|---|
| `company_currency_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_id` | `number not null` |
| `currency_code` | `char(3 char) not null` |
| `is_base` | `varchar2(1 char) default on null 'N' not null` |
| `display_decimals` | `number(1)` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `COMPANY_CURRENCIES_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `COMPANY_CURRENCIES_COMPANY_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `COMPANY_CURRENCIES_CURRENCY_CODE_FK`: (currency_code) → `cfg_currencies` (currency_code).

## cfg_languages

Languages (BCP 47). ui_available marks genuinely translated UIs.

Primary key: `language_code`.

| Column | Declaration |
|---|---|
| `language_code` | `varchar2(20 char) not null` |
| `locale_code` | `varchar2(20 char) not null` |
| `language_name` | `varchar2(100 char) not null` |
| `native_name` | `varchar2(100 char) not null` |
| `text_direction` | `varchar2(3 char) default on null 'LTR' not null` |
| `ui_available` | `varchar2(1 char) default on null 'N' not null` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

## cfg_time_zones

IANA time zone identifiers.

Primary key: `tz_name`.

| Column | Declaration |
|---|---|
| `tz_name` | `varchar2(64 char) not null` |
| `country_code` | `char(2 char)` |
| `utc_offset` | `varchar2(10 char)` |
| `is_primary` | `varchar2(1 char) default on null 'N' not null` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `TIME_ZONES_COUNTRY_CODE_FK`: (country_code) → `cfg_countries` (country_code).

## cfg_units

Units of measurement with conversion to the category base unit (value_base = value * factor + offset).

Primary key: `unit_id`.

| Column | Declaration |
|---|---|
| `unit_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number` |
| `unit_code` | `varchar2(20 char) not null` |
| `unit_name` | `varchar2(100 char) not null` |
| `category` | `varchar2(20 char) not null` |
| `symbol` | `varchar2(20 char)` |
| `unit_system` | `varchar2(10 char) default 'METRIC'` |
| `base_unit_code` | `varchar2(20 char) not null` |
| `conversion_factor` | `number default on null 1 not null` |
| `conversion_offset` | `number default on null 0 not null` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `UNITS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).

## cfg_financial_years

Financial years per company. Overlapping non-draft years are rejected.

Primary key: `fy_id`.

| Column | Declaration |
|---|---|
| `fy_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_id` | `number not null` |
| `fy_code` | `varchar2(20 char) not null` |
| `fy_name` | `varchar2(100 char) not null` |
| `start_date` | `date not null` |
| `end_date` | `date not null` |
| `status` | `varchar2(20 char) default on null 'DRAFT' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `FINANCIAL_YEARS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `FINANCIAL_YEARS_COMPANY_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).

## cfg_accounting_periods

Accounting periods within a financial year.

Primary key: `period_id`.

| Column | Declaration |
|---|---|
| `period_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_id` | `number not null` |
| `fy_id` | `number not null` |
| `period_no` | `number(2) not null` |
| `period_name` | `varchar2(60 char) not null` |
| `start_date` | `date not null` |
| `end_date` | `date not null` |
| `closed_at` | `timestamp` |
| `closed_by` | `varchar2(255 char)` |
| `status` | `varchar2(20 char) default on null 'OPEN' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `ACCOUNTING_PERIODS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `ACCOUNTING_PERIODS_COMPANY_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `ACCOUNTING_PERIODS_FY_ID_FK`: (tenant_id, company_id, fy_id) → `cfg_financial_years` (tenant_id, company_id, fy_id).

## cfg_period_close_history

Period open/close history.

Primary key: `history_id`.

| Column | Declaration |
|---|---|
| `history_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_id` | `number not null` |
| `period_id` | `number not null` |
| `from_status` | `varchar2(10 char)` |
| `to_status` | `varchar2(10 char) not null` |
| `changed_by` | `varchar2(255 char) not null` |
| `changed_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |

Foreign keys:

- `PERIOD_CLOSE_HISTORY_PERIOD_ID_FK`: (period_id) → `cfg_accounting_periods` (period_id) on delete cascade.

## cfg_tax_codes

Tax configuration (VAT, GST, Sales Tax, ...). No country's compliance is claimed.

Primary key: `tax_id`.

| Column | Declaration |
|---|---|
| `tax_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_id` | `number not null` |
| `country_code` | `char(2 char) not null` |
| `tax_code` | `varchar2(30 char) not null` |
| `tax_name` | `varchar2(200 char) not null` |
| `tax_type` | `varchar2(20 char) not null` |
| `tax_rate` | `number(7,4) not null` |
| `effective_from` | `date not null` |
| `effective_to` | `date` |
| `registration_id` | `varchar2(60 char)` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `TAX_CODES_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `TAX_CODES_COMPANY_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `TAX_CODES_COUNTRY_CODE_FK`: (country_code) → `cfg_countries` (country_code).

## cfg_exchange_rates

Exchange rates per company, effective-dated.

Primary key: `rate_id`.

| Column | Declaration |
|---|---|
| `rate_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_id` | `number not null` |
| `from_currency` | `char(3 char) not null` |
| `to_currency` | `char(3 char) not null` |
| `effective_date` | `date not null` |
| `exchange_rate` | `number(24,10) not null` |
| `rate_type` | `varchar2(12 char) default on null 'SPOT' not null` |
| `rate_source` | `varchar2(100 char)` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `EXCHANGE_RATES_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `EXCHANGE_RATES_COMPANY_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `EXCHANGE_RATES_FROM_CURRENCY_FK`: (from_currency) → `cfg_currencies` (currency_code).
- `EXCHANGE_RATES_TO_CURRENCY_FK`: (to_currency) → `cfg_currencies` (currency_code).

## cfg_banks

Banks and financial institutions (tenant-maintained; platform rows optional).

Primary key: `bank_id`.

| Column | Declaration |
|---|---|
| `bank_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number` |
| `bank_code` | `varchar2(30 char) not null` |
| `bank_name` | `varchar2(200 char) not null` |
| `country_code` | `char(2 char) not null` |
| `swift_bic` | `varchar2(11 char)` |
| `website` | `varchar2(300 char)` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `BANKS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `BANKS_COUNTRY_CODE_FK`: (country_code) → `cfg_countries` (country_code).

## cfg_company_bank_accounts

Company bank accounts. Account number and IBAN are encrypted; only masked values are displayed.

Primary key: `bank_account_id`.

| Column | Declaration |
|---|---|
| `bank_account_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_id` | `number not null` |
| `account_code` | `varchar2(30 char) not null` |
| `bank_id` | `number not null` |
| `bank_branch_name` | `varchar2(200 char)` |
| `bank_branch_address` | `varchar2(400 char)` |
| `account_holder` | `varchar2(200 char) not null` |
| `account_number_enc` | `raw(256)` |
| `account_number_masked` | `varchar2(40 char)` |
| `iban_enc` | `raw(256)` |
| `iban_masked` | `varchar2(40 char)` |
| `currency_code` | `char(3 char) not null` |
| `account_type` | `varchar2(20 char)` |
| `is_primary` | `varchar2(1 char) default on null 'N' not null` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `COMPANY_BANK_ACCOUNTS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `COMPANY_BANK_ACCOUNTS_COMPANY_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `COMPANY_BANK_ACCOUNTS_BANK_ID_FK`: (bank_id) → `cfg_banks` (bank_id).
- `COMPANY_BANK_ACCOUNTS_CURRENCY_CODE_FK`: (currency_code) → `cfg_currencies` (currency_code).

## cfg_document_types

Business document types available to workflow and numbering.

Primary key: `document_type`.

| Column | Declaration |
|---|---|
| `document_type` | `varchar2(30 char) not null` |
| `type_name` | `varchar2(100 char) not null` |
| `module_code` | `varchar2(30 char) not null` |
| `is_financial` | `varchar2(1 char) default on null 'N' not null` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `DOCUMENT_TYPES_MODULE_CODE_FK`: (module_code) → `saas_modules` (module_code).

## cfg_approval_workflows

Approval workflow definitions.

Primary key: `workflow_id`.

| Column | Declaration |
|---|---|
| `workflow_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_id` | `number not null` |
| `workflow_code` | `varchar2(30 char) not null` |
| `workflow_name` | `varchar2(200 char) not null` |
| `document_type` | `varchar2(30 char) not null` |
| `branch_id` | `number` |
| `routing_mode` | `varchar2(12 char) default on null 'SEQUENTIAL' not null` |
| `allow_self_approval` | `varchar2(1 char) default on null 'N' not null` |
| `effective_from` | `date not null` |
| `effective_to` | `date` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `APPROVAL_WORKFLOWS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `APPROVAL_WORKFLOWS_COMPANY_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `APPROVAL_WORKFLOWS_DOCUMENT_TYPE_FK`: (document_type) → `cfg_document_types` (document_type).
- `APPROVAL_WORKFLOWS_BRANCH_ID_FK`: (tenant_id, company_id, branch_id) → `saas_branches` (tenant_id, company_id, branch_id).

## cfg_approval_levels

Approval levels of a workflow.

Primary key: `level_id`.

| Column | Declaration |
|---|---|
| `level_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_id` | `number not null` |
| `workflow_id` | `number not null` |
| `level_no` | `number(2) not null` |
| `level_name` | `varchar2(100 char) not null` |
| `approval_type` | `varchar2(12 char) default on null 'ANY_ONE' not null` |
| `required_approvers` | `number(3) default on null 1 not null` |
| `min_amount` | `number(18,2)` |
| `max_amount` | `number(18,2)` |
| `escalation_hours` | `number(5)` |
| `escalate_to_role_id` | `number` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `APPROVAL_LEVELS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `APPROVAL_LEVELS_COMPANY_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `APPROVAL_LEVELS_WORKFLOW_ID_FK`: (tenant_id, company_id, workflow_id) → `cfg_approval_workflows` (tenant_id, company_id, workflow_id) on delete cascade.
- `APPROVAL_LEVELS_ESCALATE_TO_ROLE_ID_FK`: (tenant_id, escalate_to_role_id) → `saas_roles` (tenant_id, role_id).

## cfg_approval_limits

Amount ranges a role or user may approve, per document type and currency.

Primary key: `limit_id`.

| Column | Declaration |
|---|---|
| `limit_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_id` | `number not null` |
| `role_id` | `number` |
| `user_id` | `number` |
| `document_type` | `varchar2(30 char) not null` |
| `currency_code` | `char(3 char) not null` |
| `min_amount` | `number(18,2) default on null 0 not null` |
| `max_amount` | `number(18,2)` |
| `effective_from` | `date not null` |
| `effective_to` | `date` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `APPROVAL_LIMITS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `APPROVAL_LIMITS_COMPANY_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `APPROVAL_LIMITS_ROLE_ID_FK`: (tenant_id, role_id) → `saas_roles` (tenant_id, role_id).
- `APPROVAL_LIMITS_USER_ID_FK`: (tenant_id, user_id) → `saas_tenant_users` (tenant_id, user_id).
- `APPROVAL_LIMITS_DOCUMENT_TYPE_FK`: (document_type) → `cfg_document_types` (document_type).
- `APPROVAL_LIMITS_CURRENCY_CODE_FK`: (currency_code) → `cfg_currencies` (currency_code).

## cfg_approver_assignments

Approvers (role or user) per workflow level.

Primary key: `assignment_id`.

| Column | Declaration |
|---|---|
| `assignment_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_id` | `number not null` |
| `workflow_id` | `number not null` |
| `level_id` | `number not null` |
| `approver_type` | `varchar2(10 char) not null` |
| `role_id` | `number` |
| `user_id` | `number` |
| `branch_id` | `number` |
| `valid_from` | `date` |
| `valid_to` | `date` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `APPROVER_ASSIGNMENTS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `APPROVER_ASSIGNMENTS_COMPANY_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `APPROVER_ASSIGNMENTS_WORKFLOW_ID_FK`: (tenant_id, company_id, workflow_id) → `cfg_approval_workflows` (tenant_id, company_id, workflow_id) on delete cascade.
- `APPROVER_ASSIGNMENTS_LEVEL_ID_FK`: (tenant_id, company_id, level_id) → `cfg_approval_levels` (tenant_id, company_id, level_id) on delete cascade.
- `APPROVER_ASSIGNMENTS_ROLE_ID_FK`: (tenant_id, role_id) → `saas_roles` (tenant_id, role_id).
- `APPROVER_ASSIGNMENTS_USER_ID_FK`: (tenant_id, user_id) → `saas_tenant_users` (tenant_id, user_id).
- `APPROVER_ASSIGNMENTS_BRANCH_ID_FK`: (tenant_id, company_id, branch_id) → `saas_branches` (tenant_id, company_id, branch_id).

## cfg_delegations

Approval delegation. Never grants more than the delegating user holds.

Primary key: `delegation_id`.

| Column | Declaration |
|---|---|
| `delegation_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_id` | `number not null` |
| `from_user_id` | `number not null` |
| `to_user_id` | `number not null` |
| `document_type` | `varchar2(30 char)` |
| `start_date` | `date not null` |
| `end_date` | `date not null` |
| `reason` | `varchar2(400 char) not null` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `DELEGATIONS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `DELEGATIONS_COMPANY_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `DELEGATIONS_FROM_USER_ID_FK`: (tenant_id, from_user_id) → `saas_tenant_users` (tenant_id, user_id).
- `DELEGATIONS_TO_USER_ID_FK`: (tenant_id, to_user_id) → `saas_tenant_users` (tenant_id, user_id).
- `DELEGATIONS_DOCUMENT_TYPE_FK`: (document_type) → `cfg_document_types` (document_type).

## cfg_fin_approval_rules

Financial routing rules: amount thresholds to workflows.

Primary key: `rule_id`.

| Column | Declaration |
|---|---|
| `rule_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_id` | `number not null` |
| `rule_code` | `varchar2(30 char) not null` |
| `document_type` | `varchar2(30 char) not null` |
| `financial_scope` | `varchar2(20 char) not null` |
| `currency_code` | `char(3 char) not null` |
| `threshold_amount` | `number(18,2) not null` |
| `workflow_id` | `number not null` |
| `require_dual_control` | `varchar2(1 char) default on null 'N' not null` |
| `description` | `varchar2(1000 char)` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `FIN_APPROVAL_RULES_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `FIN_APPROVAL_RULES_COMPANY_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `FIN_APPROVAL_RULES_DOCUMENT_TYPE_FK`: (document_type) → `cfg_document_types` (document_type).
- `FIN_APPROVAL_RULES_CURRENCY_CODE_FK`: (currency_code) → `cfg_currencies` (currency_code).
- `FIN_APPROVAL_RULES_WORKFLOW_ID_FK`: (tenant_id, company_id, workflow_id) → `cfg_approval_workflows` (tenant_id, company_id, workflow_id).

## saas_approval_requests

Runtime approval requests created by business modules (synthetic in Phase 01 tests).

Primary key: `request_id`.

| Column | Declaration |
|---|---|
| `request_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_id` | `number not null` |
| `branch_id` | `number` |
| `document_type` | `varchar2(30 char) not null` |
| `document_ref` | `varchar2(100 char) not null` |
| `amount` | `number(18,2)` |
| `currency_code` | `char(3 char)` |
| `requested_by` | `number not null` |
| `workflow_id` | `number not null` |
| `current_level_no` | `number(2)` |
| `completed_at` | `timestamp` |
| `status` | `varchar2(20 char) default on null 'PENDING' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `APPROVAL_REQUESTS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `APPROVAL_REQUESTS_COMPANY_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `APPROVAL_REQUESTS_BRANCH_ID_FK`: (tenant_id, company_id, branch_id) → `saas_branches` (tenant_id, company_id, branch_id).
- `APPROVAL_REQUESTS_DOCUMENT_TYPE_FK`: (document_type) → `cfg_document_types` (document_type).
- `APPROVAL_REQUESTS_CURRENCY_CODE_FK`: (currency_code) → `cfg_currencies` (currency_code).
- `APPROVAL_REQUESTS_REQUESTED_BY_FK`: (tenant_id, requested_by) → `saas_tenant_users` (tenant_id, user_id).
- `APPROVAL_REQUESTS_WORKFLOW_ID_FK`: (tenant_id, company_id, workflow_id) → `cfg_approval_workflows` (tenant_id, company_id, workflow_id).

## saas_approval_actions

Approval history (approve / reject / return), including delegation.

Primary key: `action_id`.

| Column | Declaration |
|---|---|
| `action_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_id` | `number not null` |
| `request_id` | `number not null` |
| `level_no` | `number(2) not null` |
| `approver_user_id` | `number not null` |
| `on_behalf_of_user_id` | `number` |
| `action_code` | `varchar2(10 char) not null` |
| `comments` | `varchar2(2000 char)` |
| `acted_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `APPROVAL_ACTIONS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `APPROVAL_ACTIONS_COMPANY_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `APPROVAL_ACTIONS_REQUEST_ID_FK`: (tenant_id, company_id, request_id) → `saas_approval_requests` (tenant_id, company_id, request_id) on delete cascade.
- `APPROVAL_ACTIONS_APPROVER_USER_ID_FK`: (tenant_id, approver_user_id) → `saas_tenant_users` (tenant_id, user_id).
- `APPROVAL_ACTIONS_ON_BEHALF_OF_USER_ID_FK`: (tenant_id, on_behalf_of_user_id) → `saas_tenant_users` (tenant_id, user_id).

## saas_modules

ERP modules and their release status. Unreleased modules cannot be enabled.

Primary key: `module_code`.

| Column | Declaration |
|---|---|
| `module_code` | `varchar2(30 char) not null` |
| `module_name` | `varchar2(100 char) not null` |
| `phase_no` | `number(3)` |
| `release_status` | `varchar2(12 char) not null` |
| `required_feature` | `varchar2(40 char)` |
| `description` | `varchar2(1000 char)` |
| `icon_class` | `varchar2(60 char)` |
| `display_order` | `number(5) default on null 100 not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

## cfg_module_settings

Tenant module enablement and parameters; entitlement checked against plan and release status.

Primary key: `module_setting_id`.

| Column | Declaration |
|---|---|
| `module_setting_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `module_code` | `varchar2(30 char) not null` |
| `is_enabled` | `varchar2(1 char) default on null 'N' not null` |
| `parameters` | `varchar2(4000 char)` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `MODULE_SETTINGS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `MODULE_SETTINGS_MODULE_CODE_FK`: (module_code) → `saas_modules` (module_code).

## cfg_document_sequences

Concurrency-safe document numbering (row lock). branch_key = branch_id or 0 for company-wide.

Primary key: `sequence_id`.

| Column | Declaration |
|---|---|
| `sequence_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_id` | `number not null` |
| `branch_id` | `number` |
| `branch_key` | `number` |
| `document_type` | `varchar2(30 char) not null` |
| `prefix` | `varchar2(20 char)` |
| `suffix` | `varchar2(20 char)` |
| `format_mask` | `varchar2(100 char) default on null '{PREFIX}{YYYY}-{NUM}{SUFFIX}' not null` |
| `padding` | `number(2) default on null 6 not null` |
| `reset_rule` | `varchar2(20 char) default on null 'FISCAL_YEAR' not null` |
| `current_value` | `number(18) default on null 0 not null` |
| `current_period_key` | `varchar2(20 char)` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `DOCUMENT_SEQUENCES_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `DOCUMENT_SEQUENCES_COMPANY_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `DOCUMENT_SEQUENCES_BRANCH_ID_FK`: (tenant_id, company_id, branch_id) → `saas_branches` (tenant_id, company_id, branch_id).
- `DOCUMENT_SEQUENCES_DOCUMENT_TYPE_FK`: (document_type) → `cfg_document_types` (document_type).

## cfg_regional_preferences

Regional formatting preferences per company.

Primary key: `pref_id`.

| Column | Declaration |
|---|---|
| `pref_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_id` | `number not null` |
| `pref_scope` | `varchar2(10 char) default on null 'COMPANY' not null` |
| `language_code` | `varchar2(20 char) not null` |
| `locale_code` | `varchar2(20 char) not null` |
| `time_zone` | `varchar2(64 char) not null` |
| `date_format` | `varchar2(30 char) default on null 'YYYY-MM-DD' not null` |
| `time_format` | `varchar2(30 char) default on null 'HH24:MI' not null` |
| `number_format` | `varchar2(30 char) default on null '1,234.56' not null` |
| `decimal_places` | `number(1) default on null 2 not null` |
| `measurement_system` | `varchar2(10 char) default on null 'METRIC' not null` |
| `week_start_day` | `varchar2(3 char) default on null 'MON' not null` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `REGIONAL_PREFERENCES_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `REGIONAL_PREFERENCES_COMPANY_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `REGIONAL_PREFERENCES_LANGUAGE_CODE_FK`: (language_code) → `cfg_languages` (language_code).
- `REGIONAL_PREFERENCES_TIME_ZONE_FK`: (time_zone) → `cfg_time_zones` (tz_name).

## cfg_document_templates

Business document templates (quotation, order, invoice ...). Only safe #PLACEHOLDER# markup is rendered.

Primary key: `doc_template_id`.

| Column | Declaration |
|---|---|
| `doc_template_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `company_id` | `number not null` |
| `template_code` | `varchar2(30 char) not null` |
| `template_type` | `varchar2(30 char) not null` |
| `template_name` | `varchar2(200 char) not null` |
| `language_code` | `varchar2(20 char) default on null 'en' not null` |
| `version_no` | `number(5) default on null 1 not null` |
| `use_company_branding` | `varchar2(1 char) default on null 'Y' not null` |
| `header_text` | `varchar2(1000 char)` |
| `body_template` | `clob` |
| `footer_text` | `varchar2(1000 char)` |
| `status` | `varchar2(20 char) default on null 'DRAFT' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `DOCUMENT_TEMPLATES_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `DOCUMENT_TEMPLATES_COMPANY_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `DOCUMENT_TEMPLATES_TEMPLATE_TYPE_FK`: (template_type) → `cfg_document_types` (document_type).
- `DOCUMENT_TEMPLATES_LANGUAGE_CODE_FK`: (language_code) → `cfg_languages` (language_code).

## cfg_integrations

Integration provider settings. Secrets are never stored here: credential_ref names an APEX Web Credential.

Primary key: `integration_id`.

| Column | Declaration |
|---|---|
| `integration_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `provider_code` | `varchar2(30 char) not null` |
| `integration_type` | `varchar2(20 char) not null` |
| `environment` | `varchar2(12 char) default on null 'SANDBOX' not null` |
| `enabled_features` | `varchar2(1000 char)` |
| `config_status` | `varchar2(20 char) default on null 'NOT_CONFIGURED' not null` |
| `credential_ref` | `varchar2(200 char)` |
| `settings_json` | `varchar2(4000 char)` |
| `last_verified_at` | `timestamp` |
| `last_error` | `varchar2(1000 char)` |
| `status` | `varchar2(20 char) default on null 'DISABLED' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `INTEGRATIONS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).

## cfg_api_clients

API credential lifecycle. Only a masked key prefix and a keyed hash of the secret are stored.

Primary key: `api_client_id`.

| Column | Declaration |
|---|---|
| `api_client_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `client_name` | `varchar2(200 char) not null` |
| `client_key_prefix` | `varchar2(20 char)` |
| `secret_hash` | `raw(32)` |
| `scopes` | `varchar2(1000 char) not null` |
| `expires_at` | `date` |
| `last_used_at` | `timestamp` |
| `revoked_at` | `timestamp` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `API_CLIENTS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).

## cfg_webhooks

Outbound webhook endpoints. HTTPS only; private/loopback targets rejected; deliveries disabled until approved.

Primary key: `webhook_id`.

| Column | Declaration |
|---|---|
| `webhook_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `webhook_name` | `varchar2(100 char) not null` |
| `endpoint_url` | `varchar2(1000 char) not null` |
| `event_codes` | `varchar2(2000 char) not null` |
| `signing_secret_enc` | `raw(256)` |
| `signing_key_hint` | `varchar2(20 char)` |
| `max_retries` | `number(2) default on null 5 not null` |
| `backoff_seconds` | `number(6) default on null 60 not null` |
| `status` | `varchar2(20 char) default on null 'DISABLED' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `WEBHOOKS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).

## cfg_webhook_deliveries

Webhook delivery history.

Primary key: `delivery_id`.

| Column | Declaration |
|---|---|
| `delivery_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `webhook_id` | `number not null` |
| `event_code` | `varchar2(60 char) not null` |
| `attempts` | `number(3) default on null 0 not null` |
| `response_code` | `number(4)` |
| `last_error` | `varchar2(1000 char)` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `delivered_at` | `timestamp` |
| `status` | `varchar2(20 char) default on null 'PENDING' not null` |

Foreign keys:

- `WEBHOOK_DELIVERIES_WEBHOOK_ID_FK`: (webhook_id) → `cfg_webhooks` (webhook_id) on delete cascade.

## saas_scheduled_tasks

Scheduler job registry. Destructive tasks cannot be enabled without recorded owner approval.

Primary key: `task_code`.

| Column | Declaration |
|---|---|
| `task_code` | `varchar2(40 char) not null` |
| `task_name` | `varchar2(200 char) not null` |
| `job_name` | `varchar2(128 char) not null` |
| `program_call` | `varchar2(400 char) not null` |
| `repeat_interval` | `varchar2(400 char) not null` |
| `is_destructive` | `varchar2(1 char) default on null 'N' not null` |
| `approved_by` | `varchar2(255 char)` |
| `approved_at` | `timestamp` |
| `last_run_at` | `timestamp` |
| `last_status` | `varchar2(20 char)` |
| `next_run_at` | `timestamp` |
| `failure_count` | `number(6) default on null 0 not null` |
| `status` | `varchar2(20 char) default on null 'DISABLED' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

## saas_task_runs

Execution history of scheduled tasks.

Primary key: `run_id`.

| Column | Declaration |
|---|---|
| `run_id` | `number generated by default on null as identity (start with 1000) not null` |
| `task_code` | `varchar2(40 char) not null` |
| `started_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `finished_at` | `timestamp` |
| `rows_processed` | `number(12)` |
| `message` | `varchar2(2000 char)` |
| `status` | `varchar2(20 char) default on null 'RUNNING' not null` |

Foreign keys:

- `TASK_RUNS_TASK_CODE_FK`: (task_code) → `saas_scheduled_tasks` (task_code) on delete cascade.

## saas_kb_articles

Platform-authored help articles for implemented functionality.

Primary key: `article_id`.

| Column | Declaration |
|---|---|
| `article_id` | `number generated by default on null as identity (start with 1000) not null` |
| `slug` | `varchar2(100 char) not null` |
| `language_code` | `varchar2(20 char) default on null 'en' not null` |
| `title` | `varchar2(200 char) not null` |
| `category` | `varchar2(40 char) not null` |
| `summary` | `varchar2(500 char)` |
| `body_html` | `clob not null` |
| `keywords` | `varchar2(500 char)` |
| `related_page_id` | `number(10)` |
| `display_order` | `number(5) default on null 100 not null` |
| `status` | `varchar2(20 char) default on null 'DRAFT' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `KB_ARTICLES_LANGUAGE_CODE_FK`: (language_code) → `cfg_languages` (language_code).

## saas_tutorials

Tutorial video library. Entries stay UNAVAILABLE until genuine content exists.

Primary key: `tutorial_id`.

| Column | Declaration |
|---|---|
| `tutorial_id` | `number generated by default on null as identity (start with 1000) not null` |
| `title` | `varchar2(200 char) not null` |
| `description` | `varchar2(1000 char)` |
| `category` | `varchar2(40 char) not null` |
| `video_url` | `varchar2(1000 char)` |
| `duration_minutes` | `number(4)` |
| `display_order` | `number(5) default on null 100 not null` |
| `status` | `varchar2(20 char) default on null 'UNAVAILABLE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

## saas_support_requests

Customer support tickets, private to the tenant and platform support staff.

Primary key: `ticket_id`.

| Column | Declaration |
|---|---|
| `ticket_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `ticket_no` | `varchar2(30 char) not null` |
| `company_id` | `number` |
| `requester_user_id` | `number not null` |
| `category` | `varchar2(30 char) not null` |
| `subject` | `varchar2(200 char) not null` |
| `description` | `clob not null` |
| `priority` | `varchar2(10 char) default on null 'NORMAL' not null` |
| `resolution` | `varchar2(4000 char)` |
| `resolved_at` | `timestamp` |
| `status` | `varchar2(20 char) default on null 'OPEN' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `SUPPORT_REQUESTS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `SUPPORT_REQUESTS_COMPANY_ID_FK`: (tenant_id, company_id) → `saas_companies` (tenant_id, company_id).
- `SUPPORT_REQUESTS_REQUESTER_USER_ID_FK`: (tenant_id, requester_user_id) → `saas_tenant_users` (tenant_id, user_id).

## saas_support_replies

Ticket conversation. Internal notes are visible to platform staff only.

Primary key: `reply_id`.

| Column | Declaration |
|---|---|
| `reply_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `ticket_id` | `number not null` |
| `author_user_id` | `number not null` |
| `is_staff` | `varchar2(1 char) default on null 'N' not null` |
| `is_internal` | `varchar2(1 char) default on null 'N' not null` |
| `body` | `varchar2(4000 char) not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `SUPPORT_REPLIES_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `SUPPORT_REPLIES_TICKET_ID_FK`: (tenant_id, ticket_id) → `saas_support_requests` (tenant_id, ticket_id) on delete cascade.
- `SUPPORT_REPLIES_AUTHOR_USER_ID_FK`: (tenant_id, author_user_id) → `saas_tenant_users` (tenant_id, user_id).

## saas_attachments

Tenant file attachments (counted against storage limits). Downloads are authorized server-side.

Primary key: `attachment_id`.

| Column | Declaration |
|---|---|
| `attachment_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `entity_name` | `varchar2(60 char) not null` |
| `entity_id` | `number not null` |
| `file_name` | `varchar2(255 char) not null` |
| `mime_type` | `varchar2(100 char) not null` |
| `file_size` | `number(14) not null` |
| `content` | `blob not null` |
| `sha256` | `raw(32)` |
| `uploaded_by` | `number` |
| `status` | `varchar2(20 char) default on null 'ACTIVE' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `ATTACHMENTS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `ATTACHMENTS_UPLOADED_BY_FK`: (tenant_id, uploaded_by) → `saas_tenant_users` (tenant_id, user_id).

## cfg_ai_settings

AI provider preparation. Paid AI usage is blocked until the platform enables it.

Primary key: `ai_setting_id`.

| Column | Declaration |
|---|---|
| `ai_setting_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `provider_code` | `varchar2(30 char) not null` |
| `model_name` | `varchar2(100 char)` |
| `credential_ref` | `varchar2(200 char)` |
| `permission_scope` | `varchar2(20 char) default on null 'ADMINS_ONLY' not null` |
| `allowed_role_id` | `number` |
| `monthly_request_limit` | `number(9)` |
| `monthly_cost_limit_usd` | `number(10,2)` |
| `data_sharing_consent` | `varchar2(1 char) default on null 'N' not null` |
| `status` | `varchar2(20 char) default on null 'DISABLED' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `AI_SETTINGS_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
- `AI_SETTINGS_ALLOWED_ROLE_ID_FK`: (tenant_id, allowed_role_id) → `saas_roles` (tenant_id, role_id).

## saas_onboarding

Onboarding wizard position. Completion percentage is computed from real configuration data.

Primary key: `onboarding_id`.

| Column | Declaration |
|---|---|
| `onboarding_id` | `number generated by default on null as identity (start with 1000) not null` |
| `tenant_id` | `number not null` |
| `current_step` | `number(2) default on null 1 not null` |
| `started_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `completed_at` | `timestamp` |
| `status` | `varchar2(20 char) default on null 'IN_PROGRESS' not null` |
| `created_at` | `timestamp default on null sys_extract_utc(systimestamp) not null` |
| `created_by` | `varchar2(255 char) default on null coalesce(sys_context('APEX$SESSION','APP_USER'), sys_context('USERENV','SESSION_USER')) not null` |
| `updated_at` | `timestamp` |
| `updated_by` | `varchar2(255 char)` |
| `row_version` | `number(10) default on null 1 not null` |

Foreign keys:

- `ONBOARDING_TENANT_FK`: (tenant_id) → `saas_tenants` (tenant_id).
