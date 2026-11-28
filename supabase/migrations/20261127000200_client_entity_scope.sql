create table public.legal_entities (
  id uuid primary key default gen_random_uuid(),
  organisation_id uuid not null,
  organisation_kind text generated always as ('client'::text) stored,
  name text not null check (btrim(name) <> ''),
  created_at timestamptz not null default now(),
  unique (organisation_id, id),
  foreign key (organisation_id, organisation_kind)
    references public.organisations (id, kind)
);

create table public.sites (
  id uuid primary key default gen_random_uuid(),
  organisation_id uuid not null,
  legal_entity_id uuid not null,
  name text not null check (btrim(name) <> ''),
  created_at timestamptz not null default now(),
  unique (organisation_id, legal_entity_id, id),
  foreign key (organisation_id, legal_entity_id)
    references public.legal_entities (organisation_id, id)
);

create table public.client_accountant_assignments (
  id uuid primary key default gen_random_uuid(),
  organisation_id uuid not null,
  user_id uuid not null,
  membership_role text generated always as ('client_accountant'::text) stored,
  legal_entity_id uuid not null,
  site_id uuid,
  granted_at timestamptz not null default now(),
  revoked_at timestamptz,
  unique nulls not distinct (organisation_id, user_id, legal_entity_id, site_id),
  foreign key (organisation_id, user_id, membership_role)
    references public.memberships (organisation_id, user_id, role) on delete cascade,
  foreign key (organisation_id, legal_entity_id)
    references public.legal_entities (organisation_id, id),
  foreign key (organisation_id, legal_entity_id, site_id)
    references public.sites (organisation_id, legal_entity_id, id),
  check (revoked_at is null or revoked_at >= granted_at)
);

comment on column public.client_accountant_assignments.site_id is
  'NULL grants scope across the legal entity and all its sites. A site-specific grant also allows reading its parent entity for workspace navigation.';

create index client_accountant_assignments_active_by_user
  on public.client_accountant_assignments (user_id, organisation_id, legal_entity_id, site_id)
  where revoked_at is null;

alter table public.legal_entities enable row level security;
alter table public.sites enable row level security;
alter table public.client_accountant_assignments enable row level security;

revoke all on public.legal_entities, public.sites, public.client_accountant_assignments
  from public, anon, authenticated;
grant select on public.legal_entities, public.sites, public.client_accountant_assignments
  to authenticated;

create policy client_accountant_assignments_read_own_active
  on public.client_accountant_assignments for select to authenticated
  using (
    user_id = (select auth.uid())
    and revoked_at is null
    and exists (
      select 1
      from public.memberships as membership
      where membership.organisation_id = client_accountant_assignments.organisation_id
        and membership.user_id = client_accountant_assignments.user_id
        and membership.role = 'client_accountant'
        and membership.revoked_at is null
    )
  );

create policy legal_entities_read_client_owners_and_admins
  on public.legal_entities for select to authenticated
  using (exists (
    select 1
    from public.memberships as membership
    where membership.organisation_id = legal_entities.organisation_id
      and membership.user_id = (select auth.uid())
      and membership.role in ('client_owner', 'client_admin_it')
      and membership.revoked_at is null
  ));

create policy legal_entities_read_assigned_accountant
  on public.legal_entities for select to authenticated
  using (exists (
    select 1
    from public.client_accountant_assignments as assignment
    where assignment.organisation_id = legal_entities.organisation_id
      and assignment.legal_entity_id = legal_entities.id
      and assignment.user_id = (select auth.uid())
      and assignment.revoked_at is null
  ));

create policy sites_read_client_owners_and_admins
  on public.sites for select to authenticated
  using (exists (
    select 1
    from public.memberships as membership
    where membership.organisation_id = sites.organisation_id
      and membership.user_id = (select auth.uid())
      and membership.role in ('client_owner', 'client_admin_it')
      and membership.revoked_at is null
  ));

create policy sites_read_assigned_accountant
  on public.sites for select to authenticated
  using (exists (
    select 1
    from public.client_accountant_assignments as assignment
    where assignment.organisation_id = sites.organisation_id
      and assignment.legal_entity_id = sites.legal_entity_id
      and assignment.user_id = (select auth.uid())
      and assignment.revoked_at is null
      and (assignment.site_id is null or assignment.site_id = sites.id)
  ));
