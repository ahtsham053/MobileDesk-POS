-- Phase 8: Owner-triggered business-data export. This is not a database snapshot.

create function public.export_business_data()
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 t record;table_rows jsonb;v_data jsonb:='{}'::jsonb;v_counts jsonb:='{}'::jsonb;
 v_export jsonb;v_bytes integer;v_key text;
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
 values(auth.uid(),'data.export_generated','business-data',jsonb_build_object('table_count',jsonb_object_length(v_counts),'bytes',v_bytes));
 return v_export;
end$$;

create function public.get_data_export_history()
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare history jsonb;
begin
 perform private.require_owner();
 select coalesce(jsonb_agg(x.row_data order by x.event_id desc),'[]'::jsonb) into history
 from (
  select a.id event_id,jsonb_build_object('created_at',a.created_at,'actor',s.full_name,'table_count',a.details->'table_count','bytes',a.details->'bytes') row_data
  from private.audit_events a left join public.staff s on s.id=a.actor_id
  where a.event='data.export_generated' order by a.id desc limit 10
 ) x;
 return history;
end$$;

revoke all on function public.export_business_data(),public.get_data_export_history() from public,anon;
grant execute on function public.export_business_data(),public.get_data_export_history() to authenticated;
