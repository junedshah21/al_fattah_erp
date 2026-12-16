"""Core metadata classes for the AL FATTAH ERP generator.

One model (model.py) describes every table.  Emitters turn the model into
Oracle DDL, tenant-security triggers, secure views, APEXlang pages and the
data dictionary, so the database and the application cannot drift apart.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Optional

# Ownership scopes -----------------------------------------------------------
GLOBAL = "GLOBAL"          # platform reference data, no tenant column
GLOBAL_EXT = "GLOBAL_EXT"  # platform rows (tenant_id null) + tenant extensions
PLATFORM = "PLATFORM"      # platform administration data, no tenant column
TENANT = "TENANT"          # tenant_id not null
COMPANY = "COMPANY"        # tenant_id + company_id not null
BRANCH = "BRANCH"          # tenant_id + company_id + branch_id not null
SYSTEM = "SYSTEM"          # internal tables, no generic trigger/view

TENANT_SCOPES = (TENANT, COMPANY, BRANCH)


@dataclass
class Col:
    name: str
    type: str
    label: Optional[str] = None
    req: bool = False
    default: Optional[str] = None
    check: Optional[str] = None           # SQL condition using the column
    values: Optional[tuple] = None        # allowed values -> check + static LOV
    fk: Optional[str] = None              # referenced table (its PK)
    fk_col: Optional[str] = None          # referenced column if not the PK
    on_delete: Optional[str] = None       # 'CASCADE' | 'SET NULL'
    sensitive: bool = False               # never shown / never audited in clear
    upper: bool = False                   # force upper case in trigger
    lower: bool = False                   # force lower case in trigger
    lov: Optional[str] = None             # shared LOV static id for the UI
    lov_sql: Optional[str] = None         # inline LOV SQL for the UI
    cascade_parent: Optional[str] = None  # page item column this LOV depends on
    ui: str = "auto"                      # auto|text|textarea|number|date|switch|select|hidden|none|display|email|url|color|file
    report: bool = True                   # show in report
    form: bool = True                     # show in form
    help: Optional[str] = None
    comment: Optional[str] = None
    readonly: bool = False                # system-managed in UI

    @property
    def label_text(self) -> str:
        if self.label:
            return self.label
        n = self.name.lower()
        for suf in ("_code", "_id"):
            pass
        words = n.replace("_", " ").split()
        fixes = {"id": "ID", "url": "URL", "iso": "ISO", "iban": "IBAN", "bic": "BIC",
                 "swift": "SWIFT", "api": "API", "uom": "UOM", "fy": "FY", "otp": "OTP",
                 "utc": "UTC", "ip": "IP", "mfa": "MFA", "ai": "AI", "sql": "SQL"}
        return " ".join(fixes.get(w, w.capitalize()) for w in words)

    @property
    def base_type(self) -> str:
        return self.type.split("(")[0].upper()


@dataclass
class Entity:
    table: str
    scope: str
    pk: str
    cols: list
    label: str = ""
    plural: str = ""
    comment: str = ""
    status_values: Optional[tuple] = ("ACTIVE", "INACTIVE")
    status_default: str = "ACTIVE"
    uniques: list = field(default_factory=list)      # tuples of column names (scope cols added)
    global_uniques: list = field(default_factory=list)  # tuples, no scope prefix
    checks: list = field(default_factory=list)       # (name_suffix, condition)
    indexes: list = field(default_factory=list)      # tuples of column names
    audit: bool = True                               # audit trigger + audit columns
    resource: Optional[str] = None                   # permission resource code
    pk_type: str = "NUMBER"                          # NUMBER identity or natural key type
    natural_pk: bool = False                         # pk is a natural key column in cols
    hook_before_row: str = ""                        # extra PL/SQL in before-row section
    hook_after_stmt: str = ""                        # extra PL/SQL in after-statement section
    hook_collect: str = ""                           # PL/SQL in after-row to collect ids
    hook_decl: str = ""                              # declarations in compound trigger
    trigger: bool = True                             # generate tenant/audit trigger
    view: bool = True                                # generate secure view
    view_filter: Optional[str] = None                # override view where clause
    view_extra_cols: str = ""                        # extra select expressions
    company_follows_context: bool = True             # COMPANY scope view filters current company
    group: str = ""                                  # documentation group
    tenant_nullable: bool = False                    # tenant_id nullable (for TENANT scope special cases)

    def __post_init__(self):
        if not self.label:
            self.label = self.table.replace("SAAS_", "").replace("CFG_", "").replace("_", " ").title()
        if not self.plural:
            self.plural = self.label + "s"

    @property
    def tenant_scoped(self) -> bool:
        return self.scope in TENANT_SCOPES

    @property
    def has_tenant_col(self) -> bool:
        return self.scope in TENANT_SCOPES or self.scope == GLOBAL_EXT

    def scope_cols(self) -> list:
        if self.scope == TENANT or self.scope == GLOBAL_EXT:
            return ["tenant_id"]
        if self.scope == COMPANY:
            return ["tenant_id", "company_id"]
        if self.scope == BRANCH:
            return ["tenant_id", "company_id", "branch_id"]
        return []

    def col(self, name: str) -> Col:
        for c in self.cols:
            if c.name == name:
                return c
        raise KeyError(f"{self.table}.{name}")

    def has_col(self, name: str) -> bool:
        return any(c.name == name for c in self.cols)

    @property
    def short(self) -> str:
        """Short alias used for constraint names (max ~20 chars)."""
        t = self.table
        for p in ("SAAS_", "CFG_"):
            if t.startswith(p):
                t = t[len(p):]
        return t[:22]
