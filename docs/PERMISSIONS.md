# Phase 1 permission matrix
| Permission | Owner | Cashier | Technician |
|---|---|---|---|
| Application access | Yes | Yes | Yes |
| Read shop settings | Yes | Yes | No |
| Manage settings | Yes | No | No |
| Manage staff / permissions | Yes | No | No |
| Read audit | Yes | No | No |
| Submit used phone identity | Yes | Yes | No |
| Read seller documents | Yes | No | No |
| Read / upload repair photos | Yes | Yes | Yes |

The Owner can adjust non-privileged role permissions. Owner grants and security permissions cannot be assigned away through the UI. The UI role claim is a hint; database staff membership is always authoritative. Phase-specific permissions will be added with their actual workflows.

## Phase 2 additions
| Capability | Owner | Cashier | Technician |
|---|---|---|---|
| Read/manage customer parties | Yes | Yes | No |
| Change credit limits | Yes | No | No |
| Customer account read / payment / advance / refund | Yes | Yes | No |
| Supplier account read / payments | Yes | No by default | No |
| Opening balances, reversals, account settlements | Yes | No | No |
| Open/close shared cash session | Yes | Yes | No |
| Manage payment methods | Yes | No | No |

Privileged financial mutations check the live Owner role directly. Read RPCs and supplier projections obey current per-side permissions; removing ledger.read blocks the next account lookup. No cost/profit columns were added to the browser’s financial tables.


## Phase 3
Owner: catalog/reference edits, wholesale/cost/purchase reads, receiving, supplier returns, stock management/counts, private seller identity/photos and cleanup. Cashier: safe catalog/stock reads and used-phone submission with write-only identity; only own masked used-purchase receipts. Technician: no added catalog/purchase grants in this phase. Costs and full seller identity remain Owner-only even if another read permission is configured. Internal stock/cost helpers have no authenticated EXECUTE grant.

## Phase 4
| Capability | Owner | Cashier | Technician |
|---|---|---|---|
| Read catalog and sell products / exact phone units | Yes | Yes | No default grant |
| Apply discounts | Up to 100%; may approve below cost | Up to 5%; below-cost posting blocked | No default grant |
| Split payments, use customer advances, park own sale | Yes | Yes | No default grant |
| Read sales, process returns/refunds, record trade-in | Yes | Yes | No default grant |
| Reverse trade-in / approve remaining credit | Yes | No | No |
| See stock and sale-line cost | Yes | No | No |

Sale, return and trade-in tables have RLS enabled with direct client access revoked. Staff read and post only through RPCs that validate the live permission and role. Trade-in reversal additionally requires the live Owner role.

## Phase 5 statements and corrections
| Capability | Owner | Cashier | Technician |
|---|---|---|---|
| Read receivable statement | Requires `ledger.read` | Requires `ledger.read` | No default grant |
| Read payable statement | Requires `payables.read` | No default grant | No default grant |
| Print payment/refund receipt | Same per-side statement read permission | Same per-side statement read permission | No default grant |
| Reverse payment, refund, account settlement or allocation | Owner only; reason required | No | No |

`get_party_statement` checks `parties.read` plus the requested account-side permission on every call. It returns only the selected party and account, and never exposes seller identity or purchase costs. Trade-in settlements cannot be reversed through the generic account-settlement action.

## Phase 6 repair access
| Capability | Owner | Cashier | Technician |
|---|---|---|---|
| Create repair intake and see the shop job list | Yes | Yes | No |
| Read assigned workshop jobs and diagnose/update status | Yes | No | Assigned jobs only |
| Issue parts and record install/return/loss | Yes | No | Assigned jobs only |
| Revise/approve estimates | Yes | Yes | No |
| Deposit, invoice, payments, delivery/cancellation | Yes | Yes | No |
| Create/manage covered warranty claims and no-charge closeout | Yes | Yes | No |
| Upload/view assigned-job photos | All shop jobs | All shop jobs | Assigned jobs only |
| Read exact WIP, loss and recognized repair costs | Yes | No | No |

`get_repair_data` and `get_repair_job` check live permissions and assigned-job ownership. RLS limits direct row reads to shop intake/close roles or the signed-in Technician's assigned jobs; direct job writes and direct event reads are revoked. Finance projections redact costs from Cashier/Technician. Storage uploads are checked against the job UUID in the path; the download gateway rechecks active staff and job access for every request.

## Phase 7 reports, expenses and cash closing
| Capability | Owner | Cashier | Technician |
|---|---|---|---|
| Read business, profit, stock valuation and debt reports | `reports.read` | No default grant | No default grant |
| Post or reverse an expense | Yes; reversal reason required | No | No |
| View active/closed cash sessions and denomination history | `cash.manage` | `cash.manage` | No default grant |
| Open or close the shared cash session | `cash.manage` | `cash.manage` | No default grant |

Expense and report RPCs re-check Owner/report permission on every request. Cash closure requires one valid count for each supported PKR denomination; direct client table reads/writes and the pre-count close RPC are revoked.
