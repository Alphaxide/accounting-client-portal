create table compliance_work.paye_periods (
  period_id uuid primary key references compliance_work.obligation_instances (id),
  reconciliation jsonb,
  filing jsonb,
  return_note text
);

create table compliance_work.paye_evidence (
  period_id uuid not null references compliance_work.paye_periods (period_id),
  requirement_code text not null,
  version_id uuid not null references compliance_work.document_versions (id),
  linked_by uuid not null references auth.users (id),
  linked_at timestamptz not null default clock_timestamp(),
  primary key (period_id, requirement_code)
);

alter table compliance_work.paye_periods enable row level security;
alter table compliance_work.paye_evidence enable row level security;
revoke all on compliance_work.paye_periods, compliance_work.paye_evidence from public, anon, authenticated, service_role;

create function compliance_work.audit_paye_row()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into cms_audit.audit_logs (actor_user_id, actor_database_role, organisation_id, table_name, operation, before_state, after_state)
  select auth.uid(), coalesce(nullif(current_setting('role', true), 'none'), session_user::text),
    instance.organisation_id, tg_table_schema || '.' || tg_table_name, tg_op,
    case when tg_op = 'UPDATE' then to_jsonb(old) end, to_jsonb(new)
  from compliance_work.obligation_instances as instance where instance.id = new.period_id;
  return null;
end;
$$;

create trigger audit_paye_period after update on compliance_work.paye_periods
for each row when (old is distinct from new) execute function compliance_work.audit_paye_row();
create trigger audit_paye_evidence after insert or update on compliance_work.paye_evidence
for each row execute function compliance_work.audit_paye_row();

create function compliance_work.eligible_paye_documents(target compliance_work.obligation_instances)
returns setof compliance_work.document_versions
language sql stable set search_path = ''
as $$
  select version.* from compliance_work.documents as document
  join compliance_work.document_versions as version on version.document_id = document.id
  join compliance_work.document_reviews as review on review.version_id = version.id and review.decision = 'approved'
  where document.organisation_id = target.organisation_id and document.legal_entity_id = target.legal_entity_id
    and document.period_start = target.period_start and document.period_end = target.period_end
    and version.id = compliance_work.latest_uploaded_document_version(document.id)
    and version.scan_status = 'clean' and compliance_work.scanned_object_matches(version);
$$;

create function compliance_work.paye_evidence_ready(target compliance_work.obligation_instances, include_filing boolean)
returns boolean
language sql stable set search_path = ''
as $$
  select not exists (
    select 1 from compliance_library.obligation_versions as rule
    cross join lateral jsonb_array_elements(rule.evidence_requirements) as requirement(value)
    where rule.id = target.obligation_version_id and requirement.value @> '{"required":true}'
      and (include_filing or requirement.value ->> 'phase' is distinct from 'filing')
      and not exists (
        select 1 from compliance_work.paye_evidence as evidence
        join compliance_work.eligible_paye_documents(target) as version on version.id = evidence.version_id
        where evidence.period_id = target.id and evidence.requirement_code = requirement.value ->> 'code'
      )
  );
$$;

create function public.list_paye_periods(workspace_id uuid)
returns jsonb
language sql stable security definer set search_path = ''
as $$
  with entities as (
    select entity.id, entity.name from public.legal_entities as entity
    where entity.organisation_id = workspace_id
      and compliance_work.can_upload_client_document((select auth.uid()), workspace_id, entity.id)
  )
  select jsonb_build_object(
    'entities', coalesce((select jsonb_agg(to_jsonb(entity) order by entity.name, entity.id) from entities as entity), '[]'::jsonb),
    'periods', coalesce((
      select jsonb_agg(jsonb_build_object('id', instance.id, 'entity_name', entity.name,
        'period_start', instance.period_start, 'due_on', instance.due_on, 'status', instance.status)
        order by instance.period_start desc, entity.name, instance.id)
      from compliance_work.paye_periods as pilot
      join compliance_work.obligation_instances as instance on instance.id = pilot.period_id
      join entities as entity on entity.id = instance.legal_entity_id
    ), '[]'::jsonb)
  );
$$;

create function public.create_paye_period(workspace_id uuid, entity_id uuid, reporting_month date, applicability_confirmed boolean)
returns uuid
language plpgsql security definer set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  rule compliance_library.obligation_versions;
  last_day date;
  due_month date;
  due_on date;
  offset_months integer;
  due_day integer;
  existing uuid;
begin
  if not compliance_work.can_upload_client_document(actor, workspace_id, entity_id) then
    raise sqlstate 'PT404' using message = 'The legal entity is outside your PAYE scope';
  end if;
  if applicability_confirmed is not true or reporting_month is null or not isfinite(reporting_month)
    or reporting_month < date '1900-01-01' or reporting_month > date '9998-12-01'
    or extract(day from reporting_month) <> 1 then
    raise sqlstate 'PT400' using message = 'Select a reporting month and confirm the published applicability rule';
  end if;
  last_day := (reporting_month + interval '1 month')::date - 1;
  select instance.id into existing from compliance_work.obligation_instances as instance
  join compliance_work.paye_periods as pilot on pilot.period_id = instance.id
  where instance.organisation_id = workspace_id and instance.legal_entity_id = entity_id
    and instance.period_start = reporting_month and instance.period_end = last_day;
  if found then return existing; end if;

  select version.* into rule
  from compliance_library.obligation_versions as version
  join compliance_library.obligations as obligation on obligation.id = version.obligation_id
  where obligation.code = 'TAX-PAYE-001' and version.status = 'published' and version.effective_from <= reporting_month
  order by version.effective_from desc limit 1;
  if not found or rule.frequency <> 'monthly' then
    raise sqlstate 'PT409' using message = 'No monthly PAYE rule is published for this reporting month';
  end if;
  if rule.due_date_rule ->> 'month_offset' is null or rule.due_date_rule ->> 'month_offset' !~ '^[1-9][0-9]?$'
    or rule.due_date_rule ->> 'day' is null or rule.due_date_rule ->> 'day' !~ '^[1-9][0-9]?$'
    or rule.due_date_rule - array['month_offset','day','source'] <> '{}'::jsonb then
    raise sqlstate 'PT409' using message = 'The published PAYE due-date rule is not supported by this pilot';
  end if;
  offset_months := (rule.due_date_rule ->> 'month_offset')::integer;
  due_day := (rule.due_date_rule ->> 'day')::integer;
  if offset_months > 12 or due_day > 28 then
    raise sqlstate 'PT409' using message = 'The published PAYE due-date rule is outside the supported range';
  end if;
  due_month := (reporting_month + make_interval(months => offset_months))::date;
  due_on := due_month + due_day - 1;

  insert into compliance_work.obligation_instances (organisation_id, legal_entity_id, obligation_id, obligation_version_id,
    period_start, period_end, due_on, prepared_by)
  values (workspace_id, entity_id, rule.obligation_id, rule.id, reporting_month, last_day, due_on, actor)
  on conflict (organisation_id, legal_entity_id, site_id, obligation_id, period_start, period_end) do nothing
  returning id into existing;
  if found then
    insert into compliance_work.paye_periods (period_id) values (existing);
    return existing;
  end if;
  select instance.id into existing from compliance_work.obligation_instances as instance
  join compliance_work.paye_periods as pilot on pilot.period_id = instance.id
  where instance.organisation_id = workspace_id and instance.legal_entity_id = entity_id
    and instance.obligation_id = rule.obligation_id and instance.site_id is null
    and instance.period_start = reporting_month and instance.period_end = last_day;
  if not found then
    raise sqlstate 'PT409' using message = 'A periodic obligation already exists for this month';
  end if;
  return existing;
end;
$$;

create function public.read_paye_period(workspace_id uuid, instance_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  target compliance_work.obligation_instances;
  can_review boolean;
begin
  select instance.* into target from compliance_work.obligation_instances as instance
  join compliance_work.paye_periods as pilot on pilot.period_id = instance.id
  where instance.id = instance_id and instance.organisation_id = workspace_id
    and compliance_work.can_upload_client_document(actor, workspace_id, instance.legal_entity_id);
  if not found then raise sqlstate 'PT404' using message = 'PAYE period not found'; end if;
  can_review := compliance_work.can_review_client_document(actor, workspace_id, target.prepared_by);

  return (
    select jsonb_build_object('id', target.id, 'entity_name', entity.name, 'status', target.status,
      'period_start', target.period_start, 'period_end', target.period_end, 'due_on', target.due_on,
      'rule_version', rule.version, 'rule_source', rule.source_reference,
      'can_prepare', target.prepared_by = actor, 'can_review', can_review,
      'reconciliation', pilot.reconciliation, 'filing', pilot.filing, 'return_note', pilot.return_note,
      'requirements', coalesce((
        select jsonb_agg(jsonb_build_object(
          'code', requirement.value ->> 'code', 'label', coalesce(requirement.value ->> 'label', requirement.value ->> 'code'),
          'required', requirement.value -> 'required', 'phase', coalesce(requirement.value ->> 'phase', 'preparation'),
          'version_id', evidence.version_id, 'filename', linked.original_filename,
          'eligible', target.status = 'closed' or eligible.id is not null
        ) order by requirement.position)
        from jsonb_array_elements(rule.evidence_requirements) with ordinality as requirement(value, position)
        left join compliance_work.paye_evidence as evidence on evidence.period_id = target.id
          and evidence.requirement_code = requirement.value ->> 'code'
        left join compliance_work.document_versions as linked on linked.id = evidence.version_id
        left join compliance_work.eligible_paye_documents(target) as eligible on eligible.id = evidence.version_id
      ), '[]'::jsonb),
      'eligible_documents', case when target.prepared_by = actor and target.status in ('open','approved')
        then coalesce((
          select jsonb_agg(jsonb_build_object('id', version.id, 'filename', version.original_filename)
            order by version.original_filename, version.id)
          from compliance_work.eligible_paye_documents(target) as version
        ), '[]'::jsonb) else '[]'::jsonb end
    )
    from compliance_work.paye_periods as pilot
    join compliance_library.obligation_versions as rule on rule.id = target.obligation_version_id
    join public.legal_entities as entity on entity.id = target.legal_entity_id
    where pilot.period_id = target.id
  );
end;
$$;

create or replace function compliance_work.guard_obligation_instance()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    if new.status <> 'open' or new.evidence_revision <> 0 then
      raise exception 'A new obligation instance must start open' using errcode = '23514';
    end if;
    if not exists (
      select 1 from compliance_library.obligation_versions as published
      where published.id = new.obligation_version_id and published.obligation_id = new.obligation_id
        and published.status = 'published' and published.effective_from <= new.period_start
        and published.frequency in ('monthly', 'quarterly', 'annual', 'instalment')
        and not exists (
          select 1 from compliance_library.obligation_versions as newer
          where newer.obligation_id = published.obligation_id and newer.status = 'published'
            and newer.effective_from > published.effective_from and newer.effective_from <= new.period_start
        )
    ) then
      raise exception 'Use the published periodic rule effective for this period' using errcode = '23514';
    end if;
    if exists (
      select 1 from compliance_library.obligation_versions as version
      cross join lateral jsonb_array_elements(version.evidence_requirements) as item(value)
      where version.id = new.obligation_version_id
        and (
          jsonb_typeof(item.value) <> 'object'
          or jsonb_typeof(item.value -> 'code') is distinct from 'string'
          or item.value ->> 'code' !~ '^[a-z][a-z0-9_]*$'
          or jsonb_typeof(item.value -> 'required') is distinct from 'boolean'
        )
    ) then
      raise exception 'Evidence requirements need a code and a required flag' using errcode = '23514';
    end if;
    return new;
  end if;

  if new.evidence_revision is distinct from old.evidence_revision then
    if pg_trigger_depth() = 2 and new.evidence_revision = old.evidence_revision + 1
      and to_jsonb(new) - 'evidence_revision' = to_jsonb(old) - 'evidence_revision' then
      return new;
    end if;
    raise exception 'Evidence revision is maintained by the database' using errcode = '23514';
  end if;

  if to_jsonb(new) - array['status', 'approved_by'] <> to_jsonb(old) - array['status', 'approved_by'] then
    raise exception 'Obligation instance identity, rule and dates are immutable' using errcode = '23514';
  end if;

  if not (
    (old.status = 'open' and new.status = 'submitted')
    or (old.status = 'submitted' and new.status in ('open', 'approved'))
    or (old.status = 'approved' and new.status = 'open' and exists (
      select 1 from compliance_work.paye_periods as pilot where pilot.period_id = new.id
    ))
    or (old.status = 'approved' and new.status = 'closed' and new.approved_by is not distinct from old.approved_by)
  ) then
    raise exception 'Invalid obligation workflow transition' using errcode = '23514';
  end if;

  if exists (select 1 from compliance_work.paye_periods as pilot where pilot.period_id = new.id) then
    if new.status = 'closed' and (
      not compliance_work.paye_evidence_ready(old, true)
      or not exists (select 1 from compliance_work.paye_periods as pilot
        where pilot.period_id = new.id and pilot.reconciliation is not null and pilot.filing is not null)
    ) then
      raise exception 'Reconciliation, filing and current verified evidence are required for PAYE closure' using errcode = '23514';
    end if;
    return new;
  end if;

  if new.status = 'closed' and exists (
    select 1 from compliance_library.obligation_versions as version
    cross join lateral jsonb_array_elements(version.evidence_requirements) as item(value)
    where version.id = new.obligation_version_id and item.value @> '{"required":true}'
      and (
        select evidence.status from compliance_work.evidence_versions as evidence
        where evidence.obligation_instance_id = new.id and evidence.requirement_code = item.value ->> 'code'
        order by evidence.version desc limit 1
      ) is distinct from 'verified'
  ) then
    raise exception 'Required evidence must be verified before closing an obligation' using errcode = '23514';
  end if;
  return new;
end;
$$;

create function public.change_paye_period(workspace_id uuid, instance_id uuid, operation text, input jsonb)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  actor uuid := auth.uid();
  target compliance_work.obligation_instances;
  pilot compliance_work.paye_periods;
  requirement jsonb;
  evidence_id uuid;
  payroll_total numeric;
  return_total numeric;
  filed_on date;
  note text;
  reference text;
begin
  select instance.* into target from compliance_work.obligation_instances as instance
  join compliance_work.paye_periods as metadata on metadata.period_id = instance.id
  where instance.id = instance_id and instance.organisation_id = workspace_id
    and compliance_work.can_upload_client_document(actor, workspace_id, instance.legal_entity_id)
  for update of instance;
  if not found then raise sqlstate 'PT404' using message = 'PAYE period not found'; end if;

  if target.status = 'closed' then raise sqlstate 'PT409' using message = 'The PAYE period is closed'; end if;
  if operation in ('link', 'reconcile', 'submit', 'file') then
    if target.prepared_by <> actor then raise sqlstate 'PT403' using message = 'Only the preparer can take this action'; end if;
  elsif operation in ('return', 'approve', 'close') then
    if not compliance_work.can_review_client_document(actor, workspace_id, target.prepared_by) then
      raise sqlstate 'PT403' using message = 'A separate Client Owner must take this action';
    end if;
  else
    raise sqlstate 'PT400' using message = 'Invalid PAYE operation';
  end if;

  select * into pilot from compliance_work.paye_periods where period_id = target.id;
  if operation = 'link' then
    select entry.value into requirement from compliance_library.obligation_versions as rule
    cross join lateral jsonb_array_elements(rule.evidence_requirements) as entry(value)
    where rule.id = target.obligation_version_id and entry.value ->> 'code' = input ->> 'requirement_code';
    if not found then raise sqlstate 'PT400' using message = 'Unknown evidence requirement'; end if;
    if not (target.status = 'open' or (target.status = 'approved' and requirement ->> 'phase' is not distinct from 'filing')) then
      raise sqlstate 'PT409' using message = 'This evidence cannot be changed at the current stage';
    end if;

    evidence_id := (input ->> 'version_id')::uuid;
    -- Lock the document against concurrent upload confirmation and the scanned Storage row against replacement.
    perform 1 from compliance_work.document_versions as version
    join compliance_work.documents as document on document.id = version.document_id
    where version.id = evidence_id and document.organisation_id = workspace_id
      and document.legal_entity_id = target.legal_entity_id
      and document.period_start = target.period_start and document.period_end = target.period_end
    for share of document;
    if not found then raise sqlstate 'PT409' using message = 'Select a current, approved file for this entity and month'; end if;
    perform 1 from storage.objects as object
    join compliance_work.document_versions as version on version.object_key = object.name
    where version.id = evidence_id and object.bucket_id = 'compliance-evidence' for share of object;
    if not exists (select 1 from compliance_work.eligible_paye_documents(target) as version where version.id = evidence_id) then
      raise sqlstate 'PT409' using message = 'Select a current, approved file for this entity and month';
    end if;
    insert into compliance_work.paye_evidence as evidence (period_id, requirement_code, version_id, linked_by)
      values (target.id, requirement ->> 'code', evidence_id, actor)
      on conflict (period_id, requirement_code) do update
      set version_id = excluded.version_id, linked_by = excluded.linked_by, linked_at = excluded.linked_at
      where evidence.version_id <> excluded.version_id;
    if found and requirement ->> 'phase' is distinct from 'filing' then
      update compliance_work.paye_periods set reconciliation = null where period_id = target.id and reconciliation is not null;
    end if;
  elsif operation = 'reconcile' then
    if target.status <> 'open' then raise sqlstate 'PT409' using message = 'Open the period before reconciling'; end if;
    note := nullif(btrim(input ->> 'note'), '');
    if note is null or char_length(note) > 2000
      or (input ->> 'payroll_total') is null or input ->> 'payroll_total' !~ '^[0-9]{1,14}(\.[0-9]{1,2})?$'
      or (input ->> 'return_total') is null or input ->> 'return_total' !~ '^[0-9]{1,14}(\.[0-9]{1,2})?$' then
      raise sqlstate 'PT400' using message = 'Enter the reconciliation totals and a note';
    end if;
    payroll_total := (input ->> 'payroll_total')::numeric;
    return_total := (input ->> 'return_total')::numeric;
    if payroll_total <> return_total then raise sqlstate 'PT409' using message = 'Resolve the differences before saving reconciliation'; end if;
    update compliance_work.paye_periods
    set reconciliation = jsonb_build_object('payroll_total', payroll_total::text, 'return_total', return_total::text,
      'note', note, 'recorded_by', actor, 'recorded_at', clock_timestamp())
    where period_id = target.id;
  elsif operation = 'return' then
    if target.status not in ('submitted', 'approved') then raise sqlstate 'PT409' using message = 'This period cannot be returned'; end if;
    note := nullif(btrim(input ->> 'note'), '');
    if note is null or char_length(note) > 2000 then raise sqlstate 'PT400' using message = 'Enter why the period was returned'; end if;
    update compliance_work.paye_periods set return_note = note, reconciliation = null, filing = null where period_id = target.id;
    update compliance_work.obligation_instances set status = 'open', approved_by = null where id = target.id;
  elsif operation = 'file' then
    if target.status <> 'approved' then raise sqlstate 'PT409' using message = 'Approve the period before recording filing'; end if;
    reference := nullif(btrim(input ->> 'reference'), '');
    filed_on := (input ->> 'filed_on')::date;
    if reference is null or char_length(reference) > 255 or filed_on is null or not isfinite(filed_on)
      or filed_on < target.period_end or filed_on > (clock_timestamp() at time zone 'Africa/Nairobi')::date then
      raise sqlstate 'PT400' using message = 'Enter a filing reference and an actual filing date for the period';
    end if;
    update compliance_work.paye_periods
    set filing = jsonb_build_object('reference', reference, 'filed_on', filed_on, 'recorded_by', actor, 'recorded_at', clock_timestamp())
    where period_id = target.id;
  else
    if not (
      (operation = 'submit' and target.status = 'open')
      or (operation = 'approve' and target.status = 'submitted')
      or (operation = 'close' and target.status = 'approved')
    ) then raise sqlstate 'PT409' using message = 'The period is not ready for this action'; end if;

    perform 1 from compliance_work.documents as document
    where document.id in (
      select version.document_id from compliance_work.paye_evidence as evidence
      join compliance_work.document_versions as version on version.id = evidence.version_id
      where evidence.period_id = target.id
    ) order by document.id for share;
    perform 1 from storage.objects as object
    where object.bucket_id = 'compliance-evidence' and object.name in (
      select version.object_key from compliance_work.paye_evidence as evidence
      join compliance_work.document_versions as version on version.id = evidence.version_id
      where evidence.period_id = target.id
    ) order by object.name for share;
    if pilot.reconciliation is null or not compliance_work.paye_evidence_ready(target, operation = 'close') then
      raise sqlstate 'PT409' using message = 'Reconciliation and current approved evidence are required';
    end if;
    if operation = 'close' and pilot.filing is null then
      raise sqlstate 'PT409' using message = 'Record the filing before closing the period';
    end if;
    if operation = 'submit' then
      update compliance_work.paye_periods set return_note = null where period_id = target.id;
    end if;
    update compliance_work.obligation_instances
    set status = case operation when 'submit' then 'submitted' when 'approve' then 'approved' else 'closed' end,
      approved_by = case when operation = 'approve' then actor else target.approved_by end
    where id = target.id;
  end if;
  return true;
exception
  when invalid_text_representation or invalid_datetime_format or datetime_field_overflow then
    raise sqlstate 'PT400' using message = 'Check the PAYE form values';
end;
$$;

revoke all on function compliance_work.audit_paye_row(), compliance_work.eligible_paye_documents(compliance_work.obligation_instances),
  compliance_work.paye_evidence_ready(compliance_work.obligation_instances, boolean),
  public.list_paye_periods(uuid), public.create_paye_period(uuid, uuid, date, boolean),
  public.read_paye_period(uuid, uuid), public.change_paye_period(uuid, uuid, text, jsonb)
from public, anon, authenticated, service_role;
grant execute on function public.list_paye_periods(uuid), public.create_paye_period(uuid, uuid, date, boolean),
  public.read_paye_period(uuid, uuid), public.change_paye_period(uuid, uuid, text, jsonb) to authenticated;
