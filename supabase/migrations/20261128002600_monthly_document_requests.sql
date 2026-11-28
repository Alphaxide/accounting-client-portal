alter table compliance_work.document_requests
  add column series_request_id uuid references compliance_work.document_requests(id),
  add column occurrence_month date,
  add constraint document_request_occurrence_pair check ((series_request_id is null) = (occurrence_month is null)),
  add constraint document_request_occurrence_unique unique (series_request_id, occurrence_month);

-- A daily run fills the current and following months; an outage never creates
-- a backlog of historic requests. Keep the original due day where possible.
create function public.generate_monthly_document_requests(as_of date default null)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  first_month date := date_trunc('month', coalesce(as_of,
    (statement_timestamp() at time zone 'Africa/Nairobi')::date))::date;
  created integer;
begin
  with instances as (
    select template.id as series_request_id, month.occurrence_month,
      template.scope_id, template.requested_by, template.instructions, template.title, template.category, template.priority,
      scope.client_organisation_id, least(
        month.occurrence_month + (extract(day from template.due_on)::integer - 1),
        (month.occurrence_month + interval '1 month')::date - 1
      ) as due_on
    from compliance_work.document_requests as template
    join public.client_engagement_scopes as scope on scope.id = template.scope_id
    cross join (values (first_month), ((first_month + interval '1 month')::date)) as month(occurrence_month)
    where template.repeat_monthly and template.series_request_id is null and scope.allows_document_review
      and month.occurrence_month > date_trunc('month', template.due_on)::date
      and engagement_access.has_active_assignment_for(scope.id, template.requested_by)
    for share of template
  ), inserted as (
    insert into compliance_work.document_requests
      (id, scope_id, requested_by, instructions, due_on, title, category, priority, series_request_id, occurrence_month)
    select gen_random_uuid(), scope_id, requested_by, instructions, due_on, title, category, priority, series_request_id, occurrence_month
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

create function public.change_document_request_repeat(
  actor_id uuid, workspace_id uuid, engagement_id uuid, request_id uuid, enabled boolean
)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  target compliance_work.document_requests;
  company uuid;
begin
  select request.* into target
  from compliance_work.document_requests as request
  join compliance_work.document_request_scopes(actor_id, workspace_id, engagement_id) as scope on scope.id = request.scope_id
  where request.id = request_id and request.series_request_id is null
    and change_document_request_repeat.engagement_id is not null
  for update of request;
  if not found then raise sqlstate 'PT404' using message = 'The series is unavailable for this engagement'; end if;
  if enabled is null or (enabled and target.due_on is null) then
    raise sqlstate 'PT400' using message = 'A monthly request needs a deadline';
  end if;
  if target.repeat_monthly is distinct from enabled then
    update compliance_work.document_requests set repeat_monthly = enabled where id = target.id;
    select scope.client_organisation_id into company from public.client_engagement_scopes as scope where scope.id = target.scope_id;
    insert into cms_audit.audit_logs (actor_user_id, actor_database_role, organisation_id, table_name, operation, after_state)
    values (actor_id, 'service_role', company, 'compliance_work.document_requests', 'UPDATE',
      jsonb_build_object('id', target.id, 'repeat_monthly', enabled));
  end if;
  return true;
end;
$$;

revoke all on function public.generate_monthly_document_requests(date),
  public.change_document_request_repeat(uuid,uuid,uuid,uuid,boolean) from public, anon, authenticated, service_role;
grant execute on function public.generate_monthly_document_requests(date),
  public.change_document_request_repeat(uuid,uuid,uuid,uuid,boolean) to service_role;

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
        'series_request_id', request.series_request_id,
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

create extension if not exists pg_cron;
select cron.schedule(
  'ledgerly-monthly-document-requests',
  '10 23 * * *',
  $$select public.generate_monthly_document_requests();$$
);
