#!/usr/bin/env python3
"""LOCAL QA ONLY. Builds a test variant of the generated development application for the isolated copy 965858.

The development application admits only the AFERP_DEV_OWNER account (owner-only authorization and login check).
To exercise Purchase company isolation through the browser with two separate users, this variant also admits the
two synthetic QA accounts QA_NORTH and QA_SOUTH. Nothing else changes: Purchase authorization (company grants,
row-level guards, views) is the same code as in the real application.

Never import the output into Application 165858 and never ship it. usage:
    make_qa_multiuser_copy.py <generated-app-dir> <output-dir-outside-the-repository>
"""
import pathlib, shutil, sys

QA_USERS = ("QA_NORTH", "QA_SOUTH")
src, out = (pathlib.Path(a).resolve() for a in sys.argv[1:3])
repo = pathlib.Path(__file__).resolve().parents[2]
if repo in out.parents or out == repo:
    raise SystemExit("Write the QA variant outside the repository.")
if out.exists():
    shutil.rmtree(out)
shutil.copytree(src, out)
allowed = ", ".join(f"'{u}'" for u in ("AFERP_DEV_OWNER",) + QA_USERS)
changes = 0
for f, old, new in [
    ("shared-components/authorizations.apx", "upper(:APP_USER) = 'AFERP_DEV_OWNER'", f"upper(:APP_USER) in ({allowed})"),
    ("pages/p09999-login.apx", "upper(trim(:P9999_USERNAME)) <> 'AFERP_DEV_OWNER'", f"upper(trim(:P9999_USERNAME)) not in ({allowed})"),
]:
    p = out / f
    t = p.read_text()
    n = t.count(old)
    if not n:
        raise SystemExit(f"{f}: expected owner-only check not found")
    p.write_text(t.replace(old, new))
    changes += n
app = out / "application.apx"
t = app.read_text()
if "QA multi-user variant" not in t:
    app.write_text(t.replace("version: ", "version: QA multi-user variant (local copy only) - ", 1))
print(f"QA variant written to {out} ({changes} owner-only checks widened to {', '.join(QA_USERS)})")
