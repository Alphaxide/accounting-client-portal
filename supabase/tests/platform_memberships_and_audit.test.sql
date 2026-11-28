begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(12);

insert into auth.users (id) values
  ('10000000-0000-4000-8000-000000000001'),
  ('10000000-0000-4000-8000-000000000002');

insert into public.organisations (id, kind, name)
values ('20000000-0000-4000-8000-000000000001', 'client', 'Client A');

insert into public.platform_memberships (user_id) values
  ('10000000-0000-4000-8000-000000000001'),
  ('10000000-0000-4000-8000-000000000002');

select throws_ok($$
  update public.platform_memberships set role = 'platform_support'
$$, '23514', null, 'Only the Platform Super Admin role is supported');

set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000001';
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","aal":"aal1"}';
select is((select count(*) from public.platform_memberships), 0::bigint,
  'An AAL1 session cannot resolve platform membership');

set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
select results_eq(
  $$ select user_id from public.platform_memberships $$,
  $$ values ('10000000-0000-4000-8000-000000000001'::uuid) $$,
  'An AAL2 session resolves only its own platform membership');
select is((select count(*) from public.organisations), 0::bigint,
  'Platform membership confers no tenant access');
select throws_ok($$ update public.platform_memberships set revoked_at = now() $$,
  '42501', null, 'Platform members cannot provision directly');
select throws_ok($$ select * from cms_audit.audit_logs $$, '42501', null,
  'Platform members cannot read internal audit records directly');

reset role;
update public.organisations set name = 'Renamed Client'
where id = '20000000-0000-4000-8000-000000000001';
update public.platform_memberships set revoked_at = now()
where user_id = '10000000-0000-4000-8000-000000000001';

select is((
  select before_state ->> 'name' from cms_audit.audit_logs
  where table_name = 'organisations' and operation = 'UPDATE'
    and organisation_id = '20000000-0000-4000-8000-000000000001'
), 'Client A', 'Organisation changes retain the previous state');
select is((
  select after_state ->> 'name' from cms_audit.audit_logs
  where table_name = 'organisations' and operation = 'UPDATE'
    and organisation_id = '20000000-0000-4000-8000-000000000001'
), 'Renamed Client', 'Organisation changes retain the new state');
select is((
  select count(*) from cms_audit.audit_logs
  where table_name = 'platform_memberships' and operation = 'UPDATE'
    and after_state ->> 'user_id' = '10000000-0000-4000-8000-000000000001'
    and after_state ->> 'revoked_at' is not null
), 1::bigint, 'Platform membership revocation is recorded transactionally');
select throws_ok($$ delete from cms_audit.audit_logs $$, '42501',
  'Audit log records are append-only', 'Audit records cannot be deleted');

set local role authenticated;
select is((select count(*) from public.platform_memberships), 0::bigint,
  'A revoked platform membership is unavailable even to an AAL2 session');

reset role;
set local role anon;
select throws_ok($$ select * from public.platform_memberships $$, '42501', null,
  'Anonymous users cannot read platform memberships');

reset role;
select * from finish();
rollback;
