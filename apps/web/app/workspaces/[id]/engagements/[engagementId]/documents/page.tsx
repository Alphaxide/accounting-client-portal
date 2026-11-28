import { WorkspaceDocuments, type SearchParams } from '../../../documents/workspace-documents'

export default async function EngagementDocumentsPage({ params, searchParams }: {
  params: Promise<{ id: string; engagementId: string }>
  searchParams: Promise<SearchParams>
}) {
  const { id, engagementId } = await params
  return <WorkspaceDocuments id={id} engagementId={engagementId} searchParams={searchParams} />
}
