begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(31);

insert into auth.users (id) values
  ('10000000-0000-4000-8000-000000000001'), ('10000000-0000-4000-8000-000000000002'),
  ('10000000-0000-4000-8000-000000000003'), ('10000000-0000-4000-8000-000000000004');
insert into public.organisations (id, kind, name) values
  ('20000000-0000-4000-8000-000000000001', 'client', 'Upload workspace'),
  ('20000000-0000-4000-8000-000000000002', 'client', 'Other workspace');
insert into public.memberships (organisation_id, organisation_kind, user_id, role) values
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000001', 'client_owner'),
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000002', 'client_accountant'),
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000003', 'client_admin_it'),
  ('20000000-0000-4000-8000-000000000002', 'client', '10000000-0000-4000-8000-000000000004', 'client_owner');
insert into public.legal_entities (id, organisation_id, name) values
  ('30000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 'Main entity'),
  ('30000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001', 'Site-scoped entity'),
  ('30000000-0000-4000-8000-000000000003', '20000000-0000-4000-8000-000000000002', 'Other entity');
insert into public.sites (id, organisation_id, legal_entity_id, name)
values ('40000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
  '30000000-0000-4000-8000-000000000002', 'Site');
insert into public.client_accountant_assignments (organisation_id, user_id, legal_entity_id, site_id) values
  ('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002',
    '30000000-0000-4000-8000-000000000001', null),
  ('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000002',
    '30000000-0000-4000-8000-000000000002', '40000000-0000-4000-8000-000000000001');

set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000002';
select is(public.list_client_document_upload_entities('20000000-0000-4000-8000-000000000001'),
  '[{"id":"30000000-0000-4000-8000-000000000001","name":"Main entity"}]'::jsonb,
  'Accountants only see entities with an entity-wide assignment');
select is(public.list_client_document_upload_entities('20000000-0000-4000-8000-000000000002'), '[]'::jsonb,
  'An accountant cannot list upload options in another workspace');
select ok(not has_function_privilege('public.prepare_client_document_upload(uuid,uuid,uuid,uuid,date,date,text,text,bigint)', 'execute'),
  'A browser session cannot impersonate an actor at the registration RPC');
reset role;

prepare prepare_upload(uuid, uuid, text, bigint) as
  select public.prepare_client_document_upload(
    $1, '20000000-0000-4000-8000-000000000001', $2, '50000000-0000-4000-8000-000000000001',
    '2030-04-01', '2030-04-30', 'upload.csv', $3, $4
  );

select throws_ok($$ execute prepare_upload('10000000-0000-4000-8000-000000000002',
  '30000000-0000-4000-8000-000000000002', 'text/csv', 19) $$,
  'PT403', null, 'Site-only grants cannot register entity-wide uploads');
select throws_ok($$ execute prepare_upload('10000000-0000-4000-8000-000000000003',
  '30000000-0000-4000-8000-000000000001', 'text/csv', 19) $$,
  'PT403', null, 'Client IT cannot register document uploads');
select throws_ok($$ execute prepare_upload('10000000-0000-4000-8000-000000000004',
  '30000000-0000-4000-8000-000000000001', 'text/csv', 19) $$,
  'PT403', null, 'A different workspace owner cannot register a file here');
select throws_ok($$ execute prepare_upload('10000000-0000-4000-8000-000000000001',
  '30000000-0000-4000-8000-000000000001', 'application/octet-stream', 19) $$,
  'PT400', null, 'Unsupported file types are rejected');
select throws_ok($$ execute prepare_upload('10000000-0000-4000-8000-000000000001',
  '30000000-0000-4000-8000-000000000001', 'text/csv', 52428801) $$,
  'PT400', null, 'The bucket size limit is checked before creating an upload');

create temp table upload_result on commit drop as
select public.prepare_client_document_upload(
  '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001',
  '30000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000001',
  '2030-04-01', '2030-04-30', 'upload.csv', 'text/csv', 19
) as result;

select is((select result ->> 'ready_to_complete' from upload_result), 'false', 'A registered upload waits for its file');
select results_eq($$ execute prepare_upload('10000000-0000-4000-8000-000000000002',
  '30000000-0000-4000-8000-000000000001', 'text/csv', 19) $$,
  $$ select result from upload_result $$, 'A retry gets the same document, version and key');
select throws_ok($$ execute prepare_upload('10000000-0000-4000-8000-000000000002',
  '30000000-0000-4000-8000-000000000001', 'text/csv', 20) $$,
  'PT409', null, 'A request ID cannot be reused for different file metadata');

prepare complete_upload(uuid) as
  select public.complete_client_document_upload($1, '20000000-0000-4000-8000-000000000001',
    (select (result ->> 'version_id')::uuid from upload_result));

select throws_ok($$ execute complete_upload('10000000-0000-4000-8000-000000000001') $$,
  'PT404', null, 'Only the uploader can complete their registration');
select throws_ok($$ execute complete_upload('10000000-0000-4000-8000-000000000002') $$,
  'PT409', null, 'Registration cannot complete without a stored file');

insert into storage.objects (bucket_id, name, metadata)
select 'compliance-evidence', result ->> 'object_key', '{"size":20,"mimetype":"text/csv"}'
from upload_result;
select throws_ok($$ execute complete_upload('10000000-0000-4000-8000-000000000002') $$,
  'PT409', null, 'Storage metadata must match the registered file');
update storage.objects set metadata = '{"size":19,"mimetype":"text/csv"}'
where bucket_id = 'compliance-evidence' and name = (select result ->> 'object_key' from upload_result);

select results_eq($$ execute prepare_upload('10000000-0000-4000-8000-000000000002',
  '30000000-0000-4000-8000-000000000001', 'text/csv', 19) $$,
  $$ select result || '{"ready_to_complete":true}' from upload_result $$,
  'Retry after transfer skips issuing another grant');
select lives_ok($$ execute complete_upload('10000000-0000-4000-8000-000000000002') $$,
  'The registered uploader can confirm the matching stored file');

select ok(not has_function_privilege('authenticated',
  'public.prepare_client_document_replacement(uuid,uuid,uuid,uuid,text,text,bigint)', 'execute'),
  'Only the API service can register a replacement for a verified actor');

prepare prepare_replacement(uuid, uuid, uuid) as
  select public.prepare_client_document_replacement(
    $1, $2, (select (result ->> 'version_id')::uuid from upload_result), $3, 'corrected.csv', 'text/csv', 21
  );
select throws_ok($$ execute prepare_replacement('10000000-0000-4000-8000-000000000003',
  '20000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000002') $$,
  'PT404', null, 'Client IT cannot replace a document');
select throws_ok($$ execute prepare_replacement('10000000-0000-4000-8000-000000000004',
  '20000000-0000-4000-8000-000000000002', '50000000-0000-4000-8000-000000000002') $$,
  'PT404', null, 'A replacement cannot target a version in another workspace');
select throws_ok($$ execute prepare_replacement('10000000-0000-4000-8000-000000000002',
  '20000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000001') $$,
  'PT409', null, 'An initial upload request ID cannot be reused for a replacement');

create temp table replacements on commit drop as
select 'abandoned'::text as attempt, public.prepare_client_document_replacement(
  '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001',
  (result ->> 'version_id')::uuid, '50000000-0000-4000-8000-000000000002', 'abandoned.csv', 'text/csv', 21
) as result from upload_result;
insert into replacements
select 'confirmed', public.prepare_client_document_replacement(
  '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001',
  (result ->> 'version_id')::uuid, '50000000-0000-4000-8000-000000000003', 'corrected.csv', 'text/csv', 21
) from upload_result;

select is((select result ->> 'document_id' from replacements where attempt = 'confirmed'),
  (select result ->> 'document_id' from upload_result), 'A replacement keeps its document ID');
select isnt((select result ->> 'object_key' from replacements where attempt = 'confirmed'),
  (select result ->> 'object_key' from upload_result), 'A replacement has its own storage key');
select results_eq($$ execute prepare_replacement('10000000-0000-4000-8000-000000000002',
  '20000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000003') $$,
  $$ select result from replacements where attempt = 'confirmed' $$, 'Retrying a replacement reuses its registration');
select is(compliance_work.latest_uploaded_document_version((select (result ->> 'document_id')::uuid from upload_result)),
  (select (result ->> 'version_id')::uuid from upload_result), 'Pending transfers leave the prior version current');

insert into storage.objects (bucket_id, name, metadata)
select 'compliance-evidence', result ->> 'object_key', '{"size":21,"mimetype":"text/csv"}' from replacements;
prepare complete_replacement(text) as
  select public.complete_client_document_upload('10000000-0000-4000-8000-000000000002',
    '20000000-0000-4000-8000-000000000001', (select (result ->> 'version_id')::uuid from replacements where attempt = $1));
select lives_ok($$ execute complete_replacement('confirmed') $$, 'A new attempt can complete after an abandoned registration');
select lives_ok($$ execute complete_replacement('confirmed') $$, 'Replacement confirmation can be retried');
select throws_ok($$ execute complete_replacement('abandoned') $$,
  'PT409', null, 'A stale in-flight attempt cannot replace the newly uploaded version');
select is((select count(*) from cms_audit.audit_logs where table_name = 'compliance_work.document_versions'
  and after_state ->> 'id' = (select result ->> 'version_id' from replacements where attempt = 'confirmed')),
  1::bigint, 'Replacement confirmation records exactly one audit entry');
select results_eq($$
  select item ->> 'filename', item ->> 'is_current', item ->> 'scan_status'
  from jsonb_array_elements(public.list_client_documents(
    '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001',
    (select result ->> 'document_id' from upload_result), '2030-04-01', '2030-04-30', 0
  )) as listed(item) order by item ->> 'filename'
$$, $$ values ('corrected.csv'::text, 'true'::text, 'pending'::text), ('upload.csv', 'false', 'pending') $$,
  'Both confirmed versions keep their reporting period and the replacement starts a fresh scan');
select throws_ok($$ execute prepare_replacement('10000000-0000-4000-8000-000000000002',
  '20000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000004') $$,
  'PT409', null, 'A fresh request must target the latest uploaded version');

update public.client_accountant_assignments set revoked_at = now()
where user_id = '10000000-0000-4000-8000-000000000002' and site_id is null;
select throws_ok($$ execute complete_upload('10000000-0000-4000-8000-000000000002') $$,
  'PT404', null, 'Confirmation rechecks access after assignment revocation');

select * from finish();
rollback;
