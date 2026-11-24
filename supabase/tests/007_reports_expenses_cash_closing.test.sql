begin;
create extension if not exists pgtap with schema extensions;
set search_path=public,extensions;

create temporary table qa_ids(owner_id uuid,cashier_id uuid,non_cash_method uuid);
insert into qa_ids values(gen_random_uuid(),gen_random_uuid(),(select id from public.payment_methods where is_active and not affects_cash_drawer order by name limit 1));
create temporary table qa_values(key text primary key,data jsonb);
create temporary table qa_assertions(seq serial,result text not null);
create function pg_temp.qa_uuid(k text) returns uuid language sql stable as $$select (data->>'id')::uuid from qa_values where key=k$$;

insert into auth.users(instance_id,id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at,confirmation_token,email_change,recovery_token,email_change_token_new)
select '00000000-0000-0000-0000-000000000000'::uuid,owner_id,'authenticated','authenticated','qa7.owner.'||owner_id||'@staff.mobiledesk.local',extensions.crypt('Temporary-Phase7-Owner-Only!',extensions.gen_salt('bf')),now(),'{"provider":"email","providers":["email"]}'::jsonb,'{}'::jsonb,now(),now(),'','','','' from qa_ids
union all
select '00000000-0000-0000-0000-000000000000'::uuid,cashier_id,'authenticated','authenticated','qa7.cashier.'||cashier_id||'@staff.mobiledesk.local',extensions.crypt('Temporary-Phase7-Cashier-Only!',extensions.gen_salt('bf')),now(),'{"provider":"email","providers":["email"]}'::jsonb,'{}'::jsonb,now(),now(),'','','','' from qa_ids;
insert into auth.identities(id,user_id,identity_data,provider,provider_id,created_at,updated_at)
select id,id,jsonb_build_object('sub',id,'email',email),'email',id::text,now(),now() from auth.users where id in (select owner_id from qa_ids union all select cashier_id from qa_ids);
insert into public.staff(id,username,full_name,role_id)
select owner_id,'qa7_owner_'||left(replace(owner_id::text,'-',''),12),'QA Phase 7 Owner','Owner' from qa_ids
union all
select cashier_id,'qa7_cashier_'||left(replace(cashier_id::text,'-',''),12),'QA Phase 7 Cashier','Cashier' from qa_ids;

select set_config('request.jwt.claims',jsonb_build_object('sub',(select owner_id from qa_ids),'role','authenticated')::text,true);
select no_plan();

insert into qa_assertions(result) select ok(not has_table_privilege('authenticated','public.expense_entries','select'),'Expense rows cannot be read directly by clients');
insert into qa_assertions(result) select ok(not has_function_privilege('authenticated','public.close_cash_session(uuid,uuid,text,text)','execute'),'Cash sessions cannot bypass counted close');
insert into qa_assertions(result) select ok(has_function_privilege('authenticated','public.close_cash_session_counted(uuid,uuid,jsonb,text)','execute'),'Authenticated cashier workflow can use the counted close RPC');

insert into qa_values values('expense_key',jsonb_build_object('id',gen_random_uuid()));
insert into qa_values values('expense',public.post_expense(pg_temp.qa_uuid('expense_key'),'other','1.00',(select non_cash_method from qa_ids),(now() at time zone 'Asia/Karachi')::date,'Phase 7 rollback check'));
insert into qa_values values('expense_retry',public.post_expense(pg_temp.qa_uuid('expense_key'),'other','1.00',(select non_cash_method from qa_ids),(now() at time zone 'Asia/Karachi')::date,'Phase 7 rollback check'));
insert into qa_assertions(result) select is(pg_temp.qa_uuid('expense_retry'),pg_temp.qa_uuid('expense'),'Expense retry uses the same idempotent record');
insert into qa_assertions(result) select is((select count(*) from public.expense_entries where id=pg_temp.qa_uuid('expense')),1::bigint,'Expense is recorded once');
insert into qa_assertions(result) select throws_ok(format('update public.expense_entries set note=''tampered'' where id=%L',pg_temp.qa_uuid('expense')),'P0001','IMMUTABLE_RECORD','Posted expense cannot be edited');
insert into qa_values values('reversal_key',jsonb_build_object('id',gen_random_uuid()));
insert into qa_values values('reversal',public.reverse_expense(pg_temp.qa_uuid('reversal_key'),pg_temp.qa_uuid('expense'),'Phase 7 rollback reversal'));
insert into qa_assertions(result) select is((select count(*) from public.expense_reversals where expense_id=pg_temp.qa_uuid('expense')),1::bigint,'Reversal is linked to its original expense');
insert into qa_assertions(result) select throws_ok(format('select public.reverse_expense(gen_random_uuid(),%L,''Duplicate Phase 7 reversal'')',pg_temp.qa_uuid('expense')),'P0001','EXPENSE_ALREADY_REVERSED','An expense cannot be reversed twice');

insert into qa_values values('reports',public.get_business_reports((now() at time zone 'Asia/Karachi')::date,(now() at time zone 'Asia/Karachi')::date,null,null));
insert into qa_assertions(result) select is(jsonb_typeof((select data->'sales_by_category' from qa_values where key='reports')),'array','Business reports return category totals');
insert into qa_assertions(result) select is(jsonb_typeof((select data->'expenses' from qa_values where key='reports')),'array','Business reports return expense history');
insert into qa_assertions(result) select ok(public.get_inventory_debt_reports((now() at time zone 'Asia/Karachi')::date,(now() at time zone 'Asia/Karachi')::date) ? 'reconciliation','Inventory reports include the latest count reconciliation');

select set_config('request.jwt.claims',jsonb_build_object('sub',(select cashier_id from qa_ids),'role','authenticated')::text,true);
insert into qa_assertions(result) select throws_ok($$select public.get_business_reports((now() at time zone 'Asia/Karachi')::date,(now() at time zone 'Asia/Karachi')::date,null,null)$$,'P0001','PERMISSION_DENIED','Cashier cannot read owner business reports');
insert into qa_values values('cash_data',public.get_cash_closing_data());
insert into qa_assertions(result) select ok((select data ? 'active' and data ? 'history' from qa_values where key='cash_data'),'Cashier can read the shared cash closing screen');
insert into qa_assertions(result) select throws_ok($$select public.close_cash_session_counted(gen_random_uuid(),gen_random_uuid(),'[]'::jsonb,'')$$,'P0001','INVALID_DENOMINATION_COUNT','Counted close rejects incomplete denomination lists');

select * from finish();
select result from qa_assertions order by seq;
rollback;
