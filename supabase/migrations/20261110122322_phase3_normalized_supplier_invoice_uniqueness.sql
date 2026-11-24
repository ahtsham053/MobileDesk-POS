drop index public.supplier_invoice_unique;create unique index supplier_invoice_unique on public.purchase_receipts(supplier_id,lower(trim(supplier_invoice)));
