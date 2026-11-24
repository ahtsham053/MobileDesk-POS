-- Used phone sellers are kept as private seller details, never as customer or supplier parties.
-- The purchase payable uses one internal account so inventory and any unpaid cost remain auditable.
create or replace function private.used_phone_purchase_party() returns uuid
language sql immutable security definer set search_path='' as $$
 select '00000000-0000-4000-8000-000000000042'::uuid
$$;
revoke all on function private.used_phone_purchase_party() from public,anon,authenticated;

do $$
declare system_party uuid:=private.used_phone_purchase_party();
begin
 if exists(select 1 from public.parties where id=system_party and name<>'Used Phone Purchases') then
  raise exception 'USED_PHONE_SYSTEM_PARTY_ID_IN_USE';
 end if;
 insert into public.parties(id,name) values(system_party,'Used Phone Purchases') on conflict(id) do nothing;
 insert into public.party_accounts(party_id,side) values(system_party,'payable') on conflict(party_id,side) do nothing;
end$$;

create or replace function private.receive_purchase(p_data jsonb,p_kind text) returns uuid
language plpgsql security definer set search_path to '' as $function$
declare doc uuid;item jsonb;u jsonb;pid uuid;lid uuid;oid uuid:=nullif(p_data->>'order_id','')::uuid;ol public.purchase_order_lines;qty integer;uc numeric;lt numeric;total numeric:=0;expected numeric;typ text;sale numeric;party uuid:=(p_data->>'supplier_id')::uuid;dt date:=(now() at time zone 'Asia/Karachi')::date;
begin
 if p_kind not in ('supplier','used_phone') then raise exception 'INVALID_PURCHASE_KIND';end if;
 if jsonb_typeof(p_data->'lines')<>'array' or jsonb_array_length(p_data->'lines') not between 1 and 200 then raise exception 'INVALID_LINES';end if;
 perform private.lock_accounts(party);
 if p_kind='used_phone' then
  if party<>private.used_phone_purchase_party() or oid is not null then raise exception 'INVALID_USED_PHONE_ACCOUNT';end if;
  if not exists(select 1 from public.party_accounts where party_id=party and side='payable') then raise exception 'INVALID_USED_PHONE_ACCOUNT';end if;
 else
  if not exists(select 1 from public.party_roles pr join public.parties p on p.id=pr.party_id where pr.party_id=party and pr.role='supplier' and p.is_active) then raise exception 'INVALID_SUPPLIER';end if;
 end if;
 if oid is not null then perform 1 from public.purchase_orders where id=oid and supplier_id=party and status in ('approved','partially_received') for update;if not found then raise exception 'ORDER_NOT_RECEIVABLE';end if;end if;
 -- Deterministic product locking avoids cross-product receipt/return deadlocks.
 perform 1 from public.products where id in(select (x->>'product_id')::uuid from jsonb_array_elements(p_data->'lines') x) order by id for update;
 for item in select value from jsonb_array_elements(p_data->'lines') loop
  qty:=(item->>'qty')::integer;uc:=private.cost(item->>'unit_cost');
  if p_kind<>'used_phone' then
   select retail_price into sale from public.products where id=(item->>'product_id')::uuid and is_active and type<>'service';
   if found and uc>sale then raise exception 'PURCHASE_COST_EXCEEDS_RETAIL';end if;
  end if;
  if qty is null or qty<=0 then raise exception 'INVALID_QUANTITY';end if;total:=total+round(qty*uc,2);
 end loop;
 expected:=private.money(p_data->>'expected_total');if total<>expected then raise exception 'TOTAL_CHANGED';end if;
 doc:=private.create_charge(party,'payable',case when p_kind='used_phone' then 'used_phone_purchase' else 'purchase_receipt' end,total,dt,coalesce(nullif(p_data->>'due_date','')::date,dt));
 insert into public.purchase_receipts values(doc,party,oid,p_data->>'supplier_invoice',p_kind,coalesce(p_data->>'notes',''));
 for item in select value from jsonb_array_elements(p_data->'lines') loop
  pid:=(item->>'product_id')::uuid;qty:=(item->>'qty')::integer;uc:=private.cost(item->>'unit_cost');lt:=round(qty*uc,2);select type into strict typ from public.products where id=pid and is_active and type<>'service';lid:=gen_random_uuid();
  if oid is not null then select * into strict ol from public.purchase_order_lines where id=(item->>'order_line_id')::uuid and order_id=oid and product_id=pid;
   if qty+coalesce((select sum(l.qty) from public.purchase_receipt_lines l where l.order_line_id=ol.id),0)>ol.qty then raise exception 'ORDER_OVER_RECEIPT';end if;
  elsif nullif(item->>'order_line_id','') is not null then raise exception 'ORDER_LINE_WITHOUT_ORDER';end if;
  insert into public.purchase_receipt_lines values(lid,doc,pid,case when oid is not null then ol.id else null end,qty);insert into private.purchase_receipt_costs values(lid,uc,lt);
  if typ='phone' then if jsonb_typeof(item->'units')<>'array' or jsonb_array_length(item->'units')<>qty then raise exception 'PHONE_COUNT_MISMATCH';end if;for u in select value from jsonb_array_elements(item->'units') loop perform private.phone_receive(pid,u,uc,lid,null,party,doc,dt);end loop;
  else perform private.stock_move(pid,'sellable',qty,uc,'purchase',doc,'Purchase receipt');end if;
 end loop;
 if oid is not null then update public.purchase_orders set status=case when exists(select 1 from public.purchase_order_lines l where l.order_id=oid and l.qty>coalesce((select sum(r.qty) from public.purchase_receipt_lines r where r.order_line_id=l.id),0)) then 'partially_received' else 'closed' end where id=oid;end if;
 return doc;
end$function$;

create or replace function public.buy_used_phone(p_idempotency_key uuid,p_data jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare r jsonb;party uuid:=private.used_phone_purchase_party();doc uuid;uid uuid;identity uuid:=gen_random_uuid();cnic text:=regexp_replace(coalesce(p_data->>'cnic',''),'[^0-9]','','g');payload jsonb;photo text;side text;mobile text;
begin
 perform private.require_permission('used_phone.buy');
 mobile:=regexp_replace(coalesce(p_data->>'mobile',''),'[^0-9]','','g');p_data:=jsonb_set(p_data,'{mobile}',to_jsonb(mobile),true);
 r:=private.idempotency_begin(p_idempotency_key,'buy_used_phone',jsonb_build_object('digest',encode(extensions.digest(p_idempotency_key::text||p_data::text,'sha256'),'hex')));if r is not null then return r;end if;
 if cnic !~ '^[0-9]{13}$' or length(trim(coalesce(p_data->>'seller_name','')))=0 or mobile !~ '^03[0-9]{9}$' or coalesce((p_data->>'ownership_declared')::boolean,false)=false then raise exception 'INVALID_SELLER_OR_OWNERSHIP';end if;
 if jsonb_typeof(p_data->'checklist')<>'object' or not(p_data->'checklist' ?& array['powers_on','display','buttons','camera','charging']) then raise exception 'INSPECTION_REQUIRED';end if;
 perform private.lock_accounts(party);
 if not exists(select 1 from public.parties where id=party and is_active) or not exists(select 1 from public.party_accounts where party_id=party and side='payable') then raise exception 'INVALID_USED_PHONE_ACCOUNT';end if;
 payload:=jsonb_build_object('supplier_id',party,'supplier_invoice','UP-'||p_idempotency_key,'expected_total',p_data->>'price','lines',jsonb_build_array(jsonb_build_object('product_id',p_data->>'product_id','qty',1,'unit_cost',p_data->>'price','units',jsonb_build_array(coalesce(p_data->'unit','{}')||jsonb_build_object('condition','used')))));
 doc:=private.receive_purchase(payload,'used_phone');perform private.purchase_payment(doc,p_data->>'paid',nullif(p_data->>'method_id','')::uuid);select a.unit_id into strict uid from public.phone_unit_acquisitions a join public.purchase_receipt_lines l on l.id=a.purchase_line_id where l.receipt_id=doc;
 insert into public.used_phone_purchases values(doc,uid,'*****-*******-'||right(cnic,1),true,auth.uid());insert into public.used_phone_inspections values(doc,p_data->'checklist');insert into private.seller_identities values(identity,doc,party,trim(p_data->>'seller_name'),mobile,cnic,now());
 foreach side in array array['front','back'] loop photo:=nullif(p_data->>side,'');if photo is not null then perform pg_catalog.pg_advisory_xact_lock(hashtextextended(photo,724664));if exists(select 1 from private.seller_upload_gc where path=photo) or not exists(select 1 from storage.objects where bucket_id='seller-documents' and name=photo and owner_id=auth.uid()::text and name like 'pending/'||auth.uid()::text||'/%') then raise exception 'INVALID_SELLER_PHOTO';end if;insert into private.seller_document_links values(photo,identity,side);end if;end loop;
 perform private.financial_audit('used_phone.purchased',doc);select jsonb_build_object('id',id,'number',number,'total',total::text,'due',private.document_open(id)::text,'unit_id',uid,'masked_cnic','*****-*******-'||right(cnic,1)) into r from public.financial_documents where id=doc;
 perform private.idempotency_finish(p_idempotency_key,r);return r;
end$$;
revoke all on function public.buy_used_phone(uuid,jsonb) from public,anon,authenticated;grant execute on function public.buy_used_phone(uuid,jsonb) to authenticated;

create or replace function public.get_purchases(p_offset integer default 0) returns jsonb
language plpgsql stable security definer set search_path='' as $$declare r jsonb;begin
 perform private.require_owner();perform private.require_permission('purchases.read');
 select jsonb_build_object(
  'suppliers',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'mobile',p.mobile,'payable',private.account_balance(a.id)::text) order by p.name) from public.parties p join public.party_roles pr on pr.party_id=p.id and pr.role='supplier' join public.party_accounts a on a.party_id=p.id and a.side='payable' where p.is_active),'[]'),
  'methods',coalesce((select jsonb_agg(to_jsonb(m)) from public.payment_methods m where is_active),'[]'),
  'orders',coalesce((select jsonb_agg(x) from(select to_jsonb(o)||jsonb_build_object('lines',coalesce((select jsonb_agg(to_jsonb(l)||jsonb_build_object('unit_cost',c.unit_cost::text,'received',coalesce((select sum(qty) from public.purchase_receipt_lines where order_line_id=l.id),0))) from public.purchase_order_lines l join private.purchase_order_costs c on c.line_id=l.id where order_id=o.id),'[]')) x from public.purchase_orders o order by created_at desc,id limit 50 offset greatest(0,least(p_offset,100000))) s),'[]'),
  'receipts',coalesce((select jsonb_agg(x) from(select (case when pr.kind='used_phone' then to_jsonb(pr)-'supplier_id' else to_jsonb(pr) end)||jsonb_build_object('number',d.number,'total',d.total::text,'due',private.document_open(d.id)::text,'business_date',d.business_date,'supplier_name',case when pr.kind='used_phone' then (select i.seller_name from private.seller_identities i where i.receipt_id=pr.id) else (select name from public.parties where id=pr.supplier_id) end,'lines',coalesce((select jsonb_agg(to_jsonb(l)||jsonb_build_object('unit_cost',c.unit_cost::text,'line_total',c.line_total::text,'returned',coalesce((select sum(rl.qty) from public.purchase_return_lines rl where rl.receipt_line_id=l.id and not exists(select 1 from public.purchase_return_reversals rv where rv.return_id=rl.return_id)),0),'units',coalesce((select jsonb_agg(jsonb_build_object('id',u.id,'status',u.status,'acquisition_id',a.id,'identifiers',(select jsonb_agg(i.value) from public.phone_unit_identifiers i where i.unit_id=u.id))) from public.phone_unit_acquisitions a join public.phone_units u on u.id=a.unit_id where a.purchase_line_id=l.id),'[]'))) from public.purchase_receipt_lines l join private.purchase_receipt_costs c on c.line_id=l.id where l.receipt_id=pr.id),'[]')) x from public.purchase_receipts pr join public.financial_documents d on d.id=pr.id order by d.created_at desc,d.id limit 50 offset greatest(0,least(p_offset,100000))) s),'[]'),
  'returns',coalesce((select jsonb_agg(x) from(select to_jsonb(pr)||jsonb_build_object('total',pr.total::text,'reversed',exists(select 1 from public.purchase_return_reversals where return_id=pr.id),'source_id',c.source_id,'available',case when c.source_id is not null then private.source_available(c.source_id)::text else '0' end,'applied',c.amount_applied::text,'released',c.released_amount::text,'lines',(select jsonb_agg(to_jsonb(l)) from public.purchase_return_lines l where return_id=pr.id)) x from public.purchase_returns pr join public.return_credits c on c.id=pr.return_credit_id order by pr.created_at desc,pr.id limit 50 offset greatest(0,least(p_offset,100000))) s),'[]')
 ) into r;return r;
end$$;

create or replace function public.get_used_purchase(p_receipt uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$declare r jsonb;begin
 perform private.require_permission('used_phone.buy');
 select jsonb_build_object('id',d.id,'number',d.number,'date',d.business_date,'total',d.total::text,'paid',private.document_received(d.id)::text,'due',private.document_open(d.id)::text,'seller_name',i.seller_name,'mobile',i.mobile,'masked_cnic',up.masked_cnic,'unit_id',up.unit_id,'product_name',prod.name,'identifiers',(select jsonb_agg(pi.value) from public.phone_unit_identifiers pi where pi.unit_id=up.unit_id)) into strict r
 from public.used_phone_purchases up join public.financial_documents d on d.id=up.receipt_id join public.purchase_receipts pr on pr.id=d.id join private.seller_identities i on i.receipt_id=up.receipt_id join public.phone_units u on u.id=up.unit_id join public.products prod on prod.id=u.product_id
 where up.receipt_id=p_receipt and(up.created_by=auth.uid() or private.has_permission('purchases.read'));
 return r;
end$$;

create or replace function public.get_seller_identity(p_receipt uuid) returns jsonb
language plpgsql security definer set search_path='' as $$declare r jsonb;begin
 perform private.require_owner();perform private.require_permission('seller.read');
 select (to_jsonb(i)-'party_id')||jsonb_build_object('photos',coalesce((select jsonb_agg(jsonb_build_object('path',path,'side',side)) from private.seller_document_links where identity_id=i.id),'[]')) into strict r from private.seller_identities i where receipt_id=p_receipt;
 perform private.financial_audit('seller_identity.viewed',p_receipt);return r;
end$$;

create or replace function public.get_finance_data(p_party uuid default null,p_search text default '',p_offset integer default 0) returns jsonb
language plpgsql security definer set search_path='' as $$declare result jsonb;can_receive boolean:=private.has_permission('ledger.read');can_payable boolean:=private.has_permission('payables.read');begin
 perform private.require_permission('parties.read');if p_party=private.used_phone_purchase_party() then raise exception 'PARTY_NOT_FOUND';end if;if p_offset<0 or length(p_search)>100 then raise exception 'INVALID_QUERY';end if;
 select jsonb_build_object(
  'parties',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'business_name',p.business_name,'mobile',p.mobile,'address',p.address,'notes',p.notes,'credit_limit',p.credit_limit::text,'payment_terms_days',p.payment_terms_days,'roles',(select jsonb_agg(role order by role) from public.party_roles where party_id=p.id),'receivable',case when can_receive then (select private.account_balance(id)::text from public.party_accounts where party_id=p.id and side='receivable') else null end,'payable',case when can_payable then (select private.account_balance(id)::text from public.party_accounts where party_id=p.id and side='payable') else null end)) from(select * from public.parties where id<>private.used_phone_purchase_party() and(name ilike '%'||p_search||'%' or mobile ilike '%'||p_search||'%') order by name,id limit 50 offset p_offset)p),'[]'::jsonb),
  'party_count',(select count(*) from public.parties where id<>private.used_phone_purchase_party() and(name ilike '%'||p_search||'%' or mobile ilike '%'||p_search||'%')),
  'accounts',coalesce((select jsonb_agg(jsonb_build_object('id',id,'side',side,'balance',private.account_balance(id)::text)) from public.party_accounts where party_id=p_party and((side='receivable' and can_receive) or(side='payable' and can_payable))),'[]'::jsonb),
  'documents',coalesce((select jsonb_agg(jsonb_build_object('id',d.id,'number',d.number,'kind',d.kind,'side',a.side,'total',d.total::text,'open',private.document_open(d.id)::text,'due_date',d.due_date)) from public.financial_documents d join public.party_accounts a on a.id=d.account_id where a.party_id=p_party and((a.side='receivable' and can_receive) or(a.side='payable' and can_payable))),'[]'::jsonb),
  'sources',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'side',a.side,'number',coalesce(p.number,'Return credit'),'amount',s.amount::text,'available',private.source_available(s.id)::text,'kind',s.kind,'reversed',exists(select 1 from public.payment_reversals where payment_id=s.id))) from public.financial_sources s join public.party_accounts a on a.id=s.account_id left join public.payments p on p.id=s.id where a.party_id=p_party and((a.side='receivable' and can_receive) or(a.side='payable' and can_payable))),'[]'::jsonb),
  'methods',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name,'is_active',is_active,'affects_cash_drawer',affects_cash_drawer) order by name) from public.payment_methods),'[]'::jsonb),
  'cash_session',case when private.has_permission('cash.manage') then public.get_cash_session() else null end,
  'settlements',case when private.has_permission('finance.settle') then coalesce((select jsonb_agg(jsonb_build_object('id',id,'number',number,'amount',amount::text,'reversed',exists(select 1 from public.settlement_reversals where settlement_id=s.id))) from public.account_settlements s where party_id=p_party),'[]'::jsonb) else '[]'::jsonb end
 ) into result;return result;
end$$;

create or replace function public.get_party_statement(p_party uuid,p_side text,p_from date default null,p_to date default null,p_offset integer default 0)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_account_id uuid;party_row public.parties%rowtype;opening numeric(14,2):=0;period_delta numeric(14,2):=0;total bigint:=0;entries jsonb;is_owner boolean;
begin
 perform private.require_permission('parties.read');if p_party=private.used_phone_purchase_party() then raise exception 'PARTY_NOT_FOUND';end if;
 if p_side not in ('receivable','payable') or p_offset<0 or p_offset>100000 or(p_from is not null and p_to is not null and p_to<p_from) then raise exception 'INVALID_QUERY';end if;
 if p_side='receivable' then perform private.require_permission('ledger.read');else perform private.require_permission('payables.read');end if;
 select a.id into v_account_id from public.party_accounts a where a.party_id=p_party and a.side=p_side;if v_account_id is null then raise exception 'PARTY_NOT_FOUND';end if;
 select p.* into party_row from public.parties p where p.id=p_party;
 is_owner:=exists(select 1 from public.staff s where s.id=auth.uid() and s.is_active and s.role_id='Owner');
 if p_from is not null then select coalesce(sum(case when p_side='receivable' then l.debit-l.credit else l.credit-l.debit end),0) into opening from public.party_ledger_entries l where l.account_id=v_account_id and l.business_date<p_from;end if;
 select count(*),coalesce(sum(case when p_side='receivable' then l.debit-l.credit else l.credit-l.debit end),0) into total,period_delta from public.party_ledger_entries l where l.account_id=v_account_id and(p_from is null or l.business_date>=p_from) and(p_to is null or l.business_date<=p_to);
 with ordered as (
  select l.id,l.document_type,l.document_id,l.reference,l.description,l.debit,l.credit,l.business_date,l.created_at,case when p_side='receivable' then l.debit-l.credit else l.credit-l.debit end as signed_amount,
   opening+sum(case when p_side='receivable' then l.debit-l.credit else l.credit-l.debit end) over(order by l.business_date,l.created_at,l.id rows between unbounded preceding and current row) as running_balance
  from public.party_ledger_entries l where l.account_id=v_account_id and(p_from is null or l.business_date>=p_from) and(p_to is null or l.business_date<=p_to)
 ), page as(select * from ordered order by business_date,created_at,id offset p_offset limit 50)
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'document_type',document_type,'document_id',document_id,'reference',reference,'description',description,'debit',debit::text,'credit',credit::text,'signed_amount',signed_amount::text,'running_balance',running_balance::text,'business_date',business_date,'created_at',created_at,'detail',private.party_entry_detail(document_type,document_id)) order by business_date,created_at,id),'[]'::jsonb) into entries from page;
 return jsonb_build_object('party',jsonb_build_object('id',p_party,'name',party_row.name,'business_name',party_row.business_name,'mobile',party_row.mobile,'address',party_row.address),'side',p_side,'from',p_from,'to',p_to,'opening_balance',opening::text,'closing_balance',(opening+period_delta)::text,'entry_count',total,'offset',p_offset,'page_size',50,'can_correct',is_owner,'entries',entries);
end$$;

revoke all on function public.get_purchases(integer),public.get_used_purchase(uuid),public.get_seller_identity(uuid),public.get_finance_data(uuid,text,integer),public.get_party_statement(uuid,text,date,date,integer) from public,anon;
grant execute on function public.get_purchases(integer),public.get_used_purchase(uuid),public.get_seller_identity(uuid),public.get_finance_data(uuid,text,integer),public.get_party_statement(uuid,text,date,date,integer) to authenticated;
