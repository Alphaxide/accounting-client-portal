'use server'

import { revalidatePath } from 'next/cache'
import { fetchWorkspaceApi } from '@/lib/workspace-session'

const uuid = /^[\da-f]{8}(-[\da-f]{4}){3}-[\da-f]{12}$/i

export async function saveDocumentRequest(
  workspaceId: string,
  engagementId: string | undefined,
  operation: 'create' | 'comment' | 'complete',
  id: string,
  requestId: string | undefined,
  form: FormData,
) {
  if (!uuid.test(workspaceId) || !uuid.test(id)
    || (engagementId !== undefined && !uuid.test(engagementId))
    || (operation !== 'comment' && !engagementId)
    || (operation !== 'create' && (!requestId || !uuid.test(requestId)))) {
    return 'This document request is unavailable.'
  }

  const scope = engagementId ? `/${workspaceId}/engagements/${engagementId}` : `/${workspaceId}`
  const documentPath = `${scope}/documents`
  const requestsPath = `${documentPath}/requests`
  const text = String(form.get('text') ?? '').trim()
  if (operation !== 'complete' && (text.length === 0 || text.length > 2000)) {
    return 'Enter between 1 and 2,000 characters.'
  }

  const entityId = String(form.get('entity_id') ?? '')
  if (operation === 'create' && !uuid.test(entityId)) return 'Choose a legal entity.'
  const dueOn = String(form.get('due_on') ?? '')
  if (operation === 'create' && dueOn && !/^\d{4}-\d{2}-\d{2}$/.test(dueOn)) {
    return 'Choose a valid due date.'
  }

  const path = operation === 'create' ? requestsPath
    : `${requestsPath}/${requestId}/${operation === 'comment' ? 'comments' : 'complete'}`
  const body = operation === 'create' ? { entity_id: entityId, request_id: id, instructions: text, deadline: dueOn || null }
    : operation === 'comment' ? { comment_id: id, message: text } : undefined

  const response = await fetchWorkspaceApi(path, {
    method: 'POST',
    ...(body ? { headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) } : {}),
  })

  if (response?.status === 403 || response?.status === 404) return 'You don’t have access to this document request.'
  if (response?.status === 409) return 'The request may have changed. Reload the page and try again.'
  if (response?.status === 400 && operation === 'create') return 'Check the entity, instructions and due date.'
  if (!response?.ok) return 'The change could not be saved. Try again.'
  revalidatePath(`/workspaces${documentPath}`)
  revalidatePath(`/workspaces/${workspaceId}/work`)
  return ''
}
