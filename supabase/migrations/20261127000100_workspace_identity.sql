create table public.organisations (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('client', 'firm')),
  name text not null check (btrim(name) <> ''),
  created_at timestamptz not null default now(),
  unique (id, kind)
);

create table public.memberships (
  organisation_id uuid not null,
  organisation_kind text not null,
  user_id uuid not null references auth.users (id) on delete cascade,
  role text not null,
  granted_at timestamptz not null default now(),
  revoked_at timestamptz,
  primary key (organisation_id, user_id, role),
  foreign key (organisation_id, organisation_kind)
    references public.organisations (id, kind),
  check (
    (organisation_kind = 'client' and role in ('client_owner', 'client_accountant', 'client_admin_it'))
    or (organisation_kind = 'firm' and role in ('firm_partner_owner', 'firm_admin_it'))
  ),
  check (revoked_at is null or revoked_at >= granted_at)
);

create index memberships_active_by_user
  on public.memberships (user_id, organisation_id) where revoked_at is null;

alter table public.organisations enable row level security;
alter table public.memberships enable row level security;

revoke all on public.organisations, public.memberships from public, anon, authenticated;
grant select on public.organisations, public.memberships to authenticated;

create policy memberships_read_own_active
  on public.memberships for select to authenticated
  using (user_id = (select auth.uid()) and revoked_at is null);

create policy organisations_read_active_member
  on public.organisations for select to authenticated
  using (exists (
    select 1
    from public.memberships as membership
    where membership.organisation_id = organisations.id
      and membership.user_id = (select auth.uid())
      and membership.revoked_at is null
  ));
