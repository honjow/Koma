import { privateLibraryHttpUrl } from '../remote/PrivateLibraryRequest'
import { util, url } from '@kit.ArkTS'
import { sha256Hex } from '../Sha256'

export type RemoteHistoryKind = 'komga' | 'kavita' | 'suwayomi' | 'webdav' | 'opds'

/** Catalog identity only; progress, images and credentials keep their own owners. */
export interface RemoteReadHistoryEntry {
  kind: RemoteHistoryKind
  comicId: string
  chapterId: string
  serverId: string
  resourceId: string
  title: string
  chapterTitle?: string
  libraryId?: number
  pathSegments?: string[]
  opdsRootFeed?: boolean
  opdsFeedPath?: string
  opdsSearchQuery?: string
  opdsNavigation?: string[]
}

export interface OpdsHistoryLocator {
  opdsRootFeed?: boolean
  opdsFeedPath?: string
  opdsSearchQuery?: string
  opdsNavigation?: string[]
}

export function validRemoteHistorySegments(segments: string[]): boolean {
  return segments.every((segment: string): boolean => typeof segment === 'string' &&
    segment.length > 0 && segment !== '.' && segment !== '..' && !/[\/\\\u0000-\u001f\u007f]/.test(segment))
}

// A folder's work id already identifies its directory. A single image
// uses its file for the work id and its parent for the history locator.
// For legacy "image" privacy checks see privateHistoryAlbum.
export function webDavHistoryDirectory(entry: RemoteReadHistoryEntry): string | undefined {
  if (entry.kind !== 'webdav') return undefined
  const key = entry.resourceId.startsWith('image:') ? entry.resourceId.slice(6) :
    entry.comicId.slice(('webdav:' + entry.serverId + ':comic:').length)
  return /^[0-9a-f]{8}$/.test(key) ? key : undefined
}

export function webDavHistoryParent(entry?: RemoteReadHistoryEntry): string | undefined {
  if (entry?.kind !== 'webdav' || !entry.comicId.startsWith('webdav:' + entry.serverId + ':comic:image:')) return undefined
  const key = webDavHistoryDirectory(entry)
  return key ? 'webdav:' + entry.serverId + ':comic:' + key : undefined
}

function validOpdsHistoryPath(path: string): boolean {
  // Komga's "Latest books" uses ?page=1 for its second page. Retain only a
  // single numeric page selector, never a signed query, login or fragment.
  if (!path.startsWith('/') || path.startsWith('//') || /[#\\\u0000-\u001f\u007f]/.test(path)) return false
  const query = path.indexOf('?')
  if (query >= 0 && !/^\?page=[0-9]{1,10}$/.test(path.slice(query))) return false
  try {
    const pathname = query < 0 ? path : path.slice(0, query)
    return pathname.split('/').filter((segment: string): boolean => segment.length > 0)
      .every((segment: string): boolean => validRemoteHistorySegments([decodeURIComponent(segment)]))
  } catch (_error) {
    return false
  }
}

function text(value: string | undefined): string {
  return typeof value === 'string' ? value.trim() : ''
}

export function copyRemoteReadHistoryEntry(entry: RemoteReadHistoryEntry): RemoteReadHistoryEntry | undefined {
  if (entry === undefined || entry === null) return undefined
  if (entry.kind !== 'komga' && entry.kind !== 'kavita' && entry.kind !== 'suwayomi' && entry.kind !== 'webdav' && entry.kind !== 'opds') return undefined
  const comicId = text(entry.comicId)
  const chapterId = text(entry.chapterId)
  const serverId = text(entry.serverId)
  const resourceId = text(entry.resourceId)
  const title = text(entry.title)
  if (serverId.length === 0 || resourceId.length === 0 || title.length === 0 ||
    !comicId.startsWith(`${entry.kind}:${serverId}:`) || !chapterId.startsWith(`${entry.kind}:${serverId}:`)) return undefined
  const copied: RemoteReadHistoryEntry = { kind: entry.kind, comicId, chapterId, serverId, resourceId, title }
  const chapterTitle = text(entry.chapterTitle)
  if (chapterTitle.length > 0) copied.chapterTitle = chapterTitle
  if (entry.kind === 'suwayomi' && (!/^[1-9][0-9]*$/.test(resourceId) ||
    comicId !== `suwayomi:${serverId}:manga:${resourceId}` ||
    !chapterId.startsWith(`suwayomi:${serverId}:chapter:`) || !/^[1-9][0-9]*$/.test(chapterId.split(':').pop() ?? ''))) return undefined
  if (entry.kind === 'kavita') {
    if (!Number.isInteger(entry.libraryId) || (entry.libraryId ?? 0) <= 0 || !/^[1-9][0-9]*$/.test(resourceId)) return undefined
    copied.libraryId = entry.libraryId
  } else if (entry.kind === 'webdav') {
    if (!Array.isArray(entry.pathSegments) || !validRemoteHistorySegments(entry.pathSegments)) return undefined
    copied.pathSegments = entry.pathSegments.slice()
  } else if (entry.kind === 'opds') {
    if (!/^[0-9a-f]{64}$/.test(resourceId)) return undefined
    if (entry.opdsNavigation !== undefined) {
      if (entry.opdsRootFeed !== undefined || entry.opdsFeedPath !== undefined || entry.opdsSearchQuery !== undefined ||
        !Array.isArray(entry.opdsNavigation) || !entry.opdsNavigation.length ||
        !entry.opdsNavigation.every((step: string): boolean =>
          typeof step === 'string' && (step === 'next' || /^[0-9a-f]{64}$/.test(step)))) return undefined
      copied.opdsNavigation = entry.opdsNavigation.slice()
    } else if (entry.opdsSearchQuery !== undefined) {
      if (entry.opdsRootFeed !== undefined || entry.opdsFeedPath !== undefined ||
        typeof entry.opdsSearchQuery !== 'string' || entry.opdsSearchQuery.trim().length === 0 ||
        /[\u0000-\u001f\u007f]/.test(entry.opdsSearchQuery)) return undefined
      copied.opdsSearchQuery = entry.opdsSearchQuery
    } else if (entry.opdsRootFeed === true && entry.opdsFeedPath === undefined) {
      copied.opdsRootFeed = true
    } else if (entry.opdsRootFeed !== true && typeof entry.opdsFeedPath === 'string' && validOpdsHistoryPath(entry.opdsFeedPath)) {
      copied.opdsFeedPath = entry.opdsFeedPath
    } else {
      return undefined
    }
  }
  return copied
}

/** The key may derive from a signed publication ID; never retain that raw URL.
 * @throws 摘要计算失败时中止历史匹配或阅读入口，不生成替代身份。 */
export function opdsHistoryPublicationKey(publicationId: string): string {
  return sha256Hex(new util.TextEncoder().encodeInto(publicationId))
}

export function opdsHistoryLocator(rootUrl: string, feedUrl: string): OpdsHistoryLocator | undefined {
  try {
    const root = url.URL.parseURL(privateLibraryHttpUrl(rootUrl))
    const feed = url.URL.parseURL(privateLibraryHttpUrl(feedUrl))
    if ((root.protocol !== 'http:' && root.protocol !== 'https:') || feed.origin !== root.origin ||
      root.username.length > 0 || root.password.length > 0 || feed.username.length > 0 || feed.password.length > 0) return undefined
    if (feed.toString() === root.toString()) return { opdsRootFeed: true }
    // A configured feed is an endpoint, not a directory ancestor. OPDS navigation
    // can use sibling paths on this origin; the saved server identity owns it.
    const path = feed.pathname + feed.search
    if (feed.hash.length > 0 || !validOpdsHistoryPath(path)) return undefined
    return { opdsFeedPath: path }
  } catch (_error) {
    return undefined
  }
}

/** Rebuild a search from user intent; signed feed URLs never enter history. */
export function canRequestOpdsHistoryUrl(rootUrl: string, targetUrl: string): boolean {
  try {
    const root = url.URL.parseURL(privateLibraryHttpUrl(rootUrl))
    const target = url.URL.parseURL(privateLibraryHttpUrl(targetUrl))
    return (root.protocol === 'http:' || root.protocol === 'https:') && target.origin === root.origin &&
      root.username.length === 0 && root.password.length === 0 &&
      target.username.length === 0 && target.password.length === 0 && target.hash.length === 0
  } catch (_error) {
    return false
  }
}

export function opdsSearchHistoryLocator(rootUrl: string, feedUrl: string, query: string): OpdsHistoryLocator | undefined {
  if (!canRequestOpdsHistoryUrl(rootUrl, feedUrl) || typeof query !== 'string' || query.trim().length === 0 ||
    /[\u0000-\u001f\u007f]/.test(query)) return undefined
  return { opdsSearchQuery: query }
}

/** Recheck restored metadata against today's configured endpoint before HTTP. */
export function resolveOpdsHistoryFeed(rootUrl: string, entry: RemoteReadHistoryEntry): string | undefined {
  if (copyRemoteReadHistoryEntry(entry) === undefined || entry.kind !== 'opds') return undefined
  if (entry.opdsSearchQuery !== undefined || entry.opdsNavigation !== undefined || entry.opdsRootFeed === true) {
    return opdsHistoryLocator(rootUrl, rootUrl) === undefined ? undefined : rootUrl
  }
  try {
    const root = url.URL.parseURL(privateLibraryHttpUrl(rootUrl))
    const candidate = `${root.origin}${entry.opdsFeedPath}`
    return opdsHistoryLocator(rootUrl, candidate) === undefined ? undefined : candidate
  } catch (_error) {
    return undefined
  }
}
