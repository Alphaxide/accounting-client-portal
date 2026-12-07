create table compliance_work.objective_additional_evidence (
  item_id uuid not null references compliance_work.objective_workspace_items(id),
  version_id uuid not null references compliance_work.document_versions(id),
  linked_by uuid not null references auth.users(id),
  linked_at timestamptz not null default now(),
  primary key (item_id, version_id)
);
alter table compliance_work.objective_additional_evidence enable row level security;
revoke all on compliance_work.objective_additional_evidence from public, anon, authenticated, service_role;

create function compliance_work.validate_objective_evidence(item compliance_work.objective_workspace_items, target_version uuid, primary_file boolean default true)
returns void language plpgsql set search_path = '' as $$
declare
  objective compliance_work.objective_workspaces;
  doc_type compliance_work.workspace_document_types;
  document compliance_work.documents;
  scope public.client_engagement_scopes;
begin
  select * into strict objective from compliance_work.objective_workspaces where id = item.objective_id;
  select * into strict scope from public.client_engagement_scopes where id = objective.scope_id;
  select * into strict doc_type from compliance_work.workspace_document_types where id = item.type_id;
  select d.* into document
  from compliance_work.documents as d
  join compliance_work.document_versions as v on v.document_id = d.id
  where v.id = target_version and v.uploaded_at is not null
    and d.organisation_id = scope.client_organisation_id and d.legal_entity_id = scope.legal_entity_id;
  if not found then raise sqlstate 'PT404' using message = 'Evidence is unavailable'; end if;
  if document.document_type_id is distinct from item.type_id and not (
    document.document_type_id is null and lower(coalesce(document.category, '')) = lower(doc_type.name)
  ) then
    raise sqlstate 'PT409' using message = 'The document type must match the checklist item';
  end if;
  if doc_type.metadata = 'period' and objective.period_start is not null and (
    document.period_start is distinct from objective.period_start or document.period_end is distinct from objective.period_end
  ) then
    raise sqlstate 'PT409' using message = 'The document reporting period must match the workspace';
  end if;
  if doc_type.metadata = 'expiry' and (
    coalesce(case when primary_file then item.expires_on end, document.expires_on) is null
    or coalesce(case when primary_file then item.expires_on end, document.expires_on) < coalesce(objective.period_end, objective.due_on)
  ) then
    raise sqlstate 'PT409' using message = 'Evidence needs an expiry date covering the workspace';
  end if;
end;
$$;

create function compliance_work.guard_objective_primary_evidence()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.version_id is not null then
    perform compliance_work.validate_objective_evidence(new, new.version_id);
    if exists (select from compliance_work.objective_additional_evidence e where e.item_id = new.id and e.version_id = new.version_id) then
      raise sqlstate 'PT409' using message = 'This version is already linked as additional evidence';
    end if;
  end if;
  return new;
end;
$$;

create trigger guard_objective_primary_evidence
before update of version_id, expires_on on compliance_work.objective_workspace_items
for each row when (old.version_id is distinct from new.version_id or old.expires_on is distinct from new.expires_on)
execute function compliance_work.guard_objective_primary_evidence();

create function compliance_work.record_objective_closeout_evidence()
returns trigger language plpgsql set search_path = '' as $$
declare
  engagement uuid;
  item compliance_work.objective_workspace_items;
  evidence record;
begin
  select engagement_id into strict engagement from public.client_engagement_scopes where id = new.scope_id;
  for item in select * from compliance_work.objective_workspace_items where objective_id = new.id loop
    perform compliance_work.validate_objective_evidence(item, item.version_id);
    for evidence in
      select e.version_id, v.document_id from compliance_work.objective_additional_evidence e
      join compliance_work.document_versions v on v.id = e.version_id where e.item_id = item.id
    loop
      perform compliance_work.validate_objective_evidence(item, evidence.version_id, false);
      if not compliance_work.objective_file_approved(engagement, evidence.version_id) then
        raise sqlstate 'PT409' using message = 'Approve every additional file before completion';
      end if;
      insert into compliance_work.objective_document_events (objective_id,item_id,document_id,version_id,actor_id,action)
      values (new.id, item.id, evidence.document_id, evidence.version_id, new.completed_by,
        case item.purpose when 'output' then 'recorded_output' else 'used' end);
    end loop;
  end loop;
  return new;
end;
$$;

create trigger record_objective_closeout_evidence
before update of completed_at on compliance_work.objective_workspaces
for each row when (old.completed_at is null and new.completed_at is not null)
execute function compliance_work.record_objective_closeout_evidence();

create function public.change_objective_delivery(workspace_id uuid, operation text, input jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  objective compliance_work.objective_workspaces;
  scope public.client_engagement_scopes;
  item compliance_work.objective_workspace_items;
  target_version uuid;
  target_document uuid;
  assignee uuid;
begin
  select w.* into objective from compliance_work.objective_workspaces w
  where w.id = (input ->> 'id')::uuid and compliance_work.can_use_objective_scope(w.scope_id, workspace_id, actor)
  for update;
  if not found then raise sqlstate 'PT404' using message = 'Workspace unavailable'; end if;
  select * into strict scope from public.client_engagement_scopes where id = objective.scope_id;
  if objective.completed_at is not null then raise sqlstate 'PT409' using message = 'Completed workspaces are read-only'; end if;
  if operation = 'reassign' then
    if objective.owner_id <> actor and not compliance_work.has_file_permission(scope.id, actor, 'approve') then
      raise sqlstate 'PT403' using message = 'Only the owner or approver can reassign this workspace';
    end if;
    select assignment.user_id into assignee
    from public.client_engagement_assignments assignment
    join auth.users account on account.id = assignment.user_id
    where assignment.scope_id = scope.id
      and lower(account.email) = lower(btrim(input ->> 'email'))
      and compliance_work.can_use_objective_scope(scope.id, workspace_id, assignment.user_id)
      and (compliance_work.has_file_permission(scope.id, assignment.user_id, 'request')
        or compliance_work.has_file_permission(scope.id, assignment.user_id, 'review'));
    if not found then raise sqlstate 'PT404' using message = 'Select an active engagement team member'; end if;
    update compliance_work.objective_workspaces set owner_id = assignee where id = objective.id;
    if objective.owner_id <> assignee then
      insert into cms_audit.audit_logs(actor_user_id, actor_database_role, organisation_id, table_name, operation, before_state, after_state)
      values (actor, 'authenticated', workspace_id, 'compliance_work.objective_workspaces', 'UPDATE',
        jsonb_build_object('id',objective.id,'owner_id',objective.owner_id), jsonb_build_object('id',objective.id,'owner_id',assignee));
    end if;
  elsif operation in ('add_evidence', 'remove_evidence') then
    if not compliance_work.has_file_permission(scope.id, actor, 'review') then
      raise sqlstate 'PT403' using message = 'Evidence review permission is required';
    end if;
    select * into item from compliance_work.objective_workspace_items
      where id = (input ->> 'item_id')::uuid and objective_id = objective.id;
    if not found then raise sqlstate 'PT404' using message = 'Checklist item unavailable'; end if;
    target_version := (input ->> 'version_id')::uuid;
    if operation = 'add_evidence' then
      if item.version_id is null or item.version_id = target_version then
        raise sqlstate 'PT409' using message = 'Link a primary version before adding other files';
      end if;
      perform compliance_work.validate_objective_evidence(item, target_version, false);
      insert into compliance_work.objective_additional_evidence(item_id,version_id,linked_by)
      values (item.id,target_version,actor) on conflict do nothing returning version_id into target_version;
    else
      delete from compliance_work.objective_additional_evidence where item_id = item.id and version_id = target_version
      returning version_id into target_version;
    end if;
    if found then
      select document_id into strict target_document from compliance_work.document_versions where id = target_version;
      insert into compliance_work.objective_document_events(objective_id,item_id,document_id,version_id,actor_id,action)
      values (objective.id,item.id,target_document,target_version,actor,case operation when 'add_evidence' then 'linked' else 'unlinked' end);
    end if;
  else
    raise sqlstate 'PT400' using message = 'Unknown workspace action';
  end if;
  return jsonb_build_object('id', objective.id);
exception when invalid_text_representation then
  raise sqlstate 'PT400' using message = 'Check the evidence and workspace identifiers';
end;
$$;

create function public.read_objective_delivery(workspace_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_object_agg(entry.item_id, entry.files), '{}'::jsonb)
  from (
    select item.id as item_id, jsonb_agg(jsonb_build_object('version_id', v.id, 'document_id', v.document_id,
      'filename', v.original_filename, 'approved', compliance_work.objective_file_approved(scope.engagement_id, v.id))
      order by evidence.linked_at, v.id) as files
    from compliance_work.objective_additional_evidence evidence
    join compliance_work.objective_workspace_items item on item.id = evidence.item_id
    join compliance_work.objective_workspaces objective on objective.id = item.objective_id
    join public.client_engagement_scopes scope on scope.id = objective.scope_id
    join compliance_work.document_versions v on v.id = evidence.version_id
    where compliance_work.can_use_objective_scope(scope.id, workspace_id, auth.uid())
    group by item.id
  ) entry;
$$;

revoke all on function compliance_work.validate_objective_evidence(compliance_work.objective_workspace_items,uuid,boolean),
  compliance_work.guard_objective_primary_evidence(), compliance_work.record_objective_closeout_evidence(),
  public.change_objective_delivery(uuid,text,jsonb), public.read_objective_delivery(uuid)
from public, anon, authenticated, service_role;
grant execute on function public.change_objective_delivery(uuid,text,jsonb), public.read_objective_delivery(uuid) to authenticated;

create or replace function compliance_work.request_has_uploaded_file(target_request uuid)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select from compliance_work.document_request_files link
    join compliance_work.document_requests request on request.id = link.request_id
    join public.client_engagement_scopes scope on scope.id = request.scope_id
    join compliance_work.document_versions version
      on version.id = compliance_work.latest_uploaded_document_version(link.document_id)
    where link.request_id = target_request and version.scan_status = 'clean'
      and not exists (select from compliance_work.firm_document_reviews review
        where review.version_id = version.id and review.engagement_id = scope.engagement_id and review.decision = 'rejected')
  );
$$;
