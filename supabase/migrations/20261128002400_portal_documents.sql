alter table compliance_work.documents
  add column category text check (char_length(btrim(category)) between 1 and 80),
  add column description text check (char_length(description) <= 2000);

create table compliance_work.document_portal_comments (
  id uuid primary key,
  document_id uuid not null references compliance_work.documents(id),
  engagement_id uuid references public.client_engagements(id),
  author_id uuid not null references auth.users(id),
  message text not null check (char_length(btrim(message)) between 1 and 2000),
  created_at timestamptz not null default statement_timestamp()
);
create index document_portal_comments_by_document
  on compliance_work.document_portal_comments(document_id, created_at, id);

create table compliance_work.document_request_files (
  document_id uuid primary key references compliance_work.documents(id),
  request_id uuid not null references compliance_work.document_requests(id)
);
create index document_request_files_by_request on compliance_work.document_request_files(request_id);
alter table compliance_work.document_portal_comments enable row level security;
alter table compliance_work.document_request_files enable row level security;
revoke all on compliance_work.document_portal_comments, compliance_work.document_request_files
  from public, anon, authenticated, service_role;

create function compliance_work.portal_document_visible(
  actor_id uuid, workspace_id uuid, engagement_id uuid, target_document uuid
)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select from compliance_work.documents as document
    where document.id = target_document
      and compliance_work.latest_uploaded_document_version(document.id) is not null
      and case when engagement_id is null then document.organisation_id = workspace_id
        and compliance_work.can_upload_client_document(actor_id, workspace_id, document.legal_entity_id)
      else exists (
        select from compliance_work.firm_document_entities(actor_id, workspace_id, engagement_id) as scope
        where scope.client_id = document.organisation_id and scope.entity_id = document.legal_entity_id
      ) end
  );
$$;

create function compliance_work.portal_document_editable(actor_id uuid, workspace_id uuid, target_document uuid)
returns boolean language sql stable set search_path = '' as $$
  select compliance_work.portal_document_visible(actor_id, workspace_id, null, target_document)
    and (
      exists (select from public.memberships as member where member.organisation_id = workspace_id
        and member.user_id = actor_id and member.role = 'client_owner' and member.revoked_at is null)
      or exists (select from compliance_work.document_versions as version
        where version.id = compliance_work.latest_uploaded_document_version(target_document)
          and version.uploaded_by = actor_id)
    );
$$;

create function public.prepare_portal_document_upload(
  actor_id uuid, workspace_id uuid, entity_id uuid, request_id uuid,
  reporting_start date, reporting_end date, filename text, mime_type text, file_size bigint,
  category text, description text, linked_request_id uuid
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  grant_data jsonb;
  target_document uuid;
  document_row compliance_work.documents;
  existing_request uuid;
begin
  category := nullif(btrim(category, E' \t\r\n'), '');
  description := nullif(btrim(description, E' \t\r\n'), '');
  if char_length(category) > 80 or char_length(description) > 2000 then
    raise sqlstate 'PT400' using message = 'Document details exceed the allowed length';
  end if;

  grant_data := public.prepare_client_document_upload(
    actor_id, workspace_id, entity_id, request_id, reporting_start, reporting_end, filename, mime_type, file_size
  );
  target_document := (grant_data ->> 'document_id')::uuid;
  select * into document_row from compliance_work.documents where id = target_document for update;
  select link.request_id into existing_request
  from compliance_work.document_request_files as link where link.document_id = target_document;

  if compliance_work.latest_uploaded_document_version(target_document) is not null then
    if existing_request is distinct from linked_request_id then
      raise sqlstate 'PT409' using message = 'This upload already belongs to a different request';
    end if;
    return grant_data;
  end if;

  if existing_request is not null and existing_request is distinct from linked_request_id then
    raise sqlstate 'PT409' using message = 'This upload already belongs to a different request';
  end if;
  if linked_request_id is not null and existing_request is null then
    perform 1 from compliance_work.document_requests as request
    join public.client_engagement_scopes as scope on scope.id = request.scope_id
    where request.id = linked_request_id and request.completed_at is null
      and scope.client_organisation_id = workspace_id and scope.legal_entity_id = entity_id
    for share of request;
    if not found then raise sqlstate 'PT404' using message = 'The open request is unavailable for this entity'; end if;
    insert into compliance_work.document_request_files (document_id, request_id)
    values (target_document, linked_request_id);
  end if;
  if (document_row.category, document_row.description) is distinct from (category, description) then
    update compliance_work.documents set category = prepare_portal_document_upload.category,
      description = prepare_portal_document_upload.description where id = target_document;
  end if;
  return grant_data;
end;
$$;

create function public.edit_portal_document(
  actor_id uuid, workspace_id uuid, target_document uuid, category text, description text,
  reporting_start date, reporting_end date
)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if not compliance_work.portal_document_editable(actor_id, workspace_id, target_document) then
    raise sqlstate 'PT404' using message = 'Document is unavailable for editing';
  end if;
  category := nullif(btrim(category, E' \t\r\n'), '');
  description := nullif(btrim(description, E' \t\r\n'), '');
  if char_length(category) > 80 or char_length(description) > 2000
    or reporting_start is null or reporting_end is null
    or not isfinite(reporting_start) or not isfinite(reporting_end) or reporting_start > reporting_end then
    raise sqlstate 'PT400' using message = 'Enter valid document details and reporting dates';
  end if;
  update compliance_work.documents as document
  set category = edit_portal_document.category, description = edit_portal_document.description,
    period_start = reporting_start, period_end = reporting_end
  where document.id = target_document
    and (document.category, document.description, document.period_start, document.period_end)
      is distinct from (edit_portal_document.category, edit_portal_document.description, reporting_start, reporting_end);
  if found then
    insert into cms_audit.audit_logs (actor_user_id, actor_database_role, organisation_id, table_name, operation, after_state)
    values (actor_id, 'service_role', workspace_id, 'compliance_work.documents', 'UPDATE',
      jsonb_build_object('id', target_document, 'action', 'metadata_updated'));
  end if;
  return true;
end;
$$;

create function public.add_portal_document_comment(
  actor_id uuid, workspace_id uuid, engagement_id uuid, target_document uuid, comment_id uuid, message text
)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if not compliance_work.portal_document_visible(actor_id, workspace_id, engagement_id, target_document) then
    raise sqlstate 'PT404' using message = 'Document is unavailable';
  end if;
  message := nullif(btrim(message, E' \t\r\n'), '');
  if comment_id is null or message is null or char_length(message) > 2000 then
    raise sqlstate 'PT400' using message = 'Enter a document comment';
  end if;
  insert into compliance_work.document_portal_comments (id, document_id, engagement_id, author_id, message)
  values (comment_id, target_document, engagement_id, actor_id, message) on conflict (id) do nothing;
  if not found and not exists (select from compliance_work.document_portal_comments as comment
    where comment.id = comment_id and comment.document_id = target_document
      and comment.engagement_id is not distinct from add_portal_document_comment.engagement_id
      and comment.author_id = actor_id and comment.message = add_portal_document_comment.message) then
    raise sqlstate 'PT409' using message = 'Comment identifier already used';
  end if;
  return true;
end;
$$;

create function public.read_portal_document_timeline(
  actor_id uuid, workspace_id uuid, engagement_id uuid, target_document uuid
)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not compliance_work.portal_document_visible(actor_id, workspace_id, engagement_id, target_document) then
    raise sqlstate 'PT404' using message = 'Document is unavailable';
  end if;
  return jsonb_build_object(
    'can_edit', engagement_id is null and compliance_work.portal_document_editable(actor_id, workspace_id, target_document),
    'versions', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', version.id, 'number', version.version_number, 'filename', version.original_filename,
        'uploaded_at', version.uploaded_at, 'scan_status', case
          when version.scan_status = 'clean' and not compliance_work.scanned_object_matches(version) then 'unavailable'
          else version.scan_status end,
        'reviewed_at', coalesce(client_review.reviewed_at, firm_review.reviewed_at),
        'decision', coalesce(client_review.decision, firm_review.decision),
        'reason', coalesce(client_review.reason, firm_review.reason)
      ) order by version.version_number desc)
      from compliance_work.document_versions as version
      left join compliance_work.document_reviews as client_review
        on client_review.version_id = version.id and engagement_id is null
      left join compliance_work.firm_document_reviews as firm_review
        on firm_review.version_id = version.id and firm_review.engagement_id = read_portal_document_timeline.engagement_id
      where version.document_id = target_document and version.uploaded_at is not null
    ), '[]'::jsonb),
    'comments', coalesce((
      select jsonb_agg(jsonb_build_object('id', comment.id, 'message', comment.message,
        'author_side', case when comment.engagement_id is null then 'client' else 'firm' end,
        'mine', comment.author_id = actor_id, 'created_at', comment.created_at)
        order by comment.created_at, comment.id)
      from compliance_work.document_portal_comments as comment
      where comment.document_id = target_document
        and (read_portal_document_timeline.engagement_id is null or comment.engagement_id is null
          or comment.engagement_id = read_portal_document_timeline.engagement_id)
    ), '[]'::jsonb),
    'edits', coalesce((
      select jsonb_agg(event.occurred_at order by event.occurred_at desc)
      from cms_audit.audit_logs as event
      where event.table_name = 'compliance_work.documents' and event.operation = 'UPDATE'
        and event.after_state @> jsonb_build_object('id', target_document, 'action', 'metadata_updated')
    ), '[]'::jsonb)
  );
end;
$$;

revoke all on function
  compliance_work.portal_document_visible(uuid,uuid,uuid,uuid),
  compliance_work.portal_document_editable(uuid,uuid,uuid),
  public.prepare_portal_document_upload(uuid,uuid,uuid,uuid,date,date,text,text,bigint,text,text,uuid),
  public.edit_portal_document(uuid,uuid,uuid,text,text,date,date),
  public.add_portal_document_comment(uuid,uuid,uuid,uuid,uuid,text),
  public.read_portal_document_timeline(uuid,uuid,uuid,uuid)
  from public, anon, authenticated, service_role;
grant execute on function
  public.prepare_portal_document_upload(uuid,uuid,uuid,uuid,date,date,text,text,bigint,text,text,uuid),
  public.edit_portal_document(uuid,uuid,uuid,text,text,date,date),
  public.add_portal_document_comment(uuid,uuid,uuid,uuid,uuid,text),
  public.read_portal_document_timeline(uuid,uuid,uuid,uuid)
  to service_role;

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
        entity.id as entity_id, entity.name as entity_name, document.period_start, document.period_end,
        document.category, document.description, version.size_bytes,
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
          or strpos(lower(version.original_filename), lower(search)) > 0
          or strpos(lower(document.category), lower(search)) > 0)
        and (list_client_documents.period_start is null or document.period_end >= list_client_documents.period_start)
        and (list_client_documents.period_end is null or document.period_start <= list_client_documents.period_end)
      order by version.uploaded_at desc, version.id desc
      limit 31 offset page_offset
    ) as item
  );
end;
$$;

create or replace function public.list_firm_documents(
  actor_id uuid, workspace_id uuid, engagement_id uuid,
  search text, period_start date, period_end date, page_offset integer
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

  if not exists (select 1 from compliance_work.firm_document_entities(actor_id, workspace_id, engagement_id)) then
    raise sqlstate 'PT404' using message = 'Document access is unavailable for this engagement';
  end if;

  return (
    select coalesce(jsonb_agg(to_jsonb(item) order by item.uploaded_at desc, item.version_id desc), '[]'::jsonb)
    from (
      select document.id as document_id, version.id as version_id, version.version_number,
        (version.id = compliance_work.latest_uploaded_document_version(document.id)) as is_current,
        entity.id as entity_id, entity.name as entity_name, document.period_start, document.period_end,
        document.category, document.description, version.size_bytes,
        version.original_filename as filename, version.uploaded_at,
        case when version.scan_status = 'clean' and not compliance_work.scanned_object_matches(version)
          then 'unavailable' else version.scan_status end as scan_status,
        review.decision, review.reason, review.reviewed_at,
        (version.scan_status = 'clean' and review.version_id is null and version.uploaded_by <> actor_id
          and compliance_work.scanned_object_matches(version)) as can_review
      from compliance_work.firm_document_entities(actor_id, workspace_id, engagement_id) as scope
      join compliance_work.documents as document
        on document.organisation_id = scope.client_id and document.legal_entity_id = scope.entity_id
      join public.legal_entities as entity on entity.id = document.legal_entity_id
      join compliance_work.document_versions as version on version.document_id = document.id
      left join compliance_work.firm_document_reviews as review
        on review.version_id = version.id and review.engagement_id = list_firm_documents.engagement_id
      where version.uploaded_at is not null
        and (search is null or search = '' or document.id::text = lower(search)
          or strpos(lower(version.original_filename), lower(search)) > 0
          or strpos(lower(document.category), lower(search)) > 0)
        and (list_firm_documents.period_start is null or document.period_end >= list_firm_documents.period_start)
        and (list_firm_documents.period_end is null or document.period_start <= list_firm_documents.period_end)
      order by version.uploaded_at desc, version.id desc
      limit 31 offset page_offset
    ) as item
  );
end;
$$;

create or replace function public.list_document_requests(actor_id uuid, workspace_id uuid, engagement_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with scopes as (
    select scope.id, entity.id as entity_id, entity.name as entity_name, firm.name as firm_name,
      client.id as client_id, client.name as client_name
    from compliance_work.document_request_scopes(actor_id, workspace_id, engagement_id) as scope
    join public.legal_entities as entity on entity.id = scope.legal_entity_id
    join public.organisations as firm on firm.id = scope.firm_organisation_id
    join public.organisations as client on client.id = scope.client_organisation_id
  )
  select jsonb_build_object(
    'entities', coalesce((
      select jsonb_agg(jsonb_build_object('id', entity_id, 'name', entity_name) order by entity_name, entity_id)
      from scopes where engagement_id is not null
    ), '[]'::jsonb),
    'requests', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', request.id, 'entity_id', scope.entity_id, 'entity_name', scope.entity_name,
        'client_id', scope.client_id, 'client_name', scope.client_name, 'firm_name', scope.firm_name,
        'title', coalesce(request.title, left(regexp_replace(request.instructions, '[[:space:]]+', ' ', 'g'), 140)),
        'category', request.category, 'priority', request.priority, 'repeat_monthly', request.repeat_monthly,
        'files', coalesce((
          select jsonb_agg(jsonb_build_object('id', document.id, 'filename', version.original_filename) order by document.id)
          from compliance_work.document_request_files as link
          join compliance_work.documents as document on document.id = link.document_id
          join compliance_work.document_versions as version
            on version.id = compliance_work.latest_uploaded_document_version(document.id)
          where link.request_id = request.id
        ), '[]'::jsonb),
        'instructions', request.instructions, 'created_at', request.created_at,
        'completed_at', request.completed_at, 'due_on', request.due_on, 'comments', coalesce((
          select jsonb_agg(jsonb_build_object('id', comment.id, 'author_side', comment.author_side,
            'message', comment.message, 'created_at', comment.created_at) order by comment.created_at, comment.id)
          from compliance_work.document_request_comments as comment where comment.request_id = request.id
        ), '[]'::jsonb)
      ) order by request.completed_at is not null, request.created_at desc, request.id)
      from compliance_work.document_requests as request join scopes as scope on scope.id = request.scope_id
    ), '[]'::jsonb)
  );
$$;
