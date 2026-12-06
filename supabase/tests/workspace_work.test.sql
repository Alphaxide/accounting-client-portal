begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(24);

insert into auth.users (id) values
  ('10000000-0000-4000-8000-000000000001'), ('10000000-0000-4000-8000-000000000002'),
  ('10000000-0000-4000-8000-000000000003'), ('10000000-0000-4000-8000-000000000004'),
  ('10000000-0000-4000-8000-000000000005');
insert into public.organisations (id, kind, name) values
  ('20000000-0000-4000-8000-000000000001', 'client', 'Client fixture'),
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
insert into public.client_accountant_assignments (organisation_id, legal_entity_id, user_id)
values ('20000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000005');

insert into public.client_engagements
  (id, client_organisation_id, firm_organisation_id, service_scope, status, starts_at, approved_at)
values
  ('50000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
   '20000000-0000-4000-8000-000000000002', 'First engagement', 'approved', '2020-01-01', '2020-01-01'),
  ('50000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001',
   '20000000-0000-4000-8000-000000000003', 'Second engagement', 'approved', '2020-01-01', '2020-01-01');
insert into public.client_engagement_scopes
  (id, engagement_id, client_organisation_id, firm_organisation_id, legal_entity_id, allows_document_review)
select engagement.id, engagement.id, engagement.client_organisation_id, engagement.firm_organisation_id,
  case when engagement.firm_organisation_id = '20000000-0000-4000-8000-000000000002'
    then '30000000-0000-4000-8000-000000000001' else '30000000-0000-4000-8000-000000000002' end::uuid, true
from public.client_engagements as engagement;
insert into public.client_engagement_assignments
  (scope_id, engagement_id, client_organisation_id, firm_organisation_id, user_id)
select scope.id, scope.engagement_id, scope.client_organisation_id, scope.firm_organisation_id, member.user_id
from public.client_engagement_scopes as scope
join public.memberships as member on member.organisation_id = scope.firm_organisation_id;

insert into compliance_library.compliance_areas (code, name) values ('WORK_TEST', 'Work fixture');
insert into compliance_library.obligations (code) values ('WORK-FIXTURE-001');
insert into compliance_library.obligation_versions (
  obligation_id, version, compliance_area_id, title, obligation_type, frequency, due_date_rule, applicability_rule,
  evidence_requirements, owner_role, risk, effective_from, source_reference, change_summary, author_user_id
)
select obligation.id, 1, area.id, 'Synthetic filing', 'Fixture', 'monthly', '{"day":12}', '{"fixture":true}',
  '[{"code":"file","required":false}]', 'Fixture owner', 'low', '2024-01-01',
  'Synthetic fixture', 'Initial fixture', '10000000-0000-4000-8000-000000000001'
from compliance_library.obligations as obligation, compliance_library.compliance_areas as area
where obligation.code = 'WORK-FIXTURE-001' and area.code = 'WORK_TEST';
update compliance_library.obligation_versions set status = 'in_review' where title = 'Synthetic filing';
update compliance_library.obligation_versions set status = 'published', reviewed_by = '10000000-0000-4000-8000-000000000002'
where title = 'Synthetic filing';
insert into compliance_work.obligation_instances (
  id, organisation_id, legal_entity_id, obligation_id, obligation_version_id, period_start, period_end, due_on, prepared_by
)
select case when entity.name = 'Covered entity' then '60000000-0000-4000-8000-000000000001'
    else '60000000-0000-4000-8000-000000000002' end::uuid,
  entity.organisation_id, entity.id, rule.obligation_id, rule.id, '2024-02-01', '2024-02-29', '2024-03-12',
  '10000000-0000-4000-8000-000000000005'
from compliance_library.obligation_versions as rule cross join public.legal_entities as entity
where rule.title = 'Synthetic filing' and entity.organisation_id = '20000000-0000-4000-8000-000000000001';
insert into compliance_work.paye_periods (period_id) values ('60000000-0000-4000-8000-000000000001');

prepare dated_request(date) as select create_document_request_with_due_date(
  '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', '50000000-0000-4000-8000-000000000001',
  '30000000-0000-4000-8000-000000000001', '70000000-0000-4000-8000-000000000001', 'Send the payroll totals', $1);
select ok(not has_function_privilege('anon', 'public.read_workspace_work(uuid,text,text,text,date,date,integer)', 'execute')
  and not has_function_privilege('authenticated', 'public.create_document_request_with_due_date(uuid,uuid,uuid,uuid,uuid,text,date)', 'execute'),
  'Work and request creation have separate permission boundaries');
select lives_ok($$ execute dated_request('2024-03-12') $$, 'A firm partner can schedule a request');
select lives_ok($$ execute dated_request('2024-03-12') $$, 'A matching dated request retry is safe');
select throws_ok($$ execute dated_request('2024-03-13') $$, 'PT409', null, 'A retry cannot change the original deadline');
select is(list_document_requests('10000000-0000-4000-8000-000000000001',
  '20000000-0000-4000-8000-000000000001', null) #>> '{requests,0,due_on}', '2024-03-12', 'The request thread shows the saved deadline');

select create_document_request(
  '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', '50000000-0000-4000-8000-000000000001',
  '30000000-0000-4000-8000-000000000001', '70000000-0000-4000-8000-000000000002', 'Undated first firm request');
select create_document_request(
  '10000000-0000-4000-8000-000000000003', '20000000-0000-4000-8000-000000000003', '50000000-0000-4000-8000-000000000002',
  '30000000-0000-4000-8000-000000000002', '70000000-0000-4000-8000-000000000003', 'Second firm request');
select comment_on_document_request('10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
  null, '70000000-0000-4000-8000-000000000001', '80000000-0000-4000-8000-000000000001', 'We have the figures.');

set local role authenticated;
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001"}';
select is(read_workspace_work('20000000-0000-4000-8000-000000000001') #>> '{counts,active}', '5',
  'The owner dashboard aggregates both obligations and requests');
select is(read_workspace_work('20000000-0000-4000-8000-000000000001') #>> '{counts,unscheduled}', '2',
  'Legacy requests without dates remain visible as unscheduled');
select is(read_workspace_work('20000000-0000-4000-8000-000000000001', 'calendar',
  month_start => '2024-03-01') #>> '{days,2024-03-12}', '3', 'Calendar counts reflect the actual records due on each day');
select is(read_workspace_work('20000000-0000-4000-8000-000000000001', 'calendar', month_start => '2024-03-01',
  selected_day => '2024-03-13') -> 'items', '[]'::jsonb, 'A day with no deadlines has an empty agenda');
select is(read_workspace_work('20000000-0000-4000-8000-000000000001', 'tasks', task_state => 'overdue',
  task_kind => 'obligation') ->> 'total', '2', 'Task type and deadline filters can be combined');
select throws_ok($$ select read_workspace_work('20000000-0000-4000-8000-000000000001', 'calendar',
  month_start => '2024-03-01', selected_day => '2024-04-01') $$, 'PT400', null, 'The API rejects dates outside the selected month');
select throws_ok($$ select read_workspace_work('20000000-0000-4000-8000-000000000002') $$, 'PT404', null,
  'A client user cannot open a firm workspace dashboard');

set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000005"}';
select is(read_workspace_work('20000000-0000-4000-8000-000000000001') #>> '{counts,active}', '3',
  'An accountant sees work only in assigned entities');
select is(read_workspace_work('20000000-0000-4000-8000-000000000001', 'tasks', task_kind => 'obligation')
  #>> '{items,0,paye}', 'true', 'Connected PAYE items carry a source workflow reference');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000004"}';
select throws_ok($$ select read_workspace_work('20000000-0000-4000-8000-000000000001') $$, 'PT404', null,
  'Client IT membership does not grant operational data access');

set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000002"}';
select is(read_workspace_work('20000000-0000-4000-8000-000000000002') #>> '{portfolio,0,active}', '2',
  'Firm portfolio totals include only requests in assigned engagements');
select is(read_workspace_work('20000000-0000-4000-8000-000000000002', 'tasks', task_kind => 'obligation') ->> 'total', '0',
  'Firm request access does not expose client obligations');
select is(read_workspace_work('20000000-0000-4000-8000-000000000002', 'tasks') #>> '{items,0,action_label}',
  'Client replied', 'The firm task updates when a client responds');
reset role;

insert into public.client_engagements
  (id, client_organisation_id, firm_organisation_id, service_scope, status, starts_at, approved_at)
values ('50000000-0000-4000-8000-000000000003', '20000000-0000-4000-8000-000000000001',
  '20000000-0000-4000-8000-000000000002', 'Additional service', 'approved', '2020-01-01', '2020-01-01');
insert into public.client_engagement_scopes
  (id, engagement_id, client_organisation_id, firm_organisation_id, legal_entity_id, allows_document_review)
select id, id, client_organisation_id, firm_organisation_id, '30000000-0000-4000-8000-000000000001', true
from public.client_engagements where id = '50000000-0000-4000-8000-000000000003';
insert into public.client_engagement_assignments (scope_id, engagement_id, client_organisation_id, firm_organisation_id, user_id)
select id, engagement_id, client_organisation_id, firm_organisation_id, '10000000-0000-4000-8000-000000000002'
from public.client_engagement_scopes where id = '50000000-0000-4000-8000-000000000003';
select create_document_request_with_due_date('10000000-0000-4000-8000-000000000002',
  '20000000-0000-4000-8000-000000000002', '50000000-0000-4000-8000-000000000003',
  '30000000-0000-4000-8000-000000000001', gen_random_uuid(), 'Additional request ' || n, '2024-03-12')
from generate_series(1, 8) as n;
set local role authenticated;
select is(read_workspace_work('20000000-0000-4000-8000-000000000002')
  #>> '{engagement_counts,50000000-0000-4000-8000-000000000001,active}', '2', 'Sibling services keep separate counts');
select is(read_workspace_work('20000000-0000-4000-8000-000000000002')
  #>> '{engagement_counts,50000000-0000-4000-8000-000000000003,active}', '8', 'The second service includes every request');
select is(read_engagement_work('20000000-0000-4000-8000-000000000002', '50000000-0000-4000-8000-000000000003',
  'calendar', month_start => '2024-03-01') #>> '{days,2024-03-12}', '8', 'Monthly counts exceed the dashboard preview');
reset role;
update public.client_engagements set status = 'suspended' where id = '50000000-0000-4000-8000-000000000003';

select complete_document_request('10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002',
  '50000000-0000-4000-8000-000000000001', '70000000-0000-4000-8000-000000000001');
set local role authenticated;
select is(read_workspace_work('20000000-0000-4000-8000-000000000002') #>> '{counts,completed}', '1',
  'Completing a request updates dashboard totals');
select is(read_workspace_work('20000000-0000-4000-8000-000000000002', 'tasks', task_state => 'completed')
  #>> '{items,0,state}', 'completed', 'Completed tasks remain available through the status filter');
reset role;
update public.client_engagements set status = 'suspended' where id = '50000000-0000-4000-8000-000000000001';
set local role authenticated;
select is(read_workspace_work('20000000-0000-4000-8000-000000000002', 'tasks', task_state => 'all') ->> 'total', '0',
  'Suspension removes the engagement tasks from the firm views immediately');
reset role;

select * from finish();
rollback;
