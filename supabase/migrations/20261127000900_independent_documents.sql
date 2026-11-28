create table compliance_work.documents (
  id uuid primary key default gen_random_uuid(),
  organisation_id uuid not null,
  legal_entity_id uuid not null,
  period_start date not null,
  period_end date not null,
  created_at timestamptz not null default now(),
  unique (organisation_id, id),
  foreign key (organisation_id, legal_entity_id) references public.legal_entities (organisation_id, id),
  check (period_end >= period_start)
);

create index documents_by_entity_and_period
  on compliance_work.documents (organisation_id, legal_entity_id, period_start);

create table compliance_work.document_versions (
  id uuid primary key default gen_random_uuid(),
  organisation_id uuid not null,
  document_id uuid not null,
  version_number integer not null check (version_number > 0),
  original_filename text not null check (btrim(original_filename) <> ''),
  uploaded_by uuid not null references auth.users (id),
  object_key text generated always as (
    organisation_id::text || '/' || document_id::text || '/' || id::text
  ) stored,
  created_at timestamptz not null default now(),
  unique (document_id, version_number),
  foreign key (organisation_id, document_id) references compliance_work.documents (organisation_id, id)
);

comment on column compliance_work.document_versions.object_key is
  'Object key relative to the private compliance-evidence bucket.';

alter table compliance_work.documents enable row level security;
alter table compliance_work.document_versions enable row level security;
revoke all on compliance_work.documents, compliance_work.document_versions
  from public, anon, authenticated, service_role;

create function compliance_work.guard_document_version_identity()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'Document version identity and storage path are immutable' using errcode = '23514';
end;
$$;

create trigger guard_document_version_identity
before update on compliance_work.document_versions
for each row when (
  (new.id, new.organisation_id, new.document_id, new.version_number)
  is distinct from (old.id, old.organisation_id, old.document_id, old.version_number)
)
execute function compliance_work.guard_document_version_identity();

revoke all on function compliance_work.guard_document_version_identity() from public, anon, authenticated, service_role;

-- The calling service must authorise the verified actor for this entity before
-- registering an upload or issuing a grant for the returned object key.
create function compliance_work.register_document(
  company_id uuid,
  entity_id uuid,
  reporting_start date,
  reporting_end date,
  filename text,
  uploader_id uuid
)
returns compliance_work.document_versions
language sql
set search_path = ''
as $$
  with document as (
    insert into compliance_work.documents (organisation_id, legal_entity_id, period_start, period_end)
    values (company_id, entity_id, reporting_start, reporting_end)
    returning id, organisation_id
  )
  insert into compliance_work.document_versions (
    organisation_id, document_id, version_number, original_filename, uploaded_by
  )
  select organisation_id, id, 1, filename, uploader_id from document
  returning *;
$$;

create function compliance_work.register_document_replacement(
  company_id uuid,
  target_document_id uuid,
  previous_version_id uuid,
  filename text,
  uploader_id uuid
)
returns compliance_work.document_versions
language plpgsql
set search_path = ''
as $$
declare
  registered compliance_work.document_versions;
begin
  -- The unique version number rejects stale and concurrent replacements
  -- based on the same version. It also stops a retry from creating two files.
  insert into compliance_work.document_versions (
    organisation_id, document_id, version_number, original_filename, uploaded_by
  )
  select previous.organisation_id, previous.document_id, previous.version_number + 1, filename, uploader_id
  from compliance_work.document_versions as previous
  where previous.organisation_id = company_id
    and previous.document_id = target_document_id
    and previous.id = previous_version_id
  returning * into registered;

  if not found then
    raise exception 'Previous document version was not found in this scope' using errcode = '22023';
  end if;
  return registered;
end;
$$;

revoke all on function compliance_work.register_document(uuid, uuid, date, date, text, uuid)
  from public, anon, authenticated, service_role;
revoke all on function compliance_work.register_document_replacement(uuid, uuid, uuid, text, uuid)
  from public, anon, authenticated, service_role;
