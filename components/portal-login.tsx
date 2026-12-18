'use client'

import { useEffect, useState, type FormEvent, type ReactNode } from 'react'
import Link from 'next/link'
import { portal } from '@/lib/portal'
import { BrandIdentity, SupportContact, usePlatformBranding } from './platform-branding'
import { Feedback, Field, secondary } from './portal-ui'

function AuthLayout({ heading, description, children }: { heading: string; description?: string; children: ReactNode }) {
  const branding = usePlatformBranding()
  return <main className="flex min-h-screen bg-[#f7f7f5] text-[#202124]">
    <section className="hidden w-[46%] flex-col justify-between bg-[#173b1a] p-10 text-white lg:flex">
      <div><BrandIdentity {...branding} className="max-w-full text-lg" />
        <div className="mt-28 max-w-md"><p className="text-xs font-semibold uppercase tracking-[0.18em] text-[#b7e4ae]">Secure client workspaces</p>
          <h1 className="mt-5 text-5xl font-semibold leading-[1.05] tracking-[-0.06em]">Keep every filing, request, and deadline moving.</h1>
          <p className="mt-6 text-sm leading-6 text-[#d5e7d2]">A shared document workspace built for accounting teams and the businesses they support.</p>
        </div>
      </div>
    </section>
    <section className="flex flex-1 items-center justify-center px-5 py-10 sm:px-10">
      <div className="w-full max-w-[430px]">
        <div className="mb-10 lg:hidden"><BrandIdentity {...branding} className="max-w-full text-lg" /></div>
        <div className="mb-8">
          <h2 className="break-words text-3xl font-semibold tracking-[-0.05em]">{heading}</h2>
          {description && <p className="mt-2 text-sm text-[#777770]">{description}</p>}
        </div>
        {children}
        {(branding.support_email || branding.support_phone) && <div className="mt-6"><SupportContact branding={branding} /></div>}
      </div>
    </section>
  </main>
}

const submitClass = 'h-11 w-full rounded-lg bg-[#14a800] text-sm font-semibold text-white shadow-sm hover:bg-[#108e00] disabled:opacity-50'
const linkClass = 'inline-block text-xs font-semibold text-[#168708]'

export function LoginScreen({ onLogin, sessionError = '', onRetry, admin = false }: {
  onLogin: (email: string, password: string, remember: boolean, kind: 'firm' | 'client') => Promise<void>
  sessionError?: string; onRetry?: () => void; admin?: boolean
}) {
  const branding = usePlatformBranding()
  const [kind, setKind] = useState<'firm' | 'client'>('firm')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (busy) return
    const data = new FormData(event.currentTarget)
    setBusy(true); setError('')
    try {
      await onLogin(String(data.get('email') ?? ''), String(data.get('password') ?? ''), data.has('remember'), kind)
    } catch (error) {
      setError((error as Error).message)
    } finally {
      setBusy(false)
    }
  }

  const tab = (active: boolean) => 'rounded-lg px-3 py-3 text-left text-xs font-semibold transition ' +
    (active ? 'bg-white text-[#168708] shadow-sm' : 'text-[#777770]')

  return <AuthLayout heading={admin ? 'Administrator sign-in' : 'Sign in to ' + branding.name}
    description={admin ? undefined : 'Choose your workspace to continue.'}>
    {!admin && <div className="mb-6 grid grid-cols-2 gap-2 rounded-xl bg-[#edede8] p-1">
      <button onClick={() => setKind('firm')} aria-pressed={kind === 'firm'} className={tab(kind === 'firm')}>
        <span className="block">Accounting team</span><span className="mt-1 block text-[10px] font-normal">Manage client work</span>
      </button>
      <button onClick={() => setKind('client')} aria-pressed={kind === 'client'} className={tab(kind === 'client')}>
        <span className="block">Business client</span><span className="mt-1 block text-[10px] font-normal">Access your portal</span>
      </button>
    </div>}
    {sessionError && <div className="mb-4 space-y-2"><Feedback>{sessionError}</Feedback>{onRetry && <button className={secondary} onClick={onRetry}>Check session again</button>}</div>}
    <form onSubmit={submit} className="space-y-4">
      <Field name="email" label="Work email" type="email" autoComplete="username" maxLength={254} required />
      <Field name="password" label="Password" type="password" autoComplete="current-password" required />
      <div className="flex items-center justify-between gap-2 text-xs">
        <label className="flex items-center gap-2"><input name="remember" type="checkbox" defaultChecked className="accent-[#14a800]" /> Keep me signed in</label>
        <Link href="/recover" className={linkClass}>Forgot password?</Link>
      </div>
      <Feedback>{error}</Feedback>
      <button type="submit" disabled={busy} className={submitClass}>
        {busy ? 'Please wait…' : admin ? 'Sign in to admin' : 'Continue as ' + (kind === 'firm' ? 'accounting team' : 'business client')}
      </button>
    </form>
    {admin && <Link href="/" className={'mt-5 ' + linkClass}>Back to client and firm sign-in</Link>}
  </AuthLayout>
}

export function PasswordLinkScreen() {
  const [busy, setBusy] = useState(false)
  const [sent, setSent] = useState(false)
  const [error, setError] = useState('')

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (busy) return
    const email = String(new FormData(event.currentTarget).get('email') ?? '').trim()
    setBusy(true); setSent(false); setError('')
    try {
      await portal('recover', { data: { email } })
      setSent(true)
    } catch (error) {
      setError((error as Error).message)
    } finally {
      setBusy(false)
    }
  }

  return <AuthLayout heading="Request a password link" description="Use the work email associated with your workspace.">
    <form onSubmit={submit} className="space-y-4">
      <Field name="email" label="Work email" type="email" autoComplete="email" maxLength={254} required />
      <Feedback>{error}</Feedback>
      {sent && <p role="status" className="text-xs text-[#168708]">If the account exists, check your email for a password link.</p>}
      <button type="submit" disabled={busy} className={submitClass}>{busy ? 'Sending…' : 'Send password link'}</button>
    </form>
    <Link href="/" className={'mt-5 ' + linkClass}>Back to sign in</Link>
  </AuthLayout>
}

type PasswordLink = { token_hash: string; type: 'invite' | 'recovery' }

export function PasswordChangeScreen() {
  const [link, setLink] = useState<PasswordLink | null>()
  const [busy, setBusy] = useState(false)
  const [saved, setSaved] = useState(false)
  const [error, setError] = useState('')

  useEffect(() => {
    const fragment = new URLSearchParams(window.location.hash.slice(1))
    const token_hash = fragment.get('token_hash')
    const type = fragment.get('type')
    if (token_hash && (type === 'invite' || type === 'recovery')) {
      setLink({ token_hash, type })
      window.history.replaceState(null, '', window.location.pathname)
    } else {
      setLink((current) => current ?? null)
    }
  }, [])

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!link || busy) return
    const form = new FormData(event.currentTarget)
    const password = String(form.get('password') ?? '')
    const confirmation = String(form.get('confirmation') ?? '')
    if (password !== confirmation) {
      setError('The passwords must match.')
      return
    }
    setBusy(true); setError('')
    try {
      await portal('reset-password', { data: { ...link, password, confirmation } })
      setLink(null)
      setSaved(true)
    } catch (error) {
      setError((error as Error).message)
    } finally {
      setBusy(false)
    }
  }

  return <AuthLayout heading="Set your password" description={link && !saved ? 'Use at least 12 characters.' : undefined}>
    {saved ? <p role="status" className="text-sm text-[#168708]">Password saved. Sign in with your new password.</p>
      : link === undefined ? <p role="status" className="text-sm">Opening password link…</p>
        : link === null ? <Feedback>Open the password link from your email or request a new one.</Feedback>
          : <form onSubmit={submit} className="space-y-4">
            <Field name="password" label="New password" type="password" autoComplete="new-password" minLength={12} maxLength={72} required />
            <Field name="confirmation" label="Confirm password" type="password" autoComplete="new-password" minLength={12} maxLength={72} required />
            <Feedback>{error}</Feedback>
            <button type="submit" disabled={busy} className={submitClass}>{busy ? 'Saving…' : 'Save password'}</button>
          </form>}
    <div className="mt-5 flex flex-wrap gap-4">
      <Link href="/" className={linkClass}>Back to sign in</Link>
      {!saved && <Link href="/recover" className={linkClass}>Request a new link</Link>}
    </div>
  </AuthLayout>
}
