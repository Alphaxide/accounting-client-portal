'use client'

import { useActionState } from 'react'
import { importPayePilot } from './actions'

export function ImportPayePilotForm() {
  const [message, importDraft, pending] = useActionState(importPayePilot, '')

  return (
    <form action={importDraft} className="space-y-2">
      <button type="submit" disabled={pending} className="rounded-lg border bg-card px-3 py-2 text-sm">
        {pending ? 'Importing…' : 'Import PAYE pilot draft'}
      </button>
      {message && <p role="status" className="text-sm">{message}</p>}
    </form>
  )
}
