function readUrl(value, name) {
  let url
  try {
    url = new URL(value)
  } catch {
    throw new Error(`${name} must be an absolute HTTP(S) URL`)
  }
  if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password || url.search || url.hash) {
    throw new Error(`${name} must use HTTP(S) without credentials, query or fragment`)
  }
  const local = ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)
  if (url.protocol !== 'https:' && !local) {
    throw new Error(`${name} requires HTTPS for remote connections`)
  }
  return url
}

/** Validate only the public web configuration. */
export function readWebEnvironment(env) {
  const mode = env.NEXT_PUBLIC_APP_MODE || 'demo'
  if (mode !== 'demo' && mode !== 'connected') {
    throw new Error('NEXT_PUBLIC_APP_MODE must be demo or connected')
  }
  const rawUrl = env.NEXT_PUBLIC_API_BASE_URL
  const apiBaseUrl = rawUrl ? readUrl(rawUrl, 'NEXT_PUBLIC_API_BASE_URL').href.replace(/\/$/, '') : undefined
  return { mode, apiBaseUrl }
}

/** Read these settings only on the server. */
export function readConnectedEnvironment(env) {
  const supabaseUrl = readUrl(env.SUPABASE_URL, 'SUPABASE_URL')
  if (supabaseUrl.pathname !== '/') {
    throw new Error('SUPABASE_URL must be an origin')
  }
  const publishableKey = env.SUPABASE_PUBLISHABLE_KEY
  if (!publishableKey?.startsWith('sb_publishable_')) {
    throw new Error('SUPABASE_PUBLISHABLE_KEY must be a Supabase publishable key')
  }
  const apiBaseUrl = readUrl(env.LEDGERLY_API_BASE_URL, 'LEDGERLY_API_BASE_URL')
  return { supabaseUrl: supabaseUrl.origin, publishableKey, apiBaseUrl: apiBaseUrl.href.replace(/\/$/, '') }
}
