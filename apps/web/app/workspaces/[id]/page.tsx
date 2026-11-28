import Link from 'next/link'
import { readWorkspace, roleNames, type WorkspaceEntity } from '@/lib/workspace-session'

function EntityList({ entities }: { entities: WorkspaceEntity[] }) {
  return (
    <ul className="mt-2 divide-y rounded-md border">
      {entities.map((entity) => (
        <li key={entity.id} className="px-4 py-3">
          <p className="break-words font-medium">{entity.name}</p>
          {entity.sites.length > 0 ? (
            <ul aria-label="Sites" className="mt-1 list-inside list-disc text-sm text-muted-foreground">
              {entity.sites.map((site) => <li className="break-words" key={site.id}>{site.name}</li>)}
            </ul>
          ) : (
            <p className="mt-1 text-sm text-muted-foreground">No sites in your scope.</p>
          )}
        </li>
      ))}
    </ul>
  )
}

export default async function WorkspacePage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params
  const workspace = await readWorkspace(id)
  if (!workspace) return <p role="alert">The workspace is temporarily unavailable. Reload to try again.</p>
  const canSeeWork = workspace.roles.some(role =>
    role === 'client_owner' || role === 'client_accountant' || role === 'firm_partner_owner')

  return (
    <section className="rounded-xl border bg-card p-6">
      <Link href="/workspaces" className="text-sm underline">All workspaces</Link>
      <h1 className="mt-4 break-words text-2xl font-semibold">{workspace.name}</h1>
      <p className="mt-1 text-sm text-muted-foreground">{workspace.kind === 'client' ? 'Client workspace' : 'Accounting firm workspace'}</p>
      {canSeeWork && (
        <nav aria-label="Workspace work" className="mt-4 flex flex-wrap gap-4 text-sm font-medium">
          <Link href={`/workspaces/${workspace.id}/work`} className="underline">Dashboard</Link>
          <Link href={`/workspaces/${workspace.id}/work?view=tasks`} className="underline">Tasks</Link>
          <Link href={`/workspaces/${workspace.id}/work?view=calendar`} className="underline">Calendar</Link>
        </nav>
      )}
      {workspace.kind === 'client' && (
        <nav aria-label="Client tools" className="mt-4 flex flex-wrap gap-4 text-sm font-medium">
          <Link href={`/workspaces/${workspace.id}/documents`} className="underline">Documents</Link>
          {workspace.roles.some(role => role === 'client_owner' || role === 'client_admin_it') && (
            <Link href={`/workspaces/${workspace.id}/document-storage`} className="underline">Document storage</Link>
          )}
          {workspace.roles.some(role => role === 'client_owner' || role === 'client_accountant') && (
            <Link href={`/workspaces/${workspace.id}/paye`} className="underline">PAYE periods</Link>
          )}
        </nav>
      )}
      <h2 className="mt-6 font-semibold">Your roles</h2>
      <ul className="mt-2 list-inside list-disc">
        {workspace.roles.map((role) => <li key={role}>{roleNames[role]}</li>)}
      </ul>
      {workspace.kind === 'client' ? (
        <>
          <h2 className="mt-6 font-semibold">Legal entities and sites</h2>
          {workspace.entities.length > 0 ? (
            <EntityList entities={workspace.entities} />
          ) : (
            <p className="mt-2 text-sm text-muted-foreground">No legal entities in your scope.</p>
          )}
        </>
      ) : (
        <>
          <h2 className="mt-6 font-semibold">Assigned client engagements</h2>
          {workspace.engagements.length > 0 ? (
            <ul className="mt-2 space-y-4">
              {workspace.engagements.map((engagement) => (
                <li key={engagement.id} className="rounded-md border p-4">
                  <h3 className="break-words font-medium">{engagement.client_name}</h3>
                  <p className="mt-1 break-words text-sm text-muted-foreground">{engagement.service_scope}</p>
                  <EntityList entities={engagement.entities} />
                  {engagement.can_review_documents && (
                    <Link href={`/workspaces/${workspace.id}/engagements/${engagement.id}/documents`} className="mt-3 inline-block text-sm font-medium underline">
                      Review documents
                    </Link>
                  )}
                </li>
              ))}
            </ul>
          ) : (
            <p className="mt-2 text-sm text-muted-foreground">You have no active client engagement assignments.</p>
          )}
        </>
      )}
    </section>
  )
}
