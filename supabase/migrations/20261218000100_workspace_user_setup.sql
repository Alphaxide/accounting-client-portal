create function public.check_workspace_user(email_address text, organisation uuid, role_name text)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  email_value text := lower(btrim(email_address));
  workspace_kind text;
  accounts integer;
  needs_setup boolean;
  active_membership boolean;
begin
  if not platform_access.is_admin() then
    raise sqlstate 'PT403' using message = 'Platform administration is unavailable';
  end if;
  if email_value is null or length(email_value) > 254
      or email_value !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
    raise sqlstate 'PT400' using message = 'Enter a valid email address';
  end if;

  select kind into workspace_kind from public.organisations where id = organisation;
  if not found then raise sqlstate 'PT404' using message = 'Workspace not found'; end if;
  if role_name is null or not (
    (workspace_kind = 'client' and role_name in ('client_owner', 'client_accountant', 'client_admin_it'))
    or (workspace_kind = 'firm' and role_name in ('firm_partner_owner', 'firm_admin_it'))
  ) then
    raise sqlstate 'PT400' using message = 'Choose a role for this workspace';
  end if;

  select count(*), bool_or(nullif(account.encrypted_password, '') is null
      or coalesce(account.raw_app_meta_data -> 'ledgerly_password_pending' = 'true'::jsonb, false)),
    bool_or(exists (select 1 from public.memberships as member where member.organisation_id = organisation
      and member.user_id = account.id and member.role = role_name and member.revoked_at is null))
    into accounts, needs_setup, active_membership
  from auth.users as account
  where lower(account.email) = email_value and account.deleted_at is null;
  if accounts > 1 then
    raise sqlstate 'PT409' using message = 'This email matches multiple Auth accounts';
  end if;
  return jsonb_build_object('email', email_value, 'exists', accounts = 1,
    'needs_setup', coalesce(needs_setup, true), 'active_membership', coalesce(active_membership, false));
end;
$$;

revoke all on function public.check_workspace_user(text, uuid, text) from public, anon, authenticated, service_role;
grant execute on function public.check_workspace_user(text, uuid, text) to authenticated;

-- Auth can generate an internal random password when creating an account.
-- Only a later password update completes Ledgerly's account setup.
create function platform_access.finish_password_setup()
returns trigger language plpgsql set search_path = ''
as $$
begin
  new.raw_app_meta_data := new.raw_app_meta_data - 'ledgerly_password_pending';
  return new;
end;
$$;

create trigger finish_ledgerly_password_setup
before update of encrypted_password on auth.users
for each row when (
  old.raw_app_meta_data -> 'ledgerly_password_pending' = 'true'::jsonb
  and nullif(new.encrypted_password, '') is not null
  and new.encrypted_password is distinct from old.encrypted_password
)
execute function platform_access.finish_password_setup();

-- A password setup session can call Supabase Auth, but it cannot read or
-- change workspace data through the Data API, even if its token is refreshed.
create function public.require_ledgerly_password_sign_in()
returns void language plpgsql stable set search_path = ''
as $$
declare
  claims jsonb := auth.jwt();
begin
  if claims #> '{app_metadata,ledgerly_password_sign_in}' = 'true'::jsonb
    and not coalesce(claims -> 'amr' @> '[{"method":"password"}]'::jsonb, false) then
    raise sqlstate 'PT403' using message = 'Sign in with your password to access the portal';
  end if;
end;
$$;

revoke all on function public.require_ledgerly_password_sign_in() from public, anon, authenticated, service_role;
grant execute on function public.require_ledgerly_password_sign_in() to anon, authenticated, service_role;

alter role authenticator set pgrst.db_pre_request = 'public.require_ledgerly_password_sign_in';
notify pgrst, 'reload config';
notify pgrst, 'reload schema';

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
        case when account.raw_app_meta_data -> 'ledgerly_password_pending' = 'true'::jsonb then 'pending'
          when nullif(account.encrypted_password, '') is not null then 'ready'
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
