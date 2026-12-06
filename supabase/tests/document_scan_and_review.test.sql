begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(19);

insert into auth.users (id) values
  ('10000000-0000-4000-8000-000000000001'), ('10000000-0000-4000-8000-000000000002'),
  ('10000000-0000-4000-8000-000000000003'), ('10000000-0000-4000-8000-000000000004');
insert into public.organisations (id, kind, name) values
  ('20000000-0000-4000-8000-000000000001', 'client', 'Document review workspace'),
  ('20000000-0000-4000-8000-000000000002', 'client', 'Unrelated workspace');
insert into public.memberships (organisation_id, organisation_kind, user_id, role) values
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000001', 'client_owner'),
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000002', 'client_owner'),
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000003', 'client_admin_it'),
  ('20000000-0000-4000-8000-000000000002', 'client', '10000000-0000-4000-8000-000000000004', 'client_owner');
insert into public.legal_entities (id, organisation_id, name) values
  ('30000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 'Test entity');
insert into compliance_work.documents (id, organisation_id, legal_entity_id, period_start, period_end)
values ('40000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
  '30000000-0000-4000-8000-000000000001', '2030-04-01', '2030-04-30');
insert into compliance_work.document_versions
  (id, organisation_id, document_id, version_number, original_filename, uploaded_by, content_type, size_bytes)
values
  ('50000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
   '40000000-0000-4000-8000-000000000001', 1, 'payroll.csv', '10000000-0000-4000-8000-000000000001',
   'text/csv', 16),
  ('50000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001',
   '40000000-0000-4000-8000-000000000001', 2, 'incomplete.csv', '10000000-0000-4000-8000-000000000001',
   'text/csv', 16);

prepare confirm_upload as
  update compliance_work.document_versions set uploaded_at = now()
  where id = '50000000-0000-4000-8000-000000000001';
select throws_ok($$ execute confirm_upload $$, 'PT409', null,
  'Confirmation requires a stored file');
insert into storage.objects (bucket_id, name, metadata)
select 'compliance-evidence', object_key, '{"size":16,"mimetype":"application/pdf"}'
from compliance_work.document_versions where id = '50000000-0000-4000-8000-000000000001';
select throws_ok($$ execute confirm_upload $$, 'PT409', null,
  'Confirmation rejects a stored file with a different content type');

prepare list_files(uuid, text, date, date) as
  select public.list_client_documents($1, '20000000-0000-4000-8000-000000000001', $2, $3, $4, 0);
prepare file_download(uuid) as
  select public.client_document_download_target($1, '20000000-0000-4000-8000-000000000001',
    '50000000-0000-4000-8000-000000000001');
prepare file_review(uuid, text, text) as
  select public.review_client_document($1, '20000000-0000-4000-8000-000000000001',
    '50000000-0000-4000-8000-000000000001', $2, $3);

select ok(not has_function_privilege('authenticated', 'public.review_client_document(uuid,uuid,uuid,text,text)', 'execute'),
  'Browser sessions cannot impersonate a reviewer');
select throws_ok($$ execute file_download('10000000-0000-4000-8000-000000000002') $$,
  'PT404', null, 'An unconfirmed version has no download grant');
select throws_ok($$ execute file_review('10000000-0000-4000-8000-000000000002', 'approved', null) $$,
  'PT404', null, 'An unconfirmed version cannot be reviewed');
update storage.objects set metadata = '{"size":16,"mimetype":"text/csv"}'
where bucket_id = 'compliance-evidence' and name = (select object_key from compliance_work.document_versions
  where id = '50000000-0000-4000-8000-000000000001');
select lives_ok($$ execute confirm_upload $$, 'Confirmation makes the matching stored file immediately available');
select is(jsonb_array_length(public.list_client_documents('10000000-0000-4000-8000-000000000002',
  '20000000-0000-4000-8000-000000000001', 'PAYROLL', '2030-04-10', null, 0)), 1,
  'The file list searches names and overlapping periods and excludes incomplete uploads');
select results_eq($$ execute list_files('10000000-0000-4000-8000-000000000002', null, '2030-05-01', null) $$,
  $$ select '[]'::jsonb $$, 'Non-overlapping periods are excluded');
select results_eq($$ execute list_files('10000000-0000-4000-8000-000000000003', null, null, null) $$,
  $$ select '[]'::jsonb $$, 'Client Admin / IT cannot list files');
select results_eq($$ execute list_files('10000000-0000-4000-8000-000000000004', null, null, null) $$,
  $$ select '[]'::jsonb $$, 'An unrelated owner cannot list files');
select lives_ok($$ execute file_download('10000000-0000-4000-8000-000000000002') $$,
  'A current member can download a confirmed version');
select throws_ok($$ execute file_download('10000000-0000-4000-8000-000000000004') $$,
  'PT404', null, 'Unrelated workspaces cannot download a confirmed version');
select throws_ok($$ execute file_review('10000000-0000-4000-8000-000000000001', 'approved', null) $$,
  'PT404', null, 'The uploader cannot review their own file');
select throws_ok($$ execute file_review('10000000-0000-4000-8000-000000000002', 'rejected', '   ') $$,
  'PT400', null, 'A rejection requires a note');
select results_eq($$ execute file_review('10000000-0000-4000-8000-000000000002', 'approved', null) $$,
  $$ select true $$, 'Another owner can record a review');
select results_eq($$ execute file_review('10000000-0000-4000-8000-000000000002', 'approved', null) $$,
  $$ select true $$, 'A matching review retry is idempotent');
select throws_ok($$ execute file_review('10000000-0000-4000-8000-000000000002', 'rejected', 'Second decision') $$,
  'PT409', null, 'A different decision cannot overwrite a review');
select is((select count(*) from cms_audit.audit_logs where table_name = 'compliance_work.document_reviews'
  and after_state ->> 'version_id' = '50000000-0000-4000-8000-000000000001'
  and actor_user_id = '10000000-0000-4000-8000-000000000002'), 1::bigint,
  'The review writes a single audit entry with the verified reviewer');

update storage.objects set version = gen_random_uuid()::text
where bucket_id = 'compliance-evidence' and name = (select object_key from compliance_work.document_versions
  where id = '50000000-0000-4000-8000-000000000001');
select throws_ok($$ execute file_download('10000000-0000-4000-8000-000000000002') $$,
  'PT409', null, 'Changing a confirmed storage object invalidates the download grant');

select * from finish();
deallocate confirm_upload;
deallocate list_files;
deallocate file_download;
deallocate file_review;
rollback;
