# Financial core ER diagram

```mermaid
erDiagram
  parties ||--o{ party_roles : has
  parties ||--o{ party_accounts : separates
  party_accounts ||--o{ financial_documents : owes
  party_accounts ||--o{ party_ledger_entries : records
  party_accounts ||--o{ financial_sources : funds
  financial_sources ||--o| payments : extends
  financial_sources ||--o| customer_advances : registers
  financial_sources ||--o{ refunds : refunds
  refunds ||--o| refund_reversals : corrects
  payments ||--o| payment_reversals : corrects
  financial_sources ||--o{ payment_allocations : allocates
  financial_documents ||--o{ payment_allocations : settles
  payment_allocations ||--o{ allocation_reversals : corrects
  financial_documents ||--o{ return_credits : credits
  parties ||--o{ account_settlements : offsets
  account_settlements ||--o{ payment_allocations : settles
  account_settlements ||--o| settlement_reversals : corrects
  payment_methods ||--o{ payments : receives
  payment_methods ||--o{ refunds : pays
  cash_sessions ||--o{ cash_movements : contains
  cash_sessions ||--o| cash_session_closures : closes
```

Anonymous documents/sources have no party account. They are accepted only by the private full-payment helper, produce no party ledger and are not exposed by the account-read policies. Supplier projections reuse the same canonical payment/allocation rows. All foreign keys and search/access paths have supporting indexes; every exposed base table has RLS.

## Phase 3 inventory and purchasing
```mermaid
erDiagram
  products ||--o{ stock_balances : buckets
  products ||--o{ phone_units : serializes
  phone_units ||--o{ phone_unit_identifiers : identifies
  phone_units ||--o{ phone_unit_acquisitions : acquires
  phone_unit_acquisitions ||--|| phone_acquisition_costs : privately_costs
  phone_unit_acquisitions ||--o{ phone_unit_events : history
  products ||--o{ inventory_movements : moves
  inventory_movements ||--|| inventory_costs : privately_costs
  parties ||--o{ purchase_orders : orders
  purchase_orders ||--|{ purchase_order_lines : contains
  financial_documents ||--o| purchase_receipts : extends
  purchase_receipts ||--|{ purchase_receipt_lines : receives
  purchase_receipt_lines ||--o{ phone_unit_acquisitions : creates
  purchase_receipts ||--o| used_phone_purchases : specializes
  used_phone_purchases ||--|| seller_identities : privately_identifies
  seller_identities ||--o{ seller_document_links : verifies
  purchase_receipts ||--o{ purchase_returns : returns
  purchase_returns ||--|{ purchase_return_lines : contains
  purchase_returns ||--|| return_credits : credits
  purchase_returns ||--o| purchase_return_reversals : corrects
  stock_counts ||--|{ stock_count_lines : snapshots
  stock_count_lines ||--o{ stock_count_exceptions : authorizes
  stock_counts ||--o| stock_adjustments : posts
```
Cost, identity and document-link tables shown above live in private. Financial documents, funded sources, payments, allocations, refunds and cash movements remain the Phase 2 canonical engine.

## Phase 4 POS, returns and trade-ins
```mermaid
erDiagram
  financial_documents ||--o| sales : extends
  sales ||--|{ sale_lines : contains
  products ||--o{ sale_lines : sells
  phone_units ||--o| sale_lines : identifies
  inventory_movements ||--o| sale_lines : removes_stock
  sales ||--o{ sale_returns : returned_by
  sale_returns ||--|{ sale_return_lines : contains
  sale_lines ||--o{ sale_return_lines : returned_from
  return_credits ||--o| sale_returns : funds
  staff ||--o{ parked_sales : saves
  sales ||--o| trade_in_sales : includes
  financial_documents ||--o| trade_in_sales : purchase_document
  phone_units ||--o| trade_in_sales : acquired_unit
  account_settlements ||--o| trade_in_sales : offsets
  trade_in_sales ||--o| trade_in_reversals : corrected_by
  settlement_reversals ||--o| trade_in_reversals : corrects
  purchase_returns ||--o| trade_in_reversals : returns_unit
```

`sales`, `sale_lines`, `sale_returns`, `sale_return_lines`, `trade_in_sales` and `trade_in_reversals` are immutable history. Parked carts remain private drafts and never reserve stock. Sale payments, return credits, refunds and trade-in settlements reuse the Phase 2 financial tables; inventory exits and returns reuse Phase 3 movement and acquisition history. Seller details are masked in ordinary projections and are not directly readable by staff clients.

## Phase 7 expenses and cash-close counts
```mermaid
erDiagram
  payment_methods ||--o{ expense_entries : pays
  staff ||--o{ expense_entries : posts
  expense_entries ||--o| expense_reversals : corrects
  staff ||--o{ expense_reversals : reverses
  cash_session_closures ||--|{ cash_closure_denominations : counts
```

Expense postings/reversals are immutable; cash effects use the existing cash movement ledger. Denomination rows attach to an immutable cash close. Reports are permission-checked projections over ledgers; they do not create parallel balances.
