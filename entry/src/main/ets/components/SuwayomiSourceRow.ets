import { common } from '@kit.AbilityKit'
import { AppStrings } from '../i18n/AppStrings'
import { ComicSourceKind } from '../model/ComicModels'
import { invalidateCachedCoverImagePath, resolveCachedCoverImage } from '../model/CoverImageCacheService'
import type { SuwayomiExtension, SuwayomiSource } from '../remote/SuwayomiModels'
import { sourceLanguageName } from '../sourceRuntime/SourceLanguagePresentation'
import { ThemeConstants } from '../theme/ThemeConstants'
import { ConciseListRow, SourceIdentityIconState } from './ui/ConciseListRow'

export function suwayomiLanguage(code: string): string {
  if (code === 'localsourcelang') return AppStrings.get('library_source_local')
  return sourceLanguageName(code) || AppStrings.get('source_catalog_language_unknown')
}

// Client-owned rows outlive both the disclosure's temporary HDS rows and
// the page on warm re-entry. Only visible entries acquire an icon state.
// Pixel maps and their leases stay in the native source row's bounded cache.
type CatalogEntry = SuwayomiSource | SuwayomiExtension
const artwork = new WeakMap<CatalogEntry, SourceIdentityIconState>()

export function serverSourceIcon(row: CatalogEntry): SourceIdentityIconState {
  let state = artwork.get(row)
  if (!state) {
    state = new SourceIdentityIconState()
    artwork.set(row, state)
  }
  return state
}

// A refresh returns new objects. Hand off an in-flight lookup only to the
// same item on this connection. An old response can only fill its own state.
export function retainServerIcon(previous: CatalogEntry | undefined, current: CatalogEntry): void {
  if (!previous || previous === current || previous.iconUrl !== current.iconUrl || artwork.has(current)) return
  const state = artwork.get(previous)
  if (state) artwork.set(current, state)
}

export function retainExtensionIcon(previous: SuwayomiExtension | undefined, current: SuwayomiExtension): void {
  if (previous && previous.pkgName === current.pkgName && previous.storeIndexUrl === current.storeIndexUrl &&
    previous.versionCodeLong === current.versionCodeLong && previous.versionName === current.versionName) {
    retainServerIcon(previous, current)
  }
}

// Keep extension artwork on the configured Suwayomi origin. Only a local
// cache path enters the standard source row. Never pass a repository URL
// or an authenticated address to the native image loader.
export async function loadServerSourceIcon(context: common.UIAbilityContext, server: string, icon: string,
  state: SourceIdentityIconState): Promise<void> {
  const failed = state.uri
  if (state.loading || !icon?.startsWith('/api/v1/extension/icon/') ||
    (failed && failed === state.automaticRequestKey)) return
  state.loading = true
  try {
    // The native prefix asks again with a nonempty path only after a
    // decode failure. Repair that file once, even if the cache reuses it.
    if (failed) {
      state.automaticRequestKey = failed
      await invalidateCachedCoverImagePath(context, failed)
    }
    const path = await resolveCachedCoverImage(context, { uri: icon.slice(1), identity: icon,
      sourceKind: ComicSourceKind.SUWAYOMI_REMOTE, remoteServerId: server })
    state.uri = path
    if (failed === path) state.reloadRevision++
  } catch (_error) {
    // A later mount may retry a network failure. Keep the row usable.
    if (failed) state.automaticRequestKey = ''
  } finally {
    state.loading = false
  }
}

@ComponentV2
export struct SuwayomiSourceRow {
  @Require @Param server: string
  @Require @Param icon: string
  @Require @Param artwork: SourceIdentityIconState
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

  private load(): Promise<void> {
    return loadServerSourceIcon(this.getUIContext().getHostContext() as common.UIAbilityContext, this.server, this.icon, this.artwork)
  }

  build() {
    if (this.identityOnly) {
      ConciseListRow({
        title: this.title, subtitle: this.subtitle, subtitleMaxLines: 2147483647, showChevron: false,
        hasSourceIdentityPrefix: true, sourceIdentityIconUri: this.artwork.uri, decodeSourceIdentityLocally: true,
        sourceIdentityIconDecodeScope: this.artwork.decodeScope, sourceIdentityIconReloadRevision: this.artwork.reloadRevision,
        sourceIdentityIconSize: 48, showSourceIdentityPlaceholderWhileLoading: true,
        onSourceIdentityIconNeeded: (): void => { void this.load() },
      })
    } else {
      ConciseListRow({ selectionChecked: this.selectionChecked, title: this.title, subtitle: this.subtitle, subtitleContentRating: this.adult,
        hasSourceIdentityPrefix: true, sourceIdentityIconUri: this.artwork.uri, decodeSourceIdentityLocally: true,
        sourceIdentityIconDecodeScope: this.artwork.decodeScope, sourceIdentityIconReloadRevision: this.artwork.reloadRevision,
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
