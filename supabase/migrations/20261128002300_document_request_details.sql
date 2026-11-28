alter table compliance_work.document_requests
  add column title text check (char_length(btrim(title)) between 1 and 140),
  add column category text check (char_length(btrim(category)) between 1 and 80),
  add column priority text not null default 'medium' check (priority in ('low', 'medium', 'high')),
  add column repeat_monthly boolean not null default false check (not repeat_monthly or due_on is not null);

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

create function public.create_document_request_with_details(
  actor_id uuid, workspace_id uuid, engagement_id uuid, entity_id uuid, request_id uuid, instructions text, deadline date,
  title text, category text, priority text, repeat_monthly boolean
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  target public.client_engagement_scopes;
  requested_priority text := coalesce(priority, 'medium');
  requested_repeat boolean := coalesce(repeat_monthly, false);
begin
  select scope.* into target
  from compliance_work.document_request_scopes(actor_id, workspace_id, engagement_id) as scope
  where create_document_request_with_details.engagement_id is not null and scope.legal_entity_id = entity_id;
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

  title := btrim(title, E' \t\r\n');
  category := btrim(category, E' \t\r\n');
  if title is not null and char_length(title) not between 1 and 140 then
    raise sqlstate 'PT400' using message = 'Enter a document request title of up to 140 characters';
  end if;
  if category is not null and char_length(category) not between 1 and 80 then
    raise sqlstate 'PT400' using message = 'Enter a document request category of up to 80 characters';
  end if;
  if requested_priority not in ('low', 'medium', 'high') then
    raise sqlstate 'PT400' using message = 'Choose a valid priority';
  end if;
  if requested_repeat and deadline is null then
    raise sqlstate 'PT400' using message = 'Choose a due date for a monthly request';
  end if;

  insert into compliance_work.document_requests
    (id, scope_id, requested_by, instructions, due_on, title, category, priority, repeat_monthly)
  values (request_id, target.id, actor_id, instructions, deadline, title, category, requested_priority, requested_repeat)
  on conflict (id) do nothing;
  if found then
    insert into cms_audit.audit_logs (actor_user_id, actor_database_role, organisation_id, table_name, operation, after_state)
      values (actor_id, 'service_role', target.client_organisation_id, 'compliance_work.document_requests', 'INSERT',
        jsonb_build_object('id', request_id, 'scope_id', target.id, 'due_on', deadline,
          'priority', requested_priority, 'repeat_monthly', requested_repeat));
  elsif not exists (
    select 1 from compliance_work.document_requests as request
    where request.id = request_id and request.scope_id = target.id and request.requested_by = actor_id
      and request.instructions = create_document_request_with_details.instructions
      and request.due_on is not distinct from deadline
      and request.title is not distinct from create_document_request_with_details.title
      and request.category is not distinct from create_document_request_with_details.category
      and request.priority = requested_priority
      and request.repeat_monthly = requested_repeat
  ) then
    raise sqlstate 'PT409' using message = 'Request identifier already used';
  end if;
  return true;
end;
$$;

revoke all on function public.create_document_request_with_details(
  uuid, uuid, uuid, uuid, uuid, text, date, text, text, text, boolean
) from public, anon, authenticated, service_role;
grant execute on function public.create_document_request_with_details(
  uuid, uuid, uuid, uuid, uuid, text, date, text, text, text, boolean
) to service_role;

create or replace function public.create_document_request_with_due_date(
  actor_id uuid, workspace_id uuid, engagement_id uuid, entity_id uuid, request_id uuid, instructions text, deadline date
)
returns boolean
language sql
volatile
security definer
set search_path = ''
as $$
  select public.create_document_request_with_details(
    actor_id, workspace_id, engagement_id, entity_id, request_id, instructions, deadline, null, null, null, null
  );
$$;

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
      and engagement_access.has_active_assignment_for(scope.id, actor_id));
$$;
