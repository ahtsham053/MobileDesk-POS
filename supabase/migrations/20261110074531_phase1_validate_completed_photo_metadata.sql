alter policy seller_upload on storage.objects with check(bucket_id='seller-documents' and (storage.foldername(name))[1]='pending' and (storage.foldername(name))[2] ~ '^[0-9a-f-]{36}$' and (select private.has_permission('used_phone.buy')));
alter policy repair_insert on storage.objects with check(bucket_id='repair-photos' and (select private.has_permission('repair.write')));
create function private.enforce_private_photo_cache() returns trigger language plpgsql set search_path='' as $$begin if new.bucket_id in ('seller-documents','repair-photos') and new.metadata ? 'cacheControl' and new.metadata->>'cacheControl'<>'max-age=0' then raise exception 'PRIVATE_PHOTO_CACHE_MUST_BE_ZERO';end if; return new;end$$;
revoke all on function private.enforce_private_photo_cache() from public,anon,authenticated;
create trigger enforce_private_photo_cache before insert or update on storage.objects for each row execute function private.enforce_private_photo_cache();
