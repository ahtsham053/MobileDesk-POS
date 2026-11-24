-- Disambiguate the invoice allocation CTE from calculate_sale's PL/pgSQL `base` variable.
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
   select ord,value,(value->>'base')::numeric as line_base from jsonb_array_elements(lines) with ordinality r(value,ord)
  ),calc as(
   select ord,value,line_base,floor(invoice_discount*100*line_base/nullif(sum(line_base) over(),0))::numeric as cents,
          invoice_discount*100*line_base/nullif(sum(line_base) over(),0)-floor(invoice_discount*100*line_base/nullif(sum(line_base) over(),0)) as remainder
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
