import Link from 'next/link'
import { requireConnectedMode } from '@/lib/workspace-session'
import { signOut } from '../sign-in/actions'

export default function WorkspaceLayout({ children }: { children: React.ReactNode }) {
  requireConnectedMode()

  return (
    <main className="mx-auto min-h-screen max-w-3xl px-6 py-8 sm:py-12">
      <header className="mb-8 flex items-center justify-between gap-4">
        <nav aria-label="Workspace navigation" className="flex flex-wrap items-baseline gap-x-4 gap-y-1">
          <Link href="/workspaces" className="text-xl font-semibold">Ledgerly</Link>
          <Link href="/workspaces/obligations" className="text-sm underline">Obligation library</Link>
        </nav>
        <form action={signOut}>
          <button className="rounded-lg border bg-card px-3 py-2 text-sm font-medium" type="submit">Sign out</button>
        </form>
      </header>
      {children}
    </main>
  )
}
