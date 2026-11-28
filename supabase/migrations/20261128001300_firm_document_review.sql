alter table public.client_engagement_scopes
  add column allows_document_review boolean not null default false
    check (not allows_document_review or site_id is null);

comment on column public.client_engagement_scopes.allows_document_review is
  'Grants assigned partners access to independently uploaded documents for the entire legal entity.';

create function engagement_access.has_active_assignment_for(assigned_scope_id uuid, actor_id uuid)
returns boolean
language sql
stable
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
      and assignment.user_id = actor_id
      and assignment.revoked_at is null
      and membership.revoked_at is null
      and engagement.status = 'approved'
      and engagement.approved_at <= statement_timestamp()
      and engagement.starts_at <= statement_timestamp()
      and (engagement.ends_at is null or engagement.ends_at > statement_timestamp())
  );
$$;

create or replace function engagement_access.has_active_assignment(assigned_scope_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select engagement_access.has_active_assignment_for(assigned_scope_id, (select auth.uid()));
$$;

create function compliance_work.firm_document_entities(actor_id uuid, firm_id uuid, target_engagement_id uuid)
returns table (client_id uuid, entity_id uuid)
language sql
stable
set search_path = ''
as $$
  select scope.client_organisation_id, scope.legal_entity_id
  from public.client_engagement_scopes as scope
  where scope.firm_organisation_id = firm_id and scope.engagement_id = target_engagement_id
    and scope.allows_document_review
    and engagement_access.has_active_assignment_for(scope.id, actor_id);
$$;

create table compliance_work.firm_document_reviews (
  engagement_id uuid not null references public.client_engagements (id),
  version_id uuid not null references compliance_work.document_versions (id),
  reviewer_id uuid not null references auth.users (id),
  decision text not null check (decision in ('approved', 'rejected')),
  reason text,
  reviewed_at timestamptz not null default statement_timestamp(),
  primary key (engagement_id, version_id),
  check (reason is null or (char_length(reason) <= 1000 and btrim(reason) <> '')),
  check (decision <> 'rejected' or reason is not null)
);

alter table compliance_work.firm_document_reviews enable row level security;
revoke all on compliance_work.firm_document_reviews from public, anon, authenticated, service_role;

create function public.list_firm_documents(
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
        entity.name as entity_name, document.period_start, document.period_end,
        version.original_filename as filename, version.uploaded_at,
        case when version.scan_status = 'clean' and not compliance_work.scanned_object_matches(version)
          then 'unavailable' else version.scan_status end as scan_status,
        review.decision, review.reason, review.reviewed_at,
        (version.scan_status = 'clean' and review.version_id is null and version.uploaded_by <> actor_id
          and compliance_work.scanned_object_matches(version)) as can_review
      from compliance_work.firm_document_entities(actor_id, workspace_id, engagement_id) as scope
      join compliance_work.documents as document
        on document.organisation_id = scope.client_id and document.legal_entity_id = scope.entity_id
      join public.legal_entities as entity on entity.id = document.legal_entity_id
      join compliance_work.document_versions as version on version.document_id = document.id
      left join compliance_work.firm_document_reviews as review
        on review.version_id = version.id and review.engagement_id = list_firm_documents.engagement_id
      where version.uploaded_at is not null
        and (search is null or search = '' or document.id::text = lower(search)
          or strpos(lower(version.original_filename), lower(search)) > 0)
        and (list_firm_documents.period_start is null or document.period_end >= list_firm_documents.period_start)
        and (list_firm_documents.period_end is null or document.period_start <= list_firm_documents.period_end)
      order by version.uploaded_at desc, version.id desc
      limit 31 offset page_offset
    ) as item
  );
end;
$$;

create function public.firm_document_download_target(
  actor_id uuid, workspace_id uuid, engagement_id uuid, version_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  target compliance_work.document_versions;
begin
  select version.* into target
  from compliance_work.firm_document_entities(actor_id, workspace_id, engagement_id) as scope
  join compliance_work.documents as document
    on document.organisation_id = scope.client_id and document.legal_entity_id = scope.entity_id
  join compliance_work.document_versions as version on version.document_id = document.id
  where version.id = version_id and version.uploaded_at is not null;
  if not found then
    raise sqlstate 'PT404' using message = 'Document version not found';
  end if;
  if target.scan_status <> 'clean' or not compliance_work.scanned_object_matches(target) then
    raise sqlstate 'PT409' using message = 'Document version is unavailable for download';
  end if;
  return jsonb_build_object('organisation_id', target.organisation_id,
    'document_id', target.document_id, 'filename', target.original_filename);
end;
$$;

create function public.review_firm_document(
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
  select version.* into target
  from compliance_work.firm_document_entities(actor_id, workspace_id, engagement_id) as scope
  join compliance_work.documents as document
    on document.organisation_id = scope.client_id and document.legal_entity_id = scope.entity_id
  join compliance_work.document_versions as version on version.document_id = document.id
  where version.id = version_id and version.uploaded_at is not null and version.uploaded_by <> actor_id
  for update of version;
  if not found then
    raise sqlstate 'PT404' using message = 'Document version is unavailable for review';
  end if;
  if target.scan_status <> 'clean' or not compliance_work.scanned_object_matches(target) then
    raise sqlstate 'PT409' using message = 'Review requires a clean document version';
  end if;

  reason := nullif(btrim(reason), '');
  if decision is null or decision not in ('approved', 'rejected') or char_length(reason) > 1000
    or (decision = 'rejected' and reason is null) then
    raise sqlstate 'PT400' using message = 'Invalid review decision or reason';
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

revoke all on function engagement_access.has_active_assignment_for(uuid, uuid),
  compliance_work.firm_document_entities(uuid, uuid, uuid),
  public.list_firm_documents(uuid, uuid, uuid, text, date, date, integer),
  public.firm_document_download_target(uuid, uuid, uuid, uuid),
  public.review_firm_document(uuid, uuid, uuid, uuid, text, text)
from public, anon, authenticated, service_role;

grant execute on function public.list_firm_documents(uuid, uuid, uuid, text, date, date, integer),
  public.firm_document_download_target(uuid, uuid, uuid, uuid),
  public.review_firm_document(uuid, uuid, uuid, uuid, text, text)
to service_role;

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
  -- The entity and site policies also permit reads through other workspaces.
  -- Resolve scope under the selected membership or engagement before reading rows.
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
