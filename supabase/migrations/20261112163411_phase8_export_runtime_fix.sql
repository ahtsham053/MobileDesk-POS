-- Count JSON object keys with the supported set-returning function.
create or replace function public.export_business_data()
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 t record;table_rows jsonb;v_data jsonb:='{}'::jsonb;v_counts jsonb:='{}'::jsonb;
 v_export jsonb;v_bytes integer;v_key text;v_table_count integer;
begin
 perform private.require_owner();
 for t in
  select table_schema,table_name
  from information_schema.tables
  where table_schema in ('public','private') and table_type='BASE TABLE'
   and table_name not in ('idempotency_keys','seller_upload_gc')
  order by table_schema,table_name
 loop
  execute format('select coalesce(jsonb_agg(to_jsonb(r)),''[]''::jsonb) from %I.%I r',t.table_schema,t.table_name) into table_rows;
  v_key:=t.table_schema||'.'||t.table_name;
  v_data:=v_data||jsonb_build_object(v_key,table_rows);
  v_counts:=v_counts||jsonb_build_object(v_key,jsonb_array_length(table_rows));
 end loop;
 select count(*) into v_table_count from jsonb_object_keys(v_counts);
 v_export:=jsonb_build_object(
  'format','mobiledesk-business-export-v1',
  'generated_at',now(),
  'project','MobileDesk POS',
  'included_tables',v_counts,
  'records',v_data,
  'excluded',jsonb_build_array('auth.users and authentication secrets','Storage photo binaries','idempotency and upload-cleanup internals')
 );
 v_bytes:=octet_length(v_export::text);
 if v_bytes>8388608 then raise exception 'EXPORT_TOO_LARGE_USE_DASHBOARD';end if;
 insert into private.audit_events(actor_id,event,target_id,details)
 values(auth.uid(),'data.export_generated','business-data',jsonb_build_object('table_count',v_table_count,'bytes',v_bytes));
 return v_export;
end$$;

revoke all on function public.export_business_data() from public,anon;
grant execute on function public.export_business_data() to authenticated;
