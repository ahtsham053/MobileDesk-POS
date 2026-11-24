# Staff lifecycle verification — 10 November 2026

Complete live end-to-end check against the deployed admin-staff Edge Function and real Supabase Auth. Started by the user through the development-only Staff check screen using the existing Owner session. Passwords were random and held only in memory; no Owner password or token was extracted or shared.

## Actual results: 22 passed, 0 failed
1. Existing Owner authorization.
2. Short initial password rejected.
3. Create staff through deployed admin function.
4. Correct active Cashier role persisted.
5. Initial password signs in.
6. Cashier cannot promote itself or administer staff.
7. Duplicate username/email rejected.
8. Owner changes Cashier to Technician.
9. Existing token observes live changed role.
10. Invalid role rejected.
11. Owner restores Cashier role.
12. Owner disables account.
13. Existing token loses application access.
14. Disabled account cannot sign in again.
15. Owner re-enables account.
16. Re-enabled account signs in.
17. Short reset password rejected.
18. Owner resets password.
19. Old password rejected after reset.
20. New password signs in.
21. Correct identity and permissions retained after reset.
22. Temporary account disabled pending removal.

## Cleanup verified
The exact generated test account was checked by ID, username, role and inactive state before removal. Sessions were removed, then its staff/Auth identity/user records. Verification returned 0 remaining test staff, 0 remaining test Auth users and 1 active real Owner. Seven immutable audit events remain linked to the actual Owner as actor. The real Owner account and financial data were preserved.

The first cleanup attempt was not executed because automatic approval review encountered a usage limit. After the user asked to continue, cleanup ran successfully and the zero counts were verified.

The development-only runner is src/StaffVerification.tsx, reached through Users & roles → Staff check. It requires the user to start credential-changing verification. Production does not show the verification tab. No application or server defect was found by the live lifecycle checks.

Regression: npm run test passed all 17 tests across 3 files. npm run lint passed and npm run build passed after adding the verification screen. The only build advisory is the existing initial-bundle size warning. The verification module is excluded from production builds.
