-- Phase 4 foundations: atomic POS posting, split payments, customer advances,
-- safe parked carts and sales projections. All amounts remain numeric PKR.

insert into public.permissions(key,description) values
 ('sales.read','Read sales and checkout'),
 ('sales.post','Post sales'),
 ('sales.return','Process customer returns'),
 ('sales.credit_override','Approve sales above customer credit limit'),
 ('trade_in.post','Record used-phone trade-ins'),
 ('trade_in.reverse','Reverse trade-ins (Owner only)')
on conflict(key) do update set description=excluded.description;

insert into public.role_permissions(role_id,permission_key)
select 'Owner',key from public.permissions where key in
 ('sales.read','sales.post','sales.return','sales.credit_override','trade_in.post','trade_in.reverse')
on conflict do nothing;
insert into public.role_permissions(role_id,permission_key) values
 ('Cashier','sales.read'),('Cashier','sales.post'),('Cashier','sales.return'),('Cashier','trade_in.post')
on conflict do nothing;

create table private.sales_discount_limits(
 role_id text primary key references public.roles(id),
 max_discount_percent numeric(5,2) not null check(max_discount_percent between 0 and 100)
);
insert into private.sales_discount_limits values('Owner',100),('Cashier',5),('Technician',0)
on conflict(role_id) do nothing;
revoke all on private.sales_discount_limits from public,anon,authenticated;

alter table public.payments add column if not exists cash_tendered numeric(14,2);
alter table public.payments add column if not exists change_given numeric(14,2) not null default 0;
alter table public.payments drop constraint if exists payments_cash_tendered_nonnegative;
alter table public.payments drop constraint if exists payments_change_nonnegative;
alter table public.payments add constraint payments_cash_tendered_nonnegative check(cash_tendered is null or cash_tendered>=0);
alter table public.payments add constraint payments_change_nonnegative check(change_given>=0);

-- Walk-in sales have no customer ledger account. The existing allocator permits
-- their payments only when they are fully applied to the sale that created them.
alter table public.financial_documents alter column account_id drop not null;
alter table public.financial_documents drop constraint if exists financial_documents_walk_in_sale_only;
alter table public.financial_documents add constraint financial_documents_walk_in_sale_only
 check(account_id is not null or kind='sale');
alter table public.financial_sources alter column account_id drop not null;
alter table public.financial_sources drop constraint if exists financial_sources_walk_in_sale_only;
alter table public.financial_sources add constraint financial_sources_walk_in_sale_only
 check(account_id is not null or (kind in ('payment','return_credit') and origin_document_id is not null));

create table public.sales(
 document_id uuid primary key references public.financial_documents(id),
 party_id uuid references public.parties(id),
 subtotal numeric(14,2) not null check(subtotal>=0),
 discount_amount numeric(14,2) not null check(discount_amount>=0),
 tax_amount numeric(14,2) not null check(tax_amount>=0),
 round_off numeric(14,2) not null default 0,
 trade_in_purchase_id uuid unique references public.financial_documents(id),
 created_by uuid not null references public.staff(id),
 created_at timestamptz not null default now()
);
create index sales_party_created_idx on public.sales(party_id,created_at desc);
create index sales_created_idx on public.sales(created_at desc);
create index sales_created_by_idx on public.sales(created_by);

create table public.sale_lines(
 id uuid primary key default gen_random_uuid(),
 sale_id uuid not null references public.sales(document_id),
 product_id uuid not null references public.products(id),
 product_name text not null,
 sku text not null,
 product_type text not null check(product_type in ('phone','accessory','repair_part','service')),
 phone_unit_id uuid unique references public.phone_units(id),
 acquisition_id uuid references public.phone_unit_acquisitions(id),
 qty integer not null check(qty>0),
 unit_price numeric(14,2) not null check(unit_price>0),
 line_discount numeric(14,2) not null default 0 check(line_discount>=0),
 invoice_discount numeric(14,2) not null default 0 check(invoice_discount>=0),
 tax_amount numeric(14,2) not null default 0 check(tax_amount>=0),
 round_off numeric(14,2) not null default 0,
 line_total numeric(14,2) not null check(line_total>0),
 cost_amount numeric(14,2) not null default 0 check(cost_amount>=0),
 stock_movement_id uuid references public.inventory_movements(id),
 created_at timestamptz not null default now(),
 check((product_type='phone' and phone_unit_id is not null and qty=1 and acquisition_id is not null) or (product_type<>'phone' and phone_unit_id is null))
);
create index sale_lines_sale_idx on public.sale_lines(sale_id);
create index sale_lines_product_idx on public.sale_lines(product_id);
create index sale_lines_acquisition_idx on public.sale_lines(acquisition_id);
create index sale_lines_stock_movement_idx on public.sale_lines(stock_movement_id);

create table public.parked_sales(
 id uuid primary key default gen_random_uuid(),
 label text not null default '',
 payload jsonb not null check(jsonb_typeof(payload)='object'),
 created_by uuid not null references public.staff(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
create index parked_sales_owner_idx on public.parked_sales(created_by,updated_at desc);

create table public.sale_returns(
 id uuid primary key default gen_random_uuid(),
 sale_id uuid not null references public.sales(document_id),
 number text not null unique,
 total numeric(14,2) not null check(total>0),
 reason text not null check(length(trim(reason))>0),
 return_credit_id uuid not null unique references public.return_credits(id),
 created_by uuid not null references public.staff(id),
 created_at timestamptz not null default now()
);
create index sale_returns_sale_created_idx on public.sale_returns(sale_id,created_at);
create index sale_returns_created_by_idx on public.sale_returns(created_by);
create table public.sale_return_lines(
 id uuid primary key default gen_random_uuid(),
 return_id uuid not null references public.sale_returns(id),
 sale_line_id uuid not null references public.sale_lines(id),
 qty integer not null check(qty>0),
 amount numeric(14,2) not null check(amount>0),
 disposition text not null check(disposition in ('sellable','quarantined','damaged')),
 created_at timestamptz not null default now()
);
create index sale_return_lines_return_idx on public.sale_return_lines(return_id);
create index sale_return_lines_sale_line_idx on public.sale_return_lines(sale_line_id);

alter table public.sales enable row level security;
alter table public.sale_lines enable row level security;
alter table public.parked_sales enable row level security;
alter table public.sale_returns enable row level security;
alter table public.sale_return_lines enable row level security;
revoke all on public.sales,public.sale_lines,public.parked_sales,public.sale_returns,public.sale_return_lines from public,anon,authenticated;

create or replace function private.next_document_number(p_type text,p_date date default (now() at time zone 'Asia/Karachi')::date)
returns text language plpgsql security definer set search_path='' as $$
declare n bigint;y integer:=extract(year from p_date);
begin
 if p_type not in ('INV','SRN','PO','PUR','PRN','UPP','TIS','SET','REP','RIN','RCP','SPY','REF','ADJ','CNT','EXP','CSH','TRR') then raise exception 'INVALID_DOCUMENT_TYPE';end if;
 insert into private.doc_counters values(p_type,y,0) on conflict do nothing;
 update private.doc_counters set last_number=last_number+1 where document_type=p_type and year=y returning last_number into n;
 return p_type||'-'||y||'-'||lpad(n::text,6,'0');
end$$;
revoke all on function private.next_document_number(text,date) from public,anon,authenticated;

alter table public.financial_documents drop constraint if exists financial_documents_kind_check;
alter table public.financial_documents add constraint financial_documents_kind_check
 check(kind in ('opening_balance','sale','repair_invoice','purchase_receipt','used_phone_purchase','trade_in_reversal'));

create or replace function private.create_charge(p_party uuid,p_side text,p_kind text,p_amount numeric,p_date date,p_due date)
returns uuid language plpgsql security definer set search_path='' as $$
declare a uuid;doc uuid:=gen_random_uuid();n text;prefix text;
begin
 if (private.current_staff()).id is null then raise exception 'PERMISSION_DENIED';end if;
 if p_party is null then if p_side<>'receivable' or p_kind<>'sale' then raise exception 'ANONYMOUS_REQUIRES_SALE';end if;
 else perform private.lock_accounts(p_party);select id into strict a from public.party_accounts where party_id=p_party and side=p_side;end if;
 if p_amount<=0 or p_amount<>round(p_amount,2) or p_due<p_date then raise exception 'INVALID_DOCUMENT';end if;
 if (p_side='receivable' and p_kind not in ('opening_balance','sale','repair_invoice','trade_in_reversal')) or (p_side='payable' and p_kind not in ('opening_balance','purchase_receipt','used_phone_purchase')) then raise exception 'INVALID_DOCUMENT';end if;
 if p_kind='opening_balance' then if p_date>=(select go_live_date from public.settings where id) then raise exception 'OPENING_DATE_AFTER_GO_LIVE';end if;
 else if p_date<>(now() at time zone 'Asia/Karachi')::date then raise exception 'INVALID_BUSINESS_DATE';end if;end if;
 prefix:=case p_kind when 'sale' then 'INV' when 'repair_invoice' then 'RIN' when 'purchase_receipt' then 'PUR' when 'used_phone_purchase' then 'UPP' when 'trade_in_reversal' then 'TRR' else 'ADJ' end;
 n:=private.next_document_number(prefix,p_date);
 insert into public.financial_documents(id,account_id,kind,number,total,business_date,due_date,created_by) values(doc,a,p_kind,n,p_amount,p_date,p_due,auth.uid());
 if a is not null then perform private.ledger(a,p_kind,doc,n,p_amount,true,case when p_kind='opening_balance' then 'Opening balance' else replace(p_kind,'_',' ') end,p_date);end if;
 return doc;
end$$;
revoke all on function private.create_charge(uuid,text,text,numeric,date,date) from public,anon,authenticated;

create or replace function private.calculate_sale(p_data jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare item jsonb;line jsonb;lines jsonb:='[]'::jsonb;shared jsonb;final_lines jsonb:='[]'::jsonb;
        prod public.products;uid uuid;qty integer;price numeric;current_price numeric;discount numeric;base numeric;unit_cost numeric;acq uuid;
        subtotal numeric:=0;line_discounts numeric:=0;invoice_discount numeric:=0;discounts numeric:=0;tax_total numeric:=0;pre_round numeric:=0;round_off numeric:=0;total numeric:=0;
        tax_rate numeric:=0;tax_enabled boolean:=false;tax_inclusive boolean:=false;apply_tax boolean:=false;rounding boolean:=false;tax numeric:=0;
        max_discount numeric:=0;role_name text;count_lines integer:=0;
begin
 if jsonb_typeof(p_data->'lines')<>'array' or jsonb_array_length(p_data->'lines') not between 1 and 100 then raise exception 'INVALID_LINES';end if;
 select role_id into strict role_name from public.staff where id=auth.uid() and is_active;
 select max_discount_percent into strict max_discount from private.sales_discount_limits where role_id=role_name;
 select s.tax_enabled,s.tax_rate,s.tax_inclusive,s.round_to_rupee into tax_enabled,tax_rate,tax_inclusive,rounding from public.settings s where id;
 apply_tax:=tax_enabled and coalesce((p_data->>'apply_tax')::boolean,true);
 if exists(select 1 from jsonb_array_elements(p_data->'lines') x where coalesce(x->>'product_id','') !~ '^[0-9a-fA-F-]{36}$') then raise exception 'INVALID_LINES';end if;
 if (select count(*) from jsonb_array_elements(p_data->'lines'))<>(select count(distinct x->>'phone_unit_id') from jsonb_array_elements(p_data->'lines') x where nullif(x->>'phone_unit_id','') is not null) + (select count(*) from jsonb_array_elements(p_data->'lines') x where nullif(x->>'phone_unit_id','') is null) then raise exception 'DUPLICATE_PHONE_UNIT';end if;
 for item in select value from jsonb_array_elements(p_data->'lines') loop
  qty:=coalesce((item->>'qty')::integer,0);if qty<1 or qty>999 then raise exception 'INVALID_QUANTITY';end if;
  select * into strict prod from public.products where id=(item->>'product_id')::uuid and is_active;
  uid:=nullif(item->>'phone_unit_id','')::uuid;acq:=null;unit_cost:=0;
  if prod.type='phone' then
   if qty<>1 or uid is null then raise exception 'PHONE_UNIT_REQUIRED';end if;
   perform 1 from public.phone_units where id=uid and product_id=prod.id and status='available';if not found then raise exception 'UNIT_UNAVAILABLE';end if;
   select asking_price,current_acquisition_id into strict current_price,acq from public.phone_units where id=uid;
   select coalesce((select cost from private.phone_acquisition_costs where acquisition_id=acq),0) into unit_cost;
  else
   if uid is not null then raise exception 'INVALID_PHONE_UNIT';end if;
   current_price:=prod.retail_price;
   if role_name='Owner' and private.has_permission('catalog.wholesale') then
    if exists(select 1 from private.product_wholesale w where w.product_id=prod.id and nullif(item->>'unit_price','')::numeric=w.price) then current_price:=(item->>'unit_price')::numeric;end if;
   end if;
   select coalesce((select average_cost from private.stock_costs where product_id=prod.id),0) into unit_cost;
  end if;
  price:=case when nullif(item->>'unit_price','') is null then current_price else private.money(item->>'unit_price') end;
  if price<>current_price then raise exception 'PRICE_CHANGED';end if;
  discount:=private.money(coalesce(nullif(item->>'discount',''),'0'),true);
  if discount>price*qty then raise exception 'DISCOUNT_EXCEEDS_LINE';end if;
  base:=price*qty-discount;subtotal:=subtotal+price*qty;line_discounts:=line_discounts+discount;count_lines:=count_lines+1;
  lines:=lines||jsonb_build_array(jsonb_build_object('product_id',prod.id,'product_name',prod.name,'sku',prod.sku,'product_type',prod.type,'phone_unit_id',uid,'acquisition_id',acq,'qty',qty,'unit_price',price::text,'line_discount',discount::text,'base',base::text,'unit_cost',unit_cost::text));
 end loop;
 invoice_discount:=private.money(coalesce(nullif(p_data->>'invoice_discount',''),'0'),true);
 if invoice_discount>subtotal-line_discounts then raise exception 'DISCOUNT_EXCEEDS_TOTAL';end if;
 if subtotal>0 and ((line_discounts+invoice_discount)*100/subtotal)>max_discount then raise exception 'DISCOUNT_LIMIT_EXCEEDED';end if;
 if invoice_discount>0 then
  with raw as(
   select ord,value,(value->>'base')::numeric as base from jsonb_array_elements(lines) with ordinality r(value,ord)
  ),calc as(
   select ord,value,base,floor(invoice_discount*100*base/nullif(sum(base) over(),0))::numeric as cents,
          invoice_discount*100*base/nullif(sum(base) over(),0)-floor(invoice_discount*100*base/nullif(sum(base) over(),0)) as remainder
   from raw
  ),ranked as(
   select *,row_number() over(order by remainder desc,ord) as pos,
          invoice_discount*100-sum(cents) over() as extra
   from calc
  )
  select jsonb_agg(value||jsonb_build_object('invoice_discount',((cents+case when pos<=extra then 1 else 0 end)/100)::numeric::text)) into shared from ranked;
 else
  select jsonb_agg(value||jsonb_build_object('invoice_discount','0')) into shared from jsonb_array_elements(lines) value;
 end if;
 for line in select value from jsonb_array_elements(shared) loop
  base:=(line->>'base')::numeric-(line->>'invoice_discount')::numeric;
  if apply_tax and tax_rate>0 then tax:=case when tax_inclusive then round(base*tax_rate/(100+tax_rate),2) else round(base*tax_rate/100,2) end;else tax:=0;end if;
  if tax_inclusive then price:=base;else price:=base+tax;end if;
  tax_total:=tax_total+tax;pre_round:=pre_round+price;
  final_lines:=final_lines||jsonb_build_array(line||jsonb_build_object('net',base::text,'tax_amount',tax::text,'round_off','0','line_total',price::text));
 end loop;
 if rounding then round_off:=round(pre_round)-pre_round;end if;
 total:=pre_round+round_off;
 if total<=0 then raise exception 'ZERO_SALE_TOTAL';end if;
 if round_off<>0 then
  select jsonb_agg(case when ord=count_lines then value||jsonb_build_object('round_off',round_off::text,'line_total',((value->>'line_total')::numeric+round_off)::text) else value end order by ord)
   into lines from jsonb_array_elements(final_lines) with ordinality r(value,ord);
  final_lines:=lines;
 end if;
 discounts:=line_discounts+invoice_discount;
 return jsonb_build_object('subtotal',subtotal::text,'line_discount',line_discounts::text,'invoice_discount',invoice_discount::text,'discount',discounts::text,'tax_amount',tax_total::text,'tax_name',(select tax_name from public.settings where id),'tax_inclusive',apply_tax and tax_inclusive,'round_off',round_off::text,'total',total::text,'lines',final_lines);
end$$;
revoke all on function private.calculate_sale(jsonb) from public,anon,authenticated;

create or replace function private.post_sale_core(p_data jsonb,p_trade_in_purchase uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare quote jsonb;line jsonb;item jsonb;pay jsonb;adv jsonb;payment_sum numeric:=0;advance_sum numeric:=0;paid numeric:=0;change_total numeric:=0;
        total numeric;trade_amount numeric:=0;doc uuid;sid uuid;n text;mid uuid;method_cash boolean;tender numeric;part numeric;
        party uuid:=nullif(p_data->>'party_id','')::uuid;dt date:=(now() at time zone 'Asia/Karachi')::date;due date;
        role_name text;movement uuid;cost numeric;line_discount numeric;inv_discount numeric;line_tax numeric;line_round numeric;line_total numeric;
begin
 if (private.current_staff()).id is null then raise exception 'PERMISSION_DENIED';end if;
 perform private.require_permission('sales.post');
 if party is not null then
  if not exists(select 1 from public.parties p join public.party_roles pr on pr.party_id=p.id where p.id=party and p.is_active and pr.role='customer') then raise exception 'INVALID_CUSTOMER';end if;
  perform private.lock_accounts(party);
 end if;
 perform 1 from public.products where id in(select (x->>'product_id')::uuid from jsonb_array_elements(p_data->'lines') x) order by id for update;
 perform 1 from public.phone_units where id in(select nullif(x->>'phone_unit_id','')::uuid from jsonb_array_elements(p_data->'lines') x where nullif(x->>'phone_unit_id','') is not null) order by id for update;
 quote:=private.calculate_sale(p_data);total:=(quote->>'total')::numeric;
 if nullif(p_data->>'expected_total','') is not null and private.money(p_data->>'expected_total')<>total then raise exception 'PRICE_CHANGED';end if;
 select role_id into strict role_name from public.staff where id=auth.uid() and is_active;
 if jsonb_typeof(coalesce(p_data->'payments','[]'::jsonb))<>'array' or jsonb_typeof(coalesce(p_data->'advance_allocations','[]'::jsonb))<>'array' then raise exception 'INVALID_PAYMENT_SPLIT';end if;
 if jsonb_array_length(coalesce(p_data->'payments','[]'::jsonb))>10 or jsonb_array_length(coalesce(p_data->'advance_allocations','[]'::jsonb))>20 then raise exception 'INVALID_PAYMENT_SPLIT';end if;
 for pay in select value from jsonb_array_elements(coalesce(p_data->'payments','[]'::jsonb)) loop payment_sum:=payment_sum+private.money(pay->>'amount');end loop;
 for adv in select value from jsonb_array_elements(coalesce(p_data->'advance_allocations','[]'::jsonb)) loop advance_sum:=advance_sum+private.money(adv->>'amount');end loop;
 if p_trade_in_purchase is not null then
  select total into strict trade_amount from public.financial_documents where id=p_trade_in_purchase and kind='used_phone_purchase';
  if party is null or party<>(select pa.party_id from public.financial_documents fd join public.party_accounts pa on pa.id=fd.account_id where fd.id=p_trade_in_purchase) then raise exception 'TRADE_IN_CUSTOMER_MISMATCH';end if;
  trade_amount:=least(total,trade_amount);
 end if;
 if party is null and (p_trade_in_purchase is not null or advance_sum>0 or payment_sum<>total) then raise exception 'WALK_IN_REQUIRES_FULL_PAYMENT';end if;
 if payment_sum+advance_sum>total-trade_amount then raise exception 'OVER_PAYMENT';end if;
 if role_name<>'Owner' then
  for line in select value from jsonb_array_elements(quote->'lines') loop
   if ((line->>'net')::numeric - (case when coalesce((quote->>'tax_inclusive')::boolean,false) then (line->>'tax_amount')::numeric else 0 end)) < (line->>'unit_cost')::numeric*(line->>'qty')::integer then raise exception 'BELOW_COST_NEEDS_OWNER';end if;
  end loop;
 end if;
 due:=dt+coalesce((select payment_terms_days from public.parties where id=party),0);
 doc:=private.create_charge(party,'receivable','sale',total,dt,due);
 insert into public.sales(document_id,party_id,subtotal,discount_amount,tax_amount,round_off,trade_in_purchase_id,created_by)
 values(doc,party,(quote->>'subtotal')::numeric,(quote->>'discount')::numeric,(quote->>'tax_amount')::numeric,(quote->>'round_off')::numeric,p_trade_in_purchase,auth.uid());
 if p_trade_in_purchase is not null and trade_amount>0 then
  perform private.settle_accounts(party,trade_amount,'trade_in','Trade-in applied to sale',doc,p_trade_in_purchase);
 end if;
 for line in select value from jsonb_array_elements(quote->'lines') loop
  movement:=null;cost:=0;
  if line->>'product_type'='phone' then
   movement:=private.phone_out((line->>'phone_unit_id')::uuid,'sold',doc,'Sale '||(select number from public.financial_documents where id=doc));
   select ic.unit_cost into cost from private.inventory_costs ic where ic.movement_id=movement;
  elsif line->>'product_type' in ('accessory','repair_part') then
   movement:=private.stock_move((line->>'product_id')::uuid,'sellable',-((line->>'qty')::integer),null,'sale',doc,'Sale '||(select number from public.financial_documents where id=doc),null,null,dt);
   select ic.unit_cost*((line->>'qty')::integer) into cost from private.inventory_costs ic where ic.movement_id=movement;
  end if;
  line_discount:=(line->>'line_discount')::numeric;inv_discount:=(line->>'invoice_discount')::numeric;line_tax:=(line->>'tax_amount')::numeric;line_round:=(line->>'round_off')::numeric;line_total:=(line->>'line_total')::numeric;
  insert into public.sale_lines(sale_id,product_id,product_name,sku,product_type,phone_unit_id,acquisition_id,qty,unit_price,line_discount,invoice_discount,tax_amount,round_off,line_total,cost_amount,stock_movement_id)
  values(doc,(line->>'product_id')::uuid,line->>'product_name',line->>'sku',line->>'product_type',nullif(line->>'phone_unit_id','')::uuid,nullif(line->>'acquisition_id','')::uuid,(line->>'qty')::integer,(line->>'unit_price')::numeric,line_discount,inv_discount,line_tax,line_round,line_total,cost,movement);
 end loop;
 for pay in select value from jsonb_array_elements(coalesce(p_data->'payments','[]'::jsonb)) loop
  part:=private.money(pay->>'amount');mid:=(pay->>'method_id')::uuid;
  select affects_cash_drawer into strict method_cash from public.payment_methods where id=mid and is_active;
  tender:=case when nullif(pay->>'cash_tendered','') is null then part else private.money(pay->>'cash_tendered',true) end;
  if method_cash then if tender<part then raise exception 'CASH_TENDER_BELOW_PAYMENT';end if;else if tender<>part then raise exception 'NONCASH_TENDER_MISMATCH';end if;end if;
  sid:=gen_random_uuid();n:=private.next_document_number('RCP',dt);
  insert into public.financial_sources(id,account_id,kind,amount,origin_document_id,business_date) values(sid,(select account_id from public.financial_documents where id=doc),'payment',part,doc,dt);
  insert into public.payments(id,number,method_id,context,reference,cash_tendered,change_given,business_date,created_by) values(sid,n,mid,'at_sale',left(coalesce(pay->>'reference',''),100),tender,tender-part,dt,auth.uid());
  perform private.allocate(doc,part,'payment',sid);perform private.cash_move(mid,'payment',sid,part,n);
  if party is not null then perform private.ledger((select account_id from public.financial_documents where id=doc),'payment',sid,n,part,false,'Payment at sale',dt);end if;
  paid:=paid+part;change_total:=change_total+tender-part;
 end loop;
 for adv in select value from jsonb_array_elements(coalesce(p_data->'advance_allocations','[]'::jsonb)) loop
  if party is null then raise exception 'ADVANCE_REQUIRES_CUSTOMER';end if;
  perform private.allocate(doc,private.money(adv->>'amount'), 'advance',(adv->>'source_id')::uuid);
 end loop;
 if party is not null and private.account_balance((select id from public.party_accounts where party_id=party and side='receivable'))>coalesce((select credit_limit from public.parties where id=party),999999999999.99)
    and not private.has_permission('sales.credit_override') then raise exception 'CREDIT_LIMIT_EXCEEDED';end if;
 return jsonb_build_object('id',doc,'number',(select number from public.financial_documents where id=doc),'total',total::text,
  'subtotal',(quote->>'subtotal'),'discount',(quote->>'discount'),'tax_amount',(quote->>'tax_amount'),'round_off',(quote->>'round_off'),
  'paid',private.document_received(doc)::text,'due',private.document_open(doc)::text,'trade_in_applied',trade_amount::text,
  'change',change_total::text,'party_id',party,'created_at',now());
end$$;
revoke all on function private.post_sale_core(jsonb,uuid) from public,anon,authenticated;

create or replace function public.quote_sale(p_data jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r jsonb;role_name text;
begin perform private.require_permission('sales.post');r:=private.calculate_sale(p_data);select role_id into strict role_name from public.staff where id=auth.uid() and is_active;
 if role_name<>'Owner' then
  select r||jsonb_build_object('lines',coalesce(jsonb_agg(value-'unit_cost'),'[]'::jsonb)) into r from jsonb_array_elements(r->'lines') value;
 end if;return r;
end$$;
revoke all on function public.quote_sale(jsonb) from public,anon,authenticated;grant execute on function public.quote_sale(jsonb) to authenticated;

create or replace function public.post_sale(p_idempotency_key uuid,p_data jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r jsonb;
begin perform private.require_permission('sales.post');r:=private.idempotency_begin(p_idempotency_key,'post_sale',p_data);if r is not null then return r;end if;
 r:=private.post_sale_core(p_data,null);perform private.idempotency_finish(p_idempotency_key,r);perform private.financial_audit('sale.posted',(r->>'id')::uuid);return r;
end$$;
revoke all on function public.post_sale(uuid,jsonb) from public,anon,authenticated;grant execute on function public.post_sale(uuid,jsonb) to authenticated;

create or replace function public.park_sale(p_idempotency_key uuid,p_payload jsonb,p_label text default '')
returns jsonb language plpgsql security definer set search_path='' as $$
declare r jsonb;draft uuid:=gen_random_uuid();
begin perform private.require_permission('sales.post');r:=private.idempotency_begin(p_idempotency_key,'park_sale',jsonb_build_object('payload',p_payload,'label',p_label));if r is not null then return r;end if;
 if jsonb_typeof(p_payload)<>'object' or jsonb_typeof(p_payload->'lines')<>'array' or jsonb_array_length(p_payload->'lines')=0 or p_payload ? 'trade_in' or p_payload ? 'cnic' then raise exception 'INVALID_PARKED_SALE';end if;
 if length(coalesce(p_label,''))>100 then raise exception 'INVALID_PARKED_SALE';end if;
 insert into public.parked_sales(id,label,payload,created_by) values(draft,trim(coalesce(p_label,'')),p_payload,auth.uid());
 r:=jsonb_build_object('id',draft,'label',trim(coalesce(p_label,'')),'created_at',now());perform private.idempotency_finish(p_idempotency_key,r);return r;
end$$;
revoke all on function public.park_sale(uuid,jsonb,text) from public,anon,authenticated;grant execute on function public.park_sale(uuid,jsonb,text) to authenticated;

create or replace function public.delete_parked_sale(p_id uuid)
returns void language plpgsql security definer set search_path='' as $$
begin perform private.require_permission('sales.post');delete from public.parked_sales where id=p_id and (created_by=auth.uid() or private.has_permission('users.manage'));if not found then raise exception 'PARKED_SALE_NOT_FOUND';end if;end$$;
revoke all on function public.delete_parked_sale(uuid) from public,anon,authenticated;grant execute on function public.delete_parked_sale(uuid) to authenticated;

create or replace function public.get_sales_data(p_search text default '')
returns jsonb language plpgsql security definer set search_path='' as $$
declare r jsonb;term text:=left(trim(coalesce(p_search,'')),100);owner_view boolean:=(private.current_staff()).role_id='Owner';
begin perform private.require_permission('sales.read');perform private.require_permission('catalog.read');
 select jsonb_build_object(
  'products',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'sku',p.sku,'barcode',p.barcode,'type',p.type,'retail_price',p.retail_price::text,
    'wholesale_price',case when owner_view and private.has_permission('catalog.wholesale') then (select price::text from private.product_wholesale where product_id=p.id) end,
    'average_cost',case when owner_view then (select average_cost::text from private.stock_costs where product_id=p.id) end,'reorder_level',p.reorder_level,
    'brand',(select name from public.brands where id=p.brand_id),'model',(select name from public.phone_models where id=p.model_id),
    'stock',case when p.type='phone' then (select count(*) from public.phone_units u where u.product_id=p.id and u.status='available') else coalesce((select qty from public.stock_balances where product_id=p.id and bucket='sellable'),0) end)
    order by p.name,p.sku) from public.products p where p.is_active and (term='' or p.name ilike '%'||term||'%' or p.sku ilike '%'||term||'%' or p.barcode=term or exists(select 1 from public.phone_models m where m.id=p.model_id and m.name ilike '%'||term||'%'))),'[]'),
  'units',coalesce((select jsonb_agg(jsonb_build_object('id',u.id,'product_id',u.product_id,'product_name',p.name,'sku',p.sku,'asking_price',u.asking_price::text,'condition',u.condition,'storage',u.storage,'pta_status',u.pta_status,
    'identifiers',coalesce((select jsonb_agg(jsonb_build_object('kind',i.kind,'slot',i.slot,'value',i.value) order by i.kind,i.slot) from public.phone_unit_identifiers i where i.unit_id=u.id),'[]')) order by p.name,u.created_at)
    from public.phone_units u join public.products p on p.id=u.product_id where u.status='available' and p.is_active and (term='' or p.name ilike '%'||term||'%' or p.sku ilike '%'||term||'%' or exists(select 1 from public.phone_unit_identifiers i where i.unit_id=u.id and i.value ilike '%'||term||'%'))),'[]'),
  'customers',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'mobile',p.mobile,'credit_limit',p.credit_limit::text,'terms',p.payment_terms_days,'balance',private.account_balance(a.id)::text,
    'advances',coalesce((select jsonb_agg(jsonb_build_object('source_id',s.id,'available',private.source_available(s.id)::text,'created_at',s.created_at) order by s.created_at) from public.customer_advances ca join public.financial_sources s on s.id=ca.source_id where s.account_id=a.id and private.source_available(s.id)>0),'[]')) order by p.name)
    from public.parties p join public.party_roles pr on pr.party_id=p.id and pr.role='customer' join public.party_accounts a on a.party_id=p.id and a.side='receivable' where p.is_active),'[]'),
  'methods',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'name',m.name,'affects_cash_drawer',m.affects_cash_drawer) order by m.name) from public.payment_methods m where m.is_active),'[]'),
  'settings',(select jsonb_build_object('shop_name',shop_name,'address',address,'phone',phone,'receipt_footer',receipt_footer,'return_policy',return_policy,'tax_enabled',tax_enabled,'tax_name',tax_name,'tax_rate',tax_rate::text,'tax_inclusive',tax_inclusive,'round_to_rupee',round_to_rupee) from public.settings where id),
  'discount_limit',(select max_discount_percent::text from private.sales_discount_limits where role_id=(private.current_staff()).role_id),
  'cash_session',case when private.has_permission('cash.manage') then public.get_cash_session() else null end,
  'parked',coalesce((select jsonb_agg(jsonb_build_object('id',d.id,'label',d.label,'payload',d.payload,'created_at',d.created_at,'updated_at',d.updated_at) order by d.updated_at desc)
    from public.parked_sales d where d.created_by=auth.uid() or private.has_permission('users.manage')),'[]'),
  'sales',coalesce((select jsonb_agg(jsonb_build_object('id',d.id,'number',d.number,'party_id',s.party_id,'customer',(select name from public.parties where id=s.party_id),'mobile',(select mobile from public.parties where id=s.party_id),'business_date',d.business_date,'created_at',d.created_at,'created_by',(select full_name from public.staff where id=s.created_by),'subtotal',s.subtotal::text,'discount',s.discount_amount::text,'tax_amount',s.tax_amount::text,'round_off',s.round_off::text,'total',d.total::text,'paid',private.document_received(d.id)::text,'due',private.document_open(d.id)::text,'trade_in_purchase_id',s.trade_in_purchase_id,
     'lines',coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'product_id',l.product_id,'product_name',l.product_name,'sku',l.sku,'product_type',l.product_type,'phone_unit_id',l.phone_unit_id,'qty',l.qty,'unit_price',l.unit_price::text,'discount',l.line_discount::text,'invoice_discount',l.invoice_discount::text,'tax_amount',l.tax_amount::text,'round_off',l.round_off::text,'line_total',l.line_total::text,'cost_amount',case when owner_view then l.cost_amount::text end,'identifiers',coalesce((select jsonb_agg(i.value order by i.kind,i.slot) from public.phone_unit_identifiers i where i.unit_id=l.phone_unit_id),'[]')) order by l.id) from public.sale_lines l where l.sale_id=d.id),'[]')) order by d.created_at desc)
    from public.sales s join public.financial_documents d on d.id=s.document_id),'[]'),
  'returns',coalesce((select jsonb_agg(jsonb_build_object('id',sr.id,'sale_id',sr.sale_id,'number',sr.number,'total',sr.total::text,'reason',sr.reason,'created_at',sr.created_at,'source_id',rc.source_id,'applied',rc.amount_applied::text,'released',rc.released_amount::text,'available',case when rc.source_id is null then '0' else private.source_available(rc.source_id)::text end,
     'lines',coalesce((select jsonb_agg(jsonb_build_object('sale_line_id',sl.sale_line_id,'qty',sl.qty,'amount',sl.amount::text,'disposition',sl.disposition)) from public.sale_return_lines sl where sl.return_id=sr.id),'[]')) order by sr.created_at desc)
    from public.sale_returns sr join public.return_credits rc on rc.id=sr.return_credit_id),'[]')
 ) into r;return r;
end$$;
revoke all on function public.get_sales_data(text) from public,anon,authenticated;grant execute on function public.get_sales_data(text) to authenticated;
