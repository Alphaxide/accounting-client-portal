-- The library is platform-managed. Rust will expose authorised reads and change
-- commands after the catalogue and register-import workflow are connected.
create schema compliance_library;
revoke all on schema compliance_library from public, anon, authenticated, service_role;

create table compliance_library.compliance_areas (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[A-Z][A-Z0-9_]*$'),
  name text not null check (btrim(name) <> ''),
  created_at timestamptz not null default now()
);

create table compliance_library.obligations (
  id uuid primary key default gen_random_uuid(),
  code text not null unique check (code ~ '^[A-Z][A-Z0-9]*(-[A-Z0-9]+)+$'),
  created_at timestamptz not null default now()
);

create table compliance_library.obligation_versions (
  id uuid primary key default gen_random_uuid(),
  obligation_id uuid not null references compliance_library.obligations (id),
  version integer not null check (version > 0),
  compliance_area_id uuid not null references compliance_library.compliance_areas (id),
  title text not null check (btrim(title) <> ''),
  obligation_type text not null check (btrim(obligation_type) <> ''),
  frequency text not null check (frequency in (
    'monthly', 'quarterly', 'annual', 'instalment', 'event', 'expiry'
  )),
  trigger_rule jsonb not null default '{}' check (jsonb_typeof(trigger_rule) = 'object'),
  due_date_rule jsonb not null default '{}' check (jsonb_typeof(due_date_rule) = 'object'),
  applicability_rule jsonb not null default '{}' check (jsonb_typeof(applicability_rule) = 'object'),
  evidence_requirements jsonb not null default '[]' check (jsonb_typeof(evidence_requirements) = 'array'),
  owner_role text not null check (btrim(owner_role) <> ''),
  risk text not null check (risk in ('low', 'medium', 'high', 'critical')),
  effective_from date not null,
  source_reference text not null check (btrim(source_reference) <> ''),
  change_summary text not null check (btrim(change_summary) <> ''),
  status text not null default 'draft' check (status in ('draft', 'in_review', 'published')),
  author_user_id uuid not null references auth.users (id),
  reviewed_by uuid references auth.users (id),
  reviewed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (obligation_id, version),
  check (
    (status = 'published' and reviewed_by is not null and reviewed_at is not null and reviewed_by <> author_user_id)
    or (status <> 'published' and reviewed_by is null and reviewed_at is null)
  ),
  check (
    status = 'draft' or (
      due_date_rule <> '{}'::jsonb
      and applicability_rule <> '{}'::jsonb
      and (frequency not in ('event', 'expiry') or trigger_rule <> '{}'::jsonb)
    )
  )
);

comment on column compliance_library.obligation_versions.source_reference is
  'Reviewed source document reference, including register location or regulatory citation.';

create unique index obligation_published_effective_date
  on compliance_library.obligation_versions (obligation_id, effective_from desc)
  where status = 'published';

alter table compliance_library.compliance_areas enable row level security;
alter table compliance_library.obligations enable row level security;
alter table compliance_library.obligation_versions enable row level security;
revoke all on all tables in schema compliance_library from public, anon, authenticated, service_role;

create function compliance_library.guard_code_change()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.code <> old.code then
    raise exception 'Published catalogue identifiers are stable' using errcode = '23514';
  end if;
  return new;
end;
$$;

revoke all on function compliance_library.guard_code_change() from public, anon, authenticated, service_role;

create trigger guard_compliance_area_code
before update of code on compliance_library.compliance_areas
for each row execute function compliance_library.guard_code_change();

create trigger guard_obligation_code
before update of code on compliance_library.obligations
for each row execute function compliance_library.guard_code_change();

create function compliance_library.guard_version_change()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    if new.status <> 'draft' then
      raise exception 'New obligation versions must start as drafts' using errcode = '23514';
    end if;
    return new;
  end if;

  if old.status = 'published' then
    raise exception 'Published obligation versions are immutable' using errcode = '23514';
  end if;

  if tg_op = 'DELETE' then
    if old.status <> 'draft' then
      raise exception 'Return an obligation version to draft before deleting it' using errcode = '23514';
    end if;
    return old;
  end if;

  if (new.id, new.obligation_id, new.version, new.author_user_id, new.created_at)
     is distinct from (old.id, old.obligation_id, old.version, old.author_user_id, old.created_at) then
    raise exception 'Obligation version identity and authorship are immutable' using errcode = '23514';
  end if;

  if (old.status = 'draft' and new.status = 'published')
     or (old.status = 'in_review' and new.status = 'in_review') then
    raise exception 'Use the draft, review and publish workflow' using errcode = '23514';
  end if;

  if new.status = 'published' then
    if to_jsonb(new) - array['status', 'reviewed_by', 'reviewed_at', 'updated_at']
       <> to_jsonb(old) - array['status', 'reviewed_by', 'reviewed_at', 'updated_at'] then
      raise exception 'Publication must preserve the reviewed content' using errcode = '23514';
    end if;
    new.reviewed_at := statement_timestamp();
  end if;

  new.updated_at := statement_timestamp();
  return new;
end;
$$;

revoke all on function compliance_library.guard_version_change() from public, anon, authenticated, service_role;

create trigger guard_obligation_version_change
before insert or update or delete on compliance_library.obligation_versions
for each row execute function compliance_library.guard_version_change();

create trigger audit_compliance_areas
after insert or update or delete on compliance_library.compliance_areas
for each row execute function cms_audit.capture_provisioning_change();

create trigger audit_obligations
after insert or update or delete on compliance_library.obligations
for each row execute function cms_audit.capture_provisioning_change();

create trigger audit_obligation_versions
after insert or update or delete on compliance_library.obligation_versions
for each row execute function cms_audit.capture_provisioning_change();
