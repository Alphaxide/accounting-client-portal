alter table compliance_work.document_requests
  add column edit_version integer not null default 0,
  add column recurrence_anchor_on date;

comment on column compliance_work.document_requests.recurrence_anchor_on is
  'Original monthly schedule when an open template is edited independently of its current deadline.';

create function public.edit_document_request(
  actor_id uuid, workspace_id uuid, engagement_id uuid, request_id uuid,
  title text, instructions text, deadline date, priority text, expected_version integer
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  target record;
  result jsonb;
begin
  select request.*, scope.client_organisation_id into target
  from compliance_work.document_requests as request
  join compliance_work.document_request_scopes(actor_id, workspace_id, engagement_id) as scope on scope.id = request.scope_id
  where edit_document_request.engagement_id is not null and request.id = request_id
    and compliance_work.has_file_permission(scope.id, actor_id, 'request')
  for update of request;

  if not found then
    raise sqlstate 'PT404' using message = 'Document request unavailable';
  end if;
  if target.completed_at is not null then
    raise sqlstate 'PT409' using message = 'Completed requests are read-only';
  end if;

  title := nullif(btrim(title, E' \t\r\n'), '');
  instructions := nullif(btrim(instructions, E' \t\r\n'), '');
  if title is null or char_length(title) > 140 or instructions is null or char_length(instructions) > 2000
    or priority is null or priority not in ('low', 'medium', 'high')
    or expected_version is null or expected_version < 0 then
    raise sqlstate 'PT400' using message = 'Check the request title, instructions and priority';
  end if;
  if (deadline is null and target.repeat_monthly)
    or deadline < date '1900-01-01' or deadline > date '9999-12-31' then
    raise sqlstate 'PT400' using message = 'Choose a valid deadline';
  end if;

  if (target.title, target.instructions, target.due_on, target.priority)
    is distinct from (title, instructions, deadline, priority) then
    if target.edit_version <> expected_version then
      raise sqlstate 'PT409' using message = 'The request has changed since editing began';
    end if;

    update compliance_work.document_requests as request
    set title = edit_document_request.title,
      instructions = edit_document_request.instructions,
      due_on = deadline,
      priority = edit_document_request.priority,
      recurrence_anchor_on = case when target.repeat_monthly then coalesce(target.recurrence_anchor_on, target.due_on) end,
      edit_version = request.edit_version + 1
    where request.id = target.id
    returning jsonb_build_object('title', request.title, 'instructions', request.instructions,
      'due_on', request.due_on, 'priority', request.priority, 'edit_version', request.edit_version) into result;

    insert into cms_audit.audit_logs
      (actor_user_id, actor_database_role, organisation_id, table_name, operation, before_state, after_state)
    values (actor_id, 'service_role', target.client_organisation_id, 'compliance_work.document_requests', 'UPDATE',
      jsonb_build_object('id', target.id, 'due_on', target.due_on, 'priority', target.priority, 'edit_version', target.edit_version),
      jsonb_build_object('id', target.id, 'due_on', deadline, 'priority', priority, 'edit_version', target.edit_version + 1,
        'title_changed', target.title is distinct from title, 'instructions_changed', target.instructions is distinct from instructions));

    return result;
  end if;

  return jsonb_build_object('title', target.title, 'instructions', target.instructions, 'due_on', target.due_on,
    'priority', target.priority, 'edit_version', target.edit_version);
end;
$$;

revoke all on function public.edit_document_request(uuid, uuid, uuid, uuid, text, text, date, text, integer)
  from public, anon, authenticated;
grant execute on function public.edit_document_request(uuid, uuid, uuid, uuid, text, text, date, text, integer)
  to service_role;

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

create or replace function public.list_document_requests(actor_id uuid, workspace_id uuid, engagement_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with scopes as (
    select scope.id, entity.id as entity_id, entity.name as entity_name, firm.name as firm_name,
      client.id as client_id, client.name as client_name,
      list_document_requests.engagement_id is not null and compliance_work.has_file_permission(scope.id, actor_id, 'request') as can_request
    from compliance_work.document_request_scopes(actor_id, workspace_id, engagement_id) as scope
    join public.legal_entities as entity on entity.id = scope.legal_entity_id
    join public.organisations as firm on firm.id = scope.firm_organisation_id
    join public.organisations as client on client.id = scope.client_organisation_id
  )
  select jsonb_build_object(
    'entities', coalesce((
      select jsonb_agg(jsonb_build_object('id', entity_id, 'name', entity_name) order by entity_name, entity_id)
      from scopes where can_request
    ), '[]'::jsonb),
    'requests', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', request.id, 'entity_id', scope.entity_id, 'entity_name', scope.entity_name,
        'can_manage', scope.can_request, 'client_id', scope.client_id, 'client_name', scope.client_name, 'firm_name', scope.firm_name,
        'title', coalesce(request.title, left(regexp_replace(request.instructions, '[[:space:]]+', ' ', 'g'), 140)),
        'category', request.category, 'document_type_id', request.document_type_id, 'file_format', request.file_format,
        'series_request_id', request.series_request_id, 'edit_version', request.edit_version,
        'type_metadata', kind.metadata, 'workspace_period_start', objective.period_start,
        'workspace_period_end', objective.period_end, 'priority', request.priority, 'repeat_monthly', request.repeat_monthly,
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
      left join compliance_work.workspace_document_types as kind on kind.id = request.document_type_id
      left join compliance_work.objective_workspace_items as item on item.request_id = request.id
      left join compliance_work.objective_workspaces as objective on objective.id = item.objective_id
    ), '[]'::jsonb)
  );
$$;
