alter table compliance_work.workspace_document_types add column reference_section text,
  add column is_active boolean not null default true;

-- Categories are drawn from the compliance reference and its minimum evidence list.
-- Scheduling dates are selected by each firm.
update compliance_work.workspace_document_types t set reference_section = case
  when t.template_key = 'business_license' then 'Permits and premises'
  else 'Tax and KRA'
end
where t.template_key in ('business_license', 'paye_payroll', 'paye_return', 'paye_receipt');

insert into compliance_work.workspace_document_types (name, metadata, reference_section) values
  ('PAYE Reconciliation', 'period', 'Tax and KRA'),
  ('P9 Certificate', 'period', 'Tax and KRA'),
  ('VAT Return', 'period', 'Tax and KRA'),
  ('VAT Sales and Purchases Schedule', 'period', 'Tax and KRA'),
  ('VAT and eTIMS Reconciliation', 'period', 'Tax and KRA'),
  ('VAT Payment Receipt', 'period', 'Tax and KRA'),
  ('Corporate Income Tax Return', 'period', 'Tax and KRA'),
  ('Corporate Income Tax Computation', 'period', 'Tax and KRA'),
  ('Tax Supporting Schedules', 'period', 'Tax and KRA'),
  ('Instalment Tax Computation', 'period', 'Tax and KRA'),
  ('Instalment and Balance of Tax Payment Evidence', 'period', 'Tax and KRA'),
  ('Withholding Income Tax Return', 'period', 'Tax and KRA'),
  ('Withholding Tax Certificate', 'period', 'Tax and KRA'),
  ('Withholding Tax Reconciliation', 'period', 'Tax and KRA'),
  ('Withholding VAT Return', 'period', 'Tax and KRA'),
  ('Withholding VAT Certificate', 'period', 'Tax and KRA'),
  ('Withholding VAT Credit Reconciliation', 'period', 'Tax and KRA'),
  ('KRA Filing Acknowledgement', 'period', 'Tax and KRA'),
  ('KRA Audit Matrix', 'none', 'Tax and KRA'),
  ('Tax Compliance Letter', 'none', 'Tax and KRA'),
  ('Tax Compliance Certificate', 'expiry', 'Tax and KRA'),
  ('Transfer Pricing Documentation', 'period', 'Tax and KRA'),
  ('Tax Residence Certificate', 'none', 'Tax and KRA'),
  ('Tax Exemption Certificate', 'none', 'Tax and KRA'),
  ('Turnover Tax Return', 'period', 'Tax and KRA'),
  ('Rental Income Return and Schedule', 'period', 'Tax and KRA'),
  ('Capital Gains Tax Computation', 'none', 'Tax and KRA'),
  ('Excise Return and Payment Evidence', 'period', 'Tax and KRA'),
  ('Excise Stamp and Stock Reconciliation', 'period', 'Tax and KRA'),
  ('SHA Contribution Schedule', 'period', 'Payroll deductions'),
  ('SHA Remittance Evidence', 'period', 'Payroll deductions'),
  ('NSSF Contribution Schedule', 'period', 'Payroll deductions'),
  ('NSSF Remittance Evidence', 'period', 'Payroll deductions'),
  ('NITA Levy Schedule', 'period', 'Payroll deductions'),
  ('NITA Payment Evidence', 'period', 'Payroll deductions'),
  ('Affordable Housing Levy Schedule', 'period', 'Payroll deductions'),
  ('Affordable Housing Levy Payment Evidence', 'period', 'Payroll deductions'),
  ('Employment Authority Return', 'period', 'Payroll deductions'),
  ('BRS Annual Return and Acknowledgement', 'period', 'Company records'),
  ('CR12 Official Search', 'none', 'Company records'),
  ('Beneficial Ownership Register', 'none', 'Company records'),
  ('Beneficial Ownership Filing', 'none', 'Company records'),
  ('Share Capital Instruments and Filings', 'none', 'Company records'),
  ('Charge Instrument and Registration', 'none', 'Company records'),
  ('Audited Financial Statements', 'period', 'Financial records'),
  ('Trial Balance', 'period', 'Financial records'),
  ('Management Accounts', 'period', 'Financial records'),
  ('General Ledger and Source Records', 'period', 'Financial records'),
  ('Management Letter and Action Tracker', 'period', 'Financial records'),
  ('Contracts and Lease Agreements', 'none', 'Company records'),
  ('Bank Covenant Reporting Pack', 'period', 'Financial records'),
  ('ODPC Registration Certificate', 'expiry', 'Data protection'),
  ('ODPC Renewal Acknowledgement', 'none', 'Data protection'),
  ('Privacy Notices and Consent Records', 'none', 'Data protection'),
  ('County Single Business Permit', 'expiry', 'Permits and premises'),
  ('Fire Clearance Certificate and Inspection Report', 'none', 'Permits and premises'),
  ('Public Health Approval and Inspection Evidence', 'none', 'Permits and premises'),
  ('Signage and Outdoor Advertising Permit', 'expiry', 'Permits and premises'),
  ('Food Handler Medical Certificate', 'expiry', 'Permits and premises'),
  ('Liquor Licence and Renewal', 'expiry', 'Permits and premises'),
  ('Land Rates and Rent Clearance', 'none', 'Permits and premises'),
  ('Planning and Building Approval', 'none', 'Permits and premises'),
  ('Occupation and Building Use Certificate', 'none', 'Permits and premises'),
  ('Work Permit or Pass', 'expiry', 'Permits and premises'),
  ('Workplace Registration Certificate', 'none', 'Safety and environment'),
  ('Occupational Safety Audit and Action Plan', 'none', 'Safety and environment'),
  ('WIBA Insurance Policy and Premium Receipt', 'expiry', 'Safety and environment'),
  ('Environmental Assessment and Project Licence', 'none', 'Safety and environment'),
  ('Environmental Audit and Corrective Actions', 'none', 'Safety and environment')
on conflict (firm_id, lower(name)) do update set reference_section = excluded.reference_section
where compliance_work.workspace_document_types.reference_section is null;

create table compliance_work.firm_file_groups (
  id uuid primary key,
  firm_id uuid not null references public.organisations(id),
  engagement_id uuid not null references public.client_engagements(id),
  created_by uuid not null references auth.users(id),
  name text not null check (char_length(btrim(name)) between 1 and 140),
  created_at timestamptz not null default now(),
  revision integer not null default 0
);
create index firm_file_groups_by_firm on compliance_work.firm_file_groups(firm_id, engagement_id);

create table compliance_work.firm_file_group_versions (
  group_id uuid not null references compliance_work.firm_file_groups(id) on delete cascade,
  version_id uuid not null references compliance_work.document_versions(id),
  primary key (group_id, version_id)
);

create table compliance_work.firm_request_schedules (
  id uuid primary key,
  scope_id uuid not null references public.client_engagement_scopes(id),
  requested_by uuid not null references auth.users(id),
  name text not null check (char_length(btrim(name)) between 1 and 140),
  instructions text not null check (char_length(btrim(instructions)) between 1 and 2000),
  first_due_on date not null check (first_due_on between date '1900-01-01' and date '9999-12-31'),
  cadence_months integer not null check (cadence_months in (1, 3, 6, 12)),
  lead_days integer not null check (lead_days between 0 and 31),
  next_occurrence integer not null default 0 check (next_occurrence >= 0),
  paused boolean not null default false
);
create index firm_request_schedules_by_scope on compliance_work.firm_request_schedules(scope_id);

create table compliance_work.firm_request_schedule_types (
  schedule_id uuid not null references compliance_work.firm_request_schedules(id) on delete cascade,
  type_id uuid not null references compliance_work.workspace_document_types(id),
  primary key (schedule_id, type_id)
);

alter table compliance_work.firm_file_groups enable row level security;
alter table compliance_work.firm_file_group_versions enable row level security;
alter table compliance_work.firm_request_schedules enable row level security;
alter table compliance_work.firm_request_schedule_types enable row level security;
revoke all on compliance_work.firm_file_groups, compliance_work.firm_file_group_versions,
  compliance_work.firm_request_schedules, compliance_work.firm_request_schedule_types
  from public, anon, authenticated, service_role;

create function compliance_work.firm_operations_member(firm uuid, actor uuid)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select from public.memberships m where m.organisation_id = firm and m.user_id = actor
      and m.role = 'firm_partner_owner' and m.revoked_at is null
  );
$$;

create function compliance_work.firm_file_group_version_visible(firm uuid, engagement uuid, actor uuid, version uuid)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select from compliance_work.document_versions v where v.id = version and v.uploaded_at is not null
      and compliance_work.portal_document_visible(actor, firm, engagement, v.document_id)
  );
$$;

create function compliance_work.firm_schedule_due(anchor date, cadence integer, occurrence integer)
returns date language sql immutable strict set search_path = '' as $$
  -- Calculate from the original anchor each time to preserve month-end dates.
  select (anchor + make_interval(months => cadence * occurrence))::date;
$$;

create function compliance_work.generate_firm_scheduled_requests(run_on date, only_schedule uuid default null)
returns integer language plpgsql set search_path = '' as $$
declare
  schedule compliance_work.firm_request_schedules;
  scope public.client_engagement_scopes;
  document_type compliance_work.workspace_document_types;
  deadline date;
  batch_count integer;
  created integer := 0;
begin
  for schedule in
    select s.* from compliance_work.firm_request_schedules s
    join public.client_engagement_scopes scoped on scoped.id = s.scope_id
    where not s.paused and (only_schedule is null or s.id = only_schedule)
      and compliance_work.firm_schedule_due(s.first_due_on, s.cadence_months, s.next_occurrence) - s.lead_days <= run_on
      and compliance_work.has_file_permission(scoped.id, s.requested_by, 'request')
    order by s.id for update of s skip locked
  loop
    select * into strict scope from public.client_engagement_scopes scoped where scoped.id = schedule.scope_id;
    -- One occurrence per schedule per run. The row lock and transaction make each batch atomic.
    deadline := compliance_work.firm_schedule_due(schedule.first_due_on, schedule.cadence_months, schedule.next_occurrence);
    begin
      batch_count := 0;
      for document_type in
        select t.* from compliance_work.firm_request_schedule_types line
        join compliance_work.workspace_document_types t on t.id = line.type_id
        where line.schedule_id = schedule.id and t.is_active order by t.id for share of t
      loop
        perform public.create_typed_document_request(schedule.requested_by, scope.firm_organisation_id,
          scope.engagement_id, scope.legal_entity_id, gen_random_uuid(), schedule.instructions, deadline,
          document_type.name, null, 'medium', false, document_type.id, null);
        batch_count := batch_count + 1;
      end loop;
      update compliance_work.firm_request_schedules s
        set next_occurrence = s.next_occurrence + 1 where s.id = schedule.id;
      created := created + batch_count;
    exception when sqlstate 'PT403' or sqlstate 'PT404' then
      -- An assignment may have ended after the schedule was selected.
      if only_schedule is not null then raise; end if;
    end;
  end loop;
  return created;
end;
$$;

create function public.read_firm_document_operations(workspace_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare actor uuid := auth.uid();
begin
  if not compliance_work.firm_operations_member(workspace_id, actor) then
    raise sqlstate 'PT403' using message = 'Firm document operations are unavailable';
  end if;
  return jsonb_build_object(
    'reference_types', coalesce((
      select jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'section', t.reference_section, 'is_active', t.is_active)
        order by t.reference_section, t.name)
      from compliance_work.workspace_document_types t where t.firm_id is null and t.reference_section is not null
    ), '[]'),
    'groups', coalesce((
      select jsonb_agg(jsonb_build_object('id', g.id, 'name', g.name, 'engagement_id', g.engagement_id,
        'revision', g.revision, 'can_edit', g.created_by = actor and files.can_see_all, 'files', files.items)
        order by g.created_at desc, g.id)
      from compliance_work.firm_file_groups g
      cross join lateral (
        select coalesce(jsonb_agg(jsonb_build_object('version_id', v.id, 'document_id', v.document_id,
          'filename', v.original_filename) order by v.original_filename, v.id) filter (where visible.allowed), '[]') as items,
          coalesce(bool_and(visible.allowed), false) as can_see_all
        from compliance_work.firm_file_group_versions f
        join compliance_work.document_versions v on v.id = f.version_id
        cross join lateral (select compliance_work.firm_file_group_version_visible(workspace_id, g.engagement_id, actor, v.id) as allowed) visible
        where f.group_id = g.id
      ) files
      where g.firm_id = workspace_id and jsonb_array_length(files.items) > 0
    ), '[]'),
    'schedules', coalesce((
      select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'engagement_id', scope.engagement_id,
        'entity_name', entity.name, 'paused', s.paused, 'cadence_months', s.cadence_months,
        'lead_days', s.lead_days, 'can_manage', s.requested_by = actor,
        'next_due_on', compliance_work.firm_schedule_due(s.first_due_on, s.cadence_months, s.next_occurrence),
        'types', (select jsonb_agg(t.name order by t.name) from compliance_work.firm_request_schedule_types line
          join compliance_work.workspace_document_types t on t.id = line.type_id where line.schedule_id = s.id))
        order by compliance_work.firm_schedule_due(s.first_due_on, s.cadence_months, s.next_occurrence), s.id)
      from compliance_work.firm_request_schedules s
      join public.client_engagement_scopes scope on scope.id = s.scope_id
      join public.legal_entities entity on entity.id = scope.legal_entity_id
      where scope.firm_organisation_id = workspace_id
        and compliance_work.has_file_permission(scope.id, actor, 'request')
    ), '[]')
  );
end;
$$;

create function public.change_firm_document_operations(workspace_id uuid, operation text, input jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  target_id uuid := (input ->> 'id')::uuid;
  engagement uuid := (input ->> 'engagement_id')::uuid;
  requested_name text := btrim(input ->> 'name');
  group_row compliance_work.firm_file_groups;
  schedule compliance_work.firm_request_schedules;
  scope public.client_engagement_scopes;
  selected_ids uuid[];
  first_due date;
  cadence integer;
  lead integer;
  schedule_instructions text;
  run_on date := (statement_timestamp() at time zone 'Africa/Nairobi')::date;
begin
  if not compliance_work.firm_operations_member(workspace_id, actor) then
    raise sqlstate 'PT403' using message = 'Firm document operations are unavailable';
  end if;
  if target_id is null or jsonb_typeof(input) is distinct from 'object' or octet_length(input::text) > 16000 then
    raise sqlstate 'PT400' using message = 'Invalid firm document operation';
  end if;

  case operation
    when 'save_group' then
      if requested_name is null or char_length(requested_name) not between 1 and 140
        or jsonb_typeof(input -> 'version_ids') is distinct from 'array' then
        raise sqlstate 'PT400' using message = 'Enter a group name and choose files';
      end if;
      select array_agg(distinct item::uuid order by item::uuid) into selected_ids from jsonb_array_elements_text(input -> 'version_ids') as versions(item);
      if coalesce(cardinality(selected_ids), 0) not between 1 and 50 or engagement is null then
        raise sqlstate 'PT400' using message = 'Choose up to 50 files for one engagement';
      end if;
      if exists (select from unnest(selected_ids) v(id)
        where not compliance_work.firm_file_group_version_visible(workspace_id, engagement, actor, v.id)) then
        raise sqlstate 'PT404' using message = 'A selected file is unavailable';
      end if;
      insert into compliance_work.firm_file_groups (id, firm_id, engagement_id, created_by, name)
        values (target_id, workspace_id, engagement, actor, requested_name) on conflict (id) do nothing;
      if not found then
        select * into group_row from compliance_work.firm_file_groups g
          where g.id = target_id and g.firm_id = workspace_id and g.engagement_id = engagement and g.created_by = actor for update;
        if not found or exists (select from compliance_work.firm_file_group_versions f where f.group_id = target_id
          and not compliance_work.firm_file_group_version_visible(workspace_id, engagement, actor, f.version_id)) then
          raise sqlstate 'PT404' using message = 'File group unavailable';
        end if;
        if group_row.name = requested_name and selected_ids = (select array_agg(f.version_id order by f.version_id)
          from compliance_work.firm_file_group_versions f where f.group_id = target_id) then
          return jsonb_build_object('id', target_id);
        end if;
        if group_row.revision is distinct from (input ->> 'revision')::integer then
          raise sqlstate 'PT409' using message = 'File group changed';
        end if;
        update compliance_work.firm_file_groups g set name = requested_name, revision = g.revision + 1 where g.id = target_id;
        delete from compliance_work.firm_file_group_versions f where f.group_id = target_id;
      end if;
      insert into compliance_work.firm_file_group_versions (group_id, version_id)
        select target_id, v.id from unnest(selected_ids) v(id);

    when 'create_schedule' then
      first_due := (input ->> 'first_due_on')::date;
      cadence := (input ->> 'cadence_months')::integer;
      lead := (input ->> 'lead_days')::integer;
      schedule_instructions := btrim(input ->> 'instructions');
      if requested_name is null or char_length(requested_name) not between 1 and 140
        or schedule_instructions is null or char_length(schedule_instructions) not between 1 and 2000
        or first_due is null or first_due > (run_on + interval '5 years')::date
        or cadence is null or cadence not in (1, 3, 6, 12) or lead is null or lead not between 0 and 31
        or jsonb_typeof(input -> 'type_ids') is distinct from 'array' then
        raise sqlstate 'PT400' using message = 'Enter valid request schedule details';
      end if;
      select scoped.* into scope from compliance_work.document_request_scopes(actor, workspace_id, engagement) scoped
        where engagement is not null and scoped.legal_entity_id = (input ->> 'entity_id')::uuid
          and compliance_work.has_file_permission(scoped.id, actor, 'request');
      if not found then raise sqlstate 'PT404' using message = 'Document requests are unavailable for this entity'; end if;
      if first_due < run_on and not exists (select from compliance_work.firm_request_schedules s
        where s.id = target_id and s.requested_by = actor and s.scope_id = scope.id) then
        raise sqlstate 'PT400' using message = 'Choose a first due date on or after today';
      end if;
      select array_agg(distinct item::uuid order by item::uuid) into selected_ids
        from jsonb_array_elements_text(input -> 'type_ids') as types(item);
      if coalesce(cardinality(selected_ids), 0) not between 1 and 20 or exists (
        select from unnest(selected_ids) selected(id) where not exists (
          select from compliance_work.workspace_document_types t where t.id = selected.id and t.is_active and (t.firm_id is null or t.firm_id = workspace_id)
        )
      ) then raise sqlstate 'PT400' using message = 'Choose up to 20 document types for this schedule'; end if;
      insert into compliance_work.firm_request_schedules
        (id, scope_id, requested_by, name, instructions, first_due_on, cadence_months, lead_days)
        values (target_id, scope.id, actor, requested_name, schedule_instructions, first_due, cadence, lead) on conflict (id) do nothing;
      if found then
        insert into compliance_work.firm_request_schedule_types (schedule_id, type_id)
          select target_id, t.id from unnest(selected_ids) t(id);
        perform compliance_work.generate_firm_scheduled_requests(run_on, target_id);
      elsif not exists (
        select from compliance_work.firm_request_schedules s where s.id = target_id and s.scope_id = scope.id
          and s.requested_by = actor and s.name = requested_name
          and s.instructions = schedule_instructions and s.first_due_on = first_due
          and s.cadence_months = cadence and s.lead_days = lead
          and selected_ids = (select array_agg(t.type_id order by t.type_id) from compliance_work.firm_request_schedule_types t where t.schedule_id = s.id)
      ) then raise sqlstate 'PT409' using message = 'Schedule identifier already used'; end if;

    when 'pause_schedule', 'resume_schedule' then
      select s.* into schedule from compliance_work.firm_request_schedules s
      join public.client_engagement_scopes scoped on scoped.id = s.scope_id
      where s.id = target_id and scoped.firm_organisation_id = workspace_id and s.requested_by = actor
        and compliance_work.has_file_permission(scoped.id, actor, 'request') for update of s;
      if not found then raise sqlstate 'PT404' using message = 'Request schedule unavailable'; end if;
      if operation = 'resume_schedule' and schedule.paused then
        while compliance_work.firm_schedule_due(schedule.first_due_on, schedule.cadence_months, schedule.next_occurrence) < run_on loop
          schedule.next_occurrence := schedule.next_occurrence + 1;
        end loop;
      end if;
      update compliance_work.firm_request_schedules s
        set paused = operation = 'pause_schedule', next_occurrence = schedule.next_occurrence where s.id = target_id;
      if operation = 'resume_schedule' and schedule.paused then
        perform compliance_work.generate_firm_scheduled_requests(run_on, target_id);
      end if;
    else raise sqlstate 'PT400' using message = 'Unknown firm document operation';
  end case;
  return jsonb_build_object('id', target_id);
exception when invalid_text_representation or invalid_datetime_format or datetime_field_overflow or numeric_value_out_of_range then
  raise sqlstate 'PT400' using message = 'Invalid firm document operation';
end;
$$;

revoke all on function compliance_work.firm_operations_member(uuid, uuid),
  compliance_work.firm_file_group_version_visible(uuid, uuid, uuid, uuid),
  compliance_work.firm_schedule_due(date, integer, integer),
  compliance_work.generate_firm_scheduled_requests(date, uuid),
  public.read_firm_document_operations(uuid), public.change_firm_document_operations(uuid, text, jsonb)
  from public, anon, authenticated, service_role;
grant execute on function public.read_firm_document_operations(uuid), public.change_firm_document_operations(uuid, text, jsonb)
  to authenticated;

select cron.schedule('ledgerly-firm-document-requests', '20 23 * * *',
  $$select compliance_work.generate_firm_scheduled_requests((statement_timestamp() at time zone 'Africa/Nairobi')::date);$$);
