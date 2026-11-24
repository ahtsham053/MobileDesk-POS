-- Avoid shadowing the warranty part loop record with the SQL part alias.
create or replace function public.complete_repair_warranty(p_idempotency_key uuid,p_job uuid,p_notes text default '')
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;j public.repair_jobs;part_row record;qty integer;unit_cost numeric;total_cost numeric:=0;claim uuid;
begin
 perform private.require_permission('repair.close');perform private.require_permission('repair.warranty');
 result:=private.idempotency_begin(p_idempotency_key,'complete_repair_warranty',jsonb_build_object('job',p_job,'notes',p_notes));if result is not null then return result;end if;
 select * into strict j from public.repair_jobs where id=p_job for update;claim:=j.warranty_claim_id;
 if claim is null or j.status not in ('ready_for_collection','unrepairable') then raise exception 'INVALID_WARRANTY_JOB';end if;
 if exists(select 1 from public.repair_warranty_completions c where c.job_id=p_job) or exists(select 1 from public.repair_invoices i where i.job_id=p_job) then raise exception 'IMMUTABLE_RECORD';end if;
 if exists(select 1 from public.repair_job_parts rp where rp.job_id=p_job and rp.issued_qty<>coalesce((select sum(d.qty) from public.repair_job_part_dispositions d where d.part_id=rp.id),0)) then raise exception 'PARTS_NOT_RECONCILED';end if;
 for part_row in select rp.id,rp.product_id,rp.wip_movement_id,coalesce(sum(d.qty) filter(where d.action='installed'),0)::integer installed from public.repair_job_parts rp left join public.repair_job_part_dispositions d on d.part_id=rp.id where rp.job_id=p_job group by rp.id order by rp.created_at,rp.id loop
  qty:=part_row.installed;
  if qty>0 then
   select c.unit_cost into strict unit_cost from private.inventory_costs c where c.movement_id=part_row.wip_movement_id;
   perform private.repair_wip_move(part_row.product_id,p_job,-qty,unit_cost,'repair_warranty_recognized',claim,'Warranty claim completion');
   total_cost:=total_cost+round(unit_cost*qty,2);
  end if;
 end loop;
 if exists(select 1 from public.wip_balances w where w.reference_id=p_job and w.qty<>0) then raise exception 'PARTS_NOT_RECONCILED';end if;
 insert into private.repair_warranty_costs(claim_id,amount) values(claim,round(total_cost,2));
 insert into public.repair_warranty_completions(claim_id,job_id,notes,completed_by) values(claim,p_job,left(coalesce(p_notes,''),1000),auth.uid());
 update public.repair_jobs set status='delivered',updated_at=now() where id=p_job;
 insert into public.repair_job_events(job_id,event_type,from_status,to_status,details,created_by) values(p_job,'warranty',j.status,'delivered',jsonb_build_object('claim_id',claim,'recognized_cost',round(total_cost,2)::text,'no_charge',true,'notes',left(coalesce(p_notes,''),500)),auth.uid());
 perform private.financial_audit('repair.warranty_completed',claim);
 result:=jsonb_build_object('claim_id',claim,'job_id',p_job,'status','delivered','recognized_cost',round(total_cost,2)::text,'amount_charged','0.00');
 perform private.idempotency_finish(p_idempotency_key,result);return result;
end$$;
revoke all on function public.complete_repair_warranty(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.complete_repair_warranty(uuid,uuid,text) to authenticated;
