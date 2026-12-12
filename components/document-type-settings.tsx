'use client'

import { useEffect, useRef, useState } from 'react'
import { portal, type DocumentType } from '@/lib/portal'
import { Empty, Feedback, Field, Panel, Status, secondary } from './portal-ui'

type TypeSettings = DocumentType & { reference_section: string | null; is_active: boolean }

export function DocumentTypeSettings({ workspace, revision = 0, onChanged }: {
  workspace?: string; revision?: number; onChanged?: () => void
}) {
  const path = 'document-type-settings' + (workspace ? '?' + new URLSearchParams({ workspace_id: workspace }) : '')
  const [types, setTypes] = useState<TypeSettings[] | null>(null)
  const [query, setQuery] = useState('')
  const [error, setError] = useState('')
  const [busy, setBusy] = useState<string>()
  const [retry, setRetry] = useState(0)
  const writing = useRef(false)
  const term = query.trim().toLowerCase()
  const filtered = types?.filter((type) => [type.name, type.reference_section].some((value) => value?.toLowerCase().includes(term)))

  useEffect(() => {
    const controller = new AbortController()
    setError('')
    void portal<TypeSettings[]>(path, { signal: controller.signal }).then((value) => {
      if (!controller.signal.aborted) setTypes(value)
    }).catch((problem: Error) => {
      if (!controller.signal.aborted) setError(problem.message)
    })
    return () => controller.abort()
  }, [path, revision, retry])

  async function toggle(type: TypeSettings) {
    if (writing.current) return
    writing.current = true
    setBusy(type.id)
    setError('')
    try {
      const result = await portal<Pick<TypeSettings, 'id' | 'is_active'>>(path, {
        data: { type_id: type.id, enabled: !type.is_active },
      })
      setTypes((current) => current?.map((item) => item.id === result.id ? { ...item, ...result } : item) ?? null)
      onChanged?.()
    } catch (problem) {
      setError((problem as Error).message)
    } finally {
      writing.current = false
      setBusy(undefined)
    }
  }

  return <Panel title={workspace ? 'Firm document types' : 'Shared document types'}
    detail="Active types are available for new requests and uploads.">
    <div className="space-y-3 p-5">
      <Feedback>{error}</Feedback>
      {!types && error && <button type="button" className={secondary} onClick={() => setRetry((value) => value + 1)}>Retry</button>}
      {!types && !error && <p role="status" className="text-xs text-[#777770]">Loading document types…</p>}
      {!!types?.length && <Field label="Find a document type" type="search" value={query} onChange={(event) => setQuery(event.target.value)} />}
      {filtered?.length === 0 && <Empty>{term ? 'No document types match this search.' : 'No document types are configured here.'}</Empty>}
      {!!filtered?.length && <ul className="max-h-96 divide-y divide-[#eeeeea] overflow-y-auto">
        {filtered.map((type) => <li key={type.id} className="flex flex-wrap items-center gap-2 py-3 text-xs">
          <div className="min-w-36 flex-1">
            <p className="font-semibold">{type.name}</p>
            {type.reference_section && <p className="mt-1 text-[#777770]">{type.reference_section}</p>}
          </div>
          <Status label={type.is_active ? 'Active' : 'Inactive'} />
          <button type="button" className={secondary} disabled={!!busy} onClick={() => void toggle(type)}
            aria-label={(type.is_active ? 'Deactivate ' : 'Activate ') + type.name}>
            {busy === type.id ? 'Saving…' : type.is_active ? 'Deactivate' : 'Activate'}
          </button>
        </li>)}
      </ul>}
    </div>
  </Panel>
}
