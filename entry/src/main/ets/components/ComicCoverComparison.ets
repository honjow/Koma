import { RectShape } from '@kit.ArkUI'
import { Comic } from '../model/ComicModels'
import { ThemeConstants } from '../theme/ThemeConstants'
import { CachedCoverImage } from './CachedCoverImage'
import { KomaSegmentedControl } from './ui/KomaSegmentedControl'

export const COMPARE_HEIGHT = ThemeConstants.BUTTON_HEIGHT + 2 * ThemeConstants.SPACE_XS

// Both sheets keep their own choice. The preview owns only the transient drag.
@ComponentV2
export struct ComicCoverComparison {
  @Param @Require comic: Comic
  @Param @Require labels: string[]
  @Param baseCover: string = ''
  @Param candidate: string = ''
  @Param sourceImageId: string = ''
  @Param previewHeight: number = 232
  @Param active: boolean = true
  @Param showingEnhanced: boolean = false
  @Event onCandidateReady: () => void = () => {}
  @Event onCandidateError: () => void = () => {}
  @Event onSelect: (candidate: boolean) => void = () => {}
  @Local private candidateRatio: number = 0
  @Local private originalRatio: number = 0
  @Local private readyEnhancedUri: string = ''
  @Local private previewWidth: number = 0
  @Local private split: number = -1
  @Local private coverSelection: boolean | undefined = undefined
  private tracking: boolean = false
  private startX: number = 0
  private startY: number = 0

  @Monitor('candidate', 'active', 'baseCover')
  private previewChanged(): void {
    this.endComparison()
    if (this.readyEnhancedUri !== this.candidate) {
      this.readyEnhancedUri = ''
      this.candidateRatio = 0
    }
  }

  private fittedWidth(): number {
    return Math.min(this.previewWidth, this.previewHeight * Math.max(this.originalRatio, this.candidateRatio))
  }

  private fittedHeight(): number {
    const ratio = Math.min(this.originalRatio, this.candidateRatio)
    return ratio > 0 ? Math.min(this.previewHeight, this.previewWidth / ratio) : this.previewHeight
  }

  private dividerX(): number {
    return this.previewWidth / 2 + (this.split - 0.5) * this.fittedWidth()
  }

  private endComparison(): void {
    this.tracking = false
    this.coverSelection = undefined
    this.split = -1
  }

  private comparisonReady(): boolean {
    return this.active && this.previewWidth > 0 && this.originalRatio > 0 &&
      this.readyEnhancedUri.length > 0 && this.readyEnhancedUri === this.candidate
  }

  // Preview selection follows the larger side. A cancelled touch keeps the committed selection.
  private touchCover(event: TouchEvent): void {
    if (event.type === TouchType.Up) {
      if (this.coverSelection !== undefined) this.onSelect(this.coverSelection)
      this.endComparison()
      return
    }
    if (event.type === TouchType.Cancel || event.touches.length !== 1 || !this.comparisonReady()) {
      this.endComparison()
      return
    }
    if (event.type !== TouchType.Down && this.coverSelection === undefined) return
    const width = this.fittedWidth()
    const touch = event.touches[0]
    const center = this.previewWidth / 2
    const dx = touch.x - center
    if (event.type === TouchType.Down && (Math.abs(dx) > width / 2 ||
      Math.abs(touch.y - this.previewHeight / 2) > this.fittedHeight() / 2)) return
    // Both images share the preview center. Allow only native float precision
    // there, so a tie keeps the selection even with fractional image margins.
    const tied = Math.abs(dx) <= center * (2 ** -23)
    this.split = tied ? 0.5 : Math.max(0, Math.min(1, 0.5 + dx / width))
    this.coverSelection = tied ? this.showingEnhanced : dx > 0
  }

  // Observe only. Native segment selection owns taps, drag settlement and cancellation.
  private observeComparison(event: TouchEvent): void {
    if (event.type === TouchType.Up || event.type === TouchType.Cancel || event.touches.length !== 1 ||
      !this.comparisonReady()) {
      this.endComparison()
      return
    }
    const touch = event.touches[0]
    if (event.type === TouchType.Down) {
      this.startX = touch.x
      this.startY = touch.y
      this.tracking = true
    } else if (event.type === TouchType.Move && this.tracking) {
      if (this.split < 0) {
        const dx = Math.abs(touch.x - this.startX)
        const dy = Math.abs(touch.y - this.startY)
        if (Math.max(dx, dy) < 5) return
        if (dy >= dx) {
          this.endComparison()
          return
        }
      }
      // Map the two item centers to the image edges, excluding outer and button padding.
      const travel = this.previewWidth / 2 - 2 * ThemeConstants.SPACE_XS
      if (travel > 0) this.split = Math.max(0, Math.min(1, 0.5 + (touch.x - this.previewWidth / 2) / travel))
    }
  }

  @Builder
  private PreviewImage(uri: string, enhanced: boolean) {
    CachedCoverImage({
      uri: uri,
      roundedPreviewHeight: this.previewHeight,
      objectFit: ImageFit.Contain,
      coverOwnerId: this.comic.id,
      sourceRuntimeId: this.comic.sourceRuntimeId ?? '',
      sourceImageId: this.sourceImageId,
      sourceKind: this.comic.sourceKind,
      remoteServerId: this.comic.remoteServerId ?? '',
      sourceMangaUrl: this.comic.sourcePath,
      decodeMaxEdge: 960,
      onError: (): void => { if (enhanced && uri === this.candidate) this.onCandidateError() },
      onPreviewReady: (ratio: number): void => {
        if (enhanced && uri === this.candidate) {
          this.candidateRatio = ratio
          this.readyEnhancedUri = uri
          this.onCandidateReady()
        }
        if (!enhanced && uri === this.baseCover) this.originalRatio = ratio
      },
    })
  }

  build() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      Stack() {
        // Different editions can have different aspect ratios. Clip each side
        // independently so a narrower candidate never exposes the old edges.
        Stack() {
          this.PreviewImage(this.baseCover, false)
        }
        .width('100%').height('100%')
        .opacity(this.split >= 0 || !this.showingEnhanced || !this.readyEnhancedUri ? 1 : 0)
        .clipShape(this.split >= 0 ? new RectShape({
          width: this.previewWidth - this.dividerX(), height: this.previewHeight,
        }).offset({ x: this.dividerX(), y: 0 }) : undefined)
        ForEach(this.candidate.length > 0 ? [this.candidate] : [], (uri: string) => {
          Stack() {
            this.PreviewImage(uri, true)
          }
          .width('100%').height('100%')
          .opacity(this.split >= 0 || this.showingEnhanced ? 1 : 0)
          .clipShape(this.split >= 0 ? new RectShape({ width: this.dividerX(), height: this.previewHeight }) : undefined)
        }, (uri: string) => uri)
        if (this.split >= 0) {
          Stack() {
            Row()
              .width(2).height('100%')
              .backgroundColor(Color.White)
              .shadow({ radius: 2, color: '#99000000' })
              .translate({ x: (this.split - 0.5) * this.fittedWidth() })
          }
          .width(this.fittedWidth()).height(this.fittedHeight())
          .borderRadius(ThemeConstants.RADIUS_COVER).clip(true)
          .hitTestBehavior(HitTestMode.None)
        }
      }.width('100%').height(this.previewHeight)
      .onTouch((event: TouchEvent): void => { this.touchCover(event) })
      .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
        this.previewWidth = Number(size.width)
        this.endComparison()
      })
      // Preserve geometry across idle, queued, processing, failure and preview.
      Column() {
        KomaSegmentedControl({ labels: this.labels,
          nativeDragSelection: true, selectedIndex: (this.coverSelection ?? this.showingEnhanced) ? 1 : 0,
          select: (index: number): void => { this.onSelect(index === 1) } })
          .visibility(this.candidate.length > 0 ? Visibility.Visible : Visibility.Hidden)
      }.width('100%').height(COMPARE_HEIGHT)
      .onTouch((event: TouchEvent): void => { this.observeComparison(event) })
    }.width('100%')
  }
}
