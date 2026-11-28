import Link from 'next/link'
import { cookies } from 'next/headers'
import { recoveryCookie } from '@/lib/auth-session'
import { requireConnectedMode } from '@/lib/workspace-session'
import { RecoveryForms } from './recovery-forms'

export default async function Recover({ searchParams }: { searchParams: Promise<{ mode?: string }> }) {
  requireConnectedMode()
  const { mode } = await searchParams
  const invite = mode === 'invite'
  const verified = (await cookies()).has(recoveryCookie)
  return (
    <main className="mx-auto flex min-h-screen max-w-md items-center px-6 py-12">
      <section className="w-full space-y-4 rounded-xl border bg-card p-6">
        <Link href="/sign-in" className="text-sm underline">Back to sign in</Link>
        <h1 className="text-2xl font-semibold">{verified ? 'Choose a password' : invite ? 'Accept invitation' : 'Reset your password'}</h1>
        <RecoveryForms invite={invite} verified={verified} />
      </section>
    </main>
  )
}
