# Phase 1 API
| RPC | Input | Output / effect |
|---|---|---|
| get_session_context | none | own active staff, live permissions, timeout; inactive raises STAFF_INACTIVE |
| save_settings | p_idempotency_key UUID, p_settings JSON | committed singleton settings; same payload retries reuse response |
| list_audit_events | p_offset >= 0 | latest 50 immutable events; Owner only |
| record_login | none | append login audit event |
| set_role_permission | p_role, p_permission, p_enabled | update non-protected role grant with audit |
| admin_staff_change | p_actor, p_target, p_action, p_data | service-role only; Edge Function internal; never browser callable |

POST /functions/v1/admin-staff accepts create, disable, enable, role, password. The function verifies JWT using Auth and requires an active Owner from the database BEFORE constructing a privileged client. verify_jwt=false is needed for modern publishable-key compatibility; in-function getUser verification remains mandatory. Passwords and tokens are never logged or stored in audit payloads.

Internal helpers: current_staff(), has_permission(text), require_permission(text), next_document_number(text,date), idempotency_begin(uuid,text,jsonb), idempotency_finish(uuid,jsonb). Only current_staff and has_permission are granted to authenticated for RLS; private schema is not exposed through REST.

## Private photo gateway
POST /functions/v1/private-photo-download accepts bucket (seller-documents or repair-photos) and path. Requires JWT plus current active staff permission. Streams an application/octet-stream Blob with X-Photo-Content-Type and no-store response headers. Direct Storage SELECT and signing are denied. Use src/lib/privatePhotos.ts and dispose blob URLs when previews close.

## Phase 2 financial RPCs
All mutations require p_idempotency_key UUID, live permission checks and one atomic transaction. Money arguments and returned amounts are decimal strings.

| RPC | Main inputs | Result |
|---|---|---|
| save_party | p_party JSON, optional p_id | party ID/name |
| post_opening_balance | party, side, amount, pre-go-live date, description | immutable document ID/number/total |
| post_party_payment | party, side, amount, method, optional allocations/reference/notes/context | payment ID/number/amount/allocated/available_advance |
| allocate_funds | source, document, amount, type payment or advance | allocation ID, remaining source and document balances |
| reverse_allocation | allocation, amount, reason | linked reversal ID; Owner only |
| post_refund | funded source, amount, method, reason | refund ID/number/remaining source availability |
| reverse_refund | refund, reason | linked opposite entry and restored availability; Owner only |
| reverse_customer_payment | payment, reason | reverses a customer or supplier payment and allocations; Owner only |
| post_account_settlement | party, amount, reason | explicit two-account non-cash offset; Owner only |
| reverse_account_settlement | settlement, reason | linked correction; refuses trade-in documents |
| open_cash_session | opening cash | session ID/number |
| close_cash_session | session, counted cash, notes | expected/count/difference; locks session |
| save_payment_method | name, drawer flag, active, optional ID | method ID; Owner only |
| get_cash_session | none | current open session and derived expected cash, or null |
| get_finance_data | optional party/search/offset | paginated parties, permitted balances, selected documents/funding sources, methods and current session |
| get_party_statement | party, receivable/payable side, optional from/to date and offset | side-permission-checked opening/closing/running balances, 50 immutable ledger rows, linked payment/refund/settlement receipt details and Owner correction context |

The private create_charge, allocate, source_available, ledger, cash_move, settle_accounts and post_walkin_payments helpers are never executable by anon/authenticated. Phase 4 posting RPCs call them inside sale/return/trade-in transactions. Walk-in sales require full settlement and no party-ledger entries. Return credit is created only by validated sale or purchase return workflows.


## Phase 3 RPCs
All mutation calls take p_idempotency_key UUID first. Amounts and unit costs are decimal strings (money two decimals; unit costs four). Functions validate live staff permissions before reading idempotent responses.

- save_catalog(key,p_kind,p_data,p_id=null): category/brand/model/product, controlled edits and archive.
- get_inventory(p_search='',p_product=null,p_offset=0): safe catalog/phone projection; Owner-only cost/wholesale/acquisition details; selected-product movements/history; count sheets. Product/unit pages 50, selected histories 100.
- save_purchase_order(key,p_data,p_id=null); change_purchase_order(key,p_order,p_action). Only drafts are editable; approved/partial orders are receivable.
- receive_purchase(key,p_data): supplier_id, optional order_id/due_date, supplier_invoice, expected_total, paid, method_id and lines[{product_id,order_line_id?,qty,unit_cost,units?}]. Each phone unit includes IMEI/specification/PTA fields; explicit repurchase is required for previously sold/returned physical units.
- buy_used_phone(key,p_data): seller_name/mobile/cnic, ownership_declared, functional checklist, product_id, price/paid/method_id, unit metadata, optional front/back private paths. Identity excluded from ordinary response, audit and general-purpose idempotency storage. New/private uploads use pending/<uploader_uuid>/<random_filename>.
- get_purchases(p_offset=0): Owner-only supplier/order/receipt/return projection with string amounts.
- get_used_purchase(p_receipt): masked printable receipt for its submitting staff member or Owner.
- get_seller_identity(p_receipt): Owner-only, audited full identity and private photo paths. Downloads still require the live Edge gateway.
- return_purchase(key,p_receipt,p_lines,p_reason): line_id/qty/exact phone unit IDs, optional quantity bucket. Applies to original purchase first and releases only funded excess.
- reverse_purchase_return(key,p_return,p_reason): Owner-only; released credit must be unused, exact phone acquisition/state must still match; appends linked corrections.
- adjust_stock(key,p_data): kind opening/adjustment, reason and exact lines; opening is dated go_live_date-1. Phone writeoff requires exact unit; restoration names original movement.
- transfer_stock(key,p_product,p_from,p_to,p_qty,p_reason); inspect_phone(key,p_unit,p_status,p_pta,p_reason).
- save_stock_count(key,p_lines,p_id=null): create snapshot or save draft observations. post_stock_count(key,p_count): recheck current stock and post variance atomically, then lock.
- authorize_count_exception(key,p_line,p_unit,p_reason): Owner-only immutable authorization excluding one expected phone from count variance.
- cleanup-seller-uploads Edge POST: JWT + live Owner check, claims eligible files, removes via Storage API and marks completion. Claim/completion database RPCs are service-role-only.

Supplier payments/refunds/allocations continue to use Phase 2 RPCs and canonical financial tables; Phase 3 does not create a second supplier ledger or cash engine.

## Phase 4 POS and sales RPCs
Mutations use an idempotency key and run atomically with stock, party ledger, allocations, cash and audit effects. Money values in JSON are decimal strings. Direct access to sales, return and trade-in tables is revoked; authenticated staff use these RPCs with live permissions.

| RPC | Main inputs | Result / effect |
|---|---|---|
| quote_sale(p_data) | lines, optional customer, discounts, tax flag | Recomputed total, per-line costs only for Owner, discount ceiling and stock-safe price quote |
| post_sale(key,p_data) | quoted lines, customer or walk-in, invoice discount, payments[], advance_allocations[] | Idempotent invoice; split payments, exact cash tender/change, advance use, ledger/cash entries and stock/IMEI movement |
| park_sale(key,p_payload,p_label) | draft sale without private seller identity | Saves a private draft; reserves no inventory |
| delete_parked_sale(p_id) | own draft, or any draft for staff with user-management permission | Deletes the selected draft |
| get_sales_data(p_search='') | optional product / model / IMEI search | Safe catalog, available units, customer advances, payment methods, own/authorized drafts, sales and returns; costs only for Owner |
| post_sale_return(key,p_data) | sale ID, reason, line IDs, quantities and sellable/quarantined/damaged disposition | Capped, immutable return with exact prorated value; reverses debt first and releases only excess as return credit |
| refund_sale_return_credit(key,source,amount,method,reason) | available released return credit | Refund and cash movement, bounded by unused credit |
| post_trade_in_sale(key,p_data) | sale data, customer, seller details, incoming phone and agreed value | Atomic sale plus used-phone acquisition and paired account settlement; seller CNIC is not returned in general projections |
| reverse_trade_in(key,p_data) | original sale, recovery payments/credit choice and reason | Owner-only linked reversal; requires recovering sale value before the old phone is returned to supplier |

Owner can use wholesale prices and approve discounts; Cashier discount is capped at 5% and below-cost posting is blocked. Technician receives no default sales grant. Trade-in identity is stored behind the RPC boundary and masked in ordinary sales projections.

## Phase 6 repair and workshop

All repair mutations validate live permission and are idempotent. Estimates, statuses, parts, photos and events keep append-only history. Costs and seller identity remain Owner-only.

| RPC | Main inputs | Result / access |
|---|---|---|
| get_repair_data | optional search, status, offset | Recent jobs, status counts, customer picker and active technicians; technician sees assigned jobs only |
| create_repair_intake | key, customer or new customer, device/IMEI/condition/accessories, issue, estimate, promised date, technician, consent | Creates intake, first estimate revision and consent approval; duplicates normalized customer phone is rejected |
| get_repair_job | job UUID | Safe detail projection with estimate history, diagnosis, parts and sanitized event timeline; Owner-only WIP/loss cost |
| save_repair_diagnosis / set_repair_job_status | job, notes or target status | Technician may update only assigned jobs; required diagnosis and current estimate approval are checked |
| revise_repair_estimate / approve_repair_estimate | job, amount/reason or revision/method/customer approval | Cashier/Owner can revise and record exact-revision approval; old approval cannot authorize changed estimate |
| get_repair_part_catalog / issue_repair_part / record_repair_part_disposition | search; job/product/qty/customer price; part/action/qty/reason | Stock leaves sellable once, WIP cost is snapshotted, and parts must be installed, returned or recorded lost |
| get_repair_payment_context / collect_repair_deposit | active methods and cash session; job/amount/method | Deposits post through the shared receivables and payments ledger and are reserved for that repair |
| create_repair_invoice / collect_repair_payment / deliver_repair_job | job/labor/warranty days; job/amount/method; job/delivery note | One invoice, deposits allocated once, WIP recognized once, shared cash rules and due-balance delivery guard |
| cancel_repair_job | job/reason/refund-or-credit/refund method | Refund or release unused deposit as customer credit; refuses unresolved or installed parts |
| get_repair_warranty_sources / create_repair_warranty_claim / get_repair_warranty_board | source search; covered sale/repair and device/technician/consent | Links an in-date original phone sale or repair invoice to a comeback job |
| complete_repair_warranty / get_repair_warranty_detail | warranty job/notes; job UUID | No-charge closeout; WIP cost stays Owner-only |
| get_repair_photos / link_repair_photo / can_download_repair_photo | assigned job, private path/kind | Private job-scoped photos; downloads pass through `private-photo-download` with live authorization and no-store headers |

Repair tables have RLS, direct writes are revoked, and `repair_job_events` direct reads are revoked. Staff use permission-checked RPCs; event projections remove internal part and warranty cost fields for non-Owners. Uploads use `jobs/<job UUID>/<photo UUID>.<jpg|jpeg|png|webp>` paths in the private `repair-photos` bucket. No parallel cash, receivable, stock or cost ledger is created.

## Phase 7 reports, expenses and cash closing

Owner reports read the canonical financial, inventory and repair ledgers. Cashiers can use the shared cash-closing projection but do not receive `reports.read`.

| RPC | Main inputs | Result / access |
|---|---|---|
| get_business_reports | from/to dates, optional staff and party | Owner-only sales, purchases, profit, tax, expenses, cash/credit collections, balances and category totals |
| get_inventory_debt_reports | from/to dates | Owner-only stock valuation, WIP, movements, debt aging and last posted stock count |
| post_expense | key, category, amount, method, business date, note | Owner-only immutable expense; a cash method requires the active session date |
| reverse_expense | key, expense ID, reason | Owner-only one-time linked reversal; original expense remains unchanged |
| get_cash_closing_data | none | Cashier/Owner active session, movement summary, methods, closed sessions and denomination counts |
| close_cash_session_counted | key, session ID, ten denomination/count pairs, notes | Cashier/Owner validates and stores all ten PKR denominations, then closes the session |

Expense, reversal and denomination tables have RLS with direct client grants revoked. All public RPCs are authenticated-only and enforce live role permission. The old `close_cash_session` RPC cannot be called directly by authenticated clients; the counted wrapper is the only exposed close route.
