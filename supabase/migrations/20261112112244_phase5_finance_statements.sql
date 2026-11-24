-- Phase 5: permission-checked party statements, receipt details and correction context.
create or replace function private.party_entry_detail(p_type text,p_id uuid) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare target uuid;result jsonb;
begin
 if p_type in ('payment','payment_reversal') then
  target:=case when p_type='payment_reversal' then (select payment_id from public.payment_reversals where id=p_id) else p_id end;
  if target is null then return null;end if;
  select jsonb_build_object(
   'type','payment','payment_id',p.id,'number',p.number,'amount',s.amount::text,'method',m.name,'context',p.context,
   'reference',p.reference,'notes',p.notes,'business_date',p.business_date,'created_at',p.created_at,
   'cash_tendered',p.cash_tendered::text,'change_given',p.change_given::text,
   'is_reversal',p_type='payment_reversal','reversed',exists(select 1 from public.payment_reversals pr where pr.payment_id=p.id),
   'has_active_refunds',exists(select 1 from public.refunds r where r.source_id=p.id and not exists(select 1 from public.refund_reversals rr where rr.refund_id=r.id)),
   'reversal', (select jsonb_build_object('number',pr.number,'reason',pr.reason,'created_at',pr.created_at) from public.payment_reversals pr where pr.payment_id=p.id),
   'allocations',coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'document_number',d.number,'allocation_type',a.allocation_type,'amount',a.amount::text,'effective',private.allocation_effective(a.id)::text) order by a.created_at,a.id) from public.payment_allocations a join public.financial_documents d on d.id=a.document_id where a.source_id=p.id),'[]'::jsonb),
   'receipt',jsonb_build_object('kind','Payment receipt','number',p.number,'amount',s.amount::text,'method',m.name,'context',p.context,'reference',p.reference,'notes',p.notes,'business_date',p.business_date,'created_at',p.created_at,'cash_tendered',p.cash_tendered::text,'change_given',p.change_given::text)
  ) into result from public.payments p join public.financial_sources s on s.id=p.id join public.payment_methods m on m.id=p.method_id where p.id=target;
  return result;
 elsif p_type in ('refund','refund_reversal') then
  target:=case when p_type='refund_reversal' then (select refund_id from public.refund_reversals where id=p_id) else p_id end;
  if target is null then return null;end if;
  select jsonb_build_object(
   'type','refund','refund_id',r.id,'number',r.number,'amount',r.amount::text,'method',m.name,'reason',r.reason,
   'original_payment_number',coalesce(p.number,'Return credit'),'business_date',r.business_date,'created_at',r.created_at,
   'is_reversal',p_type='refund_reversal','reversed',exists(select 1 from public.refund_reversals rr where rr.refund_id=r.id),
   'reversal',(select jsonb_build_object('number',rr.number,'reason',rr.reason,'created_at',rr.created_at) from public.refund_reversals rr where rr.refund_id=r.id),
   'receipt',jsonb_build_object('kind','Refund receipt','number',r.number,'amount',r.amount::text,'method',m.name,'reason',r.reason,'original_payment_number',coalesce(p.number,'Return credit'),'business_date',r.business_date,'created_at',r.created_at)
  ) into result from public.refunds r join public.payment_methods m on m.id=r.method_id join public.financial_sources s on s.id=r.source_id left join public.payments p on p.id=s.id where r.id=target;
  return result;
 elsif p_type in ('settlement','settlement_reversal') then
  target:=case when p_type='settlement_reversal' then (select settlement_id from public.settlement_reversals where id=p_id) else p_id end;
  if target is null then return null;end if;
  select jsonb_build_object(
   'type','settlement','settlement_id',s.id,'number',s.number,'amount',s.amount::text,'kind',s.kind,'reason',s.reason,
   'business_date',s.business_date,'created_at',s.created_at,'is_reversal',p_type='settlement_reversal',
   'reversed',exists(select 1 from public.settlement_reversals sr where sr.settlement_id=s.id),
   'reversal',(select jsonb_build_object('reason',sr.reason,'created_at',sr.created_at) from public.settlement_reversals sr where sr.settlement_id=s.id),
   'allocations',coalesce((select jsonb_agg(jsonb_build_object('id',a.id,'document_number',d.number,'allocation_type',a.allocation_type,'amount',a.amount::text,'effective',private.allocation_effective(a.id)::text) order by a.created_at,a.id) from public.payment_allocations a join public.financial_documents d on d.id=a.document_id where a.settlement_id=s.id),'[]'::jsonb),
   'receipt',jsonb_build_object('kind','Account settlement','number',s.number,'amount',s.amount::text,'reason',s.reason,'business_date',s.business_date,'created_at',s.created_at)
  ) into result from public.account_settlements s where s.id=target;
  return result;
 else
  select jsonb_build_object('type','document','number',d.number,'kind',d.kind,'amount',d.total::text,'business_date',d.business_date,'due_date',d.due_date,'created_at',d.created_at) into result from public.financial_documents d where d.id=p_id;
  return result;
 end if;
end$$;

create or replace function public.get_party_statement(p_party uuid,p_side text,p_from date default null,p_to date default null,p_offset integer default 0) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare v_account_id uuid;party_row public.parties%rowtype;opening numeric(14,2):=0;period_delta numeric(14,2):=0;total bigint:=0;entries jsonb;is_owner boolean;
begin
 perform private.require_permission('parties.read');
 if p_side not in ('receivable','payable') or p_offset<0 or p_offset>100000 or (p_from is not null and p_to is not null and p_to<p_from) then raise exception 'INVALID_QUERY';end if;
 if p_side='receivable' then perform private.require_permission('ledger.read');else perform private.require_permission('payables.read');end if;
 select a.id into v_account_id from public.party_accounts a where a.party_id=p_party and a.side=p_side;
 if v_account_id is null then raise exception 'PARTY_NOT_FOUND';end if;
 select p.* into party_row from public.parties p where p.id=p_party;
 is_owner:=exists(select 1 from public.staff s where s.id=auth.uid() and s.is_active and s.role_id='Owner');
 if p_from is not null then
  select coalesce(sum(case when p_side='receivable' then l.debit-l.credit else l.credit-l.debit end),0) into opening from public.party_ledger_entries l where l.account_id=v_account_id and l.business_date<p_from;
 end if;
 select count(*),coalesce(sum(case when p_side='receivable' then l.debit-l.credit else l.credit-l.debit end),0) into total,period_delta from public.party_ledger_entries l where l.account_id=v_account_id and (p_from is null or l.business_date>=p_from) and (p_to is null or l.business_date<=p_to);
 with ordered as (
  select l.id,l.document_type,l.document_id,l.reference,l.description,l.debit,l.credit,l.business_date,l.created_at,
   case when p_side='receivable' then l.debit-l.credit else l.credit-l.debit end as signed_amount,
   opening+sum(case when p_side='receivable' then l.debit-l.credit else l.credit-l.debit end) over(order by l.business_date,l.created_at,l.id rows between unbounded preceding and current row) as running_balance
  from public.party_ledger_entries l where l.account_id=v_account_id and (p_from is null or l.business_date>=p_from) and (p_to is null or l.business_date<=p_to)
 ), page as (
  select * from ordered order by business_date,created_at,id offset p_offset limit 50
 )
 select coalesce(jsonb_agg(jsonb_build_object('id',id,'document_type',document_type,'document_id',document_id,'reference',reference,'description',description,'debit',debit::text,'credit',credit::text,'signed_amount',signed_amount::text,'running_balance',running_balance::text,'business_date',business_date,'created_at',created_at,'detail',private.party_entry_detail(document_type,document_id)) order by business_date,created_at,id),'[]'::jsonb) into entries from page;
 return jsonb_build_object('party',jsonb_build_object('id',p_party,'name',party_row.name,'business_name',party_row.business_name,'mobile',party_row.mobile,'address',party_row.address),'side',p_side,'from',p_from,'to',p_to,'opening_balance',opening::text,'closing_balance',(opening+period_delta)::text,'entry_count',total,'offset',p_offset,'page_size',50,'can_correct',is_owner,'entries',entries);
end$$;

revoke all on function private.party_entry_detail(text,uuid) from public,anon,authenticated;
revoke all on function public.get_party_statement(uuid,text,date,date,integer) from public,anon;
grant execute on function public.get_party_statement(uuid,text,date,date,integer) to authenticated;
