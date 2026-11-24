-- Phase 6C: deposits, the shared receivables ledger, final invoices and repair closure.

alter table public.repair_job_events drop constraint repair_job_events_event_type_check;
alter table public.repair_job_events add constraint repair_job_events_event_type_check
 check(event_type in ('received','diagnosis','estimate_created','estimate_changed','approval','status_changed','deposit_received','payment_received','part_issued','part_returned','part_installed','part_loss','invoice_posted','delivered','cancelled','warranty'));

create table public.repair_job_deposits(
 id uuid primary key default gen_random_uuid(),
 job_id uuid not null references public.repair_jobs(id),
 source_id uuid not null unique references public.financial_sources(id),
 amount numeric(14,2) not null check(amount>0),
 created_by uuid not null references public.staff(id),
 created_at timestamptz not null default now()
);
create index repair_job_deposits_job on public.repair_job_deposits(job_id,created_at,id);
create table public.repair_deposit_credit_releases(
 id uuid primary key default gen_random_uuid(),
 job_id uuid not null references public.repair_jobs(id),
 source_id uuid not null unique references public.financial_sources(id),
 reason text not null check(length(trim(reason)) between 1 and 500),
 created_by uuid not null references public.staff(id),
 created_at timestamptz not null default now()
);
create table public.repair_invoices(
 document_id uuid primary key references public.financial_documents(id),
 job_id uuid not null unique references public.repair_jobs(id),
 labor_amount numeric(14,2) not null check(labor_amount>=0),
 parts_amount numeric(14,2) not null check(parts_amount>=0),
 total numeric(14,2) not null check(total>0),
 warranty_days integer not null default 0 check(warranty_days between 0 and 3650),
 created_by uuid not null references public.staff(id),
 created_at timestamptz not null default now(),
 check(total=round(labor_amount+parts_amount,2))
);
create index repair_invoices_job on public.repair_invoices(job_id);
create table public.repair_invoice_lines(
 id uuid primary key default gen_random_uuid(),
 document_id uuid not null references public.repair_invoices(document_id),
 job_id uuid not null references public.repair_jobs(id),
 line_kind text not null check(line_kind in ('labor','part')),
 description text not null check(length(trim(description)) between 1 and 200),
 part_id uuid references public.repair_job_parts(id),
 qty integer not null check(qty>0),
 unit_price numeric(14,2) not null check(unit_price>=0),
 total numeric(14,2) not null check(total=round(qty*unit_price,2) and total>=0),
 created_at timestamptz not null default now(),
 check((line_kind='labor' and part_id is null and qty=1) or (line_kind='part' and part_id is not null))
);
create index repair_invoice_lines_job on public.repair_invoice_lines(job_id,document_id);
create table private.repair_invoice_costs(
 document_id uuid primary key references public.repair_invoices(document_id),
 amount numeric(14,2) not null check(amount>=0),
 created_at timestamptz not null default now()
);
alter table private.repair_invoice_costs enable row level security;
revoke all on private.repair_invoice_costs from public,anon,authenticated;

create trigger repair_job_deposits_immutable before update or delete on public.repair_job_deposits for each row execute function private.immutable();
create trigger repair_deposit_credit_releases_immutable before update or delete on public.repair_deposit_credit_releases for each row execute function private.immutable();
create trigger repair_invoices_immutable before update or delete on public.repair_invoices for each row execute function private.immutable();
create trigger repair_invoice_lines_immutable before update or delete on public.repair_invoice_lines for each row execute function private.immutable();
create trigger repair_invoice_costs_immutable before update or delete on private.repair_invoice_costs for each row execute function private.immutable();

do $$declare t text;begin
 foreach t in array array['repair_job_deposits','repair_deposit_credit_releases','repair_invoices','repair_invoice_lines'] loop
  execute format('alter table public.%I enable row level security',t);
  execute format('revoke all on public.%I from public,anon,authenticated',t);
  execute format('grant select on public.%I to authenticated',t);
 end loop;
 create policy repair_job_read on public.repair_job_deposits for select to authenticated using ((select private.can_access_repair_job(job_id,'repair.close')));
 create policy repair_job_read on public.repair_deposit_credit_releases for select to authenticated using ((select private.can_access_repair_job(job_id,'repair.close')));
 create policy repair_job_read on public.repair_invoices for select to authenticated using ((select private.can_access_repair_job(job_id,'repair.close')));
 create policy repair_job_read on public.repair_invoice_lines for select to authenticated using ((select private.can_access_repair_job(job_id,'repair.close')));
end$$;

-- Keep job deposits reserved for that job until they settle against its invoice or
-- the Owner/Cashier explicitly releases the unused amount as customer credit.
create or replace function private.allocate(p_document uuid,p_amount numeric,p_type text,p_source uuid default null,p_settlement uuid default null)
returns uuid language plpgsql security definer set search_path='' as $$
declare d public.financial_documents;s public.financial_sources;t public.account_settlements;target_side text;used numeric;result uuid:=gen_random_uuid();
begin
 select * into strict d from public.financial_documents where id=p_document;
 if d.account_id is not null then perform private.lock_accounts((select party_id from public.party_accounts where id=d.account_id));end if;
 perform 1 from public.financial_documents where id=p_document for update;
 if p_amount<=0 or p_amount<>round(p_amount,2) or p_amount>private.document_open(p_document) then raise exception 'OVER_ALLOCATION';end if;
 if p_type in ('payment','advance') then
  select * into strict s from public.financial_sources where id=p_source for update;
  if s.account_id is distinct from d.account_id or(p_type='payment' and s.kind<>'payment') or(p_type='advance' and not exists(select 1 from public.customer_advances where source_id=p_source)) then raise exception 'ALLOCATION_SOURCE_MISMATCH';end if;
  if d.account_id is null and (p_type<>'payment' or s.origin_document_id is distinct from d.id) then raise exception 'ANONYMOUS_REQUIRES_FULL_PAYMENT';end if;
  if p_type='advance' and exists(select 1 from public.repair_job_deposits rd where rd.source_id=p_source and not exists(select 1 from public.repair_deposit_credit_releases rr where rr.source_id=rd.source_id) and not exists(select 1 from public.repair_invoices ri where ri.job_id=rd.job_id and ri.document_id=p_document)) then raise exception 'REPAIR_DEPOSIT_RESERVED';end if;
  if p_amount>private.source_available(p_source) then raise exception 'OVER_ALLOCATION';end if;
 elsif p_type='settlement' then
  select * into strict t from public.account_settlements where id=p_settlement for update;select a.side into target_side from public.party_accounts a where a.id=d.account_id;
  if t.party_id<>(select party_id from public.party_accounts where id=d.account_id) or exists(select 1 from public.settlement_reversals where settlement_id=t.id) then raise exception 'ALLOCATION_SOURCE_MISMATCH';end if;
  select coalesce(sum(private.allocation_effective(a.id)),0) into used from public.payment_allocations a join public.financial_documents fd on fd.id=a.document_id join public.party_accounts pa on pa.id=fd.account_id where a.settlement_id=t.id and pa.side=target_side;
  if used+p_amount>t.amount then raise exception 'OVER_ALLOCATION';end if;
 else raise exception 'INVALID_ALLOCATION_TYPE';end if;
 insert into public.payment_allocations(id,document_id,allocation_type,source_id,settlement_id,amount,created_by) values(result,p_document,p_type,p_source,p_settlement,p_amount,auth.uid());return result;
end$$;

create or replace function public.get_finance_data(p_party uuid default null,p_search text default '',p_offset integer default 0)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;can_receive boolean:=private.has_permission('ledger.read');can_payable boolean:=private.has_permission('payables.read');
begin
 perform private.require_permission('parties.read');if p_offset<0 or length(p_search)>100 then raise exception 'INVALID_QUERY';end if;
 select jsonb_build_object(
 'parties',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'business_name',p.business_name,'mobile',p.mobile,'address',p.address,'notes',p.notes,'credit_limit',p.credit_limit::text,'payment_terms_days',p.payment_terms_days,'roles',(select jsonb_agg(role order by role) from public.party_roles where party_id=p.id),'receivable',case when can_receive then (select private.account_balance(id)::text from public.party_accounts where party_id=p.id and side='receivable') else null end,'payable',case when can_payable then (select private.account_balance(id)::text from public.party_accounts where party_id=p.id and side='payable') else null end)) from(select * from public.parties where name ilike '%'||p_search||'%' or mobile ilike '%'||p_search||'%' order by name,id limit 50 offset p_offset)p),'[]'::jsonb),
 'party_count',(select count(*) from public.parties where name ilike '%'||p_search||'%' or mobile ilike '%'||p_search||'%'),
 'accounts',coalesce((select jsonb_agg(jsonb_build_object('id',id,'side',side,'balance',private.account_balance(id)::text)) from public.party_accounts where party_id=p_party and((side='receivable' and can_receive) or(side='payable' and can_payable))),'[]'::jsonb),
 'documents',coalesce((select jsonb_agg(jsonb_build_object('id',d.id,'number',d.number,'kind',d.kind,'side',a.side,'total',d.total::text,'open',private.document_open(d.id)::text,'due_date',d.due_date)) from public.financial_documents d join public.party_accounts a on a.id=d.account_id where a.party_id=p_party and((a.side='receivable' and can_receive) or(a.side='payable' and can_payable))),'[]'::jsonb),
 'sources',coalesce((select jsonb_agg(jsonb_build_object('id',s.id,'side',a.side,'number',coalesce(p.number,'Return credit'),'amount',s.amount::text,'available',case when exists(select 1 from public.repair_job_deposits rd where rd.source_id=s.id and not exists(select 1 from public.repair_deposit_credit_releases rr where rr.source_id=s.id)) then '0' else private.source_available(s.id)::text end,'kind',s.kind,'reversed',exists(select 1 from public.payment_reversals where payment_id=s.id))) from public.financial_sources s join public.party_accounts a on a.id=s.account_id left join public.payments p on p.id=s.id where a.party_id=p_party and((a.side='receivable' and can_receive) or(a.side='payable' and can_payable))),'[]'::jsonb),
 'methods',coalesce((select jsonb_agg(jsonb_build_object('id',id,'name',name,'is_active',is_active,'affects_cash_drawer',affects_cash_drawer) order by name) from public.payment_methods),'[]'::jsonb),
 'cash_session',case when private.has_permission('cash.manage') then public.get_cash_session() else null end,
 'settlements',case when private.has_permission('finance.settle') then coalesce((select jsonb_agg(jsonb_build_object('id',id,'number',number,'amount',amount::text,'reversed',exists(select 1 from public.settlement_reversals where settlement_id=s.id))) from public.account_settlements s where party_id=p_party),'[]'::jsonb) else '[]'::jsonb end
 ) into result;return result;
end$$;

create or replace function public.revise_repair_estimate(p_idempotency_key uuid,p_job uuid,p_amount text,p_reason text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;j public.repair_jobs;amount numeric:=private.money(p_amount,true);next_revision integer;received numeric;
begin
 perform private.require_permission('repair.approve');result:=private.idempotency_begin(p_idempotency_key,'revise_repair_estimate',jsonb_build_object('job',p_job,'amount',p_amount,'reason',p_reason));if result is not null then return result;end if;
 if length(trim(coalesce(p_reason,''))) not between 1 and 500 then raise exception 'REASON_REQUIRED';end if;
 select * into strict j from public.repair_jobs where id=p_job for update;
 if j.status in ('delivered','cancelled') or exists(select 1 from public.repair_invoices i where i.job_id=p_job) then raise exception 'IMMUTABLE_RECORD';end if;
 if exists(select 1 from public.repair_job_parts p where p.job_id=p_job and p.issued_qty<>coalesce((select sum(d.qty) from public.repair_job_part_dispositions d where d.part_id=p.id),0)) then raise exception 'PARTS_NOT_RECONCILED';end if;
 select coalesce(sum(private.source_available(d.source_id)),0) into received from public.repair_job_deposits d where d.job_id=p_job;
 if amount<received then raise exception 'ESTIMATE_BELOW_DEPOSIT';end if;
 next_revision:=j.current_estimate_revision+1;
 insert into public.repair_estimate_revisions(job_id,revision,amount,reason,created_by) values(p_job,next_revision,amount,trim(p_reason),auth.uid());
 update public.repair_jobs set estimate=amount,current_estimate_revision=next_revision,status='awaiting_approval',updated_at=now() where id=p_job;
 insert into public.repair_job_events(job_id,event_type,from_status,to_status,details,created_by) values(p_job,'estimate_changed',j.status,'awaiting_approval',jsonb_build_object('revision',next_revision,'amount',amount::text,'reason',trim(p_reason)),auth.uid());
 perform private.financial_audit('repair.estimate_revised',p_job);result:=jsonb_build_object('revision',next_revision,'amount',amount::text);perform private.idempotency_finish(p_idempotency_key,result);return result;
end$$;

create or replace function public.collect_repair_deposit(p_idempotency_key uuid,p_job uuid,p_amount text,p_method uuid,p_reference text default '',p_notes text default '')
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;payment jsonb;j public.repair_jobs;amount numeric:=private.money(p_amount);received numeric;
begin
 perform private.require_permission('repair.close');perform private.require_permission('payments.post');
 result:=private.idempotency_begin(p_idempotency_key,'collect_repair_deposit',jsonb_build_object('job',p_job,'amount',p_amount,'method',p_method,'reference',p_reference,'notes',p_notes));if result is not null then return result;end if;
 if amount<=0 or not exists(select 1 from public.payment_methods where id=p_method and is_active) then raise exception 'INVALID_AMOUNT';end if;
 select * into strict j from public.repair_jobs where id=p_job for update;
 if j.status in ('delivered','cancelled') or j.approved_estimate_revision<>j.current_estimate_revision then raise exception 'ESTIMATE_APPROVAL_REQUIRED';end if;
 select coalesce(sum(private.source_available(d.source_id)),0) into received from public.repair_job_deposits d where d.job_id=p_job;
 if received+amount>j.estimate then raise exception 'DEPOSIT_EXCEEDS_ESTIMATE';end if;
 payment:=public.post_party_payment(gen_random_uuid(),j.party_id,'receivable',amount::text,p_method,null,p_reference,p_notes,'repair_deposit');
 insert into public.repair_job_deposits(job_id,source_id,amount,created_by) values(p_job,(payment->>'id')::uuid,amount,auth.uid());
 insert into public.repair_job_events(job_id,event_type,details,created_by) values(p_job,'deposit_received',jsonb_build_object('payment_id',payment->>'id','number',payment->>'number','amount',amount::text),auth.uid());
 perform private.financial_audit('repair.deposit_received',p_job);result:=jsonb_build_object('payment',payment,'job_id',p_job);perform private.idempotency_finish(p_idempotency_key,result);return result;
end$$;

create or replace function public.create_repair_invoice(p_idempotency_key uuid,p_job uuid,p_labor_amount text,p_warranty_days integer default 0)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;j public.repair_jobs;labor numeric:=private.money(p_labor_amount,true);parts numeric;total numeric;doc uuid;business_day date:=(now() at time zone 'Asia/Karachi')::date;due_day date;line record;cost numeric:=0;available numeric;apply_amount numeric;deposits_applied numeric:=0;released numeric;
begin
 perform private.require_permission('repair.close');result:=private.idempotency_begin(p_idempotency_key,'create_repair_invoice',jsonb_build_object('job',p_job,'labor',p_labor_amount,'warranty_days',p_warranty_days));if result is not null then return result;end if;
 if labor<0 or p_warranty_days not between 0 and 3650 then raise exception 'INVALID_AMOUNT';end if;
 select * into strict j from public.repair_jobs where id=p_job for update;
 if j.status not in ('ready_for_collection','unrepairable') or j.current_estimate_revision<>j.approved_estimate_revision then raise exception 'ESTIMATE_APPROVAL_REQUIRED';end if;
 if exists(select 1 from public.repair_invoices i where i.job_id=p_job) then raise exception 'REPAIR_INVOICE_EXISTS';end if;
 if exists(select 1 from public.repair_job_parts p where p.job_id=p_job and p.issued_qty<>coalesce((select sum(d.qty) from public.repair_job_part_dispositions d where d.part_id=p.id),0)) then raise exception 'PARTS_NOT_RECONCILED';end if;
 select coalesce(sum(d.qty*p.customer_unit_price),0) into parts from public.repair_job_parts p join public.repair_job_part_dispositions d on d.part_id=p.id and d.action='installed' where p.job_id=p_job;
 total:=round(labor+parts,2);
 if total<=0 or total>j.estimate then raise exception 'INVALID_REPAIR_TOTAL';end if;
 select (now() at time zone 'Asia/Karachi')::date+coalesce(payment_terms_days,0) into due_day from public.parties where id=j.party_id;
 doc:=private.create_charge(j.party_id,'receivable','repair_invoice',total,business_day,due_day);
 insert into public.repair_invoices(document_id,job_id,labor_amount,parts_amount,total,warranty_days,created_by) values(doc,p_job,labor,parts,total,p_warranty_days,auth.uid());
 if labor>0 then insert into public.repair_invoice_lines(document_id,job_id,line_kind,description,qty,unit_price,total) values(doc,p_job,'labor','Repair labor / service',1,labor,labor);end if;
 for line in select p.id,p.product_id,p.product_name,p.customer_unit_price,coalesce(sum(d.qty),0)::integer qty from public.repair_job_parts p join public.repair_job_part_dispositions d on d.part_id=p.id and d.action='installed' where p.job_id=p_job group by p.id order by p.created_at,p.id loop
  if line.qty>0 then
   insert into public.repair_invoice_lines(document_id,job_id,line_kind,description,part_id,qty,unit_price,total) values(doc,p_job,'part',line.product_name,line.id,line.qty,line.customer_unit_price,round(line.qty*line.customer_unit_price,2));
   select c.unit_cost into strict available from private.inventory_costs c join public.repair_job_parts p on p.wip_movement_id=c.movement_id where p.id=line.id;
   perform private.repair_wip_move(line.product_id,p_job,-line.qty,available,'repair_wip_recognized',doc,'Repair invoice '||(select number from public.financial_documents where id=doc));
   cost:=cost+round(available*line.qty,2);
  end if;
 end loop;
 insert into private.repair_invoice_costs(document_id,amount) values(doc,round(cost,2));
 for line in select d.source_id,d.created_at,d.id from public.repair_job_deposits d where d.job_id=p_job order by d.created_at,d.id loop
  available:=private.source_available(line.source_id);apply_amount:=least(available,private.document_open(doc));
  if apply_amount>0 then perform private.allocate(doc,apply_amount,'advance',line.source_id);deposits_applied:=deposits_applied+apply_amount;end if;
  released:=private.source_available(line.source_id);
  if released>0 then insert into public.repair_deposit_credit_releases(job_id,source_id,reason,created_by) values(p_job,line.source_id,'Unused repair deposit released as customer credit after invoice posting',auth.uid()) on conflict(source_id) do nothing;end if;
 end loop;
 insert into public.repair_job_events(job_id,event_type,details,created_by) values(p_job,'invoice_posted',jsonb_build_object('document_id',doc,'number',(select number from public.financial_documents where id=doc),'total',total::text,'parts_cost',round(cost,2)::text,'deposits_applied',deposits_applied::text),auth.uid());
 perform private.financial_audit('repair.invoice_posted',doc);
 result:=jsonb_build_object('document_id',doc,'number',(select number from public.financial_documents where id=doc),'total',total::text,'amount_due',private.document_open(doc)::text,'deposits_applied',deposits_applied::text);perform private.idempotency_finish(p_idempotency_key,result);return result;
end$$;

create or replace function public.collect_repair_payment(p_idempotency_key uuid,p_job uuid,p_amount text,p_method uuid,p_reference text default '',p_notes text default '')
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;payment jsonb;doc uuid;party uuid;amount numeric:=private.money(p_amount);
begin
 perform private.require_permission('repair.close');perform private.require_permission('payments.post');
 result:=private.idempotency_begin(p_idempotency_key,'collect_repair_payment',jsonb_build_object('job',p_job,'amount',p_amount,'method',p_method,'reference',p_reference,'notes',p_notes));if result is not null then return result;end if;
 select i.document_id,j.party_id into strict doc,party from public.repair_invoices i join public.repair_jobs j on j.id=i.job_id where i.job_id=p_job for update of i,j;
 if amount<=0 or amount>private.document_open(doc) then raise exception 'OVER_ALLOCATION';end if;
 payment:=public.post_party_payment(gen_random_uuid(),party,'receivable',amount::text,p_method,jsonb_build_array(jsonb_build_object('document_id',doc,'amount',amount::text)),p_reference,p_notes,'repair_payment');
 insert into public.repair_job_events(job_id,event_type,details,created_by) values(p_job,'payment_received',jsonb_build_object('payment_id',payment->>'id','number',payment->>'number','amount',amount::text,'document_id',doc),auth.uid());
 perform private.financial_audit('repair.payment_received',payment->>'id');result:=jsonb_build_object('payment',payment,'amount_due',private.document_open(doc)::text);perform private.idempotency_finish(p_idempotency_key,result);return result;
end$$;

create or replace function public.deliver_repair_job(p_idempotency_key uuid,p_job uuid,p_delivery_note text default '')
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;j public.repair_jobs;doc uuid;
begin
 perform private.require_permission('repair.close');result:=private.idempotency_begin(p_idempotency_key,'deliver_repair_job',jsonb_build_object('job',p_job,'note',p_delivery_note));if result is not null then return result;end if;
 select * into strict j from public.repair_jobs where id=p_job for update;
 if j.status not in ('ready_for_collection','unrepairable') then raise exception 'INVALID_REPAIR_STATUS';end if;
 select document_id into strict doc from public.repair_invoices where job_id=p_job;
 if private.document_open(doc)>0 then raise exception 'REPAIR_BALANCE_DUE';end if;
 update public.repair_jobs set status='delivered',updated_at=now() where id=p_job;
 insert into public.repair_job_events(job_id,event_type,from_status,to_status,details,created_by) values(p_job,'delivered',j.status,'delivered',jsonb_build_object('document_id',doc,'note',left(coalesce(p_delivery_note,''),500)),auth.uid());
 perform private.financial_audit('repair.delivered',p_job);result:=jsonb_build_object('job_id',p_job,'status','delivered','invoice_id',doc);perform private.idempotency_finish(p_idempotency_key,result);return result;
end$$;

create or replace function public.cancel_repair_job(p_idempotency_key uuid,p_job uuid,p_reason text,p_settlement text,p_refund_method uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;j public.repair_jobs;d record;available numeric;refunded numeric:=0;credit numeric:=0;
begin
 perform private.require_permission('repair.close');result:=private.idempotency_begin(p_idempotency_key,'cancel_repair_job',jsonb_build_object('job',p_job,'reason',p_reason,'settlement',p_settlement,'refund_method',p_refund_method));if result is not null then return result;end if;
 if length(trim(coalesce(p_reason,''))) not between 1 and 500 or p_settlement not in ('refund','credit') then raise exception 'REASON_REQUIRED';end if;
 select * into strict j from public.repair_jobs where id=p_job for update;
 if j.status in ('delivered','cancelled') or exists(select 1 from public.repair_invoices i where i.job_id=p_job) then raise exception 'IMMUTABLE_RECORD';end if;
 if exists(select 1 from public.repair_job_parts p join public.repair_job_part_dispositions d on d.part_id=p.id where p.job_id=p_job and d.action='installed') then raise exception 'REPAIR_PART_ALREADY_INSTALLED';end if;
 if exists(select 1 from public.repair_job_parts p where p.job_id=p_job and p.issued_qty<>coalesce((select sum(d.qty) from public.repair_job_part_dispositions d where d.part_id=p.id),0)) or exists(select 1 from public.wip_balances w where w.reference_id=p_job and w.qty<>0) then raise exception 'PARTS_NOT_RECONCILED';end if;
 if p_settlement='refund' then
  perform private.require_permission('payments.post');
  for d in select source_id from public.repair_job_deposits where job_id=p_job order by created_at,id loop
   available:=private.source_available(d.source_id);
   if available>0 then
    if p_refund_method is null then raise exception 'REFUND_METHOD_REQUIRED';end if;
    perform public.post_refund(gen_random_uuid(),d.source_id,available::text,p_refund_method,'Repair cancellation: '||trim(p_reason));refunded:=refunded+available;
   end if;
  end loop;
 else
  for d in select source_id from public.repair_job_deposits where job_id=p_job order by created_at,id loop
   available:=private.source_available(d.source_id);
   if available>0 then insert into public.repair_deposit_credit_releases(job_id,source_id,reason,created_by) values(p_job,d.source_id,'Repair cancelled: '||trim(p_reason),auth.uid()) on conflict(source_id) do nothing;credit:=credit+available;end if;
  end loop;
 end if;
 update public.repair_jobs set status='cancelled',updated_at=now() where id=p_job;
 insert into public.repair_job_events(job_id,event_type,from_status,to_status,details,created_by) values(p_job,'cancelled',j.status,'cancelled',jsonb_build_object('reason',trim(p_reason),'settlement',p_settlement,'refunded',refunded::text,'credit_released',credit::text),auth.uid());
 perform private.financial_audit('repair.cancelled',p_job);result:=jsonb_build_object('job_id',p_job,'status','cancelled','refunded',refunded::text,'credit_released',credit::text);perform private.idempotency_finish(p_idempotency_key,result);return result;
end$$;

create or replace function public.get_repair_finance(p_job uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare result jsonb;owner_view boolean:=private.has_permission('repair.costs.read');
begin
 if not private.can_access_repair_job(p_job,'repair.close') then raise exception 'PERMISSION_DENIED';end if;
 select jsonb_build_object(
  'invoice',(select jsonb_build_object('document_id',d.id,'number',d.number,'business_date',d.business_date,'due_date',d.due_date,'total',i.total::text,'labor_amount',i.labor_amount::text,'parts_amount',i.parts_amount::text,'warranty_days',i.warranty_days,'amount_due',private.document_open(d.id)::text,'lines',coalesce((select jsonb_agg(jsonb_build_object('line_kind',l.line_kind,'description',l.description,'qty',l.qty,'unit_price',l.unit_price::text,'total',l.total::text) order by l.created_at,l.id) from public.repair_invoice_lines l where l.document_id=d.id),'[]'::jsonb),'recognized_cost',case when owner_view then (select c.amount::text from private.repair_invoice_costs c where c.document_id=d.id) end) from public.repair_invoices i join public.financial_documents d on d.id=i.document_id where i.job_id=p_job),
  'deposits',coalesce((select jsonb_agg(jsonb_build_object('id',rd.id,'source_id',rd.source_id,'number',p.number,'amount',rd.amount::text,'date',p.business_date,'available',private.source_available(rd.source_id)::text,'released_as_credit',exists(select 1 from public.repair_deposit_credit_releases rr where rr.source_id=rd.source_id)) order by rd.created_at,rd.id) from public.repair_job_deposits rd join public.payments p on p.id=rd.source_id where rd.job_id=p_job),'[]'::jsonb)
 ) into result;
 return result;
end$$;

do $$declare f record;begin
 for f in select p.oid::regprocedure sig from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in ('get_finance_data','revise_repair_estimate','collect_repair_deposit','create_repair_invoice','collect_repair_payment','deliver_repair_job','cancel_repair_job','get_repair_finance') loop
  execute format('revoke all on function %s from public,anon,authenticated',f.sig);
  execute format('grant execute on function %s to authenticated',f.sig);
 end loop;
end$$;
