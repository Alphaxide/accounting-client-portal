import { fetchLedgerlyApi } from '@/lib/workspace-session'
import { ImportPayePilotForm } from './import-form'
import { RuleDraftForm, RuleReviewForm } from './rule-forms'

type Rule = {
  code: string
  version: number
  area: string
  title: string
  obligation_type: string
  frequency: string
  owner_role: string
  effective_from: string | null
  risk: string | null
  source_reference: string
  trigger_rule: Record<string, unknown>
  due_date_rule: Record<string, unknown>
  applicability_rule: Record<string, unknown>
  evidence_requirements: unknown[]
  status: 'draft' | 'in_review' | 'published'
  review_notes: string | null
  return_note: string | null
  version_id: string | null
  updated_at: string | null
  can_edit: boolean
  can_review: boolean
}

const statuses = { draft: 'Draft', in_review: 'In review', published: 'Published' }

function Configuration({ label, value }: { label: string; value: Record<string, unknown> | unknown[] }) {
  return (
    <div className="space-y-1">
      <dt className="font-medium">{label}</dt>
      <dd>
        {Object.keys(value).length === 0
          ? <span className="text-muted-foreground">No configuration recorded</span>
          : <pre className="whitespace-pre-wrap break-words rounded-md bg-muted p-2 text-xs">{JSON.stringify(value, null, 2)}</pre>}
      </dd>
    </div>
  )
}

export default async function ObligationLibrary() {
  const response = await fetchLedgerlyApi('/obligations')
  const catalogue: { can_import: boolean; rules: Rule[] } | null = response?.ok ? await response.json() : null

  return (
    <section className="space-y-4">
      <h1 className="text-2xl font-semibold">Obligation library</h1>
      {!catalogue && (
        <p role="alert">{response?.status === 403
          ? 'Your account does not have access to the obligation library.'
          : 'The obligation library is temporarily unavailable.'}</p>
      )}
      {catalogue?.can_import && !catalogue.rules.some(({ code }) => code === 'TAX-PAYE-001') && <ImportPayePilotForm />}
      {catalogue?.rules.length === 0 && <p className="text-sm text-muted-foreground">No rules are available yet.</p>}
      {catalogue?.rules.map((rule) => (
        <article key={`${rule.code}-${rule.version}`} className="space-y-3 rounded-xl border bg-card p-4">
          <div className="flex flex-wrap items-start justify-between gap-2">
            <div>
              <p className="text-xs text-muted-foreground">{rule.code} · Version {rule.version}</p>
              <h2 className="font-semibold">{rule.title}</h2>
            </div>
            <span className="rounded-full border px-2 py-1 text-xs font-medium">{statuses[rule.status]}</span>
          </div>
          <p className="text-sm text-muted-foreground">{rule.area} · {rule.obligation_type} · {rule.frequency}</p>
          {rule.return_note && <p className="rounded-md bg-muted p-2 text-sm">Changes requested · {rule.return_note}</p>}
          <details className="space-y-2 text-sm">
            <summary className="cursor-pointer font-medium">Rule details</summary>
            <dl className="space-y-2">
              <div><dt className="font-medium">Effective date</dt><dd>{rule.effective_from ?? 'Awaiting confirmation'}</dd></div>
              <div><dt className="font-medium">Source</dt><dd className="break-words">{rule.source_reference}</dd></div>
              <div><dt className="font-medium">Owner role</dt><dd>{rule.owner_role}</dd></div>
              <div><dt className="font-medium">Risk</dt><dd>{rule.risk ?? 'Awaiting confirmation'}</dd></div>
              <Configuration label="Due-date rule" value={rule.due_date_rule} />
              <Configuration label="Applicability" value={rule.applicability_rule} />
              {Object.keys(rule.trigger_rule).length > 0 && <Configuration label="Trigger" value={rule.trigger_rule} />}
              <Configuration label="Evidence requirements" value={rule.evidence_requirements} />
              {rule.review_notes && <div><dt className="font-medium">Review notes</dt><dd>{rule.review_notes}</dd></div>}
            </dl>
          </details>
          {rule.can_edit && rule.version_id && rule.updated_at && (
            <RuleDraftForm id={rule.version_id} updatedAt={rule.updated_at} draft={rule}
              needsTrigger={rule.frequency === 'event' || rule.frequency === 'expiry'} />
          )}
          {rule.can_review && rule.version_id && rule.updated_at && (
            <RuleReviewForm id={rule.version_id} updatedAt={rule.updated_at} />
          )}
        </article>
      ))}
    </section>
  )
}
