# Configuration — screen-by-screen acceptance register

Derived from the 57 definitions in `tools/afgen/apex_pages_config.py`. This register is an acceptance checklist, not a new test result. The existing Claude detailed workflow script covers eight entry screens; its original results do not certify the current candidate. The 57-screen browser smoke test and detailed workflow rerun are required on the latest source. Each pending screen needs applicable form, validation, role, tenant-isolation, export and responsive checks. For read-only catalogues, verify denied writes instead of CRUD.

| Page | Screen | Type | Source / resource | Existing detailed workflow | Current acceptance |
|---:|---|---|---|---|---|
| 1010 | Organization Profile | custom | Custom / ORG.PROFILE | Covered by original script | Pending current evidence |
| 1020 | Legal Entities / Companies | crud | SAAS_COMPANIES / ORG.COMPANY | Not covered by original script | Pending current evidence |
| 1030 | Branches & Locations | crud | SAAS_BRANCHES / ORG.BRANCH | Not covered by original script | Pending current evidence |
| 1040 | Departments | crud | SAAS_DEPARTMENTS / ORG.DEPARTMENT | Covered by original script | Pending current evidence |
| 1050 | Business Units | crud | SAAS_BUSINESS_UNITS / ORG.BUSINESS_UNIT | Not covered by original script | Pending current evidence |
| 1060 | Countries | readonly | CFG_COUNTRIES / REF.COUNTRY | Not covered by original script | Pending current evidence |
| 1070 | States & Provinces | crud | CFG_SUBDIVISIONS / REF.SUBDIVISION | Not covered by original script | Pending current evidence |
| 1080 | Cities | crud | CFG_CITIES / REF.CITY | Not covered by original script | Pending current evidence |
| 1090 | Regions & Zones | crud | CFG_REGIONS / REF.REGION | Not covered by original script | Pending current evidence |
| 1100 | Currencies | crud | CFG_COMPANY_CURRENCIES / REF.CURRENCY_MAP | Not covered by original script | Pending current evidence |
| 1110 | Languages | readonly | CFG_LANGUAGES / REF.LANGUAGE | Not covered by original script | Pending current evidence |
| 1120 | Units of Measurement | crud | CFG_UNITS / REF.UOM | Not covered by original script | Pending current evidence |
| 1130 | User Management | custom | Custom / USR.USER | Covered by original script | Pending current evidence |
| 1140 | User Invitations | custom | Custom / USR.INVITATION | Covered by original script | Pending current evidence |
| 1150 | Roles & Permissions | crud | SAAS_ROLES / USR.ROLE | Not covered by original script | Pending current evidence |
| 1160 | Company & Branch Access | crud | SAAS_USER_COMPANIES / USR.ACCESS | Not covered by original script | Pending current evidence |
| 1170 | Access Policies | crud | SAAS_ACCESS_POLICIES / USR.POLICY | Not covered by original script | Pending current evidence |
| 1180 | Security Settings | settings | Security / USR.SECURITY | Covered by original script | Pending current evidence |
| 1190 | Approval Workflows | crud | CFG_APPROVAL_WORKFLOWS / WF.WORKFLOW | Not covered by original script | Pending current evidence |
| 1200 | Approval Levels | crud | CFG_APPROVAL_LEVELS / WF.WORKFLOW | Not covered by original script | Pending current evidence |
| 1210 | Approval Limits | crud | CFG_APPROVAL_LIMITS / WF.LIMIT | Not covered by original script | Pending current evidence |
| 1220 | Approver Assignments | crud | CFG_APPROVER_ASSIGNMENTS / WF.APPROVER | Not covered by original script | Pending current evidence |
| 1230 | Delegation Management | crud | CFG_DELEGATIONS / WF.DELEGATION | Not covered by original script | Pending current evidence |
| 1240 | Financial Approval Rules | crud | CFG_FIN_APPROVAL_RULES / WF.FIN_RULE | Not covered by original script | Pending current evidence |
| 1250 | Financial Years | crud | CFG_FINANCIAL_YEARS / FIN.YEAR | Not covered by original script | Pending current evidence |
| 1260 | Accounting Periods | crud | CFG_ACCOUNTING_PERIODS / FIN.PERIOD | Not covered by original script | Pending current evidence |
| 1270 | Tax Configuration | crud | CFG_TAX_CODES / FIN.TAX | Not covered by original script | Pending current evidence |
| 1280 | Exchange Rates | crud | CFG_EXCHANGE_RATES / FIN.FX | Not covered by original script | Pending current evidence |
| 1290 | Banks & Financial Institutions | crud | CFG_BANKS / FIN.BANK | Not covered by original script | Pending current evidence |
| 1300 | Company Bank Accounts | crud | CFG_COMPANY_BANK_ACCOUNTS / FIN.BANK_ACCOUNT | Not covered by original script | Pending current evidence |
| 1310 | General Settings | settings | General / SYS.GENERAL | Not covered by original script | Pending current evidence |
| 1320 | Module Settings | crud | CFG_MODULE_SETTINGS / SYS.MODULE | Not covered by original script | Pending current evidence |
| 1330 | Document Numbering | crud | CFG_DOCUMENT_SEQUENCES / SYS.NUMBERING | Not covered by original script | Pending current evidence |
| 1340 | Regional Preferences | crud | CFG_REGIONAL_PREFERENCES / SYS.REGIONAL | Not covered by original script | Pending current evidence |
| 1350 | Notification Settings | crud | SAAS_NOTIFICATION_SETTINGS / SYS.NOTIFICATION | Not covered by original script | Pending current evidence |
| 1360 | Document Templates | crud | CFG_DOCUMENT_TEMPLATES / SYS.DOC_TEMPLATE | Not covered by original script | Pending current evidence |
| 1370 | API Management | custom | Custom / INT.API | Covered by original script | Pending current evidence |
| 1380 | Integration Settings | crud | CFG_INTEGRATIONS / INT.INTEGRATION | Not covered by original script | Pending current evidence |
| 1390 | Email Configuration | custom | Custom / SYS.EMAIL | Not covered by original script | Pending current evidence |
| 1400 | Webhooks | crud | CFG_WEBHOOKS / INT.WEBHOOK | Not covered by original script | Pending current evidence |
| 1410 | Scheduled Tasks | custom | Custom / SYS.TASK | Not covered by original script | Pending current evidence |
| 1420 | Activity Logs | report | saas_activity_log_v / AUD.ACTIVITY | Not covered by original script | Pending current evidence |
| 1430 | Login History | report | saas_login_history_v / AUD.LOGIN | Not covered by original script | Pending current evidence |
| 1440 | Audit Trail | report | saas_audit_log_v / AUD.TRAIL | Not covered by original script | Pending current evidence |
| 1450 | User Access Reports | report | saas_user_access_v / AUD.ACCESS_REPORT | Not covered by original script | Pending current evidence |
| 1460 | System Error Logs | report | saas_tenant_errors_v / AUD.ERROR | Not covered by original script | Pending current evidence |
| 1470 | Performance Monitoring | custom | Custom / AUD.PERFORMANCE | Not covered by original script | Pending current evidence |
| 1480 | Current Subscription | custom | Custom / SUB.SUBSCRIPTION | Not covered by original script | Pending current evidence |
| 1490 | Available Plans | custom | Custom / SUB.PLANS | Covered by original script | Pending current evidence |
| 1500 | Usage & Limits | custom | Custom / SUB.USAGE | Not covered by original script | Pending current evidence |
| 1510 | Billing History | custom | Custom / SUB.BILLING | Not covered by original script | Pending current evidence |
| 1520 | Payment Methods | custom | Custom / SUB.PAYMENT | Not covered by original script | Pending current evidence |
| 1530 | Getting Started | custom | Custom / CFG.DASHBOARD | Not covered by original script | Pending current evidence |
| 1540 | Tutorial Videos | custom | Custom / HLP.TUTORIAL | Not covered by original script | Pending current evidence |
| 1550 | Knowledge Base | custom | Custom / HLP.KB | Not covered by original script | Pending current evidence |
| 1560 | AI Assistant Settings | crud | CFG_AI_SETTINGS / HLP.AI | Not covered by original script | Pending current evidence |
| 1570 | Support Requests | custom | Custom / HLP.SUPPORT | Covered by original script | Pending current evidence |

No screen is declared accepted solely because its source exists or because SQLcl validation passed.
