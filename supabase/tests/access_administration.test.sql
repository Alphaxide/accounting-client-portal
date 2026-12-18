begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(31);

insert into auth.users (id, email) values
  ('10000000-0000-4000-8000-000000000001','admin@example.com'),
  ('10000000-0000-4000-8000-000000000002','owner@example.com'),
  ('10000000-0000-4000-8000-000000000003','partner@example.com'),
  ('10000000-0000-4000-8000-000000000004','accountant@example.com');
insert into public.platform_memberships (user_id) values ('10000000-0000-4000-8000-000000000001');
insert into public.organisations (id, kind, name) values
  ('20000000-0000-4000-8000-000000000001','client','Client fixture'),
  ('20000000-0000-4000-8000-000000000002','firm','Firm fixture');
insert into public.legal_entities (id, organisation_id, name) values
  ('30000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001','Entity fixture');
insert into public.sites (id, organisation_id, legal_entity_id, name) values
  ('40000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001',
   '30000000-0000-4000-8000-000000000001','Site fixture');
insert into public.memberships (organisation_id, organisation_kind, user_id, role) values
  ('20000000-0000-4000-8000-000000000001','client','10000000-0000-4000-8000-000000000002','client_owner');
insert into public.client_engagements (id, client_organisation_id, firm_organisation_id, service_scope, starts_at)
values ('50000000-0000-4000-8000-000000000001','20000000-0000-4000-8000-000000000001',
  '20000000-0000-4000-8000-000000000002','Fixture services','2020-01-01T00:00:00Z');

select ok(not has_function_privilege('anon','public.read_access_admin()','execute'), 'Anonymous callers cannot read administration');
set local role authenticated;
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000002","aal":"aal2"}';
select is(can_access_admin(), false, 'A client owner is not a platform admin');
select throws_ok('select read_access_admin()', 'PT403', null, 'Admin metadata is restricted');
select throws_ok($$ select change_access_admin('invite','{"email":"new@example.com"}') $$, 'PT403', null, 'Tenant users cannot trigger invitation dispatch');
select throws_ok($$ select check_workspace_user('new@example.com','20000000-0000-4000-8000-000000000001','client_owner') $$,
  'PT403', null, 'Tenant users cannot provision an account');

set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select is(can_access_admin(), true, 'An active platform admin can open administration during the pilot');
select is(check_workspace_user(' NEW@example.com ','20000000-0000-4000-8000-000000000001','client_owner'),
  '{"email":"new@example.com","exists":false,"needs_setup":true,"active_membership":false}'::jsonb, 'A valid new member is ready to be provisioned');
select throws_ok($$ select check_workspace_user('new@example.com','20000000-0000-4000-8000-000000000001','firm_admin_it') $$,
  'PT400', null, 'The role is validated before provisioning an Auth account');

set local request.jwt.claims = '{"app_metadata":{"ledgerly_password_sign_in":true},"amr":[{"method":"otp"}]}';
select throws_ok('select require_ledgerly_password_sign_in()', 'PT403', null, 'A password link session does not have Data API access');
set local request.jwt.claims = '{"app_metadata":{"ledgerly_password_sign_in":true},"amr":[{"method":"password"}]}';
select lives_ok('select require_ledgerly_password_sign_in()', 'A managed user can use the Data API after password sign-in');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select is(change_access_admin('invite','{"email":"new@example.com"}') ->> 'send_invite', 'true', 'Admin invitation validates the recipient');
select is(change_access_admin('invite','{"email":"owner@example.com"}') ->> 'send_invite', 'false', 'An existing account does not need a duplicate invite');
select lives_ok($$ select change_access_admin('create_workspace','{"name":"Second firm fixture","kind":"firm"}') $$, 'An administrator can create a workspace');
select throws_ok($$
  select change_access_admin('grant_membership','{"email":"partner@example.com","organisation_id":"20000000-0000-4000-8000-000000000001","role":"firm_partner_owner"}')
$$, 'PT400', null, 'A firm role cannot be granted in a client workspace');
select throws_ok($$
  select change_access_admin('grant_membership','{"email":"owner@example.com","organisation_id":"20000000-0000-4000-8000-000000000001","role":"platform_super_admin"}')
$$, 'PT400', null, 'Workspace management cannot grant platform administration');

select lives_ok($$
  select change_access_admin('grant_membership','{"email":"PARTNER@example.com","organisation_id":"20000000-0000-4000-8000-000000000002","role":"firm_partner_owner"}')
$$, 'An administrator can grant an existing Auth account its workspace role');
select lives_ok($$
  select change_access_admin('grant_membership','{"email":"accountant@example.com","organisation_id":"20000000-0000-4000-8000-000000000001","role":"client_accountant"}')
$$, 'An accountant can join a client workspace');
select lives_ok($$
  select change_access_admin('assign_accountant','{"user_id":"10000000-0000-4000-8000-000000000004","organisation_id":"20000000-0000-4000-8000-000000000001","entity_id":"30000000-0000-4000-8000-000000000001"}')
$$, 'The accountant can receive a legal-entity assignment');
select throws_ok($$
  select change_access_admin('change_engagement','{"engagement_id":"50000000-0000-4000-8000-000000000001","status":"approved"}')
$$, 'PT409', null, 'Approval requires an explicit scope');
select throws_ok($$
  select change_access_admin('save_engagement_scope','{"engagement_id":"50000000-0000-4000-8000-000000000001","entity_id":"30000000-0000-4000-8000-000000000001","site_id":"40000000-0000-4000-8000-000000000001","allows_document_review":true}')
$$, 'PT400', null, 'Site scope cannot grant document review');
select lives_ok($$
  select change_access_admin('save_engagement_scope','{"engagement_id":"50000000-0000-4000-8000-000000000001","entity_id":"30000000-0000-4000-8000-000000000001","allows_document_review":true}')
$$, 'An entity-wide scope can explicitly grant document review');

prepare assign_partner as
  select change_access_admin('assign_partner',jsonb_build_object('scope_id',scope ->> 'id','user_id','10000000-0000-4000-8000-000000000003'))
  from jsonb_array_elements(read_access_admin() -> 'scopes') as items(scope)
  where scope ->> 'engagement_id' = '50000000-0000-4000-8000-000000000001';
prepare engagement_status(text) as
  select change_access_admin('change_engagement',jsonb_build_object('engagement_id','50000000-0000-4000-8000-000000000001','status',$1));
select lives_ok('execute assign_partner', 'An active firm partner can be assigned');
select lives_ok($$ execute engagement_status('approved') $$, 'The administrator can approve a scoped engagement with no end date');

set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(read_workspace_navigation('20000000-0000-4000-8000-000000000002') #>> '{engagements,0,can_review_documents}',
  'true', 'The partner receives only the granted document scope');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select lives_ok($$ execute engagement_status('suspended') $$, 'The administrator can suspend the engagement');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(read_workspace_navigation('20000000-0000-4000-8000-000000000002') -> 'engagements',
  '[]'::jsonb, 'Suspension removes engagement access immediately');

set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
execute engagement_status('approved');
select lives_ok($$
  select change_access_admin('revoke_membership','{"user_id":"10000000-0000-4000-8000-000000000003","organisation_id":"20000000-0000-4000-8000-000000000002","role":"firm_partner_owner"}')
$$, 'The administrator can revoke the firm membership');
select lives_ok($$
  select change_access_admin('grant_membership','{"email":"partner@example.com","organisation_id":"20000000-0000-4000-8000-000000000002","role":"firm_partner_owner"}')
$$, 'A revoked user can be granted a new membership');
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000003","aal":"aal1"}';
select is(read_workspace_navigation('20000000-0000-4000-8000-000000000002') -> 'engagements',
  '[]'::jsonb, 'Re-granting membership cannot restore an old assignment');
reset role;

select ok(exists (select 1 from cms_audit.audit_logs where table_name = 'memberships'
    and actor_user_id = '10000000-0000-4000-8000-000000000001' and after_state ->> 'revoked_at' is not null)
  and exists (select 1 from cms_audit.audit_logs where table_name = 'auth_invitation_requests'
    and actor_user_id = '10000000-0000-4000-8000-000000000001' and after_state ->> 'email' = 'new@example.com'),
  'Membership revocation and invitation requests identify the administrator');

update public.platform_memberships set revoked_at = now() where user_id = '10000000-0000-4000-8000-000000000001';
set local role authenticated;
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select throws_ok($$ select change_access_admin('create_workspace','{"name":"Denied","kind":"client"}') $$,
  'PT403', null, 'Platform revocation removes write access immediately');
reset role;

select * from finish();
rollback;
