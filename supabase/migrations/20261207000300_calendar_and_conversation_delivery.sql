alter table compliance_work.workspace_messages
  add column attached_version_id uuid references compliance_work.document_versions(id);

update compliance_work.workspace_messages as message
set attached_version_id = (
  select version.id from compliance_work.document_versions version
  where version.document_id = message.attached_document_id and version.uploaded_at <= message.sent_at
  order by version.version_number desc limit 1
)
where message.attached_document_id is not null;

create table compliance_work.conversation_reads (
  scope_id uuid not null references public.client_engagement_scopes(id),
  reader_id uuid not null references auth.users(id),
  read_through timestamptz not null,
  primary key (scope_id,reader_id)
);
alter table compliance_work.conversation_reads enable row level security;
revoke all on compliance_work.conversation_reads from public, anon, authenticated, service_role;

create function public.mark_workspace_conversation_read(workspace_id uuid, engagement_id uuid, conversation_id uuid, last_message uuid)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  seen timestamptz;
begin
  perform compliance_work.require_workspace_conversation(workspace_id,engagement_id,conversation_id);
  select m.sent_at into seen from compliance_work.workspace_messages m where m.id = last_message and m.scope_id = conversation_id;
  if not found then raise sqlstate 'PT404' using message = 'Message unavailable'; end if;
  insert into compliance_work.conversation_reads(scope_id,reader_id,read_through) values(conversation_id,auth.uid(),seen)
  on conflict (scope_id,reader_id) do update set read_through = greatest(excluded.read_through,conversation_reads.read_through);
  return true;
end;
$$;
revoke all on function public.mark_workspace_conversation_read(uuid,uuid,uuid,uuid) from public, anon, authenticated, service_role;
grant execute on function public.mark_workspace_conversation_read(uuid,uuid,uuid,uuid) to authenticated;

create or replace function public.read_workspace_conversations(workspace_id uuid, engagement_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', scope.id, 'client_name', client.name, 'firm_name', firm.name, 'entity_name', entity.name, 'entity_id', entity.id,
    'service_scope', engagement.service_scope, 'unread', (select count(*) from compliance_work.workspace_messages m
      where m.scope_id = scope.id and m.sender_id <> auth.uid()
        and m.sent_at > coalesce((select r.read_through from compliance_work.conversation_reads r
          where r.scope_id = scope.id and r.reader_id = auth.uid()), '-infinity'::timestamptz))
  ) order by client.name, firm.name, entity.name, scope.id), '[]'::jsonb)
  from compliance_work.document_request_scopes(auth.uid(), workspace_id, engagement_id) as scope
  join public.client_engagements as engagement on engagement.id = scope.engagement_id
  join public.organisations as client on client.id = scope.client_organisation_id
  join public.organisations as firm on firm.id = scope.firm_organisation_id
  join public.legal_entities as entity on entity.id = scope.legal_entity_id
  where scope.allows_document_review and engagement.status = 'approved'
    and engagement.starts_at <= statement_timestamp()
    and (engagement.ends_at is null or engagement.ends_at > statement_timestamp());
$$;

create or replace function public.read_workspace_conversation_messages(
  workspace_id uuid, engagement_id uuid, conversation_id uuid, page_offset integer default 0
)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform compliance_work.require_workspace_conversation(workspace_id, engagement_id, conversation_id);
  if page_offset is null or page_offset < 0 then raise sqlstate 'PT400' using message = 'Invalid page'; end if;
  return (
    select jsonb_build_object(
      'items', coalesce(jsonb_agg(to_jsonb(entry) - 'page_rank' order by entry.created_at, entry.id) filter (where entry.page_rank <= 50), '[]'::jsonb),
      'has_more', count(*) > 50
    ) from (
      select item.id, item.message, item.sender_side as author_side, item.sent_at as created_at,
        item.sender_id = auth.uid() as mine, compliance_work.delivery_actor_name(item.sender_id) as author_name,
        case when version.id is not null then jsonb_build_object(
          'document_id', document.id, 'filename', version.original_filename, 'version_id', version.id
        ) end as attachment,
        row_number() over (order by item.sent_at desc, item.id desc) - page_offset as page_rank
      from compliance_work.workspace_messages as item
      left join compliance_work.documents as document on document.id = item.attached_document_id
      left join compliance_work.document_versions as version
        on version.id = item.attached_version_id and version.document_id = document.id
        and compliance_work.portal_document_visible(auth.uid(), workspace_id, engagement_id, document.id)
      where item.scope_id = conversation_id
      order by item.sent_at desc, item.id desc limit 51 offset page_offset
    ) as entry
  );
end;
$$;

create or replace function public.send_workspace_message_with_attachment(
  workspace_id uuid, engagement_id uuid, conversation_id uuid, message_id uuid, message text, attached_document uuid
)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  attachment_version uuid;
begin
  perform compliance_work.require_workspace_conversation(workspace_id, engagement_id, conversation_id);
  message := nullif(btrim(message, E' \t\r\n'), '');
  if message_id is null or message is null or char_length(message) > 2000 then
    raise sqlstate 'PT400' using message = 'Enter a message';
  end if;
  if attached_document is not null and not exists (
    select from public.client_engagement_scopes as scope
    join compliance_work.documents as document
      on document.id = attached_document and document.organisation_id = scope.client_organisation_id
      and document.legal_entity_id = scope.legal_entity_id
    where scope.id = conversation_id
      and compliance_work.portal_document_visible(actor, workspace_id, send_workspace_message_with_attachment.engagement_id, document.id)
  ) then raise sqlstate 'PT404' using message = 'This document cannot be shared in this conversation'; end if;
  attachment_version := compliance_work.latest_uploaded_document_version(attached_document);
  insert into compliance_work.workspace_messages (id, scope_id, sender_id, sender_side, message, attached_document_id, attached_version_id)
  values (message_id, conversation_id, actor, case when engagement_id is null then 'client' else 'firm' end, message, attached_document, attachment_version)
  on conflict (id) do nothing;
  if not found and not exists (select from compliance_work.workspace_messages as existing
    where existing.id = message_id and existing.scope_id = conversation_id and existing.sender_id = actor
      and existing.message = send_workspace_message_with_attachment.message
      and existing.attached_document_id is not distinct from attached_document) then
    raise sqlstate 'PT409' using message = 'Message identifier already used';
  end if;
  return true;
end;
$$;

create or replace function public.send_workspace_message_version(
  workspace_id uuid, engagement_id uuid, conversation_id uuid, message_id uuid, message text, attached_document uuid, sent_version uuid
)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  attachment_version uuid;
begin
  perform compliance_work.require_workspace_conversation(workspace_id, engagement_id, conversation_id);
  message := nullif(btrim(message, E' \t\r\n'), '');
  if message_id is null or message is null or char_length(message) > 2000 then
    raise sqlstate 'PT400' using message = 'Enter a message';
  end if;
  if attached_document is not null and not exists (
    select from public.client_engagement_scopes as scope
    join compliance_work.documents as document
      on document.id = attached_document and document.organisation_id = scope.client_organisation_id
      and document.legal_entity_id = scope.legal_entity_id
    where scope.id = conversation_id
      and compliance_work.portal_document_visible(actor, workspace_id, send_workspace_message_version.engagement_id, document.id)
  ) then raise sqlstate 'PT404' using message = 'This document cannot be shared in this conversation'; end if;
  if (attached_document is null) <> (sent_version is null) or (sent_version is not null and
    not exists (select from compliance_work.document_versions v where v.id = sent_version
      and v.document_id = attached_document and v.uploaded_at is not null)) then
    raise sqlstate 'PT404' using message = 'The selected document version is unavailable';
  end if;
  attachment_version := sent_version;
  insert into compliance_work.workspace_messages (id, scope_id, sender_id, sender_side, message, attached_document_id, attached_version_id)
  values (message_id, conversation_id, actor, case when engagement_id is null then 'client' else 'firm' end, message, attached_document, attachment_version)
  on conflict (id) do nothing;
  if not found and not exists (select from compliance_work.workspace_messages as existing
    where existing.id = message_id and existing.scope_id = conversation_id and existing.sender_id = actor
      and existing.message = send_workspace_message_version.message
      and existing.attached_document_id is not distinct from attached_document
      and existing.attached_version_id is not distinct from sent_version) then
    raise sqlstate 'PT409' using message = 'Message identifier already used';
  end if;
  return true;
end;
$$;

revoke all on function public.send_workspace_message_version(uuid,uuid,uuid,uuid,text,uuid,uuid) from public, anon, authenticated, service_role;
grant execute on function public.send_workspace_message_version(uuid,uuid,uuid,uuid,text,uuid,uuid) to authenticated;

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

  union all
  select audit.id,'audit',audit.title,client.id,client.name,entity.name,audit.due_on,
    audit.status = 'signed_off',replace(audit.status,'_',' ') || ' · ' || compliance_work.delivery_actor_name(audit.owner_id),
    scope.engagement_id,false
  from compliance_work.audit_engagements audit
  join public.client_engagement_scopes scope on scope.id = audit.scope_id
  join public.organisations client on client.id = scope.client_organisation_id
  join public.legal_entities entity on entity.id = scope.legal_entity_id
  where workspace_kind = 'firm' and compliance_work.can_use_objective_scope(scope.id,workspace_id,actor_id)

  union all
  select proc.id,'audit_procedure',proc.title,client.id,client.name,entity.name,proc.due_on,proc.completed_by is not null,
    'Assigned to ' || compliance_work.delivery_actor_name(proc.assigned_to),scope.engagement_id,false
  from compliance_work.audit_procedures proc join compliance_work.audit_engagements audit on audit.id = proc.audit_id
  join public.client_engagement_scopes scope on scope.id = audit.scope_id
  join public.organisations client on client.id = scope.client_organisation_id
  join public.legal_entities entity on entity.id = scope.legal_entity_id
  where workspace_kind = 'firm' and compliance_work.can_use_objective_scope(scope.id,workspace_id,actor_id)

  union all
  select action.id,'action',action.title,client.id,client.name,entity.name,action.due_on,action.completed_at is not null,
    'Assigned to ' || compliance_work.delivery_actor_name(action.assigned_to),
    case when workspace_kind = 'firm' then scope.engagement_id end,false
  from compliance_work.engagement_actions action join public.client_engagement_scopes scope on scope.id = action.scope_id
  join public.organisations client on client.id = scope.client_organisation_id
  join public.legal_entities entity on entity.id = scope.legal_entity_id
  where compliance_work.delivery_scope_visible(scope,workspace_id,actor_id)

  union all
  select tax.id,'tax',replace(upper(tax.tax_type),'_',' ') || ' · ' || to_char(tax.period_start,'Mon YYYY'),
    client.id,client.name,entity.name,tax.due_on,tax.status = 'filed' and (tax.amount_due = 0 or tax.paid_on is not null),
    case when tax.status = 'filed' and tax.amount_due > 0 and tax.paid_on is null then 'Payment pending'
      else tax.status end || ' · ' || compliance_work.delivery_actor_name(tax.owner_id),
    scope.engagement_id,false
  from compliance_work.tax_filings tax
  join public.organisations client on client.id = tax.organisation_id
  join public.legal_entities entity on entity.id = tax.entity_id
  left join public.client_engagement_scopes scope on workspace_kind = 'firm' and scope.site_id is null
    and scope.legal_entity_id = tax.entity_id and compliance_work.can_use_objective_scope(scope.id,workspace_id,actor_id)
  where (workspace_kind = 'firm' and scope.id is not null) or (workspace_kind = 'client'
    and tax.organisation_id = workspace_id and compliance_work.can_upload_client_document(actor_id,workspace_id,tax.entity_id))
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
    or task_kind is null or task_kind not in ('all', 'obligation', 'document_request', 'objective', 'audit', 'audit_procedure', 'action', 'tax')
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

create or replace function public.read_engagement_work(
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
    or task_kind is null or task_kind not in ('all', 'obligation', 'document_request', 'objective', 'audit', 'audit_procedure', 'action', 'tax')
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
