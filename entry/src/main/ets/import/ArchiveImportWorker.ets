import { ArchiveImportRequest, ArchiveImportResult, buildComicFromArchive } from './ArchiveImportService'

@Concurrent
export function buildArchiveImportTask(request: ArchiveImportRequest): ArchiveImportResult {
  return buildComicFromArchive(request)
}
