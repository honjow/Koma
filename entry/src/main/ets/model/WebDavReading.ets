import { webDavResourceHash } from './WebDavNames'
import { common } from '@kit.AbilityKit'
import { AppStrings } from '../i18n/AppStrings'
import { WebDavClient, readWebDavUrlPath } from '../remote/WebDavClient'
import { DavResource } from '../remote/WebDavModels'
import { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'
import { Chapter, Comic, ComicSourceKind, Page, ReadingDirection, normalizeSortKey } from './ComicModels'
import { rememberPrivateHistoryCover } from './CoverImageCacheService'
import { MOCK_LIBRARY_READER_SESSION } from './MockLibraryData'
import { appReaderSessionStore, createReaderSessionConfigFromComic } from './ReaderSessionStore'

export function webDavItemTitle(resource: DavResource): string {
  if (resource.displayname !== undefined && resource.displayname.length > 0) {
    return resource.displayname
  }
  try {
    const pathname = readWebDavUrlPath(resource.href)
    const trimmed = pathname.endsWith('/') ? pathname.substring(0, pathname.length - 1) : pathname
    const name = trimmed.split('/').pop()
    return name ? decodeURIComponent(name) : AppStrings.get('webdav_item_folder')
  } catch (_err) {
    return AppStrings.get(resource.isCollection ? 'webdav_item_folder' : 'webdav_item_image')
  }
}

export function webDavComic(serverId: string, client: WebDavClient, directory: string[], title: string,
  images: DavResource[], singleImage: boolean): Comic {
  if (!images.length || (singleImage && images.length !== 1)) throw new PrivateLibraryRequestError('response')
  const segments = singleImage ? client.relativeSegments(images[0].href) : directory
  if (!segments) throw new PrivateLibraryRequestError('response')
  const now = Date.now()
  const sourcePath = client.buildUrl(segments)
  const resourceKey = !singleImage ? webDavResourceHash(sourcePath) : `image:${webDavResourceHash(sourcePath)}`
  const comicId = `webdav:${serverId}:comic:${resourceKey}`
  const chapterId = `webdav:${serverId}:chapter:${resourceKey}`
  const pages = images.map((resource: DavResource, index: number): Page => {
    const name = webDavItemTitle(resource)
    return {
      id: `${chapterId}:page:${index + 1}`,
      comicId,
      chapterId,
      index,
      fileName: name,
      uri: client.getResourceUrl(resource),
      sortKey: resource.pageSortKey ?? normalizeSortKey(name),
      byteSize: resource.contentLength,
    }
  })
  const chapter: Chapter = {
    id: chapterId,
    comicId,
    title,
    index: 0,
    sourcePath,
    sortKey: normalizeSortKey(title),
    pages,
    pageCount: pages.length,
    createdAt: now,
    updatedAt: now,
  }
  return {
    id: comicId,
    title,
    sourceKind: ComicSourceKind.WEBDAV_REMOTE,
    sourcePath,
    remoteServerId: serverId,
    remoteResourceId: sourcePath,
    coverUri: pages[0].uri,
    sortTitle: normalizeSortKey(title),
    preferredDirection: ReadingDirection.RIGHT_TO_LEFT,
    chapters: [chapter],
    chapterCount: 1,
    pageCount: pages.length,
    createdAt: now,
    updatedAt: now,
    lastImportedAt: now,
  }
}

export function installWebDavReading(context: common.UIAbilityContext, comic: Comic, directory: string[],
  singleImage: boolean): void {
  const serverId = comic.remoteServerId
  if (!serverId || !comic.coverUri) throw new PrivateLibraryRequestError('response')
  const chapterId = comic.chapters[0].id
  const config = createReaderSessionConfigFromComic(comic, chapterId)
  appReaderSessionStore(context.filesDir).saveRemoteHistory({
    kind: 'webdav', comicId: comic.id, chapterId, serverId, resourceId: singleImage ? 'image' : 'folder',
    title: comic.title, chapterTitle: comic.title, pathSegments: directory.slice(),
  })
  rememberPrivateHistoryCover(context, comic.id, {
    uri: comic.coverUri, identity: webDavResourceHash(comic.coverUri),
    sourceKind: ComicSourceKind.WEBDAV_REMOTE, remoteServerId: serverId,
  })
  MOCK_LIBRARY_READER_SESSION.comicId = config.comicId
  MOCK_LIBRARY_READER_SESSION.chapterId = config.chapterId
  MOCK_LIBRARY_READER_SESSION.chapterIds = config.chapterIds
  MOCK_LIBRARY_READER_SESSION.chapterTitles = config.chapterTitles
  MOCK_LIBRARY_READER_SESSION.title = config.title
  MOCK_LIBRARY_READER_SESSION.chapterTitle = config.chapterTitle
  MOCK_LIBRARY_READER_SESSION.totalPages = config.totalPages
  MOCK_LIBRARY_READER_SESSION.pageUris = config.pageUris
  MOCK_LIBRARY_READER_SESSION.pageIds = config.pageIds
  MOCK_LIBRARY_READER_SESSION.pageWidths = config.pageWidths
  MOCK_LIBRARY_READER_SESSION.pageHeights = config.pageHeights
  MOCK_LIBRARY_READER_SESSION.sourceRuntimeId = config.sourceRuntimeId
  MOCK_LIBRARY_READER_SESSION.sourceMangaUrl = config.sourceMangaUrl
  MOCK_LIBRARY_READER_SESSION.sourceKind = config.sourceKind
  MOCK_LIBRARY_READER_SESSION.remoteServerId = config.remoteServerId
}
