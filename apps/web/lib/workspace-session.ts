import 'server-only'

import { cookies } from 'next/headers'
import { notFound, redirect } from 'next/navigation'
import { readConnectedEnvironment } from './environment.mjs'

import { accessCookie, privateCookie, refreshCookie } from './auth-session'
const requestTimeout = 10_000

export const roleNames = {
  client_owner: 'Client Owner',
  client_accountant: 'Client Accountant',
  client_admin_it: 'Client Admin / IT',
  firm_partner_owner: 'Firm Partner / Owner',
  firm_admin_it: 'Firm Admin / IT',
}

export type Workspace = {
  id: string
  name: string
  kind: 'client' | 'firm'
  roles: (keyof typeof roleNames)[]
}

export type WorkspaceEntity = {
  id: string
  name: string
  sites: { id: string; name: string }[]
}

type WorkspaceNavigation = Workspace & {
  entities: WorkspaceEntity[]
  engagements: {
    id: string
    client_name: string
    service_scope: string
    can_review_documents: boolean
    entities: WorkspaceEntity[]
  }[]
}

export function requireConnectedMode() {
  if (process.env.NEXT_PUBLIC_APP_MODE !== 'connected') notFound()
  return readConnectedEnvironment(process.env)
}

export async function getAccessToken() {
  return (await cookies()).get(accessCookie)?.value
}

export async function clearSession() {
  const store = await cookies()
  for (const name of [accessCookie, refreshCookie]) {
    store.set({ ...privateCookie, name, value: '', maxAge: 0 })
  }
}

export function fetchWorkspaceApi(path: string, options: RequestInit = {}) {
  return fetchLedgerlyApi(`/workspaces${path}`, options)
}

export async function fetchLedgerlyApi(path: string, options: RequestInit = {}) {
  const { apiBaseUrl } = requireConnectedMode()
  const token = await getAccessToken()
  if (!token) redirect('/sign-in')

  let response: Response
  try {
    const headers = new Headers(options.headers)
    headers.set('Authorization', `Bearer ${token}`)
    response = await fetch(`${apiBaseUrl}${path}`, {
      ...options,
      cache: 'no-store',
      headers,
      redirect: 'error',
      signal: options.signal ?? AbortSignal.timeout(requestTimeout),
    })
  } catch {
    return null
  }

  if (response.status === 401) redirect('/sign-in?expired=1')
  return response
}

export async function readWorkspaces() {
  const response = await fetchWorkspaceApi('')
  if (!response?.ok) return null
  try {
    const result: { workspaces: Workspace[] } = await response.json()
    return Array.isArray(result.workspaces) ? result.workspaces : null
  } catch {
    return null
  }
}

export async function readWorkspace(id: string) {
  if (!/^[\da-f]{8}(-[\da-f]{4}){3}-[\da-f]{12}$/i.test(id)) notFound()
  const response = await fetchWorkspaceApi(`/${encodeURIComponent(id)}`)
  if (response?.status === 404) notFound()
  if (!response?.ok) return null
  try {
    const result: WorkspaceNavigation = await response.json()
    return Array.isArray(result.entities) && Array.isArray(result.engagements) && Array.isArray(result.roles)
      ? result
      : null
  } catch {
    return null
  }
}
