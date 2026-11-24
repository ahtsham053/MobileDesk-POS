create or replace function private.phone_receive(p_product uuid,p_unit jsonb,p_cost numeric,p_line uuid,p_opening uuid,p_party uuid,p_source uuid,p_date date) returns uuid language plpgsql security definer set search_path='' as $$declare uid uuid;aid uuid:=gen_random_uuid();existing_ids uuid[];v text;slotno integer:=0;ident text;state text;mid uuid:=gen_random_uuid();begin
 perform 1 from public.products where id=p_product and type='phone' and is_active for update;if not found then raise exception 'INVALID_PHONE_PRODUCT';end if;
 -- Shared lock serializes identifier registration and cross-slot repurchases.
 perform pg_catalog.pg_advisory_xact_lock(724663);if coalesce(p_unit->>'imei1','')<>'' and p_unit->>'imei1'=p_unit->>'imei2' then raise exception 'DUPLICATE_IMEI';end if;
 if coalesce(p_unit->>'imei1','')='' then
  perform private.require_owner();if length(trim(coalesce(p_unit->>'exception_reason','')))=0 then raise exception 'IMEI_OR_EXCEPTION_REQUIRED';end if;
 end if;
 foreach v in array array[p_unit->>'imei1',p_unit->>'imei2'] loop if coalesce(v,'')<>'' and not private.valid_imei(v) then raise exception 'INVALID_IMEI';end if;end loop;
 select array_agg(distinct unit_id) into existing_ids from public.phone_unit_identifiers where (kind='imei' and value in (p_unit->>'imei1',p_unit->>'imei2')) or(kind='serial' and value=p_unit->>'serial');
 if cardinality(existing_ids)>1 then raise exception 'IDENTIFIER_CONFLICT';end if;uid:=existing_ids[1];state:=case when p_opening is null and coalesce(p_unit->>'condition','new')='used' then 'quarantined' else 'available' end;
 if uid is not null then
  if coalesce((p_unit->>'repurchase')::boolean,false) is not true then raise exception 'DUPLICATE_IMEI';end if;
  perform 1 from public.phone_units where id=uid and product_id=p_product and status in ('sold','returned_supplier') for update;if not found then raise exception 'UNIT_NOT_REPURCHASABLE';end if;
  if exists(select 1 from public.phone_unit_identifiers i where i.unit_id=uid and i.kind='imei' and i.value not in (coalesce(p_unit->>'imei1',''),coalesce(p_unit->>'imei2',''))) then raise exception 'IDENTIFIER_CONFLICT';end if;
  update public.phone_units set status=state,condition=coalesce(p_unit->>'condition','used'),reserved_for=null,reserved_until=null where id=uid;
 else uid:=gen_random_uuid();insert into public.phone_units(id,product_id,condition,color,ram,storage,battery_health,accessories,notes,pta_status,asking_price,status) values(uid,p_product,coalesce(p_unit->>'condition','new'),coalesce(p_unit->>'color',''),coalesce(p_unit->>'ram',''),coalesce(p_unit->>'storage',''),nullif(p_unit->>'battery_health','')::integer,coalesce(p_unit->>'accessories',''),coalesce(p_unit->>'notes',''),coalesce(p_unit->>'pta_status','not_verified'),coalesce(nullif(p_unit->>'asking_price','')::numeric,(select retail_price from public.products where id=p_product)),state);
 end if;
 foreach v in array array[p_unit->>'imei1',p_unit->>'imei2',p_unit->>'serial'] loop slotno:=slotno+1;if coalesce(v,'')<>'' then ident:=case when slotno=3 then 'serial' else 'imei' end;insert into public.phone_unit_identifiers(unit_id,kind,slot,value) values(uid,ident,case when slotno=3 then 1 else slotno end,v) on conflict(kind,value) do nothing;end if;end loop;
 if coalesce(p_unit->>'imei1','')='' then insert into public.phone_unit_identifiers(unit_id,kind,value) values(uid,'internal','MD-U-'||replace(uid::text,'-',''));end if;
 insert into public.phone_unit_acquisitions(id,unit_id,purchase_line_id,opening_line_id,party_id,created_by,business_date) values(aid,uid,p_line,p_opening,p_party,auth.uid(),p_date);insert into private.phone_acquisition_costs values(aid,p_cost);update public.phone_units set current_acquisition_id=aid where id=uid;
 insert into public.inventory_movements(id,product_id,unit_id,acquisition_id,bucket,qty,movement_type,source_id,reason,created_by,business_date) values(mid,p_product,uid,aid,case when state='available' then 'sellable' else state end,1,'acquisition',p_source,coalesce(p_unit->>'exception_reason','Phone acquired'),auth.uid(),p_date);insert into private.inventory_costs values(mid,p_cost);
 insert into public.phone_unit_events(unit_id,acquisition_id,event,source_id,reason,created_by) values(uid,aid,'acquired',p_source,coalesce(p_unit->>'exception_reason',''),auth.uid());return uid;end$$;
