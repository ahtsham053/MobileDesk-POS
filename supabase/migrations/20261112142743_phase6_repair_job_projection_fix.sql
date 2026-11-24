-- Repair job projection avoids duplicate part timestamps and hides internal costs from non-Owners.
revoke select on public.repair_job_events from authenticated;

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
  'parts',coalesce((select jsonb_agg(jsonb_build_object('id',x.id,'product_id',x.product_id,'product_name',x.product_name,'sku',x.sku,'issued_qty',x.issued_qty,'customer_unit_price',x.customer_unit_price::text,'installed_qty',x.installed_qty,'returned_qty',x.returned_qty,'lost_qty',x.lost_qty) order by x.created_at,x.id) from (select rp.*,coalesce(sum(d.qty) filter(where d.action='installed'),0)::integer installed_qty,coalesce(sum(d.qty) filter(where d.action='returned'),0)::integer returned_qty,coalesce(sum(d.qty) filter(where d.action='lost'),0)::integer lost_qty from public.repair_job_parts rp left join public.repair_job_part_dispositions d on d.part_id=rp.id where rp.job_id=j.id group by rp.id) x),'[]'::jsonb),
  'events',coalesce((select jsonb_agg(jsonb_build_object('event_type',e.event_type,'from_status',e.from_status,'to_status',e.to_status,'details',case when owner_view then e.details else e.details-'parts_cost'-'recognized_cost' end,'actor',(select full_name from public.staff where id=e.created_by),'created_at',e.created_at) order by e.created_at,e.id) from public.repair_job_events e where e.job_id=j.id),'[]'::jsonb),
  'owner_costs',case when owner_view then jsonb_build_object('wip_qty',coalesce((select sum(w.qty) from public.wip_balances w where w.reference_id=j.id),0),'wip_value',coalesce((select sum(m.qty*c.unit_cost) from public.inventory_movements m join private.inventory_costs c on c.movement_id=m.id where m.bucket='wip' and m.reference_id=j.id),0)::text,'lost_cost',coalesce((select sum(c.amount) from private.repair_loss_costs c join public.repair_job_part_dispositions d on d.id=c.disposition_id join public.repair_job_parts rp on rp.id=d.part_id where rp.job_id=j.id),0)::text) else null end
 ) into result
 from public.repair_jobs j join public.parties p on p.id=j.party_id join public.staff s on s.id=j.assigned_technician_id where j.id=p_job;
 return result;
end$$;
revoke all on function public.get_repair_job(uuid) from public,anon,authenticated;
grant execute on function public.get_repair_job(uuid) to authenticated;
