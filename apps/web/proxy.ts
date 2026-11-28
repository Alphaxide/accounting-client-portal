import { NextRequest, NextResponse } from 'next/server'
import { accessCookie, privateCookie, refreshCookie, rotateSession, sessionCookies } from '@/lib/auth-session'

export async function proxy(request: NextRequest) {
  if (process.env.NEXT_PUBLIC_APP_MODE !== 'connected' || request.cookies.has(accessCookie)) return NextResponse.next()
  const refresh = request.cookies.get(refreshCookie)?.value
  if (!refresh) return NextResponse.next()

  const result = await rotateSession(refresh)
  if (result.status === 'unavailable') {
    return new NextResponse('Session service temporarily unavailable. Reload to try again.', {
      status: 503, headers: { 'Cache-Control': 'no-store', 'Retry-After': '10' },
    })
  }
  if (result.status === 'expired') {
    const response = NextResponse.redirect(new URL('/sign-in?expired=1', request.url), 303)
    for (const name of [accessCookie, refreshCookie]) {
      response.cookies.set({ ...privateCookie, name, value: '', maxAge: 0 })
    }
    return response
  }

  if (result.status === 'ready') {
    const updated = sessionCookies(result.session)
    for (const cookie of updated) request.cookies.set(cookie.name, cookie.value)
    const response = NextResponse.next({ request: { headers: new Headers(request.headers) } })
    for (const cookie of updated) response.cookies.set(cookie)
    response.headers.set('Cache-Control', 'no-store')
    return response
  }
}

export const config = { matcher: ['/workspaces/:path*'] }
