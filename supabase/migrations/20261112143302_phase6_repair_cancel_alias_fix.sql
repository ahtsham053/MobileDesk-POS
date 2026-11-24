-- Avoid shadowing the deposit loop record with part-disposition query aliases.
create or replace function public.cancel_repair_job(p_idempotency_key uuid,p_job uuid,p_reason text,p_settlement text,p_refund_method uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;j public.repair_jobs;deposit_row record;available numeric;refunded numeric:=0;credit numeric:=0;
begin
 perform private.require_permission('repair.close');result:=private.idempotency_begin(p_idempotency_key,'cancel_repair_job',jsonb_build_object('job',p_job,'reason',p_reason,'settlement',p_settlement,'refund_method',p_refund_method));if result is not null then return result;end if;
 if length(trim(coalesce(p_reason,''))) not between 1 and 500 or p_settlement not in ('refund','credit') then raise exception 'REASON_REQUIRED';end if;
 select * into strict j from public.repair_jobs where id=p_job for update;
 if j.status in ('delivered','cancelled') or exists(select 1 from public.repair_invoices i where i.job_id=p_job) then raise exception 'IMMUTABLE_RECORD';end if;
 if exists(select 1 from public.repair_job_parts rp join public.repair_job_part_dispositions disp on disp.part_id=rp.id where rp.job_id=p_job and disp.action='installed') then raise exception 'REPAIR_PART_ALREADY_INSTALLED';end if;
 if exists(select 1 from public.repair_job_parts rp where rp.job_id=p_job and rp.issued_qty<>coalesce((select sum(disp.qty) from public.repair_job_part_dispositions disp where disp.part_id=rp.id),0)) or exists(select 1 from public.wip_balances w where w.reference_id=p_job and w.qty<>0) then raise exception 'PARTS_NOT_RECONCILED';end if;
 if p_settlement='refund' then
  perform private.require_permission('payments.post');
  for deposit_row in select source_id from public.repair_job_deposits where job_id=p_job order by created_at,id loop
   available:=private.source_available(deposit_row.source_id);
   if available>0 then
    if p_refund_method is null then raise exception 'REFUND_METHOD_REQUIRED';end if;
    perform public.post_refund(gen_random_uuid(),deposit_row.source_id,available::text,p_refund_method,'Repair cancellation: '||trim(p_reason));refunded:=refunded+available;
   end if;
  end loop;
 else
  for deposit_row in select source_id from public.repair_job_deposits where job_id=p_job order by created_at,id loop
   available:=private.source_available(deposit_row.source_id);
   if available>0 then insert into public.repair_deposit_credit_releases(job_id,source_id,reason,created_by) values(p_job,deposit_row.source_id,'Repair cancelled: '||trim(p_reason),auth.uid()) on conflict(source_id) do nothing;credit:=credit+available;end if;
  end loop;
 end if;
 update public.repair_jobs set status='cancelled',updated_at=now() where id=p_job;
 insert into public.repair_job_events(job_id,event_type,from_status,to_status,details,created_by) values(p_job,'cancelled',j.status,'cancelled',jsonb_build_object('reason',trim(p_reason),'settlement',p_settlement,'refunded',refunded::text,'credit_released',credit::text),auth.uid());
 perform private.financial_audit('repair.cancelled',p_job);result:=jsonb_build_object('job_id',p_job,'status','cancelled','refunded',refunded::text,'credit_released',credit::text);perform private.idempotency_finish(p_idempotency_key,result);return result;
end$$;
revoke all on function public.cancel_repair_job(uuid,uuid,text,text,uuid) from public,anon,authenticated;
grant execute on function public.cancel_repair_job(uuid,uuid,text,text,uuid) to authenticated;
