begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(28);

insert into auth.users (id) values
  ('10000000-0000-4000-8000-000000000001'), ('10000000-0000-4000-8000-000000000002'),
  ('10000000-0000-4000-8000-000000000003'), ('10000000-0000-4000-8000-000000000004');
insert into public.organisations (id, kind, name) values
  ('20000000-0000-4000-8000-000000000001', 'client', 'Client'),
  ('20000000-0000-4000-8000-000000000002', 'firm', 'First firm'),
  ('20000000-0000-4000-8000-000000000003', 'firm', 'Second firm');
insert into public.memberships (organisation_id, organisation_kind, user_id, role) values
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000001', 'client_owner'),
  ('20000000-0000-4000-8000-000000000002', 'firm', '10000000-0000-4000-8000-000000000002', 'firm_partner_owner'),
  ('20000000-0000-4000-8000-000000000003', 'firm', '10000000-0000-4000-8000-000000000003', 'firm_partner_owner'),
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000004', 'client_admin_it');
insert into public.legal_entities (id, organisation_id, name) values
  ('30000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 'Covered entity'),
  ('30000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001', 'Other entity');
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
from public.client_engagements as engagement;
insert into public.client_engagement_assignments
  (scope_id, engagement_id, client_organisation_id, firm_organisation_id, user_id)
select scope.id, scope.engagement_id, scope.client_organisation_id, scope.firm_organisation_id, membership.user_id
from public.client_engagement_scopes as scope
join public.memberships as membership on membership.organisation_id = scope.firm_organisation_id;

prepare make_request(uuid, text) as
  select create_document_request('10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002',
    '50000000-0000-4000-8000-000000000001', $1, '70000000-0000-4000-8000-000000000001', $2);
prepare client_comment(uuid) as
  select comment_on_document_request('10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
    null, '70000000-0000-4000-8000-000000000001', $1, 'I can provide the April file.');
prepare firm_complete as
  select complete_document_request('10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002',
    '50000000-0000-4000-8000-000000000001', '70000000-0000-4000-8000-000000000001');

select ok(not has_function_privilege('authenticated', 'public.list_document_requests(uuid,uuid,uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.comment_on_document_request(uuid,uuid,uuid,uuid,uuid,text)', 'execute'),
  'Browser sessions cannot supply their own actor identity');
select throws_ok($$ execute make_request('30000000-0000-4000-8000-000000000002', 'Send the file') $$,
  'PT404', null, 'An unassigned entity cannot receive a request');
select throws_ok($$ execute make_request('30000000-0000-4000-8000-000000000001', E' \t\n') $$,
  'PT400', null, 'Blank instructions are rejected');
select lives_ok($$ execute make_request('30000000-0000-4000-8000-000000000001', 'Send the April file') $$,
  'The assigned firm can create a request');
select lives_ok($$ execute make_request('30000000-0000-4000-8000-000000000001', 'Send the April file') $$,
  'The same request can be retried');
select throws_ok($$ execute make_request('30000000-0000-4000-8000-000000000001', 'Changed text') $$,
  'PT409', null, 'An identifier cannot change the request instructions');
select is(list_document_requests('10000000-0000-4000-8000-000000000001',
  '20000000-0000-4000-8000-000000000001', null) #>> '{requests,0,instructions}', 'Send the April file',
  'The client owner sees the incoming request');
select is(list_document_requests('10000000-0000-4000-8000-000000000004',
  '20000000-0000-4000-8000-000000000001', null) -> 'requests', '[]'::jsonb, 'Client IT cannot read requests');
select is(list_document_requests('10000000-0000-4000-8000-000000000003',
  '20000000-0000-4000-8000-000000000003', '50000000-0000-4000-8000-000000000002') -> 'requests',
  '[]'::jsonb, 'The other firm cannot see this thread even with scope for the same entity');
select throws_ok($$
  select comment_on_document_request('10000000-0000-4000-8000-000000000003', '20000000-0000-4000-8000-000000000003',
    '50000000-0000-4000-8000-000000000002', '70000000-0000-4000-8000-000000000001',
    '80000000-0000-4000-8000-000000000002', 'Other firm')
$$, 'PT404', null, 'A different engagement cannot comment');
select lives_ok($$ execute client_comment('80000000-0000-4000-8000-000000000001') $$, 'The client owner can reply');
select lives_ok($$ execute client_comment('80000000-0000-4000-8000-000000000001') $$, 'A retry preserves one reply');
select is(list_document_requests('10000000-0000-4000-8000-000000000002',
  '20000000-0000-4000-8000-000000000002', '50000000-0000-4000-8000-000000000001') #>> '{requests,0,comments,0,author_side}',
  'client', 'The assigned firm sees the client reply');
select throws_ok($$
  select complete_document_request('10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
    null, '70000000-0000-4000-8000-000000000001')
$$, 'PT404', null, 'Only the assigned firm can complete requests');
select lives_ok($$ execute firm_complete $$, 'The assigned firm can complete the request');
select throws_ok($$ execute client_comment('80000000-0000-4000-8000-000000000003') $$,
  'PT409', null, 'Completed requests cannot receive new comments');
select is((select count(*) from cms_audit.audit_logs
  where organisation_id = '20000000-0000-4000-8000-000000000001'
    and table_name in ('compliance_work.document_requests', 'compliance_work.document_request_comments')),
  3::bigint, 'Creation, reply and completion each record one audit event');

prepare detailed_request(uuid, text, text, date) as
  select create_document_request_with_details(
    '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002',
    '50000000-0000-4000-8000-000000000001', $1, '70000000-0000-4000-8000-000000000002',
    'Send the monthly statements', $4, '  Statement package  ', 'Bank Statements', $2, $3::boolean);

select ok(
  not has_function_privilege('authenticated',
    'public.create_document_request_with_details(uuid,uuid,uuid,uuid,uuid,text,date,text,text,text,boolean)', 'execute')
  and has_function_privilege('service_role',
    'public.create_document_request_with_details(uuid,uuid,uuid,uuid,uuid,text,date,text,text,text,boolean)', 'execute'),
  'Only the API role can create a request using a verified actor');
select is(list_document_requests('10000000-0000-4000-8000-000000000001',
  '20000000-0000-4000-8000-000000000001', null) #>> '{requests,0,title}', 'Send the April file',
  'Old requests retain their instructions-derived title');
select throws_ok($$ execute detailed_request('30000000-0000-4000-8000-000000000002', 'high', 'true', '2026-12-20') $$,
  'PT404', null, 'Request details do not expand entity scope');
select throws_ok($$ execute detailed_request('30000000-0000-4000-8000-000000000001', 'urgent', 'true', '2026-12-20') $$,
  'PT400', null, 'Invalid priority is rejected');
select throws_ok($$ execute detailed_request('30000000-0000-4000-8000-000000000001', 'high', 'true', null) $$,
  'PT400', null, 'A recurring request needs a deadline');
select lives_ok($$ execute detailed_request('30000000-0000-4000-8000-000000000001', 'high', 'true', '2026-12-20') $$,
  'The assigned firm can save request details');
select lives_ok($$ execute detailed_request('30000000-0000-4000-8000-000000000001', 'high', 'true', '2026-12-20') $$,
  'A retry with matching details succeeds');
select throws_ok($$ execute detailed_request('30000000-0000-4000-8000-000000000001', 'low', 'true', '2026-12-20') $$,
  'PT409', null, 'A retry cannot change request details');
select ok(list_document_requests('10000000-0000-4000-8000-000000000001',
  '20000000-0000-4000-8000-000000000001', null) #> '{requests,0}' @>
  '{"client_name":"Client","title":"Statement package","category":"Bank Statements",
    "priority":"high","repeat_monthly":true,"due_on":"2026-12-20"}'::jsonb,
  'The client sees the saved request details');
select is((select title from compliance_work.workspace_work_items(
  '20000000-0000-4000-8000-000000000002', 'firm', '10000000-0000-4000-8000-000000000002')
  where id = '70000000-0000-4000-8000-000000000002'), 'Statement package',
  'The calendar and work items use the saved title');

update public.client_engagements set status = 'suspended' where id = '50000000-0000-4000-8000-000000000001';
select is(list_document_requests('10000000-0000-4000-8000-000000000002',
  '20000000-0000-4000-8000-000000000002', '50000000-0000-4000-8000-000000000001') -> 'requests',
  '[]'::jsonb, 'Suspension revokes firm access to request history');

select * from finish();
rollback;
