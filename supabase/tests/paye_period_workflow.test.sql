begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(29);

insert into auth.users (id) values
  ('10000000-0000-4000-8000-000000000001'), ('10000000-0000-4000-8000-000000000002'),
  ('10000000-0000-4000-8000-000000000003'), ('10000000-0000-4000-8000-000000000004');
insert into public.organisations (id, kind, name) values ('20000000-0000-4000-8000-000000000001', 'client', 'PAYE fixture');
insert into public.legal_entities (id, organisation_id, name) values
  ('30000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 'Covered entity'),
  ('30000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001', 'Other entity');
insert into public.memberships (organisation_id, organisation_kind, user_id, role) values
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000001', 'client_accountant'),
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000002', 'client_owner'),
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000003', 'client_admin_it');
insert into public.client_accountant_assignments (organisation_id, legal_entity_id, user_id)
values ('20000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001');

insert into compliance_library.compliance_areas (code, name) values ('PAYE_TEST', 'Synthetic PAYE');
insert into compliance_library.obligations (code) values ('TAX-PAYE-001');
insert into compliance_library.obligation_versions (obligation_id, version, compliance_area_id, title, obligation_type, frequency,
  due_date_rule, applicability_rule, evidence_requirements, owner_role, risk, effective_from, source_reference, change_summary, author_user_id)
select obligation.id, 1, area.id, 'Synthetic PAYE', 'Fixture', 'monthly',
  '{"month_offset":1,"day":12}', '{"fixture":true}',
  '[{"code":"payroll","label":"Payroll","required":true},{"code":"receipt","label":"Filing receipt","required":true,"phase":"filing"}]',
  'Fixture owner', 'low', '2024-02-01', 'Synthetic test only', 'Fixture', '10000000-0000-4000-8000-000000000001'
from compliance_library.obligations as obligation, compliance_library.compliance_areas as area
where obligation.code = 'TAX-PAYE-001' and area.code = 'PAYE_TEST';
update compliance_library.obligation_versions set status = 'in_review' where title = 'Synthetic PAYE';
update compliance_library.obligation_versions set status = 'published', reviewed_by = '10000000-0000-4000-8000-000000000004'
where title = 'Synthetic PAYE';

create temp table pilot_files on commit drop as
select item.label, version.id
from (values ('Payroll', 1, '2024-02-01', '2024-02-29'), ('Receipt', 1, '2024-02-01', '2024-02-29'),
  ('Other entity', 2, '2024-02-01', '2024-02-29'), ('Other month', 1, '2024-03-01', '2024-03-31'),
  ('Pending', 1, '2024-02-01', '2024-02-29')) as item(label, entity, period_start, period_end)
cross join lateral compliance_work.register_document('20000000-0000-4000-8000-000000000001',
  ('30000000-0000-4000-8000-00000000000' || item.entity)::uuid, item.period_start::date, item.period_end::date,
  item.label || '.csv', '10000000-0000-4000-8000-000000000001') as version;
insert into storage.objects (bucket_id, name, metadata)
select 'compliance-evidence', version.object_key, '{"size":12,"mimetype":"text/csv"}'
from compliance_work.document_versions as version join pilot_files using (id);
update compliance_work.document_versions as version set uploaded_at = now(), size_bytes = 12, content_type = 'text/csv',
  scan_status = case when file.label = 'Pending' then 'pending' else 'clean' end, scan_object_id = object.id, scan_object_version = object.version
from pilot_files as file, storage.objects as object where version.id = file.id and object.name = version.object_key;
insert into compliance_work.document_reviews (version_id, reviewer_id, decision)
select id, '10000000-0000-4000-8000-000000000002', 'approved' from pilot_files where label <> 'Pending';

create temp table fixture_period (id uuid);
grant select on pilot_files, fixture_period to authenticated;

prepare create_period(uuid,date,boolean) as
  select create_paye_period('20000000-0000-4000-8000-000000000001', $1, $2, $3);
prepare change_period(text,jsonb) as
  select change_paye_period('20000000-0000-4000-8000-000000000001', id, $1, $2) from fixture_period;
prepare link_file(text,text) as
  select change_paye_period('20000000-0000-4000-8000-000000000001', period.id, 'link',
    jsonb_build_object('requirement_code',$1,'version_id',file.id))
  from fixture_period as period cross join pilot_files as file where file.label = $2;

select ok(not has_function_privilege('anon','public.change_paye_period(uuid,uuid,text,jsonb)','execute'), 'Anonymous cannot change PAYE');
set local role authenticated;
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select throws_ok($$ execute create_period('30000000-0000-4000-8000-000000000002','2024-02-01',true) $$,
  'PT404', null, 'Entity assignment is enforced');
select throws_ok($$ execute create_period('30000000-0000-4000-8000-000000000001','2024-02-01',false) $$,
  'PT400', null, 'Opening a period requires applicability confirmation');
select throws_ok($$ execute create_period('30000000-0000-4000-8000-000000000001','2024-01-01',true) $$,
  'PT409', null, 'The rule must be effective for the reporting month');
reset role;
insert into fixture_period
select create_paye_period('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','2024-02-01',true);
set local role authenticated;
select is(create_paye_period('20000000-0000-4000-8000-000000000001','30000000-0000-4000-8000-000000000001','2024-02-01',true),
  (select id from fixture_period), 'Creation retry returns the same period');
select is((select read_paye_period('20000000-0000-4000-8000-000000000001', id) ->> 'period_end' from fixture_period),
  '2024-02-29', 'Uses the full reporting month including leap day');
select is((select read_paye_period('20000000-0000-4000-8000-000000000001', id) ->> 'due_on' from fixture_period),
  '2024-03-12', 'Computes the due date from the published fixture rule');
select throws_ok($$ execute link_file('payroll','Other entity') $$, 'PT409', null, 'Cross-entity evidence is blocked');
select throws_ok($$ execute link_file('payroll','Other month') $$, 'PT409', null, 'Evidence must match the full reporting period');
select throws_ok($$ execute link_file('payroll','Pending') $$, 'PT409', null, 'Evidence must be scanned and approved');
select throws_ok($$ execute change_period('submit','{}') $$, 'PT409', null, 'Cannot submit without evidence and reconciliation');
select lives_ok($$ execute link_file('payroll','Payroll') $$, 'The preparer can link approved preparation evidence');
select throws_ok($$ execute change_period('reconcile','{"payroll_total":"100","return_total":"99","note":"Fixture"}') $$,
  'PT409', null, 'Unresolved differences block reconciliation');
select lives_ok($$ execute change_period('reconcile','{"payroll_total":"100","return_total":"100.00","note":"Fixture reconciled"}') $$,
  'Matching totals can be reconciled');
select lives_ok($$ execute change_period('submit','{}') $$, 'The preparer can submit after reconciliation and evidence');
select throws_ok($$ execute change_period('approve','{}') $$, 'PT403', null, 'The preparer cannot approve their own period');

set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(list_paye_periods('20000000-0000-4000-8000-000000000001') -> 'periods', '[]'::jsonb, 'IT cannot see PAYE data');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select lives_ok($$ execute change_period('approve','{}') $$, 'A separate Client Owner can approve');
select throws_ok($$ execute change_period('close','{}') $$, 'PT409', null, 'Filing and its evidence are required for closure');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select throws_ok($$ execute link_file('payroll','Payroll') $$, 'PT409', null, 'Preparation evidence is frozen after approval');
select lives_ok($$ execute change_period('file','{"reference":"SYNTHETIC-1","filed_on":"2024-03-01"}') $$, 'Filing details can be recorded after approval');
select lives_ok($$ execute link_file('receipt','Receipt') $$, 'Approved filing evidence can be linked after approval');

reset role;
update storage.objects set version = gen_random_uuid()::text where name = (
  select version.object_key from compliance_work.document_versions as version join pilot_files using (id) where label = 'Payroll');
set local role authenticated;
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select throws_ok($$ execute change_period('close','{}') $$, 'PT409', null, 'Storage changes invalidate evidence before closure');
select lives_ok($$ execute change_period('return','{"note":"Verify the replacement payroll file"}') $$,
  'An approved period can be returned to rework stale evidence');
reset role;
update compliance_work.document_versions as version set scan_object_version = object.version
from storage.objects as object, pilot_files as file where file.label = 'Payroll' and file.id = version.id
  and object.bucket_id = 'compliance-evidence' and object.name = version.object_key;
set local role authenticated;
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select lives_ok($$ execute change_period('reconcile','{"payroll_total":"100","return_total":"100","note":"Fixture rechecked"}') $$, 'The returned period can be reconciled again');
execute change_period('submit','{}');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
execute change_period('approve','{}');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
execute change_period('file','{"reference":"SYNTHETIC-1","filed_on":"2024-03-01"}');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select lives_ok($$ execute change_period('close','{}') $$, 'Closure succeeds with approved evidence, reconciliation and filing');
select is((select read_paye_period('20000000-0000-4000-8000-000000000001', id) ->> 'status' from fixture_period), 'closed', 'The closed period is visible');
select throws_ok($$ execute change_period('return','{"note":"Change after closure"}') $$, 'PT409', null, 'Closed periods are frozen');
reset role;
select is((select count(*) from cms_audit.audit_logs where table_name = 'obligation_instances'
  and after_state ->> 'status' = 'closed' and actor_user_id = '10000000-0000-4000-8000-000000000002'
  and after_state ->> 'id' = (select id::text from fixture_period)), 1::bigint, 'One closure is audited with the reviewing owner');

select * from finish();
rollback;
