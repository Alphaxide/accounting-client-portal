create table platform_access.client_onboardings (
  id uuid primary key,
  input jsonb not null,
  result jsonb not null
);
alter table platform_access.client_onboardings enable row level security;
revoke all on platform_access.client_onboardings from public, anon, authenticated, service_role;

create function public.check_client_onboarding(input jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  run_id uuid;
  target_firm uuid;
  partner uuid;
  email_address text;
  previous platform_access.client_onboardings;
begin
  if not platform_access.is_admin() then
    raise sqlstate 'PT403' using message = 'Platform administration is unavailable';
  end if;
  run_id := (input ->> 'id')::uuid;
  target_firm := (input ->> 'firm_id')::uuid;
  partner := (input ->> 'partner_id')::uuid;
  email_address := lower(btrim(input ->> 'email'));
  if run_id is null or target_firm is null or partner is null or email_address is null
    or length(email_address) > 254 or email_address !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$'
    or not coalesce(length(btrim(input ->> 'client_name')) between 1 and 160, false)
    or not coalesce(length(btrim(input ->> 'entity_name')) between 1 and 160, false)
    or not coalesce(length(btrim(input ->> 'service_scope')) between 1 and 500, false) then
    raise sqlstate 'PT400' using message = 'Enter valid client onboarding details';
  end if;

  select * into previous from platform_access.client_onboardings where id = run_id;
  if found then
    if previous.input = input then return jsonb_build_object('send_invite', false); end if;
    raise sqlstate 'PT409' using message = 'This onboarding reference is already in use';
  end if;

  if not exists (select 1 from public.memberships as member where member.organisation_id = target_firm
    and member.user_id = partner and member.role = 'firm_partner_owner' and member.revoked_at is null) then
    raise sqlstate 'PT409' using message = 'Choose an active partner in the selected firm';
  end if;
  return public.change_access_admin('invite', jsonb_build_object('email', email_address));
exception when invalid_text_representation then
  raise sqlstate 'PT400' using message = 'Invalid onboarding details';
end;
$$;

create function public.onboard_portal_client(input jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  run_id uuid := (input ->> 'id')::uuid;
  firm_id uuid := (input ->> 'firm_id')::uuid;
  partner_id uuid := (input ->> 'partner_id')::uuid;
  previous platform_access.client_onboardings;
  client_id uuid;
  entity_id uuid;
  created_engagement uuid;
  scope_id uuid;
  result jsonb;
begin
  if not platform_access.is_admin() then
    raise sqlstate 'PT403' using message = 'Platform administration is unavailable';
  end if;
  if run_id is null or firm_id is null or partner_id is null then
    raise sqlstate 'PT400' using message = 'Choose a firm and assigned partner';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('client-onboarding:' || run_id::text, 0));
  select * into previous from platform_access.client_onboardings where id = run_id;
  if found then
    if previous.input = input then return previous.result; end if;
    raise sqlstate 'PT409' using message = 'This onboarding reference is already in use';
  end if;

  client_id := (public.change_access_admin('create_workspace',
    jsonb_build_object('name', input ->> 'client_name', 'kind', 'client')) ->> 'id')::uuid;
  entity_id := (public.change_access_admin('create_entity',
    jsonb_build_object('name', input ->> 'entity_name', 'organisation_id', client_id)) ->> 'id')::uuid;
  perform public.change_access_admin('grant_membership',
    jsonb_build_object('email', input ->> 'email', 'organisation_id', client_id, 'role', 'client_owner'));
  created_engagement := (public.change_access_admin('create_engagement', jsonb_build_object(
    'client_id', client_id, 'firm_id', firm_id, 'service_scope', input ->> 'service_scope',
    'starts_at', statement_timestamp())) ->> 'id')::uuid;
  perform public.change_access_admin('save_engagement_scope',
    jsonb_build_object('engagement_id', created_engagement, 'entity_id', entity_id, 'allows_document_review', true));
  select id into strict scope_id from public.client_engagement_scopes
    where client_engagement_scopes.engagement_id = created_engagement and legal_entity_id = entity_id;
  perform public.change_access_admin('assign_partner', jsonb_build_object('scope_id', scope_id, 'user_id', partner_id));
  perform public.change_access_admin('change_engagement', jsonb_build_object('engagement_id', created_engagement, 'status', 'approved'));

  result := jsonb_build_object('client_id', client_id, 'entity_id', entity_id, 'engagement_id', created_engagement);
  insert into platform_access.client_onboardings values (run_id, input, result);
  return result;
exception when invalid_text_representation then
  raise sqlstate 'PT400' using message = 'Invalid onboarding details';
end;
$$;

create table compliance_work.workspace_document_types (
  id uuid primary key default gen_random_uuid(),
  firm_id uuid references public.organisations(id),
  name text not null check (length(btrim(name)) between 1 and 80),
  metadata text not null check (metadata in ('none', 'period', 'expiry')),
  template_key text unique
);
create unique index workspace_document_type_names
  on compliance_work.workspace_document_types (firm_id, lower(name)) nulls not distinct;
insert into compliance_work.workspace_document_types (name, metadata, template_key) values
  ('Payroll Register', 'period', 'paye_payroll'), ('PAYE Return', 'period', 'paye_return'),
  ('PAYE Payment Receipt', 'period', 'paye_receipt'), ('Business License', 'expiry', 'business_license');

create table compliance_work.objective_workspaces (
  id uuid primary key,
  scope_id uuid not null references public.client_engagement_scopes(id),
  title text not null check (length(btrim(title)) between 1 and 140),
  period_start date,
  period_end date,
  due_on date,
  owner_id uuid not null references auth.users(id),
  template text not null check (template in ('paye', 'custom')),
  created_at timestamptz not null default statement_timestamp(),
  completed_at timestamptz,
  completed_by uuid references auth.users(id),
  check ((period_start is null) = (period_end is null)),
  check (period_start is null or (isfinite(period_start) and isfinite(period_end) and period_start <= period_end)),
  check (template <> 'paye' or period_start is not null),
  check (due_on is null or isfinite(due_on)),
  check ((completed_at is null) = (completed_by is null))
);
create index objective_workspaces_by_scope on compliance_work.objective_workspaces(scope_id, created_at desc);

create table compliance_work.objective_workspace_items (
  id uuid primary key default gen_random_uuid(),
  objective_id uuid not null references compliance_work.objective_workspaces(id),
  type_id uuid not null references compliance_work.workspace_document_types(id),
  purpose text not null check (purpose in ('evidence', 'output')),
  request_id uuid unique references compliance_work.document_requests(id),
  version_id uuid references compliance_work.document_versions(id),
  expires_on date check (expires_on is null or isfinite(expires_on)),
  unique(objective_id, type_id, purpose)
);

create table compliance_work.objective_document_events (
  id uuid primary key default gen_random_uuid(),
  objective_id uuid not null references compliance_work.objective_workspaces(id),
  item_id uuid not null references compliance_work.objective_workspace_items(id),
  document_id uuid not null references compliance_work.documents(id),
  version_id uuid not null references compliance_work.document_versions(id),
  actor_id uuid not null references auth.users(id),
  action text not null check (action in ('linked', 'unlinked', 'used', 'recorded_output')),
  occurred_at timestamptz not null default clock_timestamp()
);
create index objective_document_events_by_item on compliance_work.objective_document_events(item_id);
create index objective_document_events_by_document on compliance_work.objective_document_events(document_id, occurred_at);

alter table compliance_work.workspace_document_types enable row level security;
alter table compliance_work.objective_workspaces enable row level security;
alter table compliance_work.objective_workspace_items enable row level security;
alter table compliance_work.objective_document_events enable row level security;
revoke all on compliance_work.workspace_document_types, compliance_work.objective_workspaces,
  compliance_work.objective_workspace_items, compliance_work.objective_document_events from public, anon, authenticated, service_role;

create function compliance_work.can_use_objective_scope(target_scope uuid, firm_id uuid, actor uuid)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from public.client_engagement_scopes as scope
    where scope.id = target_scope and scope.firm_organisation_id = firm_id
      and scope.allows_document_review and engagement_access.has_active_assignment_for(scope.id, actor)
  );
$$;

create function compliance_work.objective_file_approved(engagement uuid, target_version uuid)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from compliance_work.firm_document_reviews as review
    join compliance_work.document_versions as version on version.id = review.version_id
    where review.engagement_id = engagement and review.version_id = target_version
      and review.decision = 'approved' and version.scan_status = 'clean'
      and compliance_work.scanned_object_matches(version)
  );
$$;

create function public.read_objective_workspaces(workspace_id uuid)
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
          jsonb_agg(jsonb_build_object('id', entity.id, 'name', entity.name) order by entity.name, entity.id) as entities
        from public.client_engagement_scopes as scope
        join public.client_engagements as e on e.id = scope.engagement_id
        join public.organisations as client on client.id = scope.client_organisation_id
        join public.legal_entities as entity on entity.id = scope.legal_entity_id
        where compliance_work.can_use_objective_scope(scope.id, workspace_id, actor)
        group by e.id, client.name
      ) as eligible
    ), '[]'),
    'types', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'metadata', t.metadata) order by t.name)
      from compliance_work.workspace_document_types as t where t.firm_id is null or t.firm_id = workspace_id), '[]'),
    'objectives', coalesce((
      select jsonb_agg(to_jsonb(objective) || jsonb_build_object('engagement_id', scope.engagement_id,
        'entity_id', scope.legal_entity_id, 'entity_name', entity.name, 'client_name', client.name, 'owner', owner.email,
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

create function public.change_objective_workspaces(workspace_id uuid, operation text, input jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  objective compliance_work.objective_workspaces;
  scope public.client_engagement_scopes;
  item compliance_work.objective_workspace_items;
  doc_type compliance_work.workspace_document_types;
  doc compliance_work.documents;
  version compliance_work.document_versions;
  new_request_id uuid;
  target_id uuid := (input ->> 'id')::uuid;
  expiry date;
  item_purpose text;
begin
  if operation = 'create_type' then
    if not exists (select 1 from public.memberships where organisation_id = workspace_id and user_id = actor
      and revoked_at is null and role in ('firm_admin_it', 'firm_partner_owner')) then
      raise sqlstate 'PT403' using message = 'Document type administration is unavailable';
    end if;
    if exists (select 1 from compliance_work.workspace_document_types as t
      where t.firm_id is null and lower(t.name) = lower(btrim(input ->> 'name'))) then
      raise sqlstate 'PT409' using message = 'A document type with this name already exists';
    end if;
    insert into compliance_work.workspace_document_types (firm_id, name, metadata)
      values (workspace_id, btrim(input ->> 'name'), input ->> 'metadata') returning id into target_id;
    return jsonb_build_object('id', target_id);
  end if;

  if operation = 'create' then
    select s.* into scope from public.client_engagement_scopes as s
    where s.engagement_id = (input ->> 'engagement_id')::uuid and s.legal_entity_id = (input ->> 'entity_id')::uuid
      and compliance_work.can_use_objective_scope(s.id, workspace_id, actor);
    if not found then raise sqlstate 'PT404' using message = 'Client engagement unavailable'; end if;

    insert into compliance_work.objective_workspaces (id, scope_id, title, period_start, period_end, due_on, owner_id, template)
    values (target_id, scope.id, btrim(input ->> 'title'), nullif(input ->> 'period_start', '')::date, nullif(input ->> 'period_end', '')::date,
      nullif(input ->> 'due_on', '')::date, actor, input ->> 'template')
    on conflict (id) do nothing;
    if not found then
      if exists (select 1 from compliance_work.objective_workspaces as existing
        where existing.id = target_id and existing.scope_id = scope.id and existing.owner_id = actor
          and existing.title = btrim(input ->> 'title') and existing.template = input ->> 'template'
          and existing.period_start is not distinct from nullif(input ->> 'period_start', '')::date and existing.period_end is not distinct from nullif(input ->> 'period_end', '')::date
          and existing.due_on is not distinct from nullif(input ->> 'due_on', '')::date) then
        return jsonb_build_object('id', target_id);
      end if;
      raise sqlstate 'PT409' using message = 'Workspace identifier is already in use';
    end if;
    if input ->> 'template' = 'paye' then
      insert into compliance_work.objective_workspace_items (objective_id, type_id, purpose)
      select target_id, t.id, case when t.template_key = 'paye_receipt' then 'output' else 'evidence' end
      from compliance_work.workspace_document_types as t
      where t.template_key in ('paye_payroll', 'paye_return', 'paye_receipt');
    end if;
    return jsonb_build_object('id', target_id);
  end if;

  select w.* into objective from compliance_work.objective_workspaces as w where w.id = target_id
    and compliance_work.can_use_objective_scope(w.scope_id, workspace_id, actor) for update;
  if not found then raise sqlstate 'PT404' using message = 'Workspace unavailable'; end if;
  if objective.completed_at is not null then
    if operation = 'complete' then return jsonb_build_object('id', target_id); end if;
    raise sqlstate 'PT409' using message = 'Completed workspaces are read-only';
  end if;
  select s.* into strict scope from public.client_engagement_scopes as s where s.id = objective.scope_id;

  if operation = 'add_item' then
    item_purpose := input ->> 'purpose';
    select t.* into doc_type from compliance_work.workspace_document_types as t
      where t.id = (input ->> 'type_id')::uuid and (t.firm_id is null or t.firm_id = workspace_id);
    if not found then raise sqlstate 'PT404' using message = 'Document type unavailable'; end if;
    insert into compliance_work.objective_workspace_items (objective_id, type_id, purpose)
      values (target_id, doc_type.id, item_purpose) on conflict (objective_id, type_id, purpose) do nothing;
  elsif operation = 'complete' then
    if not exists (select 1 from compliance_work.objective_workspace_items where objective_id = target_id)
      or exists (select 1 from compliance_work.objective_workspace_items as i where i.objective_id = target_id
        and not compliance_work.objective_file_approved(scope.engagement_id, i.version_id)) then
      raise sqlstate 'PT409' using message = 'Every checklist item requires an approved file version';
    end if;
    insert into compliance_work.objective_document_events (objective_id, item_id, document_id, version_id, actor_id, action)
      select target_id, i.id, v.document_id, v.id, actor, case i.purpose when 'output' then 'recorded_output' else 'used' end
      from compliance_work.objective_workspace_items as i
      join compliance_work.document_versions as v on v.id = i.version_id where i.objective_id = target_id;
    perform public.complete_document_request(actor, workspace_id, scope.engagement_id, i.request_id)
      from compliance_work.objective_workspace_items as i where i.objective_id = target_id and i.request_id is not null;
    update compliance_work.objective_workspaces set completed_at = clock_timestamp(), completed_by = actor where id = target_id;
  else
    select i.* into item from compliance_work.objective_workspace_items as i
      where i.id = (input ->> 'item_id')::uuid and i.objective_id = target_id;
    if not found then raise sqlstate 'PT404' using message = 'Checklist item unavailable'; end if;
    select t.* into strict doc_type from compliance_work.workspace_document_types as t where t.id = item.type_id;
    if operation = 'request' then
      if item.request_id is not null then return jsonb_build_object('id', item.request_id); end if;
      new_request_id := gen_random_uuid();
      perform public.create_document_request_with_details(actor, workspace_id, scope.engagement_id, scope.legal_entity_id, new_request_id,
        input ->> 'instructions', objective.due_on, doc_type.name, doc_type.name, 'medium', false);
      update compliance_work.objective_workspace_items set request_id = new_request_id where id = item.id;
      return jsonb_build_object('id', new_request_id);
    elsif operation = 'remove_item' then
      if objective.template = 'paye' and doc_type.template_key in ('paye_payroll', 'paye_return', 'paye_receipt') then
        raise sqlstate 'PT409' using message = 'This item is required by the PAYE template';
      end if;
      if item.request_id is not null or item.version_id is not null or exists (
        select 1 from compliance_work.objective_document_events as event where event.item_id = item.id
      ) then
        raise sqlstate 'PT409' using message = 'This item has recorded activity';
      end if;
      delete from compliance_work.objective_workspace_items where id = item.id;
    elsif operation in ('link', 'unlink') then
      if operation = 'link' then
        select v.* into version from compliance_work.document_versions as v
          join compliance_work.documents as d on d.id = v.document_id
          where v.id = (input ->> 'version_id')::uuid and v.uploaded_at is not null
            and d.legal_entity_id = scope.legal_entity_id and d.organisation_id = scope.client_organisation_id;
        if not found then raise sqlstate 'PT404' using message = 'File version unavailable'; end if;
        select d.* into strict doc from compliance_work.documents as d where d.id = version.document_id;
        if doc_type.metadata = 'period'
          and (doc.period_start > objective.period_end or doc.period_end < objective.period_start) then
          raise sqlstate 'PT409' using message = 'The file reporting period must overlap the workspace period';
        end if;
        expiry := case when doc_type.metadata = 'expiry' then nullif(input ->> 'expires_on', '')::date end;
        if doc_type.metadata = 'expiry' and (expiry is null or not isfinite(expiry) or expiry < coalesce(objective.period_end, objective.due_on)) then
          raise sqlstate 'PT400' using message = 'Enter a document expiry date covering the workspace period';
        end if;
      end if;

      if (item.version_id, item.expires_on) is not distinct from (version.id, expiry) then
        return jsonb_build_object('id', target_id);
      end if;
      if item.version_id is not null then
        insert into compliance_work.objective_document_events (objective_id, item_id, document_id, version_id, actor_id, action)
          select target_id, item.id, v.document_id, v.id, actor, 'unlinked'
          from compliance_work.document_versions as v where v.id = item.version_id;
      end if;
      if version.id is not null then
        insert into compliance_work.objective_document_events (objective_id, item_id, document_id, version_id, actor_id, action)
          values (target_id, item.id, version.document_id, version.id, actor, 'linked');
      end if;
      update compliance_work.objective_workspace_items set version_id = version.id, expires_on = expiry where id = item.id;
    else
      raise sqlstate 'PT400' using message = 'Invalid workspace action';
    end if;
  end if;
  return jsonb_build_object('id', target_id);
exception
  when unique_violation then raise sqlstate 'PT409' using message = 'This record already exists';
  when check_violation or not_null_violation or invalid_text_representation or invalid_datetime_format
    or datetime_field_overflow then raise sqlstate 'PT400' using message = 'Check the workspace details';
end;
$$;

revoke all on function public.check_client_onboarding(jsonb), public.onboard_portal_client(jsonb), public.read_objective_workspaces(uuid),
  public.change_objective_workspaces(uuid,text,jsonb), compliance_work.can_use_objective_scope(uuid,uuid,uuid),
  compliance_work.objective_file_approved(uuid,uuid) from public, anon, authenticated, service_role;
grant execute on function public.check_client_onboarding(jsonb), public.onboard_portal_client(jsonb), public.read_objective_workspaces(uuid),
  public.change_objective_workspaces(uuid,text,jsonb) to authenticated;

create or replace function public.read_portal_document_timeline(
  actor_id uuid, workspace_id uuid, engagement_id uuid, target_document uuid
)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if not compliance_work.portal_document_visible(actor_id, workspace_id, engagement_id, target_document) then
    raise sqlstate 'PT404' using message = 'Document is unavailable';
  end if;
  return jsonb_build_object(
    'can_edit', engagement_id is null and compliance_work.portal_document_editable(actor_id, workspace_id, target_document),
    'versions', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', version.id, 'number', version.version_number, 'filename', version.original_filename,
        'uploaded_at', version.uploaded_at, 'uploaded_by', uploader.email, 'scan_status', case
          when version.scan_status = 'clean' and not compliance_work.scanned_object_matches(version) then 'unavailable'
          else version.scan_status end,
        'reviewed_at', coalesce(client_review.reviewed_at, firm_review.reviewed_at),
        'decision', coalesce(client_review.decision, firm_review.decision), 'reviewed_by', reviewer.email,
        'reason', coalesce(client_review.reason, firm_review.reason)
      ) order by version.version_number desc)
      from compliance_work.document_versions as version
      left join compliance_work.document_reviews as client_review
        on client_review.version_id = version.id and engagement_id is null
      left join compliance_work.firm_document_reviews as firm_review
        on firm_review.version_id = version.id and firm_review.engagement_id = read_portal_document_timeline.engagement_id
      left join auth.users as uploader on uploader.id = version.uploaded_by
      left join auth.users as reviewer on reviewer.id = coalesce(client_review.reviewer_id, firm_review.reviewer_id)
      where version.document_id = target_document and version.uploaded_at is not null
    ), '[]'::jsonb),
    'comments', coalesce((
      select jsonb_agg(jsonb_build_object('id', comment.id, 'message', comment.message,
        'author_side', case when comment.engagement_id is null then 'client' else 'firm' end,
        'mine', comment.author_id = actor_id, 'created_at', comment.created_at)
        order by comment.created_at, comment.id)
      from compliance_work.document_portal_comments as comment
      where comment.document_id = target_document
        and (read_portal_document_timeline.engagement_id is null or comment.engagement_id is null
          or comment.engagement_id = read_portal_document_timeline.engagement_id)
    ), '[]'::jsonb),
    'workspace_events', coalesce((
      select jsonb_agg(jsonb_build_object('id', event.id, 'workspace_id', objective.id,
        'workspace_title', objective.title, 'action', event.action, 'at', event.occurred_at,
        'actor', account.email, 'version', version.version_number, 'item', kind.name)
        order by event.occurred_at desc, event.id)
      from compliance_work.objective_document_events as event
      join compliance_work.objective_workspaces as objective on objective.id = event.objective_id
      join public.client_engagement_scopes as scope on scope.id = objective.scope_id
      join compliance_work.objective_workspace_items as item on item.id = event.item_id
      join compliance_work.workspace_document_types as kind on kind.id = item.type_id
      join compliance_work.document_versions as version on version.id = event.version_id
      left join auth.users as account on account.id = event.actor_id
      where event.document_id = target_document and scope.engagement_id = read_portal_document_timeline.engagement_id
        and compliance_work.can_use_objective_scope(scope.id, workspace_id, read_portal_document_timeline.actor_id)
    ), '[]'::jsonb),
    'workspace_submissions', coalesce((
      select jsonb_agg(jsonb_build_object('id', link.request_id, 'workspace_id', objective.id,
        'workspace_title', objective.title, 'action', 'submitted', 'at', version.uploaded_at,
        'actor', account.email, 'version', version.version_number, 'item', kind.name))
      from compliance_work.document_request_files as link
      join compliance_work.objective_workspace_items as item on item.request_id = link.request_id
      join compliance_work.objective_workspaces as objective on objective.id = item.objective_id
      join public.client_engagement_scopes as scope on scope.id = objective.scope_id
      join compliance_work.workspace_document_types as kind on kind.id = item.type_id
      join compliance_work.document_versions as version on version.document_id = link.document_id and version.version_number = 1
      left join auth.users as account on account.id = version.uploaded_by
      where link.document_id = target_document and version.uploaded_at is not null
        and scope.engagement_id = read_portal_document_timeline.engagement_id
        and compliance_work.can_use_objective_scope(scope.id, workspace_id, read_portal_document_timeline.actor_id)
    ), '[]'::jsonb),
    'edits', coalesce((
      select jsonb_agg(event.occurred_at order by event.occurred_at desc)
      from cms_audit.audit_logs as event
      where event.table_name = 'compliance_work.documents' and event.operation = 'UPDATE'
        and event.after_state @> jsonb_build_object('id', target_document, 'action', 'metadata_updated')
    ), '[]'::jsonb)
  );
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
        'category', request.category, 'workspace_period_start', objective.period_start,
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
      left join compliance_work.objective_workspace_items as item on item.request_id = request.id
      left join compliance_work.objective_workspaces as objective on objective.id = item.objective_id
    ), '[]'::jsonb)
  );
$$;
