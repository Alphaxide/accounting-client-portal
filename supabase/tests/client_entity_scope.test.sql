begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(22);

insert into auth.users (id) values
  ('10000000-0000-4000-8000-000000000001'),
  ('10000000-0000-4000-8000-000000000002'),
  ('10000000-0000-4000-8000-000000000003'),
  ('10000000-0000-4000-8000-000000000004');

insert into public.organisations (id, kind, name) values
  ('20000000-0000-4000-8000-000000000001', 'client', 'Client A'),
  ('20000000-0000-4000-8000-000000000002', 'client', 'Client B'),
  ('20000000-0000-4000-8000-000000000003', 'firm', 'Firm A');

insert into public.memberships (organisation_id, organisation_kind, user_id, role) values
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000001', 'client_accountant'),
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000002', 'client_owner'),
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000003', 'client_admin_it'),
  ('20000000-0000-4000-8000-000000000003', 'firm', '10000000-0000-4000-8000-000000000004', 'firm_partner_owner');

insert into public.legal_entities (id, organisation_id, name) values
  ('30000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 'Entity One'),
  ('30000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001', 'Entity Two'),
  ('30000000-0000-4000-8000-000000000003', '20000000-0000-4000-8000-000000000001', 'Entity Unassigned'),
  ('30000000-0000-4000-8000-000000000004', '20000000-0000-4000-8000-000000000002', 'Entity Other Client');

insert into public.sites (id, organisation_id, legal_entity_id, name) values
  ('40000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001', 'Site One A'),
  ('40000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001', 'Site One B'),
  ('40000000-0000-4000-8000-000000000003', '20000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000002', 'Site Two A'),
  ('40000000-0000-4000-8000-000000000004', '20000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000002', 'Site Two B'),
  ('40000000-0000-4000-8000-000000000005', '20000000-0000-4000-8000-000000000002', '30000000-0000-4000-8000-000000000004', 'Site Other Client');

insert into public.client_accountant_assignments (organisation_id, user_id, legal_entity_id, site_id) values
  ('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001', '40000000-0000-4000-8000-000000000001'),
  ('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000002', null);

select throws_ok($$
  insert into public.legal_entities (organisation_id, name)
  values ('20000000-0000-4000-8000-000000000003', 'Firm entity')
$$, '23503', null, 'Legal entities require a client organisation');

select throws_ok($$
  insert into public.sites (organisation_id, legal_entity_id, name)
  values ('20000000-0000-4000-8000-000000000002', '30000000-0000-4000-8000-000000000001', 'Cross-tenant site')
$$, '23503', null, 'Sites require an entity from their own organisation');

select throws_ok($$
  insert into public.client_accountant_assignments (organisation_id, user_id, legal_entity_id)
  values ('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000004')
$$, '23503', null, 'Assignments cannot cross organisation boundaries');

select throws_ok($$
  insert into public.client_accountant_assignments (organisation_id, user_id, legal_entity_id, site_id)
  values ('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001', '40000000-0000-4000-8000-000000000003')
$$, '23503', null, 'Site assignments must match their parent entity');

select throws_ok($$
  insert into public.client_accountant_assignments (organisation_id, user_id, legal_entity_id)
  values ('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000003', '30000000-0000-4000-8000-000000000001')
$$, '23503', null, 'A client administrator needs a separate accountant membership for an assignment');

select throws_ok($$
  insert into public.client_accountant_assignments (organisation_id, user_id, legal_entity_id)
  values ('20000000-0000-4000-8000-000000000001', '10000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000002')
$$, '23505', null, 'An entity-wide assignment can only be recorded once per accountant');

set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000001';
select results_eq(
  $$ select name from public.legal_entities order by name $$,
  $$ values ('Entity One'::text), ('Entity Two'::text) $$,
  'Accountants see only assigned entities, including the parent of an assigned site'
);
select results_eq(
  $$ select name from public.sites order by name $$,
  $$ values ('Site One A'::text), ('Site Two A'::text), ('Site Two B'::text) $$,
  'A site assignment excludes sibling sites and an entity-wide assignment includes all its sites'
);
select throws_ok(
  $$ update public.client_accountant_assignments set site_id = null $$,
  '42501', null, 'Accountants cannot expand an assignment directly'
);
select is(
  (select read_workspace_navigation('20000000-0000-4000-8000-000000000001') #> '{entities,0,sites}'),
  '[{"id":"40000000-0000-4000-8000-000000000001","name":"Site One A"}]'::jsonb,
  'Client workspace navigation returns only the assigned site for a site-scoped entity');
select is(
  (select read_workspace_navigation('20000000-0000-4000-8000-000000000001') #> '{entities,1,sites}'),
  '[{"id":"40000000-0000-4000-8000-000000000003","name":"Site Two A"},{"id":"40000000-0000-4000-8000-000000000004","name":"Site Two B"}]'::jsonb,
  'Client workspace navigation returns every site for an entity-wide assignment');

set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000002';
select is((select count(*) from public.legal_entities), 3::bigint, 'Owners see their own client organisation structure');
select is((select count(*) from public.client_accountant_assignments), 0::bigint, 'Owners cannot read other users’ assignment rows directly');

set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000003';
select is((select count(*) from public.sites), 4::bigint, 'Client IT administrators can read their own setup metadata');
select throws_ok(
  $$ update public.sites set name = 'Unauthorised' $$,
  '42501', null, 'Client IT administrators cannot write directly through the Data API'
);

set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000004';
select is((select count(*) from public.legal_entities), 0::bigint, 'Firm membership alone grants no client structure access');

reset role;
update public.client_accountant_assignments set revoked_at = now()
  where site_id = '40000000-0000-4000-8000-000000000001';
set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000001';
select results_eq(
  $$ select name from public.legal_entities order by name $$,
  $$ values ('Entity Two'::text) $$,
  'Revoking a site assignment removes access to its parent when there are no other grants'
);
select results_eq(
  $$ select name from public.sites order by name $$,
  $$ values ('Site Two A'::text), ('Site Two B'::text) $$,
  'Revoking a site assignment removes access to that site immediately'
);

reset role;
update public.memberships set revoked_at = now()
  where user_id = '10000000-0000-4000-8000-000000000001';
set local role authenticated;
select is((select count(*) from public.sites), 0::bigint, 'Revoking the accountant membership removes all remaining site access');
select is(read_workspace_navigation('20000000-0000-4000-8000-000000000001'), null::jsonb,
  'Client workspace navigation is unavailable after membership revocation');

reset role;
set local role anon;
select throws_ok($$ select * from public.legal_entities $$, '42501', null, 'Anonymous organisation structure reads are denied');
select throws_ok($$ select read_workspace_navigation('20000000-0000-4000-8000-000000000001') $$,
  '42501', null, 'Anonymous workspace navigation is denied');

reset role;
select * from finish();
rollback;
