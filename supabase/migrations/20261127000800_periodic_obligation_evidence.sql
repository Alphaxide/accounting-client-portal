create schema compliance_work;
revoke all on schema compliance_work from public, anon, authenticated, service_role;

create table compliance_work.obligation_instances (
  id uuid primary key default gen_random_uuid(),
  organisation_id uuid not null,
  legal_entity_id uuid not null,
  site_id uuid,
  obligation_id uuid not null references compliance_library.obligations (id),
  obligation_version_id uuid not null references compliance_library.obligation_versions (id),
  period_start date not null,
  period_end date not null,
  due_on date not null,
  prepared_by uuid not null references auth.users (id),
  approved_by uuid references auth.users (id),
  status text not null default 'open' check (status in ('open', 'submitted', 'approved', 'closed')),
  evidence_revision bigint not null default 0,
  created_at timestamptz not null default now(),
  unique (id, organisation_id, legal_entity_id),
  unique nulls not distinct (organisation_id, legal_entity_id, site_id, obligation_id, period_start, period_end),
  foreign key (organisation_id, legal_entity_id) references public.legal_entities (organisation_id, id),
  foreign key (organisation_id, legal_entity_id, site_id) references public.sites (organisation_id, legal_entity_id, id),
  check (period_end >= period_start),
  check (
    (status in ('open', 'submitted') and approved_by is null)
    or (status in ('approved', 'closed') and approved_by is not null and approved_by <> prepared_by)
  )
);

create table compliance_work.evidence_versions (
  id uuid primary key default gen_random_uuid(),
  obligation_instance_id uuid not null,
  organisation_id uuid not null,
  legal_entity_id uuid not null,
  requirement_code text not null check (requirement_code ~ '^[a-z][a-z0-9_]*$'),
  version integer not null check (version > 0),
  original_filename text not null check (btrim(original_filename) <> ''),
  uploaded_by uuid not null references auth.users (id),
  verified_by uuid references auth.users (id),
  status text not null default 'pending' check (status in ('pending', 'quarantined', 'clean', 'verified', 'rejected')),
  sha256 text check (sha256 ~ '^[a-f0-9]{64}$'),
  object_key text generated always as (
    organisation_id::text || '/' || legal_entity_id::text || '/' || obligation_instance_id::text || '/' || id::text
  ) stored,
  created_at timestamptz not null default now(),
  unique (obligation_instance_id, requirement_code, version),
  foreign key (obligation_instance_id, organisation_id, legal_entity_id)
    references compliance_work.obligation_instances (id, organisation_id, legal_entity_id),
  check (status not in ('clean', 'verified') or sha256 is not null),
  check (
    (status <> 'verified' and verified_by is null)
    or (status = 'verified' and verified_by is not null and verified_by <> uploaded_by)
  )
);

alter table compliance_work.obligation_instances enable row level security;
alter table compliance_work.evidence_versions enable row level security;
revoke all on all tables in schema compliance_work from public, anon, authenticated, service_role;

create function compliance_work.guard_obligation_instance()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    if new.status <> 'open' or new.evidence_revision <> 0 then
      raise exception 'A new obligation instance must start open' using errcode = '23514';
    end if;
    if not exists (
      select 1 from compliance_library.obligation_versions as published
      where published.id = new.obligation_version_id and published.obligation_id = new.obligation_id
        and published.status = 'published' and published.effective_from <= new.period_start
        and published.frequency in ('monthly', 'quarterly', 'annual', 'instalment')
        and not exists (
          select 1 from compliance_library.obligation_versions as newer
          where newer.obligation_id = published.obligation_id and newer.status = 'published'
            and newer.effective_from > published.effective_from and newer.effective_from <= new.period_start
        )
    ) then
      raise exception 'Use the published periodic rule effective for this period' using errcode = '23514';
    end if;
    if exists (
      select 1 from compliance_library.obligation_versions as version
      cross join lateral jsonb_array_elements(version.evidence_requirements) as item(value)
      where version.id = new.obligation_version_id
        and (
          jsonb_typeof(item.value) <> 'object'
          or jsonb_typeof(item.value -> 'code') is distinct from 'string'
          or item.value ->> 'code' !~ '^[a-z][a-z0-9_]*$'
          or jsonb_typeof(item.value -> 'required') is distinct from 'boolean'
        )
    ) then
      raise exception 'Evidence requirements need a code and a required flag' using errcode = '23514';
    end if;
    return new;
  end if;

  if new.evidence_revision is distinct from old.evidence_revision then
    if pg_trigger_depth() = 2 and new.evidence_revision = old.evidence_revision + 1
      and to_jsonb(new) - 'evidence_revision' = to_jsonb(old) - 'evidence_revision' then
      return new;
    end if;
    raise exception 'Evidence revision is maintained by the database' using errcode = '23514';
  end if;

  if to_jsonb(new) - array['status', 'approved_by'] <> to_jsonb(old) - array['status', 'approved_by'] then
    raise exception 'Obligation instance identity, rule and dates are immutable' using errcode = '23514';
  end if;

  if not (
    (old.status = 'open' and new.status = 'submitted')
    or (old.status = 'submitted' and new.status in ('open', 'approved'))
    or (old.status = 'approved' and new.status = 'closed' and new.approved_by is not distinct from old.approved_by)
  ) then
    raise exception 'Invalid obligation workflow transition' using errcode = '23514';
  end if;

  if new.status = 'closed' and exists (
    select 1 from compliance_library.obligation_versions as version
    cross join lateral jsonb_array_elements(version.evidence_requirements) as item(value)
    where version.id = new.obligation_version_id and item.value @> '{"required":true}'
      and (
        select evidence.status from compliance_work.evidence_versions as evidence
        where evidence.obligation_instance_id = new.id and evidence.requirement_code = item.value ->> 'code'
        order by evidence.version desc limit 1
      ) is distinct from 'verified'
  ) then
    raise exception 'Required evidence must be verified before closing an obligation' using errcode = '23514';
  end if;
  return new;
end;
$$;

create function compliance_work.guard_evidence_version()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  instance_status text;
  rule_version_id uuid;
begin
  -- Changing the parent row serializes file changes with closure and forces
  -- stale repeatable-read transactions to retry.
  update compliance_work.obligation_instances set evidence_revision = evidence_revision + 1
  where id = new.obligation_instance_id
  returning status, obligation_version_id into instance_status, rule_version_id;

  if instance_status = 'closed' then
    raise exception 'Evidence is frozen on a closed obligation' using errcode = '23514';
  end if;

  if tg_op = 'INSERT' then
    if new.status <> 'pending' or new.sha256 is not null then
      raise exception 'Evidence must begin as a pending upload' using errcode = '23514';
    end if;
    if rule_version_id is not null and not exists (
      select 1 from compliance_library.obligation_versions as version
      where version.id = rule_version_id
        and version.evidence_requirements @> jsonb_build_array(jsonb_build_object('code', new.requirement_code))
    ) then
      raise exception 'Evidence must match a requirement on the obligation rule' using errcode = '23514';
    end if;
    return new;
  end if;

  -- Stored generated columns only have their final values after BEFORE triggers.
  if to_jsonb(new) - array['status', 'verified_by', 'sha256', 'object_key']
     <> to_jsonb(old) - array['status', 'verified_by', 'sha256', 'object_key'] then
    raise exception 'Evidence file identity and uploader are immutable' using errcode = '23514';
  end if;

  if not (
    (old.status = 'pending' and new.status in ('quarantined', 'rejected'))
    or (old.status = 'quarantined' and new.status in ('clean', 'rejected'))
    or (old.status = 'clean' and new.status in ('verified', 'rejected') and new.sha256 = old.sha256)
  ) then
    raise exception 'Invalid evidence workflow transition' using errcode = '23514';
  end if;
  return new;
end;
$$;

create function compliance_work.reject_evidence_deletion()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'Evidence version history cannot be deleted' using errcode = '23514';
end;
$$;

revoke all on all functions in schema compliance_work from public, anon, authenticated, service_role;

create trigger guard_obligation_instance
before insert or update on compliance_work.obligation_instances
for each row execute function compliance_work.guard_obligation_instance();

create trigger guard_evidence_version
before insert or update on compliance_work.evidence_versions
for each row execute function compliance_work.guard_evidence_version();

create trigger reject_evidence_deletion
before delete on compliance_work.evidence_versions
for each row execute function compliance_work.reject_evidence_deletion();

create trigger audit_obligation_instances
after insert or update of status or delete on compliance_work.obligation_instances
for each row execute function cms_audit.capture_provisioning_change('organisation_id');
