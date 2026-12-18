'use client'

import { useEffect, useRef, useState, type FormEvent } from 'react'
import { ShieldCheck } from 'lucide-react'
import { formatTime, portal, roleNames, type WorkspaceRole } from '@/lib/portal'
import { Empty, Feedback, Field, Panel, Status, field, primary, secondary } from './portal-ui'

type Membership = { user_id: string; email: string; role: WorkspaceRole; organisation_id: string; revoked_at: string | null; setup_status?: 'invited' | 'ready' | 'pending' }
type Administration = {
  memberships: Membership[]
  organisations?: { id: string; name: string; kind: 'client' | 'firm' }[]
  entities?: { id: string; name: string; organisation_id: string }[]
  sites?: { id: string; name: string; legal_entity_id: string }[]
  engagements?: { id: string; service_scope: string; status: string; client_organisation_id: string; firm_organisation_id: string }[]
  scopes?: { id: string; engagement_id: string; legal_entity_id: string; site_id: string | null; allows_document_review?: boolean }[]
  accountant_assignments?: { id: string; user_id: string; organisation_id: string; legal_entity_id: string; site_id: string | null; revoked_at: string | null }[]
  partner_assignments?: ({ user_id: string; scope_id: string; revoked_at: string | null } & Partial<Record<FilePermission, boolean>>)[]
  audit?: { id: string; occurred_at: string; actor_email: string | null; table_name: string; operation: string }[]
}

const operations = [
  ['add_user', 'Add organization user'], ['invite', 'Invite user'],
  ['create_workspace', 'Create workspace'], ['create_entity', 'Create legal entity'], ['create_site', 'Create site'],
  ['assign_accountant', 'Assign accountant'], ['create_engagement', 'Create engagement'], ['change_engagement', 'Change engagement status'],
  ['save_engagement_scope', 'Set engagement scope'], ['assign_partner', 'Assign partner'],
] as const

type Operation = typeof operations[number][0]
type Choice = [string, string]
const filePermissions = {
  can_request_files: 'Request files and manage requests',
  can_review_files: 'Link evidence and request changes',
  can_approve_files: 'Approve files and complete workspaces',
} as const
type FilePermission = keyof typeof filePermissions

function Select({ name, label, values, optional = false, emptyLabel, onSelect }: { name: string; label: string; values: Choice[]; optional?: boolean; emptyLabel?: string; onSelect?: (value: string) => void }) {
  return <label className="block text-xs font-medium">{label}<select className={field} name={name} required={!optional} onChange={(event) => onSelect?.(event.target.value)}>
    <option value="">{emptyLabel ?? (optional ? 'None' : 'Choose ' + label.toLowerCase())}</option>
    {values.map(([id, title]) => <option value={id} key={id}>{title}</option>)}
  </select></label>
}

const path = 'access-admin'

export function AdminView({ email, section }: { email: string; section: 'dashboard' | 'settings' }) {
  const settings = section === 'settings'
  const [fileAssignment, setFileAssignment] = useState('')
  const [selectedOrg, setSelectedOrg] = useState('')
  const [selectedEntity, setSelectedEntity] = useState('')
  const [selectedEngagement, setSelectedEngagement] = useState('')
  const [selectedScope, setSelectedScope] = useState('')
  const [selectedSite, setSelectedSite] = useState('')
  function clearChoices() {
    setSelectedOrg(''); setSelectedEntity(''); setSelectedEngagement(''); setSelectedScope(''); setSelectedSite('')
  }
  const [operation, setOperation] = useState<Operation>('add_user')
  const [data, setData] = useState<Administration | null>(null)
  const [error, setError] = useState('')
  const [notice, setNotice] = useState('')
  const [busy, setBusy] = useState(false)
  const [setupUrl, setSetupUrl] = useState('')

  useEffect(() => {
    const controller = new AbortController()
    portal<Administration>(path, { signal: controller.signal }).then((data) => {
      setData(data); setError('')
    }).catch((error: Error) => { if (!controller.signal.aborted) setError(error.message) })
    return () => controller.abort()
  }, [])

  async function mutate(action: string, input: object, form?: HTMLFormElement) {
    if (busy) return
    setBusy(true); setError(''); setNotice(''); setSetupUrl('')
    try {
      const result = await portal<{
        send_invite?: boolean; setup_delivery?: 'email' | 'link' | 'failed' | 'not_needed'; setup_url?: string; email_failed?: boolean
      }>(path, { data: { operation: action, input } })
      form?.reset()
      clearChoices()
      if (action === 'add_user' || action === 'create_partner' || action === 'create_setup_link') {
        const granted = action === 'create_partner' ? 'Partner access granted. ' : action === 'add_user' ? 'Organization role saved. ' : ''
        if (result.setup_delivery === 'failed') setError(granted + 'Could not create a password link. Try again in User management.')
        else if (result.setup_delivery === 'email') setNotice(granted + 'The user was emailed a password link.')
        else if (result.setup_delivery === 'link' && result.setup_url) {
          setSetupUrl(result.setup_url)
          setNotice(granted + (result.email_failed ? 'Email delivery failed. Share the setup link below.' : 'Share the setup link below.'))
        } else setNotice(granted.trim())
      } else if (action === 'invite') {
        setNotice(result.send_invite ? 'Invitation sent.' : 'The account already exists. Use Add organization user to grant access.')
      } else {
        setNotice('Changes saved.')
      }
      setData(await portal<Administration>(path))
    } catch (error) {
      setError((error as Error).message)
    } finally {
      setBusy(false)
    }
  }

  function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const form = event.currentTarget
    const values = Object.fromEntries(new FormData(form))
    if (operation === 'add_user') {
      void mutate(operation, { ...values, email_setup_link: values.email_setup_link === 'on' }, form)
      return
    }
    if (operation === 'save_engagement_scope') values.allows_document_review = values.allows_document_review === 'on' ? 'true' : 'false'
    if (operation === 'create_engagement') {
      if (values.ends_at && values.ends_at <= values.starts_at) {
        setError('Ends at must be later than Starts at.'); return
      }
      for (const name of ['starts_at', 'ends_at']) {
        if (values[name]) values[name] = new Date(String(values[name])).toISOString()
      }
    }
    void mutate(operation, values, form)
  }

  const organisations = data?.organisations ?? []
  const firms = organisations.filter((item) => item.kind === 'firm')
  const entities = data?.entities ?? []
  const engagements = data?.engagements ?? []
  const active = data?.memberships.filter((item) => !item.revoked_at) ?? []
  const organisationName = (id: string) => organisations.find((item) => item.id === id)?.name ?? 'Workspace'
  const entityName = (id: string) => entities.find((entity) => entity.id === id)?.name ?? 'Entity'
  const engagementName = (id: string) => {
    const item = engagements.find((engagement) => engagement.id === id)
    return item ? organisationName(item.client_organisation_id) + ' · ' + item.service_scope : 'Engagement'
  }
  const userChoices = (role: WorkspaceRole, org: string | undefined): Choice[] => Array.from(new Map(active.filter((item) => item.role === role && item.organisation_id === org)
    .map((item) => [item.user_id, item.email])).entries())
  const roleChoices: Choice[] = (Object.entries(roleNames) as [WorkspaceRole, string][]).filter(([role]) =>
    role.startsWith(organisations.find((entry) => entry.id === selectedOrg)?.kind + '_'))
  const orgChoices: Choice[] = organisations.filter((org) => !['create_entity', 'create_site', 'assign_accountant'].includes(operation) || org.kind === 'client').map((item) => [item.id, item.name])
  const engagement = engagements.find((entry) => entry.id === selectedEngagement)
  const assignmentScope = data?.scopes?.find((entry) => entry.id === selectedScope)
  const assignmentFirm = engagements.find((entry) => entry.id === assignmentScope?.engagement_id)?.firm_organisation_id
  const entityChoices: Choice[] = entities.filter((entry) => entry.organisation_id === (operation === 'save_engagement_scope' ? engagement?.client_organisation_id : selectedOrg)).map((item) => [item.id, organisationName(item.organisation_id) + ' · ' + item.name])
  const engagementChoices: Choice[] = engagements.filter((item) => item.status !== 'ended').map((item) => [item.id, engagementName(item.id)])
  const assignableScopes = data?.scopes?.filter((scope) => engagementChoices.some(([id]) => id === scope.engagement_id)) ?? []
  const siteChoices: Choice[] = data?.sites?.filter((item) => item.legal_entity_id === selectedEntity).map((item) => [item.id, entityName(item.legal_entity_id) + ' · ' + item.name]) ?? []

  const fileAssignments = data?.partner_assignments?.flatMap((assignment) => {
    const scope = data.scopes?.find((entry) => entry.id === assignment.scope_id && entry.allows_document_review)
    if (!scope || assignment.revoked_at) return []
    const member = active.find((entry) => entry.user_id === assignment.user_id)
    return [{ ...assignment, key: assignment.scope_id + ':' + assignment.user_id,
      label: engagementName(scope.engagement_id) + ' · ' + entityName(scope.legal_entity_id) + ' · ' + (member?.email ?? 'Partner') }]
  }) ?? []
  const selectedAssignment = fileAssignments.find((entry) => entry.key === fileAssignment) ?? fileAssignments[0]

  return <div className="space-y-5">
    <Feedback>{error}</Feedback>
    {notice && <p role="status" className="text-xs text-[#168708]">{notice}</p>}
    {setupUrl && <Panel title="Password setup link" detail="Share this single-use link privately with the new user.">
      <div className="space-y-3 p-5">
        <input className={field} aria-label="Password setup link" value={setupUrl} readOnly onFocus={(event) => event.currentTarget.select()} />
        <div className="flex flex-wrap gap-2">
          <button className={secondary} onClick={async () => {
            try { await navigator.clipboard.writeText(setupUrl); setNotice('Password setup link copied.') }
            catch { setNotice('Select the URL above and copy it.') }
          }}>Copy link</button>
          <button className={secondary} onClick={() => setSetupUrl('')}>Done</button>
        </div>
      </div>
    </Panel>}
    {!settings && data && <Panel title="Create a partner" detail="Grant partner access to an accounting firm and create a password setup link.">
      {firms.length === 0 ? <Empty>Create an accounting firm workspace in Access management first.</Empty> :
        <form className="space-y-4 p-5" onSubmit={(event) => {
          event.preventDefault()
          const form = event.currentTarget
          const values = new FormData(form)
          void mutate('create_partner', { ...Object.fromEntries(values), email_setup_link: values.has('email_setup_link') }, form)
        }}>
          <fieldset className="grid gap-3 sm:grid-cols-2" disabled={busy}>
            <Field name="email" label="Partner email" type="email" maxLength={254} required />
            <Select name="organisation_id" label="Accounting firm" values={firms.map((firm) => [firm.id, firm.name])} />
          </fieldset>
          <label className="flex items-center gap-2 text-xs"><input type="checkbox" name="email_setup_link" /> Email the setup link</label>
          <button className={primary} disabled={busy}>Create partner</button>
        </form>}
    </Panel>}
    {!settings && data && <ClientOnboarding firms={firms}
      memberships={active} onSaved={() => {
        void portal<Administration>(path).then(setData).catch((problem: Error) => setError(problem.message))
      }} />}
    {!settings && data && <Panel title="Clients">
      {organisations.filter((item) => item.kind === 'client').map((client) => {
        const owners = active.filter((member) => member.organisation_id === client.id && member.role === 'client_owner')
        const clientEntities = entities.filter((entity) => entity.organisation_id === client.id)
        const clientEngagements = engagements.filter((engagement) => engagement.client_organisation_id === client.id)
        return <div key={client.id} className="space-y-1 border-t border-[#f1f1ed] px-5 py-3 text-xs">
          <strong>{client.name}</strong>
          {clientEntities.length > 0 && <p>{clientEntities.map((entity) => entity.name).join(', ')}</p>}
          {owners.length > 0 && <p className="text-[#777770]">{owners.map((owner) => owner.email).join(', ')}</p>}
          {clientEngagements.map((engagement) => <p key={engagement.id}>
            {organisationName(engagement.firm_organisation_id)} · {engagement.service_scope} · <Status label={engagement.status} />
          </p>)}
        </div>
      })}
      {!organisations.some((item) => item.kind === 'client') && <Empty>No clients yet.</Empty>}
    </Panel>}
    {!data && !error && <Empty>Loading access records…</Empty>}
    {settings && data && <Panel title="Access management" detail="Manage workspaces, memberships, scopes, and assignments.">
      <form onSubmit={save} className="space-y-4 p-5">
        <label className="block text-xs font-medium">Action<select className={field} value={operation} onChange={(event) => { clearChoices(); setOperation(event.target.value as Operation); setNotice('') }}>
          {operations.map(([value, label]) => <option key={value} value={value}>{label}</option>)}
        </select></label>
        <fieldset className="grid gap-3 sm:grid-cols-2" key={operation} disabled={busy}>
          {['invite', 'add_user'].includes(operation) && <Field name="email" label="Work email" type="email" maxLength={254} required />}
          {['add_user', 'create_entity', 'create_site', 'assign_accountant'].includes(operation) &&
            <Select name="organisation_id" label={operation === 'add_user' ? 'Organization' : 'Workspace'} values={orgChoices} onSelect={(id) => { setSelectedOrg(id); setSelectedEntity('') }} />}
          {operation === 'add_user' && <Select key={selectedOrg} name="role" label="Role" values={roleChoices} />}
          {['create_workspace', 'create_entity', 'create_site'].includes(operation) && <Field name="name" label="Name" maxLength={160} required />}
          {operation === 'create_workspace' && <Select name="kind" label="Workspace type" values={ [['client', 'Business client'], ['firm', 'Accounting team']] } />}
          {['change_engagement', 'save_engagement_scope'].includes(operation) && <Select name="engagement_id" label="Engagement" values={engagementChoices} onSelect={(id) => { setSelectedEngagement(id); setSelectedEntity(''); setSelectedSite('') }} />}
          {['create_site', 'assign_accountant', 'save_engagement_scope'].includes(operation) && <Select key={selectedOrg + selectedEngagement} onSelect={(id) => { setSelectedEntity(id); setSelectedSite('') }} name="entity_id" label="Legal entity" values={entityChoices} />}
          {['assign_accountant', 'save_engagement_scope'].includes(operation) && <Select key={selectedEntity} name="site_id" label="Site" values={siteChoices} onSelect={setSelectedSite} optional
            emptyLabel={operation === 'assign_accountant' ? 'All sites (entity-wide)' : undefined} />}
          {operation === 'assign_accountant' && <Select name="user_id" label="Accountant" values={userChoices('client_accountant', selectedOrg)} />}
          {operation === 'create_engagement' && <>
            <Select name="client_id" label="Client" values={organisations.filter((item) => item.kind === 'client').map((item) => [item.id, item.name])} />
            <Select name="firm_id" label="Firm" values={organisations.filter((item) => item.kind === 'firm').map((item) => [item.id, item.name])} />
            <Field name="service_scope" label="Service scope" required maxLength={500} />
            <Field name="starts_at" label="Starts at" type="datetime-local" required /><Field name="ends_at" label="Ends at" type="datetime-local" />
          </>}
          {operation === 'change_engagement' && <Select key={selectedEngagement} name="status" label="Status" values={engagement ? [
            ...(engagement.status === 'approved' ? [['suspended', 'Suspended']] as Choice[] : [['approved', 'Approved']] as Choice[]), ['ended', 'Ended'],
          ] : []} />}
          {operation === 'save_engagement_scope' && <label className="flex items-center gap-2 text-xs">
            <input key={selectedSite} type="checkbox" name="allows_document_review" disabled={!!selectedSite} /> Allow document review {selectedSite && '(requires an entity-wide scope)'}
          </label>}
          {operation === 'assign_partner' && <>
            <Select onSelect={setSelectedScope} name="scope_id" label="Engagement scope" values={assignableScopes.map((item) =>
              [item.id, [engagementName(item.engagement_id), entityName(item.legal_entity_id), data.sites?.find((site) => site.id === item.site_id)?.name].filter(Boolean).join(' · ')])} />
            <Select key={selectedScope} name="user_id" label="Partner" values={userChoices('firm_partner_owner', assignmentFirm)} />
          </>}
        </fieldset>
        {operation === 'add_user' && roleChoices.some(([role]) => role === 'client_accountant') && <p className="text-xs text-[#62625d]">
          A Client Accountant also needs an entity-wide assignment to upload documents. Use Assign accountant after saving the role.
        </p>}
        {operation === 'add_user' && <label className="flex items-center gap-2 text-xs"><input type="checkbox" name="email_setup_link" /> Email the setup link</label>}
        {operation === 'assign_accountant' && <p className="text-xs text-[#62625d]">
          Choose All sites (entity-wide) to allow document uploads for the selected legal entity.
        </p>}
        <button className={primary} disabled={busy}><ShieldCheck size={15} /> {operation === 'invite' ? 'Send invitation' : operation === 'add_user' ? 'Add user' : 'Save changes'}</button>
      </form>
    </Panel>}
    {settings && selectedAssignment && <Panel title="File permissions" detail="Set what each assigned partner can do for this client entity.">
      <form className="space-y-3 p-5" onSubmit={(event) => {
        event.preventDefault()
        const values = new FormData(event.currentTarget)
        void mutate('set_file_permissions', {
          user_id: selectedAssignment.user_id, scope_id: selectedAssignment.scope_id,
          ...Object.fromEntries(Object.keys(filePermissions).map((name) => [name, values.has(name)])),
        })
      }}>
        <label className="block text-xs font-medium">Assigned partner
          <select className={field} value={selectedAssignment.key} onChange={(event) => setFileAssignment(event.target.value)}>
            {fileAssignments.map((entry) => <option key={entry.key} value={entry.key}>{entry.label}</option>)}
          </select>
        </label>
        <fieldset className="space-y-2" key={selectedAssignment.key} disabled={busy}>
          {(Object.keys(filePermissions) as FilePermission[]).map((name) => <label className="flex items-center gap-2 text-xs" key={name}>
            <input type="checkbox" name={name} defaultChecked={selectedAssignment[name] ?? true} />{filePermissions[name]}
          </label>)}
        </fieldset>
        <button className={primary} disabled={busy}>Save file permissions</button>
      </form>
    </Panel>}
    {settings && data && <Panel title="User management">
      {!data.memberships.length && <Empty>No workspace members.</Empty>}
      <div className="divide-y divide-[#f1f1ed]">{data.memberships.map((member) => <div key={member.organisation_id + member.user_id + member.role}
        className="flex flex-wrap items-center gap-3 px-5 py-4 text-xs">
        <div className="min-w-[150px] flex-1"><p className="break-all font-semibold">{member.email}</p>
          <p className="mt-1 text-[#777770]">{organisationName(member.organisation_id)} · {roleNames[member.role]}</p></div>
        {!member.revoked_at && <div className="space-y-1">
          {member.setup_status && <Status label={member.setup_status === 'ready' ? 'Password set' : member.setup_status === 'invited' ? 'Invitation pending' : 'Setup pending'} />}
          {member.setup_status && member.setup_status !== 'ready' && <div className="flex flex-wrap gap-2">
            <button className={secondary} disabled={busy} onClick={() => void mutate('create_setup_link', member)}>Create setup link</button>
            <button className={secondary} disabled={busy} onClick={() => void mutate('create_setup_link', { ...member, email_setup_link: true })}>Email setup link</button>
          </div>}
        </div>}
        <Status label={member.revoked_at ? 'Revoked' : 'Active'} />
        {!member.revoked_at && member.email !== email && <button className={secondary} disabled={busy}
          onClick={() => { if (window.confirm('Revoke this workspace role?')) void mutate('revoke_membership', member) }}>Revoke access</button>}
      </div>)}</div>
    </Panel>}
    {settings && data?.engagements && <Panel title="Engagements and assignments">
      <div className="space-y-3 p-5 text-xs">
        {engagements.map((item) => <p key={item.id}>{engagementName(item.id)} · {organisationName(item.firm_organisation_id)} · <Status label={item.status} /></p>)}
        {data.accountant_assignments?.filter((item) => !item.revoked_at).map((item) => <div className="flex items-center justify-between gap-3" key={item.id}>
          <span>{active.find((member) => member.user_id === item.user_id)?.email ?? 'Accountant'} · {entityName(item.legal_entity_id)} · {item.site_id
            ? data.sites?.find((site) => site.id === item.site_id)?.name ?? 'Site only' : 'All sites · Can upload'}</span>
          <button className={secondary} disabled={busy} onClick={() => { if (window.confirm('Remove this accountant assignment?')) void mutate('revoke_accountant', { assignment_id: item.id }) }}>Remove assignment</button>
        </div>)}
        {data.partner_assignments?.filter((item) => !item.revoked_at).map((item) => <div className="flex items-center justify-between gap-3" key={item.scope_id + item.user_id}>
          <span>{active.find((member) => member.user_id === item.user_id)?.email ?? 'Partner'} · {engagementName(data.scopes?.find((scope) => scope.id === item.scope_id)?.engagement_id ?? '')}</span>
          <button className={secondary} disabled={busy} onClick={() => { if (window.confirm('Remove this partner assignment?')) void mutate('revoke_partner', item) }}>Remove assignment</button>
        </div>)}
      </div>
    </Panel>}
    {!settings && data?.audit && <Panel title="Recent administration activity">
      {!data.audit.length && <Empty>No activity recorded.</Empty>}
      <ul className="divide-y divide-[#f1f1ed]">{data.audit.map((event) => <li key={event.id} className="px-5 py-3 text-xs">
        <strong>{event.actor_email ?? 'System'}</strong> · {event.operation.toLowerCase()} · {event.table_name.replaceAll('_', ' ')}
        <span className="ml-2 text-[#777770]">{formatTime(event.occurred_at)}</span>
      </li>)}</ul>
    </Panel>}
  </div>
}

function ClientOnboarding({ firms, memberships, onSaved }: {
  firms: NonNullable<Administration['organisations']>; memberships: Membership[]; onSaved: () => void
}) {
  const [firmId, setFirmId] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [notice, setNotice] = useState('')
  const run = useRef<{ id: string; values: string } | null>(null)
  const partners = memberships.filter((member) => member.organisation_id === firmId && member.role === 'firm_partner_owner')

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (busy) return
    const form = event.currentTarget
    const data = Object.fromEntries(new FormData(form))
    const values = JSON.stringify(data)
    if (run.current?.values !== values) run.current = { id: crypto.randomUUID(), values }
    setBusy(true); setNotice(''); setError('')
    try {
      await portal('access-admin/onboard', { data: { ...data, id: run.current.id } })
      setNotice(String(data.client_name) + ' is ready. The assigned partner can now open a workspace.')
      form.reset()
      setFirmId('')
      run.current = null
      onSaved()
    } catch (problem) {
      setError((problem as Error).message)
    } finally {
      setBusy(false)
    }
  }

  return <Panel title="Onboard a client" detail="Create the client and legal entity, invite the Accounting & Finance Team, and assign a firm partner.">
    {!firms.length ? <Empty>Create a firm and grant its partner access to get started.</Empty> :
      <form onSubmit={submit} className="space-y-4 p-5">
        <fieldset disabled={busy} className="grid gap-3 sm:grid-cols-2">
          <Field name="client_name" label="Client name" required maxLength={160} />
          <Field name="entity_name" label="Legal entity name" required maxLength={160} />
          <Field name="email" label="Accounting & Finance Team email" type="email" required maxLength={254} />
          <label className="block text-xs font-medium">Firm
            <select name="firm_id" required className={field} value={firmId} onChange={(event) => setFirmId(event.target.value)}>
              <option value="">Choose a firm</option>{firms.map((firm) => <option key={firm.id} value={firm.id}>{firm.name}</option>)}
            </select>
          </label>
          <Select key={firmId} name="partner_id" label="Assigned partner" values={partners.map((partner) => [partner.user_id, partner.email])} />
          <Field name="service_scope" label="Service scope" required maxLength={500} placeholder="Payroll and tax filings" />
        </fieldset>
        {firmId && !partners.length && <p className="text-xs text-[#777770]">Create a partner for this firm first.</p>}
        <Feedback>{error}</Feedback>
        {notice && <p role="status" className="text-xs text-[#168708]">{notice}</p>}
        <button className={primary} disabled={busy || !partners.length}>{busy ? 'Setting up client…' : 'Set up client'}</button>
      </form>}
  </Panel>
}
