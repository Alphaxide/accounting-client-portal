import { downloadDocument } from '../../../../../documents/download-response'

export async function GET(_request: Request, { params }: { params: Promise<{ id: string; engagementId: string; versionId: string }> }) {
  const { id, engagementId, versionId } = await params
  return downloadDocument(id, versionId, engagementId)
}
