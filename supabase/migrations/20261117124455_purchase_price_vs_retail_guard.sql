create or replace function private.receive_purchase(p_data jsonb,p_kind text) returns uuid
language plpgsql security definer set search_path to '' as $function$
declare doc uuid;item jsonb;u jsonb;pid uuid;lid uuid;oid uuid:=nullif(p_data->>'order_id','')::uuid;ol public.purchase_order_lines;qty integer;uc numeric;lt numeric;total numeric:=0;expected numeric;typ text;sale numeric;party uuid:=(p_data->>'supplier_id')::uuid;dt date:=(now() at time zone 'Asia/Karachi')::date;
begin
 if jsonb_typeof(p_data->'lines')<>'array' or jsonb_array_length(p_data->'lines') not between 1 and 200 then raise exception 'INVALID_LINES';end if;
 perform private.lock_accounts(party);if not exists(select 1 from public.party_roles pr join public.parties p on p.id=pr.party_id where pr.party_id=party and pr.role='supplier' and p.is_active) then raise exception 'INVALID_SUPPLIER';end if;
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
 for item in select value from jsonb_array_elements(p_data->'lines') loop pid:=(item->>'product_id')::uuid;qty:=(item->>'qty')::integer;uc:=private.cost(item->>'unit_cost');lt:=round(qty*uc,2);select type into strict typ from public.products where id=pid and is_active and type<>'service';lid:=gen_random_uuid();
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

create or replace function private.phone_receive(p_product uuid,p_unit jsonb,p_cost numeric,p_line uuid,p_opening uuid,p_party uuid,p_source uuid,p_date date) returns uuid
language plpgsql security definer set search_path to '' as $function$
declare uid uuid;aid uuid:=gen_random_uuid();existing_ids uuid[];v text;slotno integer:=0;ident text;state text;mid uuid:=gen_random_uuid();retail numeric;ask numeric;
begin
 select retail_price into retail from public.products where id=p_product and type='phone' and is_active for update;if not found then raise exception 'INVALID_PHONE_PRODUCT';end if;
 ask:=coalesce(nullif(p_unit->>'asking_price','')::numeric,retail);if ask<p_cost then raise exception 'PURCHASE_COST_EXCEEDS_RETAIL';end if;
 -- Shared lock serializes identifier registration and cross-slot repurchases.
 perform pg_catalog.pg_advisory_xact_lock(724663);if coalesce(p_unit->>'imei1','')<>'' and p_unit->>'imei1'=p_unit->>'imei2' then raise exception 'DUPLICATE_IMEI';end if;
 if coalesce(p_unit->>'imei1','')='' then perform private.require_owner();if length(trim(coalesce(p_unit->>'exception_reason','')))=0 then raise exception 'IMEI_OR_EXCEPTION_REQUIRED';end if;end if;
 foreach v in array array[p_unit->>'imei1',p_unit->>'imei2'] loop if coalesce(v,'')<>'' and not private.valid_imei(v) then raise exception 'INVALID_IMEI';end if;end loop;
 select array_agg(distinct unit_id) into existing_ids from public.phone_unit_identifiers where (kind='imei' and value in (p_unit->>'imei1',p_unit->>'imei2')) or(kind='serial' and value=p_unit->>'serial');
 if cardinality(existing_ids)>1 then raise exception 'IDENTIFIER_CONFLICT';end if;uid:=existing_ids[1];state:=case when p_opening is null and coalesce(p_unit->>'condition','new')='used' then 'quarantined' else 'available' end;
 if uid is not null then
  if coalesce((p_unit->>'repurchase')::boolean,false) is not true then raise exception 'DUPLICATE_IMEI';end if;
  perform 1 from public.phone_units where id=uid and product_id=p_product and status in ('sold','returned_supplier') for update;if not found then raise exception 'UNIT_NOT_REPURCHASABLE';end if;
  if exists(select 1 from public.phone_unit_identifiers i where i.unit_id=uid and i.kind='imei' and i.value not in (coalesce(p_unit->>'imei1',''),coalesce(p_unit->>'imei2',''))) then raise exception 'IDENTIFIER_CONFLICT';end if;
  update public.phone_units set status=state,condition=coalesce(p_unit->>'condition','used'),asking_price=ask,reserved_for=null,reserved_until=null where id=uid;
 else
  uid:=gen_random_uuid();insert into public.phone_units(id,product_id,condition,color,ram,storage,battery_health,accessories,notes,pta_status,asking_price,status) values(uid,p_product,coalesce(p_unit->>'condition','new'),coalesce(p_unit->>'color',''),coalesce(p_unit->>'ram',''),coalesce(p_unit->>'storage',''),nullif(p_unit->>'battery_health','')::integer,coalesce(p_unit->>'accessories',''),coalesce(p_unit->>'notes',''),coalesce(p_unit->>'pta_status','not_verified'),ask,state);
 end if;
 foreach v in array array[p_unit->>'imei1',p_unit->>'imei2',p_unit->>'serial'] loop slotno:=slotno+1;if coalesce(v,'')<>'' then ident:=case when slotno=3 then 'serial' else 'imei' end;insert into public.phone_unit_identifiers(unit_id,kind,slot,value) values(uid,ident,case when slotno=3 then 1 else slotno end,v) on conflict(kind,value) do nothing;end if;end loop;
 if coalesce(p_unit->>'imei1','')='' then insert into public.phone_unit_identifiers(unit_id,kind,value) values(uid,'internal','MD-U-'||replace(uid::text,'-',''));end if;
 insert into public.phone_unit_acquisitions(id,unit_id,purchase_line_id,opening_line_id,party_id,created_by,business_date) values(aid,uid,p_line,p_opening,p_party,auth.uid(),p_date);insert into private.phone_acquisition_costs values(aid,p_cost);update public.phone_units set current_acquisition_id=aid where id=uid;
 insert into public.inventory_movements(id,product_id,unit_id,acquisition_id,bucket,qty,movement_type,source_id,reason,created_by,business_date) values(mid,p_product,uid,aid,case when state='available' then 'sellable' else state end,1,'acquisition',p_source,coalesce(p_unit->>'exception_reason','Phone acquired'),auth.uid(),p_date);insert into private.inventory_costs values(mid,p_cost);
 insert into public.phone_unit_events(unit_id,acquisition_id,event,source_id,reason,created_by) values(uid,aid,'acquired',p_source,coalesce(p_unit->>'exception_reason',''),auth.uid());return uid;
end$function$;
