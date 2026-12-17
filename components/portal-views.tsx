'use client'

import { useEffect, useState } from 'react'
import { AlertTriangle, ArrowUpRight, Building2, CalendarDays, CheckCircle2, Clock3, Download, FileText, Files, History, MessageSquare, Plus, Search, SlidersHorizontal, UploadCloud, Users, type LucideIcon } from 'lucide-react'
import {
  documentStatus, exportRegister, formatDate, formatSize, formatTime, portal, requestIsOverdue, requestStatus, todayInNairobi,
  type DocumentRecord, type Engagement, type RequestRecord, type Work, type WorkItem, type WorkspaceData,
} from '@/lib/portal'
import { Empty, Feedback, Field, Panel, Stat, Status, field, panel, primary, secondary } from './portal-ui'

export type View = 'overview' | 'workspaces' | 'clients' | 'documents' | 'requests' | 'tasks' | 'reports' | 'messages'

function documentType(category: string | null) {
  return category?.trim() || 'Unclassified'
}

function sortedOptions(values: string[]) {
  return [...new Set(values)].sort((a, b) => a.localeCompare(b))
}

function fileFormat(filename: string) {
  const extension = /\.([a-z0-9]+)$/i.exec(filename)?.[1].toUpperCase()
  return extension === 'JPG' ? 'JPEG' : extension ?? 'Unknown format'
}

export function DocumentRows({ documents, onSelect }: { documents: DocumentRecord[]; onSelect: (doc: DocumentRecord) => void }) {
  if (!documents.length) return <Empty>No documents match these filters.</Empty>
  return <div className="divide-y divide-[#f1f1ed]">{documents.map((doc) => <button key={doc.key} onClick={() => onSelect(doc)}
    className="flex w-full items-center gap-3 px-5 py-4 text-left hover:bg-[#fafaf8]">
    <span className="flex h-9 w-9 shrink-0 items-center justify-center rounded-lg bg-[#f1f5ef] text-[#638d5e]"><FileText size={16} /></span>
    <span className="min-w-0 flex-1"><span className="block truncate text-xs font-semibold">{doc.filename}</span>
      <span className="mt-1 block text-[11px] text-[#777770]">{doc.client} · {doc.category ?? 'Unclassified'} · {formatDate(doc.period_start)} – {formatDate(doc.period_end)} · v{doc.version_number}</span></span>
    <span className="hidden text-[11px] text-[#777770] sm:block">{formatSize(doc.size_bytes)}</span>
    <Status label={documentStatus(doc)} /><ArrowUpRight size={14} className="shrink-0 text-[#aaa9a0]" />
  </button>)}</div>
}

export function DocumentsView({ documents, isClient, search, onSearch, onSelect, onUpload }: {
  documents: DocumentRecord[]; isClient: boolean; search: string; onSearch: (value: string) => void
  onSelect: (doc: DocumentRecord) => void; onUpload?: () => void
}) {
  const [status, setStatus] = useState('')
  const [type, setType] = useState('')
  const [format, setFormat] = useState('')
  const [more, setMore] = useState(false)
  const [period, setPeriod] = useState('')
  const query = search.trim().toLowerCase()
  const filtered = documents.filter((doc) => (!status || documentStatus(doc) === status) &&
    (!type || documentType(doc.category) === type) && (!format || fileFormat(doc.filename) === format) &&
    (!query || [doc.filename, doc.client, doc.entity_name, doc.category, doc.document_id].some((value) => value?.toLowerCase().includes(query))) &&
    (!period || doc.period_end >= period + '-01' && doc.period_start.slice(0, 7) <= period))
  return <div className="space-y-5">
    <div className={panel + ' flex flex-col gap-3 p-4 sm:flex-row sm:flex-wrap'}>
      <div className="relative flex-1 sm:min-w-48"><Search className="absolute left-3 top-1/2 -translate-y-1/2 text-[#9b9b93]" size={16} />
        <input aria-label="Search documents" value={search} onChange={(event) => onSearch(event.target.value)}
          placeholder="Search documents, clients, categories..." className="h-10 w-full rounded-lg border border-[#e3e3de] bg-[#fafaf8] pl-9 pr-3 text-xs outline-none" /></div>
      <select aria-label="Document status" value={status} onChange={(event) => setStatus(event.target.value)} className={field + ' sm:mt-0 sm:w-auto'}>
        <option value="">All statuses</option>{['Approved', 'In progress', 'Rejected', 'Unavailable'].map((value) => <option key={value}>{value}</option>)}
      </select>
      <select aria-label="Document type" value={type} onChange={(event) => setType(event.target.value)} className={field + ' sm:mt-0 sm:w-auto'}>
        <option value="">All document types</option>
        {sortedOptions(documents.map((doc) => documentType(doc.category))).map((value) => <option key={value}>{value}</option>)}
      </select>
      <button className={secondary} aria-expanded={more} onClick={() => setMore(!more)}><SlidersHorizontal size={15} /> More filters{(format || period) ? ' (active)' : ''}</button>
      {onUpload && <button className={primary} onClick={onUpload}><UploadCloud size={15} /> Upload</button>}
    </div>
    {more && <div className={panel + ' grid gap-3 p-4 sm:grid-cols-2'}>
      <Field label="Reporting month" type="month" value={period} onChange={(event) => setPeriod(event.target.value)} />
      <label className="block text-xs font-medium">File format
        <select value={format} onChange={(event) => setFormat(event.target.value)} className={field}>
          <option value="">All file formats</option>
          {sortedOptions(documents.map((doc) => fileFormat(doc.filename))).map((value) => <option key={value}>{value}</option>)}
        </select>
      </label>
    </div>}
    <Panel title={isClient ? 'My documents' : 'All documents'} detail={filtered.length + ' records'}
      action={<button className={secondary} onClick={() => exportRegister(filtered)}><Download size={14} /> Export</button>}>
      {isClient || !filtered.length ? <DocumentRows documents={filtered} onSelect={onSelect} /> : <div className="overflow-x-auto">
        <table className="w-full min-w-[700px] text-left">
          <thead><tr className="border-b border-[#eeeeea] text-[10px] uppercase tracking-wider text-[#777770]">
            <th className="px-5 py-3">Document</th><th className="px-3 py-3">Client</th><th className="px-3 py-3">Category / period</th>
            <th className="px-3 py-3">Uploaded</th><th className="px-5 py-3">Status</th>
          </tr></thead>
          <tbody>{filtered.map((doc) => <tr key={doc.key} className="border-b border-[#f1f1ed] text-xs last:border-0 hover:bg-[#fcfcfa]">
            <td className="px-5 py-4"><button className="flex items-center gap-2 text-left" onClick={() => onSelect(doc)}>
              <FileText size={16} className="shrink-0 text-[#669e60]" /><span className="break-all font-semibold">{doc.filename}
                <span className="block text-[11px] font-normal text-[#777770]">v{doc.version_number} · {formatSize(doc.size_bytes)}</span></span>
            </button></td>
            <td className="px-3 py-4">{doc.client}</td>
            <td className="px-3 py-4">{doc.category ?? 'Unclassified'}<span className="block text-[11px] text-[#777770]">{formatDate(doc.period_start)} – {formatDate(doc.period_end)}</span></td>
            <td className="px-3 py-4">{formatTime(doc.uploaded_at)}</td><td className="px-5 py-4"><Status label={documentStatus(doc)} /></td>
          </tr>)}</tbody>
        </table>
      </div>}
    </Panel>
  </div>
}

export function RequestsView({ requests, today, onSelect, onCreate, onlyMessages = false }: {
  requests: RequestRecord[]; today: string; onSelect: (request: RequestRecord) => void; onCreate?: () => void; onlyMessages?: boolean
}) {
  const [filter, setFilter] = useState('All requests')
  const [type, setType] = useState('')
  const [query, setQuery] = useState('')
  const totalComplete = requests.filter((request) => !!request.completed_at).length
  const overdue = requests.filter((request) => requestIsOverdue(request, today)).length
  const rows = requests.filter((request) =>
    (filter === 'All requests' || filter === 'Monthly' && (request.repeat_monthly || request.series_request_id) ||
      filter === 'Overdue' && requestIsOverdue(request, today) || filter === requestStatus(request, today)) &&
    (!type || documentType(request.category) === type) &&
    (!query.trim() || [request.title, request.client_name, request.category].some((value) => value?.toLowerCase().includes(query.trim().toLowerCase()))))
  return <div className="space-y-5">
    {!onlyMessages && <div className="grid gap-4 sm:grid-cols-3">
      <Stat label="Open requests" value={requests.length - totalComplete} icon={Files} />
      <Stat label="Overdue" value={overdue} icon={Clock3} />
      <Stat label="Completed" value={totalComplete} icon={CheckCircle2} />
    </div>}
    <Panel title={onlyMessages ? 'Request replies' : 'Document requests'}
      detail={onlyMessages ? 'Open a request to read and send replies.' : undefined}
      action={onCreate && <button className={primary} onClick={onCreate}><Plus size={15} /> Create request</button>}>
      <div className="grid gap-3 px-5 py-3 sm:grid-cols-[1fr_auto_auto]">
        <input className={field} placeholder="Search requests" aria-label="Search requests" value={query} onChange={(event) => setQuery(event.target.value)} />
        <select aria-label="Filter requests" className={field} value={filter} onChange={(event) => setFilter(event.target.value)}>
          {['All requests', 'Open', 'In progress', 'Overdue', 'Complete', 'Monthly'].map((value) => <option key={value}>{value}</option>)}
        </select>
        <select aria-label="Request document type" className={field} value={type} onChange={(event) => setType(event.target.value)}>
          <option value="">All document types</option>
          {sortedOptions(requests.map((request) => documentType(request.category))).map((value) => <option key={value}>{value}</option>)}
        </select>
      </div>
      {!rows.length && <Empty>{onlyMessages ? 'No request conversations yet.' : 'No requests match these filters.'}</Empty>}
      <div className="divide-y divide-[#f1f1ed]">{rows.map((request) => <button key={request.id} onClick={() => onSelect(request)}
        className="flex w-full flex-wrap items-center gap-3 px-5 py-4 text-left hover:bg-[#fafaf8]">
        <FileText size={16} className="text-[#669e60]" />
        <span className="min-w-[150px] flex-1"><span className="block break-words text-xs font-semibold">{request.title}</span>
          <span className="mt-1 block text-[11px] text-[#777770]">{onlyMessages
            ? request.comments.at(-1)?.message ?? 'No replies yet' : [request.client_name, request.category, formatDate(request.due_on)].filter(Boolean).join(' · ')}</span>
        </span>
        {(request.repeat_monthly || request.series_request_id) && <Status label="Monthly" />}<span className="text-[11px] capitalize text-[#777770]">{request.priority}</span>
        <Status label={requestStatus(request, today)} />
        {request.files.length > 0 && requestIsOverdue(request, today) && <Status label="Overdue" />}
        <ArrowUpRight size={15} className="text-[#94948c]" />
      </button>)}</div>
    </Panel>
  </div>
}

export function FirmPortfolioView({ engagements, documents, requests, work, onOpen }: {
  engagements: Engagement[]; documents: DocumentRecord[]; requests: RequestRecord[]; work: Work | null
  onOpen: (engagement: string) => void
}) {
  const openRequests = requests.filter((request) => !request.completed_at)
  return <div className="space-y-5">
    <div className="grid grid-cols-2 gap-3 xl:grid-cols-4">
      <Stat label="Businesses" value={new Set(engagements.map(({ client_id }) => client_id)).size} icon={Building2} />
      <Stat label="Open requests" value={openRequests.length} icon={Files} />
      <Stat label="Pending tasks" value={work?.counts.active ?? 0} icon={CalendarDays} />
      <Stat label="Overdue tasks" value={work?.counts.overdue ?? 0} icon={AlertTriangle} />
    </div>
    <Panel title="Choose a business" detail="Open a business to view its documents, requests, or tasks.">
      {!engagements.length ? <Empty>Ask your administrator to assign you to a client engagement.</Empty> : <div className="grid gap-4 p-4 md:grid-cols-2 xl:grid-cols-3">
        {engagements.map((engagement) => {
          const clientDocuments = documents.filter((doc) => doc.scope.endsWith('/' + engagement.id))
          const clientRequests = requests.filter((request) => request.scope.endsWith('/' + engagement.id))
          const tasks = work?.engagement_counts?.[engagement.id]
          return <button type="button" key={engagement.id} onClick={() => onOpen(engagement.id)}
            className={panel + ' w-full p-5 text-left transition hover:border-[#b7d9b1] hover:shadow-sm focus:outline-none focus:ring-2 focus:ring-[#8bcf7e]'}>
            <div className="flex items-start gap-3"><Building2 size={19} className="mt-0.5 text-[#669e60]" />
              <div className="min-w-0"><h2 className="truncate text-sm font-semibold">{engagement.client_name}</h2>
                <p className="mt-1 line-clamp-2 text-xs text-[#777770]">{engagement.service_scope}</p></div></div>
            <div className="mt-4 grid grid-cols-2 gap-2 text-xs">
              <span>{clientDocuments.length} documents</span>
              <span>{clientRequests.filter((request) => !request.completed_at).length} open requests</span>
              <span>{work?.engagement_counts ? tasks?.active ?? 0 : '—'} pending tasks</span>
              <span>{work?.engagement_counts ? tasks?.overdue ?? 0 : '—'} overdue</span>
            </div>
            <p className="mt-4 text-[11px] font-semibold text-[#168708]">Open business workspace <ArrowUpRight size={13} className="ml-1 inline" /></p>
          </button>
        })}
      </div>}
    </Panel>
  </div>
}

type FirmDirectorySection = Exclude<View, 'overview'>
type Metric = { label: string; value: string | number; icon: LucideIcon }
type DirectoryRecords = {
  engagements: Engagement[]
  documents: DocumentRecord[]
  requests: RequestRecord[]
  tasks?: Pick<Work['counts'], 'active' | 'overdue'>
}

const directoryTitles: Record<FirmDirectorySection, string> = {
  clients: 'Businesses',
  workspaces: 'Business workspaces',
  documents: 'Business documents',
  requests: 'Business requests',
  tasks: 'Business tasks',
  reports: 'Business reports',
  messages: 'Business messages',
}

function documentsAwaitingReview(documents: DocumentRecord[]) {
  return documents.filter((doc) => documentStatus(doc) === 'In progress' && (doc.can_review || doc.can_approve)).length
}

function directoryMetrics(section: FirmDirectorySection, records: DirectoryRecords, today: string): Metric[] {
  const { engagements, documents, requests, tasks } = records
  switch (section) {
    case 'clients':
      return [
        { label: 'Assigned clients', value: new Set(engagements.map(({ client_id }) => client_id)).size, icon: Users },
        { label: 'Active engagements', value: engagements.length, icon: Building2 },
        { label: 'Service scopes', value: new Set(engagements.map(({ service_scope }) => service_scope.trim().toLowerCase())).size, icon: FileText },
      ]
    case 'workspaces':
      return [
        { label: 'Engagement scopes', value: engagements.length, icon: Files },
        { label: 'Scopes with document review', value: engagements.filter(({ can_review_documents }) => can_review_documents).length, icon: CheckCircle2 },
      ]
    case 'documents':
      return [
        { label: 'Files in scope', value: documents.length, icon: Files },
        { label: 'Awaiting review', value: documentsAwaitingReview(documents), icon: Clock3 },
        { label: 'Unavailable files', value: documents.filter((doc) => documentStatus(doc) === 'Unavailable').length, icon: AlertTriangle },
      ]
    case 'requests':
      return [
        { label: 'Open requests', value: requests.filter((request) => !request.completed_at).length, icon: Files },
        { label: 'Overdue requests', value: requests.filter((request) => requestIsOverdue(request, today)).length, icon: AlertTriangle },
        { label: 'Monthly requests', value: requests.filter((request) => request.repeat_monthly || request.series_request_id).length, icon: CalendarDays },
      ]
    case 'tasks':
      return [
        { label: 'Pending tasks', value: tasks?.active ?? '—', icon: Clock3 },
        { label: 'Overdue tasks', value: tasks?.overdue ?? '—', icon: AlertTriangle },
      ]
    case 'reports': {
      const reviewed = documents.filter((doc) => doc.decision)
      return [
        { label: 'Documents reviewed', value: reviewed.length, icon: FileText },
        { label: 'Approval rate', value: reviewed.length ? percent(reviewed.filter((doc) => doc.decision === 'approved').length, reviewed.length) + '%' : '—', icon: CheckCircle2 },
        { label: 'Completed requests', value: requests.filter((request) => request.completed_at).length, icon: CalendarDays },
      ]
    }
    case 'messages':
      return [
        { label: 'Request threads', value: requests.filter((request) => request.comments.length).length, icon: MessageSquare },
        { label: 'Client replies', value: requests.reduce((total, request) => total + request.comments.filter((comment) => comment.author_side === 'client').length, 0), icon: Users },
        { label: 'Firm replies', value: requests.reduce((total, request) => total + request.comments.filter((comment) => comment.author_side === 'firm').length, 0), icon: Building2 },
      ]
  }
}

export function FirmBusinessDirectory({ section, data, today, onOpen }: {
  section: FirmDirectorySection; data: WorkspaceData; today: string
  onOpen: (engagement: string, view: View) => void
}) {
  const [query, setQuery] = useState('')
  const { documents, requests, work, navigation: { engagements } } = data
  const search = query.trim().toLowerCase()
  const businesses = engagements.filter((engagement) =>
    [engagement.client_name, engagement.service_scope].join(' ').toLowerCase().includes(search))
  const metrics = directoryMetrics(section, { engagements, documents, requests, tasks: work?.counts }, today)
  const target = section === 'clients' ? 'overview' : section
  const waitingForRecords = data.loading && section !== 'clients' && section !== 'workspaces'

  return <div className="space-y-5">
    <section aria-label={directoryTitles[section] + ' summary'} className="grid grid-cols-2 gap-3 sm:grid-flow-col sm:auto-cols-fr sm:grid-cols-none">
      {metrics.map((metric) => <Stat key={metric.label} {...metric} value={waitingForRecords ? '—' : metric.value} />)}
    </section>
    <Panel title={directoryTitles[section]} detail="Choose a client engagement to open its records.">
      <div className="border-b border-[#eeeeea] p-4">
        <label className="relative block"><Search className="absolute left-3 top-1/2 -translate-y-1/2 text-[#9b9b93]" size={16} />
          <input aria-label="Search businesses" value={query} onChange={(event) => setQuery(event.target.value)}
            placeholder="Search businesses or services" className="h-10 w-full rounded-lg border border-[#e3e3de] bg-[#fafaf8] pl-9 pr-3 text-xs outline-none focus:border-[#8bcf7e]" />
        </label>
      </div>
      {!businesses.length ? <Empty>{engagements.length ? 'No businesses match your search.' : 'No businesses are assigned to this firm.'}</Empty> : <div className="divide-y divide-[#eeeeea]">
        {businesses.map((engagement) => {
          const scope = '/engagements/' + engagement.id
          const scopedDocuments = documents.filter((doc) => doc.scope.endsWith(scope))
          const scopedRequests = requests.filter((request) => request.scope.endsWith(scope))
          const rowMetrics = section === 'clients'
            ? [
              { label: 'Client engagements', value: engagements.filter(({ client_id }) => client_id === engagement.client_id).length },
            ]
            : directoryMetrics(section, {
              engagements: [engagement], documents: scopedDocuments, requests: scopedRequests,
              tasks: work?.engagement_counts && (work.engagement_counts[engagement.id] ?? { active: 0, overdue: 0 }),
            }, today).slice(section === 'workspaces' ? 1 : 0)
          return <button type="button" key={engagement.id} onClick={() => onOpen(engagement.id, target)}
            className="grid w-full gap-3 px-5 py-4 text-left hover:bg-[#fafaf8] focus:bg-[#eff8ed] md:grid-cols-[minmax(180px,1.2fr)_minmax(230px,1fr)_auto] md:items-center">
            <span className="min-w-0"><strong className="block truncate text-sm">{engagement.client_name}</strong>
              <span className="mt-1 block text-[11px] text-[#777770]">{engagement.service_scope}</span></span>
            <span className="grid auto-cols-fr grid-flow-col gap-3">
              {rowMetrics.map(({ label, value }) => <span key={label}><strong className="block text-sm">{waitingForRecords ? '—' : value}</strong>
                <span className="text-[10px] text-[#777770]">{label}</span></span>)}
            </span>
            <span className="text-[11px] font-semibold text-[#168708]">Open <ArrowUpRight size={13} className="ml-1 inline" /></span>
          </button>
        })}
      </div>}
    </Panel>
  </div>
}

export function FirmBusinessOverview({ workspace, engagementId, clientName, documents, requests, today, revision, onDocument, onRequest, onTask }: {
  workspace: string; engagementId: string; clientName: string; documents: DocumentRecord[]; requests: RequestRecord[]
  today: string; revision: number; onDocument: (doc: DocumentRecord) => void; onRequest: (request: RequestRecord) => void
  onTask: (item: WorkItem) => void
}) {
  const [work, setWork] = useState<Work | null>(null)
  const [error, setError] = useState('')
  useEffect(() => {
    const controller = new AbortController()
    const filters = new URLSearchParams({ view_name: 'dashboard', engagement_id: engagementId })
    setWork(null)
    setError('')
    portal<Work>('workspaces/' + workspace + '/work?' + filters, { signal: controller.signal })
      .then(setWork)
      .catch((reason: Error) => { if (!controller.signal.aborted) setError(reason.message) })
    return () => controller.abort()
  }, [workspace, engagementId, revision])

  const openRequests = requests.filter((request) => !request.completed_at)
  return <div className="space-y-5">
    <div className="grid grid-cols-2 gap-3 xl:grid-cols-4">
      <Stat label="Documents" value={documents.length} icon={Files} />
      <Stat label="Open requests" value={openRequests.length} icon={CalendarDays} />
      <Stat label="Pending tasks" value={work?.counts.active ?? '…'} icon={Clock3} />
      <Stat label="Overdue tasks" value={work?.counts.overdue ?? '…'} icon={AlertTriangle} />
    </div>
    <Feedback>{error}</Feedback>
    <div className="grid items-start gap-5 xl:grid-cols-2">
      <Panel title="Business documents" detail={`${documents.length} uploaded records`}>
        <DocumentRows documents={documents} onSelect={onDocument} />
      </Panel>
      <Panel title="Business requests" detail={`${openRequests.length} open · ${requests.length - openRequests.length} completed`}>
        {!requests.length ? <Empty>No requests for this business.</Empty> : <div className="divide-y divide-[#f1f1ed]">
          {requests.map((request) => <button key={request.id} onClick={() => onRequest(request)} className="flex w-full items-center gap-3 px-5 py-4 text-left hover:bg-[#fafaf8]">
            <span className="min-w-0 flex-1"><span className="block truncate text-xs font-semibold">{request.title}</span>
              <span className="mt-1 block text-[11px] text-[#777770]">{request.entity_name} · due {formatDate(request.due_on)}</span></span>
            <Status label={requestStatus(request, today)} />
          </button>)}
        </div>}
      </Panel>
      <Panel title="Upcoming business tasks" detail={work ? `${work.counts.active} pending · ${work.counts.completed} completed` : 'Loading business tasks…'}>
        {work ? <WorkRows items={work.items} onTask={onTask} /> : !error && <Empty>Loading business tasks…</Empty>}
      </Panel>
      <Panel title="Business at a glance" detail={clientName}>
        <div className="grid grid-cols-2 gap-4 p-5 text-xs">
          <div><p className="text-[#777770]">Uploaded documents</p><p className="mt-1 text-lg font-semibold">{documents.length}</p></div>
          <div><p className="text-[#777770]">Reviewed documents</p><p className="mt-1 text-lg font-semibold">{documents.filter((doc) => !!doc.decision).length}</p></div>
          <div><p className="text-[#777770]">Open requests</p><p className="mt-1 text-lg font-semibold">{openRequests.length}</p></div>
          <div><p className="text-[#777770]">Completed requests</p><p className="mt-1 text-lg font-semibold">{requests.length - openRequests.length}</p></div>
        </div>
      </Panel>
    </div>
  </div>
}

function percent(numerator: number, denominator: number) {
  return denominator ? Math.round(numerator / denominator * 100) : 0
}

export function Dashboard({ data, onNavigate, onSelect, onTask, onUpload }: {
  data: WorkspaceData; onNavigate: (view: View) => void; onSelect: (doc: DocumentRecord) => void
  onTask: (item: WorkItem) => void; onUpload?: () => void
}) {
  const { documents, requests, work, navigation } = data
  const isClient = navigation.kind === 'client'
  const approved = documents.filter((doc) => documentStatus(doc) === 'Approved').length
  const pending = documents.filter((doc) => documentStatus(doc) === 'In progress').length
  const completion = percent(approved, documents.length)
  return <div className="space-y-6">
    <div className="grid grid-cols-2 gap-3 xl:grid-cols-4">
      <Stat label={isClient ? 'Submitted documents' : 'Active clients'} value={isClient ? documents.length : new Set(navigation.engagements.map((item) => item.client_name)).size} icon={isClient ? Files : Building2} />
      <Stat label="Awaiting review" value={pending} icon={Clock3} />
      <Stat label="Open requests" value={requests.filter((request) => !request.completed_at).length} icon={Files} />
      <Stat label="Overdue work" value={work?.counts.overdue ?? 0} icon={AlertTriangle} />
    </div>
    <div className="grid gap-6 xl:grid-cols-[1.55fr_1fr]">
      <Panel title={isClient ? 'Your documents at a glance' : 'Client health'}
        action={<button className={secondary} onClick={() => onNavigate(isClient ? 'documents' : 'clients')}>View {isClient ? 'documents' : 'clients'}</button>}>
        <div className="p-5"><div className="flex justify-between text-xs"><span>Approved documents</span><strong>{approved} of {documents.length} · {completion}%</strong></div>
          <progress className="mt-3 h-2 w-full accent-[#14a800]" max={100} value={completion} />
          {onUpload && <button className={primary + ' mt-5'} onClick={onUpload}><UploadCloud size={15} /> Upload documents</button>}</div>
      </Panel>
      <Panel title="Document activity" action={<button className={secondary} onClick={() => onNavigate('documents')}><History size={15} /> View all</button>}>
        <DocumentRows documents={documents.slice(0, 4)} onSelect={onSelect} />
      </Panel>
    </div>
    <Panel title="Upcoming deadlines" action={<button className={secondary} onClick={() => onNavigate('tasks')}><CalendarDays size={15} /> Open calendar</button>}>
      <WorkRows items={work?.items ?? []} onTask={onTask} />
    </Panel>
  </div>
}

function WorkRows({ items, onTask }: { items: WorkItem[]; onTask: (item: WorkItem) => void }) {
  const visible = items.filter((item) => item.kind !== 'tax' && item.kind !== 'action' && item.kind !== 'audit' && item.kind !== 'audit_procedure')
  if (!visible.length) return <Empty>No work matches this view.</Empty>
  return <div className="divide-y divide-[#f1f1ed]">{visible.map((item) => <button key={item.kind + item.id} onClick={() => onTask(item)}
    className="flex w-full flex-wrap items-center gap-3 px-5 py-4 text-left hover:bg-[#fafaf8]">
    <CalendarDays size={16} className="text-[#669e60]" /><span className="min-w-[140px] flex-1">
      <span className="block text-xs font-semibold">{item.title}</span>
      <span className="mt-1 block text-[11px] text-[#777770]">{item.client_name} · {formatDate(item.due_on)}</span>
    </span><Status label={item.state === 'today' ? 'Due today' : item.state[0].toUpperCase() + item.state.slice(1)} />
    <span className="text-xs text-[#168708]">{item.action_label}</span>
  </button>)}</div>
}

export function TasksView({ workspace, engagementId, summary, revision, onTask }: {
  workspace: string; engagementId?: string; summary: Work; revision: number; onTask: (item: WorkItem) => void
}) {
  const [mode, setMode] = useState<'tasks' | 'calendar'>('tasks')
  const [month, setMonth] = useState(summary.month.slice(0, 7))
  const [day, setDay] = useState('')
  const [state, setState] = useState('all')
  const [offset, setOffset] = useState(0)
  const [result, setResult] = useState<Work | null>(null)
  const [businessSummary, setBusinessSummary] = useState<Work | null>(null)
  const [error, setError] = useState('')
  useEffect(() => {
    if (!engagementId) {
      setBusinessSummary(null)
      return
    }
    setBusinessSummary(null)
    const controller = new AbortController()
    const filters = new URLSearchParams({ view_name: 'dashboard', engagement_id: engagementId })
    portal<Work>('workspaces/' + workspace + '/work?' + filters, { signal: controller.signal })
      .then(setBusinessSummary)
      .catch((error: Error) => { if (!controller.signal.aborted) setError(error.message) })
    return () => controller.abort()
  }, [workspace, engagementId, revision])
  useEffect(() => {
    const controller = new AbortController()
    const filters = new URLSearchParams({ view_name: mode, task_state: state, page_offset: String(offset) })
    if (engagementId) filters.set('engagement_id', engagementId)
    if (mode === 'calendar') {
      filters.set('month_start', month + '-01')
      if (day) filters.set('selected_day', day)
    }
    portal<Work>('workspaces/' + workspace + '/work?' + filters, { signal: controller.signal }).then(setResult)
      .catch((error: Error) => { if (!controller.signal.aborted) setError(error.message) })
    return () => controller.abort()
  }, [workspace, engagementId, revision, mode, month, day, state, offset])

  function update(change: () => void) {
    setResult(null)
    setError('')
    setOffset(0)
    change()
  }

  const days = month ? new Date(Date.UTC(Number(month.slice(0, 4)), Number(month.slice(5)), 0)).getUTCDate() : 0
  const first = month ? new Date(month + '-01').getUTCDay() : 0
  const [monthCounts, setMonthCounts] = useState<Record<string, number> | null>(null)
  const [calendarError, setCalendarError] = useState('')
  useEffect(() => {
    const controller = new AbortController()
    if (mode === 'calendar') return
    const query = new URLSearchParams({ view_name: 'calendar', month_start: month + '-01' })
    if (engagementId) query.set('engagement_id', engagementId)
    setMonthCounts(null)
    setCalendarError('')
    portal<Work>('workspaces/' + workspace + '/work?' + query, { signal: controller.signal })
      .then((value) => setMonthCounts(value.days))
      .catch((problem: Error) => { if (!controller.signal.aborted) setCalendarError(problem.message) })
    return () => controller.abort()
  }, [workspace, engagementId, month, revision, mode])
  const visibleSummary = engagementId ? businessSummary : summary
  return <div className="space-y-5">
    <div className="grid grid-cols-2 gap-4 md:grid-cols-4">
      <Stat label="Upcoming" value={visibleSummary?.counts.upcoming ?? 0} icon={CalendarDays} /><Stat label="Due today" value={visibleSummary?.counts.today ?? 0} icon={Clock3} />
      <Stat label="Overdue" value={visibleSummary?.counts.overdue ?? 0} icon={AlertTriangle} /><Stat label="Completed" value={visibleSummary?.counts.completed ?? 0} icon={CheckCircle2} />
    </div>
    <Feedback>{error}</Feedback>
    <div className="grid items-start gap-5 xl:grid-cols-[1.3fr_1fr]">
      <Panel title={mode === 'tasks' ? 'Task list' : day ? formatDate(day) : 'Calendar agenda'}
        action={mode === 'tasks' && <select aria-label="Task status" className={field} value={state} onChange={(event) => update(() => setState(event.target.value))}>
          {['all', 'active', 'today', 'upcoming', 'overdue', 'unscheduled', 'completed'].map((value) => <option key={value} value={value}>{value === 'all' ? 'All tasks' : value}</option>)}
        </select>}>
        {result ? <WorkRows items={result.items} onTask={onTask} /> : !error && <Empty>Loading work…</Empty>}
        {result && result.total > 25 && <div className="flex items-center justify-between gap-3 p-4">
          <button className={secondary} disabled={offset === 0} onClick={() => setOffset(offset - 25)}>Previous</button>
          <span className="text-xs">{offset + 1}–{Math.min(result.total, offset + 25)} of {result.total}</span>
          <button className={secondary} disabled={offset + 25 >= result.total} onClick={() => setOffset(offset + 25)}>Next</button>
        </div>}
      </Panel>
      <Panel title="Calendar" action={<button className={secondary} onClick={() => update(() => { setMode(mode === 'tasks' ? 'calendar' : 'tasks'); setDay('') })}>
        {mode === 'tasks' ? 'Open calendar view' : 'Show task list'}
      </button>}>
        <div className="p-4">
          <Feedback>{mode === 'tasks' && calendarError}</Feedback><Field label="Calendar month" type="month" value={month} onChange={(event) => {
            const nextMonth = event.target.value
            if (nextMonth) update(() => { setMode('calendar'); setMonth(nextMonth); setDay('') })
          }} />
          <div className="mt-3 grid grid-cols-7 gap-1 text-center text-xs">
            {['Su', 'Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa'].map((weekday) => <span className="py-2 text-[#777770]" key={weekday}>{weekday}</span>)}
            {Array.from({ length: first }, (_, index) => <span key={'blank-' + index} />)}
            {Array.from({ length: days }, (_, index) => {
              const date = month + '-' + String(index + 1).padStart(2, '0')
              const daysInMonth = mode === 'calendar' ? result?.days : monthCounts
              const count = daysInMonth ? daysInMonth[date] ?? 0 : undefined
              return <button key={date} aria-label={formatDate(date) + ', ' + (count === undefined ? 'deadline count unavailable' : count + ' deadlines')} aria-pressed={day === date}
                className={'min-h-9 rounded-lg border ' + (day === date ? 'border-[#14a800] bg-[#e8f5e5]' : 'border-[#eeeeea] hover:bg-[#f5f5f1]')}
                onClick={() => update(() => { setMode('calendar'); setDay(date) })}>
                {index + 1}{count !== undefined && count > 0 && <span className="block text-[9px] text-[#168708]">{count}</span>}
              </button>
            })}
          </div>
          {day && <button className={secondary + ' mt-3'} onClick={() => update(() => setDay(''))}>Show month agenda</button>}
        </div>
      </Panel>
    </div>
  </div>
}

export function ReportsView({ documents, requests, allowExport = true }: { documents: DocumentRecord[]; requests: RequestRecord[]; allowExport?: boolean }) {
  const reviewed = documents.filter((doc) => doc.decision)
  const completed = requests.filter((request) => request.completed_at)
  const average = completed.length ? completed.reduce((total, request) =>
    total + (new Date(request.completed_at!).getTime() - new Date(request.created_at).getTime()) / 86_400_000, 0) / completed.length : null
  const statuses = ['Approved', 'In progress', 'Rejected', 'Unavailable']
  return <div className="space-y-5">
    <div className="grid gap-4 md:grid-cols-3">
      <Stat label="Documents reviewed" value={reviewed.length} icon={Files} />
      <Stat label="Average time to complete a request" value={average === null ? '—' : average.toFixed(1) + ' days'} icon={Clock3} />
      <Stat label="Rejection rate" value={percent(reviewed.filter((doc) => doc.decision === 'rejected').length, reviewed.length) + '%'} icon={AlertTriangle} />
    </div>
    <Panel title="Document activity" action={allowExport && <button className={secondary} onClick={() => exportRegister(documents)}><Download size={15} /> Export document register</button>}>
      <div className="space-y-4 p-5">{statuses.map((status) => {
        const count = documents.filter((doc) => documentStatus(doc) === status).length
        return <div key={status}><div className="flex justify-between text-xs"><span>{status}</span><strong>{count}</strong></div>
          <progress className="mt-1 h-1.5 w-full accent-[#14a800]" max={Math.max(1, documents.length)} value={count} /></div>
      })}</div>
    </Panel>
  </div>
}
