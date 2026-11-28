'use client'

import { useActionState } from 'react'
import { requestRecovery, resetPassword, verifyRecovery } from './actions'

const input = 'w-full rounded-lg border bg-background px-3 py-2'
const button = 'rounded-lg border bg-card px-3 py-2 text-sm font-medium'

export function RecoveryForms({ invite, verified }: { invite: boolean; verified: boolean }) {
  const [requestMessage, send, sending] = useActionState(requestRecovery, '')
  const [verifyMessage, verify, verifying] = useActionState(verifyRecovery.bind(null, invite ? 'invite' : 'recovery'), '')
  const [passwordMessage, save, saving] = useActionState(resetPassword, '')

  if (verified) return (
    <form action={save} className="space-y-3">
      <label className="grid gap-1 text-sm">New password
        <input className={input} type="password" name="password" required minLength={6} maxLength={128} autoComplete="new-password" />
      </label>
      <label className="grid gap-1 text-sm">Confirm new password
        <input className={input} type="password" name="confirmation" required minLength={6} maxLength={128} autoComplete="new-password" />
      </label>
      <button className={button} type="submit" disabled={saving}>{saving ? 'Saving…' : 'Save password'}</button>
      {passwordMessage && <p role="status" className="text-sm">{passwordMessage}</p>}
    </form>
  )

  return (
    <div className="space-y-5">
      {!invite && (
        <form action={send} className="space-y-3">
          <label className="grid gap-1 text-sm">Email for recovery
            <input className={input} type="email" name="email" required maxLength={254} autoComplete="email" />
          </label>
          <button className={button} type="submit" disabled={sending}>{sending ? 'Sending…' : 'Send reset code'}</button>
          {requestMessage && <p role="status" className="text-sm">{requestMessage}</p>}
        </form>
      )}
      <form action={verify} className="space-y-3 border-t pt-4">
        <label className="grid gap-1 text-sm">Email address
          <input className={input} type="email" name="email" required maxLength={254} autoComplete="email" />
        </label>
        <label className="grid gap-1 text-sm">{invite ? 'Invitation code' : 'Reset code'}
          <input className={input} name="code" required inputMode="numeric" maxLength={10} autoComplete="one-time-code" />
        </label>
        <button className={button} type="submit" disabled={verifying}>{verifying ? 'Checking…' : 'Verify code'}</button>
        {verifyMessage && <p role="status" className="text-sm">{verifyMessage}</p>}
      </form>
    </div>
  )
}
