create or replace function compliance_work.scanned_object_matches(
  checked_version compliance_work.document_versions
)
returns boolean
language sql
stable
set search_path = ''
as $$
  select exists (
    select 1
    from storage.objects as object
    where object.bucket_id = 'compliance-evidence'
      and object.name = checked_version.object_key
      and object.id = checked_version.scan_object_id
      and object.version is not distinct from checked_version.scan_object_version
      and object.metadata ->> 'size' = checked_version.size_bytes::text
      and object.metadata ->> 'mimetype' = checked_version.content_type
  );
$$;

create function compliance_work.mark_document_available()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  stored storage.objects;
begin
  if new.uploaded_at is null then
    return new;
  end if;

  select object.* into stored
  from storage.objects as object
  where object.bucket_id = 'compliance-evidence'
    and object.name = new.object_key;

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

revoke all on function compliance_work.mark_document_available()
  from public, anon, authenticated, service_role;

create trigger mark_document_available
before insert or update of uploaded_at on compliance_work.document_versions
for each row
execute function compliance_work.mark_document_available();

update compliance_work.document_versions as version
set scan_status = 'clean',
    scan_lease = null,
    scan_object_id = object.id,
    scan_object_version = object.version
from storage.objects as object
where version.uploaded_at is not null
  and version.scan_status <> 'clean'
  and object.bucket_id = 'compliance-evidence'
  and object.name = version.object_key
  and object.metadata ->> 'size' = version.size_bytes::text
  and object.metadata ->> 'mimetype' = version.content_type;

drop function public.read_document_scan_queue();
drop function public.claim_document_scan();
drop function public.finish_document_scan_hashed(uuid, uuid, text, text);
drop function public.finish_document_scan(uuid, uuid, text);
drop index if exists compliance_work.document_scan_queue;
