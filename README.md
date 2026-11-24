# MobileDesk POS — Phases 1–8

React / TypeScript / Supabase foundation for a single mobile shop in Pakistan. Project folder confirmed by the user: `C:\Users\Ch Ahtsham\Documents\Codex\MobileDesk`.

## Current state
Owner/Cashier access, settings and audit, party Ledger statements, Products/IMEI stock, Purchases, POS/Sales, the complete Repair workshop, Reports/Expenses/Cash Closing, and the Phase 8 Print Center and Owner business export are connected to the hosted development database. Checkout, returns, split payments, advances, expenses and repairs post through permission-checked server functions. Reports are derived from posted business ledgers; profit and cost detail remain Owner-only. No fake financial dashboard.

## Docker-free hosted development (chosen by user)
1. Create a dedicated Supabase development project. Free is suitable for development. Do not use an existing production database.
2. Apply every file in `supabase/migrations/` in timestamp order using the connected Supabase integration or SQL Editor. Do not apply `seed.sql` to a hosted project.
3. In Auth settings disable public signup, set access-token expiry to 900 seconds, keep refresh rotation on. Enable the Custom Access Token Hook selecting `public.custom_access_token_hook`. Config.toml documents corresponding local settings; hosted settings must be applied separately.
4. Deploy `supabase/functions/admin-staff/index.ts` and `supabase/functions/private-photo-download/index.ts` with JWT gateway verification OFF because the function validates JWT itself with `getUser()` and checks active Owner status before any privileged call. Set APP_ORIGIN to the exact frontend origin. Platform-provided secrets stay server-side.
5. Create the first Auth user privately through the dashboard with your own strong password. Using its ID, insert one staff record with role Owner using SQL Editor. No production default password is provided. Username must match the Auth email prefix at `@staff.mobiledesk.local`, or sign in by the actual email.
6. Copy `.env.example` to `.env.local`; fill only project URL and public publishable key. Never add a secret/service-role key to any VITE_ variable.
7. Run `npm ci`, then `npm run dev`. Open the printed localhost address.

### Direct database tooling without Docker
The connected integration can apply SQL. An optional direct PostgreSQL connection is also supported: place a database URL securely in the terminal environment as MOBILEDESK_DATABASE_URL, then run `node scripts/database.mjs migrate`. This applies each unchanged migration once and rejects edited applied migrations. Do not pass credentials as command arguments or commit them.
For pgTAP on a dedicated development database only: set MOBILEDESK_TEST_DATABASE=1 and run `node scripts/database.mjs test`. Tests run in a rolled-back transaction. No hosted reset command is supplied.

## Checks
- `npm run test`: frontend/error boundary tests.
- `npm run typecheck`: strict TypeScript.
- `npm run lint`: ESLint.
- `npm run build`: production bundle.
- Database pgTAP suite: supplied in supabase/tests. Old-token Storage/Edge integration requires an actual configured development project and separately created disposable test accounts; see docs/PROGRESS.md for what has run.

## Optional local stack (not required, not selected)
If Docker becomes available in future, `supabase start`, `supabase db reset`, `supabase test db` use config.toml. Local-only seed accounts: owner / LocalOwner-Only-2026!, cashier / LocalCashier-Only-2026!, technician / LocalTech-Only-2026!. NEVER run this seed against hosted data.

## Security notes
RLS is enforced in the database, including SELECT; a disabled staff row is denied even when an old JWT remains cryptographically valid. Secret keys are never bundled. The last active Owner is protected by a serialized trigger. Posted audit and repair timeline records are immutable. Payments, balances, catalog, inventory, purchasing, sales and repair intake use permission-checked database functions. See docs/API.md, docs/PERMISSIONS.md and docs/ASSUMPTIONS.md.

## Private photo access
Use src/lib/privatePhotos.ts. Uploads require cacheControl 0. Downloads use the live-authorized private-photo-download Edge Function and no-store responses. Direct Storage SELECT and signed URLs are deliberately denied to defeat cached authorization after staff disablement.

See docs/PROGRESS.md for actual hosted test results, security advisories and remaining verification limits.

## Phase 2
Open Ledger for party management, payments, advances/refunds, Owner account settlements, cash sessions and payment-method management. All money posts through Supabase functions. Full accounting rules and verified results are in docs/ACCOUNTING.md and docs/PHASE2_REPORT.md. The hosted development database does not contain the rolled-back test fixtures.

## Phase 3
Products contains the catalog, phone units, immutable stock movements, adjustments/transfers and stock counts. Purchases contains suppliers, purchase orders, receiving, used-phone intake, supplier returns/refunds and printable purchase receipts. See docs/PHASE3_REPORT.md for verified results and limits. Do not seed or reset the hosted development project; existing business data is preserved.

## Phase 4
Sales contains checkout, exact IMEI unit sales, split payments, advances, parked carts, history/receipts, customer returns/refunds and used-phone trade-ins. The hosted database acceptance suite passed and rolled back its fixtures. Details: docs/PHASE4_REPORT.md.

## Phase 5
Ledger party details include date-filtered receivable/payable statements, opening and running balances, printable payment/refund receipts, CSV export for the current page and reason-required Owner reversal controls. The database returns only the side the signed-in staff member may read. Details and rollback checks: docs/PHASE5_REPORT.md.

## Phase 6
Repair intake and the workshop are complete. Granular repair permissions and assigned-job reads are enforced. Photos use job-scoped private storage and a current-permission download gateway. Deposits, invoices, payments, stock and WIP reuse the existing financial and inventory ledgers. The full hosted rollback suite and report are in docs/PHASE6_REPORT.md; implementation scope and access boundaries are in docs/PHASE6_PLAN.md.

## Phase 7
Owner reports, immutable expenses and reversals, stock/debt reports, CSV/print actions and denomination-based cash closing are complete. Cashier access is limited to shared cash closing. See docs/PHASE7_REPORT.md and docs/PHASE7_PLAN.md.

## Phase 8
Complete: Owner business-data export, print center and offline/system-state handling. The JSON download is not a full database backup. The current Free project has no automatic backups, and the official Supabase CLI dump uses Docker, which was not used. Full project restore is unavailable in this browser and has not been verified. See docs/PHASE8_REPORT.md. The later design-board UI pass now styles the catalog and its product editor/detail/phone stock views along with the rest of the app; see docs/UI_BOARD_REPORT.md.
