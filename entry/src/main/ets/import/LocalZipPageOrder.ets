import { taskpool } from '@kit.ArkTS'
import { Chapter, Comic, ComicSourceKind, Page } from '../model/ComicModels'
import { isComicZip } from './ImageSortUtils'
import { legacyZipOrder } from './LegacyZipOrder'

/** Safe to repair only persisted ZIP/CBZ catalogs. Folder archives rebuild their
 * page list from the granted original when opened. */
export function isPersistedLocalZip(comic: Comic): boolean {
  return comic.sourceKind === ComicSourceKind.LOCAL_ARCHIVE && comic.localImportOrigin?.linkedArchiveHash === undefined &&
    isComicZip(comic.localImportOrigin?.sourceUris[0] ?? comic.sourcePath)
}

@Concurrent
function scanZipOrders(batch: string[][]): number[][] {
  return batch.map(legacyZipOrder)
}

interface ZipScan {
  index: number
  chapter: Chapter
  pages: Page[]
  uris: string[]
  ids: string[]
}

export interface LocalZipRepair extends ZipScan {
  ordered: Page[]
  orderedIds: string[]
}

/** Check again inside the write guard. A catalog may have changed while the
 * task was running, even when the same book and chapter are still open. */
export function matchesLocalZipRepair(chapters: Chapter[], scan: ZipScan): boolean {
  const chapter = chapters[scan.index]
  return chapter === scan.chapter && chapter.pages === scan.pages && chapter.pageCount === scan.uris.length &&
    chapter.pages.length === scan.uris.length && chapter.pages.every((page: Page, i: number): boolean =>
      page.id === scan.ids[i] && page.uri === scan.uris[i])
}

function reindexPage(page: Page, index: number): Page {
  if (page.index === index) return page
  return {
    id: page.id, comicId: page.comicId, chapterId: page.chapterId, index,
    fileName: page.fileName, uri: page.uri, sortKey: page.sortKey,
    width: page.width, height: page.height, byteSize: page.byteSize, sourceText: page.sourceText,
    sourceTextRequest: page.sourceTextRequest, sourceTextOverlay: page.sourceTextOverlay,
    requiredImageDecode: page.requiredImageDecode,
  }
}

/** Send only URIs to the worker. Batch small chapters, keeping each chapter
 * intact so legacy order is checked across every page boundary.
 * @throws 页序任务失败时由阅读器保留原目录，导出流程停止本次导出。 */
export async function prepareLocalZipRepairs(chapters: Chapter[], active: () => boolean): Promise<LocalZipRepair[]> {
  const repairs: LocalZipRepair[] = []
  let next = 0
  while (next < chapters.length) {
    if (!active()) return []
    const batch: ZipScan[] = []
    let count = 0
    let deadline = Date.now() + 3
    while (next < chapters.length && count < 1024) {
      const index = next++
      const chapter = chapters[index]
      const pages = chapter.pages
      if (pages.length < 2 || chapter.pageCount !== pages.length) continue
      const uris: string[] = []
      const ids: string[] = []
      for (const page of pages) {
        uris.push(page.uri)
        ids.push(page.id)
        if (++count % 128 === 0 && Date.now() >= deadline) {
          await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 0) })
          if (!active()) return []
          deadline = Date.now() + 3
        }
      }
      batch.push({ index, chapter, pages, uris, ids })
    }
    if (!batch.length) continue
    const orders = await taskpool.execute(scanZipOrders, batch.map((scan: ZipScan): string[] => scan.uris)) as number[][]
    if (!active()) return []
    deadline = Date.now() + 3
    for (let i = 0; i < batch.length; i++) {
      const scan = batch[i]
      const order = orders[i]
      if (order.length === 0 || new Set(scan.ids).size !== order.length) continue
      const ordered: Page[] = []
      const orderedIds: string[] = []
      for (const position of order) {
        if (ordered.length % 128 === 0 && Date.now() >= deadline) {
          await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 0) })
          if (!active()) return []
          deadline = Date.now() + 3
        }
        ordered.push(reindexPage(scan.pages[position], ordered.length))
        orderedIds.push(scan.ids[position])
      }
      if (!matchesLocalZipRepair(chapters, scan)) return []
      repairs.push({ index: scan.index, chapter: scan.chapter, pages: scan.pages, uris: scan.uris,
        ids: scan.ids, ordered, orderedIds })
    }
  }
  return repairs
}
