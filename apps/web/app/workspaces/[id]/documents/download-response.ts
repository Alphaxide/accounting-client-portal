import { fetchWorkspaceApi, requireConnectedMode } from '@/lib/workspace-session'

const uuid = /^[\da-f]{8}(-[\da-f]{4}){3}-[\da-f]{12}$/i
const headers = { 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' }

export async function downloadDocument(id: string, versionId: string, engagementId?: string) {
  if (!uuid.test(id) || !uuid.test(versionId) || (engagementId !== undefined && !uuid.test(engagementId))) {
    return new Response('Document unavailable.', { status: 404, headers })
  }

  const scope = engagementId ? `/${id}/engagements/${engagementId}` : `/${id}`
  const response = await fetchWorkspaceApi(`${scope}/documents/${versionId}/download`, {
    signal: AbortSignal.timeout(90_000),
  })
  if (!response?.ok) {
    const status = response?.status
    return new Response('Document unavailable.', {
      status: status === 404 || status === 409 ? status : 502,
      headers,
    })
  }

  const disposition = response.headers.get('Content-Disposition')
  if (response.headers.get('Content-Type') === 'application/octet-stream'
    && disposition?.startsWith("attachment; filename*=UTF-8''")) {
    return new Response(response.body, {
      headers: {
        ...headers,
        'Content-Disposition': disposition,
        'Content-Type': 'application/octet-stream',
        'X-Content-Type-Options': 'nosniff',
      },
    })
  }

  try {
    const { url } = await response.json()
    const download = new URL(url)
    if (download.origin === requireConnectedMode().supabaseUrl) {
      return new Response(null, { status: 303, headers: { ...headers, Location: download.href } })
    }
  } catch {
    return new Response('Download unavailable.', { status: 502, headers })
  }
  return new Response('Download unavailable.', { status: 502, headers })
}
