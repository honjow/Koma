import { fileIo as fs } from '@kit.CoreFileKit'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { SourceRuntimeRegistryEntry } from '../sourceRuntime/SourceRuntimeRegistry'
import { writeAppTextFile } from './AppFileTextPersistence'
import { Comic } from './ComicModels'
import { MangaStatus } from './MangaDetailModels'
import { SourceMangaDetailResponse } from './SourceMangaDetailRequest'

export const LIBRARY_SEPARATE_PUBLICATION_REUSE_MS: number = 24 * 60 * 60 * 1000
export const LIBRARY_PUBLICATION_CACHE_LIMIT: number = 4096

const CACHE_RELATIVE_DIR: string = 'source-runtime'
const CACHE_FILE_NAME: string = 'library-publication-status.v1.json'
const CACHE_SCHEMA_VERSION: number = 1

export interface LibrarySourceDetailCapability {
  sourceVersion: string
  providesChapterContext: boolean
  updatedAt: number
}

export interface LibraryPublicationStatusEntry {
  sourceId: string
  sourceVersion: string
  mangaId: string
  mangaUrl: string
  settingsRevision: string
  status: MangaStatus
  checkedAt: number
}

interface PersistedLibraryPublicationStatusCache {
  schemaVersion: number
  capabilities: Record<string, LibrarySourceDetailCapability>
  entries: Record<string, LibraryPublicationStatusEntry>
}

const sharedCaches: Map<string, LibraryPublicationStatusCache> = new Map<string, LibraryPublicationStatusCache>()

function sourceVersionKey(entry: SourceRuntimeRegistryEntry): string {
  return entry.manifestVersion ?? ''
}

function isConfirmedStatus(status: string | undefined): boolean {
  return status !== undefined && status.length > 0 && status !== MangaStatus.UNKNOWN
}

function isValidCapability(value: Object | undefined): boolean {
  if (value === undefined || value === null || typeof value !== 'object' || Array.isArray(value)) return false
  const record = value as LibrarySourceDetailCapability
  return typeof record.sourceVersion === 'string' &&
    typeof record.providesChapterContext === 'boolean' &&
    typeof record.updatedAt === 'number' && Number.isFinite(record.updatedAt)
}

function isValidEntry(value: Object | undefined): boolean {
  if (value === undefined || value === null || typeof value !== 'object' || Array.isArray(value)) return false
  const record = value as LibraryPublicationStatusEntry
  return typeof record.sourceId === 'string' && record.sourceId.length > 0 &&
    typeof record.sourceVersion === 'string' &&
    typeof record.mangaId === 'string' && record.mangaId.length > 0 &&
    typeof record.mangaUrl === 'string' &&
    typeof record.settingsRevision === 'string' &&
    typeof record.status === 'string' && record.status.length > 0 && record.status !== MangaStatus.UNKNOWN &&
    typeof record.checkedAt === 'number' && Number.isFinite(record.checkedAt)
}

export class LibraryPublicationStatusCache {
  private filesDir: string
  private loaded: boolean = false
  private dirty: boolean = false
  private capabilities: Map<string, LibrarySourceDetailCapability> = new Map<string, LibrarySourceDetailCapability>()
  private entries: Map<string, LibraryPublicationStatusEntry> = new Map<string, LibraryPublicationStatusEntry>()

  constructor(filesDir: string = '') {
    this.filesDir = filesDir
  }

  private cacheFilePath(): string {
    return `${this.filesDir}/${CACHE_RELATIVE_DIR}/${CACHE_FILE_NAME}`
  }

  private ensureLoaded(): void {
    if (this.loaded) return
    this.loaded = true
    if (this.filesDir.length === 0) return
    const filePath = this.cacheFilePath()
    try {
      if (!fs.accessSync(filePath)) return
      const raw = fs.readTextSync(filePath)
      if (raw.length === 0) return
      const parsed = JSON.parse(raw) as PersistedLibraryPublicationStatusCache
      if (parsed === null || typeof parsed !== 'object' || parsed.schemaVersion !== CACHE_SCHEMA_VERSION) return
      if (parsed.capabilities !== undefined && parsed.capabilities !== null && typeof parsed.capabilities === 'object') {
        const capKeys = Object.keys(parsed.capabilities)
        for (let index = 0; index < capKeys.length; index += 1) {
          const key = capKeys[index]
          const value = parsed.capabilities[key]
          if (key.length > 0 && isValidCapability(value as Object)) {
            this.capabilities.set(key, {
              sourceVersion: value.sourceVersion,
              providesChapterContext: value.providesChapterContext,
              updatedAt: value.updatedAt,
            })
          }
        }
      }
      if (parsed.entries !== undefined && parsed.entries !== null && typeof parsed.entries === 'object') {
        const entryKeys = Object.keys(parsed.entries)
        for (let index = 0; index < entryKeys.length; index += 1) {
          const key = entryKeys[index]
          const value = parsed.entries[key]
          if (key.length > 0 && isValidEntry(value as Object)) {
            this.entries.set(key, {
              sourceId: value.sourceId,
              sourceVersion: value.sourceVersion,
              mangaId: value.mangaId,
              mangaUrl: value.mangaUrl,
              settingsRevision: value.settingsRevision,
              status: value.status,
              checkedAt: value.checkedAt,
            })
          }
        }
      }
    } catch (_error) {
      DiagnosticLogger.warn('library_update', 'publication_cache_read_failed', 'reason=ignored')
    }
  }

  canSkipDetail(
    entry: SourceRuntimeRegistryEntry,
    comic: Comic,
    mangaId: string,
    settingsRevision: string,
    refreshWorkInfo: boolean,
    now: number = Date.now(),
  ): boolean {
    if (refreshWorkInfo || entry.authentication !== undefined) return false
    this.ensureLoaded()
    const version = sourceVersionKey(entry)
    const capability = this.capabilities.get(entry.sourceId)
    if (capability === undefined || capability.sourceVersion !== version || capability.providesChapterContext) {
      return false
    }
    const comicStatus = comic.sourceMetadata?.status
    if (!isConfirmedStatus(comicStatus)) return false
    const cached = this.entries.get(comic.id)
    if (cached === undefined) return false
    if (cached.sourceId !== entry.sourceId ||
      cached.sourceVersion !== version ||
      cached.mangaId !== mangaId ||
      cached.mangaUrl !== comic.sourcePath ||
      cached.settingsRevision !== settingsRevision ||
      cached.status !== comicStatus) {
      return false
    }
    const age = now - cached.checkedAt
    return age >= 0 && age < LIBRARY_SEPARATE_PUBLICATION_REUSE_MS
  }

  recordDetailResult(
    entry: SourceRuntimeRegistryEntry,
    comic: Comic,
    mangaId: string,
    settingsRevision: string,
    work: SourceMangaDetailResponse,
    now: number = Date.now(),
  ): void {
    this.ensureLoaded()
    const version = sourceVersionKey(entry)
    const providesChapterContext = work.chapterContext !== undefined
    const previousCap = this.capabilities.get(entry.sourceId)
    if (previousCap === undefined ||
      previousCap.sourceVersion !== version ||
      previousCap.providesChapterContext !== providesChapterContext) {
      this.capabilities.set(entry.sourceId, {
        sourceVersion: version,
        providesChapterContext,
        updatedAt: now,
      })
      this.dirty = true
    }
    const status = work.detail.status
    if (entry.authentication !== undefined || status === undefined || status === MangaStatus.UNKNOWN) return
    this.entries.delete(comic.id)
    if (this.entries.size >= LIBRARY_PUBLICATION_CACHE_LIMIT) {
      const oldest = this.entries.keys().next()
      if (!oldest.done) this.entries.delete(oldest.value)
    }
    this.entries.set(comic.id, {
      sourceId: entry.sourceId,
      sourceVersion: version,
      mangaId,
      mangaUrl: comic.sourcePath,
      settingsRevision,
      status,
      checkedAt: now,
    })
    this.dirty = true
  }

  flush(): void {
    if (!this.dirty || this.filesDir.length === 0) return
    this.dirty = false
    try {
      const directory = `${this.filesDir}/${CACHE_RELATIVE_DIR}`
      if (!fs.accessSync(directory)) fs.mkdirSync(directory)
      const capabilities: Record<string, LibrarySourceDetailCapability> = {}
      this.capabilities.forEach((value: LibrarySourceDetailCapability, key: string): void => {
        capabilities[key] = value
      })
      const entries: Record<string, LibraryPublicationStatusEntry> = {}
      this.entries.forEach((value: LibraryPublicationStatusEntry, key: string): void => {
        entries[key] = value
      })
      const payload: PersistedLibraryPublicationStatusCache = {
        schemaVersion: CACHE_SCHEMA_VERSION,
        capabilities,
        entries,
      }
      writeAppTextFile(this.cacheFilePath(), JSON.stringify(payload))
    } catch (_error) {
      this.dirty = true
      DiagnosticLogger.warn('library_update', 'publication_cache_write_failed', 'reason=ignored')
    }
  }
}

export function sharedLibraryPublicationStatusCache(filesDir?: string): LibraryPublicationStatusCache {
  if (filesDir === undefined || filesDir.length === 0) return new LibraryPublicationStatusCache('')
  const existing = sharedCaches.get(filesDir)
  if (existing !== undefined) return existing
  const created = new LibraryPublicationStatusCache(filesDir)
  sharedCaches.set(filesDir, created)
  return created
}

export function resetLibraryPublicationStatusCacheForTests(): void {
  sharedCaches.clear()
}
