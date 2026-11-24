# Phase 6 completion report — 12 November 2026

Phase 6 is implemented on the hosted development project `scwcjmeeosstloulgnnf`. No Docker/local Supabase stack was used. The repair workflow is connected to the shop's existing financial and inventory ledgers.

## What shipped

- Responsive repair intake, workshop board, linked warranty board and repair-job detail modal in the app.
- Customer and device intake, technician assignment, idempotent posting and duplicate-phone protection.
- Diagnosis history, immutable estimate revisions, exact-revision customer approval and status guards.
- Stock-safe part issue, unused returns and loss recording; WIP tracks exact cost privately and is recognized once at paid repair closeout or warranty completion.
- Deposits, final invoices, split balance collection through existing payment methods, refund/credit cancellation, and no-delivery-with-balance guard.
- Warranty claims linked to eligible original phone sales or repair invoices, with no-charge repair closeout.
- Private condition/progress/completion photos stored by job path and downloaded only through the live-permission gateway.
- Sensitive part and warranty cost values removed from technician/cashier repair timelines; direct event-table reads are revoked.

## Hosted database and privacy verification

The hosted migrations are recorded in Supabase and mirrored under `supabase/migrations/`. The `private-photo-download` Edge Function is active at version 4; it validates the signed-in user and current staff access in the function, then checks job authorization before streaming a private repair photo with `no-store` headers.

The Phase 6 acceptance suite passed **37 rollback assertions**. It exercised a new repair customer, idempotent intake, changed estimates and re-approval, deposit limits, shared stock movement, WIP issue/recognition, invoice/deposit/balance math, delivery, cancellation as customer credit and refund, linked repair warranty, no-charge replacement parts, Owner-only costs, assigned-technician boundaries and photo upload/download authorization. After rollback, read-only checks found **0 repair jobs, 0 repair events, 0 temporary Auth users, 0 QA products, 0 QA stock adjustments and 0 QA payments**.

During these acceptance checks, fixes were applied for a new-customer phone-name collision, duplicate timestamp projection, repair-payment audit UUID type, warranty-source union shape, warranty/cancellation record aliasing, and photo-path dot matching. The acceptance suite passed after those fixes.

## App checks

- TypeScript typecheck passed.
- Frontend suite passed: 24 tests across 4 files.
- ESLint passed.
- Production build passed. Vite reported one larger-than-500-kB initial JS chunk; the Repair workspace remains lazy-loaded.
- Browser smoke check loaded the Owner Repairs screen and empty board. The project currently has no active Technician, so intake fields are correctly disabled with an instruction to add a Technician under Users & roles. No temporary Technician or repair data was left in the project.

## Regression and advisory notes

- Phase 3 hosted regression suite passed **79/79** and Phase 4 passed **54/54** in rollback transactions. Phase 1's selected audit assertion passed; Phase 5 returned its verified statement snapshot and prior completion evidence remains in `PHASE5_REPORT.md`.
- The Phase 2 hosted regression rerun returned an expired Supabase SQL confirmation before execution. The latest previously recorded **95/95** Phase 2 result is in `PHASE5_REPORT.md`; this turn did not change Phase 2 data or schema.
- Supabase health advisors returned no findings. Project-wide security lints still report 22 RLS tables without policies (including private repair cost tables with all client grants revoked), 72 authenticated `SECURITY DEFINER` RPCs (guarded application APIs), and leaked-password protection disabled in Auth. Performance lints report 6 unindexed foreign keys outside Phase 6 and 80 unused indexes; the new repair indexes are unused while there are no real repair jobs. The Owner can enable leaked-password protection in Auth settings as a separate project security improvement.

## Files

- Scope and data boundaries: `PHASE6_PLAN.md`
- RPC and ledger details: `API.md`
- Role access: `PERMISSIONS.md`
- Acceptance SQL: `../supabase/tests/006_repair_workflow.test.sql`
