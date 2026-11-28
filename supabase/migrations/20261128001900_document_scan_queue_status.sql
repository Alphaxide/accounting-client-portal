create function public.read_document_scan_queue()
returns jsonb
language sql stable security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'outstanding', count(*),
    'ready', count(*) filter (where scan_available_at <= statement_timestamp()),
    'failed', count(*) filter (where scan_status = 'failed'),
    'oldest_upload_seconds', greatest(0, floor(extract(epoch from statement_timestamp() - min(uploaded_at))))::bigint
  )
  from compliance_work.document_versions
  where uploaded_at is not null and scan_status in ('pending', 'failed');
$$;

revoke all on function public.read_document_scan_queue() from public, anon, authenticated, service_role;
grant execute on function public.read_document_scan_queue() to service_role;
