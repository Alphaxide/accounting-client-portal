create table compliance_work.audit_engagements (
  id uuid primary key,
  scope_id uuid not null references public.client_engagement_scopes(id),
  title text not null check (char_length(btrim(title)) between 1 and 140),
  period_start date not null,
  period_end date not null check (period_end >= period_start),
  due_on date not null,
  owner_id uuid not null references auth.users(id),
  accepted boolean not null default false,
  independence text,
  plan text,
  materiality numeric(18,2) check (materiality > 0),
  conclusion text,
  status text not null default 'planning' check (status in ('planning','fieldwork','review','signed_off')),
  signed_by uuid references auth.users(id),
  signed_at timestamptz,
  retained_until date,
  report_version_id uuid references compliance_work.document_versions(id),
  review_note text,
  revision integer not null default 0,
  check (isfinite(period_start) and isfinite(period_end) and isfinite(due_on)),
  check (status <> 'signed_off' or (signed_by is not null and signed_by <> owner_id
    and signed_at is not null and retained_until is not null and report_version_id is not null))
);

create table compliance_work.audit_procedures (
  id uuid primary key,
  audit_id uuid not null references compliance_work.audit_engagements(id),
  title text not null check (char_length(btrim(title)) between 1 and 140),
  risk text not null,
  assigned_to uuid not null references auth.users(id),
  due_on date not null,
  result text,
  finding text,
  resolution text,
  evidence_version_id uuid references compliance_work.document_versions(id),
  completed_by uuid references auth.users(id),
  revision integer not null default 0
);

create table compliance_work.audit_trial_balances (
  audit_id uuid primary key references compliance_work.audit_engagements(id),
  source_version_id uuid not null references compliance_work.document_versions(id),
  accounts jsonb not null,
  imported_by uuid not null references auth.users(id),
  imported_at timestamptz not null default statement_timestamp()
);
create table compliance_work.tax_filings (
  id uuid primary key,
  organisation_id uuid not null,
  entity_id uuid not null,
  tax_type text not null check (tax_type in ('PAYE','VAT','withholding','income_tax')),
  period_start date not null,
  period_end date not null check (period_end >= period_start),
  due_on date not null,
  amendment_of uuid references compliance_work.tax_filings(id),
  owner_id uuid not null references auth.users(id),
  approval_by uuid references auth.users(id),
  status text not null default 'preparing' check (status in ('preparing','review','approved','filed','rejected')),
  return_version_id uuid references compliance_work.document_versions(id),
  acknowledgement_version_id uuid references compliance_work.document_versions(id),
  payment_version_id uuid references compliance_work.document_versions(id),
  filing_reference text,
  filed_on date,
  payment_reference text,
  paid_on date,
  is_nil boolean not null default false,
  amount_due numeric(18,2) check (amount_due >= 0),
  reconciliation text,
  review_note text,
  revision integer not null default 0,
  foreign key (organisation_id,entity_id) references public.legal_entities(organisation_id,id),
  check (isfinite(period_start) and isfinite(period_end) and isfinite(due_on)),
  check (approval_by is null or approval_by <> owner_id),
  check (status <> 'filed' or (acknowledgement_version_id is not null and filed_on is not null and filing_reference is not null)),
  check (paid_on is null or (status = 'filed' and payment_reference is not null and payment_version_id is not null))
);
create unique index tax_filings_original_period
  on compliance_work.tax_filings(entity_id,tax_type,period_start,period_end) where amendment_of is null;
create unique index tax_filings_one_amendment
  on compliance_work.tax_filings(amendment_of) where amendment_of is not null;

create table compliance_work.tax_schedules (
  id uuid primary key,
  organisation_id uuid not null,
  entity_id uuid not null,
  tax_type text not null check (tax_type in ('PAYE','VAT','withholding','income_tax')),
  cadence_months integer not null check (cadence_months in (1,12)),
  first_period date not null,
  due_month_after_start integer not null check (due_month_after_start between 1 and 24),
  due_day integer not null check (due_day between 1 and 31),
  rule_source text not null check (char_length(btrim(rule_source)) between 1 and 500),
  approved_by uuid not null references auth.users(id),
  active boolean not null default true,
  foreign key (organisation_id,entity_id) references public.legal_entities(organisation_id,id)
);
create unique index tax_schedules_current on compliance_work.tax_schedules(entity_id,tax_type) where active;

create table compliance_work.engagement_actions (
  id uuid primary key,
  scope_id uuid not null references public.client_engagement_scopes(id),
  title text not null check (char_length(btrim(title)) between 1 and 140),
  source_message_id uuid references compliance_work.workspace_messages(id),
  assigned_to uuid not null references auth.users(id),
  created_by uuid not null references auth.users(id),
  due_on date not null,
  completed_at timestamptz,
  resolution text
);
create index audit_engagements_scope on compliance_work.audit_engagements(scope_id);
create index audit_procedures_audit on compliance_work.audit_procedures(audit_id);
create index engagement_actions_scope on compliance_work.engagement_actions(scope_id);
create index tax_filings_org on compliance_work.tax_filings(organisation_id, entity_id);

alter table compliance_work.audit_trial_balances enable row level security;
revoke all on compliance_work.audit_trial_balances from public, anon, authenticated, service_role;
alter table compliance_work.audit_engagements enable row level security;
alter table compliance_work.audit_procedures enable row level security;
alter table compliance_work.tax_filings enable row level security;
alter table compliance_work.tax_schedules enable row level security;
alter table compliance_work.engagement_actions enable row level security;
revoke all on compliance_work.audit_engagements, compliance_work.audit_procedures, compliance_work.tax_filings,
  compliance_work.tax_schedules, compliance_work.engagement_actions from public, anon, authenticated, service_role;

create function compliance_work.delivery_scope_visible(target public.client_engagement_scopes, workspace uuid, actor uuid)
returns boolean language sql stable set search_path = '' as $$
  select (workspace = target.firm_organisation_id and compliance_work.can_use_objective_scope(target.id,workspace,actor))
    or (workspace = target.client_organisation_id
      and compliance_work.can_upload_client_document(actor,workspace,target.legal_entity_id));
$$;

create function compliance_work.delivery_tax_scope(workspace uuid, engagement uuid, entity uuid, actor uuid)
returns table (organisation_id uuid, scope_id uuid, can_review boolean)
language sql stable set search_path = '' as $$
  select e.organisation_id, null::uuid, exists (
    select from public.memberships m where m.organisation_id = workspace and m.user_id = actor
      and m.role = 'client_owner' and m.revoked_at is null
  )
  from public.legal_entities e
  where engagement is null and e.id = entity and e.organisation_id = workspace
    and compliance_work.can_upload_client_document(actor,workspace,entity)
  union all
  select s.client_organisation_id, s.id, compliance_work.has_file_permission(s.id,actor,'approve')
  from public.client_engagement_scopes s
  where engagement is not null and s.engagement_id = engagement and s.legal_entity_id = entity
    and s.site_id is null and compliance_work.can_use_objective_scope(s.id,workspace,actor);
$$;

create function compliance_work.delivery_actor_name(actor uuid)
returns text language sql stable set search_path = '' as $$
  select coalesce(nullif(btrim(u.raw_user_meta_data ->> 'full_name'), ''), u.email) from auth.users u where u.id = actor;
$$;

create function compliance_work.delivery_assignee(target public.client_engagement_scopes, email text, firm_only boolean)
returns uuid language sql stable set search_path = '' as $$
  select u.id from auth.users u where lower(u.email) = lower(btrim(email))
    and (compliance_work.can_use_objective_scope(target.id,target.firm_organisation_id,u.id)
      or (not firm_only and compliance_work.can_upload_client_document(u.id,target.client_organisation_id,target.legal_entity_id)));
$$;

create function compliance_work.delivery_evidence(target_version uuid, organisation uuid, entity uuid, period_from date, period_to date)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select from compliance_work.document_versions v join compliance_work.documents d on d.id = v.document_id
    where v.id = target_version and d.organisation_id = organisation and d.legal_entity_id = entity
      and (period_from is null or (d.period_start = period_from and d.period_end = period_to))
      and v.uploaded_at is not null and v.scan_status = 'clean' and compliance_work.scanned_object_matches(v)
  );
$$;

create function compliance_work.audit_delivery_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into cms_audit.audit_logs(actor_user_id,actor_database_role,organisation_id,table_name,operation,before_state,after_state)
  values (auth.uid(),'authenticated',null,tg_table_schema || '.' || tg_table_name,tg_op,
    case when tg_op <> 'INSERT' then to_jsonb(old) end, to_jsonb(new));
  return new;
end;
$$;
create trigger log_audit_engagement after insert or update on compliance_work.audit_engagements
for each row execute function compliance_work.audit_delivery_change();
create trigger log_audit_procedure after insert or update on compliance_work.audit_procedures
for each row execute function compliance_work.audit_delivery_change();
create trigger log_tax_filing after insert or update on compliance_work.tax_filings
for each row execute function compliance_work.audit_delivery_change();
create trigger log_tax_schedule after insert or update on compliance_work.tax_schedules
for each row execute function compliance_work.audit_delivery_change();
create trigger log_engagement_action after insert or update on compliance_work.engagement_actions
for each row execute function compliance_work.audit_delivery_change();

create function public.read_engagement_delivery(workspace_id uuid, engagement_id uuid default null)
returns jsonb language sql stable security definer set search_path = '' as $$
  with scopes as (
    select s.* from public.client_engagement_scopes s
    where (read_engagement_delivery.engagement_id is null or s.engagement_id = read_engagement_delivery.engagement_id)
      and compliance_work.delivery_scope_visible(s,workspace_id,auth.uid())
  ), entities as (
    select e.id,e.organisation_id,e.name from public.legal_entities e where
      (e.organisation_id = workspace_id and read_engagement_delivery.engagement_id is null and compliance_work.can_upload_client_document(auth.uid(),workspace_id,e.id))
      or exists (select from scopes s where s.legal_entity_id = e.id and s.firm_organisation_id = workspace_id and s.site_id is null)
  )
  select jsonb_build_object(
    'entities', coalesce((select jsonb_agg(jsonb_build_object('id',e.id,'name',e.name)) from entities e), '[]'),
    'schedule_entities', coalesce((select jsonb_agg(e.id) from entities e
      join lateral compliance_work.delivery_tax_scope(workspace_id,engagement_id,e.id,auth.uid()) permission on permission.can_review), '[]'),
    'audits', coalesce((select jsonb_agg(to_jsonb(a) || jsonb_build_object(
      'entity_id',s.legal_entity_id,'owner',compliance_work.delivery_actor_name(a.owner_id),
      'signer',compliance_work.delivery_actor_name(a.signed_by),
      'trial_balance',(select jsonb_build_object('count',jsonb_array_length(b.accounts),'filename',v.original_filename,
        'source_version_id',b.source_version_id) from compliance_work.audit_trial_balances b
        join compliance_work.document_versions v on v.id = b.source_version_id where b.audit_id = a.id),
      'can_prepare', a.owner_id = auth.uid() and compliance_work.has_file_permission(s.id,auth.uid(),'review'),
      'can_review', a.owner_id <> auth.uid() and compliance_work.has_file_permission(s.id,auth.uid(),'approve'),
      'procedures',coalesce((select jsonb_agg(to_jsonb(p) || jsonb_build_object(
        'assignee',compliance_work.delivery_actor_name(p.assigned_to),'mine',p.assigned_to = auth.uid(),
        'filename',v.original_filename,'document_id',v.document_id) order by p.due_on,p.id)
        from compliance_work.audit_procedures p left join compliance_work.document_versions v on v.id = p.evidence_version_id
        where p.audit_id = a.id),'[]')) order by a.due_on,a.id)
      from compliance_work.audit_engagements a join scopes s on s.id = a.scope_id where s.firm_organisation_id = workspace_id),'[]'),
    'tax',coalesce((select jsonb_agg(to_jsonb(t) || jsonb_build_object('entity_name',e.name,'owner',compliance_work.delivery_actor_name(t.owner_id),
      'mine',t.owner_id = auth.uid(),'can_review',t.owner_id <> auth.uid() and coalesce(permission.can_review,false),
      'evidence',coalesce((select jsonb_agg(jsonb_build_object('version_id',v.id,'document_id',v.document_id,
        'filename',v.original_filename)) from compliance_work.document_versions v
        where v.id in (t.return_version_id,t.acknowledgement_version_id,t.payment_version_id)), '[]'))
      order by t.due_on,t.id) from compliance_work.tax_filings t join entities e on e.id = t.entity_id
      left join lateral compliance_work.delivery_tax_scope(workspace_id,engagement_id,e.id,auth.uid()) permission on true),'[]'),
    'legacy_paye',coalesce((select jsonb_agg(jsonb_build_object('id',i.id,'entity_id',e.id,'entity_name',e.name,'period_start',i.period_start,
      'period_end',i.period_end,'due_on',i.due_on,'status',i.status,'filing',p.filing) order by i.due_on,i.id)
      from compliance_work.obligation_instances i join compliance_work.paye_periods p on p.period_id = i.id
      join entities e on e.id = i.legal_entity_id),'[]'),
    'schedules',coalesce((select jsonb_agg(to_jsonb(r) order by r.tax_type,e.name) from compliance_work.tax_schedules r
      join entities e on e.id = r.entity_id where r.active),'[]'),
    'actions',coalesce((select jsonb_agg(to_jsonb(a) || jsonb_build_object(
      'assignee',compliance_work.delivery_actor_name(a.assigned_to),'mine',a.assigned_to = auth.uid(),
      'can_reassign',a.created_by = auth.uid() or (workspace_id = s.firm_organisation_id
        and compliance_work.has_file_permission(s.id,auth.uid(),'approve')),
      'entity_name',e.name) order by a.due_on,a.id)
      from compliance_work.engagement_actions a join scopes s on s.id = a.scope_id
      join public.legal_entities e on e.id = s.legal_entity_id),'[]')
  );
$$;

create function compliance_work.change_engagement_audit(workspace_id uuid, operation text, input jsonb)
returns uuid language plpgsql set search_path = '' as $$
declare
  actor uuid := auth.uid();
  identifier uuid := (input ->> 'id')::uuid;
  target compliance_work.audit_engagements;
  scope public.client_engagement_scopes;
  procedure_row compliance_work.audit_procedures;
  evidence uuid;
  assignee uuid;
  can_review boolean;
begin
  if operation = 'audit_create' then
    select s.* into scope from public.client_engagement_scopes s
    where s.engagement_id = (input ->> 'engagement_id')::uuid and s.legal_entity_id = (input ->> 'entity_id')::uuid
      and s.site_id is null and compliance_work.can_use_objective_scope(s.id,workspace_id,actor)
      and compliance_work.has_file_permission(s.id,actor,'review');
    if not found then raise sqlstate 'PT404' using message = 'Audit scope unavailable'; end if;
    insert into compliance_work.audit_engagements(id,scope_id,title,period_start,period_end,due_on,owner_id)
    values (identifier,scope.id,btrim(input ->> 'title'),(input ->> 'period_start')::date,(input ->> 'period_end')::date,(input ->> 'due_on')::date,actor)
    on conflict (id) do nothing;
    if not found and not exists (select from compliance_work.audit_engagements a where a.id = identifier and a.scope_id = scope.id and a.owner_id = actor) then
      raise sqlstate 'PT409' using message = 'Audit identifier already in use';
    end if;
    return identifier;
  end if;
  select a.* into target from compliance_work.audit_engagements a
    where a.id = identifier and compliance_work.can_use_objective_scope(a.scope_id,workspace_id,actor) for update;
  if not found then raise sqlstate 'PT404' using message = 'Audit unavailable'; end if;
  select * into strict scope from public.client_engagement_scopes where id = target.scope_id;
  if target.status = 'signed_off' then raise sqlstate 'PT409' using message = 'Signed-off audits are read-only'; end if;
  can_review := compliance_work.has_file_permission(scope.id,actor,'approve') and actor <> target.owner_id;
  if operation in ('audit_sign','audit_return') then
    if not can_review then raise sqlstate 'PT403' using message = 'A separate engagement approver is required'; end if;
    if target.status <> 'review' or target.revision is distinct from (input ->> 'revision')::integer then
      raise sqlstate 'PT409' using message = 'The audit review changed';
    end if;
    if operation = 'audit_sign' then
      if exists (select from compliance_work.audit_procedures p where p.audit_id = target.id and p.completed_by = actor) then
        raise sqlstate 'PT403' using message = 'A reviewer who performed audit procedures cannot sign off the same audit';
      end if;
      evidence := nullif(input ->> 'version_id','')::uuid;
      if not compliance_work.delivery_evidence(evidence,scope.client_organisation_id,scope.legal_entity_id,target.period_start,target.period_end)
        or not compliance_work.objective_file_approved(scope.engagement_id,evidence)
        or nullif(input ->> 'retained_until','')::date is null
        or not isfinite((input ->> 'retained_until')::date)
        or (input ->> 'retained_until')::date <= (now() at time zone 'Africa/Nairobi')::date then
        raise sqlstate 'PT400' using message = 'Choose an approved final report and a future retention date';
      end if;
      if exists (select from compliance_work.audit_procedures p where p.audit_id = target.id and p.evidence_version_id is not null
          and not compliance_work.delivery_evidence(p.evidence_version_id,scope.client_organisation_id,scope.legal_entity_id,null,null))
        or exists (select from compliance_work.audit_trial_balances b where b.audit_id = target.id
          and not compliance_work.delivery_evidence(b.source_version_id,scope.client_organisation_id,scope.legal_entity_id,target.period_start,target.period_end)) then
        raise sqlstate 'PT409' using message = 'Restore missing evidence before signing off';
      end if;
      update compliance_work.audit_engagements set status = 'signed_off', signed_at = now(), signed_by = actor,
        report_version_id = evidence, retained_until = (input ->> 'retained_until')::date, revision = revision + 1 where id = identifier;
    else
      if nullif(btrim(input ->> 'note'),'') is null then raise sqlstate 'PT400' using message = 'Enter review notes'; end if;
      update compliance_work.audit_engagements set status = 'fieldwork', review_note = btrim(input ->> 'note'), revision = revision + 1 where id = identifier;
    end if;
    return identifier;
  end if;
  if operation = 'audit_reassign' then
    if not (can_review or (actor = target.owner_id and compliance_work.has_file_permission(scope.id,actor,'review'))) then
      raise sqlstate 'PT403' using message = 'Only the audit owner or approver can reassign it';
    end if;
    if target.status not in ('planning','fieldwork') or target.revision is distinct from (input ->> 'revision')::integer then
      raise sqlstate 'PT409' using message = 'Return the audit from review before reassigning it';
    end if;
    assignee := compliance_work.delivery_assignee(scope,input ->> 'assignee',true);
    if assignee is null or not compliance_work.has_file_permission(scope.id,assignee,'review') then
      raise sqlstate 'PT404' using message = 'Select an active audit team member';
    end if;
    update compliance_work.audit_engagements set owner_id = assignee,revision = revision + 1 where id = identifier;
    return identifier;
  end if;
  if target.status = 'review' then raise sqlstate 'PT409' using message = 'Return the audit from review before editing'; end if;
  if not compliance_work.has_file_permission(scope.id,actor,'review') then
    raise sqlstate 'PT403' using message = 'Audit work permission is required';
  end if;
  if operation = 'procedure_result' then
    select * into procedure_row from compliance_work.audit_procedures
    where id = (input ->> 'procedure_id')::uuid and audit_id = identifier;
    if not found then raise sqlstate 'PT404' using message = 'Procedure unavailable'; end if;
    if procedure_row.assigned_to <> actor then raise sqlstate 'PT403' using message = 'Only the assignee can record findings'; end if;
    if procedure_row.revision is distinct from (input ->> 'revision')::integer or target.status <> 'fieldwork' then
      raise sqlstate 'PT409' using message = 'The procedure changed or fieldwork is not open';
    end if;
    evidence := nullif(input ->> 'version_id','')::uuid;
    if evidence is not null and not compliance_work.delivery_evidence(evidence,scope.client_organisation_id,scope.legal_entity_id,null,null) then
      raise sqlstate 'PT400' using message = 'Choose evidence from the audit entity';
    end if;
    if nullif(btrim(input ->> 'result'),'') is null then raise sqlstate 'PT400' using message = 'Enter the work performed and result'; end if;
    update compliance_work.audit_procedures set result = btrim(input ->> 'result'), evidence_version_id = evidence,
      finding = nullif(btrim(input ->> 'finding'),''), resolution = nullif(btrim(input ->> 'resolution'),''),
      completed_by = actor, revision = revision + 1 where id = procedure_row.id;
    return identifier;
  end if;
  if target.owner_id <> actor then raise sqlstate 'PT403' using message = 'Only the audit owner can take this action'; end if;
  if target.revision is distinct from (input ->> 'revision')::integer then raise sqlstate 'PT409' using message = 'The audit changed'; end if;
  if operation = 'audit_plan' then
    if input ->> 'accepted' is distinct from 'true' or nullif(btrim(input ->> 'independence'),'') is null
      or nullif(btrim(input ->> 'plan'),'') is null or nullif(input ->> 'materiality','') is null then
      raise sqlstate 'PT400' using message = 'Confirm acceptance and record independence, risks and materiality';
    end if;
    update compliance_work.audit_engagements set accepted = true, independence = btrim(input ->> 'independence'),
      plan = btrim(input ->> 'plan'), materiality = (input ->> 'materiality')::numeric, status = 'fieldwork', revision = revision + 1
    where id = identifier;
  elsif operation = 'procedure_create' then
    assignee := compliance_work.delivery_assignee(scope,input ->> 'assignee',true);
    if assignee is null or not compliance_work.has_file_permission(scope.id,assignee,'review') then
      raise sqlstate 'PT404' using message = 'Select an active reviewer from the engagement';
    end if;
    if nullif(btrim(input ->> 'risk'),'') is null then raise sqlstate 'PT400' using message = 'Enter the risk addressed'; end if;
    insert into compliance_work.audit_procedures(id,audit_id,title,risk,assigned_to,due_on)
    values ((input ->> 'procedure_id')::uuid,identifier,btrim(input ->> 'title'),btrim(input ->> 'risk'),assignee,(input ->> 'due_on')::date)
    on conflict (id) do nothing;
    if not found and not exists (select from compliance_work.audit_procedures p where p.id = (input ->> 'procedure_id')::uuid and p.audit_id = identifier) then
      raise sqlstate 'PT409' using message = 'Procedure identifier already in use';
    end if;
  elsif operation = 'procedure_reassign' then
    select * into procedure_row from compliance_work.audit_procedures
      where id = (input ->> 'procedure_id')::uuid and audit_id = identifier;
    if not found then raise sqlstate 'PT404' using message = 'Procedure unavailable'; end if;
    if procedure_row.completed_by is not null or procedure_row.revision is distinct from (input ->> 'procedure_revision')::integer then
      raise sqlstate 'PT409' using message = 'Only an open, current procedure can be reassigned';
    end if;
    assignee := compliance_work.delivery_assignee(scope,input ->> 'assignee',true);
    if assignee is null or not compliance_work.has_file_permission(scope.id,assignee,'review') then
      raise sqlstate 'PT404' using message = 'Select an active audit team member';
    end if;
    update compliance_work.audit_procedures set assigned_to = assignee, revision = revision + 1 where id = procedure_row.id;
  elsif operation = 'audit_submit' then
    if target.status <> 'fieldwork' or nullif(btrim(input ->> 'conclusion'),'') is null
      or not exists (select from compliance_work.audit_procedures p where p.audit_id = identifier)
      or exists (select from compliance_work.audit_procedures p where p.audit_id = identifier
        and (p.completed_by is null or (p.finding is not null and p.resolution is null))) then
      raise sqlstate 'PT409' using message = 'Finish procedures, resolve findings, and record the audit conclusion';
    end if;
    update compliance_work.audit_engagements set status = 'review', conclusion = btrim(input ->> 'conclusion'),revision = revision + 1
    where id = identifier;
  else
    raise sqlstate 'PT400' using message = 'Unknown audit action';
  end if;
  return identifier;
end;
$$;

create function compliance_work.change_engagement_action(workspace_id uuid, operation text, input jsonb)
returns uuid language plpgsql set search_path = '' as $$
declare
  actor uuid := auth.uid();
  identifier uuid := (input ->> 'id')::uuid;
  target compliance_work.engagement_actions;
  scope public.client_engagement_scopes;
  assignee uuid;
  message_id uuid := nullif(input ->> 'message_id','')::uuid;
begin
  if operation = 'action_create' then
    select s.* into scope from public.client_engagement_scopes s
    where s.id = (input ->> 'scope_id')::uuid and compliance_work.delivery_scope_visible(s,workspace_id,actor)
      and exists (select from public.client_engagements e where e.id = s.engagement_id and e.status = 'approved'
        and e.starts_at <= now() and (e.ends_at is null or e.ends_at > now()));
    if not found then raise sqlstate 'PT404' using message = 'Conversation unavailable'; end if;
    perform compliance_work.require_workspace_conversation(workspace_id,
      case when scope.firm_organisation_id = workspace_id then scope.engagement_id end,scope.id);
    if message_id is not null and not exists (select from compliance_work.workspace_messages m where m.id = message_id and m.scope_id = scope.id) then
      raise sqlstate 'PT404' using message = 'Message unavailable';
    end if;
    assignee := compliance_work.delivery_assignee(scope,input ->> 'assignee',false);
    if assignee is null then raise sqlstate 'PT404' using message = 'Assignee unavailable'; end if;
    insert into compliance_work.engagement_actions(id,scope_id,title,source_message_id,assigned_to,created_by,due_on)
    values(identifier,scope.id,btrim(input ->> 'title'),message_id,assignee,actor,(input ->> 'due_on')::date)
    on conflict (id) do nothing;
    if not found and not exists (select from compliance_work.engagement_actions a where a.id = identifier and a.scope_id = scope.id and a.created_by = actor) then
      raise sqlstate 'PT409' using message = 'Action identifier already in use';
    end if;
    return identifier;
  end if;
  select a.* into target from compliance_work.engagement_actions a join public.client_engagement_scopes s on s.id = a.scope_id
  where a.id = identifier and compliance_work.delivery_scope_visible(s,workspace_id,actor) for update of a;
  if not found then raise sqlstate 'PT404' using message = 'Action unavailable'; end if;
  select * into strict scope from public.client_engagement_scopes where id = target.scope_id;
  if operation = 'action_reassign' and target.completed_at is null
    and (target.created_by = actor or (workspace_id = scope.firm_organisation_id and compliance_work.has_file_permission(scope.id,actor,'approve'))) then
    assignee := compliance_work.delivery_assignee(scope,input ->> 'assignee',false);
    if assignee is null then raise sqlstate 'PT404' using message = 'Assignee unavailable'; end if;
    update compliance_work.engagement_actions set assigned_to = assignee where id = identifier;
  elsif operation = 'action_complete' and target.assigned_to = actor then
    if nullif(btrim(input ->> 'resolution'),'') is null then raise sqlstate 'PT400' using message = 'Record the action outcome'; end if;
    update compliance_work.engagement_actions set completed_at = now(),resolution = btrim(input ->> 'resolution')
    where id = identifier and completed_at is null;
  else
    raise sqlstate 'PT403' using message = 'This account cannot change the action';
  end if;
  return identifier;
end;
$$;

create function compliance_work.change_engagement_tax(workspace_id uuid, operation text, input jsonb)
returns uuid language plpgsql set search_path = '' as $$
declare
  actor uuid := auth.uid();
  identifier uuid := (input ->> 'id')::uuid;
  engagement uuid := nullif(input ->> 'engagement_id','')::uuid;
  entity uuid := nullif(input ->> 'entity_id','')::uuid;
  kind text := input ->> 'tax_type';
  permission record;
  target compliance_work.tax_filings;
  schedule compliance_work.tax_schedules;
  selected_start date;
  selected_end date;
  deadline date;
  actual_date date;
  amount numeric;
  evidence uuid;
  reference text;
  note text := nullif(btrim(input ->> 'note'),'');
  nil_return boolean;
  previous_id uuid := nullif(input ->> 'amendment_of','')::uuid;
  assignee uuid;
  scope public.client_engagement_scopes;
begin
  if operation not in ('tax_create','tax_schedule','tax_disable_schedule','tax_generate') then
    select * into target from compliance_work.tax_filings t where t.id = identifier for update;
    if not found then raise sqlstate 'PT404' using message = 'Tax filing unavailable'; end if;
    entity := target.entity_id;
  end if;
  select * into permission from compliance_work.delivery_tax_scope(workspace_id,engagement,entity,actor);
  if not found then raise sqlstate 'PT404' using message = 'Tax entity unavailable'; end if;
  if permission.scope_id is not null and not (
    permission.can_review or compliance_work.has_file_permission(permission.scope_id,actor,'review')
  ) then raise sqlstate 'PT403' using message = 'Tax work is unavailable for this assignment'; end if;

  if operation = 'tax_disable_schedule' then
    if not permission.can_review then raise sqlstate 'PT403' using message = 'Schedule approval permission is required'; end if;
    update compliance_work.tax_schedules set active = false where id = identifier and entity_id = entity and active;
    return identifier;
  end if;
  if operation = 'tax_schedule' then
    if not permission.can_review then raise sqlstate 'PT403' using message = 'Schedule approval permission is required'; end if;
    perform 1 from public.legal_entities e where e.id = entity for update;
    if exists (select from compliance_work.tax_schedules s where s.id = identifier and s.entity_id = entity) then return identifier; end if;
    selected_start := (input ->> 'period_start')::date;
    if extract(day from selected_start) <> 1 then raise sqlstate 'PT400' using message = 'Use the first day of the reporting month'; end if;
    update compliance_work.tax_schedules set active = false where entity_id = entity and tax_type = kind and active;
    insert into compliance_work.tax_schedules(id,organisation_id,entity_id,tax_type,cadence_months,first_period,
      due_month_after_start,due_day,rule_source,approved_by)
    values(identifier,permission.organisation_id,entity,kind,(input ->> 'cadence_months')::int,selected_start,
      (input ->> 'due_month_after_start')::int,(input ->> 'due_day')::int,btrim(input ->> 'rule_source'),actor);
    return identifier;
  end if;

  if operation in ('tax_create','tax_generate') then
    perform 1 from public.legal_entities e where e.id = entity for update;
    selected_start := (input ->> 'period_start')::date;
    if operation = 'tax_generate' then
      select * into schedule from compliance_work.tax_schedules s
        where s.id = (input ->> 'schedule_id')::uuid and s.entity_id = entity and s.active;
      if not found then raise sqlstate 'PT404' using message = 'Approved schedule unavailable'; end if;
      if selected_start < schedule.first_period or extract(day from selected_start) <> 1
        or (schedule.cadence_months = 12 and extract(month from selected_start) <> extract(month from schedule.first_period)) then
        raise sqlstate 'PT400' using message = 'Select a reporting period covered by the schedule';
      end if;
      kind := schedule.tax_type;
      selected_end := (selected_start + make_interval(months => schedule.cadence_months) - interval '1 day')::date;
      deadline := (selected_start + make_interval(months => schedule.due_month_after_start))::date;
      deadline := least(deadline + schedule.due_day - 1, (deadline + interval '1 month' - interval '1 day')::date);
    elsif previous_id is not null then
      select * into target from compliance_work.tax_filings t where t.id = previous_id and t.entity_id = entity
        and t.status in ('filed','rejected');
      if not found then raise sqlstate 'PT404' using message = 'Original filing unavailable'; end if;
      kind := target.tax_type;
      selected_start := target.period_start;
      selected_end := target.period_end;
      deadline := (input ->> 'due_on')::date;
    else
      selected_end := (input ->> 'period_end')::date;
      deadline := (input ->> 'due_on')::date;
    end if;
    if kind = 'PAYE' and previous_id is null then
      if extract(day from selected_start) <> 1 or selected_end <> (selected_start + interval '1 month' - interval '1 day')::date then
        raise sqlstate 'PT400' using message = 'Use one reporting month for PAYE';
      end if;
      if exists (
        select from compliance_work.obligation_instances i join compliance_work.paye_periods p on p.period_id = i.id
        where i.legal_entity_id = entity and i.period_start = selected_start
      ) then raise sqlstate 'PT409' using message = 'This PAYE period already exists'; end if;
    end if;
    insert into compliance_work.tax_filings(id,organisation_id,entity_id,tax_type,period_start,period_end,due_on,amendment_of,owner_id)
    values(identifier,permission.organisation_id,entity,kind,selected_start,selected_end,deadline,previous_id,actor)
    on conflict do nothing;
    if found then return identifier; end if;
    select t.id into identifier from compliance_work.tax_filings t
    where t.entity_id = entity and t.tax_type = kind and t.period_start = selected_start and t.period_end = selected_end
      and t.amendment_of is not distinct from previous_id;
    if not found then raise sqlstate 'PT409' using message = 'Tax filing identifier already in use'; end if;
    return identifier;
  end if;

  if target.revision is distinct from (input ->> 'revision')::integer then
    raise sqlstate 'PT409' using message = 'The filing changed';
  end if;
  if operation = 'tax_reassign' then
    if not (target.owner_id = actor or permission.can_review) then
      raise sqlstate 'PT403' using message = 'Only the filing owner or approver can reassign it';
    end if;
    if target.status not in ('preparing','approved') then
      raise sqlstate 'PT409' using message = 'The filing must be in preparation or approved for filing';
    end if;
    if permission.scope_id is not null then
      select * into strict scope from public.client_engagement_scopes where id = permission.scope_id;
      assignee := compliance_work.delivery_assignee(scope,input ->> 'assignee',false);
      if assignee is not null and not (
        compliance_work.has_file_permission(scope.id,assignee,'review')
        or compliance_work.can_upload_client_document(assignee,target.organisation_id,entity)
      ) then assignee := null; end if;
    else
      select u.id into assignee from auth.users u where lower(u.email) = lower(btrim(input ->> 'assignee'))
        and compliance_work.can_upload_client_document(u.id,target.organisation_id,entity);
    end if;
    if assignee is null or assignee = target.approval_by then
      raise sqlstate 'PT404' using message = 'Choose an authorized filing team member other than the approver';
    end if;
    update compliance_work.tax_filings set owner_id = assignee,revision = revision + 1 where id = identifier;
    return identifier;
  end if;
  if operation in ('tax_approve','tax_return') then
    if not permission.can_review or target.owner_id = actor then
      raise sqlstate 'PT403' using message = 'A separate tax reviewer is required';
    end if;
    if target.status <> 'review' or (operation = 'tax_return' and note is null) then
      raise sqlstate 'PT409' using message = 'A filing under review and a reason are required';
    end if;
    if operation = 'tax_approve' and not compliance_work.delivery_evidence(
      target.return_version_id,target.organisation_id,entity,target.period_start,target.period_end
    ) then raise sqlstate 'PT409' using message = 'The prepared return is unavailable'; end if;
    update compliance_work.tax_filings set status = case operation when 'tax_approve' then 'approved' else 'preparing' end,
      approval_by = case operation when 'tax_approve' then actor end,review_note = note,revision = revision + 1
    where id = identifier;
    return identifier;
  end if;
  if target.owner_id <> actor then raise sqlstate 'PT403' using message = 'Only the filing owner can take this action'; end if;
  evidence := nullif(input ->> 'version_id','')::uuid;
  if operation = 'tax_submit' and target.status = 'preparing' then
    amount := (input ->> 'amount_due')::numeric;
    nil_return := coalesce(input ->> 'is_nil' = 'true',false);
    if amount is null or amount < 0 or (nil_return and amount <> 0) or note is null or
      not compliance_work.delivery_evidence(evidence,target.organisation_id,entity,target.period_start,target.period_end) then
      raise sqlstate 'PT400' using message = 'Record reconciliation, amount due, and the prepared return';
    end if;
    update compliance_work.tax_filings set return_version_id = evidence,amount_due = amount,is_nil = nil_return,
      reconciliation = note,status = 'review',revision = revision + 1 where id = identifier;
  elsif operation = 'tax_reject' and target.status = 'approved' then
    if note is null then raise sqlstate 'PT400' using message = 'Record the rejection reason'; end if;
    update compliance_work.tax_filings set status = 'rejected',review_note = note,revision = revision + 1 where id = identifier;
  elsif (operation = 'tax_file' and target.status = 'approved')
    or (operation = 'tax_pay' and target.status = 'filed' and target.amount_due > 0 and target.paid_on is null) then
    actual_date := (input ->> 'actual_date')::date;
    reference := nullif(btrim(input ->> 'reference'),'');
    if actual_date is null or actual_date < target.period_start or actual_date > (now() at time zone 'Africa/Nairobi')::date
      or reference is null or char_length(reference) > 255
      or not compliance_work.delivery_evidence(evidence,target.organisation_id,entity,target.period_start,target.period_end) then
      raise sqlstate 'PT400' using message = 'Record an actual date, reference, and the matching evidence';
    end if;
    if operation = 'tax_file' then
      if evidence = target.return_version_id then raise sqlstate 'PT400' using message = 'Attach the filing acknowledgement'; end if;
      update compliance_work.tax_filings set status = 'filed',filing_reference = reference,filed_on = actual_date,
        acknowledgement_version_id = evidence,revision = revision + 1 where id = identifier;
    else
      if evidence in (target.return_version_id,target.acknowledgement_version_id) then
        raise sqlstate 'PT400' using message = 'Attach the payment receipt';
      end if;
      update compliance_work.tax_filings set payment_reference = reference,paid_on = actual_date,
        payment_version_id = evidence,revision = revision + 1 where id = identifier;
    end if;
  else
    raise sqlstate 'PT409' using message = 'The filing is not ready for this action';
  end if;
  return identifier;
end;
$$;

create function compliance_work.prevent_duplicate_legacy_paye()
returns trigger language plpgsql set search_path = '' as $$
declare
  instance compliance_work.obligation_instances;
begin
  select * into strict instance from compliance_work.obligation_instances i where i.id = new.period_id;
  perform 1 from public.legal_entities e where e.id = instance.legal_entity_id for update;
  if exists (select from compliance_work.tax_filings t where t.entity_id = instance.legal_entity_id and t.tax_type = 'PAYE'
    and t.period_start = instance.period_start and t.amendment_of is null) then
    raise sqlstate 'PT409' using message = 'This PAYE period already exists in the shared register';
  end if;
  return new;
end;
$$;
create trigger prevent_duplicate_legacy_paye before insert on compliance_work.paye_periods
for each row execute function compliance_work.prevent_duplicate_legacy_paye();

create function public.change_engagement_delivery(workspace_id uuid, operation text, input jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  target uuid;
begin
  if operation like 'audit\_%' escape '\' or operation like 'procedure\_%' escape '\' then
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

revoke all on function compliance_work.delivery_scope_visible(public.client_engagement_scopes,uuid,uuid),
  compliance_work.delivery_tax_scope(uuid,uuid,uuid,uuid), compliance_work.delivery_actor_name(uuid),
  compliance_work.delivery_assignee(public.client_engagement_scopes,text,boolean),
  compliance_work.delivery_evidence(uuid,uuid,uuid,date,date), compliance_work.audit_delivery_change(),
  compliance_work.change_engagement_audit(uuid,text,jsonb), compliance_work.change_engagement_tax(uuid,text,jsonb),
  compliance_work.change_engagement_action(uuid,text,jsonb), compliance_work.prevent_duplicate_legacy_paye(),
  public.read_engagement_delivery(uuid,uuid), public.change_engagement_delivery(uuid,text,jsonb)
from public, anon, authenticated, service_role;
grant execute on function public.read_engagement_delivery(uuid,uuid), public.change_engagement_delivery(uuid,text,jsonb) to authenticated;
