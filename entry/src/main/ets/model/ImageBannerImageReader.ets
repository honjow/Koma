import { image } from '@kit.ImageKit'
import { deviceInfo } from '@kit.BasicServicesKit'
import { SourceBannerPixelReader } from './ImageBannerDetector'

export class SourceBannerImageReader implements SourceBannerPixelReader {
  width: number
  height: number
  private pixels: image.PixelMap

  constructor(pixels: image.PixelMap, width: number, height: number) {
    this.pixels = pixels
    this.width = width
    this.height = height
  }

  /** @throws 像素读取失败时向图片处理流程传播，由该流程回退原图。 */
  async readRegion(x: number, y: number, width: number, height: number): Promise<Uint8Array> {
    if (deviceInfo.sdkApiVersion >= 26) {
      if (deviceInfo.apiAvailable('26.0.0')) {
        // Copy only the candidate strip, never a second full long-comic bitmap.
        const buffer = new ArrayBuffer(width * height * 4)
        await this.pixels.readPixelsToArea({
          pixels: buffer, offset: 0, stride: width * 4,
          region: { x, y, size: { width, height } },
        })
        return new Uint8Array(buffer)
      }
    }
    // Keep the existing original-image fallback when region reads are unavailable.
    throw new Error('banner_region_read_unsupported')
  }
}
