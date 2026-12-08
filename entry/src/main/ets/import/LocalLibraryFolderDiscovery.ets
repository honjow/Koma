import { fileIo as fs, fileUri, ListFileOptions } from '@kit.CoreFileKit'
import { LocalLibraryFolderEntry, LocalLibraryFolderScanResult, LocalLibraryFolderScanner } from '../model/LocalLibraryFolderContract'
import { getBaseName } from './ImageSortUtils'

function normalizePickedPath(value: string): string {
  let normalized = value.replace(/\\/g, '/').trim()
  while (normalized.length > 1 && normalized.endsWith('/')) {
    normalized = normalized.substring(0, normalized.length - 1)
  }
  return normalized
}

function decodePickerPathSegment(value: string): string {
  try {
    return decodeURIComponent(value)
  } catch (_err) {
    return value
  }
}

function normalizePickedFolderRelativePath(rootUri: string, listedPath: string): string {
  const normalizedRoot = normalizePickedPath(rootUri).replace(/\/+$/, '')
  let normalizedPath = normalizePickedPath(listedPath)
  if (normalizedPath.startsWith(`${normalizedRoot}/`)) {
    normalizedPath = normalizedPath.substring(normalizedRoot.length + 1)
  }
  normalizedPath = normalizedPath.replace(/^\/+/, '')
  return normalizedPath.split('/').map((segment: string): string => decodePickerPathSegment(segment)).join('/')
}

function joinPickedFolderUri(rootUri: string, relativePath: string): string {
  return `${normalizePickedPath(rootUri).replace(/\/+$/, '')}/${relativePath.split('/').map((segment: string): string => encodeURIComponent(segment)).join('/')}`
}

function isLocalLibraryMetadataPath(relativePath: string): boolean {
  const baseName = getBaseName(relativePath).toLocaleLowerCase()
  return baseName === 'metadata.json' ||
    baseName === 'series.json' ||
    baseName === 'comicinfo.json' ||
    baseName === 'comicinfo.xml' ||
    baseName === 'koma-metadata.json'
}

async function readPickedFolderText(entryUri: string): Promise<string | undefined> {
  try {
    return await fs.readText(entryUri, { encoding: 'utf-8' })
  } catch (_err) {
    return undefined
  }
}

interface PickedFolderEntry {
  entry: LocalLibraryFolderEntry
  descend: boolean
}

/** @throws 目录条目检查失败时向扫描流程传播，保留原有书库快照。 */
async function inspectPickedFolderEntry(rootUri: string, parent: string, parentUri: string,
  listedEntry: string): Promise<PickedFolderEntry | undefined> {
  const name = normalizePickedFolderRelativePath(parentUri, listedEntry).replace(/\/+$/, '')
  if (name.length === 0) return undefined
  const relativePath = parent.length === 0 ? name : parent + '/' + name
  const entryUri = listedEntry.includes('://') ? listedEntry : joinPickedFolderUri(rootUri, relativePath)
  const stat = await fs.stat(entryUri)
  if (stat.isDirectory()) {
    return { entry: { relativePath, kind: 'directory' }, descend: !(await fs.lstat(entryUri)).isSymbolicLink() }
  }
  const textContent = stat.size <= 1024 * 1024 && isLocalLibraryMetadataPath(relativePath) ?
    await readPickedFolderText(entryUri) : undefined
  return { entry: { relativePath, kind: 'file', byteSize: stat.size, textContent }, descend: false }
}

export async function discoverLocalLibraryFolder(rootUri: string, rootName: string): Promise<LocalLibraryFolderScanResult> {
  const listFileOptions: ListFileOptions = {
    recursion: false,
    listNum: 0,
  }
  // listFile accepts a sandbox path; retain the picker URI as the library identity.
  const scanPath = new fileUri.FileUri(rootUri).path
  const scanner = new LocalLibraryFolderScanner()
  const pending: string[] = ['']
  try {
    while (pending.length > 0) {
      const parent = pending.pop()!
      const parentUri = parent.length === 0 ? rootUri : joinPickedFolderUri(rootUri, parent)
      const directory = parent.length === 0 ? scanPath : new fileUri.FileUri(parentUri).path
      const listed = await fs.listFile(directory, listFileOptions)
      // Keep provider requests and sidecar buffers bounded, while preserving
      // the listing order used for resolving repeated metadata entries.
      for (let offset = 0; offset < listed.length; offset += 8) {
        const batch = await Promise.all(listed.slice(offset, offset + 8).map((path: string) =>
          inspectPickedFolderEntry(rootUri, parent, parentUri, path)))
        for (const inspected of batch) {
          if (inspected === undefined) continue
          scanner.add(inspected.entry)
          if (inspected.descend) pending.push(inspected.entry.relativePath)
        }
      }
    }
  } catch (_err) {
    // An unreadable entry is not evidence of deletion. Keep the previous snapshot.
    throw new Error('folder_scan_failed')
  }
  return scanner.finish(rootName)
}
