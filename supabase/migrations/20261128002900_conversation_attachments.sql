alter table compliance_work.workspace_messages
  add column attached_document_id uuid references compliance_work.documents(id);

create or replace function public.read_workspace_conversations(workspace_id uuid, engagement_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', scope.id, 'client_name', client.name, 'firm_name', firm.name, 'entity_name', entity.name, 'entity_id', entity.id,
    'service_scope', engagement.service_scope
  ) order by client.name, firm.name, entity.name, scope.id), '[]'::jsonb)
  from compliance_work.document_request_scopes(auth.uid(), workspace_id, engagement_id) as scope
  join public.client_engagements as engagement on engagement.id = scope.engagement_id
  join public.organisations as client on client.id = scope.client_organisation_id
  join public.organisations as firm on firm.id = scope.firm_organisation_id
  join public.legal_entities as entity on entity.id = scope.legal_entity_id
  where scope.allows_document_review and engagement.status = 'approved'
    and engagement.starts_at <= statement_timestamp()
    and (engagement.ends_at is null or engagement.ends_at > statement_timestamp());
$$;

create or replace function public.read_workspace_conversation_messages(
  workspace_id uuid, engagement_id uuid, conversation_id uuid, page_offset integer default 0
)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform compliance_work.require_workspace_conversation(workspace_id, engagement_id, conversation_id);
  if page_offset is null or page_offset < 0 then raise sqlstate 'PT400' using message = 'Invalid page'; end if;
  return (
    select jsonb_build_object(
      'items', coalesce(jsonb_agg(to_jsonb(entry) - 'page_rank' order by entry.created_at, entry.id) filter (where entry.page_rank <= 50), '[]'::jsonb),
      'has_more', count(*) > 50
    ) from (
      select item.id, item.message, item.sender_side as author_side, item.sent_at as created_at,
        item.sender_id = auth.uid() as mine,
        case when version.id is not null then jsonb_build_object(
          'document_id', document.id, 'filename', version.original_filename
        ) end as attachment,
        row_number() over (order by item.sent_at desc, item.id desc) - page_offset as page_rank
      from compliance_work.workspace_messages as item
      left join compliance_work.documents as document on document.id = item.attached_document_id
      left join compliance_work.document_versions as version
        on version.id = compliance_work.latest_uploaded_document_version(document.id)
      where item.scope_id = conversation_id
      order by item.sent_at desc, item.id desc limit 51 offset page_offset
    ) as entry
  );
end;
$$;

create function public.send_workspace_message_with_attachment(
  workspace_id uuid, engagement_id uuid, conversation_id uuid, message_id uuid, message text, attached_document uuid
)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
begin
  perform compliance_work.require_workspace_conversation(workspace_id, engagement_id, conversation_id);
  message := nullif(btrim(message, E' \t\r\n'), '');
  if message_id is null or message is null or char_length(message) > 2000 then
    raise sqlstate 'PT400' using message = 'Enter a message';
  end if;
  if attached_document is not null and not exists (
    select from public.client_engagement_scopes as scope
    join compliance_work.documents as document
      on document.id = attached_document and document.organisation_id = scope.client_organisation_id
      and document.legal_entity_id = scope.legal_entity_id
    where scope.id = conversation_id
      and compliance_work.portal_document_visible(actor, workspace_id, send_workspace_message_with_attachment.engagement_id, document.id)
  ) then raise sqlstate 'PT404' using message = 'This document cannot be shared in this conversation'; end if;
  insert into compliance_work.workspace_messages (id, scope_id, sender_id, sender_side, message, attached_document_id)
  values (message_id, conversation_id, actor, case when engagement_id is null then 'client' else 'firm' end, message, attached_document)
  on conflict (id) do nothing;
  if not found and not exists (select from compliance_work.workspace_messages as existing
    where existing.id = message_id and existing.scope_id = conversation_id and existing.sender_id = actor
      and existing.message = send_workspace_message_with_attachment.message
      and existing.attached_document_id is not distinct from attached_document) then
    raise sqlstate 'PT409' using message = 'Message identifier already used';
  end if;
  return true;
end;
$$;

create or replace function public.send_workspace_message(
  workspace_id uuid, engagement_id uuid, conversation_id uuid, message_id uuid, message text
)
returns boolean language sql volatile security definer set search_path = '' as $$
  select public.send_workspace_message_with_attachment(workspace_id, engagement_id, conversation_id, message_id, message, null);
$$;

revoke all on function public.send_workspace_message_with_attachment(uuid,uuid,uuid,uuid,text,uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.send_workspace_message_with_attachment(uuid,uuid,uuid,uuid,text,uuid)
  to authenticated;
