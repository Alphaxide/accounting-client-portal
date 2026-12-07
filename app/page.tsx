'use client'

import { useEffect, useRef, useState, type FormEvent } from 'react'
import Link from 'next/link'
import { AuditArchive, DeliveryView } from '@/components/engagement-delivery'
import { ObjectiveWorkspaces } from '@/components/objective-workspaces'
import {
  Bell, Building2, CalendarDays, ChartNoAxesColumn, CheckSquare, ChevronDown, CircleHelp, ClipboardList, Files,
  LayoutDashboard, Menu, MessageSquare, Plus, Search, Settings2, X,
} from 'lucide-react'
import { LoginScreen } from '@/components/portal-login'
import { AdminView } from '@/components/portal-admin'
import { MessagesView } from '@/components/portal-messages'
import { CompanyDrawer } from '@/components/portal-company'
import { DocumentDrawer, RequestDrawer, RequestModal, UploadModal } from '@/components/portal-details'
import { ClientsView, Dashboard, DocumentsView, FirmBusinessDirectory, FirmBusinessOverview, FirmPortfolioView, ReportsView, RequestsView, TasksView, type View } from '@/components/portal-views'
import { Empty, Feedback, Field, Panel, Surface, field, panel, primary, secondary } from '@/components/portal-ui'
import {
  documentStatus, formatDate, formatTime, portal, PortalError, readIdentity, readWorkspace, roleNames, todayInNairobi,
  type DocumentRecord, type Identity, type RequestRecord, type WorkItem, type WorkspaceData,
} from '@/lib/portal'

const navigation = [
  { id: 'overview', firm: 'Overview', client: 'My overview', icon: LayoutDashboard },
  { id: 'workspaces', firm: 'Workspaces', client: '', icon: ClipboardList },
  { id: 'clients', firm: 'Clients', client: '', icon: Building2 },
  { id: 'documents', firm: 'Documents', client: 'My documents', icon: Files },
  { id: 'requests', firm: 'Requests', client: 'Document requests', icon: Files },
  { id: 'audits', firm: 'Audits', client: '', icon: ClipboardList },
  { id: 'tax', firm: 'Tax filings', client: 'Tax filings', icon: ChartNoAxesColumn },
  { id: 'actions', firm: 'Assigned actions', client: 'Assigned actions', icon: CheckSquare },
  { id: 'tasks', firm: 'Tasks & deadlines', client: 'Tasks & deadlines', icon: CheckSquare },
  { id: 'reports', firm: 'Reports', client: '', icon: ChartNoAxesColumn },
  { id: 'messages', firm: 'Messages', client: 'Messages', icon: MessageSquare },
] as const

type Dialog =
  | { type: 'document'; key: string; version?: string }
  | { type: 'request'; id: string }
  | { type: 'upload'; request?: RequestRecord; replacement?: DocumentRecord }
  | { type: 'task'; item: WorkItem }
  | { type: 'company'; engagement?: string }
  | { type: 'create' | 'help' | 'search' | 'personal' | 'overdue-requests' }

function readRoute(account: Identity, preferredKind?: 'firm' | 'client') {
  const params = new URLSearchParams(window.location.search)
  const requested = params.get('workspace') ?? params.get('firm')
  const saved = localStorage.getItem('ledgerly-workspace')
  const linked = account.workspaces.find((item) => item.id === requested)
  const workspace = linked ?? account.workspaces.find((item) => item.id === saved && (!preferredKind || item.kind === preferredKind))
    ?? account.workspaces.find((item) => item.kind === preferredKind) ?? account.workspaces[0]
  const section = params.get('view') as View
  const permitted = (!requested || linked) && (section === 'admin'
    ? account.platformAdmin || workspace?.roles.some((role) => role === 'firm_admin_it' || role === 'client_admin_it')
    : navigation.some((item) => item.id === section && (workspace?.kind !== 'client' || item.client)))
  const view = permitted ? section : !workspace && account.platformAdmin ? 'admin' : 'overview'
  const firmView = permitted && workspace?.kind === 'firm' && section !== 'clients' && section !== 'admin'
  return { workspace: workspace?.id ?? '', view, engagement: firmView ? params.get('engagement') ?? '' : '',
    objective: firmView && view === 'workspaces' ? params.get('objective') ?? '' : '', record: permitted ? params.get('record') ?? '' : '' }
}

function writeRoute(section: View, engagement: string, objective: string, workspace: string, replace = false, record = '') {
  const query = new URLSearchParams({ view: section, workspace })
  if (engagement) query.set('engagement', engagement)
  if (objective) query.set('objective', objective)
  if (record) query.set('record', record)
  if ('?' + query === window.location.search) return
  if (replace) window.history.replaceState(null, '', '/?' + query)
  else window.history.pushState(null, '', '/?' + query)
}

export default function Page() {
  const [identity, setIdentity] = useState<Identity | null>(null)
  const [sessionLoading, setSessionLoading] = useState(true)
  const [sessionError, setSessionError] = useState('')
  const [workspaceId, setWorkspaceId] = useState('')
  const [current, setCurrent] = useState<WorkspaceData | null>(null)
  const lastWorkspace = useRef<WorkspaceData | null>(null)
  const [workspaceError, setWorkspaceError] = useState('')
  const [view, setView] = useState<View>('overview')
  const [search, setSearch] = useState('')
  const [objectiveId, setObjectiveId] = useState('')
  const [deliveryId, setDeliveryId] = useState('')
  const [mobile, setMobile] = useState(false)
  const [profile, setProfile] = useState(false)
  const [notifications, setNotifications] = useState(false)
  const [notificationRead, setNotificationRead] = useState('')
  const [engagementId, setEngagementId] = useState('')
  const [dialog, setDialog] = useState<Dialog | null>(null)
  const [revision, setRevision] = useState(0)
  const [settledRevision, setSettledRevision] = useState(-1)
  const [toast, setToast] = useState('')
  const [sessionRevision, setSessionRevision] = useState(0)
  const workspace = identity?.workspaces.find((item) => item.id === workspaceId)
  const data = current?.navigation.id === workspaceId ? current : null
  const isClient = workspace?.kind === 'client'
  const isFirm = workspace?.kind === 'firm'
  const selectedEngagement = data?.navigation.engagements.find((item) => item.id === engagementId)
  const readKey = identity && workspace ? 'ledgerly-read:' + identity.email + ':' + workspace.id : ''

  function selectObjective(id: string) {
    setObjectiveId(id)
    writeRoute('workspaces', engagementId, id, workspaceId)
  }

  useEffect(() => {
    if (!identity) return
    function restore() {
      if (!identity) return
      const route = readRoute(identity)
      setWorkspaceId(route.workspace)
      setView(route.view)
      setEngagementId(route.engagement)
      setObjectiveId(route.objective)
      setDeliveryId(route.record)
      setDialog(null)
      setSearch('')
    }
    window.addEventListener('popstate', restore)
    return () => window.removeEventListener('popstate', restore)
  }, [identity])

  useEffect(() => {
    setNotificationRead(readKey ? localStorage.getItem(readKey) ?? '' : '')
  }, [readKey])

  useEffect(() => {
    const controller = new AbortController()
    readIdentity(controller.signal).then((account) => {
      setIdentity(account)
      const route = readRoute(account)
      setWorkspaceId(route.workspace)
      setView(route.view)
      setEngagementId(route.engagement)
      setObjectiveId(route.objective)
      setDeliveryId(route.record)
      writeRoute(route.view, route.engagement, route.objective, route.workspace, true, route.record)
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
    readWorkspace(workspace, controller.signal, lastWorkspace.current?.navigation.id === workspace.id ? lastWorkspace.current : null, setCurrent).then((value) => {
      if (!controller.signal.aborted) { lastWorkspace.current = value; setCurrent(value); setWorkspaceError('') }
    })
      .catch((error: Error) => {
        if (controller.signal.aborted) return
        if (error instanceof PortalError && error.status === 401) {
          controller.abort()
          lastWorkspace.current = null
          setIdentity(null)
          setCurrent(null)
          setDialog(null)
          setSessionError(error.message)
        } else {
          if (error instanceof PortalError && [403, 404].includes(error.status)) {
            lastWorkspace.current = null
            setCurrent(null)
          }
          setWorkspaceError(error.message)
        }
      })
      .finally(() => { if (!controller.signal.aborted) setSettledRevision(revision) })
    return () => controller.abort()
  }, [workspace, revision])

  useEffect(() => {
    if (!workspace) return
    const refresh = () => { if (!document.hidden) setRevision((value) => value + 1) }
    const interval = window.setInterval(refresh, 60_000)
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
    const route = readRoute(account, kind)
    switchWorkspace(route.workspace, false)
    setView(route.view)
    setEngagementId(route.engagement)
    setObjectiveId(route.objective)
    setDeliveryId(route.record)
    writeRoute(route.view, route.engagement, route.objective, route.workspace, true, route.record)
    setSessionError('')
  }

  async function signOut() {
    setProfile(false)
    setMobile(false)
    setNotifications(false)
    setDialog(null)
    setCurrent(null)
    setIdentity(null)
    window.history.replaceState(null, '', '/')
    lastWorkspace.current = null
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

  function switchWorkspace(id: string, rememberRoute = true) {
    setWorkspaceId(id)
    setObjectiveId('')
    setDeliveryId('')
    if (rememberRoute) writeRoute('overview', '', '', id)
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
    writeRoute(next, next === 'clients' ? '' : engagementId, next === 'workspaces' ? objectiveId : '', workspaceId)
    setView(next)
    setDeliveryId('')
    setMobile(false)
    setProfile(false)
    setNotifications(false)
    if (next === 'clients') setEngagementId('')
    if (next === 'requests' || next === 'documents') reload()
  }

  function openBusiness(engagement: string, next: View = 'overview') {
    writeRoute(next, engagement, '', workspaceId)
    setEngagementId(engagement)
    setObjectiveId('')
    setDeliveryId('')
    setSearch('')
    setView(next)
    setMobile(false)
  }

  function reload(note?: string) {
    setRevision((value) => value + 1)
    if (note) setToast(note)
  }

  function showDocument(doc: DocumentRecord, version?: string) {
    setDialog({ type: 'document', key: doc.key, version })
  }

  function showRequest(request: RequestRecord) {
    setDialog({ type: 'request', id: request.id })
  }

  function openOverdueRequests() {
    if (!isFirm) {
      navigate('requests')
      return
    }
    setNotifications(false)
    if (overdue.length === 1) showRequest(overdue[0])
    else setDialog({ type: 'overdue-requests' })
  }

  function showTask(item: WorkItem) {
    const targetEngagement = item.engagement_id ?? engagementId
    if (item.kind === 'objective') {
      setEngagementId(targetEngagement)
      setView('workspaces')
      setObjectiveId(item.id)
      writeRoute('workspaces', targetEngagement, item.id, workspaceId)
      return
    }
    if (item.kind === 'audit' || item.kind === 'audit_procedure' || item.kind === 'tax' || item.kind === 'action') {
      const section = item.kind === 'tax' ? 'tax' : item.kind === 'action' ? 'actions' : 'audits'
      setView(section)
      setEngagementId(targetEngagement)
      setDeliveryId(item.id)
      writeRoute(section, targetEngagement, '', workspaceId, false, item.id)
      return
    }
    const request = item.kind === 'document_request' && data?.requests.find((request) => request.id === item.id)
    if (request) showRequest(request)
    else setDialog({ type: 'task', item })
  }

  if (sessionLoading) return <main className="grid min-h-screen place-items-center bg-[#f7f7f5] text-sm text-[#62625d]">Checking your session…</main>

  if (!identity) return <LoginScreen onLogin={signIn} sessionError={sessionError}
    onRetry={() => { setSessionLoading(true); setSessionRevision((value) => value + 1) }} />

  const canManage = identity.platformAdmin || !!workspace?.roles.some((role) => role === 'client_admin_it' || role === 'firm_admin_it')
  const dedicatedAdmin = identity.platformAdmin || identity.workspaces.some((item) => item.kind === 'firm' && item.roles.includes('firm_admin_it'))
  const canUpload = !!data?.uploadEntities.length
  const engagements = data?.requestEngagements.filter((item) => !engagementId || item.id === engagementId) ?? []
  const documents = data?.documents.filter((doc) => !engagementId || doc.scope.endsWith('/' + engagementId)) ?? []
  const requests = data?.requests.filter((request) => isClient || !engagementId || request.scope.endsWith('/' + engagementId)) ?? []
  const showUpload = canUpload ? () => setDialog({ type: 'upload' }) : undefined
  const showCreate = engagements.length ? () => setDialog({ type: 'create' }) : undefined
  const requestAvailability = data?.loadErrors.some((section) => section.startsWith('Requests · '))
    ? 'Some request permissions could not be loaded. Retry the failed sections below.'
    : !data || data.loading ? 'Checking request permissions…'
      : selectedEngagement ? 'Ask your administrator for request access to this business.'
        : 'Ask your administrator to assign you a client engagement with request access.'
  const selectedDoc = dialog?.type === 'document' ? data?.documents.find((doc) => doc.key === dialog.key) : undefined
  const selectedRequest = dialog?.type === 'request' ? requests.find((request) => request.id === dialog.id) : undefined
  const activeLabel = navigation.find((item) => item.id === view)
  const title = view === 'admin' ? 'Admin settings' : view === 'overview' ? (selectedEngagement?.client_name ?? workspace?.name ?? 'Workspace')
    : `${(isClient ? activeLabel?.client : activeLabel?.firm) || 'Workspace'}${selectedEngagement ? ' · ' + selectedEngagement.client_name : ''}`
  const today = data?.work?.today ?? todayInNairobi()
  const requiresBusiness = !!isFirm && ['clients', 'documents', 'requests', 'tasks', 'messages', 'workspaces', 'reports', 'audits', 'tax', 'actions'].includes(view) && !selectedEngagement && !(view === 'workspaces' && objectiveId && !engagementId)
  const firmPortfolio = <FirmPortfolioView engagements={data?.navigation.engagements ?? []}
    documents={data?.documents ?? []} requests={data?.requests ?? []} work={data?.work ?? null} onOpen={(id) => openBusiness(id, 'overview')} />
  const firmDirectory = <FirmBusinessDirectory section={view} engagements={data?.navigation.engagements ?? []}
    documents={data?.documents ?? []} requests={data?.requests ?? []} work={data?.work ?? null} today={todayInNairobi()} onOpen={openBusiness} />
  const sidebarNavigation = isFirm && selectedEngagement
    ? navigation.filter((item) => item.id !== 'clients')
    : navigation.filter((item) => !isClient || item.client)
  const overdue = requests.filter((request) => !request.completed_at && !!request.due_on && request.due_on < today)
  const activity = (isFirm && !engagementId ? [] : documents.slice(0, 3))
  const overdueWork = engagementId ? data?.work?.engagement_counts?.[engagementId]?.overdue ?? 0 : data?.work?.counts.overdue ?? 0
  const actionableOverdue = isFirm && !engagementId ? overdueWork : Math.max(0, overdueWork - overdue.length)
  const activityKey = JSON.stringify([overdue.map((item) => item.id), activity.map((item) => item.version_id), actionableOverdue])
  const initials = (workspace?.name ?? 'Ledgerly').split(/\s+/).map((part) => part[0]).slice(0, 2).join('').toUpperCase()
  const close = () => setDialog(null)
  const term = search.trim().toLowerCase()
  const includesTerm = (...values: (string | null)[]) => !!term && values.some((value) => value?.toLowerCase().includes(term))
  const foundDocs = dialog?.type === 'search' ? documents.filter((doc) =>
    includesTerm(doc.filename, doc.client, doc.entity_name, doc.category)) ?? [] : []
  const foundRequests = dialog?.type === 'search' ? requests.filter((request) =>
    includesTerm(request.title, request.client_name, request.entity_name, request.category)) : []
  const foundClients = dialog?.type === 'search' ? data?.navigation.engagements.filter((item) =>
    includesTerm(item.client_name, item.service_scope, ...item.entities.map((entity) => entity.name))) ?? [] : []

  return <div className="min-h-screen bg-[#f7f7f5] text-[#202124]">
    {mobile && <button className="fixed inset-0 z-30 bg-black/25 lg:hidden" aria-label="Close navigation overlay" onClick={() => setMobile(false)} />}
    <aside className={`fixed inset-y-0 left-0 z-40 flex w-[260px] flex-col border-r border-white/60 transition-transform lg:translate-x-0 ${selectedEngagement ? 'bg-white/75 shadow-[12px_0_48px_rgba(42,66,37,0.08)] backdrop-blur-2xl' : 'bg-white'} ${mobile ? 'translate-x-0' : '-translate-x-full'}`}>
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
        {selectedEngagement && <div className="mt-3 rounded-xl border border-white/80 bg-white/60 px-3 py-3 shadow-sm backdrop-blur-xl">
          <p className="text-[9px] font-semibold uppercase tracking-[0.16em] text-[#777770]">Business workspace</p>
          <p className="mt-1 truncate text-xs font-semibold" title={selectedEngagement.client_name}>{selectedEngagement.client_name}</p>
          <p className="mt-1 line-clamp-2 text-[10px] text-[#777770]">{selectedEngagement.service_scope}</p>
        </div>}
      </div>
      <nav className="flex-1 overflow-y-auto px-3 py-5" aria-label="Primary navigation">
        {selectedEngagement && <button onClick={() => navigate('clients')}
          className="mb-4 flex w-full items-center gap-2 rounded-lg border border-white/70 bg-white/50 px-3 py-2.5 text-left text-xs font-semibold text-[#62625d] shadow-sm backdrop-blur-lg transition hover:bg-white/90">
          <Building2 size={15} /> All businesses
        </button>}
        {workspace && <><p className="px-3 pb-2 text-[10px] font-semibold uppercase tracking-wider text-[#777770]">{selectedEngagement ? 'Business workspace' : 'Workspace'}</p>
          {sidebarNavigation.map(({ id, firm, client, icon: OriginalIcon }) => {
            const Icon = OriginalIcon
            const count = id === 'requests' ? requests.filter((request) => !request.completed_at).length
              : id === 'documents' && !isClient ? documents.filter((doc) => doc.can_review || doc.can_approve).length : 0
            return <button key={id} aria-current={view === id ? 'page' : undefined} onClick={() => navigate(id)}
              className={`mb-1 flex w-full items-center gap-3 rounded-lg px-3 py-2.5 text-left text-[13px] font-medium transition ${view === id ? 'bg-[#eaf6e7]/90 text-[#168708] shadow-sm backdrop-blur-md' : 'text-[#62625d] hover:bg-white/70 hover:backdrop-blur-lg'}`}>
              <Icon size={17} strokeWidth={1.8} />{isClient ? client : firm}
              {count > 0 && <span className="ml-auto rounded-full bg-[#f0f0eb] px-1.5 py-0.5 text-[10px] text-[#62625d]">{count}</span>}
            </button>
          })}
        </>}
        {(canManage || dedicatedAdmin || !workspace) && <p className="px-3 pb-2 pt-7 text-[10px] font-semibold uppercase tracking-wider text-[#777770]">Manage</p>}
        {dedicatedAdmin && <Link href="/admin" className="mb-1 flex w-full items-center gap-3 rounded-lg px-3 py-2.5 text-[13px] font-medium text-[#62625d] hover:bg-[#f5f5f1]">
          <Settings2 size={17} /> Admin dashboard
        </Link>}
        {canManage && (isClient || !dedicatedAdmin) && <button onClick={() => navigate('admin')} className={`mb-1 flex w-full items-center gap-3 rounded-lg px-3 py-2.5 text-[13px] font-medium ${view === 'admin' ? 'bg-[#eaf6e7] text-[#168708]' : 'text-[#62625d] hover:bg-[#f5f5f1]'}`}>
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
        {workspace && (!isFirm || engagementId) && <form className="relative flex-1 sm:max-w-[360px]" onSubmit={(event) => { event.preventDefault(); if (term && data) setDialog({ type: 'search' }) }}>
          <Search className="absolute left-3 top-1/2 -translate-y-1/2 text-[#9b9b93]" size={17} />
          <input aria-label="Search workspace" value={search} onChange={(event) => setSearch(event.target.value)} placeholder="Search clients, documents, requests..."
            className="h-10 w-full rounded-lg border border-[#e3e3de] bg-[#fafaf8] pl-10 pr-4 text-xs outline-none focus:border-[#8bcf7e]" />
        </form>}
        <div className="ml-auto flex items-center gap-2">
          <button className="relative rounded-lg p-2 text-[#66665f] hover:bg-[#f4f4f0]" onClick={() => { setNotifications(!notifications); setProfile(false) }}
            aria-label="Notifications" aria-expanded={notifications}>
            <Bell size={18} />{(overdue.length > 0 || activity.length > 0 || actionableOverdue > 0) && notificationRead !== activityKey &&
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
          {isFirm && <button className={secondary} onClick={() => { setProfile(false); setDialog({ type: 'personal' }) }}>Personal details</button>}
          {isClient && <button className={secondary + ' mr-2'} onClick={() => { setProfile(false); setDialog({ type: 'company' }) }}>Company profile</button>}
          <button className={secondary} onClick={() => void signOut()}>Sign out</button>
        </div>}
        {notifications && <div className={panel + ' absolute right-4 top-[62px] z-30 w-[min(320px,calc(100vw-2rem))] shadow-xl'}>
          <Panel title="Notifications" action={<button className="text-xs font-semibold text-[#168708]" onClick={() => {
              setNotificationRead(activityKey)
              if (readKey) localStorage.setItem(readKey, activityKey)
            }}>Mark all read</button>}>
            {overdue.length > 0 && <button className="flex w-full items-center gap-2 px-4 py-3 text-left text-xs hover:bg-[#fafaf8]" onClick={openOverdueRequests}>
              <CalendarDays size={16} /> {overdue.length} overdue {overdue.length === 1 ? 'request' : 'requests'}
            </button>}
            {activity.map((doc) => <button key={doc.key} className="block w-full px-4 py-3 text-left text-xs hover:bg-[#fafaf8]"
              onClick={() => { setNotifications(false); showDocument(doc) }}><span className="block truncate font-semibold">{doc.filename}</span>
              <span className="text-[11px] text-[#777770]">{documentStatus(doc)} · {formatTime(doc.uploaded_at)}</span>
            </button>)}
            {actionableOverdue > 0 && <button className="flex w-full items-center gap-2 px-4 py-3 text-left text-xs hover:bg-[#fafaf8]" onClick={() => navigate('tasks')}>
              <CheckSquare size={16} /> {actionableOverdue} overdue {actionableOverdue === 1 ? 'work item' : 'work items'}
            </button>}
            {!activity.length && !overdue.length && !actionableOverdue && <Empty>All caught up.</Empty>}
          </Panel>
        </div>}
      </header>

      <main className="mx-auto max-w-[1440px] px-4 py-7 sm:px-7 lg:px-10">
        <div className="mb-7 flex flex-col justify-between gap-4 sm:flex-row sm:items-end">
          <div><p className="mb-1 text-xs font-medium text-[#777770]">{workspace ? workspace.name + ' · ' : ''}{formatDate(today)}</p>
            <h1 className="text-[26px] font-semibold tracking-[-0.04em]">{title}</h1></div>
          <div className="flex flex-wrap gap-2">
            {showUpload && <button onClick={showUpload} className={primary}><Plus size={16} /> Upload documents</button>}
            {isFirm && view !== 'admin' && <button type="button" onClick={showCreate} disabled={!showCreate}
              aria-describedby={showCreate ? undefined : 'request-availability'} className={primary}><Plus size={16} /> Request documents</button>}
            {isClient && <button className={secondary} onClick={() => navigate('messages')}>Message accountant</button>}
            {!isClient && dedicatedAdmin && view !== 'admin' && <Link href="/admin" className={secondary}>Manage clients</Link>}
            {!isClient && canManage && !dedicatedAdmin && view !== 'admin' && <button className={secondary} onClick={() => navigate('admin')}>Invite user</button>}
          </div>
        </div>
        {isFirm && view !== 'admin' && !showCreate && <p id="request-availability" className="mb-4 text-xs text-[#777770]">{requestAvailability}</p>}
        {isFirm && !identity.fullName && view === 'overview' && <div className="mb-4"><button className={secondary} onClick={() => setDialog({ type: 'personal' })}>Add your full name</button></div>}
        {isFirm && selectedEngagement && <div className="mb-5 flex flex-wrap items-center gap-2 rounded-lg border border-[#e5e5df] bg-white px-4 py-3">
          <Building2 size={16} className="text-[#669e60]" /><span className="text-xs font-medium">Viewing business</span>
          <select aria-label="Choose business" className={field + ' mt-0 max-w-xs'} value={engagementId}
            onChange={(event) => {
              const id = event.target.value
              setEngagementId(id)
              writeRoute(view, id, '', workspaceId)
              setObjectiveId('')
              setDeliveryId('')
              setSearch('')
            }}>
            <option value="">All businesses</option>
            {data?.navigation.engagements.map((item) => <option key={item.id} value={item.id}>{item.client_name} · {item.service_scope}</option>)}
          </select>
          <span className="text-xs text-[#777770]">{selectedEngagement.service_scope}</span>
        </div>}
        {isFirm && view === 'reports' && !engagementId && <div className="mb-5"><AuditArchive key={workspaceId} workspace={workspaceId} revision={revision} /></div>}
        {data?.loading && <p role="status" className="mb-3 text-xs text-[#777770]">Loading workspace records…</p>}
        {data && (workspaceError || data.loadErrors.length > 0) && <Panel title="Some information could not be refreshed">
          <div className="p-4"><Feedback>{workspaceError || data.loadErrors.join(', ')}</Feedback><button className={secondary} onClick={() => reload()}>Retry failed sections</button></div>
        </Panel>}
        {view === 'admin' && canManage ? <AdminView key={workspaceId} workspace={workspace} email={identity.email} platform={identity.platformAdmin} onSaved={() => reload()} />
          : !workspace ? <Panel title="Workspace access"><Empty>Ask the administrator who invited you to grant access to your firm or client workspace.</Empty></Panel>
            : !data ? <Panel title="Workspace">
              {workspaceError ? <div className="space-y-3 p-5"><Feedback>{workspaceError}</Feedback><button className={secondary} onClick={() => reload()}>Retry</button></div>
                : <Empty>Loading your workspace…</Empty>}
            </Panel> : requiresBusiness ? firmDirectory : <>
              {view === 'overview' && (isFirm ? selectedEngagement
                ? <FirmBusinessOverview key={engagementId} workspace={workspaceId} engagementId={engagementId} clientName={selectedEngagement.client_name}
                  documents={documents} requests={requests} today={today} revision={revision} onDocument={showDocument} onRequest={showRequest} onTask={showTask} />
                : firmPortfolio
                : <Dashboard data={data} onNavigate={navigate} onSelect={showDocument} onTask={showTask} onUpload={showUpload} />)}
              {view === 'workspaces' && !isClient && <ObjectiveWorkspaces key={workspaceId + engagementId} workspace={workspaceId}
                selectedEngagement={isFirm ? engagementId : undefined} documents={documents} requests={requests} revision={revision}
                selected={objectiveId} onResolveEngagement={(id) => {
                  setEngagementId(id); writeRoute('workspaces', id, objectiveId, workspaceId, true)
                }} onSelect={selectObjective} onTax={() => navigate('tax')} onDocument={showDocument} onRequest={showRequest} onSaved={() => reload()} />}
              {view === 'clients' && <ClientsView engagements={data.navigation.engagements} documents={data.documents} requests={data.requests}
                onOpen={(id) => openBusiness(id, 'overview')} />}
              {view === 'documents' && <div className="space-y-3">
                {engagementId && <button className={secondary} onClick={() => { openBusiness('', view) }}>Back to all businesses</button>}
                <DocumentsView key={workspaceId + engagementId} documents={documents} isClient={isClient} onSelect={showDocument} onUpload={showUpload} search={search} onSearch={setSearch} />
              </div>}
              {view === 'requests' && <RequestsView key={workspaceId + engagementId} requests={requests} today={today} onSelect={showRequest} onCreate={showCreate} />}
              {view === 'tasks' && (data.work ? <TasksView key={workspaceId + engagementId} workspace={workspaceId} engagementId={isFirm ? engagementId : undefined} summary={data.work} revision={revision} onTask={showTask} />
                : <Panel title="Tasks & deadlines"><Empty>{data.loading ? 'Loading tasks…' : data.loadErrors.includes('Tasks') ? 'Tasks could not be loaded.' : 'Your role has no operational work items.'}</Empty></Panel>)}
              {(view === 'audits' || view === 'tax' || view === 'actions' || view === 'reports') &&
                <DeliveryView key={workspaceId + ':' + engagementId + ':' + view} workspace={workspaceId} engagement={engagementId}
                  section={view} selected={deliveryId} revision={revision} documents={documents} onSaved={() => reload()}
                  onDocument={showDocument} onLegacyPaye={showTask} />}
              {view === 'reports' && <ReportsView documents={documents} requests={requests} allowExport={isClient || !!engagementId} />}
              {view === 'messages' && <MessagesView key={workspaceId + engagementId} workspace={workspace} engagementId={engagementId} engagements={data.navigation.engagements} requests={requests} documents={documents} today={today} onRequest={showRequest} onDocument={showDocument} onAction={() => { reload('Action assigned.') }} />}
            </>}
      </main>
    </div>

    {selectedDoc && <DocumentDrawer key={selectedDoc.key} doc={selectedDoc} recordedVersion={dialog?.type === 'document' ? dialog.version : undefined} types={data?.documentTypes ?? []} onClose={close} onSaved={() => reload('Document updated.')}
      canReplace={isClient && !!data?.uploadEntities.some((entity) => entity.id === selectedDoc.entity_id)}
      onReplace={() => setDialog({ type: 'upload', replacement: selectedDoc })} />}
    {selectedRequest && <RequestDrawer key={selectedRequest.id} request={selectedRequest} isClient={isClient} onClose={close}
      canUpload={isClient && !!data?.uploadEntities.some((entity) => entity.id === selectedRequest.entity_id)}
      onUpload={() => setDialog({ type: 'upload', request: selectedRequest })} onSaved={() => reload('Request updated.')} onReload={() => reload()}
      onDocument={(id) => {
        const doc = data?.documents.find((document) => document.document_id === id && document.scope === selectedRequest.scope)
        if (doc) showDocument(doc)
        else setToast('This attachment is unavailable in the current document view.')
      }} />}
    {dialog?.type === 'request' && !selectedRequest && <Surface drawer title="Document request" eyebrow="Request details" onClose={close}>
      {settledRevision !== revision
        ? <p role="status" className="text-xs text-[#62625d]">Loading request…</p>
        : <><Feedback>Couldn’t load this request. Refresh to try again.</Feedback>
          <button className={secondary} onClick={() => reload()}>Refresh request</button></>}
    </Surface>}
    {dialog?.type === 'overdue-requests' && <Surface title="Overdue requests" eyebrow={selectedEngagement?.client_name ?? workspace?.name ?? 'Workspace'} onClose={close}>
      {overdue.length ? <ul className="divide-y divide-[#f1f1ed]">
        {overdue.toSorted((a, b) => (a.due_on ?? '').localeCompare(b.due_on ?? '')).map((request) => <li key={request.id}>
          <button type="button" className="block w-full rounded-lg px-3 py-3 text-left text-xs hover:bg-[#f7f7f4]"
            onClick={() => showRequest(request)}>
            <span className="block break-words font-semibold">{request.title}</span>
            <span className="mt-1 block text-[#62625d]">{request.client_name} · {request.entity_name} · Due {formatDate(request.due_on)}</span>
          </button>
        </li>)}
      </ul> : <Empty>No overdue requests.</Empty>}
    </Surface>}
    {dialog?.type === 'upload' && data && <UploadModal workspace={workspaceId} entities={data.uploadEntities} types={data.documentTypes} request={dialog.request}
      replacement={dialog.replacement} replacementFormat={dialog.replacement && data.requests.find((request) =>
        request.scope === dialog.replacement?.scope && request.files.some((file) => file.id === dialog.replacement?.document_id))?.file_format}
      publishableKey={identity.publishableKey} onClose={close} onSaved={() => reload('Upload complete.')} />}
    {dialog?.type === 'create' && data && <RequestModal workspace={workspaceId} engagements={engagements} initialEngagementId={selectedEngagement?.id ?? ''}
      types={data.documentTypes} onClose={close} onSaved={(id, engagement) => {
        openBusiness(engagement.id, 'requests')
        setDialog({ type: 'request', id })
        reload('Request created for ' + engagement.client_name + '.')
      }} />}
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
    {dialog?.type === 'personal' && isFirm && <PersonalDetails name={identity.fullName} onClose={close} onSaved={(fullName) => {
      setIdentity({ ...identity, fullName }); close(); setToast('Personal details saved.')
    }} />}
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

function PersonalDetails({ name, onClose, onSaved }: { name: string; onClose: () => void; onSaved: (name: string) => void }) {
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  return <Surface title="Personal details" eyebrow="Accounting team" onClose={onClose}>
    <form className="space-y-3" onSubmit={async (event) => {
      event.preventDefault()
      if (busy) return
      const fullName = String(new FormData(event.currentTarget).get('name') ?? '').trim()
      setBusy(true); setError('')
      try {
        const saved = await portal<{ fullName: string }>('personal-details', { data: { full_name: fullName } })
        onSaved(saved.fullName)
      } catch (problem) { setError((problem as Error).message) } finally { setBusy(false) }
    }}>
      <Field label="Full name" name="name" autoComplete="name" defaultValue={name} maxLength={120} required />
      <Feedback>{error}</Feedback><button className={primary} disabled={busy}>Save details</button>
    </form>
  </Surface>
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
