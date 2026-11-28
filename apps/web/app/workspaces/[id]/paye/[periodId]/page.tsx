import Link from 'next/link'
import { notFound } from 'next/navigation'
import { fetchWorkspaceApi } from '@/lib/workspace-session'
import { changePayePeriod } from '../actions'
import { PayeForm } from '../paye-form'

type Period = {
  entity_name: string
  status: 'open' | 'submitted' | 'approved' | 'closed'
  period_start: string
  period_end: string
  due_on: string
  rule_version: number
  rule_source: string
  can_prepare: boolean
  can_review: boolean
  return_note: string | null
  reconciliation: { payroll_total: string; return_total: string; note: string } | null
  filing: { reference: string; filed_on: string } | null
  requirements: {
    code: string; label: string; required: boolean; phase: string;
    version_id: string | null; filename: string | null; eligible: boolean;
  }[]
  eligible_documents: { id: string; filename: string }[]
}

const card = 'space-y-3 rounded-xl border bg-card p-4'

export default async function PayePeriod({ params }: { params: Promise<{ id: string; periodId: string }> }) {
  const { id, periodId } = await params
  if (![id, periodId].every(value => /^[\da-f]{8}(-[\da-f]{4}){3}-[\da-f]{12}$/i.test(value))) notFound()
  const response = await fetchWorkspaceApi(`/${id}/paye/${periodId}`)
  if (response?.status === 404) notFound()
  if (!response?.ok) return <p role="alert">The PAYE period is temporarily unavailable.</p>

  const period: Period = await response.json()
  const action = changePayePeriod.bind(null, id, periodId)
  const preparing = period.can_prepare && period.status === 'open'
  const filing = period.can_prepare && period.status === 'approved'
  const documentPath = `/workspaces/${id}/documents`
  const documentOptions = period.eligible_documents.map(document => ({ value: document.id, label: document.filename }))
  const canLink = (phase: string) => preparing || (filing && phase === 'filing')
  const returnForm = <PayeForm action={action.bind(null, 'return', null)} button="Return to preparer"
    fields={[{ name: 'note', label: 'Reason for returning', type: 'textarea' }]} />

  return (
    <div className="space-y-4">
      <Link href={`/workspaces/${id}/paye`} className="text-sm underline">PAYE reporting periods</Link>
      <section className={card}>
        <h1 className="text-2xl font-semibold">PAYE · {period.entity_name}</h1>
        <p>{period.period_start} to {period.period_end} · Due {period.due_on}</p>
        <p className="capitalize font-medium">{period.status}</p>
        <p className="text-sm text-muted-foreground">Rule version {period.rule_version} · {period.rule_source}</p>
        {period.return_note && <p className="rounded bg-muted p-2 text-sm">Returned · {period.return_note}</p>}
      </section>

      <section className={card}>
        <h2 className="font-semibold">Evidence</h2>
        <Link className="text-sm underline" href={`${documentPath}?period_start=${period.period_start}&period_end=${period.period_end}`}>
          Open documents for this period
        </Link>
        {(preparing || filing) && documentOptions.length === 0 && (
          <p className="text-sm">Upload a file for the same entity and dates, then have a separate Client Owner approve it.</p>
        )}
        <ul className="divide-y rounded-lg border">
          {period.requirements.map(requirement => (
            <li key={requirement.code} className="space-y-2 p-3 text-sm">
              <h3 className="font-medium">{requirement.label} · {requirement.required ? 'Required' : 'Optional'}</h3>
              {requirement.phase === 'filing' && <p>Filing evidence</p>}
              {requirement.filename && requirement.version_id ? (
                requirement.eligible ? <a className="underline" href={`${documentPath}/${requirement.version_id}/download`}>{requirement.filename}</a>
                  : <p>{requirement.filename} · Link a current approved version</p>
              ) : <p>No file linked</p>}
              {canLink(requirement.phase) && documentOptions.length > 0 && (
                <PayeForm action={action.bind(null, 'link', requirement.code)} button="Link evidence" fields={[
                  { name: 'version_id', label: `Document for ${requirement.label}`, options: documentOptions },
                ]} />
              )}
            </li>
          ))}
        </ul>
      </section>

      <section className={card}>
        <h2 className="font-semibold">Reconciliation</h2>
        {period.reconciliation ? (
          <div className="text-sm">
            <p>Payroll total {period.reconciliation.payroll_total} · Return total {period.reconciliation.return_total}</p>
            <p className="whitespace-pre-wrap">{period.reconciliation.note}</p>
          </div>
        ) : <p className="text-sm">Reconciliation pending</p>}
        {preparing && (
          <PayeForm action={action.bind(null, 'reconcile', null)} button="Record reconciliation" fields={[
            { name: 'payroll_total', label: 'Payroll PAYE total', type: 'decimal', initial: period.reconciliation?.payroll_total },
            { name: 'return_total', label: 'Return PAYE total', type: 'decimal', initial: period.reconciliation?.return_total },
            { name: 'note', label: 'Reconciliation note', type: 'textarea', initial: period.reconciliation?.note },
          ]} />
        )}
      </section>

      {period.status === 'approved' || period.status === 'closed' ? (
        <section className={card}>
          <h2 className="font-semibold">Filing</h2>
          {period.filing ? <p className="break-words text-sm">{period.filing.reference} · {period.filing.filed_on}</p>
            : <p className="text-sm">Filing record pending</p>}
          {filing && (
            <PayeForm action={action.bind(null, 'file', null)} button="Record filing" fields={[
              { name: 'reference', label: 'Filing reference', initial: period.filing?.reference },
              { name: 'filed_on', label: 'Filing date', type: 'date', initial: period.filing?.filed_on },
            ]} />
          )}
        </section>
      ) : null}
      {preparing && <PayeForm action={action.bind(null, 'submit', null)} button="Submit for approval" />}
      {period.can_review && period.status === 'submitted' && (
        <section className={card}>
          <h2 className="font-semibold">Review</h2>
          <PayeForm action={action.bind(null, 'approve', null)} button="Approve PAYE period" />
          {returnForm}
        </section>
      )}
      {period.can_review && period.status === 'approved' && (
        <section className={card}>
          <h2 className="font-semibold">Closure</h2>
          <PayeForm action={action.bind(null, 'close', null)} button="Close PAYE period" />
          {returnForm}
        </section>
      )}
    </div>
  )
}
