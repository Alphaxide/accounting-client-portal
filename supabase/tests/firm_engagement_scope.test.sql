begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(28);

insert into auth.users (id) values
  ('10000000-0000-4000-8000-000000000001'),
  ('10000000-0000-4000-8000-000000000002'),
  ('10000000-0000-4000-8000-000000000003'),
  ('10000000-0000-4000-8000-000000000004');

insert into public.organisations (id, kind, name) values
  ('20000000-0000-4000-8000-000000000001', 'client', 'Client A'),
  ('20000000-0000-4000-8000-000000000002', 'client', 'Client B'),
  ('20000000-0000-4000-8000-000000000003', 'firm', 'Firm A'),
  ('20000000-0000-4000-8000-000000000004', 'firm', 'Firm B');

insert into public.memberships (organisation_id, organisation_kind, user_id, role) values
  ('20000000-0000-4000-8000-000000000003', 'firm', '10000000-0000-4000-8000-000000000001', 'firm_partner_owner'),
  ('20000000-0000-4000-8000-000000000003', 'firm', '10000000-0000-4000-8000-000000000001', 'firm_admin_it'),
  ('20000000-0000-4000-8000-000000000003', 'firm', '10000000-0000-4000-8000-000000000002', 'firm_admin_it'),
  ('20000000-0000-4000-8000-000000000004', 'firm', '10000000-0000-4000-8000-000000000002', 'firm_partner_owner'),
  ('20000000-0000-4000-8000-000000000003', 'firm', '10000000-0000-4000-8000-000000000003', 'firm_partner_owner'),
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000004', 'client_owner');

insert into public.legal_entities (id, organisation_id, name) values
  ('30000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 'Site-scoped entity'),
  ('30000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001', 'Entity-wide entity'),
  ('30000000-0000-4000-8000-000000000003', '20000000-0000-4000-8000-000000000001', 'Unassigned entity'),
  ('30000000-0000-4000-8000-000000000004', '20000000-0000-4000-8000-000000000002', 'Second client entity');

insert into public.sites (id, organisation_id, legal_entity_id, name) values
  ('40000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001', 'Assigned site'),
  ('40000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001', 'Sibling site'),
  ('40000000-0000-4000-8000-000000000003', '20000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000002', 'Entity-wide site');

insert into public.client_engagements
  (id, client_organisation_id, firm_organisation_id, service_scope, status, approved_at, starts_at, ends_at)
values
  ('50000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000003', 'Active engagement', 'approved', now(), now(), null),
  ('50000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000003', 'Expired engagement', 'approved', now() - interval '2 days', now() - interval '2 days', now()),
  ('50000000-0000-4000-8000-000000000003', '20000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000003', 'Scheduled engagement', 'approved', now(), now() + interval '1 day', null),
  ('50000000-0000-4000-8000-000000000004', '20000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000003', 'Draft engagement', 'draft', null, now(), null);

insert into public.client_engagement_scopes
  (id, engagement_id, client_organisation_id, firm_organisation_id, legal_entity_id, site_id)
values
  ('60000000-0000-4000-8000-000000000001', '50000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000003', '30000000-0000-4000-8000-000000000001', '40000000-0000-4000-8000-000000000001'),
  ('60000000-0000-4000-8000-000000000002', '50000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000003', '30000000-0000-4000-8000-000000000002', null),
  ('60000000-0000-4000-8000-000000000003', '50000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000003', '30000000-0000-4000-8000-000000000003', null),
  ('60000000-0000-4000-8000-000000000004', '50000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000003', '30000000-0000-4000-8000-000000000004', null),
  ('60000000-0000-4000-8000-000000000005', '50000000-0000-4000-8000-000000000003', '20000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000003', '30000000-0000-4000-8000-000000000004', null),
  ('60000000-0000-4000-8000-000000000006', '50000000-0000-4000-8000-000000000004', '20000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000003', '30000000-0000-4000-8000-000000000004', null);

insert into public.client_engagement_assignments
  (scope_id, engagement_id, client_organisation_id, firm_organisation_id, user_id)
select id, engagement_id, client_organisation_id, firm_organisation_id, '10000000-0000-4000-8000-000000000001'
from public.client_engagement_scopes
where legal_entity_id <> '30000000-0000-4000-8000-000000000003';

select throws_ok($$
  insert into public.client_engagements
    (client_organisation_id, firm_organisation_id, service_scope, status, starts_at)
  values ('20000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000003', 'Unapproved', 'approved', now())
$$, '23514', null, 'An approved engagement requires an approval timestamp');

select throws_ok($$
  insert into public.client_engagement_scopes
    (engagement_id, client_organisation_id, firm_organisation_id, legal_entity_id)
  values ('50000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
    '20000000-0000-4000-8000-000000000003', '30000000-0000-4000-8000-000000000004')
$$, '23503', null, 'Engagement scope cannot refer to another client’s entity');

select throws_ok($$
  insert into public.client_engagement_scopes
    (engagement_id, client_organisation_id, firm_organisation_id, legal_entity_id, site_id)
  values ('50000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
    '20000000-0000-4000-8000-000000000003', '30000000-0000-4000-8000-000000000001', '40000000-0000-4000-8000-000000000003')
$$, '23503', null, 'A site scope requires the matching parent entity');

select throws_ok($$
  insert into public.client_engagement_assignments
    (scope_id, engagement_id, client_organisation_id, firm_organisation_id, user_id)
  values ('60000000-0000-4000-8000-000000000003', '50000000-0000-4000-8000-000000000001',
    '20000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000004', '10000000-0000-4000-8000-000000000002')
$$, '23503', null, 'A partner from another firm cannot be assigned');

select throws_ok($$
  insert into public.client_engagement_assignments
    (scope_id, engagement_id, client_organisation_id, firm_organisation_id, user_id)
  values ('60000000-0000-4000-8000-000000000003', '50000000-0000-4000-8000-000000000001',
    '20000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000003', '10000000-0000-4000-8000-000000000002')
$$, '23503', null, 'Firm Admin / IT alone cannot be assigned client scope');

set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000001';
select results_eq(
  $$ select name from public.organisations order by name $$,
  $$ values ('Client A'::text), ('Firm A'::text) $$,
  'A partner sees their firm and clients with active assignments'
);
select results_eq(
  $$ select name from public.legal_entities order by name $$,
  $$ values ('Entity-wide entity'::text), ('Site-scoped entity'::text) $$,
  'Assigned partners see covered entities, including the parent of a site'
);
select results_eq(
  $$ select name from public.sites order by name $$,
  $$ values ('Assigned site'::text), ('Entity-wide site'::text) $$,
  'Site-specific grants exclude sibling sites and entity-wide grants include them'
);
select is((select count(*) from public.client_engagement_assignments), 2::bigint,
  'Expired, scheduled and draft engagements do not grant access even to dual-role users');
select is((select count(*) from public.client_engagement_scopes), 2::bigint,
  'Engagement scope is visible only when assigned to the partner');
select throws_ok(
  $$ update public.client_engagements set status = 'approved' $$,
  '42501', null, 'Firm users cannot approve engagements through the Data API'
);
select is(read_workspace_navigation('20000000-0000-4000-8000-000000000001'), null::jsonb,
  'Engagement access does not grant direct client workspace navigation');

reset role;
insert into public.memberships (organisation_id, organisation_kind, user_id, role) values
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000001', 'client_owner'),
  ('20000000-0000-4000-8000-000000000004', 'firm', '10000000-0000-4000-8000-000000000001', 'firm_partner_owner');
insert into public.client_engagements
  (id, client_organisation_id, firm_organisation_id, service_scope, status, starts_at, approved_at)
values ('50000000-0000-4000-8000-000000000005', '20000000-0000-4000-8000-000000000001',
  '20000000-0000-4000-8000-000000000004', 'Other firm engagement', 'approved', now(), now());
insert into public.client_engagement_scopes
  (id, engagement_id, client_organisation_id, firm_organisation_id, legal_entity_id, site_id)
values ('60000000-0000-4000-8000-000000000007', '50000000-0000-4000-8000-000000000005',
  '20000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000004',
  '30000000-0000-4000-8000-000000000001', '40000000-0000-4000-8000-000000000002');
insert into public.client_engagement_assignments
  (scope_id, engagement_id, client_organisation_id, firm_organisation_id, user_id)
values ('60000000-0000-4000-8000-000000000007', '50000000-0000-4000-8000-000000000005',
  '20000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000004',
  '10000000-0000-4000-8000-000000000001');

set local role authenticated;
select is(jsonb_array_length(read_workspace_navigation('20000000-0000-4000-8000-000000000003')->'engagements'), 1,
  'Workspace navigation includes only active assignments through the selected firm');
select is(
  (select read_workspace_navigation('20000000-0000-4000-8000-000000000003') #> '{engagements,0,entities,1,sites}'),
  '[{"id":"40000000-0000-4000-8000-000000000001","name":"Assigned site"}]'::jsonb,
  'Firm workspace navigation excludes access granted through other firm and client memberships');
select is(
  (select read_workspace_navigation('20000000-0000-4000-8000-000000000004') #> '{engagements,0,entities,0,sites}'),
  '[{"id":"40000000-0000-4000-8000-000000000002","name":"Sibling site"}]'::jsonb,
  'The other firm workspace returns its own separately assigned site');
reset role;
delete from public.client_engagement_assignments where scope_id = '60000000-0000-4000-8000-000000000007';
delete from public.client_engagement_scopes where id = '60000000-0000-4000-8000-000000000007';
delete from public.client_engagements where id = '50000000-0000-4000-8000-000000000005';
delete from public.memberships
where user_id = '10000000-0000-4000-8000-000000000001'
  and organisation_id in ('20000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000004');
set local role authenticated;

set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000002';
select is((select count(*) from public.client_engagements), 4::bigint, 'Firm Admin / IT can read their firm’s engagement metadata');
select is((select count(*) from public.legal_entities), 0::bigint, 'Firm Admin / IT receives no client entity access from that role');
select is((select count(*) from public.client_engagement_scopes), 0::bigint, 'Firm Admin / IT does not inherit partner assignments');
select is(read_workspace_navigation('20000000-0000-4000-8000-000000000003')->'engagements', '[]'::jsonb,
  'Firm Admin / IT gets an empty assigned engagement list');

set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000003';
select is((select count(*) from public.client_engagements), 0::bigint, 'An unassigned partner cannot read engagement records');
select is((select count(*) from public.organisations where kind = 'client'), 0::bigint, 'An unassigned partner cannot read client workspaces');

set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000004';
select is((select count(*) from public.client_engagements), 1::bigint, 'A client owner sees only their organisation’s engagement');

reset role;
update public.client_engagements set status = 'suspended'
where id = '50000000-0000-4000-8000-000000000001';
set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000001';
select is((select count(*) from public.sites), 0::bigint, 'Suspension removes all site access immediately');
select is(read_workspace_navigation('20000000-0000-4000-8000-000000000003')->'engagements', '[]'::jsonb,
  'Suspension removes the engagement from workspace navigation');

reset role;
update public.client_engagements set status = 'approved'
where id = '50000000-0000-4000-8000-000000000001';
update public.client_engagement_assignments set revoked_at = now()
where scope_id = '60000000-0000-4000-8000-000000000001';
set local role authenticated;
select results_eq($$ select name from public.sites $$, $$ values ('Entity-wide site'::text) $$,
  'Revoking one assignment removes only that assignment’s access');

reset role;
update public.memberships set revoked_at = now()
where organisation_id = '20000000-0000-4000-8000-000000000003'
  and user_id = '10000000-0000-4000-8000-000000000001' and role = 'firm_partner_owner';
set local role authenticated;
select is((select count(*) from public.sites), 0::bigint, 'Partner membership revocation removes all access even when the admin role remains');
select is((select count(*) from public.client_engagement_assignments), 0::bigint, 'Revoked partners cannot read their assignment rows');

reset role;
set local role anon;
select throws_ok($$ select * from public.client_engagements $$, '42501', null, 'Anonymous engagement reads are denied');

reset role;
select * from finish();
rollback;
