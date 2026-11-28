alter table compliance_work.document_versions
  add column replaces_version_id uuid references compliance_work.document_versions (id);

create function compliance_work.latest_uploaded_document_version(target_document_id uuid)
returns uuid
language sql
stable
set search_path = ''
as $$
  select version.id
  from compliance_work.document_versions as version
  where version.document_id = target_document_id and version.uploaded_at is not null
  order by version.version_number desc limit 1;
$$;

create function compliance_work.prepare_document_upload(
  actor_id uuid, workspace_id uuid, entity_id uuid, request_id uuid,
  reporting_start date, reporting_end date, filename text, mime_type text, file_size bigint, replacement_base uuid
)
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  upload compliance_work.document_versions;
  stored_object storage.objects;
  target compliance_work.documents;
  latest_registered_id uuid;
begin
  if replacement_base is not null then
    select document.* into target
    from compliance_work.document_versions as previous
    join compliance_work.documents as document on document.id = previous.document_id
    where previous.id = replacement_base and previous.organisation_id = workspace_id
      and previous.uploaded_at is not null
      and compliance_work.can_upload_client_document(actor_id, workspace_id, document.legal_entity_id)
    for update of document;
    if not found then
      raise sqlstate 'PT404' using message = 'Document version is unavailable for replacement';
    end if;
    entity_id := target.legal_entity_id;
    reporting_start := target.period_start;
    reporting_end := target.period_end;
  end if;

  if not compliance_work.can_upload_client_document(actor_id, workspace_id, entity_id) then
    raise sqlstate 'PT403' using message = 'Document intake is unavailable in this scope';
  end if;

  if request_id is null or reporting_start is null or reporting_end is null
    or not isfinite(reporting_start) or not isfinite(reporting_end) or reporting_start > reporting_end
    or filename is null or btrim(filename) = '' or char_length(filename) > 255
    or filename ~ '[[:cntrl:]]' or file_size is null or file_size <= 0 or mime_type is null
    or not exists (
      select 1 from storage.buckets
      where id = 'compliance-evidence' and not public
        and file_size <= file_size_limit and mime_type = any(allowed_mime_types)
    ) then
    raise sqlstate 'PT400' using message = 'Invalid document upload details';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(workspace_id::text || actor_id::text || request_id::text, 0));
  select version.* into upload
  from compliance_work.document_versions as version
  where version.organisation_id = workspace_id
    and version.uploaded_by = actor_id and version.upload_request_id = request_id;

  if found then
    if upload.replaces_version_id is distinct from replacement_base
      or (upload.original_filename, upload.content_type, upload.size_bytes) is distinct from (filename, mime_type, file_size)
      or not exists (
        select 1 from compliance_work.documents as document
        where document.id = upload.document_id and document.legal_entity_id = entity_id
          and document.period_start = reporting_start and document.period_end = reporting_end
      ) then
      raise sqlstate 'PT409' using message = 'This upload request was already used for different details';
    end if;
  end if;

  -- Confirmations and replacement preparations lock the same document row.
  -- An abandoned registration never blocks a new attempt from the last uploaded version.
  if replacement_base is not null and upload.uploaded_at is null then
    if replacement_base is distinct from compliance_work.latest_uploaded_document_version(target.id) then
      raise sqlstate 'PT409' using message = 'The document already has a newer uploaded version';
    end if;
  end if;

  if upload.id is null then
    if replacement_base is null then
      select * into upload from compliance_work.register_document(
        workspace_id, entity_id, reporting_start, reporting_end, filename, actor_id
      );
    else
      select version.id into latest_registered_id
      from compliance_work.document_versions as version
      where version.document_id = target.id
      order by version.version_number desc limit 1;

      select * into upload from compliance_work.register_document_replacement(
        workspace_id, target.id, latest_registered_id, filename, actor_id
      );
    end if;
    update compliance_work.document_versions
      set upload_request_id = request_id, content_type = mime_type, size_bytes = file_size,
        replaces_version_id = replacement_base
      where id = upload.id;
  end if;

  select * into stored_object from storage.objects
  where bucket_id = 'compliance-evidence' and name = upload.object_key;
  if upload.uploaded_at is null and found and (
    stored_object.metadata ->> 'size' is distinct from file_size::text
    or stored_object.metadata ->> 'mimetype' is distinct from mime_type
  ) then
    raise sqlstate 'PT409' using message = 'Stored file differs from the registered upload';
  end if;

  return jsonb_build_object('document_id', upload.document_id, 'version_id', upload.id,
    'object_key', upload.object_key, 'ready_to_complete', upload.uploaded_at is not null or found);
end;
$$;

create or replace function public.prepare_client_document_upload(
  actor_id uuid, workspace_id uuid, entity_id uuid, request_id uuid,
  reporting_start date, reporting_end date, filename text, mime_type text, file_size bigint
)
returns jsonb
language sql
security definer
set search_path = ''
as $$
  select compliance_work.prepare_document_upload(
    actor_id, workspace_id, entity_id, request_id, reporting_start, reporting_end, filename, mime_type, file_size, null
  );
$$;

create function public.prepare_client_document_replacement(
  actor_id uuid, workspace_id uuid, previous_version_id uuid, request_id uuid,
  filename text, mime_type text, file_size bigint
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  if previous_version_id is null then
    raise sqlstate 'PT400' using message = 'Choose a document version to replace';
  end if;
  return compliance_work.prepare_document_upload(
    actor_id, workspace_id, null, request_id, null, null, filename, mime_type, file_size, previous_version_id
  );
end;
$$;

create or replace function public.complete_client_document_upload(actor_id uuid, workspace_id uuid, version_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  upload compliance_work.document_versions;
  before_state jsonb;
begin
  perform 1
  from compliance_work.document_versions as version
  join compliance_work.documents as document on document.id = version.document_id
  where version.id = version_id and version.organisation_id = workspace_id
    and version.uploaded_by = actor_id and version.upload_request_id is not null
    and compliance_work.can_upload_client_document(actor_id, workspace_id, document.legal_entity_id)
  for update of document;
  if not found then
    raise sqlstate 'PT404' using message = 'Upload was not found';
  end if;

  select version.* into upload
  from compliance_work.document_versions as version
  join compliance_work.documents as document on document.id = version.document_id
  where version.id = version_id and version.organisation_id = workspace_id and version.uploaded_by = actor_id
    and version.upload_request_id is not null
    and compliance_work.can_upload_client_document(actor_id, workspace_id, document.legal_entity_id)
  for update of version;

  if not found then
    raise sqlstate 'PT404' using message = 'Upload was not found';
  end if;

  if upload.uploaded_at is null then
    if upload.replaces_version_id is not null
      and upload.replaces_version_id is distinct from compliance_work.latest_uploaded_document_version(upload.document_id) then
      raise sqlstate 'PT409' using message = 'The document already has a newer uploaded version';
    end if;
    if not exists (
      select 1 from storage.objects as object
      where object.bucket_id = 'compliance-evidence' and object.name = upload.object_key
        and object.metadata ->> 'size' = upload.size_bytes::text
        and object.metadata ->> 'mimetype' = upload.content_type
    ) then
      raise sqlstate 'PT409' using message = 'Stored file is missing or differs from the registered upload';
    end if;
    if upload.replaces_version_id is not null then
      before_state := to_jsonb(upload);
    end if;
    update compliance_work.document_versions set uploaded_at = statement_timestamp() where id = upload.id
      returning * into upload;
    if before_state is not null then
      insert into cms_audit.audit_logs
        (actor_user_id, actor_database_role, organisation_id, table_name, operation, before_state, after_state)
        values (actor_id, 'service_role', workspace_id, 'compliance_work.document_versions', 'UPDATE', before_state, to_jsonb(upload));
    end if;
  end if;

  return jsonb_build_object('document_id', upload.document_id, 'version_id', upload.id);
end;
$$;

create or replace function public.list_client_documents(
  actor_id uuid, workspace_id uuid, search text, period_start date, period_end date, page_offset integer
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if length(search) > 255 or (period_start is not null and not isfinite(period_start))
    or (period_end is not null and not isfinite(period_end)) or period_start > period_end
    or page_offset is null or page_offset < 0 then
    raise sqlstate 'PT400' using message = 'Invalid document filters';
  end if;

  return (
    select coalesce(jsonb_agg(to_jsonb(item) order by item.uploaded_at desc, item.version_id desc), '[]'::jsonb)
    from (
      select document.id as document_id, version.id as version_id, version.version_number,
        (version.id = compliance_work.latest_uploaded_document_version(document.id)) as is_current,
        entity.name as entity_name, document.period_start, document.period_end,
        version.original_filename as filename, version.uploaded_at,
        case when version.scan_status = 'clean' and not compliance_work.scanned_object_matches(version)
          then 'unavailable' else version.scan_status end as scan_status,
        review.decision, review.reason, review.reviewed_at,
        (version.scan_status = 'clean' and review.version_id is null
          and compliance_work.scanned_object_matches(version)
          and compliance_work.can_review_client_document(actor_id, workspace_id, version.uploaded_by)) as can_review
      from compliance_work.document_versions as version
      join compliance_work.documents as document on document.id = version.document_id
      join public.legal_entities as entity on entity.id = document.legal_entity_id
      left join compliance_work.document_reviews as review on review.version_id = version.id
      where version.organisation_id = workspace_id and version.uploaded_at is not null
        and compliance_work.can_upload_client_document(actor_id, workspace_id, document.legal_entity_id)
        and (search is null or search = '' or document.id::text = lower(search)
          or strpos(lower(version.original_filename), lower(search)) > 0)
        and (list_client_documents.period_start is null or document.period_end >= list_client_documents.period_start)
        and (list_client_documents.period_end is null or document.period_start <= list_client_documents.period_end)
      order by version.uploaded_at desc, version.id desc
      limit 31 offset page_offset
    ) as item
  );
end;
$$;

revoke all on function compliance_work.latest_uploaded_document_version(uuid),
  compliance_work.prepare_document_upload(uuid, uuid, uuid, uuid, date, date, text, text, bigint, uuid),
  public.prepare_client_document_replacement(uuid, uuid, uuid, uuid, text, text, bigint)
from public, anon, authenticated, service_role;

grant execute on function public.prepare_client_document_replacement(uuid, uuid, uuid, uuid, text, text, bigint)
to service_role;
