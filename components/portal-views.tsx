'use client'

import { useEffect, useState, type FormEvent } from 'react'
import { AlertTriangle, ArrowUpRight, Building2, CalendarDays, CheckCircle2, Clock3, Cloud, Download, FileText, Files, History, Plus, Search, SlidersHorizontal, UploadCloud, Users } from 'lucide-react'
import {
  documentStatus, exportRegister, formatDate, formatSize, formatTime, portal, requestStatus, todayInNairobi,
  type DocumentRecord, type Engagement, type RequestRecord, type Work, type WorkItem, type Workspace, type WorkspaceData,
} from '@/lib/portal'
import { Empty, Feedback, Field, Panel, Stat, Status, field, panel, primary, secondary } from './portal-ui'

export type View = 'overview' | 'workspaces' | 'clients' | 'documents' | 'requests' | 'tasks' | 'reports' | 'messages' | 'integrations' | 'admin'

function DocumentRows({ documents, onSelect }: { documents: DocumentRecord[]; onSelect: (doc: DocumentRecord) => void }) {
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
  const [more, setMore] = useState(false)
  const [period, setPeriod] = useState('')
  const query = search.trim().toLowerCase()
  const filtered = documents.filter((doc) => (!status || documentStatus(doc) === status) &&
    (!query || [doc.filename, doc.client, doc.entity_name, doc.category, doc.document_id].some((value) => value?.toLowerCase().includes(query))) &&
    (!period || doc.period_end >= period + '-01' && doc.period_start.slice(0, 7) <= period))
  return <div className="space-y-5">
    <div className={panel + ' flex flex-col gap-3 p-4 sm:flex-row'}>
      <div className="relative flex-1"><Search className="absolute left-3 top-1/2 -translate-y-1/2 text-[#9b9b93]" size={16} />
        <input aria-label="Search documents" value={search} onChange={(event) => onSearch(event.target.value)}
          placeholder="Search documents, clients, categories..." className="h-10 w-full rounded-lg border border-[#e3e3de] bg-[#fafaf8] pl-9 pr-3 text-xs outline-none" /></div>
      <select aria-label="Document status" value={status} onChange={(event) => setStatus(event.target.value)} className={field + ' sm:mt-0 sm:w-auto'}>
        <option value="">All statuses</option>{['Approved', 'Uploaded', 'Rejected', 'Unavailable'].map((value) => <option key={value}>{value}</option>)}
      </select>
      <button className={secondary} aria-expanded={more} onClick={() => setMore(!more)}><SlidersHorizontal size={15} /> More filters</button>
      {onUpload && <button className={primary} onClick={onUpload}><UploadCloud size={15} /> Upload</button>}
    </div>
    {more && <div className={panel + ' p-4'}><Field label="Reporting month" type="month" value={period} onChange={(event) => setPeriod(event.target.value)} /></div>}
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
  const [query, setQuery] = useState('')
  const totalComplete = requests.filter((request) => !!request.completed_at).length
  const overdue = requests.filter((request) => requestStatus(request, today) === 'Overdue').length
  const rows = requests.filter((request) =>
    (filter === 'All requests' || filter === 'Monthly' && (request.repeat_monthly || request.series_request_id) || filter === requestStatus(request, today)) &&
    (!query.trim() || [request.title, request.client_name, request.category].some((value) => value?.toLowerCase().includes(query.trim().toLowerCase()))))
  return <div className="space-y-5">
    {!onlyMessages && <div className="grid gap-4 sm:grid-cols-3">
      <Stat label="Open requests" value={requests.length - totalComplete} icon={Files} />
      <Stat label="Overdue" value={overdue} icon={Clock3} />
      <Stat label="Completed" value={totalComplete} icon={CheckCircle2} />
    </div>}
    <Panel title={onlyMessages ? 'Messages with your accounting team' : 'Document requests'}
      detail={onlyMessages ? 'Open a request to read and send replies.' : undefined}
      action={onCreate && <button className={primary} onClick={onCreate}><Plus size={15} /> Create request</button>}>
      <div className="grid gap-3 px-5 py-3 sm:grid-cols-[1fr_auto]">
        <input className={field} placeholder="Search requests" aria-label="Search requests" value={query} onChange={(event) => setQuery(event.target.value)} />
        <select aria-label="Filter requests" className={field} value={filter} onChange={(event) => setFilter(event.target.value)}>
          {['All requests', 'Open', 'In progress', 'Overdue', 'Complete', 'Monthly'].map((value) => <option key={value}>{value}</option>)}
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
        <Status label={requestStatus(request, today)} /><ArrowUpRight size={15} className="text-[#94948c]" />
      </button>)}</div>
    </Panel>
  </div>
}

export function ClientsView({ engagements, documents, requests, onOpen }: {
  engagements: Engagement[]; documents: DocumentRecord[]; requests: RequestRecord[]; onOpen: (id: string) => void
}) {
  return <div className="space-y-5">
    <div className="grid gap-4 sm:grid-cols-3">
      <Stat label="Assigned clients" value={new Set(engagements.map((item) => item.client_name)).size} icon={Users} />
      <Stat label="Active engagements" value={engagements.length} icon={Building2} />
      <Stat label="Open requests" value={requests.filter((request) => !request.completed_at).length} icon={Files} />
    </div>
    {!engagements.length && <Panel title="Clients"><Empty>No active client engagements are assigned to you.</Empty></Panel>}
    <div className="grid gap-4 md:grid-cols-2 xl:grid-cols-3">{engagements.map((engagement) => {
      const clientDocs = documents.filter((doc) => doc.scope.endsWith('/' + engagement.id))
      const clientRequests = requests.filter((request) => request.scope.endsWith('/' + engagement.id))
      const completion = percent(clientDocs.filter((doc) => doc.decision === 'approved').length, clientDocs.length)
      return <button type="button" key={engagement.id} onClick={() => onOpen(engagement.id)}
        className={panel + ' w-full p-5 text-left transition hover:border-[#b7d9b1] hover:shadow-sm focus:outline-none focus:ring-2 focus:ring-[#8bcf7e]'}>
        <div className="flex items-start gap-3"><Building2 size={20} className="mt-1 text-[#669e60]" />
          <div><h2 className="text-sm font-semibold">{engagement.client_name}</h2><p className="mt-1 text-xs text-[#777770]">{engagement.service_scope}</p></div></div>
        <p className="mt-4 text-xs">{engagement.entities.map((entity) => entity.name).join(' · ')}</p>
        <p className="mt-3 text-xs text-[#777770]">{clientDocs.length} documents · {clientRequests.filter((request) => !request.completed_at).length} open requests</p>
        <div className="mt-4 flex justify-between gap-2 text-xs"><span>Document completion</span><strong>{completion}%</strong></div>
        <progress className="mt-2 h-1.5 w-full accent-[#14a800]" max={100} value={completion} />
        <p className="mt-4 text-[11px] font-semibold text-[#168708]">Open business workspace <ArrowUpRight size={13} className="ml-1 inline" /></p>
      </button>
    })}</div>
  </div>
}

export function FirmPortfolioView({ engagements, documents, requests, work, onOpen }: {
  engagements: Engagement[]; documents: DocumentRecord[]; requests: RequestRecord[]; work: Work | null
  onOpen: (engagement: string) => void
}) {
  const openRequests = requests.filter((request) => !request.completed_at)
  const portfolio = new Map((work?.portfolio ?? []).map((item) => [item.client_id, item]))
  return <div className="space-y-5">
    <div className="grid grid-cols-2 gap-3 xl:grid-cols-4">
      <Stat label="Businesses" value={engagements.length} icon={Building2} />
      <Stat label="Open requests" value={openRequests.length} icon={Files} />
      <Stat label="Pending tasks" value={work?.counts.active ?? 0} icon={CalendarDays} />
      <Stat label="Overdue tasks" value={work?.counts.overdue ?? 0} icon={AlertTriangle} />
    </div>
    <Panel title="Choose a business" detail="Open a business to view its documents, requests, or tasks.">
      {!engagements.length ? <Empty>No businesses are assigned to this firm.</Empty> : <div className="grid gap-4 p-4 md:grid-cols-2 xl:grid-cols-3">
        {engagements.map((engagement) => {
          const clientDocuments = documents.filter((doc) => doc.scope.endsWith('/' + engagement.id))
          const clientRequests = requests.filter((request) => request.scope.endsWith('/' + engagement.id))
          const tasks = portfolio.get(engagement.client_id)
          return <button type="button" key={engagement.id} onClick={() => onOpen(engagement.id)}
            className={panel + ' w-full p-5 text-left transition hover:border-[#b7d9b1] hover:shadow-sm focus:outline-none focus:ring-2 focus:ring-[#8bcf7e]'}>
            <div className="flex items-start gap-3"><Building2 size={19} className="mt-0.5 text-[#669e60]" />
              <div className="min-w-0"><h2 className="truncate text-sm font-semibold">{engagement.client_name}</h2>
                <p className="mt-1 line-clamp-2 text-xs text-[#777770]">{engagement.service_scope}</p></div></div>
            <p className="mt-4 text-xs text-[#777770]">{engagement.entities.map((entity) => entity.name).join(' · ') || 'No entities listed'}</p>
            <div className="mt-4 grid grid-cols-2 gap-2 text-xs">
              <span>{clientDocuments.length} documents</span>
              <span>{clientRequests.filter((request) => !request.completed_at).length} open requests</span>
              <span>{tasks?.active ?? 0} pending tasks</span>
              <span>{tasks?.overdue ?? 0} overdue</span>
            </div>
            <p className="mt-4 text-[11px] font-semibold text-[#168708]">Open business workspace <ArrowUpRight size={13} className="ml-1 inline" /></p>
          </button>
        })}
      </div>}
    </Panel>
  </div>
}

export function FirmBusinessDirectory({ section, engagements, documents, requests, work, today, onOpen }: {
  section: View; engagements: Engagement[]; documents: DocumentRecord[]; requests: RequestRecord[]; work: Work | null
  today: string; onOpen: (engagement: string, view: View) => void
}) {
  const [query, setQuery] = useState('')
  const grouped = new Map<string, Engagement[]>()
  for (const engagement of engagements) grouped.set(engagement.client_id, [...(grouped.get(engagement.client_id) ?? []), engagement])
  const businesses = [...grouped.entries()].map(([clientId, assigned]) => {
    const ids = new Set(assigned.map((engagement) => engagement.id))
    const docs = documents.filter((doc) => assigned.some((engagement) => doc.scope.endsWith('/' + engagement.id)))
    const clientRequests = requests.filter((request) => assigned.some((engagement) => request.scope.endsWith('/' + engagement.id)))
    const tasks = work?.portfolio?.find((entry) => entry.client_id === clientId)
    return { clientId, assigned, docs, requests: clientRequests, tasks,
      name: assigned[0]?.client_name ?? 'Business',
      searchText: [assigned[0]?.client_name, ...assigned.map((item) => item.service_scope), ...assigned.flatMap((item) => item.entities.map((entity) => entity.name))].join(' ').toLowerCase() }
  }).filter((business) => business.searchText.includes(query.trim().toLowerCase()))
  const titles: Partial<Record<View, string>> = { clients: 'Businesses', documents: 'Business documents', requests: 'Business requests', tasks: 'Business tasks', reports: 'Business reports', messages: 'Business messages', workspaces: 'Business workspaces' }
  const title = titles[section] ?? 'Businesses'

  return <div className="space-y-5">
    <div className="grid grid-cols-2 gap-3 xl:grid-cols-4">
      <Stat label="Businesses" value={businesses.length} icon={Building2} />
      <Stat label="Documents" value={documents.length} icon={Files} />
      <Stat label="Open requests" value={requests.filter((request) => !request.completed_at).length} icon={CalendarDays} />
      <Stat label="Pending tasks" value={work?.counts.active ?? 0} icon={Clock3} />
    </div>
    <Panel title={title} detail="Choose a business to open its workspace. Counts reflect its assigned records.">
      <div className="border-b border-[#eeeeea] p-4">
        <label className="relative block"><Search className="absolute left-3 top-1/2 -translate-y-1/2 text-[#9b9b93]" size={16} />
          <input aria-label="Search businesses" value={query} onChange={(event) => setQuery(event.target.value)}
            placeholder="Search businesses, services, or entities" className="h-10 w-full rounded-lg border border-[#e3e3de] bg-[#fafaf8] pl-9 pr-3 text-xs outline-none focus:border-[#8bcf7e]" />
        </label>
      </div>
      {!businesses.length ? <Empty>{engagements.length ? 'No businesses match your search.' : 'No businesses are assigned to this firm.'}</Empty> : <div className="divide-y divide-[#eeeeea]">
        {businesses.map((business) => {
          const open = business.requests.filter((request) => !request.completed_at)
          const overdue = business.requests.filter((request) => requestStatus(request, today) === 'Overdue')
          const reviewed = business.docs.filter((doc) => !!doc.decision).length
          const conversations = business.requests.filter((request) => request.comments.length > 0).length
          const target = section === 'clients' ? 'overview' : section
          return <button type="button" key={business.clientId} onClick={() => onOpen(business.assigned[0].id, target)}
            className="grid w-full gap-4 px-5 py-4 text-left transition hover:bg-white/75 hover:backdrop-blur-xl focus:bg-[#eff8ed] focus:outline-none md:grid-cols-[minmax(180px,1.4fr)_repeat(4,minmax(90px,0.7fr))_auto] md:items-center">
            <span className="min-w-0"><strong className="block truncate text-sm">{business.name}</strong>
              <span className="mt-1 block truncate text-[11px] text-[#777770]">{business.assigned.map((item) => item.service_scope).join(' · ')}</span>
              <span className="mt-1 block truncate text-[10px] text-[#8a8a82]">{business.assigned.flatMap((item) => item.entities.map((entity) => entity.name)).filter((name, index, all) => all.indexOf(name) === index).join(' · ')}</span></span>
            <span><strong className="block text-sm">{business.docs.length}</strong><span className="text-[10px] text-[#777770]">Documents</span></span>
            <span><strong className="block text-sm">{open.length}</strong><span className="text-[10px] text-[#777770]">Open requests</span></span>
            <span><strong className="block text-sm">{business.tasks?.active ?? 0}</strong><span className="text-[10px] text-[#777770]">Pending tasks</span></span>
            <span><strong className="block text-sm">{section === 'messages' ? conversations : section === 'reports' ? reviewed : overdue.length}</strong>
              <span className="text-[10px] text-[#777770]">{section === 'messages' ? 'Request threads' : section === 'reports' ? 'Reviewed docs' : 'Overdue requests'}</span></span>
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
  const pending = documents.filter((doc) => documentStatus(doc) === 'Uploaded').length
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
  if (!items.length) return <Empty>No work matches this view.</Empty>
  return <div className="divide-y divide-[#f1f1ed]">{items.map((item) => <button key={item.kind + item.id} onClick={() => onTask(item)}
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
          <Field label="Calendar month" type="month" value={month} onChange={(event) => {
            const nextMonth = event.target.value
            if (nextMonth) update(() => { setMode('calendar'); setMonth(nextMonth); setDay('') })
          }} />
          <div className="mt-3 grid grid-cols-7 gap-1 text-center text-xs">
            {['Su', 'Mo', 'Tu', 'We', 'Th', 'Fr', 'Sa'].map((weekday) => <span className="py-2 text-[#777770]" key={weekday}>{weekday}</span>)}
            {Array.from({ length: first }, (_, index) => <span key={'blank-' + index} />)}
            {Array.from({ length: days }, (_, index) => {
              const date = month + '-' + String(index + 1).padStart(2, '0')
              const count = (mode === 'calendar' ? result?.days[date] : visibleSummary?.items.filter((item) => item.due_on === date).length) ?? 0
              return <button key={date} aria-label={formatDate(date) + ', ' + count + ' deadlines'} aria-pressed={day === date}
                className={'min-h-9 rounded-lg border ' + (day === date ? 'border-[#14a800] bg-[#e8f5e5]' : 'border-[#eeeeea] hover:bg-[#f5f5f1]')}
                onClick={() => update(() => { setMode('calendar'); setDay(date) })}>
                {index + 1}{count > 0 && <span className="block text-[9px] text-[#168708]">{count}</span>}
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
  const statuses = ['Approved', 'Uploaded', 'Rejected', 'Unavailable']
  return <div className="space-y-5">
    <div className="grid gap-4 md:grid-cols-3">
      <Stat label="Documents reviewed" value={reviewed.length} icon={Files} />
      <Stat label="Average time to complete a request" value={average === null ? '—' : average.toFixed(1) + ' days'} icon={Clock3} />
      <Stat label="Rejection rate" value={percent(reviewed.filter((doc) => doc.decision === 'rejected').length, reviewed.length) + '%'} icon={AlertTriangle} />
    </div>
    <Panel title="Document activity" action={allowExport && <button className={secondary} onClick={() => exportRegister(documents)}><Download size={15} /> Export report</button>}>
      <div className="space-y-4 p-5">{statuses.map((status) => {
        const count = documents.filter((doc) => documentStatus(doc) === status).length
        return <div key={status}><div className="flex justify-between text-xs"><span>{status}</span><strong>{count}</strong></div>
          <progress className="mt-1 h-1.5 w-full accent-[#14a800]" max={Math.max(1, documents.length)} value={count} /></div>
      })}</div>
    </Panel>
  </div>
}

type StorageSettings = {
  selected: string | null
  connections: { id: string; name: string; provider: string; enabled: boolean }[]
  transfers: { copied: number; pending: number; failed: number; blocked: number }
}
const providers = [['google_drive', 'Google Drive'], ['google_cloud_storage', 'Google Cloud Storage'], ['google_sheets', 'Google Sheets'], ['dropbox', 'Dropbox'],
  ['onedrive', 'Microsoft OneDrive'], ['sharepoint', 'SharePoint'], ['box', 'Box'], ['s3', 'Amazon S3']]

export function IntegrationsView({ workspace }: { workspace: Workspace }) {
  const [settings, setSettings] = useState<StorageSettings | null>(null)
  const [selected, setSelected] = useState('')
  const [error, setError] = useState('')
  const [status, setStatus] = useState('')
  const [busy, setBusy] = useState(false)
  const path = 'workspaces/' + workspace.id + '/document-storage'
  useEffect(() => {
    const controller = new AbortController()
    portal<StorageSettings>(path, { signal: controller.signal }).then((data) => { setSettings(data); setSelected(data.selected ?? '') })
      .catch((error: Error) => { if (!controller.signal.aborted) setError(error.message) })
    return () => controller.abort()
  }, [path])

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    setBusy(true); setError(''); setStatus('')
    try {
      await portal(path, { method: 'PUT', data: { selected_connection: selected || null } })
      setSettings(await portal<StorageSettings>(path))
      setStatus('Storage destination saved.')
    } catch (error) {
      setError((error as Error).message)
    } finally {
      setBusy(false)
    }
  }

  return <div className="space-y-5">
    <Feedback>{error}</Feedback>
    <Panel title="Document storage" detail="New documents use the workspace’s selected destination.">
      {settings ? <form onSubmit={save} className="space-y-4 p-5">
        <label className="block text-xs font-medium">Storage destination<select className={field} value={selected} onChange={(event) => setSelected(event.target.value)}>
          <option value="">Private Supabase storage</option>{settings.connections.map((item) => <option key={item.id} value={item.id} disabled={!item.enabled}>{item.name}</option>)}
        </select></label>
        <p className="text-xs text-[#777770]">{settings.transfers.copied} copied · {settings.transfers.pending} pending · {settings.transfers.failed} failed · {settings.transfers.blocked} blocked</p>
        <button className={primary} disabled={busy || selected === (settings.selected ?? '')}>Save destination</button>
        {status && <p role="status" className="text-xs text-[#168708]">{status}</p>}
      </form> : !error && <Empty>Loading storage settings…</Empty>}
    </Panel>
    <div className="grid gap-4 md:grid-cols-2 xl:grid-cols-3">
      {providers.map(([id, name]) => {
        const connections = settings?.connections.filter((item) => item.provider === id && item.enabled) ?? []
        return <section key={id} className={panel + ' space-y-3 p-5'}>
          <div className="flex items-center gap-3"><Cloud size={20} className="text-[#669e60]" /><h2 className="text-sm font-semibold">{name}</h2></div>
          {settings && <Status label={connections.length ? 'Connected' : 'Requires setup'} />}
          {connections.map((item) => <button key={item.id} className={secondary} onClick={() => setSelected(item.id)}>{item.name}</button>)}
        </section>
      })}
    </div>
  </div>
}
