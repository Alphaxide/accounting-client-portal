'use server'

import { revalidatePath } from 'next/cache'
import { fetchLedgerlyApi } from '@/lib/workspace-session'

const inputs = {
  invite: ['email'],
  create_workspace: ['name', 'kind'],
  create_entity: ['organisation_id', 'name'],
  create_site: ['organisation_id', 'entity_id', 'name'],
  grant_membership: ['email', 'organisation_id', 'role'],
  revoke_membership: ['organisation_id', 'user_id', 'role'],
  assign_accountant: ['organisation_id', 'user_id', 'entity_id', 'site_id'],
  revoke_accountant: ['assignment_id'],
  create_engagement: ['client_id', 'firm_id', 'service_scope', 'starts_at', 'ends_at'],
  change_engagement: ['engagement_id', 'status'],
  save_engagement_scope: ['engagement_id', 'entity_id', 'site_id', 'allows_document_review'],
  assign_partner: ['scope_id', 'user_id'],
  revoke_partner: ['scope_id', 'user_id'],
} as const

export type AdminOperation = keyof typeof inputs

export async function changeAccess(
  operation: AdminOperation, fixed: Record<string, string>, form: FormData,
): Promise<{ ok: boolean; message: string }> {
  if (!Object.hasOwn(inputs, operation)) return { ok: false, message: 'Choose a valid access action.' }

  const input: Record<string, string | boolean> = {}
  for (const name of inputs[operation]) {
    const value = fixed[name] ?? form.get(name)
    if (name === 'allows_document_review') input[name] = value === 'on' || value === 'true'
    else if (typeof value === 'string') input[name] = value.trim()
  }
  if (operation === 'create_engagement') {
    for (const name of ['starts_at', 'ends_at']) {
      const date = input[name]
      if (!date) continue
      if (typeof date !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(date)) return { ok: false, message: 'Enter a valid date.' }
      input[name] = `${date}T00:00:00Z`
    }
  }
  const response = await fetchLedgerlyApi('/access-admin', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ operation, input }),
  })
  if (response?.status === 403) return { ok: false, message: 'Platform administration access is required.' }
  if (response?.status === 404) return { ok: false, message: operation === 'grant_membership'
    ? 'Invite this email address first, then grant its workspace role.' : 'This access record is unavailable.' }
  if (response?.status === 409) return { ok: false, message: operation === 'change_engagement'
    ? 'Check the current engagement status, dates, and scope before retrying.'
    : 'Check the account membership and scope before retrying.' }
  if (response?.status === 400) return { ok: false, message: 'Check the workspace, role, dates, and scope selections.' }
  if (!response?.ok) return { ok: false, message: operation === 'invite'
    ? 'The invitation could not be sent. Check the Auth email service and try again.'
    : 'The change could not be saved. Try again.' }

  revalidatePath('/workspaces/access-admin')
  revalidatePath('/workspaces')
  if (operation === 'invite') {
    const invited = await response.json()
    return { ok: true, message: invited.send_invite ? 'Invitation sent. You can now grant a workspace role.' : 'This email already has an Auth account.' }
  }
  return { ok: true, message: 'Access change saved.' }
}
