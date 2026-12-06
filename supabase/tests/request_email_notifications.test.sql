begin;
create extension if not exists pgtap with schema extensions;
set local search_path = public, extensions;
select plan(16);

insert into auth.users (id, email, email_confirmed_at) values
  ('10000000-0000-4000-8000-000000000001', 'client@example.invalid', now()),
  ('10000000-0000-4000-8000-000000000002', 'partner@example.invalid', now()),
  ('10000000-0000-4000-8000-000000000003', 'it@example.invalid', now()),
  ('10000000-0000-4000-8000-000000000004', 'unconfirmed@example.invalid', null);
insert into public.organisations (id, kind, name) values
  ('20000000-0000-4000-8000-000000000001', 'client', 'Email test client'),
  ('20000000-0000-4000-8000-000000000002', 'firm', 'Email test firm');
insert into public.memberships (organisation_id, organisation_kind, user_id, role) values
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000001', 'client_owner'),
  ('20000000-0000-4000-8000-000000000002', 'firm', '10000000-0000-4000-8000-000000000002', 'firm_partner_owner'),
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000003', 'client_admin_it'),
  ('20000000-0000-4000-8000-000000000001', 'client', '10000000-0000-4000-8000-000000000004', 'client_owner');
insert into public.legal_entities (id, organisation_id, name) values
  ('30000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001', 'Covered entity');
insert into public.client_engagements
  (id, client_organisation_id, firm_organisation_id, service_scope, status, starts_at, approved_at)
values ('50000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
  '20000000-0000-4000-8000-000000000002', 'Statements', 'approved', now(), now());
insert into public.client_engagement_scopes
  (id, engagement_id, client_organisation_id, firm_organisation_id, legal_entity_id, allows_document_review)
values ('50000000-0000-4000-8000-000000000002', '50000000-0000-4000-8000-000000000001',
  '20000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000002',
  '30000000-0000-4000-8000-000000000001', true);
insert into public.client_engagement_assignments (scope_id, engagement_id, client_organisation_id, firm_organisation_id, user_id)
values ('50000000-0000-4000-8000-000000000002', '50000000-0000-4000-8000-000000000001',
  '20000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000002',
  '10000000-0000-4000-8000-000000000002');

prepare create_email_request as select create_typed_document_request(
  '10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002',
  '50000000-0000-4000-8000-000000000001', '30000000-0000-4000-8000-000000000001',
  '70000000-0000-4000-8000-000000000001', 'Send the statement',
  (statement_timestamp() at time zone 'Africa/Nairobi')::date + 1, 'Statement', null, 'medium', false, null);
execute create_email_request;
execute create_email_request;

select is((select array_agg(recipient_id::text) from compliance_work.request_email_outbox where event_kind = 'created'),
  array['10000000-0000-4000-8000-000000000001'], 'Retries enqueue only one email to the confirmed client owner');
select ok(not has_function_privilege('authenticated', 'public.claim_request_email(text)', 'execute')
  and has_function_privilege('service_role', 'public.claim_request_email(text)', 'execute')
  and not has_table_privilege('service_role', 'compliance_work.request_email_outbox', 'select'),
  'Only the worker can claim notifications through the RPC');

update public.memberships set revoked_at = now() where user_id = '10000000-0000-4000-8000-000000000001';
select is(claim_request_email(), null::jsonb, 'Revoked access before delivery suppresses the email');
update public.memberships set revoked_at = null where user_id = '10000000-0000-4000-8000-000000000001';

select is(claim_request_email('other@example.invalid'), null::jsonb,
  'The Resend test worker leaves emails to other recipients in the queue');
create temp table email_claim on commit drop as select claim_request_email('CLIENT@example.invalid') as value;
select is((select value ->> 'email' from email_claim), 'client@example.invalid', 'Claim returns the authorised recipient');
select is(claim_request_email(), null::jsonb, 'Another worker cannot claim a live lease');
select ok((select finish_request_email((value ->> 'id')::uuid, (value ->> 'lease_id')::uuid, 'retry') from email_claim),
  'Transient failure releases the lease for retry');
select is(claim_request_email(), null::jsonb, 'Retry observes the backoff');
update compliance_work.request_email_outbox set available_at = now() where event_kind = 'created';
create temp table email_retry on commit drop as select claim_request_email() as value;
select is((select value ->> 'id' from email_retry), (select value ->> 'id' from email_claim),
  'Retry preserves the delivery identifier');
select ok((select finish_request_email((value ->> 'id')::uuid, (value ->> 'lease_id')::uuid, 'sent') from email_retry),
  'The active lease records a successful send');

update compliance_work.document_requests set created_at = now() - interval '1 day'
where id = '70000000-0000-4000-8000-000000000001';
select queue_request_email_reminders();
select queue_request_email_reminders();
select is((select count(*) from compliance_work.request_email_outbox where event_kind = 'due'),
  1::bigint, 'A request due tomorrow gets one reminder');

select comment_on_document_request(
  '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
  null, '70000000-0000-4000-8000-000000000001', '80000000-0000-4000-8000-000000000001', 'I can send it.');
select is((select recipient_id::text from compliance_work.request_email_outbox where event_kind = 'reply'),
  '10000000-0000-4000-8000-000000000002', 'A client reply notifies the assigned requester');

select prepare_portal_document_upload(
  '10000000-0000-4000-8000-000000000001', '20000000-0000-4000-8000-000000000001',
  '30000000-0000-4000-8000-000000000001', '90000000-0000-4000-8000-000000000001',
  '2026-11-01', '2026-11-30', 'statement.csv', 'text/csv', 10,
  'Bank', 'Statement file', '70000000-0000-4000-8000-000000000001');
create temp table email_upload on commit drop as select id, object_key from compliance_work.document_versions
where upload_request_id = '90000000-0000-4000-8000-000000000001';
select is((select count(*) from compliance_work.request_email_outbox where event_kind = 'uploaded'),
  0::bigint, 'Preparing a file does not notify the firm');
insert into storage.objects (bucket_id, name, metadata)
select 'compliance-evidence', object_key, '{"size":10,"mimetype":"text/csv"}' from email_upload;
select complete_client_document_upload('10000000-0000-4000-8000-000000000001',
  '20000000-0000-4000-8000-000000000001', (select id from email_upload));
select is((select recipient_id::text from compliance_work.request_email_outbox where event_kind = 'uploaded'),
  '10000000-0000-4000-8000-000000000002', 'A completed upload notifies the assigned requester');
select review_firm_document('10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002',
  '50000000-0000-4000-8000-000000000001', (select id from email_upload), 'rejected', 'Please use the right month.');
select is((select recipient_id::text from compliance_work.request_email_outbox where event_kind = 'changes_requested'),
  '10000000-0000-4000-8000-000000000001', 'A request for changes notifies the uploader');

select complete_document_request('10000000-0000-4000-8000-000000000002', '20000000-0000-4000-8000-000000000002',
  '50000000-0000-4000-8000-000000000001', '70000000-0000-4000-8000-000000000001');
select is((select array_agg(event_kind order by event_kind) from compliance_work.request_email_outbox
  where event_kind in ('changes_requested', 'completed')), array['changes_requested', 'completed'],
  'Completion queues its own confirmation');

select * from finish();
rollback;
