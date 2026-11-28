'use client'

import { useActionState } from 'react'
import { signIn } from './actions'

export function SignInForm({ expired }: { expired: boolean }) {
  const [message, action, pending] = useActionState(signIn, '')
  const inputClass = 'w-full rounded-lg border bg-background px-3 py-2'

  return (
    <form action={action} className="space-y-4">
      {expired && !message && <p role="status" className="text-sm text-muted-foreground">Your session expired. Sign in again.</p>}
      <div className="space-y-1">
        <label htmlFor="email" className="text-sm font-medium">Email</label>
        <input className={inputClass} id="email" name="email" type="email" autoComplete="username" required />
      </div>
      <div className="space-y-1">
        <label htmlFor="password" className="text-sm font-medium">Password</label>
        <input className={inputClass} id="password" name="password" type="password" autoComplete="current-password" required />
      </div>
      {message && <p role="alert" className="text-sm text-destructive">{message}</p>}
      <button className="w-full rounded-lg bg-primary px-4 py-2 font-medium text-primary-foreground disabled:opacity-60" disabled={pending} type="submit">
        {pending ? 'Signing in…' : 'Sign in'}
      </button>
    </form>
  )
}
