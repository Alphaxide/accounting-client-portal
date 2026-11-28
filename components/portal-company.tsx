'use client'

import { useEffect, useState, type FormEvent } from 'react'
import { portal } from '@/lib/portal'
import { Empty, Feedback, Field, Surface, primary, secondary } from './portal-ui'

type Profile = {
  workspace_name: string; can_edit: boolean; legal_name: string | null; industry: string | null
  tax_obligations: string | null; accounting_package: string | null
}

const fields = [
  ['legal_name', 'Legal name', 160], ['industry', 'Industry', 120],
  ['tax_obligations', 'Tax obligations', 500], ['accounting_package', 'Accounting package', 160],
] as const

export function CompanyDrawer({ workspace, engagement, onClose }: { workspace: string; engagement?: string; onClose: () => void }) {
  const [profile, setProfile] = useState<Profile | null>(null)
  const [editing, setEditing] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const path = 'workspaces/' + workspace + (engagement ? '/engagements/' + engagement : '') + '/company-profile'

  useEffect(() => {
    const controller = new AbortController()
    portal<Profile>(path, { signal: controller.signal }).then(setProfile)
      .catch((error: Error) => { if (!controller.signal.aborted) setError(error.message) })
    return () => controller.abort()
  }, [path])

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const data = Object.fromEntries(new FormData(event.currentTarget))
    setBusy(true); setError('')
    try {
      setProfile(await portal<Profile>(path, { data }))
      setEditing(false)
    } catch (error) {
      setError((error as Error).message)
    } finally {
      setBusy(false)
    }
  }

  return <Surface title={profile?.workspace_name ?? 'Company profile'} eyebrow="Business profile workspace" onClose={onClose} drawer>
    <Feedback>{error}</Feedback>
    {!profile && !error && <Empty>Loading company profile…</Empty>}
    {profile && (editing ? <form onSubmit={save} className="space-y-3">
      {fields.map(([key, label, maxLength]) => <Field key={key} name={key} label={label} maxLength={maxLength} defaultValue={profile[key] ?? ''} />)}
      <div className="flex gap-2"><button type="button" className={secondary} onClick={() => setEditing(false)} disabled={busy}>Cancel</button>
        <button className={primary} disabled={busy}>Save details</button></div>
    </form> : <>
      <dl className="grid grid-cols-2 gap-4 rounded-lg border border-[#eeeeea] p-4">
        {fields.map(([key, label]) => <div key={key}><dt className="text-[10px] uppercase tracking-wider text-[#777770]">{label}</dt>
          <dd className="mt-1 break-words text-xs">{profile[key] || '—'}</dd></div>)}
      </dl>
      {profile.can_edit && <button className={secondary} onClick={() => setEditing(true)}>Edit details</button>}
    </>)}
  </Surface>
}
