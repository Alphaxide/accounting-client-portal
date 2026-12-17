begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(38);

insert into auth.users (id) values
  ('10000000-0000-4000-8000-000000000001'), ('10000000-0000-4000-8000-000000000002'),
  ('10000000-0000-4000-8000-000000000003'), ('10000000-0000-4000-8000-000000000004'),
  ('10000000-0000-4000-8000-000000000005');
insert into public.organisations (id, kind, name) values
  ('20000000-0000-4000-8000-000000000001', 'client', 'Client'),
  ('20000000-0000-4000-8000-000000000002', 'firm', 'First firm'),
  ('20000000-0000-4000-8000-000000000003', 'firm', 'Second firm');
insert into public.memberships (organisation_id, organisation_kind, user_id, role) values
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000001', 'client_owner'),
  ('20000000-0000-4000-8000-000000000002', 'firm', '10000000-0000-4000-8000-000000000002', 'firm_partner_owner'),
  ('20000000-0000-4000-8000-000000000003', 'firm', '10000000-0000-4000-8000-000000000003', 'firm_partner_owner'),
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000004', 'client_admin_it'),
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000005', 'client_accountant');
insert into public.legal_entities (id, organisation_id, name) values
  ('30000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 'Covered entity'),
  ('30000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001', 'Other entity');
insert into public.client_accountant_assignments (organisation_id, user_id, legal_entity_id) values
  ('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000005', '30000000-0000-4000-8000-000000000001');
insert into public.client_engagements
  (id, client_organisation_id, firm_organisation_id, service_scope, status, starts_at, approved_at)
values
  ('50000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
   '20000000-0000-4000-8000-000000000002', 'First engagement', 'approved', now(), now()),
  ('50000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001',
   '20000000-0000-4000-8000-000000000003', 'Second engagement', 'approved', now(), now());
insert into public.client_engagement_scopes
  (id, engagement_id, client_organisation_id, firm_organisation_id, legal_entity_id, allows_document_review)
select id, engagement.id, engagement.client_organisation_id, engagement.firm_organisation_id,
  '30000000-0000-4000-8000-000000000001', true
from public.client_engagements as engagement
where engagement.id in ('50000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000002');
insert into public.client_engagement_assignments
  (scope_id, engagement_id, client_organisation_id, firm_organisation_id, user_id)
select scope.id, scope.engagement_id, scope.client_organisation_id, scope.firm_organisation_id, membership.user_id
from public.client_engagement_scopes as scope
join public.memberships as membership on membership.organisation_id = scope.firm_organisation_id
where scope.id in ('50000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000002');

select create_document_request_with_details(
  '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002',
  '50000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001',
  '70000000-0000-4000-8000-000000000001', 'Send the statement', '2026-12-23', 'Statement', 'Bank', 'high', false
);

prepare register_portal_upload(uuid, uuid) as select prepare_portal_document_upload(
  $1, '20000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001',
  '90000000-0000-4000-8000-000000000001', '2026-11-01', '2026-11-30', 'statement.csv', 'text/csv', 10,
  'Bank', 'Initial description', $2
);
select throws_ok($$ execute register_portal_upload('10000000-0000-4000-8000-000000000004',
  '70000000-0000-4000-8000-000000000001') $$, 'PT403', null, 'IT cannot register a file');
select throws_ok($$ execute register_portal_upload('10000000-0000-4000-8000-000000000001',
  '70000000-0000-4000-8000-000000000099') $$, 'PT404', null, 'An unrelated request cannot be linked');
select lives_ok($$ execute register_portal_upload('10000000-0000-4000-8000-000000000001',
  '70000000-0000-4000-8000-000000000001') $$, 'A client can link a file to its request');
select is(list_document_requests('10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', null)
  #> '{requests,0,files}', '[]'::jsonb, 'An unconfirmed upload is hidden in the request');

create temp table portal_fixture on commit drop as
select id as version_id, document_id, object_key from compliance_work.document_versions
where upload_request_id = '90000000-0000-4000-8000-000000000001'
  and organisation_id = '20000000-0000-4000-8000-000000000001';
insert into storage.objects(bucket_id, name, metadata)
select 'compliance-evidence', object_key, '{"size":10,"mimetype":"text/csv"}' from portal_fixture;
select complete_client_document_upload('10000000-0000-4000-8000-000000000001',
  '20000000-0000-4000-8000-000000000001', (select version_id from portal_fixture));

select is((select action_label from compliance_work.workspace_work_items(
  '20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000001')
  where id = '70000000-0000-4000-8000-000000000001'), 'In progress · Files received',
  'The client task updates after file confirmation');
select is((select action_label from compliance_work.workspace_work_items(
  '20000000-0000-4000-8000-000000000002', 'firm', '10000000-0000-4000-8000-000000000002')
  where id = '70000000-0000-4000-8000-000000000001'), 'In progress · Files received',
  'The firm task updates after file confirmation');
select is(list_document_requests('10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002',
  '50000000-0000-4000-8000-000000000001') #>> '{requests,0,files,0,filename}', 'statement.csv',
  'The assigned partner sees the submitted attachment');
select is(list_client_documents('10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
  'Bank', null, null, 0) #>> '{0,description}', 'Initial description', 'Saved metadata is searchable and returned');

prepare edit_portal(uuid) as select edit_portal_document(
  $1, '20000000-0000-4000-8000-000000000001', (select document_id from portal_fixture),
  'Statements', 'Edited description', '2026-11-02', '2026-11-30');
select throws_ok($$ execute edit_portal('10000000-0000-4000-8000-000000000004') $$, 'PT404', null, 'IT cannot edit content');
select lives_ok($$ execute edit_portal('10000000-0000-4000-8000-000000000001') $$, 'An owner can update details');

select add_portal_document_comment(
  '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002',
  '50000000-0000-4000-8000-000000000001', (select document_id from portal_fixture),
  '90000000-0000-4000-8000-000000000002', 'Please check the reporting date');
select is(read_portal_document_timeline('10000000-0000-4000-8000-000000000001',
  '20000000-0000-4000-8000-000000000001', null, (select document_id from portal_fixture)) #>> '{comments,0,message}',
  'Please check the reporting date', 'Client timeline includes the accounting team reply');
select is(read_portal_document_timeline('10000000-0000-4000-8000-000000000003',
  '20000000-0000-4000-8000-000000000003', '50000000-0000-4000-8000-000000000002',
  (select document_id from portal_fixture)) -> 'comments', '[]'::jsonb, 'Another firm cannot see the first firm thread');
select is(jsonb_array_length(read_portal_document_timeline('10000000-0000-4000-8000-000000000001',
  '20000000-0000-4000-8000-000000000001', null, (select document_id from portal_fixture)) -> 'edits'), 1,
  'The edited metadata appears in the timeline');
select throws_ok($$
  select read_portal_document_timeline('10000000-0000-4000-8000-000000000004',
    '20000000-0000-4000-8000-000000000001', null, (select document_id from portal_fixture))
$$, 'PT404', null, 'Workspace IT cannot read the document timeline');

update auth.users set email = 'portal-test-owner@example.invalid' where id = '10000000-0000-4000-8000-000000000001';
update auth.users set email = 'portal-test-admin@example.invalid' where id = '10000000-0000-4000-8000-000000000004';
set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000004';
select is(jsonb_array_length(read_workspace_team('20000000-0000-4000-8000-000000000001') -> 'memberships'), 2,
  'IT can see its own workspace members');
select throws_ok($$ select read_workspace_team('20000000-0000-4000-8000-000000000002') $$,
  'PT404', null, 'IT cannot read another workspace roster');
select throws_ok($$ select change_workspace_team('20000000-0000-4000-8000-000000000001', 'grant_membership',
  '{"role":"client_owner","email":"portal-test-admin@example.invalid"}') $$,
  'PT403', null, 'IT cannot grant itself a content role');
select lives_ok($$ select change_workspace_team('20000000-0000-4000-8000-000000000001', 'grant_membership',
  '{"role":"client_accountant","email":"portal-test-owner@example.invalid"}') $$, 'IT can grant a role to a teammate');
select lives_ok($$ select change_workspace_team('20000000-0000-4000-8000-000000000001', 'revoke_membership',
  '{"role":"client_accountant","user_id":"10000000-0000-4000-8000-000000000001"}') $$, 'IT can revoke a workspace role');
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000001';
select throws_ok($$ select read_workspace_team('20000000-0000-4000-8000-000000000001') $$,
  'PT404', null, 'A client owner without the admin role has no team endpoint access');
reset role;
select create_document_request_with_details(
  '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002',
  '50000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001',
  '70000000-0000-4000-8000-000000000002', 'Send the statement', '2027-01-31', 'Monthly statement', 'Bank', 'high', true
);
select generate_monthly_document_requests('2027-02-01');
select generate_monthly_document_requests('2027-02-01');
select results_eq($$
  select due_on from compliance_work.document_requests
  where series_request_id = '70000000-0000-4000-8000-000000000002' order by due_on
$$, $$ values (date '2027-02-28'), (date '2027-03-31') $$, 'The scheduler keeps the due day and retries without duplicates');
select throws_ok($$
  select change_document_request_repeat('10000000-0000-4000-8000-000000000003',
    '20000000-0000-4000-8000-000000000003', '50000000-0000-4000-8000-000000000002',
    '70000000-0000-4000-8000-000000000002', false)
$$, 'PT404', null, 'A different engagement cannot cancel this series');
select change_document_request_repeat('10000000-0000-4000-8000-000000000002',
  '20000000-0000-4000-8000-000000000002', '50000000-0000-4000-8000-000000000001',
  '70000000-0000-4000-8000-000000000002', false);
select generate_monthly_document_requests('2027-04-01');
select is((select count(*) from compliance_work.document_requests
  where series_request_id = '70000000-0000-4000-8000-000000000002'), 2::bigint, 'Stopping a series prevents future copies');
set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000001';
select is(jsonb_array_length(read_workspace_conversations('20000000-0000-4000-8000-000000000001', null)), 2,
  'The owner can open active assigned conversations');
select is(jsonb_array_length(read_workspace_conversations('20000000-0000-4000-8000-000000000001', null) #> '{0,participants}'),
  3, 'The engagement chat includes the owner, assigned accountant, and assigned firm partner');
select send_workspace_message('20000000-0000-4000-8000-000000000001', null,
  '50000000-0000-4000-8000-000000000001', '90000000-0000-4000-8000-000000000003', 'General message');
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000005';
select is(read_workspace_conversation_messages('20000000-0000-4000-8000-000000000001', null,
  '50000000-0000-4000-8000-000000000001') #>> '{items,0,message}', 'General message', 'The accountant sees the owner’s message');
select send_workspace_message('20000000-0000-4000-8000-000000000001', null,
  '50000000-0000-4000-8000-000000000001', '90000000-0000-4000-8000-000000000023', 'Accountant reply');
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000001';
select is(read_workspace_conversation_messages('20000000-0000-4000-8000-000000000001', null,
  '50000000-0000-4000-8000-000000000001') #>> '{items,1,message}', 'Accountant reply', 'The owner sees the accountant’s reply');
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000004';
select throws_ok($$ select read_workspace_conversation_messages('20000000-0000-4000-8000-000000000001', null,
  '50000000-0000-4000-8000-000000000001') $$, 'PT404', null, 'Client IT is outside the engagement chat');
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000002';
select is(read_workspace_conversation_messages('20000000-0000-4000-8000-000000000002',
  '50000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000001') #>> '{items,0,message}',
  'General message', 'The assigned partner receives the message');
select is(read_workspace_conversation_messages('20000000-0000-4000-8000-000000000002',
  '50000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000001') #>> '{items,1,message}',
  'Accountant reply', 'The same accountant reply is visible to the firm');
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000003';
select throws_ok($$ select read_workspace_conversation_messages('20000000-0000-4000-8000-000000000003',
  '50000000-0000-4000-8000-000000000002', '50000000-0000-4000-8000-000000000001') $$,
  'PT404', null, 'Another firm cannot read the conversation');
select is(read_workspace_conversation_messages('20000000-0000-4000-8000-000000000003',
  '50000000-0000-4000-8000-000000000002', '50000000-0000-4000-8000-000000000002') -> 'items',
  '[]'::jsonb, 'Conversations are isolated across engagements');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000001';
select is(save_client_profile('20000000-0000-4000-8000-000000000001', '{"legal_name":"Fixture Business Ltd","industry":"Services"}') ->> 'legal_name',
  'Fixture Business Ltd', 'A client owner can save the company profile');
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000002';
select is(read_client_profile('20000000-0000-4000-8000-000000000002', '50000000-0000-4000-8000-000000000001') ->> 'industry',
  'Services', 'The assigned partner can read the company profile');
select throws_ok($$ select save_client_profile('20000000-0000-4000-8000-000000000001', '{"legal_name":"Unauthorised"}') $$,
  'PT404', null, 'A firm partner cannot edit the client profile');
reset role;
grant select on portal_fixture to authenticated;
set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000001';
select lives_ok($$
  select send_workspace_message_with_attachment('20000000-0000-4000-8000-000000000001', null,
    '50000000-0000-4000-8000-000000000001', '90000000-0000-4000-8000-000000000004', 'File attached',
    (select document_id from portal_fixture))
$$, 'A workspace member can attach a visible document');
select throws_ok($$
  select send_workspace_message_with_attachment('20000000-0000-4000-8000-000000000001', null,
    '50000000-0000-4000-8000-000000000001', '90000000-0000-4000-8000-000000000005', 'No such document',
    '90000000-0000-4000-8000-000000000099')
$$, 'PT404', null, 'A conversation cannot reference an arbitrary document');
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000002';
select is((
  select message -> 'attachment' ->> 'filename' from jsonb_array_elements(
    read_workspace_conversation_messages('20000000-0000-4000-8000-000000000002',
      '50000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000001') -> 'items'
  ) as message where message ->> 'message' = 'File attached'
), 'statement.csv', 'The assigned firm receives the document reference');
reset role;
select * from finish();
rollback;
