// Matches the exports registered by comic_archive_module.cpp.
export interface ComicZipEntry {
  path: string
  size: number
  hash: string
}

export function extract(source: string, destination: string): Promise<void>
export function listZip(source: string | number): Promise<ComicZipEntry[]>
export function listZipSync(source: string, hash: boolean): ComicZipEntry[]
export function readZipEntry(source: string | number, path: string, limit: number): Promise<ArrayBuffer>
export function readZipPrefix(source: string, path: string, limit: number): Promise<ArrayBuffer>
export function copyZipEntry(source: string | number, path: string, limit: number, destination: string): Promise<void>
export function writeZip(destination: string, files: string[], metadata: string): Promise<void>
