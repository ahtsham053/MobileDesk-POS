begin;

insert into auth.users(instance_id,id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at,confirmation_token,email_change,recovery_token,email_change_token_new) values
('00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000001','authenticated','authenticated','qa_owner@staff.mobiledesk.local',extensions.crypt('LocalOwner-Only-2026!',extensions.gen_salt('bf')),now(),'{"provider":"email","providers":["email"]}','{}',now(),now(),'','','',''),
('00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000002','authenticated','authenticated','qa_cashier@staff.mobiledesk.local',extensions.crypt('LocalCashier-Only-2026!',extensions.gen_salt('bf')),now(),'{"provider":"email","providers":["email"]}','{}',now(),now(),'','','',''),
('00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000003','authenticated','authenticated','qa_technician@staff.mobiledesk.local',extensions.crypt('LocalTech-Only-2026!',extensions.gen_salt('bf')),now(),'{"provider":"email","providers":["email"]}','{}',now(),now(),'','','','') on conflict(id) do nothing;
insert into auth.identities(id,user_id,identity_data,provider,provider_id,created_at,updated_at) select id,id,jsonb_build_object('sub',id,'email',email),'email',id::text,now(),now() from auth.users where id in ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000003') on conflict(provider_id,provider) do nothing;
insert into public.staff(id,username,full_name,role_id) values('00000000-0000-0000-0000-000000000001','qa_owner','Shop Owner','Owner'),('00000000-0000-0000-0000-000000000002','qa_cashier','Ali Raza','Cashier'),('00000000-0000-0000-0000-000000000003','qa_technician','Bilal Khan','Technician') on conflict(id) do nothing;
insert into private.audit_events(event,target_id) values('development.seed','test-only');

create extension if not exists pgtap with schema extensions;
set search_path=public,extensions;
update public.staff set is_active=false where role_id='Owner' and id<>'00000000-0000-0000-0000-000000000001';
select plan(22);
select has_table('public','staff','Staff exists');
select has_table('private','audit_events','Private audit exists');
select ok((select bool_and(relrowsecurity) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='public' and c.relkind='r'),'RLS enabled on every public table');
select ok(has_function_privilege('authenticated','private.has_permission(text)','EXECUTE'),'RLS helper executable');
select ok(not has_function_privilege('authenticated','private.next_document_number(text,date)','EXECUTE'),'Counter helper private');
select ok(not has_function_privilege('anon','public.get_session_context()','EXECUTE'),'Anon cannot use session RPC');
select ok(not has_function_privilege('authenticated','public.admin_staff_change(uuid,uuid,text,jsonb)','EXECUTE'),'Browser cannot call admin internals');
select ok(not has_table_privilege('authenticated','public.staff','UPDATE'),'No direct staff updates');
select ok(not has_table_privilege('authenticated','public.settings','UPDATE'),'No direct settings updates');
select is(private.next_document_number('INV','2026-11-10'),'INV-2026-000001','First number');
select is(private.next_document_number('INV','2026-11-10'),'INV-2026-000002','Next number');
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-0000-0000-000000000002","role":"authenticated"}',true);
select ok(private.has_permission('app.access'),'Cashier permitted');
select ok(not private.has_permission('users.manage'),'Cashier denied admin');
select is((select count(*)::integer from public.staff),1,'Cashier only reads self');
select throws_ok($$select public.save_settings(gen_random_uuid(),'{}')$$,'P0001','PERMISSION_DENIED','Cashier cannot change settings');
reset role;
update public.staff set is_active=false where username='qa_cashier';
set local role authenticated;
-- Keep the original claims: access must disappear without issuing a new JWT.
select ok(not private.has_permission('app.access'),'Old claims denied after disablement');
select is((select count(*)::integer from public.settings),0,'Disabled staff cannot read settings');
select throws_ok($$select public.get_session_context()$$,'P0001','STAFF_INACTIVE','Disabled staff RPC denied');
select throws_ok($$select * from public.list_audit_events(0)$$,'P0001','PERMISSION_DENIED','Disabled staff report denied');
reset role;
select throws_ok($$update public.staff set is_active=false where username='qa_owner'$$,'P0001','LAST_OWNER','Last Owner protected');
select throws_ok($$update public.staff set role_id='Cashier' where username='qa_owner'$$,'P0001','LAST_OWNER','Last Owner demotion denied');
select throws_ok($$update private.audit_events set event='tampered'$$,'P0001','IMMUTABLE_RECORD','Audit immutable');
select * from finish();
rollback;
