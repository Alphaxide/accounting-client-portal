alter table compliance_work.document_versions
  add column scan_status text not null default 'pending'
    check (scan_status in ('pending', 'clean', 'blocked', 'failed')),
  add column scan_available_at timestamptz not null default now(),
  add column scan_lease uuid,
  add column scan_object_id uuid,
  add column scan_object_version text;

create index document_scan_queue
  on compliance_work.document_versions (scan_available_at, uploaded_at, id)
  where uploaded_at is not null and scan_status in ('pending', 'failed');

create table compliance_work.document_reviews (
  version_id uuid primary key references compliance_work.document_versions (id),
  reviewer_id uuid not null references auth.users (id),
  decision text not null check (decision in ('approved', 'rejected')),
  reason text,
  reviewed_at timestamptz not null default statement_timestamp(),
  check (reason is null or (char_length(reason) <= 1000 and btrim(reason) <> '')),
  check (decision <> 'rejected' or reason is not null)
);

alter table compliance_work.document_reviews enable row level security;
revoke all on compliance_work.document_reviews from public, anon, authenticated, service_role;

create function public.claim_document_scan()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  job compliance_work.document_versions;
  stored storage.objects;
begin
  select version.* into job
  from compliance_work.document_versions as version
  where version.uploaded_at is not null and version.scan_status in ('pending', 'failed')
    and version.scan_available_at <= statement_timestamp()
  order by version.scan_available_at, version.uploaded_at, version.id
  limit 1 for update skip locked;
  if not found then
    return null;
  end if;

  select object.* into stored from storage.objects as object
  where object.bucket_id = 'compliance-evidence' and object.name = job.object_key;

  update compliance_work.document_versions
  set scan_lease = gen_random_uuid(), scan_available_at = statement_timestamp() + interval '5 minutes',
      scan_object_id = stored.id, scan_object_version = stored.version
  where id = job.id
  returning * into job;

  return jsonb_build_object('version_id', job.id, 'lease', job.scan_lease,
    'object_key', job.object_key, 'size_bytes', job.size_bytes);
end;
$$;

create function compliance_work.scanned_object_matches(checked_version compliance_work.document_versions)
returns boolean
language sql
stable
set search_path = ''
as $$
  select exists (
    select 1 from storage.objects as object
    where object.bucket_id = 'compliance-evidence' and object.name = checked_version.object_key
      and object.id = checked_version.scan_object_id
      and object.version is not distinct from checked_version.scan_object_version
      and object.metadata ->> 'size' = checked_version.size_bytes::text
      and object.metadata ->> 'mimetype' = checked_version.content_type
  );
$$;

create function public.finish_document_scan(version_id uuid, lease uuid, verdict text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  job compliance_work.document_versions;
begin
  if verdict is null or verdict not in ('clean', 'blocked', 'failed') then
    raise sqlstate 'PT400' using message = 'Invalid scan verdict';
  end if;
  select version.* into job from compliance_work.document_versions as version
  where version.id = version_id and version.scan_lease = lease
    and version.scan_available_at > statement_timestamp()
  for update;
  if not found then
    return false;
  end if;

  if verdict = 'clean' and not compliance_work.scanned_object_matches(job) then
    verdict := 'failed';
  end if;

  update compliance_work.document_versions
  set scan_lease = null, scan_status = verdict,
      scan_available_at = statement_timestamp() + interval '5 minutes'
  where id = job.id;
  return true;
end;
$$;

create function compliance_work.can_review_client_document(actor_id uuid, workspace_id uuid, uploader_id uuid)
returns boolean
language sql
stable
set search_path = ''
as $$
  select actor_id <> uploader_id and exists (
    select 1 from public.memberships as membership
    where membership.organisation_id = workspace_id and membership.user_id = actor_id
      and membership.role = 'client_owner' and membership.revoked_at is null
  );
$$;

create function public.list_client_documents(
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

create function public.client_document_download_target(actor_id uuid, workspace_id uuid, version_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  target compliance_work.document_versions;
begin
  select version.* into target
  from compliance_work.document_versions as version
  join compliance_work.documents as document on document.id = version.document_id
  where version.id = version_id and version.organisation_id = workspace_id
    and version.uploaded_at is not null
    and compliance_work.can_upload_client_document(actor_id, workspace_id, document.legal_entity_id);
  if not found then
    raise sqlstate 'PT404' using message = 'Document version not found';
  end if;
  if target.scan_status <> 'clean' or not compliance_work.scanned_object_matches(target) then
    raise sqlstate 'PT409' using message = 'Document version is unavailable for download';
  end if;
  return jsonb_build_object('document_id', target.document_id, 'filename', target.original_filename);
end;
$$;

create function public.review_client_document(
  actor_id uuid, workspace_id uuid, version_id uuid, decision text, reason text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  target compliance_work.document_versions;
  reviewed compliance_work.document_reviews;
begin
  select version.* into target from compliance_work.document_versions as version
  where version.id = version_id and version.organisation_id = workspace_id and version.uploaded_at is not null
  for update;
  if not found or not compliance_work.can_review_client_document(actor_id, workspace_id, target.uploaded_by) then
    raise sqlstate 'PT404' using message = 'Document version is unavailable for review';
  end if;
  if target.scan_status <> 'clean' or not compliance_work.scanned_object_matches(target) then
    raise sqlstate 'PT409' using message = 'Review requires a clean document version';
  end if;

  reason := nullif(btrim(reason), '');
  if decision is null or decision not in ('approved', 'rejected') or char_length(reason) > 1000
    or (decision = 'rejected' and reason is null) then
    raise sqlstate 'PT400' using message = 'Invalid review decision or reason';
  end if;

  select review.* into reviewed from compliance_work.document_reviews as review where review.version_id = target.id;
  if found then
    if (reviewed.reviewer_id, reviewed.decision, reviewed.reason) is not distinct from (actor_id, decision, reason) then
      return true;
    end if;
    raise sqlstate 'PT409' using message = 'Document version already reviewed';
  end if;

  insert into compliance_work.document_reviews (version_id, reviewer_id, decision, reason)
    values (target.id, actor_id, decision, reason) returning * into reviewed;
  insert into cms_audit.audit_logs (actor_user_id, actor_database_role, organisation_id, table_name, operation, after_state)
    values (actor_id, 'service_role', workspace_id, 'compliance_work.document_reviews', 'INSERT', to_jsonb(reviewed));
  return true;
end;
$$;

revoke all on function compliance_work.scanned_object_matches(compliance_work.document_versions),
  compliance_work.can_review_client_document(uuid, uuid, uuid)
from public, anon, authenticated, service_role;

revoke all on function public.claim_document_scan(), public.finish_document_scan(uuid, uuid, text),
  public.list_client_documents(uuid, uuid, text, date, date, integer),
  public.client_document_download_target(uuid, uuid, uuid), public.review_client_document(uuid, uuid, uuid, text, text)
from public, anon, authenticated, service_role;

grant execute on function public.claim_document_scan(), public.finish_document_scan(uuid, uuid, text),
  public.list_client_documents(uuid, uuid, text, date, date, integer),
  public.client_document_download_target(uuid, uuid, uuid), public.review_client_document(uuid, uuid, uuid, text, text)
to service_role;
