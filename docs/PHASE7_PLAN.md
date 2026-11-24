# Phase 7 plan — Reports, expenses and cash closing

## Status

**Complete** on 12 November 2026. Hosted database migrations are `20261112155040_phase7_reports_expenses_cash_closing` and `20261112160737_phase7_report_aggregate_runtime_fix`.

## Scope delivered

- Owner-only date-range reports for sales, purchases, gross/net profit, tax, expenses, stock valuation, work in progress, receivable/payable aging, stock movement and the latest posted count reconciliation.
- Owner filters for date range, staff and customer/supplier; category filtering for the sales breakdown; a sales figure toggle for including recorded tax.
- Append-only expense posting and reason-required linked reversals. Cash expenses use the current cash session; non-cash methods do not move drawer cash.
- Cashier/Owner shared cash-closing screen with movement breakdown, denomination count, variance and recent closed sessions.
- Exact one-of-each PKR denomination validation; saved denomination counts are immutable, and clients cannot call the old close RPC directly.
- CSV export and browser print for current report views.
- No fixture sales, expense, inventory or cash-session transactions were left in the development project.

## Verification

- Hosted rollback acceptance: 14/14 pgTAP assertions passed. It checked permission boundaries, immutable/idempotent expenses and reversals, report responses, cashier cash access, counted-close validation and the direct-close RPC revoke.
- Rollback residue query: 0 temporary Owner users, 0 temporary Cashier users, 0 Phase 7 expenses and 0 Phase 7 reversals.
- Frontend: 24/24 tests, typecheck, ESLint and production build passed.
- Owner browser smoke check loaded the Reports page and live reports without submitting a transaction.
- Supabase health advisor: no findings. Security and performance notices are summarized in `PHASE7_REPORT.md`.

## Boundaries and next work

- Report totals use recorded ledgers and acquisition/sale cost snapshots. They do not estimate labor cost that was never recorded.
- The cash session already open during Phase 7 verification remains untouched.
- Product catalog visual redesign remains deferred until planned functional phases are finished.
- Phase 8 is complete; see `PHASE8_REPORT.md` for the business export, Print Center, offline behavior and the documented full-backup limitations. Product UI redesign remains deferred until separately requested.
