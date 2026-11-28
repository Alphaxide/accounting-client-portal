'use server'

import { revalidatePath } from 'next/cache'
import { fetchWorkspaceApi } from '@/lib/workspace-session'

const uuid = /^[\da-f]{8}(-[\da-f]{4}){3}-[\da-f]{12}$/i

export async function saveDocumentStorage(id: string, _message: string, form: FormData) {
  const connection = form.get('connection')
  if (!uuid.test(id) || typeof connection !== 'string' || (connection !== '' && !uuid.test(connection))) {
    return 'Choose a storage destination.'
  }

  const response = await fetchWorkspaceApi(`/${id}/document-storage`, {
    method: 'PUT',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ selected_connection: connection || null }),
  })
  if (response?.status === 404) return 'This storage destination or workspace is unavailable.'
  if (!response?.ok) return 'The storage setting could not be saved. Try again.'

  revalidatePath(`/workspaces/${id}/document-storage`)
  return 'Storage destination saved.'
}
