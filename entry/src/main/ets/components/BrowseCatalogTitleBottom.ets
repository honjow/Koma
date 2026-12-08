import { AnimatorResult } from '@kit.ArkUI'
import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { BrowseRootSection, SourceBrowseState } from '../state/SourceBrowseState'
import { SourceCatalogPageChrome } from '../state/SourceCatalogPageChrome'
import { ThemeConstants } from '../theme/ThemeConstants'
import { ContentSidePadding, CutoutRect, viewportFromArea } from '../utils/ContentCutout'
import { SEARCH_TITLE_BOTTOM_HEIGHT, SearchTitleField } from './SearchTitleField'
import { KomaSegmentedControl } from './ui/KomaSegmentedControl'

const SEARCH_HANDOFF_DURATION_MS: number = 200

export interface BrowseCatalogTitleBottomParams {
  chrome: SourceCatalogPageChrome
  state: SourceBrowseState
  select: (section: BrowseRootSection) => void
}

/** The fixed HDS slot keeps the switcher above either list and lets the system supply its title material. */
@ComponentV2
struct BrowseCatalogTitleBottom {
  @Require @Param chrome: SourceCatalogPageChrome
  @Require @Param state: SourceBrowseState
  @Event select: (section: BrowseRootSection) => void = (_section: BrowseRootSection) => {}
  @Local private safeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  @Local private language: LanguageState = connectLanguageState()
  @Local private viewport?: CutoutRect = undefined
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

  private labels(): string[] {
    void this.language.effectiveLocale
    return [AppStrings.get('browse_private_sources_heading'), AppStrings.get('settings_row_sources_title')]
  }

  private sidePadding(): ContentSidePadding {
    return this.safeArea.sidePadding(ThemeConstants.SPACE_MD, this.viewport, false)
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Row() {
        KomaSegmentedControl({ labels: this.labels(), selectedIndex: this.state.displayedRootSection === 'libraries' ? 0 : 1, immersiveTitle: true,
          select: (index: number): void => { this.select(index === 0 ? 'libraries' : 'sources') } })
      }
      .width('100%')
      .height('100%')
      .padding({ left: this.sidePadding().left, right: this.sidePadding().right })
      .opacity(1 - this.searchProgress)
      .visibility(this.showSegments ? Visibility.Visible : Visibility.Hidden)
      .hitTestBehavior(this.chrome.searchExpanded ? HitTestMode.None : HitTestMode.Default)
      .accessibilityLevel(this.chrome.searchExpanded ? 'no-hide-descendants' : 'auto')

      if (this.showSearch) {
        Column() {
          SearchTitleField({ chrome: this.chrome.search, placeholder: AppStrings.get('source_catalog_search_placeholder'),
            focusOnShow: this.focusSearch })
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
    .height(SEARCH_TITLE_BOTTOM_HEIGHT)
    .onAreaChange((_old: Area, area: Area): void => { this.viewport = viewportFromArea(area) })
  }
}

@Builder
export function BrowseCatalogTitleBottomBuilder(params: BrowseCatalogTitleBottomParams) {
  BrowseCatalogTitleBottom({ chrome: params.chrome, state: params.state, select: params.select })
}
