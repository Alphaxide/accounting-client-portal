import { WorkspaceDocuments, type SearchParams } from './workspace-documents'

export default async function DocumentsPage({ params, searchParams }: {
  params: Promise<{ id: string }>
  searchParams: Promise<SearchParams>
}) {
  const { id } = await params
  return <WorkspaceDocuments id={id} searchParams={searchParams} />
}
