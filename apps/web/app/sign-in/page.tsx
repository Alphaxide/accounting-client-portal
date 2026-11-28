import Link from 'next/link'
import { requireConnectedMode } from '@/lib/workspace-session'
import { SignInForm } from './sign-in-form'

export default async function SignInPage({ searchParams }: {
  searchParams: Promise<{ expired?: string; password?: string }>
}) {
  requireConnectedMode()
  const { expired, password } = await searchParams

  return (
    <main className="mx-auto flex min-h-screen max-w-md items-center px-6 py-12">
      <section className="w-full rounded-xl border bg-card p-6 shadow-sm sm:p-8">
        <h1 className="mb-6 text-2xl font-semibold">Sign in to Ledgerly</h1>
        {password === 'updated' && <p role="status" className="mb-4 text-sm">Password saved. Sign in with your new password.</p>}
        <SignInForm expired={expired === '1'} />
        <Link href="/recover" className="mt-4 inline-block text-sm underline">Forgot your password?</Link>
      </section>
    </main>
  )
}
