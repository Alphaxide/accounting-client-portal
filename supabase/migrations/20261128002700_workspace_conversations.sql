create table compliance_work.workspace_messages (
  id uuid primary key,
  scope_id uuid not null references public.client_engagement_scopes(id),
  sender_id uuid not null references auth.users(id),
  sender_side text not null check (sender_side in ('client','firm')),
  message text not null check (char_length(btrim(message)) between 1 and 2000),
  sent_at timestamptz not null default statement_timestamp()
);
create index workspace_messages_by_scope on compliance_work.workspace_messages (scope_id, sent_at desc, id desc);
alter table compliance_work.workspace_messages enable row level security;
revoke all on compliance_work.workspace_messages from public, anon, authenticated, service_role;

create function public.read_workspace_conversations(workspace_id uuid, engagement_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', scope.id, 'client_name', client.name, 'firm_name', firm.name, 'entity_name', entity.name,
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

create function compliance_work.require_workspace_conversation(workspace_id uuid, engagement_id uuid, conversation_id uuid)
returns void language plpgsql stable set search_path = '' as $$
begin
  if not exists (
    select from compliance_work.document_request_scopes(auth.uid(), workspace_id, engagement_id) as scope
    join public.client_engagements as engagement on engagement.id = scope.engagement_id
    where scope.id = conversation_id and scope.allows_document_review and engagement.status = 'approved'
      and engagement.starts_at <= statement_timestamp()
      and (engagement.ends_at is null or engagement.ends_at > statement_timestamp())
  ) then raise sqlstate 'PT404' using message = 'Conversation is unavailable'; end if;
end;
$$;

create function public.read_workspace_conversation_messages(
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
        item.sender_id = auth.uid() as mine, row_number() over (order by item.sent_at desc, item.id desc) - page_offset as page_rank
      from compliance_work.workspace_messages as item where item.scope_id = conversation_id
      order by item.sent_at desc, item.id desc limit 51 offset page_offset
    ) as entry
  );
end;
$$;

create function public.send_workspace_message(
  workspace_id uuid, engagement_id uuid, conversation_id uuid, message_id uuid, message text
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
  insert into compliance_work.workspace_messages (id, scope_id, sender_id, sender_side, message)
  values (message_id, conversation_id, actor, case when engagement_id is null then 'client' else 'firm' end, message)
  on conflict (id) do nothing;
  if not found and not exists (select from compliance_work.workspace_messages as existing
    where existing.id = message_id and existing.scope_id = conversation_id and existing.sender_id = actor
      and existing.message = send_workspace_message.message) then
    raise sqlstate 'PT409' using message = 'Message identifier already used';
  end if;
  return true;
end;
$$;

revoke all on function compliance_work.require_workspace_conversation(uuid,uuid,uuid),
  public.read_workspace_conversations(uuid,uuid), public.read_workspace_conversation_messages(uuid,uuid,uuid,integer),
  public.send_workspace_message(uuid,uuid,uuid,uuid,text) from public, anon, authenticated, service_role;
grant execute on function public.read_workspace_conversations(uuid,uuid),
  public.read_workspace_conversation_messages(uuid,uuid,uuid,integer), public.send_workspace_message(uuid,uuid,uuid,uuid,text)
  to authenticated;
