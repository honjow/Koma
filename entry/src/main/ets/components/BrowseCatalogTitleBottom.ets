import { SourceCatalogHeaderActions, SourceCatalogHeaderActionsParams } from './SourceCatalogHeaderActions'
import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { BrowseRootSection, SourceBrowseState } from '../state/SourceBrowseState'
import { SourceCatalogPageChrome } from '../state/SourceCatalogPageChrome'
import { ThemeConstants } from '../theme/ThemeConstants'
import { ContentSidePadding, CutoutRect, viewportFromArea } from '../utils/ContentCutout'
import { SEARCH_TITLE_BOTTOM_HEIGHT, SearchTitleField } from './SearchTitleField'
import { KomaSegmentedControl } from './ui/KomaSegmentedControl'
import { SourceCatalogSearchTitleSlot } from './SourceCatalogSearchTitleSlot'

export interface BrowseCatalogTitleBottomParams {
  actions: SourceCatalogHeaderActionsParams
  chrome: SourceCatalogPageChrome
  state: SourceBrowseState
  select: (section: BrowseRootSection) => void
}

/** The HDS title stack owns both the switcher and the empty catalog action. */
@ComponentV2
struct BrowseCatalogTitleBottom {
  @Require @Param actions: SourceCatalogHeaderActionsParams
  @Require @Param chrome: SourceCatalogPageChrome
  @Require @Param state: SourceBrowseState
  @Event select: (section: BrowseRootSection) => void = (_section: BrowseRootSection) => {}
  @Local private safeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  @Local private language: LanguageState = connectLanguageState()
  @Local private viewport?: CutoutRect = undefined

  private labels(): string[] {
    void this.language.effectiveLocale
    return [AppStrings.get('browse_private_sources_heading'), AppStrings.get('settings_row_sources_title')]
  }

  private sidePadding(): ContentSidePadding {
    return this.safeArea.sidePadding(ThemeConstants.SPACE_MD, this.viewport, false)
  }

  @Builder
  private segmentControl() {
    Row() {
      KomaSegmentedControl({
        labels: this.labels(),
        selectedIndex: this.state.displayedRootSection === 'libraries' ? 0 : 1,
        immersiveTitle: true,
        select: (index: number): void => {
          this.select(index === 0 ? 'libraries' : 'sources')
        },
      })
    }
    .width('100%')
    .height('100%')
    .padding({ left: this.sidePadding().left, right: this.sidePadding().right })
  }

  @Builder
  private searchField(shouldFocus: () => boolean) {
    SearchTitleField({ chrome: this.chrome.search, placeholder: AppStrings.get('source_catalog_search_placeholder'),
      focusOnShow: shouldFocus() })
  }

  @Builder
  private headerActions() {
    SourceCatalogHeaderActions({ params: this.actions })
  }

  build() {
    SourceCatalogSearchTitleSlot({
      chrome: this.chrome,
      labels: this.labels(),
      actions: (): void => { this.headerActions() },
      slotHeight: SEARCH_TITLE_BOTTOM_HEIGHT,
      segments: (): void => { this.segmentControl() },
      search: (shouldFocus: () => boolean): void => { this.searchField(shouldFocus) },
    })
    .onAreaChange((_old: Area, area: Area): void => { this.viewport = viewportFromArea(area) })
  }
}

@Builder
export function BrowseCatalogTitleBottomBuilder(params: BrowseCatalogTitleBottomParams) {
  BrowseCatalogTitleBottom({ actions: params.actions, chrome: params.chrome, state: params.state, select: params.select })
}
