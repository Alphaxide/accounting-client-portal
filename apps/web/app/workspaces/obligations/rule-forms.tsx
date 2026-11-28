'use client'

import { useActionState, useState } from 'react'
import { changeRule } from './actions'

const field = 'w-full rounded-lg border bg-background px-3 py-2'
const button = 'rounded-lg border bg-card px-3 py-2 text-sm'
const configurations = [
  ['due_date_rule', 'Due-date rule JSON'],
  ['applicability_rule', 'Applicability JSON'],
  ['trigger_rule', 'Trigger JSON'],
  ['evidence_requirements', 'Evidence requirements JSON'],
] as const

type DraftFields = {
  owner_role: string
  effective_from: string | null
  risk: string | null
  due_date_rule: Record<string, unknown>
  applicability_rule: Record<string, unknown>
  trigger_rule: Record<string, unknown>
  evidence_requirements: unknown[]
}

export function RuleDraftForm({ id, updatedAt, draft, needsTrigger }: {
  id: string
  updatedAt: string
  draft: DraftFields
  needsTrigger: boolean
}) {
  const [message, action, pending] = useActionState(changeRule.bind(null, id, updatedAt, 'draft'), '')
  const [values, setValues] = useState({
    owner_role: draft.owner_role,
    effective_from: draft.effective_from ?? '',
    risk: draft.risk ?? '',
    due_date_rule: JSON.stringify(draft.due_date_rule, null, 2),
    applicability_rule: JSON.stringify(draft.applicability_rule, null, 2),
    trigger_rule: JSON.stringify(draft.trigger_rule, null, 2),
    evidence_requirements: JSON.stringify(draft.evidence_requirements, null, 2),
  })
  function change(name: keyof typeof values, value: string) {
    setValues(current => ({ ...current, [name]: value }))
  }

  return (
    <details className="text-sm">
      <summary className="cursor-pointer font-medium">Edit draft</summary>
      <form action={action} className="mt-3">
        <fieldset disabled={pending} className="space-y-3">
          <label className="grid gap-1">
            Owner role
            <input className={field} name="owner_role" value={values.owner_role} required maxLength={255}
              onChange={event => change('owner_role', event.target.value)} />
          </label>
          <div className="grid gap-3 sm:grid-cols-2">
            <label className="grid gap-1">
              Effective date
              <input className={field} name="effective_from" type="date" value={values.effective_from}
                onChange={event => change('effective_from', event.target.value)} />
            </label>
            <label className="grid gap-1">
              Risk
              <select className={field} name="risk" value={values.risk} onChange={event => change('risk', event.target.value)}>
                <option value="">Awaiting confirmation</option>
                {['low', 'medium', 'high', 'critical'].map(value => <option key={value} value={value}>{value}</option>)}
              </select>
            </label>
          </div>
          {configurations.map(([name, label]) => name !== 'trigger_rule' || needsTrigger || Object.keys(draft.trigger_rule).length > 0 ? (
            <label className="grid gap-1" key={name}>
              {label}
              <textarea className={`${field} font-mono text-xs`} name={name} rows={4} maxLength={12000}
                value={values[name]} onChange={event => change(name, event.target.value)} />
            </label>
          ) : <input key={name} type="hidden" name={name} value={values[name]} />)}
          <p className="text-xs text-muted-foreground">Use a unique lowercase code and a true or false required flag for each evidence item.</p>
          <div className="flex flex-wrap gap-2">
            <button className={button} name="operation" value="save">Save draft</button>
            <button className={button} name="operation" value="submit">Submit for review</button>
          </div>
          {pending && <p role="status">Saving…</p>}
          {message && <p role="status">{message}</p>}
        </fieldset>
      </form>
    </details>
  )
}

export function RuleReviewForm({ id, updatedAt }: { id: string; updatedAt: string }) {
  const [publishMessage, publish, publishing] = useActionState(changeRule.bind(null, id, updatedAt, 'publish'), '')
  const [returnMessage, returnDraft, returning] = useActionState(changeRule.bind(null, id, updatedAt, 'return'), '')
  const [note, setNote] = useState('')

  return (
    <div className="space-y-3 text-sm">
      <form action={publish} className="space-y-2">
        <button className={button} type="submit" disabled={publishing || returning}>Publish rule</button>
        {publishing && <p role="status">Publishing…</p>}
        {publishMessage && <p role="status">{publishMessage}</p>}
      </form>
      <details>
        <summary className="cursor-pointer font-medium">Return to author</summary>
        <form action={returnDraft} className="mt-2 space-y-2">
          <label className="grid gap-1">
            Changes requested
            <textarea className={field} name="review_note" rows={2} maxLength={2000} required
              value={note} onChange={event => setNote(event.target.value)} />
          </label>
          <button className={button} type="submit" disabled={publishing || returning}>Return to draft</button>
          {returning && <p role="status">Returning…</p>}
          {returnMessage && <p role="status">{returnMessage}</p>}
        </form>
      </details>
    </div>
  )
}
