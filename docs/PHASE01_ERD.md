# Phase 01 — database relationship diagrams

Source-derived from the 106 table definitions and all 197 declared foreign keys. Arrows point from the child table to the referenced parent. Labels name the foreign-key columns; cardinality and optionality are intentionally not inferred. Tables referenced from another domain are repeated in its diagram for readability. Full column declarations and constraint names are in PHASE01_DATA_DICTIONARY.md.

## Platform and organization

14 primary-domain tables; 25 outgoing foreign keys.

```mermaid
flowchart LR
  saas_install_info["SAAS_INSTALL_INFO"]
  saas_secrets["SAAS_SECRETS"]
  saas_system_settings["SAAS_SYSTEM_SETTINGS"]
  saas_messages["SAAS_MESSAGES"]
  saas_page_registry["SAAS_PAGE_REGISTRY"]
  saas_page_ranges["SAAS_PAGE_RANGES"]
  saas_error_log["SAAS_ERROR_LOG"]
  saas_tenants["SAAS_TENANTS"]
  saas_tenant_settings["SAAS_TENANT_SETTINGS"]
  saas_setting_definitions["SAAS_SETTING_DEFINITIONS"]
  saas_companies["SAAS_COMPANIES"]
  saas_branches["SAAS_BRANCHES"]
  saas_departments["SAAS_DEPARTMENTS"]
  saas_business_units["SAAS_BUSINESS_UNITS"]
  cfg_countries["CFG_COUNTRIES"]
  cfg_languages["CFG_LANGUAGES"]
  cfg_time_zones["CFG_TIME_ZONES"]
  cfg_currencies["CFG_CURRENCIES"]
  saas_users["SAAS_USERS"]
  cfg_regions["CFG_REGIONS"]
  saas_tenant_users["SAAS_TENANT_USERS"]
  saas_tenants -->|"country_code"| cfg_countries
  saas_tenants -->|"language_code"| cfg_languages
  saas_tenants -->|"time_zone"| cfg_time_zones
  saas_tenants -->|"currency_code"| cfg_currencies
  saas_tenants -->|"owner_user_id"| saas_users
  saas_tenant_settings -->|"tenant_id"| saas_tenants
  saas_tenant_settings -->|"setting_code"| saas_setting_definitions
  saas_companies -->|"tenant_id"| saas_tenants
  saas_companies -->|"country_code"| cfg_countries
  saas_companies -->|"base_currency"| cfg_currencies
  saas_companies -->|"time_zone"| cfg_time_zones
  saas_branches -->|"tenant_id"| saas_tenants
  saas_branches -->|"tenant_id, company_id"| saas_companies
  saas_branches -->|"country_code"| cfg_countries
  saas_branches -->|"time_zone"| cfg_time_zones
  saas_branches -->|"region_id"| cfg_regions
  saas_departments -->|"tenant_id"| saas_tenants
  saas_departments -->|"tenant_id, company_id"| saas_companies
  saas_departments -->|"tenant_id, company_id, branch_id"| saas_branches
  saas_departments -->|"tenant_id, company_id, parent_department_id"| saas_departments
  saas_departments -->|"tenant_id, head_user_id"| saas_tenant_users
  saas_business_units -->|"tenant_id"| saas_tenants
  saas_business_units -->|"tenant_id, company_id"| saas_companies
  saas_business_units -->|"tenant_id, manager_user_id"| saas_tenant_users
  saas_business_units -->|"tenant_id, company_id, parent_bu_id"| saas_business_units
```

## Identity, access and roles

19 primary-domain tables; 32 outgoing foreign keys.

```mermaid
flowchart LR
  saas_users["SAAS_USERS"]
  saas_tenant_users["SAAS_TENANT_USERS"]
  saas_user_companies["SAAS_USER_COMPANIES"]
  saas_user_branches["SAAS_USER_BRANCHES"]
  saas_user_invitations["SAAS_USER_INVITATIONS"]
  saas_user_sessions["SAAS_USER_SESSIONS"]
  saas_pending_registrations["SAAS_PENDING_REGISTRATIONS"]
  saas_captcha_challenges["SAAS_CAPTCHA_CHALLENGES"]
  saas_otp_challenges["SAAS_OTP_CHALLENGES"]
  saas_password_reset["SAAS_PASSWORD_RESET"]
  saas_login_history["SAAS_LOGIN_HISTORY"]
  saas_platform_admins["SAAS_PLATFORM_ADMINS"]
  saas_admin_init_tokens["SAAS_ADMIN_INIT_TOKENS"]
  saas_support_access["SAAS_SUPPORT_ACCESS"]
  saas_permissions["SAAS_PERMISSIONS"]
  saas_roles["SAAS_ROLES"]
  saas_role_permissions["SAAS_ROLE_PERMISSIONS"]
  saas_user_roles["SAAS_USER_ROLES"]
  saas_access_policies["SAAS_ACCESS_POLICIES"]
  saas_tenants["SAAS_TENANTS"]
  saas_companies["SAAS_COMPANIES"]
  saas_branches["SAAS_BRANCHES"]
  saas_support_requests["SAAS_SUPPORT_REQUESTS"]
  saas_tenant_users -->|"tenant_id"| saas_tenants
  saas_tenant_users -->|"user_id"| saas_users
  saas_user_companies -->|"tenant_id"| saas_tenants
  saas_user_companies -->|"tenant_id, user_id"| saas_tenant_users
  saas_user_companies -->|"tenant_id, company_id"| saas_companies
  saas_user_branches -->|"tenant_id"| saas_tenants
  saas_user_branches -->|"tenant_id, user_id"| saas_tenant_users
  saas_user_branches -->|"tenant_id, company_id"| saas_companies
  saas_user_branches -->|"tenant_id, company_id, branch_id"| saas_branches
  saas_user_invitations -->|"tenant_id"| saas_tenants
  saas_user_invitations -->|"tenant_id, role_id"| saas_roles
  saas_user_invitations -->|"tenant_id, invited_by_user_id"| saas_tenant_users
  saas_user_invitations -->|"tenant_id, accepted_user_id"| saas_tenant_users
  saas_user_sessions -->|"user_id"| saas_users
  saas_user_sessions -->|"tenant_id"| saas_tenants
  saas_password_reset -->|"user_id"| saas_users
  saas_platform_admins -->|"user_id"| saas_users
  saas_support_access -->|"tenant_id"| saas_tenants
  saas_support_access -->|"admin_user_id"| saas_users
  saas_support_access -->|"ticket_id"| saas_support_requests
  saas_roles -->|"tenant_id"| saas_tenants
  saas_role_permissions -->|"tenant_id"| saas_tenants
  saas_role_permissions -->|"role_id"| saas_roles
  saas_role_permissions -->|"permission_code"| saas_permissions
  saas_user_roles -->|"tenant_id"| saas_tenants
  saas_user_roles -->|"tenant_id, user_id"| saas_tenant_users
  saas_user_roles -->|"tenant_id, role_id"| saas_roles
  saas_user_roles -->|"tenant_id, company_id"| saas_companies
  saas_user_roles -->|"tenant_id, company_id, branch_id"| saas_branches
  saas_access_policies -->|"tenant_id"| saas_tenants
  saas_access_policies -->|"tenant_id, target_user_id"| saas_tenant_users
  saas_access_policies -->|"tenant_id, target_role_id"| saas_roles
```

## Subscriptions and billing

14 primary-domain tables; 18 outgoing foreign keys.

```mermaid
flowchart LR
  saas_plans["SAAS_PLANS"]
  saas_plan_prices["SAAS_PLAN_PRICES"]
  saas_plan_limits["SAAS_PLAN_LIMITS"]
  saas_features["SAAS_FEATURES"]
  saas_plan_features["SAAS_PLAN_FEATURES"]
  saas_subscriptions["SAAS_SUBSCRIPTIONS"]
  saas_usage["SAAS_USAGE"]
  saas_trial_history["SAAS_TRIAL_HISTORY"]
  saas_addons["SAAS_ADDONS"]
  saas_coupons["SAAS_COUPONS"]
  saas_payment_providers["SAAS_PAYMENT_PROVIDERS"]
  saas_payments["SAAS_PAYMENTS"]
  saas_payment_events["SAAS_PAYMENT_EVENTS"]
  saas_billing_invoices["SAAS_BILLING_INVOICES"]
  cfg_currencies["CFG_CURRENCIES"]
  saas_modules["SAAS_MODULES"]
  saas_tenants["SAAS_TENANTS"]
  saas_users["SAAS_USERS"]
  saas_plan_prices -->|"plan_id"| saas_plans
  saas_plan_prices -->|"currency_code"| cfg_currencies
  saas_plan_limits -->|"plan_id"| saas_plans
  saas_features -->|"module_code"| saas_modules
  saas_plan_features -->|"plan_id"| saas_plans
  saas_plan_features -->|"feature_code"| saas_features
  saas_subscriptions -->|"tenant_id"| saas_tenants
  saas_subscriptions -->|"plan_id"| saas_plans
  saas_subscriptions -->|"price_id"| saas_plan_prices
  saas_usage -->|"tenant_id"| saas_tenants
  saas_trial_history -->|"user_id"| saas_users
  saas_trial_history -->|"tenant_id"| saas_tenants
  saas_addons -->|"currency_code"| cfg_currencies
  saas_payments -->|"tenant_id"| saas_tenants
  saas_payments -->|"tenant_id, invoice_id"| saas_billing_invoices
  saas_payments -->|"provider_code"| saas_payment_providers
  saas_billing_invoices -->|"tenant_id"| saas_tenants
  saas_billing_invoices -->|"tenant_id, subscription_id"| saas_subscriptions
```

## Email, audit and lifecycle

15 primary-domain tables; 10 outgoing foreign keys.

```mermaid
flowchart LR
  saas_email_templates["SAAS_EMAIL_TEMPLATES"]
  saas_email_queue["SAAS_EMAIL_QUEUE"]
  saas_email_logs["SAAS_EMAIL_LOGS"]
  saas_notification_settings["SAAS_NOTIFICATION_SETTINGS"]
  saas_notifications["SAAS_NOTIFICATIONS"]
  saas_activity_log["SAAS_ACTIVITY_LOG"]
  saas_audit_log["SAAS_AUDIT_LOG"]
  saas_security_events["SAAS_SECURITY_EVENTS"]
  saas_retention_policy["SAAS_RETENTION_POLICY"]
  saas_policy_executions["SAAS_POLICY_EXECUTIONS"]
  saas_deletion_queue["SAAS_DELETION_QUEUE"]
  saas_deletion_history["SAAS_DELETION_HISTORY"]
  saas_abuse_events["SAAS_ABUSE_EVENTS"]
  saas_rate_limits["SAAS_RATE_LIMITS"]
  saas_disposable_domains["SAAS_DISPOSABLE_DOMAINS"]
  cfg_languages["CFG_LANGUAGES"]
  saas_tenants["SAAS_TENANTS"]
  saas_roles["SAAS_ROLES"]
  saas_tenant_users["SAAS_TENANT_USERS"]
  saas_users["SAAS_USERS"]
  saas_email_templates -->|"language_code"| cfg_languages
  saas_email_logs -->|"email_id"| saas_email_queue
  saas_notification_settings -->|"tenant_id"| saas_tenants
  saas_notification_settings -->|"tenant_id, recipient_role_id"| saas_roles
  saas_notification_settings -->|"tenant_id, recipient_user_id"| saas_tenant_users
  saas_notifications -->|"tenant_id"| saas_tenants
  saas_notifications -->|"user_id"| saas_users
  saas_policy_executions -->|"tenant_id"| saas_tenants
  saas_policy_executions -->|"policy_step_id"| saas_retention_policy
  saas_deletion_queue -->|"tenant_id"| saas_tenants
```

## International reference data

10 primary-domain tables; 18 outgoing foreign keys.

```mermaid
flowchart LR
  cfg_countries["CFG_COUNTRIES"]
  cfg_subdivisions["CFG_SUBDIVISIONS"]
  cfg_cities["CFG_CITIES"]
  cfg_regions["CFG_REGIONS"]
  cfg_region_locations["CFG_REGION_LOCATIONS"]
  cfg_currencies["CFG_CURRENCIES"]
  cfg_company_currencies["CFG_COMPANY_CURRENCIES"]
  cfg_languages["CFG_LANGUAGES"]
  cfg_time_zones["CFG_TIME_ZONES"]
  cfg_units["CFG_UNITS"]
  saas_tenants["SAAS_TENANTS"]
  saas_companies["SAAS_COMPANIES"]
  cfg_countries -->|"default_currency"| cfg_currencies
  cfg_subdivisions -->|"tenant_id"| saas_tenants
  cfg_subdivisions -->|"country_code"| cfg_countries
  cfg_cities -->|"tenant_id"| saas_tenants
  cfg_cities -->|"country_code"| cfg_countries
  cfg_cities -->|"subdivision_id"| cfg_subdivisions
  cfg_regions -->|"tenant_id"| saas_tenants
  cfg_regions -->|"parent_region_id"| cfg_regions
  cfg_region_locations -->|"tenant_id"| saas_tenants
  cfg_region_locations -->|"region_id"| cfg_regions
  cfg_region_locations -->|"country_code"| cfg_countries
  cfg_region_locations -->|"subdivision_id"| cfg_subdivisions
  cfg_region_locations -->|"city_id"| cfg_cities
  cfg_company_currencies -->|"tenant_id"| saas_tenants
  cfg_company_currencies -->|"tenant_id, company_id"| saas_companies
  cfg_company_currencies -->|"currency_code"| cfg_currencies
  cfg_time_zones -->|"country_code"| cfg_countries
  cfg_units -->|"tenant_id"| saas_tenants
```

## Financial configuration

7 primary-domain tables; 19 outgoing foreign keys.

```mermaid
flowchart LR
  cfg_financial_years["CFG_FINANCIAL_YEARS"]
  cfg_accounting_periods["CFG_ACCOUNTING_PERIODS"]
  cfg_period_close_history["CFG_PERIOD_CLOSE_HISTORY"]
  cfg_tax_codes["CFG_TAX_CODES"]
  cfg_exchange_rates["CFG_EXCHANGE_RATES"]
  cfg_banks["CFG_BANKS"]
  cfg_company_bank_accounts["CFG_COMPANY_BANK_ACCOUNTS"]
  saas_tenants["SAAS_TENANTS"]
  saas_companies["SAAS_COMPANIES"]
  cfg_countries["CFG_COUNTRIES"]
  cfg_currencies["CFG_CURRENCIES"]
  cfg_financial_years -->|"tenant_id"| saas_tenants
  cfg_financial_years -->|"tenant_id, company_id"| saas_companies
  cfg_accounting_periods -->|"tenant_id"| saas_tenants
  cfg_accounting_periods -->|"tenant_id, company_id"| saas_companies
  cfg_accounting_periods -->|"tenant_id, company_id, fy_id"| cfg_financial_years
  cfg_period_close_history -->|"period_id"| cfg_accounting_periods
  cfg_tax_codes -->|"tenant_id"| saas_tenants
  cfg_tax_codes -->|"tenant_id, company_id"| saas_companies
  cfg_tax_codes -->|"country_code"| cfg_countries
  cfg_exchange_rates -->|"tenant_id"| saas_tenants
  cfg_exchange_rates -->|"tenant_id, company_id"| saas_companies
  cfg_exchange_rates -->|"from_currency"| cfg_currencies
  cfg_exchange_rates -->|"to_currency"| cfg_currencies
  cfg_banks -->|"tenant_id"| saas_tenants
  cfg_banks -->|"country_code"| cfg_countries
  cfg_company_bank_accounts -->|"tenant_id"| saas_tenants
  cfg_company_bank_accounts -->|"tenant_id, company_id"| saas_companies
  cfg_company_bank_accounts -->|"bank_id"| cfg_banks
  cfg_company_bank_accounts -->|"currency_code"| cfg_currencies
```

## Approval and workflow

9 primary-domain tables; 44 outgoing foreign keys.

```mermaid
flowchart LR
  cfg_document_types["CFG_DOCUMENT_TYPES"]
  cfg_approval_workflows["CFG_APPROVAL_WORKFLOWS"]
  cfg_approval_levels["CFG_APPROVAL_LEVELS"]
  cfg_approval_limits["CFG_APPROVAL_LIMITS"]
  cfg_approver_assignments["CFG_APPROVER_ASSIGNMENTS"]
  cfg_delegations["CFG_DELEGATIONS"]
  cfg_fin_approval_rules["CFG_FIN_APPROVAL_RULES"]
  saas_approval_requests["SAAS_APPROVAL_REQUESTS"]
  saas_approval_actions["SAAS_APPROVAL_ACTIONS"]
  saas_modules["SAAS_MODULES"]
  saas_tenants["SAAS_TENANTS"]
  saas_companies["SAAS_COMPANIES"]
  saas_branches["SAAS_BRANCHES"]
  saas_roles["SAAS_ROLES"]
  saas_tenant_users["SAAS_TENANT_USERS"]
  cfg_currencies["CFG_CURRENCIES"]
  cfg_document_types -->|"module_code"| saas_modules
  cfg_approval_workflows -->|"tenant_id"| saas_tenants
  cfg_approval_workflows -->|"tenant_id, company_id"| saas_companies
  cfg_approval_workflows -->|"document_type"| cfg_document_types
  cfg_approval_workflows -->|"tenant_id, company_id, branch_id"| saas_branches
  cfg_approval_levels -->|"tenant_id"| saas_tenants
  cfg_approval_levels -->|"tenant_id, company_id"| saas_companies
  cfg_approval_levels -->|"tenant_id, company_id, workflow_id"| cfg_approval_workflows
  cfg_approval_levels -->|"tenant_id, escalate_to_role_id"| saas_roles
  cfg_approval_limits -->|"tenant_id"| saas_tenants
  cfg_approval_limits -->|"tenant_id, company_id"| saas_companies
  cfg_approval_limits -->|"tenant_id, role_id"| saas_roles
  cfg_approval_limits -->|"tenant_id, user_id"| saas_tenant_users
  cfg_approval_limits -->|"document_type"| cfg_document_types
  cfg_approval_limits -->|"currency_code"| cfg_currencies
  cfg_approver_assignments -->|"tenant_id"| saas_tenants
  cfg_approver_assignments -->|"tenant_id, company_id"| saas_companies
  cfg_approver_assignments -->|"tenant_id, company_id, workflow_id"| cfg_approval_workflows
  cfg_approver_assignments -->|"tenant_id, company_id, level_id"| cfg_approval_levels
  cfg_approver_assignments -->|"tenant_id, role_id"| saas_roles
  cfg_approver_assignments -->|"tenant_id, user_id"| saas_tenant_users
  cfg_approver_assignments -->|"tenant_id, company_id, branch_id"| saas_branches
  cfg_delegations -->|"tenant_id"| saas_tenants
  cfg_delegations -->|"tenant_id, company_id"| saas_companies
  cfg_delegations -->|"tenant_id, from_user_id"| saas_tenant_users
  cfg_delegations -->|"tenant_id, to_user_id"| saas_tenant_users
  cfg_delegations -->|"document_type"| cfg_document_types
  cfg_fin_approval_rules -->|"tenant_id"| saas_tenants
  cfg_fin_approval_rules -->|"tenant_id, company_id"| saas_companies
  cfg_fin_approval_rules -->|"document_type"| cfg_document_types
  cfg_fin_approval_rules -->|"currency_code"| cfg_currencies
  cfg_fin_approval_rules -->|"tenant_id, company_id, workflow_id"| cfg_approval_workflows
  saas_approval_requests -->|"tenant_id"| saas_tenants
  saas_approval_requests -->|"tenant_id, company_id"| saas_companies
  saas_approval_requests -->|"tenant_id, company_id, branch_id"| saas_branches
  saas_approval_requests -->|"document_type"| cfg_document_types
  saas_approval_requests -->|"currency_code"| cfg_currencies
  saas_approval_requests -->|"tenant_id, requested_by"| saas_tenant_users
  saas_approval_requests -->|"tenant_id, company_id, workflow_id"| cfg_approval_workflows
  saas_approval_actions -->|"tenant_id"| saas_tenants
  saas_approval_actions -->|"tenant_id, company_id"| saas_companies
  saas_approval_actions -->|"tenant_id, company_id, request_id"| saas_approval_requests
  saas_approval_actions -->|"tenant_id, approver_user_id"| saas_tenant_users
  saas_approval_actions -->|"tenant_id, on_behalf_of_user_id"| saas_tenant_users
```

## Application configuration and integrations

12 primary-domain tables; 20 outgoing foreign keys.

```mermaid
flowchart LR
  saas_modules["SAAS_MODULES"]
  cfg_module_settings["CFG_MODULE_SETTINGS"]
  cfg_document_sequences["CFG_DOCUMENT_SEQUENCES"]
  cfg_regional_preferences["CFG_REGIONAL_PREFERENCES"]
  cfg_document_templates["CFG_DOCUMENT_TEMPLATES"]
  cfg_integrations["CFG_INTEGRATIONS"]
  cfg_api_clients["CFG_API_CLIENTS"]
  cfg_webhooks["CFG_WEBHOOKS"]
  cfg_webhook_deliveries["CFG_WEBHOOK_DELIVERIES"]
  saas_scheduled_tasks["SAAS_SCHEDULED_TASKS"]
  saas_task_runs["SAAS_TASK_RUNS"]
  saas_kb_articles["SAAS_KB_ARTICLES"]
  saas_tenants["SAAS_TENANTS"]
  saas_companies["SAAS_COMPANIES"]
  saas_branches["SAAS_BRANCHES"]
  cfg_document_types["CFG_DOCUMENT_TYPES"]
  cfg_languages["CFG_LANGUAGES"]
  cfg_time_zones["CFG_TIME_ZONES"]
  cfg_module_settings -->|"tenant_id"| saas_tenants
  cfg_module_settings -->|"module_code"| saas_modules
  cfg_document_sequences -->|"tenant_id"| saas_tenants
  cfg_document_sequences -->|"tenant_id, company_id"| saas_companies
  cfg_document_sequences -->|"tenant_id, company_id, branch_id"| saas_branches
  cfg_document_sequences -->|"document_type"| cfg_document_types
  cfg_regional_preferences -->|"tenant_id"| saas_tenants
  cfg_regional_preferences -->|"tenant_id, company_id"| saas_companies
  cfg_regional_preferences -->|"language_code"| cfg_languages
  cfg_regional_preferences -->|"time_zone"| cfg_time_zones
  cfg_document_templates -->|"tenant_id"| saas_tenants
  cfg_document_templates -->|"tenant_id, company_id"| saas_companies
  cfg_document_templates -->|"template_type"| cfg_document_types
  cfg_document_templates -->|"language_code"| cfg_languages
  cfg_integrations -->|"tenant_id"| saas_tenants
  cfg_api_clients -->|"tenant_id"| saas_tenants
  cfg_webhooks -->|"tenant_id"| saas_tenants
  cfg_webhook_deliveries -->|"webhook_id"| cfg_webhooks
  saas_task_runs -->|"task_code"| saas_scheduled_tasks
  saas_kb_articles -->|"language_code"| cfg_languages
```

## Help, support and onboarding

6 primary-domain tables; 11 outgoing foreign keys.

```mermaid
flowchart LR
  saas_tutorials["SAAS_TUTORIALS"]
  saas_support_requests["SAAS_SUPPORT_REQUESTS"]
  saas_support_replies["SAAS_SUPPORT_REPLIES"]
  saas_attachments["SAAS_ATTACHMENTS"]
  cfg_ai_settings["CFG_AI_SETTINGS"]
  saas_onboarding["SAAS_ONBOARDING"]
  saas_tenants["SAAS_TENANTS"]
  saas_companies["SAAS_COMPANIES"]
  saas_tenant_users["SAAS_TENANT_USERS"]
  saas_roles["SAAS_ROLES"]
  saas_support_requests -->|"tenant_id"| saas_tenants
  saas_support_requests -->|"tenant_id, company_id"| saas_companies
  saas_support_requests -->|"tenant_id, requester_user_id"| saas_tenant_users
  saas_support_replies -->|"tenant_id"| saas_tenants
  saas_support_replies -->|"tenant_id, ticket_id"| saas_support_requests
  saas_support_replies -->|"tenant_id, author_user_id"| saas_tenant_users
  saas_attachments -->|"tenant_id"| saas_tenants
  saas_attachments -->|"tenant_id, uploaded_by"| saas_tenant_users
  cfg_ai_settings -->|"tenant_id"| saas_tenants
  cfg_ai_settings -->|"tenant_id, allowed_role_id"| saas_roles
  saas_onboarding -->|"tenant_id"| saas_tenants
```

