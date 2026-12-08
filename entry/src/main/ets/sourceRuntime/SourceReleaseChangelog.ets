import { taskpool, util } from '@kit.ArkTS'
import { http } from '@kit.NetworkKit'
import { computeSourcePackageSha256 } from './SourcePackageHashWorker'
import { isSourceChangelogVersion, safeResolveIndexRelativeUrl, SourceIndexChangelog } from './SourceIndexMetadata'

const SOURCE_CHANGELOG_MAX_BYTES: number = 1024 * 1024
const SOURCE_CHANGELOG_CACHED_DOCUMENTS: number = 4

export interface SourceReleaseNote {
  version: string
  changes: string[]
}

function sourceVersionOrder(left: string, right: string): number {
  const a = left.split('.').map((value: string): number => Number(value))
  const b = right.split('.').map((value: string): number => Number(value))
  return a[0] - b[0] || a[1] - b[1] || a[2] - b[2]
}

export function hasSourceReleaseNotes(ref: SourceIndexChangelog, targetVersion: string): boolean {
  return isSourceChangelogVersion(targetVersion) && sourceVersionOrder(ref.latestVersion, targetVersion) <= 0
}

function sourceLogRecords(raw: Object | undefined): Record<string, Object> | undefined {
  if (raw === undefined || raw === null || typeof raw !== 'object' || Array.isArray(raw)) return undefined
  return raw as Record<string, Object>
}

@Concurrent
export function parseSourceReleaseNotesTask(bytes: Uint8Array): Record<string, Object> {
  const raw = JSON.parse(util.TextDecoder.create('utf-8', { fatal: true }).decodeToString(bytes)) as Object
  if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) throw new Error('source_changelog_format')
  const document = raw as Record<string, Object>
  const sources = document['sources']
  if (document['schemaVersion'] !== 1 || sources === undefined || sources === null ||
    typeof sources !== 'object' || Array.isArray(sources)) throw new Error('source_changelog_format')
  return sources as Record<string, Object>
}

export function selectSourceReleaseNotes(sources: Record<string, Object>, sourceId: string,
  targetVersion: string): SourceReleaseNote[] {
  const raw = sources[sourceId]
  if (!Array.isArray(raw)) return []
  const notes: SourceReleaseNote[] = []
  const seen = new Set<string>()
  for (const value of raw as Object[]) {
    const row = sourceLogRecords(value)
    const version = row?.['version']
    const changes = row?.['changes']
    if (typeof version !== 'string' || !isSourceChangelogVersion(version) || !Array.isArray(changes) ||
      seen.has(version) || sourceVersionOrder(version, targetVersion) > 0) continue
    const lines = (changes as Object[]).filter((line: Object): boolean =>
      typeof line === 'string' && line.length > 0 && line.length <= 500 &&
      line === line.trim() && !/[\u0000-\u001F\u007F]/.test(line)) as string[]
    if (lines.length > 0) {
      seen.add(version)
      notes.push({ version, changes: lines })
    }
  }
  return notes.sort((left: SourceReleaseNote, right: SourceReleaseNote): number => sourceVersionOrder(right.version, left.version))
}

// Keep shared documents by resolved subscription route and immutable checksum.
// An update of one source never reuses a different subscription's release notes.
const documents: Map<string, Record<string, Object>> = new Map()
const pendingDocuments: Map<string, Promise<Record<string, Object>>> = new Map()

function sourceChangelogDocumentKey(url: string, ref: SourceIndexChangelog): string {
  return url + '\n' + ref.sha256
}

export function cachedSourceReleaseNotes(indexUrl: string, sourceId: string, ref: SourceIndexChangelog,
  targetVersion: string): SourceReleaseNote[] | undefined {
  const url = safeResolveIndexRelativeUrl(indexUrl, ref.path, '.json')
  const document = documents.get(sourceChangelogDocumentKey(url, ref))
  return document === undefined ? undefined : selectSourceReleaseNotes(document, sourceId, targetVersion)
}

/** @throws 下载、校验或释放请求失败时向更新日志流程传播，不缓存失败结果。 */
async function downloadSourceReleaseNotes(url: string, sha256: string): Promise<Record<string, Object>> {
  const request = http.createHttp()
  try {
    const response = await request.request(url, {
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.ARRAY_BUFFER,
      maxLimit: SOURCE_CHANGELOG_MAX_BYTES,
      connectTimeout: 10000,
      readTimeout: 15000,
    })
    if (response.responseCode !== 200 || !(response.result instanceof ArrayBuffer) ||
      response.result.byteLength === 0 || response.result.byteLength > SOURCE_CHANGELOG_MAX_BYTES) {
      throw new Error('source_changelog_response')
    }
    const bytes = new Uint8Array(response.result)
    // TaskPool transfers the input buffer. Keep the original bytes for parsing
    // after the hash worker has verified an identical copy.
    const digest = await taskpool.execute(computeSourcePackageSha256, bytes.slice()) as string
    if (digest !== sha256) throw new Error('source_changelog_checksum')
    return await taskpool.execute(parseSourceReleaseNotesTask, bytes) as Record<string, Object>
  } finally {
    request.destroy()
  }
}

/** @throws 更新日志地址、下载或校验失败时向更新日志界面传播。 */
export async function loadSourceReleaseNotes(indexUrl: string, sourceId: string, ref: SourceIndexChangelog,
  targetVersion: string): Promise<SourceReleaseNote[]> {
  if (!hasSourceReleaseNotes(ref, targetVersion)) return []
  const url = safeResolveIndexRelativeUrl(indexUrl, ref.path, '.json')
  if (url.length === 0) throw new Error('source_changelog_url')
  const key = sourceChangelogDocumentKey(url, ref)
  const cached = documents.get(key)
  if (cached !== undefined) return selectSourceReleaseNotes(cached, sourceId, targetVersion)
  let pending = pendingDocuments.get(key)
  if (pending === undefined) {
    pending = fetchSourceChangelogDocument(key, url, ref.sha256)
    pendingDocuments.set(key, pending)
  }
  return selectSourceReleaseNotes(await pending, sourceId, targetVersion)
}

/** @throws 更新日志下载或校验失败时向调用方传播，并移除待处理请求。 */
async function fetchSourceChangelogDocument(key: string, url: string, sha256: string): Promise<Record<string, Object>> {
  try {
    const document = await downloadSourceReleaseNotes(url, sha256)
    if (documents.size >= SOURCE_CHANGELOG_CACHED_DOCUMENTS) {
      documents.delete(Array.from(documents.keys())[0])
    }
    documents.set(key, document)
    return document
  } finally {
    pendingDocuments.delete(key)
  }
}
