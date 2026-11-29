begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(26);

insert into auth.users (id, email) values
  ('10000000-0000-4000-8000-000000000001', 'owner@example.invalid'),
  ('10000000-0000-4000-8000-000000000002', 'partner@example.invalid'),
  ('10000000-0000-4000-8000-000000000003', 'admin@example.invalid'),
  ('10000000-0000-4000-8000-000000000004', 'other-partner@example.invalid');
insert into public.platform_memberships (user_id) values ('10000000-0000-4000-8000-000000000003');
insert into public.organisations (id, kind, name) values
  ('20000000-0000-4000-8000-000000000001', 'firm', 'Assigned firm'),
  ('20000000-0000-4000-8000-000000000002', 'firm', 'Other firm');
insert into public.memberships (organisation_id, organisation_kind, user_id, role) values
  ('20000000-0000-4000-8000-000000000001', 'firm', '10000000-0000-4000-8000-000000000002', 'firm_partner_owner'),
  ('20000000-0000-4000-8000-000000000002', 'firm', '10000000-0000-4000-8000-000000000004', 'firm_partner_owner');

create temp table scenario (state jsonb) on commit drop;
grant select, insert on scenario to authenticated;
prepare onboarding as select onboard_portal_client('{
  "id":"30000000-0000-4000-8000-000000000001",
  "firm_id":"20000000-0000-4000-8000-000000000001",
  "partner_id":"10000000-0000-4000-8000-000000000002",
  "client_name":"Client", "entity_name":"Client Ltd", "email":"owner@example.invalid", "service_scope":"PAYE"
}');
set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000002';
select throws_ok('execute onboarding', 'PT403', null, 'Onboarding requires a platform administrator');
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000003';
select lives_ok('execute onboarding', 'A platform administrator can onboard a client');
insert into scenario
select onboard_portal_client('{
  "id":"30000000-0000-4000-8000-000000000001",
  "firm_id":"20000000-0000-4000-8000-000000000001",
  "partner_id":"10000000-0000-4000-8000-000000000002",
  "client_name":"Client", "entity_name":"Client Ltd", "email":"owner@example.invalid", "service_scope":"PAYE"
}');
reset role;
select is((select count(*) from public.organisations where kind = 'client'), 1::bigint, 'Retry preserves the original client');
select is((select status from public.client_engagements where id = (select (state->>'engagement_id')::uuid from scenario)),
  'approved', 'Onboarding activates the assigned engagement');

prepare objective_action(text, jsonb) as select change_objective_workspaces(
  '20000000-0000-4000-8000-000000000001', $1,
  $2 || '{"id":"30000000-0000-4000-8000-000000000002"}'::jsonb
);
prepare open_paye as select change_objective_workspaces(
  '20000000-0000-4000-8000-000000000001', 'create',
  state || jsonb_build_object('id', '30000000-0000-4000-8000-000000000002',
    'title', 'April PAYE', 'template', 'paye', 'period_start', '2030-04-01', 'period_end', '2030-04-30')
) from scenario;
prepare read_objectives as select read_objective_workspaces('20000000-0000-4000-8000-000000000001');
set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000004';
select throws_ok('execute open_paye', 'PT404', null, 'Another firm cannot open a workspace for this client');
select throws_ok('execute read_objectives', 'PT404', null, 'Another firm cannot read workspaces for this firm');
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000002';
select lives_ok('execute open_paye', 'Assigned partner can create a PAYE workspace');
select is(jsonb_array_length(read_objective_workspaces('20000000-0000-4000-8000-000000000001')
  #> '{objectives,0,items}'), 3, 'PAYE checklist includes the two inputs and receipt');
select lives_ok($$ execute objective_action('create_type', '{"name":"Trading Permit","metadata":"expiry"}') $$,
  'Firm can create a reusable permit file type');
select throws_ok($$ execute objective_action('create_type', '{"name":"trading permit","metadata":"expiry"}') $$,
  'PT409', null, 'Document type names are unique within a firm');
select throws_ok($$ execute objective_action('complete', '{}') $$, 'PT409', null, 'Missing evidence prevents completion');
reset role;

create temp table items on commit drop as
select i.id, t.template_key, null::uuid as request_id
from compliance_work.objective_workspace_items as i
join compliance_work.workspace_document_types as t on t.id = i.type_id
where i.objective_id = '30000000-0000-4000-8000-000000000002';
grant select, update on items to authenticated;
set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000002';
update items set request_id = (change_objective_workspaces('20000000-0000-4000-8000-000000000001', 'request',
  jsonb_build_object('id', '30000000-0000-4000-8000-000000000002', 'item_id', items.id,
    'instructions', 'Please upload the April payroll register.')) ->> 'id')::uuid where template_key = 'paye_payroll';
reset role;
select is(list_document_requests('10000000-0000-4000-8000-000000000001',
  (select (state->>'client_id')::uuid from scenario), null) #>> '{requests,0,workspace_period_end}',
  '2030-04-30', 'The existing client request contains the workspace reporting period');

create temp table evidence on commit drop as
select items.id as item_id, items.template_key, registered.id as version_id, registered.document_id, registered.object_key
from items cross join scenario cross join lateral compliance_work.register_document(
  (state->>'client_id')::uuid, (state->>'entity_id')::uuid, '2030-04-01', '2030-04-30', template_key || '.csv',
  '10000000-0000-4000-8000-000000000001'
) as registered;
grant select on evidence to authenticated;
insert into storage.objects (bucket_id, name, metadata)
select 'compliance-evidence', object_key, '{"size":12,"mimetype":"text/csv"}' from evidence;
update compliance_work.document_versions as version
set uploaded_at = clock_timestamp(), size_bytes = 12, content_type = 'text/csv',
  scan_status = 'clean', scan_object_id = object.id, scan_object_version = object.version
from evidence join storage.objects as object on object.name = evidence.object_key where version.id = evidence.version_id;
insert into compliance_work.document_request_files (document_id, request_id)
select evidence.document_id, items.request_id from evidence join items on items.id = evidence.item_id where items.request_id is not null;
select is(read_portal_document_timeline('10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001',
  (select (state->>'engagement_id')::uuid from scenario), (select document_id from evidence where template_key = 'paye_payroll'))
  #>> '{workspace_submissions,0,action}', 'submitted', 'The document timeline records its workspace request');

set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000002';
select is((select count(*) from evidence where change_objective_workspaces(
  '20000000-0000-4000-8000-000000000001', 'link', jsonb_build_object('id', '30000000-0000-4000-8000-000000000002',
    'item_id', item_id, 'version_id', version_id)) is not null), 3::bigint, 'All three exact file versions can be linked');
select throws_ok($$ execute objective_action('complete', '{}') $$, 'PT409', null, 'Unreviewed evidence prevents completion');
reset role;
select review_firm_document('10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001',
  (select (state->>'engagement_id')::uuid from scenario), version_id, 'approved', null) from evidence;
set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000002';
select lives_ok($$ execute objective_action('complete', '{}') $$, 'Approved evidence and output complete the workspace');
select throws_ok($$
  select change_objective_workspaces('20000000-0000-4000-8000-000000000001', 'unlink',
    jsonb_build_object('id', '30000000-0000-4000-8000-000000000002', 'item_id', id))
  from items where template_key = 'paye_payroll'
$$, 'PT409', null, 'Completed evidence is read-only');
reset role;
create temp table replacement on commit drop as
select id, document_id from compliance_work.register_document_replacement(
  (select (state->>'client_id')::uuid from scenario),
  (select document_id from evidence where template_key = 'paye_payroll'),
  (select version_id from evidence where template_key = 'paye_payroll'),
  'replacement.csv', '10000000-0000-4000-8000-000000000001');
update compliance_work.document_versions as version set uploaded_at = clock_timestamp(),
  size_bytes = 12, content_type = 'text/csv' from replacement where version.id = replacement.id;
select is(compliance_work.latest_uploaded_document_version((select document_id from replacement)),
  (select id from replacement), 'The replacement is the current version');
select is((select count(*) from compliance_work.objective_workspace_items as item join evidence on item.version_id = evidence.version_id
  where item.objective_id = '30000000-0000-4000-8000-000000000002'), 3::bigint,
  'The recorded versions survive a later replacement');
select is((select count(*) from compliance_work.objective_document_events
  where action = 'used' and objective_id = '30000000-0000-4000-8000-000000000002'), 2::bigint,
  'Completion logs the evidence used');

select is(read_portal_document_timeline(
  '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001',
  (select (state->>'engagement_id')::uuid from scenario), (select document_id from replacement))
  #>> '{workspace_events,0,version}', '1', 'The timeline still shows the original version used');
select is((select count(*) from compliance_work.objective_document_events
  where action = 'recorded_output' and objective_id = '30000000-0000-4000-8000-000000000002'),
  1::bigint, 'Completion records the filing receipt as an output');
select ok((select completed_at is not null from compliance_work.document_requests
  where id = (select request_id from items where template_key = 'paye_payroll')),
  'Completion closes the workspace request in the client portal');

set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000002';
select lives_ok($$
  select change_objective_workspaces('20000000-0000-4000-8000-000000000001', 'create',
    state || jsonb_build_object('id', '30000000-0000-4000-8000-000000000003',
      'title', 'Business license renewal', 'template', 'custom', 'due_on', '2030-05-20')) from scenario
$$, 'A non-PAYE workspace can start with a blank checklist and no reporting dates');
select is((select item -> 'items' from jsonb_array_elements(read_objective_workspaces(
  '20000000-0000-4000-8000-000000000001') -> 'objectives') as item where item ->> 'title' = 'Business license renewal'),
  '[]'::jsonb, 'A general workspace starts empty');
select lives_ok($$
  select change_objective_workspaces('20000000-0000-4000-8000-000000000001', 'add_item',
    jsonb_build_object('id', '30000000-0000-4000-8000-000000000003', 'type_id', item ->> 'id', 'purpose', 'output'))
  from jsonb_array_elements(read_objective_workspaces('20000000-0000-4000-8000-000000000001') -> 'types') as item
  where item ->> 'name' = 'Trading Permit'
$$, 'A general workspace accepts a firm-defined document type');
reset role;

select * from finish();
rollback;
