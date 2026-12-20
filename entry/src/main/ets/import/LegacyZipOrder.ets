import { comicArchiveExtractionRoot } from './ComicArchiveBookmarks'
import { parseComicZipPage } from './ComicZipPage'
import { compareNaturalPath, normalizeSortKey, sortImageEntryPaths } from './ImageSortUtils'

function localZipEntryPath(uri: string, root: string, indexed: boolean): string {
  if (indexed) {
    const entry = parseComicZipPage(uri)
    return entry?.archive === root ? entry.entry : ''
  }
  if (!uri.startsWith('file://')) return ''
  try {
    const path = decodeURIComponent(uri.substring('file://'.length))
    return path.startsWith(`${root}/`) ? path.substring(root.length + 1) : ''
  } catch (_error) {
    return ''
  }
}

/** Only the old character order (1, 10, 11, 2) is eligible for repair.
 * Stop on the first inversion of that order, common in new imports. */
export function legacyZipOrder(uris: string[]): number[] {
  const root = comicArchiveExtractionRoot(uris[0])
  if (root === undefined) return []
  const indexed = parseComicZipPage(uris[0]) !== undefined
  const paths: string[] = []
  let previous = ''
  let outOfOrder = false
  for (const uri of uris) {
    const path = localZipEntryPath(uri, root, indexed)
    if (!path) return []
    const key = normalizeSortKey(path)
    if (previous > key) return []
    previous = key
    if (!outOfOrder && paths.length > 0 && compareNaturalPath(paths[paths.length - 1], path) > 0) outOfOrder = true
    paths.push(path)
  }
  if (!outOfOrder) return []
  const ordered = sortImageEntryPaths(paths)
  if (ordered.length !== paths.length) return []
  const positions = new Map<string, number>()
  paths.forEach((path: string, index: number): void => { positions.set(path, index) })
  return ordered.map((path: string): number => positions.get(path) as number)
}
