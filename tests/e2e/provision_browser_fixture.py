"""Disposable DEV-only browser fixtures, no production credentials or live mail."""
import os
from pathlib import Path
import secrets
import oracledb

root = Path(os.environ["AF_TEST_SECRETS"])
root.mkdir(mode=0o700, parents=True, exist_ok=True)
if os.environ["AF_DB_USER"] != "AFERP_QA":
    raise SystemExit("Only the isolated AFERP_QA database is allowed")
con = oracledb.connect(user="AFERP_QA", password=(root/"aferp_pw").read_text().strip(),
                       dsn=os.environ["AF_DB_DSN"])
cur = con.cursor()
cur.execute("select saas_util.setting('ENVIRONMENT_TYPE','MISSING'),saas_email.provider,saas_util.setting('LIVE_PAYMENTS_ENABLED','MISSING'),saas_util.setting('DESTRUCTIVE_JOBS_ENABLED','MISSING') from dual")
if cur.fetchone() not in [("DEV","LOG_ONLY","N","N"),("TEST","LOG_ONLY","N","N")]:
    raise SystemExit("Unsafe fixture target")
owner_pw, admin_pw = ["QaA1!"+secrets.token_hex(16) for _ in range(2)]
for name,pw in [("devuser_pw",owner_pw),("platform_pw",admin_pw)]:
    fd = os.open(root/name, os.O_WRONLY|os.O_CREAT|os.O_EXCL, 0o600)
    with os.fdopen(fd,"w") as f: f.write(pw)
cur.execute("""
declare
  l_pending number;
  l_tenant number;
  l_token varchar2(100);
begin
  insert into saas_pending_registrations
   (apex_session_id,email,email_canonical,full_name,password_hash,org_name,company_name,
    country_code,industry_code,business_size,language_code,terms_accepted_at,privacy_accepted_at,
    terms_version,existing_account,current_step,expires_at,verified_at,created_at,status)
  values(900000000001,'demo.owner@example.com',saas_trial.canonical_email('demo.owner@example.com'),
    'QA Owner',saas_password.hash(:owner_pw),'Demo Trading','Demo Trading LLC','AE','SERVICES','1-10','en',
    saas_util.utc_now,saas_util.utc_now,'1.0','N',4,saas_util.utc_now+interval '1' hour,
    saas_util.utc_now,saas_util.utc_now,'VERIFIED')
  returning pending_id into l_pending;
  l_tenant:=saas_provisioning.provision(l_pending);
  saas_ctx.begin_system;
  update saas_tenants set provisioning_key='TEST-BROWSER' where tenant_id=l_tenant;
  update saas_users set is_test_user='Y' where email='demo.owner@example.com';
  saas_ctx.end_system;
  l_token:=saas_platform.issue_admin_init_token('aferp.test.admin@example.com');
  saas_platform.redeem_admin_init_token('aferp.test.admin@example.com',l_token,'QA Administrator',:admin_pw,:admin_pw);
  commit;
end;
""", owner_pw=owner_pw, admin_pw=admin_pw)
con.close()
print("Two isolated synthetic browser identities provisioned")
