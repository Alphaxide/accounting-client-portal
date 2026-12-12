begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(1);

do $$
declare
  client uuid := gen_random_uuid();
  firm uuid := gen_random_uuid();
  entity uuid := gen_random_uuid();
  engagement uuid := gen_random_uuid();
  scope uuid := gen_random_uuid();
  partner uuid := gen_random_uuid();
  unassigned uuid := gen_random_uuid();
  owner uuid := gen_random_uuid();
  administrator uuid := gen_random_uuid();
  group_id uuid := gen_random_uuid();
  schedule_id uuid := gen_random_uuid();
  vat uuid := (select id from compliance_work.workspace_document_types where firm_id is null and name = 'VAT Return');
  nssf uuid := (select id from compliance_work.workspace_document_types where firm_id is null and name = 'NSSF Contribution Schedule');
  firm_type uuid;
  run_on date := (statement_timestamp() at time zone 'Africa/Nairobi')::date;
  first_file compliance_work.document_versions;
  second_file compliance_work.document_versions;
  payload jsonb;
begin
  assert vat is not null and nssf is not null, 'Reference document types are seeded';
  insert into auth.users(id, email) values (partner, 'schedule-partner@example.invalid'),
    (owner, 'schedule-owner@example.invalid'), (unassigned, 'schedule-unassigned@example.invalid'),
    (administrator, 'catalog-admin@example.invalid');
  insert into public.platform_memberships(user_id) values (administrator);
  insert into public.organisations(id, kind, name) values (client, 'client', 'Schedule Client'), (firm, 'firm', 'Schedule Firm');
  insert into public.memberships(organisation_id, organisation_kind, user_id, role) values
    (client, 'client', owner, 'client_owner'), (firm, 'firm', partner, 'firm_partner_owner'),
    (firm, 'firm', unassigned, 'firm_partner_owner');
  insert into public.legal_entities(id, organisation_id, name) values (entity, client, 'Schedule Business');
  insert into compliance_work.workspace_document_types(firm_id, name, metadata)
    values (firm, 'Firm support evidence', 'none') returning id into firm_type;
  insert into public.client_engagements(id, client_organisation_id, firm_organisation_id, service_scope, status, starts_at, approved_at)
    values (engagement, client, firm, 'Quarterly compliance', 'approved', now() - interval '1 day', now() - interval '1 day');
  insert into public.client_engagement_scopes(id, engagement_id, client_organisation_id, firm_organisation_id, legal_entity_id, allows_document_review)
    values (scope, engagement, client, firm, entity, true);
  insert into public.client_engagement_assignments(scope_id, engagement_id, client_organisation_id, firm_organisation_id, user_id)
    values (scope, engagement, client, firm, partner);

  select * into first_file from compliance_work.register_document(client, entity, run_on - 30, run_on, 'vat.pdf', owner);
  select * into second_file from compliance_work.register_document(client, entity, run_on - 30, run_on, 'nssf.pdf', owner);
  insert into storage.objects(bucket_id, name, metadata)
    select 'compliance-evidence', v.object_key, '{"size":12,"mimetype":"application/pdf"}'
    from compliance_work.document_versions v where v.id in (first_file.id, second_file.id);
  update compliance_work.document_versions set uploaded_at = now(), size_bytes = 12, content_type = 'application/pdf'
    where id in (first_file.id, second_file.id);

  perform set_config('request.jwt.claim.sub', partner::text, true);
  payload := jsonb_build_object('id', group_id, 'engagement_id', engagement, 'revision', 0,
    'name', 'Q1 Filing Files', 'version_ids', jsonb_build_array(first_file.id, second_file.id));
  perform public.change_firm_document_operations(firm, 'save_group', payload);
  perform public.change_firm_document_operations(firm, 'save_group', payload);
  assert jsonb_array_length(public.read_firm_document_operations(firm) #> '{groups,0,files}') = 2,
    'Saving a group twice keeps two pinned versions';
  perform public.change_firm_document_operations(firm, 'save_group',
    payload || jsonb_build_object('version_ids', jsonb_build_array(second_file.id)));
  assert jsonb_array_length(public.read_firm_document_operations(firm) #> '{groups,0,files}') = 1,
    'Updating a group replaces its version links';
  assert (select count(*) from compliance_work.document_versions where id in (first_file.id, second_file.id)) = 2,
    'Updating a group preserves source files';

  payload := jsonb_build_object('id', schedule_id, 'engagement_id', engagement, 'entity_id', entity,
    'name', 'Quarterly returns', 'instructions', 'Upload the individual file for this period.',
    'first_due_on', run_on, 'cadence_months', 3, 'lead_days', 0, 'type_ids', jsonb_build_array(vat, nssf));
  perform public.change_firm_document_operations(firm, 'create_schedule', payload);
  perform public.change_firm_document_operations(firm, 'create_schedule', payload);
  assert (select count(*) from compliance_work.document_requests r where r.scope_id = scope and r.due_on = run_on) = 2,
    'A grouped occurrence produces exactly two separate requests';
  assert (select count(distinct r.document_type_id) from compliance_work.document_requests r where r.scope_id = scope) = 2,
    'Each request keeps its own document type';
  assert compliance_work.generate_firm_scheduled_requests(run_on) = 0, 'A repeated job does not duplicate requests';
  assert compliance_work.firm_schedule_due(date '2031-01-31', 1, 1) = date '2031-02-28'
    and compliance_work.firm_schedule_due(date '2031-01-31', 1, 2) = date '2031-03-31', 'The schedule preserves its month-end anchor';

  perform public.change_firm_document_operations(firm, 'pause_schedule', jsonb_build_object('id', schedule_id));
  assert compliance_work.generate_firm_scheduled_requests((run_on + interval '3 months')::date, schedule_id) = 0,
    'Paused schedules do not generate requests';
  perform public.change_firm_document_operations(firm, 'resume_schedule', jsonb_build_object('id', schedule_id));
  assert compliance_work.generate_firm_scheduled_requests((run_on + interval '3 months')::date, schedule_id) = 2,
    'A resumed schedule generates both requests on the next occurrence';

  perform public.change_document_type_status(firm, firm_type, false);
  assert public.read_document_type_settings(firm) @> jsonb_build_array(jsonb_build_object('id', firm_type, 'is_active', false)),
    'A firm can deactivate its own document type';
  begin
    perform public.change_document_type_status(null, vat, false);
    raise exception 'A firm partner changed a shared document type';
  exception when sqlstate 'PT403' then null;
  end;
  perform set_config('request.jwt.claim.sub', administrator::text, true);
  perform public.change_document_type_status(null, vat, false);
  assert public.read_document_type_settings(null) @> jsonb_build_array(jsonb_build_object('id', vat, 'is_active', false)),
    'The platform administrator can deactivate a shared type';

  perform set_config('request.jwt.claim.sub', partner::text, true);
  assert not public.list_portal_document_types(firm) @> jsonb_build_array(jsonb_build_object('id', vat)),
    'Inactive types are absent from new request choices';
  assert (select count(*) from compliance_work.document_requests r where r.scope_id = scope and r.document_type_id = vat) = 2,
    'Existing requests retain their classifications';
  begin
    perform public.create_typed_document_request(partner, firm, engagement, entity, gen_random_uuid(),
      'Send VAT evidence.', run_on, 'VAT evidence', null, 'medium', false, vat, null);
    raise exception 'A new request used an inactive document type';
  exception when sqlstate 'PT400' then null;
  end;
  assert compliance_work.generate_firm_scheduled_requests((run_on + interval '6 months')::date, schedule_id) = 1,
    'Scheduled requests skip only the inactive document type';
  perform set_config('request.jwt.claim.sub', administrator::text, true);
  perform public.change_document_type_status(null, vat, true);
  assert compliance_work.generate_firm_scheduled_requests((run_on + interval '9 months')::date, schedule_id) = 2,
    'A reactivated type returns to the next scheduled occurrence';

  perform set_config('request.jwt.claim.sub', unassigned::text, true);
  assert public.read_firm_document_operations(firm) -> 'groups' = '[]'::jsonb
    and public.read_firm_document_operations(firm) -> 'schedules' = '[]'::jsonb, 'Unassigned colleagues cannot see these records';
  perform set_config('request.jwt.claim.sub', owner::text, true);
  begin
    perform public.read_firm_document_operations(firm);
    raise exception 'A client read firm operations';
  exception when sqlstate 'PT403' then null;
  end;
end;
$$;

select pass('Firm file groups and recurring requests respect scope and preserve individual records');
select * from finish();
rollback;
