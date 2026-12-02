import { util } from '@kit.ArkTS'
import { getBaseName, isComicZip, isSafeArchiveEntryPath } from './ImageSortUtils'
import { nativeComicArchive } from './NativeArchiveExtraction'

export { isComicZip } from './ImageSortUtils'

const PAGE_PREFIX = 'koma-zip-page://'
const COMIC_ZIP_PAGE_LIMIT = 128 * 1024 * 1024

export interface ComicZipPage {
  archive: string
  entry: string
}

export function comicZipPageUri(archive: string, entry: string, revision?: string): string {
  const base = PAGE_PREFIX + encodeURIComponent(archive) + '/' + encodeURIComponent(entry)
  return revision === undefined ? base : base + '/' + encodeURIComponent(revision)
}

export function parseComicZipPage(uri: string): ComicZipPage | undefined {
  if (!uri.startsWith(PAGE_PREFIX)) return undefined
  const parts = uri.substring(PAGE_PREFIX.length).split('/')
  if (parts.length !== 2 && parts.length !== 3) return undefined
  try {
    const archive = decodeURIComponent(parts[0])
    const entry = decodeURIComponent(parts[1])
    if (!archive.startsWith('/') || !isComicZip(archive) || archive.includes('\\') ||
      archive.split('/').includes('..') || archive.includes('\u0000') || !isSafeArchiveEntryPath(entry)) return undefined
    return { archive, entry }
  } catch (_error) {
    return undefined
  }
}

export function readComicZipPage(page: ComicZipPage): Promise<ArrayBuffer> {
  return readComicZipImage(page.archive, page.entry)
}

export function readComicZipImage(archive: string | number, entry: string): Promise<ArrayBuffer> {
  return nativeComicArchive.readZipEntry(archive, entry, COMIC_ZIP_PAGE_LIMIT)
}

export function copyComicZipImage(archive: string | number, entry: string, destination: string): Promise<void> {
  return nativeComicArchive.copyZipEntry(archive, entry, COMIC_ZIP_PAGE_LIMIT, destination)
}

export async function readComicZipInfo(archive: string): Promise<string> {
  const bytes = await nativeComicArchive.readZipEntry(archive, 'ComicInfo.xml', 4 * 1024 * 1024)
  return util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(bytes))
}

export function comicZipPageFilename(page: ComicZipPage): string {
  return getBaseName(page.entry)
}
