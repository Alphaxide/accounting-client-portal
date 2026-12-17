-- Show the firm acceptance of this version without changing the client-side review.
-- For a request response, only the requesting firm can satisfy the request’s file review.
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
        coalesce(kind.name, document.category) as category, document.description, version.size_bytes,
        coalesce(document.document_type_id, request_type.id) as document_type_id, kind.metadata as type_metadata, document.expires_on,
        request_type.id is not null as type_locked,
        version.original_filename as filename, version.uploaded_at,
        case when version.scan_status = 'clean' and not compliance_work.scanned_object_matches(version)
          then 'unavailable' else version.scan_status end as scan_status,
        review.decision, review.reason, review.reviewed_at,
        exists (
          select 1 from compliance_work.firm_document_reviews as firm_review
          where firm_review.version_id = version.id and firm_review.decision = 'approved'
            and (request_type.engagement_id is null or firm_review.engagement_id = request_type.engagement_id)
        ) as firm_accepted,
        (version.scan_status = 'clean' and review.version_id is null
          and compliance_work.scanned_object_matches(version)
          and compliance_work.can_review_client_document(actor_id, workspace_id, version.uploaded_by)) as can_review
      from compliance_work.document_versions as version
      join compliance_work.documents as document on document.id = version.document_id
      left join lateral (
        select linked.document_type_id as id, scope.engagement_id
        from compliance_work.document_request_files as file
        join compliance_work.document_requests as linked on linked.id = file.request_id
        join public.client_engagement_scopes as scope on scope.id = linked.scope_id
        where file.document_id = document.id
      ) as request_type on true
      left join compliance_work.workspace_document_types as kind on kind.id = coalesce(document.document_type_id, request_type.id)
      join public.legal_entities as entity on entity.id = document.legal_entity_id
      left join compliance_work.document_reviews as review on review.version_id = version.id
      where version.organisation_id = workspace_id and version.uploaded_at is not null
        and compliance_work.can_upload_client_document(actor_id, workspace_id, document.legal_entity_id)
        and (search is null or search = '' or document.id::text = lower(search)
          or strpos(lower(version.original_filename), lower(search)) > 0
          or strpos(lower(coalesce(kind.name, document.category)), lower(search)) > 0)
        and (list_client_documents.period_start is null or document.period_end >= list_client_documents.period_start)
        and (list_client_documents.period_end is null or document.period_start <= list_client_documents.period_end)
      order by version.uploaded_at desc, version.id desc
      limit 31 offset page_offset
    ) as item
  );
end;
$$;

-- Keep calendar totals and paginated work lists in sync with portal navigation.
create or replace function compliance_work.workspace_work_items(workspace_id uuid, workspace_kind text, actor_id uuid)
returns table (
  id uuid, kind text, title text, client_id uuid, client_name text, entity_name text,
  due_on date, completed boolean, action_label text, engagement_id uuid, paye boolean
)
language sql stable set search_path = '' as $$
  select instance.id, 'obligation', rule.title, client.id, client.name, entity.name,
    case when isfinite(instance.due_on) then instance.due_on end, instance.status = 'closed',
    case instance.status
      when 'open' then 'Prepare and submit'
      when 'submitted' then 'Awaiting approval'
      when 'approved' then case when pilot.filing is null then 'Approved for filing' else 'Filed, awaiting closure' end
      when 'closed' then 'Closed'
    end, null::uuid, pilot.period_id is not null
  from compliance_work.obligation_instances as instance
  join compliance_library.obligation_versions as rule on rule.id = instance.obligation_version_id
  join public.legal_entities as entity on entity.id = instance.legal_entity_id
  join public.organisations as client on client.id = instance.organisation_id
  left join compliance_work.paye_periods as pilot on pilot.period_id = instance.id
  where workspace_kind = 'client' and instance.organisation_id = workspace_id
    and compliance_work.can_upload_client_document(actor_id, workspace_id, instance.legal_entity_id)

  union all

  select request.id, 'document_request',
    coalesce(request.title, left(regexp_replace(request.instructions, '[[:space:]]+', ' ', 'g'), 140)),
    client.id, client.name, entity.name, request.due_on, request.completed_at is not null,
    case when request.completed_at is not null then 'Request complete'
      when compliance_work.request_has_uploaded_file(request.id) then 'In progress · Files received'
      when workspace_kind = 'client' then 'Respond to request'
      when exists (
        select 1 from compliance_work.document_request_comments as comment
        where comment.request_id = request.id and comment.author_side = 'client'
      ) then 'Client replied'
      else 'Awaiting client response'
    end, case when workspace_kind = 'firm' then scope.engagement_id end, false
  from compliance_work.document_requests as request
  join public.client_engagement_scopes as scope on scope.id = request.scope_id
  join public.legal_entities as entity on entity.id = scope.legal_entity_id
  join public.organisations as client on client.id = scope.client_organisation_id
  where (workspace_kind = 'client' and scope.client_organisation_id = workspace_id
      and compliance_work.can_upload_client_document(actor_id, workspace_id, scope.legal_entity_id))
    or (workspace_kind = 'firm' and scope.firm_organisation_id = workspace_id and scope.allows_document_review
      and engagement_access.has_active_assignment_for(scope.id, actor_id))
  union all
  select objective.id,'objective',objective.title,client.id,client.name,entity.name,objective.due_on,
    objective.completed_at is not null,'Owner · ' || coalesce(compliance_work.delivery_actor_name(objective.owner_id),'Unassigned'),
    scope.engagement_id,false
  from compliance_work.objective_workspaces objective
  join public.client_engagement_scopes scope on scope.id = objective.scope_id
  join public.organisations client on client.id = scope.client_organisation_id
  join public.legal_entities entity on entity.id = scope.legal_entity_id
  where workspace_kind = 'firm' and compliance_work.can_use_objective_scope(scope.id,workspace_id,actor_id)
$$;
