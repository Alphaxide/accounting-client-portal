-- The shared Resend sender can only deliver to the owner of the Resend account.
drop function public.claim_request_email();

create function public.claim_request_email(test_recipient text default null)
returns jsonb language sql security definer set search_path = '' as $$
  with candidate as (
    select outbox.id, account.email, scope.engagement_id, scope.firm_organisation_id, scope.client_organisation_id
    from compliance_work.request_email_outbox as outbox
    join auth.users as account on account.id = outbox.recipient_id
    join compliance_work.document_requests as request on request.id = outbox.request_id
    join public.client_engagement_scopes as scope on scope.id = request.scope_id
    where outbox.finished_at is null and outbox.available_at <= statement_timestamp()
      and outbox.created_at > statement_timestamp() - interval '23 hours'
      and (outbox.event_kind in ('completed', 'reply') or request.completed_at is null)
      and (outbox.event_kind <> 'due' or (
        request.due_on = (statement_timestamp() at time zone 'Africa/Nairobi')::date + 1
        and not compliance_work.request_has_uploaded_file(request.id)
      ))
      and account.email is not null and account.email_confirmed_at is not null and account.deleted_at is null
      and (test_recipient is null or lower(account.email) = lower(test_recipient))
      and (account.banned_until is null or account.banned_until <= statement_timestamp())
      and (outbox.delivery_email is null or outbox.delivery_email = account.email)
      and compliance_work.can_receive_request_email(scope, account.id, outbox.client_side)
    order by outbox.available_at, outbox.created_at, outbox.id
    limit 1 for update of outbox skip locked
  ), claimed as (
    update compliance_work.request_email_outbox as outbox
    set available_at = statement_timestamp() + interval '2 minutes', lease_id = gen_random_uuid(),
        delivery_email = candidate.email, attempts = outbox.attempts + 1
    from candidate where outbox.id = candidate.id
    returning jsonb_build_object('id', outbox.id, 'lease_id', outbox.lease_id, 'email', candidate.email,
      'kind', outbox.event_kind,
      'workspace_id', case when outbox.client_side then candidate.client_organisation_id else candidate.firm_organisation_id end,
      'engagement_id', case when not outbox.client_side then candidate.engagement_id end) as payload
  )
  select payload from claimed;
$$;

revoke all on function public.claim_request_email(text) from public, anon, authenticated, service_role;
grant execute on function public.claim_request_email(text) to service_role;
