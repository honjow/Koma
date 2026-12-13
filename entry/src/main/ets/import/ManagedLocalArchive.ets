import { common } from '@kit.AbilityKit'
import { fileUri, hash } from '@kit.CoreFileKit'
import { Comic, ComicSourceKind } from '../model/ComicModels'
import { komaContentStorageBase } from '../model/KomaContentStorage'
import { createArchiveExtractionCachePaths } from './ArchiveExtractionService'
import { parseComicZipPage } from './ComicZipPage'
import { parsePdfPageUri } from './PdfPageService'

// Migration, release, verification and export must agree about which
// directories belong to Koma. Never treat the selected external URI as a copy.
export const MANAGED_IMPORT_NAME = /^v1-[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i

export function filePath(uri: string): string {
  if (uri.startsWith('/')) return uri
  if (!uri.startsWith('file://')) return ''
  try {
    return uri.startsWith('file:///') ? decodeURIComponent(uri.substring(7)) : new fileUri.FileUri(uri).path
  } catch (_error) { return '' }
}

export function referencePath(uri: string): string {
  return parseComicZipPage(uri)?.archive ?? parsePdfPageUri(uri)?.path ?? filePath(uri)
}

export function within(path: string, root: string): boolean {
  return path === root || path.startsWith(root + '/')
}

function unsafePath(path: string): boolean {
  return path.includes('\\') || path.includes('\u0000') || /\/(?:\.{1,2})(?:\/|$)/.test(path)
}

export function managedRoot(path: string, bases: string[]): string | undefined {
  if (unsafePath(path)) return undefined
  for (const base of bases) {
    const prefix = base.replace(/\/+$/, '') + '/import/'
    if (!path.startsWith(prefix)) continue
    const name = path.substring(prefix.length).split('/')[0]
    if (MANAGED_IMPORT_NAME.test(name)) return prefix + name
  }
  return undefined
}

export function migrationRoot(path: string, context: common.Context, bases: string[], origin: string): string | undefined {
  const current = managedRoot(path, bases)
  if (current !== undefined) return current
  if (unsafePath(path)) return undefined
  // Pre-UUID imports used this exact origin-derived directory in cacheDir.
  const cache = createArchiveExtractionCachePaths(context.cacheDir, origin, origin).rootDir
  return within(path, cache) ? cache : undefined
}

/** Resolve the outer managed file, including for a chapter inside a nested
 * archive. A copy never falls back to the external picker URI. */
export function managedLocalArchivePath(context: common.Context, comic: Comic, firstPageUri: string): string {
  if (comic.sourceKind !== ComicSourceKind.LOCAL_ARCHIVE || comic.localImportOrigin?.linkedArchiveHash !== undefined) {
    throw new Error('local_copy_missing')
  }
  const origin = comic.localImportOrigin?.sourceUris[0] ?? comic.sourcePath
  const root = migrationRoot(referencePath(firstPageUri), context,
    [context.filesDir, komaContentStorageBase(context)], origin)
  if (root === undefined) throw new Error('local_copy_missing')
  return root + (/\.pdf$/i.test(origin) ? '/document.pdf' : '/archive.zip')
}

/** @throws 副本无法读取时由导入匹配流程决定是否保留原有章节位置。 */
export async function managedLocalArchiveHash(context: common.Context, comic: Comic): Promise<string> {
  const path = managedLocalArchivePath(context, comic, comic.chapters[0]?.pages[0]?.uri ?? '')
  return (await hash.hash(path, 'sha256')).toLowerCase()
}
