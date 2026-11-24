-- Phase 6B: estimate approval, diagnosis, parts disposition and WIP moves.
alter table public.repair_jobs
 add column current_estimate_revision integer not null default 1 check(current_estimate_revision>0),
 add column approved_estimate_revision integer not null default 1 check(approved_estimate_revision>=0);

alter table public.repair_job_events drop constraint repair_job_events_event_type_check;
alter table public.repair_job_events add constraint repair_job_events_event_type_check check(event_type in ('received','diagnosis','estimate_created','estimate_changed','approval','status_changed','deposit_received','part_issued','part_returned','part_installed','part_loss','invoice_posted','delivered','cancelled','warranty'));

create table public.repair_estimate_revisions(
 job_id uuid not null references public.repair_jobs(id),
 revision integer not null check(revision>0),
 amount numeric(14,2) not null check(amount>=0),
 reason text not null check(length(trim(reason)) between 1 and 500),
 created_by uuid not null references public.staff(id),
 created_at timestamptz not null default now(),
 primary key(job_id,revision)
);
create table public.repair_estimate_approvals(
 id uuid primary key default gen_random_uuid(),
 job_id uuid not null,
 revision integer not null,
 approved_amount numeric(14,2) not null check(approved_amount>=0),
 method text not null check(method in ('intake_consent','in_person','phone','written')),
 recorded_by uuid not null references public.staff(id),
 created_at timestamptz not null default now(),
 unique(job_id,revision),
 foreign key(job_id,revision) references public.repair_estimate_revisions(job_id,revision)
);
create table public.repair_diagnoses(
 id uuid primary key default gen_random_uuid(),
 job_id uuid not null references public.repair_jobs(id),
 notes text not null check(length(trim(notes)) between 1 and 2000),
 created_by uuid not null references public.staff(id),
 created_at timestamptz not null default now()
);
create index repair_diagnoses_job on public.repair_diagnoses(job_id,created_at,id);

create table public.repair_job_parts(
 id uuid primary key default gen_random_uuid(),
 job_id uuid not null references public.repair_jobs(id),
 product_id uuid not null references public.products(id),
 product_name text not null,
 sku text not null,
 issued_qty integer not null check(issued_qty>0),
 customer_unit_price numeric(14,2) not null check(customer_unit_price>=0),
 issue_movement_id uuid not null references public.inventory_movements(id),
 wip_movement_id uuid not null references public.inventory_movements(id),
 issued_by uuid not null references public.staff(id),
 created_at timestamptz not null default now()
);
create index repair_job_parts_job on public.repair_job_parts(job_id,created_at,id);
create table public.repair_job_part_dispositions(
 id uuid primary key default gen_random_uuid(),
 part_id uuid not null references public.repair_job_parts(id),
 action text not null check(action in ('installed','returned','lost')),
 qty integer not null check(qty>0),
 reason text not null check(length(trim(reason)) between 1 and 500),
 wip_movement_id uuid references public.inventory_movements(id),
 stock_movement_id uuid references public.inventory_movements(id),
 created_by uuid not null references public.staff(id),
 created_at timestamptz not null default now(),
 check((action='installed' and wip_movement_id is null and stock_movement_id is null) or (action='returned' and wip_movement_id is not null and stock_movement_id is not null) or (action='lost' and wip_movement_id is not null and stock_movement_id is null))
);
create index repair_part_dispositions_part on public.repair_job_part_dispositions(part_id,created_at,id);
create table private.repair_loss_costs(disposition_id uuid primary key references public.repair_job_part_dispositions(id),amount numeric(14,2) not null check(amount>=0),created_at timestamptz not null default now());
alter table private.repair_loss_costs enable row level security;
revoke all on private.repair_loss_costs from public,anon,authenticated;
create trigger repair_estimate_revisions_immutable before update or delete on public.repair_estimate_revisions for each row execute function private.immutable();
create trigger repair_estimate_approvals_immutable before update or delete on public.repair_estimate_approvals for each row execute function private.immutable();
create trigger repair_diagnoses_immutable before update or delete on public.repair_diagnoses for each row execute function private.immutable();
create trigger repair_job_parts_immutable before update or delete on public.repair_job_parts for each row execute function private.immutable();
create trigger repair_part_dispositions_immutable before update or delete on public.repair_job_part_dispositions for each row execute function private.immutable();
create trigger repair_loss_costs_immutable before update or delete on private.repair_loss_costs for each row execute function private.immutable();

-- The customer already consented to the intake estimate. Preserve that as revision 1.
insert into public.repair_estimate_revisions(job_id,revision,amount,reason,created_by)
 select id,1,estimate,'Initial estimate approved with intake consent',created_by from public.repair_jobs on conflict do nothing;
insert into public.repair_estimate_approvals(job_id,revision,approved_amount,method,recorded_by)
 select j.id,1,j.estimate,'intake_consent',j.created_by from public.repair_jobs j on conflict(job_id,revision) do nothing;

create or replace function private.initialize_repair_estimate()
returns trigger language plpgsql set search_path='' as $$
begin
 insert into public.repair_estimate_revisions(job_id,revision,amount,reason,created_by)
 values(new.id,1,new.estimate,'Initial estimate approved with intake consent',new.created_by);
 insert into public.repair_estimate_approvals(job_id,revision,approved_amount,method,recorded_by)
 values(new.id,1,new.estimate,'intake_consent',new.created_by);
 return new;
end$$;
create trigger repair_jobs_initialize_estimate after insert on public.repair_jobs for each row execute function private.initialize_repair_estimate();

create or replace function private.can_access_repair_job(p_job uuid,p_required_permission text default null)
returns boolean language plpgsql stable security definer set search_path='' as $$
declare staff_record public.staff;
begin
 staff_record:=private.current_staff();
 if staff_record.id is null then return false;end if;
 if p_required_permission is not null and not private.has_permission(p_required_permission) then return false;end if;
 return private.has_permission('repair.intake') or (private.has_permission('repair.work') and exists(select 1 from public.repair_jobs j where j.id=p_job and j.assigned_technician_id=staff_record.id));
end$$;
revoke all on function private.can_access_repair_job(uuid,text) from public,anon,authenticated;
grant execute on function private.can_access_repair_job(uuid,text) to authenticated;

do $$declare t text;begin
 foreach t in array array['repair_estimate_revisions','repair_estimate_approvals','repair_diagnoses','repair_job_parts'] loop
  execute format('alter table public.%I enable row level security',t);
  execute format('revoke all on public.%I from public,anon,authenticated',t);
  execute format('grant select on public.%I to authenticated',t);
  execute format('create policy repair_job_read on public.%I for select to authenticated using ((select private.can_access_repair_job(job_id,null)))',t);
 end loop;
 alter table public.repair_job_part_dispositions enable row level security;
 revoke all on public.repair_job_part_dispositions from public,anon,authenticated;
 grant select on public.repair_job_part_dispositions to authenticated;
 create policy repair_job_read on public.repair_job_part_dispositions for select to authenticated using ((select exists(select 1 from public.repair_job_parts p where p.id=part_id and private.can_access_repair_job(p.job_id,null))));
end$$;

create or replace function private.repair_wip_move(p_product uuid,p_job uuid,p_qty integer,p_unit_cost numeric,p_type text,p_source uuid,p_reason text)
returns uuid language plpgsql security definer set search_path='' as $$
declare movement uuid:=gen_random_uuid(); product_type text;
begin
 if p_qty=0 or p_unit_cost is null or p_unit_cost<0 or p_unit_cost<>round(p_unit_cost,4) or length(trim(coalesce(p_reason,''))) not between 1 and 500 then raise exception 'INVALID_STOCK_MOVE';end if;
 select type into strict product_type from public.products where id=p_product for update;
 if product_type not in ('accessory','repair_part') or not exists(select 1 from public.repair_jobs where id=p_job) then raise exception 'INVALID_STOCK_MOVE';end if;
 insert into public.wip_balances(product_id,reference_id,qty) values(p_product,p_job,0) on conflict do nothing;
 update public.wip_balances set qty=qty+p_qty where product_id=p_product and reference_id=p_job and qty+p_qty>=0;
 if not found then raise exception 'STOCK_UNAVAILABLE';end if;
 insert into public.inventory_movements(id,product_id,bucket,qty,movement_type,source_id,reference_id,reason,created_by)
 values(movement,p_product,'wip',p_qty,p_type,p_source,p_job,p_reason,auth.uid());
 insert into private.inventory_costs(movement_id,unit_cost) values(movement,p_unit_cost);
 return movement;
end$$;
revoke all on function private.repair_wip_move(uuid,uuid,integer,numeric,text,uuid,text) from public,anon,authenticated;

create or replace function public.save_repair_diagnosis(p_idempotency_key uuid,p_job uuid,p_notes text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb; j public.repair_jobs; diagnosis uuid:=gen_random_uuid(); old_status text;
begin
 perform private.require_permission('repair.work');
 result:=private.idempotency_begin(p_idempotency_key,'save_repair_diagnosis',jsonb_build_object('job',p_job,'notes',p_notes));if result is not null then return result;end if;
 if not private.can_access_repair_job(p_job,'repair.work') or length(trim(coalesce(p_notes,''))) not between 1 and 2000 then raise exception 'INVALID_REPAIR_DIAGNOSIS';end if;
 select * into strict j from public.repair_jobs where id=p_job for update;old_status:=j.status;
 if j.status not in ('received','diagnosing','in_progress','awaiting_parts') then raise exception 'INVALID_REPAIR_STATUS';end if;
 insert into public.repair_diagnoses(id,job_id,notes,created_by) values(diagnosis,p_job,trim(p_notes),auth.uid());
 if j.status='received' then update public.repair_jobs set status='diagnosing',updated_at=now() where id=p_job;old_status:='received';end if;
 insert into public.repair_job_events(job_id,event_type,from_status,to_status,details,created_by) values(p_job,'diagnosis',old_status,(select status from public.repair_jobs where id=p_job),jsonb_build_object('diagnosis_id',diagnosis),auth.uid());
 perform private.financial_audit('repair.diagnosis_recorded',p_job);result:=jsonb_build_object('id',diagnosis,'status',(select status from public.repair_jobs where id=p_job));perform private.idempotency_finish(p_idempotency_key,result);return result;
end$$;

create or replace function public.revise_repair_estimate(p_idempotency_key uuid,p_job uuid,p_amount text,p_reason text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;j public.repair_jobs;amount numeric:=private.money(p_amount,true);next_revision integer;
begin
 perform private.require_permission('repair.approve');result:=private.idempotency_begin(p_idempotency_key,'revise_repair_estimate',jsonb_build_object('job',p_job,'amount',p_amount,'reason',p_reason));if result is not null then return result;end if;
 if length(trim(coalesce(p_reason,''))) not between 1 and 500 then raise exception 'REASON_REQUIRED';end if;
 select * into strict j from public.repair_jobs where id=p_job for update;
 if j.status in ('delivered','cancelled') then raise exception 'IMMUTABLE_RECORD';end if;
 if exists(select 1 from public.repair_job_parts p where p.job_id=p_job and p.issued_qty<>coalesce((select sum(d.qty) from public.repair_job_part_dispositions d where d.part_id=p.id),0)) then raise exception 'PARTS_NOT_RECONCILED';end if;
 next_revision:=j.current_estimate_revision+1;
 insert into public.repair_estimate_revisions(job_id,revision,amount,reason,created_by) values(p_job,next_revision,amount,trim(p_reason),auth.uid());
 update public.repair_jobs set estimate=amount,current_estimate_revision=next_revision,status='awaiting_approval',updated_at=now() where id=p_job;
 insert into public.repair_job_events(job_id,event_type,from_status,to_status,details,created_by) values(p_job,'estimate_changed',j.status,'awaiting_approval',jsonb_build_object('revision',next_revision,'amount',amount::text,'reason',trim(p_reason)),auth.uid());
 perform private.financial_audit('repair.estimate_revised',p_job);result:=jsonb_build_object('revision',next_revision,'amount',amount::text);perform private.idempotency_finish(p_idempotency_key,result);return result;
end$$;

create or replace function public.approve_repair_estimate(p_idempotency_key uuid,p_job uuid,p_revision integer,p_method text,p_customer_approved boolean)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;j public.repair_jobs;r public.repair_estimate_revisions;
begin
 perform private.require_permission('repair.approve');result:=private.idempotency_begin(p_idempotency_key,'approve_repair_estimate',jsonb_build_object('job',p_job,'revision',p_revision,'method',p_method,'approved',p_customer_approved));if result is not null then return result;end if;
 if p_customer_approved is not true or p_method not in ('in_person','phone','written') then raise exception 'CUSTOMER_CONSENT_REQUIRED';end if;
 select * into strict j from public.repair_jobs where id=p_job for update;
 if j.status<>'awaiting_approval' or p_revision<>j.current_estimate_revision then raise exception 'ESTIMATE_REVISION_STALE';end if;
 select * into strict r from public.repair_estimate_revisions where job_id=p_job and revision=p_revision;
 insert into public.repair_estimate_approvals(job_id,revision,approved_amount,method,recorded_by) values(p_job,p_revision,r.amount,p_method,auth.uid());
 update public.repair_jobs set approved_estimate_revision=p_revision,status='in_progress',updated_at=now() where id=p_job;
 insert into public.repair_job_events(job_id,event_type,from_status,to_status,details,created_by) values(p_job,'approval','awaiting_approval','in_progress',jsonb_build_object('revision',p_revision,'amount',r.amount::text,'method',p_method),auth.uid());
 perform private.financial_audit('repair.estimate_approved',p_job);result:=jsonb_build_object('job_id',p_job,'revision',p_revision,'status','in_progress');perform private.idempotency_finish(p_idempotency_key,result);return result;
end$$;

create or replace function public.set_repair_job_status(p_idempotency_key uuid,p_job uuid,p_status text,p_note text default '')
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;j public.repair_jobs;done boolean;
begin
 perform private.require_permission('repair.work');result:=private.idempotency_begin(p_idempotency_key,'set_repair_job_status',jsonb_build_object('job',p_job,'status',p_status,'note',p_note));if result is not null then return result;end if;
 if not private.can_access_repair_job(p_job,'repair.work') or p_status not in ('awaiting_parts','in_progress','ready_for_collection','unrepairable') then raise exception 'INVALID_REPAIR_STATUS';end if;
 select * into strict j from public.repair_jobs where id=p_job for update;
 if j.current_estimate_revision<>j.approved_estimate_revision or not exists(select 1 from public.repair_estimate_approvals where job_id=p_job and revision=j.current_estimate_revision) then raise exception 'ESTIMATE_APPROVAL_REQUIRED';end if;
 if p_status='awaiting_parts' and j.status not in ('diagnosing','in_progress','awaiting_parts') then raise exception 'INVALID_REPAIR_STATUS';end if;
 if p_status='in_progress' and (j.status not in ('diagnosing','awaiting_parts','in_progress') or not exists(select 1 from public.repair_diagnoses where job_id=p_job)) then raise exception 'INVALID_REPAIR_STATUS';end if;
 if p_status in ('ready_for_collection','unrepairable') then
  if j.status not in ('diagnosing','in_progress','awaiting_parts') or not exists(select 1 from public.repair_diagnoses where job_id=p_job) then raise exception 'INVALID_REPAIR_STATUS';end if;
  select not exists(select 1 from public.repair_job_parts p where p.job_id=p_job and p.issued_qty<>coalesce((select sum(d.qty) from public.repair_job_part_dispositions d where d.part_id=p.id),0)) into done;
  if not done then raise exception 'PARTS_NOT_RECONCILED';end if;
 end if;
 update public.repair_jobs set status=p_status,updated_at=now() where id=p_job;
 insert into public.repair_job_events(job_id,event_type,from_status,to_status,details,created_by) values(p_job,'status_changed',j.status,p_status,jsonb_build_object('note',left(coalesce(p_note,''),500)),auth.uid());
 perform private.financial_audit('repair.status_changed',p_job);result:=jsonb_build_object('id',p_job,'status',p_status);perform private.idempotency_finish(p_idempotency_key,result);return result;
end$$;

create or replace function public.issue_repair_part(p_idempotency_key uuid,p_job uuid,p_product uuid,p_qty integer,p_customer_price text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;j public.repair_jobs;p public.products;part_id uuid:=gen_random_uuid();price numeric:=private.money(p_customer_price,true);stock_move_id uuid;wip_move_id uuid;unit_cost numeric;staff_record public.staff;
begin
 perform private.require_permission('repair.parts');result:=private.idempotency_begin(p_idempotency_key,'issue_repair_part',jsonb_build_object('job',p_job,'product',p_product,'qty',p_qty,'price',p_customer_price));if result is not null then return result;end if;
 if not private.can_access_repair_job(p_job,'repair.parts') or p_qty is null or p_qty not between 1 and 1000 then raise exception 'INVALID_REPAIR_PART';end if;
 select * into strict j from public.repair_jobs where id=p_job for update;
 if j.status not in ('in_progress','awaiting_parts') or j.current_estimate_revision<>j.approved_estimate_revision then raise exception 'ESTIMATE_APPROVAL_REQUIRED';end if;
 select * into strict p from public.products where id=p_product and is_active for update;
 if p.type not in ('repair_part','accessory') then raise exception 'INVALID_REPAIR_PART';end if;
 staff_record:=private.current_staff();if staff_record.role_id<>'Owner' and price<>p.retail_price then raise exception 'OWNER_PRICE_REQUIRED';end if;
 stock_move_id:=private.stock_move(p_product,'sellable',-p_qty,null,'repair_part_issue',part_id,'Issued to repair '||j.number,p_job);
 select c.unit_cost into strict unit_cost from private.inventory_costs c where c.movement_id=stock_move_id;
 wip_move_id:=private.repair_wip_move(p_product,p_job,p_qty,unit_cost,'repair_wip_issue',part_id,'Repair part issued to '||j.number);
 insert into public.repair_job_parts(id,job_id,product_id,product_name,sku,issued_qty,customer_unit_price,issue_movement_id,wip_movement_id,issued_by)
 values(part_id,p_job,p_product,p.name,p.sku,p_qty,price,stock_move_id,wip_move_id,auth.uid());
 insert into public.repair_job_events(job_id,event_type,details,created_by) values(p_job,'part_issued',jsonb_build_object('part_id',part_id,'product',p.name,'qty',p_qty,'customer_unit_price',price::text),auth.uid());
 perform private.financial_audit('repair.part_issued',p_job);result:=jsonb_build_object('id',part_id,'product',p.name,'qty',p_qty,'customer_unit_price',price::text);perform private.idempotency_finish(p_idempotency_key,result);return result;
end$$;

create or replace function public.record_repair_part_disposition(p_idempotency_key uuid,p_part uuid,p_action text,p_qty integer,p_reason text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;p public.repair_job_parts;j public.repair_jobs;already integer;unit_cost numeric;disposition_id uuid:=gen_random_uuid();wip_move_id uuid;stock_move_id uuid;event_name text;
begin
 perform private.require_permission('repair.parts');result:=private.idempotency_begin(p_idempotency_key,'record_repair_part_disposition',jsonb_build_object('part',p_part,'action',p_action,'qty',p_qty,'reason',p_reason));if result is not null then return result;end if;
 select * into strict p from public.repair_job_parts where id=p_part for update;select * into strict j from public.repair_jobs where id=p.job_id for update;
 if not private.can_access_repair_job(j.id,'repair.parts') or j.status not in ('in_progress','awaiting_parts') or p_action not in ('installed','returned','lost') or p_qty is null or p_qty<1 or length(trim(coalesce(p_reason,''))) not between 1 and 500 then raise exception 'INVALID_REPAIR_PART';end if;
 select coalesce(sum(d.qty),0) into already from public.repair_job_part_dispositions d where d.part_id=p_part;
 if already+p_qty>p.issued_qty then raise exception 'PART_DISPOSITION_OVER_ISSUE';end if;
 if p_action in ('returned','lost') then
  select c.unit_cost into strict unit_cost from private.inventory_costs c where c.movement_id=p.wip_movement_id;
  wip_move_id:=private.repair_wip_move(p.product_id,j.id,-p_qty,unit_cost,case p_action when 'returned' then 'repair_wip_return' else 'repair_wip_loss' end,disposition_id,trim(p_reason));
  if p_action='returned' then stock_move_id:=private.stock_move(p.product_id,'sellable',p_qty,unit_cost,'repair_part_return',disposition_id,trim(p_reason),j.id);end if;
 end if;
 insert into public.repair_job_part_dispositions(id,part_id,action,qty,reason,wip_movement_id,stock_movement_id,created_by) values(disposition_id,p_part,p_action,p_qty,trim(p_reason),wip_move_id,stock_move_id,auth.uid());
 if p_action='lost' then insert into private.repair_loss_costs(disposition_id,amount) values(disposition_id,round(unit_cost*p_qty,2));end if;
 event_name:=case p_action when 'installed' then 'part_installed' when 'returned' then 'part_returned' else 'part_loss' end;
 insert into public.repair_job_events(job_id,event_type,details,created_by) values(j.id,event_name,jsonb_build_object('part_id',p_part,'qty',p_qty,'reason',trim(p_reason)),auth.uid());
 perform private.financial_audit('repair.part_'||p_action,j.id);result:=jsonb_build_object('id',disposition_id,'action',p_action,'qty',p_qty);perform private.idempotency_finish(p_idempotency_key,result);return result;
end$$;

create or replace function public.get_repair_job(p_job uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;owner_view boolean:=private.has_permission('repair.costs.read');
begin
 if not private.can_access_repair_job(p_job,null) then raise exception 'PERMISSION_DENIED';end if;
 select to_jsonb(j)||jsonb_build_object(
  'customer',jsonb_build_object('name',p.name,'mobile',p.mobile),
  'technician',s.full_name,
  'estimate_revisions',coalesce((select jsonb_agg(to_jsonb(r)||jsonb_build_object('approved',exists(select 1 from public.repair_estimate_approvals a where a.job_id=r.job_id and a.revision=r.revision),'approval_method',(select a.method from public.repair_estimate_approvals a where a.job_id=r.job_id and a.revision=r.revision)) order by r.revision) from public.repair_estimate_revisions r where r.job_id=j.id),'[]'::jsonb),
  'diagnoses',coalesce((select jsonb_agg(jsonb_build_object('id',d.id,'notes',d.notes,'created_by',(select full_name from public.staff where id=d.created_by),'created_at',d.created_at) order by d.created_at,d.id) from public.repair_diagnoses d where d.job_id=j.id),'[]'::jsonb),
  'parts',coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'product_id',x.product_id,'product_name',x.product_name,'sku',x.sku,'issued_qty',x.issued_qty,'customer_unit_price',x.customer_unit_price::text,'installed_qty',x.installed_qty,'returned_qty',x.returned_qty,'lost_qty',x.lost_qty) order by x.created_at,x.id) from (select rp.*,rp.created_at,coalesce(sum(d.qty) filter(where d.action='installed'),0)::integer installed_qty,coalesce(sum(d.qty) filter(where d.action='returned'),0)::integer returned_qty,coalesce(sum(d.qty) filter(where d.action='lost'),0)::integer lost_qty from public.repair_job_parts rp left join public.repair_job_part_dispositions d on d.part_id=rp.id where rp.job_id=j.id group by rp.id) x),'[]'::jsonb),
  'events',coalesce((select jsonb_agg(jsonb_build_object('event_type',e.event_type,'from_status',e.from_status,'to_status',e.to_status,'details',e.details,'actor',(select full_name from public.staff where id=e.created_by),'created_at',e.created_at) order by e.created_at,e.id) from public.repair_job_events e where e.job_id=j.id),'[]'::jsonb),
  'owner_costs',case when owner_view then jsonb_build_object('wip_qty',coalesce((select sum(w.qty) from public.wip_balances w where w.reference_id=j.id),0),'wip_value',coalesce((select sum(m.qty*c.unit_cost) from public.inventory_movements m join private.inventory_costs c on c.movement_id=m.id where m.bucket='wip' and m.reference_id=j.id),0)::text,'lost_cost',coalesce((select sum(c.amount) from private.repair_loss_costs c join public.repair_job_part_dispositions d on d.id=c.disposition_id join public.repair_job_parts rp on rp.id=d.part_id where rp.job_id=j.id),0)::text) else null end
 ) into result
 from public.repair_jobs j join public.parties p on p.id=j.party_id join public.staff s on s.id=j.assigned_technician_id where j.id=p_job;
 return result;
end$$;

do $$declare f record;begin
 for f in select p.oid::regprocedure sig from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('save_repair_diagnosis','revise_repair_estimate','approve_repair_estimate','set_repair_job_status','issue_repair_part','record_repair_part_disposition','get_repair_job') loop
  execute format('revoke all on function %s from public,anon,authenticated',f.sig);
  execute format('grant execute on function %s to authenticated',f.sig);
 end loop;
end$$;
