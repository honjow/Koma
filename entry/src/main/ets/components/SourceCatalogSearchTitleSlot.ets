import { AnimatorResult } from '@kit.ArkUI'
import { SourceCatalogPageChrome } from '../state/SourceCatalogPageChrome'

const SEARCH_HANDOFF_DURATION_MS: number = 200

/** Browse and source management crossfade their native controls in a fixed HDS slot. */
@ComponentV2
export struct SourceCatalogSearchTitleSlot {
  @Require @Param chrome: SourceCatalogPageChrome
  @Require @Param slotHeight: number
  @BuilderParam segments: () => void
  @BuilderParam search: (shouldFocus: () => boolean) => void
  @Local private searchProgress: number = 0
  @Local private showSearch: boolean = false
  @Local private showSegments: boolean = true
  @Local private focusSearch: boolean = false
  private searchAnimator?: AnimatorResult

  aboutToAppear(): void {
    this.showSearch = this.chrome.searchExpanded
    this.showSegments = !this.chrome.searchExpanded
    this.searchProgress = this.chrome.searchExpanded ? 1 : 0
    this.focusSearch = this.chrome.searchExpanded
  }

  aboutToDisappear(): void {
    const animator = this.searchAnimator
    this.searchAnimator = undefined
    animator?.cancel()
  }

  @Monitor('chrome.searchExpanded')
  private updateSearchPresentation(): void {
    const expanded = this.chrome.searchExpanded
    this.showSearch = true
    this.showSegments = true
    this.focusSearch = false

    // Implicit animation jumps to the endpoint in this HDS slot. Drive both layers from the native animator.
    const end = expanded ? 1 : 0
    const previous = this.searchAnimator
    const animator = this.getUIContext().createAnimator({
      duration: SEARCH_HANDOFF_DURATION_MS, easing: 'ease-out', delay: 0, fill: 'forwards',
      direction: 'normal', iterations: 1, begin: this.searchProgress, end,
    })
    this.searchAnimator = animator
    previous?.cancel()
    animator.onFrame = (progress: number): void => {
      if (this.searchAnimator === animator) this.searchProgress = progress
    }
    animator.onFinish = (): void => {
      if (this.searchAnimator !== animator || this.chrome.searchExpanded !== expanded) return
      this.searchAnimator = undefined
      this.searchProgress = end
      this.showSearch = expanded
      this.showSegments = !expanded
      this.focusSearch = expanded
    }
    animator.play()
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column() {
        this.segments()
      }
      .width('100%')
      .height('100%')
      .opacity(1 - this.searchProgress)
      .visibility(this.showSegments ? Visibility.Visible : Visibility.Hidden)
      .hitTestBehavior(this.chrome.searchExpanded ? HitTestMode.None : HitTestMode.Default)
      .accessibilityLevel(this.chrome.searchExpanded ? 'no-hide-descendants' : 'auto')

      if (this.showSearch) {
        Column() {
          // Read focus in the field builder after the fade, not as a snapshot when it mounts.
          this.search((): boolean => this.focusSearch)
        }
        .width('100%')
        .height('100%')
        // Fade at full size so the native material and its shadow are never clipped.
        .opacity(this.searchProgress)
        .hitTestBehavior(this.chrome.searchExpanded ? HitTestMode.Default : HitTestMode.None)
        .accessibilityLevel(this.chrome.searchExpanded ? 'auto' : 'no-hide-descendants')
      }
    }
    .width('100%')
    .height(this.slotHeight)
  }
}
