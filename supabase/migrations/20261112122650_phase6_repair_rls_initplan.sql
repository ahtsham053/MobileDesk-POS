-- Evaluate the caller identity once per request in the repair row filters.
drop policy repair_jobs_read on public.repair_jobs;
create policy repair_jobs_read on public.repair_jobs for select to authenticated
using ((select private.has_permission('repair.intake')) or ((select private.has_permission('repair.work')) and assigned_technician_id=(select auth.uid())));

drop policy repair_job_events_read on public.repair_job_events;
create policy repair_job_events_read on public.repair_job_events for select to authenticated
using (exists(select 1 from public.repair_jobs j where j.id=job_id and ((select private.has_permission('repair.intake')) or ((select private.has_permission('repair.work')) and j.assigned_technician_id=(select auth.uid())))));
