begin;
create extension if not exists pgtap with schema extensions;
set search_path=public,extensions;
create temporary table qa_values(key text primary key,data jsonb);
create function pg_temp.qa_uuid(k text) returns uuid language sql stable as $$select (data->>'id')::uuid from qa_values where key=k$$;
create function pg_temp.qa_text(k text,p text) returns text language sql stable as $$select data->>p from qa_values where key=k$$;

-- All Auth, staff, product, stock, finance and repair fixtures in this suite roll back.
insert into auth.users(instance_id,id,aud,role,email,encrypted_password,email_confirmed_at,raw_app_meta_data,raw_user_meta_data,created_at,updated_at,confirmation_token,email_change,recovery_token,email_change_token_new) values
('00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000011','authenticated','authenticated','qa_phase6_owner@staff.mobiledesk.local',extensions.crypt('Temporary-Phase6-Owner-Only!',extensions.gen_salt('bf')),now(),'{"provider":"email","providers":["email"]}','{}',now(),now(),'','','',''),
('00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000012','authenticated','authenticated','qa_phase6_tech@staff.mobiledesk.local',extensions.crypt('Temporary-Phase6-Tech-Only!',extensions.gen_salt('bf')),now(),'{"provider":"email","providers":["email"]}','{}',now(),now(),'','','',''),
('00000000-0000-0000-0000-000000000000','00000000-0000-0000-0000-000000000013','authenticated','authenticated','qa_phase6_other@staff.mobiledesk.local',extensions.crypt('Temporary-Phase6-Other-Only!',extensions.gen_salt('bf')),now(),'{"provider":"email","providers":["email"]}','{}',now(),now(),'','','','') on conflict(id) do nothing;
insert into auth.identities(id,user_id,identity_data,provider,provider_id,created_at,updated_at)
select id,id,jsonb_build_object('sub',id,'email',email),'email',id::text,now(),now() from auth.users where id in ('00000000-0000-0000-0000-000000000011','00000000-0000-0000-0000-000000000012','00000000-0000-0000-0000-000000000013') on conflict(provider_id,provider) do nothing;
insert into public.staff(id,username,full_name,role_id) values
('00000000-0000-0000-0000-000000000011','qa_phase6_owner','QA Phase 6 Owner','Owner'),
('00000000-0000-0000-0000-000000000012','qa_phase6_tech','QA Phase 6 Technician','Technician'),
('00000000-0000-0000-0000-000000000013','qa_phase6_other','QA Phase 6 Other Tech','Technician') on conflict(id) do nothing;
select set_config('request.jwt.claims','{"sub":"00000000-0000-0000-0000-000000000011","role":"authenticated"}',true);
select no_plan();

insert into public.products(id,name,type,sku,retail_price,reorder_level,warranty_days,warranty_terms,description,is_active)
values('00000000-0000-0000-0000-000000000101','QA Phase 6 Repair Part','repair_part','QA-PH6-REPAIR-PART',200,0,0,'','Rolled back Phase 6 test fixture',true);
insert into qa_values values('stock',public.adjust_stock(gen_random_uuid(),jsonb_build_object('kind','adjustment','reason','Phase 6 rollback acceptance test','lines',jsonb_build_array(jsonb_build_object('product_id','00000000-0000-0000-0000-000000000101','qty',10,'bucket','sellable','unit_cost','50.00')))));
select is((select qty from public.stock_balances where product_id='00000000-0000-0000-0000-000000000101' and bucket='sellable'),10,'Test stock enters through the shared inventory ledger');

insert into qa_values values('main_payload',jsonb_build_object('customer',jsonb_build_object('name','QA Phase 6 Repair Customer','mobile','03001234567'),'alternate_mobile','','device_brand','Test Brand','device_model','Test Model','device_imei',null,'device_condition','used_good','accessories',jsonb_build_array('charger'),'issue_tags',jsonb_build_array('charging_jack'),'issue_description','Repair acceptance fixture','estimate','1000.00','promised_date',(now() at time zone 'Asia/Karachi')::date+5,'assigned_technician_id','00000000-0000-0000-0000-000000000012','customer_consent',true));
insert into qa_values values('main_key',jsonb_build_object('id',gen_random_uuid()));
insert into qa_values values('main',public.create_repair_intake(pg_temp.qa_uuid('main_key'),(select data from qa_values where key='main_payload')));
insert into qa_values values('main_retry',public.create_repair_intake(pg_temp.qa_uuid('main_key'),(select data from qa_values where key='main_payload')));
select is(pg_temp.qa_text('main','status'),'received','Intake creates a received job');
select is(pg_temp.qa_uuid('main_retry'),pg_temp.qa_uuid('main'),'Intake idempotency reuses the same job');
select is((public.get_repair_job(pg_temp.qa_uuid('main'))->'estimate_revisions'->0->>'revision')::integer,1,'Intake consent creates the first estimate revision and approval');
insert into qa_values values('diagnosis',public.save_repair_diagnosis(gen_random_uuid(),pg_temp.qa_uuid('main'),'Charging port is damaged'));
insert into qa_values values('revision',public.revise_repair_estimate(gen_random_uuid(),pg_temp.qa_uuid('main'),'1200.00','Part and labor change'));
select is((select current_estimate_revision from public.repair_jobs where id=pg_temp.qa_uuid('main')),2,'Estimate revision advances the immutable revision number');
select throws_ok(format('select public.set_repair_job_status(gen_random_uuid(),%L,''in_progress'','''')',pg_temp.qa_uuid('main')),'P0001','ESTIMATE_APPROVAL_REQUIRED','Workshop work cannot continue on an unapproved estimate');
insert into qa_values values('approval',public.approve_repair_estimate(gen_random_uuid(),pg_temp.qa_uuid('main'),2,'phone',true));
select is((select approved_estimate_revision from public.repair_jobs where id=pg_temp.qa_uuid('main')),2,'Approval records the exact current estimate revision');
insert into qa_values values('deposit',public.collect_repair_deposit(gen_random_uuid(),pg_temp.qa_uuid('main'),'200.00',(select id from public.payment_methods where name='Bank Transfer'),'QA-PH6-DEPOSIT','Phase 6 rollback test'));
select is(((select data->'payment'->>'amount' from qa_values where key='deposit'))::numeric,200::numeric,'Deposit is posted through the existing receivables ledger');
select throws_ok(format('select public.collect_repair_deposit(gen_random_uuid(),%L,''1001.00'',%L)',pg_temp.qa_uuid('main'),(select id from public.payment_methods where name='Bank Transfer')),'P0001','DEPOSIT_EXCEEDS_ESTIMATE','Deposits cannot exceed the approved estimate');
select public.set_repair_job_status(gen_random_uuid(),pg_temp.qa_uuid('main'),'in_progress','');
insert into qa_values values('issued',public.issue_repair_part(gen_random_uuid(),pg_temp.qa_uuid('main'),'00000000-0000-0000-0000-000000000101',1,'200.00'));
select is((select qty from public.stock_balances where product_id='00000000-0000-0000-0000-000000000101' and bucket='sellable'),9,'Part issue reduces sellable stock exactly once');
select is((select qty from public.wip_balances where reference_id=pg_temp.qa_uuid('main') and product_id='00000000-0000-0000-0000-000000000101'),1,'Part issue records the part in WIP');
select public.record_repair_part_disposition(gen_random_uuid(),pg_temp.qa_uuid('issued'),'installed',1,'Installed in the device');
select public.set_repair_job_status(gen_random_uuid(),pg_temp.qa_uuid('main'),'ready_for_collection','');
insert into qa_values values('invoice',public.create_repair_invoice(gen_random_uuid(),pg_temp.qa_uuid('main'),'500.00',90));
select is(((select data->>'total' from qa_values where key='invoice'))::numeric,700::numeric,'Repair invoice combines labor and installed part price');
select is(((select data->>'deposits_applied' from qa_values where key='invoice'))::numeric,200::numeric,'Invoice applies the job deposit once');
select is(((select data->>'amount_due' from qa_values where key='invoice'))::numeric,500::numeric,'Invoice balance matches the unpaid amount');
select is((select qty from public.wip_balances where reference_id=pg_temp.qa_uuid('main') and product_id='00000000-0000-0000-0000-000000000101'),0,'Final invoice clears WIP once');
select is((public.get_repair_finance(pg_temp.qa_uuid('main'))->'invoice'->>'recognized_cost')::numeric,50::numeric,'Owner finance projection contains exact recognized cost');
select ok((public.get_repair_job(pg_temp.qa_uuid('main'))->'events') @> '[{"details":{"parts_cost":"50.00"}}]'::jsonb,'Owner timeline includes the cost event');
insert into qa_values values('payment',public.collect_repair_payment(gen_random_uuid(),pg_temp.qa_uuid('main'),'500.00',(select id from public.payment_methods where name='Bank Transfer'),'QA-PH6-BALANCE','Phase 6 rollback test'));
select is(((select data->>'amount_due' from qa_values where key='payment'))::numeric,0::numeric,'Existing payment workflow settles the repair balance');
select public.deliver_repair_job(gen_random_uuid(),pg_temp.qa_uuid('main'),'QA delivery');
select is((select status from public.repair_jobs where id=pg_temp.qa_uuid('main')),'delivered','Device can be delivered after its balance is paid');

insert into qa_values values('claim',public.create_repair_warranty_claim(gen_random_uuid(),'repair',pg_temp.qa_text('invoice','document_id')::uuid,null,pg_temp.qa_uuid('main'),'Test Brand','Test Model',null,'Warranty display check', '00000000-0000-0000-0000-000000000012',(now() at time zone 'Asia/Karachi')::date+5,true));
insert into qa_values values('claim_job',jsonb_build_object('id',pg_temp.qa_text('claim','job_id')));
select ok(jsonb_array_length(public.get_repair_warranty_sources('')->'sources')>0,'Completed repair warranty appears among covered sources');
select is(pg_temp.qa_uuid('claim_job'),(select id from public.repair_jobs where warranty_claim_id=(select (data->>'claim_id')::uuid from qa_values where key='claim')),'Warranty claim creates a linked repair job');
select public.save_repair_diagnosis(gen_random_uuid(),pg_temp.qa_uuid('claim_job'),'Covered display defect confirmed');
select public.set_repair_job_status(gen_random_uuid(),pg_temp.qa_uuid('claim_job'),'in_progress','');
insert into qa_values values('warranty_part',public.issue_repair_part(gen_random_uuid(),pg_temp.qa_uuid('claim_job'),'00000000-0000-0000-0000-000000000101',1,'0'));
select is(((select data->>'customer_unit_price' from qa_values where key='warranty_part'))::numeric,0::numeric,'Warranty replacement part is free to the customer');
select public.record_repair_part_disposition(gen_random_uuid(),pg_temp.qa_uuid('warranty_part'),'installed',1,'Warranty replacement installed');
select public.set_repair_job_status(gen_random_uuid(),pg_temp.qa_uuid('claim_job'),'ready_for_collection','');
select throws_ok(format('insert into public.repair_invoices(document_id,job_id,labor_amount,parts_amount,total,warranty_days,created_by) values(%L,%L,1,0,1,0,%L)',pg_temp.qa_text('invoice','document_id')::uuid,pg_temp.qa_uuid('claim_job'),'00000000-0000-0000-0000-000000000011'),'P0001','WARRANTY_REPAIR_NO_CHARGE','Warranty claims cannot create a paid invoice');
insert into qa_values values('warranty_done',public.complete_repair_warranty(gen_random_uuid(),pg_temp.qa_uuid('claim_job'),'Covered repair completed'));
select is(pg_temp.qa_text('warranty_done','amount_charged'),'0.00','Warranty completion charges nothing');
select is((select status from public.repair_jobs where id=pg_temp.qa_uuid('claim_job')),'delivered','No-charge warranty completion closes the job');

insert into qa_values values('credit_payload',jsonb_build_object('customer',jsonb_build_object('name','QA Phase 6 Credit Customer','mobile','03011234567'),'alternate_mobile','','device_brand','Test Brand','device_model','Credit Model','device_imei',null,'device_condition','used_good','accessories','[]'::jsonb,'issue_tags',jsonb_build_array('other'),'issue_description','Credit cancellation fixture','estimate','300.00','promised_date',(now() at time zone 'Asia/Karachi')::date+5,'assigned_technician_id','00000000-0000-0000-0000-000000000012','customer_consent',true));
insert into qa_values values('credit_job',public.create_repair_intake(gen_random_uuid(),(select data from qa_values where key='credit_payload')));
select public.collect_repair_deposit(gen_random_uuid(),pg_temp.qa_uuid('credit_job'),'100.00',(select id from public.payment_methods where name='Bank Transfer'),'QA-PH6-CREDIT','Phase 6 rollback test');
insert into qa_values values('credit_cancel',public.cancel_repair_job(gen_random_uuid(),pg_temp.qa_uuid('credit_job'),'Customer cancelled','credit',null));
select is(((select data->>'credit_released' from qa_values where key='credit_cancel'))::numeric,100::numeric,'Cancellation can release a deposit as customer credit');
select is((public.get_repair_finance(pg_temp.qa_uuid('credit_job'))->'deposits'->0->>'released_as_credit')::boolean,true,'Released deposit is marked as customer credit');

insert into qa_values values('refund_payload',jsonb_build_object('customer',jsonb_build_object('name','QA Phase 6 Refund Customer','mobile','03021234567'),'alternate_mobile','','device_brand','Test Brand','device_model','Refund Model','device_imei',null,'device_condition','used_good','accessories','[]'::jsonb,'issue_tags',jsonb_build_array('other'),'issue_description','Refund cancellation fixture','estimate','300.00','promised_date',(now() at time zone 'Asia/Karachi')::date+5,'assigned_technician_id','00000000-0000-0000-0000-000000000012','customer_consent',true));
insert into qa_values values('refund_job',public.create_repair_intake(gen_random_uuid(),(select data from qa_values where key='refund_payload')));
select public.collect_repair_deposit(gen_random_uuid(),pg_temp.qa_uuid('refund_job'),'80.00',(select id from public.payment_methods where name='Bank Transfer'),'QA-PH6-REFUND','Phase 6 rollback test');
insert into qa_values values('refund_cancel',public.cancel_repair_job(gen_random_uuid(),pg_temp.qa_uuid('refund_job'),'Customer cancelled','refund',(select id from public.payment_methods where name='Bank Transfer')));
select is(((select data->>'refunded' from qa_values where key='refund_cancel'))::numeric,80::numeric,'Cancellation can refund a deposit through the existing refund ledger');

insert into public.repair_job_photos(job_id,path,kind,created_by) values(pg_temp.qa_uuid('main'),format('jobs/%s/%s.jpg',pg_temp.qa_uuid('main'),'00000000-0000-0000-0000-000000000099'),'condition','00000000-0000-0000-0000-000000000011');
select set_config('request.jwt.claims','{"sub":"00000000-0000-0000-0000-000000000012","role":"authenticated"}',true);
insert into qa_values values('tech_main',public.get_repair_job(pg_temp.qa_uuid('main')));
insert into qa_values values('tech_warranty',public.get_repair_job(pg_temp.qa_uuid('claim_job')));
select is((select data->'owner_costs' from qa_values where key='tech_main'),'null'::jsonb,'Technician cannot read Owner WIP costs');
select ok(not ((select data->'events' from qa_values where key='tech_main') @> '[{"details":{"parts_cost":"50.00"}}]'::jsonb),'Technician timeline hides repair parts cost');
select ok(not ((select data->'events' from qa_values where key='tech_warranty') @> '[{"details":{"recognized_cost":"50.00"}}]'::jsonb),'Technician timeline hides warranty cost');
select ok(private.can_upload_repair_photo(format('jobs/%s/%s.jpg',pg_temp.qa_uuid('main'),'00000000-0000-0000-0000-000000000098')),'Assigned technician can upload a job-scoped photo');
select ok(public.can_download_repair_photo(format('jobs/%s/%s.jpg',pg_temp.qa_uuid('main'),'00000000-0000-0000-0000-000000000099')),'Assigned technician can download the linked private photo');
select set_config('request.jwt.claims','{"sub":"00000000-0000-0000-0000-000000000013","role":"authenticated"}',true);
select throws_ok(format('select public.get_repair_job(%L)',pg_temp.qa_uuid('main')),'P0001','PERMISSION_DENIED','Unassigned technician cannot read another job');
select ok(not private.can_upload_repair_photo(format('jobs/%s/%s.jpg',pg_temp.qa_uuid('main'),'00000000-0000-0000-0000-000000000097')),'Unassigned technician cannot upload a job photo');
select ok(not public.can_download_repair_photo(format('jobs/%s/%s.jpg',pg_temp.qa_uuid('main'),'00000000-0000-0000-0000-000000000099')),'Unassigned technician cannot download another job photo');
select ok(not has_table_privilege('authenticated','public.repair_job_events','select'),'Direct repair-event reads are revoked; staff use the cost-filtered projection');

select * from finish();
rollback;
