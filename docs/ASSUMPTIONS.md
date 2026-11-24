# Decisions and boundaries
- Confirmed project: C:\Users\Ch Ahtsham\Documents\Codex\MobileDesk. D:\Mobile POS was not writable in the original session.
- User explicitly requested no Docker: use a dedicated hosted Supabase development project. Do not require BIOS changes or virtualization.
- All 12 supplied boards are references. Financial and permission rules from specification v4 take precedence. Technician sales access shown on the administration board is not a default grant.
- Phases 1–6 are implemented. Phase 6 repair/workshop workflows use posted records and the existing ledgers. No invented sales, balances, stock or profit.
- No public deployment, paid plan, project deletion or pausing without the user's requested action. User chose to pause a project themselves to free their Free project allowance.
- Browser storage contains only Supabase session and normal UI preferences; no business records.
- Private downloads use a JWT-authenticated server gateway after live-test evidence of cached authorization on direct Storage URLs. No direct Storage SELECT or seller signed URLs. Repair photos use job-level authorization and the same live-permission gateway. See PROGRESS.md for the documented deviation from PDF Section 4C.
- All timestamps stored UTC and displayed in Asia/Karachi. Money posting uses the permanent Phase 2 database core; no temporary financial implementation.
- Admin Auth API and database mutations cannot share one SQL transaction. Disable fails closed (DB disabled and sessions deleted first). Create compensates by removing the new Auth account if staff registration fails. A failed enable may unban Auth while DB remains disabled, still denying application access. Retry is safe for disable/enable/role; duplicate usernames are unique.

- Opening balance documents use the shared ADJ numbering family; go_live_date is fixed in settings. Opening entries must precede it.
- Supplier payment/allocation projections reuse canonical payment records, so a supplier amount is never posted twice.
- Party statements, printable payment/refund receipts and detailed correction UIs are delivered in Phase 5; the posting/reversal functions remain append-only and permission-checked.

- Phone loss/count shortage uses explicit written_off status and a linked restoration, with a reason. It is not represented as a fictional sale.
- Missing IMEI always requires Owner approval and an internal identifier, even when a serial number is supplied.
- A used phone starts quarantined and requires an inventory inspection before release to available stock.
- Quantity supplier returns remove the carrying weighted-average cost while crediting the stored original invoice amount. Last partial returns absorb the exact original rounded remainder.
- Purchase receipt and used-phone receipt printing began in Phase 3; the central Print Center was completed in Phase 8.
- Owner-triggered cleanup removes only abandoned/unlinked private seller uploads older than 24 hours. Linked files are never eligible.
- Walk-in sales require full payment, do not create a customer ledger account and do not accept customer advances or trade-ins. Cash tender/change are recorded separately.
- Sale returns cannot exceed the unsold returned quantity. Returned stock enters the selected sellable, quarantined or damaged bucket; only released return credit can be refunded.
- Trade-in reversal is Owner-only and recovers the agreed value before returning the acquired phone. The original sale, purchase and settlement remain immutable history.
