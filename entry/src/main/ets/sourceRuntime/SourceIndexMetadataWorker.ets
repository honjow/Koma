import { parseCachedIndexEntries, parseMetadataCache, parseIndexEntriesDocument, parseIndexEntry, parseSourceRepositoryMetadata,
  SourceRepositoryMetadata, safeResolveIndexAssetUrl, SourceIndexMetadataCacheDocument, SourceIndexMetadataCacheRecord,
  SourceIndexEntry, SOURCE_INDEX_METADATA_RECORD_LIMIT, SOURCE_INDEX_METADATA_CACHE_LIMIT } from './SourceIndexMetadata'
import { writeAppTextFile } from '../model/AppFileTextPersistence'
import { resolveSourceLocalizedName } from './SourceLocalizedNames'
import { SourcePresentation } from './SourcePresentation'

@Concurrent
export function writeSourceIndexCacheTask(path: string, payload: string): void {
  writeAppTextFile(path, payload)
}

// TaskPool entry points import their shared pure rules; no registry/UI imports.
@Concurrent
export function parseSourceIndexCacheTask(payload: Object, url: string): SourceIndexEntry[] | undefined {
  // The caller needs one subscription. Keep the rest of the parsed cache on
  // this thread so TaskPool does not copy the complete document on every hit.
  return parseMetadataCache(payload, url)[0]?.entries
}

export interface SourceIndexOrderLabel {
  id: string
  name: string
  localizedNames?: Record<string, string>
  presentation?: SourcePresentation
}

@Concurrent
export function orderSourceIndexLabelsTask(entries: SourceIndexOrderLabel[], locale: string): number[] {
  const collator = new Intl.Collator('zh-CN')
  const keys = entries.map((entry: SourceIndexOrderLabel): string =>
    resolveSourceLocalizedName(entry.name, entry.localizedNames, locale, entry.presentation).trim().toLowerCase())
  return entries.map((_entry: SourceIndexOrderLabel, index: number): number => index)
    .sort((left: number, right: number): number => collator.compare(keys[left], keys[right]) ||
      (entries[left].id < entries[right].id ? -1 : (entries[left].id > entries[right].id ? 1 : 0)))
}

@Concurrent
export function encodeSourceIndexCacheTask(previous: Object, recordPayload: string,
  repositoryLimit: number): string {
  const record = JSON.parse(recordPayload) as SourceIndexMetadataCacheRecord
  const records = parseMetadataCache(previous).filter((item: SourceIndexMetadataCacheRecord): boolean => item.url !== record.url)
  records.unshift(record)
  const document: SourceIndexMetadataCacheDocument = { schemaVersion: 1, records: records.slice(0, repositoryLimit) }
  let payload = JSON.stringify(document)
  while (payload.length > SOURCE_INDEX_METADATA_CACHE_LIMIT && document.records.length > 1) {
    document.records.pop()
    payload = JSON.stringify(document)
  }
  return payload
}

@Concurrent
export function parseSourceIndexDocumentTask(body: string, indexUrl: string): SourceIndexMetadataParseResult {
  let parsed: Object[]
  let metadata: SourceRepositoryMetadata | undefined
  try {
    const raw = JSON.parse(body) as Object
    const document = parseIndexEntriesDocument(raw)
    metadata = parseSourceRepositoryMetadata(raw)
    if (document === undefined) return { ok: false, reasonCode: 'invalid_index_format', entries: [] }
    parsed = document
  } catch (_error) { return { ok: false, reasonCode: 'invalid_json', entries: [] } }
  const entries: SourceIndexEntry[] = []
  for (const value of parsed) {
    const entry = parseIndexEntry(value)
    if (entry === undefined) continue
    if (entry.icon.trim().length === 0) return { ok: false, reasonCode: 'missing_icon', entries: [] }
    if (safeResolveIndexAssetUrl(indexUrl, entry.icon).length === 0) return { ok: false, reasonCode: 'invalid_icon', entries: [] }
    entries.push(entry)
  }
  // The display result crosses to the UI once. Keep the optional cache
  // projection as text so saving it never clones the entry tree on the UI.
  let cacheRecord: string | undefined
  try {
    const cacheEntries = parseCachedIndexEntries(entries as Object[], indexUrl)
    if (cacheEntries !== undefined) {
      const record: SourceIndexMetadataCacheRecord = { url: indexUrl, entries: cacheEntries }
      const payload = JSON.stringify(record)
      if (payload.length <= SOURCE_INDEX_METADATA_RECORD_LIMIT) cacheRecord = payload
    }
  } catch (_error) {
    // An optional cache failure must still publish the successful catalog.
  }
  return { ok: true, entries, metadata, cacheRecord }
}

export interface SourceIndexMetadataParseResult {
  ok: boolean
  reasonCode?: string
  entries: SourceIndexEntry[]
  metadata?: SourceRepositoryMetadata
  cacheRecord?: string
}
