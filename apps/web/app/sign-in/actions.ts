'use server'

import { cookies } from 'next/headers'
import { redirect } from 'next/navigation'
import { readAuthSession, sendAuthRequest, sessionCookies } from '@/lib/auth-session'
import { clearSession, getAccessToken, requireConnectedMode } from '@/lib/workspace-session'

export async function signIn(_previous: string, data: FormData) {
  requireConnectedMode()

  const email = data.get('email')
  const password = data.get('password')
  if (typeof email !== 'string' || !email.trim() || typeof password !== 'string' || !password) {
    return 'Enter your email and password.'
  }

  try {
    const response = await sendAuthRequest('token?grant_type=password', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ email: email.trim(), password }),
    })
    if (response.status === 429) return 'Too many sign-in attempts. Try again later.'
    if ([400, 401, 422].includes(response.status)) return 'Check your email and password.'
    if (!response.ok) return 'Sign-in is temporarily unavailable. Try again later.'

    const session = await readAuthSession(response)
    if (!session) return 'Sign-in is temporarily unavailable. Try again later.'
    const store = await cookies()
    for (const cookie of sessionCookies(session)) store.set(cookie)
  } catch {
    return 'Sign-in is temporarily unavailable. Try again later.'
  }

  redirect('/workspaces')
}

export async function signOut() {
  requireConnectedMode()
  const token = await getAccessToken()
  if (token) {
    await sendAuthRequest('logout?scope=local', {
      method: 'POST',
      headers: { Authorization: `Bearer ${token}` },
    }).catch(() => undefined)
  }
  await clearSession()
  redirect('/sign-in')
}
