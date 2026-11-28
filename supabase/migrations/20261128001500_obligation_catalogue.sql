-- Source drafts may have gaps. Review and publication require confirmed values.
alter table compliance_library.obligation_versions
  alter column effective_from drop not null,
  alter column risk drop not null,
  add column return_note text check (char_length(return_note) <= 2000),
  add constraint obligation_version_review_fields check (
    (effective_from is null or isfinite(effective_from))
    and (status = 'draft' or (effective_from is not null and risk is not null))
  );

create function compliance_library.can_manage_catalogue()
returns boolean
language sql
stable
set search_path = ''
as $$
  select exists (
    select 1 from public.platform_memberships as membership
    where membership.user_id = (select auth.uid()) and membership.revoked_at is null
  );
$$;

create function public.list_obligation_catalogue()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  can_manage boolean := compliance_library.can_manage_catalogue();
begin
  if not can_manage and not exists (
    select 1 from public.memberships as membership
    where membership.user_id = actor and membership.revoked_at is null
  ) then
    raise sqlstate 'PT403' using message = 'The obligation library is unavailable';
  end if;

  return jsonb_build_object(
    'can_import', can_manage,
    'rules', coalesce((
      select jsonb_agg(jsonb_build_object(
        'code', obligation.code, 'version', rule.version, 'area', area.name, 'title', rule.title,
        'obligation_type', rule.obligation_type, 'frequency', rule.frequency, 'owner_role', rule.owner_role,
        'effective_from', rule.effective_from, 'risk', rule.risk, 'source_reference', rule.source_reference,
        'trigger_rule', rule.trigger_rule, 'due_date_rule', rule.due_date_rule,
        'applicability_rule', rule.applicability_rule, 'evidence_requirements', rule.evidence_requirements,
        'status', rule.status, 'review_notes', case when can_manage then rule.change_summary end,
        'return_note', case when can_manage then rule.return_note end,
        'version_id', case when can_manage then rule.id end,
        'updated_at', case when can_manage then rule.updated_at end,
        'can_edit', can_manage and rule.status = 'draft' and rule.author_user_id = actor,
        'can_review', can_manage and rule.status = 'in_review' and rule.author_user_id <> actor
      ) order by obligation.code, rule.version desc)
      from compliance_library.obligation_versions as rule
      join compliance_library.obligations as obligation on obligation.id = rule.obligation_id
      join compliance_library.compliance_areas as area on area.id = rule.compliance_area_id
      where rule.status = 'published' or can_manage
    ), '[]'::jsonb)
  );
end;
$$;

create function public.import_paye_pilot_draft()
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  pilot_source constant text := 'Compliance_Management_System_List of obligations(1).pdf, pages 1, 7, 10, 13; docs/paye-pilot-review.csv';
  target_area uuid;
  target_obligation uuid;
  existing compliance_library.obligation_versions;
begin
  if not compliance_library.can_manage_catalogue() then
    raise sqlstate 'PT403' using message = 'Catalogue import requires a Platform Super Admin';
  end if;

  insert into compliance_library.compliance_areas (code, name)
    values ('TAX_PAYE', 'Tax – PAYE') on conflict (code) do nothing;
  select area.id into target_area from compliance_library.compliance_areas as area where area.code = 'TAX_PAYE';

  insert into compliance_library.obligations (code)
    values ('TAX-PAYE-001') on conflict (code) do nothing;
  select obligation.id into target_obligation from compliance_library.obligations as obligation
    where obligation.code = 'TAX-PAYE-001' for update;

  select rule.* into existing from compliance_library.obligation_versions as rule
    where rule.obligation_id = target_obligation and rule.version = 1;
  if found then
    if existing.source_reference <> pilot_source then
      raise sqlstate 'PT409' using message = 'The PAYE pilot identifier is already in use';
    end if;
    return existing.id;
  end if;

  -- Keep undecided rules and evidence requirements empty until adviser review.
  insert into compliance_library.obligation_versions (
    obligation_id, version, compliance_area_id, title, obligation_type, frequency,
    owner_role, source_reference, change_summary, author_user_id
  ) values (
    target_obligation, 1, target_area, 'PAYE computation and return filing', 'Statutory', 'monthly',
    'Payroll / tax lead', pilot_source,
    'Pilot register import. Source evidence: payroll and return acknowledgement. Confirm the evidence requirements, effective date, risk, due-date and applicability rules before review.',
    actor
  ) returning id into existing.id;
  return existing.id;
end;
$$;

create function public.change_obligation_rule(
  version_id uuid, expected_updated_at timestamptz, operation text, configuration jsonb, review_note text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  target compliance_library.obligation_versions;
begin
  if not compliance_library.can_manage_catalogue() then
    raise sqlstate 'PT403' using message = 'Catalogue changes require a Platform Super Admin';
  end if;

  select rule.* into target from compliance_library.obligation_versions as rule where rule.id = version_id for update;
  if not found then
    raise sqlstate 'PT404' using message = 'Rule version not found';
  end if;
  if target.updated_at is distinct from expected_updated_at or target.status = 'published' then
    raise sqlstate 'PT409' using message = 'The rule changed or is already published';
  end if;

  if operation in ('save', 'submit') then
    if target.author_user_id <> actor then
      raise sqlstate 'PT403' using message = 'Only the author can edit or submit this draft';
    end if;
    if target.status <> 'draft' then
      raise sqlstate 'PT409' using message = 'Only drafts can be edited or submitted';
    end if;
  elsif operation in ('publish', 'return') then
    if target.author_user_id = actor then
      raise sqlstate 'PT403' using message = 'A separate administrator must review the draft';
    end if;
    if target.status <> 'in_review' then
      raise sqlstate 'PT409' using message = 'Only versions in review can be published or returned';
    end if;
  else
    raise sqlstate 'PT400' using message = 'Invalid catalogue operation';
  end if;

  if operation in ('save', 'submit') then
    if jsonb_typeof(configuration) is distinct from 'object' or octet_length(configuration::text) > 48000
      or jsonb_typeof(configuration -> 'due_date_rule') is distinct from 'object'
      or jsonb_typeof(configuration -> 'applicability_rule') is distinct from 'object'
      or jsonb_typeof(configuration -> 'trigger_rule') is distinct from 'object'
      or jsonb_typeof(configuration -> 'evidence_requirements') is distinct from 'array' then
      raise sqlstate 'PT400' using message = 'Invalid rule configuration';
    end if;
    if exists (
      select 1 from jsonb_array_elements(configuration -> 'evidence_requirements') as item(value)
      where jsonb_typeof(item.value) <> 'object'
        or jsonb_typeof(item.value -> 'code') is distinct from 'string'
        or item.value ->> 'code' !~ '^[a-z][a-z0-9_]*$'
        or jsonb_typeof(item.value -> 'required') is distinct from 'boolean'
    ) or exists (
      select 1 from jsonb_array_elements(configuration -> 'evidence_requirements') as item(value)
      group by item.value ->> 'code' having count(*) > 1
    ) then
      raise sqlstate 'PT400' using message = 'Use unique evidence codes with a boolean required flag';
    end if;
    if operation = 'submit' and configuration -> 'evidence_requirements' = '[]'::jsonb then
      raise sqlstate 'PT400' using message = 'Set the evidence requirements before submitting for review';
    end if;
    update compliance_library.obligation_versions
    set effective_from = nullif(configuration ->> 'effective_from', '')::date,
        risk = nullif(configuration ->> 'risk', ''),
        owner_role = btrim(configuration ->> 'owner_role'),
        due_date_rule = configuration -> 'due_date_rule',
        applicability_rule = configuration -> 'applicability_rule',
        trigger_rule = configuration -> 'trigger_rule',
        evidence_requirements = configuration -> 'evidence_requirements',
        status = case when operation = 'submit' then 'in_review' else target.status end,
        return_note = case when operation = 'submit' then null else target.return_note end
    where id = target.id;
  elsif operation = 'return' then
    review_note := nullif(btrim(review_note, E' \t\r\n'), '');
    if review_note is null or char_length(review_note) > 2000 then
      raise sqlstate 'PT400' using message = 'Enter a reason for returning the draft';
    end if;
    update compliance_library.obligation_versions set status = 'draft', return_note = review_note where id = target.id;
  else
    update compliance_library.obligation_versions set status = 'published', reviewed_by = actor where id = target.id;
  end if;
  return true;
exception
  when check_violation or not_null_violation or invalid_datetime_format or datetime_field_overflow then
    raise sqlstate 'PT400' using message = 'Confirm the effective date, risk, owner and required rule fields';
  when unique_violation then
    raise sqlstate 'PT409' using message = 'A rule version is already published for this effective date';
end;
$$;

revoke all on function compliance_library.can_manage_catalogue(),
  public.list_obligation_catalogue(), public.import_paye_pilot_draft(),
  public.change_obligation_rule(uuid, timestamptz, text, jsonb, text)
from public, anon, authenticated, service_role;
grant execute on function public.list_obligation_catalogue(), public.import_paye_pilot_draft(),
  public.change_obligation_rule(uuid, timestamptz, text, jsonb, text) to authenticated;
