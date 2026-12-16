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
  @Param adult: boolean = false
  @Param button: string = ''
  @Param busy: boolean = false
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
    ConciseListRow({ title: this.title, subtitle: this.subtitle, wrapTitle: true, subtitleContentRating: this.adult,
      hasSourceIdentityPrefix: true, sourceIdentityIconUri: this.artwork, decodeSourceIdentityLocally: true,
      onSourceIdentityIconNeeded: (): void => { void this.load() },
      prefixPaddingLeft: ThemeConstants.SPACE_MD, prefixPaddingRight: ThemeConstants.SPACE_SM,
      showChevron: !this.button, actionButtonEnabled: !this.busy, actionButtonText: this.button,
      actionButtonAction: (): void => { this.action() },
      action: (): void => { if (!this.button) this.action() } })
  }
}
