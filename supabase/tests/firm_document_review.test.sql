begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(19);

insert into auth.users (id) values
  ('10000000-0000-4000-8000-000000000001'), ('10000000-0000-4000-8000-000000000002'),
  ('10000000-0000-4000-8000-000000000003');
insert into public.organisations (id, kind, name) values
  ('20000000-0000-4000-8000-000000000001', 'client', 'Client'),
  ('20000000-0000-4000-8000-000000000002', 'firm', 'Assigned firm');
insert into public.memberships (organisation_id, organisation_kind, user_id, role) values
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000001', 'client_owner'),
  ('20000000-0000-4000-8000-000000000002', 'firm', '10000000-0000-4000-8000-000000000002', 'firm_partner_owner'),
  ('20000000-0000-4000-8000-000000000002', 'firm', '10000000-0000-4000-8000-000000000003', 'firm_admin_it');
insert into public.legal_entities (id, organisation_id, name) values
  ('30000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 'Covered entity'),
  ('30000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001', 'Other entity');
insert into public.client_engagements
  (id, client_organisation_id, firm_organisation_id, service_scope, status, starts_at, approved_at)
values ('50000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
  '20000000-0000-4000-8000-000000000002', 'Document review', 'approved', now(), now());
insert into public.client_engagement_scopes
  (id, engagement_id, client_organisation_id, firm_organisation_id, legal_entity_id)
values ('60000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000001',
  '20000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000002', '30000000-0000-4000-8000-000000000001');
insert into public.client_engagement_assignments
  (scope_id, engagement_id, client_organisation_id, firm_organisation_id, user_id)
select id, engagement_id, client_organisation_id, firm_organisation_id, '10000000-0000-4000-8000-000000000002'
from public.client_engagement_scopes where id = '60000000-0000-4000-8000-000000000001';

create temp table test_versions on commit drop as
select variant.label, registered.id
from (values ('covered', 1, 1), ('own upload', 1, 2), ('unconfirmed', 1, 1), ('out of scope', 2, 1)) as variant(label, entity, uploader)
cross join lateral compliance_work.register_document(
  '20000000-0000-4000-8000-000000000001',
  ('30000000-0000-4000-8000-00000000000' || variant.entity)::uuid, '2030-04-01', '2030-04-30', variant.label || '.csv',
  ('10000000-0000-4000-8000-00000000000' || variant.uploader)::uuid
) as registered;
insert into storage.objects (bucket_id, name, metadata)
select 'compliance-evidence', version.object_key, '{"size":12,"mimetype":"text/csv"}'
from compliance_work.document_versions as version join test_versions using (id);
update compliance_work.document_versions as version
set uploaded_at = now(), size_bytes = 12, content_type = 'text/csv'
from test_versions as fixture
where version.id = fixture.id and fixture.label <> 'unconfirmed';

prepare firm_list(uuid) as
  select public.list_firm_documents($1, '20000000-0000-4000-8000-000000000002',
    '50000000-0000-4000-8000-000000000001', null, null, null, 0);
prepare firm_review(text) as
  select public.review_firm_document('10000000-0000-4000-8000-000000000002',
    '20000000-0000-4000-8000-000000000002', '50000000-0000-4000-8000-000000000001',
    (select id from test_versions where label = $1), 'approved', 'Checked');
prepare firm_download(text) as
  select public.firm_document_download_target('10000000-0000-4000-8000-000000000002',
    '20000000-0000-4000-8000-000000000002', '50000000-0000-4000-8000-000000000001',
    (select id from test_versions where label = $1));

select ok(not has_function_privilege('authenticated',
  'public.review_firm_document(uuid,uuid,uuid,uuid,text,text)', 'execute'), 'RPC cannot impersonate a reviewer');
select throws_ok($$ execute firm_list('10000000-0000-4000-8000-000000000002') $$, 'PT404', null, 'Metadata scopes do not grant document access');
update public.client_engagement_scopes set allows_document_review = true where id = '60000000-0000-4000-8000-000000000001';
set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000002';
select is(read_workspace_navigation('20000000-0000-4000-8000-000000000002') #>> '{engagements,0,can_review_documents}',
  'true', 'Workspace navigation offers review for the permitted engagement');
reset role;
select results_eq($$
  select item ->> 'filename', item ->> 'can_review' from jsonb_array_elements(public.list_firm_documents(
    '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002',
    '50000000-0000-4000-8000-000000000001', null, null, null, 0
  )) as listed(item) order by item ->> 'filename' $$,
  $$ values ('covered.csv'::text, 'true'::text), ('own upload.csv', 'false') $$,
  'List contains confirmed covered documents with correct review availability');
select throws_ok($$ execute firm_list('10000000-0000-4000-8000-000000000003') $$, 'PT404', null, 'Firm IT cannot list documents');
select throws_ok($$ execute firm_download('out of scope') $$, 'PT404', null, 'Unassigned entities cannot be downloaded');
select throws_ok($$ execute firm_download('unconfirmed') $$, 'PT404', null, 'Unconfirmed versions cannot be downloaded');
select lives_ok($$ execute firm_download('covered') $$, 'Confirmed files within the engagement can be signed');
select throws_ok($$ execute firm_review('unconfirmed') $$, 'PT404', null, 'Unconfirmed versions cannot be approved');
select throws_ok($$ execute firm_review('own upload') $$, 'PT404', null, 'Partners cannot approve their own file');
select lives_ok($$ execute firm_review('covered') $$, 'Partners can approve a covered clean version');
select lives_ok($$ execute firm_review('covered') $$, 'The same firm decision can be retried');
select is((select count(*) from cms_audit.audit_logs
  where table_name = 'compliance_work.firm_document_reviews'
    and actor_user_id = '10000000-0000-4000-8000-000000000002'
    and organisation_id = '20000000-0000-4000-8000-000000000001'
    and after_state ->> 'engagement_id' = '50000000-0000-4000-8000-000000000001'
    and after_state ->> 'version_id' = (select id::text from test_versions where label = 'covered')),
  1::bigint, 'A retried firm review records one audit entry on the client organisation');
select is((select count(*) from compliance_work.document_reviews where version_id = (select id from test_versions where label = 'covered')),
  0::bigint, 'Firm approval leaves the client decision open');
select is(public.list_client_documents('10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
  'covered.csv', null, null, 0) #>> '{0,firm_accepted}', 'true', 'The client sees the firm acceptance of this version');
update storage.objects set version = gen_random_uuid()::text
where name = (select object_key from compliance_work.document_versions join test_versions using (id) where label = 'covered');
select throws_ok($$ execute firm_download('covered') $$, 'PT409', null, 'A changed storage object cannot be downloaded');
select throws_ok($$ execute firm_review('covered') $$, 'PT409', null, 'A changed storage object cannot be approved');
update public.client_engagements set status = 'suspended' where id = '50000000-0000-4000-8000-000000000001';
select throws_ok($$ execute firm_review('covered') $$, 'PT404', null, 'Suspension revokes review access');
select throws_ok($$ execute firm_list('10000000-0000-4000-8000-000000000002') $$, 'PT404', null, 'Suspension also removes list access');

select * from finish();
rollback;
