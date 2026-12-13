import { fileIo as fs, fileUri } from '@kit.CoreFileKit'
import { image } from '@kit.ImageKit'

export interface CoverFile {
  path: string
  pixels: number
  description: string
}

// Use the actual file, not the smaller PixelMap decoded for display.
export async function inspectFile(uri: string): Promise<CoverFile | undefined> {
  try {
    const path = uri.startsWith('file://') ? new fileUri.FileUri(uri).path : uri
    if (!path.startsWith('/')) return undefined
    const source = image.createImageSource(path)
    try {
      const info = await source.getImageInfo()
      const bytes = (await fs.stat(path)).size
      const size = bytes < 1048576 ? Math.ceil(bytes / 1024) + ' KB' : (bytes / 1048576).toFixed(2) + ' MB'
      const format = info.mimeType.replace('image/', '').toUpperCase()
      return { path, pixels: info.size.width * info.size.height,
        description: `${info.size.width} × ${info.size.height} · ${format} · ${size}` }
    } finally { await source.release() }
  } catch {
    return undefined
  }
}
