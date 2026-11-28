begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(15);

insert into auth.users (id) values ('10000000-0000-4000-8000-000000000001');
insert into public.organisations (id, kind, name) values
  ('20000000-0000-4000-8000-000000000001', 'client', 'First document company'),
  ('20000000-0000-4000-8000-000000000002', 'client', 'Other document company');
insert into public.legal_entities (id, organisation_id, name)
values ('30000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 'Document entity');

create temp table initial_document_upload on commit drop as
select * from compliance_work.register_document(
  '20000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001',
  '2030-04-01', '2030-04-30', 'April payroll.pdf', '10000000-0000-4000-8000-000000000001'
);

select is((select version_number from initial_document_upload), 1, 'A new document starts at version one');
select ok((select id is not null and document_id is not null and id <> document_id from initial_document_upload),
  'Registration creates distinct document and version IDs');
select is((select object_key from initial_document_upload),
  (select organisation_id::text || '/' || document_id::text || '/' || id::text from initial_document_upload),
  'The first upload key is scoped by company, document and version');
select is((select original_filename from initial_document_upload), 'April payroll.pdf',
  'The original filename is stored separately from the object key');
select results_eq($$
  select legal_entity_id, period_start, period_end from compliance_work.documents
  where id = (select document_id from initial_document_upload)
$$, $$
  values ('30000000-0000-4000-8000-000000000001'::uuid, '2030-04-01'::date, '2030-04-30'::date)
$$, 'The document retains its legal entity and reporting period');
select ok(not exists (
  select 1 from compliance_work.obligation_instances
  where organisation_id = '20000000-0000-4000-8000-000000000001'
), 'A document can be registered without an obligation');

create temp table replacement_document_upload on commit drop as
select replacement.*
from initial_document_upload as first
cross join lateral compliance_work.register_document_replacement(
  first.organisation_id, first.document_id, first.id,
  'April payroll.pdf', '10000000-0000-4000-8000-000000000001'
) as replacement;

select is((select document_id from replacement_document_upload), (select document_id from initial_document_upload),
  'A replacement retains the document ID even if the filename is the same');
select is((select version_number from replacement_document_upload), 2, 'A replacement advances the version number');
select isnt((select object_key from replacement_document_upload), (select object_key from initial_document_upload),
  'A replacement receives its own private storage key');
select results_eq($$
  select version_number from compliance_work.document_versions
  where document_id = (select document_id from initial_document_upload)
  order by version_number
$$, $$ values (1), (2) $$, 'The original version remains available in the document history');

select throws_ok($$
  select compliance_work.register_document_replacement(
    organisation_id, document_id, id, 'Retry.pdf', '10000000-0000-4000-8000-000000000001'
  ) from initial_document_upload
$$, '23505', null, 'A stale or repeated replacement cannot fork the version history');
select throws_ok($$
  select compliance_work.register_document_replacement(
    '20000000-0000-4000-8000-000000000002', document_id, id, 'Wrong company.pdf',
    '10000000-0000-4000-8000-000000000001'
  ) from replacement_document_upload
$$, '22023', 'Previous document version was not found in this scope',
  'A company cannot replace a version in another company');
select throws_ok($$
  select compliance_work.register_document(
    '20000000-0000-4000-8000-000000000002', '30000000-0000-4000-8000-000000000001',
    '2030-04-01', '2030-04-30', 'Wrong entity.pdf', '10000000-0000-4000-8000-000000000001'
  )
$$, '23503', null, 'A document must use a legal entity belonging to its company');
select throws_ok($$
  update compliance_work.document_versions set id = gen_random_uuid()
  where id = (select id from initial_document_upload)
$$, '23514', 'Document version identity and storage path are immutable', 'A version ID cannot change after registration');

set local role authenticated;
select throws_ok($$ select * from compliance_work.document_versions $$,
  '42501', null, 'Portal sessions cannot read private document version metadata directly');
reset role;

select * from finish();
rollback;
