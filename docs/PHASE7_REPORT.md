# Phase 7 completion report — 12 November 2026

Phase 7, Reports, Expenses & Cash Closing, is complete on the existing hosted development project `scwcjmeeosstloulgnnf`. No Docker or local Supabase stack was used.

## Delivered

- Added owner-only reports for selected dates, staff and customer/supplier: sales after returns, purchases net of supplier returns, gross/net profit, tax, cash received, credit collections, receivables/payables, sales by category, inventory cost/retail value, WIP, stock movement and debt aging.
- Added category filtering and an include-tax option for the headline sales figure. The category table stays labeled as before-tax sales.
- Added immutable expense records with Owner-only posting, payment-method choice, business date and note. Cash expenses are restricted to the active session date. Corrections create a linked reversal with a required reason.
- Added cash session breakdowns and denomination-based close. Each of ten PKR denominations is required once, counted values are validated, and the immutable close stores the denomination breakdown. Direct authenticated execution of the old close RPC is revoked.
- Added CSV export and print actions. Cashiers can see and close the shared drawer but cannot open Owner business or profit reports.
- Fixed a report aggregation query found during live acceptance: an empty repair-results period now returns a valid category list rather than a SQL error. This is captured in the second migration.

## Hosted migrations

Both migrations are saved locally with their hosted versions:

- `20261112155040_phase7_reports_expenses_cash_closing`
- `20261112160737_phase7_report_aggregate_runtime_fix`

## Verification

The hosted rollback acceptance suite returned **14/14 passing assertions**. It covered direct table/RPC restrictions, idempotent expense posting, one-time reversal, immutable expense rows, Owner report access, Cashier denial of Owner reports, Cashier cash-closing access, report payload shape, and counted-close validation. The test used temporary Owner/Cashier accounts and a non-cash expense, then rolled back the transaction.

Follow-up read-only checks found **zero** temporary test accounts, Phase 7 test expenses or Phase 7 reversals. The existing open cash session and existing business records were left unchanged.

Frontend verification passed **24/24 tests**, strict TypeScript, ESLint and the production build. The build reports Vite's large-main-chunk advisory; it does not fail the build. An Owner browser smoke check loaded Reports and showed live date/category/staff/party filters and current ledger-derived totals; no transaction was submitted.

Supabase health advisors returned no findings. Project-wide advisor notices: 25 RLS-enabled tables have no policies (their client grants are revoked, including the three new Phase 7 tables); 77 authenticated `SECURITY DEFINER` RPCs are visible to the linter and validate permissions in their functions; leaked-password protection remains disabled in Auth. Performance advisors report 6 unindexed foreign keys and 84 unused indexes, many expected on a low-activity development project. None is a Phase 7 health error.

## Notes

- Profit uses recorded cost snapshots for product sales and repair parts. Unrecorded labor and non-ledger accounting adjustments are outside these totals.
- The include-tax control affects the headline sales figure. Profit and the category sales table remain based on their explicitly labeled before-tax ledger amounts.
- Phase 8 is complete; see `PHASE8_REPORT.md`. Product UI redesign remains deferred for its separate pass.
