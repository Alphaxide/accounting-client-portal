create schema platform_access;
revoke all on schema platform_access from public, anon, authenticated, service_role;

create function platform_access.is_admin()
returns boolean language sql stable set search_path = ''
as $$
  select exists (
    select 1 from public.platform_memberships where user_id = (select auth.uid()) and revoked_at is null
  );
$$;

create function public.can_access_admin()
returns boolean language sql stable security definer set search_path = ''
as $$ select platform_access.is_admin(); $$;

create function public.read_access_admin()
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
      select jsonb_agg(to_jsonb(member) || jsonb_build_object('email', account.email) order by account.email, member.role, member.organisation_id)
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

create function public.change_access_admin(operation text, input jsonb)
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

revoke all on function platform_access.is_admin(), public.can_access_admin(), public.read_access_admin(), public.change_access_admin(text,jsonb)
from public, anon, authenticated, service_role;
grant execute on function public.can_access_admin(), public.read_access_admin(), public.change_access_admin(text,jsonb) to authenticated;
