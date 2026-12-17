-- A chat uses the existing engagement scope and its message history. Access
-- follows team assignments even when that scope has no file-review permission.
create function compliance_work.conversation_participants(target public.client_engagement_scopes)
returns table (user_id uuid, side text)
language sql stable set search_path = '' as $$
  select distinct member.user_id, 'client'::text
  from public.memberships as member
  where member.organisation_id = target.client_organisation_id and member.revoked_at is null
    and (member.role = 'client_owner' or (member.role = 'client_accountant' and exists (
      select 1 from public.client_accountant_assignments as assignment
      where assignment.organisation_id = target.client_organisation_id
        and assignment.legal_entity_id = target.legal_entity_id and assignment.user_id = member.user_id
        and assignment.revoked_at is null and (assignment.site_id is null or assignment.site_id = target.site_id)
    )))
  union all
  select distinct assignment.user_id, 'firm'::text
  from public.client_engagement_assignments as assignment
  where assignment.scope_id = target.id and assignment.revoked_at is null
    and engagement_access.has_active_assignment_for(target.id, assignment.user_id);
$$;

create function compliance_work.conversation_scopes(actor uuid, workspace uuid, engagement uuid)
returns setof public.client_engagement_scopes
language sql stable set search_path = '' as $$
  select scope.*
  from public.client_engagement_scopes as scope
  join public.client_engagements as active on active.id = scope.engagement_id
  where ((engagement is null and scope.client_organisation_id = workspace)
    or (scope.engagement_id = engagement and scope.firm_organisation_id = workspace))
    and active.status = 'approved' and active.approved_at <= statement_timestamp()
    and active.starts_at <= statement_timestamp()
    and (active.ends_at is null or active.ends_at > statement_timestamp())
    and exists (select 1 from compliance_work.conversation_participants(scope) as participant
      where participant.user_id = actor and participant.side = case when engagement is null then 'client' else 'firm' end);
$$;

revoke all on function compliance_work.conversation_participants(public.client_engagement_scopes),
  compliance_work.conversation_scopes(uuid,uuid,uuid) from public, anon, authenticated, service_role;

create or replace function compliance_work.require_workspace_conversation(workspace_id uuid, engagement_id uuid, conversation_id uuid)
returns void language plpgsql stable set search_path = '' as $$
begin
  if not exists (
    select 1 from compliance_work.conversation_scopes(auth.uid(), workspace_id, engagement_id) as scope
    where scope.id = conversation_id
  ) then raise sqlstate 'PT404' using message = 'Conversation is unavailable'; end if;
end;
$$;

create or replace function public.read_workspace_conversations(workspace_id uuid, engagement_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', scope.id, 'client_name', client.name, 'firm_name', firm.name, 'entity_name', entity.name,
    'entity_id', entity.id, 'site_name', site.name, 'service_scope', engagement.service_scope,
    'unread', (select count(*) from compliance_work.workspace_messages as message
      where message.scope_id = scope.id and message.sender_id <> auth.uid()
        and message.sent_at > coalesce((select marker.read_through from compliance_work.conversation_reads as marker
          where marker.scope_id = scope.id and marker.reader_id = auth.uid()), '-infinity'::timestamptz)),
    'participants', (select jsonb_agg(to_jsonb(person) order by person.side, person.name, person.id)
      from (select participant.user_id as id, participant.side,
          nullif(btrim(account.raw_user_meta_data ->> 'full_name'), '') as name, participant.user_id = auth.uid() as mine
        from compliance_work.conversation_participants(scope) as participant
        join auth.users as account on account.id = participant.user_id) as person)
  ) order by client.name, firm.name, entity.name, site.name, scope.id), '[]'::jsonb)
  from compliance_work.conversation_scopes(auth.uid(), workspace_id, engagement_id) as scope
  join public.client_engagements as engagement on engagement.id = scope.engagement_id
  join public.organisations as client on client.id = scope.client_organisation_id
  join public.organisations as firm on firm.id = scope.firm_organisation_id
  join public.legal_entities as entity on entity.id = scope.legal_entity_id
  left join public.sites as site on site.id = scope.site_id;
$$;
