import Link from 'next/link'
import { notFound } from 'next/navigation'
import { fetchLedgerlyApi, roleNames } from '@/lib/workspace-session'
import { AdminForm, type Field } from './admin-form'

type Organisation = { id: string; name: string; kind: 'client' | 'firm' }
type Entity = { id: string; name: string; organisation_id: string }
type Site = { id: string; name: string; legal_entity_id: string }
type Membership = {
  organisation_id: string; user_id: string; email: string | null
  role: keyof typeof roleNames; revoked_at: string | null
}
type Engagement = {
  id: string; client_organisation_id: string; firm_organisation_id: string; service_scope: string
  status: 'draft' | 'approved' | 'suspended' | 'ended'; starts_at: string; ends_at: string | null
}
type Scope = { id: string; engagement_id: string; legal_entity_id: string; site_id: string | null; allows_document_review: boolean }

type Administration = {
  organisations: Organisation[]
  entities: Entity[]
  sites: Site[]
  memberships: Membership[]
  accountant_assignments: { id: string; organisation_id: string; user_id: string; legal_entity_id: string; site_id: string | null; revoked_at: string | null }[]
  engagements: Engagement[]
  scopes: Scope[]
  partner_assignments: { scope_id: string; user_id: string; revoked_at: string | null }[]
  audit: { id: string; occurred_at: string; actor_email: string | null; organisation_id: string | null; table_name: string; operation: string }[]
}

const roleOptions = {
  client: ['client_owner', 'client_accountant', 'client_admin_it'],
  firm: ['firm_partner_owner', 'firm_admin_it'],
} as const

const labels: Record<string, string> = {
  organisations: 'Workspace', legal_entities: 'Legal entity', sites: 'Site', memberships: 'Membership',
  client_accountant_assignments: 'Accountant assignment', client_engagements: 'Engagement',
  client_engagement_scopes: 'Engagement scope', client_engagement_assignments: 'Partner assignment',
  auth_invitation_requests: 'Invitation requested',
}
const card = 'space-y-3 rounded-xl border bg-card p-4'
const sectionTitle = 'text-lg font-semibold'

function options(items: { id: string; name: string }[]) {
  return items.map(({ id, name }) => ({ value: id, label: name }))
}

function siteFields(data: Administration, orgId: string): Field[] {
  return [
    { name: 'entity_id', label: 'Legal entity', options: options(data.entities.filter(entity => entity.organisation_id === orgId)) },
    { name: 'site_id', label: 'Site (optional)', optional: true, dependsOn: 'entity_id',
      options: data.sites.map(site => ({ value: site.id, label: site.name, matches: site.legal_entity_id })) },
  ]
}

function WorkspaceAccess({ data, organisation }: { data: Administration; organisation: Organisation }) {
  const members = data.memberships.filter(member => member.organisation_id === organisation.id)
  const entities = data.entities.filter(entity => entity.organisation_id === organisation.id)
  const fixed = { organisation_id: organisation.id }

  return (
    <details className={card}>
      <summary className="cursor-pointer font-medium">{organisation.name} · {organisation.kind === 'client' ? 'Client' : 'Firm'}</summary>
      {organisation.kind === 'client' && (
        <div className="space-y-3">
          <AdminForm operation="create_entity" button="Add legal entity" fixed={fixed}
            fields={[{ name: 'name', label: 'Legal entity name', maxLength: 160 }]} />
          {entities.map(entity => (
            <details key={entity.id} className="rounded-lg border p-3">
              <summary className="cursor-pointer text-sm font-medium">{entity.name}</summary>
              <ul className="my-2 list-inside list-disc text-sm">
                {data.sites.filter(site => site.legal_entity_id === entity.id).map(site => <li key={site.id}>{site.name}</li>)}
              </ul>
              <AdminForm operation="create_site" button="Add site" fixed={{ ...fixed, entity_id: entity.id }}
                fields={[{ name: 'name', label: 'Site name', maxLength: 160 }]} />
            </details>
          ))}
        </div>
      )}
      <h3 className="font-medium">Workspace memberships</h3>
      {members.length === 0 && <p className="text-sm text-muted-foreground">No memberships yet.</p>}
      <ul className="space-y-2">
        {members.map(member => {
          const memberInput = { ...fixed, user_id: member.user_id, role: member.role }
          const assignments = data.accountant_assignments.filter(item => item.organisation_id === organisation.id
            && item.user_id === member.user_id && !item.revoked_at)
          return (
            <li className="space-y-2 rounded-lg border p-3 text-sm" key={`${member.user_id}-${member.role}`}>
              <p className="break-words font-medium">{member.email ?? member.user_id}</p>
              <p>{roleNames[member.role]} · {member.revoked_at ? 'Revoked' : 'Active'}</p>
              {!member.revoked_at && <AdminForm operation="revoke_membership" button="Revoke role" fixed={memberInput} />}
              {!member.revoked_at && member.role === 'client_accountant' && (
                <details className="space-y-2">
                  <summary className="cursor-pointer">Accountant assignments</summary>
                  {assignments.map(assignment => (
                    <div className="rounded border p-2" key={assignment.id}>
                      <p>{entities.find(entity => entity.id === assignment.legal_entity_id)?.name}
                        {' · '}{data.sites.find(site => site.id === assignment.site_id)?.name ?? 'All sites'}</p>
                      <AdminForm operation="revoke_accountant" button="Revoke assignment" fixed={{ assignment_id: assignment.id }} />
                    </div>
                  ))}
                  {entities.length > 0 && <AdminForm operation="assign_accountant" button="Assign accountant"
                    fixed={memberInput} fields={siteFields(data, organisation.id)} />}
                </details>
              )}
            </li>
          )
        })}
      </ul>
    </details>
  )
}

function EngagementAccess({ data, engagement }: { data: Administration; engagement: Engagement }) {
  const scopes = data.scopes.filter(scope => scope.engagement_id === engagement.id)
  const partners = data.memberships.filter(member => member.organisation_id === engagement.firm_organisation_id
    && member.role === 'firm_partner_owner' && !member.revoked_at)
  const fixed = { engagement_id: engagement.id }
  const client = data.organisations.find(org => org.id === engagement.client_organisation_id)
  const firm = data.organisations.find(org => org.id === engagement.firm_organisation_id)
  const ended = engagement.status === 'ended'

  return (
    <details className={card}>
      <summary className="cursor-pointer font-medium">{client?.name} · {firm?.name} · {engagement.status}</summary>
      <p className="break-words text-sm">{engagement.service_scope}</p>
      <p className="text-sm text-muted-foreground">{engagement.starts_at.slice(0, 10)} to {engagement.ends_at?.slice(0, 10) ?? 'No end date'} (UTC)</p>
      {!ended && (
        <div className="flex flex-wrap gap-2">
          {engagement.status !== 'approved' && scopes.length > 0 &&
            <AdminForm operation="change_engagement" button={engagement.status === 'draft' ? 'Approve engagement' : 'Resume engagement'}
              fixed={{ ...fixed, status: 'approved' }} />}
          {engagement.status === 'approved' && <AdminForm operation="change_engagement" button="Suspend engagement"
            fixed={{ ...fixed, status: 'suspended' }} />}
          <AdminForm operation="change_engagement" button="End engagement" fixed={{ ...fixed, status: 'ended' }} />
        </div>
      )}
      <h3 className="font-medium">Engagement scopes</h3>
      {scopes.length === 0 && <p className="text-sm text-muted-foreground">Add a scope before approving.</p>}
      {scopes.map(scope => {
        const entity = data.entities.find(item => item.id === scope.legal_entity_id)
        const site = data.sites.find(item => item.id === scope.site_id)
        const active = data.partner_assignments.filter(item => item.scope_id === scope.id && !item.revoked_at)
        const eligible = partners.filter(partner => !active.some(item => item.user_id === partner.user_id))
        return (
          <div key={scope.id} className="space-y-2 rounded-lg border p-3 text-sm">
            <p className="font-medium">{entity?.name} · {site?.name ?? 'All sites'}</p>
            <p>{scope.allows_document_review ? 'Document review enabled' : 'Structure access'}</p>
            {!ended && !scope.site_id && (
              <AdminForm operation="save_engagement_scope" button={scope.allows_document_review ? 'Disable document review' : 'Enable document review'}
                fixed={{ ...fixed, entity_id: scope.legal_entity_id, allows_document_review: String(!scope.allows_document_review) }} />
            )}
            <ul className="space-y-2">
              {active.map(assignment => (
                <li key={assignment.user_id}>
                  <p className="break-words">{partners.find(partner => partner.user_id === assignment.user_id)?.email ?? assignment.user_id}</p>
                  {!ended && <AdminForm operation="revoke_partner" button="Revoke partner assignment"
                    fixed={{ scope_id: scope.id, user_id: assignment.user_id }} />}
                </li>
              ))}
            </ul>
            {!ended && eligible.length > 0 && (
              <AdminForm operation="assign_partner" button="Assign partner" fixed={{ scope_id: scope.id }}
                fields={[{ name: 'user_id', label: 'Firm partner',
                  options: eligible.map(partner => ({ value: partner.user_id, label: partner.email ?? partner.user_id })) }]} />
            )}
          </div>
        )
      })}
      {!ended && data.entities.some(entity => entity.organisation_id === engagement.client_organisation_id) && (
        <AdminForm operation="save_engagement_scope" button="Save engagement scope" fixed={fixed}
          fields={[...siteFields(data, engagement.client_organisation_id),
            { name: 'allows_document_review', label: 'Allow document review for this whole legal entity', type: 'checkbox' }]} />
      )}
    </details>
  )
}

export default async function AccessAdministration() {
  const response = await fetchLedgerlyApi('/access-admin')
  if (response?.status === 403 || response?.status === 404) notFound()
  if (!response?.ok) return <p role="alert">Access administration is temporarily unavailable.</p>
  const data: Administration = await response.json()
  const clients = data.organisations.filter(org => org.kind === 'client')
  const firms = data.organisations.filter(org => org.kind === 'firm')
  const roles = data.organisations.flatMap(org => roleOptions[org.kind].map(role => ({ value: role, label: roleNames[role], matches: org.id })))

  return (
    <div className="space-y-6">
      <Link href="/workspaces" className="text-sm underline">All workspaces</Link>
      <h1 className="text-2xl font-semibold">Access administration</h1>
      <section className="space-y-3">
        <h2 className={sectionTitle}>Users and workspaces</h2>
        <div className="grid gap-3 sm:grid-cols-2">
          <div className={card}>
            <h3 className="font-medium">Invite user</h3>
            <AdminForm operation="invite" button="Send invitation" fields={[{ name: 'email', label: 'Invitation email', type: 'email' }]} />
          </div>
          <div className={card}>
            <h3 className="font-medium">Create workspace</h3>
            <AdminForm operation="create_workspace" button="Create workspace" fields={[
              { name: 'name', label: 'Workspace name', maxLength: 160 },
              { name: 'kind', label: 'Workspace type', options: [{ value: 'client', label: 'Client' }, { value: 'firm', label: 'Firm' }] },
            ]} />
          </div>
          {data.organisations.length > 0 && (
            <div className={card}>
              <h3 className="font-medium">Grant workspace role</h3>
              <AdminForm operation="grant_membership" button="Grant role" fields={[
                { name: 'email', label: 'Account email', type: 'email' },
                { name: 'organisation_id', label: 'Workspace', options: options(data.organisations) },
                { name: 'role', label: 'Workspace role', dependsOn: 'organisation_id', options: roles },
              ]} />
            </div>
          )}
        </div>
        {data.organisations.map(organisation => <WorkspaceAccess key={organisation.id} data={data} organisation={organisation} />)}
      </section>

      <section className="space-y-3">
        <h2 className={sectionTitle}>Firm engagements</h2>
        {clients.length > 0 && firms.length > 0 && (
          <div className={card}>
            <AdminForm operation="create_engagement" button="Create draft engagement" fields={[
              { name: 'client_id', label: 'Client workspace', options: options(clients) },
              { name: 'firm_id', label: 'Firm workspace', options: options(firms) },
              { name: 'service_scope', label: 'Agreed service scope', maxLength: 500 },
              { name: 'starts_at', label: 'Start date (UTC)', type: 'date' },
              { name: 'ends_at', label: 'End date (UTC, optional)', type: 'date', optional: true },
            ]} />
          </div>
        )}
        {data.engagements.length === 0 && <p className="text-sm text-muted-foreground">No engagements yet.</p>}
        {data.engagements.map(engagement => <EngagementAccess key={engagement.id} data={data} engagement={engagement} />)}
      </section>

      <section className={card}>
        <h2 className={sectionTitle}>Recent access changes</h2>
        {data.audit.length === 0 ? <p className="text-sm text-muted-foreground">No access changes recorded.</p> : (
          <ul className="divide-y text-sm">
            {data.audit.map(event => (
              <li className="space-y-1 py-2" key={event.id}>
                <p>{labels[event.table_name] ?? event.table_name} · {event.operation.toLowerCase()}
                  {event.organisation_id && ` · ${data.organisations.find(org => org.id === event.organisation_id)?.name ?? 'Workspace'}`}</p>
                <p className="break-words text-muted-foreground">{event.actor_email ?? 'Database administration'} ·{' '}
                  <time dateTime={event.occurred_at}>{new Date(event.occurred_at).toISOString().slice(0, 16).replace('T', ' ')} UTC</time>
                </p>
              </li>
            ))}
          </ul>
        )}
      </section>
    </div>
  )
}
