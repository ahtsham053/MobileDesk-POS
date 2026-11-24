CREATE OR REPLACE FUNCTION private.reverse_allocation(p_id uuid, p_amount numeric, p_reason text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$declare a public.payment_allocations;result uuid:=gen_random_uuid();released numeric;begin
 select * into strict a from public.payment_allocations where id=p_id;perform private.lock_accounts((select pa.party_id from public.party_accounts pa join public.financial_documents d on d.account_id=pa.id where d.id=a.document_id));perform 1 from public.payment_allocations where id=p_id for update;
 if p_amount<=0 or p_amount>private.allocation_effective(p_id) or length(trim(p_reason))=0 then raise exception 'OVER_ALLOCATION';end if;
 select coalesce(sum(released_amount),0) into released from public.return_credits c where document_id=a.document_id and not exists(select 1 from public.return_credit_reversals rv where rv.return_credit_id=c.id);if private.document_received(a.document_id)-p_amount<released then raise exception 'RETURN_CREDIT_LOCKED';end if;
 insert into public.allocation_reversals(id,allocation_id,amount,reason,created_by) values(result,p_id,p_amount,p_reason,auth.uid());return result;end$function$

