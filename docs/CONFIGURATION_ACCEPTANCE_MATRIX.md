# Configuration Phase 01 acceptance matrix

All 57 entry pages exist in generated APEXlang. This is source completeness, not functional acceptance.

The existing Claude browser workflow `tests/e2e/t_config.js` directly exercises eight entry screens: 1010 organization profile, 1040 departments, 1130 users, 1140 invitations, 1180 security settings, 1370 API keys, 1490 available plans, 1570 support. Claude reported 38 successful workflow checks. The other 49 entry screens are not individually exercised by this particular script; this does not prove that other tests never covered them. No new full browser run has occurred on the review branch.

For every entry ID 1010–1570 in increments of 10, require actual expected page ID and title, no fatal page errors, role-appropriate read/access checks, usable desktop and mobile layout, and applicable create/edit/deactivate/export validation. For global/read-only pages, check that mutations are denied rather than requiring CRUD. Validate modal dialogs through authorized report links, not direct modal URLs. Exercise negative authorization, cross-tenant access, invalid inputs and stale/revoked sessions where relevant. Record exact commit, account role and pass/fail evidence; do not treat screenshots alone as acceptance.

Oracle run 49765646523 completed actual Oracle 26ai/APEX 26.2 startup, APEX install, schema installation and installation verification. Overall regression job failed; surfaced log contains 149 distinct PASS IDs (150 PASS lines), no visible FAIL lines, missing EML-01–05 and no visible final RESULT summary. These are incomplete observations, not a fully passing suite. The new strict evidence checker requires every expected ID and a matching zero-failure/zero-skip summary. Do not bypass this gate or report 100% acceptance.

Remaining: complete database regression and hardened install, actual APEX ZIP import, all 57 entry-screen functional acceptance, 21 admin page acceptance including remaining advanced management actions, real email delivery and international responsive UI review. No live payment, paid AI or deletion execution.
