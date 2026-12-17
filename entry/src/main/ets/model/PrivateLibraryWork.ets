import { AppStrings } from '../i18n/AppStrings'
import { Comic, ComicSourceKind } from './ComicModels'
import { isPrivateLibraryComic, showLibraryComic } from './LibraryPrivacyVisibility'
import { LibraryStore } from './LibraryStore'
import { buildWebDavUrl, WebDavRoot } from '../remote/WebDavClient'
import { webDavResourceHash } from './WebDavNames'
import { PRIVATE_HISTORY_COVER } from './CoverImageCacheService'
import { footprintParent, FootprintWork, PRIVATE_FOOTPRINT_PREFIX } from './FootprintTimeline'
import { copyRemoteReadHistoryEntry, RemoteHistoryKind, RemoteReadHistoryEntry, validRemoteHistorySegments, webDavHistoryDirectory, webDavHistoryParent } from './RemoteReaderSession'

// Before single-image histories stored their parent, the only stable key
// identified the file. A server's displayname can differ from its filename.
// Accept a name, cover or page only if it reconstructs that exact file ID.
function legacyImageInAlbum(entry: RemoteReadHistoryEntry, album: Comic, library: LibraryStore): boolean {
  const matches = (leaf: string): boolean => validRemoteHistorySegments([leaf]) &&
    entry.comicId === 'webdav:' + entry.serverId + ':comic:image:' + webDavResourceHash(buildWebDavUrl(album.sourcePath, [leaf]))
  if (matches(entry.title) || (entry.chapterTitle && entry.chapterTitle !== entry.title && matches(entry.chapterTitle))) {
    return true
  }
  // Resolve the child against the configured origin. A DAV href may have
  // different host case, an explicit default port or a signed query.
  const root = new WebDavRoot(album.sourcePath)
  const matchesUri = (uri: string): boolean => {
    const relative = root.relativeSegments(uri)
    return relative?.length === 1 && matches(relative[0])
  }
  if (album.coverUri && matchesUri(album.coverUri)) return true
  for (const chapter of library.getComic(album.id)?.chapters ?? []) {
    for (const page of chapter.pages) {
      if (matchesUri(page.uri)) return true
    }
  }
  return false
}

// Visibility guard only. A library update replaces the page list and a
// WebDAV root prefix can change without changing the server ID. If an old
// alias has lost all file evidence, keep a possible locked album protected
// from display, navigation and erasure. Never persist that inference.
export function privateHistoryAlbum(entry: RemoteReadHistoryEntry | undefined, library: LibraryStore,
  privateIds: Set<string>, unlocked: string = ''): string | undefined {
  if (entry?.kind !== 'webdav') return undefined
  if (entry.resourceId !== 'image') return webDavHistoryParent(entry)
  if (!privateIds.size || !entry.comicId.startsWith('webdav:' + entry.serverId + ':comic:image:')) return undefined
  const suffix = (entry.pathSegments ?? []).map((segment: string): string => encodeURIComponent(segment)).join('/')
  const candidates = library.listComicSummariesByKind([ComicSourceKind.WEBDAV_REMOTE]).filter((album: Comic): boolean =>
    album.remoteServerId === entry.serverId && (!suffix || album.sourcePath.endsWith('/' + suffix)))
  const protectedAlbums = candidates.filter((album: Comic): boolean => isPrivateLibraryComic(album, privateIds))
  if (!protectedAlbums.length) return undefined
  for (const album of protectedAlbums) {
    if (legacyImageInAlbum(entry, album, library)) return album.id
  }
  // A public album under another root can have the same relative path.
  if (candidates.some((album: Comic): boolean =>
    !isPrivateLibraryComic(album, privateIds) && legacyImageInAlbum(entry, album, library))) return undefined
  return protectedAlbums.find((album: Comic): boolean => !showLibraryComic(album, privateIds, unlocked))?.id
}

export function privateLibraryName(kind?: ComicSourceKind): string {
  switch (kind) {
    case ComicSourceKind.KOMGA_REMOTE: return AppStrings.get('route_komga_title')
    case ComicSourceKind.KAVITA_REMOTE: return AppStrings.get('route_kavita_title')
    case ComicSourceKind.SUWAYOMI_REMOTE: return AppStrings.get('route_suwayomi_title')
    case ComicSourceKind.OPDS_REMOTE: return AppStrings.get('route_opds_title')
    case ComicSourceKind.WEBDAV_REMOTE: return AppStrings.get('route_webdav_title')
    default: return ''
  }
}

function sourceKind(kind: string): ComicSourceKind | undefined {
  switch (kind) {
    case 'komga': return ComicSourceKind.KOMGA_REMOTE
    case 'kavita': return ComicSourceKind.KAVITA_REMOTE
    case 'suwayomi': return ComicSourceKind.SUWAYOMI_REMOTE
    case 'opds': return ComicSourceKind.OPDS_REMOTE
    case 'webdav': return ComicSourceKind.WEBDAV_REMOTE
    default: return undefined
  }
}

export interface PrivateWorkCover {
  sourceKind: ComicSourceKind
  remoteServerId: string
  sourceImageId: string
  coverUri: string
}

// Never put a signed image URL in either timeline. The catalogue thumbnail
// or the local artwork reference is resolved under the original server ID.
export function privateWorkCover(kind: RemoteHistoryKind, serverId: string, resourceId: string,
  comicId: string): PrivateWorkCover {
  const coverUri = kind === 'suwayomi' ? 'api/v1/manga/' + resourceId + '/thumbnail' :
    kind === 'komga' ? 'api/v1/series/' + encodeURIComponent(resourceId) + '/thumbnail' : PRIVATE_HISTORY_COVER
  const sourceImageId = kind === 'komga' ? 'series:' + resourceId :
    kind === 'kavita' || kind === 'suwayomi' ? resourceId : comicId
  return { sourceKind: sourceKind(kind)!, remoteServerId: serverId, sourceImageId, coverUri }
}

interface PrivateWorkId {
  kind: RemoteHistoryKind
  serverId: string
  resourceId: string
}

// Koma owns the prefix and the random server ID. Do not split a Komga
// series identifier on punctuation or guess a work by its display name.
function privateId(comicId: string): PrivateWorkId | undefined {
  const match = /^(komga|kavita|suwayomi|opds|webdav):([^:]+):(series|manga|comic):(.+)$/.exec(comicId)
  if (!match) return undefined
  const kind = match[1] as RemoteHistoryKind
  const section = kind === 'suwayomi' ? 'manga' : kind === 'komga' || kind === 'kavita' ? 'series' : 'comic'
  if (match[3] !== section) return undefined
  if ((kind === 'kavita' || kind === 'suwayomi') &&
    (!/^[1-9][0-9]*$/.test(match[4]) || !Number.isSafeInteger(Number(match[4])))) return undefined
  return { kind, serverId: match[2], resourceId: match[4] }
}

// Only store the extra information a detail needs after history removal.
// Paths are relative segments or an already checked OPDS feed/search
// locator. The actual server endpoint, image URLs and login stay outside.
export interface PrivateWorkLocation {
  libraryId?: number
  pathSegments?: string[]
  directoryKey?: string
  publication?: RemoteReadHistoryEntry
}

export function privateFootprint(comicId: string, title: string, location?: PrivateWorkLocation): FootprintWork | undefined {
  const id = privateId(comicId)
  if (!id || !title.trim()) return undefined
  const locator: PrivateWorkLocation = {}
  if (id.kind === 'kavita' && location?.libraryId !== undefined && Number.isSafeInteger(location.libraryId) &&
    location.libraryId > 0) locator.libraryId = location.libraryId
  if (id.kind === 'webdav' && location?.pathSegments && validRemoteHistorySegments(location.pathSegments) &&
    location.directoryKey && /^[0-9a-f]{8}$/.test(location.directoryKey)) {
    locator.pathSegments = location.pathSegments
    locator.directoryKey = location.directoryKey
  }
  if (id.kind === 'opds' && location?.publication) {
    const entry = copyRemoteReadHistoryEntry(location.publication)
    if (entry?.kind === 'opds' && entry.comicId === comicId && entry.serverId === id.serverId) locator.publication = entry
  }
  const album = id.kind === 'webdav' && id.resourceId.startsWith('image:') && locator.directoryKey ?
    'webdav:' + id.serverId + ':comic:' + locator.directoryKey + '\n' : ''
  return { comicId, title, sourceId: PRIVATE_FOOTPRINT_PREFIX + id.kind, mangaId: album + JSON.stringify(locator),
    sourceName: privateLibraryName(sourceKind(id.kind)), coverUri: '' }
}

export function privateReaderFootprint(entry: RemoteReadHistoryEntry): FootprintWork | undefined {
  return privateFootprint(entry.comicId, entry.title, { libraryId: entry.libraryId, pathSegments: entry.pathSegments,
    directoryKey: webDavHistoryDirectory(entry), publication: entry.kind === 'opds' ? entry : undefined })
}

export function privateFootprintCover(work: FootprintWork): PrivateWorkCover | undefined {
  if (!work.sourceId.startsWith(PRIVATE_FOOTPRINT_PREFIX)) return undefined
  const id = privateId(work.comicId)
  if (!id || work.sourceId !== PRIVATE_FOOTPRINT_PREFIX + id.kind) return undefined
  return privateWorkCover(id.kind, id.serverId, id.resourceId, work.comicId)
}

export interface PrivateFootprintTarget extends PrivateWorkId, PrivateWorkLocation {}

// Revalidate before routing. A stale event cannot turn its local locator
// into a source-runtime request or resume a different server's work.
export function privateFootprintTarget(work: FootprintWork): PrivateFootprintTarget | undefined {
  const id = privateId(work.comicId)
  if (!id || work.sourceId !== PRIVATE_FOOTPRINT_PREFIX + id.kind) return undefined
  try {
    const parent = footprintParent(work)
    const value = JSON.parse(parent ? work.mangaId.slice(parent.length + 1) : work.mangaId) as PrivateWorkLocation
    const target: PrivateFootprintTarget = { kind: id.kind, serverId: id.serverId, resourceId: id.resourceId }
    if (id.kind === 'webdav') {
      if (!Array.isArray(value.pathSegments) || !validRemoteHistorySegments(value.pathSegments) ||
        typeof value.directoryKey !== 'string' || !/^[0-9a-f]{8}$/.test(value.directoryKey) ||
        (id.resourceId !== value.directoryKey && !/^image:[0-9a-f]{8}$/.test(id.resourceId))) return undefined
      if (id.resourceId.startsWith('image:') && parent !== 'webdav:' + id.serverId + ':comic:' + value.directoryKey) return undefined
      target.pathSegments = value.pathSegments
      target.directoryKey = value.directoryKey
    } else if (id.kind === 'opds') {
      const entry = value.publication ? copyRemoteReadHistoryEntry(value.publication) : undefined
      if (entry?.kind !== 'opds' || entry.serverId !== id.serverId || entry.comicId !== work.comicId) return undefined
      target.publication = entry
    } else if (id.kind === 'kavita' && value.libraryId !== undefined) {
      if (!Number.isSafeInteger(value.libraryId) || value.libraryId <= 0) return undefined
      target.libraryId = value.libraryId
    }
    return target
  } catch (_error) {
    return undefined
  }
}
