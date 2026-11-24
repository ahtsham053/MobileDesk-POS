# Accounting and financial posting

## Authoritative amounts
PostgreSQL is authoritative. Money is numeric(14,2); inputs must be decimal strings with at most two decimal places. Client arithmetic uses integer paisa (BigInt), never floating-point money. The server checks limits and recomputes available balances. Later stock costs will use numeric(14,4), without changing this monetary core.

## Separate party accounts
Each party has independent receivable and payable accounts. Receivable = debit minus credit; positive means the customer owes the shop. Negative is displayed as Advance Rs X. Payable = credit minus debit; positive means the shop owes the supplier. Negative is supplier credit. The two accounts never net automatically.

Charge documents debit receivables or credit payables. Incoming customer payments credit receivables. Outgoing supplier payments debit payables. Customer refunds debit receivables; supplier refunds received credit payables. Reversals append the exact opposite effect, preserving originals. Every posting writes its source, immutable ledger, allocations, current cash-session movement if relevant and audit in one RPC transaction.

## Sources, payments and advances
financial_sources is the single funded source of value. payments is its payment-specific extension. customer_advances registers sources that may have unallocated credit, including supplier credit; it is not a second payment or a second ledger entry. A fully allocated payment can have a registry row with ZERO available credit.

Source available = original funding minus all effective payment/advance allocations from that source minus active refunds. A reversed payment has zero availability. Reversing a refund removes its consumption of the same source. No allocation is allowed above the document open balance or this shared source availability. Thus a rupee cannot be spent as both payment and advance.

Allocations are insert-only and explicitly typed payment, advance or settlement. Corrections append allocation_reversals. Effective allocation = amount minus linked reversal amounts. Value received on an invoice is the sum of effective allocations of all three types, once each; the advance source or settlement origin is never added again. Open balance = total minus effective allocations minus applied return credit. Refunds of available advances do not create sales or profit.

Party statements read only `party_ledger_entries`. Receivable running balances use debit minus credit; payable running balances use credit minus debit. A selected start date shows the immutable balance before that date as opening balance; each visible row adds its side-adjusted effect. Closing balance is the opening amount plus all filtered ledger effects, independent of the current page. Payment and refund receipts reference their canonical records and are printable from the browser. Corrections append linked reversal records with a required reason; they do not edit the original ledger row.

Automatic allocation is oldest due date, then document business date, then number. Manual allocation is supported. Cross-party and cross-account allocations are rejected. Reversing an allocation does not change cash or the party ledger; it changes which document is settled. Payment reversals also reverse their remaining effective allocations. A payment with active refunds cannot reverse until those refunds have been corrected.

## Return integration boundary
return_credits stores the amount applied to outstanding debt separately from released funded credit. Allocation reversals cannot reduce value received below released return credit. Sale and purchase returns create validated return sources in the same posting transaction. Sale returns are capped at the remaining sold quantity and use proportional line values, with the final return receiving any rounding remainder. A return first reverses open receivable; only the excess is released for refund or later credit. No public endpoint can manufacture return credit.

## Settlements
An Owner account settlement credits receivables and debits payables by the same explicit amount. It is bounded by both net balances and allocated to open documents on each side. It never moves cash. Reversal adds linked opposite ledger entries and allocation reversals.

The same internal settlement engine supports trade-in with an exact sale and used-phone purchase. Its amount cannot exceed either document’s open balance; the purchase/sale pair is unique. Generic account-settlement reversal refuses trade-in records. Reversal is Owner-only and appends linked corrections. It recovers the trade-in value through payment, unused return credit, or an Owner-approved remaining credit before the acquired phone is returned to the seller. Reversing a trade-in does not erase the original sale, purchase, settlement or device history.

## Anonymous walk-ins
Anonymous walk-in sales have no party account and create no party ledger entries. They require full settlement from split payments and cannot use advances or trade-ins. Each payment is allocated exactly once, leaves zero unsupported advance and links cash when required. Cash tender and change are recorded separately from the amount applied to the invoice. A later walk-in return can issue a released return credit that is refunded through the same source controls; it does not create an anonymous customer account.

## Cash drawer
Cash session opening is a cash-count starting point, not revenue. One session can be open for the shop. Each cash movement is unique by source type/id; non-cash methods add no movement. Collections increase cash, supplier payments and customer refunds decrease it, supplier refunds received increase it. A payout cannot exceed drawer cash. Opening + sum(movements) = expected closing cash. Counted minus expected is the closing difference.

A global transaction lock serializes posting with open/close; party account rows are locked in consistent order. A closed session is immutable. Corrections use the next current session. Payment method drawer behavior cannot change after history exists, including when reversing an inactive method.

## Dates and numbering
All financial dates are derived on the server using Asia/Karachi, with UTC timestamps retained. Opening balances precede the fixed shop go_live_date. Posted opening balances cannot be edited or repeated for an account. Opening documents use the shared ADJ counter because the specification does not define a separate opening prefix. INV, PUR, UPP, RIN, RCP, SPY, REF, SET, TIS, SRN, TRR and CSH use the common gapless transaction counter. Rollback rolls back the counter, documents and idempotency claim together.

## Exact installment example (verified in pgTAP)
| Entry | Debit | Credit | Running receivable |
|---|---:|---:|---:|
| Sale | 1,500 | 0 | 1,500 |
| First payment | 0 | 500 | 1,000 |
| Later payment | 0 | 200 | 800 |
| Later payment | 0 | 300 | 500 |
| Later payment | 0 | 100 | 400 |

Invoice total stays Rs 1,500. Effective allocations total Rs 1,100, leaving Rs 400. Every row remains visible in the immutable ledger; the later payments are collections, never new revenue. This is a transactionally rolled-back database fixture, not live shop data.

## Revenue boundary
Payments, installments, advances, account settlements, cash opening/closing and refunds of advances are not new sales or profit. A sale records its recognized invoice total and a cost snapshot on each line when stock leaves; payment collection does not create a second sale. Return credits reverse the original sale value under the return rules above. Line costs are exposed only in the Owner projection.

## Phase 7 expenses and reporting
Expenses are separate immutable operating-cost records. Posting records category, amount, payment method, business date, actor and note; if the method affects the cash drawer, the expense must match the active cash-session date. Reversal records the reason and moves the same amount back through the original method without changing the original expense. Net expenses equal posted expenses less linked reversals in the selected reporting range.

Business reports read canonical sales, return, purchase, repair, inventory, party and expense records. Net sales is after returns and before tax; gross profit includes recorded product and repair-part costs; net profit subtracts net expenses. The headline may show sales including tax, while category and profit calculations stay labeled before tax. Stock value uses recorded phone acquisition cost or current average cost for other products. WIP remains separate from on-hand inventory. Cash session counts reconcile a physical close and do not create revenue or alter movement totals.

The close RPC requires exactly one count for each supported PKR denomination, stores immutable counts against the close record, and computes counted cash and difference from server-side denomination values. Reports and expense details are Owner-only; cash-session views remain available to Cashier and Owner.
