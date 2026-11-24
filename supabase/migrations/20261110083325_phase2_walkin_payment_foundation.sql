alter table public.financial_documents alter column account_id drop not null;alter table public.financial_sources alter column account_id drop not null;
create or replace function private.create_charge(p_party uuid,p_side text,p_kind text,p_amount numeric,p_date date,p_due date) returns uuid language plpgsql security definer set search_path='' as $$declare a uuid;doc uuid:=gen_random_uuid();n text;prefix text;begin
 if (private.current_staff()).id is null then raise exception 'PERMISSION_DENIED';end if;
 if p_party is null then if p_side<>'receivable' or p_kind<>'sale' then raise exception 'ANONYMOUS_REQUIRES_SALE';end if;else perform private.lock_accounts(p_party);select id into strict a from public.party_accounts where party_id=p_party and side=p_side;end if;
 if p_amount<=0 or p_amount<>round(p_amount,2) or p_due<p_date then raise exception 'INVALID_DOCUMENT';end if;
 if (p_side='receivable' and p_kind not in ('opening_balance','sale','repair_invoice')) or(p_side='payable' and p_kind not in ('opening_balance','purchase_receipt','used_phone_purchase')) then raise exception 'INVALID_DOCUMENT';end if;
 if p_kind='opening_balance' then if p_date>=(select go_live_date from public.settings where id) then raise exception 'OPENING_DATE_AFTER_GO_LIVE';end if;else if p_date<>(now() at time zone 'Asia/Karachi')::date then raise exception 'INVALID_BUSINESS_DATE';end if;end if;
 prefix:=case p_kind when 'sale' then 'INV' when 'repair_invoice' then 'RIN' when 'purchase_receipt' then 'PUR' when 'used_phone_purchase' then 'UPP' else 'ADJ' end;n:=private.next_document_number(prefix,p_date);
 insert into public.financial_documents(id,account_id,kind,number,total,business_date,due_date,created_by) values(doc,a,p_kind,n,p_amount,p_date,p_due,auth.uid());
 if a is not null then perform private.ledger(a,p_kind,doc,n,p_amount,true,case when p_kind='opening_balance' then 'Opening balance' else replace(p_kind,'_',' ') end,p_date);end if;return doc;end$$;

create or replace function private.allocate(p_document uuid,p_amount numeric,p_type text,p_source uuid default null,p_settlement uuid default null) returns uuid language plpgsql security definer set search_path='' as $$declare d public.financial_documents;s public.financial_sources;t public.account_settlements;target_side text;used numeric;result uuid:=gen_random_uuid();begin
 select * into strict d from public.financial_documents where id=p_document;if d.account_id is not null then perform private.lock_accounts((select party_id from public.party_accounts where id=d.account_id));end if;perform 1 from public.financial_documents where id=p_document for update;
 if p_amount<=0 or p_amount<>round(p_amount,2) or p_amount>private.document_open(p_document) then raise exception 'OVER_ALLOCATION';end if;
 if p_type in ('payment','advance') then
  select * into strict s from public.financial_sources where id=p_source for update;
  if s.account_id is distinct from d.account_id or(p_type='payment' and s.kind<>'payment') or(p_type='advance' and not exists(select 1 from public.customer_advances where source_id=p_source)) then raise exception 'ALLOCATION_SOURCE_MISMATCH';end if;
  if d.account_id is null and (p_type<>'payment' or s.origin_document_id is distinct from d.id) then raise exception 'ANONYMOUS_REQUIRES_FULL_PAYMENT';end if;
  if p_amount>private.source_available(p_source) then raise exception 'OVER_ALLOCATION';end if;
 elsif p_type='settlement' then
  select * into strict t from public.account_settlements where id=p_settlement for update;select a.side into target_side from public.party_accounts a where a.id=d.account_id;
  if t.party_id<>(select party_id from public.party_accounts where id=d.account_id) or exists(select 1 from public.settlement_reversals where settlement_id=t.id) then raise exception 'ALLOCATION_SOURCE_MISMATCH';end if;
  select coalesce(sum(private.allocation_effective(a.id)),0) into used from public.payment_allocations a join public.financial_documents fd on fd.id=a.document_id join public.party_accounts pa on pa.id=fd.account_id where a.settlement_id=t.id and pa.side=target_side;
  if used+p_amount>t.amount then raise exception 'OVER_ALLOCATION';end if;
 else raise exception 'INVALID_ALLOCATION_TYPE';end if;
 insert into public.payment_allocations(id,document_id,allocation_type,source_id,settlement_id,amount,created_by) values(result,p_document,p_type,p_source,p_settlement,p_amount,auth.uid());return result;end$$;

create function private.post_walkin_payments(p_document uuid,p_payments jsonb) returns jsonb language plpgsql security definer set search_path='' as $$declare d public.financial_documents;item jsonb;total numeric:=0;part numeric;sid uuid;n text;result jsonb:='[]';begin
 if (private.current_staff()).id is null then raise exception 'PERMISSION_DENIED';end if;select * into strict d from public.financial_documents where id=p_document for update;if d.account_id is not null or d.kind<>'sale' or jsonb_typeof(p_payments)<>'array' or jsonb_array_length(p_payments)=0 then raise exception 'INVALID_WALK_IN_PAYMENT';end if;
 for item in select * from jsonb_array_elements(p_payments) loop total:=total+private.money(item->>'amount');end loop;if total<>private.document_open(d.id) or total<>d.total then raise exception 'WALK_IN_REQUIRES_FULL_PAYMENT';end if;
 for item in select * from jsonb_array_elements(p_payments) loop part:=private.money(item->>'amount');sid:=gen_random_uuid();n:=private.next_document_number('RCP');insert into public.financial_sources(id,account_id,kind,amount,origin_document_id) values(sid,null,'payment',part,d.id);insert into public.payments(id,number,method_id,context,created_by) values(sid,n,(item->>'method_id')::uuid,'at_sale',auth.uid());perform private.allocate(d.id,part,'payment',sid);perform private.cash_move((item->>'method_id')::uuid,'payment',sid,part,n);result:=result||jsonb_build_array(jsonb_build_object('id',sid,'number',n,'amount',part::text));end loop;return result;end$$;
revoke all on function private.post_walkin_payments(uuid,jsonb) from public,anon,authenticated;
