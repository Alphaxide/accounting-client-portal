import { randomUUID } from 'node:crypto'
import { saveDocumentRequest } from './request-actions'
import { RequestForm } from './request-form'

type DocumentRequest = {
  id: string
  entity_name: string
  firm_name: string
  instructions: string
  created_at: string
  due_on: string | null
  completed_at: string | null
  comments: { id: string; author_side: 'client' | 'firm'; message: string; created_at: string }[]
}

export type DocumentRequests = {
  entities: { id: string; name: string }[]
  requests: DocumentRequest[]
}

export function DocumentRequestSection({ data, workspaceId, engagementId }: {
  data: DocumentRequests | null
  workspaceId: string
  engagementId?: string
}) {
  return (
    <section className="space-y-4 rounded-xl border bg-card p-6">
      <h2 className="text-lg font-semibold">Document requests</h2>
      {!data && <p role="alert">Document requests are temporarily unavailable.</p>}
      {engagementId && data && data.entities.length > 0 && (
        <RequestForm action={saveDocumentRequest.bind(null, workspaceId, engagementId, 'create', randomUUID(), undefined)}
          button="Request documents" label="What documents do you need?" entities={data.entities} />
      )}
      {data && data.requests.length === 0 && <p className="text-sm text-muted-foreground">No document requests yet.</p>}
      {data && data.requests.length > 0 && (
        <ul className="divide-y rounded-lg border">
          {data.requests.map((request) => (
            <li key={request.id} id={`document-request-${request.id}`} className="scroll-mt-4 space-y-3 p-4">
              <div className="flex flex-wrap items-baseline justify-between gap-2">
                <h3 className="break-words font-semibold">{request.entity_name}</h3>
                <span className="text-sm font-medium">{request.completed_at ? 'Complete' : 'Open'}</span>
              </div>
              <p className="text-sm text-muted-foreground">
                {engagementId ? '' : `${request.firm_name} · `}
                <time dateTime={request.created_at}>{request.created_at.slice(0, 10)}</time>
                {request.due_on && <> · Due <time dateTime={request.due_on}>{request.due_on}</time></>}
              </p>
              <p className="whitespace-pre-wrap break-words text-sm">{request.instructions}</p>
              {request.comments.length > 0 && (
                <ul aria-label="Comments" className="space-y-2 border-l pl-4">
                  {request.comments.map((comment) => (
                    <li key={comment.id}>
                      <p className="text-xs text-muted-foreground">
                        {comment.author_side === 'firm' ? 'Accounting firm' : 'Client'} ·{' '}
                        <time dateTime={comment.created_at}>{comment.created_at.slice(0, 10)}</time>
                      </p>
                      <p className="whitespace-pre-wrap break-words text-sm">{comment.message}</p>
                    </li>
                  ))}
                </ul>
              )}
              {!request.completed_at && (
                <>
                  <RequestForm action={saveDocumentRequest.bind(null, workspaceId, engagementId, 'comment', randomUUID(), request.id)}
                    button="Post comment" label="Comment" />
                  {engagementId && (
                    <RequestForm action={saveDocumentRequest.bind(null, workspaceId, engagementId, 'complete', request.id, request.id)}
                      button="Mark complete" />
                  )}
                </>
              )}
            </li>
          ))}
        </ul>
      )}
    </section>
  )
}
