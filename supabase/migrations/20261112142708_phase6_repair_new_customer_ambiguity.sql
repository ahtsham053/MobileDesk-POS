-- Disambiguate the intake phone variable from public.parties.mobile.
create or replace function public.create_repair_intake(p_idempotency_key uuid,p_data jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare result jsonb;request_result jsonb;job_id uuid:=gen_random_uuid();customer_id uuid;tech_id uuid;job_number text;mobile_value text;imei text;device_condition_value text;issues text[];items text[];promised date;estimated numeric(14,2);
begin
 perform private.require_permission('repair.intake');
 if jsonb_typeof(p_data)<>'object' then raise exception 'INVALID_REPAIR_INTAKE';end if;
 result:=private.idempotency_begin(p_idempotency_key,'create_repair_intake',p_data);if result is not null then return result;end if;
 if nullif(trim(p_data->>'party_id'),'') is not null then
  begin customer_id:=(p_data->>'party_id')::uuid;exception when others then raise exception 'CUSTOMER_NOT_FOUND';end;
  if not exists(select 1 from public.parties p join public.party_roles r on r.party_id=p.id and r.role='customer' where p.id=customer_id and p.is_active) then raise exception 'CUSTOMER_NOT_FOUND';end if;
 else
  mobile_value:=trim(coalesce(p_data->'customer'->>'mobile',''));
  if length(trim(coalesce(p_data->'customer'->>'name',''))) not between 1 and 100 or mobile_value !~ '^03[0-9]{2}-?[0-9]{7}$' then raise exception 'INVALID_CUSTOMER';end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('repair-customer:'||regexp_replace(mobile_value,'[^0-9]','','g'),0));
  if exists(select 1 from public.parties p join public.party_roles r on r.party_id=p.id and r.role='customer' where regexp_replace(p.mobile,'[^0-9]','','g')=regexp_replace(mobile_value,'[^0-9]','','g') and p.is_active) then raise exception 'CUSTOMER_ALREADY_EXISTS';end if;
  request_result:=public.save_party(gen_random_uuid(),jsonb_build_object('name',trim(p_data->'customer'->>'name'),'mobile',mobile_value,'roles',jsonb_build_array('customer')));
  customer_id:=(request_result->>'id')::uuid;
 end if;
 begin tech_id:=nullif(p_data->>'assigned_technician_id','')::uuid;exception when others then raise exception 'INVALID_TECHNICIAN';end;
 if tech_id is null or not exists(select 1 from public.staff where id=tech_id and is_active and role_id='Technician') then raise exception 'INVALID_TECHNICIAN';end if;
 if coalesce((p_data->>'customer_consent')::boolean,false) is not true then raise exception 'CUSTOMER_CONSENT_REQUIRED';end if;
 if length(trim(coalesce(p_data->>'device_brand',''))) not between 1 and 80 or length(trim(coalesce(p_data->>'device_model',''))) not between 1 and 100 or length(trim(coalesce(p_data->>'issue_description',''))) not between 1 and 1000 then raise exception 'INVALID_REPAIR_INTAKE';end if;
 imei:=nullif(trim(coalesce(p_data->>'device_imei','')),'');if imei is not null and imei !~ '^[0-9]{15}$' then raise exception 'INVALID_IMEI';end if;
 device_condition_value:=coalesce(p_data->>'device_condition','');if device_condition_value not in ('new','used_good','used_fair','damaged') then raise exception 'INVALID_REPAIR_INTAKE';end if;
 if coalesce(jsonb_typeof(p_data->'issue_tags'),'')<>'array' then raise exception 'INVALID_REPAIR_INTAKE';end if;
 if jsonb_array_length(p_data->'issue_tags') not between 1 and 8 then raise exception 'INVALID_REPAIR_INTAKE';end if;
 select array_agg(distinct value order by value) into issues from jsonb_array_elements_text(p_data->'issue_tags');
 if cardinality(issues)<>jsonb_array_length(p_data->'issue_tags') or exists(select 1 from unnest(issues) x where x not in ('panel','charging_jack','strip','coil','battery','software','other')) then raise exception 'INVALID_REPAIR_INTAKE';end if;
 if coalesce(jsonb_typeof(p_data->'accessories'),'array')<>'array' then raise exception 'INVALID_REPAIR_INTAKE';end if;
 if jsonb_array_length(coalesce(p_data->'accessories','[]'::jsonb))>10 then raise exception 'INVALID_REPAIR_INTAKE';end if;
 select coalesce(array_agg(distinct value order by value),'{}') into items from jsonb_array_elements_text(coalesce(p_data->'accessories','[]'::jsonb));
 if cardinality(items)<>jsonb_array_length(coalesce(p_data->'accessories','[]'::jsonb)) or exists(select 1 from unnest(items) x where x not in ('charger','box','sim_tray','case','other')) then raise exception 'INVALID_REPAIR_INTAKE';end if;
 begin estimated:=private.money(coalesce(p_data->>'estimate','0'),true);promised:=(p_data->>'promised_date')::date;exception when others then raise exception 'INVALID_REPAIR_INTAKE';end;
 if estimated<0 or promised<((now() at time zone 'Asia/Karachi')::date) or promised>((now() at time zone 'Asia/Karachi')::date+365) then raise exception 'INVALID_REPAIR_INTAKE';end if;
 mobile_value:=trim(coalesce(p_data->>'alternate_mobile',''));if mobile_value<>'' and mobile_value !~ '^03[0-9]{2}-?[0-9]{7}$' then raise exception 'INVALID_CUSTOMER';end if;
 job_number:=private.next_document_number('REP');
 insert into public.repair_jobs(id,number,party_id,alternate_mobile,device_brand,device_model,device_imei,device_condition,accessories,issue_tags,issue_description,estimate,promised_date,assigned_technician_id,customer_consent,created_by)
 values(job_id,job_number,customer_id,mobile_value,trim(p_data->>'device_brand'),trim(p_data->>'device_model'),imei,device_condition_value,items,issues,trim(p_data->>'issue_description'),estimated,promised,tech_id,true,auth.uid());
 insert into public.repair_job_events(job_id,event_type,to_status,details,created_by) values(job_id,'received','received',jsonb_build_object('estimate',estimated::text,'technician_id',tech_id),auth.uid());
 insert into private.audit_events(actor_id,event,target_id,details) values(auth.uid(),'repair.intake_created',job_id::text,jsonb_build_object('number',job_number));
 result:=jsonb_build_object('id',job_id,'number',job_number,'status','received');perform private.idempotency_finish(p_idempotency_key,result);return result;
end$$;
revoke all on function public.create_repair_intake(uuid,jsonb) from public,anon,authenticated;
grant execute on function public.create_repair_intake(uuid,jsonb) to authenticated;
