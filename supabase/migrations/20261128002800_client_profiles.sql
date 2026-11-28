create table compliance_work.client_profiles (
  organisation_id uuid primary key references public.organisations(id),
  legal_name text check (char_length(legal_name) <= 160),
  industry text check (char_length(industry) <= 120),
  tax_obligations text check (char_length(tax_obligations) <= 500),
  accounting_package text check (char_length(accounting_package) <= 160)
);
alter table compliance_work.client_profiles enable row level security;
revoke all on compliance_work.client_profiles from public, anon, authenticated, service_role;

create function public.read_client_profile(workspace_id uuid, engagement_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  company uuid;
  admin boolean := false;
begin
  if engagement_id is null then
    select member.organisation_id, bool_or(member.role in ('client_owner', 'client_admin_it'))
    into company, admin from public.memberships as member
    where member.organisation_id = workspace_id and member.user_id = actor
      and member.organisation_kind = 'client' and member.revoked_at is null
    group by member.organisation_id;
  else
    select scope.client_organisation_id into company
    from public.client_engagement_scopes as scope
    where scope.engagement_id = read_client_profile.engagement_id and scope.firm_organisation_id = workspace_id
      and engagement_access.has_active_assignment_for(scope.id, actor)
    limit 1;
  end if;
  if company is null then raise sqlstate 'PT404' using message = 'Company profile is unavailable'; end if;

  return (
    select jsonb_build_object('workspace_name', organisation.name, 'can_edit', admin,
      'legal_name', profile.legal_name, 'industry', profile.industry,
      'tax_obligations', profile.tax_obligations, 'accounting_package', profile.accounting_package)
    from public.organisations as organisation
    left join compliance_work.client_profiles as profile on profile.organisation_id = organisation.id
    where organisation.id = company
  );
end;
$$;

create function public.save_client_profile(workspace_id uuid, profile jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  legal text := nullif(btrim(profile ->> 'legal_name'), '');
  sector text := nullif(btrim(profile ->> 'industry'), '');
  taxes text := nullif(btrim(profile ->> 'tax_obligations'), '');
  software text := nullif(btrim(profile ->> 'accounting_package'), '');
begin
  perform 1 from public.memberships as member
  where member.organisation_id = workspace_id and member.user_id = actor
    and member.organisation_kind = 'client' and member.role in ('client_owner','client_admin_it')
    and member.revoked_at is null for share;
  if not found then raise sqlstate 'PT404' using message = 'Company profile is unavailable for editing'; end if;

  if jsonb_typeof(profile) is distinct from 'object' or char_length(legal) > 160 or char_length(sector) > 120
    or char_length(taxes) > 500 or char_length(software) > 160 then
    raise sqlstate 'PT400' using message = 'Enter valid company profile details';
  end if;

  insert into compliance_work.client_profiles as current
    (organisation_id, legal_name, industry, tax_obligations, accounting_package)
  values (workspace_id, legal, sector, taxes, software)
  on conflict (organisation_id) do update
  set legal_name = excluded.legal_name, industry = excluded.industry,
    tax_obligations = excluded.tax_obligations, accounting_package = excluded.accounting_package
  where (current.legal_name, current.industry, current.tax_obligations, current.accounting_package)
    is distinct from (excluded.legal_name, excluded.industry, excluded.tax_obligations, excluded.accounting_package);

  if found then
    insert into cms_audit.audit_logs (actor_user_id, actor_database_role, organisation_id, table_name, operation, after_state)
    values (actor, 'authenticated', workspace_id, 'compliance_work.client_profiles', 'UPDATE', jsonb_build_object('organisation_id', workspace_id));
  end if;
  return public.read_client_profile(workspace_id, null);
end;
$$;

revoke all on function public.read_client_profile(uuid,uuid), public.save_client_profile(uuid,jsonb)
  from public, anon, authenticated, service_role;
grant execute on function public.read_client_profile(uuid,uuid), public.save_client_profile(uuid,jsonb) to authenticated;
