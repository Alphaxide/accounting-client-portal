begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(22);

insert into auth.users (id) values
  ('10000000-0000-4000-8000-000000000001'),
  ('10000000-0000-4000-8000-000000000002'),
  ('10000000-0000-4000-8000-000000000003');
insert into public.organisations (id, kind, name) values
  ('20000000-0000-4000-8000-000000000001', 'client', 'Storage owner'),
  ('20000000-0000-4000-8000-000000000002', 'client', 'Separate workspace');
insert into public.memberships (organisation_id, organisation_kind, user_id, role) values
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000001', 'client_owner'),
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000002', 'client_admin_it'),
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000003', 'client_accountant');
insert into compliance_work.storage_connections (id, organisation_id, provider, destination_ref, name, enabled) values
  ('30000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 'google_drive', 'test-drive/test-folder', 'Private shared drive', true),
  ('30000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', 'onedrive', 'test-drive/folder', 'Another organisation', true),
  ('30000000-0000-4000-8000-000000000003', '20000000-0000-4000-8000-000000000001', 'google_cloud_storage', 'test-bucket', 'Awaiting verification', false);
select throws_ok($$ update compliance_work.storage_connections set destination_ref = 'second-folder'
  where id = '30000000-0000-4000-8000-000000000001' $$, 'PT409', null, 'A connection cannot be reassigned to a different target');
select throws_ok($$ insert into compliance_work.storage_connections (id, organisation_id, provider, destination_ref, name)
  values ('30000000-0000-4000-8000-000000000004', '20000000-0000-4000-8000-000000000002',
    'google_drive', 'test-drive/test-folder', 'Duplicate target') $$, '23505', null, 'Two organisations cannot share a destination');
insert into public.legal_entities (id, organisation_id, name) values
  ('40000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 'Legal entity');
insert into compliance_work.documents (id, organisation_id, legal_entity_id, period_start, period_end) values
  ('50000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
   '40000000-0000-4000-8000-000000000001', '2030-04-01', '2030-04-30');
insert into compliance_work.document_versions
  (id, organisation_id, document_id, version_number, original_filename, uploaded_by, content_type, size_bytes)
values
  ('60000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
   '50000000-0000-4000-8000-000000000001', 1, 'synthetic.csv',
   '10000000-0000-4000-8000-000000000001', 'text/csv', 16);
insert into storage.objects (bucket_id, name, metadata)
select 'compliance-evidence', object_key, '{"size":16,"mimetype":"text/csv"}'
from compliance_work.document_versions where id = '60000000-0000-4000-8000-000000000001';

select ok(not has_function_privilege('authenticated', 'public.claim_document_storage_transfer()', 'execute')
  and not has_function_privilege('authenticated', 'public.client_document_storage_download(uuid,uuid,uuid)', 'execute')
  and not has_function_privilege('anon', 'public.read_document_storage(uuid)', 'execute'), 'Worker and settings functions enforce role boundaries');

set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000003';
select throws_ok($$ select public.read_document_storage('20000000-0000-4000-8000-000000000001') $$,
  'PT404', null, 'Accountants cannot administer workspace storage');
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000002';
select is(public.read_document_storage('20000000-0000-4000-8000-000000000001') -> 'selected', 'null'::jsonb,
  'No preference means private Supabase Storage');
select is(jsonb_array_length(public.read_document_storage('20000000-0000-4000-8000-000000000001') -> 'connections'), 1,
  'Only enabled connections in this tenant are offered');
select throws_ok($$ select public.select_document_storage('20000000-0000-4000-8000-000000000001',
  '30000000-0000-4000-8000-000000000002') $$, 'PT404', null, 'A foreign workspace destination cannot be selected');
select throws_ok($$ select public.select_document_storage('20000000-0000-4000-8000-000000000001',
  '30000000-0000-4000-8000-000000000003') $$, 'PT404', null, 'An unverified destination cannot be selected');
select lives_ok($$ select public.select_document_storage('20000000-0000-4000-8000-000000000001',
  '30000000-0000-4000-8000-000000000001') $$, 'Client Admin / IT can select an enabled connection');
reset role;

update compliance_work.document_versions set uploaded_at = now() where id = '60000000-0000-4000-8000-000000000001';
select is(public.claim_document_storage_transfer(), null::jsonb, 'A confirmed upload without a checksum cannot be copied');
set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000001';
select lives_ok($$ select public.select_document_storage('20000000-0000-4000-8000-000000000001', null) $$,
  'The owner can restore private Supabase as the default');
reset role;

-- Simulate a legacy upload whose checksum was recorded by the former scan worker.
update compliance_work.document_versions set scan_sha256 = repeat('5', 64)
where id = '60000000-0000-4000-8000-000000000001';
select ok((select compliance_work.scanned_object_matches(version)
  from compliance_work.document_versions as version where id = '60000000-0000-4000-8000-000000000001'),
  'The confirmed version is tied to the stored object');
create temp table storage_test_transfer as select public.claim_document_storage_transfer() as job;
select is((select job ->> 'connection_id' from storage_test_transfer), '30000000-0000-4000-8000-000000000001',
  'An upload remains pinned to the destination selected at confirmation');
select is(public.reserve_document_storage_remote_id('60000000-0000-4000-8000-000000000001',
  (select (job ->> 'lease')::uuid from storage_test_transfer), 'remote-file'), 'remote-file', 'The worker reserves a stable retry ID');
select ok(public.finish_document_storage_transfer('60000000-0000-4000-8000-000000000001',
  (select (job ->> 'lease')::uuid from storage_test_transfer), null, null, null), 'A failed transfer can be recorded for retry');
select is(public.claim_document_storage_transfer(), null::jsonb, 'A failed transfer waits before retrying');
update compliance_work.storage_transfers set available_at = '-infinity'
where version_id = '60000000-0000-4000-8000-000000000001';
update storage_test_transfer set job = public.claim_document_storage_transfer();
select is((select job ->> 'pending_remote_id' from storage_test_transfer), 'remote-file',
  'The retry reuses the original destination ID');
select is(public.finish_document_storage_transfer('60000000-0000-4000-8000-000000000001',
  (select (job ->> 'lease')::uuid from storage_test_transfer), 'remote-file', '1', repeat('a', 64)), false,
  'A transfer with a checksum different from the scan cannot complete');
select ok(public.finish_document_storage_transfer('60000000-0000-4000-8000-000000000001',
  (select (job ->> 'lease')::uuid from storage_test_transfer), 'remote-file', '1', repeat('5', 64)),
  'The exact scanned version can be recorded as copied');
select is(public.client_document_storage_download('10000000-0000-4000-8000-000000000001',
  '20000000-0000-4000-8000-000000000001', '60000000-0000-4000-8000-000000000001') #>> '{storage_copy,remote_id}',
  'remote-file', 'An authorised download receives the verified version location');
select throws_ok($$ select public.client_document_storage_download('10000000-0000-4000-8000-000000000001',
  '20000000-0000-4000-8000-000000000002', '60000000-0000-4000-8000-000000000001') $$, 'PT404', null,
  'A cross-workspace download cannot obtain the external version location');
select ok(exists (select 1 from cms_audit.audit_logs where table_name = 'storage_preferences'
  and actor_user_id = '10000000-0000-4000-8000-000000000002'
  and after_state ->> 'connection_id' = '30000000-0000-4000-8000-000000000001'),
  'The audit trail identifies the administrator who selected the destination');

select * from finish();
rollback;
