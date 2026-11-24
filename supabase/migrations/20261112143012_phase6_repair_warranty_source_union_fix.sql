-- Keep sale and repair warranty sources aligned in the source selector.
create or replace function public.get_repair_warranty_sources(p_search text default '')
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;today date:=(now() at time zone 'Asia/Karachi')::date;
begin
 perform private.require_permission('repair.warranty');if length(coalesce(p_search,''))>100 then raise exception 'INVALID_QUERY';end if;
 with sources as (
  select 'sale'::text source_kind,d.id source_document_id,l.id source_line_id,null::uuid original_job_id,
   s.party_id customer_id,coalesce(p.name,'') customer_name,coalesce(p.mobile,'') customer_mobile,
   l.product_name item_name,coalesce(b.name,'') device_brand,coalesce(pm.name,l.product_name) device_model,
   (select i.value from public.phone_unit_identifiers i where i.unit_id=l.phone_unit_id and i.kind in ('imei1','imei2') order by i.slot limit 1) device_imei,
   d.business_date+l.warranty_days warranty_until,d.number document_number
  from public.sales s join public.financial_documents d on d.id=s.document_id
  join public.sale_lines l on l.sale_id=d.id join public.products pr on pr.id=l.product_id
  left join public.parties p on p.id=s.party_id left join public.brands b on b.id=pr.brand_id left join public.phone_models pm on pm.id=pr.model_id
  where l.product_type='phone' and l.warranty_days>0 and s.party_id is not null and d.business_date+l.warranty_days>=today
   and coalesce((select sum(r.qty) from public.sale_return_lines r where r.sale_line_id=l.id),0)<l.qty
   and (coalesce(p_search,'')='' or d.number ilike '%'||p_search||'%' or p.name ilike '%'||p_search||'%' or p.mobile ilike '%'||p_search||'%' or l.product_name ilike '%'||p_search||'%')
  union all
  select 'repair',d.id,null::uuid,j.id,j.party_id,p.name,p.mobile,j.device_brand||' '||j.device_model,j.device_brand,j.device_model,j.device_imei,d.business_date+i.warranty_days,d.number
  from public.repair_invoices i join public.financial_documents d on d.id=i.document_id
  join public.repair_jobs j on j.id=i.job_id join public.parties p on p.id=j.party_id
  where i.warranty_days>0 and d.business_date+i.warranty_days>=today
   and (coalesce(p_search,'')='' or d.number ilike '%'||p_search||'%' or j.number ilike '%'||p_search||'%' or p.name ilike '%'||p_search||'%' or p.mobile ilike '%'||p_search||'%' or j.device_model ilike '%'||p_search||'%')
 )
 select jsonb_build_object('sources',coalesce((select jsonb_agg(jsonb_build_object('source_kind',x.source_kind,'source_document_id',x.source_document_id,'source_line_id',x.source_line_id,'original_job_id',x.original_job_id,'customer_id',x.customer_id,'customer_name',x.customer_name,'customer_mobile',x.customer_mobile,'item_name',x.item_name,'device_brand',x.device_brand,'device_model',x.device_model,'device_imei',x.device_imei,'warranty_until',x.warranty_until,'document_number',x.document_number) order by x.warranty_until,x.document_number,x.item_name) from (select * from sources order by warranty_until desc,document_number,item_name limit 200) x),'[]'::jsonb)) into result;
 return result;
end$$;
revoke all on function public.get_repair_warranty_sources(text) from public,anon,authenticated;
grant execute on function public.get_repair_warranty_sources(text) to authenticated;
