# Phase 8 completion report — Administration, receipts and system states

## Delivered

- Added an Owner-triggered JSON business-data export and metadata-only history. The server checks the live Owner role, caps exports at 8 MiB, and records an audit event. It excludes authentication tables and login secrets, photo binaries, and idempotency/upload-cleanup internals. The UI warns that exports may contain seller CNICs and private repair costs.
- Added a central Print Center for persisted sales invoices/receipts, sales payment receipts, purchase receipts, used-phone purchase receipts, repair intake/delivery documents and party statements. Party statements continue through the existing permission-checked Ledger page.
- Added the actual business date to the sales-payment receipt projection.
- Clarified offline checkout behavior: an unsent cart stays in memory and reconnect does not post it automatically. Financial posting remains online-only.
- Kept the Products catalog layout unchanged. A separate follow-up added the requested product detail view; its real data and UI limitations are documented in `PRODUCT_DETAIL_UI_REPORT.md`.

## Hosted database changes

Applied and saved locally:

- `20261112162629_phase8_owner_business_export`
- `20261112163411_phase8_export_runtime_fix`
- `20261112164641_phase8_print_payment_dates`

The first hosted acceptance run caught a PostgreSQL-incompatible JSON helper. The follow-up runtime-fix migration replaced it with `jsonb_object_keys` counting and the suite then passed.

## Verification evidence

- Hosted Phase 8 rollback suite: **11 assertions passed**. It checked Owner-only export/history access, included business tables, excluded Auth secrets and photo binaries, and metadata-only history.
- Hosted Phase 4 sales regression after the receipt-date change: **54 assertions passed**.
- Frontend: **26 tests passed across 5 files**; typecheck and ESLint passed; production build passed.
- The build still prints Vite's existing large initial JavaScript chunk warning (about 710 kB); it does not fail the build.
- Owner browser smoke check opened the Print Center and showed its empty state because there were no saved documents to print. No business transaction was submitted.
- Hosted checks after rollback found **0** `qa8` test staff, **0** `qa8` Auth users and **0** test export audit rows.
- Supabase migration listing confirms all three Phase 8 migrations are applied. Health advisors returned no findings.
- The browser download flow was tested with an isolated mock payload; the database RPC was tested inside a transaction that rolled back. No real shop export file was generated during verification.

## Backup and restore limits

The Settings download is a business-data export, not a complete Supabase backup. It is limited to 8 MiB and omits Auth credentials, Storage photo binaries, project configuration and schema/migrations. Supabase Free does not include automatic backups. Supabase's official CLI database dump runs `pg_dump` in Docker; per the user's instruction, Docker was not used. Therefore this project has no verified full database backup or restore path configured. The browser does not offer restore. See the [official Supabase backup guide](https://supabase.com/docs/guides/platform/backups).

## Security observation to address separately

The current security advisor still reports `private.sales_discount_limits` with RLS disabled. A read-only hosted check confirmed the `anon` and `authenticated` roles have no direct `SELECT` privilege on that table. I left it unchanged because enabling RLS without confirming the intended internal access model could alter the posting function's behavior. Review its policy/access model before production. The advisor also reports Auth leaked-password protection disabled and authenticated `SECURITY DEFINER` functions; these are listed for review rather than silently changed as part of Phase 8.

## Current state

Phase 8 functional work is complete. Full-project recovery is explicitly not claimed under the current Free-plan and Docker-free setup. The separate product detail view is now implemented without changing the catalog list; the broader catalog redesign remains deferred.
