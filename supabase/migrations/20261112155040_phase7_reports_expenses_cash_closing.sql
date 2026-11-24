-- Phase 7: owner reports, immutable expenses, cash movement breakdown and
-- denomination-backed cash closure. All reports read the existing ledgers.

insert into public.permissions(key,description)
values('reports.read','Read business reports, expenses and inventory valuation')
on conflict(key) do update set description=excluded.description;
insert into public.role_permissions(role_id,permission_key)
values('Owner','reports.read') on conflict do nothing;

create table public.expense_entries(
 id uuid primary key default gen_random_uuid(),
 number text not null unique,
 category text not null check(category in ('shop_rent','utilities','staff_meal','internet','supplies','salaries','transport','other')),
 amount numeric(14,2) not null check(amount>0),
 method_id uuid not null references public.payment_methods(id),
 business_date date not null default (now() at time zone 'Asia/Karachi')::date,
 note text not null default '' check(length(note)<=500),
 created_by uuid not null references public.staff(id),
 created_at timestamptz not null default now()
);
create index expense_entries_date_idx on public.expense_entries(business_date desc,created_at desc);
create index expense_entries_category_idx on public.expense_entries(category,business_date);
create index expense_entries_actor_idx on public.expense_entries(created_by,business_date);
create index expense_entries_method_idx on public.expense_entries(method_id);

create table public.expense_reversals(
 id uuid primary key default gen_random_uuid(),
 expense_id uuid not null unique references public.expense_entries(id),
 reason text not null check(length(trim(reason)) between 1 and 500),
 business_date date not null default (now() at time zone 'Asia/Karachi')::date,
 created_by uuid not null references public.staff(id),
 created_at timestamptz not null default now()
);
create index expense_reversals_date_idx on public.expense_reversals(business_date desc);
create index expense_reversals_actor_idx on public.expense_reversals(created_by);

create table public.cash_closure_denominations(
 closure_id uuid not null references public.cash_session_closures(id),
 denomination integer not null check(denomination in (5000,1000,500,100,50,20,10,5,2,1)),
 unit_count integer not null check(unit_count between 0 and 100000),
 primary key(closure_id,denomination)
);

alter table public.expense_entries enable row level security;
alter table public.expense_reversals enable row level security;
alter table public.cash_closure_denominations enable row level security;
revoke all on public.expense_entries,public.expense_reversals,public.cash_closure_denominations from public,anon,authenticated;
create trigger expense_entries_immutable before update or delete on public.expense_entries for each row execute function private.immutable();
create trigger expense_reversals_immutable before update or delete on public.expense_reversals for each row execute function private.immutable();
create trigger cash_denominations_immutable before update or delete on public.cash_closure_denominations for each row execute function private.immutable();
create index cash_movements_date_idx on public.cash_movements(business_date,session_id);

create function public.post_expense(
 p_idempotency_key uuid,p_category text,p_amount text,p_method uuid,p_business_date date,p_note text default ''
) returns jsonb language plpgsql security definer set search_path='' as $$
declare r jsonb;eid uuid:=gen_random_uuid();amount numeric;number text;method_cash boolean;session_date date;note text:=trim(coalesce(p_note,''));
begin
 perform private.require_owner();
 r:=private.idempotency_begin(p_idempotency_key,'post_expense',jsonb_build_object('category',p_category,'amount',p_amount,'method',p_method,'date',p_business_date,'note',note));
 if r is not null then return r;end if;
 if p_category not in ('shop_rent','utilities','staff_meal','internet','supplies','salaries','transport','other') or p_business_date is null or p_business_date>(now() at time zone 'Asia/Karachi')::date or length(note)>500 then raise exception 'INVALID_EXPENSE';end if;
 amount:=private.money(p_amount,false);
 select affects_cash_drawer into method_cash from public.payment_methods where id=p_method and is_active;
 if not found then raise exception 'INVALID_PAYMENT_METHOD';end if;
 if method_cash then
  select business_date into session_date from public.cash_sessions where state='open' for update;
  if not found then raise exception 'CASH_SESSION_REQUIRED';end if;
  if session_date<>p_business_date then raise exception 'CASH_SESSION_DATE_MISMATCH';end if;
 end if;
 number:=private.next_document_number('EXP',p_business_date);
 insert into public.expense_entries(id,number,category,amount,method_id,business_date,note,created_by)
 values(eid,number,p_category,amount,p_method,p_business_date,note,auth.uid());
 perform private.cash_move(p_method,'expense',eid,-amount,number);
 perform private.financial_audit('expense.posted',eid);
 r:=jsonb_build_object('id',eid,'number',number,'amount',amount::text);
 perform private.idempotency_finish(p_idempotency_key,r);return r;
end$$;

create function public.reverse_expense(p_idempotency_key uuid,p_expense uuid,p_reason text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r jsonb;entry public.expense_entries;rid uuid:=gen_random_uuid();note text:=trim(coalesce(p_reason,''));
begin
 perform private.require_owner();
 r:=private.idempotency_begin(p_idempotency_key,'reverse_expense',jsonb_build_object('expense',p_expense,'reason',note));
 if r is not null then return r;end if;
 if length(note) not between 1 and 500 then raise exception 'REASON_REQUIRED';end if;
 select * into strict entry from public.expense_entries where id=p_expense;
 perform 1 from public.expense_entries where id=p_expense for update;
 if exists(select 1 from public.expense_reversals where expense_id=p_expense) then raise exception 'EXPENSE_ALREADY_REVERSED';end if;
 insert into public.expense_reversals(id,expense_id,reason,created_by) values(rid,p_expense,note,auth.uid());
 perform private.cash_move(entry.method_id,'expense_reversal',rid,entry.amount,'Reversal of '||entry.number,true);
 perform private.financial_audit('expense.reversed',rid);
 r:=jsonb_build_object('id',rid,'expense_id',p_expense,'amount',entry.amount::text);
 perform private.idempotency_finish(p_idempotency_key,r);return r;
end$$;

create or replace function public.get_cash_session() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 perform private.require_permission('cash.manage');
 select jsonb_build_object(
  'id',s.id,'number',s.number,'opening_cash',s.opening_cash::text,'business_date',s.business_date,
  'expected_cash',(s.opening_cash+coalesce((select sum(cm.amount) from public.cash_movements cm where cm.session_id=s.id),0))::text,
  'cash_sales',coalesce((select sum(cm.amount) from public.cash_movements cm join public.payments p on p.id=cm.source_id where cm.session_id=s.id and cm.source_type='payment' and cm.amount>0 and p.context='at_sale'),0)::text,
  'credit_collections',coalesce((select sum(cm.amount) from public.cash_movements cm join public.payments p on p.id=cm.source_id where cm.session_id=s.id and cm.source_type='payment' and cm.amount>0 and p.context in ('collection','repair_payment')),0)::text,
  'repair_deposits',coalesce((select sum(cm.amount) from public.cash_movements cm join public.payments p on p.id=cm.source_id where cm.session_id=s.id and cm.source_type='payment' and cm.amount>0 and p.context='repair_deposit'),0)::text,
  'supplier_cash_paid',coalesce((select -sum(cm.amount) from public.cash_movements cm join public.payments p on p.id=cm.source_id where cm.session_id=s.id and cm.source_type='payment' and cm.amount<0 and p.context='supplier_payment'),0)::text,
  'expenses_paid',coalesce((select -sum(cm.amount) from public.cash_movements cm where cm.session_id=s.id and cm.source_type='expense' and cm.amount<0),0)::text,
  'refunds_paid',coalesce((select -sum(cm.amount) from public.cash_movements cm where cm.session_id=s.id and cm.source_type in ('refund','payment_reversal','refund_reversal') and cm.amount<0),0)::text
 ) into result from public.cash_sessions s where s.state='open';
 return result;
end$$;

create function public.close_cash_session_counted(
 p_idempotency_key uuid,p_session uuid,p_denominations jsonb,p_notes text default ''
) returns jsonb language plpgsql security definer set search_path='' as $$
declare r jsonb;counted numeric;closed jsonb;closure uuid;
begin
 perform private.require_permission('cash.manage');
 r:=private.idempotency_begin(p_idempotency_key,'close_cash_session_counted',jsonb_build_object('session',p_session,'denominations',p_denominations,'notes',coalesce(p_notes,'')));
 if r is not null then return r;end if;
 if p_denominations is null or jsonb_typeof(p_denominations)<>'array' then raise exception 'INVALID_DENOMINATION_COUNT';end if;
 if jsonb_array_length(p_denominations)<>10 or exists(
  select 1 from jsonb_array_elements(p_denominations) d
  where coalesce(d->>'denomination','') !~ '^(5000|1000|500|100|50|20|10|5|2|1)$'
     or coalesce(d->>'count','') !~ '^[0-9]{1,6}$'
 ) or (select count(distinct d->>'denomination') from jsonb_array_elements(p_denominations) d)<>10 then raise exception 'INVALID_DENOMINATION_COUNT';end if;
 select sum((d->>'denomination')::numeric*(d->>'count')::numeric) into counted from jsonb_array_elements(p_denominations) d;
 closed:=public.close_cash_session(gen_random_uuid(),p_session,counted::text,coalesce(p_notes,''));
 select id into strict closure from public.cash_session_closures where session_id=p_session;
 insert into public.cash_closure_denominations(closure_id,denomination,unit_count)
 select closure,(d->>'denomination')::integer,(d->>'count')::integer from jsonb_array_elements(p_denominations) d;
 r:=closed||jsonb_build_object('closure_id',closure,'counted',counted::text);
 perform private.idempotency_finish(p_idempotency_key,r);return r;
end$$;

-- Do not allow a caller to bypass the denomination record. The wrapper above
-- calls the original definer function internally after validating the counts.
revoke all on function public.close_cash_session(uuid,uuid,text,text) from public,anon,authenticated;

create function public.get_cash_closing_data() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare history jsonb;
begin
 perform private.require_permission('cash.manage');
 select coalesce(jsonb_agg(jsonb_build_object(
  'id',s.id,'number',s.number,'business_date',s.business_date,'opening_cash',s.opening_cash::text,
  'expected_cash',c.expected_cash::text,'counted_cash',c.counted_cash::text,'difference',c.difference::text,
  'notes',c.notes,'closed_by',st.full_name,'closed_at',c.created_at,
  'denominations',coalesce((select jsonb_agg(jsonb_build_object('denomination',d.denomination,'count',d.unit_count) order by d.denomination desc) from public.cash_closure_denominations d where d.closure_id=c.id),'[]'::jsonb)
 ) order by c.created_at desc),'[]'::jsonb) into history
 from public.cash_session_closures c join public.cash_sessions s on s.id=c.session_id join public.staff st on st.id=c.closed_by;
 return jsonb_build_object(
  'active',public.get_cash_session(),'history',history,
  'methods',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'name',m.name,'affects_cash_drawer',m.affects_cash_drawer) order by m.name) from public.payment_methods m where m.is_active),'[]'::jsonb)
 );
end$$;

create function public.get_business_reports(p_from date,p_to date,p_staff uuid default null,p_party uuid default null)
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
  group by 'Repair Services'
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

create function public.get_inventory_debt_reports(p_from date,p_to date)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare
 stock_qty numeric:=0;stock_cost numeric:=0;stock_selling numeric:=0;wip_jobs bigint:=0;wip_value numeric:=0;
 opening_qty numeric:=0;stock_in numeric:=0;stock_out numeric:=0;closing_qty numeric:=0;
 rec jsonb;recv jsonb;pay jsonb;receivable numeric:=0;payable numeric:=0;today date:=(now() at time zone 'Asia/Karachi')::date;
begin
 perform private.require_permission('reports.read');
 if p_from is null or p_to is null or p_to<p_from or p_to-p_from>366 then raise exception 'INVALID_DATE_RANGE';end if;
 with items as (
  select p.id,p.type,p.retail_price,
   case when p.type='phone' then (select count(*) from public.phone_units u where u.product_id=p.id and u.status in ('available','quarantined','damaged'))::numeric
    else coalesce((select sum(b.qty) from public.stock_balances b where b.product_id=p.id),0)::numeric end qty,
   case when p.type='phone' then coalesce((select sum(c.cost) from public.phone_units u join private.phone_acquisition_costs c on c.acquisition_id=u.current_acquisition_id where u.product_id=p.id and u.status in ('available','quarantined','damaged')),0)
    else coalesce((select sum(b.qty) from public.stock_balances b where b.product_id=p.id),0)*coalesce(sc.average_cost,0) end cost
  from public.products p left join private.stock_costs sc on sc.product_id=p.id
 ) select coalesce(sum(qty),0),coalesce(sum(cost),0),coalesce(sum(qty*retail_price),0) into stock_qty,stock_cost,stock_selling from items;
 select count(distinct w.reference_id),coalesce(sum(m.qty*c.unit_cost),0) into wip_jobs,wip_value
 from public.wip_balances w join public.inventory_movements m on m.product_id=w.product_id and m.reference_id=w.reference_id and m.bucket='wip'
 join private.inventory_costs c on c.movement_id=m.id where w.qty>0;
 select coalesce(sum(m.qty) filter(where m.business_date<p_from),0),
  coalesce(sum(m.qty) filter(where m.business_date between p_from and p_to and m.qty>0),0),
  coalesce(-sum(m.qty) filter(where m.business_date between p_from and p_to and m.qty<0),0)
 into opening_qty,stock_in,stock_out
 from public.inventory_movements m where m.bucket<>'wip' and m.movement_type not in ('transfer_in','transfer_out','inspection');
 closing_qty:=opening_qty+stock_in-stock_out;
 select coalesce((select jsonb_build_object('number',c.number,'date',(c.created_at at time zone 'Asia/Karachi')::date,
  'system_stock',sum(l.expected_qty)::text,'physical_stock',sum(l.counted_qty)::text,
  'difference',(sum(l.counted_qty)-sum(l.expected_qty))::text)
  from public.stock_counts c join public.stock_count_lines l on l.count_id=c.id where c.status='posted' group by c.id order by c.created_at desc limit 1),
  jsonb_build_object('number',null,'date',null,'system_stock','0','physical_stock','0','difference','0')) into rec;
 -- Build aging projections explicitly so empty account sides still return numeric zeros.
 with open_docs as (select a.side,private.document_open(d.id) amount,greatest(today-d.due_date,0) overdue_days from public.financial_documents d join public.party_accounts a on a.id=d.account_id where private.document_open(d.id)>0),
 aged as (select side,coalesce(sum(amount) filter(where overdue_days<=30),0) a0,coalesce(sum(amount) filter(where overdue_days between 31 and 60),0) a1,coalesce(sum(amount) filter(where overdue_days between 61 and 90),0) a2,coalesce(sum(amount) filter(where overdue_days>90),0) a3,coalesce(sum(amount),0) total from open_docs group by side)
 select coalesce((select jsonb_build_object('0_30',a0::text,'31_60',a1::text,'61_90',a2::text,'over_90',a3::text,'total',total::text) from aged where side='receivable'),jsonb_build_object('0_30','0','31_60','0','61_90','0','over_90','0','total','0')),
  coalesce((select jsonb_build_object('0_30',a0::text,'31_60',a1::text,'61_90',a2::text,'over_90',a3::text,'total',total::text) from aged where side='payable'),jsonb_build_object('0_30','0','31_60','0','61_90','0','over_90','0','total','0'))
 into recv,pay;
 receivable:=coalesce((recv->>'total')::numeric,0);payable:=coalesce((pay->>'total')::numeric,0);
 return jsonb_build_object('as_of',today,'stock',jsonb_build_object('qty',stock_qty::text,'value_cost',stock_cost::text,'value_selling',stock_selling::text),
  'wip',jsonb_build_object('jobs',wip_jobs,'value',wip_value::text),'movement',jsonb_build_object('opening',opening_qty::text,'in',stock_in::text,'out',stock_out::text,'closing',closing_qty::text),
  'receivables',recv,'payables',pay,'debt_totals',jsonb_build_object('receivable',receivable::text,'payable',payable::text),'reconciliation',rec);
end$$;

revoke all on function public.post_expense(uuid,text,text,uuid,date,text),public.reverse_expense(uuid,uuid,text),
 public.close_cash_session_counted(uuid,uuid,jsonb,text),public.get_cash_closing_data(),public.get_business_reports(date,date,uuid,uuid),public.get_inventory_debt_reports(date,date)
 from public,anon;
grant execute on function public.post_expense(uuid,text,text,uuid,date,text),public.reverse_expense(uuid,uuid,text),
 public.close_cash_session_counted(uuid,uuid,jsonb,text),public.get_cash_closing_data(),public.get_business_reports(date,date,uuid,uuid),public.get_inventory_debt_reports(date,date)
 to authenticated;
