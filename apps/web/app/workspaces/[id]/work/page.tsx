import Link from 'next/link'
import { notFound } from 'next/navigation'
import { StatusBadge } from '@/components/workspace/summary'
import { fetchWorkspaceApi } from '@/lib/workspace-session'

const pageSize = 25
const dateLabel = new Intl.DateTimeFormat('en-GB', { day: 'numeric', month: 'short', year: 'numeric', timeZone: 'UTC' })
const monthLabel = new Intl.DateTimeFormat('en-GB', { month: 'long', year: 'numeric', timeZone: 'UTC' })
const states = {
  active: 'Active',
  overdue: 'Overdue',
  today: 'Due today',
  upcoming: 'Upcoming',
  unscheduled: 'No due date',
  completed: 'Completed',
  all: 'All statuses',
} as const
const kinds = { all: 'All types', obligation: 'Obligations', document_request: 'Document requests' } as const
const views = { dashboard: 'Dashboard', tasks: 'Tasks', calendar: 'Calendar' } as const
type View = keyof typeof views
type TaskState = keyof typeof states
type TaskKind = keyof typeof kinds
type WorkItem = {
  id: string
  kind: Exclude<TaskKind, 'all'>
  title: string
  client_name: string
  entity_name: string
  due_on: string | null
  state: Exclude<TaskState, 'all' | 'active'>
  action_label: string
  engagement_id: string | null
  paye: boolean
}
type WorkData = {
  workspace_name: string
  workspace_kind: 'client' | 'firm'
  today: string
  month: string
  counts: Record<Exclude<TaskState, 'all'>, number>
  items: WorkItem[]
  total: number
  days: Record<string, number>
  portfolio: { client_id: string; client_name: string; active: number; overdue: number; completed: number }[]
}

function date(value: string) {
  return new Date(`${value}T00:00:00Z`)
}

function validMonth(value: unknown): value is string {
  return typeof value === 'string' && /^\d{4}-(0[1-9]|1[0-2])$/.test(value) && value >= '1900-01'
}

function workLink(path: string, view: View, values: Record<string, string> = {}) {
  const query = new URLSearchParams(view === 'dashboard' ? values : { view, ...values })
  return query.size ? `${path}?${query}` : path
}

function WorkList({ items, workspace, showClient, empty }: {
  items: WorkItem[]; workspace: string; showClient: boolean; empty: string
}) {
  if (items.length === 0) return <p className="py-4 text-sm text-muted-foreground">{empty}</p>
  return (
    <ul className="divide-y rounded-xl border bg-card">
      {items.map(item => {
        const destination = item.paye ? `${workspace}/paye/${item.id}`
          : item.kind === 'document_request'
            ? `${workspace}${item.engagement_id ? `/engagements/${item.engagement_id}` : ''}/documents#document-request-${item.id}`
            : undefined
        return (
          <li key={`${item.kind}-${item.id}`} className="flex flex-wrap items-start justify-between gap-3 p-4">
            <div className="min-w-0 flex-1 space-y-1 break-words">
              <p className="text-xs text-muted-foreground">
                {item.kind === 'obligation' ? 'Obligation' : 'Document request'}
                {showClient && ` · ${item.client_name}`} · {item.entity_name}
              </p>
              {destination ? <Link href={destination} className="font-semibold underline underline-offset-2">{item.title}</Link>
                : <p className="font-semibold">{item.title}</p>}
              <p className="text-sm text-muted-foreground">
                {item.action_label}
                {item.due_on && <> · Due <time dateTime={item.due_on}>{dateLabel.format(date(item.due_on))}</time></>}
              </p>
            </div>
            <StatusBadge label={states[item.state]} />
          </li>
        )
      })}
    </ul>
  )
}

function Dashboard({ data, path, workspace }: { data: WorkData; path: string; workspace: string }) {
  const cards = ['active', 'overdue', 'today', 'upcoming', 'unscheduled', 'completed'] as const
  return (
    <>
      <div className="grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-6">
        {cards.map(state => (
          <Link key={state} href={workLink(path, 'tasks', { state })}
            className="rounded-xl border bg-card p-4 hover:border-primary">
            <span className="block text-sm text-muted-foreground">{states[state]}</span>
            <span className={`mt-1 block text-2xl font-semibold ${state === 'overdue' && data.counts[state] > 0 ? 'text-destructive' : ''}`}>
              {data.counts[state]}
            </span>
          </Link>
        ))}
      </div>
      {data.workspace_kind === 'firm' && data.portfolio.length > 0 && (
        <section className="space-y-3">
          <h2 className="text-lg font-semibold">Client request workload</h2>
          <div className="overflow-x-auto rounded-xl border bg-card">
            <table className="w-full text-left text-sm">
              <thead className="border-b bg-muted text-muted-foreground">
                <tr><th scope="col" className="p-3">Client</th><th scope="col" className="p-3">Active</th>
                  <th scope="col" className="p-3">Overdue</th><th scope="col" className="p-3">Completed</th></tr>
              </thead>
              <tbody className="divide-y">
                {data.portfolio.map(client => (
                  <tr key={client.client_id}>
                    <th scope="row" className="p-3 font-medium">{client.client_name}</th>
                    <td className="p-3">{client.active}</td><td className="p-3">{client.overdue}</td>
                    <td className="p-3">{client.completed}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      )}
      <section className="space-y-3">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <h2 className="text-lg font-semibold">Needs attention</h2>
          <Link href={workLink(path, 'tasks')} className="text-sm underline">View active tasks</Link>
        </div>
        <WorkList items={data.items} workspace={workspace} showClient={data.workspace_kind === 'firm'} empty="No active work in your scope." />
      </section>
    </>
  )
}

function Calendar({ data, path, selected }: { data: WorkData; path: string; selected: string }) {
  const currentMonth = data.month.slice(0, 7)
  const first = date(data.month)
  const last = date(data.month)
  last.setUTCMonth(last.getUTCMonth() + 1, 0)
  const weekdayOffset = (first.getUTCDay() + 6) % 7
  const cells = weekdayOffset + last.getUTCDate()
  const weekDays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun']
  const shift = (offset: number) => {
    const month = date(data.month)
    month.setUTCMonth(month.getUTCMonth() + offset)
    return month.getUTCFullYear() >= 1900 && month.getUTCFullYear() <= 9999
      ? month.toISOString().slice(0, 7) : null
  }
  const previous = shift(-1)
  const next = shift(1)
  return (
    <section className="space-y-4 rounded-xl border bg-card p-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h2 className="text-lg font-semibold">{monthLabel.format(first)}</h2>
        <nav aria-label="Calendar months" className="flex flex-wrap gap-3 text-sm">
          {previous && <Link href={workLink(path, 'calendar', { month: previous })} className="underline">Previous month</Link>}
          <Link href={workLink(path, 'calendar')} className="underline">This month</Link>
          {next && <Link href={workLink(path, 'calendar', { month: next })} className="underline">Next month</Link>}
        </nav>
      </div>
      <table className="w-full table-fixed border-collapse text-center text-sm" aria-label={monthLabel.format(first)}>
        <thead><tr>{weekDays.map(day => <th scope="col" key={day} className="pb-2 text-xs font-medium text-muted-foreground">{day}</th>)}</tr></thead>
        <tbody>
          {Array.from({ length: Math.ceil(cells / 7) }, (_, week) => (
            <tr key={week}>
              {weekDays.map((weekday, index) => {
                const day = 7 * week + index - weekdayOffset + 1
                if (day < 1 || day > last.getUTCDate()) return <td className="border bg-muted/30" key={weekday} />
                const iso = `${currentMonth}-${String(day).padStart(2, '0')}`
                const count = data.days[iso] ?? 0
                return (
                  <td className={`h-14 border align-top ${iso === selected ? 'bg-primary/10' : ''}`} key={weekday}>
                    {count > 0 ? (
                      <Link href={workLink(path, 'calendar', { month: currentMonth, day: iso })}
                        aria-current={selected === iso ? 'date' : undefined}
                        aria-label={`${dateLabel.format(date(iso))}, ${count} ${count === 1 ? 'deadline' : 'deadlines'}`}
                        className="block h-full px-1 py-2 font-semibold underline hover:bg-muted">
                        <time dateTime={iso}>{day}</time>
                        <span className="block text-xs font-medium text-primary">{count}</span>
                      </Link>
                    ) : <time dateTime={iso} className={`block px-1 py-2 ${iso === data.today ? 'font-bold text-primary' : 'text-muted-foreground'}`}>{day}</time>}
                  </td>
                )
              })}
            </tr>
          ))}
        </tbody>
      </table>
    </section>
  )
}

export default async function WorkspaceWork({ params, searchParams }: {
  params: Promise<{ id: string }>; searchParams: Promise<Record<string, string | string[] | undefined>>
}) {
  const [{ id }, search] = await Promise.all([params, searchParams])
  if (!/^[\da-f]{8}(-[\da-f]{4}){3}-[\da-f]{12}$/i.test(id)) notFound()
  const view = search.view === 'tasks' || search.view === 'calendar' ? search.view : 'dashboard'
  const state = (Object.keys(states) as TaskState[]).find(value => value === search.state) ?? 'active'
  const kind = (Object.keys(kinds) as TaskKind[]).find(value => value === search.kind) ?? 'all'
  const month = validMonth(search.month) ? search.month : undefined
  const day = month && typeof search.day === 'string' && search.day.startsWith(`${month}-`)
    && /^\d{4}-\d{2}-(0[1-9]|[12]\d|3[01])$/.test(search.day)
    && date(search.day).toISOString().slice(0, 10) === search.day ? search.day : undefined
  const page = typeof search.page === 'string' && /^[1-9]\d{0,6}$/.test(search.page) ? Number(search.page) : 1
  const offset = (page - 1) * pageSize
  const workspace = `/workspaces/${id}`
  const path = `${workspace}/work`
  const query = new URLSearchParams({ view_name: view })
  const pageValues: Record<string, string> = {}
  if (view === 'tasks') {
    query.set('task_state', state)
    query.set('task_kind', kind)
    pageValues.state = state
    pageValues.kind = kind
  }
  if (view === 'calendar') {
    if (month) {
      query.set('month_start', `${month}-01`)
      pageValues.month = month
    }
    if (day) {
      query.set('selected_day', day)
      pageValues.day = day
    }
  }
  if (view !== 'dashboard' && offset > 0) query.set('page_offset', String(offset))
  const response = await fetchWorkspaceApi(`/${id}/work?${query}`)
  if (response?.status === 404) notFound()
  const data: WorkData | null = response?.ok ? await response.json() : null
  return (
    <section className="space-y-5">
      <header className="space-y-2">
        <Link href={workspace} className="text-sm underline">{data?.workspace_name ?? 'Back to workspace'}</Link>
        <h1 className="text-2xl font-semibold">{views[view]}</h1>
      </header>
      <nav aria-label="Work views" className="flex flex-wrap gap-2 border-b pb-3 text-sm">
        {(Object.keys(views) as View[]).map(tab => (
          <Link key={tab} href={workLink(path, tab)} aria-current={view === tab ? 'page' : undefined}
            className={`rounded-md px-3 py-2 ${view === tab ? 'bg-primary font-semibold text-primary-foreground' : 'hover:bg-muted'}`}>
            {views[tab]}
          </Link>
        ))}
      </nav>
      {data ? view === 'dashboard' ? <Dashboard data={data} path={path} workspace={workspace} /> : (
        <>
          {view === 'tasks' ? (
            <form action={path} className="flex flex-wrap items-end gap-3" key={`${state}-${kind}`}>
              <input type="hidden" name="view" value="tasks" />
              <label className="grid gap-1 text-sm">Status
                <select name="state" defaultValue={state} className="rounded-md border bg-background px-3 py-2">
                  {Object.entries(states).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
                </select>
              </label>
              <label className="grid gap-1 text-sm">Type
                <select name="kind" defaultValue={kind} className="rounded-md border bg-background px-3 py-2">
                  {Object.entries(kinds).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
                </select>
              </label>
              <button className="rounded-md border px-3 py-2 text-sm">Apply filters</button>
            </form>
          ) : (
            <>
              <Calendar data={data} path={path} selected={day ?? data.today} />
              <div className="flex flex-wrap items-center justify-between gap-2">
                <h2 className="text-lg font-semibold">{day ? dateLabel.format(date(day)) : 'Deadlines this month'}</h2>
                {day && <Link href={workLink(path, 'calendar', { month: data.month.slice(0, 7) })} className="text-sm underline">View entire month</Link>}
              </div>
            </>
          )}
          <WorkList items={data.items} workspace={workspace} showClient={data.workspace_kind === 'firm'}
            empty={view === 'calendar' ? 'No deadlines for these dates.' : 'No tasks match these filters.'} />
          {(page > 1 || data.total > pageSize) && (
            <nav aria-label="Work results pages" className="flex items-center gap-4 text-sm">
              {page > 1 && <Link href={workLink(path, view, { ...pageValues, page: String(page - 1) })} className="underline">Previous page</Link>}
              <span>{data.items.length ? `${offset + 1}–${offset + data.items.length} of ${data.total}` : `Page ${page}`}</span>
              {offset + data.items.length < data.total && <Link href={workLink(path, view, { ...pageValues, page: String(page + 1) })} className="underline">Next page</Link>}
            </nav>
          )}
        </>
      ) : <p role="alert">Workspace work is temporarily unavailable. Reload to try again.</p>}
    </section>
  )
}
