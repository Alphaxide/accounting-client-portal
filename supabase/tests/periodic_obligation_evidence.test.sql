begin;

create extension if not exists pgtap with schema extensions;
set local search_path = compliance_work, public, extensions;
select plan(14);

insert into auth.users (id) values
  ('10000000-0000-4000-8000-000000000001'),
  ('10000000-0000-4000-8000-000000000002');
insert into public.organisations (id, kind, name)
values ('20000000-0000-4000-8000-000000000001', 'client', 'Evidence test client');
insert into public.legal_entities (id, organisation_id, name)
values ('30000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 'Evidence test entity');
insert into compliance_library.compliance_areas (id, code, name)
values ('40000000-0000-4000-8000-000000000001', 'TEST_COMPLIANCE', 'Synthetic compliance');
insert into compliance_library.obligations (id, code)
values ('50000000-0000-4000-8000-000000000001', 'TEST-PERIODIC-001');
insert into compliance_library.obligation_versions (
  id, obligation_id, version, compliance_area_id, title, obligation_type, frequency,
  due_date_rule, applicability_rule, evidence_requirements, owner_role, risk, effective_from,
  source_reference, change_summary, author_user_id
) values (
  '60000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000001',
  1, '40000000-0000-4000-8000-000000000001', 'Synthetic periodic rule', 'test', 'monthly',
  '{"strategy":"test"}', '{"strategy":"test"}', '[{"code":"test_receipt","required":true}]',
  'client_accountant', 'low', '2100-01-01', 'Synthetic test fixture', 'First test version',
  '10000000-0000-4000-8000-000000000001'
);

prepare create_instance (uuid) as
insert into obligation_instances (
  id, organisation_id, legal_entity_id, obligation_id, obligation_version_id, period_start, period_end, due_on, prepared_by
) values (
  $1, '20000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001',
  '50000000-0000-4000-8000-000000000001', '60000000-0000-4000-8000-000000000001',
  '2100-01-01', '2100-01-31', '2100-02-15', '10000000-0000-4000-8000-000000000001'
);
select throws_ok($$ execute create_instance ('70000000-0000-4000-8000-000000000001') $$,
  '23514', 'Use the published periodic rule effective for this period', 'Draft rules cannot generate obligations');

update compliance_library.obligation_versions set status = 'in_review'
where id = '60000000-0000-4000-8000-000000000001';
update compliance_library.obligation_versions set status = 'published', reviewed_by = '10000000-0000-4000-8000-000000000002'
where id = '60000000-0000-4000-8000-000000000001';

select lives_ok($$ execute create_instance ('70000000-0000-4000-8000-000000000001') $$,
  'A published periodic rule can generate an obligation');
select throws_ok($$ execute create_instance ('70000000-0000-4000-8000-000000000002') $$,
  '23505', null, 'The same entity and period cannot generate a duplicate obligation');

update obligation_instances set status = 'submitted' where id = '70000000-0000-4000-8000-000000000001';
select throws_ok($$
  update obligation_instances set status = 'approved', approved_by = prepared_by
  where id = '70000000-0000-4000-8000-000000000001'
$$, '23514', null, 'A preparer cannot approve their own obligation');
update obligation_instances set status = 'approved', approved_by = '10000000-0000-4000-8000-000000000002'
where id = '70000000-0000-4000-8000-000000000001';
select throws_ok($$
  update obligation_instances set status = 'closed' where id = '70000000-0000-4000-8000-000000000001'
$$, '23514', 'Required evidence must be verified before closing an obligation', 'Missing evidence blocks closure');

prepare add_evidence (uuid, text, integer) as
insert into evidence_versions (
  id, obligation_instance_id, organisation_id, legal_entity_id, requirement_code, version, original_filename, uploaded_by
) values (
  $1, '70000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
  '30000000-0000-4000-8000-000000000001', $2, $3, 'sample.pdf', '10000000-0000-4000-8000-000000000001'
);
select throws_ok($$ execute add_evidence ('80000000-0000-4000-8000-000000000001', 'unrelated', 1) $$,
  '23514', 'Evidence must match a requirement on the obligation rule', 'Evidence must match a rule requirement');
execute add_evidence ('80000000-0000-4000-8000-000000000001', 'test_receipt', 1);
select is((select object_key from evidence_versions where id = '80000000-0000-4000-8000-000000000001'),
  '20000000-0000-4000-8000-000000000001/30000000-0000-4000-8000-000000000001/70000000-0000-4000-8000-000000000001/80000000-0000-4000-8000-000000000001',
  'Evidence keys are generated from scope and version identifiers');
select throws_ok($$
  update evidence_versions set status = 'verified', verified_by = '10000000-0000-4000-8000-000000000002'
  where id = '80000000-0000-4000-8000-000000000001'
$$, '23514', 'Invalid evidence workflow transition', 'Pending uploads cannot skip quarantine and scanning');
update evidence_versions set status = 'quarantined' where id = '80000000-0000-4000-8000-000000000001';
update evidence_versions set status = 'clean', sha256 = repeat('a', 64)
where id = '80000000-0000-4000-8000-000000000001';
select throws_ok($$
  update evidence_versions set status = 'verified', verified_by = uploaded_by
  where id = '80000000-0000-4000-8000-000000000001'
$$, '23514', null, 'An uploader cannot verify their own evidence');
update evidence_versions set status = 'verified', verified_by = '10000000-0000-4000-8000-000000000002'
where id = '80000000-0000-4000-8000-000000000001';

execute add_evidence ('80000000-0000-4000-8000-000000000002', 'test_receipt', 2);
select throws_ok($$
  update obligation_instances set status = 'closed' where id = '70000000-0000-4000-8000-000000000001'
$$, '23514', 'Required evidence must be verified before closing an obligation', 'A newer pending version blocks closure');
update evidence_versions set status = 'quarantined' where id = '80000000-0000-4000-8000-000000000002';
update evidence_versions set status = 'clean', sha256 = repeat('b', 64)
where id = '80000000-0000-4000-8000-000000000002';
update evidence_versions set status = 'verified', verified_by = '10000000-0000-4000-8000-000000000002'
where id = '80000000-0000-4000-8000-000000000002';
select lives_ok($$
  update obligation_instances set status = 'closed' where id = '70000000-0000-4000-8000-000000000001'
$$, 'Verified current evidence permits closure');
select throws_ok($$ execute add_evidence ('80000000-0000-4000-8000-000000000003', 'test_receipt', 3) $$,
  '23514', 'Evidence is frozen on a closed obligation', 'A closed obligation freezes evidence changes');

select is((
  select count(*) from cms_audit.audit_logs where table_name = 'obligation_instances'
    and after_state ->> 'id' = '70000000-0000-4000-8000-000000000001' and after_state ->> 'status' = 'closed'
), 1::bigint, 'Closure writes an audit event');

set local role authenticated;
select throws_ok($$ select * from compliance_work.evidence_versions $$, '42501', null,
  'Ordinary portal sessions cannot read internal evidence metadata directly');

reset role;
select * from finish();
rollback;
