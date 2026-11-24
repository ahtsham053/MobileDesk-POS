-- Match the generated UUID.extension photo paths using a portable literal-dot class.
alter table public.repair_job_photos drop constraint repair_job_photos_path_check;
alter table public.repair_job_photos add constraint repair_job_photos_path_check
 check(path ~ '^jobs/[0-9a-f-]{36}/[0-9a-f-]{36}[.](jpg|jpeg|png|webp)$');

create or replace function private.can_upload_repair_photo(p_path text)
returns boolean language plpgsql stable security definer set search_path='' as $$
declare job_text text;
begin
 if p_path !~ '^jobs/[0-9a-f-]{36}/[0-9a-f-]{36}[.](jpg|jpeg|png|webp)$' then return false;end if;
 job_text:=split_part(p_path,'/',2);
 return private.can_manage_repair_photo(job_text::uuid);
exception when others then return false;
end$$;
revoke all on function private.can_upload_repair_photo(text) from public,anon,authenticated;
grant execute on function private.can_upload_repair_photo(text) to authenticated;
