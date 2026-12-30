import type { ReaderSessionConfig } from './ReaderSessionStore'

export interface PageAnchor {
  pageKey: string
  pageUrlHash: string
  entryPath: string
  dhash?: string
}

export interface PageBookmark extends PageAnchor {
  id: string
  comicId: string
  chapterId: string
  chapterTitle: string
  chapterIndex: number
  sourceIndex: number
  pageCount: number
  thumbPath?: string
  note: string
  createdAt: number
  updatedAt: number
}

export function canChangePageBookmarks(accessible: boolean, incognito: boolean): boolean {
  return accessible && !incognito
}

// Keep URLs, query credentials, and sandbox roots out of both the table and the backup.
function pageFingerprint(value: string): string {
  if (!value) return ''
  let a = 2166136261
  let b = 5381
  for (let i = 0; i < value.length; i++) {
    a = Math.imul(a ^ value.charCodeAt(i), 16777619)
    b = Math.imul(b, 33) ^ value.charCodeAt(i)
  }
  return (a >>> 0).toString(16).padStart(8, '0') + (b >>> 0).toString(16).padStart(8, '0')
}

export function pageAnchors(config: ReaderSessionConfig): PageAnchor[] {
  return config.pageUris.map((uri: string, index: number): PageAnchor => {
    const key = config.pageIds?.[index] || config.chapterId + ':' + index
    const original = config.sourceOriginalImageUris?.[index] || uri
    let entry = ''
    if (original.startsWith('koma-zip-page://')) {
      try {
        entry = decodeURIComponent(original.split('/')[3] ?? '')
      } catch (_) {
        entry = ''
      }
    } else if (original.startsWith('/') && /\.(zip|cbz)#/i.test(original)) {
      entry = original.substring(original.indexOf('#') + 1)
    }
    // Loose local files can change at the same ordinal. Archive entries retain their portable identity.
    const local = original.startsWith('/') || original.startsWith('file:///')
    const url = /^https?:\/\//i.test(original) ? original.split('#')[0] : (local && !entry ? original : '')
    return { pageKey: /[?\\]|:\/\/|^\//.test(key) ? 'key-' + pageFingerprint(key) : key,
      pageUrlHash: pageFingerprint(url), entryPath: entry }
  })
}

// Hydrated source pages, folder archives and the adapter fallback all number pages.
// Their keys are positions, never evidence of identity after an insertion.
function ordinal(key: string): boolean {
  return /^(?:\d+|page[-:]?\d+)$|(?:-page-|:page:|:)\d+$/i.test(key)
}

function compatibleHash(mark: PageAnchor, page: PageAnchor): boolean {
  return !mark.dhash || !page.dhash || mark.dhash === page.dhash
}

export function resolvePageBookmark(mark: PageBookmark, pages: PageAnchor[]): number {
  const stable = !!mark.pageKey && !ordinal(mark.pageKey)
  // A unique stable key survives CDN changes. A reused CDN URL cannot outvote it.
  if (stable) {
    const first = pages.findIndex((p: PageAnchor): boolean => p.pageKey === mark.pageKey)
    if (first >= 0) {
      if (pages.some((p: PageAnchor, i: number): boolean => i !== first && p.pageKey === mark.pageKey)) return -1
      return compatibleHash(mark, pages[first]) ? first : -1
    }
  }
  let found = -1
  for (let i = 0; i < pages.length; i++) {
    const p = pages[i]
    const url = !!mark.pageUrlHash && mark.pageUrlHash === p.pageUrlHash
    const entry = !!mark.entryPath && mark.entryPath === p.entryPath
    if (!url && !entry) continue
    if (found >= 0 || !compatibleHash(mark, p) || (mark.pageUrlHash && p.pageUrlHash && !url) ||
      (mark.entryPath && p.entryPath && !entry)) return -1
    found = i
  }
  if (found >= 0) return found
  const at = pages[mark.sourceIndex]
  if (!at || pages.length !== mark.pageCount || !compatibleHash(mark, at) ||
    (mark.pageUrlHash && at.pageUrlHash) || (mark.entryPath && at.entryPath) ||
    (stable && at.pageKey && !ordinal(at.pageKey))) return -1
  return mark.sourceIndex
}

// One immutable bookmark list per work. Resolve each prepared chapter once,
// including misses. A replacement catalog has a different config identity.
export class PageBookmarkIndex {
  private readonly chapters = new Map<string, PageBookmark[]>()
  private readonly resolved = new WeakMap<ReaderSessionConfig, Map<number, PageBookmark>>()

  constructor(marks: PageBookmark[]) {
    for (const mark of marks) {
      const chapter = this.chapters.get(mark.chapterId)
      if (chapter) chapter.push(mark)
      else this.chapters.set(mark.chapterId, [mark])
    }
  }

  at(config: ReaderSessionConfig, index: number): PageBookmark | undefined {
    const chapter = this.chapters.get(config.chapterId)
    if (!chapter || index < 0 || index >= config.totalPages) return undefined
    let matches = this.resolved.get(config)
    if (!matches) {
      matches = new Map<number, PageBookmark>()
      const pages = pageAnchors(config)
      for (const mark of chapter) {
        if (mark.comicId !== config.comicId) continue
        const target = resolvePageBookmark(mark, pages)
        if (target >= 0 && !matches.has(target)) matches.set(target, mark)
      }
      this.resolved.set(config, matches)
    }
    return matches.get(index)
  }
}
