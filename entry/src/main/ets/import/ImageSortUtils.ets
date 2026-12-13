export const SUPPORTED_ARCHIVE_EXTENSIONS: string[] = ['.cbz', '.zip', '.rar', '.cbr', '.7z', '.cb7', '.tar', '.cbt', '.epub', '.pdf']
// HEIC can be produced by download export; allow it back through local import.
// Actual HEIF decoding remains dependent on the device's image capabilities.
export const SUPPORTED_IMAGE_EXTENSIONS: string[] = ['.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp', '.avif', '.heic', '.heif']

export interface NaturalSortToken {
  text: string
  numberValue?: number
}

export function normalizeSortKey(value: string): string {
  return value.trim().toLocaleLowerCase()
}

function normalizePathSeparator(value: string): string {
  return value.replace(/\\/g, '/')
}

export function archiveImageSuffix(data: Uint8Array): string {
  if (data[0] === 0xff && data[1] === 0xd8) return 'jpg'
  if (data[0] === 0x89 && data[1] === 0x50 && data[2] === 0x4e && data[3] === 0x47) return 'png'
  const header = Array.from(data).map((value: number): string => String.fromCharCode(value)).join('')
  if (header.startsWith('GIF8')) return 'gif'
  if (header.startsWith('RIFF') && header.substring(8, 12) === 'WEBP') return 'webp'
  if (header.startsWith('BM')) return 'bmp'
  if (header.substring(4, 8) === 'ftyp') {
    if (header.includes('avif') || header.includes('avis')) return 'avif'
    if (header.includes('heic') || header.includes('heix') || header.includes('mif1')) return 'heic'
  }
  throw new Error('chapter_export_image_format_unknown')
}

export function getBaseName(path: string): string {
  const normalized = normalizePathSeparator(path).trim()
  const parts = normalized.split('/').filter((part: string) => part.length > 0)
  if (parts.length === 0) {
    return normalized
  }
  return parts[parts.length - 1]
}

export function getExtension(path: string): string {
  const baseName = getBaseName(path)
  const dotIndex = baseName.lastIndexOf('.')
  if (dotIndex <= 0 || dotIndex === baseName.length - 1) {
    return ''
  }
  return baseName.substring(dotIndex).toLocaleLowerCase()
}

export function stripExtension(path: string): string {
  const baseName = getBaseName(path)
  const dotIndex = baseName.lastIndexOf('.')
  if (dotIndex <= 0) {
    return baseName
  }
  return baseName.substring(0, dotIndex)
}

export function isSupportedArchivePath(path: string): boolean {
  const extension = getExtension(path)
  return SUPPORTED_ARCHIVE_EXTENSIONS.indexOf(extension) >= 0
}

export function isComicZip(path: string): boolean {
  try { return /\.(zip|cbz)$/i.test(decodeURIComponent(path)) } catch (_error) { return /\.(zip|cbz)$/i.test(path) }
}

export function isEpubArchivePath(path: string): boolean {
  return /\.epub$/i.test(path.replace(/%2e/ig, '.'))
}

export function isPdfArchivePath(path: string): boolean {
  return /\.pdf$/i.test(path.replace(/%2e/ig, '.'))
}

export function isSupportedImagePath(path: string): boolean {
  const extension = getExtension(path)
  return SUPPORTED_IMAGE_EXTENSIONS.indexOf(extension) >= 0
}

export function isSafeArchiveEntryPath(path: string): boolean {
  const normalized = normalizePathSeparator(path).trim()
  if (normalized.length === 0 || normalized.startsWith('/')) {
    return false
  }
  const parts = normalized.split('/')
  for (const part of parts) {
    if (part === '..') {
      return false
    }
  }
  return true
}

export function naturalSortTokens(value: string): NaturalSortToken[] {
  const trimmed = normalizePathSeparator(value).trim()
  const normalized = trimmed.toLowerCase() === trimmed ? trimmed : trimmed.toLocaleLowerCase()
  const tokens: NaturalSortToken[] = []
  let index = 0

  while (index < normalized.length) {
    const code = normalized.charCodeAt(index)
    const isDigit = code >= 48 && code <= 57
    let end = index + 1
    while (end < normalized.length) {
      const nextCode = normalized.charCodeAt(end)
      const nextIsDigit = nextCode >= 48 && nextCode <= 57
      if (nextIsDigit !== isDigit) {
        break
      }
      end += 1
    }

    const text = normalized.substring(index, end)
    if (isDigit) {
      tokens.push({ text, numberValue: Number(text) })
    } else {
      tokens.push({ text })
    }
    index = end
  }

  return tokens
}

export function compareNaturalPath(a: string, b: string): number {
  return compareNaturalPathTokens(a, b, naturalSortTokens(a), naturalSortTokens(b))
}

export function compareNaturalPathTokens(a: string, b: string, aTokens: NaturalSortToken[], bTokens: NaturalSortToken[],
  collator?: Intl.Collator): number {
  const count = Math.min(aTokens.length, bTokens.length)

  for (let index = 0; index < count; index += 1) {
    const left = aTokens[index]
    const right = bTokens[index]
    if (left.numberValue !== undefined && right.numberValue !== undefined) {
      if (left.numberValue !== right.numberValue) {
        return left.numberValue - right.numberValue
      }
      if (left.text.length !== right.text.length) {
        return left.text.length - right.text.length
      }
      continue
    }

    if (left.text === right.text) continue
    const textCompare = collator ? collator.compare(left.text, right.text) : left.text.localeCompare(right.text)
    if (textCompare !== 0) {
      return textCompare
    }
  }

  if (aTokens.length !== bTokens.length) {
    return aTokens.length - bTokens.length
  }
  return collator ? collator.compare(a, b) : a.localeCompare(b)
}

export function sortImageEntryPaths(paths: string[]): string[] {
  const seenPaths = new Set<string>()
  const tokens = new Map<string, NaturalSortToken[]>()
  const images = paths
    .filter((path: string) => isSafeArchiveEntryPath(path) && isSupportedImagePath(path))
    .filter((path: string) => {
      if (seenPaths.has(path)) {
        return false
      }
      seenPaths.add(path)
      tokens.set(path, naturalSortTokens(path))
      return true
    })
  // Tokenize each accepted path once. Numeric widths, collation and stable ties are unchanged.
  return images.sort((a: string, b: string): number => compareNaturalPathTokens(a, b, tokens.get(a)!, tokens.get(b)!))
}
