begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(29);

insert into auth.users (id) values
  ('10000000-0000-4000-8000-000000000001'), ('10000000-0000-4000-8000-000000000002'),
  ('10000000-0000-4000-8000-000000000003'), ('10000000-0000-4000-8000-000000000004');
insert into public.platform_memberships (user_id) values
  ('10000000-0000-4000-8000-000000000001'), ('10000000-0000-4000-8000-000000000003');
insert into public.organisations (id, kind, name) values ('20000000-0000-4000-8000-000000000001', 'client', 'Client');
insert into public.memberships (organisation_id, organisation_kind, user_id, role)
values ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000002', 'client_owner');

select ok(not has_function_privilege('anon', 'public.list_obligation_catalogue()', 'execute'),
  'Anonymous sessions cannot read the library');

set local role authenticated;
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select is(list_obligation_catalogue() ->> 'can_import', 'true', 'An active Platform Super Admin can import during the pilot');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000004","aal":"aal2"}';
select throws_ok('select list_obligation_catalogue()', 'PT403', null, 'MFA alone does not grant library access');
select throws_ok('select import_paye_pilot_draft()', 'PT403', null, 'MFA alone does not grant import access');

set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select lives_ok('select import_paye_pilot_draft()', 'The source row imports as a draft');
select is(import_paye_pilot_draft(), import_paye_pilot_draft(), 'Retrying returns the same version');
select ok((select rule ->> 'status' = 'draft' and rule ->> 'effective_from' is null and rule ->> 'risk' is null
    and rule -> 'due_date_rule' = '{}'::jsonb and rule -> 'applicability_rule' = '{}'::jsonb
    and rule -> 'evidence_requirements' = '[]'::jsonb
  from jsonb_array_elements(list_obligation_catalogue() -> 'rules') as rules(rule)
  where rule ->> 'code' = 'TAX-PAYE-001'),
  'Imported drafts retain missing values for adviser review');
reset role;

select is((select count(*) from cms_audit.audit_logs
  where table_name = 'obligation_versions' and operation = 'INSERT'
    and actor_user_id = '10000000-0000-4000-8000-000000000001' and after_state ->> 'title' = 'PAYE computation and return filing'),
  1::bigint, 'The import records one version audit entry with the authenticated author');
select throws_ok($$
  update compliance_library.obligation_versions
  set status = 'in_review', due_date_rule = '{"test":true}', applicability_rule = '{"test":true}'
  where obligation_id = (select id from compliance_library.obligations where code = 'TAX-PAYE-001')
$$, '23514', null, 'An incomplete draft cannot move to review');

set local role authenticated;
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select ok(list_obligation_catalogue() -> 'rules' = '[]'::jsonb
  and list_obligation_catalogue() ->> 'can_import' = 'false', 'Workspace members see published rules only');
reset role;

-- Synthetic configuration exercises the full workflow inside the rolled-back test.
create temp table catalogue_fixture (configuration jsonb, initial_updated_at timestamptz);
insert into catalogue_fixture
select '{"owner_role":"Test role","effective_from":"2030-01-01","risk":"low","due_date_rule":{"fixture":true},
  "applicability_rule":{"fixture":true},"trigger_rule":{},"evidence_requirements":[{"code":"receipt","required":true}]}'::jsonb,
  updated_at from compliance_library.obligation_versions where title = 'PAYE computation and return filing';
grant select on catalogue_fixture to authenticated;

prepare change_rule(text, jsonb, text) as
  select change_obligation_rule((rule ->> 'version_id')::uuid, (rule ->> 'updated_at')::timestamptz, $1,
    case when $1 in ('save', 'submit') then configuration || coalesce($2, '{}'::jsonb) end, $3)
  from jsonb_array_elements(list_obligation_catalogue() -> 'rules') as rules(rule) cross join catalogue_fixture
  where rule ->> 'code' = 'TAX-PAYE-001';


set local role authenticated;
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select throws_ok($$
  execute change_rule('submit', '{"owner_role":"Test role","due_date_rule":{},"applicability_rule":{},"trigger_rule":{},"evidence_requirements":[]}', null)
$$, 'PT400', null, 'The author cannot submit an incomplete rule');
select throws_ok($$
  execute change_rule('save', '{"evidence_requirements":[{"code":"receipt","required":"yes"}]}', null)
$$, 'PT400', null, 'Evidence flags must be booleans');
select lives_ok($$ execute change_rule('save', null, null) $$, 'The author can save a draft');
select throws_ok($$
  select change_obligation_rule((rule ->> 'version_id')::uuid, initial_updated_at, 'save', configuration, null)
  from jsonb_array_elements(list_obligation_catalogue() -> 'rules') as rules(rule) cross join catalogue_fixture
  where rule ->> 'code' = 'TAX-PAYE-001'
$$, 'PT409', null, 'A stale editor cannot overwrite a newer version');
select lives_ok($$ execute change_rule('submit', null, null) $$,
  'The author can submit a complete rule');
select throws_ok($$ execute change_rule('publish', null, null) $$, 'PT403', null, 'The author cannot publish their own work');

set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(list_obligation_catalogue() #>> '{rules,0,can_review}', 'true', 'A separate platform administrator can review');
select throws_ok($$ execute change_rule('return', null, '') $$, 'PT400', null, 'Returning a draft requires a note');
select lives_ok($$ execute change_rule('return', null, 'Confirm the source') $$, 'The reviewer can return the draft');
select is(list_obligation_catalogue() #>> '{rules,0,return_note}', 'Confirm the source', 'The reviewer note is retained');
select throws_ok($$ execute change_rule('save', null, null) $$,
  'PT403', null, 'A reviewer cannot edit the author’s draft');

set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select lives_ok($$ execute change_rule('submit', null, null) $$, 'The author can resubmit');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000003","aal":"aal1"}';
select lives_ok($$ execute change_rule('publish', null, null) $$, 'A separate administrator can publish');
select throws_ok($$ execute change_rule('return', null, 'Change after publication') $$,
  'PT409', null, 'A published version is immutable');

set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000002","aal":"aal1"}';
select is(list_obligation_catalogue() #>> '{rules,0,status}', 'published', 'Workspace members can read published rules');
select is(list_obligation_catalogue() #>> '{rules,0,review_notes}', null, 'Internal review notes stay private');
select throws_ok($$
  select change_obligation_rule(null, null, 'publish', null, null)
$$, 'PT403', null, 'Workspace membership alone cannot change a rule');
reset role;

select is((select count(*) from cms_audit.audit_logs
  where table_name = 'obligation_versions' and operation = 'UPDATE'
    and actor_user_id = '10000000-0000-4000-8000-000000000003'
    and after_state ->> 'status' = 'published'),
  1::bigint, 'Publication is audited with the reviewer identity');

update public.platform_memberships set revoked_at = now() where user_id = '10000000-0000-4000-8000-000000000001';
set local role authenticated;
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
select throws_ok('select import_paye_pilot_draft()', 'PT403', null, 'Revocation removes import access immediately');
reset role;

select * from finish();
rollback;
