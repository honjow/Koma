import { ReaderImageCropBounds, ReaderImageCropSource } from '@reader-kit/core'
import { image } from '@kit.ImageKit'
import { ReaderPageCropService } from '../model/ReaderPageCropService'
import { KomaReaderCropRule, readerCropMatchesPageShape } from '../model/ReaderManualCrop'

/** Koma owns detector strength/cache; reader-kit only consumes normalized bounds. */
export class KomaReaderCropSource implements ReaderImageCropSource {
  private path: string
  private strength: () => string
  private manual: () => KomaReaderCropRule | undefined
  private automatic: () => boolean

  constructor(path: string, strength: () => string,
    manual: () => KomaReaderCropRule | undefined = () => undefined,
    automatic: () => boolean = () => true) {
    this.path = path.startsWith('file://') ? path.substring('file://'.length) : path
    this.strength = strength
    this.manual = manual
    this.automatic = automatic
  }

  async read(): Promise<ReaderImageCropBounds> {
    const rule = this.manual()
    if (rule !== undefined) {
      if (!rule.bounds.applied()) return new ReaderImageCropBounds()
      let source: image.ImageSource | undefined = undefined
      try {
        source = image.createImageSource(this.path)
        const size = (await source.getImageInfo()).size
        return readerCropMatchesPageShape(rule.pageRatio, size.width / size.height)
          ? rule.bounds.copy() : new ReaderImageCropBounds()
      } catch (_error) {
        return new ReaderImageCropBounds()
      } finally {
        await source?.release().catch((): void => {})
      }
    }
    if (!this.automatic()) return new ReaderImageCropBounds()
    const bounds = await ReaderPageCropService.detectFile(this.path, this.strength())
    return new ReaderImageCropBounds(bounds.left, bounds.top, bounds.right, bounds.bottom)
  }
}
