'use server'

import { revalidatePath } from 'next/cache'
import { fetchLedgerlyApi } from '@/lib/workspace-session'

export async function importPayePilot() {
  const response = await fetchLedgerlyApi('/obligations/paye-pilot/import', { method: 'POST' })
  if (response?.status === 403) return 'Import requires a Platform Super Admin session.'
  if (response?.status === 409) return 'The PAYE pilot identifier is already in use.'
  if (!response?.ok) return 'The PAYE draft could not be imported. Try again.'
  revalidatePath('/workspaces/obligations')
  return 'The PAYE pilot draft is available for review.'
}

export async function changeRule(
  versionId: string, updatedAt: string, mode: 'draft' | 'return' | 'publish', _message: string, form: FormData,
) {
  if (!/^[\da-f]{8}(-[\da-f]{4}){3}-[\da-f]{12}$/i.test(versionId) || !Number.isFinite(Date.parse(updatedAt))) {
    return 'Reload the library and try again.'
  }

  const operation = mode === 'draft' ? form.get('operation') : mode
  let configuration
  if (mode === 'draft') {
    if (operation !== 'save' && operation !== 'submit') return 'Choose a draft action.'
    const ownerRole = String(form.get('owner_role') ?? '').trim()
    if (!ownerRole) return 'Enter the owner role.'
    try {
      const dueDateRule = JSON.parse(String(form.get('due_date_rule') ?? '{}'))
      const applicability = JSON.parse(String(form.get('applicability_rule') ?? '{}'))
      const trigger = JSON.parse(String(form.get('trigger_rule') ?? '{}'))
      const evidence = JSON.parse(String(form.get('evidence_requirements') ?? '[]'))
      const object = (value: unknown) => typeof value === 'object' && value !== null && !Array.isArray(value)
      if (![dueDateRule, applicability, trigger].every(object) || !Array.isArray(evidence)) {
        return 'Use JSON objects for rules and a JSON array for evidence.'
      }
      configuration = {
        owner_role: ownerRole, effective_from: form.get('effective_from'), risk: form.get('risk'),
        due_date_rule: dueDateRule, applicability_rule: applicability, trigger_rule: trigger, evidence_requirements: evidence,
      }
    } catch {
      return 'Check the JSON syntax in the rule and evidence fields.'
    }
  }

  const reviewNote = mode === 'return' ? String(form.get('review_note') ?? '').trim() : null
  if (mode === 'return' && !reviewNote) return 'Enter why you are returning the draft.'
  const response = await fetchLedgerlyApi(`/obligations/versions/${versionId}/change`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ expected_updated_at: updatedAt, operation, configuration, review_note: reviewNote }),
  })
  if (response?.status === 403) return 'Your account cannot take this action on the rule.'
  if (response?.status === 404 || response?.status === 409) return 'The rule changed. Reload the library and try again.'
  if (response?.status === 400) return 'Check the effective date, risk, rule configuration, and unique evidence codes.'
  if (!response?.ok) return 'The rule could not be updated. Try again.'
  revalidatePath('/workspaces/obligations')
  return operation === 'save' ? 'Draft saved.' : ''
}
