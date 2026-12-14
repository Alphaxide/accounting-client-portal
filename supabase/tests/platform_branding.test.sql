begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(11);

insert into auth.users (id) values
  ('10000000-0000-4000-8000-000000000001'),
  ('10000000-0000-4000-8000-000000000002');
insert into public.platform_memberships (user_id) values ('10000000-0000-4000-8000-000000000001');

set local role anon;
select is(public.read_platform_branding() ->> 'name', 'Ledgerly', 'Signed-out users can read the default brand');
select throws_ok($$ select public.save_platform_branding('{}') $$, '42501', null, 'Signed-out users cannot save branding');

set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000002';
select throws_ok($$ select public.save_platform_branding('{}') $$, 'PT403', null, 'A regular account cannot save branding');

set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000001';
set local request.jwt.claims = '{"sub":"10000000-0000-4000-8000-000000000001","aal":"aal2"}';
select throws_ok($$
  select public.save_platform_branding('{"name":"New Name","logo":"data:image/png;base64,SGVsbG8=","revision":0}')
$$, 'PT400', null, 'A logo must have a matching raster image signature');
select throws_ok($$
  select public.save_platform_branding('{"name":"New Name","support_phone":"not a phone","revision":0}')
$$, 'PT400', null, 'An invalid phone number does not save');
select is(
  public.save_platform_branding('{
    "name":"  New Name  ", "support_email":"support@example.test", "support_phone":"+254 700 123 456", "revision":0,
    "logo":"data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGMQWcHwHwADTAG8a7dw4AAAAABJRU5ErkJggg=="
  }') ->> 'name',
  'New Name', 'A platform admin can save a trimmed platform name and logo'
);
select throws_ok($$
  select public.save_platform_branding('{"name":"Stale edit","revision":0}')
$$, 'PT409', null, 'An earlier edit cannot overwrite the saved changes');

set local role anon;
select is(public.read_platform_branding() ->> 'support_email', 'support@example.test', 'The saved email is public');
select is(public.read_platform_branding() ->> 'support_phone', '+254 700 123 456', 'The saved phone is public');
select like(public.read_platform_branding() ->> 'logo', 'data:image/png;base64,%', 'The saved logo is public');

set local role authenticated;
select is(
  public.save_platform_branding('{"name":"New Name","logo":null,"support_email":"","support_phone":"","revision":1}'),
  '{"name":"New Name","logo":null,"support_email":null,"support_phone":null,"revision":2}'::jsonb,
  'The admin can clear the logo and contact details'
);

reset role;
select * from finish();
rollback;
