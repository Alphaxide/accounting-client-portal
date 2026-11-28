alter table compliance_work.document_requests
  add column due_on date check (due_on between date '1900-01-01' and date '9999-12-31');

create or replace function public.list_document_requests(actor_id uuid, workspace_id uuid, engagement_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with scopes as (
    select scope.id, entity.id as entity_id, entity.name as entity_name, firm.name as firm_name
    from compliance_work.document_request_scopes(actor_id, workspace_id, engagement_id) as scope
    join public.legal_entities as entity on entity.id = scope.legal_entity_id
    join public.organisations as firm on firm.id = scope.firm_organisation_id
  )
  select jsonb_build_object(
    'entities', coalesce((
      select jsonb_agg(jsonb_build_object('id', entity_id, 'name', entity_name) order by entity_name, entity_id)
      from scopes where engagement_id is not null
    ), '[]'::jsonb),
    'requests', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', request.id, 'entity_name', scope.entity_name, 'firm_name', scope.firm_name,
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

create function public.create_document_request_with_due_date(
  actor_id uuid, workspace_id uuid, engagement_id uuid, entity_id uuid, request_id uuid, instructions text, deadline date
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  target public.client_engagement_scopes;
begin
  select scope.* into target
  from compliance_work.document_request_scopes(actor_id, workspace_id, engagement_id) as scope
  where create_document_request_with_due_date.engagement_id is not null and scope.legal_entity_id = entity_id;
  if not found then
    raise sqlstate 'PT404' using message = 'Document requests are unavailable for this entity';
  end if;

  instructions := nullif(btrim(instructions, E' \t\r\n'), '');
  if request_id is null or instructions is null or char_length(instructions) > 2000 then
    raise sqlstate 'PT400' using message = 'Enter document request instructions';
  end if;

  if deadline is not null and (deadline < date '1900-01-01' or deadline > date '9999-12-31') then
    raise sqlstate 'PT400' using message = 'Choose a valid due date';
  end if;

  insert into compliance_work.document_requests (id, scope_id, requested_by, instructions, due_on)
    values (request_id, target.id, actor_id, instructions, deadline) on conflict (id) do nothing;
  if found then
    insert into cms_audit.audit_logs (actor_user_id, actor_database_role, organisation_id, table_name, operation, after_state)
      values (actor_id, 'service_role', target.client_organisation_id, 'compliance_work.document_requests', 'INSERT',
        jsonb_build_object('id', request_id, 'scope_id', target.id, 'due_on', deadline));
  elsif not exists (
    select 1 from compliance_work.document_requests as request
    where request.id = request_id and request.scope_id = target.id and request.requested_by = actor_id
      and request.instructions = create_document_request_with_due_date.instructions
      and request.due_on is not distinct from deadline
  ) then
    raise sqlstate 'PT409' using message = 'Request identifier already used';
  end if;
  return true;
end;
$$;

create or replace function public.create_document_request(
  actor_id uuid, workspace_id uuid, engagement_id uuid, entity_id uuid, request_id uuid, instructions text
)
returns boolean language sql volatile security definer set search_path = '' as $$
  select public.create_document_request_with_due_date(actor_id, workspace_id, engagement_id, entity_id, request_id, instructions, null);
$$;

revoke all on function public.create_document_request_with_due_date(uuid, uuid, uuid, uuid, uuid, text, date)
from public, anon, authenticated, service_role;
grant execute on function public.create_document_request_with_due_date(uuid, uuid, uuid, uuid, uuid, text, date)
to service_role;

create function compliance_work.workspace_work_items(workspace_id uuid, workspace_kind text, actor_id uuid)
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

  select request.id, 'document_request', left(regexp_replace(request.instructions, '[[:space:]]+', ' ', 'g'), 140),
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
      and engagement_access.has_active_assignment_for(scope.id, actor_id));
$$;

create function public.read_workspace_work(
  workspace_id uuid,
  view_name text default 'dashboard',
  task_state text default 'active',
  task_kind text default 'all',
  month_start date default null,
  selected_day date default null,
  page_offset integer default 0
)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  workspace record;
  today date := (statement_timestamp() at time zone 'Africa/Nairobi')::date;
  first_day date := coalesce(month_start, date_trunc('month', today)::date);
  next_month date;
begin
  select organisation.name, organisation.kind into workspace
  from public.organisations as organisation
  join public.memberships as member on member.organisation_id = organisation.id
  where organisation.id = workspace_id and member.user_id = actor and member.revoked_at is null
    and member.role in ('client_owner', 'client_accountant', 'firm_partner_owner')
  limit 1;
  if not found then raise sqlstate 'PT404' using message = 'Workspace work is unavailable'; end if;

  if view_name is null or view_name not in ('dashboard', 'tasks', 'calendar')
    or task_state is null or task_state not in ('all', 'active', 'completed', 'overdue', 'today', 'upcoming', 'unscheduled')
    or task_kind is null or task_kind not in ('all', 'obligation', 'document_request')
    or first_day < date '1900-01-01' or first_day > date '9999-12-01' or extract(day from first_day) <> 1
    or page_offset is null or page_offset < 0 then
    raise sqlstate 'PT400' using message = 'Invalid workspace work filters';
  end if;
  next_month := (first_day + interval '1 month')::date;
  if selected_day is not null and (selected_day < first_day or selected_day >= next_month) then
    raise sqlstate 'PT400' using message = 'The selected day must be in the displayed month';
  end if;

  return (
    with items as materialized (
      select work.*, case
        when work.completed then 'completed'
        when work.due_on is null then 'unscheduled'
        when work.due_on < today then 'overdue'
        when work.due_on = today then 'today'
        else 'upcoming'
      end as state
      from compliance_work.workspace_work_items(workspace_id, workspace.kind, actor) as work
    ), filtered as (
      select item.* from items as item
      where (view_name <> 'dashboard' or not item.completed)
        and (view_name <> 'calendar' or (item.due_on >= first_day and item.due_on < next_month
          and (selected_day is null or item.due_on = selected_day)))
        and (view_name <> 'tasks' or (
          (task_state = 'all' or (task_state = 'active' and not item.completed) or item.state = task_state)
          and (task_kind = 'all' or item.kind = task_kind)
        ))
    ), page as (
      select item.* from filtered as item
      order by item.due_on nulls last, item.title, item.kind, item.id
      limit case when view_name = 'dashboard' then 6 else 25 end
      offset case when view_name = 'dashboard' then 0 else page_offset end
    )
    select jsonb_build_object(
      'workspace_name', workspace.name, 'workspace_kind', workspace.kind, 'today', today, 'month', first_day,
      'counts', (select jsonb_build_object(
        'active', count(*) filter (where not completed),
        'completed', count(*) filter (where state = 'completed'),
        'overdue', count(*) filter (where state = 'overdue'),
        'today', count(*) filter (where state = 'today'),
        'upcoming', count(*) filter (where state = 'upcoming'),
        'unscheduled', count(*) filter (where state = 'unscheduled')
      ) from items where view_name = 'dashboard'),
      'portfolio', coalesce((select jsonb_agg(to_jsonb(client) order by client.client_name, client.client_id)
        from (select client_id, client_name, count(*) filter (where not completed) as active,
          count(*) filter (where state = 'overdue') as overdue, count(*) filter (where completed) as completed
          from items where view_name = 'dashboard' and workspace.kind = 'firm' group by client_id, client_name) as client), '[]'::jsonb),
      'days', coalesce((select jsonb_object_agg(due_on, total)
        from (select due_on, count(*) as total from items
          where view_name = 'calendar' and due_on >= first_day and due_on < next_month group by due_on) as dates), '{}'::jsonb),
      'items', coalesce((select jsonb_agg(to_jsonb(item) order by item.due_on nulls last, item.title, item.kind, item.id)
        from page as item), '[]'::jsonb),
      'total', case when view_name = 'dashboard' then 0 else (select count(*) from filtered) end
    )
  );
end;
$$;

revoke all on function compliance_work.workspace_work_items(uuid, text, uuid),
  public.read_workspace_work(uuid, text, text, text, date, date, integer) from public, anon, authenticated, service_role;
grant execute on function public.read_workspace_work(uuid, text, text, text, date, date, integer) to authenticated;
