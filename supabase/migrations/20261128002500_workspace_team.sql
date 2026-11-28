create function platform_access.require_workspace_team_admin(workspace_id uuid)
returns text language plpgsql stable security definer set search_path = '' as $$
declare
  kind text;
begin
  select member.organisation_kind into kind
  from public.memberships as member
  where member.organisation_id = workspace_id and member.user_id = auth.uid() and member.revoked_at is null
    and member.role in ('client_admin_it', 'firm_admin_it');
  if not found then raise sqlstate 'PT404' using message = 'Team management is unavailable'; end if;
  return kind;
end;
$$;

create function public.read_workspace_team(workspace_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform platform_access.require_workspace_team_admin(workspace_id);
  return jsonb_build_object('memberships', coalesce((
    select jsonb_agg(jsonb_build_object('user_id', member.user_id, 'email', account.email, 'role', member.role,
      'organisation_id', member.organisation_id, 'revoked_at', member.revoked_at)
      order by account.email, member.role)
    from public.memberships as member join auth.users as account on account.id = member.user_id
    where member.organisation_id = workspace_id
  ), '[]'::jsonb));
end;
$$;

create function public.change_workspace_team(workspace_id uuid, operation text, input jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  kind text;
  target_user uuid;
  address text;
  role_name text := input ->> 'role';
begin
  -- Hold the caller's role for the duration of the mutation.
  select member.organisation_kind into kind
  from public.memberships as member
  where member.organisation_id = workspace_id and member.user_id = actor and member.revoked_at is null
    and member.role in ('client_admin_it', 'firm_admin_it')
  for share;
  if not found then raise sqlstate 'PT404' using message = 'Team management is unavailable'; end if;
  if jsonb_typeof(input) is distinct from 'object' or octet_length(input::text) > 4000 then
    raise sqlstate 'PT400' using message = 'Invalid team management data';
  end if;

  if operation in ('invite', 'grant_membership') then
    address := lower(btrim(input ->> 'email'));
    if address is null or length(address) > 254 or address !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
      raise sqlstate 'PT400' using message = 'Enter a valid email address';
    end if;
    select account.id into target_user from auth.users as account
    where lower(account.email) = address and account.deleted_at is null limit 1;
    if operation = 'invite' then
      if target_user is not null then return jsonb_build_object('send_invite', false); end if;
      insert into cms_audit.audit_logs (actor_user_id, actor_database_role, organisation_id, table_name, operation, after_state)
      values (actor, 'authenticated', workspace_id, 'auth_invitation_requests', 'INSERT', jsonb_build_object('email', address));
      return jsonb_build_object('send_invite', true, 'email', address);
    end if;
    if target_user is null then raise sqlstate 'PT404' using message = 'An account is required before granting a role'; end if;
    if exists (select from auth.users as account where lower(account.email) = address
      and account.deleted_at is null and account.id <> target_user) then
      raise sqlstate 'PT409' using message = 'Multiple accounts match the address';
    end if;
  elsif operation = 'revoke_membership' then
    target_user := (input ->> 'user_id')::uuid;
  else
    raise sqlstate 'PT400' using message = 'Invalid team management action';
  end if;

  if target_user = actor or target_user is null or role_name is null
    or (kind = 'client' and role_name not in ('client_owner','client_admin_it','client_accountant'))
    or (kind = 'firm' and role_name not in ('firm_partner_owner','firm_admin_it')) then
    raise sqlstate 'PT403' using message = 'This role change is unavailable';
  end if;

  if operation = 'grant_membership' then
    insert into public.memberships as member (organisation_id, organisation_kind, user_id, role)
    values (workspace_id, kind, target_user, role_name)
    on conflict (organisation_id, user_id, role) do update set revoked_at = null, granted_at = clock_timestamp()
    where member.revoked_at is not null;
  else
    update public.memberships as member set revoked_at = clock_timestamp()
    where member.organisation_id = workspace_id and member.user_id = target_user and member.role = role_name
      and member.revoked_at is null;
    if found and role_name = 'client_accountant' then
      update public.client_accountant_assignments as assignment set revoked_at = clock_timestamp()
      where assignment.organisation_id = workspace_id and assignment.user_id = target_user and assignment.revoked_at is null;
    elsif found and role_name = 'firm_partner_owner' then
      update public.client_engagement_assignments as assignment set revoked_at = clock_timestamp()
      where assignment.firm_organisation_id = workspace_id and assignment.user_id = target_user and assignment.revoked_at is null;
    end if;
  end if;
  return '{}'::jsonb;
end;
$$;

revoke all on function platform_access.require_workspace_team_admin(uuid),
  public.read_workspace_team(uuid), public.change_workspace_team(uuid,text,jsonb) from public, anon, authenticated, service_role;
grant execute on function public.read_workspace_team(uuid), public.change_workspace_team(uuid,text,jsonb) to authenticated;
