# Phase 2 — financial core

Status: implemented and verified on hosted development Supabase, without Docker. No Phase 3 work started.

## Implemented
- Party add/edit, customer/shopkeeper/supplier roles, separate accounts, Owner-controlled credit limits and immutable dated opening balances.
- Canonical financial documents, funded payment sources, shared source availability, append-only allocations and allocation reversals.
- Customer/supplier payments, automatic oldest-due and manual allocations, advances, refunds and refund/payment reversals.
- Shared account/trade-in settlement engine, account settlement/reversal RPCs and protections against duplicate settlement and generic trade-in reversal.
- Permanent fully paid walk-in helper, without fake customers or party-ledger effects.
- Cash methods, singleton cash sessions, exactly-once cash movements, close/reconcile/lock, current-session corrections.
- Live RLS and posting authorization; no direct browser writes to financial tables. Supplier projections use SECURITY INVOKER views.
- Ledger workspace with party directory, party editor, customer/supplier payment form, advance application/refund form, Owner opening balance/settlement controls, cash open/close form and method management. No fake balances.
- Money helpers use integer paisa. Private financial functions remain uncallable by browser users. Posting retries retain the same key until the payload changes or commits.

## Actual verification
| Executed check | Actual result |
|---|---|
| supabase/tests/002_financial_core.test.sql through execute_sql | 95 passed, 0 failed; ROLLBACK |
| npm run test | 3 files, 17 tests passed |
| npm run typecheck | passed |
| npm run lint | passed |
| npm run build | passed; separate finance chunk; initial-bundle size warning remains |

The 95 financial assertions cover debit/credit conventions, exact installments, overpayment/advance accounting, double-count prevention, allocation/reversal/refund limits, immutable records, idempotent requests, transaction rollback, permissions including permission changes, account/trade-in settlements, walk-in full payment, one open cash session, cash/non-cash separation, corrections in the next session, supplier refund direction and exact closing cash.

Browser checks verified real empty directory loading, required Pakistani mobile validation in an unsaved draft, the five seeded payment methods and the cash-session screen. No test party, payment, fake revenue or open drawer was deliberately left in live data. Database tests ran within rolled-back transactions; no real financial transaction or external payment was executed.

## Design decisions
financial_documents and financial_sources are the permanent registry used by later sales, purchases, repairs and returns. Domain headers/lines will refer to registry IDs; current accounting is not a temporary substitute. Customer and supplier flows share the same allocation engine. supplier_payments, supplier_payment_allocations and supplier_allocation_reversals are read-only SECURITY INVOKER projections over canonical records, not duplicated money.

## Remaining scheduled work
Sales/stock/purchase screens are not Phase 2. Full ledger/statement/receipt and detailed correction interfaces were delivered in Phase 5; the reversal RPCs were already present and tested in Phase 2. Complete trade-in device recovery, return-line calculations and stock effects are Phase 4. Denomination cash-closing UI, dashboards and profit/revenue reports were delivered in Phase 7. Backup/export administration, print center and full offline/system-state review are Phase 8.

No new paid resources, public deployment or Docker setup was used. See ACCOUNTING.md, API.md, PERMISSIONS.md and ERD.md.

## Final security and regression review
- Phase 1 pgTAP regression: 22 passed, 0 failed.
- New public financial RPC execution grants are explicitly revoked from PUBLIC and anon, then granted only to authenticated. Five new regression assertions verify these grants. The final advisor scan contains no anonymous-executable function findings, missing-RLS findings or unindexed-foreign-key findings.
- Authenticated SECURITY DEFINER advisories are intentional for the permission-checked posting boundary: https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable . Every API authorizes against current staff data and every internal helper stays private.
- Existing Free-plan leaked-password-protection limitation remains: https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection . No paid plan was enabled.
- Development data verification after rollback: 0 live parties, 0 financial documents, 0 payments and 0 cash sessions. Only actual configuration (payment methods and permissions) is persisted.
- The final financial TAP output is saved in PHASE2_TEST_RESULTS.txt.
