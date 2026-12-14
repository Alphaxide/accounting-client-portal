'use client'

import { useEffect, useState } from 'react'
import Link from 'next/link'
import { useRouter } from 'next/navigation'
import { AdminView } from '@/components/portal-admin'
import { DocumentTypeSettings } from '@/components/document-type-settings'
import { PlatformBrandingSettings } from '@/components/platform-branding-settings'
import { BrandIdentity, usePlatformBranding } from '@/components/platform-branding'
import { Empty, Feedback, secondary } from '@/components/portal-ui'
import { PortalError, portal } from '@/lib/portal'

type AdminSection = 'dashboard' | 'settings'

export function AdminPortal({ section }: { section: AdminSection }) {
  const router = useRouter()
  const branding = usePlatformBranding()
  const [email, setEmail] = useState('')
  const [denied, setDenied] = useState(false)
  const [error, setError] = useState('')
  const settings = section === 'settings'

  useEffect(() => {
    const controller = new AbortController()
    async function checkSession() {
      const signal = controller.signal
      const platformAdmin = await portal<boolean>('access-admin/status', { signal })
      if (!platformAdmin) {
        setDenied(true)
        return
      }
      const account = await portal<{ email: string }>('session', { signal })
      setEmail(account.email)
    }
    void checkSession().catch((problem: Error) => {
      if (controller.signal.aborted) return
      if (problem instanceof PortalError && problem.status === 401) {
        router.replace('/admin/sign-in')
      } else {
        setError(problem.message)
      }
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
        <Link href="/" className="max-w-[15rem]"><BrandIdentity {...branding} /></Link>
        <h1 className="mr-auto text-xl font-semibold">{settings ? 'Admin settings' : 'Admin dashboard'}</h1>
        {email && <>
          <nav aria-label="Administration" className="flex flex-wrap gap-2">
            <Link href="/admin" className={secondary} aria-current={!settings ? 'page' : undefined}>Admin dashboard</Link>
            <Link href="/admin/settings" className={secondary} aria-current={settings ? 'page' : undefined}>Admin settings</Link>
          </nav>
          <button className={secondary} onClick={() => void signOut().catch(() => undefined)}>Sign out</button>
        </>}
      </div>
    </header>
    <div className="mx-auto max-w-6xl space-y-5 p-5">
      <Feedback>{error}</Feedback>
      {email ? <>
        {settings && <><PlatformBrandingSettings /><DocumentTypeSettings /></>}
        <AdminView email={email} section={section} />
      </>
        : denied ? <Empty>This account does not have platform administrator access. <Link className="font-semibold text-[#168708]" href="/">Return to the portal</Link></Empty>
        : !error && <Empty>Checking your session…</Empty>}
    </div>
  </main>
}
