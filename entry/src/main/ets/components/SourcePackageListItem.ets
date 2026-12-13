import { ConciseListRow } from './ui/ConciseListRow'
import { InstalledSourcePackage, sourceDisplayName } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { ThemeConstants } from '../theme/ThemeConstants'
import { AppStrings } from '../i18n/AppStrings'
import { sourceHealthCheck } from '../model/SourceHealthCheck'

// The row observes its own package inputs, rather than the manager's full array.
@ComponentV2
export struct SourcePackageListItem {
  @Require @Param source: InstalledSourcePackage
  @Param subtitle: string = ''
  @Param description: string = ''
  @Param detailed: boolean = false
  @Param allowSynchronousIconReload: boolean = false
  @Param updateAvailable: boolean = false
  @Param updateLabel: string = ''
  @Param updateEnabled: boolean = true
  @Param updateBusy: boolean = false
  @Param updateProgress: number = 0
  @Param remoteNsfw: boolean = false
  @Param selectionChecked?: boolean = undefined
  @Event onOpen: (source: InstalledSourcePackage) => void = () => {}
  @Event onUpdate: (source: InstalledSourcePackage) => void = () => {}

  build() {
    ConciseListRow({
      title: sourceDisplayName(this.source.id, this.source.name),
      subtitle: this.subtitle,
      description: this.description,
      healthStatus: this.source.enabled ? sourceHealthCheck(this.source.id).listStatus() : undefined,
      fullWidthSourceSummary: this.detailed,
      selectionChecked: this.selectionChecked,
      showChevron: !this.updateAvailable,
      trailingText: this.updateAvailable ? '' : AppStrings.get(this.source.enabled ? 'source_pkg_enabled' : 'source_pkg_disabled'),
      actionButtonText: this.updateAvailable ? this.updateLabel : '',
      actionButtonEnabled: this.updateEnabled,
      actionButtonBusy: this.updateBusy,
      actionButtonProgress: this.updateAvailable ? this.updateProgress : undefined,
      actionButtonAction: () => { this.onUpdate(this.source) },
      hasSourceIdentityPrefix: true,
      sourceIdentityIconUri: this.source.icon,
      allowSynchronousSourceIconReload: this.allowSynchronousIconReload,
      sourceIdentityFallbackColor: ThemeConstants.SOURCE_WASM_COLOR,
      prefixPaddingLeft: ThemeConstants.SPACE_MD,
      prefixPaddingRight: ThemeConstants.SPACE_SM,
      primaryColor: ThemeConstants.TEXT_PRIMARY,
      subtitleContentRating: this.source.nsfw || this.remoteNsfw,
      secondaryColor: this.source.enabled ? ThemeConstants.TEXT_SECONDARY : ThemeConstants.TEXT_TERTIARY,
      action: () => { this.onOpen(this.source) },
    })
  }
}
