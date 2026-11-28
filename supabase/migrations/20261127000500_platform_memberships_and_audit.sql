create table public.platform_memberships (
  user_id uuid primary key references auth.users (id) on delete cascade,
  role text not null default 'platform_super_admin' check (role = 'platform_super_admin'),
  granted_at timestamptz not null default now(),
  revoked_at timestamptz,
  check (revoked_at is null or revoked_at >= granted_at)
);

alter table public.platform_memberships enable row level security;
revoke all on public.platform_memberships from public, anon, authenticated;
grant select on public.platform_memberships to authenticated;

create policy platform_memberships_read_own_active
  on public.platform_memberships for select to authenticated
  using (
    user_id = (select auth.uid())
    and revoked_at is null
    and (select auth.jwt() ->> 'aal') = 'aal2'
  );

create schema cms_audit;
revoke all on schema cms_audit from public, anon, authenticated, service_role;

create table cms_audit.audit_logs (
  id uuid primary key default gen_random_uuid(),
  occurred_at timestamptz not null default clock_timestamp(),
  actor_user_id uuid,
  actor_database_role text not null,
  organisation_id uuid,
  table_name text not null,
  operation text not null check (operation in ('INSERT', 'UPDATE', 'DELETE')),
  before_state jsonb,
  after_state jsonb
);

comment on column cms_audit.audit_logs.actor_user_id is
  'Supabase Auth user when a request carries verified claims. Trusted SQL administration records the database role.';

alter table cms_audit.audit_logs enable row level security;
revoke all on cms_audit.audit_logs from public, anon, authenticated, service_role;

create index audit_logs_by_organisation_and_time
  on cms_audit.audit_logs (organisation_id, occurred_at desc);

create function cms_audit.capture_provisioning_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  before_row jsonb := case when tg_op <> 'INSERT' then to_jsonb(old) end;
  after_row jsonb := case when tg_op <> 'DELETE' then to_jsonb(new) end;
begin
  if tg_op = 'UPDATE' and before_row = after_row then
    return null;
  end if;

  insert into cms_audit.audit_logs (
    actor_user_id, actor_database_role, organisation_id, table_name, operation, before_state, after_state
  )
  values (
    auth.uid(),
    coalesce(nullif(current_setting('role', true), 'none'), session_user::text),
    (coalesce(after_row, before_row) ->> tg_argv[0])::uuid,
    tg_table_name, tg_op, before_row, after_row
  );
  return null;
end;
$$;

revoke all on function cms_audit.capture_provisioning_change() from public, anon, authenticated, service_role;

create function cms_audit.reject_log_changes()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'Audit log records are append-only' using errcode = '42501';
end;
$$;

revoke all on function cms_audit.reject_log_changes() from public, anon, authenticated, service_role;

create trigger audit_logs_append_only
before update or delete or truncate on cms_audit.audit_logs
for each statement execute function cms_audit.reject_log_changes();

create trigger audit_organisations
after insert or update or delete on public.organisations
for each row execute function cms_audit.capture_provisioning_change('id');

create trigger audit_memberships
after insert or update or delete on public.memberships
for each row execute function cms_audit.capture_provisioning_change('organisation_id');

create trigger audit_platform_memberships
after insert or update or delete on public.platform_memberships
for each row execute function cms_audit.capture_provisioning_change();

create trigger audit_legal_entities
after insert or update or delete on public.legal_entities
for each row execute function cms_audit.capture_provisioning_change('organisation_id');

create trigger audit_sites
after insert or update or delete on public.sites
for each row execute function cms_audit.capture_provisioning_change('organisation_id');

create trigger audit_client_accountant_assignments
after insert or update or delete on public.client_accountant_assignments
for each row execute function cms_audit.capture_provisioning_change('organisation_id');

create trigger audit_client_engagements
after insert or update or delete on public.client_engagements
for each row execute function cms_audit.capture_provisioning_change('client_organisation_id');

create trigger audit_client_engagement_scopes
after insert or update or delete on public.client_engagement_scopes
for each row execute function cms_audit.capture_provisioning_change('client_organisation_id');

create trigger audit_client_engagement_assignments
after insert or update or delete on public.client_engagement_assignments
for each row execute function cms_audit.capture_provisioning_change('client_organisation_id');
