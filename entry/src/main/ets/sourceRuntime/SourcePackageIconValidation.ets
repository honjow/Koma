import { image } from '@kit.ImageKit'

// Validate complete decodability while keeping the temporary pixel map tiny.
// The owner of this task releases both ImageKit objects on the same thread.
@Concurrent
export async function decodeSourcePackageIcon(icon: string | ArrayBuffer, maxPixels: number): Promise<boolean> {
  let source: image.ImageSource | undefined = undefined
  let pixels: image.PixelMap | undefined = undefined
  try {
    source = typeof icon === 'string' ? image.createImageSource(icon) : image.createImageSource(icon)
    const info = await source.getImageInfo()
    const width = info.size.width
    const height = info.size.height
    if (width <= 0 || height <= 0 || width * height > maxPixels) return false
    pixels = await source.createPixelMap({ desiredSize: { width: 1, height: 1 } })
    return true
  } catch (_error) {
    return false
  } finally {
    if (pixels !== undefined) {
      try { await pixels.release() } catch (_error) {}
    }
    if (source !== undefined) {
      try { await source.release() } catch (_error) {}
    }
  }
}
