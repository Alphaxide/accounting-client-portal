'use client'

import { useEffect, useState } from 'react'
import Link from 'next/link'
import { useRouter } from 'next/navigation'
import { AdminView } from '@/components/portal-admin'
import { DocumentTypeCatalog } from '@/components/objective-workspaces'
import { Empty, Feedback, field, secondary } from '@/components/portal-ui'
import { PortalError, portal, readIdentity, type Identity } from '@/lib/portal'

export default function AdminPage() {
  const router = useRouter()
  const [identity, setIdentity] = useState<Identity>()
  const [firmId, setFirmId] = useState('')
  const [error, setError] = useState('')
  const firms = identity?.workspaces.filter((workspace) => workspace.kind === 'firm' && workspace.roles.includes('firm_admin_it')) ?? []
  const firm = firms.find((workspace) => workspace.id === firmId) ?? firms[0]

  useEffect(() => {
    const controller = new AbortController()
    readIdentity(controller.signal).then(setIdentity).catch((problem: Error) => {
      if (controller.signal.aborted) return
      if (problem instanceof PortalError && problem.status === 401) router.replace('/admin/sign-in')
      else setError(problem.message)
    })
    return () => controller.abort()
  }, [router])

  async function signOut() {
    try {
      await portal('sign-out', { data: {} })
    } finally {
      router.replace('/admin/sign-in')
    }
  }

  return <main className="min-h-screen bg-[#f7f7f5] text-[#202124]">
    <header className="border-b border-[#e8e8e3] bg-white">
      <div className="mx-auto flex max-w-6xl flex-wrap items-center gap-3 px-5 py-4">
        <h1 className="mr-auto text-xl font-semibold">Ledgerly administration</h1>
        <Link href={'/?' + new URLSearchParams({ view: 'workspaces', ...(firm ? { firm: firm.id } : {}) })} className={secondary}>Workspaces</Link>
        <Link href="/" className={secondary}>Open portal</Link>
        {identity && <button className={secondary} onClick={() => void signOut().catch(() => undefined)}>Sign out</button>}
      </div>
    </header>
    <div className="mx-auto max-w-6xl space-y-5 p-5">
      <Feedback>{error}</Feedback>
      {!identity && !error && <Empty>Checking your session…</Empty>}
      {identity && (identity.platformAdmin || firm ? <>
        {firms.length > 1 && <label className="block max-w-sm text-xs font-medium">Firm
          <select className={field} value={firm?.id ?? ''} onChange={(event) => setFirmId(event.target.value)}>
            {firms.map((workspace) => <option key={workspace.id} value={workspace.id}>{workspace.name}</option>)}
          </select>
        </label>}
        {firm && <DocumentTypeCatalog key={firm.id} workspace={firm.id} />}
        <AdminView key={firm?.id ?? 'platform'} email={identity.email} platform={identity.platformAdmin} workspace={firm} />
      </> : <Empty>This account does not have administrator access. <Link className="font-semibold text-[#168708]" href="/">Return to the portal</Link></Empty>)}
    </div>
  </main>
}
