begin;
create extension if not exists pgtap with schema extensions;
set search_path=public,extensions;

create temporary table qa_ids(owner_id uuid,cashier_id uuid);
insert into qa_ids values(gen_random_uuid(),gen_random_uuid());
create temporary table qa_export(data jsonb);
create temporary table qa_assertions(seq serial,result text not null);

insert into auth.users(instance_id,id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at,confirmation_token,email_change,recovery_token,email_change_token_new)
select '00000000-0000-0000-0000-000000000000'::uuid,owner_id,'authenticated','authenticated','qa8.owner.'||owner_id||'@staff.mobiledesk.local',extensions.crypt('Temporary-Phase8-Owner-Only!',extensions.gen_salt('bf')),now(),'{"provider":"email","providers":["email"]}'::jsonb,'{}'::jsonb,now(),now(),'','','','' from qa_ids
union all
select '00000000-0000-0000-0000-000000000000'::uuid,cashier_id,'authenticated','authenticated','qa8.cashier.'||cashier_id||'@staff.mobiledesk.local',extensions.crypt('Temporary-Phase8-Cashier-Only!',extensions.gen_salt('bf')),now(),'{"provider":"email","providers":["email"]}'::jsonb,'{}'::jsonb,now(),now(),'','','','' from qa_ids;
insert into auth.identities(id,user_id,identity_data,provider,provider_id,created_at,updated_at)
select id,id,jsonb_build_object('sub',id,'email',email),'email',id::text,now(),now() from auth.users where id in (select owner_id from qa_ids union all select cashier_id from qa_ids);
insert into public.staff(id,username,full_name,role_id)
select owner_id,'qa8_owner_'||left(replace(owner_id::text,'-',''),12),'QA Phase 8 Owner','Owner' from qa_ids
union all
select cashier_id,'qa8_cashier_'||left(replace(cashier_id::text,'-',''),12),'QA Phase 8 Cashier','Cashier' from qa_ids;

select set_config('request.jwt.claims',jsonb_build_object('sub',(select owner_id from qa_ids),'role','authenticated')::text,true);
select no_plan();

insert into qa_assertions(result) select ok(position('''number'',p.number,''business_date'',p.business_date,''method''' in pg_get_functiondef('public.get_sales_data(text)'::regprocedure))>0,'Sales payment receipts retain their actual business date');
insert into qa_assertions(result) select ok(has_function_privilege('authenticated','public.export_business_data()','execute'),'Authenticated sessions can reach the owner-guarded export RPC');
insert into qa_assertions(result) select ok(not has_function_privilege('anon','public.export_business_data()','execute'),'Anonymous sessions cannot execute the export');
insert into qa_export select public.export_business_data();
insert into qa_assertions(result) select is((select data->>'format' from qa_export),'mobiledesk-business-export-v1','Export identifies its format');
insert into qa_assertions(result) select ok((select data->'records' ? 'private.seller_identities' and data->'records' ? 'private.repair_invoice_costs' from qa_export),'Owner export includes sensitive business records from private tables');
insert into qa_assertions(result) select ok((select not (data->'records' ? 'auth.users') and not (data->'records' ? 'auth.identities') from qa_export),'Export excludes authentication tables and login secrets');
insert into qa_assertions(result) select ok((select data->'excluded' @> '["auth.users and authentication secrets","Storage photo binaries"]'::jsonb from qa_export),'Export explicitly documents excluded login secrets and photo binaries');
insert into qa_assertions(result) select is(jsonb_array_length(public.get_data_export_history()),1,'Owner sees the audit record created by this export');
insert into qa_assertions(result) select ok((public.get_data_export_history()->0) ?& array['created_at','actor','table_count','bytes'],'Export history contains metadata only');

select set_config('request.jwt.claims',jsonb_build_object('sub',(select cashier_id from qa_ids),'role','authenticated')::text,true);
insert into qa_assertions(result) select throws_ok($$select public.export_business_data()$$,'P0001','PERMISSION_DENIED','Cashier cannot export business data');
insert into qa_assertions(result) select throws_ok($$select public.get_data_export_history()$$,'P0001','PERMISSION_DENIED','Cashier cannot view Owner export history');

select * from finish();
select result from qa_assertions order by seq;
rollback;
