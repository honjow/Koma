import { util } from '@kit.ArkTS'
import {
  compareNaturalPath,
  getBaseName,
  isComicZip,
  isEpubArchivePath,
  isPdfArchivePath,
  isSupportedArchivePath,
  isSupportedImagePath,
  normalizeSortKey,
  stripExtension,
} from '../import/ImageSortUtils'

import {
  Chapter,
  Comic,
  ComicSourceKind,
  Page,
  ReadingDirection,
  localImportTitle,
} from './ComicModels'
import {
  LocalLibraryMetadataSeriesInput,
  LocalLibrarySidecarMetadata,
  createDerivedLocalLibraryMetadata,
  parseLocalLibrarySidecarMetadata,
  resolveLocalLibraryMetadata,
  resolveLocalLibrarySeriesCoverReference,
} from './LocalLibraryMetadataService'

// Folder chapters are materialized by LocalFolderArchiveReader on entry, using
// the same archive codecs as direct import. Keep saved chapter identities based
// on the selected folder path, independent of temporary extracted pages.

export const LOCAL_LIBRARY_FOLDER_CONTRACT_VERSION = 1
export const LOCAL_LIBRARY_FOLDER_RUNTIME_PICKER_STATUS = 'BEST_EFFORT_DOCUMENT_PICKER'
export const LOCAL_LIBRARY_FOLDER_ID_PREFIX = 'local-library-folder'

export type LocalLibraryFolderEntryKind = 'file' | 'directory'
export type LocalLibraryFolderChapterKind = 'archive' | 'image_folder'
export type LocalLibraryFolderAvailabilityStatus = 'available' | 'missing'

export interface LocalLibraryFolderRootContract {
  version: number
  rootName: string
  rootId: string
  directoryConvention: string
  runtimeFolderPicker: string
}

export interface LocalLibraryFolderEntry {
  relativePath: string
  kind?: LocalLibraryFolderEntryKind
  byteSize?: number
  textContent?: string
  exists?: boolean
}

export interface LocalLibraryFolderPage {
  id: string
  relativePath: string
  fileName: string
  index: number
  sortKey: string
}

export interface LocalLibraryFolderChapter {
  id: string
  seriesId: string
  title: string
  kind: LocalLibraryFolderChapterKind
  relativePath: string
  index: number
  pageCount: number
  pages: LocalLibraryFolderPage[]
  sourceArchivePath?: string
  sortKey: string
}

export interface LocalLibraryFolderSeries {
  id: string
  title: string
  relativePath: string
  sidecarMetadata?: LocalLibrarySidecarMetadata
  archiveCoverUri?: string
  chapters: LocalLibraryFolderChapter[]
  chapterCount: number
  pageCount: number
  sortKey: string
}

export const FOLDER_EPUB_COVER_DIRECTORY: string = 'folder-epub-covers'
export const FOLDER_PDF_COVER_DIRECTORY: string = 'folder-pdf-covers'
export const FOLDER_ZIP_COVER_DIRECTORY: string = 'folder-zip-covers'

export function folderArchiveCoverUri(uri: string | undefined): string | undefined {
  if (uri === undefined || !uri.startsWith('file://')) return undefined
  const segments = uri.split('/')
  const directory = segments[segments.length - 2]
  return (directory === FOLDER_EPUB_COVER_DIRECTORY || directory === FOLDER_PDF_COVER_DIRECTORY ||
    directory === FOLDER_ZIP_COVER_DIRECTORY) &&
    /^[a-f0-9]{64}\.[a-z0-9]+$/i.test(segments[segments.length - 1]) ? uri : undefined
}

/** Preserve EPUB/PDF priority for mixed folders. Callers handle explicit covers and loose pages first. */
export function folderArchiveCoverIndex(paths: string[]): number {
  const epubIndex = paths.findIndex(isEpubArchivePath)
  if (epubIndex >= 0) return epubIndex
  const pdfIndex = paths.findIndex(isPdfArchivePath)
  return pdfIndex >= 0 ? pdfIndex : paths.findIndex(isComicZip)
}

export function folderArchiveCoverChapter(series: LocalLibraryFolderSeries): LocalLibraryFolderChapter | undefined {
  if (series.sidecarMetadata?.coverPath || series.pageCount > 0) return undefined
  const paths = series.chapters.map((chapter: LocalLibraryFolderChapter): string =>
    chapter.kind === 'archive' ? chapter.relativePath : '')
  return series.chapters[folderArchiveCoverIndex(paths)]
}

export interface LocalLibraryFolderRejectedEntry {
  relativePath: string
  reason: string
}

export interface LocalLibraryFolderScanResult {
  contract: LocalLibraryFolderRootContract
  series: LocalLibraryFolderSeries[]
  rejectedEntries: LocalLibraryFolderRejectedEntry[]
  sourceEntryCount: number
}

export interface LocalLibraryFolderKnownSeries {
  id: string
}

export interface LocalLibraryFolderAvailability {
  id: string
  status: LocalLibraryFolderAvailabilityStatus
}

export interface LocalLibraryFolderComicBuildOptions {
  rootUri: string
  rootId?: string
  now?: number
}

interface NormalizedLocalLibraryEntry {
  relativePath: string
  kind: LocalLibraryFolderEntryKind
  byteSize?: number
  textContent?: string
}

interface ImageFolderGroup {
  folderPath: string
  images: NormalizedLocalLibraryEntry[]
}

interface ChapterCandidate {
  kind: LocalLibraryFolderChapterKind
  seriesPath: string
  chapterPath: string
  archivePath?: string
  pages: NormalizedLocalLibraryEntry[]
}

function stableHash(value: string): string {
  let hash = 2166136261
  for (let index = 0; index < value.length; index += 1) {
    hash = (hash ^ value.charCodeAt(index)) >>> 0
    hash = Math.imul(hash, 16777619) >>> 0
  }
  return hash.toString(16).padStart(8, '0')
}

function idFor(kind: string, relativePath: string): string {
  return `${LOCAL_LIBRARY_FOLDER_ID_PREFIX}-${kind}-${stableHash(relativePath)}`
}

function normalizeSeparator(value: string): string {
  return value.replace(/\\/g, '/').trim()
}

function trimSlashes(value: string): string {
  return normalizeSeparator(value).replace(/^\/+/, '').replace(/\/+$/, '')
}

function trimTrailingSlashes(value: string): string {
  let trimmed = value.trim()
  while (trimmed.endsWith('/')) {
    trimmed = trimmed.substring(0, trimmed.length - 1)
  }
  return trimmed
}

function dirname(path: string): string {
  const normalized = trimSlashes(path)
  const slashIndex = normalized.lastIndexOf('/')
  return slashIndex < 0 ? '' : normalized.substring(0, slashIndex)
}

function isHiddenPath(path: string): boolean {
  return path.split('/').some((segment: string): boolean => segment.startsWith('.'))
}

function hasUnsafeControlCharacter(value: string): boolean {
  for (let index = 0; index < value.length; index += 1) {
    const code = value.charCodeAt(index)
    if (code < 32 || code === 127) {
      return true
    }
  }
  return false
}

export function normalizeLocalLibraryRelativePath(path: string): string {
  const normalized = normalizeSeparator(path)
  if (
    normalized.length === 0 ||
    normalized.startsWith('/') ||
    normalized.includes('://') ||
    /^[A-Za-z]:\//.test(normalized) ||
    hasUnsafeControlCharacter(normalized)
  ) {
    throw new Error(`Unsafe local library path: ${path}`)
  }

  const parts = normalized.split('/')
  const safeParts: string[] = []
  for (const part of parts) {
    const trimmed = part.trim()
    if (trimmed.length === 0 || trimmed === '.' || trimmed === '..') {
      throw new Error(`Unsafe local library path segment: ${path}`)
    }
    // A colon is valid in a local filename; encodeRelativeUriPath will escape
    // it when forming a URI. Only actual absolute/parent paths are rejected.
    safeParts.push(trimmed)
  }
  return safeParts.join('/')
}

export function createLocalLibraryFolderRootContract(rootName: string = 'Local Library'): LocalLibraryFolderRootContract {
  const safeRootName = rootName.trim().length === 0 ? 'Local Library' : rootName.trim()
  return {
    version: LOCAL_LIBRARY_FOLDER_CONTRACT_VERSION,
    rootName: safeRootName,
    rootId: idFor('root', normalizeSortKey(safeRootName)),
    directoryConvention: 'root/{series path}/{chapter folder pages | supported chapter archive}; image-only series folders are one chapter',
    runtimeFolderPicker: LOCAL_LIBRARY_FOLDER_RUNTIME_PICKER_STATUS,
  }
}

function normalizeFolderEntry(entry: LocalLibraryFolderEntry, seenPaths: Set<string>,
  rejected: LocalLibraryFolderRejectedEntry[]): NormalizedLocalLibraryEntry | undefined {
  if (entry.exists === false) return undefined
  try {
    const relativePath = normalizeLocalLibraryRelativePath(entry.relativePath)
    if (isHiddenPath(relativePath)) {
      rejected.push({ relativePath, reason: 'hidden' })
      return undefined
    }
    if (seenPaths.has(relativePath)) return undefined
    seenPaths.add(relativePath)
    return { relativePath, kind: entry.kind ?? 'file', byteSize: entry.byteSize, textContent: entry.textContent }
  } catch (_err) {
    rejected.push({ relativePath: entry.relativePath, reason: 'unsafe_path' })
    return undefined
  }
}

function folderName(path: string): string {
  const baseName = getBaseName(path)
  return baseName.length === 0 ? path : baseName
}

function isExplicitImageChapterFolderName(path: string): boolean {
  return /^(chapter|chap|ch|episode|ep|volume|vol|book)\b/i.test(folderName(path))
}

function isLocalLibrarySidecarMetadataPath(path: string): boolean {
  const name = getBaseName(path).toLocaleLowerCase()
  return name === 'metadata.json' ||
    name === 'series.json' ||
    name === 'comicinfo.json' ||
    name === 'comicinfo.xml' ||
    name === 'koma-metadata.json'
}

function inferImageFolderChapter(folder: ImageFolderGroup, childChapterCounts: Map<string, number>): ChapterCandidate {
  const parentPath = dirname(folder.folderPath)
  const siblingChapterCount = parentPath.length === 0 ? 0 : childChapterCounts.get(parentPath) ?? 0
  if (parentPath.length > 0 && (siblingChapterCount > 1 || isExplicitImageChapterFolderName(folder.folderPath))) {
    return {
      kind: 'image_folder',
      seriesPath: parentPath,
      chapterPath: folder.folderPath,
      pages: folder.images,
    }
  }
  return {
    kind: 'image_folder',
    seriesPath: folder.folderPath,
    chapterPath: folder.folderPath,
    pages: folder.images,
  }
}

function createPage(entry: NormalizedLocalLibraryEntry, chapterId: string, index: number): LocalLibraryFolderPage {
  return {
    id: `${chapterId}-page-${index + 1}`,
    relativePath: entry.relativePath,
    fileName: getBaseName(entry.relativePath),
    index,
    sortKey: normalizeSortKey(entry.relativePath),
  }
}

function encodeRelativeUriPath(relativePath: string): string {
  return relativePath.split('/').map((segment: string): string => encodeURIComponent(segment)).join('/')
}

function decodeRelativeUriPath(relativePath: string): string {
  return relativePath.split('/').map((segment: string): string => decodeURIComponent(segment)).join('/')
}

// The picker can escape a file path differently on reselection. Compare path
// segments once without treating an escaped slash as a directory boundary.
// Keep the original URI for permissions, stored works and removed-work keys.
export function localLibraryFolderRootKey(uri: string): string {
  const root = uri.replace(/\/+$/, '')
  if (!root.startsWith('file://') || root.includes('?') || root.includes('#')) return root
  const path = root.indexOf('/', 'file://'.length)
  if (path < 0) return root
  try {
    return root.substring(0, path) + root.substring(path).split('/')
      .map((part: string): string => encodeURIComponent(decodeURIComponent(part))).join('/')
  } catch (_) {
    return root
  }
}

export function remoteResourceSeriesRelativePath(remoteResourceId: string | undefined): string | undefined {
  if (remoteResourceId === undefined) {
    return undefined
  }
  const separatorIndex = remoteResourceId.indexOf(':')
  if (separatorIndex < 0 || separatorIndex >= remoteResourceId.length - 1) {
    return undefined
  }
  try {
    const storedPath = remoteResourceId.substring(separatorIndex + 1)
    const normalizedPath = normalizeLocalLibraryRelativePath(storedPath)
    // A root-level archive stem retains any space before its extension as part of its series identity.
    return !normalizedPath.includes('/') && storedPath.trimEnd() === normalizedPath ? storedPath : normalizedPath
  } catch (_error) {
    return undefined
  }
}

function rootUriFromLocalLibraryFolderComic(comic: Comic, seriesRelativePath: string): string | undefined {
  // The stored source URI uses the same normalization as localLibraryFolderUri.
  const encodedSeriesPath = encodeRelativeUriPath(normalizeLocalLibraryRelativePath(seriesRelativePath))
  const suffix = `/${encodedSeriesPath}`
  if (!comic.sourcePath.endsWith(suffix)) {
    return undefined
  }
  const rootUri = comic.sourcePath.substring(0, comic.sourcePath.length - suffix.length)
  return rootUri.length === 0 ? undefined : rootUri
}

export function localLibraryFolderRootUriFromComic(comic: Comic): string | undefined {
  if (comic.sourceKind !== ComicSourceKind.LOCAL_FOLDER) {
    return undefined
  }
  const seriesRelativePath = remoteResourceSeriesRelativePath(comic.remoteResourceId)
  if (seriesRelativePath === undefined) {
    return undefined
  }
  return rootUriFromLocalLibraryFolderComic(comic, seriesRelativePath)
}

export function localLibraryFolderRootUrisFromComics(comics: Comic[]): string[] {
  const rootUris = new Set<string>()
  comics.forEach((comic: Comic): void => {
    const rootUri = localLibraryFolderRootUriFromComic(comic)
    if (rootUri !== undefined) {
      rootUris.add(rootUri)
    }
  })
  return Array.from(rootUris).sort((left: string, right: string): number => left.localeCompare(right))
}

function localLibraryRelativePathFromUri(rootUri: string, uri: string): string | undefined {
  const normalizedRootUri = trimTrailingSlashes(rootUri)
  const prefix = `${normalizedRootUri}/`
  if (!uri.startsWith(prefix)) {
    return undefined
  }
  try {
    return normalizeLocalLibraryRelativePath(decodeRelativeUriPath(uri.substring(prefix.length)))
  } catch (_error) {
    return undefined
  }
}

function chapterKindFromRelativePath(relativePath: string): LocalLibraryFolderChapterKind {
  return isSupportedArchivePath(relativePath) ? 'archive' : 'image_folder'
}

export function localLibraryFolderUri(rootUri: string, relativePath: string): string {
  const safeRelativePath = normalizeLocalLibraryRelativePath(relativePath)
  const safeRootUri = trimTrailingSlashes(rootUri)
  if (safeRootUri.length === 0) {
    throw new Error('Local library root URI is required')
  }
  return `${safeRootUri}/${encodeRelativeUriPath(safeRelativePath)}`
}

export function buildComicFromLocalLibraryFolderSeries(
  series: LocalLibraryFolderSeries,
  options: LocalLibraryFolderComicBuildOptions,
): Comic {
  const now = options.now ?? Date.now()
  const rootId = options.rootId ?? LOCAL_LIBRARY_FOLDER_ID_PREFIX
  const comicId = series.id
  const sourcePath = localLibraryFolderUri(options.rootUri, series.relativePath)
  const chapters = series.chapters.map((folderChapter: LocalLibraryFolderChapter): Chapter => {
    const pages = folderChapter.pages.map((folderPage: LocalLibraryFolderPage, pageIndex: number): Page => {
      return {
        id: folderPage.id,
        comicId,
        chapterId: folderChapter.id,
        index: pageIndex,
        fileName: folderPage.fileName,
        uri: localLibraryFolderUri(options.rootUri, folderPage.relativePath),
        sortKey: folderPage.sortKey,
      }
    })
    return {
      id: folderChapter.id,
      comicId,
      title: folderChapter.title,
      index: folderChapter.index,
      sourcePath: localLibraryFolderUri(options.rootUri, folderChapter.relativePath),
      sortKey: folderChapter.sortKey,
      pages,
      pageCount: pages.length,
      createdAt: now,
      updatedAt: now,
    }
  })
  const metadataSeries: LocalLibraryMetadataSeriesInput = {
    title: series.title,
    relativePath: series.relativePath,
  }
  const resolvedMetadata = resolveLocalLibraryMetadata({
    sidecar: series.sidecarMetadata,
    derived: createDerivedLocalLibraryMetadata(metadataSeries),
  })
  let coverUri = chapters.find((chapter: Chapter): boolean => chapter.pages.length > 0)?.pages[0].uri ?? series.archiveCoverUri
  if (resolvedMetadata.coverReference !== undefined && resolvedMetadata.coverReferenceSource === 'valid_sidecar') {
    coverUri = localLibraryFolderUri(options.rootUri, resolveLocalLibrarySeriesCoverReference(metadataSeries, resolvedMetadata.coverReference))
  }
  const comic: Comic = {
    id: comicId,
    title: resolvedMetadata.title,
    sourceKind: ComicSourceKind.LOCAL_FOLDER,
    sourcePath,
    remoteResourceId: `${rootId}:${series.relativePath}`,
    sortTitle: normalizeSortKey(resolvedMetadata.title),
    preferredDirection: ReadingDirection.RIGHT_TO_LEFT,
    chapters,
    chapterCount: chapters.length,
    pageCount: chapters.reduce((total: number, chapter: Chapter): number => total + chapter.pageCount, 0),
    createdAt: now,
    updatedAt: now,
    lastImportedAt: now,
  }
  if (resolvedMetadata.authors.length > 0) {
    comic.author = resolvedMetadata.authors.join(', ')
  }
  if (coverUri !== undefined) {
    comic.coverUri = coverUri
  }
  if (series.sidecarMetadata !== undefined) {
    comic.localMetadata = {}
    if (series.sidecarMetadata.title !== undefined) {
      comic.localMetadata.titleOverride = series.sidecarMetadata.title
    }
    if (series.sidecarMetadata.authors !== undefined) {
      comic.localMetadata.authors = series.sidecarMetadata.authors
    }
    if (series.sidecarMetadata.status !== undefined) {
      comic.localMetadata.status = series.sidecarMetadata.status
    }
    if (series.sidecarMetadata.coverPath !== undefined) {
      comic.localMetadata.coverOverridePath = series.sidecarMetadata.coverPath
    }
  }
  return comic
}

// Structural scan IDs describe relative paths, not distinct selected roots.
// Reuse persisted identity only within the exact origin; new records are unique.
export function bindLocalLibraryFolderScanIdentity(
  scanResult: LocalLibraryFolderScanResult,
  rootUri: string,
  knownComics: Comic[],
): LocalLibraryFolderScanResult {
  const knownByPath = new Map<string, LocalLibraryFolderSeries>()
  buildKnownLocalLibraryFolderSeriesFromComics(knownComics, rootUri).forEach((series: LocalLibraryFolderSeries): void => {
    knownByPath.set(series.relativePath, series)
  })
  const series = scanResult.series.map((fresh: LocalLibraryFolderSeries): LocalLibraryFolderSeries => {
    const previous = knownByPath.get(fresh.relativePath)
    const coverChapter = folderArchiveCoverChapter(fresh)
    // An isolated cover read failure must not erase the previous cover for an
    // unchanged archive path. A new first archive starts with its own asset.
    const previousArchiveCover = previous !== undefined && coverChapter !== undefined &&
      folderArchiveCoverChapter(previous)?.relativePath === coverChapter.relativePath ? previous.archiveCoverUri : undefined
    const seriesId = previous?.id ?? `${LOCAL_LIBRARY_FOLDER_ID_PREFIX}-series-${util.generateRandomUUID()}`
    const previousChapters = new Map<string, LocalLibraryFolderChapter>()
    for (const chapter of previous?.chapters ?? []) {
      const key = `${chapter.kind}:${chapter.relativePath}`
      if (!previousChapters.has(key)) previousChapters.set(key, chapter)
    }
    const chapters = fresh.chapters.map((chapter: LocalLibraryFolderChapter): LocalLibraryFolderChapter => {
      const oldChapter = previousChapters.get(`${chapter.kind}:${chapter.relativePath}`)
      const chapterId = oldChapter?.id ?? `${LOCAL_LIBRARY_FOLDER_ID_PREFIX}-chapter-${util.generateRandomUUID()}`
      const oldPages = new Map<string, LocalLibraryFolderPage>()
      oldChapter?.pages.forEach((page: LocalLibraryFolderPage): void => {
        oldPages.set(page.relativePath, page)
      })
      const pages = chapter.pages.map((page: LocalLibraryFolderPage): LocalLibraryFolderPage => {
        const pageId = oldPages.get(page.relativePath)?.id ?? (oldChapter === undefined
          ? `${chapterId}-page-${page.index + 1}`
          : `${chapterId}-page-${util.generateRandomUUID()}`)
        return {
          id: pageId,
          relativePath: page.relativePath,
          fileName: page.fileName,
          index: page.index,
          sortKey: page.sortKey,
        }
      })
      return {
        id: chapterId,
        seriesId,
        title: chapter.title,
        kind: chapter.kind,
        relativePath: chapter.relativePath,
        index: chapter.index,
        pageCount: chapter.pageCount,
        pages,
        sourceArchivePath: chapter.sourceArchivePath,
        sortKey: chapter.sortKey,
      }
    })
    return {
      id: seriesId,
      title: fresh.title,
      relativePath: fresh.relativePath,
      sidecarMetadata: fresh.sidecarMetadata,
      archiveCoverUri: fresh.archiveCoverUri ?? previousArchiveCover,
      chapters,
      chapterCount: fresh.chapterCount,
      pageCount: fresh.pageCount,
      sortKey: fresh.sortKey,
    }
  })
  return {
    contract: scanResult.contract,
    series,
    rejectedEntries: scanResult.rejectedEntries,
    sourceEntryCount: scanResult.sourceEntryCount,
  }
}

export function buildComicsFromLocalLibraryFolderScan(
  scanResult: LocalLibraryFolderScanResult,
  rootUri: string,
  now: number = Date.now(),
): Comic[] {
  return scanResult.series.map((series: LocalLibraryFolderSeries): Comic => {
    return buildComicFromLocalLibraryFolderSeries(series, {
      rootUri,
      rootId: scanResult.contract.rootId,
      now,
    })
  })
}

export function buildKnownLocalLibraryFolderSeriesFromComics(comics: Comic[], rootUriFilter?: string): LocalLibraryFolderSeries[] {
  const expectedRootUri = rootUriFilter === undefined ? undefined : trimTrailingSlashes(rootUriFilter)
  const seriesList: LocalLibraryFolderSeries[] = []
  comics.forEach((comic: Comic): void => {
    if (comic.sourceKind !== ComicSourceKind.LOCAL_FOLDER) {
      return
    }
    const seriesRelativePath = remoteResourceSeriesRelativePath(comic.remoteResourceId)
    if (seriesRelativePath === undefined) {
      return
    }
    const rootUri = rootUriFromLocalLibraryFolderComic(comic, seriesRelativePath)
    if (rootUri === undefined) {
      return
    }
    if (expectedRootUri !== undefined && trimTrailingSlashes(rootUri) !== expectedRootUri) {
      return
    }
    const chapters: LocalLibraryFolderChapter[] = []
    comic.chapters.forEach((chapter: Chapter): void => {
      const chapterRelativePath = localLibraryRelativePathFromUri(rootUri, chapter.sourcePath)
      if (chapterRelativePath === undefined) {
        return
      }
      const pages: LocalLibraryFolderPage[] = []
      chapter.pages.forEach((page: Page, pageIndex: number): void => {
        const pageRelativePath = localLibraryRelativePathFromUri(rootUri, page.uri)
        if (pageRelativePath === undefined) {
          return
        }
        pages.push({
            id: page.id,
            relativePath: pageRelativePath,
            fileName: page.fileName,
            index: pageIndex,
            sortKey: page.sortKey,
        })
      })
      chapters.push({
        id: chapter.id,
        seriesId: comic.id,
        title: chapter.title,
        kind: chapterKindFromRelativePath(chapterRelativePath),
        relativePath: chapterRelativePath,
        index: chapter.index,
        pageCount: pages.length,
        pages,
        sortKey: chapter.sortKey,
      })
    })
    const series: LocalLibraryFolderSeries = {
      id: comic.id,
      title: comic.title,
      relativePath: seriesRelativePath,
      chapters,
      chapterCount: chapters.length,
      pageCount: chapters.reduce((total: number, chapter: LocalLibraryFolderChapter): number => total + chapter.pageCount, 0),
      sortKey: comic.sortTitle,
    }
    if (comic.localMetadata !== undefined) {
      series.sidecarMetadata = {
        title: comic.localMetadata.titleOverride,
        authors: comic.localMetadata.authors,
        status: comic.localMetadata.status,
        coverPath: comic.localMetadata.coverOverridePath,
      }
    }
    series.archiveCoverUri = folderArchiveCoverUri(comic.customCoverUri ? comic.sourceCoverUri : comic.coverUri)
    seriesList.push(series)
  })
  return seriesList.sort((left: LocalLibraryFolderSeries, right: LocalLibraryFolderSeries): number => compareNaturalPath(left.relativePath, right.relativePath))
}

function createChapter(candidate: ChapterCandidate, seriesId: string, index: number): LocalLibraryFolderChapter {
  const chapterId = idFor('chapter', `${candidate.kind}:${candidate.chapterPath}`)
  const pages = candidate.pages
    .slice()
    .sort((left: NormalizedLocalLibraryEntry, right: NormalizedLocalLibraryEntry): number => compareNaturalPath(left.relativePath, right.relativePath))
    .map((entry: NormalizedLocalLibraryEntry, pageIndex: number): LocalLibraryFolderPage => createPage(entry, chapterId, pageIndex))
  const title = candidate.kind === 'archive' ? stripExtension(candidate.chapterPath) : folderName(candidate.chapterPath)
  const chapter: LocalLibraryFolderChapter = {
    id: chapterId,
    seriesId,
    title: localImportTitle(title, candidate.chapterPath),
    kind: candidate.kind,
    relativePath: candidate.chapterPath,
    index,
    pageCount: pages.length,
    pages,
    sortKey: normalizeSortKey(candidate.chapterPath),
  }
  if (candidate.archivePath !== undefined) {
    chapter.sourceArchivePath = candidate.archivePath
  }
  return chapter
}

function createSeries(
  seriesPath: string,
  candidates: ChapterCandidate[],
  sidecarMetadata?: LocalLibrarySidecarMetadata,
): LocalLibraryFolderSeries {
  const seriesId = idFor('series', seriesPath)
  const chapters = candidates
    .slice()
    .sort((left: ChapterCandidate, right: ChapterCandidate): number => compareNaturalPath(left.chapterPath, right.chapterPath))
    .map((candidate: ChapterCandidate, index: number): LocalLibraryFolderChapter => createChapter(candidate, seriesId, index))
  const series: LocalLibraryFolderSeries = {
    id: seriesId,
    title: folderName(seriesPath),
    relativePath: seriesPath,
    chapters,
    chapterCount: chapters.length,
    pageCount: chapters.reduce((total: number, chapter: LocalLibraryFolderChapter): number => total + chapter.pageCount, 0),
    sortKey: normalizeSortKey(seriesPath),
  }
  if (sidecarMetadata !== undefined) {
    series.sidecarMetadata = sidecarMetadata
  }
  return series
}

function addChapterCandidate(candidatesBySeriesPath: Map<string, ChapterCandidate[]>, candidate: ChapterCandidate): void {
  const candidates = candidatesBySeriesPath.get(candidate.seriesPath) ?? []
  candidates.push(candidate)
  candidatesBySeriesPath.set(candidate.seriesPath, candidates)
}

/** Directory discovery can reduce each entry immediately. Only the groups
 * needed to infer series and chapter boundaries survive until finish. */
export class LocalLibraryFolderScanner {
  private readonly rejectedEntries: LocalLibraryFolderRejectedEntry[] = []
  private readonly seenPaths: Set<string> = new Set()
  private readonly imageFolders: Map<string, ImageFolderGroup> = new Map()
  private readonly archiveEntries: NormalizedLocalLibraryEntry[] = []
  private readonly sidecarMetadataBySeriesPath: Map<string, LocalLibrarySidecarMetadata> = new Map()
  private sourceEntryCount: number = 0

  add(raw: LocalLibraryFolderEntry): void {
    this.sourceEntryCount += 1
    const entry = normalizeFolderEntry(raw, this.seenPaths, this.rejectedEntries)
    if (entry === undefined) return
    if (entry.kind !== 'file') {
      return
    }
    if (isLocalLibrarySidecarMetadataPath(entry.relativePath)) {
      const seriesPath = dirname(entry.relativePath)
      if (seriesPath.length === 0) {
        this.rejectedEntries.push({ relativePath: entry.relativePath, reason: 'root_level_metadata' })
        return
      }
      if (entry.textContent === undefined || entry.textContent.trim().length === 0) {
        this.rejectedEntries.push({ relativePath: entry.relativePath, reason: 'metadata_missing' })
        return
      }
      const parsed = parseLocalLibrarySidecarMetadata(entry.textContent)
      if (parsed.status !== 'ok' || parsed.metadata === undefined) {
        this.rejectedEntries.push({ relativePath: entry.relativePath, reason: 'metadata_invalid' })
        return
      }
      this.sidecarMetadataBySeriesPath.set(seriesPath, parsed.metadata)
      return
    }
    if (isSupportedImagePath(entry.relativePath)) {
      const folderPath = dirname(entry.relativePath)
      if (folderPath.length === 0) {
        this.rejectedEntries.push({ relativePath: entry.relativePath, reason: 'root_level_image' })
        return
      }
      const group = this.imageFolders.get(folderPath) ?? { folderPath, images: [] }
      group.images.push(entry)
      this.imageFolders.set(folderPath, group)
      return
    }
    if (isSupportedArchivePath(entry.relativePath)) {
      this.archiveEntries.push(entry)
      return
    }
    this.rejectedEntries.push({ relativePath: entry.relativePath, reason: 'unsupported' })
  }

  finish(rootName?: string): LocalLibraryFolderScanResult {
    const archiveEntries = this.archiveEntries
    const imageFolders = this.imageFolders
    const sidecarMetadataBySeriesPath = this.sidecarMetadataBySeriesPath
    const rejectedEntries = this.rejectedEntries
    const childChapterCounts = new Map<string, number>()
    archiveEntries.forEach((entry: NormalizedLocalLibraryEntry) => {
      const parentPath = dirname(entry.relativePath)
      if (parentPath.length > 0) {
        childChapterCounts.set(parentPath, (childChapterCounts.get(parentPath) ?? 0) + 1)
      }
    })
    Array.from(imageFolders.values()).forEach((group: ImageFolderGroup) => {
      const parentPath = dirname(group.folderPath)
      if (parentPath.length > 0) {
        childChapterCounts.set(parentPath, (childChapterCounts.get(parentPath) ?? 0) + 1)
      }
    })

    const candidatesBySeriesPath = new Map<string, ChapterCandidate[]>()
    archiveEntries.forEach((entry: NormalizedLocalLibraryEntry) => {
      const parentPath = dirname(entry.relativePath)
      const seriesPath = parentPath.length === 0 ? stripExtension(entry.relativePath) : parentPath
      addChapterCandidate(candidatesBySeriesPath, {
        kind: 'archive',
        seriesPath,
        chapterPath: entry.relativePath,
        archivePath: entry.relativePath,
        pages: [],
      })
    })
    Array.from(imageFolders.values()).forEach((group: ImageFolderGroup) => {
      addChapterCandidate(candidatesBySeriesPath, inferImageFolderChapter(group, childChapterCounts))
    })

    const series = Array.from(candidatesBySeriesPath.keys())
      .sort((left: string, right: string): number => compareNaturalPath(left, right))
      .map((seriesPath: string): LocalLibraryFolderSeries => {
        return createSeries(seriesPath, candidatesBySeriesPath.get(seriesPath) ?? [], sidecarMetadataBySeriesPath.get(seriesPath))
      })

    return {
      contract: createLocalLibraryFolderRootContract(rootName),
      series,
      rejectedEntries: rejectedEntries.sort((left: LocalLibraryFolderRejectedEntry, right: LocalLibraryFolderRejectedEntry): number => {
        return compareNaturalPath(left.relativePath, right.relativePath)
      }),
      sourceEntryCount: this.sourceEntryCount,
    }
  }
}

export function scanLocalLibraryFolderEntries(entries: LocalLibraryFolderEntry[], rootName?: string): LocalLibraryFolderScanResult {
  const scanner = new LocalLibraryFolderScanner()
  for (const entry of entries) scanner.add(entry)
  return scanner.finish(rootName)
}


export function reconcileLocalLibraryFolderAvailability(
  knownSeries: LocalLibraryFolderKnownSeries[],
  scanResult: LocalLibraryFolderScanResult,
): LocalLibraryFolderAvailability[] {
  const availableSeriesIds = new Set<string>(scanResult.series.map((series: LocalLibraryFolderSeries): string => series.id))
  return knownSeries.map((series: LocalLibraryFolderKnownSeries): LocalLibraryFolderAvailability => {
    return {
      id: series.id,
      status: availableSeriesIds.has(series.id) ? 'available' : 'missing',
    }
  })
}
