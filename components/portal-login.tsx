'use client'

import { useEffect, useState, type FormEvent } from 'react'
import Link from 'next/link'
import { portal } from '@/lib/portal'
import { Feedback, Field, secondary } from './portal-ui'

export function LoginScreen({ onLogin, sessionError = '', onRetry, admin = false, setupMode }: {
  setupMode?: 'invite' | 'recovery'; onLogin?: (email: string, password: string, remember: boolean, kind: 'firm' | 'client') => Promise<void>
  sessionError?: string; onRetry?: () => void; admin?: boolean
}) {
  const [kind, setKind] = useState<'firm' | 'client'>('firm')
  const [email, setEmail] = useState('')
  const [step, setStep] = useState<'login' | 'email' | 'code' | 'password'>(setupMode ? 'code' : 'login')
  const [invite, setInvite] = useState(setupMode === 'invite')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  const [notice, setNotice] = useState('')

  useEffect(() => {
    const mode = new URLSearchParams(window.location.search).get('mode')
    if (mode === 'invite' || mode === 'recovery') {
      setInvite(mode === 'invite')
      setStep('code')
    }
  }, [])

  async function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (busy) return
    const data = new FormData(event.currentTarget)
    const password = String(data.get('password') ?? '')
    setBusy(true); setError(''); setNotice('')
    try {
      if (step === 'login') {
        if (onLogin) await onLogin(email, password, data.has('remember'), kind)
        else { await portal('sign-in', { data: { email, password, remember: data.has('remember') } }); window.location.assign('/') }
      } else if (step === 'email') {
        await portal('recover', { data: { email } })
        setNotice('If the account exists, check your email for a recovery code.')
        setStep('code')
      } else if (step === 'code') {
        await portal('verify-recovery', { data: { email, code: String(data.get('code') ?? ''), mode: invite ? 'invite' : 'recovery' } })
        setStep('password')
      } else {
        if (password !== data.get('confirm')) throw new Error('The passwords must match.')
        await portal('reset-password', { data: { password, ...(invite ? { full_name: String(data.get('full_name') ?? '').trim() } : {}) } })
        setNotice('Password saved. You can now sign in.')
        setStep('login')
        window.history.replaceState(null, '', admin ? '/admin/sign-in' : '/')
      }
    } catch (error) {
      setError((error as Error).message)
    } finally {
      setBusy(false)
    }
  }

  const tab = (active: boolean) => 'rounded-lg px-3 py-3 text-left text-xs font-semibold transition ' +
    (active ? 'bg-white text-[#168708] shadow-sm' : 'text-[#777770]')
  const heading = step === 'login' ? admin ? 'Administrator sign-in' : 'Sign in to Ledgerly' : invite ? 'Accept your invitation' : 'Reset your password'
  const button = { login: admin ? 'Sign in to admin' : 'Continue as ' + (kind === 'firm' ? 'accounting team' : 'business client'),
    email: 'Send recovery code', code: 'Verify code', password: 'Save password' }[step]

  return <main className="flex min-h-screen bg-[#f7f7f5] text-[#202124]">
    <section className="hidden w-[46%] flex-col justify-between bg-[#173b1a] p-10 text-white lg:flex">
      <div><div className="flex items-center gap-2.5"><span className="flex h-9 w-9 items-center justify-center rounded-lg bg-[#14a800] text-sm font-bold">L</span>
        <span className="text-lg font-semibold tracking-[-0.04em]">ledgerly</span></div>
        <div className="mt-28 max-w-md"><p className="text-xs font-semibold uppercase tracking-[0.18em] text-[#b7e4ae]">Secure client workspaces</p>
          <h1 className="mt-5 text-5xl font-semibold leading-[1.05] tracking-[-0.06em]">Keep every filing, request, and deadline moving.</h1>
          <p className="mt-6 text-sm leading-6 text-[#d5e7d2]">A shared document workspace built for accounting teams and the businesses they support.</p>
        </div>
      </div>
    </section>
    <section className="flex flex-1 items-center justify-center px-5 py-10 sm:px-10">
      <div className="w-full max-w-[430px]">
        <div className="mb-10 flex items-center gap-2.5 lg:hidden"><span className="flex h-9 w-9 items-center justify-center rounded-lg bg-[#14a800] text-sm font-bold text-white">L</span>
          <span className="text-lg font-semibold tracking-[-0.04em]">ledgerly</span></div>
        <div className="mb-8">
          <p className="text-xs font-semibold uppercase tracking-[0.14em] text-[#168708]">Welcome back</p>
          <h2 className="mt-2 text-3xl font-semibold tracking-[-0.05em]">{heading}</h2>
          {step === 'login' && !admin && <p className="mt-2 text-sm text-[#777770]">Choose your workspace to continue.</p>}
        </div>
        {step === 'login' && !admin && <div className="mb-6 grid grid-cols-2 gap-2 rounded-xl bg-[#edede8] p-1">
          <button onClick={() => setKind('firm')} aria-pressed={kind === 'firm'} className={tab(kind === 'firm')}>
            <span className="block">Accounting team</span><span className="mt-1 block text-[10px] font-normal">Manage client work</span>
          </button>
          <button onClick={() => setKind('client')} aria-pressed={kind === 'client'} className={tab(kind === 'client')}>
            <span className="block">Business client</span><span className="mt-1 block text-[10px] font-normal">Access your portal</span>
          </button>
        </div>}
        {sessionError && <div className="mb-4 space-y-2"><Feedback>{sessionError}</Feedback>{onRetry && <button className={secondary} onClick={onRetry}>Check session again</button>}</div>}
        <form key={step} onSubmit={submit} className="space-y-4">
          {step !== 'password' && <Field label="Work email" type="email" autoComplete="username" value={email} maxLength={254}
            required onChange={(event) => setEmail(event.target.value)} />}
          {(step === 'login' || step === 'password') && <Field label={step === 'password' ? 'New password' : 'Password'}
            name="password" type="password" autoComplete={step === 'login' ? 'current-password' : 'new-password'} required minLength={step === 'password' ? 12 : undefined} />}
          {step === 'password' && invite && <Field label="Your full name" name="full_name" autoComplete="name" maxLength={120} required />}
          {step === 'password' && <Field label="Confirm password" name="confirm" type="password" autoComplete="new-password" required minLength={12} />}
          {step === 'code' && <Field label={invite ? 'Invitation code' : 'Recovery code'} name="code" autoComplete="one-time-code" inputMode="numeric" pattern="[0-9]{6,10}" required />}
          {step === 'login' && <div className="flex items-center justify-between gap-2 text-xs">
            <label className="flex items-center gap-2 text-[#777770]"><input name="remember" type="checkbox" defaultChecked className="accent-[#14a800]" /> Keep me signed in</label>
            <button type="button" onClick={() => { setStep('email'); setInvite(false); setError('') }} className="font-semibold text-[#168708]">Forgot password?</button>
          </div>}
          {step === 'code' && <button type="button" className={secondary} disabled={busy} onClick={() => {
            setInvite(false); setStep('email'); setError(''); setNotice('Request a fresh setup code for your email address.')
          }}>Request a new setup code</button>}
          <Feedback>{error}</Feedback>
          {notice && <p role="status" className="text-xs text-[#168708]">{notice}</p>}
          <button type="submit" disabled={busy} className="h-11 w-full rounded-lg bg-[#14a800] text-sm font-semibold text-white shadow-sm hover:bg-[#108e00] disabled:opacity-50">
            {busy ? 'Please wait…' : button}
          </button>
          {step !== 'login' && <button type="button" className={secondary} onClick={() => {
            setStep('login'); setInvite(false); setError(''); setNotice(''); window.history.replaceState(null, '', admin ? '/admin/sign-in' : '/')
          }}>Back to sign in</button>}
        </form>
        {step === 'login' && <Link href={admin ? '/' : '/admin/sign-in'} className="mt-5 inline-block text-xs font-semibold text-[#168708]">
          {admin ? 'Back to client and firm sign-in' : 'Administrator sign-in'}
        </Link>}
      </div>
    </section>
  </main>
}

type PayePeriod = {
  entity_name: string; status: 'open' | 'submitted' | 'approved' | 'closed'; period_start: string; period_end: string
  can_prepare: boolean; can_review: boolean; return_note: string | null
  reconciliation: { payroll_total: string; return_total: string; note: string } | null
  filing: { reference: string; filed_on: string } | null
  requirements: { code: string; label: string; filename: string | null; phase: string; required: boolean }[]
  eligible_documents: { id: string; filename: string }[]
}
