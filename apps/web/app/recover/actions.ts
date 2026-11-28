'use server'

import { cookies } from 'next/headers'
import { redirect } from 'next/navigation'
import { privateCookie, readAuthSession, recoveryCookie, sendAuthRequest } from '@/lib/auth-session'
import { clearSession, requireConnectedMode } from '@/lib/workspace-session'

const emailPattern = /^[^@\s]+@[^@\s]+\.[^@\s]+$/
const recoveryOptions = { ...privateCookie, path: '/recover', sameSite: 'strict' } as const
const json = { 'Content-Type': 'application/json' }

export async function requestRecovery(_message: string, form: FormData) {
  requireConnectedMode()
  const email = String(form.get('email') ?? '').trim()
  if (email.length > 254 || !emailPattern.test(email)) return 'Enter a valid email address.'
  try {
    const response = await sendAuthRequest('recover', { method: 'POST', headers: json, body: JSON.stringify({ email }) })
    if (response.status >= 500) return 'Recovery is temporarily unavailable. Try again later.'
  } catch {
    return 'Recovery is temporarily unavailable. Try again later.'
  }
  return 'If an account uses this email address, you’ll receive a reset code.'
}

export async function verifyRecovery(kind: 'recovery' | 'invite', _message: string, form: FormData) {
  requireConnectedMode()
  if (!['recovery', 'invite'].includes(kind)) return 'The verification request is invalid.'
  const email = String(form.get('email') ?? '').trim()
  const token = String(form.get('code') ?? '').trim()
  if (email.length > 254 || !emailPattern.test(email) || !/^\d{6,10}$/.test(token)) {
    return 'Enter your email address and the code from your email.'
  }

  try {
    const response = await sendAuthRequest('verify', {
      method: 'POST', headers: json, body: JSON.stringify({ email, token, type: kind }),
    })
    if (response.status === 429) return 'Too many attempts. Try again later.'
    if (!response.ok) return 'The code is invalid or expired. Check your email or request a new code.'
    const session = await readAuthSession(response)
    if (!session) return 'Verification is temporarily unavailable. Try again later.'
    const store = await cookies()
    store.set(recoveryCookie, session.access_token, { ...recoveryOptions, maxAge: Math.min(600, session.expires_in) })
  } catch {
    return 'Verification is temporarily unavailable. Try again later.'
  }
  redirect('/recover')
}

export async function resetPassword(_message: string, form: FormData) {
  requireConnectedMode()
  const password = form.get('password')
  if (typeof password !== 'string' || password.length < 6 || password.length > 128 || password !== form.get('confirmation')) {
    return 'Enter matching passwords with at least six characters.'
  }
  const store = await cookies()
  const token = store.get(recoveryCookie)?.value
  if (!token) return 'The code expired. Verify a new code to continue.'

  try {
    const response = await sendAuthRequest('user', {
      method: 'PUT',
      headers: { ...json, Authorization: `Bearer ${token}` },
      body: JSON.stringify({ password }),
    })
    if ([401, 403].includes(response.status)) {
      store.set(recoveryCookie, '', { ...recoveryOptions, maxAge: 0 })
      return 'The code expired. Reload and verify a new code.'
    }
    if (!response.ok) return 'The password could not be saved. Try a stronger password.'
    await sendAuthRequest('logout?scope=global', {
      method: 'POST', headers: { Authorization: `Bearer ${token}` },
    }).catch(() => undefined)
  } catch {
    return 'The password service is temporarily unavailable. Try again.'
  }
  store.set(recoveryCookie, '', { ...recoveryOptions, maxAge: 0 })
  await clearSession()
  redirect('/sign-in?password=updated')
}
