import { NextRequest, NextResponse } from 'next/server'
import { fetchPlatformBranding } from '@/lib/platform-branding-server'

const access = 'ledgerly-access'
const refresh = 'ledgerly-refresh'
const recovery = 'ledgerly-recovery'
const persistent = 'ledgerly-persistent'
const cookieOptions = { httpOnly: true, sameSite: 'lax', secure: process.env.NODE_ENV === 'production', path: '/' } as const
const noStore = { 'Cache-Control': 'no-store' }
const authFailures = [400, 401, 403, 422]
const uuid = '[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}'
const portalPath = new RegExp(`^(?:document-type-settings|access-admin(?:/status|/onboard)?|workspaces(?:/${uuid}(?:/work|/team|/delivery|/audit-archive(?:/${uuid}/${uuid}/download)?|/objective-delivery|/objectives|/document-operations|/paye(?:/${uuid})?|/document-storage|(?:/engagements/${uuid})?/company-profile|(?:/engagements/${uuid})?/conversations(?:/${uuid}(?:/read)?)?|(?:/engagements/${uuid})?/documents(?:/types|/upload-entities|/uploads(?:/${uuid}/complete)?|/${uuid}/(?:download|metadata|review|replacements|timeline|comments)|/requests(?:/${uuid}(?:/(?:comments|complete|repeat))?)?)?)?)?)$`, 'i')

type Session = { access_token: string; refresh_token: string; expires_in: number }

function json(data: unknown, status = 200) {
  return NextResponse.json(data, { status, headers: noStore })
}

function failure(message: string, status: number) {
  return json({ error: message }, status)
}

function clear(response: NextResponse) {
  for (const name of [access, refresh, persistent, recovery]) {
    response.cookies.set(name, '', { ...cookieOptions, maxAge: 0 })
  }
  return response
}

function storeSession(response: NextResponse, session: Session, remember: boolean) {
  const duration = 30 * 24 * 60 * 60
  response.cookies.set(access, session.access_token, { ...cookieOptions, maxAge: Math.max(1, session.expires_in - 20) })
  response.cookies.set(refresh, session.refresh_token, { ...cookieOptions, ...(remember ? { maxAge: duration } : {}) })
  response.cookies.set(persistent, remember ? '1' : '0', { ...cookieOptions, ...(remember ? { maxAge: duration } : {}) })
  return response
}

class AuthUnavailable extends Error {}

const authConnectionErrors = new Set(['UND_ERR_CONNECT_TIMEOUT', 'EAI_AGAIN', 'ECONNREFUSED', 'ENETUNREACH'])

async function auth(path: string, body: object | undefined, token?: string, method = 'POST') {
  const url = process.env.SUPABASE_URL
  const key = process.env.SUPABASE_PUBLISHABLE_KEY
  if (!url || !key?.startsWith('sb_publishable_')) throw new Error('Supabase configuration is unavailable')
  const endpoint = new URL('/auth/v1/' + path, url)
  const send = (timeout: number) => fetch(endpoint, {
    method, body: body && JSON.stringify(body), redirect: 'error', cache: 'no-store',
    headers: { apikey: key, 'Content-Type': 'application/json', ...(token ? { Authorization: 'Bearer ' + token } : {}) },
    signal: AbortSignal.timeout(timeout),
  })

  try {
    return await send(method === 'GET' ? 5_000 : 12_000)
  } catch (error) {
    const cause = (error as { cause?: { code?: string } } | null)?.cause
    const failedToConnect = authConnectionErrors.has(cause?.code ?? '')
    if (method !== 'GET' && !(path === 'token?grant_type=password' && failedToConnect)) {
      throw new AuthUnavailable()
    }
    return send(12_000).catch(() => { throw new AuthUnavailable() })
  }
}

async function readSession(response: Response): Promise<Session> {
  const value = await response.json()
  if (!value?.access_token || !value.refresh_token || !Number.isSafeInteger(value.expires_in) || value.expires_in <= 0) {
    throw new Error('Invalid authentication response')
  }
  return value
}

class InvalidInput extends Error {}

async function body(request: NextRequest, limit = 32_768): Promise<Record<string, unknown>> {
  if (!request.headers.get('content-type')?.startsWith('application/json') || !request.body) throw new InvalidInput()
  const stream = request.body.getReader()
  const decoder = new TextDecoder()
  let count = 0
  let input = ''
  try {
    for (;;) {
      const { value, done } = await stream.read()
      if (done) break
      count += value.byteLength
      if (count > limit) {
        await stream.cancel()
        throw new InvalidInput()
      }
      input += decoder.decode(value, { stream: true })
    }
    const parsed = JSON.parse(input + decoder.decode())
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) throw new InvalidInput()
    return parsed
  } catch {
    throw new InvalidInput()
  }
}

function fromSameOrigin(request: NextRequest) {
  const origin = request.headers.get('origin')
  if (!origin || request.headers.get('sec-fetch-site') === 'cross-site') return false
  return new URL(origin).host === request.headers.get('host')
}

async function rust(path: string, request: NextRequest, token: string, payload?: object, method = request.method) {
  const base = (process.env.LEDGERLY_API_BASE_URL ?? 'http://127.0.0.1:8080/api/v1').replace(/\/$/, '')
  return fetch(base + '/' + path + request.nextUrl.search, {
    method, body: payload && JSON.stringify(payload), redirect: 'error', cache: 'no-store',
    headers: { Authorization: 'Bearer ' + token, 'Content-Type': 'application/json' },
    signal: AbortSignal.timeout(path.endsWith('/download') ? 60_000 : 15_000),
  })
}

async function authenticated(request: NextRequest, operation: (token: string) => Promise<Response>) {
  const existing = request.cookies.get(access)?.value
  const previousRefresh = request.cookies.get(refresh)?.value
  if (existing) {
    const response = await operation(existing)
    if (response.status !== 401) return relay(response)
  }
  if (!previousRefresh) return clear(failure('Sign in to continue.', 401))
  const rotation = await auth('token?grant_type=refresh_token', { refresh_token: previousRefresh })
  if (authFailures.includes(rotation.status)) return clear(failure('Your session expired. Sign in again.', 401))
  if (!rotation.ok) return failure('Authentication is temporarily unavailable.', 502)
  const session = await readSession(rotation)
  const response = await operation(session.access_token)
  if (response.status === 401) return clear(failure('Your session expired. Sign in again.', 401))
  return storeSession(await relay(response), session, request.cookies.get(persistent)?.value === '1')
}

async function relay(response: Response) {
  const headers = new Headers(noStore)
  if (response.ok) {
    for (const key of ['content-type', 'content-disposition', 'x-content-type-options']) {
      const value = response.headers.get(key)
      if (value) headers.set(key, value)
    }
    return new NextResponse(response.body, { status: response.status, headers })
  }
  const messages: Record<number, string> = {
    400: 'Check the supplied information and try again.',
    401: 'Sign in to continue.',
    403: 'You do not have permission for this action.',
    404: 'This item is unavailable in your workspace.',
    409: 'This item changed or the operation conflicts with saved data. Reload and try again.',
    415: 'Choose a file in the format specified by the document request.',
    422: 'Check the supplied information and try again.',
    429: 'Too many requests. Try again shortly.',
  }
  const code = (await response.json().catch(() => null))?.error
  const reasons: Record<string, string> = {
    invite_before_grant: 'Invite this email address before granting a workspace role.',
    engagement_approval_requirements: 'Add an engagement scope and check the end date before approving.',
    partner_membership_required: 'Choose a partner with an active membership in this firm.',
    engagement_ended: 'This engagement has ended. Select an open engagement.',
    invalid_engagement_dates: 'Enter a service scope and an end date later than the start date.',
    access_target_not_found: 'The selected account or workspace is unavailable. Refresh the access records and select it again.',
    access_change_conflict: 'These access records do not match. Check the firm, role, entity and assignment.',
    access_admin_denied: 'Your administrator role does not allow this access change.',
    invalid_access_change: 'Check the email address and the selected workspace and role.',
    invalid_platform_logo: 'Choose a valid PNG, JPEG, or WebP logo up to 128 KB.',
    invalid_platform_branding: 'Check the platform name, support email, and phone number.',
    platform_branding_changed: 'Someone else saved branding changes. Reload the saved settings and try again.',
  }
  return failure(reasons[code] ?? messages[response.status] ?? 'The backend is temporarily unavailable.', response.status)
}

async function identity(path: string, request: NextRequest) {
  if (path === 'session' && request.method === 'GET') {
    return authenticated(request, async (token) => {
      const response = await auth('user', undefined, token, 'GET')
      if (!response.ok) return response
      const user = await response.json()
      const publishableKey = process.env.SUPABASE_PUBLISHABLE_KEY
      return json({ email: user.email, fullName: typeof user.user_metadata?.full_name === 'string' ? user.user_metadata.full_name : '', publishableKey })
    })
  }
  if (request.method !== 'POST') return failure('Method unavailable.', 405)
  const data = await body(request)
  const email = typeof data.email === 'string' ? data.email.trim() : ''
  const password = typeof data.password === 'string' ? data.password : ''
  if (path === 'personal-details') {
    const fullName = typeof data.full_name === 'string' ? data.full_name.trim() : ''
    if (!fullName || fullName.length > 120) return failure('Enter a name of up to 120 characters.', 400)
    return authenticated(request, async (token) => {
      const response = await auth('user', { data: { full_name: fullName } }, token, 'PUT')
      return response.ok ? json({ fullName }) : response
    })
  }
  if (path === 'sign-in' || path === 'admin-sign-in') {
    if (!email || !password || email.length > 254) return failure('Enter your email and password.', 400)
    const response = await auth('token?grant_type=password', { email, password })
    if (authFailures.includes(response.status)) return failure('Check your email and password.', 400)
    if (!response.ok) return relay(response)
    const session = await readSession(response)
    if (path === 'admin-sign-in') {
      const platform = await rust('access-admin/status', request, session.access_token, undefined, 'GET')
      if (!platform.ok) return failure('Could not verify administrator access.', 502)
      if (await platform.json() !== true) {
        return failure('This account does not have administrator access.', 403)
      }
    }
    return storeSession(json({}), session, data.remember === true)
  }
  if (path === 'sign-out') {
    const response = await authenticated(request, async (token) => {
      return auth('logout?scope=local', undefined, token)
    }).catch(() => null)
    return clear(response?.ok || response?.status === 401 ? json({}) : failure('Signed out on this device. The session service is unavailable.', 502))
  }
  if (path === 'recover') {
    if (!email || email.length > 254) return failure('Enter your work email.', 400)
    // The email template uses the Supabase Auth Site URL, configured separately for production.
    const response = await auth('recover', { email })
    if (!response.ok && response.status !== 400 && response.status !== 422) return relay(response)
    return json({})
  }
  const hash = typeof data.token_hash === 'string' ? data.token_hash : ''
  const type = data.type
  if (!/^[A-Za-z0-9_-]{32,160}$/.test(hash) || (type !== 'invite' && type !== 'recovery')) {
    return failure('Open the password link from your email or request a new one.', 400)
  }
  if (password !== data.confirmation) return failure('The passwords must match.', 400)
  if (password.length < 12 || new TextEncoder().encode(password).length > 72) {
    return failure('Use at least 12 characters and a password no longer than 72 bytes.', 400)
  }

  const link = type + ':' + hash + ':'
  const saved = request.cookies.get(recovery)?.value
  let token = saved?.startsWith(link) ? saved.slice(link.length) : undefined
  let expires = 0
  if (!token) {
    const response = await auth('verify', { token_hash: hash, type })
    if (authFailures.includes(response.status)) return failure('This password link is invalid or expired. Request a new one.', 400)
    if (!response.ok) return relay(response)
    const session = await readSession(response)
    token = session.access_token
    expires = Math.min(300, session.expires_in)
  }
  const response = await auth('user', { password }, token, 'PUT').catch(() => null)
  if (!response?.ok) {
    const result = !response || response.status >= 500 ? failure('Could not save your password. Try again.', 502)
      : response.status === 401 || response.status === 403 ? failure('This password session expired. Request a new link.', 401)
        : response.status === 400 || response.status === 422 ? failure('Choose a different password and try again.', 400)
          : await relay(response)
    // Auth consumes the link before validating its password policy. Allow a
    // retry for this same link without creating a normal portal session.
    if (expires && result.status !== 401) result.cookies.set(recovery, link + token, { ...cookieOptions, maxAge: expires })
    return result
  }
  await auth('logout?scope=global', undefined, token).catch(() => undefined)
  return clear(json({}))
}

async function route(request: NextRequest, context: { params: Promise<{ path: string[] }> }) {
  try {
    if (request.method !== 'GET' && !fromSameOrigin(request)) return failure('Request origin denied.', 403)
    const path = (await context.params).path.join('/')
    if (path === 'platform-branding') {
      if (request.method === 'GET') return await relay(await fetchPlatformBranding())
      if (request.method !== 'PUT') return failure('Method unavailable.', 405)
      const payload = await body(request, 180_000)
      return await authenticated(request, (token) => rust(path, request, token, payload))
    }
    if (['personal-details', 'session', 'sign-in', 'admin-sign-in', 'sign-out', 'recover', 'reset-password'].includes(path)) {
      return await identity(path, request)
    }
    if (!portalPath.test(path)) return failure('Endpoint unavailable.', 404)
    const payload = request.method === 'GET' ? undefined : await body(request)
    return await authenticated(request, (token) => rust(path, request, token, payload))
  } catch (error) {
    if (error instanceof InvalidInput) return failure('Enter valid request information.', 400)
    if (error instanceof AuthUnavailable) return failure('The sign-in service is temporarily unavailable. Try again.', 502)
    return failure('The backend is temporarily unavailable.', 502)
  }
}

export { route as GET, route as POST, route as PUT }
