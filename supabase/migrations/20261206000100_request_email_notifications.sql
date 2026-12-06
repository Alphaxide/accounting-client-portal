create table compliance_work.request_email_outbox (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references compliance_work.document_requests(id) on delete cascade,
  event_id uuid not null,
  event_kind text not null check (event_kind in ('created', 'due', 'uploaded', 'reply', 'changes_requested', 'completed')),
  recipient_id uuid not null references auth.users(id) on delete cascade,
  client_side boolean not null,
  created_at timestamptz not null default statement_timestamp(),
  available_at timestamptz not null default statement_timestamp(),
  attempts integer not null default 0,
  lease_id uuid,
  delivery_email text,
  finished_at timestamptz,
  outcome text check (outcome in ('sent', 'rejected')),
  unique (event_kind, event_id, request_id, recipient_id)
);

alter table compliance_work.request_email_outbox enable row level security;
revoke all on compliance_work.request_email_outbox from public, anon, authenticated, service_role;
create index request_email_ready on compliance_work.request_email_outbox (available_at, created_at)
  where finished_at is null;
create index document_requests_due_for_email on compliance_work.document_requests (due_on)
  where completed_at is null;

-- PostgreSQL computes the generated object key after BEFORE row triggers.
create or replace function compliance_work.mark_document_available()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  stored storage.objects;
begin
  if new.uploaded_at is null then
    return new;
  end if;

  select object.* into stored
  from storage.objects as object
  where object.bucket_id = 'compliance-evidence'
    and object.name = new.organisation_id::text || '/' || new.document_id::text || '/' || new.id::text;

  if not found
    or stored.metadata ->> 'size' is distinct from new.size_bytes::text
    or stored.metadata ->> 'mimetype' is distinct from new.content_type then
    raise sqlstate 'PT409' using message = 'Stored file is missing or differs from the registered upload';
  end if;

  new.scan_status := 'clean';
  new.scan_lease := null;
  new.scan_object_id := stored.id;
  new.scan_object_version := stored.version;
  return new;
end;
$$;

create function compliance_work.can_receive_request_email(
  scope public.client_engagement_scopes, recipient uuid, client_side boolean
)
returns boolean language sql stable set search_path = '' as $$
  select (scope).allows_document_review and exists (
    select from public.client_engagements as engagement
    where engagement.id = (scope).engagement_id and engagement.status = 'approved'
      and engagement.approved_at <= statement_timestamp() and engagement.starts_at <= statement_timestamp()
      and (engagement.ends_at is null or engagement.ends_at > statement_timestamp())
  ) and case when client_side then
    compliance_work.can_upload_client_document(recipient, (scope).client_organisation_id, (scope).legal_entity_id)
  else engagement_access.has_active_assignment_for((scope).id, recipient) end;
$$;

create function compliance_work.queue_request_email(
  kind text, event uuid, target_request uuid, to_client boolean, actor uuid, only_recipient uuid default null
)
returns void language sql set search_path = '' as $$
  insert into compliance_work.request_email_outbox (request_id, event_id, event_kind, recipient_id, client_side)
  select distinct request.id, event, kind, account.id, to_client
  from compliance_work.document_requests as request
  join public.client_engagement_scopes as scope on scope.id = request.scope_id
  join public.memberships as member on member.organisation_id =
    case when to_client then scope.client_organisation_id else scope.firm_organisation_id end
  join auth.users as account on account.id = member.user_id
  where request.id = target_request and member.revoked_at is null
    and account.id is distinct from actor and (only_recipient is null or account.id = only_recipient)
    and account.email is not null and account.email_confirmed_at is not null
    and account.deleted_at is null and (account.banned_until is null or account.banned_until <= statement_timestamp())
    and compliance_work.can_receive_request_email(scope, account.id, to_client)
  on conflict (event_kind, event_id, request_id, recipient_id) do nothing;
$$;

create function compliance_work.queue_request_status_email()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    perform compliance_work.queue_request_email('created', new.id, new.id, true, new.requested_by);
  elsif old.completed_at is null and new.completed_at is not null then
    perform compliance_work.queue_request_email('completed', new.id, new.id, true, new.completed_by);
  end if;
  return new;
end;
$$;

create trigger queue_request_status_email
after insert or update of completed_at on compliance_work.document_requests
for each row execute function compliance_work.queue_request_status_email();

create function compliance_work.queue_request_reply_email()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.author_side = 'firm' then
    perform compliance_work.queue_request_email('reply', new.id, new.request_id, true, new.author_id);
  else
    perform compliance_work.queue_request_email('reply', new.id, request.id, false, new.author_id, request.requested_by)
    from compliance_work.document_requests as request where request.id = new.request_id;
  end if;
  return new;
end;
$$;

create trigger queue_request_reply_email
after insert on compliance_work.document_request_comments
for each row execute function compliance_work.queue_request_reply_email();

create function compliance_work.queue_request_upload_email()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform compliance_work.queue_request_email('uploaded', new.id, request.id, false, new.uploaded_by, request.requested_by)
  from compliance_work.document_request_files as link
  join compliance_work.document_requests as request on request.id = link.request_id
  where link.document_id = new.document_id and request.completed_at is null;
  return new;
end;
$$;

create trigger queue_request_upload_email
after update of uploaded_at on compliance_work.document_versions
for each row when (old.uploaded_at is null and new.uploaded_at is not null and new.scan_status = 'clean')
execute function compliance_work.queue_request_upload_email();

create function compliance_work.queue_request_changes_email()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform compliance_work.queue_request_email('changes_requested', new.version_id, request.id, true, new.reviewer_id, version.uploaded_by)
  from compliance_work.document_versions as version
  join compliance_work.document_request_files as link on link.document_id = version.document_id
  join compliance_work.document_requests as request on request.id = link.request_id
  join public.client_engagement_scopes as scope on scope.id = request.scope_id
  where version.id = new.version_id and scope.engagement_id = new.engagement_id
    and request.completed_at is null;
  return new;
end;
$$;

create trigger queue_request_changes_email
after insert on compliance_work.firm_document_reviews
for each row when (new.decision = 'rejected')
execute function compliance_work.queue_request_changes_email();

create function compliance_work.request_has_uploaded_file(target_request uuid)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select from compliance_work.document_request_files as link
    join compliance_work.document_versions as version
      on version.id = compliance_work.latest_uploaded_document_version(link.document_id)
    where link.request_id = target_request and version.scan_status = 'clean'
  );
$$;

create function public.queue_request_email_reminders()
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  today date := (statement_timestamp() at time zone 'Africa/Nairobi')::date;
begin
  perform compliance_work.queue_request_email('due', request.id, request.id, true, null)
  from compliance_work.document_requests as request
  where request.due_on = today + 1 and request.completed_at is null
    and (request.created_at at time zone 'Africa/Nairobi')::date < today
    and not compliance_work.request_has_uploaded_file(request.id);

  delete from compliance_work.request_email_outbox
    where created_at < statement_timestamp() - interval '30 days';
  return true;
end;
$$;

create function public.claim_request_email()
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

create function public.finish_request_email(job_id uuid, claim_id uuid, result text)
returns boolean language sql security definer set search_path = '' as $$
  with finished as (
    update compliance_work.request_email_outbox as outbox
    set lease_id = null,
        finished_at = case when result <> 'retry' then statement_timestamp() end,
        outcome = case when result <> 'retry' then result end,
        delivery_email = case when result = 'retry' then outbox.delivery_email end,
        available_at = statement_timestamp() + case
          when outbox.attempts = 1 then interval '1 minute'
          when outbox.attempts = 2 then interval '5 minutes'
          when outbox.attempts = 3 then interval '15 minutes'
          else interval '1 hour' end
    where outbox.id = job_id and outbox.lease_id = claim_id and outbox.finished_at is null
      and result in ('sent', 'rejected', 'retry')
    returning 1
  )
  select exists (select from finished);
$$;

revoke all on function compliance_work.can_receive_request_email(public.client_engagement_scopes, uuid, boolean),
  compliance_work.queue_request_email(text, uuid, uuid, boolean, uuid, uuid),
  compliance_work.queue_request_status_email(), compliance_work.queue_request_reply_email(),
  compliance_work.queue_request_upload_email(), compliance_work.queue_request_changes_email(),
  compliance_work.request_has_uploaded_file(uuid),
  public.queue_request_email_reminders(), public.claim_request_email(), public.finish_request_email(uuid, uuid, text)
  from public, anon, authenticated, service_role;

grant execute on function public.queue_request_email_reminders(), public.claim_request_email(), public.finish_request_email(uuid, uuid, text) to service_role;
