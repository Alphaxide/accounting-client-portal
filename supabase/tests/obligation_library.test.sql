begin;

create extension if not exists pgtap with schema extensions;
set local search_path = compliance_library, public, extensions;
select plan(12);

insert into auth.users (id) values
  ('10000000-0000-4000-8000-000000000001'),
  ('10000000-0000-4000-8000-000000000002');

insert into compliance_areas (id, code, name)
values ('20000000-0000-4000-8000-000000000001', 'TEST_AREA', 'Test compliance area');

insert into obligations (id, code)
values ('30000000-0000-4000-8000-000000000001', 'TEST-RULE-001');

insert into obligation_versions (
  obligation_id, version, compliance_area_id, title, obligation_type, frequency, owner_role,
  risk, effective_from, source_reference, change_summary, author_user_id
) values
  ('30000000-0000-4000-8000-000000000001', 1, '20000000-0000-4000-8000-000000000001',
    'Test rule', 'filing', 'monthly', 'client_accountant', 'medium', '2030-01-01',
    'Test register, row 1', 'First test version', '10000000-0000-4000-8000-000000000001'),
  ('30000000-0000-4000-8000-000000000001', 2, '20000000-0000-4000-8000-000000000001',
    'Test rule', 'filing', 'monthly', 'client_accountant', 'medium', '2030-01-01',
    'Test register, row 2', 'Next test version', '10000000-0000-4000-8000-000000000001');

select throws_ok($$
  update obligation_versions set status = 'published' where version = 1
$$, '23514', 'Use the draft, review and publish workflow', 'Drafts cannot skip review');
select throws_ok($$
  update obligation_versions set status = 'in_review' where version = 1
$$, '23514', null, 'Review requires due-date and applicability configuration');

update obligation_versions set
  status = 'in_review',
  due_date_rule = '{"strategy":"test-only"}',
  applicability_rule = '{"strategy":"test-only"}'
where version in (1, 2);

select throws_ok($$
  update obligation_versions set status = 'published', reviewed_by = author_user_id where version = 1
$$, '23514', null, 'The author cannot publish as the reviewer');
select throws_ok($$
  update obligation_versions set status = 'published', title = 'Different content',
    reviewed_by = '10000000-0000-4000-8000-000000000002' where version = 1
$$, '23514', 'Publication must preserve the reviewed content', 'Publishing cannot replace reviewed content');

update obligation_versions set status = 'published',
  reviewed_by = '10000000-0000-4000-8000-000000000002' where version = 1;

select ok((select reviewed_at is not null from obligation_versions where version = 1),
  'Publishing records the review time');
select throws_ok($$
  update obligation_versions set title = 'Edited publication' where version = 1
$$, '23514', 'Published obligation versions are immutable', 'Published versions cannot be edited');
select throws_ok($$
  delete from obligation_versions where version = 1
$$, '23514', 'Published obligation versions are immutable', 'Published versions cannot be deleted');
select throws_ok($$
  update obligations set code = 'TEST-RULE-002'
$$, '23514', 'Published catalogue identifiers are stable', 'Catalogue identifiers cannot be renamed');
select throws_ok($$
  update obligation_versions set status = 'published',
    reviewed_by = '10000000-0000-4000-8000-000000000002' where version = 2
$$, '23505', null, 'One published version can take effect per obligation and date');

update obligation_versions set status = 'draft', effective_from = '2030-02-01' where version = 2;
update obligation_versions set status = 'in_review' where version = 2;
update obligation_versions set status = 'published',
  reviewed_by = '10000000-0000-4000-8000-000000000002' where version = 2;
select is((select count(*) from obligation_versions where status = 'published'), 2::bigint,
  'Superseding versions preserve history and take effect on distinct dates');
select is((
  select count(*) from cms_audit.audit_logs where table_name = 'obligation_versions'
    and operation = 'UPDATE' and before_state ->> 'status' = 'in_review'
    and after_state ->> 'status' = 'published'
    and after_state ->> 'obligation_id' = '30000000-0000-4000-8000-000000000001'
), 2::bigint, 'Publications write audit events in the same transaction');

set local role authenticated;
select throws_ok($$ select * from compliance_library.obligation_versions $$, '42501', null,
  'Ordinary portal sessions cannot access the internal library directly');

reset role;
select * from finish();
rollback;
