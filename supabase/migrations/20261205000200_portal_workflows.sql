create or replace function public.read_access_admin()
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not platform_access.is_admin() then
    raise sqlstate 'PT403' using message = 'Platform administration is unavailable';
  end if;
  return jsonb_build_object(
    'organisations', coalesce((select jsonb_agg(to_jsonb(item) order by item.name, item.id) from public.organisations as item), '[]'),
    'entities', coalesce((select jsonb_agg(to_jsonb(item) order by item.name, item.id) from public.legal_entities as item), '[]'),
    'sites', coalesce((select jsonb_agg(to_jsonb(item) order by item.name, item.id) from public.sites as item), '[]'),
    'memberships', coalesce((
      select jsonb_agg(to_jsonb(member) || jsonb_build_object('email', account.email, 'setup_status',
        case when nullif(account.encrypted_password, '') is not null then 'ready'
          when account.invited_at is not null then 'invited' else 'pending' end) order by account.email, member.role, member.organisation_id)
      from public.memberships as member join auth.users as account on account.id = member.user_id
    ), '[]'),
    'accountant_assignments', coalesce((
      select jsonb_agg(to_jsonb(item) order by item.organisation_id, item.id) from public.client_accountant_assignments as item
    ), '[]'),
    'engagements', coalesce((
      select jsonb_agg(to_jsonb(item) order by item.created_at desc, item.id) from public.client_engagements as item
    ), '[]'),
    'scopes', coalesce((
      select jsonb_agg(to_jsonb(item) order by item.engagement_id, item.id) from public.client_engagement_scopes as item
    ), '[]'),
    'partner_assignments', coalesce((
      select jsonb_agg(to_jsonb(item) order by item.scope_id, item.user_id) from public.client_engagement_assignments as item
    ), '[]'),
    'audit', coalesce((
      select jsonb_agg(to_jsonb(event) order by event.occurred_at desc, event.id)
      from (
        select entry.id, entry.occurred_at, account.email as actor_email, entry.organisation_id, entry.table_name, entry.operation
        from cms_audit.audit_logs as entry
        left join auth.users as account on account.id = entry.actor_user_id
        where entry.table_name in ('organisations', 'legal_entities', 'sites', 'memberships',
          'client_accountant_assignments', 'client_engagements', 'client_engagement_scopes', 'client_engagement_assignments',
          'auth_invitation_requests')
        order by entry.occurred_at desc, entry.id limit 25
      ) as event
    ), '[]')
  );
end;
$$;

create or replace function public.read_workspace_team(workspace_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform platform_access.require_workspace_team_admin(workspace_id);
  return jsonb_build_object('memberships', coalesce((
    select jsonb_agg(jsonb_build_object('user_id', member.user_id, 'email', account.email, 'role', member.role,
      'organisation_id', member.organisation_id, 'revoked_at', member.revoked_at,
      'setup_status', case when nullif(account.encrypted_password, '') is not null then 'ready'
        when account.invited_at is not null then 'invited' else 'pending' end)
      order by account.email, member.role)
    from public.memberships as member join auth.users as account on account.id = member.user_id
    where member.organisation_id = workspace_id
  ), '[]'::jsonb));
end;
$$;

create or replace function public.read_workspace_work(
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
      'engagement_counts', coalesce((select jsonb_object_agg(engagement_id, jsonb_build_object('active', active, 'overdue', overdue))
        from (select engagement_id, count(*) filter (where not completed) as active,
          count(*) filter (where state = 'overdue') as overdue from items
          where view_name = 'dashboard' and workspace.kind = 'firm' and engagement_id is not null group by engagement_id) as totals), '{}'::jsonb),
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
