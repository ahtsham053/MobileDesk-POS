# Phase 5 — Party statements, receipts and corrections

Status: implemented and verified on hosted development Supabase project `scwcjmeeosstloulgnnf`, without Docker. Existing party, sale, purchase and payment data was preserved.

## Delivered

- Date-filtered receivable and payable statements with an opening balance, side-aware running balance, closing balance and 50-row pagination.
- CSV export of the visible statement page.
- Printable payment, refund and account-settlement receipts linked to their canonical records. Payment receipts show method, context, reference, notes, cash tender/change and effective invoice allocations where applicable.
- Owner correction controls for payment, refund and account-settlement reversal, plus partial payment/advance allocation reversal. Every correction requires a reason and posts through the existing idempotent RPCs.
- Existing product page layout was not changed. Trade-in settlement reversal remains blocked in the generic account-settlement flow.

## Database and security

- Added `public.get_party_statement`, a read-only RPC that requires `parties.read` and the requested side permission (`ledger.read` or `payables.read`) on every call.
- Statement balances come only from immutable `party_ledger_entries`; customer and supplier accounts remain separate. Opening balance is derived from entries before the selected start date, while closing balance covers the entire selected period rather than the current page.
- Added a private helper for safe payment/refund/settlement receipt detail. It is not executable by browser roles. No new tables or direct browser table grants were added.
- Hosted migration: `20261112112244_phase5_finance_statements`.

## Verification

| Check | Result |
|---|---|
| Phase 5 hosted pgTAP checks | 14 assertions, plan `1..14`; rolled back |
| Phase 5 behavior snapshot | Opening Rs. 50, closing Rs. -50, 2 entries, payment receipt Rs. 120, refund linked to its payment |
| Cashier access check | Receivable statement readable; correction flag false; payable statement denied |
| Phase 2 financial regression | 95 assertions passed; rolled back |
| Phase 3 inventory/purchase regression | 79 assertions passed; rolled back |
| Frontend tests | 24 passed in 4 files |
| TypeScript, lint and production build | Passed |
| Owner browser review | Live advance statement, printable receipt preview and reason-required correction dialog displayed correctly |
| Supabase security, performance and health advisors | No findings after the migration |
| Phase 5 QA residue query | 0 test parties, payments or refunds remained |

The real Owner browser review used an existing customer advance; no correction was submitted and no live transaction was changed. Physical printer output was not tested. The production build still reports the existing large initial JavaScript chunk. CSV export downloads the visible page, so move through the statement pages to export the rest.

## Next phase

Phase 6 is the repair/workshop workflow shown in the supplied design board: intake, diagnosis and approval, technician job board, parts issue/return, WIP reconciliation, billing/delivery, cancellation and warranty claims. The Products redesign stays deferred until the planned functional phases are complete.
