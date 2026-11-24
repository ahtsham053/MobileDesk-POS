
create extension if not exists pgcrypto with schema extensions;
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
grant usage on schema private to authenticated;
alter default privileges in schema public revoke execute on functions from public, anon, authenticated;
alter default privileges in schema private revoke execute on functions from public, anon, authenticated;
create table public.roles(id text primary key check(id in ('Owner','Cashier','Technician')));
create table public.permissions(key text primary key, description text not null);
create table public.role_permissions(role_id text references public.roles(id), permission_key text references public.permissions(key), primary key(role_id,permission_key));
create table public.staff(id uuid primary key references auth.users(id) on delete restrict, username text not null unique check(username ~ '^[a-z0-9][a-z0-9._-]{2,39}$'), full_name text not null check(length(full_name) between 1 and 100), role_id text not null references public.roles(id), is_active boolean not null default true, created_at timestamptz not null default now());
create index on public.staff(role_id);
create index on public.role_permissions(permission_key);
create table public.settings(id boolean primary key default true check(id), shop_name text not null default 'MobileDesk', address text not null default '', phone text not null default '', receipt_footer text not null default 'Thank you for shopping at MobileDesk.', return_policy text not null default '', inactivity_minutes integer not null default 60 check(inactivity_minutes between 5 and 240), tax_enabled boolean not null default false, tax_name text not null default 'Sales Tax', tax_rate numeric(5,2) not null default 0 check(tax_rate between 0 and 100), tax_inclusive boolean not null default false, round_to_rupee boolean not null default true, updated_at timestamptz not null default now());
create table private.audit_events(id bigint generated always as identity primary key, actor_id uuid references public.staff(id), event text not null, target_id text, details jsonb not null default '{}', created_at timestamptz not null default now());
create index on private.audit_events(actor_id);
create table private.doc_counters(document_type text not null, year integer not null, last_number bigint not null default 0 check(last_number >= 0), primary key(document_type,year));
create table private.idempotency_keys(key uuid primary key, user_id uuid not null references auth.users(id), function_name text not null, request_hash text not null, response jsonb, created_at timestamptz not null default now());
create index on private.idempotency_keys(user_id);
insert into public.roles values ('Owner'),('Cashier'),('Technician');
insert into public.permissions values ('app.access','Access application'),('settings.read','Read shop settings'),('settings.manage','Change settings'),('users.manage','Manage staff and role permissions'),('audit.read','Read audit events'),('used_phone.buy','Submit used phone purchases'),('seller.read','Read seller identity'),('repair.read','Read repair photos'),('repair.write','Upload repair photos');
insert into public.role_permissions select 'Owner',key from public.permissions;
insert into public.role_permissions values ('Cashier','app.access'),('Cashier','settings.read'),('Cashier','used_phone.buy'),('Cashier','repair.read'),('Cashier','repair.write'),('Technician','app.access'),('Technician','repair.read'),('Technician','repair.write');
insert into public.settings(id) values(true);

create function private.current_staff() returns public.staff language sql stable security definer set search_path='' as $$select s from public.staff s where s.id=auth.uid() and s.is_active$$;
create function private.has_permission(key text) returns boolean language sql stable security definer set search_path='' as $$select exists(select 1 from public.staff s join public.role_permissions rp on rp.role_id=s.role_id where s.id=auth.uid() and s.is_active and rp.permission_key=key)$$;
create function private.require_permission(key text) returns void language plpgsql security definer set search_path='' as $$begin if not private.has_permission(key) then raise exception 'PERMISSION_DENIED'; end if; end$$;
create function private.immutable() returns trigger language plpgsql set search_path='' as $$begin raise exception 'IMMUTABLE_RECORD'; end$$;
create trigger audit_immutable before update or delete on private.audit_events for each row execute function private.immutable();
-- Serialize every staff change, including concurrent last-Owner changes.
create function private.protect_owner() returns trigger language plpgsql security definer set search_path='' as $$begin
 perform pg_catalog.pg_advisory_xact_lock(724661);
 if tg_op in ('UPDATE','DELETE') and old.role_id='Owner' and old.is_active then
  if tg_op='DELETE' or not new.is_active or new.role_id<>'Owner' then
   if not exists(select 1 from public.staff where role_id='Owner' and is_active and id<>old.id) then raise exception 'LAST_OWNER'; end if;
  end if;
 end if;
 if tg_op='DELETE' then return old; end if; return new;
end$$;
create trigger protect_last_owner before insert or update or delete on public.staff for each row execute function private.protect_owner();
create function private.next_document_number(p_type text,p_date date default (now() at time zone 'Asia/Karachi')::date) returns text language plpgsql security definer set search_path='' as $$declare n bigint; y integer:=extract(year from p_date);begin
 if p_type not in ('INV','SRN','PO','PUR','PRN','UPP','TIS','SET','REP','RIN','RCP','SPY','REF','ADJ','CNT','EXP','CSH') then raise exception 'INVALID_DOCUMENT_TYPE';end if;
 insert into private.doc_counters values(p_type,y,0) on conflict do nothing;
 update private.doc_counters set last_number=last_number+1 where document_type=p_type and year=y returning last_number into n;
 return p_type||'-'||y||'-'||lpad(n::text,6,'0');end$$;
create function private.idempotency_begin(p_key uuid,p_function text,p_request jsonb) returns jsonb language plpgsql security definer set search_path='' as $$declare r private.idempotency_keys; h text:=encode(extensions.digest(p_request::text,'sha256'),'hex'); begin
 if p_key is null or auth.uid() is null then raise exception 'INVALID_REQUEST';end if;
 insert into private.idempotency_keys(key,user_id,function_name,request_hash) values(p_key,auth.uid(),p_function,h) on conflict do nothing;
 select * into r from private.idempotency_keys where key=p_key for update;
 if r.user_id<>auth.uid() or r.function_name<>p_function or r.request_hash<>h then raise exception 'IDEMPOTENCY_CONFLICT';end if;
 return r.response;end$$;
create function private.idempotency_finish(p_key uuid,p_response jsonb) returns void language sql security definer set search_path='' as $$update private.idempotency_keys set response=p_response where key=p_key and user_id=auth.uid()$$;
create function public.get_session_context() returns jsonb language plpgsql security definer set search_path='' as $$declare s public.staff;begin
 s:=private.current_staff();if s.id is null then raise exception 'STAFF_INACTIVE';end if;
 return jsonb_build_object('staff',to_jsonb(s),'permissions',(select coalesce(jsonb_agg(permission_key),'[]') from public.role_permissions where role_id=s.role_id),'inactivity_minutes',(select inactivity_minutes from public.settings where id));end$$;
create function public.save_settings(p_idempotency_key uuid,p_settings jsonb) returns jsonb language plpgsql security definer set search_path='' as $$declare r jsonb;begin
 perform private.require_permission('settings.manage');r:=private.idempotency_begin(p_idempotency_key,'save_settings',p_settings);if r is not null then return r;end if;
 if coalesce(length(trim(p_settings->>'shop_name')),0) not between 1 and 100 or length(coalesce(p_settings->>'address',''))>500 or length(coalesce(p_settings->>'receipt_footer',''))>500 or length(coalesce(p_settings->>'return_policy',''))>2000 then raise exception 'INVALID_SETTINGS';end if;
 update public.settings set shop_name=trim(p_settings->>'shop_name'),address=coalesce(p_settings->>'address',''),phone=coalesce(p_settings->>'phone',''),receipt_footer=coalesce(p_settings->>'receipt_footer',''),return_policy=coalesce(p_settings->>'return_policy',''),inactivity_minutes=(p_settings->>'inactivity_minutes')::integer,tax_enabled=(p_settings->>'tax_enabled')::boolean,tax_name=coalesce(p_settings->>'tax_name','Sales Tax'),tax_rate=(p_settings->>'tax_rate')::numeric,tax_inclusive=(p_settings->>'tax_inclusive')::boolean,round_to_rupee=(p_settings->>'round_to_rupee')::boolean,updated_at=now() where id;
 insert into private.audit_events(actor_id,event,target_id) values(auth.uid(),'settings.updated','shop');
 select to_jsonb(s) into r from public.settings s where id;perform private.idempotency_finish(p_idempotency_key,r);return r;end$$;
create function public.list_audit_events(p_offset integer default 0) returns setof private.audit_events language plpgsql security definer set search_path='' as $$begin perform private.require_permission('audit.read');if p_offset<0 then raise exception 'INVALID_OFFSET';end if;return query select * from private.audit_events order by id desc limit 50 offset p_offset;end$$;
create function public.record_login() returns void language plpgsql security definer set search_path='' as $$begin perform private.require_permission('app.access');insert into private.audit_events(actor_id,event) values(auth.uid(),'auth.login');end$$;
-- This RPC is exclusively for the verified admin Edge Function, never browser callers.
create function public.admin_staff_change(p_actor uuid,p_target uuid,p_action text,p_data jsonb) returns void language plpgsql security definer set search_path='' as $$declare r text;begin
 perform pg_catalog.pg_advisory_xact_lock(724661);
 if not exists(select 1 from public.staff where id=p_actor and is_active and role_id='Owner') then raise exception 'PERMISSION_DENIED';end if;
 if p_action<>'create' and not exists(select 1 from public.staff where id=p_target) then raise exception 'STAFF_NOT_FOUND';end if;
 if p_action='create' then insert into public.staff(id,username,full_name,role_id) values(p_target,p_data->>'username',p_data->>'full_name',p_data->>'role_id');
 elsif p_action='disable' then update public.staff set is_active=false where id=p_target; if not found then raise exception 'STAFF_NOT_FOUND';end if; delete from auth.sessions where user_id=p_target;
 elsif p_action='enable' then update public.staff set is_active=true where id=p_target;
 elsif p_action='role' then update public.staff set role_id=p_data->>'role_id' where id=p_target;
 elsif p_action='password' then perform 1 from public.staff where id=p_target;
 else raise exception 'INVALID_ACTION';end if;
 insert into private.audit_events(actor_id,event,target_id) values(p_actor,'staff.'||p_action,p_target::text);
end$$;
create function public.set_role_permission(p_role text,p_permission text,p_enabled boolean) returns void language plpgsql security definer set search_path='' as $$begin
 perform private.require_permission('users.manage');
 if p_role='Owner' or p_permission in ('users.manage','seller.read','settings.manage','audit.read') then raise exception 'PROTECTED_PERMISSION';end if;
 if p_enabled then insert into public.role_permissions values(p_role,p_permission) on conflict do nothing;else delete from public.role_permissions where role_id=p_role and permission_key=p_permission;end if;
 insert into private.audit_events(actor_id,event,target_id,details) values(auth.uid(),'permission.updated',p_role,jsonb_build_object('permission',p_permission,'enabled',p_enabled));end$$;
create function public.custom_access_token_hook(event jsonb) returns jsonb language plpgsql stable security definer set search_path='' as $$declare r text;claims jsonb;begin select role_id into r from public.staff where id=(event->>'user_id')::uuid and is_active;claims:=event->'claims';claims:=jsonb_set(claims,'{staff_role}',to_jsonb(coalesce(r,'')));return jsonb_set(event,'{claims}',claims);end$$;

alter table public.roles enable row level security;alter table public.permissions enable row level security;alter table public.role_permissions enable row level security;alter table public.staff enable row level security;alter table public.settings enable row level security;
alter table private.audit_events enable row level security;alter table private.doc_counters enable row level security;alter table private.idempotency_keys enable row level security;
revoke all on all tables in schema public from anon, authenticated;
revoke all on all tables in schema private from anon, authenticated;
grant select on public.roles,public.permissions,public.role_permissions,public.staff,public.settings to authenticated;
create policy roles_read on public.roles for select to authenticated using((select private.has_permission('app.access')));
create policy permissions_read on public.permissions for select to authenticated using((select private.has_permission('users.manage')));
create policy role_permissions_read on public.role_permissions for select to authenticated using((select private.has_permission('users.manage')));
create policy staff_read on public.staff for select to authenticated using((select private.has_permission('users.manage')) or (id=auth.uid() and (select private.has_permission('app.access'))));
create policy settings_read on public.settings for select to authenticated using((select private.has_permission('settings.read')));
revoke execute on all functions in schema public from public,anon,authenticated;
revoke execute on all functions in schema private from public,anon,authenticated;
grant execute on function private.current_staff(),private.has_permission(text) to authenticated;
grant execute on function public.get_session_context(),public.save_settings(uuid,jsonb),public.list_audit_events(integer),public.record_login(),public.set_role_permission(text,text,boolean) to authenticated;
grant execute on function public.admin_staff_change(uuid,uuid,text,jsonb) to service_role;
grant execute on function public.custom_access_token_hook(jsonb) to supabase_auth_admin;

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('seller-documents','seller-documents',false,5242880,array['image/jpeg','image/png','image/webp']),('repair-photos','repair-photos',false,5242880,array['image/jpeg','image/png','image/webp']),('shop-assets','shop-assets',true,2097152,array['image/jpeg','image/png','image/webp']);
-- Operation-aware SELECT permits authenticated downloads but never signed URLs.
create policy seller_download on storage.objects for select to authenticated using(bucket_id='seller-documents' and storage.allow_only_operation('object.get_authenticated') and (select private.has_permission('seller.read')));
create policy seller_upload on storage.objects for insert to authenticated with check(bucket_id='seller-documents' and (storage.foldername(name))[1]='pending' and (storage.foldername(name))[2] ~ '^[0-9a-f-]{36}$' and (select private.has_permission('used_phone.buy')));
create policy repair_select on storage.objects for select to authenticated using(bucket_id='repair-photos' and storage.allow_only_operation('object.get_authenticated') and (select private.has_permission('repair.read')));
create policy repair_insert on storage.objects for insert to authenticated with check(bucket_id='repair-photos' and (select private.has_permission('repair.write')));
create policy logo_write on storage.objects for insert to authenticated with check(bucket_id='shop-assets' and name='logo' and (select private.has_permission('settings.manage')));
create policy logo_update on storage.objects for update to authenticated using(bucket_id='shop-assets' and name='logo' and (select private.has_permission('settings.manage'))) with check(bucket_id='shop-assets' and name='logo' and (select private.has_permission('settings.manage')));

grant all on public.staff to service_role;
