import { downloadDocument } from '../../download-response'

export async function GET(_request: Request, { params }: { params: Promise<{ id: string; versionId: string }> }) {
  const { id, versionId } = await params
  return downloadDocument(id, versionId)
}
