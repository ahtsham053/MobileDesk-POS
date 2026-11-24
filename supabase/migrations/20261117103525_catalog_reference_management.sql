create or replace function public.delete_catalog_reference(p_idempotency_key uuid,p_kind text,p_id uuid) returns jsonb language plpgsql security definer set search_path='' as $$declare r jsonb;begin
 perform private.require_permission('catalog.manage');
 r:=private.idempotency_begin(p_idempotency_key,'delete_catalog_reference',jsonb_build_object('kind',p_kind,'id',p_id));if r is not null then return r;end if;
 if p_kind='category' then
  if exists(select 1 from public.products where category_id=p_id) then raise exception 'REFERENCE_IN_USE';end if;
  delete from public.categories where id=p_id;
 elsif p_kind='brand' then
  if exists(select 1 from public.products where brand_id=p_id) or exists(select 1 from public.phone_models where brand_id=p_id) then raise exception 'REFERENCE_IN_USE';end if;
  delete from public.brands where id=p_id;
 elsif p_kind='model' then
  if exists(select 1 from public.products where model_id=p_id) or exists(select 1 from public.product_compatibility where model_id=p_id) then raise exception 'REFERENCE_IN_USE';end if;
  delete from public.phone_models where id=p_id;
 else raise exception 'INVALID_CATALOG_KIND';end if;
 if not found then raise exception 'REFERENCE_NOT_FOUND';end if;
 perform private.financial_audit('catalog.'||p_kind||'.deleted',p_id);r:=jsonb_build_object('id',p_id);perform private.idempotency_finish(p_idempotency_key,r);return r;
exception when foreign_key_violation then raise exception 'REFERENCE_IN_USE';
end$$;
revoke all on function public.delete_catalog_reference(uuid,text,uuid) from public,anon,authenticated;
grant execute on function public.delete_catalog_reference(uuid,text,uuid) to authenticated;
