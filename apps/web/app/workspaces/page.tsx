import Link from 'next/link'
import { fetchLedgerlyApi, readWorkspaces, roleNames } from '@/lib/workspace-session'

export default async function WorkspacesPage() {
  const [workspaces, adminResponse] = await Promise.all([readWorkspaces(), fetchLedgerlyApi('/access-admin/status')])
  const canAdminister = adminResponse?.ok && await adminResponse.json() === true

  return (
    <section>
      <h1 className="mb-5 text-2xl font-semibold">Choose a workspace</h1>
      {canAdminister && (
        <Link href="/workspaces/access-admin" className="mb-5 block rounded-xl border bg-card p-4 font-semibold underline">
          Access administration
        </Link>
      )}
      {workspaces === null ? (
        <p role="alert">Workspaces are temporarily unavailable. Reload to try again.</p>
      ) : workspaces.length === 0 ? (
        <p>{canAdminister ? 'There are no client or firm workspaces assigned to your account.' : 'You have no active workspace memberships. Contact your workspace administrator for access.'}</p>
      ) : (
        <ul className="grid gap-3 sm:grid-cols-2">
          {workspaces.map(({ id, name, kind, roles }) => (
            <li key={id}>
              <Link href={`/workspaces/${id}`} className="block rounded-xl border bg-card p-4 hover:border-primary">
                <span className="block text-sm text-muted-foreground">{kind === 'client' ? 'Client' : 'Accounting firm'}</span>
                <span className="block break-words text-lg font-semibold">{name}</span>
                <span className="block text-sm text-muted-foreground">{roles.map((role) => roleNames[role]).join(', ')}</span>
              </Link>
            </li>
          ))}
        </ul>
      )}
    </section>
  )
}
