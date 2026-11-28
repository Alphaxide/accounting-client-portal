import Link from 'next/link'
import { notFound } from 'next/navigation'
import { fetchWorkspaceApi, readWorkspace } from '@/lib/workspace-session'
import { DocumentRequestSection, type DocumentRequests } from './document-requests'
import { ReviewForm } from './review-form'
import { UploadForm, type UploadEntity } from './upload-form'

export type SearchParams = { [key: string]: string | string[] | undefined }
type ScanStatus = 'pending' | 'clean' | 'blocked' | 'failed' | 'unavailable'
type Version = {
  document_id: string
  version_id: string
  version_number: number
  is_current: boolean
  entity_name: string
  period_start: string
  period_end: string
  filename: string
  uploaded_at: string
  scan_status: ScanStatus
  decision: 'approved' | 'rejected' | null
  reason: string | null
  reviewed_at: string | null
  can_review: boolean
}
type DocumentPage = { items: Version[]; has_more: boolean }

const scanLabels: Record<ScanStatus, string> = {
  pending: 'Awaiting scan',
  clean: 'Ready for review',
  blocked: 'Blocked by scan',
  failed: 'Scan failed · retry scheduled',
  unavailable: 'File unavailable',
}
const fieldClass = 'rounded-lg border bg-background px-3 py-2 text-sm'
const pageSize = 30

function value(params: SearchParams, name: string) {
  const entry = params[name]
  return typeof entry === 'string' ? entry : ''
}

export async function WorkspaceDocuments({ id, engagementId, searchParams }: {
  id: string
  engagementId?: string
  searchParams: Promise<SearchParams>
}) {
  const workspace = await readWorkspace(id)
  if (!workspace) return <p role="alert">The workspace is temporarily unavailable. Reload to try again.</p>
  const engagement = workspace.engagements.find((item) => item.id === engagementId && item.can_review_documents)
  if (engagementId !== undefined ? workspace.kind !== 'firm' || !engagement : workspace.kind !== 'client') notFound()

  const filters = await searchParams
  const search = value(filters, 'search').trim().slice(0, 255)
  const start = value(filters, 'period_start')
  const end = value(filters, 'period_end')
  const requestedOffset = Number(value(filters, 'page_offset'))
  const offset = Number.isInteger(requestedOffset) && requestedOffset >= 0 && requestedOffset <= 2147483617
    ? requestedOffset : 0
  const query = new URLSearchParams()
  if (search) query.set('search', search)
  if (start) query.set('period_start', start)
  if (end) query.set('period_end', end)
  query.set('page_offset', String(offset))
  const scope = engagement ? `/${workspace.id}/engagements/${engagement.id}` : `/${workspace.id}`
  const documentPath = `${scope}/documents`
  const path = `/workspaces${documentPath}`
  const pageHref = (nextOffset: number) => {
    const params = new URLSearchParams(query)
    params.set('page_offset', String(nextOffset))
    return `${path}?${params}`
  }

  const [uploadResponse, listResponse, requestResponse] = await Promise.all([
    engagement ? null : fetchWorkspaceApi(`${documentPath}/upload-entities`),
    fetchWorkspaceApi(`${documentPath}?${query}`),
    fetchWorkspaceApi(`${documentPath}/requests`),
  ])
  const entities: UploadEntity[] | null = uploadResponse?.ok ? await uploadResponse.json() : null
  if (engagement && listResponse?.status === 404) notFound()
  const documents: DocumentPage | null = listResponse?.ok ? await listResponse.json() : null
  const requests: DocumentRequests | null = requestResponse?.ok ? await requestResponse.json() : null

  return (
    <div className="space-y-5">
      <section className="rounded-xl border bg-card p-6">
        <Link href={`/workspaces/${workspace.id}`} className="text-sm underline">{workspace.name}</Link>
        <h1 className="my-4 text-2xl font-semibold">{engagement ? `${engagement.client_name} documents` : 'Documents'}</h1>
        {engagement ? (
          <p className="text-sm text-muted-foreground">Firm review · {engagement.service_scope}</p>
        ) : !entities ? (
          <p role="alert">Upload access is temporarily unavailable. Reload to try again.</p>
        ) : entities.length === 0 ? (
          <p>You don’t have upload access for any legal entities in this workspace.</p>
        ) : (
          <UploadForm workspaceId={workspace.id} entities={entities} />
        )}
      </section>

      <DocumentRequestSection data={requests} workspaceId={workspace.id} engagementId={engagement?.id} />

      <section className="space-y-4 rounded-xl border bg-card p-6">
        <h2 className="text-lg font-semibold">Uploaded files</h2>
        <form action={path} className="flex flex-wrap items-end gap-3">
          <label className="grid flex-1 gap-1 text-sm">
            Filename or document ID
            <input className={fieldClass} type="search" name="search" defaultValue={search} maxLength={255} />
          </label>
          <label className="grid gap-1 text-sm">
            Reporting period from
            <input className={fieldClass} type="date" name="period_start" defaultValue={start} />
          </label>
          <label className="grid gap-1 text-sm">
            Reporting period to
            <input className={fieldClass} type="date" name="period_end" defaultValue={end} />
          </label>
          <button className="rounded-lg border px-3 py-2 text-sm">Filter</button>
          <Link href={path} className="px-1 py-2 text-sm underline">Clear filters</Link>
        </form>
        {!documents ? (
          <p role="alert">
            {listResponse?.status === 400 ? 'Check your reporting period filters.' : 'Uploaded files are temporarily unavailable.'}
          </p>
        ) : documents.items.length === 0 ? (
          <p className="text-sm text-muted-foreground">No uploaded files match this view.</p>
        ) : (
          <ul className="divide-y rounded-lg border">
            {documents.items.map((version) => (
              <li className="space-y-2 p-4" key={version.version_id}>
                <div className="flex flex-wrap items-start justify-between gap-2">
                  <h3 className="min-w-0 break-words font-semibold">{version.filename}</h3>
                  <span className="rounded-full border px-2 py-1 text-xs font-medium">
                    {version.scan_status === 'clean' && version.decision
                      ? (version.decision === 'approved' ? 'Approved' : 'Rejected')
                      : scanLabels[version.scan_status]}
                  </span>
                </div>
                <p className="text-sm text-muted-foreground">
                  {version.entity_name} · {version.period_start} to {version.period_end} · Version {version.version_number}
                </p>
                <p className="break-all text-xs text-muted-foreground">Document ID {version.document_id}</p>
                {version.reviewed_at && (
                  <p className="break-words text-sm">
                    Review recorded <time dateTime={version.reviewed_at}>{version.reviewed_at.slice(0, 10)}</time>
                    {version.reason && <> · {version.reason}</>}
                  </p>
                )}
                {version.scan_status === 'clean' && (
                  <a href={`${path}/${version.version_id}/download`} className="inline-block text-sm underline">Download</a>
                )}
                {version.can_review && <ReviewForm workspaceId={workspace.id} versionId={version.version_id} engagementId={engagement?.id} />}
                {!engagement && <UploadForm workspaceId={workspace.id} replacement={{ versionId: version.version_id, isCurrent: version.is_current }} />}
              </li>
            ))}
          </ul>
        )}
        {documents && (offset > 0 || documents.has_more) && (
          <nav aria-label="Document pages" className="flex gap-4 text-sm">
            {offset > 0 && <Link className="underline" href={pageHref(Math.max(0, offset - pageSize))}>Previous</Link>}
            {documents.has_more && <Link className="underline" href={pageHref(offset + pageSize)}>Next</Link>}
          </nav>
        )}
      </section>
    </div>
  )
}
