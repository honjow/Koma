import { uiMaterial } from '@kit.ArkUI'
import { deviceInfo } from '@kit.BasicServicesKit'
import { AppStrings } from '../i18n/AppStrings'
import { appSourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { connectImageRuleState, ImageRuleState } from '../state/ImageRuleState'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { connectSourceRuntimeState, SourceRuntimeState } from '../state/SourceRuntimeState'
import { appSourceCatalogFilters, SourceCatalogFilterState } from '../state/SourceCatalogFilterState'
import { ThemeConstants } from '../theme/ThemeConstants'
import { appSourcePackageManagerCache, SourcePackageManagerCache } from '../viewmodel/SourcePackageManagerCache'

export class SourceCatalogHeaderActionsParams {
  openManager: () => void
  constructor(openManager: () => void) {
    this.openManager = openManager
  }
}

/** The empty catalog's text button can still badge updates to image plugins. */
@ComponentV2
export struct SourceCatalogHeaderActions {
  @Require @Param params: SourceCatalogHeaderActionsParams
  private readonly managerButtonComponentId: string = 'source-catalog-manage'
  @Local private sourceCache: SourcePackageManagerCache = appSourcePackageManagerCache
  @Local private sourceRuntime: SourceRuntimeState = connectSourceRuntimeState()
  @Local private catalogFilters: SourceCatalogFilterState = appSourceCatalogFilters
  @Local private imageRules: ImageRuleState = connectImageRuleState()
  @Local private layout: LayoutSafeAreaState = connectLayoutSafeArea()

  private hasInstalledSources(): boolean {
    void this.sourceRuntime.revision
    return appSourceRuntimeRegistry.count() > 0
  }

  private count(): number {
    void this.sourceCache.revision
    return this.sourceCache.visibleUpdateCount(this.catalogFilters.filters) + this.imageRules.updateCount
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
  private ManagerButton() {
    if (deviceInfo.apiAvailable('26.0.0')) {
      Button(AppStrings.get('route_source_package_manager_title'))
        .id(this.managerButtonComponentId).height(ThemeConstants.INPUT_HEIGHT)
        .buttonStyle(ButtonStyleMode.NORMAL).fontColor($r('sys.color.font_primary')).borderRadius($r('sys.float.corner_radius_level10'))
        .backgroundColor(Color.Transparent).systemMaterial(this.material()).onClick(this.params.openManager)
    } else {
      Button(AppStrings.get('route_source_package_manager_title'))
        .id(this.managerButtonComponentId).height(ThemeConstants.INPUT_HEIGHT)
        .buttonStyle(ButtonStyleMode.NORMAL).fontColor($r('sys.color.font_primary')).borderRadius($r('sys.float.corner_radius_level10'))
        .onClick(this.params.openManager)
    }
  }

  build() {
    // A retained HDS custom node cannot cover the native menu after an install.
    if (!this.hasInstalledSources()) {
      Row() {
        if (this.count() > 0) {
          ForEach([this.count()], (count: number) => {
            Badge({ count: count, position: BadgePosition.RightTop, style: {} }) { this.ManagerButton() }
            .margin({ right: ThemeConstants.SPACE_MD })
          }, (count: number): string => count.toString())
        } else {
          this.ManagerButton()
        }
      }
      .width('100%').height(ThemeConstants.TITLE_BAR_HEIGHT)
      .justifyContent(FlexAlign.End).alignItems(VerticalAlign.Center)
      .padding({ right: this.endPadding() }).hitTestBehavior(HitTestMode.Transparent)
    }
  }
}

@Builder
export function SourceCatalogHeaderActionsBuilder(params: SourceCatalogHeaderActionsParams) {
  SourceCatalogHeaderActions({ params: params })
}
