import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { BrowseRootSection, SourceBrowseState } from '../state/SourceBrowseState'
import { SourceCatalogPageChrome } from '../state/SourceCatalogPageChrome'
import { ThemeConstants } from '../theme/ThemeConstants'
import { ContentSidePadding, CutoutRect, viewportFromArea } from '../utils/ContentCutout'
import { SEARCH_TITLE_BOTTOM_HEIGHT, SearchTitleField } from './SearchTitleField'
import { KomaSegmentedControl } from './ui/KomaSegmentedControl'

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

  private labels(): string[] {
    void this.language.effectiveLocale
    return [AppStrings.get('browse_private_sources_heading'), AppStrings.get('settings_row_sources_title')]
  }

  private sidePadding(): ContentSidePadding {
    return this.safeArea.sidePadding(ThemeConstants.SPACE_MD, this.viewport, false)
  }

  build() {
    Column() {
      if (this.chrome.searchVisible) {
        Column() {
          SearchTitleField({ chrome: this.chrome.search, placeholder: AppStrings.get('source_catalog_search_placeholder'),
            focusOnShow: this.chrome.searchFocus })
        }
        .width('100%')
        .height(this.chrome.searchHeight)
        // Keep the search mounted through closing and release the clip when its shadow is visible.
        .clip(this.chrome.searchAnimating)
      } else {
        Row() {
          KomaSegmentedControl({ labels: this.labels(), selectedIndex: this.state.displayedRootSection === 'libraries' ? 0 : 1, immersiveTitle: true,
            select: (index: number): void => { this.select(index === 0 ? 'libraries' : 'sources') } })
        }
        .width('100%')
        .height('100%')
        .padding({ left: this.sidePadding().left, right: this.sidePadding().right })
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
