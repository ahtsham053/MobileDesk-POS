create or replace function private.allocate(p_document uuid,p_amount numeric,p_type text,p_source uuid default null,p_settlement uuid default null) returns uuid language plpgsql security definer set search_path='' as $$declare d public.financial_documents;s public.financial_sources;t public.account_settlements;target_side text;used numeric;result uuid:=gen_random_uuid();begin
 select * into strict d from public.financial_documents where id=p_document;perform private.lock_accounts((select party_id from public.party_accounts where id=d.account_id));perform 1 from public.financial_documents where id=p_document for update;
 if p_amount<=0 or p_amount<>round(p_amount,2) or p_amount>private.document_open(p_document) then raise exception 'OVER_ALLOCATION';end if;
 if p_type in ('payment','advance') then
  select * into strict s from public.financial_sources where id=p_source for update;
  if s.account_id<>d.account_id or(p_type='payment' and s.kind<>'payment') or(p_type='advance' and not exists(select 1 from public.customer_advances where source_id=p_source)) then raise exception 'ALLOCATION_SOURCE_MISMATCH';end if;
  if p_amount>private.source_available(p_source) then raise exception 'OVER_ALLOCATION';end if;
 elsif p_type='settlement' then
  select * into strict t from public.account_settlements where id=p_settlement for update;select a.side into target_side from public.party_accounts a where a.id=d.account_id;
  if t.party_id<>(select party_id from public.party_accounts where id=d.account_id) or exists(select 1 from public.settlement_reversals where settlement_id=t.id) then raise exception 'ALLOCATION_SOURCE_MISMATCH';end if;
  select coalesce(sum(private.allocation_effective(a.id)),0) into used from public.payment_allocations a join public.financial_documents fd on fd.id=a.document_id join public.party_accounts pa on pa.id=fd.account_id where a.settlement_id=t.id and pa.side=target_side;
  if used+p_amount>t.amount then raise exception 'OVER_ALLOCATION';end if;
 else raise exception 'INVALID_ALLOCATION_TYPE';end if;
 insert into public.payment_allocations(id,document_id,allocation_type,source_id,settlement_id,amount,created_by) values(result,p_document,p_type,p_source,p_settlement,p_amount,auth.uid());return result;end$$;

