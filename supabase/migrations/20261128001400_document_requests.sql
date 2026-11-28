create table compliance_work.document_requests (
  id uuid primary key,
  scope_id uuid not null references public.client_engagement_scopes (id),
  requested_by uuid not null references auth.users (id),
  instructions text not null check (char_length(btrim(instructions)) between 1 and 2000),
  created_at timestamptz not null default statement_timestamp(),
  completed_at timestamptz,
  completed_by uuid references auth.users (id),
  check ((completed_at is null) = (completed_by is null))
);

create index document_requests_by_scope on compliance_work.document_requests (scope_id, created_at desc);

create table compliance_work.document_request_comments (
  id uuid primary key,
  request_id uuid not null references compliance_work.document_requests (id),
  author_id uuid not null references auth.users (id),
  author_side text not null check (author_side in ('client', 'firm')),
  message text not null check (char_length(btrim(message)) between 1 and 2000),
  created_at timestamptz not null default statement_timestamp()
);

create index document_request_comments_by_request
  on compliance_work.document_request_comments (request_id, created_at, id);

alter table compliance_work.document_requests enable row level security;
alter table compliance_work.document_request_comments enable row level security;
revoke all on compliance_work.document_requests, compliance_work.document_request_comments
  from public, anon, authenticated, service_role;

create function compliance_work.document_request_scopes(actor_id uuid, workspace_id uuid, engagement_id uuid)
returns setof public.client_engagement_scopes
language sql
stable
set search_path = ''
as $$
  select scope.*
  from public.client_engagement_scopes as scope
  where (document_request_scopes.engagement_id is null
      and scope.client_organisation_id = workspace_id
      and compliance_work.can_upload_client_document(actor_id, workspace_id, scope.legal_entity_id))
    or (scope.allows_document_review and scope.engagement_id = document_request_scopes.engagement_id
      and scope.firm_organisation_id = workspace_id
      and engagement_access.has_active_assignment_for(scope.id, actor_id));
$$;

create function public.list_document_requests(actor_id uuid, workspace_id uuid, engagement_id uuid)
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
        'completed_at', request.completed_at, 'comments', coalesce((
          select jsonb_agg(jsonb_build_object('id', comment.id, 'author_side', comment.author_side,
            'message', comment.message, 'created_at', comment.created_at) order by comment.created_at, comment.id)
          from compliance_work.document_request_comments as comment where comment.request_id = request.id
        ), '[]'::jsonb)
      ) order by request.completed_at is not null, request.created_at desc, request.id)
      from compliance_work.document_requests as request join scopes as scope on scope.id = request.scope_id
    ), '[]'::jsonb)
  );
$$;

create function public.create_document_request(
  actor_id uuid, workspace_id uuid, engagement_id uuid, entity_id uuid, request_id uuid, instructions text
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
  where create_document_request.engagement_id is not null and scope.legal_entity_id = entity_id;
  if not found then
    raise sqlstate 'PT404' using message = 'Document requests are unavailable for this entity';
  end if;

  instructions := nullif(btrim(instructions, E' \t\r\n'), '');
  if request_id is null or instructions is null or char_length(instructions) > 2000 then
    raise sqlstate 'PT400' using message = 'Enter document request instructions';
  end if;

  insert into compliance_work.document_requests (id, scope_id, requested_by, instructions)
    values (request_id, target.id, actor_id, instructions) on conflict (id) do nothing;
  if found then
    insert into cms_audit.audit_logs (actor_user_id, actor_database_role, organisation_id, table_name, operation, after_state)
      values (actor_id, 'service_role', target.client_organisation_id, 'compliance_work.document_requests', 'INSERT',
        jsonb_build_object('id', request_id, 'scope_id', target.id));
  elsif not exists (
    select 1 from compliance_work.document_requests as request
    where request.id = request_id and request.scope_id = target.id and request.requested_by = actor_id
      and request.instructions = create_document_request.instructions
  ) then
    raise sqlstate 'PT409' using message = 'Request identifier already used';
  end if;
  return true;
end;
$$;

create function public.comment_on_document_request(
  actor_id uuid, workspace_id uuid, engagement_id uuid, request_id uuid, comment_id uuid, message text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  target record;
  side text := case when engagement_id is null then 'client' else 'firm' end;
begin
  select request.*, scope.client_organisation_id into target
  from compliance_work.document_requests as request
  join compliance_work.document_request_scopes(actor_id, workspace_id, engagement_id) as scope on scope.id = request.scope_id
  where request.id = comment_on_document_request.request_id
  for update of request;
  if not found then
    raise sqlstate 'PT404' using message = 'Document request not found';
  end if;

  message := nullif(btrim(message, E' \t\r\n'), '');
  if comment_id is null or message is null or char_length(message) > 2000 then
    raise sqlstate 'PT400' using message = 'Enter a comment';
  end if;

  if exists (
    select 1 from compliance_work.document_request_comments as comment
    where comment.id = comment_id and comment.request_id = target.id and comment.author_id = actor_id
      and comment.author_side = side and comment.message = comment_on_document_request.message
  ) then
    return true;
  end if;
  if target.completed_at is not null then
    raise sqlstate 'PT409' using message = 'Document request is already complete';
  end if;

  insert into compliance_work.document_request_comments (id, request_id, author_id, author_side, message)
    values (comment_id, target.id, actor_id, side, message) on conflict (id) do nothing;
  if not found then
    raise sqlstate 'PT409' using message = 'Comment identifier already used';
  end if;
  insert into cms_audit.audit_logs (actor_user_id, actor_database_role, organisation_id, table_name, operation, after_state)
    values (actor_id, 'service_role', target.client_organisation_id, 'compliance_work.document_request_comments', 'INSERT',
      jsonb_build_object('id', comment_id, 'request_id', target.id, 'author_side', side));
  return true;
end;
$$;

create function public.complete_document_request(actor_id uuid, workspace_id uuid, engagement_id uuid, request_id uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  target record;
begin
  select request.*, scope.client_organisation_id into target
  from compliance_work.document_requests as request
  join compliance_work.document_request_scopes(actor_id, workspace_id, engagement_id) as scope on scope.id = request.scope_id
  where complete_document_request.engagement_id is not null and request.id = complete_document_request.request_id
  for update of request;
  if not found then
    raise sqlstate 'PT404' using message = 'Document request not found';
  end if;

  if target.completed_at is null then
    update compliance_work.document_requests as request
    set completed_at = statement_timestamp(), completed_by = actor_id where request.id = target.id;
    insert into cms_audit.audit_logs (actor_user_id, actor_database_role, organisation_id, table_name, operation, after_state)
      values (actor_id, 'service_role', target.client_organisation_id, 'compliance_work.document_requests', 'UPDATE',
        jsonb_build_object('id', target.id, 'completed_at', statement_timestamp()));
  end if;
  return true;
end;
$$;

revoke all on function compliance_work.document_request_scopes(uuid, uuid, uuid),
  public.list_document_requests(uuid, uuid, uuid),
  public.create_document_request(uuid, uuid, uuid, uuid, uuid, text),
  public.comment_on_document_request(uuid, uuid, uuid, uuid, uuid, text),
  public.complete_document_request(uuid, uuid, uuid, uuid)
from public, anon, authenticated, service_role;

grant execute on function public.list_document_requests(uuid, uuid, uuid),
  public.create_document_request(uuid, uuid, uuid, uuid, uuid, text),
  public.comment_on_document_request(uuid, uuid, uuid, uuid, uuid, text),
  public.complete_document_request(uuid, uuid, uuid, uuid)
to service_role;
