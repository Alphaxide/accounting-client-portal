alter table compliance_work.document_requests
  add column file_format text check (file_format in ('pdf', 'word', 'excel', 'csv', 'jpeg', 'png'));

create or replace function public.create_typed_document_request(
  actor_id uuid, workspace_id uuid, engagement_id uuid, entity_id uuid, request_id uuid, instructions text, deadline date,
  title text, category text, priority text, repeat_monthly boolean, selected_type uuid, file_format text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  target public.client_engagement_scopes;
  kind compliance_work.workspace_document_types;
  requested_priority text := coalesce(priority, 'medium');
  requested_repeat boolean := coalesce(repeat_monthly, false);
begin
  select scope.* into target
  from compliance_work.document_request_scopes(actor_id, workspace_id, engagement_id) as scope
  where create_typed_document_request.engagement_id is not null and scope.legal_entity_id = entity_id
    and compliance_work.has_file_permission(scope.id, actor_id, 'request');
  if not found then
    raise sqlstate 'PT404' using message = 'Document requests are unavailable for this entity';
  end if;

  instructions := nullif(btrim(instructions, E' \t\r\n'), '');
  if request_id is null or instructions is null or char_length(instructions) > 2000 then
    raise sqlstate 'PT400' using message = 'Enter document request instructions';
  end if;

  if deadline is not null and (deadline < date '1900-01-01' or deadline > date '9999-12-31') then
    raise sqlstate 'PT400' using message = 'Choose a valid due date';
  end if;

  if file_format is not null and file_format not in ('pdf', 'word', 'excel', 'csv', 'jpeg', 'png') then
    raise sqlstate 'PT400' using message = 'Choose a supported file format';
  end if;

  if selected_type is not null then
    select * into kind from compliance_work.workspace_document_types as entry
    where entry.id = selected_type and (entry.firm_id is null or entry.firm_id = target.firm_organisation_id);
    if not found then raise sqlstate 'PT404' using message = 'Document type is unavailable for this firm'; end if;
    category := kind.name;
  end if;

  title := btrim(title, E' \t\r\n');
  category := btrim(category, E' \t\r\n');
  if title is not null and char_length(title) not between 1 and 140 then
    raise sqlstate 'PT400' using message = 'Enter a document request title of up to 140 characters';
  end if;
  if category is not null and char_length(category) not between 1 and 80 then
    raise sqlstate 'PT400' using message = 'Enter a document request category of up to 80 characters';
  end if;
  if requested_priority not in ('low', 'medium', 'high') then
    raise sqlstate 'PT400' using message = 'Choose a valid priority';
  end if;
  if requested_repeat and deadline is null then
    raise sqlstate 'PT400' using message = 'Choose a due date for a monthly request';
  end if;

  insert into compliance_work.document_requests
    (id, scope_id, requested_by, instructions, due_on, title, category, priority, repeat_monthly, document_type_id, file_format)
  values (request_id, target.id, actor_id, instructions, deadline, title, category, requested_priority, requested_repeat, selected_type, file_format)
  on conflict (id) do nothing;
  if found then
    insert into cms_audit.audit_logs (actor_user_id, actor_database_role, organisation_id, table_name, operation, after_state)
      values (actor_id, 'service_role', target.client_organisation_id, 'compliance_work.document_requests', 'INSERT',
        jsonb_build_object('id', request_id, 'scope_id', target.id, 'due_on', deadline,
          'priority', requested_priority, 'repeat_monthly', requested_repeat, 'file_format', file_format));
  elsif not exists (
    select 1 from compliance_work.document_requests as request
    where request.id = request_id and request.scope_id = target.id and request.requested_by = actor_id
      and request.instructions = create_typed_document_request.instructions
      and request.due_on is not distinct from deadline
      and request.title is not distinct from create_typed_document_request.title
      and request.category is not distinct from create_typed_document_request.category
      and request.priority = requested_priority
      and request.repeat_monthly = requested_repeat
      and request.document_type_id is not distinct from selected_type
      and request.file_format is not distinct from create_typed_document_request.file_format
  ) then
    raise sqlstate 'PT409' using message = 'Request identifier already used';
  end if;
  return true;
end;
$$;

revoke all on function public.create_typed_document_request(uuid,uuid,uuid,uuid,uuid,text,date,text,text,text,boolean,uuid,text) from public, anon, authenticated;
grant execute on function public.create_typed_document_request(uuid,uuid,uuid,uuid,uuid,text,date,text,text,text,boolean,uuid,text) to service_role;

create or replace function public.create_typed_document_request(
  actor_id uuid, workspace_id uuid, engagement_id uuid, entity_id uuid, request_id uuid, instructions text, deadline date,
  title text, category text, priority text, repeat_monthly boolean, selected_type uuid
)
returns boolean language sql security definer set search_path = '' as $$
  select public.create_typed_document_request(actor_id, workspace_id, engagement_id, entity_id, request_id, instructions,
    deadline, title, category, priority, repeat_monthly, selected_type, null);
$$;

create or replace function public.generate_monthly_document_requests(as_of date default null)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  first_month date := date_trunc('month', coalesce(as_of,
    (statement_timestamp() at time zone 'Africa/Nairobi')::date))::date;
  created integer;
begin
  with instances as (
    select template.id as series_request_id, month.occurrence_month,
      template.scope_id, template.requested_by, template.instructions, template.title, template.category, template.priority, template.document_type_id, template.file_format,
      scope.client_organisation_id, least(
        month.occurrence_month + (extract(day from template.due_on)::integer - 1),
        (month.occurrence_month + interval '1 month')::date - 1
      ) as due_on
    from compliance_work.document_requests as template
    join public.client_engagement_scopes as scope on scope.id = template.scope_id
    cross join (values (first_month), ((first_month + interval '1 month')::date)) as month(occurrence_month)
    where template.repeat_monthly and template.series_request_id is null and scope.allows_document_review
      and month.occurrence_month > date_trunc('month', template.due_on)::date
      and compliance_work.has_file_permission(scope.id, template.requested_by, 'request')
    for share of template
  ), inserted as (
    insert into compliance_work.document_requests
      (id, scope_id, requested_by, instructions, due_on, title, category, priority, series_request_id, occurrence_month, document_type_id, file_format)
    select gen_random_uuid(), scope_id, requested_by, instructions, due_on, title, category, priority, series_request_id, occurrence_month, document_type_id, file_format
    from instances on conflict (series_request_id, occurrence_month) do nothing
    returning id, scope_id, requested_by, due_on, series_request_id
  )
  insert into cms_audit.audit_logs (actor_user_id, actor_database_role, organisation_id, table_name, operation, after_state)
  select request.requested_by, 'service_role', scope.client_organisation_id, 'compliance_work.document_requests', 'INSERT',
    jsonb_build_object('id', request.id, 'due_on', request.due_on, 'series_request_id', request.series_request_id)
  from inserted as request join public.client_engagement_scopes as scope on scope.id = request.scope_id;
  get diagnostics created = row_count;
  return created;
end;
$$;

create or replace function public.list_document_requests(actor_id uuid, workspace_id uuid, engagement_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with scopes as (
    select scope.id, entity.id as entity_id, entity.name as entity_name, firm.name as firm_name,
      client.id as client_id, client.name as client_name,
      list_document_requests.engagement_id is not null and compliance_work.has_file_permission(scope.id, actor_id, 'request') as can_request
    from compliance_work.document_request_scopes(actor_id, workspace_id, engagement_id) as scope
    join public.legal_entities as entity on entity.id = scope.legal_entity_id
    join public.organisations as firm on firm.id = scope.firm_organisation_id
    join public.organisations as client on client.id = scope.client_organisation_id
  )
  select jsonb_build_object(
    'entities', coalesce((
      select jsonb_agg(jsonb_build_object('id', entity_id, 'name', entity_name) order by entity_name, entity_id)
      from scopes where can_request
    ), '[]'::jsonb),
    'requests', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', request.id, 'entity_id', scope.entity_id, 'entity_name', scope.entity_name,
        'can_manage', scope.can_request, 'client_id', scope.client_id, 'client_name', scope.client_name, 'firm_name', scope.firm_name,
        'title', coalesce(request.title, left(regexp_replace(request.instructions, '[[:space:]]+', ' ', 'g'), 140)),
        'category', request.category, 'document_type_id', request.document_type_id, 'file_format', request.file_format,
        'series_request_id', request.series_request_id,
        'type_metadata', kind.metadata, 'workspace_period_start', objective.period_start,
        'workspace_period_end', objective.period_end, 'priority', request.priority, 'repeat_monthly', request.repeat_monthly,
        'files', coalesce((
          select jsonb_agg(jsonb_build_object('id', document.id, 'filename', version.original_filename) order by document.id)
          from compliance_work.document_request_files as link
          join compliance_work.documents as document on document.id = link.document_id
          join compliance_work.document_versions as version
            on version.id = compliance_work.latest_uploaded_document_version(document.id)
          where link.request_id = request.id
        ), '[]'::jsonb),
        'instructions', request.instructions, 'created_at', request.created_at,
        'completed_at', request.completed_at, 'due_on', request.due_on, 'comments', coalesce((
          select jsonb_agg(jsonb_build_object('id', comment.id, 'author_side', comment.author_side,
            'message', comment.message, 'created_at', comment.created_at) order by comment.created_at, comment.id)
          from compliance_work.document_request_comments as comment where comment.request_id = request.id
        ), '[]'::jsonb)
      ) order by request.completed_at is not null, request.created_at desc, request.id)
      from compliance_work.document_requests as request join scopes as scope on scope.id = request.scope_id
      left join compliance_work.workspace_document_types as kind on kind.id = request.document_type_id
      left join compliance_work.objective_workspace_items as item on item.request_id = request.id
      left join compliance_work.objective_workspaces as objective on objective.id = item.objective_id
    ), '[]'::jsonb)
  );
$$;

create function compliance_work.check_request_upload_format(target_document uuid, mime_type text)
returns void language plpgsql set search_path = '' as $$
declare
  requested_format text;
begin
  select request.file_format into requested_format
  from compliance_work.document_request_files as link
  join compliance_work.document_requests as request on request.id = link.request_id
  where link.document_id = target_document;

  if requested_format is not null and not coalesce(mime_type = any(
    case requested_format
      when 'pdf' then array['application/pdf']
      when 'word' then array['application/msword', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document']
      when 'excel' then array['application/vnd.ms-excel', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet']
      when 'csv' then array['text/csv']
      when 'jpeg' then array['image/jpeg']
      when 'png' then array['image/png']
    end
  ), false) then
    raise sqlstate 'PT415' using message = 'The file format does not match the document request';
  end if;
end;
$$;

revoke all on function compliance_work.check_request_upload_format(uuid, text) from public, anon, authenticated;

create or replace function public.prepare_typed_document_upload(
  actor_id uuid, workspace_id uuid, entity_id uuid, request_id uuid,
  reporting_start date, reporting_end date, filename text, mime_type text, file_size bigint,
  category text, description text, linked_request_id uuid, selected_type uuid, expiry date
)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  grant_data jsonb;
  target_document uuid;
  document_row compliance_work.documents;
  existing_request uuid;
  request_type uuid;
  kind compliance_work.workspace_document_types;
begin
  category := nullif(btrim(category, E' \t\r\n'), '');
  description := nullif(btrim(description, E' \t\r\n'), '');
  if char_length(category) > 80 or char_length(description) > 2000 then
    raise sqlstate 'PT400' using message = 'Document details exceed the allowed length';
  end if;

  grant_data := public.prepare_client_document_upload(
    actor_id, workspace_id, entity_id, request_id, reporting_start, reporting_end, filename, mime_type, file_size
  );
  target_document := (grant_data ->> 'document_id')::uuid;
  select * into document_row from compliance_work.documents where id = target_document for update;
  select link.request_id into existing_request
  from compliance_work.document_request_files as link where link.document_id = target_document;

  if compliance_work.latest_uploaded_document_version(target_document) is not null then
    if existing_request is distinct from linked_request_id then
      raise sqlstate 'PT409' using message = 'This upload already belongs to a different request';
    end if;
    return grant_data;
  end if;

  if existing_request is not null and existing_request is distinct from linked_request_id then
    raise sqlstate 'PT409' using message = 'This upload already belongs to a different request';
  end if;
  if linked_request_id is not null and existing_request is null then
    perform 1 from compliance_work.document_requests as request
    join public.client_engagement_scopes as scope on scope.id = request.scope_id
    where request.id = linked_request_id and request.completed_at is null
      and scope.client_organisation_id = workspace_id and scope.legal_entity_id = entity_id
    for share of request;
    if not found then raise sqlstate 'PT404' using message = 'The open request is unavailable for this entity'; end if;
    insert into compliance_work.document_request_files (document_id, request_id)
    values (target_document, linked_request_id);
  end if;
  perform compliance_work.check_request_upload_format(target_document, mime_type);
  select request.document_type_id into request_type
  from compliance_work.document_requests as request where request.id = linked_request_id;
  if request_type is not null then
    if selected_type is not null and selected_type <> request_type then
      raise sqlstate 'PT409' using message = 'The request specifies a different document type';
    end if;
    selected_type := request_type;
  end if;
  if selected_type is not null then
    if request_type is null and not compliance_work.can_use_client_document_type(selected_type, workspace_id, entity_id) then
      raise sqlstate 'PT404' using message = 'Document type is unavailable for this entity';
    end if;
    select * into strict kind from compliance_work.workspace_document_types where id = selected_type;
    category := kind.name;
  end if;
  expiry := compliance_work.validated_document_expiry(kind.metadata, expiry);
  if (document_row.category, document_row.description, document_row.document_type_id, document_row.expires_on)
    is distinct from (category, description, selected_type, expiry) then
    update compliance_work.documents set category = prepare_typed_document_upload.category,
      description = prepare_typed_document_upload.description,
      document_type_id = selected_type, expires_on = expiry where id = target_document;
  end if;
  return grant_data;
end;
$$;

create or replace function public.prepare_client_document_replacement(
  actor_id uuid, workspace_id uuid, previous_version_id uuid, request_id uuid,
  filename text, mime_type text, file_size bigint
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  grant_data jsonb;
begin
  if previous_version_id is null then
    raise sqlstate 'PT400' using message = 'Choose a document version to replace';
  end if;
  grant_data := compliance_work.prepare_document_upload(
    actor_id, workspace_id, null, request_id, null, null, filename, mime_type, file_size, previous_version_id
  );
  perform compliance_work.check_request_upload_format((grant_data ->> 'document_id')::uuid, mime_type);
  return grant_data;
end;
$$;

create or replace function public.change_objective_workspaces(workspace_id uuid, operation text, input jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  objective compliance_work.objective_workspaces;
  scope public.client_engagement_scopes;
  item compliance_work.objective_workspace_items;
  doc_type compliance_work.workspace_document_types;
  doc compliance_work.documents;
  version compliance_work.document_versions;
  new_request_id uuid;
  target_id uuid := (input ->> 'id')::uuid;
  expiry date;
  item_purpose text;
begin
  if operation = 'create_type' then
    if not exists (select 1 from public.memberships where organisation_id = workspace_id and user_id = actor
      and revoked_at is null and role in ('firm_admin_it', 'firm_partner_owner')) then
      raise sqlstate 'PT403' using message = 'Document type administration is unavailable';
    end if;
    if exists (select 1 from compliance_work.workspace_document_types as t
      where t.firm_id is null and lower(t.name) = lower(btrim(input ->> 'name'))) then
      raise sqlstate 'PT409' using message = 'A document type with this name already exists';
    end if;
    insert into compliance_work.workspace_document_types (firm_id, name, metadata)
      values (workspace_id, btrim(input ->> 'name'), input ->> 'metadata') returning id into target_id;
    return jsonb_build_object('id', target_id);
  end if;

  if operation = 'create' then
    select s.* into scope from public.client_engagement_scopes as s
    where s.engagement_id = (input ->> 'engagement_id')::uuid and s.legal_entity_id = (input ->> 'entity_id')::uuid
      and compliance_work.can_use_objective_scope(s.id, workspace_id, actor)
      and (compliance_work.has_file_permission(s.id, actor, 'request') or compliance_work.has_file_permission(s.id, actor, 'review'));
    if not found then raise sqlstate 'PT404' using message = 'Client engagement unavailable'; end if;

    insert into compliance_work.objective_workspaces (id, scope_id, title, period_start, period_end, due_on, owner_id, template)
    values (target_id, scope.id, btrim(input ->> 'title'), nullif(input ->> 'period_start', '')::date, nullif(input ->> 'period_end', '')::date,
      nullif(input ->> 'due_on', '')::date, actor, input ->> 'template')
    on conflict (id) do nothing;
    if not found then
      if exists (select 1 from compliance_work.objective_workspaces as existing
        where existing.id = target_id and existing.scope_id = scope.id and existing.owner_id = actor
          and existing.title = btrim(input ->> 'title') and existing.template = input ->> 'template'
          and existing.period_start is not distinct from nullif(input ->> 'period_start', '')::date and existing.period_end is not distinct from nullif(input ->> 'period_end', '')::date
          and existing.due_on is not distinct from nullif(input ->> 'due_on', '')::date) then
        return jsonb_build_object('id', target_id);
      end if;
      raise sqlstate 'PT409' using message = 'Workspace identifier is already in use';
    end if;
    if input ->> 'template' = 'paye' then
      insert into compliance_work.objective_workspace_items (objective_id, type_id, purpose)
      select target_id, t.id, case when t.template_key = 'paye_receipt' then 'output' else 'evidence' end
      from compliance_work.workspace_document_types as t
      where t.template_key in ('paye_payroll', 'paye_return', 'paye_receipt');
    end if;
    return jsonb_build_object('id', target_id);
  end if;

  select w.* into objective from compliance_work.objective_workspaces as w where w.id = target_id
    and compliance_work.can_use_objective_scope(w.scope_id, workspace_id, actor) for update;
  if not found then raise sqlstate 'PT404' using message = 'Workspace unavailable'; end if;
  if objective.completed_at is not null then
    if operation = 'complete' then return jsonb_build_object('id', target_id); end if;
    raise sqlstate 'PT409' using message = 'Completed workspaces are read-only';
  end if;
  select s.* into strict scope from public.client_engagement_scopes as s where s.id = objective.scope_id;

  if (operation in ('request') and not compliance_work.has_file_permission(scope.id, actor, 'request'))
    or (operation in ('link', 'unlink') and not compliance_work.has_file_permission(scope.id, actor, 'review'))
    or (operation = 'complete' and not compliance_work.has_file_permission(scope.id, actor, 'approve'))
    or (operation in ('add_item', 'remove_item') and not (
      compliance_work.has_file_permission(scope.id, actor, 'request') or compliance_work.has_file_permission(scope.id, actor, 'review')
    )) then
    raise sqlstate 'PT403' using message = 'This assignment does not allow the workspace action';
  end if;

  if operation = 'add_item' then
    item_purpose := input ->> 'purpose';
    select t.* into doc_type from compliance_work.workspace_document_types as t
      where t.id = (input ->> 'type_id')::uuid and (t.firm_id is null or t.firm_id = workspace_id);
    if not found then raise sqlstate 'PT404' using message = 'Document type unavailable'; end if;
    insert into compliance_work.objective_workspace_items (objective_id, type_id, purpose)
      values (target_id, doc_type.id, item_purpose) on conflict (objective_id, type_id, purpose) do nothing;
  elsif operation = 'complete' then
    if not exists (select 1 from compliance_work.objective_workspace_items where objective_id = target_id)
      or exists (select 1 from compliance_work.objective_workspace_items as i where i.objective_id = target_id
        and not compliance_work.objective_file_approved(scope.engagement_id, i.version_id)) then
      raise sqlstate 'PT409' using message = 'Every checklist item requires an approved file version';
    end if;
    insert into compliance_work.objective_document_events (objective_id, item_id, document_id, version_id, actor_id, action)
      select target_id, i.id, v.document_id, v.id, actor, case i.purpose when 'output' then 'recorded_output' else 'used' end
      from compliance_work.objective_workspace_items as i
      join compliance_work.document_versions as v on v.id = i.version_id where i.objective_id = target_id;
    update compliance_work.objective_workspaces set completed_at = clock_timestamp(), completed_by = actor where id = target_id;
    perform public.complete_document_request(actor, workspace_id, scope.engagement_id, i.request_id)
      from compliance_work.objective_workspace_items as i where i.objective_id = target_id and i.request_id is not null;
  else
    select i.* into item from compliance_work.objective_workspace_items as i
      where i.id = (input ->> 'item_id')::uuid and i.objective_id = target_id;
    if not found then raise sqlstate 'PT404' using message = 'Checklist item unavailable'; end if;
    select t.* into strict doc_type from compliance_work.workspace_document_types as t where t.id = item.type_id;
    if operation = 'request' then
      if item.request_id is not null then return jsonb_build_object('id', item.request_id); end if;
      new_request_id := gen_random_uuid();
      perform public.create_typed_document_request(actor, workspace_id, scope.engagement_id, scope.legal_entity_id, new_request_id,
        input ->> 'instructions', coalesce(nullif(input ->> 'deadline', '')::date, objective.due_on),
        coalesce(nullif(btrim(input ->> 'title'), ''), doc_type.name), doc_type.name, input ->> 'priority', false, doc_type.id,
        nullif(input ->> 'file_format', ''));
      update compliance_work.objective_workspace_items set request_id = new_request_id where id = item.id;
      return jsonb_build_object('id', new_request_id);
    elsif operation = 'remove_item' then
      if objective.template = 'paye' and doc_type.template_key in ('paye_payroll', 'paye_return', 'paye_receipt') then
        raise sqlstate 'PT409' using message = 'This item is required by the PAYE template';
      end if;
      if item.request_id is not null or item.version_id is not null or exists (
        select 1 from compliance_work.objective_document_events as event where event.item_id = item.id
      ) then
        raise sqlstate 'PT409' using message = 'This item has recorded activity';
      end if;
      delete from compliance_work.objective_workspace_items where id = item.id;
    elsif operation in ('link', 'unlink') then
      if operation = 'link' then
        select v.* into version from compliance_work.document_versions as v
          join compliance_work.documents as d on d.id = v.document_id
          where v.id = (input ->> 'version_id')::uuid and v.uploaded_at is not null
            and d.legal_entity_id = scope.legal_entity_id and d.organisation_id = scope.client_organisation_id;
        if not found then raise sqlstate 'PT404' using message = 'File version unavailable'; end if;
        select d.* into strict doc from compliance_work.documents as d where d.id = version.document_id;
        if doc_type.metadata = 'period'
          and (doc.period_start > objective.period_end or doc.period_end < objective.period_start) then
          raise sqlstate 'PT409' using message = 'The file reporting period must overlap the workspace period';
        end if;
        expiry := case when doc_type.metadata = 'expiry' then coalesce(nullif(input ->> 'expires_on', '')::date, doc.expires_on) end;
        if doc_type.metadata = 'expiry' and (expiry is null or not isfinite(expiry) or expiry < coalesce(objective.period_end, objective.due_on)) then
          raise sqlstate 'PT400' using message = 'Enter a document expiry date covering the workspace period';
        end if;
      end if;

      if (item.version_id, item.expires_on) is not distinct from (version.id, expiry) then
        return jsonb_build_object('id', target_id);
      end if;
      if item.version_id is not null then
        insert into compliance_work.objective_document_events (objective_id, item_id, document_id, version_id, actor_id, action)
          select target_id, item.id, v.document_id, v.id, actor, 'unlinked'
          from compliance_work.document_versions as v where v.id = item.version_id;
      end if;
      if version.id is not null then
        insert into compliance_work.objective_document_events (objective_id, item_id, document_id, version_id, actor_id, action)
          values (target_id, item.id, version.document_id, version.id, actor, 'linked');
      end if;
      update compliance_work.objective_workspace_items set version_id = version.id, expires_on = expiry where id = item.id;
    else
      raise sqlstate 'PT400' using message = 'Invalid workspace action';
    end if;
  end if;
  return jsonb_build_object('id', target_id);
exception
  when unique_violation then raise sqlstate 'PT409' using message = 'This record already exists';
  when check_violation or not_null_violation or invalid_text_representation or invalid_datetime_format
    or datetime_field_overflow then raise sqlstate 'PT400' using message = 'Check the workspace details';
end;
$$;
