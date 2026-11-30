-- Firm owners must be able to see business uploads for their assigned
-- engagement. Keep site-only scopes excluded because client uploads are
-- entity-wide.
update public.client_engagement_scopes
set allows_document_review = true
where site_id is null and not allows_document_review;

create or replace function public.read_workspace_navigation(workspace_id uuid)
returns jsonb
language sql
stable
security invoker
set search_path = ''
as $$
  with workspace_roles as (
    select membership.role
    from public.memberships as membership
    where membership.organisation_id = workspace_id
      and membership.user_id = (select auth.uid())
      and membership.revoked_at is null
  ),
  workspace as (
    select organisation.id, organisation.name, organisation.kind
    from public.organisations as organisation
    where organisation.id = workspace_id
      and exists (select 1 from workspace_roles)
  ),
  navigation_scopes as (
    select null::uuid as engagement_id, entity.organisation_id, entity.id as entity_id, null::uuid as site_id, false as allows_document_review
    from public.legal_entities as entity
    where entity.organisation_id = workspace_id
      and exists (select 1 from workspace_roles where role in ('client_owner', 'client_admin_it'))
    union all
    select null::uuid, assignment.organisation_id, assignment.legal_entity_id, assignment.site_id, false
    from public.client_accountant_assignments as assignment
    where assignment.organisation_id = workspace_id
      and assignment.user_id = (select auth.uid())
      and assignment.revoked_at is null
      and exists (select 1 from workspace_roles where role = 'client_accountant')
    union all
    select scope.engagement_id, scope.client_organisation_id, scope.legal_entity_id, scope.site_id, scope.allows_document_review
    from public.client_engagement_scopes as scope
    join public.client_engagement_assignments as assignment on assignment.scope_id = scope.id
    where scope.firm_organisation_id = workspace_id
      and assignment.user_id = (select auth.uid())
      and assignment.revoked_at is null
      and exists (select 1 from workspace_roles where role = 'firm_partner_owner')
  ),
  navigation_entities as (
    select scoped.engagement_id, entity.id, entity.name,
      coalesce((
        select jsonb_agg(jsonb_build_object('id', site.id, 'name', site.name) order by site.name, site.id)
        from public.sites as site
        where site.organisation_id = entity.organisation_id
          and site.legal_entity_id = entity.id
          and exists (
            select 1 from navigation_scopes as scope
            where scope.engagement_id is not distinct from scoped.engagement_id
              and scope.organisation_id = entity.organisation_id
              and scope.entity_id = entity.id
              and (scope.site_id is null or scope.site_id = site.id)
          )
      ), '[]'::jsonb) as sites
    from (select distinct engagement_id, organisation_id, entity_id from navigation_scopes) as scoped
    join public.legal_entities as entity
      on entity.organisation_id = scoped.organisation_id and entity.id = scoped.entity_id
  ),
  entity_groups as (
    select engagement_id,
      jsonb_agg(jsonb_build_object('id', id, 'name', name, 'sites', sites) order by name, id) as entities
    from navigation_entities
    group by engagement_id
  )
  select jsonb_build_object(
    'id', workspace.id,
    'name', workspace.name,
    'kind', workspace.kind,
    'roles', (select jsonb_agg(role order by role) from workspace_roles),
    'entities', coalesce((select entities from entity_groups where engagement_id is null), '[]'::jsonb),
    'engagements', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', engagement.id,
        'client_id', engagement.client_organisation_id,
        'client_name', client.name,
        'service_scope', engagement.service_scope,
        'can_review_documents', exists (
          select 1 from navigation_scopes as scope
          where scope.engagement_id = engagement.id and scope.allows_document_review
        ),
        'entities', entity_groups.entities
      ) order by client.name, engagement.service_scope, engagement.id)
      from entity_groups
      join public.client_engagements as engagement on engagement.id = entity_groups.engagement_id
      join public.organisations as client on client.id = engagement.client_organisation_id
    ), '[]'::jsonb)
  )
  from workspace;
$$;

revoke all on function public.read_workspace_navigation(uuid) from public, anon, authenticated;
grant execute on function public.read_workspace_navigation(uuid) to authenticated;
