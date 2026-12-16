# Phase 01 QA continuation and acceptance

Reviewed base: 6859f027035be56542fd3ef0844e42105a462bc6 (Claude workspace checkpoint).
This branch is not a production release. Keep main and the original ERP unchanged.

## Implemented in this increment

- Platform page generator: dashboard 8000 and 20 read-only operational reports 8010–8200.
- Existing app-wide page registry protection, explicit super-admin before-header check, and independent super-admin query predicate on reports.
- Explicit report column allowlists; no raw secrets, OTPs, contact details, email payloads, or unrestricted business data exports.
- Report projections and 124 column references checked against the base DDL. This is a static check, not SQL execution.
- QA candidate packaging utility with manifest and SHA-256 hashes.
- Offline release preflight. Six synthetic structural checks passed in review; five QA bundle fixture checks passed locally.

## Developer acceptance sequence

In a checkout of this branch, run:
```sh
node scripts/check_phase01_release.mjs --self-test
python3 scripts/prepare_phase01_qa.py --self-test
python3 tools/afgen/build.py
python3 scripts/prepare_phase01_qa.py --output /path/to/new/qa-candidate
node scripts/check_phase01_release.mjs .
```

The last command is expected to fail until actual final release artifacts and test-helper isolation are addressed. Do not mark it green by renaming a QA candidate. The packaging utility does not execute SQL or validate the resulting ZIP against Oracle. The source SQL is grouped, not a confirmed installation sequence.

## Outstanding before release

1. Run the actual generator with the repository dependencies, verify the page registry, and use target-version SQLcl to validate the entire APEXlang tree.
2. Compile/install in a fresh, explicitly identified isolated Oracle schema. Verify zero invalid application objects and test rollback/recovery.
3. Complete platform write workflows through audited, role-checked service APIs, including versioned pricing and limits, support access, trial/retention settings, approved deletion-preview generation, reference-data maintenance, and administration. The current platform increment only reads selected operational metadata. Do not enable destructive execution.
4. Test platform sign-in, dashboard/report access, direct URLs, AJAX/report refresh, all lesser platform roles, tenant administrators, anonymous sessions and revoked administrator access. Verify that no report data appears when authorization fails.
5. Verify all 57 configuration workflows individually, including cross-tenant reads/writes, manipulated item IDs, concurrency and exports. Prior Claude-reported browser tests are not new verification of this branch.
6. Separate development authentication/test-context helpers from the production package interface and review effective privileges. Run dev tests with isolated synthetic accounts only.
7. Test actual authorized email delivery and recovery; LOG_ONLY and dev inbox helpers are not real email delivery.
8. Verify responsive UI, actual locale/RTL readiness, keyboard navigation and performance on supported browsers. Review legal policies, dataset licensing, cost and privacy requirements.
9. Build the genuine browser-compatible installation SQL, clean-schema guard, master/subscription seeds, secure administrator bootstrap, installation verification and runtime test scripts. Validate actual App Builder import of final ZIP. Preserve a verified release manifest and rollback procedure.
10. Keep live payments, paid AI, production deletion and unapproved outbound automation disabled. Use a private commercial repository and complete historical credential remediation.

No production deployment, real customer data, paid API execution or destructive job is authorized by this branch.
