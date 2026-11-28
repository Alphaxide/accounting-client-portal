'use client'

import { useId, useRef, useState, type FormEvent } from 'react'
import { completeDocumentUpload, prepareDocumentUpload } from './actions'

export type UploadEntity = { id: string; name: string }

const contentTypes: Record<string, string> = {
  pdf: 'application/pdf',
  doc: 'application/msword',
  docx: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  xls: 'application/vnd.ms-excel',
  xlsx: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  csv: 'text/csv',
  jpg: 'image/jpeg',
  jpeg: 'image/jpeg',
  png: 'image/png',
}
const maxFileBytes = 50 * 1024 * 1024
const fieldClass = 'w-full rounded-lg border bg-background px-3 py-2'

type UploadFormProps = { workspaceId: string } & (
  | { entities: UploadEntity[] }
  | { replacement: { versionId: string; isCurrent: boolean } }
)

export function UploadForm(props: UploadFormProps) {
  const { workspaceId } = props
  const replacement = 'replacement' in props ? props.replacement : null
  const fieldId = useId()
  const requestId = useRef<string | null>(null)
  const [pending, setPending] = useState(false)
  const [error, setError] = useState('')
  const [receipt, setReceipt] = useState<{ filename: string; documentId: string }>()

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (pending) return
    const form = event.currentTarget
    const data = new FormData(form)
    const file = data.get('file')
    const reportingStart = String(data.get('reporting_start') || '')
    const reportingEnd = String(data.get('reporting_end') || '')
    const mimeType = file instanceof File && file.name.includes('.')
      ? contentTypes[file.name.split('.').pop()!.toLowerCase()]
      : undefined

    setError('')
    setReceipt(undefined)
    if (!(file instanceof File) || !mimeType || file.size < 1 || file.size > maxFileBytes) {
      setError('Choose a supported document or image up to 50 MB.')
      return
    }
    if (!replacement && (!reportingStart || !reportingEnd || reportingEnd < reportingStart)) {
      setError('The reporting end date must be on or after the start date.')
      return
    }

    requestId.current ??= crypto.randomUUID()
    setPending(true)
    try {
      const target = replacement ? { previous_version_id: replacement.versionId } : {
        entity_id: String(data.get('entity_id')),
        reporting_start: reportingStart,
        reporting_end: reportingEnd,
      }
      const result = await prepareDocumentUpload(workspaceId, target, {
        request_id: requestId.current,
        filename: file.name,
        mime_type: mimeType,
        file_size: file.size,
      })
      if (result.error) {
        setError(result.error)
        return
      }
      if (!result.grant) throw new Error('Upload grant was unavailable')

      if (result.grant.upload_url) {
        const transfer = await fetch(result.grant.upload_url, {
          method: 'PUT',
          headers: { apikey: result.publishableKey, 'Content-Type': mimeType },
          body: file,
          redirect: 'error',
        })
        if (!transfer.ok) {
          setError('The upload could not be confirmed. Retry with the same file.')
          return
        }
      }

      const confirmation = await completeDocumentUpload(workspaceId, result.grant.version_id, !!replacement)
      if (confirmation.error) {
        setError(confirmation.error)
        return
      }
      setReceipt({ filename: file.name, documentId: result.grant.document_id })
      requestId.current = null
      form.reset()
    } catch {
      setError('The upload could not be confirmed. Retry with the same file.')
    } finally {
      setPending(false)
    }
  }

  const status = receipt && (
    <p role="status" className="break-words text-sm">
      {receipt.filename} was saved to private storage and queued for scanning. Document ID <strong>{receipt.documentId}</strong>
    </p>
  )
  if (replacement && !replacement.isCurrent && !pending) return status

  const form = (
    <form onSubmit={submit} onChange={() => { requestId.current = null }} className="space-y-4">
      <fieldset disabled={pending} className="space-y-4">
        {'entities' in props && (
          <>
            <div className="space-y-1">
              <label htmlFor={`${fieldId}-entity`} className="text-sm font-medium">Legal entity</label>
              <select className={fieldClass} name="entity_id" id={`${fieldId}-entity`} required>
                {props.entities.map((entity) => <option key={entity.id} value={entity.id}>{entity.name}</option>)}
              </select>
            </div>
            <div className="grid gap-4 sm:grid-cols-2">
              <div className="space-y-1">
                <label htmlFor={`${fieldId}-start`} className="text-sm font-medium">Reporting period start</label>
                <input className={fieldClass} name="reporting_start" id={`${fieldId}-start`} type="date" required />
              </div>
              <div className="space-y-1">
                <label htmlFor={`${fieldId}-end`} className="text-sm font-medium">Reporting period end</label>
                <input className={fieldClass} name="reporting_end" id={`${fieldId}-end`} type="date" required />
              </div>
            </div>
          </>
        )}
        <div className="space-y-1">
          <label htmlFor={`${fieldId}-file`} className="text-sm font-medium">{replacement ? 'Replacement file' : 'File'}</label>
          <input
            className={fieldClass}
            id={`${fieldId}-file`}
            name="file"
            type="file"
            accept=".pdf,.doc,.docx,.xls,.xlsx,.csv,.jpg,.jpeg,.png"
            aria-describedby={`${fieldId}-file-types`}
            required
          />
          <p className="text-sm text-muted-foreground" id={`${fieldId}-file-types`}>PDF, Word, Excel, CSV, JPG or PNG. Up to 50 MB.</p>
        </div>
        <button type="submit" className="rounded-lg bg-primary px-4 py-2 text-sm font-medium text-primary-foreground disabled:opacity-60">
          {pending ? 'Uploading…' : replacement ? 'Upload replacement' : 'Upload document'}
        </button>
      </fieldset>
      {error && <p role="alert" className="text-sm text-destructive">{error}</p>}
      {status}
    </form>
  )
  if (!replacement) return form
  return (
    <details className="rounded-lg border p-3">
      <summary className="cursor-pointer text-sm font-medium">Replace file</summary>
      <div className="mt-3">{form}</div>
    </details>
  )
}
