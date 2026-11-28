begin;

create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(7);

select is((select public from storage.buckets where id = 'compliance-evidence'), false,
  'Compliance evidence is stored in a private bucket');
select is((select file_size_limit from storage.buckets where id = 'compliance-evidence'), 52428800::bigint,
  'The evidence bucket enforces the upload limit');
select ok((select allowed_mime_types @> array['application/pdf', 'text/csv', 'image/png']
  from storage.buckets where id = 'compliance-evidence'),
  'The evidence bucket accepts the supported document and image types');

create policy test_unrestricted_storage_access on storage.objects for all to anon, authenticated
  using (true) with check (true);

set local role authenticated;
select throws_ok($$
  insert into storage.objects (bucket_id, name) values ('compliance-evidence', 'forged-key.pdf')
$$, '42501', null, 'Authenticated callers cannot write arbitrary evidence paths');
select is((select count(*) from storage.objects where bucket_id = 'compliance-evidence'), 0::bigint,
  'Authenticated callers cannot list evidence directly');

set local role anon;
select throws_ok($$
  insert into storage.objects (bucket_id, name) values ('compliance-evidence', 'anonymous-key.pdf')
$$, '42501', null, 'Anonymous callers cannot write evidence even with a broad permissive policy');

reset role;
select ok(exists (
  select 1 from pg_policies
  where schemaname = 'storage' and tablename = 'objects'
    and policyname = 'compliance_evidence_restrict_direct_access'
    and permissive = 'RESTRICTIVE' and cmd = 'ALL'
), 'The evidence restriction applies to reads, writes, overwrites and deletes');

select * from finish();
rollback;
