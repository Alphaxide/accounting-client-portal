create or replace function compliance_work.can_use_client_document_type(
  target_type uuid, client_id uuid, entity_id uuid
)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from compliance_work.workspace_document_types as kind where kind.id = target_type and kind.is_active
      and (kind.firm_id is null or exists (
        select 1 from public.client_engagement_scopes as scope
        join public.client_engagements as engagement on engagement.id = scope.engagement_id
        where scope.client_organisation_id = client_id and scope.legal_entity_id = entity_id
          and scope.firm_organisation_id = kind.firm_id and scope.allows_document_review
          and engagement.status = 'approved' and engagement.approved_at <= statement_timestamp()
          and engagement.starts_at <= statement_timestamp()
          and (engagement.ends_at is null or engagement.ends_at > statement_timestamp())
      ))
  );
$$;

create or replace function public.list_portal_document_types(workspace_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  workspace_kind text;
begin
  select organisation.kind into workspace_kind
  from public.organisations as organisation
  join public.memberships as member on member.organisation_id = organisation.id
  where organisation.id = workspace_id and member.user_id = actor and member.revoked_at is null
    and member.role in ('firm_partner_owner', 'firm_admin_it', 'client_owner', 'client_accountant')
  limit 1;
  if not found then raise sqlstate 'PT404' using message = 'Document types are unavailable'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', kind.id, 'name', kind.name, 'metadata', kind.metadata,
      'firm_name', firm.name, 'entity_ids', eligible.entities) order by kind.name, firm.name, kind.id)
    from compliance_work.workspace_document_types as kind
    left join public.organisations as firm on firm.id = kind.firm_id
    left join lateral (
      select array_agg(entity.id order by entity.id) as entities
      from public.legal_entities as entity
      where workspace_kind = 'client' and entity.organisation_id = workspace_id
        and compliance_work.can_upload_client_document(actor, workspace_id, entity.id)
        and compliance_work.can_use_client_document_type(kind.id, workspace_id, entity.id)
    ) as eligible on true
    where kind.is_active and ((workspace_kind = 'firm' and (kind.firm_id is null or kind.firm_id = workspace_id))
      or (workspace_kind = 'client' and eligible.entities is not null))
  ), '[]');
end;
$$;

create or replace function public.read_objective_workspaces(workspace_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare actor uuid := auth.uid();
begin
  if not exists (select 1 from public.memberships where organisation_id = workspace_id
    and user_id = actor and revoked_at is null and role in ('firm_partner_owner', 'firm_admin_it')) then
    raise sqlstate 'PT404' using message = 'Firm workspace unavailable';
  end if;

  return jsonb_build_object(
    'engagements', coalesce((
      select jsonb_agg(to_jsonb(eligible) order by eligible.client_name, eligible.id) from (
        select e.id, client.name as client_name, e.service_scope, true as can_review_documents,
          jsonb_agg(jsonb_build_object('id', entity.id, 'name', entity.name,
            'can_create', compliance_work.has_file_permission(scope.id, actor, 'request')
              or compliance_work.has_file_permission(scope.id, actor, 'review')) order by entity.name, entity.id) as entities
        from public.client_engagement_scopes as scope
        join public.client_engagements as e on e.id = scope.engagement_id
        join public.organisations as client on client.id = scope.client_organisation_id
        join public.legal_entities as entity on entity.id = scope.legal_entity_id
        where compliance_work.can_use_objective_scope(scope.id, workspace_id, actor)
        group by e.id, client.name
      ) as eligible
    ), '[]'),
    'types', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'metadata', t.metadata) order by t.name)
      from compliance_work.workspace_document_types as t where t.is_active and (t.firm_id is null or t.firm_id = workspace_id)), '[]'),
    'objectives', coalesce((
      select jsonb_agg(to_jsonb(objective) || jsonb_build_object('engagement_id', scope.engagement_id,
        'entity_id', scope.legal_entity_id, 'entity_name', entity.name, 'client_name', client.name, 'owner', owner.email,
        'can_request', compliance_work.has_file_permission(scope.id, actor, 'request'),
        'can_review', compliance_work.has_file_permission(scope.id, actor, 'review'),
        'can_approve', compliance_work.has_file_permission(scope.id, actor, 'approve'),
        'items', coalesce((
          select jsonb_agg(to_jsonb(item) || jsonb_build_object(
            'name', t.name, 'metadata', t.metadata, 'filename', version.original_filename,
            'document_id', version.document_id, 'version_number', version.version_number,
            'approved', compliance_work.objective_file_approved(scope.engagement_id, item.version_id),
            'can_remove', (objective.template <> 'paye' or t.template_key is null
              or t.template_key not in ('paye_payroll', 'paye_return', 'paye_receipt')) and item.request_id is null and item.version_id is null and not exists (
              select 1 from compliance_work.objective_document_events as event where event.item_id = item.id),
            'received', (select count(*) from compliance_work.document_request_files as f
              where f.request_id = item.request_id and compliance_work.latest_uploaded_document_version(f.document_id) is not null)
          ) order by item.purpose, t.name, item.id)
          from compliance_work.objective_workspace_items as item
          join compliance_work.workspace_document_types as t on t.id = item.type_id
          left join compliance_work.document_versions as version on version.id = item.version_id
          where item.objective_id = objective.id
        ), '[]')
      ) order by objective.completed_at is not null, objective.due_on, objective.created_at desc)
      from compliance_work.objective_workspaces as objective
      join public.client_engagement_scopes as scope on scope.id = objective.scope_id
      join public.legal_entities as entity on entity.id = scope.legal_entity_id
      join public.organisations as client on client.id = scope.client_organisation_id
      left join auth.users as owner on owner.id = objective.owner_id
      where compliance_work.can_use_objective_scope(scope.id, workspace_id, actor)
    ), '[]')
  );
end;
$$;

create or replace function public.generate_monthly_document_requests(as_of date default null)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  first_month date := date_trunc('month', coalesce(as_of,
    (statement_timestamp() at time zone 'Africa/Nairobi')::date))::date;
  created integer;
begin
  with instances as (
    select template.id as series_request_id, month.occurrence_month,
      template.scope_id, template.requested_by, template.instructions, template.title, template.category, template.priority, template.document_type_id, template.file_format,
      scope.client_organisation_id, least(
        month.occurrence_month + (extract(day from coalesce(template.recurrence_anchor_on, template.due_on))::integer - 1),
        (month.occurrence_month + interval '1 month')::date - 1
      ) as due_on
    from compliance_work.document_requests as template
    join public.client_engagement_scopes as scope on scope.id = template.scope_id
    cross join (values (first_month), ((first_month + interval '1 month')::date)) as month(occurrence_month)
    where template.repeat_monthly and template.series_request_id is null and scope.allows_document_review
      and month.occurrence_month > date_trunc('month', coalesce(template.recurrence_anchor_on, template.due_on))::date
      and compliance_work.has_file_permission(scope.id, template.requested_by, 'request')
      and (template.document_type_id is null or exists (
        select from compliance_work.workspace_document_types t where t.id = template.document_type_id and t.is_active
      ))
    for share of template
  ), inserted as (
    insert into compliance_work.document_requests
      (id, scope_id, requested_by, instructions, due_on, title, category, priority, series_request_id, occurrence_month, document_type_id, file_format)
    select gen_random_uuid(), scope_id, requested_by, instructions, due_on, title, category, priority, series_request_id, occurrence_month, document_type_id, file_format
    from instances on conflict (series_request_id, occurrence_month) do nothing
    returning id, scope_id, requested_by, due_on, series_request_id
  )
  insert into cms_audit.audit_logs (actor_user_id, actor_database_role, organisation_id, table_name, operation, after_state)
  select request.requested_by, 'service_role', scope.client_organisation_id, 'compliance_work.document_requests', 'INSERT',
    jsonb_build_object('id', request.id, 'due_on', request.due_on, 'series_request_id', request.series_request_id)
  from inserted as request join public.client_engagement_scopes as scope on scope.id = request.scope_id;
  get diagnostics created = row_count;
  return created;
end;
$$;

create function compliance_work.require_active_request_type()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.document_type_id is null then return new; end if;
  if tg_op = 'UPDATE' and old.document_type_id is not distinct from new.document_type_id then return new; end if;
  perform 1 from compliance_work.workspace_document_types t
    where t.id = new.document_type_id and t.is_active for share;
  if found then return new; end if;
  if tg_op = 'INSERT' then
    if new.series_request_id is not null then return null; end if;
    -- A retry for an existing request can still reach the unique constraint.
    if exists (select from compliance_work.document_requests r where r.id = new.id and r.document_type_id = new.document_type_id)
      then return new;
    end if;
  end if;
  raise sqlstate 'PT400' using message = 'This document type is inactive';
end;
$$;

create trigger require_active_request_type
before insert or update of document_type_id on compliance_work.document_requests
for each row execute function compliance_work.require_active_request_type();

create function compliance_work.require_active_objective_type()
returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'UPDATE' and old.type_id is not distinct from new.type_id then return new; end if;
  perform 1 from compliance_work.workspace_document_types t
    where t.id = new.type_id and t.is_active for share;
  if not found then raise sqlstate 'PT400' using message = 'This document type is inactive'; end if;
  return new;
end;
$$;

create trigger require_active_objective_type
before insert or update of type_id on compliance_work.objective_workspace_items
for each row execute function compliance_work.require_active_objective_type();

create function compliance_work.can_manage_document_types(workspace_id uuid, actor uuid)
returns boolean language sql stable set search_path = '' as $$
  select case when workspace_id is null then platform_access.is_admin()
    else exists (select from public.memberships m
      where m.organisation_id = workspace_id and m.user_id = actor and m.revoked_at is null
        and m.role in ('firm_partner_owner', 'firm_admin_it'))
    end;
$$;

create function public.read_document_type_settings(workspace_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not compliance_work.can_manage_document_types(workspace_id, auth.uid()) then
    raise sqlstate 'PT403' using message = 'Document type settings are unavailable';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'metadata', t.metadata,
      'reference_section', t.reference_section, 'is_active', t.is_active) order by t.name, t.id)
    from compliance_work.workspace_document_types t where t.firm_id is not distinct from workspace_id
  ), '[]');
end;
$$;

create function public.change_document_type_status(workspace_id uuid, type_id uuid, enabled boolean)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  previous_status boolean;
begin
  if not compliance_work.can_manage_document_types(workspace_id, actor) then
    raise sqlstate 'PT403' using message = 'Document type settings are unavailable';
  end if;
  if enabled is null or type_id is null then
    raise sqlstate 'PT400' using message = 'Choose a document type and status';
  end if;
  select t.is_active into previous_status from compliance_work.workspace_document_types t
    where t.id = type_id and t.firm_id is not distinct from workspace_id for update;
  if not found then raise sqlstate 'PT404' using message = 'Document type unavailable'; end if;
  if previous_status is distinct from enabled then
    update compliance_work.workspace_document_types t set is_active = enabled where t.id = type_id;
    insert into cms_audit.audit_logs (actor_user_id, actor_database_role, organisation_id, table_name, operation, before_state, after_state)
      values (actor, 'authenticated', workspace_id, 'compliance_work.workspace_document_types', 'UPDATE',
        jsonb_build_object('id', type_id, 'is_active', previous_status), jsonb_build_object('id', type_id, 'is_active', enabled));
  end if;
  return jsonb_build_object('id', type_id, 'is_active', enabled);
end;
$$;

revoke all on function compliance_work.require_active_request_type(), compliance_work.require_active_objective_type(),
  compliance_work.can_manage_document_types(uuid, uuid), public.read_document_type_settings(uuid),
  public.change_document_type_status(uuid, uuid, boolean)
  from public, anon, authenticated, service_role;
grant execute on function public.read_document_type_settings(uuid), public.change_document_type_status(uuid, uuid, boolean)
  to authenticated;
