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
