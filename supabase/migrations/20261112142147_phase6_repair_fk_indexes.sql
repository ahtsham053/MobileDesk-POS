-- Cover the Phase 6 foreign keys used for audit, joins and record cleanup.
create index if not exists repair_diagnoses_created_by_idx on public.repair_diagnoses(created_by);
create index if not exists repair_estimate_approvals_recorded_by_idx on public.repair_estimate_approvals(recorded_by);
create index if not exists repair_estimate_revisions_created_by_idx on public.repair_estimate_revisions(created_by);
create index if not exists repair_invoice_lines_document_idx on public.repair_invoice_lines(document_id);
create index if not exists repair_invoice_lines_part_idx on public.repair_invoice_lines(part_id) where part_id is not null;
create index if not exists repair_invoices_created_by_idx on public.repair_invoices(created_by);
create index if not exists repair_job_parts_issue_movement_idx on public.repair_job_parts(issue_movement_id);
create index if not exists repair_job_parts_issued_by_idx on public.repair_job_parts(issued_by);
create index if not exists repair_job_parts_product_idx on public.repair_job_parts(product_id);
create index if not exists repair_job_parts_wip_movement_idx on public.repair_job_parts(wip_movement_id);
create index if not exists repair_job_photos_created_by_idx on public.repair_job_photos(created_by);
create index if not exists repair_warranty_claims_created_by_idx on public.repair_warranty_claims(created_by);
create index if not exists repair_warranty_claims_original_job_idx on public.repair_warranty_claims(original_job_id) where original_job_id is not null;
create index if not exists repair_warranty_claims_source_document_idx on public.repair_warranty_claims(source_document_id);
create index if not exists repair_warranty_claims_source_line_idx on public.repair_warranty_claims(source_line_id) where source_line_id is not null;
create index if not exists repair_warranty_completions_completed_by_idx on public.repair_warranty_completions(completed_by);
