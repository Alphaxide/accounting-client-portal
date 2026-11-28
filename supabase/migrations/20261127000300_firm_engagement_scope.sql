create table public.client_engagements (
  id uuid primary key default gen_random_uuid(),
  client_organisation_id uuid not null,
  client_kind text generated always as ('client'::text) stored,
  firm_organisation_id uuid not null,
  firm_kind text generated always as ('firm'::text) stored,
  service_scope text not null check (btrim(service_scope) <> ''),
  status text not null default 'draft' check (status in ('draft', 'approved', 'suspended', 'ended')),
  starts_at timestamptz not null,
  ends_at timestamptz,
  approved_at timestamptz,
  created_at timestamptz not null default now(),
  unique (id, client_organisation_id, firm_organisation_id),
  foreign key (client_organisation_id, client_kind) references public.organisations (id, kind),
  foreign key (firm_organisation_id, firm_kind) references public.organisations (id, kind),
  check (ends_at is null or ends_at > starts_at),
  check (status <> 'approved' or approved_at is not null)
);

create table public.client_engagement_scopes (
  id uuid primary key default gen_random_uuid(),
  engagement_id uuid not null,
  client_organisation_id uuid not null,
  firm_organisation_id uuid not null,
  legal_entity_id uuid not null,
  site_id uuid,
  created_at timestamptz not null default now(),
  unique nulls not distinct (engagement_id, legal_entity_id, site_id),
  unique (id, engagement_id, client_organisation_id, firm_organisation_id),
  foreign key (engagement_id, client_organisation_id, firm_organisation_id)
    references public.client_engagements (id, client_organisation_id, firm_organisation_id),
  foreign key (client_organisation_id, legal_entity_id)
    references public.legal_entities (organisation_id, id),
  foreign key (client_organisation_id, legal_entity_id, site_id)
    references public.sites (organisation_id, legal_entity_id, id)
);

create table public.client_engagement_assignments (
  scope_id uuid not null,
  engagement_id uuid not null,
  client_organisation_id uuid not null,
  firm_organisation_id uuid not null,
  user_id uuid not null,
  membership_role text generated always as ('firm_partner_owner'::text) stored,
  granted_at timestamptz not null default now(),
  revoked_at timestamptz,
  primary key (scope_id, user_id),
  foreign key (scope_id, engagement_id, client_organisation_id, firm_organisation_id)
    references public.client_engagement_scopes (id, engagement_id, client_organisation_id, firm_organisation_id),
  foreign key (firm_organisation_id, user_id, membership_role)
    references public.memberships (organisation_id, user_id, role) on delete cascade,
  check (revoked_at is null or revoked_at >= granted_at)
);

comment on column public.client_engagement_scopes.site_id is
  'NULL covers all sites in the legal entity. A site-specific scope also allows the assigned partner to read the parent entity metadata.';

create index client_engagements_by_client on public.client_engagements (client_organisation_id);
create index client_engagements_by_firm on public.client_engagements (firm_organisation_id);
create index client_engagement_scopes_by_entity
  on public.client_engagement_scopes (client_organisation_id, legal_entity_id, site_id);
create index client_engagement_assignments_active_by_partner
  on public.client_engagement_assignments (user_id, scope_id) where revoked_at is null;

alter table public.client_engagements enable row level security;
alter table public.client_engagement_scopes enable row level security;
alter table public.client_engagement_assignments enable row level security;

revoke all on public.client_engagements, public.client_engagement_scopes, public.client_engagement_assignments
  from public, anon, authenticated;
grant select on public.client_engagements, public.client_engagement_scopes, public.client_engagement_assignments
  to authenticated;

create policy client_engagements_read_administrators
  on public.client_engagements for select to authenticated
  using (exists (
    select 1
    from public.memberships as membership
    where membership.user_id = (select auth.uid())
      and membership.revoked_at is null
      and (
        (membership.organisation_id = client_engagements.client_organisation_id
          and membership.role in ('client_owner', 'client_admin_it'))
        or (membership.organisation_id = client_engagements.firm_organisation_id
          and membership.role = 'firm_admin_it')
      )
  ));

-- Resolve the caller's assignment independently of the engagement read policy.
-- Both policies can then depend on one active-access check without recursion.
create schema engagement_access;
revoke all on schema engagement_access from public;
grant usage on schema engagement_access to authenticated;

create function engagement_access.has_active_assignment(assigned_scope_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.client_engagement_assignments as assignment
    join public.memberships as membership
      on membership.organisation_id = assignment.firm_organisation_id
     and membership.user_id = assignment.user_id
     and membership.role = assignment.membership_role
    join public.client_engagements as engagement on engagement.id = assignment.engagement_id
    where assignment.scope_id = assigned_scope_id
      and assignment.user_id = (select auth.uid())
      and assignment.revoked_at is null
      and membership.revoked_at is null
      and engagement.status = 'approved'
      and engagement.approved_at <= statement_timestamp()
      and engagement.starts_at <= statement_timestamp()
      and (engagement.ends_at is null or engagement.ends_at > statement_timestamp())
  );
$$;

revoke all on function engagement_access.has_active_assignment(uuid) from public, anon;
grant execute on function engagement_access.has_active_assignment(uuid) to authenticated;

create policy client_engagement_assignments_read_own_active
  on public.client_engagement_assignments for select to authenticated
  using (
    user_id = (select auth.uid())
    and revoked_at is null
    and engagement_access.has_active_assignment(scope_id)
  );

create policy client_engagements_read_assigned_firm_partners
  on public.client_engagements for select to authenticated
  using (exists (
    select 1
    from public.client_engagement_assignments as assignment
    where assignment.engagement_id = client_engagements.id
      and assignment.user_id = (select auth.uid())
      and assignment.revoked_at is null
  ));

create policy client_engagement_scopes_read_assigned_partners
  on public.client_engagement_scopes for select to authenticated
  using (exists (
    select 1
    from public.client_engagement_assignments as assignment
    where assignment.scope_id = client_engagement_scopes.id
      and assignment.user_id = (select auth.uid())
      and assignment.revoked_at is null
  ));

create policy organisations_read_assigned_firm_partners
  on public.organisations for select to authenticated
  using (exists (
    select 1
    from public.client_engagement_scopes as scope
    where scope.client_organisation_id = organisations.id
  ));

create policy legal_entities_read_assigned_firm_partners
  on public.legal_entities for select to authenticated
  using (exists (
    select 1
    from public.client_engagement_scopes as scope
    where scope.client_organisation_id = legal_entities.organisation_id
      and scope.legal_entity_id = legal_entities.id
  ));

create policy sites_read_assigned_firm_partners
  on public.sites for select to authenticated
  using (exists (
    select 1
    from public.client_engagement_scopes as scope
    where scope.client_organisation_id = sites.organisation_id
      and scope.legal_entity_id = sites.legal_entity_id
      and (scope.site_id is null or scope.site_id = sites.id)
  ));
