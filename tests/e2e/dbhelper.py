"""Test-harness DB helper (dev only, never shipped).  Usage:
   dbhelper.py captcha <purpose> <apex_session>      -> prints a fresh challenge answer for that session
   dbhelper.py otp <purpose> <apex_session>          -> prints a fresh OTP code for that session's pending flow
   dbhelper.py sql "<select ...>"                    -> prints rows
"""
import os, sys, oracledb
_dir = os.environ.get("AF_TEST_SECRETS", os.path.join(os.path.dirname(os.path.abspath(__file__)), ".local"))
pw = open(os.path.join(_dir, "aferp_pw")).read().strip()
con = oracledb.connect(user=os.environ.get("AF_DB_USER", "AFERP"), password=pw,
                       dsn=os.environ.get("AF_DB_DSN", "localhost:1521/FREEPDB1"))
cur = con.cursor()
# This helper deliberately exposes DEV fixture capabilities. Refuse any non-QA target.
cur.execute("select sys_context('USERENV','SESSION_USER'),saas_util.setting('ENVIRONMENT_TYPE','MISSING'),saas_email.provider,saas_util.setting('DESTRUCTIVE_JOBS_ENABLED','MISSING'),saas_util.setting('LIVE_PAYMENTS_ENABLED','MISSING'),saas_util.setting('AI_PAID_USAGE_ENABLED','MISSING') from dual")
schema, environment, email_provider, destructive, payments, paid_ai = cur.fetchone()
if schema not in ("AFERP_QA", "AFERP_DEV") or environment not in ("DEV", "TEST") or email_provider != "LOG_ONLY" or (destructive, payments, paid_ai) != ("N", "N", "N"):
    con.close()
    raise SystemExit("Unsafe database target: DEV browser helper refused")
cmd = sys.argv[1]
if cmd == "captcha":
    ans = cur.var(str)
    cur.execute("declare l raw(16); begin l := saas_captcha.issue_for_test(:p, :s, :a); commit; end;",
                p=sys.argv[2], s=int(sys.argv[3]), a=ans)
    print(ans.getvalue())
elif cmd == "otp":
    # Re-issues the OTP of the browser session's current flow (supersedes the emailed one) and prints it.
    purpose, sess = sys.argv[2], int(sys.argv[3])
    if purpose == "REGISTRATION":
        cur.execute("select pending_id, email from saas_pending_registrations where apex_session_id = :s "
                    "order by created_at desc fetch first 1 row only", s=sess)
    else:
        cur.execute("select r.reset_id, u.email from saas_password_reset r join saas_users u on u.user_id = r.user_id "
                    "where r.apex_session_id = :s order by r.requested_at desc fetch first 1 row only", s=sess)
    ref, email = cur.fetchone()
    import time
    w = cur.var(int)
    cur.execute("begin :w := saas_otp.resend_wait_seconds(:p, :ref); end;", w=w, p=purpose, ref=ref)
    if (w.getvalue() or 0) > 0:      # the resend throttle applies to the harness too
        time.sleep(w.getvalue() + 1)
    code = cur.var(str); rid = cur.var(int)
    cur.execute("begin :r := saas_otp.issue_for_test(:p, :ref, :e, :s, :c); commit; end;",
                r=rid, p=purpose, ref=ref, e=email, s=sess, c=code)
    print(code.getvalue())
elif cmd == "sql":
    cur.execute(sys.argv[2])
    for r in cur.fetchall():
        print("\t".join("" if v is None else str(v) for v in r))
elif cmd == "exec":
    cur.execute(sys.argv[2]); con.commit(); print("ok")
elif cmd == "inbox":
    # Dev mailbox stand-in (EMAIL_PROVIDER=LOG_ONLY): prints the first link of the newest queued message
    # of that type for that recipient. Reads the encrypted queue body like the delivery job would.
    import re
    cur.execute("select saas_crypto.decrypt_clob(body_text_enc) from saas_email_queue where template_code = :t "
                "and to_address = :e and body_text_enc is not null order by email_id desc fetch first 1 row only",
                t=sys.argv[2], e=sys.argv[3])
    row = cur.fetchone()
    body = row[0].read() if row else ""
    m = re.search(r"https?://\S+", body)
    print(m.group(0) if m else "")
