import 'server-only'
import { readConnectedEnvironment } from './environment.mjs'

export const accessCookie = 'ledgerly-access'
export const refreshCookie = 'ledgerly-refresh'
export const recoveryCookie = 'ledgerly-recovery'

export const privateCookie = {
  httpOnly: true,
  secure: process.env.NODE_ENV === 'production',
  sameSite: 'lax',
  path: '/',
} as const

type Session = { access_token: string; refresh_token: string; expires_in: number }

export async function sendAuthRequest(path: string, options: RequestInit) {
  const { supabaseUrl, publishableKey } = readConnectedEnvironment(process.env)
  const headers = new Headers(options.headers)
  headers.set('apikey', publishableKey)
  return fetch(`${supabaseUrl}/auth/v1/${path}`, {
    ...options, headers, cache: 'no-store', redirect: 'error', signal: AbortSignal.timeout(10_000),
  })
}

export async function readAuthSession(response: Response): Promise<Session | null> {
  const session = await response.json()
  if (typeof session?.access_token !== 'string' || !session.access_token
    || typeof session.refresh_token !== 'string' || !session.refresh_token
    || !Number.isSafeInteger(session.expires_in) || session.expires_in <= 0) return null
  return session
}

export function sessionCookies(session: Session) {
  return [
    { ...privateCookie, name: accessCookie, value: session.access_token, maxAge: Math.max(1, session.expires_in - 30) },
    { ...privateCookie, name: refreshCookie, value: session.refresh_token, maxAge: 30 * 24 * 60 * 60 },
  ]
}

export async function rotateSession(token: string): Promise<
  | { status: 'ready'; session: Session }
  | { status: 'expired' | 'unavailable' }
> {
  try {
    const response = await sendAuthRequest('token?grant_type=refresh_token', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ refresh_token: token }),
    })
    if ([400, 401, 403, 422].includes(response.status)) return { status: 'expired' }
    if (!response.ok) return { status: 'unavailable' }
    const session = await readAuthSession(response)
    return session ? { status: 'ready', session } : { status: 'unavailable' }
  } catch {
    return { status: 'unavailable' }
  }
}
