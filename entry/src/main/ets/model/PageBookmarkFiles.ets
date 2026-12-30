import { fileIo as fs } from '@kit.CoreFileKit'

export function validPageBookmarkId(id: string): boolean {
  return typeof id === 'string' && /^[a-zA-Z0-9_-]{1,100}$/.test(id)
}

// Separate the new JPEG from the decoder-sized legacy file. Both ArkUI's
// image cache and the gallery row key must see a different URI after repair.
export function bookmarkImageName(id: string): string {
  return 'page-bookmarks/' + id + '.v3.jpg'
}

export function matchesBookmarkImage(id: string, path: string | undefined): boolean {
  return validPageBookmarkId(id) && (path === 'page-bookmarks/' + id + '.jpg' ||
    path === 'page-bookmarks/' + id + '.v2.jpg' || path === bookmarkImageName(id))
}

export function hasBookmarkImage(filesDir: string, id: string, path: string | undefined): boolean {
  if (!matchesBookmarkImage(id, path)) return false
  try {
    const stat = fs.statSync(filesDir + '/' + path)
    return stat.isFile() && stat.size > 0
  } catch (_) {
    return false
  }
}

export function bookmarkDirectory(filesDir: string): string {
  return filesDir + '/page-bookmarks'
}

export function removeLegacyBookmarkImage(filesDir: string, id: string): void {
  if (!validPageBookmarkId(id)) return
  const base = bookmarkDirectory(filesDir) + '/' + id
  unlinkImage(base + '.jpg')
  unlinkImage(base + '.v2.jpg')
}

function unlinkImage(path: string): void {
  try {
    if (fs.accessSync(path)) fs.unlinkSync(path)
  } catch (_) {
    // Cleanup after commit must not turn success into a failed edit.
  }
}

// Never unlink a path supplied by an imported row.
export function removeBookmarkImages(filesDir: string, ids: string[]): void {
  for (const id of ids) {
    if (!validPageBookmarkId(id)) continue
    removeLegacyBookmarkImage(filesDir, id)
    unlinkImage(filesDir + '/' + bookmarkImageName(id))
  }
}
