import { LoginScreen } from '@/components/portal-login'

export default async function Recover({ searchParams }: { searchParams: Promise<{ mode?: string }> }) {
  return <LoginScreen setupMode={(await searchParams).mode === 'invite' ? 'invite' : 'recovery'} />
}
