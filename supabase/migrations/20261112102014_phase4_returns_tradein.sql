-- Phase 4 returns, protected seller identity, trade-in recovery and receipts.

create table public.trade_in_sales(
 sale_document_id uuid primary key references public.sales(document_id),
 purchase_document_id uuid not null unique references public.financial_documents(id),
 unit_id uuid not null unique references public.phone_units(id),
 party_id uuid not null references public.parties(id),
 settlement_id uuid not null unique references public.account_settlements(id),
 seller_name text not null,
 mobile text not null,
 masked_cnic text not null,
 agreed_value numeric(14,2) not null check(agreed_value>0),
 created_by uuid not null references public.staff(id),
 created_at timestamptz not null default now()
);
create index trade_in_party_created_idx on public.trade_in_sales(party_id,created_at desc);
create index trade_in_sales_created_by_idx on public.trade_in_sales(created_by);

create table public.trade_in_reversals(
 id uuid primary key default gen_random_uuid(),
 sale_document_id uuid not null unique references public.trade_in_sales(sale_document_id),
 settlement_reversal_id uuid not null unique references public.settlement_reversals(id),
 recovery_document_id uuid references public.financial_documents(id),
 purchase_return_id uuid not null unique references public.purchase_returns(id),
 recovered_amount numeric(14,2) not null check(recovered_amount>=0),
 remaining_credit numeric(14,2) not null check(remaining_credit>=0),
 reason text not null,
 created_by uuid not null references public.staff(id),
 created_at timestamptz not null default now()
);
create index trade_in_reversals_recovery_doc_idx on public.trade_in_reversals(recovery_document_id);
create index trade_in_reversals_created_by_idx on public.trade_in_reversals(created_by);

alter table public.trade_in_sales enable row level security;
alter table public.trade_in_reversals enable row level security;
revoke all on public.trade_in_sales,public.trade_in_reversals from public,anon,authenticated;

create trigger sales_immutable before update or delete on public.sales for each row execute function private.immutable();
create trigger sale_lines_immutable before update or delete on public.sale_lines for each row execute function private.immutable();
create trigger sale_returns_immutable before update or delete on public.sale_returns for each row execute function private.immutable();
create trigger sale_return_lines_immutable before update or delete on public.sale_return_lines for each row execute function private.immutable();
create trigger trade_in_sales_immutable before update or delete on public.trade_in_sales for each row execute function private.immutable();
create trigger trade_in_reversals_immutable before update or delete on public.trade_in_reversals for each row execute function private.immutable();

-- A trade-in reversal can recover an already-issued sale-return credit as part
-- of the same transaction. Keep the general allocation reversal lock intact;
-- this narrow helper only reverses the two allocations of the verified trade-in.
create or replace function private.reverse_trade_in_allocation(p_allocation uuid,p_settlement uuid,p_sale uuid,p_purchase uuid,p_reason text)
returns uuid language plpgsql security definer set search_path='' as $$
declare a public.payment_allocations;s public.account_settlements;rid uuid:=gen_random_uuid();effective numeric;
begin
 perform private.require_owner();
 select * into strict s from public.account_settlements where id=p_settlement and kind='trade_in' and sale_document_id=p_sale and purchase_document_id=p_purchase for update;
 if exists(select 1 from public.settlement_reversals where settlement_id=s.id) then raise exception 'ALREADY_REVERSED';end if;
 perform private.lock_accounts(s.party_id);
 select * into strict a from public.payment_allocations where id=p_allocation and settlement_id=s.id and allocation_type='settlement' and document_id in (p_sale,p_purchase) for update;
 effective:=private.allocation_effective(a.id);
 if effective<=0 or a.amount<>effective or length(trim(coalesce(p_reason,'')))=0 then raise exception 'OVER_ALLOCATION';end if;
 insert into public.allocation_reversals(id,allocation_id,amount,reason,created_by) values(rid,a.id,effective,p_reason,auth.uid());
 return rid;
end$$;
revoke all on function private.reverse_trade_in_allocation(uuid,uuid,uuid,uuid,text) from public,anon,authenticated;

-- Existing party mobile values may contain separators. Normalize only for comparison/storage.
create or replace function public.buy_used_phone(p_idempotency_key uuid,p_data jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r jsonb;party uuid:=nullif(p_data->>'party_id','')::uuid;doc uuid;uid uuid;identity uuid:=gen_random_uuid();cnic text:=regexp_replace(coalesce(p_data->>'cnic',''),'[^0-9]','','g');payload jsonb;photo text;side text;mobile text;
begin
 perform private.require_permission('used_phone.buy');
 mobile:=regexp_replace(coalesce(p_data->>'mobile',''),'[^0-9]','','g');p_data:=jsonb_set(p_data,'{mobile}',to_jsonb(mobile),true);
 r:=private.idempotency_begin(p_idempotency_key,'buy_used_phone',jsonb_build_object('digest',encode(extensions.digest(p_idempotency_key::text||p_data::text,'sha256'),'hex')));if r is not null then return r;end if;
 if cnic !~ '^[0-9]{13}$' or length(trim(coalesce(p_data->>'seller_name','')))=0 or mobile !~ '^03[0-9]{9}$' or coalesce((p_data->>'ownership_declared')::boolean,false)=false then raise exception 'INVALID_SELLER_OR_OWNERSHIP';end if;
 if jsonb_typeof(p_data->'checklist')<>'object' or not(p_data->'checklist' ?& array['powers_on','display','buttons','camera','charging']) then raise exception 'INSPECTION_REQUIRED';end if;
 if party is null then party:=gen_random_uuid();insert into public.parties(id,name,mobile) values(party,trim(p_data->>'seller_name'),mobile);insert into public.party_roles values(party,'supplier');insert into public.party_accounts(party_id,side) values(party,'receivable'),(party,'payable');
 else perform private.lock_accounts(party);if not exists(select 1 from public.parties p where p.id=party and p.is_active and regexp_replace(p.mobile,'[^0-9]','','g')=regexp_replace(p_data->>'mobile','[^0-9]','','g')) then raise exception 'SELLER_PARTY_MISMATCH';end if;insert into public.party_roles values(party,'supplier') on conflict do nothing;end if;
 payload:=jsonb_build_object('supplier_id',party,'supplier_invoice','UP-'||p_idempotency_key,'expected_total',p_data->>'price','lines',jsonb_build_array(jsonb_build_object('product_id',p_data->>'product_id','qty',1,'unit_cost',p_data->>'price','units',jsonb_build_array(coalesce(p_data->'unit','{}')||jsonb_build_object('condition','used')))));
 doc:=private.receive_purchase(payload,'used_phone');perform private.purchase_payment(doc,p_data->>'paid',nullif(p_data->>'method_id','')::uuid);select a.unit_id into strict uid from public.phone_unit_acquisitions a join public.purchase_receipt_lines l on l.id=a.purchase_line_id where l.receipt_id=doc;
 insert into public.used_phone_purchases values(doc,uid,'*****-*******-'||right(cnic,1),true,auth.uid());insert into public.used_phone_inspections values(doc,p_data->'checklist');insert into private.seller_identities values(identity,doc,party,trim(p_data->>'seller_name'),mobile,cnic,now());
 foreach side in array array['front','back'] loop photo:=nullif(p_data->>side,'');if photo is not null then perform pg_catalog.pg_advisory_xact_lock(hashtextextended(photo,724664));if exists(select 1 from private.seller_upload_gc where path=photo) or not exists(select 1 from storage.objects where bucket_id='seller-documents' and name=photo and owner_id=auth.uid()::text and name like 'pending/'||auth.uid()::text||'/%') then raise exception 'INVALID_SELLER_PHOTO';end if;insert into private.seller_document_links values(photo,identity,side);end if;end loop;
 perform private.financial_audit('used_phone.purchased',doc);select jsonb_build_object('id',id,'number',number,'total',total::text,'due',private.document_open(id)::text,'unit_id',uid,'masked_cnic','*****-*******-'||right(cnic,1)) into r from public.financial_documents where id=doc;
 perform private.idempotency_finish(p_idempotency_key,r);return r;
end$$;
revoke all on function public.buy_used_phone(uuid,jsonb) from public,anon,authenticated;grant execute on function public.buy_used_phone(uuid,jsonb) to authenticated;

create or replace function public.post_trade_in_sale(p_idempotency_key uuid,p_data jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r jsonb;buy jsonb;sale_result jsonb;trade jsonb;buy_data jsonb;sale_data jsonb;party uuid;mobile text;mask text;purchase uuid;sale uuid;settlement uuid;agreed numeric;
begin
 perform private.require_permission('sales.post');perform private.require_permission('trade_in.post');perform private.require_permission('used_phone.buy');
 if jsonb_typeof(p_data)<>'object' or jsonb_typeof(p_data->'trade_in')<>'object' or jsonb_typeof(p_data->'sale')<>'object' then raise exception 'INVALID_TRADE_IN_SALE';end if;
 r:=private.idempotency_begin(p_idempotency_key,'post_trade_in_sale',jsonb_build_object('digest',encode(extensions.digest(p_idempotency_key::text||p_data::text,'sha256'),'hex')));if r is not null then return r;end if;
 trade:=p_data->'trade_in';mobile:=regexp_replace(coalesce(trade->>'mobile',''),'[^0-9]','','g');party:=nullif(trade->>'party_id','')::uuid;
 if length(trim(coalesce(trade->>'seller_name','')))=0 or mobile !~ '^03[0-9]{9}$' then raise exception 'INVALID_SELLER_OR_OWNERSHIP';end if;
 if party is null then
  party:=gen_random_uuid();insert into public.parties(id,name,mobile) values(party,trim(trade->>'seller_name'),mobile);insert into public.party_roles values(party,'customer');insert into public.party_accounts(party_id,side) values(party,'receivable'),(party,'payable');
 else
  perform private.lock_accounts(party);
  if not exists(select 1 from public.parties p join public.party_roles pr on pr.party_id=p.id and pr.role='customer' where p.id=party and p.is_active and regexp_replace(p.mobile,'[^0-9]','','g')=mobile) then raise exception 'TRADE_IN_CUSTOMER_MISMATCH';end if;
 end if;
 if nullif(p_data->'sale'->>'party_id','') is not null and (p_data->'sale'->>'party_id')::uuid<>party then raise exception 'TRADE_IN_CUSTOMER_MISMATCH';end if;
 sale_data:=jsonb_set(p_data->'sale','{party_id}',to_jsonb(party::text),true);
 buy_data:=jsonb_build_object('party_id',party,'seller_name',trim(trade->>'seller_name'),'mobile',mobile,'cnic',trade->>'cnic','ownership_declared',coalesce((trade->>'ownership_declared')::boolean,false),'product_id',trade->>'product_id','price',trade->>'price','paid','0','method_id',null,'unit',coalesce(trade->'unit','{}'),'checklist',coalesce(trade->'checklist','{}'));
 buy:=public.buy_used_phone(gen_random_uuid(),buy_data);purchase:=(buy->>'id')::uuid;sale_result:=private.post_sale_core(sale_data,purchase);sale:=(sale_result->>'id')::uuid;
 select id into strict settlement from public.account_settlements where sale_document_id=sale and purchase_document_id=purchase and kind='trade_in';
 agreed:=(select total from public.financial_documents where id=purchase);mask:=buy->>'masked_cnic';
 insert into public.trade_in_sales(sale_document_id,purchase_document_id,unit_id,party_id,settlement_id,seller_name,mobile,masked_cnic,agreed_value,created_by)
 values(sale,purchase,(buy->>'unit_id')::uuid,party,settlement,trim(trade->>'seller_name'),mobile,mask,agreed,auth.uid());
 perform private.financial_audit('trade_in.sale_posted',sale);
 r:=jsonb_build_object('id',sale_result->'id','number',sale_result->'number','total',sale_result->'total','paid',sale_result->'paid','due',sale_result->'due','trade_in_applied',sale_result->'trade_in_applied','change',sale_result->'change','purchase_id',purchase,'unit_id',buy->'unit_id','masked_cnic',mask,'agreed_value',agreed::text,'settlement_id',settlement);
 perform private.idempotency_finish(p_idempotency_key,r);return r;
end$$;
revoke all on function public.post_trade_in_sale(uuid,jsonb) from public,anon,authenticated;grant execute on function public.post_trade_in_sale(uuid,jsonb) to authenticated;

create or replace function private.restore_sold_phone(p_unit uuid,p_sale_movement uuid,p_return uuid,p_sale uuid,p_disposition text,p_reason text)
returns uuid language plpgsql security definer set search_path='' as $$
declare u public.phone_units;orig public.inventory_movements;mid uuid:=gen_random_uuid();bucket text;
begin
 if p_disposition not in ('sellable','quarantined','damaged') then raise exception 'INVALID_RETURN_DISPOSITION';end if;
 select * into strict u from public.phone_units where id=p_unit for update;
 if u.status<>'sold' or not exists(select 1 from public.inventory_movements where id=p_sale_movement and unit_id=p_unit and source_id=p_sale and movement_type='sold') then raise exception 'UNIT_NOT_FROM_SALE';end if;
 select * into strict orig from public.inventory_movements where id=p_sale_movement;
 update public.phone_units set status=case when p_disposition='sellable' then 'available' else p_disposition end where id=p_unit;
 bucket:=p_disposition;
 insert into public.inventory_movements(id,product_id,unit_id,acquisition_id,bucket,qty,movement_type,source_id,reference_id,reversal_of,reason,created_by)
 values(mid,u.product_id,u.id,u.current_acquisition_id,bucket,1,'sale_return',p_return,p_sale,p_sale_movement,p_reason,auth.uid());
 insert into private.inventory_costs(movement_id,unit_cost) select mid,unit_cost from private.inventory_costs where movement_id=p_sale_movement;
 insert into public.phone_unit_events(unit_id,acquisition_id,event,source_id,reason,created_by) values(u.id,u.current_acquisition_id,'sale_return',p_return,p_reason,auth.uid());return mid;
end$$;
revoke all on function private.restore_sold_phone(uuid,uuid,uuid,uuid,text,text) from public,anon,authenticated;

create or replace function public.post_sale_return(p_idempotency_key uuid,p_data jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r jsonb;d public.financial_documents;line public.sale_lines;item jsonb;ret uuid:=gen_random_uuid();credit_id uuid;source uuid;n text;dt date:=(now() at time zone 'Asia/Karachi')::date;
        total numeric:=0;open_before numeric;received numeric;prior_released numeric;applied numeric;released numeric;qty integer;prior_qty integer;prior_amount numeric;amount numeric;bucket text;movement uuid;unit_cost numeric;return_lines jsonb:='[]'::jsonb;
begin
 perform private.require_permission('sales.return');
 if jsonb_typeof(p_data)<>'object' or jsonb_typeof(p_data->'lines')<>'array' or jsonb_array_length(p_data->'lines') not between 1 and 100 then raise exception 'INVALID_LINES';end if;
 r:=private.idempotency_begin(p_idempotency_key,'post_sale_return',p_data);if r is not null then return r;end if;
 if length(trim(coalesce(p_data->>'reason','')))=0 then raise exception 'REASON_REQUIRED';end if;
 select * into strict d from public.financial_documents where id=(p_data->>'sale_id')::uuid and kind='sale';
 if d.account_id is not null then perform private.lock_accounts((select party_id from public.party_accounts where id=d.account_id));end if;
 perform 1 from public.financial_documents where id=d.id for update;
 if (select count(*) from jsonb_array_elements(p_data->'lines'))<>(select count(distinct x->>'sale_line_id') from jsonb_array_elements(p_data->'lines') x) then raise exception 'DUPLICATE_RETURN_LINE';end if;
 perform 1 from public.products where id in(select product_id from public.sale_lines where sale_id=d.id and id in(select (x->>'sale_line_id')::uuid from jsonb_array_elements(p_data->'lines') x)) order by id for update;
 open_before:=private.document_open(d.id);received:=private.document_received(d.id);
 for item in select value from jsonb_array_elements(p_data->'lines') loop
  select * into strict line from public.sale_lines where id=(item->>'sale_line_id')::uuid and sale_id=d.id;
  qty:=coalesce((item->>'qty')::integer,0);if qty<=0 then raise exception 'INVALID_RETURN_QUANTITY';end if;
  select coalesce(sum(rl.qty),0),coalesce(sum(rl.amount),0) into prior_qty,prior_amount from public.sale_return_lines rl join public.sale_returns sr on sr.id=rl.return_id where rl.sale_line_id=line.id;
  if qty+prior_qty>line.qty then raise exception 'OVER_RETURN';end if;
  if qty+prior_qty=line.qty then amount:=line.line_total-prior_amount;else amount:=round(line.line_total*qty/line.qty,2);end if;
  if amount<=0 then raise exception 'ZERO_RETURN_VALUE';end if;
  bucket:=coalesce(item->>'disposition','sellable');if bucket not in ('sellable','quarantined','damaged') then raise exception 'INVALID_RETURN_DISPOSITION';end if;
  movement:=null;
  if line.product_type='phone' then
   if qty<>1 then raise exception 'PHONE_RETURN_QTY_MUST_BE_ONE';end if;
   movement:=private.restore_sold_phone(line.phone_unit_id,line.stock_movement_id,ret,d.id,bucket,trim(p_data->>'reason'));
  elsif line.product_type in ('accessory','repair_part') then
   select coalesce((select ic.unit_cost from private.inventory_costs ic where ic.movement_id=line.stock_movement_id),0) into unit_cost;
   movement:=private.stock_move(line.product_id,bucket,qty,unit_cost,'sale_return',ret,trim(p_data->>'reason'),d.id,line.stock_movement_id,dt);
  end if;
  return_lines:=return_lines||jsonb_build_array(jsonb_build_object('sale_line_id',line.id,'qty',qty,'amount',amount::text,'disposition',bucket));total:=total+amount;
 end loop;
 if total<=0 then raise exception 'ZERO_RETURN_VALUE';end if;
 applied:=least(total,open_before);released:=total-applied;
 select coalesce(sum(c.released_amount),0) into prior_released from public.return_credits c where c.document_id=d.id and not exists(select 1 from public.return_credit_reversals rv where rv.return_credit_id=c.id);
 if released>greatest(received-prior_released,0) then raise exception 'RETURN_CREDIT_EXCEEDS_RECEIVED';end if;
 if released>0 then source:=gen_random_uuid();insert into public.financial_sources(id,account_id,kind,amount,origin_document_id,business_date) values(source,d.account_id,'return_credit',released,d.id,dt);insert into public.customer_advances(source_id) values(source);end if;
 credit_id:=gen_random_uuid();insert into public.return_credits(id,document_id,amount_applied,released_amount,source_id) values(credit_id,d.id,applied,released,source);
 n:=private.next_document_number('SRN',dt);insert into public.sale_returns(id,sale_id,number,total,reason,return_credit_id,created_by) values(ret,d.id,n,total,trim(p_data->>'reason'),credit_id,auth.uid());
 for item in select value from jsonb_array_elements(return_lines) loop insert into public.sale_return_lines(return_id,sale_line_id,qty,amount,disposition) values(ret,(item->>'sale_line_id')::uuid,(item->>'qty')::integer,(item->>'amount')::numeric,item->>'disposition');end loop;
 if d.account_id is not null then perform private.ledger(d.account_id,'sale_return',ret,n,total,false,trim(p_data->>'reason'),dt);end if;
 perform private.financial_audit('sale.returned',ret);
 r:=jsonb_build_object('id',ret,'number',n,'sale_id',d.id,'total',total::text,'applied',applied::text,'released',released::text,'source_id',source,'available',case when source is null then '0' else private.source_available(source)::text end);
 perform private.idempotency_finish(p_idempotency_key,r);return r;
end$$;
revoke all on function public.post_sale_return(uuid,jsonb) from public,anon,authenticated;grant execute on function public.post_sale_return(uuid,jsonb) to authenticated;

create or replace function public.refund_sale_return_credit(p_idempotency_key uuid,p_source uuid,p_amount text,p_method uuid,p_reason text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r jsonb;s public.financial_sources;amount numeric:=private.money(p_amount);rid uuid:=gen_random_uuid();n text;side text;
begin
 perform private.require_permission('sales.return');
 r:=private.idempotency_begin(p_idempotency_key,'refund_sale_return_credit',jsonb_build_object('source',p_source,'amount',p_amount,'method',p_method,'reason',p_reason));if r is not null then return r;end if;
 select fs.* into strict s from public.financial_sources fs where fs.id=p_source and fs.kind='return_credit' and exists(select 1 from public.sale_returns sr join public.return_credits rc on rc.id=sr.return_credit_id where rc.source_id=fs.id);
 if s.account_id is not null then select pa.side into strict side from public.party_accounts pa where pa.id=s.account_id;if side<>'receivable' then raise exception 'INVALID_RETURN_CREDIT';end if;perform private.lock_accounts((select pa.party_id from public.party_accounts pa where pa.id=s.account_id));end if;
 perform 1 from public.financial_sources where id=p_source for update;if amount>private.source_available(p_source) then raise exception 'REFUND_EXCEEDS_AVAILABLE';end if;
 if length(trim(coalesce(p_reason,'')))=0 then raise exception 'REASON_REQUIRED';end if;
 n:=private.next_document_number('REF');insert into public.refunds(id,source_id,number,amount,method_id,reason,created_by) values(rid,p_source,n,amount,p_method,trim(p_reason),auth.uid());
 if s.account_id is not null then perform private.ledger(s.account_id,'refund',rid,n,amount,true,'Refund: '||trim(p_reason));end if;
 perform private.cash_move(p_method,'refund',rid,-amount,n);perform private.financial_audit('sale_return.refunded',rid);
 r:=jsonb_build_object('id',rid,'number',n,'available',private.source_available(p_source)::text);perform private.idempotency_finish(p_idempotency_key,r);return r;
end$$;
revoke all on function public.refund_sale_return_credit(uuid,uuid,text,uuid,text) from public,anon,authenticated;grant execute on function public.refund_sale_return_credit(uuid,uuid,text,uuid,text) to authenticated;

create or replace function public.reverse_trade_in(p_idempotency_key uuid,p_data jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r jsonb;t public.trade_in_sales;s public.account_settlements;d public.financial_documents;account uuid;alloc record;src public.financial_sources;item jsonb;
        unit public.phone_units;purchase public.financial_documents;purchase_line uuid;reversal uuid:=gen_random_uuid();recovery_doc uuid;purchase_return jsonb;
        sale_target numeric;excess_target numeric;remaining_sale numeric;remaining_excess numeric;avail numeric;part numeric;amount numeric;received numeric:=0;dt date:=(now() at time zone 'Asia/Karachi')::date;
        payment_count integer;cash boolean;tender numeric;sid uuid;paynum text;reason text;allow_credit boolean;party_account uuid;trade_source record;
begin
 perform private.require_owner();perform private.require_permission('trade_in.reverse');perform private.require_permission('purchases.post');
 r:=private.idempotency_begin(p_idempotency_key,'reverse_trade_in',p_data);if r is not null then return r;end if;
 reason:=trim(coalesce(p_data->>'reason',''));if length(reason)=0 then raise exception 'REASON_REQUIRED';end if;
 select * into strict t from public.trade_in_sales where sale_document_id=(p_data->>'sale_id')::uuid for update;
 if exists(select 1 from public.trade_in_reversals where sale_document_id=t.sale_document_id) then raise exception 'ALREADY_REVERSED';end if;
 perform private.lock_accounts(t.party_id);select * into strict s from public.account_settlements where id=t.settlement_id for update;
 if exists(select 1 from public.settlement_reversals where settlement_id=s.id) then raise exception 'ALREADY_REVERSED';end if;
 select * into strict unit from public.phone_units where id=t.unit_id for update;
 if unit.status not in ('available','quarantined','damaged') then raise exception 'UNIT_ALREADY_SOLD_OR_IN_REPAIR';end if;
 select * into strict purchase from public.financial_documents where id=t.purchase_document_id and kind='used_phone_purchase' for update;
 select id into strict purchase_line from public.purchase_receipt_lines where receipt_id=purchase.id and product_id=unit.product_id and qty=1;
 for alloc in select id from public.payment_allocations where settlement_id=s.id order by id loop
  if private.allocation_effective(alloc.id)>0 then perform private.reverse_trade_in_allocation(alloc.id,s.id,t.sale_document_id,t.purchase_document_id,reason);end if;
 end loop;
 insert into public.settlement_reversals(id,settlement_id,reason,created_by) values(reversal,s.id,reason,auth.uid());
 for account in select id from public.party_accounts where party_id=t.party_id loop perform private.ledger(account,'settlement_reversal',reversal,s.number,s.amount,true,reason);end loop;
 perform private.financial_audit('settlement.reversed',reversal);
 select id into strict party_account from public.party_accounts where party_id=t.party_id and side='receivable';
 sale_target:=least(s.amount,private.document_open(t.sale_document_id));
 excess_target:=greatest(t.agreed_value-sale_target,0);
 if excess_target>0 then recovery_doc:=private.create_charge(t.party_id,'receivable','trade_in_reversal',excess_target,dt,dt);end if;
 remaining_sale:=sale_target;remaining_excess:=excess_target;
 -- Use released sale-return credits first. Previously refunded/allocated amounts are unavailable.
 for trade_source in select fs.id from public.financial_sources fs where fs.account_id=party_account and fs.kind='return_credit' and fs.origin_document_id=t.sale_document_id order by fs.created_at,fs.id loop
  avail:=private.source_available(trade_source.id);
  if remaining_sale>0 and avail>0 then part:=least(remaining_sale,avail);perform private.allocate(t.sale_document_id,part,'advance',trade_source.id);remaining_sale:=remaining_sale-part;avail:=avail-part;end if;
  if remaining_sale=0 and remaining_excess>0 and avail>0 then part:=least(remaining_excess,avail);perform private.allocate(recovery_doc,part,'advance',trade_source.id);remaining_excess:=remaining_excess-part;end if;
 end loop;
 -- Then use other customer advances, including any unused balance from an earlier return credit.
 for trade_source in select ca.source_id from public.customer_advances ca join public.financial_sources fs on fs.id=ca.source_id where fs.account_id=party_account order by fs.created_at,fs.id loop
  avail:=private.source_available(trade_source.source_id);if avail<=0 then continue;end if;
  if remaining_sale>0 then part:=least(remaining_sale,avail);perform private.allocate(t.sale_document_id,part,'advance',trade_source.source_id);remaining_sale:=remaining_sale-part;avail:=avail-part;end if;
  if remaining_sale=0 and remaining_excess>0 and avail>0 then part:=least(remaining_excess,avail);perform private.allocate(recovery_doc,part,'advance',trade_source.source_id);remaining_excess:=remaining_excess-part;end if;
 end loop;
 if jsonb_typeof(coalesce(p_data->'payments','[]'::jsonb))<>'array' or jsonb_array_length(coalesce(p_data->'payments','[]'::jsonb))>10 then raise exception 'INVALID_PAYMENT_SPLIT';end if;
 select coalesce(sum(private.money(x->>'amount')),0) into amount from jsonb_array_elements(coalesce(p_data->'payments','[]'::jsonb)) x;
 if amount>remaining_sale+remaining_excess then raise exception 'OVER_RECOVERY_PAYMENT';end if;
 for item in select value from jsonb_array_elements(coalesce(p_data->'payments','[]'::jsonb)) loop
  part:=private.money(item->>'amount');select affects_cash_drawer into strict cash from public.payment_methods where id=(item->>'method_id')::uuid and is_active;
  tender:=case when nullif(item->>'cash_tendered','') is null then part else private.money(item->>'cash_tendered',true) end;
  if cash then if tender<part then raise exception 'CASH_TENDER_BELOW_PAYMENT';end if;else if tender<>part then raise exception 'NONCASH_TENDER_MISMATCH';end if;end if;
  sid:=gen_random_uuid();paynum:=private.next_document_number('RCP',dt);insert into public.financial_sources(id,account_id,kind,amount,origin_document_id,business_date) values(sid,party_account,'payment',part,t.sale_document_id,dt);
  insert into public.payments(id,number,method_id,context,reference,cash_tendered,change_given,business_date,created_by) values(sid,paynum,(item->>'method_id')::uuid,'collection',left(coalesce(item->>'reference',''),100),tender,tender-part,dt,auth.uid());
  if remaining_sale>0 then part:=least(private.money(item->>'amount'),remaining_sale);perform private.allocate(t.sale_document_id,part,'payment',sid);remaining_sale:=remaining_sale-part;end if;
  if remaining_sale=0 and remaining_excess>0 and private.source_available(sid)>0 then part:=least(private.source_available(sid),remaining_excess);perform private.allocate(recovery_doc,part,'payment',sid);remaining_excess:=remaining_excess-part;end if;
  perform private.cash_move((item->>'method_id')::uuid,'payment',sid,private.money(item->>'amount'),paynum);
  perform private.ledger(party_account,'payment',sid,paynum,private.money(item->>'amount'),false,'Trade-in reversal recovery',dt);received:=received+private.money(item->>'amount');
 end loop;
 if (remaining_sale+remaining_excess)>0 and not coalesce((p_data->>'allow_credit')::boolean,false) then raise exception 'RECOVERY_REQUIRED';end if;
 purchase_return:=public.return_purchase(gen_random_uuid(),purchase.id,jsonb_build_array(jsonb_build_object('line_id',purchase_line,'qty',1,'units',jsonb_build_array(t.unit_id))),reason);
 insert into public.trade_in_reversals(sale_document_id,settlement_reversal_id,recovery_document_id,purchase_return_id,recovered_amount,remaining_credit,reason,created_by)
 values(t.sale_document_id,reversal,recovery_doc,(purchase_return->>'id')::uuid,t.agreed_value-(remaining_sale+remaining_excess),remaining_sale+remaining_excess,reason,auth.uid());
 perform private.financial_audit('trade_in.reversed',t.sale_document_id);
 r:=jsonb_build_object('id',t.sale_document_id,'recovery_document_id',recovery_doc,'purchase_return_id',purchase_return->'id','unit_id',t.unit_id,'agreed_value',t.agreed_value::text,'recovered',(t.agreed_value-(remaining_sale+remaining_excess))::text,'remaining_credit',(remaining_sale+remaining_excess)::text);
 perform private.idempotency_finish(p_idempotency_key,r);return r;
end$$;
revoke all on function public.reverse_trade_in(uuid,jsonb) from public,anon,authenticated;grant execute on function public.reverse_trade_in(uuid,jsonb) to authenticated;

create or replace function public.get_sales_data(p_search text default '')
returns jsonb language plpgsql security definer set search_path='' as $$
declare r jsonb;term text:=left(trim(coalesce(p_search,'')),100);owner_view boolean:=(private.current_staff()).role_id='Owner';
begin perform private.require_permission('sales.read');perform private.require_permission('catalog.read');
 select jsonb_build_object(
  'products',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'sku',p.sku,'barcode',p.barcode,'type',p.type,'retail_price',p.retail_price::text,'wholesale_price',case when owner_view and private.has_permission('catalog.wholesale') then (select price::text from private.product_wholesale where product_id=p.id) end,'average_cost',case when owner_view then (select average_cost::text from private.stock_costs where product_id=p.id) end,'reorder_level',p.reorder_level,'brand',(select name from public.brands where id=p.brand_id),'model',(select name from public.phone_models where id=p.model_id),'stock',case when p.type='phone' then (select count(*) from public.phone_units u where u.product_id=p.id and u.status='available') else coalesce((select qty from public.stock_balances where product_id=p.id and bucket='sellable'),0) end) order by p.name,p.sku) from public.products p where p.is_active and(term='' or p.name ilike '%'||term||'%' or p.sku ilike '%'||term||'%' or p.barcode=term or exists(select 1 from public.phone_models m where m.id=p.model_id and m.name ilike '%'||term||'%'))),'[]'),
  'units',coalesce((select jsonb_agg(jsonb_build_object('id',u.id,'product_id',u.product_id,'product_name',p.name,'sku',p.sku,'asking_price',u.asking_price::text,'condition',u.condition,'storage',u.storage,'pta_status',u.pta_status,'identifiers',coalesce((select jsonb_agg(jsonb_build_object('kind',i.kind,'slot',i.slot,'value',i.value) order by i.kind,i.slot) from public.phone_unit_identifiers i where i.unit_id=u.id),'[]')) order by p.name,u.created_at) from public.phone_units u join public.products p on p.id=u.product_id where u.status='available' and p.is_active and(term='' or p.name ilike '%'||term||'%' or p.sku ilike '%'||term||'%' or exists(select 1 from public.phone_unit_identifiers i where i.unit_id=u.id and i.value ilike '%'||term||'%'))),'[]'),
  'customers',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'mobile',p.mobile,'credit_limit',p.credit_limit::text,'terms',p.payment_terms_days,'balance',private.account_balance(a.id)::text,'advances',coalesce((select jsonb_agg(jsonb_build_object('source_id',fs.id,'available',private.source_available(fs.id)::text,'created_at',fs.created_at) order by fs.created_at) from public.customer_advances ca join public.financial_sources fs on fs.id=ca.source_id where fs.account_id=a.id and private.source_available(fs.id)>0),'[]')) order by p.name) from public.parties p join public.party_roles pr on pr.party_id=p.id and pr.role='customer' join public.party_accounts a on a.party_id=p.id and a.side='receivable' where p.is_active),'[]'),
  'methods',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'name',m.name,'affects_cash_drawer',m.affects_cash_drawer) order by m.name) from public.payment_methods m where m.is_active),'[]'),
  'settings',(select jsonb_build_object('shop_name',shop_name,'address',address,'phone',phone,'receipt_footer',receipt_footer,'return_policy',return_policy,'tax_enabled',tax_enabled,'tax_name',tax_name,'tax_rate',tax_rate::text,'tax_inclusive',tax_inclusive,'round_to_rupee',round_to_rupee) from public.settings where id),
  'discount_limit',(select max_discount_percent::text from private.sales_discount_limits where role_id=(private.current_staff()).role_id),
  'cash_session',case when private.has_permission('cash.manage') then public.get_cash_session() else null end,
  'parked',coalesce((select jsonb_agg(jsonb_build_object('id',d.id,'label',d.label,'payload',d.payload,'created_at',d.created_at,'updated_at',d.updated_at) order by d.updated_at desc) from public.parked_sales d where d.created_by=auth.uid() or private.has_permission('users.manage')),'[]'),
  'sales',coalesce((select jsonb_agg(jsonb_build_object('id',d.id,'number',d.number,'party_id',s.party_id,'customer',(select name from public.parties where id=s.party_id),'mobile',(select mobile from public.parties where id=s.party_id),'business_date',d.business_date,'created_at',d.created_at,'created_by',(select full_name from public.staff where id=s.created_by),'subtotal',s.subtotal::text,'discount',s.discount_amount::text,'tax_amount',s.tax_amount::text,'round_off',s.round_off::text,'total',d.total::text,'paid',private.document_received(d.id)::text,'due',private.document_open(d.id)::text,'trade_in_purchase_id',s.trade_in_purchase_id,
    'trade_in',(select jsonb_build_object('unit_id',ti.unit_id,'model',(select name from public.products where id=(select product_id from public.phone_units where id=ti.unit_id)),'agreed_value',ti.agreed_value::text,'masked_cnic',ti.masked_cnic,'reversed',exists(select 1 from public.trade_in_reversals tr where tr.sale_document_id=ti.sale_document_id)) from public.trade_in_sales ti where ti.sale_document_id=d.id),
    'payments',coalesce((select jsonb_agg(jsonb_build_object('number',p.number,'method',m.name,'amount',a.amount::text,'tendered',p.cash_tendered::text,'change',p.change_given::text,'reference',p.reference) order by p.created_at) from public.payment_allocations a join public.payments p on p.id=a.source_id join public.payment_methods m on m.id=p.method_id where a.document_id=d.id and a.allocation_type='payment' and private.allocation_effective(a.id)>0),'[]'),
    'advances',coalesce((select jsonb_agg(jsonb_build_object('amount',a.amount::text)) from public.payment_allocations a where a.document_id=d.id and a.allocation_type='advance' and private.allocation_effective(a.id)>0),'[]'),
    'settlement',(select coalesce(sum(a.amount),0)::text from public.payment_allocations a join public.account_settlements s2 on s2.id=a.settlement_id where a.document_id=d.id and a.allocation_type='settlement' and private.allocation_effective(a.id)>0 and not exists(select 1 from public.settlement_reversals sr where sr.settlement_id=s2.id)),
    'lines',coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'product_id',l.product_id,'product_name',l.product_name,'sku',l.sku,'product_type',l.product_type,'phone_unit_id',l.phone_unit_id,'qty',l.qty,'returned_qty',coalesce((select sum(rl.qty) from public.sale_return_lines rl where rl.sale_line_id=l.id),0),'unit_price',l.unit_price::text,'discount',l.line_discount::text,'invoice_discount',l.invoice_discount::text,'tax_amount',l.tax_amount::text,'round_off',l.round_off::text,'line_total',l.line_total::text,'cost_amount',case when owner_view then l.cost_amount::text end,'identifiers',coalesce((select jsonb_agg(i.value order by i.kind,i.slot) from public.phone_unit_identifiers i where i.unit_id=l.phone_unit_id),'[]')) order by l.id) from public.sale_lines l where l.sale_id=d.id),'[]')) order by d.created_at desc) from public.sales s join public.financial_documents d on d.id=s.document_id),'[]'),
  'returns',coalesce((select jsonb_agg(jsonb_build_object('id',sr.id,'sale_id',sr.sale_id,'number',sr.number,'total',sr.total::text,'reason',sr.reason,'created_at',sr.created_at,'source_id',rc.source_id,'applied',rc.amount_applied::text,'released',rc.released_amount::text,'available',case when rc.source_id is null then '0' else private.source_available(rc.source_id)::text end,'lines',coalesce((select jsonb_agg(jsonb_build_object('sale_line_id',sl.sale_line_id,'qty',sl.qty,'amount',sl.amount::text,'disposition',sl.disposition)) from public.sale_return_lines sl where sl.return_id=sr.id),'[]')) order by sr.created_at desc) from public.sale_returns sr join public.return_credits rc on rc.id=sr.return_credit_id),'[]')
 ) into r;return r;
end$$;
revoke all on function public.get_sales_data(text) from public,anon,authenticated;grant execute on function public.get_sales_data(text) to authenticated;
