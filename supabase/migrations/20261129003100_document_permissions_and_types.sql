alter table public.client_engagement_assignments
  add column can_request_files boolean not null default true,
  add column can_review_files boolean not null default true,
  add column can_approve_files boolean not null default true;

create function compliance_work.has_file_permission(target_scope uuid, actor uuid, permission text)
returns boolean language sql stable set search_path = '' as $$
  select engagement_access.has_active_assignment_for(target_scope, actor)
    and exists (
      select 1 from public.client_engagement_assignments as assignment
      join public.client_engagement_scopes as scope on scope.id = assignment.scope_id
      where scope.id = target_scope and scope.allows_document_review and assignment.user_id = actor
        and case permission when 'request' then assignment.can_request_files
          when 'review' then assignment.can_review_files when 'approve' then assignment.can_approve_files else false end
    );
$$;
revoke all on function compliance_work.has_file_permission(uuid,uuid,text) from public, anon, authenticated, service_role;

create function compliance_work.can_decide_document(actor uuid, firm uuid, engagement uuid, client uuid, entity uuid, permission text)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from public.client_engagement_scopes as scope
    where scope.firm_organisation_id = firm and scope.engagement_id = engagement
      and scope.client_organisation_id = client and scope.legal_entity_id = entity
      and compliance_work.has_file_permission(scope.id, actor, permission)
  );
$$;
revoke all on function compliance_work.can_decide_document(uuid,uuid,uuid,uuid,uuid,text)
  from public, anon, authenticated, service_role;

create or replace function public.change_access_admin(operation text, input jsonb)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  org_id uuid;
  entity_id uuid;
  target_site_id uuid;
  person_id uuid;
  target_scope public.client_engagement_scopes;
  engagement public.client_engagements;
  workspace_kind text;
  role_name text;
  name_value text;
  email_value text;
  starts timestamptz;
  ends timestamptz;
  next_status text;
  changed_id uuid;
  documents_enabled boolean;
begin
  perform 1 from public.platform_memberships
  where user_id = actor and revoked_at is null for share;
  if not found then raise sqlstate 'PT403' using message = 'Platform administration is unavailable'; end if;

  if jsonb_typeof(input) is distinct from 'object' or octet_length(input::text) > 16000 then
    raise sqlstate 'PT400' using message = 'Invalid administration request';
  end if;

  if operation in ('invite', 'grant_membership') then
    email_value := lower(btrim(input ->> 'email'));
    if email_value is null or length(email_value) > 254 or email_value !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
      raise sqlstate 'PT400' using message = 'Enter a valid email address';
    end if;
    select account.id into person_id from auth.users as account
    where lower(account.email) = email_value and account.deleted_at is null
    order by account.id limit 1;
    if operation = 'invite' then
      if found then return jsonb_build_object('send_invite', false); end if;
      insert into cms_audit.audit_logs (actor_user_id, actor_database_role, table_name, operation, after_state)
      values (actor, 'authenticated', 'auth_invitation_requests', 'INSERT', jsonb_build_object('email', email_value));
      return jsonb_build_object('send_invite', true, 'email', email_value);
    end if;
    if not found then raise sqlstate 'PT404' using message = 'Invite this user before granting access'; end if;
    if exists (select 1 from auth.users as account where lower(account.email) = email_value
      and account.deleted_at is null and account.id <> person_id) then
      raise sqlstate 'PT409' using message = 'This email matches multiple Auth accounts';
    end if;
  end if;

  org_id := nullif(input ->> 'organisation_id','')::uuid;
  entity_id := nullif(input ->> 'entity_id','')::uuid;
  target_site_id := nullif(input ->> 'site_id','')::uuid;
  role_name := input ->> 'role';

  case operation
    when 'create_workspace', 'create_entity', 'create_site' then
      name_value := nullif(btrim(input ->> 'name'), '');
      if name_value is null or length(name_value) > 160 then
        raise sqlstate 'PT400' using message = 'Enter a name of up to 160 characters';
      end if;
      if operation = 'create_workspace' then
        insert into public.organisations (name, kind) values (name_value, input ->> 'kind') returning id into changed_id;
      elsif operation = 'create_entity' then
        insert into public.legal_entities (organisation_id, name) values (org_id, name_value) returning id into changed_id;
      else
        insert into public.sites (organisation_id, legal_entity_id, name)
          values (org_id, entity_id, name_value) returning id into changed_id;
      end if;
    when 'grant_membership' then
      select kind into workspace_kind from public.organisations where id = org_id;
      if not found then raise sqlstate 'PT404' using message = 'Workspace not found'; end if;
      insert into public.memberships as member (organisation_id, organisation_kind, user_id, role)
      values (org_id, workspace_kind, person_id, role_name)
      on conflict (organisation_id, user_id, role) do update
        set revoked_at = null, granted_at = clock_timestamp() where member.revoked_at is not null;
    when 'revoke_membership' then
      person_id := (input ->> 'user_id')::uuid;
      update public.memberships set revoked_at = clock_timestamp()
      where organisation_id = org_id and user_id = person_id and role = role_name and revoked_at is null;
      if role_name = 'client_accountant' then
        update public.client_accountant_assignments set revoked_at = clock_timestamp()
        where organisation_id = org_id and user_id = person_id and revoked_at is null;
      elsif role_name = 'firm_partner_owner' then
        update public.client_engagement_assignments set revoked_at = clock_timestamp()
        where firm_organisation_id = org_id and user_id = person_id and revoked_at is null;
      end if;
    when 'assign_accountant' then
      person_id := (input ->> 'user_id')::uuid;
      perform 1 from public.memberships where organisation_id = org_id and user_id = person_id
        and role = 'client_accountant' and revoked_at is null for update;
      if not found then raise sqlstate 'PT409' using message = 'The accountant needs an active membership'; end if;
      insert into public.client_accountant_assignments as assignment (organisation_id, user_id, legal_entity_id, site_id)
      values (org_id, person_id, entity_id, target_site_id)
      on conflict (organisation_id, user_id, legal_entity_id, site_id) do update
        set revoked_at = null, granted_at = clock_timestamp() where assignment.revoked_at is not null;
    when 'revoke_accountant' then
      update public.client_accountant_assignments set revoked_at = clock_timestamp()
      where id = (input ->> 'assignment_id')::uuid and revoked_at is null;
    when 'create_engagement' then
      starts := (input ->> 'starts_at')::timestamptz;
      ends := nullif(input ->> 'ends_at', '')::timestamptz;
      name_value := nullif(btrim(input ->> 'service_scope'), '');
      if starts is null or not isfinite(starts) or (ends is not null and not isfinite(ends))
        or name_value is null or length(name_value) > 500 then
        raise sqlstate 'PT400' using message = 'Enter valid engagement dates and a service scope';
      end if;
      insert into public.client_engagements (client_organisation_id, firm_organisation_id, service_scope, starts_at, ends_at)
      values ((input ->> 'client_id')::uuid, (input ->> 'firm_id')::uuid, name_value, starts, ends) returning id into changed_id;
    when 'change_engagement', 'save_engagement_scope' then
      select item.* into engagement from public.client_engagements as item where item.id = (input ->> 'engagement_id')::uuid for update;
      if not found then raise sqlstate 'PT404' using message = 'Engagement not found'; end if;
      if engagement.status = 'ended' then raise sqlstate 'PT409' using message = 'Ended engagements are read-only'; end if;
      if operation = 'change_engagement' then
        next_status := input ->> 'status';
        if next_status is not distinct from engagement.status then return '{}'::jsonb; end if;
        if not coalesce(
          (engagement.status in ('draft','suspended') and next_status = 'approved')
          or (engagement.status = 'approved' and next_status = 'suspended')
          or next_status = 'ended', false
        ) then raise sqlstate 'PT409' using message = 'This engagement status change is unavailable'; end if;
        if next_status = 'approved' and (
          (engagement.ends_at is not null and engagement.ends_at <= clock_timestamp()) or not exists (
          select 1 from public.client_engagement_scopes where engagement_id = engagement.id
        )) then raise sqlstate 'PT409' using message = 'Approval requires a scope and an engagement that has not expired'; end if;
        update public.client_engagements set status = next_status,
          approved_at = case when next_status = 'approved' then clock_timestamp() else engagement.approved_at end
        where id = engagement.id;
      else
        documents_enabled := coalesce((input ->> 'allows_document_review')::boolean, false);
        insert into public.client_engagement_scopes as scope (
          engagement_id, client_organisation_id, firm_organisation_id, legal_entity_id, site_id, allows_document_review
        ) values (engagement.id, engagement.client_organisation_id, engagement.firm_organisation_id, entity_id, target_site_id, documents_enabled)
        on conflict (engagement_id, legal_entity_id, site_id) do update
          set allows_document_review = excluded.allows_document_review
          where scope.allows_document_review is distinct from excluded.allows_document_review;
      end if;
    when 'set_file_permissions' then
      person_id := (input ->> 'user_id')::uuid;
      if jsonb_typeof(input -> 'can_request_files') is distinct from 'boolean'
        or jsonb_typeof(input -> 'can_review_files') is distinct from 'boolean'
        or jsonb_typeof(input -> 'can_approve_files') is distinct from 'boolean' then
        raise sqlstate 'PT400' using message = 'Choose each file permission';
      end if;
      update public.client_engagement_assignments as assignment
      set can_request_files = (input ->> 'can_request_files')::boolean,
          can_review_files = (input ->> 'can_review_files')::boolean,
          can_approve_files = (input ->> 'can_approve_files')::boolean
      from public.client_engagement_scopes as scope
      where assignment.scope_id = (input ->> 'scope_id')::uuid and scope.id = assignment.scope_id
        and scope.allows_document_review and assignment.user_id = person_id and assignment.revoked_at is null;
      if not found then raise sqlstate 'PT404' using message = 'Active document assignment not found'; end if;
    when 'assign_partner', 'revoke_partner' then
      person_id := (input ->> 'user_id')::uuid;
      select scope.* into target_scope from public.client_engagement_scopes as scope where scope.id = (input ->> 'scope_id')::uuid;
      if not found then raise sqlstate 'PT404' using message = 'Engagement scope not found'; end if;
      if operation = 'revoke_partner' then
        update public.client_engagement_assignments set revoked_at = clock_timestamp()
        where scope_id = target_scope.id and user_id = person_id and revoked_at is null;
      else
        perform 1 from public.client_engagements where id = target_scope.engagement_id and status <> 'ended' for share;
        if not found then raise sqlstate 'PT409' using message = 'Ended engagements are read-only'; end if;
        perform 1 from public.memberships where organisation_id = target_scope.firm_organisation_id and user_id = person_id
          and role = 'firm_partner_owner' and revoked_at is null for update;
        if not found then raise sqlstate 'PT409' using message = 'The partner needs an active membership in this firm'; end if;
        insert into public.client_engagement_assignments as assignment (
          scope_id, engagement_id, client_organisation_id, firm_organisation_id, user_id
        ) values (target_scope.id, target_scope.engagement_id, target_scope.client_organisation_id, target_scope.firm_organisation_id, person_id)
        on conflict (scope_id,user_id) do update
          set revoked_at = null, granted_at = clock_timestamp() where assignment.revoked_at is not null;
      end if;
    else
      raise sqlstate 'PT400' using message = 'Invalid administration operation';
  end case;
  return jsonb_build_object('id', changed_id);
exception
  when check_violation or foreign_key_violation or not_null_violation
    or invalid_text_representation or invalid_datetime_format or datetime_field_overflow then
    raise sqlstate 'PT400' using message = 'Check the workspace, role, scope and dates';
end;
$$;

create or replace function public.complete_document_request(actor_id uuid, workspace_id uuid, engagement_id uuid, request_id uuid)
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
    and (compliance_work.has_file_permission(scope.id, actor_id, 'request') or (
      compliance_work.has_file_permission(scope.id, actor_id, 'approve') and exists (
        select 1 from compliance_work.objective_workspace_items as item
        join compliance_work.objective_workspaces as objective on objective.id = item.objective_id
        where item.request_id = request.id and objective.completed_at is not null
      )))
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

create or replace function public.change_document_request_repeat(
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
    and compliance_work.has_file_permission(scope.id, actor_id, 'request')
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

create or replace function public.review_firm_document(
  actor_id uuid, workspace_id uuid, engagement_id uuid, version_id uuid, decision text, reason text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  target compliance_work.document_versions;
  reviewed compliance_work.firm_document_reviews;
begin
  reason := nullif(btrim(reason), '');
  if decision is null or decision not in ('approved', 'rejected') or char_length(reason) > 1000
    or (decision = 'rejected' and reason is null) then
    raise sqlstate 'PT400' using message = 'Invalid review decision or reason';
  end if;

  select version.* into target
  from compliance_work.firm_document_entities(actor_id, workspace_id, engagement_id) as scope
  join compliance_work.documents as document
    on document.organisation_id = scope.client_id and document.legal_entity_id = scope.entity_id
  join compliance_work.document_versions as version on version.document_id = document.id
  where version.id = version_id and version.uploaded_at is not null and version.uploaded_by <> actor_id
    and compliance_work.can_decide_document(actor_id, workspace_id, engagement_id, document.organisation_id,
      document.legal_entity_id, case decision when 'approved' then 'approve' else 'review' end)
  for update of version;
  if not found then
    raise sqlstate 'PT404' using message = 'Document version is unavailable for review';
  end if;
  if target.scan_status <> 'clean' or not compliance_work.scanned_object_matches(target) then
    raise sqlstate 'PT409' using message = 'Review requires a clean document version';
  end if;

  select review.* into reviewed from compliance_work.firm_document_reviews as review
  where review.engagement_id = review_firm_document.engagement_id and review.version_id = target.id;
  if found then
    if (reviewed.reviewer_id, reviewed.decision, reviewed.reason) is not distinct from (actor_id, decision, reason) then
      return true;
    end if;
    raise sqlstate 'PT409' using message = 'Document version already reviewed for this engagement';
  end if;

  insert into compliance_work.firm_document_reviews (engagement_id, version_id, reviewer_id, decision, reason)
    values (review_firm_document.engagement_id, target.id, actor_id, decision, reason) returning * into reviewed;
  insert into cms_audit.audit_logs (actor_user_id, actor_database_role, organisation_id, table_name, operation, after_state)
    values (actor_id, 'service_role', target.organisation_id, 'compliance_work.firm_document_reviews', 'INSERT', to_jsonb(reviewed));
  return true;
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
      from compliance_work.workspace_document_types as t where t.firm_id is null or t.firm_id = workspace_id), '[]'),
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

alter table compliance_work.documents
  add column document_type_id uuid references compliance_work.workspace_document_types(id),
  add column expires_on date check (expires_on is null or isfinite(expires_on));
alter table compliance_work.document_requests
  add column document_type_id uuid references compliance_work.workspace_document_types(id);

insert into compliance_work.workspace_document_types (name, metadata) values
  ('General Correspondence', 'none'), ('Bank Statements', 'period'), ('Expense Receipts', 'none'),
  ('VAT', 'period'), ('Payroll', 'period'), ('Sales Invoices', 'period'),
  ('Purchase Invoices', 'period'), ('Management Accounts', 'period');

-- The checklist owns the original classification of requests it created.
update compliance_work.document_requests as request
set document_type_id = item.type_id
from compliance_work.objective_workspace_items as item where item.request_id = request.id;

-- A client can use a firm's catalog for entities covered by an active engagement.
create function compliance_work.can_use_client_document_type(
  target_type uuid, client_id uuid, entity_id uuid
)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from compliance_work.workspace_document_types as kind where kind.id = target_type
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

create function public.list_portal_document_types(workspace_id uuid)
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
    where (workspace_kind = 'firm' and (kind.firm_id is null or kind.firm_id = workspace_id))
      or (workspace_kind = 'client' and eligible.entities is not null)
  ), '[]');
end;
$$;

create function compliance_work.validated_document_expiry(metadata text, expiry date)
returns date language plpgsql immutable set search_path = '' as $$
begin
  if metadata = 'expiry' then
    if expiry is null or not isfinite(expiry) then
      raise sqlstate 'PT400' using message = 'Enter an expiry date for this document type';
    end if;
    return expiry;
  end if;
  if expiry is not null then
    raise sqlstate 'PT400' using message = 'This document type does not use an expiry date';
  end if;
  return null;
end;
$$;

revoke all on function compliance_work.can_use_client_document_type(uuid,uuid,uuid),
  compliance_work.validated_document_expiry(text,date), public.list_portal_document_types(uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.list_portal_document_types(uuid) to authenticated;

create or replace function public.prepare_typed_document_upload(
  actor_id uuid, workspace_id uuid, entity_id uuid, request_id uuid,
  reporting_start date, reporting_end date, filename text, mime_type text, file_size bigint,
  category text, description text, linked_request_id uuid, selected_type uuid, expiry date
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  grant_data jsonb;
  target_document uuid;
  document_row compliance_work.documents;
  existing_request uuid;
  request_type uuid;
  kind compliance_work.workspace_document_types;
begin
  category := nullif(btrim(category, E' \t\r\n'), '');
  description := nullif(btrim(description, E' \t\r\n'), '');
  if char_length(category) > 80 or char_length(description) > 2000 then
    raise sqlstate 'PT400' using message = 'Document details exceed the allowed length';
  end if;

  grant_data := public.prepare_client_document_upload(
    actor_id, workspace_id, entity_id, request_id, reporting_start, reporting_end, filename, mime_type, file_size
  );
  target_document := (grant_data ->> 'document_id')::uuid;
  select * into document_row from compliance_work.documents where id = target_document for update;
  select link.request_id into existing_request
  from compliance_work.document_request_files as link where link.document_id = target_document;

  if compliance_work.latest_uploaded_document_version(target_document) is not null then
    if existing_request is distinct from linked_request_id then
      raise sqlstate 'PT409' using message = 'This upload already belongs to a different request';
    end if;
    return grant_data;
  end if;

  if existing_request is not null and existing_request is distinct from linked_request_id then
    raise sqlstate 'PT409' using message = 'This upload already belongs to a different request';
  end if;
  if linked_request_id is not null and existing_request is null then
    perform 1 from compliance_work.document_requests as request
    join public.client_engagement_scopes as scope on scope.id = request.scope_id
    where request.id = linked_request_id and request.completed_at is null
      and scope.client_organisation_id = workspace_id and scope.legal_entity_id = entity_id
    for share of request;
    if not found then raise sqlstate 'PT404' using message = 'The open request is unavailable for this entity'; end if;
    insert into compliance_work.document_request_files (document_id, request_id)
    values (target_document, linked_request_id);
  end if;
  select request.document_type_id into request_type
  from compliance_work.document_requests as request where request.id = linked_request_id;
  if request_type is not null then
    if selected_type is not null and selected_type <> request_type then
      raise sqlstate 'PT409' using message = 'The request specifies a different document type';
    end if;
    selected_type := request_type;
  end if;
  if selected_type is not null then
    if request_type is null and not compliance_work.can_use_client_document_type(selected_type, workspace_id, entity_id) then
      raise sqlstate 'PT404' using message = 'Document type is unavailable for this entity';
    end if;
    select * into strict kind from compliance_work.workspace_document_types where id = selected_type;
    category := kind.name;
  end if;
  expiry := compliance_work.validated_document_expiry(kind.metadata, expiry);
  if (document_row.category, document_row.description, document_row.document_type_id, document_row.expires_on)
    is distinct from (category, description, selected_type, expiry) then
    update compliance_work.documents set category = prepare_typed_document_upload.category,
      description = prepare_typed_document_upload.description,
      document_type_id = selected_type, expires_on = expiry where id = target_document;
  end if;
  return grant_data;
end;
$$;

create or replace function public.prepare_portal_document_upload(
  actor_id uuid, workspace_id uuid, entity_id uuid, request_id uuid,
  reporting_start date, reporting_end date, filename text, mime_type text, file_size bigint,
  category text, description text, linked_request_id uuid
)
returns jsonb language sql security definer set search_path = '' as $$
  select public.prepare_typed_document_upload(actor_id, workspace_id, entity_id, request_id,
    reporting_start, reporting_end, filename, mime_type, file_size, category, description, linked_request_id, null, null);
$$;

create or replace function public.edit_typed_document(
  actor_id uuid, workspace_id uuid, target_document uuid, category text, description text,
  reporting_start date, reporting_end date, selected_type uuid, expiry date, change_type boolean
)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  current_document compliance_work.documents;
  kind compliance_work.workspace_document_types;
  request_type uuid;
begin
  if not compliance_work.portal_document_editable(actor_id, workspace_id, target_document) then
    raise sqlstate 'PT404' using message = 'Document is unavailable for editing';
  end if;
  category := nullif(btrim(category, E' \t\r\n'), '');
  description := nullif(btrim(description, E' \t\r\n'), '');
  if char_length(category) > 80 or char_length(description) > 2000
    or reporting_start is null or reporting_end is null
    or not isfinite(reporting_start) or not isfinite(reporting_end) or reporting_start > reporting_end then
    raise sqlstate 'PT400' using message = 'Enter valid document details and reporting dates';
  end if;
  select * into strict current_document from compliance_work.documents where id = target_document for update;
  select request.document_type_id into request_type
  from compliance_work.document_request_files as link
  join compliance_work.document_requests as request on request.id = link.request_id
  where link.document_id = target_document;
  if not coalesce(change_type, false) then
    selected_type := current_document.document_type_id;
    expiry := current_document.expires_on;
  elsif request_type is not null and selected_type is distinct from request_type then
    raise sqlstate 'PT409' using message = 'The request specifies the document type';
  elsif selected_type is not null and selected_type is distinct from current_document.document_type_id
    and not compliance_work.can_use_client_document_type(selected_type, workspace_id, current_document.legal_entity_id) then
    raise sqlstate 'PT404' using message = 'Document type is unavailable for this entity';
  end if;
  if selected_type is not null then
    select * into strict kind from compliance_work.workspace_document_types where id = selected_type;
    category := kind.name;
  end if;
  expiry := compliance_work.validated_document_expiry(kind.metadata, expiry);
  update compliance_work.documents as document
  set category = edit_typed_document.category, description = edit_typed_document.description,
    period_start = reporting_start, period_end = reporting_end, document_type_id = selected_type, expires_on = expiry
  where document.id = target_document
    and (document.category, document.description, document.period_start, document.period_end, document.document_type_id, document.expires_on)
      is distinct from (edit_typed_document.category, edit_typed_document.description, reporting_start, reporting_end, selected_type, expiry);
  if found then
    insert into cms_audit.audit_logs (actor_user_id, actor_database_role, organisation_id, table_name, operation, after_state)
    values (actor_id, 'service_role', workspace_id, 'compliance_work.documents', 'UPDATE',
      jsonb_build_object('id', target_document, 'action', 'metadata_updated'));
  end if;
  return true;
end;
$$;

create or replace function public.edit_portal_document(
  actor_id uuid, workspace_id uuid, target_document uuid, category text, description text,
  reporting_start date, reporting_end date
)
returns boolean language sql security definer set search_path = '' as $$
  select public.edit_typed_document(actor_id, workspace_id, target_document, category, description,
    reporting_start, reporting_end, null, null, false);
$$;

create or replace function public.create_typed_document_request(
  actor_id uuid, workspace_id uuid, engagement_id uuid, entity_id uuid, request_id uuid, instructions text, deadline date,
  title text, category text, priority text, repeat_monthly boolean, selected_type uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  target public.client_engagement_scopes;
  kind compliance_work.workspace_document_types;
  requested_priority text := coalesce(priority, 'medium');
  requested_repeat boolean := coalesce(repeat_monthly, false);
begin
  select scope.* into target
  from compliance_work.document_request_scopes(actor_id, workspace_id, engagement_id) as scope
  where create_typed_document_request.engagement_id is not null and scope.legal_entity_id = entity_id
    and compliance_work.has_file_permission(scope.id, actor_id, 'request');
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

  if selected_type is not null then
    select * into kind from compliance_work.workspace_document_types as entry
    where entry.id = selected_type and (entry.firm_id is null or entry.firm_id = target.firm_organisation_id);
    if not found then raise sqlstate 'PT404' using message = 'Document type is unavailable for this firm'; end if;
    category := kind.name;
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
    (id, scope_id, requested_by, instructions, due_on, title, category, priority, repeat_monthly, document_type_id)
  values (request_id, target.id, actor_id, instructions, deadline, title, category, requested_priority, requested_repeat, selected_type)
  on conflict (id) do nothing;
  if found then
    insert into cms_audit.audit_logs (actor_user_id, actor_database_role, organisation_id, table_name, operation, after_state)
      values (actor_id, 'service_role', target.client_organisation_id, 'compliance_work.document_requests', 'INSERT',
        jsonb_build_object('id', request_id, 'scope_id', target.id, 'due_on', deadline,
          'priority', requested_priority, 'repeat_monthly', requested_repeat));
  elsif not exists (
    select 1 from compliance_work.document_requests as request
    where request.id = request_id and request.scope_id = target.id and request.requested_by = actor_id
      and request.instructions = create_typed_document_request.instructions
      and request.due_on is not distinct from deadline
      and request.title is not distinct from create_typed_document_request.title
      and request.category is not distinct from create_typed_document_request.category
      and request.priority = requested_priority
      and request.repeat_monthly = requested_repeat
      and request.document_type_id is not distinct from selected_type
  ) then
    raise sqlstate 'PT409' using message = 'Request identifier already used';
  end if;
  return true;
end;
$$;

create or replace function public.create_document_request_with_details(
  actor_id uuid, workspace_id uuid, engagement_id uuid, entity_id uuid, request_id uuid, instructions text, deadline date,
  title text, category text, priority text, repeat_monthly boolean
)
returns boolean language sql security definer set search_path = '' as $$
  select public.create_typed_document_request(actor_id, workspace_id, engagement_id, entity_id, request_id, instructions,
    deadline, title, category, priority, repeat_monthly, null);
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
      template.scope_id, template.requested_by, template.instructions, template.title, template.category, template.priority, template.document_type_id,
      scope.client_organisation_id, least(
        month.occurrence_month + (extract(day from template.due_on)::integer - 1),
        (month.occurrence_month + interval '1 month')::date - 1
      ) as due_on
    from compliance_work.document_requests as template
    join public.client_engagement_scopes as scope on scope.id = template.scope_id
    cross join (values (first_month), ((first_month + interval '1 month')::date)) as month(occurrence_month)
    where template.repeat_monthly and template.series_request_id is null and scope.allows_document_review
      and month.occurrence_month > date_trunc('month', template.due_on)::date
      and compliance_work.has_file_permission(scope.id, template.requested_by, 'request')
    for share of template
  ), inserted as (
    insert into compliance_work.document_requests
      (id, scope_id, requested_by, instructions, due_on, title, category, priority, series_request_id, occurrence_month, document_type_id)
    select gen_random_uuid(), scope_id, requested_by, instructions, due_on, title, category, priority, series_request_id, occurrence_month, document_type_id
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

create or replace function public.list_client_documents(
  actor_id uuid, workspace_id uuid, search text, period_start date, period_end date, page_offset integer
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if length(search) > 255 or (period_start is not null and not isfinite(period_start))
    or (period_end is not null and not isfinite(period_end)) or period_start > period_end
    or page_offset is null or page_offset < 0 then
    raise sqlstate 'PT400' using message = 'Invalid document filters';
  end if;

  return (
    select coalesce(jsonb_agg(to_jsonb(item) order by item.uploaded_at desc, item.version_id desc), '[]'::jsonb)
    from (
      select document.id as document_id, version.id as version_id, version.version_number,
        (version.id = compliance_work.latest_uploaded_document_version(document.id)) as is_current,
        entity.id as entity_id, entity.name as entity_name, document.period_start, document.period_end,
        coalesce(kind.name, document.category) as category, document.description, version.size_bytes,
        coalesce(document.document_type_id, request_type.id) as document_type_id, kind.metadata as type_metadata, document.expires_on,
        request_type.id is not null as type_locked,
        version.original_filename as filename, version.uploaded_at,
        case when version.scan_status = 'clean' and not compliance_work.scanned_object_matches(version)
          then 'unavailable' else version.scan_status end as scan_status,
        review.decision, review.reason, review.reviewed_at,
        (version.scan_status = 'clean' and review.version_id is null
          and compliance_work.scanned_object_matches(version)
          and compliance_work.can_review_client_document(actor_id, workspace_id, version.uploaded_by)) as can_review
      from compliance_work.document_versions as version
      join compliance_work.documents as document on document.id = version.document_id
      left join lateral (
        select linked.document_type_id as id from compliance_work.document_request_files as file
        join compliance_work.document_requests as linked on linked.id = file.request_id
        where file.document_id = document.id
      ) as request_type on true
      left join compliance_work.workspace_document_types as kind on kind.id = coalesce(document.document_type_id, request_type.id)
      join public.legal_entities as entity on entity.id = document.legal_entity_id
      left join compliance_work.document_reviews as review on review.version_id = version.id
      where version.organisation_id = workspace_id and version.uploaded_at is not null
        and compliance_work.can_upload_client_document(actor_id, workspace_id, document.legal_entity_id)
        and (search is null or search = '' or document.id::text = lower(search)
          or strpos(lower(version.original_filename), lower(search)) > 0
          or strpos(lower(coalesce(kind.name, document.category)), lower(search)) > 0)
        and (list_client_documents.period_start is null or document.period_end >= list_client_documents.period_start)
        and (list_client_documents.period_end is null or document.period_start <= list_client_documents.period_end)
      order by version.uploaded_at desc, version.id desc
      limit 31 offset page_offset
    ) as item
  );
end;
$$;

create or replace function public.list_firm_documents(
  actor_id uuid, workspace_id uuid, engagement_id uuid,
  search text, period_start date, period_end date, page_offset integer
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if length(search) > 255 or (period_start is not null and not isfinite(period_start))
    or (period_end is not null and not isfinite(period_end)) or period_start > period_end
    or page_offset is null or page_offset < 0 then
    raise sqlstate 'PT400' using message = 'Invalid document filters';
  end if;

  if not exists (select 1 from compliance_work.firm_document_entities(actor_id, workspace_id, engagement_id)) then
    raise sqlstate 'PT404' using message = 'Document access is unavailable for this engagement';
  end if;

  return (
    select coalesce(jsonb_agg(to_jsonb(item) order by item.uploaded_at desc, item.version_id desc), '[]'::jsonb)
    from (
      select document.id as document_id, version.id as version_id, version.version_number,
        (version.id = compliance_work.latest_uploaded_document_version(document.id)) as is_current,
        entity.id as entity_id, entity.name as entity_name, document.period_start, document.period_end,
        coalesce(kind.name, document.category) as category, document.description, version.size_bytes,
        coalesce(document.document_type_id, request_type.id) as document_type_id, kind.metadata as type_metadata, document.expires_on,
        request_type.id is not null as type_locked,
        version.original_filename as filename, version.uploaded_at,
        case when version.scan_status = 'clean' and not compliance_work.scanned_object_matches(version)
          then 'unavailable' else version.scan_status end as scan_status,
        review.decision, review.reason, review.reviewed_at,
        (version.scan_status = 'clean' and review.version_id is null and version.uploaded_by <> actor_id
          and compliance_work.scanned_object_matches(version) and compliance_work.can_decide_document(
            actor_id, workspace_id, list_firm_documents.engagement_id, document.organisation_id, document.legal_entity_id, 'review')) as can_review,
        (version.scan_status = 'clean' and review.version_id is null and version.uploaded_by <> actor_id
          and compliance_work.scanned_object_matches(version) and compliance_work.can_decide_document(
            actor_id, workspace_id, list_firm_documents.engagement_id, document.organisation_id, document.legal_entity_id, 'approve')) as can_approve
      from compliance_work.firm_document_entities(actor_id, workspace_id, engagement_id) as scope
      join compliance_work.documents as document
        on document.organisation_id = scope.client_id and document.legal_entity_id = scope.entity_id
      join public.legal_entities as entity on entity.id = document.legal_entity_id
      join compliance_work.document_versions as version on version.document_id = document.id
      left join lateral (
        select linked.document_type_id as id from compliance_work.document_request_files as file
        join compliance_work.document_requests as linked on linked.id = file.request_id
        where file.document_id = document.id
      ) as request_type on true
      left join compliance_work.workspace_document_types as kind on kind.id = coalesce(document.document_type_id, request_type.id)
      left join compliance_work.firm_document_reviews as review
        on review.version_id = version.id and review.engagement_id = list_firm_documents.engagement_id
      where version.uploaded_at is not null
        and (search is null or search = '' or document.id::text = lower(search)
          or strpos(lower(version.original_filename), lower(search)) > 0
          or strpos(lower(coalesce(kind.name, document.category)), lower(search)) > 0)
        and (list_firm_documents.period_start is null or document.period_end >= list_firm_documents.period_start)
        and (list_firm_documents.period_end is null or document.period_start <= list_firm_documents.period_end)
      order by version.uploaded_at desc, version.id desc
      limit 31 offset page_offset
    ) as item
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
        'category', request.category, 'document_type_id', request.document_type_id,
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

create or replace function public.change_objective_workspaces(workspace_id uuid, operation text, input jsonb)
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
      and compliance_work.can_use_objective_scope(s.id, workspace_id, actor)
      and (compliance_work.has_file_permission(s.id, actor, 'request') or compliance_work.has_file_permission(s.id, actor, 'review'));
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

  if (operation in ('request') and not compliance_work.has_file_permission(scope.id, actor, 'request'))
    or (operation in ('link', 'unlink') and not compliance_work.has_file_permission(scope.id, actor, 'review'))
    or (operation = 'complete' and not compliance_work.has_file_permission(scope.id, actor, 'approve'))
    or (operation in ('add_item', 'remove_item') and not (
      compliance_work.has_file_permission(scope.id, actor, 'request') or compliance_work.has_file_permission(scope.id, actor, 'review')
    )) then
    raise sqlstate 'PT403' using message = 'This assignment does not allow the workspace action';
  end if;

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
    update compliance_work.objective_workspaces set completed_at = clock_timestamp(), completed_by = actor where id = target_id;
    perform public.complete_document_request(actor, workspace_id, scope.engagement_id, i.request_id)
      from compliance_work.objective_workspace_items as i where i.objective_id = target_id and i.request_id is not null;
  else
    select i.* into item from compliance_work.objective_workspace_items as i
      where i.id = (input ->> 'item_id')::uuid and i.objective_id = target_id;
    if not found then raise sqlstate 'PT404' using message = 'Checklist item unavailable'; end if;
    select t.* into strict doc_type from compliance_work.workspace_document_types as t where t.id = item.type_id;
    if operation = 'request' then
      if item.request_id is not null then return jsonb_build_object('id', item.request_id); end if;
      new_request_id := gen_random_uuid();
      perform public.create_typed_document_request(actor, workspace_id, scope.engagement_id, scope.legal_entity_id, new_request_id,
        input ->> 'instructions', objective.due_on, doc_type.name, doc_type.name, 'medium', false, doc_type.id);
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
        expiry := case when doc_type.metadata = 'expiry' then coalesce(nullif(input ->> 'expires_on', '')::date, doc.expires_on) end;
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

revoke all on function public.prepare_typed_document_upload(uuid,uuid,uuid,uuid,date,date,text,text,bigint,text,text,uuid,uuid,date),
  public.edit_typed_document(uuid,uuid,uuid,text,text,date,date,uuid,date,boolean),
  public.create_typed_document_request(uuid,uuid,uuid,uuid,uuid,text,date,text,text,text,boolean,uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.prepare_typed_document_upload(uuid,uuid,uuid,uuid,date,date,text,text,bigint,text,text,uuid,uuid,date),
  public.edit_typed_document(uuid,uuid,uuid,text,text,date,date,uuid,date,boolean),
  public.create_typed_document_request(uuid,uuid,uuid,uuid,uuid,text,date,text,text,text,boolean,uuid) to service_role;
