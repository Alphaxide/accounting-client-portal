'use client'

import { useActionState } from 'react'
import { reviewDocument } from './actions'

export function ReviewForm({ workspaceId, versionId, engagementId }: {
  workspaceId: string
  versionId: string
  engagementId?: string
}) {
  const [error, action, pending] = useActionState(reviewDocument.bind(null, workspaceId, versionId, engagementId), '')
  return (
    <form action={action} className="mt-3">
      <fieldset disabled={pending} className="space-y-2">
        <label className="block text-sm font-medium" htmlFor={`reason-${versionId}`}>
          Review note (required for rejection)
        </label>
        <textarea
          className="w-full rounded-lg border bg-background px-3 py-2 text-sm"
          id={`reason-${versionId}`}
          name="reason"
          rows={2}
          maxLength={1000}
        />
        <div className="flex gap-2">
          <button className="rounded-lg bg-primary px-3 py-2 text-sm text-primary-foreground" name="decision" value="approved">
            Approve
          </button>
          <button className="rounded-lg border px-3 py-2 text-sm" name="decision" value="rejected">
            Reject
          </button>
          {pending && <span role="status" className="self-center text-sm">Saving review…</span>}
        </div>
      </fieldset>
      {error && <p role="alert" className="mt-2 text-sm text-destructive">{error}</p>}
    </form>
  )
}
