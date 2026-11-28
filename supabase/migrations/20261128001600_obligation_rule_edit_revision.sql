-- Advance the edit token even when multiple changes share a statement timestamp.
create function compliance_library.advance_rule_edit_timestamp()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := greatest(clock_timestamp(), old.updated_at + interval '1 microsecond');
  return new;
end;
$$;

revoke all on function compliance_library.advance_rule_edit_timestamp()
  from public, anon, authenticated, service_role;

-- This runs after the existing guard so publication still preserves reviewed content.
create trigger stamp_obligation_version_update
before update on compliance_library.obligation_versions
for each row execute function compliance_library.advance_rule_edit_timestamp();
