alter table compliance_work.document_versions
  add column upload_request_id uuid,
  add column content_type text,
  add column size_bytes bigint check (size_bytes > 0),
  add column uploaded_at timestamptz;

create unique index document_versions_upload_request
  on compliance_work.document_versions (organisation_id, uploaded_by, upload_request_id)
  where upload_request_id is not null;

-- These uploads are entity-wide. A site-only assignment grants no access to
-- the entity's document intake, even when the entity is visible in navigation.
create function compliance_work.can_upload_client_document(actor_id uuid, workspace_id uuid, entity_id uuid)
returns boolean
language sql
stable
set search_path = ''
as $$
  select exists (
    select 1
    from public.legal_entities as entity
    join public.memberships as membership on membership.organisation_id = entity.organisation_id
    where entity.id = entity_id and entity.organisation_id = workspace_id
      and membership.user_id = actor_id and membership.revoked_at is null
      and (
        membership.role = 'client_owner'
        or (membership.role = 'client_accountant' and exists (
          select 1 from public.client_accountant_assignments as assignment
          where assignment.organisation_id = workspace_id and assignment.legal_entity_id = entity_id
            and assignment.user_id = actor_id and assignment.site_id is null and assignment.revoked_at is null
        ))
      )
  );
$$;

revoke all on function compliance_work.can_upload_client_document(uuid, uuid, uuid)
  from public, anon, authenticated, service_role;

create function public.list_client_document_upload_entities(workspace_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', entity.id, 'name', entity.name)
    order by entity.name, entity.id), '[]'::jsonb)
  from public.legal_entities as entity
  where entity.organisation_id = workspace_id
    and compliance_work.can_upload_client_document((select auth.uid()), workspace_id, entity.id);
$$;

revoke all on function public.list_client_document_upload_entities(uuid) from public, anon, authenticated, service_role;
grant execute on function public.list_client_document_upload_entities(uuid) to authenticated;

create function public.prepare_client_document_upload(
  actor_id uuid, workspace_id uuid, entity_id uuid, request_id uuid,
  reporting_start date, reporting_end date, filename text, mime_type text, file_size bigint
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  upload compliance_work.document_versions;
  stored_object storage.objects;
begin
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
    if (upload.original_filename, upload.content_type, upload.size_bytes) is distinct from (filename, mime_type, file_size)
      or not exists (
        select 1 from compliance_work.documents as document
        where document.id = upload.document_id and document.legal_entity_id = entity_id
          and document.period_start = reporting_start and document.period_end = reporting_end
      ) then
      raise sqlstate 'PT409' using message = 'This upload request was already used for different details';
    end if;
  else
    select * into upload from compliance_work.register_document(
      workspace_id, entity_id, reporting_start, reporting_end, filename, actor_id
    );
    update compliance_work.document_versions
      set upload_request_id = request_id, content_type = mime_type, size_bytes = file_size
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

create function public.complete_client_document_upload(actor_id uuid, workspace_id uuid, version_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  upload compliance_work.document_versions;
begin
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
    if not exists (
      select 1 from storage.objects as object
      where object.bucket_id = 'compliance-evidence' and object.name = upload.object_key
        and object.metadata ->> 'size' = upload.size_bytes::text
        and object.metadata ->> 'mimetype' = upload.content_type
    ) then
      raise sqlstate 'PT409' using message = 'Stored file is missing or differs from the registered upload';
    end if;
    update compliance_work.document_versions set uploaded_at = statement_timestamp() where id = upload.id;
  end if;

  return jsonb_build_object('document_id', upload.document_id, 'version_id', upload.id);
end;
$$;

revoke all on function public.prepare_client_document_upload(uuid, uuid, uuid, uuid, date, date, text, text, bigint)
  from public, anon, authenticated, service_role;
revoke all on function public.complete_client_document_upload(uuid, uuid, uuid) from public, anon, authenticated, service_role;
grant execute on function public.prepare_client_document_upload(uuid, uuid, uuid, uuid, date, date, text, text, bigint) to service_role;
grant execute on function public.complete_client_document_upload(uuid, uuid, uuid) to service_role;
