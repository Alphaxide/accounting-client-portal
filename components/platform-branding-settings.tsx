'use client'

import { useEffect, useRef, useState, type FormEvent } from 'react'
import { useRouter } from 'next/navigation'
import { brandLogoMaxBytes, brandLogoTypes, type PlatformBranding } from '@/lib/platform-branding'
import { PortalError, portal } from '@/lib/portal'
import { BrandIdentity } from './platform-branding'
import { Feedback, Field, Panel, primary, secondary } from './portal-ui'

async function readLogo(file: File) {
  const data = await new Promise<string>((resolve, reject) => {
    const reader = new FileReader()
    reader.onload = () => resolve(String(reader.result))
    reader.onerror = () => reject(new Error('The logo could not be read. Choose the file again.'))
    reader.readAsDataURL(file)
  })
  const image = new Image()
  image.src = data
  try {
    await image.decode()
  } catch {
    throw new Error('The logo could not be opened. Choose another image.')
  }
  return data
}

export function PlatformBrandingSettings() {
  const router = useRouter()
  const fileInput = useRef<HTMLInputElement>(null)
  const [draft, setDraft] = useState<PlatformBranding | null>(null)
  const [file, setFile] = useState<File | null>(null)
  const [preview, setPreview] = useState<string>()
  const [loadCount, setLoadCount] = useState(0)
  const [busy, setBusy] = useState(false)
  const [conflict, setConflict] = useState(false)
  const [error, setError] = useState('')
  const [notice, setNotice] = useState('')

  useEffect(() => {
    const controller = new AbortController()
    void portal<PlatformBranding>('platform-branding', { signal: controller.signal }).then((branding) => {
      if (!controller.signal.aborted) setDraft(branding)
    }).catch((problem: Error) => {
      if (!controller.signal.aborted) setError(problem.message)
    })
    return () => controller.abort()
  }, [loadCount])

  useEffect(() => {
    if (!file) {
      setPreview(undefined)
      return
    }
    const url = URL.createObjectURL(file)
    setPreview(url)
    return () => URL.revokeObjectURL(url)
  }, [file])

  function clearFile() {
    setFile(null)
    if (fileInput.current) fileInput.current.value = ''
  }

  function reload() {
    clearFile()
    setDraft(null)
    setError('')
    setNotice('')
    setConflict(false)
    setLoadCount((value) => value + 1)
  }

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!draft || busy || conflict) return
    setBusy(true)
    setError('')
    setNotice('')
    try {
      const logo = file ? await readLogo(file) : draft.logo
      const saved = await portal<PlatformBranding>('platform-branding', { method: 'PUT', data: { ...draft, logo } })
      setDraft(saved)
      clearFile()
      setNotice('Platform branding saved.')
      router.refresh()
    } catch (problem) {
      setError((problem as Error).message)
      setConflict(problem instanceof PortalError && problem.status === 409)
    } finally {
      setBusy(false)
    }
  }

  return <Panel title="Platform branding" detail="Update the name, logo, and public support details for the sign-in screens and portal.">
    <div className="space-y-4 p-5">
      <Feedback>{error}</Feedback>
      {notice && <p role="status" className="text-xs text-[#168708]">{notice}</p>}
      {!draft && !error && <p role="status" className="text-xs text-[#777770]">Loading platform branding…</p>}
      {((!draft && error) || conflict) && <button type="button" className={secondary} onClick={reload}>Reload saved branding</button>}
      {draft && <form onSubmit={save} className="space-y-4">
        <fieldset disabled={busy || conflict} className="grid gap-5 sm:grid-cols-2">
          <div className="space-y-3">
            <Field label="Platform name" autoComplete="off" required maxLength={80} value={draft.name}
              onChange={(event) => { setDraft({ ...draft, name: event.target.value }); setNotice('') }} />
            <Field label="Support email" type="email" maxLength={254} value={draft.support_email ?? ''}
              onChange={(event) => { setDraft({ ...draft, support_email: event.target.value }); setNotice('') }} />
            <Field label="Support phone" type="tel" maxLength={40} value={draft.support_phone ?? ''}
              onChange={(event) => { setDraft({ ...draft, support_phone: event.target.value }); setNotice('') }} />
          </div>
          <div className="min-w-0 space-y-3">
            <div className="rounded-lg border border-[#e5e5df] bg-[#f7f7f5] p-3">
              <p className="mb-2 text-xs font-medium">Brand preview</p>
              <BrandIdentity name={draft.name.trim() || 'Platform name'} logo={file ? preview ?? null : draft.logo}
                className="max-w-full" />
            </div>
            <Field ref={fileInput} label="Platform logo" type="file" accept={brandLogoTypes.join(',')}
              aria-describedby="brand-logo-hint" onChange={(event) => {
                const next = event.target.files?.[0]
                setNotice('')
                setError('')
                if (next && (!brandLogoTypes.includes(next.type) || next.size > brandLogoMaxBytes || next.size === 0)) {
                  clearFile()
                  setError('Choose a PNG, JPEG, or WebP image up to 128 KB.')
                  return
                }
                setFile(next ?? null)
              }} />
            <p id="brand-logo-hint" className="text-xs text-[#777770]">PNG, JPEG, or WebP up to 128 KB.</p>
            {(file || draft.logo) && <button type="button" className={secondary} onClick={() => {
              clearFile()
              setDraft({ ...draft, logo: null })
              setNotice('')
              setError('')
            }}>Remove logo</button>}
          </div>
        </fieldset>
        <button type="submit" className={primary} disabled={busy || conflict}>{busy ? 'Saving…' : 'Save branding'}</button>
      </form>}
    </div>
  </Panel>
}
