# Phase 3 — Catalog, inventory and purchasing

Implemented on the existing hosted development Supabase project without Docker. The local website remains at http://127.0.0.1:5173. Phase 4 has not started.

## Delivered

- Products, categories, brands and phone models; unique SKU/barcode, compatibility, retail/wholesale prices, immutable price history, warranty, reorder level, archive/reactivation with stock/WIP/open-order blockers.
- Exact physical phone units with cross-slot unique Luhn-valid IMEIs, optional serial, condition/specification/PTA metadata, inspection, immutable events and acquisition history. Missing/unreadable IMEI requires the active Owner and a reason, and receives a unique MD-U internal identifier. A serial number does not bypass this rule.
- Immutable per-acquisition phone costs and per-outgoing-movement cost snapshots. Repurchases reuse the physical unit and create a new acquisition; restoration uses the original acquisition and stored cost. Earlier outgoing cost remains unchanged.
- Quantity stock in sellable, quarantined and damaged buckets; weighted average cost at four decimals; nonnegative balances; adjustments, opening stock, transfers and movement history. WIP has a separate registry and is excluded from on-hand valuation.
- Draft/approved/partially received/closed/cancelled purchase orders, partial receipts, exact phone intake, supplier/invoice uniqueness ignoring case and surrounding spaces, over-receipt protection, atomic payable/payment/stock posting.
- Used-phone intake, ownership declaration, functional checklist, private seller identity/photos, masked receipt, funded payment and remaining payable. Cashier can submit but cannot retrieve full CNIC, purchase history or costs. The submitted form clears on success/cancel. Raw identity is not retained in a retry signature; only a SHA-256 fingerprint is kept in component memory. No business records are stored in browser persistence.
- Supplier returns tied to original lines/acquisitions, exact final rounding remainder, credit against original outstanding first, bounded funded excess, supplier refund and linked return reversal. Refunds and payment allocations reuse Phase 2 records.
- Draft physical counts, stale-snapshot rejection, posted count locks and reasoned variance adjustments. Owner-authorized IMEI exceptions are immutable and exclude the named phone from variance without silently removing it from stock.
- Purchase and masked used-phone receipts with browser print controls. Owner private identity/photo view, a live-authorized download gateway and an Owner-triggered abandoned-upload cleanup. Cleanup claims only unlinked seller uploads older than 24 hours; shared path locks prevent a concurrent purchase from linking a claimed file. Storage deletion uses the Storage API, not SQL.
- Products and Purchases screens follow the existing navy/teal shell, responsive forms, real empty states, search, pagination, disabled offline posting and idempotent retries. Supplier account/payment links open the existing Ledger workspace.

## Verification

| Check | Result |
|---|---|
| Phase 3 pgTAP | 79 assertions passed, 0 failed; rolled back |
| Phase 1 regression | 22 assertions passed, 0 failed; rolled back |
| Phase 2 regression | 95 assertions passed, 0 failed; rolled back |
| Frontend suite | 24 tests in 4 files passed |
| ESLint | Passed |
| Strict TypeScript and production build | Passed |
| Anonymous HTTP requests | Inventory RPC, private-photo download and upload-cleanup gateway each returned 401 |
| Owner browser review | Catalog, product editor, receiving and used-phone intake loaded; unsaved seller form clear verified; narrow layout inspected |

The Phase 3 suite receives three exact phones and twenty cables, rejects duplicates and negative stock, verifies supplier payable/credit/refund, partial/repeated returns and the exact rounding remainder, weighted average cost, count staleness/locking/IMEI exception, used-phone buying and idempotency, repurchase cost preservation, Cashier cost/identity isolation and retained disabled-user claims. The earlier-profit acceptance is verified at the immutable outgoing-cost boundary; actual sales and sale profit screens belong to Phase 4.

The financial regression now scopes its failed-payment count to its own parties and temporarily isolates any existing drawer inside its rolled-back transaction. It does not require an empty development project or persist changes to the user's drawer. Test fixtures, identities, financial records and inventory records do not remain after the transaction. Browser review did not post invented business transactions.

## Security and operating decisions

All exposed base tables have RLS. Browser roles receive no direct stock/purchase mutation grants. Cost and seller-identity tables are private with no browser table grants. Posting RPCs have explicit authenticated execution grants, an empty search path, live staff checks and transactional writes. Internal helpers are not executable by browser roles. Cleanup claim/completion functions are service-role-only and recheck the active Owner actor.

Supabase advisors report the intentional authenticated SECURITY DEFINER posting API and intentionally policy-free private tables (deny by default). No missing public RLS or FK indexes were reported. Unused indexes are retained for future workloads. Existing Free-plan leaked-password protection and initial-bundle size advisories remain; no paid feature was enabled.

Private-photo and cleanup Edge functions perform JWT validation themselves with Auth getUser and a live staff lookup. Gateway verify_jwt is disabled to support the current publishable-key setup; unauthenticated calls were confirmed denied. No secret/service key is bundled in the frontend.

Physical phone loss is recorded as `written_off`, an explicit extra terminal status with reason and immutable movement. It supports count shortages and a linked exact-acquisition restoration, instead of pretending a missing phone is sold or returned to a supplier.

The abandoned-upload cleanup is available for the Owner to run. No existing business photo was deleted as part of verification. Browser printing has a dedicated receipt layout; printer hardware and actual paper output were not tested. Full dashboard/reports, sales/trade-in, installments and repairs remain their scheduled phases.

Advisor references: [intentional authenticated posting API](https://supabase.com/docs/guides/database/database-linter?lint=0029_authenticated_security_definer_function_executable), [private deny-by-default tables](https://supabase.com/docs/guides/database/database-linter?lint=0008_rls_enabled_no_policy), [unused indexes](https://supabase.com/docs/guides/database/database-linter?lint=0005_unused_index), [password protection](https://supabase.com/docs/guides/auth/password-security#password-strength-and-leaked-password-protection).

Final fixture verification: 0 QA staff, 0 QA Auth users, 0 hosted products/receipts/seller identities left by tests. The pre-existing one party, one payment, one open drawer and one active Owner remain.
