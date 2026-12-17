'use client'

import { useEffect, useId, useRef, useState, type FormEvent } from 'react'
import { Download, FileText, History, Send, UploadCloud } from 'lucide-react'
import {
  documentStatus, fileExtension, formatDate, formatTime, portal, PortalError, requestFileFormats, requestIsOverdue, requestStatus, saveBlob, todayInNairobi, uploadFile, validateUploadFile,
  type Comment, type DocumentRecord, type DocumentType, type Engagement, type Entity, type RequestRecord, type Timeline, type UploadTarget,
} from '@/lib/portal'
import { Empty, Feedback, Field, Status, Surface, field, primary, secondary } from './portal-ui'

function DocumentTypeFields({ types, initial, expiry, locked = false, collectExpiry = false }: {
  types: DocumentType[]; initial?: DocumentType; expiry?: string | null; locked?: boolean; collectExpiry?: boolean
}) {
  const [selected, setSelected] = useState(initial?.id ?? '')
  const options = initial && !types.some((type) => type.id === initial.id) ? [initial, ...types] : types
  const type = options.find((entry) => entry.id === selected)
  return <>
    {locked ? <div className="space-y-1 text-xs"><p className="font-medium">Document type</p><p>{type?.name}</p>
      <input name="selected_type" type="hidden" value={selected} /></div> :
      <label className="block text-xs font-medium">Document type
        <select name="selected_type" className={field} value={selected} onChange={(event) => setSelected(event.target.value)}>
          <option value="">Unclassified</option>
          {options.map((entry) => <option key={entry.id} value={entry.id}>{entry.name}{entry.firm_name ? ' · ' + entry.firm_name : ''}</option>)}
        </select>
      </label>}
    {collectExpiry && type?.metadata === 'expiry' && <Field key={type.id} name="expiry" label="Expiry date" type="date"
      defaultValue={type.id === initial?.id ? expiry ?? '' : ''} required />}
  </>
}

function existingType(item: Pick<DocumentRecord, 'document_type_id' | 'category' | 'type_metadata'>): DocumentType | undefined {
  if (item.document_type_id) return { id: item.document_type_id, name: item.category ?? 'Document type', metadata: item.type_metadata ?? 'none' }
}

function useMutation(onSaved?: () => void) {
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [status, setStatus] = useState<number>()
  const running = useRef(false)
  async function run<T>(work: () => Promise<T>, done?: (result: T) => void) {
    if (running.current) return
    running.current = true
    setBusy(true)
    setError('')
    setStatus(undefined)
    try {
      const result = await work()
      done?.(result)
      onSaved?.()
    } catch (error) {
      if (error instanceof PortalError) setStatus(error.status)
      setError(error instanceof Error ? error.message : 'The operation could not be saved.')
    } finally {
      setBusy(false)
      running.current = false
    }
  }
  return { busy, error, status, run }
}

function text(data: FormData, key: string) {
  return String(data.get(key) ?? '').trim()
}

export function UploadModal({ workspace, entities, types, request, replacement, replacementFormat, publishableKey, onClose, onSaved }: {
  workspace: string; entities: Entity[]; types: DocumentType[]; request?: RequestRecord; replacement?: DocumentRecord
  replacementFormat?: RequestRecord['file_format']
  publishableKey: string; onClose: () => void; onSaved: (partial?: boolean) => void
}) {
  const [files, setFiles] = useState<{ file: File; id: string }[]>([])
  const [completed, setCompleted] = useState<string[]>([])
  const [entityId, setEntityId] = useState(request?.entity_id ?? entities[0]?.id ?? '')
  const initialType = request && existingType(request)
  const retryTarget = useRef<UploadTarget | null>(null)
  const mutation = useMutation(() => onSaved())
  const reportingEnd = todayInNairobi()
  const locked = retryTarget.current !== null || mutation.busy
  const format = request?.file_format ?? replacementFormat
  const fileFormat = format ? requestFileFormats[format] : undefined
  const accept = (fileFormat?.extensions ?? Object.values(requestFileFormats).flatMap(({ extensions }) => extensions))
    .map((extension) => '.' + extension).join(',')

  function select(picked: File[]) {
    if (locked) return
    setFiles((replacement ? picked.slice(0, 1) : picked).map((file) => ({ file, id: crypto.randomUUID() })))
  }

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const values = new FormData(event.currentTarget)
    const target: UploadTarget = retryTarget.current ?? (replacement ? { previous_version_id: replacement.version_id } : {
      entity_id: request?.entity_id ?? text(values, 'entity'), reporting_start: text(values, 'reporting_start'),
      reporting_end: text(values, 'reporting_end'), category: request?.category ?? null,
      description: text(values, 'description'), linked_request_id: request?.id ?? null,
      selected_type: text(values, 'selected_type') || null, expiry: text(values, 'expiry') || null,
    })
    void mutation.run(async () => {
      if (!files.length) throw new Error('Choose at least one file.')
      const invalid = fileFormat && files.find(({ file }) => !fileFormat.extensions.includes(fileExtension(file.name)))
      if (invalid) throw new Error('Choose a ' + fileFormat.label + ' file for this request. Check ' + invalid.file.name + '.')
      for (const { file } of files) validateUploadFile(file)
      retryTarget.current = target
      let confirmed = false
      try {
        for (const { file, id } of files) {
          if (completed.includes(id)) continue
          await uploadFile(workspace, publishableKey, target, file, id)
          confirmed = true
          setCompleted((previous) => [...previous, id])
        }
      } catch (error) {
        if (confirmed) onSaved(true)
        throw error
      }
    }, onClose)
  }

  return <Surface title={replacement ? 'Upload new version' : 'Upload documents'}
    eyebrow={request?.title ?? replacement?.filename ?? 'Document intake'} onClose={() => { if (!mutation.busy) onClose() }}>
    <form className="space-y-4" onSubmit={submit}>
      <label onDragOver={(event) => event.preventDefault()} onDrop={(event) => { event.preventDefault(); select(Array.from(event.dataTransfer.files)) }}
        className="flex cursor-pointer flex-col items-center justify-center rounded-xl border border-dashed border-[#9bc995] bg-[#f6fbf5] px-5 py-8 text-center">
        <UploadCloud size={28} className="text-[#14a800]" /><span className="mt-3 text-sm font-semibold">Drag files here or browse</span>
        <span className="mt-1 text-[11px] text-[#85857d]">{fileFormat?.label ?? 'PDF, Word, Excel, CSV, JPG or PNG'} · Up to 50 MB</span>
        <input aria-label="Choose files" type="file" multiple={!replacement} accept={accept}
          className="mt-3 max-w-full text-xs" disabled={locked} onChange={(event) => select(Array.from(event.target.files ?? []))} />
      </label>
      {files.length > 0 && <ul className="space-y-1 text-xs">{files.map(({ id, file }) => <li key={id}>{file.name} {completed.includes(id) && '· Submitted'}</li>)}</ul>}
      {!replacement && <fieldset className="space-y-3" disabled={locked}>
        {request ? <p className="text-xs">Entity · {request.entity_name}</p> : <label className="block text-xs font-medium">Entity
          <select name="entity" className={field} required value={entityId} onChange={(event) => setEntityId(event.target.value)}>{entities.map((entity) => <option key={entity.id} value={entity.id}>{entity.name}</option>)}</select>
        </label>}
        <DocumentTypeFields key={entityId} types={types.filter((type) => type.entity_ids?.includes(entityId))}
          initial={initialType} locked={!!initialType} collectExpiry />
        <div className="grid gap-3 sm:grid-cols-2"><Field label="Reporting period start" name="reporting_start" type="date" required defaultValue={request?.workspace_period_start ?? reportingEnd.slice(0, 8) + '01'} />
          <Field label="Reporting period end" name="reporting_end" type="date" required defaultValue={request?.workspace_period_end ?? reportingEnd} /></div>
        <label className="block text-xs font-medium">Description<textarea name="description" rows={3} className={field} maxLength={2000} /></label>
      </fieldset>}
      <Feedback>{mutation.error}</Feedback>
      <div className="flex justify-end gap-2"><button type="button" className={secondary} disabled={mutation.busy} onClick={onClose}>Cancel</button>
        <button type="submit" className={primary} disabled={mutation.busy || !files.length}>{mutation.busy ? 'Uploading…' : 'Upload & submit'}</button></div>
    </form>
  </Surface>
}

export function RequestFormatField() {
  return <label className="block text-xs font-medium">Accepted file format
    <select name="file_format" className={field}>
      <option value="">Any supported format</option>
      {Object.entries(requestFileFormats).map(([value, { label }]) => <option key={value} value={value}>{label}</option>)}
    </select>
  </label>
}

export function RequestPriorityField({ priority = 'medium' }: { priority?: RequestRecord['priority'] }) {
  return <label className="block text-xs font-medium">Priority
    <select name="priority" className={field} defaultValue={priority}>
      <option value="low">Low</option><option value="medium">Medium</option><option value="high">High</option>
    </select>
  </label>
}

export function RequestModal({ workspace, engagements, initialEngagementId, types, onClose, onSaved }: {
  workspace: string; engagements: Engagement[]; initialEngagementId: string; types: DocumentType[]; onClose: () => void
  onSaved: (requestId: string, engagement: Engagement) => void
}) {
  const [engagementId, setEngagementId] = useState(initialEngagementId)
  const [entityId, setEntityId] = useState('')
  const recipientFieldId = useId()
  const engagement = engagements.find((item) => item.id === engagementId)
  const entity = engagement?.entities.length === 1 ? engagement.entities[0] : engagement?.entities.find((item) => item.id === entityId)
  const clientOptions = [...engagements].sort((a, b) => a.client_name.localeCompare(b.client_name) || a.service_scope.localeCompare(b.service_scope))
  const retry = useRef<{ id: string; values: string } | null>(null)
  const mutation = useMutation()
  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!engagement || !entity) return
    const values = new FormData(event.currentTarget)
    const payload = {
      entity_id: entity.id, title: text(values, 'title'),
      selected_type: text(values, 'selected_type') || null, instructions: text(values, 'instructions'), deadline: text(values, 'deadline'),
      priority: text(values, 'priority'), repeat_monthly: values.has('repeat_monthly'), file_format: text(values, 'file_format') || null,
    }
    const serialized = JSON.stringify([engagement.id, payload])
    if (retry.current?.values !== serialized) retry.current = { id: crypto.randomUUID(), values: serialized }
    const request_id = retry.current.id
    void mutation.run(() => {
      if (!payload.title || !payload.instructions) throw new Error('Enter a request title and instructions.')
      return portal('workspaces/' + workspace + '/engagements/' + engagement.id + '/documents/requests', { data: { ...payload, request_id } })
    }, () => onSaved(request_id, engagement))
  }
  return <Surface title="Create document request" eyebrow="New client request" onClose={() => { if (!mutation.busy) onClose() }}>
    <form className="space-y-4" onSubmit={submit}>
      <fieldset className="space-y-4" disabled={mutation.busy}>
        <div className="grid gap-3 sm:grid-cols-2">
          <div>
            <label htmlFor={recipientFieldId + '-client'} className="block text-xs font-medium">Client</label>
            <select id={recipientFieldId + '-client'} className={field} required value={engagement?.id ?? ''} onChange={(event) => {
              setEngagementId(event.target.value)
              setEntityId('')
            }}>
              <option value="" disabled>Choose a client</option>
              {clientOptions.map((item) => <option key={item.id} value={item.id}>{item.client_name} · {item.service_scope}</option>)}
            </select>
          </div>
          <div>
            <label htmlFor={recipientFieldId + '-entity'} className="block text-xs font-medium">Entity</label>
            <select id={recipientFieldId + '-entity'} className={field} required disabled={!engagement}
              value={entity?.id ?? ''} onChange={(event) => setEntityId(event.target.value)}>
              <option value="" disabled>{engagement ? 'Choose an entity' : 'Choose a client first'}</option>
              {engagement?.entities.map((entity) => <option key={entity.id} value={entity.id}>{entity.name}</option>)}
            </select>
          </div>
        </div>
        <Field name="title" label="Request title" placeholder="Monthly accounting documents" maxLength={140} required />
        <div className="grid gap-3 sm:grid-cols-2">
          <DocumentTypeFields types={types} />
          <RequestFormatField />
        </div>
        <div className="grid gap-3 sm:grid-cols-2">
          <Field name="deadline" type="date" label="Deadline" min="1900-01-01" max="9999-12-31" required />
          <RequestPriorityField />
        </div>
        <label className="block text-xs font-medium">Instructions<textarea name="instructions" required maxLength={2000} rows={3} className={field}
          placeholder="Specify which files you need and the reporting period they should cover." /></label>
        <label className="flex items-center gap-2 text-xs"><input type="checkbox" name="repeat_monthly" className="accent-[#14a800]" /> Repeat monthly</label>
      </fieldset>
      <Feedback>{mutation.error}</Feedback>
      <div className="flex flex-wrap items-center justify-end gap-2">
        {engagement && entity && <p className="mr-auto min-w-0 break-words text-xs text-[#62625d]">Recipient <strong>{engagement.client_name} · {entity.name}</strong></p>}
        <button className={secondary} type="button" disabled={mutation.busy} onClick={onClose}>Cancel</button>
        <button className={primary} disabled={mutation.busy || !entity}>{mutation.busy ? 'Creating…' : 'Create request'}</button>
      </div>
    </form>
  </Surface>
}

function Conversation({ comments, canReply, onSend }: { comments: Comment[]; canReply: boolean; onSend: (message: string, id: string) => Promise<void> }) {
  const [message, setMessage] = useState('')
  const commentId = useRef('')
  const mutation = useMutation(() => { setMessage(''); commentId.current = '' })
  return <section className="space-y-3">
    <h3 className="text-sm font-semibold">Conversation</h3>
    {comments.length === 0 && <p className="text-xs text-[#85857d]">No replies yet.</p>}
    {comments.map((comment) => <div key={comment.id} className="rounded-lg bg-[#f3f7f1] p-3 text-xs">
      <p className="text-[11px] font-semibold text-[#356d2f]">{comment.mine ? 'You' : comment.author_side === 'client' ? 'Client' : 'Accounting team'} · {formatTime(comment.created_at)}</p>
      <p className="mt-1 whitespace-pre-wrap break-words">{comment.message}</p>
    </div>)}
    {canReply && <form className="flex items-end gap-2" onSubmit={(event) => {
      event.preventDefault()
      if (!message.trim()) return
      commentId.current ||= crypto.randomUUID()
      void mutation.run(() => onSend(message.trim(), commentId.current))
    }}>
      <textarea aria-label="Write a reply" placeholder="Write a reply…" className={field} value={message} maxLength={2000}
        onChange={(event) => { setMessage(event.target.value); commentId.current = '' }} disabled={mutation.busy} rows={2} required />
      <button aria-label="Send reply" className={primary} disabled={mutation.busy || !message.trim()}><Send size={16} /></button>
    </form>}
    <Feedback>{mutation.error}</Feedback>
  </section>
}

type RequestDetails = Pick<RequestRecord, 'title' | 'instructions' | 'due_on' | 'priority'> & { edit_version: number }

function RequestEditForm({ request, path, onCancel, onClose, onSaved, onReload }: {
  request: RequestRecord; path: string; onCancel: () => void; onClose: () => void
  onSaved: (details: RequestDetails) => void; onReload: () => void
}) {
  const [original] = useState(request)
  const mutation = useMutation()

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const values = new FormData(event.currentTarget)
    const title = text(values, 'title')
    const instructions = text(values, 'instructions')
    void mutation.run(() => {
      if (!title || !instructions) throw new Error('Enter a request title and instructions.')
      return portal<RequestDetails>(path, { method: 'PUT', data: {
        title, instructions, deadline: text(values, 'deadline') || null,
        priority: text(values, 'priority'), expected_version: original.edit_version ?? 0,
      } })
    }, onSaved)
  }

  return <Surface drawer title="Edit request" eyebrow="Document request" onClose={() => { if (!mutation.busy) onClose() }}>
    <p className="text-xs text-[#62625d]">{original.client_name} · {original.entity_name}</p>
    <form onSubmit={submit} className="space-y-4">
      <fieldset disabled={mutation.busy} className="space-y-4">
        <Field name="title" label="Request title" defaultValue={original.title} maxLength={140} required />
        <div className="grid gap-3 sm:grid-cols-2">
          <Field name="deadline" type="date" label="Deadline" defaultValue={original.due_on ?? ''} min="1900-01-01" max="9999-12-31"
            required={original.repeat_monthly} aria-describedby={original.repeat_monthly ? 'request-deadline-note' : undefined} />
          <RequestPriorityField priority={original.priority} />
        </div>
        {original.repeat_monthly && <p id="request-deadline-note" className="text-xs text-[#62625d]">The deadline applies to this request. Future requests keep their monthly schedule.</p>}
        <label className="block text-xs font-medium">Instructions<textarea name="instructions" defaultValue={original.instructions}
          required maxLength={2000} rows={4} className={field} /></label>
      </fieldset>
      <Feedback>{mutation.error}</Feedback>
      <div className="flex flex-wrap justify-end gap-2">
        {mutation.status === 409 && <button type="button" className={secondary} onClick={onReload}>Discard draft and refresh</button>}
        <button type="button" className={secondary} onClick={onCancel} disabled={mutation.busy}>Cancel</button>
        <button className={primary} disabled={mutation.busy}>{mutation.busy ? 'Saving…' : 'Save changes'}</button>
      </div>
    </form>
  </Surface>
}

export function RequestDrawer({ request: loadedRequest, isClient, canUpload, onClose, onSaved, onReload, onUpload, onDocument }: {
  request: RequestRecord; isClient: boolean; canUpload: boolean; onClose: () => void; onSaved: () => void
  onReload: () => void; onUpload: () => void; onDocument: (id: string) => void
}) {
  const [editing, setEditing] = useState(false)
  const [saved, setSaved] = useState<RequestDetails>()
  const request = saved && saved.edit_version > (loadedRequest.edit_version ?? 0) ? { ...loadedRequest, ...saved } : loadedRequest
  const mutation = useMutation(onSaved)
  const path = request.scope + '/documents/requests/' + request.id
  const today = todayInNairobi()
  const status = requestStatus(request, today)
  if (editing) return <RequestEditForm request={request} path={path} onClose={onClose} onCancel={() => setEditing(false)}
    onReload={() => { setEditing(false); onReload() }}
    onSaved={(details) => { setSaved(details); setEditing(false); onSaved() }} />

  return <Surface drawer title={request.title} eyebrow="Document request" onClose={onClose}>
    <div className="flex flex-wrap items-center gap-2 text-xs"><Status label={status} />
      {status === 'In progress' && requestIsOverdue(request, today) && <Status label="Overdue" />}
      <span className="capitalize">{request.priority} priority</span>{(request.repeat_monthly || request.series_request_id) && <Status label="Monthly" />}</div>
    <p className="text-xs text-[#777770]">{request.client_name} · {request.entity_name} · Due {formatDate(request.due_on)}</p>
    {(request.category || request.file_format) && <dl className="space-y-1 text-xs">
      {request.category && <div className="flex gap-2"><dt className="font-medium">Document type</dt><dd>{request.category}</dd></div>}
      {request.file_format && <div className="flex gap-2"><dt className="font-medium">Accepted file format</dt><dd>{requestFileFormats[request.file_format].label}</dd></div>}
    </dl>}
    <p className="whitespace-pre-wrap break-words rounded-lg bg-[#f7f7f4] p-3 text-xs">{request.instructions}</p>
    <section className="space-y-2"><h3 className="text-sm font-semibold">Attached documents</h3>
      {!request.files.length && <p className="text-xs text-[#85857d]">No files attached.</p>}
      {request.files.map((file) => <button className={secondary + ' w-full justify-start'} key={file.id} onClick={() => onDocument(file.id)}>
        <FileText size={15} /><span className="truncate">{file.filename}</span>
      </button>)}
      {canUpload && !request.completed_at && <button className={primary} onClick={onUpload}><UploadCloud size={15} /> Upload response</button>}
    </section>
    <Conversation comments={request.comments} canReply={!request.completed_at} onSend={async (message, comment_id) => {
      await portal(path + '/comments', { data: { message, comment_id } })
      onSaved()
    }} />
    {!isClient && request.can_manage !== false && !request.completed_at && <div className="flex flex-wrap gap-2">
      <button className={secondary} disabled={mutation.busy} onClick={() => setEditing(true)}>Edit request</button>
      <button className={primary} disabled={mutation.busy}
        onClick={() => void mutation.run(() => portal(path + '/complete', { data: {} }))}>Complete request</button>
    </div>}
    {!isClient && request.can_manage !== false && !request.series_request_id && request.due_on && <button className={secondary} disabled={mutation.busy}
      onClick={() => void mutation.run(() => portal(path + '/repeat', { data: { enabled: !request.repeat_monthly } }))}>
      {request.repeat_monthly ? 'Stop monthly repeat' : 'Repeat monthly'}
    </button>}
    <Feedback>{mutation.error}</Feedback>
  </Surface>
}

export function DocumentDrawer({ doc, recordedVersion, types, onClose, onSaved, onReplace, canReplace }: {
  doc: DocumentRecord; recordedVersion?: string; types: DocumentType[]; onClose: () => void; onSaved: () => void; onReplace: () => void; canReplace: boolean
}) {
  const [timeline, setTimeline] = useState<Timeline | null>(null)
  const [loadError, setLoadError] = useState('')
  const [editing, setEditing] = useState(false)
  const [reviewing, setReviewing] = useState<'approved' | 'rejected' | null>(null)
  const [acceptedVersion, setAcceptedVersion] = useState<string>()
  const acceptanceNote = useRef<HTMLTextAreaElement>(null)
  const [revision, setRevision] = useState(0)
  const [downloading, setDownloading] = useState(false)
  const mutation = useMutation(() => { setRevision((value) => value + 1); onSaved() })
  const path = doc.scope + '/documents/'
  const details = path + doc.document_id
  const firmId = doc.scope.includes('/engagements/') ? doc.scope.split('/')[1] : ''
  const accepted = acceptedVersion === doc.version_id
  const canApprove = !accepted && (doc.can_approve ?? doc.can_review)
  const canReject = !accepted && doc.can_review
  const workspaceEvents = [...(timeline?.workspace_events ?? []), ...(timeline?.workspace_submissions ?? [])]
    .sort((a, b) => b.at.localeCompare(a.at))
  const workspaceActions = { linked: 'Linked to', unlinked: 'Removed from', used: 'Used to complete', recorded_output: 'Recorded as output for', submitted: 'Submitted for' }
  useEffect(() => {
    const controller = new AbortController()
    portal<Timeline>(details + '/timeline', { signal: controller.signal }).then((value) => {
      setTimeline(value); setLoadError('')
    }).catch((error: Error) => { if (!controller.signal.aborted) setLoadError(error.message) })
    return () => controller.abort()
  }, [details, revision, doc.version_id])

  async function download(id: string, filename: string) {
    if (downloading) return
    setDownloading(true)
    try {
      const result = await portal<{ url: string } | Blob>(path + id + '/download')
      if (result instanceof Blob) saveBlob(result, filename)
      else {
        const link = document.createElement('a')
        link.href = result.url
        link.referrerPolicy = 'no-referrer'
        link.click()
      }
    } catch (error) {
      setLoadError((error as Error).message)
    } finally {
      setDownloading(false)
    }
  }

  if (recordedVersion) {
    const version = timeline?.versions.find((entry) => entry.id === recordedVersion)
    return <Surface drawer title={version?.filename ?? 'Recorded document'} eyebrow="Checklist evidence" onClose={onClose}>
      <Feedback>{loadError}</Feedback>
      {version ? <><p>Version {version.number} · {formatTime(version.uploaded_at)}</p>
        <p className="text-xs">{version.decision ?? 'Awaiting review'} {version.reviewed_by && ' · ' + version.reviewed_by}</p>
        {version.scan_status === 'clean' && <button className={secondary} disabled={downloading} onClick={() => void download(version.id, version.filename)}>Download this version</button>}
      </> : !loadError && <Empty>{timeline ? 'This version is unavailable.' : 'Loading recorded version…'}</Empty>}
    </Surface>
  }
  return <Surface drawer title={doc.filename} eyebrow="Document details" onClose={onClose}>
    <div className="flex min-h-32 flex-col items-center justify-center gap-2 rounded-xl border border-[#e8e8e3] bg-[#f7f7f4] p-4">
      <FileText size={38} className="text-[#8ba387]" /><Status label={documentStatus(accepted ? { ...doc, decision: 'approved' } : doc)} />
      {doc.scan_status === 'clean' && <button className={secondary} disabled={downloading}
        onClick={() => void download(doc.version_id, doc.filename)}><Download size={15} /> Download</button>}
    </div>
    <div className="flex flex-wrap gap-2">
      {canApprove && (firmId ? <button className={primary} disabled={mutation.busy} onClick={() => {
        const reason = acceptanceNote.current?.value.trim() || null
        void mutation.run(() => portal(path + doc.version_id + '/review', { data: { decision: 'approved', reason } }),
          () => { setAcceptedVersion(doc.version_id); setReviewing(null) })
      }}>Accept document</button> : <button className={primary} disabled={mutation.busy} onClick={() => setReviewing('approved')}>Approve document</button>)}
      {canReject && <button className={secondary} disabled={mutation.busy} onClick={() => setReviewing('rejected')}>Request changes</button>}
      {canReplace && <button className={secondary} onClick={onReplace}>Upload new version</button>}
      {timeline?.can_edit && <button className={secondary} onClick={() => setEditing(!editing)}>{editing ? 'Cancel edit' : 'Edit details'}</button>}
    </div>
    {firmId && canApprove && reviewing !== 'rejected' && <details key={doc.version_id} className="text-xs">
      <summary className="cursor-pointer font-medium">Add an acceptance note</summary>
      <textarea ref={acceptanceNote} className={field} aria-label="Acceptance note" maxLength={1000} disabled={mutation.busy} />
    </details>}
    {reviewing && <form className="space-y-2" onSubmit={(event) => {
      event.preventDefault()
      const reason = text(new FormData(event.currentTarget), 'reason')
      void mutation.run(() => portal(path + doc.version_id + '/review', { data: { decision: reviewing, reason: reason || null } }),
        () => setReviewing(null))
    }}>
      <label className="block text-xs font-medium">Review note<textarea name="reason" className={field} required={reviewing === 'rejected'} maxLength={1000} /></label>
      <button className={primary} disabled={mutation.busy}>Save review</button>
    </form>}
    {editing ? <form className="space-y-3" onSubmit={(event) => {
      event.preventDefault()
      const values = new FormData(event.currentTarget)
      void mutation.run(() => portal(details + '/metadata', { data: {
        category: doc.document_type_id ? null : doc.category, description: text(values, 'description'),
        selected_type: text(values, 'selected_type') || null, expiry: text(values, 'expiry') || null, change_type: true,
        reporting_start: text(values, 'reporting_start'), reporting_end: text(values, 'reporting_end'),
      } }), () => setEditing(false))
    }}>
      <DocumentTypeFields types={types.filter((type) => type.entity_ids?.includes(doc.entity_id))}
        initial={existingType(doc)} expiry={doc.expires_on} locked={!!doc.type_locked} collectExpiry />
      {!doc.document_type_id && doc.category && <p className="text-xs text-[#777770]">Existing category · {doc.category}</p>}
      <label className="block text-xs font-medium">Description<textarea name="description" className={field} maxLength={2000} defaultValue={doc.description ?? ''} /></label>
      <div className="grid gap-3 sm:grid-cols-2"><Field name="reporting_start" label="Reporting period start" type="date" required defaultValue={doc.period_start} />
        <Field name="reporting_end" label="Reporting period end" type="date" required defaultValue={doc.period_end} /></div>
      <button className={primary} disabled={mutation.busy}>Save details</button>
    </form> : <dl className="grid grid-cols-2 gap-4 rounded-lg border border-[#eeeeea] p-4">
      {[['Client', doc.client], ['Entity', doc.entity_name], ['Document type', doc.category ?? 'Unclassified'], ['Expiry date', doc.expires_on ? formatDate(doc.expires_on) : ''],
        ['Period', formatDate(doc.period_start) + ' – ' + formatDate(doc.period_end)], ['Description', doc.description ?? '']].map(([label, value]) => <div key={label}>
        <dt className="text-[10px] uppercase tracking-wider text-[#777770]">{label}</dt><dd className="mt-1 break-words text-xs">{value || '—'}</dd>
      </div>)}
    </dl>}
    <Feedback>{mutation.error || loadError}</Feedback>
    <section className="space-y-2"><h3 className="text-sm font-semibold">Document timeline</h3>
      {!timeline && !loadError && <Empty>Loading timeline…</Empty>}
      {timeline?.versions.map((version) => <div key={version.id} className="rounded-lg bg-[#f7f7f4] p-3 text-xs">
        <div className="flex items-center gap-2"><History size={15} /><strong>Version {version.number}</strong>
          {version.id === doc.version_id && <Status label="Current" />}
          {version.scan_status === 'clean' && <button className="ml-auto text-[#168708]" disabled={downloading}
            onClick={() => void download(version.id, version.filename)} aria-label={'Download version ' + version.number}><Download size={15} /></button>}
        </div>
        <p className="mt-1">{version.filename} · Uploaded {formatTime(version.uploaded_at)}{version.uploaded_by && ' by ' + version.uploaded_by}</p>
        {version.reviewed_at && <p className="mt-1">Reviewed {formatTime(version.reviewed_at)}{version.reviewed_by && ' by ' + version.reviewed_by} · {version.decision}</p>}
        {version.reason && <p className="mt-1 whitespace-pre-wrap">{version.reason}</p>}
      </div>)}
      {workspaceEvents.map((event) => <div className="rounded-lg bg-[#f7f7f4] p-3 text-xs" key={event.id}>
        <p>Version {event.version} · {workspaceActions[event.action]} {firmId ? <a className="font-semibold text-[#168708]"
          href={'/?' + new URLSearchParams({ view: 'workspaces', objective: event.workspace_id, firm: firmId, engagement: doc.scope.split('/')[3] })}>{event.workspace_title}</a> : event.workspace_title}</p>
        <p className="mt-1 text-[#777770]">{event.item} · {formatTime(event.at)}{event.actor && ' · ' + event.actor}</p>
      </div>)}
      {timeline?.edits.map((edit, index) => <p className="rounded-lg bg-[#f7f7f4] p-3 text-xs" key={edit + index}>Details edited · {formatTime(edit)}</p>)}
    </section>
    {timeline && <Conversation comments={timeline.comments} canReply onSend={async (message, comment_id) => {
      await portal(details + '/comments', { data: { message, comment_id } })
      setRevision((value) => value + 1)
    }} />}
  </Surface>
}
