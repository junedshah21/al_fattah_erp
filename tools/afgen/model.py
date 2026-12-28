"""AL FATTAH ERP Phase 01 data model.

Every table of the Phase 01 schema is declared here.  Scope columns
(tenant_id / company_id / branch_id), the identity primary key, status and
audit columns are added by the DDL emitter, so only business columns are
listed.  Hand-written PL/SQL packages live in src/database/packages.
"""
from core import (Col as C, Entity as E, GLOBAL, GLOBAL_EXT, PLATFORM, TENANT,
                  COMPANY, BRANCH, SYSTEM)

V = lambda *a: tuple(a)  # noqa: E731

# Reusable column factories -------------------------------------------------
def addr(prefix=""):
    p = prefix
    return [
        C(p + "address_line1", "VARCHAR2(200 CHAR)", "Address Line 1"),
        C(p + "address_line2", "VARCHAR2(200 CHAR)", "Address Line 2", report=False),
        C(p + "city_name", "VARCHAR2(120 CHAR)", "City"),
        C(p + "state_name", "VARCHAR2(120 CHAR)", "State / Province"),
        C(p + "postal_code", "VARCHAR2(20 CHAR)", "Postal Code", report=False),
    ]


ENTITIES = []


def ent(*a, **k):
    e = E(*a, **k)
    ENTITIES.append(e)
    return e


# =============================================================================
# 1. PLATFORM CORE
# =============================================================================
ent("SAAS_INSTALL_INFO", SYSTEM, "component_code", natural_pk=True, pk_type="VARCHAR2(60 CHAR)",
    group="Platform", audit=False, status_values=None, comment="Installation marker and version history. Used by installation guards.",
    cols=[C("component_code", "VARCHAR2(60 CHAR)", req=True),
          C("component_version", "VARCHAR2(30 CHAR)", req=True),
          C("installed_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True),
          C("installed_by", "VARCHAR2(128 CHAR)", default="user", req=True),
          C("notes", "VARCHAR2(4000 CHAR)")])

ent("SAAS_SECRETS", SYSTEM, "secret_code", natural_pk=True, pk_type="VARCHAR2(60 CHAR)", group="Platform",
    audit=False, status_values=None,
    comment="Server-side cryptographic keys generated at install time. Never exposed through views, pages or exports.",
    cols=[C("secret_code", "VARCHAR2(60 CHAR)", req=True),
          C("secret_value", "RAW(64)", req=True, sensitive=True),
          C("created_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True),
          C("rotated_at", "TIMESTAMP")])

ent("SAAS_SYSTEM_SETTINGS", PLATFORM, "setting_code", natural_pk=True, pk_type="VARCHAR2(80 CHAR)",
    group="Platform", resource="PLT.SETTINGS", label="System Setting", status_values=None,
    comment="Platform-wide configurable policy values (CAPTCHA, OTP, password, retention, email).",
    cols=[C("setting_code", "VARCHAR2(80 CHAR)", req=True, upper=True),
          C("setting_value", "VARCHAR2(4000 CHAR)"),
          C("data_type", "VARCHAR2(20 CHAR)", req=True, default="'STRING'", values=V("STRING", "NUMBER", "BOOLEAN", "JSON")),
          C("category", "VARCHAR2(40 CHAR)", req=True),
          C("description", "VARCHAR2(1000 CHAR)"),
          C("min_value", "NUMBER"), C("max_value", "NUMBER"),
          C("is_secret", "VARCHAR2(1 CHAR)", default="'N'", values=V("Y", "N"), req=True)])

ent("SAAS_MESSAGES", PLATFORM, "message_id", group="Platform", resource="PLT.SETTINGS", label="Message", status_values=None,
    global_uniques=[("message_code", "language_code")],
    comment="Centralized, translatable application and error messages (code + language).",
    cols=[C("message_code", "VARCHAR2(30 CHAR)", req=True, upper=True),
          C("language_code", "VARCHAR2(20 CHAR)", req=True, default="'en'"),
          C("message_text", "VARCHAR2(1000 CHAR)", req=True),
          C("severity", "VARCHAR2(10 CHAR)", default="'ERROR'", req=True, values=V("INFO", "WARNING", "ERROR"))])

ent("SAAS_PAGE_REGISTRY", PLATFORM, "page_id", natural_pk=True, pk_type="NUMBER(10)", group="Platform",
    resource="PLT.SETTINGS", label="Page Registry Entry", status_values=None,
    comment="Central page ID registry. Drives page-level authorization: every protected page maps to a permission.",
    cols=[C("page_id", "NUMBER(10)", req=True),
          C("page_name", "VARCHAR2(200 CHAR)", req=True),
          C("page_area", "VARCHAR2(40 CHAR)", req=True),
          C("module_code", "VARCHAR2(30 CHAR)", req=True),
          C("screen_no", "NUMBER(3)"),
          C("permission_code", "VARCHAR2(80 CHAR)"),
          C("access_type", "VARCHAR2(20 CHAR)", req=True, values=V("PUBLIC", "AUTHENTICATED", "WORKSPACE", "PERMISSION", "PLATFORM")),
          C("is_modal", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N"))])

ent("SAAS_PAGE_RANGES", PLATFORM, "range_code", natural_pk=True, pk_type="VARCHAR2(30 CHAR)", group="Platform",
    resource="PLT.SETTINGS", status_values=None, comment="Reserved, non-overlapping page ID ranges per ERP module/phase.",
    checks=[("RANGE", "page_to >= page_from")],
    cols=[C("range_code", "VARCHAR2(30 CHAR)", req=True), C("module_name", "VARCHAR2(100 CHAR)", req=True),
          C("phase_no", "NUMBER(3)"), C("page_from", "NUMBER(10)", req=True), C("page_to", "NUMBER(10)", req=True),
          C("notes", "VARCHAR2(400 CHAR)")])

ent("SAAS_ERROR_LOG", SYSTEM, "error_id", group="Platform", audit=False,
    status_values=("OPEN", "INVESTIGATING", "RESOLVED", "IGNORED"), status_default="OPEN",
    comment="Sanitized application errors. internal_detail is visible to platform administrators only.",
    indexes=[("occurred_at",), ("tenant_id", "occurred_at")],
    cols=[C("reference_code", "VARCHAR2(20 CHAR)", req=True),
          C("occurred_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True),
          C("severity", "VARCHAR2(10 CHAR)", req=True, default="'ERROR'", values=V("INFO", "WARNING", "ERROR", "CRITICAL")),
          C("tenant_id", "NUMBER"), C("user_id", "NUMBER"), C("app_id", "NUMBER"), C("page_id", "NUMBER"),
          C("component", "VARCHAR2(200 CHAR)"),
          C("error_code", "VARCHAR2(30 CHAR)"),
          C("public_message", "VARCHAR2(1000 CHAR)"),
          C("internal_detail", "CLOB", sensitive=True),
          C("resolved_by", "VARCHAR2(255 CHAR)"), C("resolved_at", "TIMESTAMP"), C("resolution_note", "VARCHAR2(1000 CHAR)")])

# =============================================================================
# 2. TENANCY
# =============================================================================
ent("SAAS_TENANTS", PLATFORM, "tenant_id", group="Tenancy", label="Organization", trigger=False, view=False,
    resource="ORG.PROFILE",
    status_values=("PROVISIONING", "ACTIVE", "READ_ONLY", "SUSPENDED", "PENDING_DELETION", "DELETED"),
    status_default="PROVISIONING",
    comment="Tenant = independent customer organization. Root of the TENANT -> COMPANY -> BRANCH hierarchy.",
    global_uniques=[("workspace_slug",), ("provisioning_key",)],
    cols=[C("workspace_slug", "VARCHAR2(63 CHAR)", req=True, lower=True, label="Workspace Slug",
            check="regexp_like(workspace_slug, '^[a-z0-9]([a-z0-9-]{1,61}[a-z0-9])$')"),
          C("org_name", "VARCHAR2(200 CHAR)", req=True, label="Organization Name"),
          C("logo_blob", "BLOB", ui="file", report=False), C("logo_mime", "VARCHAR2(100 CHAR)", ui="none"),
          C("logo_filename", "VARCHAR2(255 CHAR)", ui="none"),
          C("industry_code", "VARCHAR2(40 CHAR)", lov="INDUSTRIES"),
          C("org_size", "VARCHAR2(20 CHAR)", values=V("1-10", "11-50", "51-200", "201-1000", "1000+"), label="Organization Size"),
          C("website", "VARCHAR2(300 CHAR)", ui="url"),
          C("contact_name", "VARCHAR2(200 CHAR)", label="Primary Contact Name"),
          C("contact_email", "VARCHAR2(320 CHAR)", lower=True, ui="email", label="Primary Contact Email"),
          C("contact_phone", "VARCHAR2(40 CHAR)", label="Phone Number"),
          C("country_code", "CHAR(2 CHAR)", fk="CFG_COUNTRIES", lov="COUNTRIES"),
          C("language_code", "VARCHAR2(20 CHAR)", fk="CFG_LANGUAGES", lov="LANGUAGES", label="Default Language"),
          C("time_zone", "VARCHAR2(64 CHAR)", fk="CFG_TIME_ZONES", lov="TIME_ZONES"),
          C("currency_code", "CHAR(3 CHAR)", fk="CFG_CURRENCIES", lov="CURRENCIES", label="Default Currency"),
          C("date_format", "VARCHAR2(30 CHAR)", default="'YYYY-MM-DD'"),
          C("number_format", "VARCHAR2(30 CHAR)", default="'1,234.56'"),
          *addr(),
          C("owner_user_id", "NUMBER", fk="SAAS_USERS", ui="none"),
          C("provisioning_key", "VARCHAR2(64 CHAR)", ui="none", report=False),
          C("onboarding_completed_at", "TIMESTAMP", ui="display"),
          C("last_activity_at", "TIMESTAMP", ui="display"),
          C("suspended_at", "TIMESTAMP", ui="display"),
          C("legal_hold", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N")),
          C("legal_hold_reason", "VARCHAR2(400 CHAR)"),
          C("deleted_at", "TIMESTAMP", ui="display")])

ent("SAAS_TENANT_SETTINGS", TENANT, "tenant_setting_id", group="Tenancy", resource="SYS.GENERAL",
    label="Tenant Setting", status_values=None, uniques=[("setting_code",)],
    comment="Tenant preferences. Allowed codes and types come from SAAS_SETTING_DEFINITIONS.",
    cols=[C("setting_code", "VARCHAR2(80 CHAR)", req=True, fk="SAAS_SETTING_DEFINITIONS", upper=True),
          C("setting_value", "VARCHAR2(4000 CHAR)")])

ent("SAAS_SETTING_DEFINITIONS", PLATFORM, "setting_code", natural_pk=True, pk_type="VARCHAR2(80 CHAR)",
    group="Tenancy", resource="PLT.SETTINGS", status_values=None,
    comment="Definitions of tenant-level settings: type, default and allowed values.",
    cols=[C("setting_code", "VARCHAR2(80 CHAR)", req=True, upper=True),
          C("category", "VARCHAR2(40 CHAR)", req=True),
          C("label", "VARCHAR2(200 CHAR)", req=True),
          C("data_type", "VARCHAR2(20 CHAR)", req=True, values=V("STRING", "NUMBER", "BOOLEAN", "LIST")),
          C("default_value", "VARCHAR2(4000 CHAR)"),
          C("allowed_values", "VARCHAR2(4000 CHAR)"),
          C("description", "VARCHAR2(1000 CHAR)"),
          C("display_order", "NUMBER(5)", default="100")])

ent("SAAS_COMPANIES", TENANT, "company_id", group="Tenancy", label="Company", plural="Companies",
    resource="ORG.COMPANY", uniques=[("company_code",)],
    hook_decl="type t_ids is table of number index by pls_integer; g_ten t_ids;",
    hook_collect="if inserting or (updating and :new.status = 'ACTIVE' and :old.status <> 'ACTIVE') then saas_subscription.lock_tenant(:new.tenant_id); g_ten(g_ten.count+1) := :new.tenant_id; end if;",
    hook_after_stmt="for i in 1 .. g_ten.count loop saas_subscription.assert_limit(g_ten(i), 'COMPANIES'); end loop; g_ten.delete;",

    comment="Legal entity belonging to a tenant.",
    cols=[C("company_code", "VARCHAR2(30 CHAR)", req=True, upper=True,
            check="regexp_like(company_code, '^[A-Z0-9][A-Z0-9_-]{0,29}$')"),
          C("legal_name", "VARCHAR2(200 CHAR)", req=True),
          C("trading_name", "VARCHAR2(200 CHAR)"),
          C("company_type", "VARCHAR2(30 CHAR)", lov="COMPANY_TYPES"),
          C("registration_no", "VARCHAR2(60 CHAR)", label="Registration Number"),
          C("tax_registration_no", "VARCHAR2(60 CHAR)", label="Tax Registration Number"),
          C("country_code", "CHAR(2 CHAR)", req=True, fk="CFG_COUNTRIES", lov="COUNTRIES"),
          *addr(),
          C("phone", "VARCHAR2(40 CHAR)"), C("email", "VARCHAR2(320 CHAR)", lower=True, ui="email"),
          C("website", "VARCHAR2(300 CHAR)", ui="url", report=False),
          C("logo_blob", "BLOB", ui="file", report=False), C("logo_mime", "VARCHAR2(100 CHAR)", ui="none"),
          C("logo_filename", "VARCHAR2(255 CHAR)", ui="none"),
          C("base_currency", "CHAR(3 CHAR)", req=True, fk="CFG_CURRENCIES", lov="CURRENCIES"),
          C("fy_start_month", "NUMBER(2)", default="1", req=True, check="fy_start_month between 1 and 12",
            label="Financial Year Start Month", lov="MONTHS"),
          C("incorporation_date", "DATE"),
          C("time_zone", "VARCHAR2(64 CHAR)", fk="CFG_TIME_ZONES", lov="TIME_ZONES")])

ent("SAAS_BRANCHES", COMPANY, "branch_id", group="Tenancy", label="Branch", plural="Branches",
    resource="ORG.BRANCH", uniques=[("branch_code",)],
    hook_decl="type t_ids is table of number index by pls_integer; g_ten t_ids;",
    hook_collect="if inserting or (updating and :new.status = 'ACTIVE' and :old.status <> 'ACTIVE') then saas_subscription.lock_tenant(:new.tenant_id); g_ten(g_ten.count+1) := :new.tenant_id; end if;",
    hook_after_stmt="for i in 1 .. g_ten.count loop saas_subscription.assert_limit(g_ten(i), 'BRANCHES'); end loop; g_ten.delete;",
    hook_before_row="if inserting and :new.country_code is null then select max(country_code) into :new.country_code from saas_companies where company_id = :new.company_id and tenant_id = :new.tenant_id; end if;",

    comment="Operating location of a company.",
    cols=[C("branch_code", "VARCHAR2(30 CHAR)", req=True, upper=True,
            check="regexp_like(branch_code, '^[A-Z0-9][A-Z0-9_-]{0,29}$')"),
          C("branch_name", "VARCHAR2(200 CHAR)", req=True),
          C("branch_type", "VARCHAR2(30 CHAR)", values=V("OFFICE", "WAREHOUSE", "STORE", "FACTORY", "SERVICE_CENTER", "OTHER"), default="'OFFICE'"),
          C("country_code", "CHAR(2 CHAR)", req=True, fk="CFG_COUNTRIES", lov="COUNTRIES"),
          *addr(),
          C("contact_person", "VARCHAR2(200 CHAR)"),
          C("email", "VARCHAR2(320 CHAR)", lower=True, ui="email"), C("phone", "VARCHAR2(40 CHAR)"),
          C("time_zone", "VARCHAR2(64 CHAR)", fk="CFG_TIME_ZONES", lov="TIME_ZONES"),
          C("region_id", "NUMBER", fk="CFG_REGIONS", lov="REGIONS"),
          C("is_head_office", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N"), ui="switch")])

ent("SAAS_DEPARTMENTS", COMPANY, "department_id", group="Tenancy", label="Department", resource="ORG.DEPARTMENT",
    uniques=[("department_code",)], comment="Department hierarchy within a company; circular parents are rejected.",
    cols=[C("branch_id", "NUMBER", fk="SAAS_BRANCHES", lov="BRANCHES", label="Branch (optional)"),
          C("department_code", "VARCHAR2(30 CHAR)", req=True, upper=True),
          C("department_name", "VARCHAR2(200 CHAR)", req=True),
          C("parent_department_id", "NUMBER", fk="SAAS_DEPARTMENTS", lov="DEPARTMENTS", label="Parent Department"),
          C("head_user_id", "NUMBER", fk="SAAS_USERS", lov="TENANT_USERS", label="Department Head"),
          C("description", "VARCHAR2(1000 CHAR)", ui="textarea", report=False)],
    hook_decl="type t_ids is table of number index by pls_integer; g_ids t_ids;",
    hook_collect="if :new.parent_department_id is not null then g_ids(g_ids.count+1) := :new.department_id; end if;",
    hook_after_stmt="for i in 1 .. g_ids.count loop saas_util.assert_no_cycle('SAAS_DEPARTMENTS','DEPARTMENT_ID','PARENT_DEPARTMENT_ID', g_ids(i)); end loop; g_ids.delete;")

ent("SAAS_BUSINESS_UNITS", COMPANY, "business_unit_id", group="Tenancy", label="Business Unit", resource="ORG.BUSINESS_UNIT",
    uniques=[("bu_code",)], comment="Reusable organizational reporting structure.",
    cols=[C("bu_code", "VARCHAR2(30 CHAR)", req=True, upper=True, label="Business Unit Code"),
          C("bu_name", "VARCHAR2(200 CHAR)", req=True, label="Business Unit Name"),
          C("manager_user_id", "NUMBER", fk="SAAS_USERS", lov="TENANT_USERS", label="Business Unit Manager"),
          C("parent_bu_id", "NUMBER", fk="SAAS_BUSINESS_UNITS", lov="BUSINESS_UNITS", label="Parent Business Unit"),
          C("description", "VARCHAR2(1000 CHAR)", ui="textarea", report=False)],
    hook_decl="type t_ids is table of number index by pls_integer; g_ids t_ids;",
    hook_collect="if :new.parent_bu_id is not null then g_ids(g_ids.count+1) := :new.business_unit_id; end if;",
    hook_after_stmt="for i in 1 .. g_ids.count loop saas_util.assert_no_cycle('SAAS_BUSINESS_UNITS','BUSINESS_UNIT_ID','PARENT_BU_ID', g_ids(i)); end loop; g_ids.delete;")

# =============================================================================
# 3. IDENTITY AND AUTHENTICATION
# =============================================================================
ent("SAAS_USERS", SYSTEM, "user_id", group="Identity", label="User", audit=True,
    status_values=("PENDING", "ACTIVE", "LOCKED", "DISABLED"), status_default="ACTIVE",
    global_uniques=[("email",)], indexes=[("email_canonical",)],
    comment="Global user accounts (one per verified email). Password hashes are never exposed by any view.",
    cols=[C("email", "VARCHAR2(320 CHAR)", req=True, lower=True),
          C("email_canonical", "VARCHAR2(320 CHAR)", req=True, ui="none"),
          C("full_name", "VARCHAR2(200 CHAR)", req=True),
          C("phone", "VARCHAR2(40 CHAR)"),
          C("password_hash", "VARCHAR2(400 CHAR)", sensitive=True),
          C("password_changed_at", "TIMESTAMP"),
          C("email_verified_at", "TIMESTAMP"),
          C("failed_login_count", "NUMBER(5)", default="0", req=True),
          C("locked_until", "TIMESTAMP"),
          C("last_login_at", "TIMESTAMP"),
          C("language_code", "VARCHAR2(20 CHAR)", default="'en'"),
          C("theme_pref", "VARCHAR2(10 CHAR)", default="'SYSTEM'", values=V("LIGHT", "DARK", "SYSTEM")),
          C("last_tenant_id", "NUMBER"), C("last_company_id", "NUMBER"), C("last_branch_id", "NUMBER"),
          C("mfa_enabled", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N")),
          C("is_test_user", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N"))])

ent("SAAS_TENANT_USERS", TENANT, "membership_id", group="Identity", label="Membership", resource="USR.USER",
    status_values=("INVITED", "ACTIVE", "SUSPENDED", "REVOKED"), uniques=[("user_id",)],
    hook_decl="type t_ids is table of number index by pls_integer; g_ten t_ids;",
    hook_collect="if inserting or (updating and :new.status = 'ACTIVE' and :old.status <> 'ACTIVE') then saas_subscription.lock_tenant(:new.tenant_id); g_ten(g_ten.count+1) := :new.tenant_id; end if;",
    hook_after_stmt="for i in 1 .. g_ten.count loop saas_subscription.assert_limit(g_ten(i), 'USERS'); end loop; g_ten.delete;",
    hook_before_row="if (inserting and :new.is_owner = 'Y') or (updating and :new.is_owner <> :old.is_owner) then saas_authz.assert_owner_flag_change; end if;",

    comment="Membership of a global user in a tenant.",
    cols=[C("user_id", "NUMBER", req=True, fk="SAAS_USERS", lov="USERS"),
          C("is_owner", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N")),
          C("joined_at", "TIMESTAMP"),
          C("last_activity_at", "TIMESTAMP")])

ent("SAAS_USER_COMPANIES", TENANT, "user_company_id", group="Identity", label="Company Access", plural="Company Access",
    resource="USR.ACCESS", uniques=[("user_id", "company_id")],
    comment="Companies a member may work in.",
    cols=[C("user_id", "NUMBER", req=True, fk="SAAS_USERS", lov="TENANT_USERS"),
          C("company_id", "NUMBER", req=True, fk="SAAS_COMPANIES", lov="COMPANIES"),
          C("is_default", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N"), ui="switch")])

ent("SAAS_USER_BRANCHES", TENANT, "user_branch_id", group="Identity", label="Branch Access", plural="Branch Access",
    resource="USR.ACCESS", uniques=[("user_id", "branch_id")],
    comment="Branches a member may work in (must belong to an authorized company).",
    cols=[C("user_id", "NUMBER", req=True, fk="SAAS_USERS", lov="TENANT_USERS"),
          C("company_id", "NUMBER", req=True, fk="SAAS_COMPANIES", lov="COMPANIES"),
          C("branch_id", "NUMBER", req=True, fk="SAAS_BRANCHES", lov="BRANCHES", cascade_parent="company_id"),
          C("is_default", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N"), ui="switch")],
    hook_before_row="if inserting or updating then saas_authz.assert_company_member(:new.tenant_id, :new.user_id, :new.company_id); end if;")

ent("SAAS_USER_INVITATIONS", TENANT, "invitation_id", group="Identity", label="Invitation", resource="USR.INVITATION",
    status_values=("PENDING", "ACCEPTED", "CANCELLED", "EXPIRED"), status_default="PENDING",
    indexes=[("email",)], global_uniques=[("token_hash",)],
    comment="User invitations. Only a keyed hash of the invitation token is stored.",
    cols=[C("email", "VARCHAR2(320 CHAR)", req=True, lower=True, ui="email"),
          C("full_name", "VARCHAR2(200 CHAR)"),
          C("role_id", "NUMBER", req=True, fk="SAAS_ROLES", lov="ROLES"),
          C("company_ids", "VARCHAR2(1000 CHAR)", lov="COMPANIES", ui="selectmany", label="Company Access"),
          C("branch_ids", "VARCHAR2(1000 CHAR)", lov="BRANCHES", ui="selectmany", label="Branch Access"),
          C("token_hash", "RAW(32)", sensitive=True, ui="none"),
          C("expires_at", "TIMESTAMP", req=True, ui="display", label="Invitation Expiry"),
          C("invited_by_user_id", "NUMBER", fk="SAAS_USERS", ui="none"),
          C("accepted_user_id", "NUMBER", fk="SAAS_USERS", ui="none"),
          C("accepted_at", "TIMESTAMP", ui="display"),
          C("send_count", "NUMBER(3)", default="0", req=True, ui="display"),
          C("last_sent_at", "TIMESTAMP", ui="display")])

ent("SAAS_USER_SESSIONS", SYSTEM, "session_row_id", group="Identity", audit=False,
    status_values=("ACTIVE", "REVOKED", "ENDED"), global_uniques=[("apex_session_id",)],
    indexes=[("user_id", "status")],
    comment="Server-side workspace context per APEX session. The only trusted source of tenant/company/branch.",
    cols=[C("apex_session_id", "NUMBER", req=True),
          C("app_id", "NUMBER"),
          C("user_id", "NUMBER", req=True, fk="SAAS_USERS"),
          C("tenant_id", "NUMBER", fk="SAAS_TENANTS", on_delete="SET NULL"),
          C("company_id", "NUMBER"), C("branch_id", "NUMBER"),
          C("created_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True),
          C("last_seen_at", "TIMESTAMP"),
          C("revoked_at", "TIMESTAMP"), C("revoke_reason", "VARCHAR2(200 CHAR)"),
          C("ip_hash", "RAW(32)"), C("user_agent", "VARCHAR2(400 CHAR)")])

ent("SAAS_PENDING_REGISTRATIONS", SYSTEM, "pending_id", group="Identity", audit=False,
    status_values=("DRAFT", "OTP_SENT", "VERIFIED", "PROVISIONED", "EXPIRED", "CANCELLED"), status_default="DRAFT",
    global_uniques=[("provisioning_key",)], indexes=[("apex_session_id",), ("email_canonical",), ("expires_at",)],
    comment="Registration wizard state. No workspace is created before email verification.",
    cols=[C("apex_session_id", "NUMBER", req=True),
          C("email", "VARCHAR2(320 CHAR)"), C("email_canonical", "VARCHAR2(320 CHAR)"),
          C("full_name", "VARCHAR2(200 CHAR)"),
          C("password_hash", "VARCHAR2(400 CHAR)", sensitive=True),
          C("org_name", "VARCHAR2(200 CHAR)"), C("company_name", "VARCHAR2(200 CHAR)"),
          C("country_code", "CHAR(2 CHAR)"), C("industry_code", "VARCHAR2(40 CHAR)"),
          C("business_size", "VARCHAR2(20 CHAR)"), C("language_code", "VARCHAR2(20 CHAR)"),
          C("mobile", "VARCHAR2(40 CHAR)"),
          C("terms_accepted_at", "TIMESTAMP"), C("privacy_accepted_at", "TIMESTAMP"),
          C("terms_version", "VARCHAR2(20 CHAR)"),
          C("existing_account", "VARCHAR2(1 CHAR)", default="'N'", req=True),
          C("current_step", "NUMBER(2)", default="1", req=True),
          C("expires_at", "TIMESTAMP", req=True),
          C("verified_at", "TIMESTAMP"),
          C("provisioning_key", "VARCHAR2(64 CHAR)"),
          C("provisioned_tenant_id", "NUMBER"), C("provisioned_user_id", "NUMBER"),
          C("ip_hash", "RAW(32)"),
          C("created_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True)])

ent("SAAS_CAPTCHA_CHALLENGES", SYSTEM, "challenge_id", group="Identity", audit=False, pk_type="RAW(16)", natural_pk=True,
    status_values=("ISSUED", "PASSED", "FAILED", "EXPIRED", "CONSUMED", "SUPERSEDED"), status_default="ISSUED",
    indexes=[("apex_session_id", "purpose"), ("expires_at",)],
    comment="Server-side CAPTCHA challenges. Only an HMAC of the answer is stored; the rendered image is purged after use.",
    cols=[C("challenge_id", "RAW(16)", req=True),
          C("purpose", "VARCHAR2(30 CHAR)", req=True, values=V("LOGIN", "REGISTER", "FORGOT_PASSWORD", "TEST")),
          C("mode_code", "VARCHAR2(12 CHAR)", req=True, default="'IMAGE'", values=V("IMAGE", "ACCESSIBLE")),
          C("apex_session_id", "NUMBER", req=True),
          C("answer_hash", "RAW(32)", req=True, sensitive=True),
          C("image_blob", "BLOB", sensitive=True),
          C("prompt_text", "VARCHAR2(400 CHAR)"),
          C("attempts", "NUMBER(3)", default="0", req=True),
          C("max_attempts", "NUMBER(3)", req=True),
          C("issued_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True),
          C("expires_at", "TIMESTAMP", req=True),
          C("passed_at", "TIMESTAMP"), C("consumed_at", "TIMESTAMP"),
          C("ip_hash", "RAW(32)")])

ent("SAAS_OTP_CHALLENGES", SYSTEM, "otp_id", group="Identity", audit=False,
    status_values=("ISSUED", "VERIFIED", "FAILED", "EXPIRED", "SUPERSEDED", "CONSUMED"), status_default="ISSUED",
    indexes=[("purpose", "subject_ref"), ("email_hash", "issued_at"), ("expires_at",)],
    comment="Email OTP challenges. Only a keyed HMAC of the code is stored.",
    cols=[C("purpose", "VARCHAR2(30 CHAR)", req=True, values=V("REGISTRATION", "PASSWORD_RESET", "TEST")),
          C("subject_ref", "NUMBER", req=True),
          C("apex_session_id", "NUMBER", req=True),
          C("email_hash", "RAW(32)", req=True),
          C("code_hash", "RAW(32)", req=True, sensitive=True),
          C("attempts", "NUMBER(3)", default="0", req=True),
          C("max_attempts", "NUMBER(3)", req=True),
          C("issued_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True),
          C("expires_at", "TIMESTAMP", req=True),
          C("verified_at", "TIMESTAMP"), C("consumed_at", "TIMESTAMP"),
          C("email_id", "NUMBER")])

ent("SAAS_PASSWORD_RESET", SYSTEM, "reset_id", group="Identity", audit=False,
    status_values=("OTP_PENDING", "AUTHORIZED", "COMPLETED", "EXPIRED", "CANCELLED"), status_default="OTP_PENDING",
    indexes=[("apex_session_id",), ("user_id",)],
    comment="Password reset flow. Unknown emails create a decoy row (user_id null) so responses are identical.",
    cols=[C("user_id", "NUMBER", fk="SAAS_USERS", on_delete="CASCADE"),
          C("email_hash", "RAW(32)", req=True),
          C("apex_session_id", "NUMBER", req=True),
          C("requested_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True),
          C("authorized_at", "TIMESTAMP"),
          C("auth_expires_at", "TIMESTAMP"),
          C("completed_at", "TIMESTAMP"),
          C("ip_hash", "RAW(32)")])

ent("SAAS_LOGIN_HISTORY", SYSTEM, "login_id", group="Identity", audit=False, status_values=None,
    indexes=[("user_id", "occurred_at"), ("tenant_id", "occurred_at"), ("occurred_at",)],
    comment="Authentication events. IP addresses are stored hashed plus a privacy-masked display form.",
    cols=[C("user_id", "NUMBER"), C("tenant_id", "NUMBER"),
          C("email_hash", "RAW(32)"),
          C("event_type", "VARCHAR2(20 CHAR)", req=True,
            values=V("SUCCESS", "FAILURE", "LOCKED", "LOGOUT", "CAPTCHA_FAIL", "THROTTLED", "SESSION_REVOKED")),
          C("failure_reason", "VARCHAR2(60 CHAR)"),
          C("occurred_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True),
          C("ip_hash", "RAW(32)"), C("ip_masked", "VARCHAR2(60 CHAR)"),
          C("user_agent", "VARCHAR2(400 CHAR)"),
          C("apex_session_id", "NUMBER")])

ent("SAAS_PLATFORM_ADMINS", PLATFORM, "admin_id", group="Identity", resource="PLT.SECURITY", label="Platform Administrator",
    global_uniques=[("user_id",)], comment="Platform operators. Independent of tenant administration.",
    cols=[C("user_id", "NUMBER", req=True, fk="SAAS_USERS", lov="USERS"),
          C("admin_role", "VARCHAR2(20 CHAR)", req=True, values=V("SUPER_ADMIN", "SUPPORT", "BILLING", "READ_ONLY")),
          C("mfa_required", "VARCHAR2(1 CHAR)", default="'Y'", req=True, values=V("Y", "N")),
          C("granted_by", "VARCHAR2(255 CHAR)")])

ent("SAAS_ADMIN_INIT_TOKENS", SYSTEM, "token_id", group="Identity", audit=False,
    status_values=("ISSUED", "USED", "EXPIRED"), status_default="ISSUED",
    comment="One-time platform administrator initialization tokens (hash only).",
    cols=[C("email", "VARCHAR2(320 CHAR)", req=True), C("token_hash", "RAW(32)", req=True, sensitive=True),
          C("issued_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True),
          C("expires_at", "TIMESTAMP", req=True), C("used_at", "TIMESTAMP")])

ent("SAAS_SUPPORT_ACCESS", PLATFORM, "grant_id", group="Identity", resource="PLT.SUPPORT", label="Support Access Grant",
    status_values=("REQUESTED", "APPROVED", "REVOKED", "EXPIRED"), status_default="REQUESTED",
    comment="Explicit, scoped, time-limited and audited platform support access to a tenant.",
    cols=[C("tenant_id", "NUMBER", req=True, fk="SAAS_TENANTS", lov="TENANTS", on_delete="CASCADE"),
          C("admin_user_id", "NUMBER", req=True, fk="SAAS_USERS", lov="USERS"),
          C("reason", "VARCHAR2(1000 CHAR)", req=True, ui="textarea"),
          C("access_scope", "VARCHAR2(20 CHAR)", req=True, default="'READ_ONLY'", values=V("READ_ONLY", "CONFIG_EDIT")),
          C("ticket_id", "NUMBER", fk="SAAS_SUPPORT_REQUESTS"),
          C("approved_by", "VARCHAR2(255 CHAR)"),
          C("expires_at", "TIMESTAMP", req=True), C("revoked_at", "TIMESTAMP")])

# =============================================================================
# 4. AUTHORIZATION
# =============================================================================
ent("SAAS_PERMISSIONS", PLATFORM, "permission_code", natural_pk=True, pk_type="VARCHAR2(80 CHAR)", group="Authorization",
    resource="PLT.SETTINGS", label="Permission", status_values=None, global_uniques=[("resource_code", "action_code")],
    comment="Permission catalog: resource x action.",
    cols=[C("permission_code", "VARCHAR2(80 CHAR)", req=True),
          C("resource_code", "VARCHAR2(60 CHAR)", req=True),
          C("action_code", "VARCHAR2(20 CHAR)", req=True,
            values=V("VIEW", "CREATE", "EDIT", "DEACTIVATE", "APPROVE", "EXPORT", "MANAGE", "ADMIN")),
          C("resource_name", "VARCHAR2(200 CHAR)", req=True),
          C("area_code", "VARCHAR2(40 CHAR)", req=True),
          C("is_platform", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N")),
          C("is_sensitive", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N"))])

ent("SAAS_ROLES", TENANT, "role_id", group="Authorization", label="Role", resource="USR.ROLE",
    uniques=[("role_code",)], tenant_nullable=True,
    comment="Roles. tenant_id null rows are platform role templates copied into each tenant at provisioning.",
    cols=[C("role_code", "VARCHAR2(40 CHAR)", req=True, upper=True),
          C("role_name", "VARCHAR2(200 CHAR)", req=True),
          C("scope_level", "VARCHAR2(10 CHAR)", req=True, default="'TENANT'", values=V("TENANT", "COMPANY", "BRANCH"), label="Scope"),
          C("description", "VARCHAR2(1000 CHAR)", ui="textarea"),
          C("is_system", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N"), readonly=True),
          C("is_owner_role", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N"), ui="none")])

ent("SAAS_ROLE_PERMISSIONS", TENANT, "role_permission_id", group="Authorization", label="Role Permission",
    resource="USR.ROLE", uniques=[("role_id", "permission_code")], status_values=None, tenant_nullable=True,
    comment="Permissions granted to a role. Grants are limited to permissions the granting user holds.",
    cols=[C("role_id", "NUMBER", req=True, fk="SAAS_ROLES", on_delete="CASCADE", lov="ROLES", label="Role"),
          C("permission_code", "VARCHAR2(80 CHAR)", req=True, fk="SAAS_PERMISSIONS", lov="TENANT_PERMISSIONS", label="Permission")],
    hook_before_row="if not saas_ctx.is_system then saas_authz.assert_role_perm_change(coalesce(:new.role_id, :old.role_id), coalesce(:new.permission_code, :old.permission_code)); end if;")

ent("SAAS_USER_ROLES", TENANT, "user_role_id", group="Authorization", label="User Role", resource="USR.ROLE_ASSIGN",
    indexes=[("user_id",)],
    comment="Role assignment with optional company/branch scope and validity window.",
    cols=[C("user_id", "NUMBER", req=True, fk="SAAS_USERS", lov="TENANT_USERS"),
          C("role_id", "NUMBER", req=True, fk="SAAS_ROLES", lov="ROLES"),
          C("company_id", "NUMBER", fk="SAAS_COMPANIES", lov="COMPANIES", label="Company (scope)"),
          C("branch_id", "NUMBER", fk="SAAS_BRANCHES", lov="BRANCHES", label="Branch (scope)", cascade_parent="company_id"),
          C("valid_from", "DATE"), C("valid_to", "DATE"),
          C("granted_by", "VARCHAR2(255 CHAR)", ui="display")],
    checks=[("DATES", "valid_to is null or valid_from is null or valid_to >= valid_from")],
    hook_before_row="if (inserting or updating) and not saas_ctx.is_system then saas_authz.assert_can_grant_role(:new.role_id, :new.user_id); :new.granted_by := saas_ctx.app_user; end if;")

ent("SAAS_ACCESS_POLICIES", TENANT, "policy_id", group="Authorization", label="Access Policy", plural="Access Policies",
    resource="USR.POLICY", uniques=[("policy_code",)],
    comment="Deny-style access restrictions evaluated after role permissions.",
    cols=[C("policy_code", "VARCHAR2(40 CHAR)", req=True, upper=True),
          C("policy_name", "VARCHAR2(200 CHAR)", req=True),
          C("policy_type", "VARCHAR2(20 CHAR)", req=True, values=V("DENY_RESOURCE", "DENY_EXPORT", "READ_ONLY")),
          C("target_type", "VARCHAR2(10 CHAR)", req=True, values=V("USER", "ROLE")),
          C("target_user_id", "NUMBER", fk="SAAS_USERS", lov="TENANT_USERS"),
          C("target_role_id", "NUMBER", fk="SAAS_ROLES", lov="ROLES"),
          C("resource_code", "VARCHAR2(60 CHAR)", lov="RESOURCES"),
          C("valid_from", "DATE"), C("valid_to", "DATE"),
          C("description", "VARCHAR2(1000 CHAR)", ui="textarea", report=False)],
    checks=[("TARGET", "(target_type='USER' and target_user_id is not null) or (target_type='ROLE' and target_role_id is not null)")])

# =============================================================================
# 5. SUBSCRIPTIONS
# =============================================================================
ent("SAAS_PLANS", PLATFORM, "plan_id", group="Subscription", label="Subscription Plan", resource="PLT.PLANS",
    global_uniques=[("plan_code",)], comment="Subscription plans. Prices, limits and features are versioned in child tables.",
    cols=[C("plan_code", "VARCHAR2(30 CHAR)", req=True, upper=True),
          C("plan_name", "VARCHAR2(100 CHAR)", req=True),
          C("plan_type", "VARCHAR2(10 CHAR)", req=True, values=V("FREE", "TRIAL", "PAID", "CUSTOM")),
          C("tagline", "VARCHAR2(300 CHAR)"),
          C("description", "VARCHAR2(2000 CHAR)", ui="textarea", report=False),
          C("display_order", "NUMBER(5)", default="100", req=True),
          C("is_public", "VARCHAR2(1 CHAR)", default="'Y'", req=True, values=V("Y", "N")),
          C("highlight_label", "VARCHAR2(40 CHAR)"),
          C("trial_days", "NUMBER(4)")])

ent("SAAS_PLAN_PRICES", PLATFORM, "price_id", group="Subscription", label="Plan Price", resource="PLT.PLANS",
    global_uniques=[("plan_id", "billing_period", "currency_code", "version_no")],
    status_values=("DRAFT", "ACTIVE", "RETIRED"),
    comment="Versioned prices. Subscriptions keep the price_id they were sold at, so price changes never alter contracts.",
    checks=[("AMOUNT", "amount is null or amount >= 0"), ("CUSTOM", "is_custom = 'Y' or amount is not null")],
    cols=[C("plan_id", "NUMBER", req=True, fk="SAAS_PLANS", lov="PLANS"),
          C("version_no", "NUMBER(5)", req=True, default="1"),
          C("billing_period", "VARCHAR2(10 CHAR)", req=True, values=V("MONTHLY", "YEARLY", "NONE")),
          C("currency_code", "CHAR(3 CHAR)", req=True, default="'USD'", fk="CFG_CURRENCIES"),
          C("amount", "NUMBER(12,2)"),
          C("is_custom", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N")),
          C("effective_from", "DATE", req=True), C("effective_to", "DATE")])

ent("SAAS_PLAN_LIMITS", PLATFORM, "plan_limit_id", group="Subscription", label="Plan Limit", resource="PLT.PLANS",
    global_uniques=[("plan_id", "limit_code", "version_no")], status_values=None,
    comment="Resource limits per plan version. NULL limit_value = unlimited/custom.",
    cols=[C("plan_id", "NUMBER", req=True, fk="SAAS_PLANS", lov="PLANS"),
          C("version_no", "NUMBER(5)", req=True, default="1"),
          C("limit_code", "VARCHAR2(30 CHAR)", req=True,
            values=V("COMPANIES", "BRANCHES", "USERS", "PRODUCTS", "CUSTOMERS", "SUPPLIERS", "MONTHLY_TXN", "LIFETIME_TXN", "STORAGE_MB")),
          C("limit_value", "NUMBER(14)")])

ent("SAAS_FEATURES", PLATFORM, "feature_code", natural_pk=True, pk_type="VARCHAR2(40 CHAR)", group="Subscription",
    label="Feature", resource="PLT.PLANS", status_values=None,
    comment="Feature catalog. release_status prevents advertising unreleased modules.",
    cols=[C("feature_code", "VARCHAR2(40 CHAR)", req=True, upper=True),
          C("feature_name", "VARCHAR2(200 CHAR)", req=True),
          C("module_code", "VARCHAR2(30 CHAR)", fk="SAAS_MODULES"),
          C("release_status", "VARCHAR2(12 CHAR)", req=True, default="'RELEASED'", values=V("RELEASED", "PLANNED", "DISABLED")),
          C("description", "VARCHAR2(1000 CHAR)"),
          C("display_order", "NUMBER(5)", default="100", req=True)])

ent("SAAS_PLAN_FEATURES", PLATFORM, "plan_feature_id", group="Subscription", label="Plan Feature", resource="PLT.PLANS",
    global_uniques=[("plan_id", "feature_code")], status_values=None,
    cols=[C("plan_id", "NUMBER", req=True, fk="SAAS_PLANS", lov="PLANS"),
          C("feature_code", "VARCHAR2(40 CHAR)", req=True, fk="SAAS_FEATURES"),
          C("included", "VARCHAR2(1 CHAR)", default="'Y'", req=True, values=V("Y", "N")),
          C("note", "VARCHAR2(200 CHAR)")])

ent("SAAS_SUBSCRIPTIONS", TENANT, "subscription_id", group="Subscription", label="Subscription", resource="SUB.SUBSCRIPTION",
    status_values=("TRIAL", "ACTIVE", "READ_ONLY", "EXPIRED", "SUSPENDED", "CANCELLED", "SUPERSEDED"), status_default="ACTIVE",
    indexes=[("status", "end_date")], trigger=False,
    comment="Tenant subscriptions. Exactly one current row per tenant (function-based unique index).",
    cols=[C("plan_id", "NUMBER", req=True, fk="SAAS_PLANS"),
          C("price_id", "NUMBER", fk="SAAS_PLAN_PRICES"),
          C("limits_version", "NUMBER(5)", default="1", req=True),
          C("billing_period", "VARCHAR2(10 CHAR)", values=V("MONTHLY", "YEARLY", "NONE"), default="'NONE'", req=True),
          C("start_date", "DATE", req=True), C("end_date", "DATE"),
          C("grace_end_date", "DATE"),
          C("is_current", "VARCHAR2(1 CHAR)", default="'Y'", req=True, values=V("Y", "N")),
          C("auto_renew", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N")),
          C("cancelled_at", "TIMESTAMP"),
          C("source", "VARCHAR2(20 CHAR)", default="'SIGNUP'", values=V("SIGNUP", "UPGRADE", "DOWNGRADE", "ADMIN", "RENEWAL", "EXPIRY"))])

ent("SAAS_USAGE", TENANT, "usage_id", group="Subscription", label="Usage Counter", resource="SUB.USAGE",
    uniques=[("metric_code", "period_key")], status_values=None, trigger=False, audit=False,
    comment="Metered counters (transactions, storage). Record counts are measured live from the owning tables.",
    cols=[C("metric_code", "VARCHAR2(30 CHAR)", req=True),
          C("period_key", "VARCHAR2(10 CHAR)", req=True),
          C("used_value", "NUMBER(18)", default="0", req=True),
          C("updated_at", "TIMESTAMP")])

ent("SAAS_TRIAL_HISTORY", SYSTEM, "trial_id", group="Subscription", audit=False,
    status_values=("ACTIVE", "EXPIRED", "CONVERTED", "DOWNGRADED", "DATA_DELETED"),
    indexes=[("email_key",), ("user_id",)],
    comment="Minimum trial eligibility history. Survives tenant deletion (tenant reference set to null).",
    cols=[C("user_id", "NUMBER", fk="SAAS_USERS", on_delete="SET NULL"),
          C("email_key", "RAW(32)", req=True),
          C("tenant_id", "NUMBER", fk="SAAS_TENANTS", on_delete="SET NULL"),
          C("activated_at", "TIMESTAMP", req=True), C("expires_at", "TIMESTAMP", req=True),
          C("converted_at", "TIMESTAMP"), C("converted_plan_code", "VARCHAR2(30 CHAR)"),
          C("data_deleted_at", "TIMESTAMP"),
          C("abuse_flags", "VARCHAR2(400 CHAR)")])

ent("SAAS_ADDONS", PLATFORM, "addon_id", group="Subscription", label="Add-on", resource="PLT.PLANS",
    global_uniques=[("addon_code",)], status_values=("DRAFT", "ACTIVE", "RETIRED"), status_default="DRAFT",
    comment="Purchasable add-ons (architecture only; not sold in Phase 01).",
    cols=[C("addon_code", "VARCHAR2(30 CHAR)", req=True, upper=True), C("addon_name", "VARCHAR2(200 CHAR)", req=True),
          C("limit_code", "VARCHAR2(30 CHAR)"), C("limit_increment", "NUMBER(14)"),
          C("monthly_price", "NUMBER(12,2)"), C("currency_code", "CHAR(3 CHAR)", default="'USD'", fk="CFG_CURRENCIES")])

ent("SAAS_COUPONS", PLATFORM, "coupon_id", group="Subscription", label="Coupon", resource="PLT.PLANS",
    global_uniques=[("coupon_code",)], status_values=("DRAFT", "ACTIVE", "EXPIRED", "DISABLED"), status_default="DRAFT",
    comment="Coupon architecture (disabled in Phase 01). No public discounts are shown.",
    checks=[("PCT", "percent_off is null or percent_off between 0 and 100")],
    cols=[C("coupon_code", "VARCHAR2(40 CHAR)", req=True, upper=True), C("description", "VARCHAR2(400 CHAR)"),
          C("percent_off", "NUMBER(5,2)"), C("valid_from", "DATE"), C("valid_to", "DATE"),
          C("max_redemptions", "NUMBER(9)"), C("redemptions", "NUMBER(9)", default="0", req=True)])

ent("SAAS_PAYMENT_PROVIDERS", PLATFORM, "provider_code", natural_pk=True, pk_type="VARCHAR2(30 CHAR)", group="Subscription",
    label="Payment Provider", resource="PLT.BILLING", status_values=("NOT_CONFIGURED", "SANDBOX", "LIVE_DISABLED", "LIVE"),
    status_default="NOT_CONFIGURED",
    checks=[("NOLIVE", "status <> 'LIVE'")],
    comment="Payment provider integration status. LIVE is blocked by a check constraint until separately approved.",
    cols=[C("provider_code", "VARCHAR2(30 CHAR)", req=True, upper=True), C("provider_name", "VARCHAR2(100 CHAR)", req=True),
          C("credential_ref", "VARCHAR2(200 CHAR)", label="APEX Web Credential Static ID"),
          C("notes", "VARCHAR2(1000 CHAR)")])

ent("SAAS_PAYMENTS", TENANT, "payment_id", group="Subscription", label="Payment", resource="SUB.BILLING", trigger=False,
    status_values=("PENDING", "SUCCEEDED", "FAILED", "REFUNDED", "CANCELLED"), status_default="PENDING",
    comment="Payment records from a provider. No raw card data is ever stored.",
    cols=[C("invoice_id", "NUMBER", fk="SAAS_BILLING_INVOICES"), C("provider_code", "VARCHAR2(30 CHAR)", fk="SAAS_PAYMENT_PROVIDERS"),
          C("provider_ref", "VARCHAR2(200 CHAR)"), C("amount", "NUMBER(12,2)", req=True), C("currency_code", "CHAR(3 CHAR)", req=True),
          C("paid_at", "TIMESTAMP"), C("method_summary", "VARCHAR2(60 CHAR)")])

ent("SAAS_PAYMENT_EVENTS", SYSTEM, "event_id", group="Subscription", audit=False, status_values=("RECEIVED", "PROCESSED", "REJECTED"),
    status_default="RECEIVED", global_uniques=[("provider_code", "provider_event_id")],
    comment="Idempotent provider webhook events (signature verified before processing).",
    cols=[C("provider_code", "VARCHAR2(30 CHAR)", req=True), C("provider_event_id", "VARCHAR2(200 CHAR)", req=True),
          C("event_type", "VARCHAR2(100 CHAR)"), C("tenant_id", "NUMBER"),
          C("received_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True),
          C("payload_digest", "RAW(32)")])

ent("SAAS_BILLING_INVOICES", TENANT, "invoice_id", group="Subscription", label="Billing Invoice", resource="SUB.BILLING",
    trigger=False, uniques=[("invoice_no",)],
    status_values=("DRAFT", "ISSUED", "PAID", "VOID"), status_default="DRAFT",
    comment="Subscription invoices. Phase 01 issues none (live payments disabled).",
    cols=[C("invoice_no", "VARCHAR2(40 CHAR)", req=True), C("subscription_id", "NUMBER", fk="SAAS_SUBSCRIPTIONS"),
          C("period_start", "DATE"), C("period_end", "DATE"),
          C("amount", "NUMBER(12,2)", req=True), C("currency_code", "CHAR(3 CHAR)", req=True),
          C("issued_at", "TIMESTAMP"), C("pdf_blob", "BLOB"), C("pdf_mime", "VARCHAR2(60 CHAR)")])

# =============================================================================
# 6. COMMUNICATION
# =============================================================================
ent("SAAS_EMAIL_TEMPLATES", PLATFORM, "template_id", group="Communication", label="Email Template", resource="PLT.EMAIL",
    global_uniques=[("template_code", "language_code", "version_no")], status_values=("DRAFT", "ACTIVE", "RETIRED"),
    comment="Platform-authored email templates. Only #PLACEHOLDER# substitution with escaping; no code execution.",
    cols=[C("template_code", "VARCHAR2(40 CHAR)", req=True, upper=True),
          C("language_code", "VARCHAR2(20 CHAR)", req=True, default="'en'", fk="CFG_LANGUAGES"),
          C("version_no", "NUMBER(5)", req=True, default="1"),
          C("template_name", "VARCHAR2(200 CHAR)", req=True),
          C("category", "VARCHAR2(30 CHAR)", req=True, values=V("SECURITY", "ACCOUNT", "SUBSCRIPTION", "LIFECYCLE", "SUPPORT", "TEAM")),
          C("subject", "VARCHAR2(300 CHAR)", req=True),
          C("heading", "VARCHAR2(300 CHAR)"),
          C("body_html", "CLOB", req=True, ui="textarea", report=False),
          C("body_text", "CLOB", req=True, ui="textarea", report=False),
          C("cta_label", "VARCHAR2(100 CHAR)"),
          C("is_sensitive", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N"))])

ent("SAAS_EMAIL_QUEUE", SYSTEM, "email_id", group="Communication", audit=False,
    status_values=("QUEUED", "SENDING", "HANDED_OFF", "SIMULATED", "FAILED", "CANCELLED"), status_default="QUEUED",
    global_uniques=[("idempotency_key",)], indexes=[("status", "next_attempt_at"), ("tenant_id", "created_at")],
    comment="Outbound email queue. Sensitive bodies are AES-256 encrypted and purged after hand-off or expiry.",
    cols=[C("idempotency_key", "VARCHAR2(100 CHAR)", req=True),
          C("template_code", "VARCHAR2(40 CHAR)", req=True),
          C("language_code", "VARCHAR2(20 CHAR)", default="'en'", req=True),
          C("tenant_id", "NUMBER"), C("user_id", "NUMBER"),
          C("to_address", "VARCHAR2(320 CHAR)", req=True),
          C("subject", "VARCHAR2(300 CHAR)", req=True),
          C("body_html_enc", "BLOB", sensitive=True), C("body_text_enc", "BLOB", sensitive=True),
          C("contains_secret", "VARCHAR2(1 CHAR)", default="'N'", req=True),
          C("priority", "NUMBER(2)", default="5", req=True),
          C("attempts", "NUMBER(3)", default="0", req=True),
          C("max_attempts", "NUMBER(3)", default="5", req=True),
          C("next_attempt_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True),
          C("expires_at", "TIMESTAMP"),
          C("provider_code", "VARCHAR2(30 CHAR)"), C("provider_ref", "VARCHAR2(100 CHAR)"),
          C("last_error", "VARCHAR2(1000 CHAR)"),
          C("created_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True),
          C("handed_off_at", "TIMESTAMP"), C("purged_at", "TIMESTAMP")])

ent("SAAS_EMAIL_LOGS", SYSTEM, "log_id", group="Communication", audit=False, status_values=None,
    indexes=[("email_id",)], comment="Email lifecycle events (never message bodies).",
    cols=[C("email_id", "NUMBER", req=True, fk="SAAS_EMAIL_QUEUE", on_delete="CASCADE"),
          C("event_type", "VARCHAR2(30 CHAR)", req=True),
          C("detail", "VARCHAR2(1000 CHAR)"),
          C("logged_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True)])

ent("SAAS_NOTIFICATION_SETTINGS", TENANT, "notif_setting_id", group="Communication", label="Notification Setting",
    resource="SYS.NOTIFICATION", uniques=[("event_code", "channel_code")],
    comment="Which events notify whom, through which channel and template.",
    cols=[C("event_code", "VARCHAR2(40 CHAR)", req=True, lov="NOTIFICATION_EVENTS", label="Notification Event"),
          C("recipient_type", "VARCHAR2(20 CHAR)", req=True, values=V("OWNER", "ADMINS", "ROLE", "USER", "ACTOR")),
          C("recipient_role_id", "NUMBER", fk="SAAS_ROLES", lov="ROLES"),
          C("recipient_user_id", "NUMBER", fk="SAAS_USERS", lov="TENANT_USERS"),
          C("channel_code", "VARCHAR2(10 CHAR)", req=True, values=V("EMAIL", "IN_APP"), label="Delivery Channel"),
          C("template_code", "VARCHAR2(40 CHAR)", lov="EMAIL_TEMPLATES"),
          C("frequency", "VARCHAR2(20 CHAR)", req=True, default="'IMMEDIATE'", values=V("IMMEDIATE", "DAILY_DIGEST", "WEEKLY_DIGEST"))])

ent("SAAS_NOTIFICATIONS", SYSTEM, "notification_id", group="Communication", audit=False, status_values=None,
    indexes=[("user_id", "read_at")], comment="In-app notification center items.",
    cols=[C("tenant_id", "NUMBER", fk="SAAS_TENANTS", on_delete="CASCADE"),
          C("user_id", "NUMBER", req=True, fk="SAAS_USERS", on_delete="CASCADE"),
          C("category", "VARCHAR2(30 CHAR)", req=True),
          C("severity", "VARCHAR2(10 CHAR)", default="'INFO'", req=True, values=V("INFO", "SUCCESS", "WARNING", "DANGER")),
          C("title", "VARCHAR2(200 CHAR)", req=True), C("body", "VARCHAR2(1000 CHAR)"),
          C("link_page", "NUMBER"),
          C("created_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True),
          C("read_at", "TIMESTAMP")])

# =============================================================================
# 7. RETENTION, SECURITY AND AUDIT
# =============================================================================
ent("SAAS_ACTIVITY_LOG", SYSTEM, "activity_id", group="Audit", audit=False, status_values=None,
    indexes=[("tenant_id", "occurred_at"), ("user_id", "occurred_at")],
    comment="Genuine authenticated user activity (used for inactivity policies).",
    cols=[C("tenant_id", "NUMBER"), C("company_id", "NUMBER"), C("user_id", "NUMBER"),
          C("activity_type", "VARCHAR2(30 CHAR)", req=True),
          C("page_id", "NUMBER"), C("description", "VARCHAR2(1000 CHAR)"),
          C("occurred_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True)])

ent("SAAS_AUDIT_LOG", SYSTEM, "audit_id", group="Audit", audit=False, status_values=None,
    indexes=[("tenant_id", "performed_at"), ("entity_name", "entity_id")],
    comment="Row-level change audit written by generated triggers. Sensitive columns are never recorded.",
    cols=[C("tenant_id", "NUMBER"), C("company_id", "NUMBER"), C("branch_id", "NUMBER"),
          C("entity_name", "VARCHAR2(128 CHAR)", req=True),
          C("entity_id", "VARCHAR2(100 CHAR)", req=True),
          C("operation", "VARCHAR2(1 CHAR)", req=True, values=V("I", "U", "D")),
          C("changed_fields", "CLOB", check="changed_fields is json"),
          C("performed_by", "VARCHAR2(255 CHAR)", req=True),
          C("performed_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True),
          C("apex_session_id", "NUMBER")])

ent("SAAS_SECURITY_EVENTS", SYSTEM, "event_id", group="Audit", audit=False,
    status_values=("OPEN", "ACKNOWLEDGED", "RESOLVED"), status_default="OPEN",
    indexes=[("tenant_id", "occurred_at"), ("occurred_at",)],
    comment="Security events (lockouts, replay attempts, privilege escalation attempts, abuse signals).",
    cols=[C("tenant_id", "NUMBER"), C("user_id", "NUMBER"),
          C("event_type", "VARCHAR2(40 CHAR)", req=True),
          C("severity", "VARCHAR2(10 CHAR)", req=True, default="'INFO'", values=V("INFO", "LOW", "MEDIUM", "HIGH", "CRITICAL")),
          C("detail", "VARCHAR2(2000 CHAR)"),
          C("ip_hash", "RAW(32)"),
          C("occurred_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True)])

ent("SAAS_RETENTION_POLICY", PLATFORM, "policy_step_id", group="Retention", label="Retention Policy Step",
    resource="PLT.RETENTION", global_uniques=[("policy_code", "day_offset", "action_code")],
    comment="Configurable lifecycle schedules (trial expiry, free inactivity). Day offsets are relative to the policy anchor.",
    cols=[C("policy_code", "VARCHAR2(30 CHAR)", req=True, values=V("TRIAL_EXPIRY", "FREE_INACTIVITY")),
          C("day_offset", "NUMBER(5)", req=True),
          C("action_code", "VARCHAR2(30 CHAR)", req=True,
            values=V("EMAIL", "EXPIRE_TRIAL", "READ_ONLY", "SUSPEND", "DELETION_WARNING", "FINAL_WARNING", "DELETION_ELIGIBLE")),
          C("template_code", "VARCHAR2(40 CHAR)"),
          C("description", "VARCHAR2(400 CHAR)")])

ent("SAAS_POLICY_EXECUTIONS", SYSTEM, "execution_id", group="Retention", audit=False, status_values=None,
    global_uniques=[("tenant_id", "policy_step_id", "cycle_key")],
    comment="Idempotency record: each policy step runs at most once per tenant per lifecycle cycle.",
    cols=[C("tenant_id", "NUMBER", req=True, fk="SAAS_TENANTS", on_delete="CASCADE"),
          C("policy_step_id", "NUMBER", req=True, fk="SAAS_RETENTION_POLICY"),
          C("cycle_key", "VARCHAR2(40 CHAR)", req=True),
          C("executed_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True),
          C("result", "VARCHAR2(400 CHAR)")])

ent("SAAS_DELETION_QUEUE", PLATFORM, "deletion_id", group="Retention", label="Deletion Request", resource="PLT.RETENTION",
    status_values=("PENDING_REVIEW", "DRY_RUN_DONE", "APPROVED", "EXECUTING", "COMPLETED", "CANCELLED", "BLOCKED"),
    status_default="PENDING_REVIEW", indexes=[("tenant_id",)],
    comment="Protected deletion queue. Execution requires a dry-run, explicit approval and the destructive-jobs switch.",
    cols=[C("tenant_id", "NUMBER", fk="SAAS_TENANTS", on_delete="SET NULL", lov="TENANTS"),
          C("tenant_ref", "VARCHAR2(100 CHAR)", req=True),
          C("reason_code", "VARCHAR2(30 CHAR)", req=True, values=V("TRIAL_EXPIRED", "FREE_INACTIVE", "CUSTOMER_REQUEST", "ADMIN")),
          C("eligible_at", "TIMESTAMP", req=True),
          C("dry_run_report", "CLOB", ui="textarea", check="dry_run_report is json"),
          C("dry_run_at", "TIMESTAMP"),
          C("approved_by", "VARCHAR2(255 CHAR)"), C("approved_at", "TIMESTAMP"),
          C("executed_at", "TIMESTAMP"), C("blocked_reason", "VARCHAR2(400 CHAR)")])

ent("SAAS_DELETION_HISTORY", SYSTEM, "history_id", group="Retention", audit=False, status_values=None,
    comment="Permanent record of completed deletions (counts only, no business data).",
    cols=[C("deletion_id", "NUMBER"), C("tenant_ref", "VARCHAR2(100 CHAR)", req=True),
          C("deleted_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True),
          C("rows_deleted", "CLOB", check="rows_deleted is json"), C("performed_by", "VARCHAR2(255 CHAR)", req=True)])

ent("SAAS_ABUSE_EVENTS", SYSTEM, "abuse_id", group="Retention", audit=False,
    status_values=("NEW", "REVIEWED", "DISMISSED", "ACTIONED"), status_default="NEW",
    indexes=[("occurred_at",), ("subject_hash",)],
    comment="Registration and trial abuse signals. Signals are reviewed, not used alone to block customers.",
    cols=[C("event_type", "VARCHAR2(30 CHAR)", req=True,
            values=V("DISPOSABLE_EMAIL", "RATE_LIMIT", "REGISTER_RATE_LIMIT", "RESET_RATE_LIMIT", "OTP_DAILY_LIMIT",
                     "REGISTER_EXISTING_EMAIL", "REPEAT_TRIAL", "HONEYPOT", "CAPTCHA_BURST", "OTP_BURST", "SUSPICIOUS_TIMING")),
          C("subject_hash", "RAW(32)"), C("ip_hash", "RAW(32)"),
          C("score", "NUMBER(5)", default="1", req=True),
          C("detail", "VARCHAR2(1000 CHAR)"),
          C("occurred_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True)])

ent("SAAS_RATE_LIMITS", SYSTEM, "rate_id", group="Retention", audit=False, status_values=None,
    global_uniques=[("scope_code", "bucket_key", "window_start")], indexes=[("window_start",)],
    comment="Fixed-window rate limit counters keyed by HMAC of the subject (IP/email).",
    cols=[C("scope_code", "VARCHAR2(30 CHAR)", req=True), C("bucket_key", "RAW(32)", req=True),
          C("window_start", "TIMESTAMP", req=True), C("hit_count", "NUMBER(9)", default="0", req=True)])

ent("SAAS_DISPOSABLE_DOMAINS", PLATFORM, "domain_name", natural_pk=True, pk_type="VARCHAR2(253 CHAR)", group="Retention",
    label="Disposable Email Domain", resource="PLT.ABUSE", status_values=None,
    comment="Locally maintained disposable email domain list.",
    cols=[C("domain_name", "VARCHAR2(253 CHAR)", req=True, lower=True), C("source", "VARCHAR2(200 CHAR)")])

# =============================================================================
# 8. GLOBAL REFERENCE DATA
# =============================================================================
ent("CFG_COUNTRIES", GLOBAL, "country_code", natural_pk=True, pk_type="CHAR(2 CHAR)", group="Reference",
    label="Country", plural="Countries", resource="REF.COUNTRY", global_uniques=[("iso3_code",)],
    comment="ISO 3166-1 countries.",
    cols=[C("country_code", "CHAR(2 CHAR)", req=True, upper=True, label="ISO Alpha-2"),
          C("iso3_code", "CHAR(3 CHAR)", req=True, upper=True, label="ISO Alpha-3"),
          C("numeric_code", "CHAR(3 CHAR)", label="ISO Numeric"),
          C("country_name", "VARCHAR2(200 CHAR)", req=True),
          C("official_name", "VARCHAR2(300 CHAR)", report=False),
          C("dialing_code", "VARCHAR2(10 CHAR)"),
          C("default_currency", "CHAR(3 CHAR)", fk="CFG_CURRENCIES", lov="CURRENCIES"),
          C("requires_subdivision", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N"), label="State Required"),
          C("postal_code_regex", "VARCHAR2(200 CHAR)", report=False),
          C("measurement_system", "VARCHAR2(10 CHAR)", default="'METRIC'", values=V("METRIC", "IMPERIAL", "US"))])

ent("CFG_SUBDIVISIONS", GLOBAL_EXT, "subdivision_id", group="Reference", label="State / Province",
    plural="States & Provinces", resource="REF.SUBDIVISION", indexes=[("country_code", "subdivision_name")],
    global_uniques=[("tenant_id", "country_code", "subdivision_code")],
    comment="ISO 3166-2 subdivisions plus tenant extensions.",
    cols=[C("country_code", "CHAR(2 CHAR)", req=True, fk="CFG_COUNTRIES", lov="COUNTRIES"),
          C("subdivision_code", "VARCHAR2(10 CHAR)", req=True, upper=True),
          C("subdivision_name", "VARCHAR2(200 CHAR)", req=True, label="State / Province Name"),
          C("subdivision_type", "VARCHAR2(60 CHAR)")])

ent("CFG_CITIES", GLOBAL_EXT, "city_id", group="Reference", label="City", plural="Cities", resource="REF.CITY",
    indexes=[("country_code", "city_name"), ("subdivision_id",)],
    comment="Cities (GeoNames-derived seed) plus tenant extensions. Subdivision is optional.",
    cols=[C("country_code", "CHAR(2 CHAR)", req=True, fk="CFG_COUNTRIES", lov="COUNTRIES"),
          C("subdivision_id", "NUMBER", fk="CFG_SUBDIVISIONS", lov="SUBDIVISIONS", cascade_parent="country_code", label="State / Province"),
          C("city_name", "VARCHAR2(200 CHAR)", req=True),
          C("latitude", "NUMBER(9,6)", check="latitude between -90 and 90"),
          C("longitude", "NUMBER(9,6)", check="longitude between -180 and 180"),
          C("geonames_id", "NUMBER", report=False)])

ent("CFG_REGIONS", GLOBAL_EXT, "region_id", group="Reference", label="Region / Zone", plural="Regions & Zones",
    resource="REF.REGION", global_uniques=[("tenant_id", "region_code")],
    comment="Regions and zones: global (platform) or tenant/company specific.",
    cols=[C("company_id", "NUMBER", lov="COMPANIES", label="Company (optional)"),
          C("region_code", "VARCHAR2(30 CHAR)", req=True, upper=True),
          C("region_name", "VARCHAR2(200 CHAR)", req=True),
          C("parent_region_id", "NUMBER", fk="CFG_REGIONS", lov="REGIONS", label="Parent Region"),
          C("description", "VARCHAR2(1000 CHAR)", ui="textarea", report=False)],
    hook_decl="type t_ids is table of number index by pls_integer; g_ids t_ids;",
    hook_collect="if :new.parent_region_id is not null then g_ids(g_ids.count+1) := :new.region_id; end if;",
    hook_after_stmt="for i in 1 .. g_ids.count loop saas_util.assert_no_cycle('CFG_REGIONS','REGION_ID','PARENT_REGION_ID', g_ids(i)); end loop; g_ids.delete;")

ent("CFG_REGION_LOCATIONS", GLOBAL_EXT, "region_location_id", group="Reference", label="Region Location",
    resource="REF.REGION", status_values=None,
    comment="Locations associated with a region (country, state, city or branch).",
    checks=[("ANY", "coalesce(country_code, to_char(subdivision_id), to_char(city_id), to_char(branch_id)) is not null")],
    cols=[C("region_id", "NUMBER", req=True, fk="CFG_REGIONS", on_delete="CASCADE", lov="REGIONS"),
          C("country_code", "CHAR(2 CHAR)", fk="CFG_COUNTRIES", lov="COUNTRIES"),
          C("subdivision_id", "NUMBER", fk="CFG_SUBDIVISIONS", lov="SUBDIVISIONS", cascade_parent="country_code"),
          C("city_id", "NUMBER", fk="CFG_CITIES", lov="CITIES", cascade_parent="country_code"),
          C("branch_id", "NUMBER", lov="BRANCHES")])

ent("CFG_CURRENCIES", GLOBAL, "currency_code", natural_pk=True, pk_type="CHAR(3 CHAR)", group="Reference",
    label="Currency", plural="Currencies", resource="REF.CURRENCY", comment="ISO 4217 currencies.",
    cols=[C("currency_code", "CHAR(3 CHAR)", req=True, upper=True, label="ISO Code"),
          C("numeric_code", "CHAR(3 CHAR)"),
          C("currency_name", "VARCHAR2(200 CHAR)", req=True),
          C("symbol", "VARCHAR2(10 CHAR)"),
          C("minor_units", "NUMBER(1)", req=True, default="2", check="minor_units between 0 and 4", label="Decimal Precision")])

ent("CFG_COMPANY_CURRENCIES", COMPANY, "company_currency_id", group="Reference", label="Company Currency",
    plural="Company Currencies", resource="REF.CURRENCY_MAP", uniques=[("currency_code",)],
    comment="Currencies enabled for a company.",
    cols=[C("currency_code", "CHAR(3 CHAR)", req=True, fk="CFG_CURRENCIES", lov="CURRENCIES"),
          C("is_base", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N"), ui="switch"),
          C("display_decimals", "NUMBER(1)", check="display_decimals between 0 and 6")])

ent("CFG_LANGUAGES", GLOBAL, "language_code", natural_pk=True, pk_type="VARCHAR2(20 CHAR)", group="Reference",
    label="Language", resource="REF.LANGUAGE", comment="Languages (BCP 47). ui_available marks genuinely translated UIs.",
    cols=[C("language_code", "VARCHAR2(20 CHAR)", req=True, lower=True),
          C("locale_code", "VARCHAR2(20 CHAR)", req=True, label="Default Locale"),
          C("language_name", "VARCHAR2(100 CHAR)", req=True),
          C("native_name", "VARCHAR2(100 CHAR)", req=True),
          C("text_direction", "VARCHAR2(3 CHAR)", req=True, default="'LTR'", values=V("LTR", "RTL")),
          C("ui_available", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N"), label="UI Translation Available")])

ent("CFG_TIME_ZONES", GLOBAL, "tz_name", natural_pk=True, pk_type="VARCHAR2(64 CHAR)", group="Reference",
    label="Time Zone", resource="REF.LANGUAGE", comment="IANA time zone identifiers.",
    cols=[C("tz_name", "VARCHAR2(64 CHAR)", req=True, label="IANA Name"),
          C("country_code", "CHAR(2 CHAR)", fk="CFG_COUNTRIES"),
          C("utc_offset", "VARCHAR2(10 CHAR)", label="Standard UTC Offset"),
          C("is_primary", "VARCHAR2(1 CHAR)", req=True, default="'N'", values=V("Y", "N"), label="Primary Zone of Country", ui="switch")])

ent("CFG_UNITS", GLOBAL_EXT, "unit_id", group="Reference", label="Unit of Measurement", plural="Units of Measurement",
    resource="REF.UOM", global_uniques=[("tenant_id", "unit_code")],
    comment="Units of measurement with conversion to the category base unit (value_base = value * factor + offset).",
    checks=[("FACTOR", "conversion_factor > 0")],
    cols=[C("unit_code", "VARCHAR2(20 CHAR)", req=True, upper=True),
          C("unit_name", "VARCHAR2(100 CHAR)", req=True),
          C("category", "VARCHAR2(20 CHAR)", req=True,
            values=V("COUNT", "LENGTH", "MASS", "VOLUME", "AREA", "TIME", "TEMPERATURE", "ENERGY", "DATA")),
          C("symbol", "VARCHAR2(20 CHAR)"),
          C("unit_system", "VARCHAR2(10 CHAR)", default="'METRIC'", values=V("METRIC", "IMPERIAL", "US", "OTHER")),
          C("base_unit_code", "VARCHAR2(20 CHAR)", req=True),
          C("conversion_factor", "NUMBER", req=True, default="1"),
          C("conversion_offset", "NUMBER", default="0", req=True)])

# =============================================================================
# 9. FINANCIAL CONFIGURATION
# =============================================================================
ent("CFG_FINANCIAL_YEARS", COMPANY, "fy_id", group="Financial", label="Financial Year", resource="FIN.YEAR",
    uniques=[("fy_code",)], status_values=("DRAFT", "OPEN", "CLOSED"), status_default="DRAFT",
    checks=[("DATES", "end_date > start_date"), ("LEN", "end_date - start_date <= 550")],
    comment="Financial years per company. Overlapping non-draft years are rejected.",
    cols=[C("fy_code", "VARCHAR2(20 CHAR)", req=True, upper=True, label="Financial Year Code"),
          C("fy_name", "VARCHAR2(100 CHAR)", req=True, label="Name"),
          C("start_date", "DATE", req=True), C("end_date", "DATE", req=True)],
    hook_decl="type t_ids is table of number index by pls_integer; g_ids t_ids;",
    hook_collect="g_ids(g_ids.count+1) := :new.fy_id;",
    hook_after_stmt="for i in 1 .. g_ids.count loop saas_finance.assert_fy_no_overlap(g_ids(i)); end loop; g_ids.delete;")

ent("CFG_ACCOUNTING_PERIODS", COMPANY, "period_id", group="Financial", label="Accounting Period", resource="FIN.PERIOD",
    uniques=[("fy_id", "period_no")], status_values=("OPEN", "CLOSED", "LOCKED"), status_default="OPEN",
    checks=[("DATES", "end_date >= start_date"), ("NO", "period_no between 0 and 99")],
    comment="Accounting periods within a financial year.",
    cols=[C("fy_id", "NUMBER", req=True, fk="CFG_FINANCIAL_YEARS", lov="FIN_YEARS", label="Financial Year"),
          C("period_no", "NUMBER(2)", req=True, label="Period Number"),
          C("period_name", "VARCHAR2(60 CHAR)", req=True),
          C("start_date", "DATE", req=True), C("end_date", "DATE", req=True),
          C("closed_at", "TIMESTAMP", ui="display"), C("closed_by", "VARCHAR2(255 CHAR)", ui="display")],
    hook_before_row="if updating and :old.status <> :new.status then saas_finance.on_period_status_change(:new.period_id, :new.tenant_id, :new.company_id, :old.status, :new.status); if :new.status in ('CLOSED','LOCKED') then :new.closed_at := sys_extract_utc(systimestamp); :new.closed_by := saas_ctx.app_user; end if; end if;")

ent("CFG_PERIOD_CLOSE_HISTORY", SYSTEM, "history_id", group="Financial", audit=False, status_values=None,
    comment="Period open/close history.",
    cols=[C("tenant_id", "NUMBER", req=True), C("company_id", "NUMBER", req=True),
          C("period_id", "NUMBER", req=True, fk="CFG_ACCOUNTING_PERIODS", on_delete="CASCADE"),
          C("from_status", "VARCHAR2(10 CHAR)"), C("to_status", "VARCHAR2(10 CHAR)", req=True),
          C("changed_by", "VARCHAR2(255 CHAR)", req=True),
          C("changed_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True)])

ent("CFG_TAX_CODES", COMPANY, "tax_id", group="Financial", label="Tax Code", resource="FIN.TAX",
    uniques=[("tax_code", "effective_from")],
    checks=[("RATE", "tax_rate between 0 and 100"), ("DATES", "effective_to is null or effective_to >= effective_from")],
    comment="Tax configuration (VAT, GST, Sales Tax, ...). No country's compliance is claimed.",
    cols=[C("country_code", "CHAR(2 CHAR)", req=True, fk="CFG_COUNTRIES", lov="COUNTRIES"),
          C("tax_code", "VARCHAR2(30 CHAR)", req=True, upper=True),
          C("tax_name", "VARCHAR2(200 CHAR)", req=True),
          C("tax_type", "VARCHAR2(20 CHAR)", req=True,
            values=V("VAT", "GST", "SALES_TAX", "WITHHOLDING", "EXCISE", "CUSTOMS", "OTHER")),
          C("tax_rate", "NUMBER(7,4)", req=True, label="Tax Rate (%)"),
          C("effective_from", "DATE", req=True), C("effective_to", "DATE"),
          C("registration_id", "VARCHAR2(60 CHAR)", label="Registration Identifier")])

ent("CFG_EXCHANGE_RATES", COMPANY, "rate_id", group="Financial", label="Exchange Rate", resource="FIN.FX",
    uniques=[("from_currency", "to_currency", "rate_type", "effective_date")],
    checks=[("RATE", "exchange_rate > 0"), ("PAIR", "from_currency <> to_currency")],
    comment="Exchange rates per company, effective-dated.",
    cols=[C("from_currency", "CHAR(3 CHAR)", req=True, fk="CFG_CURRENCIES", lov="CURRENCIES", label="Source Currency"),
          C("to_currency", "CHAR(3 CHAR)", req=True, fk="CFG_CURRENCIES", lov="CURRENCIES", label="Target Currency"),
          C("effective_date", "DATE", req=True),
          C("exchange_rate", "NUMBER(24,10)", req=True),
          C("rate_type", "VARCHAR2(12 CHAR)", req=True, default="'SPOT'", values=V("SPOT", "AVERAGE", "BUDGET", "CORPORATE")),
          C("rate_source", "VARCHAR2(100 CHAR)", label="Source")])

ent("CFG_BANKS", GLOBAL_EXT, "bank_id", group="Financial", label="Bank", resource="FIN.BANK",
    global_uniques=[("tenant_id", "bank_code")],
    comment="Banks and financial institutions (tenant-maintained; platform rows optional).",
    cols=[C("bank_code", "VARCHAR2(30 CHAR)", req=True, upper=True),
          C("bank_name", "VARCHAR2(200 CHAR)", req=True),
          C("country_code", "CHAR(2 CHAR)", req=True, fk="CFG_COUNTRIES", lov="COUNTRIES"),
          C("swift_bic", "VARCHAR2(11 CHAR)", upper=True, label="SWIFT / BIC",
            check="swift_bic is null or regexp_like(swift_bic, '^[A-Z]{4}[A-Z]{2}[A-Z0-9]{2}([A-Z0-9]{3})?$')"),
          C("website", "VARCHAR2(300 CHAR)", ui="url")])

ent("CFG_COMPANY_BANK_ACCOUNTS", COMPANY, "bank_account_id", group="Financial", label="Company Bank Account",
    resource="FIN.BANK_ACCOUNT", uniques=[("account_code",)],
    comment="Company bank accounts. Account number and IBAN are encrypted; only masked values are displayed.",
    cols=[C("account_code", "VARCHAR2(30 CHAR)", req=True, upper=True),
          C("bank_id", "NUMBER", req=True, fk="CFG_BANKS", lov="BANKS"),
          C("bank_branch_name", "VARCHAR2(200 CHAR)", label="Bank Branch"),
          C("bank_branch_address", "VARCHAR2(400 CHAR)", report=False),
          C("account_holder", "VARCHAR2(200 CHAR)", req=True),
          C("account_number_enc", "RAW(256)", sensitive=True, ui="none"),
          C("account_number_masked", "VARCHAR2(40 CHAR)", ui="display", label="Account Number"),
          C("iban_enc", "RAW(256)", sensitive=True, ui="none"),
          C("iban_masked", "VARCHAR2(40 CHAR)", ui="display", label="IBAN"),
          C("currency_code", "CHAR(3 CHAR)", req=True, fk="CFG_CURRENCIES", lov="CURRENCIES"),
          C("account_type", "VARCHAR2(20 CHAR)", values=V("CURRENT", "SAVINGS", "DEPOSIT", "CREDIT_CARD", "OTHER")),
          C("is_primary", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N"), ui="switch")])

# =============================================================================
# 10. WORKFLOW AND APPROVALS
# =============================================================================
ent("CFG_DOCUMENT_TYPES", GLOBAL, "document_type", natural_pk=True, pk_type="VARCHAR2(30 CHAR)", group="Workflow",
    label="Document Type", resource="REF.COUNTRY",
    comment="Business document types available to workflow and numbering.",
    cols=[C("document_type", "VARCHAR2(30 CHAR)", req=True, upper=True),
          C("type_name", "VARCHAR2(100 CHAR)", req=True),
          C("module_code", "VARCHAR2(30 CHAR)", req=True, fk="SAAS_MODULES"),
          C("is_financial", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N"))])

ent("CFG_APPROVAL_WORKFLOWS", COMPANY, "workflow_id", group="Workflow", label="Approval Workflow", resource="WF.WORKFLOW",
    uniques=[("workflow_code",)], checks=[("DATES", "effective_to is null or effective_to >= effective_from")],
    comment="Approval workflow definitions.",
    cols=[C("workflow_code", "VARCHAR2(30 CHAR)", req=True, upper=True),
          C("workflow_name", "VARCHAR2(200 CHAR)", req=True),
          C("document_type", "VARCHAR2(30 CHAR)", req=True, fk="CFG_DOCUMENT_TYPES", lov="DOCUMENT_TYPES"),
          C("branch_id", "NUMBER", fk="SAAS_BRANCHES", lov="BRANCHES", label="Applicable Branch"),
          C("routing_mode", "VARCHAR2(12 CHAR)", req=True, default="'SEQUENTIAL'", values=V("SEQUENTIAL", "PARALLEL")),
          C("allow_self_approval", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("N"), ui="none"),
          C("effective_from", "DATE", req=True), C("effective_to", "DATE")])

ent("CFG_APPROVAL_LEVELS", COMPANY, "level_id", group="Workflow", label="Approval Level", resource="WF.WORKFLOW",
    uniques=[("workflow_id", "level_no")], checks=[("REQ", "required_approvers >= 1")],
    comment="Approval levels of a workflow.",
    cols=[C("workflow_id", "NUMBER", req=True, fk="CFG_APPROVAL_WORKFLOWS", lov="WORKFLOWS", on_delete="CASCADE"),
          C("level_no", "NUMBER(2)", req=True, label="Level Number"),
          C("level_name", "VARCHAR2(100 CHAR)", req=True),
          C("approval_type", "VARCHAR2(12 CHAR)", req=True, default="'ANY_ONE'", values=V("ANY_ONE", "ALL", "MIN_COUNT")),
          C("required_approvers", "NUMBER(3)", req=True, default="1"),
          C("min_amount", "NUMBER(18,2)"), C("max_amount", "NUMBER(18,2)"),
          C("escalation_hours", "NUMBER(5)"),
          C("escalate_to_role_id", "NUMBER", fk="SAAS_ROLES", lov="ROLES", label="Escalate To Role")])

ent("CFG_APPROVAL_LIMITS", COMPANY, "limit_id", group="Workflow", label="Approval Limit", resource="WF.LIMIT",
    checks=[("AMT", "max_amount is null or max_amount >= min_amount"),
            ("WHO", "role_id is not null or user_id is not null"),
            ("DATES", "effective_to is null or effective_to >= effective_from")],
    comment="Amount ranges a role or user may approve, per document type and currency.",
    cols=[C("role_id", "NUMBER", fk="SAAS_ROLES", lov="ROLES"),
          C("user_id", "NUMBER", fk="SAAS_USERS", lov="TENANT_USERS"),
          C("document_type", "VARCHAR2(30 CHAR)", req=True, fk="CFG_DOCUMENT_TYPES", lov="DOCUMENT_TYPES"),
          C("currency_code", "CHAR(3 CHAR)", req=True, fk="CFG_CURRENCIES", lov="CURRENCIES"),
          C("min_amount", "NUMBER(18,2)", req=True, default="0"),
          C("max_amount", "NUMBER(18,2)"),
          C("effective_from", "DATE", req=True), C("effective_to", "DATE")])

ent("CFG_APPROVER_ASSIGNMENTS", COMPANY, "assignment_id", group="Workflow", label="Approver Assignment", resource="WF.APPROVER",
    checks=[("WHO", "(approver_type='ROLE' and role_id is not null) or (approver_type='USER' and user_id is not null)"),
            ("DATES", "valid_to is null or valid_from is null or valid_to >= valid_from")],
    comment="Approvers (role or user) per workflow level.",
    cols=[C("workflow_id", "NUMBER", req=True, fk="CFG_APPROVAL_WORKFLOWS", lov="WORKFLOWS", on_delete="CASCADE"),
          C("level_id", "NUMBER", req=True, fk="CFG_APPROVAL_LEVELS", lov="APPROVAL_LEVELS", cascade_parent="workflow_id", on_delete="CASCADE"),
          C("approver_type", "VARCHAR2(10 CHAR)", req=True, values=V("ROLE", "USER")),
          C("role_id", "NUMBER", fk="SAAS_ROLES", lov="ROLES"),
          C("user_id", "NUMBER", fk="SAAS_USERS", lov="TENANT_USERS"),
          C("branch_id", "NUMBER", fk="SAAS_BRANCHES", lov="BRANCHES", label="Branch Scope"),
          C("valid_from", "DATE"), C("valid_to", "DATE")])

ent("CFG_DELEGATIONS", COMPANY, "delegation_id", group="Workflow", label="Delegation", resource="WF.DELEGATION",
    checks=[("DATES", "end_date >= start_date"), ("SELF", "from_user_id <> to_user_id")],
    comment="Approval delegation. Never grants more than the delegating user holds.",
    cols=[C("from_user_id", "NUMBER", req=True, fk="SAAS_USERS", lov="TENANT_USERS", label="Delegating User"),
          C("to_user_id", "NUMBER", req=True, fk="SAAS_USERS", lov="TENANT_USERS", label="Delegated User"),
          C("document_type", "VARCHAR2(30 CHAR)", fk="CFG_DOCUMENT_TYPES", lov="DOCUMENT_TYPES", label="Scope (Document Type)"),
          C("start_date", "DATE", req=True), C("end_date", "DATE", req=True),
          C("reason", "VARCHAR2(400 CHAR)", req=True)],
    hook_before_row="if (inserting or updating) and not saas_ctx.is_system then saas_approval.assert_delegation_allowed(:new.tenant_id, :new.company_id, :new.from_user_id, :new.to_user_id, :new.document_type); end if;")

ent("CFG_FIN_APPROVAL_RULES", COMPANY, "rule_id", group="Workflow", label="Financial Approval Rule", resource="WF.FIN_RULE",
    uniques=[("rule_code",)], checks=[("AMT", "threshold_amount >= 0")],
    comment="Financial routing rules: amount thresholds to workflows.",
    cols=[C("rule_code", "VARCHAR2(30 CHAR)", req=True, upper=True),
          C("document_type", "VARCHAR2(30 CHAR)", req=True, fk="CFG_DOCUMENT_TYPES", lov="DOCUMENT_TYPES"),
          C("financial_scope", "VARCHAR2(20 CHAR)", req=True, values=V("VOUCHER", "PAYMENT", "RECEIPT", "JOURNAL", "EXPENSE", "OTHER")),
          C("currency_code", "CHAR(3 CHAR)", req=True, fk="CFG_CURRENCIES", lov="CURRENCIES"),
          C("threshold_amount", "NUMBER(18,2)", req=True),
          C("workflow_id", "NUMBER", req=True, fk="CFG_APPROVAL_WORKFLOWS", lov="WORKFLOWS"),
          C("require_dual_control", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N"), ui="switch"),
          C("description", "VARCHAR2(1000 CHAR)", ui="textarea", report=False)])

ent("SAAS_APPROVAL_REQUESTS", COMPANY, "request_id", group="Workflow", label="Approval Request", resource="WF.REQUEST",
    trigger=False, status_values=("PENDING", "APPROVED", "REJECTED", "RETURNED", "CANCELLED"), status_default="PENDING",
    comment="Runtime approval requests created by business modules (synthetic in Phase 01 tests).",
    cols=[C("branch_id", "NUMBER", fk="SAAS_BRANCHES"),
          C("document_type", "VARCHAR2(30 CHAR)", req=True, fk="CFG_DOCUMENT_TYPES"),
          C("document_ref", "VARCHAR2(100 CHAR)", req=True),
          C("amount", "NUMBER(18,2)"), C("currency_code", "CHAR(3 CHAR)", fk="CFG_CURRENCIES"),
          C("requested_by", "NUMBER", req=True, fk="SAAS_USERS"),
          C("workflow_id", "NUMBER", req=True, fk="CFG_APPROVAL_WORKFLOWS"),
          C("current_level_no", "NUMBER(2)"),
          C("completed_at", "TIMESTAMP")])

ent("SAAS_APPROVAL_ACTIONS", COMPANY, "action_id", group="Workflow", label="Approval Action", resource="WF.REQUEST",
    trigger=False, status_values=None, indexes=[("request_id",)],
    comment="Approval history (approve / reject / return), including delegation.",
    cols=[C("request_id", "NUMBER", req=True, fk="SAAS_APPROVAL_REQUESTS", on_delete="CASCADE"),
          C("level_no", "NUMBER(2)", req=True),
          C("approver_user_id", "NUMBER", req=True, fk="SAAS_USERS"),
          C("on_behalf_of_user_id", "NUMBER", fk="SAAS_USERS"),
          C("action_code", "VARCHAR2(10 CHAR)", req=True, values=V("APPROVE", "REJECT", "RETURN")),
          C("comments", "VARCHAR2(2000 CHAR)"),
          C("acted_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True)])

# =============================================================================
# 11. SYSTEM CONFIGURATION
# =============================================================================
ent("SAAS_MODULES", PLATFORM, "module_code", natural_pk=True, pk_type="VARCHAR2(30 CHAR)", group="System",
    label="ERP Module", resource="PLT.SETTINGS", status_values=None,
    comment="ERP modules and their release status. Unreleased modules cannot be enabled.",
    cols=[C("module_code", "VARCHAR2(30 CHAR)", req=True, upper=True),
          C("module_name", "VARCHAR2(100 CHAR)", req=True),
          C("phase_no", "NUMBER(3)"),
          C("release_status", "VARCHAR2(12 CHAR)", req=True, values=V("RELEASED", "PLANNED")),
          C("required_feature", "VARCHAR2(40 CHAR)"),
          C("description", "VARCHAR2(1000 CHAR)"),
          C("icon_class", "VARCHAR2(60 CHAR)"),
          C("display_order", "NUMBER(5)", default="100", req=True)])

ent("CFG_MODULE_SETTINGS", TENANT, "module_setting_id", group="System", label="Module Setting", resource="SYS.MODULE",
    uniques=[("module_code",)], status_values=None,
    comment="Tenant module enablement and parameters; entitlement checked against plan and release status.",
    cols=[C("module_code", "VARCHAR2(30 CHAR)", req=True, fk="SAAS_MODULES", lov="MODULES"),
          C("is_enabled", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N"), ui="switch"),
          C("parameters", "VARCHAR2(4000 CHAR)", check="parameters is json", ui="textarea", label="Parameters (JSON)")],
    hook_before_row="if (inserting or updating) and :new.is_enabled = 'Y' then saas_subscription.assert_module_entitled(:new.tenant_id, :new.module_code); end if;")

ent("CFG_DOCUMENT_SEQUENCES", COMPANY, "sequence_id", group="System", label="Document Numbering", plural="Document Numbering",
    resource="SYS.NUMBERING", global_uniques=[("tenant_id", "company_id", "document_type", "branch_key")],
    checks=[("PAD", "padding between 1 and 12"), ("CUR", "current_value >= 0")],
    comment="Concurrency-safe document numbering (row lock). branch_key = branch_id or 0 for company-wide.",
    cols=[C("branch_id", "NUMBER", fk="SAAS_BRANCHES", lov="BRANCHES", label="Branch (optional)"),
          C("branch_key", "NUMBER", ui="none", report=False),
          C("document_type", "VARCHAR2(30 CHAR)", req=True, fk="CFG_DOCUMENT_TYPES", lov="DOCUMENT_TYPES"),
          C("prefix", "VARCHAR2(20 CHAR)"), C("suffix", "VARCHAR2(20 CHAR)"),
          C("format_mask", "VARCHAR2(100 CHAR)", req=True, default="'{PREFIX}{YYYY}-{NUM}{SUFFIX}'", label="Sequence Format",
            check="instr(format_mask, '{NUM}') > 0"),
          C("padding", "NUMBER(2)", req=True, default="6"),
          C("reset_rule", "VARCHAR2(20 CHAR)", req=True, default="'FISCAL_YEAR'", values=V("NEVER", "FISCAL_YEAR", "CALENDAR_YEAR", "MONTHLY"), label="Reset Rule"),
          C("current_value", "NUMBER(18)", req=True, default="0", label="Current Sequence"),
          C("current_period_key", "VARCHAR2(20 CHAR)", ui="display")],
    hook_before_row="if inserting or updating then :new.branch_key := nvl(:new.branch_id, 0); end if;")

ent("CFG_REGIONAL_PREFERENCES", COMPANY, "pref_id", group="System", label="Regional Preference", resource="SYS.REGIONAL",
    uniques=[("pref_scope",)],
    comment="Regional formatting preferences per company.",
    cols=[C("pref_scope", "VARCHAR2(10 CHAR)", req=True, default="'COMPANY'", values=V("COMPANY"), ui="none"),
          C("language_code", "VARCHAR2(20 CHAR)", req=True, fk="CFG_LANGUAGES", lov="LANGUAGES"),
          C("locale_code", "VARCHAR2(20 CHAR)", req=True, label="Locale"),
          C("time_zone", "VARCHAR2(64 CHAR)", req=True, fk="CFG_TIME_ZONES", lov="TIME_ZONES"),
          C("date_format", "VARCHAR2(30 CHAR)", req=True, default="'YYYY-MM-DD'", lov="DATE_FORMATS"),
          C("time_format", "VARCHAR2(30 CHAR)", req=True, default="'HH24:MI'", values=V("HH24:MI", "HH:MI AM")),
          C("number_format", "VARCHAR2(30 CHAR)", req=True, default="'1,234.56'", values=V("1,234.56", "1.234,56", "1 234,56", "1'234.56", "12,34,567.89")),
          C("decimal_places", "NUMBER(1)", req=True, default="2", check="decimal_places between 0 and 6", label="Default Decimal Places"),
          C("measurement_system", "VARCHAR2(10 CHAR)", req=True, default="'METRIC'", values=V("METRIC", "IMPERIAL", "US")),
          C("week_start_day", "VARCHAR2(3 CHAR)", req=True, default="'MON'", values=V("MON", "SUN", "SAT"))])

ent("CFG_DOCUMENT_TEMPLATES", COMPANY, "doc_template_id", group="System", label="Document Template", resource="SYS.DOC_TEMPLATE",
    uniques=[("template_code", "language_code", "version_no")], status_values=("DRAFT", "ACTIVE", "RETIRED"), status_default="DRAFT",
    comment="Business document templates (quotation, order, invoice ...). Only safe #PLACEHOLDER# markup is rendered.",
    cols=[C("template_code", "VARCHAR2(30 CHAR)", req=True, upper=True),
          C("template_type", "VARCHAR2(30 CHAR)", req=True, fk="CFG_DOCUMENT_TYPES", lov="DOCUMENT_TYPES"),
          C("template_name", "VARCHAR2(200 CHAR)", req=True),
          C("language_code", "VARCHAR2(20 CHAR)", req=True, default="'en'", fk="CFG_LANGUAGES", lov="LANGUAGES"),
          C("version_no", "NUMBER(5)", req=True, default="1"),
          C("use_company_branding", "VARCHAR2(1 CHAR)", default="'Y'", req=True, values=V("Y", "N"), ui="switch"),
          C("header_text", "VARCHAR2(1000 CHAR)", ui="textarea", report=False),
          C("body_template", "CLOB", ui="textarea", report=False),
          C("footer_text", "VARCHAR2(1000 CHAR)", ui="textarea", report=False)],
    hook_before_row="if inserting or updating then saas_util.assert_safe_template(:new.body_template); saas_util.assert_safe_template(:new.header_text); saas_util.assert_safe_template(:new.footer_text); end if;")

# =============================================================================
# 12. INTEGRATIONS AND AUTOMATION
# =============================================================================
ent("CFG_INTEGRATIONS", TENANT, "integration_id", group="Integrations", label="Integration", resource="INT.INTEGRATION",
    uniques=[("provider_code", "environment")], status_values=("DISABLED", "ENABLED"), status_default="DISABLED",
    comment="Integration provider settings. Secrets are never stored here: credential_ref names an APEX Web Credential.",
    cols=[C("provider_code", "VARCHAR2(30 CHAR)", req=True, upper=True, lov="INTEGRATION_PROVIDERS"),
          C("integration_type", "VARCHAR2(20 CHAR)", req=True, values=V("EMAIL", "PAYMENT", "AI", "STORAGE", "ACCOUNTING", "OTHER")),
          C("environment", "VARCHAR2(12 CHAR)", req=True, default="'SANDBOX'", values=V("SANDBOX", "PRODUCTION")),
          C("enabled_features", "VARCHAR2(1000 CHAR)"),
          C("config_status", "VARCHAR2(20 CHAR)", req=True, default="'NOT_CONFIGURED'",
            values=V("NOT_CONFIGURED", "CONFIGURED", "VERIFIED", "ERROR"), ui="display", label="Configuration Status"),
          C("credential_ref", "VARCHAR2(200 CHAR)", label="Web Credential Static ID"),
          C("settings_json", "VARCHAR2(4000 CHAR)", check="settings_json is json", ui="textarea", report=False, label="Settings (JSON, non-secret)"),
          C("last_verified_at", "TIMESTAMP", ui="display", label="Last Verified"),
          C("last_error", "VARCHAR2(1000 CHAR)", ui="display", label="Error Information")],
    hook_before_row="if (inserting or updating) and :new.status = 'ENABLED' then saas_util.assert_integration_allowed(:new.integration_type); end if;")

ent("CFG_API_CLIENTS", TENANT, "api_client_id", group="Integrations", label="API Client", resource="INT.API",
    global_uniques=[("client_key_prefix",)], status_values=("ACTIVE", "REVOKED", "EXPIRED"),
    comment="API credential lifecycle. Only a masked key prefix and a keyed hash of the secret are stored.",
    cols=[C("client_name", "VARCHAR2(200 CHAR)", req=True),
          C("client_key_prefix", "VARCHAR2(20 CHAR)", ui="display", label="Client ID (masked)"),
          C("secret_hash", "RAW(32)", sensitive=True, ui="none"),
          C("scopes", "VARCHAR2(1000 CHAR)", req=True, lov="API_SCOPES", ui="selectmany"),
          C("expires_at", "DATE"),
          C("last_used_at", "TIMESTAMP", ui="display"),
          C("revoked_at", "TIMESTAMP", ui="display")])

ent("CFG_WEBHOOKS", TENANT, "webhook_id", group="Integrations", label="Webhook", resource="INT.WEBHOOK",
    uniques=[("webhook_name",)], status_values=("DISABLED", "ENABLED"), status_default="DISABLED",
    checks=[("RETRY", "max_retries between 0 and 10")],
    comment="Outbound webhook endpoints. HTTPS only; private/loopback targets rejected; deliveries disabled until approved.",
    cols=[C("webhook_name", "VARCHAR2(100 CHAR)", req=True),
          C("endpoint_url", "VARCHAR2(1000 CHAR)", req=True, ui="url"),
          C("event_codes", "VARCHAR2(2000 CHAR)", req=True, lov="WEBHOOK_EVENTS", ui="selectmany", label="Event Subscriptions"),
          C("signing_secret_enc", "RAW(256)", sensitive=True, ui="none"),
          C("signing_key_hint", "VARCHAR2(20 CHAR)", ui="display", label="Signing Key"),
          C("max_retries", "NUMBER(2)", req=True, default="5"),
          C("backoff_seconds", "NUMBER(6)", req=True, default="60")],
    hook_before_row="if inserting or updating then saas_util.assert_safe_webhook_url(:new.endpoint_url); end if; if (inserting or updating) and :new.status = 'ENABLED' then saas_util.assert_integration_allowed('WEBHOOK'); end if;")

ent("CFG_WEBHOOK_DELIVERIES", SYSTEM, "delivery_id", group="Integrations", audit=False,
    status_values=("PENDING", "SUCCEEDED", "FAILED", "ABANDONED"), status_default="PENDING", indexes=[("webhook_id",)],
    comment="Webhook delivery history.",
    cols=[C("tenant_id", "NUMBER", req=True), C("webhook_id", "NUMBER", req=True, fk="CFG_WEBHOOKS", on_delete="CASCADE"),
          C("event_code", "VARCHAR2(60 CHAR)", req=True), C("attempts", "NUMBER(3)", default="0", req=True),
          C("response_code", "NUMBER(4)"), C("last_error", "VARCHAR2(1000 CHAR)"),
          C("created_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True), C("delivered_at", "TIMESTAMP")])

ent("SAAS_SCHEDULED_TASKS", PLATFORM, "task_code", natural_pk=True, pk_type="VARCHAR2(40 CHAR)", group="Integrations",
    label="Scheduled Task", resource="PLT.TASKS", status_values=("DISABLED", "ENABLED"), status_default="DISABLED",
    checks=[("DESTRUCT", "is_destructive = 'N' or status = 'DISABLED' or approved_at is not null")],
    comment="Scheduler job registry. Destructive tasks cannot be enabled without recorded owner approval.",
    cols=[C("task_code", "VARCHAR2(40 CHAR)", req=True, upper=True),
          C("task_name", "VARCHAR2(200 CHAR)", req=True),
          C("job_name", "VARCHAR2(128 CHAR)", req=True),
          C("program_call", "VARCHAR2(400 CHAR)", req=True, readonly=True),
          C("repeat_interval", "VARCHAR2(400 CHAR)", req=True, label="Schedule"),
          C("is_destructive", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N"), readonly=True),
          C("approved_by", "VARCHAR2(255 CHAR)"), C("approved_at", "TIMESTAMP"),
          C("last_run_at", "TIMESTAMP", ui="display"), C("last_status", "VARCHAR2(20 CHAR)", ui="display"),
          C("next_run_at", "TIMESTAMP", ui="display"), C("failure_count", "NUMBER(6)", default="0", req=True, ui="display")])

ent("SAAS_TASK_RUNS", SYSTEM, "run_id", group="Integrations", audit=False,
    status_values=("RUNNING", "SUCCEEDED", "FAILED"), status_default="RUNNING", indexes=[("task_code", "started_at")],
    comment="Execution history of scheduled tasks.",
    cols=[C("task_code", "VARCHAR2(40 CHAR)", req=True, fk="SAAS_SCHEDULED_TASKS", on_delete="CASCADE"),
          C("started_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True), C("finished_at", "TIMESTAMP"),
          C("rows_processed", "NUMBER(12)"), C("message", "VARCHAR2(2000 CHAR)")])

# =============================================================================
# 13. HELP AND SUPPORT
# =============================================================================
ent("SAAS_KB_ARTICLES", PLATFORM, "article_id", group="Support", label="Knowledge Base Article", resource="PLT.CONTENT",
    global_uniques=[("slug", "language_code")], status_values=("DRAFT", "PUBLISHED", "ARCHIVED"), status_default="DRAFT",
    comment="Platform-authored help articles for implemented functionality.",
    cols=[C("slug", "VARCHAR2(100 CHAR)", req=True, lower=True),
          C("language_code", "VARCHAR2(20 CHAR)", req=True, default="'en'", fk="CFG_LANGUAGES"),
          C("title", "VARCHAR2(200 CHAR)", req=True),
          C("category", "VARCHAR2(40 CHAR)", req=True),
          C("summary", "VARCHAR2(500 CHAR)"),
          C("body_html", "CLOB", req=True, ui="textarea", report=False),
          C("keywords", "VARCHAR2(500 CHAR)"),
          C("related_page_id", "NUMBER(10)"),
          C("display_order", "NUMBER(5)", default="100", req=True)])

ent("SAAS_TUTORIALS", PLATFORM, "tutorial_id", group="Support", label="Tutorial", resource="PLT.CONTENT",
    status_values=("UNAVAILABLE", "AVAILABLE", "ARCHIVED"), status_default="UNAVAILABLE",
    checks=[("URL", "status <> 'AVAILABLE' or video_url is not null")],
    comment="Tutorial video library. Entries stay UNAVAILABLE until genuine content exists.",
    cols=[C("title", "VARCHAR2(200 CHAR)", req=True), C("description", "VARCHAR2(1000 CHAR)"),
          C("category", "VARCHAR2(40 CHAR)", req=True), C("video_url", "VARCHAR2(1000 CHAR)", ui="url"),
          C("duration_minutes", "NUMBER(4)"), C("display_order", "NUMBER(5)", default="100", req=True)])

ent("SAAS_SUPPORT_REQUESTS", TENANT, "ticket_id", group="Support", label="Support Request", resource="HLP.SUPPORT",
    uniques=[("ticket_no",)], trigger=False,
    status_values=("OPEN", "IN_PROGRESS", "WAITING_CUSTOMER", "RESOLVED", "CLOSED"), status_default="OPEN",
    comment="Customer support tickets, private to the tenant and platform support staff.",
    cols=[C("ticket_no", "VARCHAR2(30 CHAR)", req=True, ui="display"),
          C("company_id", "NUMBER", fk="SAAS_COMPANIES"),
          C("requester_user_id", "NUMBER", req=True, fk="SAAS_USERS", ui="none"),
          C("category", "VARCHAR2(30 CHAR)", req=True,
            values=V("GENERAL", "ACCOUNT", "BILLING", "CONFIGURATION", "BUG", "FEATURE_REQUEST", "SECURITY")),
          C("subject", "VARCHAR2(200 CHAR)", req=True),
          C("description", "CLOB", req=True, ui="textarea", report=False),
          C("priority", "VARCHAR2(10 CHAR)", req=True, default="'NORMAL'", values=V("LOW", "NORMAL", "HIGH", "URGENT")),
          C("resolution", "VARCHAR2(4000 CHAR)", ui="textarea", report=False),
          C("resolved_at", "TIMESTAMP", ui="display")])

ent("SAAS_SUPPORT_REPLIES", TENANT, "reply_id", group="Support", label="Support Reply", resource="HLP.SUPPORT",
    trigger=False, status_values=None, indexes=[("ticket_id",)],
    comment="Ticket conversation. Internal notes are visible to platform staff only.",
    cols=[C("ticket_id", "NUMBER", req=True, fk="SAAS_SUPPORT_REQUESTS", on_delete="CASCADE"),
          C("author_user_id", "NUMBER", req=True, fk="SAAS_USERS"),
          C("is_staff", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N")),
          C("is_internal", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N")),
          C("body", "VARCHAR2(4000 CHAR)", req=True)])

ent("SAAS_ATTACHMENTS", TENANT, "attachment_id", group="Support", label="Attachment", resource="HLP.SUPPORT",
    trigger=False, status_values=("ACTIVE", "DELETED"), indexes=[("entity_name", "entity_id")],
    comment="Tenant file attachments (counted against storage limits). Downloads are authorized server-side.",
    checks=[("SIZE", "file_size >= 0")],
    cols=[C("entity_name", "VARCHAR2(60 CHAR)", req=True), C("entity_id", "NUMBER", req=True),
          C("file_name", "VARCHAR2(255 CHAR)", req=True), C("mime_type", "VARCHAR2(100 CHAR)", req=True),
          C("file_size", "NUMBER(14)", req=True), C("content", "BLOB", req=True), C("sha256", "RAW(32)"),
          C("uploaded_by", "NUMBER", fk="SAAS_USERS")])

ent("CFG_AI_SETTINGS", TENANT, "ai_setting_id", group="Support", label="AI Assistant Setting", resource="HLP.AI",
    uniques=[("provider_code",)], status_values=("DISABLED", "ENABLED"), status_default="DISABLED",
    checks=[("COST", "monthly_cost_limit_usd is null or monthly_cost_limit_usd >= 0")],
    comment="AI provider preparation. Paid AI usage is blocked until the platform enables it.",
    cols=[C("provider_code", "VARCHAR2(30 CHAR)", req=True, upper=True, lov="AI_PROVIDERS"),
          C("model_name", "VARCHAR2(100 CHAR)"),
          C("credential_ref", "VARCHAR2(200 CHAR)", label="Web Credential Static ID"),
          C("permission_scope", "VARCHAR2(20 CHAR)", req=True, default="'ADMINS_ONLY'", values=V("ADMINS_ONLY", "ALL_USERS", "ROLE")),
          C("allowed_role_id", "NUMBER", fk="SAAS_ROLES", lov="ROLES"),
          C("monthly_request_limit", "NUMBER(9)"),
          C("monthly_cost_limit_usd", "NUMBER(10,2)", label="Monthly Cost Limit (USD)"),
          C("data_sharing_consent", "VARCHAR2(1 CHAR)", default="'N'", req=True, values=V("Y", "N"), ui="switch")],
    hook_before_row="if (inserting or updating) and :new.status = 'ENABLED' then saas_util.assert_integration_allowed('AI'); end if;")

ent("SAAS_ONBOARDING", TENANT, "onboarding_id", group="Tenancy", label="Onboarding", resource="ORG.PROFILE",
    uniques=[()], trigger=False, status_values=("IN_PROGRESS", "COMPLETED", "DISMISSED"), status_default="IN_PROGRESS",
    comment="Onboarding wizard position. Completion percentage is computed from real configuration data.",
    cols=[C("current_step", "NUMBER(2)", default="1", req=True),
          C("started_at", "TIMESTAMP", default="sys_extract_utc(systimestamp)", req=True),
          C("completed_at", "TIMESTAMP")])

ENTITY_BY_TABLE = {e.table: e for e in ENTITIES}
