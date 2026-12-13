import { Chapter, Comic, ComicSourceKind, Page } from '../model/ComicModels'
import { comicArchiveExtractionRoot } from './ComicArchiveBookmarks'
import { parseComicZipPage } from './ComicZipPage'
import { compareNaturalPath, isComicZip, normalizeSortKey, sortImageEntryPaths } from './ImageSortUtils'

/** Safe to repair only persisted ZIP/CBZ catalogs. Folder archives rebuild their
 * page list from the granted original when opened. */
export function isPersistedLocalZip(comic: Comic): boolean {
  return comic.sourceKind === ComicSourceKind.LOCAL_ARCHIVE && comic.localImportOrigin?.linkedArchiveHash === undefined &&
    isComicZip(comic.localImportOrigin?.sourceUris[0] ?? comic.sourcePath)
}

function localZipEntryPath(page: Page, root: string, indexed: boolean): string {
  if (indexed) {
    const entry = parseComicZipPage(page.uri)
    return entry?.archive === root ? entry.entry : ''
  }
  if (!page.uri.startsWith('file://')) return ''
  try {
    const path = decodeURIComponent(page.uri.substring('file://'.length))
    return path.startsWith(`${root}/`) ? path.substring(root.length + 1) : ''
  } catch (_error) {
    return ''
  }
}

/** Repair the old character order (1, 10, 11, 2) using the same entry sort as
 * import. Keep page IDs on the original images so progress and crop rules can
 * follow the image. Only rewrite a complete, unambiguous chapter. */
export function correctedLocalZipPages(chapter: Chapter): Page[] | undefined {
  const pages = chapter.pages
  if (pages.length < 2 || chapter.pageCount !== pages.length) return undefined
  const firstUri = pages[0].uri
  const root = comicArchiveExtractionRoot(firstUri)
  if (root === undefined) return undefined
  const indexed = parseComicZipPage(firstUri) !== undefined
  const paths = pages.map((page: Page): string => localZipEntryPath(page, root, indexed))
  if (paths.some((path: string): boolean => path.length === 0)) return undefined

  let outOfOrder = false
  for (let index = 1; index < paths.length; index += 1) {
    const left = paths[index - 1]
    const right = paths[index]
    if (normalizeSortKey(left) > normalizeSortKey(right)) return undefined
    if (compareNaturalPath(left, right) > 0) outOfOrder = true
  }
  if (!outOfOrder || new Set(pages.map((page: Page): string => page.id)).size !== pages.length) return undefined

  const ordered = sortImageEntryPaths(paths)
  if (ordered.length !== pages.length) return undefined
  const pageByPath = new Map<string, Page>()
  paths.forEach((path: string, index: number): void => { pageByPath.set(path, pages[index]) })
  return ordered.map((path: string, index: number): Page => {
    const previous = pageByPath.get(path) as Page
    if (previous.index === index) return previous
    const page = JSON.parse(JSON.stringify(previous)) as Page
    page.index = index
    return page
  })
}
