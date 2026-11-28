import Link from 'next/link'
import { notFound } from 'next/navigation'
import { fetchWorkspaceApi, readWorkspace } from '@/lib/workspace-session'
import { createPayePeriod } from './actions'
import { PayeForm } from './paye-form'

type PeriodSummary = { id: string; entity_name: string; period_start: string; due_on: string; status: string }

export default async function PayePeriods({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params
  const workspace = await readWorkspace(id)
  if (workspace?.kind === 'firm') notFound()
  const response = workspace && await fetchWorkspaceApi(`/${id}/paye`)
  const data: { entities: { id: string; name: string }[]; periods: PeriodSummary[] } | null =
    response?.ok ? await response.json() : null

  return (
    <section className="space-y-4">
      <Link href={`/workspaces/${id}`} className="text-sm underline">Back to workspace</Link>
      <h1 className="text-2xl font-semibold">PAYE reporting periods</h1>
      {!data && <p role="alert">PAYE periods are temporarily unavailable.</p>}
      {data && data.entities.length === 0 && <p>You do not have access to an entity’s PAYE periods.</p>}
      {data && data.entities.length > 0 && (
        <section className="space-y-3 rounded-xl border bg-card p-4">
          <h2 className="font-semibold">Open a reporting period</h2>
          <Link href="/workspaces/obligations" className="text-sm underline">View published rules</Link>
          <PayeForm action={createPayePeriod.bind(null, id)} button="Open PAYE period" fields={[
            { name: 'entity_id', label: 'Legal entity', options: data.entities.map(entity => ({ value: entity.id, label: entity.name })) },
            { name: 'reporting_month', label: 'Reporting month', type: 'month' },
            { name: 'applicability_confirmed', label: 'I confirmed the published PAYE rule applies to this entity and month.', type: 'checkbox' },
          ]} />
        </section>
      )}
      {data && data.periods.length === 0 && data.entities.length > 0 && <p>No PAYE periods yet.</p>}
      {data && data.periods.length > 0 && (
        <ul className="divide-y rounded-xl border bg-card">
          {data.periods.map(period => (
            <li key={period.id} className="p-4 text-sm">
              <Link href={`/workspaces/${id}/paye/${period.id}`} className="font-semibold underline">
                {period.entity_name} · {period.period_start.slice(0, 7)}
              </Link>
              <p className="capitalize text-muted-foreground">{period.status} · Due {period.due_on}</p>
            </li>
          ))}
        </ul>
      )}
    </section>
  )
}
