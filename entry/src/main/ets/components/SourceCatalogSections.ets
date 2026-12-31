import { connectImageRuleState, ImageRuleState } from '../state/ImageRuleState'
import { appSourcePackageManagerCache, SourcePackageManagerCache } from '../viewmodel/SourcePackageManagerCache'
import { SourceCatalogPageChrome } from '../state/SourceCatalogPageChrome'
import { appSourceCatalogFilters, SourceCatalogFilterState } from '../state/SourceCatalogFilterState'
import { AppStrings } from '../i18n/AppStrings'
import { ThemeConstants } from '../theme/ThemeConstants'
import { KomaSegmentedControl } from './ui/KomaSegmentedControl'
import { KomaSearchField } from './KomaSearchField'
import { SourceCatalogSearchTitleSlot } from './SourceCatalogSearchTitleSlot'

export const SOURCE_MANAGER_SECTIONS_HEIGHT: number = 64

export interface SourceCatalogSectionsParams {
  chrome: SourceCatalogPageChrome
  recovery: boolean
}

@ComponentV2
struct SourceCatalogSections {
  @Require @Param chrome: SourceCatalogPageChrome
  @Param recovery: boolean = false

  @Local private sourceCache: SourcePackageManagerCache = appSourcePackageManagerCache
  @Local private catalogFilters: SourceCatalogFilterState = appSourceCatalogFilters
  @Local private imageRuleState: ImageRuleState = connectImageRuleState()

  private sourceUpdateCount(): number {
    void this.sourceCache.revision
    return this.sourceCache.visibleUpdateCount(this.catalogFilters.filters)
  }

  private installedLabel(): string {
    return AppStrings.get(this.recovery ? 'settings_row_sources_title' : 'source_pkg_tab_installed')
  }

  private pluginsLabel(): string {
    return AppStrings.get(this.recovery ? 'image_plugins_title' : 'source_pkg_tab_plugins')
  }

  private labels(): string[] {
    if (this.chrome.tabs) return this.chrome.tabs.labels
    return this.recovery ? [this.installedLabel(), this.pluginsLabel()] :
      [this.installedLabel(), AppStrings.get('source_pkg_tab_available'), this.pluginsLabel()]
  }

  @Builder
  private searchField(shouldFocus: () => boolean) {
    Row({ space: ThemeConstants.SPACE_SM }) {
      KomaSearchField({ value: this.chrome.search.query, placeholder: this.chrome.tabs?.placeholder || AppStrings.get('source_catalog_search_placeholder'),
        titleSearch: this.chrome.search, autoFocus: shouldFocus(), useSystemMaterial: true,
        focusChange: (id: string, focused: boolean): void => {
          if (focused) {
            this.chrome.search.searchFieldId = id
            this.chrome.search.searchFocused = true
          } else if (this.chrome.search.searchFieldId === id) {
            this.chrome.search.searchFocused = false
          }
        },
        change: (value: string): void => { this.chrome.search.updateQuery(value) },
        submit: (value: string): void => { this.chrome.search.submitQuery(value) } })
        .layoutWeight(1)
    }
    .width('100%')
    .height(SOURCE_MANAGER_SECTIONS_HEIGHT)
    .alignItems(VerticalAlign.Center)
    .padding({ top: ThemeConstants.SPACE_XS, bottom: ThemeConstants.SPACE_XS,
      left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD })
  }

  @Builder
  private segmentControl() {
    Stack({ alignContent: Alignment.Center }) {
      KomaSegmentedControl({
        immersiveTitle: true,
        labels: this.labels(),
        selectedIndex: this.chrome.tabs?.selected ??
          (this.chrome.section === 'sources' ? 0 : this.recovery || this.chrome.section === 'available' ? 1 : 2),
        select: (index: number): void => {
          if (this.chrome.tabs) {
            if (this.chrome.tabs.selected !== index) this.chrome.closeSearch()
            this.chrome.tabs.selected = index
            return
          }
          this.chrome.selectSection(index === 0 ? 'sources' : index === 1 && !this.recovery ? 'available' : 'plugins')
        },
      })
      // The native segments still handle selection and animation.
      Row() {
        if (this.chrome.tabs) {
          ForEach(this.chrome.tabs.labels, (label: string, index: number) => {
            SourceCatalogSegmentBadge({ label, count: this.chrome.tabs?.counts[index] ?? 0 })
          }, (label: string): string => label)
        } else {
          SourceCatalogSegmentBadge({ label: this.installedLabel(), count: this.sourceUpdateCount() })
          if (!this.recovery) SourceCatalogSegmentBadge({ label: AppStrings.get('source_pkg_tab_available') })
          SourceCatalogSegmentBadge({ label: this.pluginsLabel(), count: this.imageRuleState.updateCount })
        }
      }
      .width('100%')
      .height('100%')
      .padding({ left: ThemeConstants.SPACE_XS, right: ThemeConstants.SPACE_XS })
      .hitTestBehavior(HitTestMode.None)
    }
    .width('100%')
    .height(SOURCE_MANAGER_SECTIONS_HEIGHT)
    .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD, bottom: ThemeConstants.SPACE_SM })
  }

  build() {
    SourceCatalogSearchTitleSlot({
      chrome: this.chrome,
      manager: true,
      managerTitle: this.chrome.tabs?.title ?? '',
      labels: this.labels(),
      slotHeight: SOURCE_MANAGER_SECTIONS_HEIGHT,
      segments: (): void => { this.segmentControl() },
      search: (shouldFocus: () => boolean): void => { this.searchField(shouldFocus) },
    })
  }
}

@ComponentV2
struct SourceCatalogSegmentBadge {
  @Require @Param label: string
  @Param count: number = 0

  build() {
    Row() {
      ForEach(this.count > 0 ? [this.count] : [], (count: number) => {
        Badge({ count, position: BadgePosition.Right, style: {} }) {
          // Match the native label's width, including localization and font weight.
          Text(this.label)
            .fontSize(ThemeConstants.FONT_SIZE_BODY)
            .fontWeight(FontWeight.Medium)
            .maxLines(1)
            .padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM })
            .opacity(0)
            .accessibilityLevel('no')
            .hitTestBehavior(HitTestMode.None)
        }
        // BadgePosition.Right overlaps its anchor. Offset by a badge inset so
        // the number clears the visible label instead of covering its last glyph.
        .translate({ x: ThemeConstants.SPACE_LG })
        .hitTestBehavior(HitTestMode.None)
      }, (count: number): string => count.toString())
    }
    .hitTestBehavior(HitTestMode.None)
    .layoutWeight(1)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .alignItems(VerticalAlign.Center)
  }
}

@Builder
export function SourceCatalogSectionsBuilder(params: SourceCatalogSectionsParams) {
  SourceCatalogSections({ chrome: params.chrome, recovery: params.recovery })
}
