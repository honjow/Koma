import { uiMaterial } from '@kit.ArkUI'
import { deviceInfo } from '@kit.BasicServicesKit'
import { AppStrings } from '../i18n/AppStrings'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { appSourceHealthBatch } from '../model/SourceHealthCheck'
import { appSourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { connectImageRuleState, ImageRuleState } from '../state/ImageRuleState'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { SourceCatalogPageChrome } from '../state/SourceCatalogPageChrome'
import { connectSourceRuntimeState, SourceRuntimeState } from '../state/SourceRuntimeState'
import { ThemeConstants } from '../theme/ThemeConstants'
import { appSourcePackageManagerCache, SourcePackageManagerCache } from '../viewmodel/SourcePackageManagerCache'
import { KomaMenuController, komaTitleMoreIcon } from './ui/KomaMenuController'

const BROWSE_MORE_ID: string = 'source-catalog-more'

export class SourceCatalogHeaderActionsParams {
  chrome: SourceCatalogPageChrome
  toggleSearch: () => void
  openManager: () => void
  constructor(chrome: SourceCatalogPageChrome, toggleSearch: () => void, openManager: () => void) {
    this.chrome = chrome
    this.toggleSearch = toggleSearch
    this.openManager = openManager
  }
}

/** The badge owns the actual management button, so both follow the HDS title. */
@ComponentV2
export struct SourceCatalogHeaderActions {
  @Require @Param params: SourceCatalogHeaderActionsParams
  @Local private sourceCache: SourcePackageManagerCache = appSourcePackageManagerCache
  @Local private sourceRuntime: SourceRuntimeState = connectSourceRuntimeState()
  @Local private imageRules: ImageRuleState = connectImageRuleState()
  @Local private layout: LayoutSafeAreaState = connectLayoutSafeArea()
  private moreMenu: KomaMenuController = new KomaMenuController()

  aboutToDisappear(): void { this.moreMenu.close() }

  private hasInstalledSources(): boolean {
    void this.sourceRuntime.revision
    return appSourceRuntimeRegistry.count() > 0
  }

  @Monitor('sourceRuntime.revision')
  private onInstalledSourcesChanged(): void {
    if (this.hasInstalledSources()) return
    this.moreMenu.close()
    if (this.params.chrome.searchExpanded) this.params.toggleSearch()
  }

  private openMore(): void {
    this.moreMenu.open(this.getUIContext(), BROWSE_MORE_ID, () => [{
      id: 'source-catalog-actions',
      items: [{
        label: AppStrings.get('common_filter'),
        action: (): void => { this.params.chrome.request('filters') },
      }, {
        label: AppStrings.get(appSourceHealthBatch.running ? 'source_health_stop' : 'source_health_action'),
        action: (): void => { this.params.chrome.request('healthCheck') },
      }],
    }], (): void => { DiagnosticLogger.warn('source_catalog', 'more_menu_failed', 'title_action_unavailable') })
  }

  private count(): number {
    void this.sourceCache.revision
    return this.sourceCache.updateCount + this.imageRules.updateCount
  }

  private endPadding(): number {
    const width = this.layout.windowWidthVp
    return width >= 800 ? ThemeConstants.SPACE_XXL : width >= 600 ? ThemeConstants.SPACE_XL : ThemeConstants.SPACE_LG
  }

  private material(): uiMaterial.ImmersiveMaterial {
    return new uiMaterial.ImmersiveMaterial({ style: uiMaterial.ImmersiveStyle.ULTRA_THIN,
      colorInvert: true, applyShadow: true, interactive: true })
  }

  @Builder
  private IconAction(icon: Resource, label: string, id: string, action: () => void) {
    if (deviceInfo.apiAvailable('26.0.0')) {
      Button({ type: ButtonType.Circle, stateEffect: true }) {
        SymbolGlyph(icon).fontSize(ThemeConstants.FONT_SIZE_H1).fontColor([$r('sys.color.font_primary')])
      }
      .id(id).width(ThemeConstants.INPUT_HEIGHT).height(ThemeConstants.INPUT_HEIGHT)
      .buttonStyle(ButtonStyleMode.NORMAL).backgroundColor(Color.Transparent).systemMaterial(this.material())
      .accessibilityText(label).onClick(action)
    } else {
      Button({ type: ButtonType.Circle, stateEffect: true }) {
        SymbolGlyph(icon).fontSize(ThemeConstants.FONT_SIZE_H1).fontColor([$r('sys.color.font_primary')])
      }
      .id(id).width(ThemeConstants.INPUT_HEIGHT).height(ThemeConstants.INPUT_HEIGHT)
      .buttonStyle(ButtonStyleMode.NORMAL).accessibilityText(label).onClick(action)
    }
  }

  @Builder
  private ManagerButton() {
    if (deviceInfo.apiAvailable('26.0.0')) {
      Button(AppStrings.get('route_source_package_manager_title'))
        .id('source-catalog-manage').height(ThemeConstants.INPUT_HEIGHT)
        .buttonStyle(ButtonStyleMode.NORMAL).fontColor($r('sys.color.font_primary')).borderRadius($r('sys.float.corner_radius_level10'))
        .backgroundColor(Color.Transparent).systemMaterial(this.material()).onClick(this.params.openManager)
    } else {
      Button(AppStrings.get('route_source_package_manager_title'))
        .id('source-catalog-manage').height(ThemeConstants.INPUT_HEIGHT)
        .buttonStyle(ButtonStyleMode.NORMAL).fontColor($r('sys.color.font_primary')).borderRadius($r('sys.float.corner_radius_level10'))
        .onClick(this.params.openManager)
    }
  }

  @Builder
  private ManagerAction(iconOnly: boolean) {
    if (iconOnly) {
      this.IconAction($r('sys.symbol.plus'), AppStrings.get('route_source_package_manager_title'),
        'source-catalog-manage', this.params.openManager)
    } else {
      this.ManagerButton()
    }
  }

  @Builder
  private BadgedManager(iconOnly: boolean) {
    if (this.count() > 0) {
      // Keep the update count attached to the real management action in both layouts.
      ForEach([this.count()], (count: number) => {
        Badge({ count: count, position: BadgePosition.RightTop, style: {} }) { this.ManagerAction(iconOnly) }
        .margin({ right: ThemeConstants.SPACE_MD })
      }, (count: number): string => count.toString())
    } else {
      this.ManagerAction(iconOnly)
    }
  }

  build() {
    Row({ space: ThemeConstants.SPACE_SM }) {
      if (this.hasInstalledSources()) {
        this.IconAction($r('sys.symbol.magnifyingglass'), AppStrings.get('source_catalog_search_placeholder'),
          'source-catalog-search', this.params.toggleSearch)
        this.BadgedManager(true)
        this.IconAction(komaTitleMoreIcon(), AppStrings.get('common_more_actions'), BROWSE_MORE_ID,
          (): void => { this.openMore() })
      } else {
        this.BadgedManager(false)
      }
    }
    .width('100%').height(ThemeConstants.TITLE_BAR_HEIGHT)
    .justifyContent(FlexAlign.End).alignItems(VerticalAlign.Center)
    .padding({ right: this.endPadding() }).hitTestBehavior(HitTestMode.Transparent)
  }
}

@Builder
export function SourceCatalogHeaderActionsBuilder(params: SourceCatalogHeaderActionsParams) {
  SourceCatalogHeaderActions({ params: params })
}
