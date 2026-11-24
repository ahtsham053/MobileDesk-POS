# Phase 4 — POS & Sales

Status: implemented and verified on hosted development Supabase project `scwcjmeeosstloulgnnf`, without Docker. Existing business records and the Products page layout were preserved.

## Delivered

- Sales workspace with item search/scan, exact phone-unit selection, customer accounts and walk-in sales, discounts, tax and rounding.
- Server-calculated quotes and atomic, idempotent sale posting across invoices, stock/IMEI movements, party ledger, payment allocation, cash session and audit.
- Split payment methods, customer advances, cash tender/change, parked carts without stock reservation, sales history/detail and 80mm/A4 print layouts.
- Returns with exact remaining-quantity checks, line-value rounding, sellable/quarantined/damaged dispositions, debt reversal and released return-credit refunds.
- Used-phone trade-in as a linked purchase and sale settlement. Seller identity is protected and masked in general sales data. Trade-in reversal is Owner-only and requires recovery before the acquired unit is returned.
- Live permission checks, a 5% Cashier discount ceiling, a server-side below-cost block for non-Owners, and Owner-only stock/sale-line cost fields.

## Hosted database

Applied migrations:

| Version | Migration |
|---|---|
| `20261112101954` | `phase4_pos_sales` |
| `20261112102014` | `phase4_returns_tradein` |
| `20261112102554` | `phase4_pos_sales_base_alias_fix` |
| `20261112102852` | `phase4_tradein_total_alias_fix` |

The two follow-up migrations qualify PL/pgSQL names uncovered by the live transaction tests. The successful acceptance run produced 54 passing assertions. The test ends with `ROLLBACK`; follow-up counts verified zero `QA-P4-*` products, `QA Phase4*` parties, related sales/returns/trade-ins and parked carts. The Owner account and business data were not used as test fixtures.

## Verification

| Check | Result |
|---|---|
| Hosted Phase 4 pgTAP acceptance | 54 assertions passed; rolled back |
| Frontend test suite | 24 tests passed in 4 files |
| Lint | Passed |
| TypeScript + Vite production build | Passed; existing large initial-chunk notice remains |
| Supabase health advisors | No findings |
| Owner browser review | Phase 4 Sales page and live checkout controls loaded |
| QA residue query | Zero test products, parties, sales, returns, trade-ins or parked carts |

## Advisor notes

- INFO: RLS is enabled without direct table policies on internal and Phase 4 tables. Authenticated clients have no direct table grants; reads and writes go through the permission-checked RPCs.
- WARN: authenticated callers can execute the posting/query `SECURITY DEFINER` RPCs. Those endpoints are intentionally exposed to signed-in staff, use an empty `search_path`, and check current staff permission/Owner role before work.
- WARN: leaked-password protection is a project Auth setting still disabled from earlier phases; it was not changed in this delivery.
- INFO: Supabase reports 59 unused indexes on the fresh development project. They are retained until representative workload data exists; review them before production scale-up.

Phase 5 delivered party statements, printable payment/refund receipts and Owner correction screens. Repair and workshop workflows are now Phase 6. The requested Products page redesign remains deferred until all planned phases are complete.
