# Phase 8 — Administration, receipts and system states

## Status

**Complete** on 12 November 2026. The hosted migrations are applied and saved locally. The Products catalog redesign remains deferred until the functional phases are complete.

## Delivered

1. Owner-only business-record export, metadata-only export history, sensitive-file warning, offline/loading/error states and an 8 MiB size cap. The export is JSON business data, not a database snapshot.
2. A searchable Print Center for persisted sales receipts/invoices, sales payment receipts, purchase documents, repair intake/delivery documents and party statements. It uses existing permission-filtered records; no sample transactions were added.
3. Offline guidance that keeps an unsent sale on screen and does not submit or replay it automatically after reconnecting.
4. Clear recovery wording: this browser has no restore control. The project uses Supabase Free, which has no automatic backups. Supabase's documented CLI dump uses Docker, which was not used under the user's instruction. Full-project backup/restore is therefore not configured or claimed as complete.

## Acceptance and verification

- Owner authorization, export exclusions and export-history privacy are covered by the Phase 8 hosted rollback suite.
- The JSON download and Owner-only UI are covered by frontend tests. No live business export file was created during verification; a mock UI payload and a rolled-back hosted export were used.
- Print Center rendered in the Owner browser. The project had no saved documents, so the correct empty state was shown.
- Hosted migration list confirms all Phase 8 migrations are applied. Phase 8 tests roll back, and follow-up counts show no `qa8` accounts, staff or export audit residue.
- TypeScript, ESLint, production build and frontend tests passed. The build retains the existing large initial bundle advisory.
- See [PHASE8_REPORT.md](PHASE8_REPORT.md) for commands, results, limitations and the remaining database security advisory.

## Full database recovery boundary

The JSON export does not include Supabase Auth credentials, Storage photo binaries, project settings, or executable schema/migrations. It is not a restore file. The official Supabase backup guide documents its managed backup options and CLI workflow: <https://supabase.com/docs/guides/platform/backups>. Supabase's CLI database dump runs `pg_dump` in a Docker container, so that route was not run. No full database backup or restore has been verified in this Docker-free project.

## Deferred UI work

The full Products catalog visual redesign was intentionally left untouched. After the functional phases, the requested product detail view was added as a separate page while the catalog list stayed in place. See `PRODUCT_DETAIL_UI_REPORT.md`.
