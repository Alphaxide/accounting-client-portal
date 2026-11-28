'use server'

import { revalidatePath } from 'next/cache'
import { fetchWorkspaceApi, requireConnectedMode } from '@/lib/workspace-session'

const uuid = /^[\da-f]{8}(-[\da-f]{4}){3}-[\da-f]{12}$/i

type UploadFile = {
  request_id: string
  filename: string
  mime_type: string
  file_size: number
}

type UploadTarget =
  | { entity_id: string; reporting_start: string; reporting_end: string }
  | { previous_version_id: string }

type UploadGrant = { document_id: string; version_id: string; upload_url: string | null }

function uploadError(response: Response | null, replacement: boolean) {
  switch (response?.status) {
    case 400:
    case 422:
      return 'Check the file type, size, and reporting dates.'
    case 403:
    case 404:
      return 'You don’t have upload access for this entity.'
    case 409:
      if (replacement) return 'The replacement could not be confirmed. Reload to check the latest version, then retry if needed.'
      return 'The stored file could not be confirmed. Retry the upload or select the file again.'
    default:
      return 'Document uploads are temporarily unavailable. Try again.'
  }
}

export async function prepareDocumentUpload(workspaceId: string, target: UploadTarget, file: UploadFile) {
  if (!uuid.test(workspaceId)) return { error: 'Choose a workspace before uploading.' }
  const replacement = 'previous_version_id' in target
  if (replacement && !uuid.test(target.previous_version_id)) return { error: 'Choose a document version to replace.' }
  const path = replacement ? `${target.previous_version_id}/replacements` : 'uploads'
  const response = await fetchWorkspaceApi(`/${workspaceId}/documents/${path}`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(replacement ? file : { ...target, ...file }),
  })
  if (!response?.ok) return { error: uploadError(response, replacement) }
  const grant: UploadGrant = await response.json()
  return { grant, publishableKey: requireConnectedMode().publishableKey }
}

export async function completeDocumentUpload(workspaceId: string, versionId: string, replacement: boolean) {
  if (!uuid.test(workspaceId) || !uuid.test(versionId)) return { error: 'The upload is unavailable.' }
  const response = await fetchWorkspaceApi(`/${workspaceId}/documents/uploads/${versionId}/complete`, { method: 'POST' })
  if (!response?.ok) return { error: uploadError(response, replacement) }
  revalidatePath(`/workspaces/${workspaceId}/documents`)
  return { complete: true }
}

export async function reviewDocument(
  workspaceId: string, versionId: string, engagementId: string | undefined, _previous: string, form: FormData,
) {
  if (!uuid.test(workspaceId) || !uuid.test(versionId) || (engagementId !== undefined && !uuid.test(engagementId))) {
    return 'The document is unavailable.'
  }
  const decision = form.get('decision')
  const reason = String(form.get('reason') ?? '').trim()
  if (decision !== 'approved' && decision !== 'rejected') return 'Choose a review decision.'
  if (decision === 'rejected' && !reason) return 'Enter a reason for rejection.'
  if (reason.length > 1000) return 'Keep the review note within 1,000 characters.'
  const scope = engagementId ? `/${workspaceId}/engagements/${engagementId}` : `/${workspaceId}`
  const path = `${scope}/documents`
  const response = await fetchWorkspaceApi(`${path}/${versionId}/review`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ decision, reason: reason || null }),
  })
  if (response?.status === 409) return 'This version is no longer available for review. Reload to see its current status.'
  if (response?.status === 403 || response?.status === 404) return 'You don’t have review access for this version.'
  if (!response?.ok) return 'The review could not be saved. Try again.'
  revalidatePath(`/workspaces${path}`)
  return ''
}
