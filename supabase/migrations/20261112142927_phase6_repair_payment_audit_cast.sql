-- Keep the shared finance audit helper's UUID contract for repair payments.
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
 perform private.financial_audit('repair.payment_received',(payment->>'id')::uuid);result:=jsonb_build_object('payment',payment,'amount_due',private.document_open(doc)::text);perform private.idempotency_finish(p_idempotency_key,result);return result;
end$$;
revoke all on function public.collect_repair_payment(uuid,uuid,text,uuid,text,text) from public,anon,authenticated;
grant execute on function public.collect_repair_payment(uuid,uuid,text,uuid,text,text) to authenticated;
