-- Phase 7 runtime fix: omit repair-category rows when there are no repair invoices.
create or replace function public.get_business_reports(p_from date,p_to date,p_staff uuid default null,p_party uuid default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare
 sales_total numeric:=0;sales_tax numeric:=0;return_total numeric:=0;return_tax numeric:=0;return_back numeric:=0;return_tax_back numeric:=0;
 goods_revenue numeric:=0;goods_cost numeric:=0;returned_revenue numeric:=0;returned_cost numeric:=0;restored_revenue numeric:=0;restored_cost numeric:=0;
 repair_revenue numeric:=0;repair_cost numeric:=0;purchase_total numeric:=0;purchase_returns numeric:=0;purchase_returns_back numeric:=0;
 expenses_total numeric:=0;expenses_back numeric:=0;tax_total numeric:=0;gross numeric:=0;net_sales numeric:=0;net_profit numeric:=0;
 cash_received numeric:=0;credit_collections numeric:=0;receivable numeric:=0;payable numeric:=0;
 categories jsonb;purchase_groups jsonb;expenses jsonb;staff_list jsonb;party_list jsonb;
begin
 perform private.require_permission('reports.read');
 if p_from is null or p_to is null or p_to<p_from or p_to-p_from>366 then raise exception 'INVALID_DATE_RANGE';end if;
 select coalesce(sum(d.total),0),coalesce(sum(s.tax_amount),0) into sales_total,sales_tax
 from public.sales s join public.financial_documents d on d.id=s.document_id
 where d.business_date between p_from and p_to and (p_staff is null or s.created_by=p_staff) and (p_party is null or s.party_id=p_party);
 select coalesce(sum(sr.total),0),coalesce(sum(sr.total*s.tax_amount/nullif(d.total,0)),0) into return_total,return_tax
 from public.sale_returns sr join public.sales s on s.document_id=sr.sale_id join public.financial_documents d on d.id=s.document_id
 where (sr.created_at at time zone 'Asia/Karachi')::date between p_from and p_to and (p_staff is null or sr.created_by=p_staff) and (p_party is null or s.party_id=p_party);
 select coalesce(sum(sr.total),0),coalesce(sum(sr.total*s.tax_amount/nullif(d.total,0)),0) into return_back,return_tax_back
 from public.return_credit_reversals rv join public.sale_returns sr on sr.return_credit_id=rv.return_credit_id
 join public.sales s on s.document_id=sr.sale_id join public.financial_documents d on d.id=s.document_id
 where (rv.created_at at time zone 'Asia/Karachi')::date between p_from and p_to and (p_staff is null or sr.created_by=p_staff) and (p_party is null or s.party_id=p_party);
 select coalesce(sum(sl.line_total-sl.tax_amount),0),coalesce(sum(sl.cost_amount),0) into goods_revenue,goods_cost
 from public.sale_lines sl join public.sales s on s.document_id=sl.sale_id join public.financial_documents d on d.id=s.document_id
 where d.business_date between p_from and p_to and (p_staff is null or s.created_by=p_staff) and (p_party is null or s.party_id=p_party);
 select coalesce(sum(srl.amount-srl.amount*sl.tax_amount/nullif(sl.line_total,0)),0),coalesce(sum(sl.cost_amount*srl.qty/sl.qty),0) into returned_revenue,returned_cost
 from public.sale_return_lines srl join public.sale_returns sr on sr.id=srl.return_id join public.sale_lines sl on sl.id=srl.sale_line_id
 join public.sales s on s.document_id=sr.sale_id
 where (sr.created_at at time zone 'Asia/Karachi')::date between p_from and p_to and (p_staff is null or sr.created_by=p_staff) and (p_party is null or s.party_id=p_party);
 select coalesce(sum(srl.amount-srl.amount*sl.tax_amount/nullif(sl.line_total,0)),0),coalesce(sum(sl.cost_amount*srl.qty/sl.qty),0) into restored_revenue,restored_cost
 from public.return_credit_reversals rv join public.sale_returns sr on sr.return_credit_id=rv.return_credit_id
 join public.sale_return_lines srl on srl.return_id=sr.id join public.sale_lines sl on sl.id=srl.sale_line_id
 join public.sales s on s.document_id=sr.sale_id
 where (rv.created_at at time zone 'Asia/Karachi')::date between p_from and p_to and (p_staff is null or sr.created_by=p_staff) and (p_party is null or s.party_id=p_party);
 select coalesce(sum(i.total),0),coalesce(sum(c.amount),0) into repair_revenue,repair_cost
 from public.repair_invoices i join public.financial_documents d on d.id=i.document_id join public.repair_jobs j on j.id=i.job_id
 left join private.repair_invoice_costs c on c.document_id=i.document_id
 where d.business_date between p_from and p_to and (p_staff is null or i.created_by=p_staff) and (p_party is null or j.party_id=p_party);
 select coalesce(sum(d.total),0) into purchase_total from public.financial_documents d join public.purchase_receipts pr on pr.id=d.id
 where d.business_date between p_from and p_to and (p_staff is null or d.created_by=p_staff) and (p_party is null or pr.supplier_id=p_party);
 select coalesce(sum(pr.total),0) into purchase_returns from public.purchase_returns pr join public.purchase_receipts receipt on receipt.id=pr.receipt_id
 where pr.business_date between p_from and p_to and (p_staff is null or pr.created_by=p_staff) and (p_party is null or receipt.supplier_id=p_party);
 select coalesce(sum(pr.total),0) into purchase_returns_back from public.purchase_return_reversals rv join public.purchase_returns pr on pr.id=rv.return_id
 join public.purchase_receipts receipt on receipt.id=pr.receipt_id
 where rv.business_date between p_from and p_to and (p_staff is null or rv.created_by=p_staff) and (p_party is null or receipt.supplier_id=p_party);
 select coalesce(sum(e.amount),0) into expenses_total from public.expense_entries e
 where e.business_date between p_from and p_to and (p_staff is null or e.created_by=p_staff) and p_party is null;
 select coalesce(sum(e.amount),0) into expenses_back from public.expense_reversals r join public.expense_entries e on e.id=r.expense_id
 where r.business_date between p_from and p_to and (p_staff is null or r.created_by=p_staff) and p_party is null;
 tax_total:=sales_tax-return_tax+return_tax_back;
 net_sales:=sales_total-sales_tax-return_total+return_tax+return_back-return_tax_back+repair_revenue;
 gross:=goods_revenue-goods_cost-returned_revenue+returned_cost+restored_revenue-restored_cost+repair_revenue-repair_cost;
 net_profit:=gross-(expenses_total-expenses_back);
 select coalesce(sum(cm.amount),0) into cash_received from public.cash_movements cm
 where cm.business_date between p_from and p_to and cm.source_type='payment' and cm.amount>0
 and (p_staff is null or cm.created_by=p_staff)
 and (p_party is null or exists(select 1 from public.financial_sources fs join public.party_accounts a on a.id=fs.account_id where fs.id=cm.source_id and a.party_id=p_party));
 select coalesce(sum(fs.amount),0) into credit_collections from public.payments p join public.financial_sources fs on fs.id=p.id
 left join public.party_accounts a on a.id=fs.account_id
 where p.business_date between p_from and p_to and p.context in ('collection','repair_payment')
 and (p_staff is null or p.created_by=p_staff) and (p_party is null or a.party_id=p_party);
 select coalesce(sum(private.document_open(d.id)),0) into receivable from public.financial_documents d join public.party_accounts a on a.id=d.account_id
 where a.side='receivable' and (p_party is null or a.party_id=p_party);
 select coalesce(sum(private.document_open(d.id)),0) into payable from public.financial_documents d join public.party_accounts a on a.id=d.account_id
 where a.side='payable' and (p_party is null or a.party_id=p_party);

 with detail as (
  select case sl.product_type when 'phone' then 'Mobile Phones' when 'accessory' then 'Accessories' when 'repair_part' then 'Repair Parts' else 'Services' end category,
   sum(sl.line_total-sl.tax_amount) revenue,sum(sl.cost_amount) cost
  from public.sale_lines sl join public.sales s on s.document_id=sl.sale_id join public.financial_documents d on d.id=s.document_id
  where d.business_date between p_from and p_to and (p_staff is null or s.created_by=p_staff) and (p_party is null or s.party_id=p_party)
  group by sl.product_type
  union all
  select case sl.product_type when 'phone' then 'Mobile Phones' when 'accessory' then 'Accessories' when 'repair_part' then 'Repair Parts' else 'Services' end,
   -sum(srl.amount-srl.amount*sl.tax_amount/nullif(sl.line_total,0)),-sum(sl.cost_amount*srl.qty/sl.qty)
  from public.sale_return_lines srl join public.sale_returns sr on sr.id=srl.return_id join public.sale_lines sl on sl.id=srl.sale_line_id join public.sales s on s.document_id=sr.sale_id
  where (sr.created_at at time zone 'Asia/Karachi')::date between p_from and p_to and (p_staff is null or sr.created_by=p_staff) and (p_party is null or s.party_id=p_party)
  group by sl.product_type
  union all
  select case sl.product_type when 'phone' then 'Mobile Phones' when 'accessory' then 'Accessories' when 'repair_part' then 'Repair Parts' else 'Services' end,
   sum(srl.amount-srl.amount*sl.tax_amount/nullif(sl.line_total,0)),sum(sl.cost_amount*srl.qty/sl.qty)
  from public.return_credit_reversals rv join public.sale_returns sr on sr.return_credit_id=rv.return_credit_id
  join public.sale_return_lines srl on srl.return_id=sr.id join public.sale_lines sl on sl.id=srl.sale_line_id join public.sales s on s.document_id=sr.sale_id
  where (rv.created_at at time zone 'Asia/Karachi')::date between p_from and p_to and (p_staff is null or sr.created_by=p_staff) and (p_party is null or s.party_id=p_party)
  group by sl.product_type
  union all
  select 'Repair Services',sum(i.total),sum(coalesce(c.amount,0)) from public.repair_invoices i join public.financial_documents d on d.id=i.document_id join public.repair_jobs j on j.id=i.job_id
   left join private.repair_invoice_costs c on c.document_id=i.document_id
  where d.business_date between p_from and p_to and (p_staff is null or i.created_by=p_staff) and (p_party is null or j.party_id=p_party)
  having count(*)>0
 ), grouped as (select category,sum(revenue) revenue,sum(cost) cost from detail group by category)
 select coalesce(jsonb_agg(jsonb_build_object('category',category,'sales',revenue::text,'cost',cost::text,'gross_profit',(revenue-cost)::text) order by category),'[]'::jsonb) into categories from grouped;

 with purchase_rows as (
  select pr.kind,sum(d.total) amount from public.purchase_receipts pr join public.financial_documents d on d.id=pr.id
  where d.business_date between p_from and p_to and (p_staff is null or d.created_by=p_staff) and (p_party is null or pr.supplier_id=p_party) group by pr.kind
  union all
  select receipt.kind,-sum(pr.total) from public.purchase_returns pr join public.purchase_receipts receipt on receipt.id=pr.receipt_id
  where pr.business_date between p_from and p_to and (p_staff is null or pr.created_by=p_staff) and (p_party is null or receipt.supplier_id=p_party) group by receipt.kind
  union all
  select receipt.kind,sum(pr.total) from public.purchase_return_reversals rv join public.purchase_returns pr on pr.id=rv.return_id join public.purchase_receipts receipt on receipt.id=pr.receipt_id
  where rv.business_date between p_from and p_to and (p_staff is null or rv.created_by=p_staff) and (p_party is null or receipt.supplier_id=p_party) group by receipt.kind
 ) select coalesce(jsonb_agg(jsonb_build_object('kind',kind,'amount',sum_amount::text) order by kind),'[]'::jsonb) into purchase_groups
 from (select kind,sum(amount) sum_amount from purchase_rows group by kind) g;

 select coalesce(jsonb_agg(jsonb_build_object(
  'id',e.id,'number',e.number,'category',e.category,'amount',e.amount::text,'method',m.name,'note',e.note,'business_date',e.business_date,
  'created_by',st.full_name,'reversed',r.id is not null,'reversal_date',r.business_date,'reversal_reason',r.reason
 ) order by e.business_date desc,e.created_at desc),'[]'::jsonb) into expenses
 from public.expense_entries e join public.payment_methods m on m.id=e.method_id join public.staff st on st.id=e.created_by
 left join public.expense_reversals r on r.expense_id=e.id
 where ((e.business_date between p_from and p_to) or (r.business_date between p_from and p_to)) and (p_staff is null or e.created_by=p_staff) and p_party is null;
 select coalesce(jsonb_agg(jsonb_build_object('id',s.id,'name',s.full_name) order by s.full_name),'[]'::jsonb) into staff_list from public.staff s;
 select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'name',coalesce(nullif(p.business_name,''),p.name)) order by coalesce(nullif(p.business_name,''),p.name)),'[]'::jsonb) into party_list
 from public.parties p where p.is_active and exists(select 1 from public.party_roles r where r.party_id=p.id and r.role in ('customer','supplier'));
 return jsonb_build_object(
  'summary',jsonb_build_object('net_sales',net_sales::text,'sales_including_tax',(sales_total-return_total+return_back+repair_revenue)::text,
   'purchases',(purchase_total-purchase_returns+purchase_returns_back)::text,'gross_profit',gross::text,'expenses',(expenses_total-expenses_back)::text,
   'net_profit',net_profit::text,'tax',tax_total::text,'cash_received',cash_received::text,'credit_collections',credit_collections::text,
   'receivables',receivable::text,'payables',payable::text,'returns',(-return_total+return_back)::text),
  'sales_by_category',categories,'purchases_by_kind',purchase_groups,'expenses',expenses,'staff',staff_list,'parties',party_list
 );
end$$;