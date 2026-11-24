-- Phase 6D: linked warranty comebacks, no-charge completion, and job-scoped private photos.

create table public.repair_warranty_claims(
 id uuid primary key default gen_random_uuid(),
 source_kind text not null check(source_kind in ('sale','repair')),
 source_document_id uuid not null references public.financial_documents(id),
 source_line_id uuid references public.sale_lines(id),
 original_job_id uuid references public.repair_jobs(id),
 job_id uuid not null unique references public.repair_jobs(id),
 customer_id uuid not null references public.parties(id),
 product_name text not null check(length(trim(product_name)) between 1 and 200),
 warranty_until date not null,
 issue text not null check(length(trim(issue)) between 1 and 1000),
 created_by uuid not null references public.staff(id),
 created_at timestamptz not null default now(),
 check((source_kind='sale' and source_line_id is not null and original_job_id is null) or (source_kind='repair' and source_line_id is null and original_job_id is not null))
);
create index repair_warranty_claims_customer on public.repair_warranty_claims(customer_id,created_at desc);
alter table public.sale_lines add column warranty_days integer not null default 0 check(warranty_days between 0 and 3650);
create or replace function private.snapshot_sale_line_warranty()
returns trigger language plpgsql set search_path='' as $$
begin
 select p.warranty_days into strict new.warranty_days from public.products p where p.id=new.product_id;
 return new;
end$$;
revoke all on function private.snapshot_sale_line_warranty() from public,anon,authenticated;
create trigger sale_lines_snapshot_warranty before insert on public.sale_lines for each row execute function private.snapshot_sale_line_warranty();
create table public.repair_warranty_completions(
 claim_id uuid primary key references public.repair_warranty_claims(id),
 job_id uuid not null unique references public.repair_jobs(id),
 notes text not null default '',
 completed_by uuid not null references public.staff(id),
 created_at timestamptz not null default now()
);
create table private.repair_warranty_costs(
 claim_id uuid primary key references public.repair_warranty_claims(id),
 amount numeric(14,2) not null check(amount>=0),
 created_at timestamptz not null default now()
);
alter table private.repair_warranty_costs enable row level security;
revoke all on private.repair_warranty_costs from public,anon,authenticated;
alter table public.repair_jobs add column warranty_claim_id uuid unique references public.repair_warranty_claims(id);
alter table public.repair_job_events drop constraint repair_job_events_event_type_check;
alter table public.repair_job_events add constraint repair_job_events_event_type_check
 check(event_type in ('received','diagnosis','estimate_created','estimate_changed','approval','status_changed','deposit_received','payment_received','part_issued','part_returned','part_installed','part_loss','invoice_posted','delivered','cancelled','warranty','photo_linked'));
create trigger repair_warranty_claims_immutable before update or delete on public.repair_warranty_claims for each row execute function private.immutable();
create trigger repair_warranty_completions_immutable before update or delete on public.repair_warranty_completions for each row execute function private.immutable();
create trigger repair_warranty_costs_immutable before update or delete on private.repair_warranty_costs for each row execute function private.immutable();
create or replace function private.freeze_warranty_repair_estimate()
returns trigger language plpgsql set search_path='' as $$
begin
 if old.warranty_claim_id is not null and new.estimate is distinct from old.estimate then raise exception 'WARRANTY_REPAIR_NO_CHARGE';end if;
 return new;
end$$;
create trigger repair_jobs_freeze_warranty_estimate before update of estimate on public.repair_jobs for each row execute function private.freeze_warranty_repair_estimate();
revoke all on function private.freeze_warranty_repair_estimate() from public,anon,authenticated;
create or replace function private.reject_repair_warranty_invoice()
returns trigger language plpgsql set search_path='' as $$
begin
 if exists(select 1 from public.repair_jobs j where j.id=new.job_id and j.warranty_claim_id is not null) then raise exception 'WARRANTY_REPAIR_NO_CHARGE';end if;
 return new;
end$$;
create trigger repair_invoices_no_warranty_charge before insert on public.repair_invoices for each row execute function private.reject_repair_warranty_invoice();
revoke all on function private.reject_repair_warranty_invoice() from public,anon,authenticated;

alter table public.repair_warranty_claims enable row level security;
alter table public.repair_warranty_completions enable row level security;
revoke all on public.repair_warranty_claims,public.repair_warranty_completions from public,anon,authenticated;
grant select on public.repair_warranty_claims,public.repair_warranty_completions to authenticated;
create policy repair_warranty_read on public.repair_warranty_claims for select to authenticated using ((select private.can_access_repair_job(job_id,'repair.close')));
create policy repair_warranty_read on public.repair_warranty_completions for select to authenticated using ((select private.can_access_repair_job(job_id,'repair.close')));

create or replace function public.get_repair_part_catalog(p_search text default '')
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 perform private.require_permission('repair.parts');if length(coalesce(p_search,''))>100 then raise exception 'INVALID_QUERY';end if;
 select jsonb_build_object('products',coalesce(jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'sku',p.sku,'retail_price',p.retail_price::text,'available',coalesce(s.qty,0)) order by p.name,p.sku,p.id),'[]'::jsonb))
 into result from public.products p left join public.stock_balances s on s.product_id=p.id and s.bucket='sellable'
 where p.is_active and p.type in ('accessory','repair_part') and (coalesce(p_search,'')='' or p.name ilike '%'||p_search||'%' or p.sku ilike '%'||p_search||'%');
 return result;
end$$;

create or replace function public.get_repair_payment_context()
returns jsonb language plpgsql stable security definer set search_path='' as $$
begin
 perform private.require_permission('repair.close');
 return jsonb_build_object(
  'methods',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name,'affects_cash_drawer',affects_cash_drawer) order by name) from public.payment_methods where is_active),'[]'::jsonb),
  'cash_session',case when private.has_permission('cash.manage') then public.get_cash_session() else null end
 );
end$$;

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
  select 'repair',d.id,null::uuid,j.id,j.party_id,p.name,p.mobile,j.device_brand,j.device_model,j.device_imei,d.business_date+i.warranty_days,d.number
  from public.repair_invoices i join public.financial_documents d on d.id=i.document_id
  join public.repair_jobs j on j.id=i.job_id join public.parties p on p.id=j.party_id
  where i.warranty_days>0 and d.business_date+i.warranty_days>=today
   and (coalesce(p_search,'')='' or d.number ilike '%'||p_search||'%' or j.number ilike '%'||p_search||'%' or p.name ilike '%'||p_search||'%' or p.mobile ilike '%'||p_search||'%' or j.device_model ilike '%'||p_search||'%')
 )
 select jsonb_build_object('sources',coalesce((select jsonb_agg(jsonb_build_object('source_kind',x.source_kind,'source_document_id',x.source_document_id,'source_line_id',x.source_line_id,'original_job_id',x.original_job_id,'customer_id',x.customer_id,'customer_name',x.customer_name,'customer_mobile',x.customer_mobile,'item_name',x.item_name,'device_brand',x.device_brand,'device_model',x.device_model,'device_imei',x.device_imei,'warranty_until',x.warranty_until,'document_number',x.document_number) order by x.warranty_until,x.document_number,x.item_name) from (select * from sources order by warranty_until desc,document_number,item_name limit 200) x),'[]'::jsonb)) into result;
 return result;
end$$;

create or replace function public.get_repair_warranty_board(p_search text default '')
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 perform private.require_permission('repair.warranty');if length(coalesce(p_search,''))>100 then raise exception 'INVALID_QUERY';end if;
 select jsonb_build_object('claims',coalesce(jsonb_agg(jsonb_build_object('claim_id',c.id,'job_id',j.id,'job_number',j.number,'source_number',d.number,'source_kind',c.source_kind,'customer_name',p.name,'customer_mobile',p.mobile,'product_name',c.product_name,'issue',c.issue,'warranty_until',c.warranty_until,'status',j.status,'created_at',c.created_at,'completed',exists(select 1 from public.repair_warranty_completions x where x.claim_id=c.id)) order by c.created_at desc,c.id),'[]'::jsonb)) into result
 from (select * from public.repair_warranty_claims order by created_at desc,id limit 200) c join public.repair_jobs j on j.id=c.job_id join public.financial_documents d on d.id=c.source_document_id join public.parties p on p.id=c.customer_id
 where coalesce(p_search,'')='' or j.number ilike '%'||p_search||'%' or d.number ilike '%'||p_search||'%' or p.name ilike '%'||p_search||'%' or p.mobile ilike '%'||p_search||'%' or c.product_name ilike '%'||p_search||'%';
 return result;
end$$;

create or replace function public.create_repair_warranty_claim(p_idempotency_key uuid,p_source_kind text,p_source_document uuid,p_source_line uuid,p_original_job uuid,p_device_brand text,p_device_model text,p_device_imei text,p_issue text,p_technician uuid,p_promised_date date,p_customer_consent boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;intake jsonb;customer uuid;item_name text;brand text;model text;imei text;until_date date;today date:=(now() at time zone 'Asia/Karachi')::date;claim uuid:=gen_random_uuid();job uuid;
begin
 perform private.require_permission('repair.warranty');perform private.require_permission('repair.intake');
 result:=private.idempotency_begin(p_idempotency_key,'create_repair_warranty_claim',jsonb_build_object('source_kind',p_source_kind,'source_document',p_source_document,'source_line',p_source_line,'original_job',p_original_job,'brand',p_device_brand,'model',p_device_model,'imei',p_device_imei,'issue',p_issue,'technician',p_technician,'promised',p_promised_date,'consent',p_customer_consent));if result is not null then return result;end if;
 if p_source_kind='sale' then
  select s.party_id,l.product_name,coalesce(b.name,''),coalesce(pm.name,l.product_name),
   (select i.value from public.phone_unit_identifiers i where i.unit_id=l.phone_unit_id and i.kind in ('imei1','imei2') order by i.slot limit 1),
    d.business_date+l.warranty_days
  into strict customer,item_name,brand,model,imei,until_date
  from public.financial_documents d join public.sales s on s.document_id=d.id join public.sale_lines l on l.sale_id=d.id
  join public.products pr on pr.id=l.product_id left join public.brands b on b.id=pr.brand_id left join public.phone_models pm on pm.id=pr.model_id
  where d.id=p_source_document and l.id=p_source_line and l.product_type='phone' and l.warranty_days>0 and s.party_id is not null
   and d.business_date+l.warranty_days>=today and coalesce((select sum(r.qty) from public.sale_return_lines r where r.sale_line_id=l.id),0)<l.qty;
  if p_original_job is not null then raise exception 'INVALID_WARRANTY_SOURCE';end if;
 elsif p_source_kind='repair' then
  select j.party_id,j.device_brand||' '||j.device_model,j.device_brand,j.device_model,j.device_imei,d.business_date+i.warranty_days
  into strict customer,item_name,brand,model,imei,until_date
  from public.repair_invoices i join public.financial_documents d on d.id=i.document_id join public.repair_jobs j on j.id=i.job_id
  where i.document_id=p_source_document and i.job_id=p_original_job and i.warranty_days>0 and d.business_date+i.warranty_days>=today;
  if p_source_line is not null then raise exception 'INVALID_WARRANTY_SOURCE';end if;
 else raise exception 'INVALID_WARRANTY_SOURCE';end if;
 if p_customer_consent is not true or length(trim(coalesce(p_issue,''))) not between 1 and 1000 or length(trim(coalesce(p_device_brand,''))) not between 1 and 80 or length(trim(coalesce(p_device_model,''))) not between 1 and 100 or nullif(trim(p_device_imei),'') is not null and trim(p_device_imei) !~ '^[0-9]{15}$' then raise exception 'INVALID_WARRANTY_CLAIM';end if;
brand:=trim(p_device_brand);model:=trim(p_device_model);imei:=coalesce(nullif(trim(p_device_imei),''),imei);
 intake:=public.create_repair_intake(gen_random_uuid(),jsonb_build_object('party_id',customer,'alternate_mobile','','device_brand',brand,'device_model',model,'device_imei',imei,'device_condition','used_good','accessories','[]'::jsonb,'issue_tags',jsonb_build_array('other'),'issue_description',trim(p_issue),'estimate',0,'promised_date',p_promised_date,'assigned_technician_id',p_technician,'customer_consent',true));
 job:=(intake->>'id')::uuid;
 insert into public.repair_warranty_claims(id,source_kind,source_document_id,source_line_id,original_job_id,job_id,customer_id,product_name,warranty_until,issue,created_by)
 values(claim,p_source_kind,p_source_document,p_source_line,p_original_job,job,customer,item_name,until_date,trim(p_issue),auth.uid());
 update public.repair_jobs set warranty_claim_id=claim where id=job;
 insert into public.repair_job_events(job_id,event_type,to_status,details,created_by) values(job,'warranty','received',jsonb_build_object('claim_id',claim,'source_kind',p_source_kind,'source_document',p_source_document,'warranty_until',until_date),auth.uid());
 perform private.financial_audit('repair.warranty_claim_created',claim);
 result:=jsonb_build_object('claim_id',claim,'job_id',job,'job_number',intake->>'number','warranty_until',until_date);perform private.idempotency_finish(p_idempotency_key,result);return result;
end$$;

create or replace function public.issue_repair_part(p_idempotency_key uuid,p_job uuid,p_product uuid,p_qty integer,p_customer_price text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;j public.repair_jobs;p public.products;part_id uuid:=gen_random_uuid();price numeric:=private.money(p_customer_price,true);stock_move_id uuid;wip_move_id uuid;unit_cost numeric;staff_record public.staff;
begin
 perform private.require_permission('repair.parts');result:=private.idempotency_begin(p_idempotency_key,'issue_repair_part',jsonb_build_object('job',p_job,'product',p_product,'qty',p_qty,'price',p_customer_price));if result is not null then return result;end if;
 if not private.can_access_repair_job(p_job,'repair.parts') or p_qty is null or p_qty not between 1 and 1000 then raise exception 'INVALID_REPAIR_PART';end if;
 select * into strict j from public.repair_jobs where id=p_job for update;
 if j.status not in ('in_progress','awaiting_parts') or j.current_estimate_revision<>j.approved_estimate_revision then raise exception 'ESTIMATE_APPROVAL_REQUIRED';end if;
 select * into strict p from public.products where id=p_product and is_active for update;if p.type not in ('repair_part','accessory') then raise exception 'INVALID_REPAIR_PART';end if;
 staff_record:=private.current_staff();
 if j.warranty_claim_id is not null then if price<>0 then raise exception 'WARRANTY_PARTS_FREE';end if;
 elsif staff_record.role_id<>'Owner' and price<>p.retail_price then raise exception 'OWNER_PRICE_REQUIRED';end if;
 stock_move_id:=private.stock_move(p_product,'sellable',-p_qty,null,'repair_part_issue',part_id,'Issued to repair '||j.number,p_job);
 select c.unit_cost into strict unit_cost from private.inventory_costs c where c.movement_id=stock_move_id;
 wip_move_id:=private.repair_wip_move(p_product,p_job,p_qty,unit_cost,'repair_wip_issue',part_id,'Repair part issued to '||j.number);
 insert into public.repair_job_parts(id,job_id,product_id,product_name,sku,issued_qty,customer_unit_price,issue_movement_id,wip_movement_id,issued_by) values(part_id,p_job,p_product,p.name,p.sku,p_qty,price,stock_move_id,wip_move_id,auth.uid());
 insert into public.repair_job_events(job_id,event_type,details,created_by) values(p_job,'part_issued',jsonb_build_object('part_id',part_id,'product',p.name,'qty',p_qty,'customer_unit_price',price::text),auth.uid());
 perform private.financial_audit('repair.part_issued',p_job);result:=jsonb_build_object('id',part_id,'product',p.name,'qty',p_qty,'customer_unit_price',price::text);perform private.idempotency_finish(p_idempotency_key,result);return result;
end$$;

create or replace function public.complete_repair_warranty(p_idempotency_key uuid,p_job uuid,p_notes text default '')
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;j public.repair_jobs;p record;qty integer;unit_cost numeric;total_cost numeric:=0;claim uuid;
begin
 perform private.require_permission('repair.close');perform private.require_permission('repair.warranty');
 result:=private.idempotency_begin(p_idempotency_key,'complete_repair_warranty',jsonb_build_object('job',p_job,'notes',p_notes));if result is not null then return result;end if;
 select * into strict j from public.repair_jobs where id=p_job for update;claim:=j.warranty_claim_id;
 if claim is null or j.status not in ('ready_for_collection','unrepairable') then raise exception 'INVALID_WARRANTY_JOB';end if;
 if exists(select 1 from public.repair_warranty_completions c where c.job_id=p_job) or exists(select 1 from public.repair_invoices i where i.job_id=p_job) then raise exception 'IMMUTABLE_RECORD';end if;
 if exists(select 1 from public.repair_job_parts p where p.job_id=p_job and p.issued_qty<>coalesce((select sum(d.qty) from public.repair_job_part_dispositions d where d.part_id=p.id),0)) then raise exception 'PARTS_NOT_RECONCILED';end if;
 for p in select rp.id,rp.product_id,rp.wip_movement_id,coalesce(sum(d.qty) filter(where d.action='installed'),0)::integer installed from public.repair_job_parts rp left join public.repair_job_part_dispositions d on d.part_id=rp.id where rp.job_id=p_job group by rp.id order by rp.created_at,rp.id loop
  qty:=p.installed;if qty>0 then select c.unit_cost into strict unit_cost from private.inventory_costs c where c.movement_id=p.wip_movement_id;perform private.repair_wip_move(p.product_id,p_job,-qty,unit_cost,'repair_warranty_recognized',claim,'Warranty claim completion');total_cost:=total_cost+round(unit_cost*qty,2);end if;
 end loop;
 if exists(select 1 from public.wip_balances w where w.reference_id=p_job and w.qty<>0) then raise exception 'PARTS_NOT_RECONCILED';end if;
 insert into private.repair_warranty_costs(claim_id,amount) values(claim,round(total_cost,2));
 insert into public.repair_warranty_completions(claim_id,job_id,notes,completed_by) values(claim,p_job,left(coalesce(p_notes,''),1000),auth.uid());
 update public.repair_jobs set status='delivered',updated_at=now() where id=p_job;
 insert into public.repair_job_events(job_id,event_type,from_status,to_status,details,created_by) values(p_job,'warranty',j.status,'delivered',jsonb_build_object('claim_id',claim,'recognized_cost',round(total_cost,2)::text,'no_charge',true,'notes',left(coalesce(p_notes,''),500)),auth.uid());
 perform private.financial_audit('repair.warranty_completed',claim);result:=jsonb_build_object('claim_id',claim,'job_id',p_job,'status','delivered','recognized_cost',round(total_cost,2)::text,'amount_charged','0.00');perform private.idempotency_finish(p_idempotency_key,result);return result;
end$$;

create or replace function public.get_repair_warranty_detail(p_job uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;owner_view boolean:=private.has_permission('repair.costs.read');
begin
 if not private.can_access_repair_job(p_job,'repair.close') then raise exception 'PERMISSION_DENIED';end if;
 select jsonb_build_object('claim',to_jsonb(c),'source_number',d.number,'completed',exists(select 1 from public.repair_warranty_completions x where x.job_id=p_job),'recognized_cost',case when owner_view then (select amount::text from private.repair_warranty_costs w where w.claim_id=c.id) end) into result
 from public.repair_warranty_claims c join public.financial_documents d on d.id=c.source_document_id where c.job_id=p_job;
 return result;
end$$;

create table public.repair_job_photos(
 id uuid primary key default gen_random_uuid(),
 job_id uuid not null references public.repair_jobs(id),
 path text not null unique,
 kind text not null check(kind in ('condition','progress','completion')),
 created_by uuid not null references public.staff(id),
 created_at timestamptz not null default now(),
 check(path ~ '^jobs/[0-9a-f-]{36}/[0-9a-f-]{36}\\.(jpg|jpeg|png|webp)$')
);
create index repair_job_photos_job on public.repair_job_photos(job_id,created_at,id);
alter table public.repair_job_photos enable row level security;
revoke all on public.repair_job_photos from public,anon,authenticated;
grant select on public.repair_job_photos to authenticated;
create policy repair_job_photo_read on public.repair_job_photos for select to authenticated using ((select private.can_access_repair_job(job_id,null)));
create trigger repair_job_photos_immutable before update or delete on public.repair_job_photos for each row execute function private.immutable();

create or replace function public.get_repair_photos(p_job uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;
begin
 if not private.can_access_repair_job(p_job,null) then raise exception 'PERMISSION_DENIED';end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',id,'path',path,'kind',kind,'created_at',created_at,'uploaded_by',created_by) order by created_at,id),'[]'::jsonb) into result from public.repair_job_photos where job_id=p_job;
 return result;
end$$;

create or replace function private.can_manage_repair_photo(p_job uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select private.can_access_repair_job(p_job,null)
$$;
create or replace function private.can_upload_repair_photo(p_path text)
returns boolean language plpgsql stable security definer set search_path='' as $$
declare job_text text;
begin
 if p_path !~ '^jobs/[0-9a-f-]{36}/[0-9a-f-]{36}\.(jpg|jpeg|png|webp)$' then return false;end if;
 job_text:=split_part(p_path,'/',2);
 return private.can_manage_repair_photo(job_text::uuid);
exception when others then return false;
end$$;
revoke all on function private.can_manage_repair_photo(uuid),private.can_upload_repair_photo(text) from public,anon,authenticated;
grant execute on function private.can_upload_repair_photo(text) to authenticated;

create or replace function public.link_repair_photo(p_idempotency_key uuid,p_job uuid,p_path text,p_kind text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;photo uuid:=gen_random_uuid();
begin
 result:=private.idempotency_begin(p_idempotency_key,'link_repair_photo',jsonb_build_object('job',p_job,'path',p_path,'kind',p_kind));if result is not null then return result;end if;
 if not private.can_upload_repair_photo(p_path) or split_part(p_path,'/',2)<>p_job::text or p_kind not in ('condition','progress','completion') then raise exception 'PERMISSION_DENIED';end if;
 if not exists(select 1 from storage.objects o where o.bucket_id='repair-photos' and o.name=p_path) then raise exception 'PHOTO_NOT_FOUND';end if;
 insert into public.repair_job_photos(id,job_id,path,kind,created_by) values(photo,p_job,p_path,p_kind,auth.uid());
 insert into public.repair_job_events(job_id,event_type,details,created_by) values(p_job,'photo_linked',jsonb_build_object('photo_id',photo,'kind',p_kind),auth.uid());
 perform private.financial_audit('repair.photo_linked',photo);result:=jsonb_build_object('id',photo,'path',p_path,'kind',p_kind);perform private.idempotency_finish(p_idempotency_key,result);return result;
end$$;

create or replace function public.can_download_repair_photo(p_path text)
returns boolean language plpgsql stable security definer set search_path='' as $$
declare job uuid;
begin
 select j.id into job from public.repair_job_photos p join public.repair_jobs j on j.id=p.job_id where p.path=p_path;
 return job is not null and private.can_access_repair_job(job,null);
end$$;

alter policy repair_insert on storage.objects to authenticated
 with check(bucket_id='repair-photos' and metadata->>'cacheControl'='max-age=0' and (select private.can_upload_repair_photo(name)));

do $$declare f record;begin
 for f in select p.oid::regprocedure sig from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('get_repair_part_catalog','get_repair_payment_context','get_repair_warranty_sources','get_repair_warranty_board','create_repair_warranty_claim','complete_repair_warranty','get_repair_warranty_detail','get_repair_photos','link_repair_photo','can_download_repair_photo') loop
  execute format('revoke all on function %s from public,anon,authenticated',f.sig);
  execute format('grant execute on function %s to authenticated',f.sig);
 end loop;
end$$;
