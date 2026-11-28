begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(10);

insert into auth.users (id) values
  ('10000000-0000-4000-8000-000000000001'),
  ('10000000-0000-4000-8000-000000000002');

insert into public.organisations (id, kind, name) values
  ('20000000-0000-4000-8000-000000000001', 'client', 'Client A'),
  ('20000000-0000-4000-8000-000000000002', 'client', 'Client B'),
  ('20000000-0000-4000-8000-000000000003', 'firm', 'Firm A');

insert into public.memberships (organisation_id, organisation_kind, user_id, role, revoked_at) values
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000001', 'client_accountant', null),
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000001', 'client_admin_it', null),
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000002', 'client_owner', null),
  ('20000000-0000-4000-8000-000000000002', 'client', '10000000-0000-4000-8000-000000000001', 'client_owner', now()),
  ('20000000-0000-4000-8000-000000000003', 'firm', '10000000-0000-4000-8000-000000000002', 'firm_partner_owner', null);

select throws_ok($sql$
  insert into public.memberships (organisation_id, organisation_kind, user_id, role)
  values ('20000000-0000-4000-8000-000000000001', 'client',
    '10000000-0000-4000-8000-000000000001', 'firm_admin_it')
$sql$, '23514', null, 'Client organisation cannot carry a firm role');

select throws_ok($sql$
  insert into public.memberships (organisation_id, organisation_kind, user_id, role)
  values ('20000000-0000-4000-8000-000000000001', 'firm',
    '10000000-0000-4000-8000-000000000001', 'firm_admin_it')
$sql$, '23503', null, 'Membership kind must match the organisation');

set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000001';
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","role":"authenticated"}';

select results_eq(
  $$ select name from public.organisations order by name $$,
  $$ values ('Client A'::text) $$,
  'Client sees only the workspace with current access'
);
select results_eq(
  $$ select role from public.memberships order by role $$,
  $$ values ('client_accountant'::text), ('client_admin_it'::text) $$,
  'Client sees their own active roles only'
);
select throws_ok(
  $$ update public.memberships set role = 'client_owner' $$,
  '42501', null, 'Authenticated users cannot edit roles'
);
select throws_ok(
  $$ insert into public.organisations (kind, name) values ('client', 'Unauthorised workspace') $$,
  '42501', null, 'Authenticated users cannot create workspace records directly'
);

set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000002';
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000002","role":"authenticated"}';
select results_eq(
  $$ select name from public.organisations order by name $$,
  $$ values ('Client A'::text), ('Firm A'::text) $$,
  'A user can switch between their client and firm workspaces'
);
select is(
  (select count(*) from public.memberships where role = 'client_accountant'),
  0::bigint, 'Shared workspace membership does not expose other people’s roles'
);

reset role;
set local role anon;
select throws_ok($$ select * from public.organisations $$, '42501', null, 'Anonymous workspace reads are denied');
select throws_ok($$ select * from public.memberships $$, '42501', null, 'Anonymous membership reads are denied');

reset role;
select * from finish();
rollback;
