-- Phase 6A: repair intake and a permission-scoped workshop read model.
-- Repair finance and inventory posting are added in later Phase 6 migrations.

insert into public.permissions(key,description) values
 ('repair.intake','Create and view repair intake jobs'),
 ('repair.work','View and update assigned workshop jobs'),
 ('repair.parts','Issue and return parts on repair jobs'),
 ('repair.approve','Record customer repair estimate approval'),
 ('repair.close','Invoice, deliver or cancel repair jobs'),
 ('repair.costs.read','Read repair work-in-progress costs'),
 ('repair.warranty','Manage repair warranty claims')
on conflict(key) do nothing;

insert into public.role_permissions(role_id,permission_key) values
 ('Owner','repair.intake'),('Owner','repair.work'),('Owner','repair.parts'),('Owner','repair.approve'),('Owner','repair.close'),('Owner','repair.costs.read'),('Owner','repair.warranty'),
 ('Cashier','repair.intake'),('Cashier','repair.approve'),('Cashier','repair.close'),('Cashier','repair.warranty'),
 ('Technician','repair.work'),('Technician','repair.parts')
on conflict do nothing;

create table public.repair_jobs(
 id uuid primary key default gen_random_uuid(),
 number text not null unique,
 party_id uuid not null references public.parties(id),
 alternate_mobile text not null default '' check(alternate_mobile='' or alternate_mobile ~ '^03[0-9]{2}-?[0-9]{7}$'),
 device_brand text not null check(length(trim(device_brand)) between 1 and 80),
 device_model text not null check(length(trim(device_model)) between 1 and 100),
 device_imei text check(device_imei is null or device_imei ~ '^[0-9]{15}$'),
 device_condition text not null check(device_condition in ('new','used_good','used_fair','damaged')),
 accessories text[] not null default '{}',
 issue_tags text[] not null check(cardinality(issue_tags) between 1 and 8),
 issue_description text not null check(length(trim(issue_description)) between 1 and 1000),
 estimate numeric(14,2) not null check(estimate>=0),
 promised_date date not null,
 assigned_technician_id uuid not null references public.staff(id),
 customer_consent boolean not null check(customer_consent),
 status text not null default 'received' check(status in ('received','diagnosing','awaiting_approval','awaiting_parts','in_progress','ready_for_collection','delivered','cancelled','unrepairable')),
 created_by uuid not null references public.staff(id),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check(cardinality(accessories)<=10)
);
create index repair_jobs_status_created on public.repair_jobs(status,created_at desc,id);
create index repair_jobs_technician_status on public.repair_jobs(assigned_technician_id,status,created_at desc);
create index repair_jobs_party on public.repair_jobs(party_id,created_at desc);
create index repair_jobs_imei on public.repair_jobs(device_imei) where device_imei is not null;

create table public.repair_job_events(
 id uuid primary key default gen_random_uuid(),
 job_id uuid not null references public.repair_jobs(id),
 event_type text not null check(event_type in ('received','diagnosis','estimate_changed','approval','status_changed','part_issued','part_returned','invoice_posted','delivered','cancelled','warranty')),
 from_status text,
 to_status text,
 details jsonb not null default '{}',
 created_by uuid not null references public.staff(id),
 created_at timestamptz not null default now()
);
create index repair_job_events_timeline on public.repair_job_events(job_id,created_at,id);
create trigger repair_job_events_immutable before update or delete on public.repair_job_events for each row execute function private.immutable();

alter table public.repair_jobs enable row level security;
alter table public.repair_job_events enable row level security;
revoke all on public.repair_jobs,public.repair_job_events from public,anon,authenticated;
grant select on public.repair_jobs,public.repair_job_events to authenticated;
create policy repair_jobs_read on public.repair_jobs for select to authenticated using ((select private.has_permission('repair.intake')) or ((select private.has_permission('repair.work')) and assigned_technician_id=auth.uid()));
create policy repair_job_events_read on public.repair_job_events for select to authenticated using (exists(select 1 from public.repair_jobs j where j.id=job_id and ((select private.has_permission('repair.intake')) or ((select private.has_permission('repair.work')) and j.assigned_technician_id=auth.uid()))));

create or replace function public.get_repair_data(p_search text default '',p_status text default null,p_offset integer default 0)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb; frontdesk boolean:=private.has_permission('repair.intake'); worker boolean:=private.has_permission('repair.work');
begin
 if not(frontdesk or worker) then raise exception 'PERMISSION_DENIED';end if;
 if length(coalesce(p_search,''))>100 or p_offset<0 or p_status is not null and p_status not in ('received','diagnosing','awaiting_approval','awaiting_parts','in_progress','ready_for_collection','delivered','cancelled','unrepairable') then raise exception 'INVALID_QUERY';end if;
 select jsonb_build_object(
  'jobs',coalesce((select jsonb_agg(to_jsonb(x) order by x.created_at desc,x.id) from (
   select j.id,j.number,j.party_id,p.name customer_name,p.mobile customer_mobile,j.alternate_mobile,j.device_brand,j.device_model,j.device_imei,j.device_condition,j.accessories,j.issue_tags,j.issue_description,j.estimate::text estimate,j.promised_date,j.assigned_technician_id,s.full_name technician_name,j.status,j.created_at
   from public.repair_jobs j join public.parties p on p.id=j.party_id join public.staff s on s.id=j.assigned_technician_id
   where (frontdesk or (worker and j.assigned_technician_id=auth.uid()))
    and (p_status is null or j.status=p_status)
    and (coalesce(p_search,'')='' or j.number ilike '%'||left(p_search,100)||'%' or p.name ilike '%'||left(p_search,100)||'%' or p.mobile ilike '%'||left(p_search,100)||'%' or j.device_model ilike '%'||left(p_search,100)||'%' or j.device_imei ilike '%'||left(p_search,100)||'%')
   order by j.created_at desc,j.id limit 50 offset least(p_offset,100000)
  ) x),'[]'::jsonb),
  'counts',coalesce((select jsonb_object_agg(c.status,c.n) from (
   select j.status,count(*) n from public.repair_jobs j where (frontdesk or (worker and j.assigned_technician_id=auth.uid())) group by j.status
  ) c),'{}'::jsonb),
  'customers',case when frontdesk then coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'mobile',p.mobile) order by p.name,p.id) from (select p.id,p.name,p.mobile from public.parties p join public.party_roles pr on pr.party_id=p.id and pr.role='customer' where p.is_active and (coalesce(p_search,'')='' or p.name ilike '%'||left(p_search,100)||'%' or p.mobile ilike '%'||left(p_search,100)||'%') order by p.name,p.id limit 200) p),'[]'::jsonb) else '[]'::jsonb end,
  'technicians',case when frontdesk then coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'name',s.full_name) order by s.full_name,s.id) from public.staff s where s.is_active and s.role_id='Technician'),'[]'::jsonb) else '[]'::jsonb end
 ) into result;
 return result;
end$$;

create or replace function public.create_repair_intake(p_idempotency_key uuid,p_data jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb; request_result jsonb; job_id uuid:=gen_random_uuid(); customer_id uuid; tech_id uuid; job_number text; mobile text; imei text; device_condition_value text; issues text[]; items text[]; promised date; estimated numeric(14,2);
begin
 perform private.require_permission('repair.intake');
 if jsonb_typeof(p_data)<>'object' then raise exception 'INVALID_REPAIR_INTAKE';end if;
 result:=private.idempotency_begin(p_idempotency_key,'create_repair_intake',p_data);if result is not null then return result;end if;
 if nullif(trim(p_data->>'party_id'),'') is not null then
  begin customer_id:=(p_data->>'party_id')::uuid;exception when others then raise exception 'CUSTOMER_NOT_FOUND';end;
  if not exists(select 1 from public.parties p join public.party_roles r on r.party_id=p.id and r.role='customer' where p.id=customer_id and p.is_active) then raise exception 'CUSTOMER_NOT_FOUND';end if;
 else
  mobile:=trim(coalesce(p_data->'customer'->>'mobile',''));
  if length(trim(coalesce(p_data->'customer'->>'name',''))) not between 1 and 100 or mobile !~ '^03[0-9]{2}-?[0-9]{7}$' then raise exception 'INVALID_CUSTOMER';end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('repair-customer:'||regexp_replace(mobile,'[^0-9]','','g'),0));
  if exists(select 1 from public.parties p join public.party_roles r on r.party_id=p.id and r.role='customer' where regexp_replace(p.mobile,'[^0-9]','','g')=regexp_replace(mobile,'[^0-9]','','g') and p.is_active) then raise exception 'CUSTOMER_ALREADY_EXISTS';end if;
  request_result:=public.save_party(gen_random_uuid(),jsonb_build_object('name',trim(p_data->'customer'->>'name'),'mobile',mobile,'roles',jsonb_build_array('customer')));
  customer_id:=(request_result->>'id')::uuid;
 end if;
 begin tech_id:=nullif(p_data->>'assigned_technician_id','')::uuid;exception when others then raise exception 'INVALID_TECHNICIAN';end;
 if tech_id is null or not exists(select 1 from public.staff where id=tech_id and is_active and role_id='Technician') then raise exception 'INVALID_TECHNICIAN';end if;
 if coalesce((p_data->>'customer_consent')::boolean,false) is not true then raise exception 'CUSTOMER_CONSENT_REQUIRED';end if;
 if length(trim(coalesce(p_data->>'device_brand',''))) not between 1 and 80 or length(trim(coalesce(p_data->>'device_model',''))) not between 1 and 100 or length(trim(coalesce(p_data->>'issue_description',''))) not between 1 and 1000 then raise exception 'INVALID_REPAIR_INTAKE';end if;
 imei:=nullif(trim(coalesce(p_data->>'device_imei','')),'');if imei is not null and imei !~ '^[0-9]{15}$' then raise exception 'INVALID_IMEI';end if;
 device_condition_value:=coalesce(p_data->>'device_condition','');if device_condition_value not in ('new','used_good','used_fair','damaged') then raise exception 'INVALID_REPAIR_INTAKE';end if;
 if coalesce(jsonb_typeof(p_data->'issue_tags'),'')<>'array' then raise exception 'INVALID_REPAIR_INTAKE';end if;
 if jsonb_array_length(p_data->'issue_tags') not between 1 and 8 then raise exception 'INVALID_REPAIR_INTAKE';end if;
 select array_agg(distinct value order by value) into issues from jsonb_array_elements_text(p_data->'issue_tags');
 if cardinality(issues)<>jsonb_array_length(p_data->'issue_tags') or exists(select 1 from unnest(issues) x where x not in ('panel','charging_jack','strip','coil','battery','software','other')) then raise exception 'INVALID_REPAIR_INTAKE';end if;
 if coalesce(jsonb_typeof(p_data->'accessories'),'array')<>'array' then raise exception 'INVALID_REPAIR_INTAKE';end if;
 if jsonb_array_length(coalesce(p_data->'accessories','[]'::jsonb))>10 then raise exception 'INVALID_REPAIR_INTAKE';end if;
 select coalesce(array_agg(distinct value order by value),'{}') into items from jsonb_array_elements_text(coalesce(p_data->'accessories','[]'::jsonb));
 if cardinality(items)<>jsonb_array_length(coalesce(p_data->'accessories','[]'::jsonb)) or exists(select 1 from unnest(items) x where x not in ('charger','box','sim_tray','case','other')) then raise exception 'INVALID_REPAIR_INTAKE';end if;
 begin estimated:=private.money(coalesce(p_data->>'estimate','0'),true);promised:=(p_data->>'promised_date')::date;exception when others then raise exception 'INVALID_REPAIR_INTAKE';end;
 if estimated<0 or promised<((now() at time zone 'Asia/Karachi')::date) or promised>((now() at time zone 'Asia/Karachi')::date+365) then raise exception 'INVALID_REPAIR_INTAKE';end if;
 mobile:=trim(coalesce(p_data->>'alternate_mobile',''));if mobile<>'' and mobile !~ '^03[0-9]{2}-?[0-9]{7}$' then raise exception 'INVALID_CUSTOMER';end if;
 job_number:=private.next_document_number('REP');
 insert into public.repair_jobs(id,number,party_id,alternate_mobile,device_brand,device_model,device_imei,device_condition,accessories,issue_tags,issue_description,estimate,promised_date,assigned_technician_id,customer_consent,created_by)
 values(job_id,job_number,customer_id,mobile,trim(p_data->>'device_brand'),trim(p_data->>'device_model'),imei,device_condition_value,items,issues,trim(p_data->>'issue_description'),estimated,promised,tech_id,true,auth.uid());
 insert into public.repair_job_events(job_id,event_type,to_status,details,created_by) values(job_id,'received','received',jsonb_build_object('estimate',estimated::text,'technician_id',tech_id),auth.uid());
 insert into private.audit_events(actor_id,event,target_id,details) values(auth.uid(),'repair.intake_created',job_id::text,jsonb_build_object('number',job_number));
 result:=jsonb_build_object('id',job_id,'number',job_number,'status','received');perform private.idempotency_finish(p_idempotency_key,result);return result;
end$$;

revoke all on function public.get_repair_data(text,text,integer) from public,anon,authenticated;
grant execute on function public.get_repair_data(text,text,integer) to authenticated;
revoke all on function public.create_repair_intake(uuid,jsonb) from public,anon,authenticated;
grant execute on function public.create_repair_intake(uuid,jsonb) to authenticated;

