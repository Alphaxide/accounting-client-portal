'use client'

import { useEffect, useRef, useState, type FormEvent } from 'react'
import { CheckCircle2, ClipboardList, Clock3 } from 'lucide-react'
import { formatDate, formatTime, portal, type DocumentRecord, type DocumentType, type Engagement, type RequestRecord } from '@/lib/portal'
import { RequestFormatField, RequestPriorityField } from './portal-details'
import { DocumentTypeSettings } from './document-type-settings'
import { Empty, Feedback, Field, Panel, Stat, Status, field, primary, secondary } from './portal-ui'

type ChecklistItem = DocumentType & {
  type_id: string; purpose: 'evidence' | 'output'; request_id: string | null; version_id: string | null
  filename: string | null; document_id: string | null; version_number: number | null
  approved: boolean; received: number; can_remove: boolean; expires_on: string | null
}
type ExtraEvidence = { version_id: string; document_id: string; filename: string; approved: boolean }
type Objective = {
  id: string; title: string; engagement_id: string; entity_id: string; entity_name: string; client_name: string
  period_start: string | null; period_end: string | null; due_on: string | null; completed_at: string | null
  template: 'custom' | 'paye'; owner: string | null; can_request: boolean; can_review: boolean; can_approve: boolean; items: ChecklistItem[]
}
type Workspaces = { types: DocumentType[]; objectives: Objective[]; engagements: Engagement[] }

const metadataLabels = { none: 'No extra fields', period: 'Reporting period', expiry: 'Expiry date' }

function useObjectives(workspace: string, revision = 0) {
  const path = 'workspaces/' + workspace + '/objectives'
  const [data, setData] = useState<Workspaces>()
  const [evidence, setEvidence] = useState<Record<string, ExtraEvidence[]>>({})
  const [error, setError] = useState('')
  const [loadError, setLoadError] = useState('')
  const [busy, setBusy] = useState(false)
  const [refresh, setRefresh] = useState(0)
  const mutating = useRef(false)

  useEffect(() => {
    const controller = new AbortController()
    const options = { signal: controller.signal }
    Promise.all([portal<Workspaces>(path, options), portal<Record<string, ExtraEvidence[]>>(path.replace(/objectives$/, 'objective-delivery'), options)]).then(([value, files]) => {
      if (controller.signal.aborted) return
      setEvidence(files)
      setData(value)
      setLoadError('')
    }).catch((problem: Error) => {
      if (!controller.signal.aborted) setLoadError(problem.message)
    })
    return () => controller.abort()
  }, [path, refresh, revision])

  async function update(operation: string, input: object): Promise<{ id?: string } | undefined> {
    if (mutating.current) return
    mutating.current = true
    setBusy(true); setError('')
    try {
      const target = ['reassign', 'add_evidence', 'remove_evidence'].includes(operation) ? path.replace(/objectives$/, 'objective-delivery') : path
      const result = await portal<{ id?: string }>(target, { data: { operation, input } })
      setRefresh((value) => value + 1)
      return result
    } catch (problem) {
      setError((problem as Error).message)
    } finally {
      mutating.current = false
      setBusy(false)
    }
  }

  return { data, evidence, error: error || loadError, busy, update }
}

function TypeCatalog({ workspace, revision, busy, update, onSaved }: {
  workspace: string; revision: number; busy: boolean; update: ReturnType<typeof useObjectives>['update']; onSaved: () => void
}) {
  return <><Panel title="Create a document type">
    <form className="flex flex-wrap items-end gap-3 p-5" onSubmit={async (event) => {
      event.preventDefault()
      const form = event.currentTarget
      if (await update('create_type', Object.fromEntries(new FormData(form)))) {
        form.reset()
        onSaved()
      }
    }}>
      <Field name="name" label="Type name" required maxLength={80} placeholder="Business License" />
      <label className="block text-xs font-medium">Required metadata
        <select className={field} name="metadata">{Object.entries(metadataLabels).map(([value, label]) =>
          <option key={value} value={value}>{label}</option>)}</select>
      </label>
      <button className={primary} disabled={busy}>Create document type</button>
    </form>
  </Panel>
  <DocumentTypeSettings workspace={workspace} revision={revision} onChanged={onSaved} /></>
}

export function ObjectiveWorkspaces({ workspace, selectedEngagement, documents, requests, revision, selected, onSelect, onResolveEngagement, onDocument, onRequest, onSaved }: {
  workspace: string; documents: DocumentRecord[]; requests: RequestRecord[]; revision: number
  selectedEngagement?: string
  selected: string; onResolveEngagement: (id: string) => void; onSelect: (id: string) => void; onDocument: (doc: DocumentRecord, version?: string) => void
  onRequest: (request: RequestRecord) => void; onSaved: () => void
}) {
  const { data, evidence, error, busy, update } = useObjectives(workspace, revision)
  const [creating, setCreating] = useState(false)
  const [catalog, setCatalog] = useState(false)
  const [reassign, setReassign] = useState(false)
  const [engagementId, setEngagementId] = useState('')
  const run = useRef<{ id: string; values: string } | null>(null)
  const engagements = (data?.engagements ?? []).filter((entry) => !selectedEngagement || entry.id === selectedEngagement).flatMap((entry) => {
    const entities = entry.entities.filter((entity) => entity.can_create !== false)
    return entities.length ? [{ ...entry, entities }] : []
  })
  const objectives = (data?.objectives ?? []).filter((value) => !selectedEngagement || value.engagement_id === selectedEngagement)
  const objective = objectives.find((value) => value.id === selected)
  const engagement = engagements.find((value) => value.id === engagementId) ?? engagements[0]
  const entityIds = new Set(engagements.flatMap((entry) => entry.entities.map((entity) => entity.id)))
  const types = (data?.types ?? []).filter((type) => !type.entity_ids?.length || type.entity_ids.some((id) => entityIds.has(id)))
  useEffect(() => {
    if (!selectedEngagement && objective) onResolveEngagement(objective.engagement_id)
  }, [selectedEngagement, objective, onResolveEngagement])
  const complete = !!objective?.completed_at

  async function create(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const values = { ...Object.fromEntries(new FormData(event.currentTarget)), template: 'custom' }
    const serialized = JSON.stringify(values)
    if (run.current?.values !== serialized) run.current = { id: crypto.randomUUID(), values: serialized }
    const result = await update('create', { ...values, id: run.current.id })
    if (result?.id) {
      onSelect(result.id)
      run.current = null
      setCreating(false)
    }
  }

  if (!selectedEngagement && selected) return <Panel title="Workspace">
    {error ? <Feedback>{error}</Feedback> : <Empty>{data && !objective ? 'This workspace is unavailable.' : 'Opening the linked workspace…'}</Empty>}
  </Panel>

  return <div className="space-y-5">
    {data && <section aria-label="Workspaces in this scope" className="grid grid-cols-2 gap-3 sm:grid-cols-3">
      <Stat label="Objective workspaces" value={objectives.length} icon={ClipboardList} />
      <Stat label="Open workspaces" value={objectives.filter((entry) => !entry.completed_at).length} icon={Clock3} />
      <Stat label="Completed workspaces" value={objectives.filter((entry) => entry.completed_at).length} icon={CheckCircle2} />
    </section>}
    <div className="flex flex-wrap gap-2">
      <button className={primary} disabled={!engagements.length} onClick={() => { setCatalog(false); setCreating(!creating) }}>
        <ClipboardList size={15} />{creating ? 'Close new workspace' : 'New workspace'}
      </button>
      <button className={secondary} onClick={() => { setCreating(false); setCatalog(!catalog) }}>{catalog ? 'Close document types' : 'Document types'}</button>
    </div>
    <Feedback>{error}</Feedback>
    {catalog && <TypeCatalog workspace={workspace} revision={revision} busy={busy} update={update} onSaved={onSaved} />}
    {creating && engagement && <Panel title="New workspace">
      <form onSubmit={create} className="space-y-4 p-5">
        <fieldset disabled={busy} className="grid gap-3 sm:grid-cols-2">
          <Field label="Objective" name="title" placeholder="Client onboarding or license renewal" maxLength={140} required />
          <label className="block text-xs font-medium">Client engagement
            <select name="engagement_id" className={field} value={engagement.id} onChange={(event) => setEngagementId(event.target.value)}>
              {engagements.map((entry) => <option key={entry.id} value={entry.id}>{entry.client_name} · {entry.service_scope}</option>)}
            </select>
          </label>
          <label className="block text-xs font-medium">Legal entity<select key={engagement.id} name="entity_id" className={field}>
            {engagement.entities.map((entity) => <option key={entity.id} value={entity.id}>{entity.name}</option>)}
          </select></label>
          <Field name="period_start" label="Period start" type="date" />
          <Field name="period_end" label="Period end" type="date" />
          <Field name="due_on" label="Due date" type="date" />
        </fieldset>
        <button className={primary} disabled={busy}>Create workspace</button>
      </form>
    </Panel>}
    <Panel title="Workspaces">
      {!data ? !error && <Empty>Loading workspaces…</Empty> : !objectives.length && <Empty>
        {engagements.length ? 'Create a workspace to gather files for a client objective.' : 'An assigned engagement with document access is needed to create a workspace.'}
      </Empty>}
      {objectives.map((entry) => <button type="button" key={entry.id} onClick={() => onSelect(entry.id)}
        aria-pressed={selected === entry.id} className="flex w-full items-center justify-between gap-3 border-t border-[#f1f1ed] px-5 py-3 text-left text-xs hover:bg-[#f7f7f4] aria-pressed:bg-[#eaf6e7]">
        <span><strong className="block">{entry.title}</strong><span className="text-[#777770]">{entry.client_name} · {entry.entity_name}</span></span>
        <Status label={entry.completed_at ? 'Completed' : entry.due_on ? 'Due ' + formatDate(entry.due_on) : 'Open'} />
      </button>)}
      {data && selected && !objective && !busy && <Empty>This workspace is unavailable.</Empty>}
    </Panel>
    {objective && <Panel title={objective.title} detail={[objective.client_name, objective.entity_name, reportingPeriod(objective)].filter(Boolean).join(' · ')}>
      {!complete && (objective.can_review || objective.can_approve) && <div className="space-y-2 px-5 pt-4">
        <button className={secondary} type="button" onClick={() => setReassign(!reassign)}>Reassign owner</button>
        {reassign && <form className="flex flex-wrap items-end gap-2" onSubmit={async (event) => {
          event.preventDefault()
          const values = Object.fromEntries(new FormData(event.currentTarget))
          if (await update('reassign', { id: objective.id, ...values })) { setReassign(false); onSaved() }
        }}>
          <Field name="email" label="Engagement team member email" type="email" required />
          <button className={secondary} disabled={busy}>Save owner</button>
        </form>}
      </div>}
      {objective.owner && <p className="px-5 pt-4 text-xs text-[#777770]">Owner · {objective.owner}</p>}
      {complete && <p className="p-5 text-xs">Completed {formatTime(objective.completed_at!)}. The file versions below were recorded at completion.</p>}
      {objective.items.map((item) => {
        const scoped = documents.filter((doc) => doc.entity_id === objective.entity_id && doc.scope.endsWith('/' + objective.engagement_id))
        const candidates = scoped.filter((doc) =>
          (doc.document_type_id ? doc.document_type_id === item.type_id : doc.category?.toLowerCase() === item.name.toLowerCase()) &&
          (item.metadata !== 'period' || !objective.period_start || !objective.period_end ||
            (doc.period_start === objective.period_start && doc.period_end === objective.period_end)))
        const linked = scoped.find((doc) => doc.document_id === item.document_id)
        const request = requests.find((value) => value.id === item.request_id)
        return <WorkspaceItem key={item.id} item={item} objective={objective} documents={candidates} allDocuments={scoped} extra={evidence[item.id] ?? []} linked={linked} request={request}
          update={update} busy={busy} onDocument={onDocument} onRequest={onRequest} onSaved={onSaved} />
      })}
      {!complete && <div className="space-y-3 border-t border-[#f1f1ed] p-5">
        {(objective.can_request || objective.can_review) && <form className="flex flex-wrap items-end gap-3" onSubmit={(event) => {
          event.preventDefault()
          void update('add_item', { id: objective.id, ...Object.fromEntries(new FormData(event.currentTarget)) })
        }}>
          <label className="block text-xs font-medium">Document type<select required name="type_id" className={field}>
            {types.map((type) => <option key={type.id} value={type.id}>{type.name}</option>)}
          </select></label>
          <label className="block text-xs font-medium">Purpose<select name="purpose" className={field}>
            <option value="evidence">Evidence</option><option value="output">Output</option>
          </select></label>
          <button className={secondary} disabled={busy}>Add checklist item</button>
        </form>}
        {objective.can_approve && <button className={primary} disabled={busy || !objective.items.length || !objective.items.every((item) => item.approved && (evidence[item.id] ?? []).every((file) => file.approved))}
          onClick={async () => {
            if (window.confirm('Complete this workspace and record the selected file versions?') &&
              await update('complete', { id: objective.id })) onSaved()
          }}>Complete workspace</button>}
        <p className="text-xs text-[#777770]">Approve a file version for every checklist item before completion.</p>
      </div>}
    </Panel>}
  </div>
}

function WorkspaceItem({ item, objective, documents, allDocuments, extra, linked, request, update, busy, onDocument, onRequest, onSaved }: {
  item: ChecklistItem; objective: Objective; documents: DocumentRecord[]; allDocuments: DocumentRecord[]; extra: ExtraEvidence[]; linked?: DocumentRecord; request?: RequestRecord; busy: boolean
  update: ReturnType<typeof useObjectives>['update']; onDocument: (doc: DocumentRecord, version?: string) => void
  onRequest: (request: RequestRecord) => void; onSaved: () => void
}) {
  const [action, setAction] = useState<'link' | 'request' | 'add_evidence'>()
  const [versionId, setVersionId] = useState('')
  const complete = !!objective.completed_at
  const matching = documents.filter((doc) => !extra.some((file) => file.version_id === doc.version_id) && (action !== 'add_evidence' || item.version_id !== doc.version_id))
  const state = complete ? (item.purpose === 'output' ? 'Output recorded' : 'Used') :
    item.version_id ? item.approved ? 'Approved' : 'Awaiting approval' : item.received ? 'Received' : item.request_id ? 'Requested' : 'Missing'

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!action) return
    if (await update(action, { id: objective.id, item_id: item.id, ...Object.fromEntries(new FormData(event.currentTarget)) })) {
      setAction(undefined)
      onSaved()
    }
  }

  return <div className="space-y-3 border-t border-[#f1f1ed] p-5 text-xs">
    <div className="flex flex-wrap items-center justify-between gap-2">
      <strong>{item.name} {item.purpose === 'output' && <span className="font-normal text-[#777770]">· Output</span>}</strong>
      <Status label={state} />
    </div>
    {item.filename && <p>{item.filename} · Version {item.version_number}{item.expires_on && ' · Expires ' + formatDate(item.expires_on)}</p>}
    {extra.map((file) => {
      const document = allDocuments.find((value) => value.document_id === file.document_id)
      return <div key={file.version_id} className="flex flex-wrap items-center gap-2">
        {document ? <button className={secondary} onClick={() => onDocument(document, file.version_id)}>{file.filename}</button> : <span>{file.filename}</span>}
        <Status label={file.approved ? 'Approved' : 'Awaiting approval'} />
        {!complete && objective.can_review && <button className={secondary} disabled={busy}
          onClick={() => void update('remove_evidence', { id: objective.id, item_id: item.id, version_id: file.version_id })}>Remove additional file</button>}
      </div>
    })}
    <div className="flex flex-wrap gap-2">
      {request && <button className={secondary} onClick={() => onRequest(request)}>View request {item.received > 0 && '· ' + item.received + ' received'}</button>}
      {linked && <button className={secondary} onClick={() => onDocument(linked, complete || linked.version_id !== item.version_id ? item.version_id ?? undefined : undefined)}>{complete || linked.version_id !== item.version_id ? 'Open recorded version' : 'Open document'}</button>}
      {!complete && <>
        {objective.can_review && <button className={secondary} disabled={busy || !documents.length} onClick={() => {
          setVersionId(documents.some((doc) => doc.version_id === item.version_id) ? item.version_id! : '')
          setAction(action === 'link' ? undefined : 'link')
        }}>{item.version_id ? 'Change linked version' : 'Link existing file'}</button>}
        {objective.can_review && item.version_id && documents.some((doc) => doc.version_id !== item.version_id && !extra.some((file) => file.version_id === doc.version_id)) &&
          <button className={secondary} disabled={busy} onClick={() => { setVersionId(''); setAction(action === 'add_evidence' ? undefined : 'add_evidence') }}>Link additional file</button>}
        {objective.can_request && !item.request_id && <button className={secondary} disabled={busy}
          onClick={() => setAction(action === 'request' ? undefined : 'request')}>Request file</button>}
        {objective.can_review && item.version_id && <button className={secondary} disabled={busy}
          onClick={() => void update('unlink', { id: objective.id, item_id: item.id })}>Unlink</button>}
        {(objective.can_request || objective.can_review) && item.can_remove && <button className={secondary} disabled={busy}
          onClick={() => void update('remove_item', { id: objective.id, item_id: item.id })}>Remove checklist item</button>}
      </>}
    </div>
    {!complete && action && <form className="space-y-3" onSubmit={submit}>
      {action !== 'request' ? <>
        <label className="block font-medium">File version
          <select name="version_id" className={field} required value={versionId} onChange={(event) => setVersionId(event.target.value)}>
            <option value="">Choose a file</option>
            {matching.map((doc) => <option key={doc.version_id} value={doc.version_id}>{doc.filename} · v{doc.version_number}</option>)}
          </select>
        </label>
        {action === 'link' && item.metadata === 'expiry' && <Field label="Expiry date" name="expires_on" type="date" min={objective.period_end ?? objective.due_on ?? undefined} key={versionId} defaultValue={documents.find((doc) => doc.version_id === versionId)?.expires_on ?? item.expires_on ?? ''} required />}
      </> : <fieldset className="space-y-3" disabled={busy}>
        <Field name="title" label="Request title" defaultValue={item.name} maxLength={140} required />
        <div className="grid gap-3 sm:grid-cols-3">
          <Field name="deadline" label="Deadline" type="date" defaultValue={objective.due_on ?? ''} min="1900-01-01" max="9999-12-31" required />
          <RequestFormatField />
          <RequestPriorityField />
        </div>
        <label className="block font-medium">Instructions
          <textarea name="instructions" className={field} required maxLength={2000}
            defaultValue={'Please upload ' + item.name + ' for ' + objective.title + (reportingPeriod(objective) ? ' (' + reportingPeriod(objective) + ').' : '.')} />
        </label>
      </fieldset>}
      <button className={primary} disabled={busy}>{action === 'request' ? 'Send request' : 'Save link'}</button>
    </form>}
  </div>
}

function reportingPeriod(objective: Objective) {
  return objective.period_start && objective.period_end
    ? formatDate(objective.period_start) + ' – ' + formatDate(objective.period_end)
    : ''
}
