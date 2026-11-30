create or replace function public.read_workspace_navigation(workspace_id uuid)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  with workspace_roles as (
    select membership.role
    from public.memberships as membership
    where membership.organisation_id = workspace_id
      and membership.user_id = (select auth.uid())
      and membership.revoked_at is null
  ),
  workspace as (
    select organisation.id, organisation.name, organisation.kind
    from public.organisations as organisation
    where organisation.id = workspace_id
      and exists (select 1 from workspace_roles)
  ),
  navigation_scopes as (
    select null::uuid as engagement_id, entity.organisation_id, entity.id as entity_id, null::uuid as site_id
    from public.legal_entities as entity
    where entity.organisation_id = workspace_id
      and exists (select 1 from workspace_roles where role in ('client_owner', 'client_admin_it'))
    union all
    select null::uuid, assignment.organisation_id, assignment.legal_entity_id, assignment.site_id
    from public.client_accountant_assignments as assignment
    where assignment.organisation_id = workspace_id
      and assignment.user_id = (select auth.uid())
      and assignment.revoked_at is null
      and exists (select 1 from workspace_roles where role = 'client_accountant')
    union all
    select scope.engagement_id, scope.client_organisation_id, scope.legal_entity_id, scope.site_id
    from public.client_engagement_scopes as scope
    join public.client_engagement_assignments as assignment on assignment.scope_id = scope.id
    where scope.firm_organisation_id = workspace_id
      and assignment.user_id = (select auth.uid())
      and assignment.revoked_at is null
      and exists (select 1 from workspace_roles where role = 'firm_partner_owner')
  ),
  navigation_entities as (
    select scoped.engagement_id, entity.id, entity.name,
      coalesce((
        select jsonb_agg(jsonb_build_object('id', site.id, 'name', site.name) order by site.name, site.id)
        from public.sites as site
        where site.organisation_id = entity.organisation_id
          and site.legal_entity_id = entity.id
          and exists (
            select 1 from navigation_scopes as scope
            where scope.engagement_id is not distinct from scoped.engagement_id
              and scope.organisation_id = entity.organisation_id
              and scope.entity_id = entity.id
              and (scope.site_id is null or scope.site_id = site.id)
          )
      ), '[]'::jsonb) as sites
    from (select distinct engagement_id, organisation_id, entity_id from navigation_scopes) as scoped
    join public.legal_entities as entity
      on entity.organisation_id = scoped.organisation_id and entity.id = scoped.entity_id
  ),
  entity_groups as (
    select engagement_id,
      jsonb_agg(jsonb_build_object('id', id, 'name', name, 'sites', sites) order by name, id) as entities
    from navigation_entities
    group by engagement_id
  )
  select jsonb_build_object(
    'id', workspace.id,
    'name', workspace.name,
    'kind', workspace.kind,
    'roles', (select jsonb_agg(role order by role) from workspace_roles),
    'entities', coalesce((select entities from entity_groups where engagement_id is null), '[]'::jsonb),
    'engagements', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', engagement.id,
        'client_id', engagement.client_organisation_id,
        'client_name', client.name,
        'service_scope', engagement.service_scope,
        'entities', entity_groups.entities
      ) order by client.name, engagement.service_scope, engagement.id)
      from entity_groups
      join public.client_engagements as engagement on engagement.id = entity_groups.engagement_id
      join public.organisations as client on client.id = engagement.client_organisation_id
    ), '[]'::jsonb)
  )
  from workspace;
$$;

create function public.read_engagement_work(
  workspace_id uuid,
  engagement_id uuid,
  view_name text default 'dashboard',
  task_state text default 'active',
  task_kind text default 'all',
  month_start date default null,
  selected_day date default null,
  page_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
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
    and member.role = 'firm_partner_owner' and organisation.kind = 'firm'
  limit 1;
  if not found or not exists (
    select 1
    from public.client_engagements as engagement
    join public.client_engagement_assignments as assignment on assignment.engagement_id = engagement.id
    join public.memberships as member on member.organisation_id = assignment.firm_organisation_id
      and member.user_id = assignment.user_id and member.role = assignment.membership_role
    where engagement.id = read_engagement_work.engagement_id
      and engagement.firm_organisation_id = workspace_id and engagement.status = 'approved'
      and engagement.starts_at <= statement_timestamp()
      and (engagement.ends_at is null or engagement.ends_at > statement_timestamp())
      and assignment.user_id = actor and assignment.revoked_at is null and member.revoked_at is null
  ) then
    raise sqlstate 'PT404' using message = 'Business work is unavailable';
  end if;

  if view_name is null or view_name not in ('dashboard', 'tasks', 'calendar')
    or task_state is null or task_state not in ('all', 'active', 'completed', 'overdue', 'today', 'upcoming', 'unscheduled')
    or task_kind is null or task_kind not in ('all', 'obligation', 'document_request')
    or first_day < date '1900-01-01' or first_day > date '9999-12-01'
    or extract(day from first_day) <> 1 or page_offset is null or page_offset < 0 then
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
      where work.engagement_id = read_engagement_work.engagement_id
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
      'portfolio', '[]'::jsonb,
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

revoke all on function public.read_engagement_work(uuid, uuid, text, text, text, date, date, integer)
  from public, anon, service_role;
grant execute on function public.read_engagement_work(uuid, uuid, text, text, text, date, date, integer)
  to authenticated;
