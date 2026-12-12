'use client'

import { useEffect, useRef, useState, type FormEvent } from 'react'
import { CalendarDays, FolderPlus } from 'lucide-react'
import { documentStatus, formatDate, portal, todayInNairobi, type DocumentRecord, type DocumentType, type Engagement } from '@/lib/portal'
import { Empty, Feedback, Field, Panel, Status, field, panel, primary, secondary } from './portal-ui'
import { DocumentRows } from './portal-views'

type ReferenceType = { id: string; name: string; section: string; is_active?: boolean }
type GroupFile = { version_id: string; document_id: string; filename: string }
type FileGroup = { id: string; name: string; engagement_id: string; revision: number; can_edit: boolean; files: GroupFile[] }
type Schedule = {
  id: string; name: string; engagement_id: string; entity_name: string; paused: boolean; can_manage: boolean
  cadence_months: number; lead_days: number; next_due_on: string; types: string[]
}
type Operations = { reference_types: ReferenceType[]; groups: FileGroup[]; schedules: Schedule[] }

const cadenceLabels = { 1: 'Monthly', 3: 'Quarterly', 6: 'Every six months', 12: 'Yearly' } as const

function useDocumentOperations(workspace: string) {
  const path = 'workspaces/' + workspace + '/document-operations'
  const [data, setData] = useState<Operations | null>(null)
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const [revision, setRevision] = useState(0)
  const writing = useRef(false)
  const retry = () => setRevision((value) => value + 1)

  useEffect(() => {
    const controller = new AbortController()
    setError('')
    void portal<Operations>(path, { signal: controller.signal }).then((value) => {
      if (!controller.signal.aborted) setData(value)
    }).catch((problem: Error) => {
      if (!controller.signal.aborted) setError(problem.message)
    })
    return () => controller.abort()
  }, [path, revision])

  async function change(operation: string, input: object) {
    if (writing.current) return false
    writing.current = true
    setBusy(true)
    setError('')
    try {
      await portal(path, { data: { operation, input } })
      retry()
      return true
    } catch (problem) {
      setError((problem as Error).message)
      return false
    } finally {
      writing.current = false
      setBusy(false)
    }
  }

  return { data, error, busy, change, retry }
}

function OperationFeedback({ error, loading, retry }: { error: string; loading: boolean; retry: () => void }) {
  return <>{error && <div className="space-y-2"><Feedback>{error}</Feedback>
    {loading && <button type="button" className={secondary} onClick={retry}>Retry</button>}
  </div>}
  {loading && !error && <p className="text-xs text-[#777770]" role="status">Loading document tools…</p>}</>
}

function matchesReferenceType(document: DocumentRecord, type: ReferenceType) {
  return document.document_type_id === type.id ||
    document.category?.trim().toLowerCase() === type.name.toLowerCase()
}

export function ClientFileLibrary({ workspace, engagements, documents, loading, onDocument }: {
  workspace: string; engagements: Engagement[]; documents: DocumentRecord[]; loading: boolean
  onDocument: (document: DocumentRecord) => void
}) {
  const { data, error, retry } = useDocumentOperations(workspace)
  const [engagement, setEngagement] = useState('')
  const [section, setSection] = useState('')
  const [type, setType] = useState('')
  const [query, setQuery] = useState('')
  const referenceTypes = data?.reference_types ?? []
  const types = referenceTypes.filter((item) => !section || item.section === section)
  const selectedType = types.find((item) => item.id === type)
  const sections = [...new Set(referenceTypes.map((item) => item.section))]
  const term = query.trim().toLowerCase()
  const filtered = documents.filter((document) =>
    (!engagement || document.scope.endsWith('/engagements/' + engagement)) &&
    (!term || [document.filename, document.client, document.category].some((value) => value?.toLowerCase().includes(term))) &&
    (selectedType ? matchesReferenceType(document, selectedType) : !section || types.some((item) => matchesReferenceType(document, item))))

  return <Panel title="Compliance files" detail={loading ? 'Loading client files…' : filtered.length + ' files'}>
    <div className="space-y-3 px-5 py-4">
      <OperationFeedback error={error} loading={!data} retry={retry} />
      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <Field label="Search compliance files" type="search" value={query} onChange={(event) => setQuery(event.target.value)} />
        <label className="text-xs font-medium">Engagement<select className={field} value={engagement} onChange={(event) => setEngagement(event.target.value)}>
          <option value="">All engagements</option>
          {engagements.map((item) => <option key={item.id} value={item.id}>{item.client_name} · {item.service_scope}</option>)}
        </select></label>
        <label className="text-xs font-medium">Compliance area<select className={field} value={section} disabled={!data}
          onChange={(event) => { setSection(event.target.value); setType('') }}>
          <option value="">All areas</option>
          {sections.map((name) => <option key={name}>{name}</option>)}
        </select></label>
        <label className="text-xs font-medium">Reference document type<select className={field} value={type} disabled={!data}
          onChange={(event) => setType(event.target.value)}>
          <option value="">All document types</option>
          {types.map((item) => <option key={item.id} value={item.id}>{item.name}{item.is_active === false && ' (inactive)'}</option>)}
        </select></label>
      </div>
    </div>
    {!loading && <DocumentRows documents={filtered} onSelect={onDocument} />}
  </Panel>
}

export function FirmFileGroups({ workspace, engagement, documents, onDocument }: {
  workspace: string; engagement: string; documents: DocumentRecord[]
  onDocument: (document: DocumentRecord, version?: string) => void
}) {
  const { data, error, busy, change, retry } = useDocumentOperations(workspace)
  const [opened, setOpened] = useState('')
  const [draft, setDraft] = useState<FileGroup | null>(null)
  const [query, setQuery] = useState('')
  const [name, setName] = useState('')
  const [versions, setVersions] = useState<string[]>([])
  const groups = data?.groups.filter((group) => group.engagement_id === engagement) ?? []
  const active = groups.find((group) => group.id === opened)
  const clean = documents.filter((item) => documentStatus(item) !== 'Unavailable')
  const currentVersions = new Set(clean.map((item) => item.version_id))
  const choices: GroupFile[] = [...(draft?.files.filter((item) => !currentVersions.has(item.version_id)) ?? []),
    ...clean.map((item) => ({ version_id: item.version_id, document_id: item.document_id, filename: item.filename }))]
  const term = query.trim().toLowerCase()
  const visible = choices.filter((item) => item.filename.toLowerCase().includes(term))

  function edit(group?: FileGroup) {
    setDraft(group ?? { id: crypto.randomUUID(), name: '', engagement_id: engagement, revision: 0, can_edit: true, files: [] })
    setName(group?.name ?? '')
    setVersions(group?.files.map((item) => item.version_id) ?? [])
    setQuery('')
  }

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!draft || !versions.length) return
    if (await change('save_group', { id: draft.id, engagement_id: engagement, name, version_ids: versions, revision: draft.revision })) {
      setOpened(draft.id)
      setDraft(null)
    }
  }

  return <Panel title="File groups" action={data && <button type="button" className={secondary} disabled={!clean.length || busy} onClick={() => edit()}>
    <FolderPlus size={15} /> New file group</button>}>
    <div className="space-y-4 p-5">
      <OperationFeedback error={error} loading={!data} retry={retry} />
      {data && groups.length === 0 && !draft && <p className="text-xs text-[#777770]">Group documents for this engagement, such as a quarterly filing pack.</p>}
      {groups.length > 0 && <label className="block text-xs font-medium">Saved file group
        <select className={field} value={opened} onChange={(event) => { setOpened(event.target.value); setDraft(null) }}>
          <option value="">Choose a group</option>
          {groups.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}
        </select>
      </label>}
      {active && !draft && <div className="space-y-2">
        {active.can_edit && <button type="button" className={secondary} onClick={() => edit(active)}>Edit group</button>}
        <ul className="divide-y divide-[#eeeeea]">
          {active.files.map((file) => {
            const document = documents.find((item) => item.document_id === file.document_id)
            return <li key={file.version_id} className="py-2 text-xs">{document
              ? <button type="button" className="font-semibold text-[#168708] underline" onClick={() => onDocument(document, file.version_id)}>{file.filename}</button>
              : file.filename}</li>
          })}
        </ul>
      </div>}
      {draft && <form className="space-y-3" onSubmit={save}>
        <Field label="Group name" placeholder="Q1 tax filings to KRA" value={name} onChange={(event) => setName(event.target.value)} maxLength={140} required />
        <Field label="Find files to group" type="search" value={query} onChange={(event) => setQuery(event.target.value)} />
        <fieldset disabled={busy} className={panel + ' max-h-56 space-y-2 overflow-y-auto p-3'}>
          <legend className="px-1 text-xs font-medium">Files ({versions.length} selected)</legend>
          {visible.map((item) => <label key={item.version_id} className="flex items-center gap-2 break-all text-xs">
            <input type="checkbox" checked={versions.includes(item.version_id)} disabled={!versions.includes(item.version_id) && versions.length >= 50}
              onChange={(event) => { const marked = event.target.checked; setVersions((current) => marked ? [...current, item.version_id] : current.filter((id) => id !== item.version_id)) }} />
            {item.filename}{!currentVersions.has(item.version_id) && ' (saved version)'}
          </label>)}
          {!visible.length && <p className="text-xs text-[#777770]">No matching files.</p>}
        </fieldset>
        <div className="flex gap-2">
          <button className={primary} disabled={busy || !versions.length}>Save group</button>
          <button type="button" className={secondary} onClick={() => setDraft(null)}>Cancel</button>
        </div>
      </form>}
    </div>
  </Panel>
}

export function FirmRequestSchedules({ workspace, engagement, engagements, documentTypes, onCreated }: {
  workspace: string; engagement?: string; engagements: Engagement[]; documentTypes: DocumentType[]; onCreated: () => void
}) {
  const { data, error, busy, change, retry } = useDocumentOperations(workspace)
  const [creating, setCreating] = useState(false)
  const [selectedEngagement, setSelectedEngagement] = useState('')
  const [selectedTypes, setSelectedTypes] = useState<string[]>([])
  const [query, setQuery] = useState('')
  const createAttempt = useRef<{ id: string; signature: string } | null>(null)
  const eligible = engagements.filter((item) => !engagement || item.id === engagement)
  const selected = eligible.find((item) => item.id === selectedEngagement) ?? eligible[0]
  const schedules = data?.schedules.filter((item) => !engagement || item.engagement_id === engagement) ?? []
  const visibleTypes = documentTypes.filter((item) => item.name.toLowerCase().includes(query.trim().toLowerCase()))

  async function create(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!selected || !selectedTypes.length) return
    const values = { ...Object.fromEntries(new FormData(event.currentTarget)), engagement_id: selected.id, type_ids: selectedTypes }
    const signature = JSON.stringify(values)
    if (createAttempt.current?.signature !== signature) createAttempt.current = { id: crypto.randomUUID(), signature }
    if (await change('create_schedule', { ...values, id: createAttempt.current.id })) {
      createAttempt.current = null
      setSelectedTypes([])
      setQuery('')
      setCreating(false)
      onCreated()
    }
  }

  async function toggle(schedule: Schedule) {
    if (await change(schedule.paused ? 'resume_schedule' : 'pause_schedule', { id: schedule.id })) onCreated()
  }

  return <Panel title="Recurring file requests" detail="Schedule one or more document types. Clients receive a separate request for each type."
    action={data && <button type="button" className={secondary} disabled={!eligible.length || !documentTypes.length || busy} onClick={() => setCreating(!creating)}>
      <CalendarDays size={15} /> {creating ? 'Close schedule' : 'New schedule'}</button>}>
    <div className="space-y-4 p-5">
      <OperationFeedback error={error} loading={!data} retry={retry} />
      {creating && selected && <form className="space-y-3" onSubmit={create}>
        <div className="grid gap-3 sm:grid-cols-2">
          <Field label="Schedule name" name="name" placeholder="Quarterly tax documents" maxLength={140} required />
          <label className="text-xs font-medium">Client engagement<select className={field} value={selected.id} onChange={(event) => setSelectedEngagement(event.target.value)}>
            {eligible.map((item) => <option key={item.id} value={item.id}>{item.client_name} · {item.service_scope}</option>)}
          </select></label>
          <label className="text-xs font-medium">Request recipient<select className={field} name="entity_id" key={selected.id} required>
            {selected.entities.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}
          </select></label>
          <label className="text-xs font-medium">Frequency<select className={field} name="cadence_months">
            {Object.entries(cadenceLabels).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
          </select></label>
          <Field label="First due date" name="first_due_on" type="date" min={todayInNairobi()} required />
          <Field label="Send this many days before the deadline" name="lead_days" type="number" min={0} max={31} defaultValue={7} required />
        </div>
        <label className="block text-xs font-medium">Client instructions
          <textarea className={field} name="instructions" rows={2} maxLength={2000} required />
        </label>
        <Field label="Find document types" type="search" value={query} onChange={(event) => setQuery(event.target.value)} />
        <fieldset disabled={busy} className={panel + ' max-h-56 space-y-2 overflow-y-auto p-3'}>
          <legend className="px-1 text-xs font-medium">Document types ({selectedTypes.length} selected)</legend>
          {visibleTypes.map((item) => <label key={item.id} className="flex items-center gap-2 text-xs">
            <input type="checkbox" checked={selectedTypes.includes(item.id)} disabled={!selectedTypes.includes(item.id) && selectedTypes.length >= 20}
              onChange={(event) => { const marked = event.target.checked; setSelectedTypes((current) => marked ? [...current, item.id] : current.filter((id) => id !== item.id)) }} />
            {item.name}
          </label>)}
          {!visibleTypes.length && <p className="text-xs text-[#777770]">No matching document types.</p>}
        </fieldset>
        <button className={primary} disabled={busy || !selectedTypes.length}>Save schedule</button>
      </form>}
      {data && schedules.length === 0 && !creating && <Empty>No recurring request schedules for this view.</Empty>}
      {schedules.length > 0 && <ul className="divide-y divide-[#eeeeea]">
        {schedules.map((schedule) => <li key={schedule.id} className="flex flex-wrap items-center gap-3 py-3 text-xs">
          <div className="min-w-40 flex-1">
            <p className="font-semibold">{schedule.name}</p>
            <p className="mt-1 text-[#777770]">{schedule.entity_name} · {cadenceLabels[schedule.cadence_months as keyof typeof cadenceLabels]}
              {!schedule.paused && ' · Next due ' + formatDate(schedule.next_due_on)}</p>
            <p className="mt-1 text-[#777770]">{schedule.types.join(' · ')}</p>
          </div>
          <Status label={schedule.paused ? 'Paused' : 'Active'} />
          {schedule.can_manage && <button type="button" className={secondary} disabled={busy} onClick={() => void toggle(schedule)}>
            {schedule.paused ? 'Resume' : 'Pause'}
          </button>}
        </li>)}
      </ul>}
    </div>
  </Panel>
}
