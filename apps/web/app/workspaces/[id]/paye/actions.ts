'use server'

import { revalidatePath } from 'next/cache'
import { redirect } from 'next/navigation'
import { fetchWorkspaceApi } from '@/lib/workspace-session'

const uuid = /^[\da-f]{8}(-[\da-f]{4}){3}-[\da-f]{12}$/i
const date = /^\d{4}-\d{2}-\d{2}$/
const amount = /^\d{1,14}(\.\d{1,2})?$/

type Operation = 'link' | 'reconcile' | 'submit' | 'return' | 'approve' | 'file' | 'close'

const saved: Partial<Record<Operation, string>> = {
  link: 'Evidence linked.', reconcile: 'Reconciliation recorded.', file: 'Filing recorded.',
}

const conflict: Record<Operation, string> = {
  link: 'Choose a current, approved file for this entity and reporting period.',
  reconcile: 'Resolve the difference between the payroll total and the return total before saving.',
  submit: 'Before submitting, record reconciliation and link all required preparation evidence.',
  return: 'Reload the period to check whether it can be returned.',
  approve: 'Check that reconciliation and required preparation evidence are current.',
  file: 'The period must be approved before you record filing.',
  close: 'Record filing and check that every required file is current and approved before closing.',
}

export async function createPayePeriod(workspaceId: string, _previous: string, form: FormData) {
  const entityId = String(form.get('entity_id') ?? '')
  const month = String(form.get('reporting_month') ?? '')
  if (!uuid.test(workspaceId) || !uuid.test(entityId) || !/^\d{4}-\d{2}$/.test(month)
    || form.get('applicability_confirmed') !== 'on') {
    return 'Choose an entity and month, and confirm that the rule applies.'
  }

  const response = await fetchWorkspaceApi(`/${workspaceId}/paye`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ entity_id: entityId, reporting_month: `${month}-01`, applicability_confirmed: true }),
  })
  if (response?.status === 409) return 'Check that a supported monthly PAYE rule is published for this reporting month.'
  if (response?.status === 403 || response?.status === 404) return 'You do not have access to create this period.'
  if (!response?.ok) return 'The period could not be opened. Check the month and try again.'
  const id = await response.json()
  if (typeof id !== 'string' || !uuid.test(id)) return 'The period is temporarily unavailable.'
  revalidatePath(`/workspaces/${workspaceId}/paye`)
  revalidatePath(`/workspaces/${workspaceId}/work`)
  redirect(`/workspaces/${workspaceId}/paye/${id}`)
}

export async function changePayePeriod(
  workspaceId: string, periodId: string, operation: Operation, requirementCode: string | null,
  _previous: string, form: FormData,
) {
  if (!uuid.test(workspaceId) || !uuid.test(periodId)) return 'The PAYE period is unavailable.'

  const field = (name: string) => String(form.get(name) ?? '').trim()
  const input: Record<string, string> = {}
  if (operation === 'link') {
    const versionId = field('version_id')
    if (!requirementCode || !uuid.test(versionId)) return 'Choose a document version.'
    input.requirement_code = requirementCode
    input.version_id = versionId
  }
  if (operation === 'reconcile') {
    input.payroll_total = field('payroll_total')
    input.return_total = field('return_total')
    if (!amount.test(input.payroll_total) || !amount.test(input.return_total)) return 'Enter both totals with up to two decimal places.'
  }
  if (operation === 'reconcile' || operation === 'return') {
    input.note = field('note')
    if (!input.note || input.note.length > 2000) return 'Enter a note of up to 2,000 characters.'
  }
  if (operation === 'file') {
    input.reference = field('reference')
    input.filed_on = field('filed_on')
    if (!input.reference || input.reference.length > 255 || !date.test(input.filed_on)) return 'Enter the filing reference and date.'
  }

  const response = await fetchWorkspaceApi(`/${workspaceId}/paye/${periodId}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ operation, input }),
  })
  if (response?.status === 403 || response?.status === 404) return 'You do not have access to take this action.'
  if (response?.status === 409) return conflict[operation]
  if (response?.status === 400) return 'Check the values and try again.'
  if (!response?.ok) return 'The change could not be saved. Try again.'
  revalidatePath(`/workspaces/${workspaceId}/paye`)
  revalidatePath(`/workspaces/${workspaceId}/paye/${periodId}`)
  revalidatePath(`/workspaces/${workspaceId}/work`)
  return saved[operation] ?? ''
}
