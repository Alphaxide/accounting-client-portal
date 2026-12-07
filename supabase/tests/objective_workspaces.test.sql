begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(55);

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
    'instructions', 'Please upload the April payroll register.', 'title', 'April payroll',
    'deadline', '2030-05-05', 'priority', 'high', 'file_format', 'csv')) ->> 'id')::uuid where template_key = 'paye_payroll';
reset role;
select is(list_document_requests('10000000-0000-4000-8000-000000000001',
  (select (state->>'client_id')::uuid from scenario), null) #>> '{requests,0,workspace_period_end}',
  '2030-04-30', 'The existing client request contains the workspace reporting period');
select ok((list_document_requests('10000000-0000-4000-8000-000000000001',
  (select (state->>'client_id')::uuid from scenario), null) #> '{requests,0}')
  @> '{"title":"April payroll","due_on":"2030-05-05","priority":"high","file_format":"csv"}'::jsonb,
  'Client sees the details entered for the checklist request');

create temp table evidence on commit drop as
select items.id as item_id, items.template_key, registered.id as version_id, registered.document_id, registered.object_key
from items cross join scenario cross join lateral compliance_work.register_document(
  (state->>'client_id')::uuid, (state->>'entity_id')::uuid, '2030-04-01', '2030-04-30', template_key || '.csv',
  '10000000-0000-4000-8000-000000000001'
) as registered;
grant select on evidence to authenticated;
update compliance_work.documents as document
set document_type_id = item.type_id
from evidence
join compliance_work.objective_workspace_items as item on item.id = evidence.item_id
where document.id = evidence.document_id;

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
select id, document_id, object_key from compliance_work.register_document_replacement(
  (select (state->>'client_id')::uuid from scenario),
  (select document_id from evidence where template_key = 'paye_payroll'),
  (select version_id from evidence where template_key = 'paye_payroll'),
  'replacement.csv', '10000000-0000-4000-8000-000000000001');
insert into storage.objects (bucket_id, name, metadata)
select 'compliance-evidence', object_key, '{"size":12,"mimetype":"text/csv"}' from replacement;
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

-- Change the existing assignment as a platform admin, then exercise the
-- same RPCs the API uses with the narrower permission.
create temp table permission_scope on commit drop as
select id from public.client_engagement_scopes where engagement_id = (select (state->>'engagement_id')::uuid from scenario);
grant select on permission_scope to authenticated;
prepare set_permissions(boolean, boolean, boolean) as
select change_access_admin('set_file_permissions', jsonb_build_object(
  'scope_id', id, 'user_id', '10000000-0000-4000-8000-000000000002',
  'can_request_files', $1, 'can_review_files', $2, 'can_approve_files', $3
)) from permission_scope;
set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000002';
select throws_ok('execute set_permissions(true,false,false)', 'PT403', null, 'A partner cannot grant themself file permissions');
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000003';
select lives_ok('execute set_permissions(true,false,false)', 'Platform administration can grant request-only file permissions');
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000002';
select is((select obj ->> 'can_request' from jsonb_array_elements(read_objective_workspaces(
  '20000000-0000-4000-8000-000000000001') -> 'objectives') as obj where obj ->> 'title' = 'Business license renewal'),
  'true', 'A request-only partner can still prepare a workspace checklist');
select throws_ok($$ select change_objective_workspaces('20000000-0000-4000-8000-000000000001',
  'complete', '{"id":"30000000-0000-4000-8000-000000000003"}') $$, 'PT403', null, 'Request-only partners cannot complete a workspace');
reset role;
prepare make_typed_request as select create_typed_document_request('10000000-0000-4000-8000-000000000002',
  '20000000-0000-4000-8000-000000000001', (state->>'engagement_id')::uuid, (state->>'entity_id')::uuid,
  '40000000-0000-4000-8000-000000000001', 'Send the current permit', '2030-05-20', 'Current permit',
  null, 'medium', true, (select id from compliance_work.workspace_document_types where name = 'Trading Permit'), 'csv')
from scenario;
select lives_ok('execute make_typed_request', 'A request-only partner can request a catalog document type');
select lives_ok('execute make_typed_request', 'Retrying the same request preserves its file format');
select generate_monthly_document_requests('2030-06-01');
select is((select count(*) from compliance_work.document_requests where series_request_id = '40000000-0000-4000-8000-000000000001'
  and document_type_id = (select id from compliance_work.workspace_document_types where name = 'Trading Permit')),
  2::bigint, 'Recurring requests carry forward their document type');
select is((select count(*) from compliance_work.document_requests where series_request_id = '40000000-0000-4000-8000-000000000001'
  and file_format = 'csv'), 2::bigint, 'Recurring requests carry forward their file format');

set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000001';
select ok(exists (select 1 from jsonb_array_elements(list_portal_document_types((state->>'client_id')::uuid)) as kind
  where kind ->> 'name' = 'Trading Permit' and kind -> 'entity_ids' ? (state->>'entity_id')),
  'The client can use the assigned firm catalog for the covered entity') from scenario;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000004';
select ok(not exists (select 1 from jsonb_array_elements(list_portal_document_types('20000000-0000-4000-8000-000000000002')) as kind
  where kind ->> 'name' = 'Trading Permit'), 'A different firm cannot see a firm-specific document type');
reset role;

prepare typed_upload(date, uuid, uuid) as select prepare_typed_document_upload(
  '10000000-0000-4000-8000-000000000001', (state->>'client_id')::uuid, (state->>'entity_id')::uuid, $2,
  '2030-05-01', '2030-05-31', 'permit.csv', 'text/csv', 12, null, 'New permit', $3,
  (select id from compliance_work.workspace_document_types where name = 'Trading Permit'), $1)
from scenario;
select throws_ok($$ execute typed_upload(null, '40000000-0000-4000-8000-000000000002', null) $$,
  'PT400', null, 'A standalone permit upload needs an expiry date');
select lives_ok($$ execute typed_upload('2031-05-20', '40000000-0000-4000-8000-000000000002', null) $$,
  'A standalone upload can use the managed document type');
select lives_ok($$ execute typed_upload('2031-05-20', '40000000-0000-4000-8000-000000000003',
  '40000000-0000-4000-8000-000000000001') $$, 'A request upload uses the matching type');
select throws_ok($$
  select prepare_typed_document_upload(
    '10000000-0000-4000-8000-000000000001', (state->>'client_id')::uuid, (state->>'entity_id')::uuid,
    '40000000-0000-4000-8000-000000000004', '2030-05-01', '2030-05-31', 'permit.pdf', 'application/pdf', 12,
    null, null, '40000000-0000-4000-8000-000000000001', null, '2031-05-20')
  from scenario
$$, 'PT415', null, 'A request upload rejects a different file format');
create temp table permits on commit drop as
select version.id, document_id, version.object_key, version.upload_request_id from compliance_work.document_versions as version
where version.upload_request_id in ('40000000-0000-4000-8000-000000000002', '40000000-0000-4000-8000-000000000003');
insert into storage.objects (bucket_id, name, metadata)
select 'compliance-evidence', object_key, '{"size":12,"mimetype":"text/csv"}' from permits;
update compliance_work.document_versions as version
set uploaded_at = clock_timestamp(), size_bytes = 12, content_type = 'text/csv',
  scan_status = 'clean', scan_object_id = object.id, scan_object_version = object.version
from permits join storage.objects as object on object.name = permits.object_key where version.id = permits.id;
select throws_ok($$
  select prepare_client_document_replacement(
    '10000000-0000-4000-8000-000000000001', (state->>'client_id')::uuid,
    (select id from permits where upload_request_id = '40000000-0000-4000-8000-000000000003'),
    '40000000-0000-4000-8000-000000000004', 'permit.pdf', 'application/pdf', 12)
  from scenario
$$, 'PT415', null, 'A replacement must keep the request file format');
select is((select count(*) from jsonb_array_elements(list_client_documents(
  '10000000-0000-4000-8000-000000000001', (state->>'client_id')::uuid, 'Trading Permit', null, null, 0)) as file
  where file ->> 'expires_on' = '2031-05-20'), 2::bigint, 'Library search returns typed documents and their expiry dates') from scenario;
prepare alter_permit(uuid, date) as select edit_typed_document(
  '10000000-0000-4000-8000-000000000001', (state->>'client_id')::uuid,
  (select document_id from permits where upload_request_id = $1), null, 'Edited',
  '2030-05-01', '2030-05-31', (select id from compliance_work.workspace_document_types where name = 'Trading Permit'), $2, true
) from scenario;
select lives_ok($$ execute alter_permit('40000000-0000-4000-8000-000000000002', '2032-05-20') $$,
  'A client can edit managed expiry metadata');
select is((select doc.expires_on from compliance_work.documents as doc join permits on doc.id = permits.document_id
  where permits.upload_request_id = '40000000-0000-4000-8000-000000000002'), date '2032-05-20', 'The library stores the new expiry');
select throws_ok($$
  select edit_typed_document('10000000-0000-4000-8000-000000000001', (state->>'client_id')::uuid,
    (select document_id from permits where upload_request_id = '40000000-0000-4000-8000-000000000003'),
    null, null, '2030-05-01', '2030-05-31', null, null, true) from scenario
$$, 'PT409', null, 'A document uploaded to a typed request keeps that type');

prepare permit_review(text, text) as select review_firm_document('10000000-0000-4000-8000-000000000002',
  '20000000-0000-4000-8000-000000000001', (state->>'engagement_id')::uuid,
  (select id from permits where upload_request_id = '40000000-0000-4000-8000-000000000002'), $1, $2)
from scenario;
select throws_ok($$ execute permit_review('approved', null) $$, 'PT404', null, 'Request-only partners cannot approve files');
select throws_ok($$ execute permit_review('rejected', 'Unreadable') $$, 'PT404', null, 'Request-only partners cannot record review decisions');

set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000003';
select lives_ok('execute set_permissions(false,false,true)', 'An approver can be granted approval without request or review');
reset role;
select throws_ok('execute make_typed_request', 'PT404', null, 'Revoking request permission blocks the request RPC');
select throws_ok($$ execute permit_review('rejected', 'Unreadable') $$, 'PT404', null, 'An approval-only partner cannot request changes');
select lives_ok($$ execute permit_review('approved', null) $$, 'An approval-only partner can approve the same clean file');

set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000003';
select lives_ok('execute set_permissions(false,true,false)', 'Review can be granted independently of request and approval');
reset role;
select is((select item ->> 'can_approve' from jsonb_array_elements(list_firm_documents(
  '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001',
  (state->>'engagement_id')::uuid, 'permit.csv', null, null, 0)) as item
  where item ->> 'version_id' = (select id::text from permits where upload_request_id = '40000000-0000-4000-8000-000000000003')),
  'false', 'The library hides the approval action from a review-only partner') from scenario;
select lives_ok($$
  select review_firm_document('10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001',
    (state->>'engagement_id')::uuid, (select id from permits where upload_request_id = '40000000-0000-4000-8000-000000000003'),
    'rejected', 'Unreadable') from scenario
$$, 'A review-only partner can request changes to a file');

select * from finish();
rollback;
