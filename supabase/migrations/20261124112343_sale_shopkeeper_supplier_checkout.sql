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
  if p_trade_in_purchase is null then
   if not exists(select 1 from public.parties p join public.party_roles pr on pr.party_id=p.id where p.id=party and p.is_active and pr.role in ('shopkeeper','supplier')) then raise exception 'INVALID_SALE_PARTY';end if;
  else
   if not exists(select 1 from public.parties p join public.party_roles pr on pr.party_id=p.id where p.id=party and p.is_active and pr.role='customer') then raise exception 'INVALID_CUSTOMER';end if;
  end if;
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
  select fd.total into strict trade_amount from public.financial_documents fd where fd.id=p_trade_in_purchase and fd.kind='used_phone_purchase';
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

create or replace function public.get_sale_parties()
returns jsonb language plpgsql security definer set search_path='' as $$
declare r jsonb;
begin
 perform private.require_permission('sales.read');
 select coalesce(jsonb_agg(
  jsonb_build_object(
   'id',p.id,
   'name',coalesce(nullif(p.business_name,''),p.name),
   'mobile',p.mobile,
   'roles',coalesce((select jsonb_agg(pr.role order by pr.role) from public.party_roles pr where pr.party_id=p.id and pr.role in ('shopkeeper','supplier')),'[]'::jsonb),
   'credit_limit',p.credit_limit::text,
   'terms',p.payment_terms_days,
   'balance',private.account_balance(a.id)::text
  ) order by lower(coalesce(nullif(p.business_name,''),p.name)),p.id
 ),'[]'::jsonb)
 into r
 from public.parties p
 join public.party_accounts a on a.party_id=p.id and a.side='receivable'
 where p.is_active
   and exists(select 1 from public.party_roles pr where pr.party_id=p.id and pr.role in ('shopkeeper','supplier'));
 return r;
end$$;
revoke all on function public.get_sale_parties() from public,anon,authenticated;
grant execute on function public.get_sale_parties() to authenticated;