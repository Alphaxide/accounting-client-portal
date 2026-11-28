create table compliance_work.storage_connections (
  id uuid primary key,
  organisation_id uuid not null references public.organisations(id),
  provider text not null check (provider in ('google_drive', 'google_cloud_storage', 'onedrive')),
  destination_ref text not null check (char_length(destination_ref) between 1 and 300),
  name text not null check (char_length(btrim(name)) between 1 and 100),
  enabled boolean not null default false,
  unique (organisation_id, id)
);

create table compliance_work.storage_preferences (
  organisation_id uuid primary key references public.organisations(id),
  connection_id uuid,
  foreign key (organisation_id, connection_id)
    references compliance_work.storage_connections (organisation_id, id)
);

alter table compliance_work.document_versions
  add column scan_sha256 text check (scan_sha256 ~ '^[0-9a-f]{64}$');

create table compliance_work.storage_transfers (
  version_id uuid primary key references compliance_work.document_versions(id),
  organisation_id uuid not null,
  connection_id uuid not null,
  foreign key (organisation_id, connection_id)
    references compliance_work.storage_connections (organisation_id, id),
  available_at timestamptz not null default now(),
  lease uuid,
  pending_remote_id text,
  remote_id text,
  remote_version text,
  sha256 text check (sha256 ~ '^[0-9a-f]{64}$'),
  copied_at timestamptz,
  failed_at timestamptz,
  check (copied_at is null or (remote_id is not null and remote_version is not null and sha256 is not null))
);

create index document_storage_transfer_queue
  on compliance_work.storage_transfers (available_at, version_id) where copied_at is null;

alter table compliance_work.storage_connections enable row level security;
alter table compliance_work.storage_preferences enable row level security;
alter table compliance_work.storage_transfers enable row level security;
revoke all on compliance_work.storage_connections, compliance_work.storage_preferences, compliance_work.storage_transfers
  from public, anon, authenticated, service_role;

create trigger audit_storage_connections
after insert or update or delete on compliance_work.storage_connections
for each row execute function cms_audit.capture_provisioning_change('organisation_id');
create trigger audit_storage_preferences
after insert or update or delete on compliance_work.storage_preferences
for each row execute function cms_audit.capture_provisioning_change('organisation_id');

create function compliance_work.keep_storage_destination()
returns trigger language plpgsql set search_path = '' as $$
begin
  if (old.id, old.organisation_id, old.provider, old.destination_ref) is distinct from
    (new.id, new.organisation_id, new.provider, new.destination_ref) then
    raise sqlstate 'PT409' using message = 'Changing a destination requires a new connection';
  end if;
  return new;
end;
$$;

create trigger keep_storage_destination
before update on compliance_work.storage_connections
for each row execute function compliance_work.keep_storage_destination();

create function compliance_work.require_storage_admin(workspace_id uuid)
returns void language plpgsql stable set search_path = '' as $$
begin
  if not exists (
    select 1 from public.memberships as member
    where member.organisation_id = workspace_id and member.organisation_kind = 'client'
      and member.user_id = (select auth.uid()) and member.revoked_at is null
      and member.role in ('client_owner', 'client_admin_it')
  ) then raise sqlstate 'PT404' using message = 'Storage settings are unavailable'; end if;
end;
$$;

create function public.read_document_storage(workspace_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform compliance_work.require_storage_admin(workspace_id);
  return jsonb_build_object(
    'selected', (select pref.connection_id from compliance_work.storage_preferences as pref
      where pref.organisation_id = workspace_id),
    'connections', coalesce((select jsonb_agg(jsonb_build_object(
        'id', connection.id, 'provider', connection.provider, 'name', connection.name,
        'enabled', connection.enabled) order by connection.name, connection.id)
      from compliance_work.storage_connections as connection where connection.organisation_id = workspace_id
        and (connection.enabled or connection.id = (select pref.connection_id
          from compliance_work.storage_preferences as pref where pref.organisation_id = workspace_id))), '[]'::jsonb),
    'transfers', (select jsonb_build_object(
      'pending', count(*) filter (where transfer.copied_at is null and transfer.failed_at is null and version.scan_status <> 'blocked'),
      'failed', count(*) filter (where transfer.copied_at is null and transfer.failed_at is not null),
      'blocked', count(*) filter (where transfer.copied_at is null and version.scan_status = 'blocked'),
      'copied', count(*) filter (where transfer.copied_at is not null))
      from compliance_work.storage_transfers as transfer
      join compliance_work.document_versions as version on version.id = transfer.version_id
      where transfer.organisation_id = workspace_id)
  );
end;
$$;

create function public.select_document_storage(workspace_id uuid, selected_connection uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform compliance_work.require_storage_admin(workspace_id);
  if selected_connection is not null then
    perform 1 from compliance_work.storage_connections as connection
      where connection.id = selected_connection and connection.organisation_id = workspace_id
        and connection.enabled for share;
    if not found then raise sqlstate 'PT404' using message = 'Storage destination is unavailable'; end if;
  end if;
  insert into compliance_work.storage_preferences as pref (organisation_id, connection_id)
  values (workspace_id, selected_connection)
  on conflict (organisation_id) do update set connection_id = excluded.connection_id
  where pref.connection_id is distinct from excluded.connection_id;
end;
$$;

create function compliance_work.pin_document_storage()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.uploaded_at is not null then
    insert into compliance_work.storage_transfers (version_id, organisation_id, connection_id)
    select new.id, new.organisation_id, pref.connection_id
    from compliance_work.storage_preferences as pref
    join compliance_work.storage_connections as connection on connection.id = pref.connection_id
    where pref.organisation_id = new.organisation_id and connection.enabled
    on conflict (version_id) do nothing;
  end if;
  return null;
end;
$$;

create trigger pin_document_storage
after update of uploaded_at on compliance_work.document_versions
for each row when (old.uploaded_at is null and new.uploaded_at is not null)
execute function compliance_work.pin_document_storage();

create function public.finish_document_scan_hashed(version_id uuid, lease uuid, verdict text, sha256 text)
returns boolean language plpgsql security definer set search_path = '' as $$
begin
  if verdict = 'clean' and (sha256 is null or sha256 !~ '^[0-9a-f]{64}$') then
    raise sqlstate 'PT400' using message = 'A clean scan needs a valid checksum';
  end if;
  if not public.finish_document_scan(version_id, lease, verdict) then return false; end if;
  update compliance_work.document_versions as version
  set scan_sha256 = case when version.scan_status = 'clean' then sha256 end
  where version.id = version_id;
  return true;
end;
$$;

create function public.claim_document_storage_transfer()
returns jsonb language sql volatile security definer set search_path = '' as $$
  with candidate as (
    select transfer.version_id, transfer.organisation_id, transfer.connection_id,
      transfer.pending_remote_id, connection.provider, connection.destination_ref,
      version.object_key, version.size_bytes, version.scan_sha256
    from compliance_work.storage_transfers as transfer
    join compliance_work.storage_connections as connection on connection.id = transfer.connection_id
    join compliance_work.document_versions as version on version.id = transfer.version_id
    where transfer.copied_at is null and transfer.available_at <= statement_timestamp() and connection.enabled
      and version.scan_status = 'clean' and version.scan_sha256 is not null
      and compliance_work.scanned_object_matches(version)
    order by transfer.available_at, transfer.version_id limit 1 for update of transfer skip locked
  ), claimed as (
    update compliance_work.storage_transfers as transfer
    set available_at = statement_timestamp() + interval '5 minutes', lease = gen_random_uuid()
    from candidate where candidate.version_id = transfer.version_id
    returning candidate.*, transfer.lease
  )
  select to_jsonb(claimed.*) from claimed;
$$;

create function public.reserve_document_storage_remote_id(target_version uuid, transfer_lease uuid, proposed_id text)
returns text language sql volatile security definer set search_path = '' as $$
  update compliance_work.storage_transfers as transfer
  set pending_remote_id = coalesce(transfer.pending_remote_id, proposed_id)
  where transfer.version_id = target_version and transfer.lease = transfer_lease
    and transfer.available_at > statement_timestamp() and length(proposed_id) between 1 and 300
  returning transfer.pending_remote_id;
$$;

create function public.finish_document_storage_transfer(
  target_version uuid, transfer_lease uuid, destination_id text, destination_version text, checksum text
)
returns boolean language sql volatile security definer set search_path = '' as $$
  with updated as (
    update compliance_work.storage_transfers as transfer
    set lease = null, available_at = statement_timestamp() + interval '5 minutes',
      remote_id = destination_id, remote_version = destination_version, sha256 = checksum,
      copied_at = case when destination_id is not null then statement_timestamp() end,
      failed_at = case when destination_id is null then statement_timestamp() end
    from compliance_work.document_versions as version
    where transfer.version_id = target_version and transfer.lease = transfer_lease
      and transfer.available_at > statement_timestamp() and version.id = transfer.version_id
      and ((destination_id is null and destination_version is null and checksum is null)
        or (length(destination_id) between 1 and 300 and length(destination_version) between 1 and 300
          and version.scan_status = 'clean' and checksum = version.scan_sha256
          and (transfer.pending_remote_id is null or transfer.pending_remote_id = destination_id)
          and compliance_work.scanned_object_matches(version)))
    returning 1
  )
  select exists (select 1 from updated);
$$;

create function compliance_work.document_storage_copy(storage_version uuid)
returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('connection_id', transfer.connection_id, 'provider', connection.provider,
    'destination_ref', connection.destination_ref,
    'remote_id', transfer.remote_id, 'remote_version', transfer.remote_version,
    'sha256', transfer.sha256, 'size_bytes', version.size_bytes)
  from compliance_work.storage_transfers as transfer
  join compliance_work.storage_connections as connection on connection.id = transfer.connection_id
  join compliance_work.document_versions as version on version.id = transfer.version_id
  where transfer.version_id = storage_version and transfer.copied_at is not null;
$$;

create function public.client_document_storage_download(actor_id uuid, workspace_id uuid, version_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select public.client_document_download_target(actor_id, workspace_id, version_id)
    || jsonb_build_object('storage_copy', compliance_work.document_storage_copy(version_id));
$$;

create function public.firm_document_storage_download(actor_id uuid, workspace_id uuid, engagement_id uuid, version_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select public.firm_document_download_target(actor_id, workspace_id, engagement_id, version_id)
    || jsonb_build_object('storage_copy', compliance_work.document_storage_copy(version_id));
$$;

revoke all on function compliance_work.require_storage_admin(uuid), compliance_work.pin_document_storage(),
  compliance_work.keep_storage_destination(),
  compliance_work.document_storage_copy(uuid), public.read_document_storage(uuid), public.select_document_storage(uuid, uuid),
  public.finish_document_scan_hashed(uuid, uuid, text, text), public.claim_document_storage_transfer(),
  public.reserve_document_storage_remote_id(uuid, uuid, text),
  public.finish_document_storage_transfer(uuid, uuid, text, text, text),
  public.client_document_storage_download(uuid, uuid, uuid),
  public.firm_document_storage_download(uuid, uuid, uuid, uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.read_document_storage(uuid), public.select_document_storage(uuid, uuid) to authenticated;
grant execute on function public.finish_document_scan_hashed(uuid, uuid, text, text),
  public.claim_document_storage_transfer(), public.reserve_document_storage_remote_id(uuid, uuid, text),
  public.finish_document_storage_transfer(uuid, uuid, text, text, text),
  public.client_document_storage_download(uuid, uuid, uuid),
  public.firm_document_storage_download(uuid, uuid, uuid, uuid) to service_role;
