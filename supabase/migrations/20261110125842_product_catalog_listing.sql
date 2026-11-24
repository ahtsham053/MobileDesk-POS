create function public.get_product_catalog(
 p_search text default '',
 p_type text default 'all',
 p_brand uuid default null,
 p_model uuid default null,
 p_status text default 'active',
 p_offset integer default 0,
 p_limit integer default 7
) returns jsonb
language plpgsql stable security definer set search_path=''
as $function$
declare result jsonb; term text;
begin
 perform private.require_permission('catalog.read');
 if p_type not in ('all','phone','accessory','repair_part','service') then raise exception 'Invalid product type'; end if;
 if p_status not in ('all','active','low_stock','archived') then raise exception 'Invalid product status'; end if;
 term:=left(coalesce(p_search,''),100);
 with catalog_products as (
  select p.id,p.sku,p.name,p.type,p.brand_id,p.model_id,p.is_active,p.retail_price,p.reorder_level,p.barcode,
   b.name as brand_name,m.name as model_name,
   case when p.type='phone' then (private.archive_blockers(p.id)->>'phones')::integer
        when p.type='service' then null
        else (private.archive_blockers(p.id)->>'quantity')::integer end as qty
  from public.products p
  left join public.brands b on b.id=p.brand_id
  left join public.phone_models m on m.id=p.model_id
 )
 select jsonb_build_object(
  'products',coalesce((select jsonb_agg(jsonb_build_object(
   'id',x.id,'sku',x.sku,'name',x.name,'type',x.type,'brand',x.brand_name,'model',x.model_name,
   'qty',x.qty,'is_active',x.is_active,'retail_price',x.retail_price::text,'reorder_level',x.reorder_level,
   'status',case when not x.is_active then 'Archived' when x.type<>'service' and x.qty<=x.reorder_level then 'Low Stock' else 'Active' end
  ) order by x.name,x.id) from (
   select c.* from catalog_products c
   where (p_type='all' or c.type=p_type)
    and (p_brand is null or c.brand_id=p_brand)
    and (p_model is null or c.model_id=p_model)
    and (p_status='all' or (p_status='active' and c.is_active) or (p_status='archived' and not c.is_active)
     or (p_status='low_stock' and c.is_active and c.type<>'service' and c.qty<=c.reorder_level))
    and (term='' or c.name ilike '%'||term||'%' or c.sku ilike '%'||term||'%' or c.brand_name ilike '%'||term||'%' or c.model_name ilike '%'||term||'%' or c.barcode=term)
   order by c.name,c.id limit greatest(1,least(coalesce(p_limit,7),50)) offset greatest(0,least(coalesce(p_offset,0),1000000))
  ) x),'[]'::jsonb),
  'product_count',(select count(*) from catalog_products c
   where (p_type='all' or c.type=p_type) and (p_brand is null or c.brand_id=p_brand) and (p_model is null or c.model_id=p_model)
    and (p_status='all' or (p_status='active' and c.is_active) or (p_status='archived' and not c.is_active)
     or (p_status='low_stock' and c.is_active and c.type<>'service' and c.qty<=c.reorder_level))
    and (term='' or c.name ilike '%'||term||'%' or c.sku ilike '%'||term||'%' or c.brand_name ilike '%'||term||'%' or c.model_name ilike '%'||term||'%' or c.barcode=term)),
  'product_type_counts',jsonb_build_object(
   'all',(select count(*) from public.products where is_active),
   'phone',(select count(*) from public.products where is_active and type='phone'),
   'accessory',(select count(*) from public.products where is_active and type='accessory'),
   'repair_part',(select count(*) from public.products where is_active and type='repair_part'),
   'service',(select count(*) from public.products where is_active and type='service')),
  'brands',coalesce((select jsonb_agg(jsonb_build_object('id',b.id,'name',b.name) order by b.name) from public.brands b where exists(select 1 from public.products p where p.brand_id=b.id and p.is_active)),'[]'::jsonb),
  'models',coalesce((select jsonb_agg(jsonb_build_object('id',m.id,'name',m.name,'brand_id',m.brand_id) order by m.name) from public.phone_models m where exists(select 1 from public.products p where p.model_id=m.id and p.is_active)),'[]'::jsonb),
  'categories',coalesce((select jsonb_agg(jsonb_build_object('id',c.id,'name',c.name) order by c.name) from public.categories c),'[]'::jsonb)
 ) into result;
 return result;
end
$function$;
revoke all on function public.get_product_catalog(text,text,uuid,uuid,text,integer,integer) from public,anon,authenticated;
grant execute on function public.get_product_catalog(text,text,uuid,uuid,text,integer,integer) to authenticated;
