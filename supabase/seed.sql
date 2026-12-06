-- Disposable local development accounts. Use only with the local Supabase stack.
with test_accounts (id, email) as (
  values
    ('a1000000-0000-4000-8000-000000000001'::uuid, 'admin@example.test'),
    ('a1000000-0000-4000-8000-000000000002'::uuid, 'owner@example.test'),
    ('a1000000-0000-4000-8000-000000000003'::uuid, 'partner@example.test'),
    ('a1000000-0000-4000-8000-000000000004'::uuid, 'kalphaxide@gmail.com')
)
insert into auth.users (
  instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
  raw_app_meta_data, raw_user_meta_data, created_at, updated_at,
  confirmation_token, email_change, email_change_token_new, recovery_token
)
select
  '00000000-0000-0000-0000-000000000000', id, 'authenticated', 'authenticated',
  email, extensions.crypt('LedgerlyTest123!', extensions.gen_salt('bf')), now(),
  '{"provider":"email","providers":["email"]}', '{}', now(), now(), '', '', '', ''
from test_accounts;

insert into auth.identities (
  id, user_id, provider_id, identity_data, provider, created_at, updated_at
)
select
  gen_random_uuid(), id, id::text, jsonb_build_object('sub', id::text, 'email', email),
  'email', now(), now()
from auth.users
where id in (
  'a1000000-0000-4000-8000-000000000001',
  'a1000000-0000-4000-8000-000000000002',
  'a1000000-0000-4000-8000-000000000003',
  'a1000000-0000-4000-8000-000000000004'
);

insert into public.platform_memberships (user_id)
values ('a1000000-0000-4000-8000-000000000001');

insert into public.organisations (id, kind, name) values
  ('a2000000-0000-4000-8000-000000000001', 'client', 'Test Client'),
  ('a2000000-0000-4000-8000-000000000002', 'firm', 'Test Firm');

insert into public.memberships (organisation_id, organisation_kind, user_id, role) values
  ('a2000000-0000-4000-8000-000000000001', 'client', 'a1000000-0000-4000-8000-000000000002', 'client_owner'),
  ('a2000000-0000-4000-8000-000000000002', 'firm', 'a1000000-0000-4000-8000-000000000003', 'firm_partner_owner'),
  ('a2000000-0000-4000-8000-000000000001', 'client', 'a1000000-0000-4000-8000-000000000004', 'client_accountant');
