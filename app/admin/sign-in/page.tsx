'use client'

import { useRouter } from 'next/navigation'
import { LoginScreen } from '@/components/portal-login'
import { portal } from '@/lib/portal'

export default function AdminSignIn() {
  const router = useRouter()

  return <LoginScreen admin onLogin={async (email, password, remember) => {
    await portal('admin-sign-in', { data: { email, password, remember } })
    router.replace('/admin')
  }} />
}
