export type WorkspaceRole = 'client_owner' | 'client_accountant' | 'client_admin_it' | 'firm_partner_owner' | 'firm_admin_it'
export type Workspace = { id: string; name: string; kind: 'firm' | 'client'; roles: WorkspaceRole[] }
export type Entity = { id: string; name: string; can_create?: boolean }
export type Engagement = { id: string; client_id: string; client_name: string; service_scope: string; can_review_documents: boolean; entities: Entity[] }
export type Navigation = Workspace & { entities: Entity[]; engagements: Engagement[] }
export type Identity = { email: string; fullName: string; publishableKey: string; workspaces: Workspace[]; platformAdmin: boolean }

export const roleNames: Record<WorkspaceRole, string> = {
  client_owner: 'Accounting & Finance Team',
  client_accountant: 'Client Accountant',
  client_admin_it: 'Client Admin / IT',
  firm_partner_owner: 'Firm Partner / Owner',
  firm_admin_it: 'Firm Admin / IT',
}

export class PortalError extends Error {
  constructor(message: string, readonly status: number) {
    super(message)
  }
}

export async function portal<T>(path: string, options: { method?: 'PUT'; data?: object; signal?: AbortSignal } = {}): Promise<T> {
  const response = await fetch('/api/portal/' + path, {
    method: options.method ?? (options.data ? 'POST' : 'GET'),
    cache: 'no-store',
    signal: options.signal,
    ...(options.data ? { headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(options.data) } : {}),
  })
  if (!response.ok) {
    const result = await response.json().catch(() => null)
    throw new PortalError(result?.error ?? 'The backend is temporarily unavailable.', response.status)
  }
  if (response.status === 204) return undefined as T
  if (response.headers.get('content-disposition')) return await response.blob() as T
  if (!response.headers.get('content-type')?.includes('application/json')) return undefined as T
  return await response.json()
}

export async function readIdentity(signal?: AbortSignal): Promise<Identity> {
  const user = await portal<Pick<Identity, 'email' | 'fullName' | 'publishableKey'>>('session', { signal })
  const [access, platformAdmin] = await Promise.all([
    portal<{ workspaces: Workspace[] }>('workspaces', { signal }),
    portal<boolean>('access-admin/status', { signal }),
  ])
  return { ...user, ...access, platformAdmin }
}

export type DocumentType = {
  id: string; name: string; metadata: 'none' | 'period' | 'expiry'; firm_name?: string | null; entity_ids?: string[] | null
}

export type DocumentVersion = {
  document_id: string
  version_id: string
  version_number: number
  is_current: boolean
  entity_id: string
  entity_name: string
  period_start: string
  period_end: string
  filename: string
  uploaded_at: string
  scan_status: string
  category: string | null
  description: string | null
  size_bytes: number | null
  decision: 'approved' | 'rejected' | null
  firm_accepted?: boolean | null
  reason: string | null
  reviewed_at: string | null
  can_review: boolean
  can_approve?: boolean | null
  document_type_id?: string | null
  type_metadata?: DocumentType['metadata'] | null
  expires_on?: string | null
  type_locked?: boolean | null
}

export type DocumentRecord = DocumentVersion & { key: string; scope: string; client: string }
export type Comment = { id: string; author_side: 'client' | 'firm'; message: string; created_at: string; mine?: boolean; author_name?: string | null; attachment?: { document_id: string; filename: string; version_id?: string } | null }
export type RequestRecord = {
  id: string
  scope: string
  title: string
  client_name: string
  entity_id: string
  entity_name: string
  firm_name: string
  category: string | null
  due_on: string | null
  document_type_id?: string | null
  type_metadata?: DocumentType['metadata'] | null
  file_format?: keyof typeof requestFileFormats | null
  workspace_period_start?: string | null
  workspace_period_end?: string | null
  priority: 'high' | 'medium' | 'low'
  edit_version?: number
  repeat_monthly: boolean
  can_manage?: boolean
  series_request_id?: string | null
  instructions: string
  created_at: string
  completed_at: string | null
  comments: Comment[]
  files: { id: string; filename: string }[]
}

export type WorkItem = {
  id: string
  title: string
  kind: 'obligation' | 'document_request' | 'objective' | 'audit' | 'audit_procedure' | 'action' | 'tax'
  client_name: string
  due_on: string | null
  state: 'completed' | 'overdue' | 'today' | 'upcoming' | 'unscheduled'
  action_label: string
  engagement_id: string | null
  paye: boolean
}

export type Work = {
  today: string
  month: string
  items: WorkItem[]
  total: number
  days: Record<string, number>
  counts: Record<'active' | 'completed' | 'overdue' | 'today' | 'upcoming' | 'unscheduled', number>
  engagement_counts?: Record<string, { active: number; overdue: number }>
  portfolio?: { client_id: string; client_name: string; active: number; overdue: number; completed: number }[]
}
export type WorkspaceData = {
  loading?: boolean
  loadErrors: string[]
  navigation: Navigation
  documents: DocumentRecord[]
  requests: RequestRecord[]
  uploadEntities: Entity[]
  requestEngagements: Engagement[]
  documentTypes: DocumentType[]
  work: Work | null
}

export type Timeline = {
  can_edit: boolean
  versions: {
    id: string; number: number; filename: string; uploaded_at: string; scan_status: string
    reviewed_at: string | null; decision: string | null; reason: string | null
    uploaded_by?: string | null; reviewed_by?: string | null
  }[]
  comments: Comment[]
  edits: string[]
  workspace_submissions?: Timeline['workspace_events']
  workspace_events?: {
    id: string; workspace_id: string; workspace_title: string; action: 'linked' | 'unlinked' | 'used' | 'recorded_output' | 'submitted'
    at: string; actor: string | null; version: number; item: string
  }[]
}

export async function readWorkspace(workspace: Workspace, signal: AbortSignal, previous?: WorkspaceData | null, onProgress?: (data: WorkspaceData) => void): Promise<WorkspaceData> {
  const root = 'workspaces/' + workspace.id
  const navigation = await portal<Navigation>(root, { signal })
  const isClient = workspace.kind === 'client'
  const clientContent = navigation.roles.some((role) => role === 'client_owner' || role === 'client_accountant')
  const operational = clientContent || navigation.roles.includes('firm_partner_owner')
  const scopes: { path: string; client: string; engagement?: Engagement }[] = isClient
    ? clientContent ? [{ path: root, client: navigation.name }] : []
    : navigation.engagements.map((engagement) => ({
      path: root + '/engagements/' + engagement.id, client: engagement.client_name, engagement,
    }))

  const loadErrors: string[] = []
  async function section<T>(label: string, request: Promise<T>, empty: T, cached?: T): Promise<T> {
    try {
      return await request
    } catch (error) {
      if (signal.aborted || error instanceof PortalError && error.status === 401) throw error
      loadErrors.push(label)
      if (error instanceof PortalError && [403, 404].includes(error.status)) return empty
      return cached ?? empty
    }
  }
  const documentScopes = scopes.filter(({ engagement }) => !engagement || engagement.can_review_documents)
  const scopedDocuments = new Set(documentScopes.map(({ path }) => path))
  const scopedRequests = new Set(scopes.map(({ path }) => path))
  const cachedDocs = previous?.documents.filter((doc) => scopedDocuments.has(doc.scope)) ?? []
  const cachedRequests = previous?.requests.filter((request) => scopedRequests.has(request.scope)) ?? []
  let data: WorkspaceData = {
    navigation, documents: cachedDocs, requests: cachedRequests, loadErrors: [], loading: true,
    requestEngagements: [], uploadEntities: [], work: operational ? previous?.work ?? null : null,
    documentTypes: previous?.documentTypes ?? [],
  }
  function update(patch: Partial<WorkspaceData>) {
    data = { ...data, ...patch, loadErrors: [...loadErrors] }
    if (!isClient && !signal.aborted) onProgress?.(data)
  }
  update({})
  const loads = [
    ...documentScopes.map(({ path, client }) => section('Documents · ' + client, readDocuments(path, signal), [], cachedDocs.filter((doc) => doc.scope === path))
      .then((versions) => {
        const documents = versions.map((doc) => ({ ...doc, key: path + '/' + doc.document_id, scope: path, client }))
        update({ documents: [...data.documents.filter((doc) => doc.scope !== path), ...documents]
          .sort((a, b) => b.uploaded_at.localeCompare(a.uploaded_at)) })
      })),
    ...scopes.map(({ path, client, engagement }) => section('Requests · ' + client,
      portal<{ requests: Omit<RequestRecord, 'scope'>[]; entities: Entity[] }>(path + '/documents/requests', { signal }),
      { requests: [], entities: [] }, { requests: cachedRequests.filter((request) => request.scope === path), entities: [] })
      .then(({ requests, entities }) => {
        const records = requests.map((request) => ({ ...request, scope: path, files: request.files ?? [] }))
        update({ requests: [...data.requests.filter((request) => request.scope !== path), ...records]
          .sort((a, b) => b.created_at.localeCompare(a.created_at)),
          requestEngagements: engagement && entities.length ? [...data.requestEngagements, { ...engagement, entities }] : data.requestEngagements })
      })),
  ]
  if (operational) loads.push(section('Tasks', portal<Work>(root + '/work', { signal }), null, previous?.work)
    .then((work) => update({ work })))
  if (clientContent) loads.push(section('Upload permissions', portal<Entity[]>(root + '/documents/upload-entities', { signal }), [])
    .then((uploadEntities) => update({ uploadEntities })))
  if (clientContent || !isClient) loads.push(section('Document types', portal<DocumentType[]>(root + '/documents/types', { signal }), [], previous?.documentTypes)
    .then((documentTypes) => update({ documentTypes })))
  await Promise.all(loads)
  return { ...data, loading: false }
}

async function readDocuments(path: string, signal: AbortSignal) {
  const result: DocumentVersion[] = []
  for (let offset = 0; ; offset += 30) {
    const page = await portal<{ items: DocumentVersion[]; has_more: boolean }>(
      path + '/documents?page_offset=' + offset, { signal },
    )
    result.push(...page.items.filter((item) => item.is_current))
    if (!page.has_more) return result
  }
}

export function documentStatus(document: Pick<DocumentVersion, 'scan_status' | 'decision' | 'firm_accepted'>) {
  if (document.scan_status !== 'clean') return 'Unavailable'
  if (document.decision === 'rejected') return 'Rejected'
  if (document.decision === 'approved' || document.firm_accepted) return 'Approved'
  return 'In progress'
}

export function requestStatus(request: RequestRecord, today: string) {
  if (request.completed_at) return 'Complete'
  if (request.files.length) return 'In progress'
  if (request.due_on && request.due_on < today) return 'Overdue'
  if (request.comments.some((comment) => comment.author_side === 'client')) return 'In progress'
  return 'Open'
}

export function requestIsOverdue(request: RequestRecord, today: string) {
  return !request.completed_at && !!request.due_on && request.due_on < today
}

export function formatDate(date: string | null) {
  if (!date) return 'Unscheduled'
  return new Intl.DateTimeFormat('en-KE', { dateStyle: 'medium', timeZone: 'Africa/Nairobi' }).format(new Date(date))
}

export function formatTime(date: string) {
  return new Intl.DateTimeFormat('en-KE', { dateStyle: 'medium', timeStyle: 'short', timeZone: 'Africa/Nairobi' }).format(new Date(date))
}

export function todayInNairobi() {
  return new Intl.DateTimeFormat('en-CA', { dateStyle: 'short', timeZone: 'Africa/Nairobi' }).format(new Date())
}

export function formatSize(size: number | null) {
  if (size === null) return ''
  if (size < 1024) return size + ' B'
  if (size < 1024 * 1024) return (size / 1024).toFixed(0) + ' KB'
  return (size / (1024 * 1024)).toFixed(1) + ' MB'
}

export function saveBlob(blob: Blob, filename: string) {
  const url = URL.createObjectURL(blob)
  const link = document.createElement('a')
  link.href = url
  link.download = filename
  link.click()
  window.setTimeout(() => URL.revokeObjectURL(url), 60_000)
}

export function exportRegister(documents: DocumentRecord[]) {
  const rows = [
    ['Document', 'Client', 'Entity', 'Document type', 'Period start', 'Period end', 'Uploaded', 'Version', 'Status'],
    ...documents.map((doc) => [doc.filename, doc.client, doc.entity_name, doc.category ?? '', doc.period_start,
      doc.period_end, doc.uploaded_at, String(doc.version_number), documentStatus(doc)]),
  ]
  const csv = rows.map((row) => row.map((cell) => {
    const safe = /^[\s\uFEFF]*[=+@-]|^[\t\r\n]/.test(cell) ? "'" + cell : cell
    return '"' + safe.replaceAll('"', '""') + '"'
  }).join(',')).join('\r\n')
  saveBlob(new Blob(['\uFEFF' + csv], { type: 'text/csv;charset=utf-8' }), 'document-register.csv')
}

const mimeTypes: Record<string, string> = {
  pdf: 'application/pdf', doc: 'application/msword',
  docx: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  xls: 'application/vnd.ms-excel', xlsx: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  csv: 'text/csv', jpg: 'image/jpeg', jpeg: 'image/jpeg', png: 'image/png',
}

export const requestFileFormats = {
  pdf: { label: 'PDF', extensions: ['pdf'] },
  word: { label: 'Word (.doc, .docx)', extensions: ['doc', 'docx'] },
  excel: { label: 'Excel (.xls, .xlsx)', extensions: ['xls', 'xlsx'] },
  csv: { label: 'CSV', extensions: ['csv'] },
  jpeg: { label: 'JPEG', extensions: ['jpg', 'jpeg'] },
  png: { label: 'PNG', extensions: ['png'] },
}

export function fileExtension(filename: string) {
  return /\.([a-z0-9]+)$/i.exec(filename)?.[1].toLowerCase() ?? ''
}

export type UploadTarget = {
  entity_id: string; reporting_start: string; reporting_end: string
  category: string | null; description: string; linked_request_id: string | null
  selected_type: string | null; expiry: string | null
} | { previous_version_id: string }

export function validateUploadFile(file: Pick<File, 'name' | 'size'>) {
  const mime = mimeTypes[fileExtension(file.name)]
  if (!mime || file.size <= 0 || file.size > 50 * 1024 * 1024) {
    throw new Error(file.name + ' needs a supported file type and must be between 1 byte and 50 MB.')
  }
  return mime
}

export async function uploadFile(workspace: string, publishableKey: string, target: UploadTarget, file: File, requestId: string) {
  const mime = validateUploadFile(file)
  const root = 'workspaces/' + workspace + '/documents'
  const replacement = 'previous_version_id' in target
  const grant = await portal<{ version_id: string; upload_url: string | null }>(
    replacement ? root + '/' + target.previous_version_id + '/replacements' : root + '/uploads',
    { data: { ...(replacement ? {} : target), request_id: requestId, filename: file.name, mime_type: mime, file_size: file.size } },
  )
  if (grant.upload_url) {
    const response = await fetch(grant.upload_url, { method: 'PUT', headers: { 'Content-Type': mime, apikey: publishableKey },
      body: file, redirect: 'error', signal: AbortSignal.timeout(120_000) })
    if (!response.ok && response.status !== 409) throw new Error('Could not transfer ' + file.name + '. Retry this upload.')
  }
  await portal(root + '/uploads/' + grant.version_id + '/complete', { data: {} })
}
