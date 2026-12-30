import { fileIo as fs } from '@kit.CoreFileKit'

export function validPageBookmarkId(id: string): boolean {
  return typeof id === 'string' && /^[a-zA-Z0-9_-]{1,100}$/.test(id)
}

export function matchesBookmarkImage(id: string, path: string | undefined): boolean {
  return validPageBookmarkId(id) && path === 'page-bookmarks/' + id + '.jpg'
}

export function hasBookmarkImage(filesDir: string, id: string, path: string | undefined): boolean {
  if (!matchesBookmarkImage(id, path)) return false
  try {
    const stat = fs.statSync(bookmarkImagePath(filesDir, id))
    return stat.isFile() && stat.size > 0
  } catch (_) {
    return false
  }
}

export function bookmarkDirectory(filesDir: string): string {
  return filesDir + '/page-bookmarks'
}

export function bookmarkImagePath(filesDir: string, id: string): string {
  return bookmarkDirectory(filesDir) + '/' + id + '.jpg'
}

// Only generated names are allowed. No path from a restored database is trusted.
export function removeBookmarkImages(filesDir: string, ids: string[]): void {
  for (const id of ids) {
    if (!validPageBookmarkId(id)) continue
    try {
      const path = bookmarkImagePath(filesDir, id)
      if (fs.accessSync(path)) fs.unlinkSync(path)
    } catch (_) {
      // Metadata has committed. A missing/unavailable derivative cannot undo that commit.
    }
  }
}
