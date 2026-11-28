'use client'

import { useActionState, useState } from 'react'
import { saveDocumentStorage } from './actions'

const providerNames = {
  google_drive: 'Google Drive',
  google_cloud_storage: 'Google Cloud Storage',
  onedrive: 'OneDrive',
}

export type StorageConnection = {
  id: string
  name: string
  provider: keyof typeof providerNames
  enabled: boolean
}

export function StorageForm({ id, selected, connections }: {
  id: string
  selected: string | null
  connections: StorageConnection[]
}) {
  const [connection, setConnection] = useState(selected ?? '')
  const [message, save, pending] = useActionState(saveDocumentStorage.bind(null, id), '')

  return (
    <form action={save} className="mt-4 max-w-md space-y-3">
      <label className="grid gap-1 text-sm font-medium">
        Destination for new documents
        <select name="connection" value={connection} onChange={event => setConnection(event.target.value)}
          className="rounded-md border bg-background px-3 py-2" disabled={pending}>
          <option value="">Private Supabase Storage</option>
          {connections.map(item => (
            <option key={item.id} value={item.id} disabled={!item.enabled}>
              {providerNames[item.provider]} · {item.name}{item.enabled ? '' : ' (unavailable)'}
            </option>
          ))}
        </select>
      </label>
      <button type="submit" className="rounded-md border px-3 py-2 text-sm font-medium"
        disabled={pending || connection === (selected ?? '')}>
        {pending ? 'Saving…' : 'Save destination'}
      </button>
      {message && <p role="status" className="text-sm">{message}</p>}
    </form>
  )
}
