create table compliance_work.audit_archives (
  audit_id uuid primary key references compliance_work.audit_engagements(id),
  scope_id uuid not null references public.client_engagement_scopes(id),
  retained_until date not null,
  signed_at timestamptz not null,
  record jsonb not null
);
create index audit_archives_scope on compliance_work.audit_archives(scope_id);
alter table compliance_work.audit_archives enable row level security;
revoke all on compliance_work.audit_archives from public, anon, authenticated, service_role;
create trigger log_audit_trial_balance after insert or update on compliance_work.audit_trial_balances
for each row execute function compliance_work.audit_delivery_change();

create function compliance_work.archive_audit()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into compliance_work.audit_archives(audit_id,scope_id,retained_until,signed_at,record)
  select new.id,new.scope_id,new.retained_until,new.signed_at,
    jsonb_build_object(
      'audit',to_jsonb(new),'entity',entity.name,'client',client.name,'prepared_by',compliance_work.delivery_actor_name(new.owner_id),
      'signed_by',compliance_work.delivery_actor_name(new.signed_by),
      'issued_report', (select jsonb_build_object('version_id',v.id,'document_id',v.document_id,
        'version_number',v.version_number,'filename',v.original_filename) from compliance_work.document_versions v where v.id = new.report_version_id),
      'trial_balance', (select to_jsonb(b) || jsonb_build_object('filename',v.original_filename,'document_id',v.document_id)
        from compliance_work.audit_trial_balances b join compliance_work.document_versions v on v.id = b.source_version_id where b.audit_id = new.id),
      'workpapers',coalesce((select jsonb_agg(to_jsonb(p) || jsonb_build_object('assignee',compliance_work.delivery_actor_name(p.assigned_to),
        'filename',v.original_filename,'document_id',v.document_id,'version_number',v.version_number) order by p.due_on,p.id)
        from compliance_work.audit_procedures p left join compliance_work.document_versions v on v.id = p.evidence_version_id
        where p.audit_id = new.id),'[]'))
  from public.client_engagement_scopes scope
  join public.legal_entities entity on entity.id = scope.legal_entity_id
  join public.organisations client on client.id = scope.client_organisation_id
  where scope.id = new.scope_id;
  return new;
end;
$$;

create trigger archive_signed_audit after update of status on compliance_work.audit_engagements
for each row when (old.status <> 'signed_off' and new.status = 'signed_off')
execute function compliance_work.archive_audit();

create function public.read_delivery_archive(workspace_id uuid, audit_id uuid default null)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id',archive.audit_id,'signed_at',archive.signed_at,
    'retained_until',archive.retained_until,'title',archive.record #>> '{audit,title}',
    'client',archive.record ->> 'client','entity',archive.record ->> 'entity') ||
    case when read_delivery_archive.audit_id is null then '{}'::jsonb else jsonb_build_object('record',archive.record) end
    order by archive.signed_at desc),'[]')
  from compliance_work.audit_archives archive
  join public.client_engagement_scopes scope on scope.id = archive.scope_id
  join public.client_engagements engagement on engagement.id = scope.engagement_id
  where (read_delivery_archive.audit_id is null or archive.audit_id = read_delivery_archive.audit_id)
    and scope.firm_organisation_id = workspace_id and scope.allows_document_review
    and engagement.status in ('approved','ended')
    and exists (select from public.client_engagement_assignments assignment
      join public.memberships member on member.organisation_id = assignment.firm_organisation_id
        and member.user_id = assignment.user_id and member.role = assignment.membership_role
      where assignment.scope_id = scope.id and assignment.user_id = auth.uid()
        and assignment.revoked_at is null and member.revoked_at is null
        and assignment.granted_at <= now());
$$;

create function compliance_work.save_audit_trial_balance(workspace_id uuid, input jsonb)
returns uuid language plpgsql set search_path = '' as $$
declare
  actor uuid := auth.uid();
  target compliance_work.audit_engagements;
  scope public.client_engagement_scopes;
  evidence uuid := (input ->> 'version_id')::uuid;
  accounts jsonb := input -> 'accounts';
  debits numeric;
  credits numeric;
begin
  select a.* into target from compliance_work.audit_engagements a where a.id = (input ->> 'id')::uuid
    and compliance_work.can_use_objective_scope(a.scope_id,workspace_id,actor) for update;
  if not found then raise sqlstate 'PT404' using message = 'Audit unavailable'; end if;
  select * into strict scope from public.client_engagement_scopes where id = target.scope_id;
  if target.owner_id <> actor or not compliance_work.has_file_permission(scope.id,actor,'review') then
    raise sqlstate 'PT403' using message = 'Only the audit owner can import a trial balance';
  end if;
  if target.status not in ('planning','fieldwork') or target.revision is distinct from (input ->> 'revision')::integer then
    raise sqlstate 'PT409' using message = 'The audit changed or is under review';
  end if;
  if not compliance_work.delivery_evidence(evidence,scope.client_organisation_id,scope.legal_entity_id,target.period_start,target.period_end)
    or jsonb_typeof(accounts) is distinct from 'array' then
    raise sqlstate 'PT400' using message = 'Choose a source file for the same entity and reporting period';
  end if;
  if jsonb_array_length(accounts) not between 1 and 250 or exists (
    select from jsonb_array_elements(accounts) row
    where jsonb_typeof(row) is distinct from 'object'
      or char_length(btrim(coalesce(row ->> 'account',''))) not between 1 and 100
      or lower(coalesce(row ->> 'debit','')) !~ '^[0-9]{1,15}(\.[0-9]{1,2})?$'
      or lower(coalesce(row ->> 'credit','')) !~ '^[0-9]{1,15}(\.[0-9]{1,2})?$'
  ) then raise sqlstate 'PT400' using message = 'Use up to 250 accounts with valid debit and credit values'; end if;
  if exists (select from jsonb_array_elements(accounts) row group by lower(btrim(row ->> 'account')) having count(*) > 1) then
    raise sqlstate 'PT400' using message = 'Account identifiers must be unique';
  end if;
  select sum((row ->> 'debit')::numeric),sum((row ->> 'credit')::numeric)
  into debits,credits from jsonb_array_elements(accounts) row;
  if debits <> credits then raise sqlstate 'PT409' using message = 'Trial balance debits and credits must agree'; end if;
  insert into compliance_work.audit_trial_balances(audit_id,source_version_id,accounts,imported_by)
  values(target.id,evidence,accounts,actor)
  on conflict (audit_id) do update set source_version_id = excluded.source_version_id,accounts = excluded.accounts,
    imported_by = actor,imported_at = statement_timestamp();
  update compliance_work.audit_engagements set revision = revision + 1 where id = target.id;
  return target.id;
end;
$$;

revoke all on function compliance_work.archive_audit(), compliance_work.save_audit_trial_balance(uuid,jsonb),
  public.read_delivery_archive(uuid,uuid) from public, anon, authenticated, service_role;
grant execute on function public.read_delivery_archive(uuid,uuid) to authenticated;



create or replace function public.change_engagement_delivery(workspace_id uuid, operation text, input jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  target uuid;
begin
  if operation = 'audit_trial_balance' then
    target := compliance_work.save_audit_trial_balance(workspace_id,input);
  elsif operation like 'audit\_%' escape '\' or operation like 'procedure\_%' escape '\' then
    target := compliance_work.change_engagement_audit(workspace_id,operation,input);
  elsif operation like 'tax\_%' escape '\' then
    target := compliance_work.change_engagement_tax(workspace_id,operation,input);
  elsif operation like 'action\_%' escape '\' then
    target := compliance_work.change_engagement_action(workspace_id,operation,input);
  else
    raise sqlstate 'PT400' using message = 'Unknown engagement action';
  end if;
  return jsonb_build_object('id',target);
exception when data_exception or integrity_constraint_violation then
  raise sqlstate 'PT400' using message = 'Check the supplied fields, dates and amounts';
end;
$$;

create function public.delivery_archive_download(actor_id uuid, workspace_id uuid, audit_id uuid, version_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  target record;
begin
  select document.organisation_id, document.id as document_id, version.original_filename
  into target
  from compliance_work.audit_archives archive
  join public.client_engagement_scopes scope on scope.id = archive.scope_id
  join public.client_engagements engagement on engagement.id = scope.engagement_id
  join compliance_work.document_versions version on version.id = delivery_archive_download.version_id
  join compliance_work.documents document on document.id = version.document_id
  where archive.audit_id = delivery_archive_download.audit_id
    and scope.firm_organisation_id = workspace_id and scope.allows_document_review
    and engagement.status in ('approved','ended')
    and document.organisation_id = scope.client_organisation_id and document.legal_entity_id = scope.legal_entity_id
    and version.scan_status = 'clean' and compliance_work.scanned_object_matches(version)
    and (archive.record #>> '{issued_report,version_id}' = version.id::text
      or archive.record #>> '{trial_balance,source_version_id}' = version.id::text
      or exists (select from jsonb_array_elements(archive.record -> 'workpapers') paper where paper ->> 'evidence_version_id' = version.id::text))
    and exists (select from public.client_engagement_assignments assignment
      join public.memberships member on member.organisation_id = assignment.firm_organisation_id
        and member.user_id = assignment.user_id and member.role = assignment.membership_role
      where assignment.scope_id = scope.id and assignment.user_id = actor_id and assignment.granted_at <= now()
        and assignment.revoked_at is null and member.revoked_at is null);
  if not found then raise sqlstate 'PT404' using message = 'Archived evidence unavailable'; end if;
  insert into cms_audit.audit_logs(actor_user_id,actor_database_role,organisation_id,table_name,operation,after_state)
  values (actor_id,'service_role',workspace_id,'compliance_work.audit_archives.download','UPDATE',
    jsonb_build_object('audit_id',audit_id,'version_id',version_id));
  return jsonb_build_object('organisation_id',target.organisation_id,'document',
    jsonb_build_object('document_id',target.document_id,'filename',target.original_filename));
end;
$$;
revoke all on function public.delivery_archive_download(uuid,uuid,uuid,uuid) from public, anon, authenticated, service_role;
grant execute on function public.delivery_archive_download(uuid,uuid,uuid,uuid) to service_role;
