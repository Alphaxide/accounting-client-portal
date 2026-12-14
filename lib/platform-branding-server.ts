export function fetchPlatformBranding() {
  const base = (process.env.LEDGERLY_API_BASE_URL ?? 'http://127.0.0.1:8080/api/v1').replace(/\/$/, '')
  return fetch(base + '/platform-branding', {
    cache: 'no-store',
    redirect: 'error',
    signal: AbortSignal.timeout(3_000),
  })
}
