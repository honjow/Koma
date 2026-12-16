import { common } from '@kit.AbilityKit'
import { AppStrings } from '../i18n/AppStrings'
import { ComicSourceKind } from '../model/ComicModels'
import { resolveCachedCoverImage } from '../model/CoverImageCacheService'
import { sourceLanguageName } from '../sourceRuntime/SourceLanguagePresentation'
import { ThemeConstants } from '../theme/ThemeConstants'
import { ConciseListRow } from './ui/ConciseListRow'

export function suwayomiLanguage(code: string): string {
  if (code === 'localsourcelang') return AppStrings.get('library_source_local')
  return sourceLanguageName(code) || AppStrings.get('source_catalog_language_unknown')
}

// Keep extension artwork on the configured Suwayomi origin. Only a local
// cache path enters the standard source row. Never pass a repository URL
// or an authenticated address to the native image loader.
@ComponentV2
export struct SuwayomiSourceRow {
  @Require @Param server: string
  @Require @Param icon: string
  @Require @Param title: string
  @Require @Param subtitle: string
  @Param selectionChecked?: boolean = undefined
  @Param identityOnly: boolean = false
  @Param adult: boolean = false
  @Param button: string = ''
  @Param busy: boolean = false
  @Param pending: boolean = false
  @Param detailed: boolean = true
  @Param description: string = ''
  @Param pinned?: boolean = undefined
  @Event pin: () => void = () => {}
  @Event open: () => void = () => {}
  @Event action: () => void = () => {}
  @Local private artwork: string = ''
  private requested: string = ''

  @Monitor('icon', 'server')
  private iconChanged(): void {
    this.artwork = ''
    this.requested = ''
    void this.load()
  }

  aboutToDisappear(): void {
    this.requested = ''
  }

  private async load(): Promise<void> {
    const key = this.server + ':' + this.icon
    if (key === this.requested || !this.icon?.startsWith('/api/v1/extension/icon/')) return
    this.requested = key
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      const path = await resolveCachedCoverImage(context, { uri: this.icon.slice(1), identity: this.icon,
        sourceKind: ComicSourceKind.SUWAYOMI_REMOTE, remoteServerId: this.server })
      if (key === this.requested) this.artwork = path
    } catch (_error) {
      // An unavailable icon must not hide a working source.
      if (key === this.requested) this.requested = ''
    }
  }

  build() {
    if (this.identityOnly) {
      ConciseListRow({
        title: this.title, subtitle: this.subtitle, subtitleMaxLines: 2147483647, showChevron: false,
        hasSourceIdentityPrefix: true, sourceIdentityIconUri: this.artwork, decodeSourceIdentityLocally: true,
        sourceIdentityIconSize: 48, showSourceIdentityPlaceholderWhileLoading: true,
        onSourceIdentityIconNeeded: (): void => { void this.load() },
      })
    } else {
      ConciseListRow({ selectionChecked: this.selectionChecked, title: this.title, subtitle: this.subtitle, subtitleContentRating: this.adult,
        hasSourceIdentityPrefix: true, sourceIdentityIconUri: this.artwork, decodeSourceIdentityLocally: true,
        onSourceIdentityIconNeeded: (): void => { void this.load() },
        prefixPaddingLeft: ThemeConstants.SPACE_MD, prefixPaddingRight: ThemeConstants.SPACE_SM,
        fullWidthSourceSummary: this.detailed, description: this.detailed ? this.description : '',
        trailingIcon: this.pinned !== undefined ? (this.pinned ? $r('sys.symbol.pin_fill') : $r('sys.symbol.pin')) : undefined,
        trailingIconAction: this.pin, trailingIconWithChevron: this.pinned !== undefined,
        trailingIconLabel: AppStrings.get(this.pinned ? 'browse_source_unpin' : 'browse_source_pin'),
        trailingIconColor: ThemeConstants.BRAND_PRIMARY,
        showChevron: !this.button, actionButtonEnabled: !this.busy, actionButtonBusy: this.pending, actionButtonText: this.button,
        actionButtonAction: (): void => { this.action() },
        action: this.open })
    }
  }
}
