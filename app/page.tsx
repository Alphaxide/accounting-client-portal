'use client'

import { useEffect, useState, type FormEvent } from 'react'
import {
  Bell, Building2, CalendarDays, ChartNoAxesColumn, CheckSquare, ChevronDown, CircleHelp, Cloud, Files,
  LayoutDashboard, Menu, MessageSquare, Plus, Search, Settings2, X,
} from 'lucide-react'
import { AdminView } from '@/components/portal-admin'
import { MessagesView } from '@/components/portal-messages'
import { CompanyDrawer } from '@/components/portal-company'
import { DocumentDrawer, RequestDrawer, RequestModal, UploadModal } from '@/components/portal-details'
import { ClientsView, Dashboard, DocumentsView, IntegrationsView, ReportsView, RequestsView, TasksView, type View } from '@/components/portal-views'
import { Empty, Feedback, Field, Panel, Surface, field, panel, primary, secondary } from '@/components/portal-ui'
import {
  documentStatus, formatDate, formatTime, portal, PortalError, readIdentity, readWorkspace, roleNames, todayInNairobi,
  type DocumentRecord, type Identity, type RequestRecord, type WorkItem, type WorkspaceData,
} from '@/lib/portal'

const navigation = [
  { id: 'overview', firm: 'Overview', client: 'My overview', icon: LayoutDashboard },
  { id: 'clients', firm: 'Clients', client: '', icon: Building2 },
  { id: 'documents', firm: 'Documents', client: 'My documents', icon: Files },
  { id: 'requests', firm: 'Requests', client: 'Document requests', icon: Files },
  { id: 'tasks', firm: 'Tasks & deadlines', client: 'Tasks & deadlines', icon: CheckSquare },
  { id: 'reports', firm: 'Reports', client: '', icon: ChartNoAxesColumn },
  { id: 'messages', firm: 'Messages', client: 'Messages', icon: MessageSquare },
  { id: 'integrations', firm: 'Integrations', client: 'Connected apps', icon: Cloud },
] as const

type Dialog =
  | { type: 'document'; key: string }
  | { type: 'request'; id: string }
  | { type: 'upload'; request?: RequestRecord; replacement?: DocumentRecord }
  | { type: 'task'; item: WorkItem }
  | { type: 'company'; engagement?: string }
  | { type: 'create' | 'help' | 'search' }

export default function Page() {
  const [identity, setIdentity] = useState<Identity | null>(null)
  const [sessionLoading, setSessionLoading] = useState(true)
  const [sessionError, setSessionError] = useState('')
  const [workspaceId, setWorkspaceId] = useState('')
  const [current, setCurrent] = useState<WorkspaceData | null>(null)
  const [workspaceError, setWorkspaceError] = useState('')
  const [view, setView] = useState<View>('overview')
  const [search, setSearch] = useState('')
  const [mobile, setMobile] = useState(false)
  const [profile, setProfile] = useState(false)
  const [notifications, setNotifications] = useState(false)
  const [notificationRead, setNotificationRead] = useState('')
  const [engagementId, setEngagementId] = useState('')
  const [dialog, setDialog] = useState<Dialog | null>(null)
  const [revision, setRevision] = useState(0)
  const [toast, setToast] = useState('')
  const [sessionRevision, setSessionRevision] = useState(0)
  const workspace = identity?.workspaces.find((item) => item.id === workspaceId)
  const data = current?.navigation.id === workspaceId ? current : null
  const isClient = workspace?.kind === 'client'
  const readKey = identity && workspace ? 'ledgerly-read:' + identity.email + ':' + workspace.id : ''

  useEffect(() => {
    setNotificationRead(readKey ? localStorage.getItem(readKey) ?? '' : '')
  }, [readKey])

  useEffect(() => {
    const controller = new AbortController()
    readIdentity(controller.signal).then((account) => {
      setIdentity(account)
      const saved = localStorage.getItem('ledgerly-workspace')
      setWorkspaceId(account.workspaces.find((item) => item.id === saved)?.id ?? account.workspaces[0]?.id ?? '')
      if (!account.workspaces.length && account.platformAdmin) setView('admin')
      setSessionError('')
    }).catch((error: Error) => {
      if (controller.signal.aborted) return
      if (!(error instanceof PortalError && error.status === 401)) setSessionError(error.message)
    }).finally(() => { if (!controller.signal.aborted) setSessionLoading(false) })
    return () => controller.abort()
  }, [sessionRevision])

  useEffect(() => {
    if (!workspace) return
    const controller = new AbortController()
    readWorkspace(workspace, controller.signal).then((value) => { setCurrent(value); setWorkspaceError('') })
      .catch((error: Error) => {
        if (controller.signal.aborted) return
        if (error instanceof PortalError && error.status === 401) {
          setIdentity(null)
          setCurrent(null)
          setDialog(null)
          setSessionError(error.message)
        } else {
          setCurrent(null)
          setWorkspaceError(error.message)
        }
      })
    return () => controller.abort()
  }, [workspace, revision])

  useEffect(() => {
    if (!workspace) return
    const refresh = () => { if (!document.hidden) setRevision((value) => value + 1) }
    const activeScans = data?.documents.some((doc) => doc.scan_status === 'pending')
    const interval = window.setInterval(refresh, activeScans ? 15_000 : 60_000)
    document.addEventListener('visibilitychange', refresh)
    return () => { window.clearInterval(interval); document.removeEventListener('visibilitychange', refresh) }
  }, [workspace, data])

  useEffect(() => {
    if (!toast) return
    const timeout = window.setTimeout(() => setToast(''), 4500)
    return () => window.clearTimeout(timeout)
  }, [toast])

  async function signIn(email: string, password: string, remember: boolean, kind: 'firm' | 'client') {
    await portal('sign-in', { data: { email, password, remember } })
    const account = await readIdentity()
    setIdentity(account)
    const target = account.workspaces.find((item) => item.kind === kind) ?? account.workspaces[0]
    switchWorkspace(target?.id ?? '')
    if (!target && account.platformAdmin) setView('admin')
    setSessionError('')
  }

  async function signOut() {
    setProfile(false)
    setMobile(false)
    setNotifications(false)
    setDialog(null)
    setCurrent(null)
    setIdentity(null)
    setView('overview')
    setSessionLoading(true)
    try {
      await portal('sign-out', { data: {} })
      setSessionError('')
    } catch (error) {
      setSessionError((error as Error).message)
    } finally {
      setSessionLoading(false)
    }
  }

  function switchWorkspace(id: string) {
    setWorkspaceId(id)
    if (id) localStorage.setItem('ledgerly-workspace', id)
    setWorkspaceError('')
    setCurrent(null)
    setDialog(null)
    setEngagementId('')
    setNotificationRead('')
    setNotifications(false)
    setProfile(false)
    setMobile(false)
    setView('overview')
    setSearch('')
  }

  function navigate(next: View) {
    setView(next)
    setMobile(false)
    setProfile(false)
    setNotifications(false)
    if (next !== 'documents') setEngagementId('')
    if (next === 'requests' || next === 'documents') reload()
  }

  function reload(note?: string) {
    setRevision((value) => value + 1)
    if (note) setToast(note)
  }

  function showDocument(doc: DocumentRecord) {
    setDialog({ type: 'document', key: doc.key })
  }

  function showRequest(request: RequestRecord) {
    setDialog({ type: 'request', id: request.id })
  }

  function showTask(item: WorkItem) {
    const request = item.kind === 'document_request' && data?.requests.find((request) => request.id === item.id)
    if (request) showRequest(request)
    else setDialog({ type: 'task', item })
  }

  if (sessionLoading) return <main className="grid min-h-screen place-items-center bg-[#f7f7f5] text-sm text-[#62625d]">Checking your session…</main>

  if (!identity) return <LoginScreen onLogin={signIn} sessionError={sessionError}
    onRetry={() => { setSessionLoading(true); setSessionRevision((value) => value + 1) }} />

  const canManage = identity.platformAdmin || !!workspace?.roles.some((role) => role === 'client_admin_it' || role === 'firm_admin_it')
  const canStore = isClient && !!workspace.roles.some((role) => role === 'client_owner' || role === 'client_admin_it')
  const canUpload = !!data?.uploadEntities.length
  const engagements = data?.navigation.engagements.filter((item) => item.can_review_documents && item.entities.length) ?? []
  const documents = data?.documents.filter((doc) => !engagementId || doc.scope.endsWith('/' + engagementId)) ?? []
  const requests = data?.requests ?? []
  const showUpload = canUpload ? () => setDialog({ type: 'upload' }) : undefined
  const showCreate = engagements.length ? () => setDialog({ type: 'create' }) : undefined
  const selectedDoc = dialog?.type === 'document' ? data?.documents.find((doc) => doc.key === dialog.key) : undefined
  const selectedRequest = dialog?.type === 'request' ? requests.find((request) => request.id === dialog.id) : undefined
  const activeLabel = navigation.find((item) => item.id === view)
  const title = view === 'admin' ? 'Admin settings' : view === 'overview' ? (workspace?.name ?? 'Workspace')
    : (isClient ? activeLabel?.client : activeLabel?.firm) || 'Workspace'
  const today = data?.work?.today ?? todayInNairobi()
  const overdue = requests.filter((request) => !request.completed_at && !!request.due_on && request.due_on < today)
  const activity = data?.documents.slice(0, 3) ?? []
  const activityKey = JSON.stringify([overdue.map((item) => item.id), activity.map((item) => item.version_id)])
  const initials = (workspace?.name ?? 'Ledgerly').split(/\s+/).map((part) => part[0]).slice(0, 2).join('').toUpperCase()
  const close = () => setDialog(null)
  const term = search.trim().toLowerCase()
  const includesTerm = (...values: (string | null)[]) => !!term && values.some((value) => value?.toLowerCase().includes(term))
  const foundDocs = dialog?.type === 'search' ? data?.documents.filter((doc) =>
    includesTerm(doc.filename, doc.client, doc.entity_name, doc.category)) ?? [] : []
  const foundRequests = dialog?.type === 'search' ? requests.filter((request) =>
    includesTerm(request.title, request.client_name, request.entity_name, request.category)) : []
  const foundClients = dialog?.type === 'search' ? data?.navigation.engagements.filter((item) =>
    includesTerm(item.client_name, item.service_scope, ...item.entities.map((entity) => entity.name))) ?? [] : []

  return <div className="min-h-screen bg-[#f7f7f5] text-[#202124]">
    {mobile && <button className="fixed inset-0 z-30 bg-black/25 lg:hidden" aria-label="Close navigation overlay" onClick={() => setMobile(false)} />}
    <aside className={`fixed inset-y-0 left-0 z-40 flex w-[244px] flex-col border-r border-[#e7e7e3] bg-white transition-transform lg:translate-x-0 ${mobile ? 'translate-x-0' : '-translate-x-full'}`}>
      <div className="flex h-[72px] items-center justify-between border-b border-[#eeeeea] px-6">
        <button className="flex items-center gap-2.5" onClick={() => navigate('overview')} aria-label="Go to Ledgerly home">
          <span className="flex h-8 w-8 items-center justify-center rounded-md bg-[#14a800] text-sm font-bold text-white">L</span>
          <span className="text-[17px] font-semibold tracking-[-0.03em]">ledgerly</span>
        </button>
        <button className="rounded-md p-1 text-[#7a7a74] lg:hidden" onClick={() => setMobile(false)} aria-label="Close navigation"><X size={18} /></button>
      </div>
      <div className="border-b border-[#eeeeea] px-4 py-4">
        <label className="flex items-center gap-2 rounded-lg border border-[#e5e5df] bg-[#fafaf8] px-3 py-2.5">
          <span className={`flex h-8 w-8 shrink-0 items-center justify-center rounded-md text-xs font-bold ${isClient ? 'bg-[#dceeff] text-[#236294]' : 'bg-[#e6f5e2] text-[#1f7a13]'}`}>{initials}</span>
          <select aria-label="Switch workspace" className="min-w-0 flex-1 bg-transparent text-xs font-semibold" value={workspaceId}
            onChange={(event) => switchWorkspace(event.target.value)}>
            {!identity.workspaces.length && <option value="">No workspaces</option>}
            {identity.workspaces.map((item) => <option key={item.id} value={item.id}>{item.name}</option>)}
          </select>
        </label>
      </div>
      <nav className="flex-1 overflow-y-auto px-3 py-5" aria-label="Primary navigation">
        {workspace && <><p className="px-3 pb-2 text-[10px] font-semibold uppercase tracking-wider text-[#777770]">Workspace</p>
          {navigation.filter((item) => (!isClient || item.client) && (item.id !== 'integrations' || canStore)).map(({ id, firm, client, icon: OriginalIcon }) => {
            const Icon = OriginalIcon
            const count = id === 'requests' ? requests.filter((request) => !request.completed_at).length
              : id === 'documents' && !isClient ? documents.filter((doc) => doc.can_review).length : 0
            return <button key={id} aria-current={view === id ? 'page' : undefined} onClick={() => navigate(id)}
              className={`mb-1 flex w-full items-center gap-3 rounded-lg px-3 py-2.5 text-left text-[13px] font-medium ${view === id ? 'bg-[#eaf6e7] text-[#168708]' : 'text-[#62625d] hover:bg-[#f5f5f1]'}`}>
              <Icon size={17} strokeWidth={1.8} />{isClient ? client : firm}
              {count > 0 && <span className="ml-auto rounded-full bg-[#f0f0eb] px-1.5 py-0.5 text-[10px] text-[#62625d]">{count}</span>}
            </button>
          })}
        </>}
        {(canManage || !workspace) && <p className="px-3 pb-2 pt-7 text-[10px] font-semibold uppercase tracking-wider text-[#777770]">Manage</p>}
        {canManage && <button onClick={() => navigate('admin')} className={`mb-1 flex w-full items-center gap-3 rounded-lg px-3 py-2.5 text-[13px] font-medium ${view === 'admin' ? 'bg-[#eaf6e7] text-[#168708]' : 'text-[#62625d] hover:bg-[#f5f5f1]'}`}>
          <Settings2 size={17} /> Admin settings
        </button>}
        <button onClick={() => { setDialog({ type: 'help' }); setMobile(false) }} className="flex w-full items-center gap-3 rounded-lg px-3 py-2.5 text-[13px] font-medium text-[#62625d] hover:bg-[#f5f5f1]">
          <CircleHelp size={17} /> Help center
        </button>
      </nav>
      <div className="border-t border-[#eeeeea] p-4"><div className="flex items-center gap-3 text-xs">
        <div className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-[#282828] font-semibold text-white">{identity.email.slice(0, 2).toUpperCase()}</div>
        <div className="min-w-0"><p className="truncate font-semibold" title={identity.email}>{identity.email}</p>
          <p className="truncate text-[11px] text-[#777770]">{workspace?.roles.map((role) => roleNames[role]).join(', ') || (identity.platformAdmin ? 'Platform administrator' : 'No workspace role')}</p></div>
      </div></div>
    </aside>

    <div className="lg:pl-[244px]">
      <header className="sticky top-0 z-20 flex h-[72px] items-center gap-4 border-b border-[#e7e7e3] bg-white/95 px-4 backdrop-blur sm:px-7">
        <button className="rounded-md p-2 text-[#60605a] lg:hidden" onClick={() => setMobile(true)} aria-label="Open navigation"><Menu size={19} /></button>
        {workspace && <form className="relative flex-1 sm:max-w-[360px]" onSubmit={(event) => { event.preventDefault(); if (term && data) setDialog({ type: 'search' }) }}>
          <Search className="absolute left-3 top-1/2 -translate-y-1/2 text-[#9b9b93]" size={17} />
          <input aria-label="Search workspace" value={search} onChange={(event) => setSearch(event.target.value)} placeholder="Search clients, documents, requests..."
            className="h-10 w-full rounded-lg border border-[#e3e3de] bg-[#fafaf8] pl-10 pr-4 text-xs outline-none focus:border-[#8bcf7e]" />
        </form>}
        <div className="ml-auto flex items-center gap-2">
          <button className="relative rounded-lg p-2 text-[#66665f] hover:bg-[#f4f4f0]" onClick={() => { setNotifications(!notifications); setProfile(false) }}
            aria-label="Notifications" aria-expanded={notifications}>
            <Bell size={18} />{(overdue.length > 0 || activity.length > 0) && notificationRead !== activityKey &&
              <span className="absolute right-1.5 top-1.5 h-1.5 w-1.5 rounded-full bg-[#e35b45]" />}
          </button>
          <button className="hidden rounded-lg p-2 text-[#66665f] hover:bg-[#f4f4f0] sm:block" onClick={() => setDialog({ type: 'help' })} aria-label="Help"><CircleHelp size={18} /></button>
          <div className="h-7 w-px bg-[#e9e9e4]" />
          <button className="flex items-center gap-2" aria-label="Profile menu" aria-expanded={profile} onClick={() => { setProfile(!profile); setNotifications(false) }}>
            <span className="flex h-8 w-8 items-center justify-center rounded-full bg-[#282828] text-[10px] font-semibold text-white">{identity.email.slice(0, 2).toUpperCase()}</span>
            <ChevronDown size={14} className="text-[#96968e]" />
          </button>
        </div>
        {profile && <div className={panel + ' absolute right-4 top-[62px] z-30 w-60 space-y-3 p-4 shadow-xl'}>
          <p className="break-all text-xs font-semibold">{identity.email}</p>
          {isClient && <button className={secondary + ' mr-2'} onClick={() => { setProfile(false); setDialog({ type: 'company' }) }}>Company profile</button>}
          <button className={secondary} onClick={() => void signOut()}>Sign out</button>
        </div>}
        {notifications && <div className={panel + ' absolute right-4 top-[62px] z-30 w-[min(320px,calc(100vw-2rem))] shadow-xl'}>
          <Panel title="Notifications" action={<button className="text-xs font-semibold text-[#168708]" onClick={() => {
              setNotificationRead(activityKey)
              if (readKey) localStorage.setItem(readKey, activityKey)
            }}>Mark all read</button>}>
            {overdue.length > 0 && <button className="flex w-full items-center gap-2 px-4 py-3 text-left text-xs hover:bg-[#fafaf8]" onClick={() => navigate('requests')}>
              <CalendarDays size={16} /> {overdue.length} overdue {overdue.length === 1 ? 'request' : 'requests'}
            </button>}
            {activity.map((doc) => <button key={doc.key} className="block w-full px-4 py-3 text-left text-xs hover:bg-[#fafaf8]"
              onClick={() => { setNotifications(false); showDocument(doc) }}><span className="block truncate font-semibold">{doc.filename}</span>
              <span className="text-[11px] text-[#777770]">{documentStatus(doc)} · {formatTime(doc.uploaded_at)}</span>
            </button>)}
            {!activity.length && !overdue.length && <Empty>All caught up.</Empty>}
          </Panel>
        </div>}
      </header>

      <main className="mx-auto max-w-[1440px] px-4 py-7 sm:px-7 lg:px-10">
        <div className="mb-7 flex flex-col justify-between gap-4 sm:flex-row sm:items-end">
          <div><p className="mb-1 text-xs font-medium text-[#777770]">{workspace ? workspace.name + ' · ' : ''}{formatDate(today)}</p>
            <h1 className="text-[26px] font-semibold tracking-[-0.04em]">{title}</h1></div>
          <div className="flex flex-wrap gap-2">
            {showUpload && <button onClick={showUpload} className={primary}><Plus size={16} /> Upload documents</button>}
            {showCreate && <button onClick={showCreate} className={primary}><Plus size={16} /> New request</button>}
            {isClient && <button className={secondary} onClick={() => navigate('messages')}>Message accountant</button>}
            {!isClient && canManage && view !== 'admin' && <button className={secondary} onClick={() => navigate('admin')}>Invite user</button>}
          </div>
        </div>
        {view === 'admin' && canManage ? <AdminView key={workspaceId} workspace={workspace} email={identity.email} platform={identity.platformAdmin} onSaved={() => reload()} />
          : !workspace ? <Panel title="Workspace access"><Empty>Your account has no active workspace membership.</Empty></Panel>
            : !data ? <Panel title="Workspace">
              {workspaceError ? <div className="space-y-3 p-5"><Feedback>{workspaceError}</Feedback><button className={secondary} onClick={() => reload()}>Retry</button></div>
                : <Empty>Loading your workspace…</Empty>}
            </Panel> : <>
              {view === 'overview' && <Dashboard data={data} onNavigate={navigate} onSelect={showDocument} onTask={showTask} onUpload={showUpload} />}
              {view === 'clients' && <ClientsView engagements={data.navigation.engagements} documents={data.documents} requests={requests}
                onOpen={(id) => { setEngagementId(id); setSearch(''); navigate('documents') }} onCompany={(engagement) => setDialog({ type: 'company', engagement })} />}
              {view === 'documents' && <div className="space-y-3">
                {engagementId && <button className={secondary} onClick={() => setEngagementId('')}>Show all assigned clients</button>}
                <DocumentsView key={workspaceId} documents={documents} isClient={isClient} onSelect={showDocument} onUpload={showUpload} search={search} onSearch={setSearch} />
              </div>}
              {view === 'requests' && <RequestsView key={workspaceId} requests={requests} today={today} onSelect={showRequest} onCreate={showCreate} />}
              {view === 'tasks' && (data.work ? <TasksView key={workspaceId} workspace={workspaceId} summary={data.work} revision={revision} onTask={showTask} />
                : <Panel title="Tasks & deadlines"><Empty>Your role has no operational work items.</Empty></Panel>)}
              {view === 'reports' && <ReportsView documents={data.documents} requests={requests} />}
              {view === 'messages' && <MessagesView key={workspaceId} workspace={workspace} engagements={data.navigation.engagements} requests={requests} documents={data.documents} today={today} onRequest={showRequest} onDocument={showDocument} />}
              {view === 'integrations' && canStore && <IntegrationsView key={workspaceId} workspace={workspace} />}
            </>}
      </main>
    </div>

    {selectedDoc && <DocumentDrawer key={selectedDoc.key} doc={selectedDoc} onClose={close} onSaved={() => reload('Document updated.')}
      canReplace={isClient && !!data?.uploadEntities.some((entity) => entity.id === selectedDoc.entity_id)}
      onReplace={() => setDialog({ type: 'upload', replacement: selectedDoc })} />}
    {selectedRequest && <RequestDrawer key={selectedRequest.id} request={selectedRequest} isClient={isClient} onClose={close}
      canUpload={isClient && !!data?.uploadEntities.some((entity) => entity.id === selectedRequest.entity_id)}
      onUpload={() => setDialog({ type: 'upload', request: selectedRequest })} onSaved={() => reload('Request updated.')}
      onDocument={(id) => {
        const doc = data?.documents.find((document) => document.document_id === id && document.scope === selectedRequest.scope)
        if (doc) showDocument(doc)
        else setToast('This attachment is unavailable in the current document view.')
      }} />}
    {dialog?.type === 'upload' && data && <UploadModal workspace={workspaceId} entities={data.uploadEntities} request={dialog.request}
      replacement={dialog.replacement} publishableKey={identity.publishableKey} onClose={close} onSaved={() => reload('Upload submitted for scanning.')} />}
    {dialog?.type === 'create' && data && <RequestModal workspace={workspaceId} engagements={engagements} onClose={close} onSaved={() => reload('Document request created.')} />}
    {dialog?.type === 'search' && <Surface title="Search results" eyebrow="Workspace" onClose={close}>
      <p className="break-words text-xs text-[#777770]">{search.trim()}</p>
      {!foundDocs.length && !foundRequests.length && !foundClients.length && <Empty>No matching records in this workspace.</Empty>}
      {foundDocs.length > 0 && <section className="space-y-2"><h3 className="text-xs font-semibold">Documents</h3>
        {foundDocs.slice(0, 10).map((doc) => <button className={secondary + ' w-full justify-start break-all text-left'} key={doc.key}
          onClick={() => showDocument(doc)}>{doc.filename} · {doc.client}</button>)}</section>}
      {foundRequests.length > 0 && <section className="space-y-2"><h3 className="text-xs font-semibold">Requests</h3>
        {foundRequests.slice(0, 10).map((request) => <button className={secondary + ' w-full justify-start break-all text-left'} key={request.id}
          onClick={() => showRequest(request)}>{request.title} · {request.client_name}</button>)}</section>}
      {foundClients.length > 0 && <section className="space-y-2"><h3 className="text-xs font-semibold">Clients</h3>
        {foundClients.slice(0, 10).map((client) => <button className={secondary + ' w-full justify-start text-left'} key={client.id}
          onClick={() => setDialog({ type: 'company', engagement: client.id })}>{client.client_name} · {client.service_scope}</button>)}</section>}
    </Surface>}
    {dialog?.type === 'help' && <Surface title="Help center" eyebrow="Workspace" onClose={close}>
      <dl className="space-y-3 text-xs"><div><dt className="font-semibold">Documents</dt><dd>Open a document for its review status, timeline, and available downloads.</dd></div>
        <div><dt className="font-semibold">Requests</dt><dd>Open a request to reply, attach a file, or review a client response.</dd></div>
        <div><dt className="font-semibold">Workspace access</dt><dd>Ask your workspace administrator to review your membership and entity assignments.</dd></div></dl>
    </Surface>}
    {dialog?.type === 'company' && <CompanyDrawer workspace={workspaceId} engagement={dialog.engagement} onClose={close} />}
    {dialog?.type === 'task' && <TaskDrawer item={dialog.item} workspace={workspaceId} onClose={close} onSaved={() => reload('Task updated.')} />}
    {toast && <div role="status" className="fixed bottom-5 right-5 z-50 max-w-[360px] rounded-lg bg-[#282828] px-4 py-3 text-xs text-white shadow-xl">{toast}</div>}
  </div>
}

function LoginScreen({ onLogin, sessionError, onRetry }: {
  onLogin: (email: string, password: string, remember: boolean, kind: 'firm' | 'client') => Promise<void>
  sessionError: string; onRetry: () => void
}) {
  const [kind, setKind] = useState<'firm' | 'client'>('firm')
  const [email, setEmail] = useState('')
  const [step, setStep] = useState<'login' | 'email' | 'code' | 'password'>('login')
  const [invite, setInvite] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [notice, setNotice] = useState('')

  useEffect(() => {
    const mode = new URLSearchParams(window.location.search).get('mode')
    if (mode === 'invite' || mode === 'recovery') {
      setInvite(mode === 'invite')
      setStep('code')
    }
  }, [])

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (busy) return
    const data = new FormData(event.currentTarget)
    const password = String(data.get('password') ?? '')
    setBusy(true); setError(''); setNotice('')
    try {
      if (step === 'login') {
        await onLogin(email, password, data.has('remember'), kind)
      } else if (step === 'email') {
        await portal('recover', { data: { email } })
        setNotice('If the account exists, check your email for a recovery code.')
        setStep('code')
      } else if (step === 'code') {
        await portal('verify-recovery', { data: { email, code: String(data.get('code') ?? ''), mode: invite ? 'invite' : 'recovery' } })
        setStep('password')
      } else {
        if (password !== data.get('confirm')) throw new Error('The passwords must match.')
        await portal('reset-password', { data: { password } })
        setNotice('Password saved. You can now sign in.')
        setStep('login')
        window.history.replaceState(null, '', '/')
      }
    } catch (error) {
      setError((error as Error).message)
    } finally {
      setBusy(false)
    }
  }

  const tab = (active: boolean) => 'rounded-lg px-3 py-3 text-left text-xs font-semibold transition ' +
    (active ? 'bg-white text-[#168708] shadow-sm' : 'text-[#777770]')
  const heading = step === 'login' ? 'Sign in to Ledgerly' : invite ? 'Accept your invitation' : 'Reset your password'
  const button = { login: 'Continue as ' + (kind === 'firm' ? 'accounting team' : 'business client'),
    email: 'Send recovery code', code: 'Verify code', password: 'Save password' }[step]

  return <main className="flex min-h-screen bg-[#f7f7f5] text-[#202124]">
    <section className="hidden w-[46%] flex-col justify-between bg-[#173b1a] p-10 text-white lg:flex">
      <div><div className="flex items-center gap-2.5"><span className="flex h-9 w-9 items-center justify-center rounded-lg bg-[#14a800] text-sm font-bold">L</span>
        <span className="text-lg font-semibold tracking-[-0.04em]">ledgerly</span></div>
        <div className="mt-28 max-w-md"><p className="text-xs font-semibold uppercase tracking-[0.18em] text-[#b7e4ae]">Secure client workspaces</p>
          <h1 className="mt-5 text-5xl font-semibold leading-[1.05] tracking-[-0.06em]">Keep every filing, request, and deadline moving.</h1>
          <p className="mt-6 text-sm leading-6 text-[#d5e7d2]">A shared document workspace built for accounting teams and the businesses they support.</p>
        </div>
      </div>
    </section>
    <section className="flex flex-1 items-center justify-center px-5 py-10 sm:px-10">
      <div className="w-full max-w-[430px]">
        <div className="mb-10 flex items-center gap-2.5 lg:hidden"><span className="flex h-9 w-9 items-center justify-center rounded-lg bg-[#14a800] text-sm font-bold text-white">L</span>
          <span className="text-lg font-semibold tracking-[-0.04em]">ledgerly</span></div>
        <div className="mb-8">
          <p className="text-xs font-semibold uppercase tracking-[0.14em] text-[#168708]">Welcome back</p>
          <h2 className="mt-2 text-3xl font-semibold tracking-[-0.05em]">{heading}</h2>
          {step === 'login' && <p className="mt-2 text-sm text-[#777770]">Choose your workspace to continue.</p>}
        </div>
        {step === 'login' && <div className="mb-6 grid grid-cols-2 gap-2 rounded-xl bg-[#edede8] p-1">
          <button onClick={() => setKind('firm')} aria-pressed={kind === 'firm'} className={tab(kind === 'firm')}>
            <span className="block">Accounting team</span><span className="mt-1 block text-[10px] font-normal">Manage client work</span>
          </button>
          <button onClick={() => setKind('client')} aria-pressed={kind === 'client'} className={tab(kind === 'client')}>
            <span className="block">Business client</span><span className="mt-1 block text-[10px] font-normal">Access your portal</span>
          </button>
        </div>}
        {sessionError && <div className="mb-4 space-y-2"><Feedback>{sessionError}</Feedback><button className={secondary} onClick={onRetry}>Check session again</button></div>}
        <form key={step} onSubmit={submit} className="space-y-4">
          {step !== 'password' && <Field label="Work email" type="email" autoComplete="username" value={email} maxLength={254}
            required onChange={(event) => setEmail(event.target.value)} />}
          {(step === 'login' || step === 'password') && <Field label={step === 'password' ? 'New password' : 'Password'}
            name="password" type="password" autoComplete={step === 'login' ? 'current-password' : 'new-password'} required minLength={step === 'password' ? 12 : undefined} />}
          {step === 'password' && <Field label="Confirm password" name="confirm" type="password" autoComplete="new-password" required minLength={12} />}
          {step === 'code' && <Field label={invite ? 'Invitation code' : 'Recovery code'} name="code" autoComplete="one-time-code" inputMode="numeric" pattern="[0-9]{6,10}" required />}
          {step === 'login' && <div className="flex items-center justify-between gap-2 text-xs">
            <label className="flex items-center gap-2 text-[#777770]"><input name="remember" type="checkbox" defaultChecked className="accent-[#14a800]" /> Keep me signed in</label>
            <button type="button" onClick={() => { setStep('email'); setInvite(false); setError('') }} className="font-semibold text-[#168708]">Forgot password?</button>
          </div>}
          <Feedback>{error}</Feedback>
          {notice && <p role="status" className="text-xs text-[#168708]">{notice}</p>}
          <button type="submit" disabled={busy} className="h-11 w-full rounded-lg bg-[#14a800] text-sm font-semibold text-white shadow-sm hover:bg-[#108e00] disabled:opacity-50">
            {busy ? 'Please wait…' : button}
          </button>
          {step !== 'login' && <button type="button" className={secondary} onClick={() => {
            setStep('login'); setInvite(false); setError(''); setNotice(''); window.history.replaceState(null, '', '/')
          }}>Back to sign in</button>}
        </form>
      </div>
    </section>
  </main>
}

type PayePeriod = {
  entity_name: string; status: 'open' | 'submitted' | 'approved' | 'closed'; period_start: string; period_end: string
  can_prepare: boolean; can_review: boolean; return_note: string | null
  reconciliation: { payroll_total: string; return_total: string; note: string } | null
  filing: { reference: string; filed_on: string } | null
  requirements: { code: string; label: string; filename: string | null; phase: string; required: boolean }[]
  eligible_documents: { id: string; filename: string }[]
}

function TaskDrawer({ item, workspace, onClose, onSaved }: { item: WorkItem; workspace: string; onClose: () => void; onSaved: () => void }) {
  const [period, setPeriod] = useState<PayePeriod | null>(null)
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const path = 'workspaces/' + workspace + '/paye/' + item.id
  useEffect(() => {
    if (!item.paye) return
    const controller = new AbortController()
    portal<PayePeriod>(path, { signal: controller.signal }).then(setPeriod)
      .catch((error: Error) => { if (!controller.signal.aborted) setError(error.message) })
    return () => controller.abort()
  }, [item.paye, path])

  async function change(event: FormEvent<HTMLFormElement>, operation: string, requirement?: string) {
    event.preventDefault()
    if (busy) return
    const input = Object.fromEntries(new FormData(event.currentTarget))
    if (requirement) input.requirement_code = requirement
    setBusy(true); setError('')
    try {
      await portal(path, { data: { operation, input } })
      setPeriod(await portal<PayePeriod>(path))
      onSaved()
    } catch (error) {
      setError((error as Error).message)
    } finally {
      setBusy(false)
    }
  }

  const preparing = period?.status === 'open' && period.can_prepare
  const filing = period?.status === 'approved' && period.can_prepare
  return <Surface title={item.title} eyebrow="Tasks & deadlines" drawer onClose={onClose}>
    <p className="text-xs">{item.client_name} · {formatDate(item.due_on)}</p>
    <p className="text-xs text-[#777770]">{period?.status ?? item.action_label}</p>
    <Feedback>{error}</Feedback>
    {item.paye && !period && !error && <Empty>Loading PAYE period…</Empty>}
    {period && <>
      <p className="text-xs">{period.entity_name} · {formatDate(period.period_start)} – {formatDate(period.period_end)}</p>
      {period.return_note && <p className="rounded-lg bg-[#fff5db] p-3 text-xs">{period.return_note}</p>}
      <h3 className="text-sm font-semibold">Evidence</h3>
      {period.requirements.map((requirement) => <div key={requirement.code} className="rounded-lg border border-[#eeeeea] p-3 text-xs">
        <p className="font-semibold">{requirement.label} · {requirement.required ? 'Required' : 'Optional'}</p>
        <p className="mt-1">{requirement.filename ?? 'No file linked'}</p>
        {(preparing || filing && requirement.phase === 'filing') && period.eligible_documents.length > 0 &&
          <form onSubmit={(event) => void change(event, 'link', requirement.code)} className="mt-2 space-y-2">
            <select aria-label={'File for ' + requirement.label} name="version_id" className={field} required>
              <option value="">Choose a document</option>{period.eligible_documents.map((doc) => <option value={doc.id} key={doc.id}>{doc.filename}</option>)}
            </select><button className={secondary} disabled={busy}>Link evidence</button>
          </form>}
      </div>)}
      {period.reconciliation && <p className="text-xs">Reconciled {period.reconciliation.payroll_total} payroll · {period.reconciliation.return_total} return</p>}
      {preparing && <><form className="space-y-2" onSubmit={(event) => void change(event, 'reconcile')}>
        <Field name="payroll_total" label="Payroll PAYE total" type="number" step="0.01" min="0" required defaultValue={period.reconciliation?.payroll_total} />
        <Field name="return_total" label="Return PAYE total" type="number" step="0.01" min="0" required defaultValue={period.reconciliation?.return_total} />
        <Field name="note" label="Reconciliation note" required defaultValue={period.reconciliation?.note} />
        <button className={secondary} disabled={busy}>Save reconciliation</button>
      </form><form onSubmit={(event) => void change(event, 'submit')}><button className={primary} disabled={busy}>Submit for approval</button></form></>}
      {period.filing && <p className="text-xs">Filing {period.filing.reference} · {formatDate(period.filing.filed_on)}</p>}
      {filing && <form onSubmit={(event) => void change(event, 'file')} className="space-y-2">
        <Field name="reference" label="Filing reference" required /><Field name="filed_on" label="Filing date" type="date" required />
        <button className={secondary} disabled={busy}>Record filing</button>
      </form>}
      {period.can_review && (period.status === 'submitted' || period.status === 'approved') && <>
        <form onSubmit={(event) => void change(event, period.status === 'submitted' ? 'approve' : 'close')}>
          <button className={primary} disabled={busy}>{period.status === 'submitted' ? 'Approve period' : 'Close period'}</button></form>
        <form className="space-y-2" onSubmit={(event) => void change(event, 'return')}>
          <Field name="note" label="Reason for returning" required /><button className={secondary} disabled={busy}>Return to preparer</button>
        </form>
      </>}
    </>}
  </Surface>
}
