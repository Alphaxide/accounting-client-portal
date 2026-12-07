'use client'

import { useEffect, useRef, useState, type FormEvent, type ReactNode } from 'react'
import { formatDate, portal, saveBlob, todayInNairobi, type DocumentRecord, type Entity, type WorkItem } from '@/lib/portal'
import { Empty, Feedback, Field, Panel, Status, field, primary, secondary } from './portal-ui'

type AuditStatus = 'planning' | 'fieldwork' | 'review' | 'signed_off'
type TaxStatus = 'preparing' | 'review' | 'approved' | 'filed' | 'rejected'
type Audit = {
  id: string; entity_id: string; title: string; owner: string; period_start: string; period_end: string; due_on: string
  status: AuditStatus; revision: number; can_prepare: boolean; can_review: boolean
  accepted: boolean; independence: string | null; plan: string | null; materiality: number | null
  conclusion: string | null; review_note: string | null; signer: string | null; signed_at: string | null
  trial_balance: { count: number; filename: string; source_version_id: string } | null
  procedures: Procedure[]
}
type Procedure = {
  id: string; title: string; risk: string; assignee: string; due_on: string; revision: number; mine: boolean
  result: string | null; finding: string | null; resolution: string | null; evidence_version_id: string | null
  filename: string | null; document_id: string | null
}
type Tax = {
  id: string; tax_type: keyof typeof taxNames; entity_id: string; entity_name: string; owner: string
  period_start: string; period_end: string; due_on: string; amendment_of: string | null
  status: TaxStatus; revision: number; mine: boolean; can_review: boolean
  amount_due: number | null; is_nil: boolean; reconciliation: string | null; review_note: string | null
  filing_reference: string | null; filed_on: string | null; payment_reference: string | null; paid_on: string | null
  return_version_id: string | null; acknowledgement_version_id: string | null; payment_version_id: string | null
  evidence?: { version_id: string; document_id: string; filename: string }[]
}
type LegacyPaye = Pick<Tax, 'id' | 'entity_id' | 'entity_name' | 'period_start' | 'period_end' | 'due_on'> & {
  status: 'open' | 'submitted' | 'approved' | 'closed'; filing: { reference: string; filed_on: string } | null
}
type Schedule = {
  id: string; entity_id: string; tax_type: keyof typeof taxNames; cadence_months: number
  first_period: string; due_month_after_start: number; due_day: number; rule_source: string
}
type Action = {
  id: string; title: string; assignee: string; due_on: string; entity_name: string
  completed_at: string | null; resolution: string | null; mine: boolean; can_reassign: boolean
}
type Data = { entities: Entity[]; audits: Audit[]; tax: Tax[]; legacy_paye: LegacyPaye[]; schedules: Schedule[]; actions: Action[]; schedule_entities: string[] }
type TrialBalanceAccount = { account: string; debit: string; credit: string }
type Values = Record<string, string | number | null | TrialBalanceAccount[]>
type Change = (operation: string, input: Values) => Promise<string | undefined>
type OpenDocument = (document: DocumentRecord, version?: string) => void
const taxNames = { PAYE: 'PAYE', VAT: 'VAT', withholding: 'Withholding tax', income_tax: 'Income tax' }
const statusNames = {
  planning: 'Planning', fieldwork: 'Fieldwork', review: 'Awaiting review', signed_off: 'Signed off',
  preparing: 'Preparing', approved: 'Approved for filing', filed: 'Filed', rejected: 'Rejected',
}
const grid = 'grid gap-3 sm:grid-cols-2'

export function useDelivery(workspace: string, engagement: string, revision: number, onSaved: () => void) {
  const path = 'workspaces/' + workspace + '/delivery'
  const [data, setData] = useState<Data>()
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const [refresh, setRefresh] = useState(0)
  const pending = useRef(false)

  useEffect(() => {
    const controller = new AbortController()
    const query = engagement ? '?engagement_id=' + engagement : ''
    portal<Data>(path + query, { signal: controller.signal }).then((result) => {
      if (!controller.signal.aborted) { setData(result); setError('') }
    }).catch((problem: Error) => { if (!controller.signal.aborted) setError(problem.message) })
    return () => controller.abort()
  }, [path, engagement, revision, refresh])

  const change: Change = async (operation, input) => {
    if (pending.current) return
    pending.current = true
    setBusy(true)
    setError('')
    try {
      const result = await portal<{ id: string }>(path, { data: { operation, input: { engagement_id: engagement || null, ...input } } })
      setRefresh((value) => value + 1)
      onSaved()
      return result.id
    } catch (problem) {
      setError((problem as Error).message)
    } finally {
      pending.current = false
      setBusy(false)
    }
  }
  return { data, error, busy, change, refresh: () => setRefresh((value) => value + 1) }
}

function Editor({ operation, input, newId, label, change, busy, children, onDone }: {
  operation: string; input?: Values; newId?: 'id' | 'procedure_id'; label: string; change: Change
  busy: boolean; children?: ReactNode; onDone?: (id: string) => void
}) {
  const retry = useRef<{ values: string; id: string } | null>(null)
  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const form = event.currentTarget
    const values = { ...input, ...Object.fromEntries([...new FormData(form)].map(([key, value]) => [key, String(value)])) }
    if (newId) {
      const serialized = JSON.stringify(values)
      if (retry.current?.values !== serialized) retry.current = { values: serialized, id: crypto.randomUUID() }
      values[newId] = retry.current.id
    }
    const saved = await change(operation, values)
    if (saved) {
      retry.current = null
      form.reset()
      onDone?.(saved)
    }
  }
  return <form className="space-y-3" onSubmit={submit}>
    <fieldset disabled={busy} className="space-y-3">{children}
      <button className={secondary}>{label}</button>
    </fieldset>
  </form>
}

function TextArea({ name, label, value, required = false }: { name: string; label: string; value?: string | null; required?: boolean }) {
  return <label className="block text-xs font-medium">{label}
    <textarea name={name} className={field} required={required} maxLength={3000} defaultValue={value ?? ''} rows={2} />
  </label>
}

function EntityField({ entities }: { entities: Entity[] }) {
  return <label className="block text-xs font-medium">Legal entity
    <select name="entity_id" className={field} required>{entities.map((entity) => <option key={entity.id} value={entity.id}>{entity.name}</option>)}</select>
  </label>
}

function TaxTypeField() {
  return <label className="block text-xs font-medium">Tax type<select className={field} name="tax_type">
    {Object.entries(taxNames).map(([value, label]) => <option key={value} value={value}>{label}</option>)}
  </select></label>
}

function EvidenceField({ documents, label, required = false, selected }: {
  documents: DocumentRecord[]; label: string; required?: boolean; selected?: string | null
}) {
  return <label className="block text-xs font-medium">{label}
    <select name="version_id" className={field} defaultValue={selected ?? ''} required={required}>
      <option value="">{required ? 'Choose a file' : 'No file selected'}</option>
      {selected && !documents.some((doc) => doc.version_id === selected) && <option value={selected}>Keep recorded version</option>}
      {documents.map((doc) => <option key={doc.version_id} value={doc.version_id}>{doc.filename} · v{doc.version_number}</option>)}
    </select>
  </label>
}

function EvidenceLink({ version, documents, open, label, documentId, filename }: {
  version: string | null; documents: DocumentRecord[]; open: OpenDocument; label: string; documentId?: string | null; filename?: string | null
}) {
  if (!version) return null
  const doc = documents.find((value) => value.version_id === version || value.document_id === documentId)
  return doc ? <button className={secondary} onClick={() => open(doc, version)}>{label} · {filename ?? doc.filename}</button>
    : <span className="text-xs text-[#777770]">{label} · Recorded version {version}</span>
}

function exportRecord(record: unknown, filename: string) {
  saveBlob(new Blob([JSON.stringify(record, null, 2)], { type: 'application/json' }), filename + '.json')
}

export function DeliveryView({ workspace, engagement, section, selected, revision, documents, onSaved, onDocument, onLegacyPaye }: {
  workspace: string; engagement: string; section: 'audits' | 'tax' | 'actions' | 'reports'; selected: string; revision: number
  documents: DocumentRecord[]; onSaved: () => void; onDocument: OpenDocument; onLegacyPaye: (item: WorkItem) => void
}) {
  const state = useDelivery(workspace, engagement, revision, onSaved)
  const [active, setActive] = useState(selected)
  useEffect(() => setActive(selected), [selected])
  const { data, change, busy, error } = state
  if (!data) return error ? <div className="space-y-3"><Feedback>{error}</Feedback><button className={secondary} onClick={state.refresh}>Retry</button></div>
    : <Empty>Loading engagement work…</Empty>

  const audit = data.audits.find((value) => value.id === active || value.procedures.some((item) => item.id === active))
  const item = data.tax.find((value) => value.id === active)
  const action = data.actions.find((value) => value.id === active)
  const schedules = data.schedule_entities ?? []
  return <div className="space-y-4">
    <Feedback>{error}</Feedback>
    {section === 'reports' && <DeliveryReport data={data} />}
    {section === 'audits' && <>
      <Panel title="Audit engagements">
        <div className="divide-y divide-[#eeeeea]">
          {data.audits.map((audit) => <RecordButton key={audit.id} title={audit.title} detail={audit.owner + ' · ' + formatDate(audit.due_on)}
            status={statusNames[audit.status]} selected={audit.id === active} onClick={() => setActive(audit.id)} />)}
          {!data.audits.length && <Empty>No audit engagements.</Empty>}
        </div>
      </Panel>
      {audit && <AuditDetail key={audit.id + ':' + audit.revision} audit={audit} change={change} busy={busy}
        documents={documents.filter((doc) => doc.entity_id === audit.entity_id && doc.scan_status === 'clean')} open={onDocument} />}
      {!!data.entities.length && <Panel title="Start an audit"><div className="p-5">
        <Editor operation="audit_create" input={{ engagement_id: engagement }} newId="id" label="Create audit" change={change} busy={busy} onDone={setActive}>
          <div className={grid}>
            <Field name="title" label="Audit title" required maxLength={140} />
            <EntityField entities={data.entities} />
            <Field name="period_start" label="Period start" type="date" required />
            <Field name="period_end" label="Period end" type="date" required />
            <Field name="due_on" label="Audit deadline" type="date" required />
          </div>
        </Editor>
      </div></Panel>}
    </>}
    {section === 'tax' && <>
      <Panel title="Tax filings">
        <div className="divide-y divide-[#eeeeea]">
          {data.tax.map((item) => <RecordButton key={item.id} title={taxNames[item.tax_type] + ' · ' + item.entity_name}
            detail={formatDate(item.period_start) + ' – ' + formatDate(item.period_end) + ' · ' + item.owner}
            status={statusNames[item.status]} selected={item.id === active} onClick={() => setActive(item.id)} />)}
          {data.legacy_paye.map((period) => <RecordButton key={period.id} title={'PAYE · ' + period.entity_name}
            detail={formatDate(period.period_start) + (period.filing ? ' · ' + period.filing.reference : '')}
            status={period.status === 'closed' ? 'Closed' : period.filing ? 'Filing recorded' : period.status}
            selected={period.id === active} onClick={() => {
              setActive(period.id)
              if (!engagement) onLegacyPaye({ ...period, title: 'PAYE · ' + period.entity_name, client_name: period.entity_name,
                state: period.status === 'closed' ? 'completed' : 'upcoming', kind: 'obligation', paye: true, engagement_id: null, action_label: period.status })
            }} />)}
          {!data.tax.length && !data.legacy_paye.length && <Empty>No filings recorded.</Empty>}
        </div>
      </Panel>
      {item && <TaxDetail key={item.id + ':' + item.revision} filing={item} change={change} busy={busy}
        documents={documents.filter((doc) => doc.entity_id === item.entity_id && doc.scan_status === 'clean')} open={onDocument} onSelect={setActive} />}
      {!!data.entities.length && <Panel title="Open a tax period"><div className="p-5">
        <Editor operation="tax_create" newId="id" label="Open period" change={change} busy={busy} onDone={setActive}>
          <div className={grid}>
            <EntityField entities={data.entities} /><TaxTypeField />
            <Field name="period_start" label="Period start" type="date" required /><Field name="period_end" label="Period end" type="date" required />
            <Field name="due_on" label="Filing deadline" type="date" required />
          </div>
        </Editor>
      </div></Panel>}
      <Panel title="Tax obligations">
        <div className="divide-y divide-[#eeeeea]">
          {data.schedules.map((schedule) => <div key={schedule.id} className="space-y-3 p-5 text-xs">
            <strong>{taxNames[schedule.tax_type]} · {data.entities.find((entity) => entity.id === schedule.entity_id)?.name}</strong>
            <p>{schedule.cadence_months === 12 ? 'Annual' : 'Monthly'} · {schedule.rule_source}</p>
            <Editor operation="tax_generate" input={{ entity_id: schedule.entity_id, schedule_id: schedule.id }} newId="id" label="Generate period" change={change} busy={busy} onDone={setActive}>
              <Field name="period_start" label="Reporting period start" type="date" required />
            </Editor>
            {schedules.includes(schedule.entity_id) && <Editor operation="tax_disable_schedule" input={{ id: schedule.id, entity_id: schedule.entity_id }} label="Deactivate obligation" change={change} busy={busy} />}
          </div>)}
          {!data.schedules.length && <Empty>No approved schedules.</Empty>}
          {!!schedules.length && <div className="p-5">
            <Editor operation="tax_schedule" newId="id" label="Approve obligation schedule" change={change} busy={busy}>
              <div className={grid}>
                <EntityField entities={data.entities.filter((entity) => schedules.includes(entity.id))} /><TaxTypeField />
                <label className="text-xs font-medium">Frequency<select className={field} name="cadence_months"><option value="1">Monthly</option><option value="12">Annual</option></select></label>
                <Field label="First period start" name="period_start" type="date" required />
                <Field label="Due month offset from period start" name="due_month_after_start" type="number" min="1" max="24" required />
                <Field label="Day of that month" name="due_day" type="number" min="1" max="31" required />
              </div>
              <Field label="Reviewed rule source or reference" name="rule_source" required maxLength={500} />
            </Editor>
          </div>}
        </div>
      </Panel>
    </>}
    {section === 'actions' && <>
      <Panel title="Assigned actions"><div className="divide-y divide-[#eeeeea]">
        {data.actions.map((value) => <RecordButton key={value.id} title={value.title} detail={value.assignee + ' · ' + formatDate(value.due_on)}
          status={value.completed_at ? 'Completed' : 'Open'} selected={value.id === active} onClick={() => setActive(value.id)} />)}
        {!data.actions.length && <Empty>Create an action from a message to assign it to a colleague or client.</Empty>}
      </div></Panel>
      {action && <Panel title={action.title} detail={action.entity_name + ' · Assigned to ' + action.assignee}>
        <div className="space-y-4 p-5 text-xs">
          {action.resolution && <p>{action.resolution}</p>}
          {!action.completed_at && action.mine && <Editor operation="action_complete" input={{ id: action.id }} label="Complete action" change={change} busy={busy}>
            <TextArea name="resolution" label="Outcome" required />
          </Editor>}
          {!action.completed_at && action.can_reassign && <Editor operation="action_reassign" input={{ id: action.id }} label="Reassign" change={change} busy={busy}>
            <Field name="assignee" label="New assignee email" type="email" required />
          </Editor>}
        </div>
      </Panel>}
    </>}
  </div>
}

function RecordButton({ title, detail, status, selected, onClick }: {
  title: string; detail: string; status: string; selected: boolean; onClick: () => void
}) {
  return <button type="button" aria-pressed={selected} onClick={onClick}
    className="flex w-full items-center justify-between gap-3 px-5 py-3 text-left text-xs hover:bg-[#f7f7f4] aria-pressed:bg-[#eaf6e7]">
    <span><strong className="block">{title}</strong><span className="text-[#777770]">{detail}</span></span><Status label={status} />
  </button>
}

function DeliveryReport({ data }: { data: Data }) {
  const today = todayInNairobi()
  const filings = data.tax.filter((value) => value.due_on < today && value.status !== 'filed')
  const archived = data.audits.filter((value) => value.status === 'signed_off')
  return <Panel title="Engagement delivery" action={<button className={secondary} onClick={() =>
    exportRecord({ audit_engagements: archived, tax_filings: data.tax, existing_paye: data.legacy_paye, actions: data.actions }, 'engagement-register')}>Export engagement register</button>}>
    <dl className="grid gap-4 p-5 text-xs sm:grid-cols-2">
      <div><dt>Overdue unfiled periods</dt><dd className="text-xl font-semibold">{filings.length}</dd></div>
      <div><dt>Filed periods awaiting payment</dt><dd className="text-xl font-semibold">{data.tax.filter((value) => value.status === 'filed' && (value.amount_due ?? 0) > 0 && !value.paid_on).length}</dd></div>
      <div><dt>Audits awaiting review</dt><dd className="text-xl font-semibold">{data.audits.filter((value) => value.status === 'review').length}</dd></div>
      <div><dt>Unresolved audit findings</dt><dd className="text-xl font-semibold">{data.audits.flatMap((value) => value.procedures).filter((value) => value.finding && !value.resolution).length}</dd></div>
    </dl>
  </Panel>
}

function AuditDetail({ audit, documents, open, change, busy }: {
  audit: Audit; documents: DocumentRecord[]; open: OpenDocument; change: Change; busy: boolean
}) {
  const input = { id: audit.id, revision: audit.revision }
  const editingPlan = audit.can_prepare && ['planning', 'fieldwork'].includes(audit.status)
  return <Panel title={audit.title} detail={statusNames[audit.status] + ' · ' + audit.owner + ' · Due ' + formatDate(audit.due_on)}>
    <div className="space-y-5 p-5 text-xs">
      <p>{formatDate(audit.period_start)} – {formatDate(audit.period_end)}</p>
      {audit.review_note && <p className="rounded-md bg-[#fff5db] p-3">Review note · {audit.review_note}</p>}
      {editingPlan ? <Editor operation="audit_plan" input={input} label="Save engagement plan" change={change} busy={busy}>
        <label className="flex items-center gap-2"><input type="checkbox" name="accepted" value="true" defaultChecked={audit.accepted} required /> Confirm engagement acceptance</label>
        <div className={grid}>
          <TextArea name="independence" label="Independence and conflicts assessment" value={audit.independence} required />
          <TextArea name="plan" label="Scope, assessed risks and audit plan" value={audit.plan} required />
          <Field name="materiality" label="Materiality" type="number" min="0.01" step="0.01" defaultValue={audit.materiality ?? undefined} required />
        </div>
      </Editor> : audit.plan && <dl className="space-y-3">
        <div><dt className="font-semibold">Independence assessment</dt><dd className="whitespace-pre-wrap">{audit.independence}</dd></div>
        <div><dt className="font-semibold">Scope, risks and plan</dt><dd className="whitespace-pre-wrap">{audit.plan}</dd></div>
        <div><dt className="font-semibold">Materiality</dt><dd>{audit.materiality}</dd></div>
      </dl>}
      {(editingPlan || (audit.can_review && ['planning', 'fieldwork'].includes(audit.status))) && <details>
        <summary className="cursor-pointer text-[#168708]">Reassign audit owner</summary>
        <div className="pt-3"><Editor operation="audit_reassign" input={input} label="Reassign audit" change={change} busy={busy}>
          <Field name="assignee" label="New audit owner email" type="email" required />
        </Editor></div>
      </details>}
      {audit.trial_balance && <div className="space-y-2">
        <p>Trial balance · {audit.trial_balance.count} accounts · {audit.trial_balance.filename}</p>
        <EvidenceLink version={audit.trial_balance.source_version_id} documents={documents} open={open} label="Source file" />
      </div>}
      {editingPlan && <TrialBalanceForm audit={audit} documents={documents} change={change} busy={busy} />}
      <section className="space-y-3">
        <h3 className="font-semibold">Procedures and workpapers</h3>
        {audit.procedures.map((item) => <div key={item.id + ':' + item.revision} className="space-y-3 rounded-lg border border-[#eeeeea] p-4">
          <p><strong>{item.title}</strong> · {item.assignee} · {formatDate(item.due_on)}</p>
          <p>Risk · {item.risk}</p>
          {item.mine && audit.status === 'fieldwork' ? <Editor operation="procedure_result"
            input={{ id: audit.id, procedure_id: item.id, revision: item.revision }} label="Save workpaper" change={change} busy={busy}>
            <TextArea name="result" label="Work performed and result" value={item.result} required />
            <div className={grid}><TextArea name="finding" label="Finding or exception" value={item.finding} />
              <TextArea name="resolution" label="Resolution" value={item.resolution} /></div>
            <EvidenceField documents={documents} label="Supporting file" selected={item.evidence_version_id} />
          </Editor> : <div className="space-y-1">
            <p>{item.result ?? 'Awaiting workpaper'}</p>
            {item.finding && <p>Finding · {item.finding}</p>}{item.resolution && <p>Resolution · {item.resolution}</p>}
          </div>}
          {editingPlan && !item.result && <details>
            <summary className="cursor-pointer text-[#168708]">Reassign procedure</summary>
            <div className="pt-3"><Editor operation="procedure_reassign" input={{ ...input, procedure_id: item.id, procedure_revision: item.revision }}
              label="Reassign procedure" change={change} busy={busy}>
              <Field name="assignee" label="New procedure assignee email" type="email" required />
            </Editor></div>
          </details>}
          {item.evidence_version_id && <EvidenceLink version={item.evidence_version_id} documents={documents} open={open} label="Workpaper evidence" documentId={item.document_id} filename={item.filename} />}
        </div>)}
        {!audit.procedures.length && <p className="text-[#777770]">No procedures assigned yet.</p>}
      </section>
      {audit.can_prepare && audit.status === 'fieldwork' && <>
        <Editor operation="procedure_create" input={input} newId="procedure_id" label="Assign procedure" change={change} busy={busy}>
          <div className={grid}>
            <Field name="title" label="Procedure" required maxLength={140} /><Field name="risk" label="Risk addressed" required maxLength={1000} />
            <Field name="assignee" label="Assigned team member email" type="email" required />
            <Field name="due_on" label="Procedure deadline" type="date" required />
          </div>
        </Editor>
        <Editor operation="audit_submit" input={input} label="Submit audit for review" change={change} busy={busy}>
          <TextArea name="conclusion" label="Audit conclusion" value={audit.conclusion} required />
        </Editor>
      </>}
      {audit.conclusion && audit.status !== 'fieldwork' && <p className="whitespace-pre-wrap">Conclusion · {audit.conclusion}</p>}
      {audit.status === 'review' && audit.can_review && <>
        <Editor operation="audit_sign" input={input} label="Sign off and archive audit" change={change} busy={busy}>
          <EvidenceField documents={documents.filter((doc) => doc.decision === 'approved' && doc.period_start === audit.period_start && doc.period_end === audit.period_end)}
            label="Approved final report" required />
          <Field name="retained_until" label="Retain audit records until" type="date" min={todayInNairobi()} required />
        </Editor>
        <Editor operation="audit_return" input={input} label="Return audit to preparer" change={change} busy={busy}>
          <TextArea name="note" label="Review notes" required />
        </Editor>
      </>}
      {audit.signer && audit.signed_at && <p>Signed by {audit.signer} on {formatDate(audit.signed_at.split('T')[0])}</p>}
    </div>
  </Panel>
}

function TaxDetail({ filing, documents, open, change, busy, onSelect }: {
  filing: Tax; documents: DocumentRecord[]; open: OpenDocument; change: Change; busy: boolean; onSelect: (id: string) => void
}) {
  const input = { id: filing.id, revision: filing.revision }
  const scope = documents.filter((doc) => doc.period_start === filing.period_start && doc.period_end === filing.period_end)
  return <Panel title={taxNames[filing.tax_type] + ' · ' + filing.entity_name}
    detail={statusNames[filing.status] + ' · ' + formatDate(filing.period_start) + ' – ' + formatDate(filing.period_end)}>
    <div className="space-y-4 p-5 text-xs">
      <p>Owner · {filing.owner} · Due {formatDate(filing.due_on)}{filing.amendment_of && ' · Amended return'}</p>
      {filing.review_note && <p className="rounded-md bg-[#fff5db] p-3">{filing.review_note}</p>}
      {filing.amount_due !== null && <p>Amount due · {filing.amount_due}{filing.is_nil && ' · Nil return'}</p>}
      {filing.reconciliation && <p className="whitespace-pre-wrap">Reconciliation · {filing.reconciliation}</p>}
      {filing.filing_reference && <p>Filed {formatDate(filing.filed_on)} · {filing.filing_reference}</p>}
      {filing.payment_reference && <p>Paid {formatDate(filing.paid_on)} · {filing.payment_reference}</p>}
      <div className="flex flex-wrap gap-2">
        {([[filing.return_version_id, 'Prepared return'], [filing.acknowledgement_version_id, 'Filing acknowledgement'],
          [filing.payment_version_id, 'Payment receipt']] as const).map(([version, label]) => {
          const metadata = filing.evidence?.find((value) => value.version_id === version)
          return <EvidenceLink key={label} version={version} documents={documents} open={open} label={label}
            documentId={metadata?.document_id} filename={metadata?.filename} />
        })}
      </div>
      {(filing.mine || filing.can_review) && ['preparing', 'approved'].includes(filing.status) && <details>
        <summary className="cursor-pointer text-[#168708]">Reassign filing owner</summary>
        <div className="pt-3"><Editor operation="tax_reassign" input={input} label="Reassign filing" change={change} busy={busy}>
          <Field name="assignee" label="New filing owner email" type="email" required />
        </Editor></div>
      </details>}
      {filing.mine && filing.status === 'preparing' && <Editor operation="tax_submit" input={input} label="Submit return for review" change={change} busy={busy}>
        <EvidenceField documents={scope} label="Prepared return for this period" required />
        <Field name="amount_due" label="Amount due" type="number" step="0.01" min="0" required />
        <label className="flex items-center gap-2"><input type="checkbox" name="is_nil" value="true" /> Nil return</label>
        <TextArea name="note" label="Reconciliation and checks" required />
      </Editor>}
      {filing.can_review && filing.status === 'review' && <>
        <Editor operation="tax_approve" input={input} label="Approve for filing" change={change} busy={busy} />
        <Editor operation="tax_return" input={input} label="Return to filing owner" change={change} busy={busy}>
          <TextArea name="note" label="Reason for returning" required />
        </Editor>
      </>}
      {filing.mine && filing.status === 'approved' && <>
        <p>Submit the approved return on iTax, then record the acknowledgement here.</p>
        <Editor operation="tax_file" input={input} label="Record acknowledged filing" change={change} busy={busy}>
          <div className={grid}><Field name="reference" label="KRA acknowledgement reference" required maxLength={255} />
            <Field name="actual_date" label="Actual filing date" type="date" required /></div>
          <EvidenceField documents={scope} label="Acknowledgement document" required />
        </Editor>
        <Editor operation="tax_reject" input={input} label="Record rejected submission" change={change} busy={busy}>
          <TextArea name="note" label="iTax rejection reason" required />
        </Editor>
      </>}
      {filing.mine && filing.status === 'filed' && (filing.amount_due ?? 0) > 0 && !filing.paid_on &&
        <Editor operation="tax_pay" input={input} label="Record payment" change={change} busy={busy}>
          <div className={grid}><Field name="reference" label="Payment reference" required maxLength={255} />
            <Field name="actual_date" label="Payment date" type="date" required /></div>
          <EvidenceField documents={scope} label="Payment receipt" required />
        </Editor>}
      {['filed', 'rejected'].includes(filing.status) &&
        <Editor operation="tax_create" input={{ entity_id: filing.entity_id, amendment_of: filing.id }} newId="id"
          label="Create corrected return" change={change} busy={busy} onDone={onSelect}>
          <Field name="due_on" label="Correction deadline" type="date" required />
        </Editor>}
    </div>
  </Panel>
}

function parseTrialBalance(csv: string): TrialBalanceAccount[] {
  const decode = (value: string) => value.startsWith('"') ? value.slice(1, -1).replaceAll('""', '"').trim() : value.trim()
  const rows = csv.replace(/^\uFEFF/, '').split(/\r?\n/).filter((row) => row.trim())
  if (rows.shift()?.trim().toLowerCase() !== 'account,debit,credit') {
    throw new Error('Use a CSV with account,debit,credit as the first row.')
  }
  if (!rows.length || rows.length > 250) throw new Error('Import 1 to 250 accounts at a time.')
  return rows.map((row, index) => {
    const match = row.match(/^("(?:[^"]|"")*"|[^",]*),("(?:[^"]|"")*"|[^",]*),("(?:[^"]|"")*"|[^",]*)$/)
    if (!match) throw new Error('Check the columns on CSV row ' + (index + 2) + '.')
    const [account, debit, credit] = match.slice(1).map(decode)
    return { account, debit: debit || '0', credit: credit || '0' }
  })
}

function TrialBalanceForm({ audit, documents, change, busy }: {
  audit: Audit; documents: DocumentRecord[]; change: Change; busy: boolean
}) {
  const [error, setError] = useState('')
  const [reading, setReading] = useState(false)
  const sources = documents.filter((doc) => doc.period_start === audit.period_start && doc.period_end === audit.period_end &&
    doc.filename.toLowerCase().endsWith('.csv'))
  if (!sources.length) return <p className="text-[#777770]">Upload a trial balance CSV for this reporting period to import account balances.</p>
  return <form className="space-y-2" onSubmit={async (event) => {
    event.preventDefault()
    const form = event.currentTarget
    const source = new FormData(form).get('source')
    const doc = sources.find((value) => value.version_id === source)
    if (!doc || busy || reading) return
    setReading(true)
    setError('')
    try {
      const grant = await portal<{ url: string } | Blob>(doc.scope + '/documents/' + doc.version_id + '/download')
      const file = grant instanceof Blob ? grant : await fetch(grant.url, { cache: 'no-store', referrerPolicy: 'no-referrer' }).then((response) => {
        if (!response.ok) throw new Error('Could not read the source file.')
        return response.blob()
      })
      if (file.size > 32_000) throw new Error('The trial balance CSV must be smaller than 32 KB.')
      const accounts = parseTrialBalance(await file.text())
      if (new Blob([JSON.stringify(accounts)]).size > 30_000) throw new Error('Shorten account labels to fit the import limit.')
      await change('audit_trial_balance', { id: audit.id, revision: audit.revision, version_id: doc.version_id, accounts })
    } catch (problem) {
      setError((problem as Error).message)
    } finally {
      setReading(false)
    }
  }}>
    <Feedback>{error}</Feedback>
    <label className="block text-xs font-medium">Trial balance CSV<select name="source" className={field} required>
      <option value="">Choose the uploaded CSV</option>
      {sources.map((doc) => <option key={doc.version_id} value={doc.version_id}>{doc.filename}</option>)}
    </select></label>
    <p className="text-[#777770]">Use the columns account, debit, credit. Include up to 250 accounts for the full period.</p>
    <button className={secondary} disabled={busy || reading}>{reading ? 'Importing…' : 'Import trial balance'}</button>
  </form>
}

type ArchivedEvidence = { version_id: string; filename: string }
type ArchiveRecord = {
  issued_report: ArchivedEvidence
  trial_balance: { source_version_id: string; filename: string } | null
  workpapers: { evidence_version_id: string | null; filename: string | null }[]
}
type ArchivedAudit = {
  id: string; title: string; client: string; entity: string; signed_at: string; retained_until: string; record?: ArchiveRecord
}

export function AuditArchive({ workspace, revision }: { workspace: string; revision: number }) {
  const [audits, setAudits] = useState<ArchivedAudit[]>()
  const [selected, setSelected] = useState<ArchivedAudit>()
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const path = 'workspaces/' + workspace + '/audit-archive'
  useEffect(() => {
    const controller = new AbortController()
    portal<ArchivedAudit[]>(path, { signal: controller.signal }).then((value) => {
      if (!controller.signal.aborted) setAudits(value)
    }).catch((problem: Error) => { if (!controller.signal.aborted) setError(problem.message) })
    return () => controller.abort()
  }, [path, revision])

  async function open(id: string) {
    setBusy(true)
    setError('')
    try {
      const [audit] = await portal<ArchivedAudit[]>(path + '?audit_id=' + id)
      setSelected(audit)
      if (!audit) setError('The archived audit is unavailable.')
    } catch (problem) {
      setError((problem as Error).message)
    } finally {
      setBusy(false)
    }
  }

  async function download(id: string, document: ArchivedEvidence) {
    setBusy(true)
    setError('')
    try {
      const result = await portal<{ url: string } | Blob>(path + '/' + id + '/' + document.version_id + '/download')
      if (result instanceof Blob) saveBlob(result, document.filename)
      else {
        const link = window.document.createElement('a')
        link.href = result.url
        link.referrerPolicy = 'no-referrer'
        link.click()
      }
    } catch (problem) {
      setError((problem as Error).message)
    } finally {
      setBusy(false)
    }
  }

  const record = selected?.record
  const files = record ? [record.issued_report,
    ...(record.trial_balance ? [{ version_id: record.trial_balance.source_version_id, filename: record.trial_balance.filename }] : []),
    ...record.workpapers.flatMap((item) => item.evidence_version_id && item.filename ? [{ version_id: item.evidence_version_id, filename: item.filename }] : []),
  ] : []
  return <Panel title="Signed audit archive">
    <div className="space-y-3 p-5">
      <Feedback>{error}</Feedback>
      {!audits && !error && <p className="text-xs">Loading archived audits…</p>}
      {audits?.length === 0 && <p className="text-xs">No signed audits available.</p>}
      {audits?.map((audit) => <button key={audit.id} className={secondary + ' mr-2'} aria-pressed={selected?.id === audit.id}
        disabled={busy} onClick={() => void open(audit.id)}>{audit.client} · {audit.title}</button>)}
      {selected && record && <section className="space-y-3 rounded-lg border border-[#eeeeea] p-4 text-xs">
        <h3 className="font-semibold">{selected.title} · {selected.entity}</h3>
        <p>Signed {formatDate(selected.signed_at.split('T')[0])} · Retained until {formatDate(selected.retained_until)}</p>
        <button className={secondary} onClick={() => exportRecord(record, 'audit-closeout-' + selected.id)}>Export closeout record</button>
        <div className="flex flex-wrap gap-2">
          {[...new Map(files.map((file) => [file.version_id, file])).values()].map((file) =>
            <button key={file.version_id} className={secondary} disabled={busy} onClick={() => void download(selected.id, file)}>{file.filename}</button>)}
        </div>
      </section>}
    </div>
  </Panel>
}
