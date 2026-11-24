# Phase 6 — Repair intake and workshop

Status: **complete**. Deployed to the hosted development project `scwcjmeeosstloulgnnf`; Docker was not used. Completion evidence and remaining verification limits are in [PHASE6_REPORT.md](PHASE6_REPORT.md).

## Delivered

1. **Intake and assignment** — Customer lookup or new customer creation, normalized duplicate-phone checks, alternate contact, device/IMEI/condition/accessories, issue tags and notes, estimate, promised date, technician assignment, consent, optional private condition photos and an auditable received event.
2. **Diagnosis and estimate approval** — Append-only diagnosis notes and estimate revisions; approval is bound to the exact revision and must be repeated after a change. Technician status changes require an assigned job, diagnosis and current approval.
3. **Workshop and parts** — Assigned-technician board and detail dialog; issue a stocked repair part once, snapshot cost into WIP, then record installed, unused return or loss. Unresolved dispositions prevent closeout/cancellation.
4. **Deposits, invoice and delivery** — Deposits, receivables, payments and refunds use the existing financial ledger and cash-session rules. The single final invoice applies its reserved deposit once, recognizes WIP cost once and blocks delivery while an amount remains due.
5. **Cancellation and warranty** — Cancellation settles unused deposits as refund or customer credit and blocks installed/unresolved parts. Covered phone sales or repair invoices can start a linked comeback; warranty parts and labor are no-charge and completion recognizes WIP cost without creating an invoice.
6. **Private photos and cost protection** — Repair photos use an assigned-job path, upload checks and a private download gateway that checks the live staff session and job assignment. Non-Owners cannot read exact WIP, loss, invoice-cost or warranty-cost values through the timeline or finance projection.

## Data and access boundaries

- All repair tables use row-level security. Job/event direct writes are revoked; staff mutations use authenticated, idempotent RPCs.
- `repair_job_events` direct reads are revoked; `get_repair_job` returns an event projection that removes internal cost fields for non-Owners.
- Owner can access shop-wide repair jobs and exact costs. Cashier can intake, approve and close jobs. Technician can diagnose, update and issue/dispose parts on assigned jobs only.
- Inventory, WIP, customer receivables, payments, refunds and cash movements use the existing Phase 2/3 ledgers; no duplicate balance system is introduced.
- Acceptance fixtures run in a transaction and are rolled back. The hosted development database has no repair jobs, repair events, QA stock, payments or temporary QA accounts after verification.

## Hosted migrations

The applied migrations are saved locally under `supabase/migrations/` with their hosted versions. They cover intake/RLS, diagnosis and WIP, billing and closure, warranty and private photos, event-cost redaction, foreign-key indexes, and live-test fixes for customer intake, job projection, payment audit, warranty source listing, warranty completion, cancellation and photo path validation.

## Acceptance checks

The hosted Phase 6 rollback suite passes **37 assertions** across intake idempotency, estimate re-approval, deposits, inventory/WIP, invoice balance, delivery, cancellation refund/credit, warranty closeout, assigned-job privacy, photo access and temporary-data cleanup. See [PHASE6_REPORT.md](PHASE6_REPORT.md) for frontend checks, regression results, advisors and limits.
