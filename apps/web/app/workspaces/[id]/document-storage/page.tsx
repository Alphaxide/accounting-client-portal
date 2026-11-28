import Link from 'next/link'
import { notFound } from 'next/navigation'
import { fetchWorkspaceApi } from '@/lib/workspace-session'
import { StorageForm, type StorageConnection } from './storage-form'

type StorageSettings = {
  selected: string | null
  connections: StorageConnection[]
  transfers: { pending: number; failed: number; blocked: number; copied: number }
}

export default async function DocumentStoragePage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params
  if (!/^[\da-f]{8}(-[\da-f]{4}){3}-[\da-f]{12}$/i.test(id)) notFound()
  const response = await fetchWorkspaceApi(`/${id}/document-storage`)
  if (response?.status === 404) notFound()
  if (!response?.ok) return <p role="alert">Document storage settings are temporarily unavailable.</p>

  const settings: StorageSettings = await response.json()
  return (
    <section className="rounded-xl border bg-card p-6">
      <Link href={`/workspaces/${id}`} className="text-sm underline">Back to workspace</Link>
      <h1 className="mt-4 text-2xl font-semibold">Document storage</h1>
      <p className="mt-2 text-sm text-muted-foreground">
        Files are scanned before a copy is sent to the selected destination. Changes apply to future uploads.
      </p>
      <StorageForm id={id} selected={settings.selected} connections={settings.connections} />
      <dl className="mt-6 grid max-w-lg grid-cols-2 gap-3 text-sm sm:grid-cols-4">
        <div><dt>Pending transfers</dt><dd className="font-semibold">{settings.transfers.pending}</dd></div>
        <div><dt>Awaiting retry</dt><dd className="font-semibold">{settings.transfers.failed}</dd></div>
        <div><dt>Blocked by scan</dt><dd className="font-semibold">{settings.transfers.blocked}</dd></div>
        <div><dt>Verified copies</dt><dd className="font-semibold">{settings.transfers.copied}</dd></div>
      </dl>
    </section>
  )
}
