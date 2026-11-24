alter policy staff_read on public.staff using ((select private.has_permission('users.manage')) or (id=(select auth.uid()) and (select private.has_permission('app.access'))));
create policy logo_select on storage.objects for select to authenticated using(bucket_id='shop-assets' and name='logo' and (select private.has_permission('settings.manage')));
create policy internal_deny_all_audit on private.audit_events for all to authenticated using(false) with check(false);
create policy internal_deny_all_counters on private.doc_counters for all to authenticated using(false) with check(false);
create policy internal_deny_all_idempotency on private.idempotency_keys for all to authenticated using(false) with check(false);
