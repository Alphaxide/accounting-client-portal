insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'compliance-evidence',
  'compliance-evidence',
  false,
  50 * 1024 * 1024,
  array[
    'application/pdf',
    'application/msword',
    'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'application/vnd.ms-excel',
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'text/csv',
    'image/jpeg',
    'image/png'
  ]
);

-- Evidence transfers go through scoped, server-issued grants. Keep this
-- restriction in place even if another bucket gets a broad permissive policy.
create policy compliance_evidence_restrict_direct_access
  on storage.objects as restrictive
  for all to anon, authenticated
  using (bucket_id <> 'compliance-evidence')
  with check (bucket_id <> 'compliance-evidence');
