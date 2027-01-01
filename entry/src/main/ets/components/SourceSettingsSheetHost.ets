import { KomaModalNavigation } from './KomaModalNavigation'
import { KomaManagedSheet, KomaSheetPresentation, createKomaSheetPresentation } from './KomaManagedSheet'
import { AppStrings } from '../i18n/AppStrings'
import { komaToastOptions, komaShowToast } from "../theme/KomaPopupOptions"
import { appSourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { sourceHasAuthentication } from '../sourceRuntime/SourceAuthenticationService'
import { SourceSettingDescriptor, SourceSettingsRecord, appSourceSettingsStore,
  loadSourceSettingsDescriptorsAsync } from '../sourceRuntime/SourceSettingsStore'
import { sourceSettingsDescriptorsCurrent } from '../sourceRuntime/SourceSettingsStore'
import { SourceSettingsSheetContent, sourceSettingsDraft } from './SourceSettingsSheetContent'

/** Route-owned presenter: no navigation or index/catalogue loading. */
@ComponentV2
export struct SourceSettingsSheetHost {
  @Param sourceId: string = ''
  @Param sourceName: string = ''
  @Param requestSeq: number = 0
  @Param active: boolean = false
  @Param sourceRevision: number = 0
  @Event onSettingsSaved: () => void = () => {}
  @Event onAvailabilityChanged: (available: boolean) => void = () => {}
  @Local private navigation: KomaModalNavigation = new KomaModalNavigation()
  @Local private presentation: KomaSheetPresentation = createKomaSheetPresentation()
  @Local private descriptors: SourceSettingDescriptor[] = []
  @Local private draft: SourceSettingsRecord = {}
  @Local private authenticationAvailable: boolean = false
  private mounted: boolean = false
  private availabilityEpoch: number = 0
  private epoch: number = 0
  private handledRequestSeq: number = 0
  private saved: boolean = false
  private authenticationChanged: boolean = false

  aboutToAppear(): void {
    this.mounted = true
    this.prepareAvailability()
  }

  @Monitor('sourceId', 'sourceRevision')
  private prepareAvailability(): void {
    // get_settings is local (network:false) and uses its own foreground slot
    // limit so availability does not wait for catalogue/search loading.
    if (!this.mounted || this.sourceId.length === 0) return
    void this.loadAvailability()
  }

  private async loadAvailability(): Promise<void> {
    const sourceId = this.sourceId
    const revision = this.sourceRevision
    const epoch = (this.availabilityEpoch ?? 0) + 1
    this.availabilityEpoch = epoch
    try {
      const result = await loadSourceSettingsDescriptorsAsync(appSourceRuntimeRegistry, sourceId)
      if (!this.mounted || sourceId !== this.sourceId || revision !== this.sourceRevision ||
        epoch !== this.availabilityEpoch) return
      if (!sourceSettingsDescriptorsCurrent(result)) {
        void this.loadAvailability()
        return
      }
      this.onAvailabilityChanged(result.ready && (result.descriptors.length > 0 || sourceHasAuthentication(sourceId)))
    } catch (_error) {
      if (this.mounted && sourceId === this.sourceId && revision === this.sourceRevision &&
        epoch === this.availabilityEpoch) this.onAvailabilityChanged(false)
    }
  }

  aboutToDisappear(): void {
    this.mounted = false
    this.availabilityEpoch += 1
    this.epoch += 1
    this.presentation.requestClose()
  }

  @Monitor('active')
  private visibilityChanged(): void {
    if (this.active) return
    this.epoch += 1
    this.presentation.requestClose()
  }

  @Monitor('requestSeq')
  private requestSettings(): void {
    if (this.requestSeq <= this.handledRequestSeq) return
    this.handledRequestSeq = this.requestSeq
    if (!this.mounted || !this.active || !this.presentation.canOpen) return
    void this.openSettings()
  }

  private async openSettings(): Promise<void> {
    const epoch = ++this.epoch
    const sourceId = this.sourceId
    let schemaReady = false
    try {
      const result = await loadSourceSettingsDescriptorsAsync(appSourceRuntimeRegistry, sourceId)
      if (!this.mounted || !this.active || epoch !== this.epoch || sourceId !== this.sourceId ||
        !sourceSettingsDescriptorsCurrent(result)) return
      if (!result.ready) throw new Error('source_settings_unavailable')
      const descriptors = result.descriptors
      this.authenticationAvailable = sourceHasAuthentication(sourceId)
      this.onAvailabilityChanged(descriptors.length > 0 || this.authenticationAvailable)
      if (descriptors.length === 0 && !this.authenticationAvailable) return
      schemaReady = true
      this.draft = sourceSettingsDraft(descriptors, appSourceSettingsStore.editorValues(sourceId, descriptors))
      this.descriptors = descriptors
      this.saved = false
      this.authenticationChanged = false
      this.navigation.open({ name: 'SourceSettings', param: new Scroller() }, true)
      this.presentation.open()
    } catch (_error) {
      if (!this.mounted || !this.active || epoch !== this.epoch) return
      if (schemaReady) {
        komaShowToast(this.getUIContext(), komaToastOptions({ message: AppStrings.get('source_pkg_reason_settings_read_failed') }))
      } else {
        this.onAvailabilityChanged(false)
      }
    }
  }

  private finishDismissal(): void {
    this.navigation.reset()
    if ((this.saved || this.authenticationChanged) && this.mounted && this.active) this.onSettingsSaved()
    this.saved = false
    this.authenticationChanged = false
  }

  @Builder
  private SettingsContent() {
    SourceSettingsSheetContent({
      navigation: this.navigation,
      settingsSourceId: this.sourceId,
      settingsSourceName: this.sourceName,
      settingDescriptors: this.descriptors,
      initialDraft: this.draft,
      authenticationAvailable: this.authenticationAvailable,
      active: this.active && this.presentation.isOpen,
      onSaved: () => { this.saved = true },
      onAuthenticationChanged: () => { this.authenticationChanged = true },
      onClose: () => { this.presentation.requestClose() },
    })
  }

  build() {
    KomaManagedSheet({ presentation: this.presentation, navigation: this.navigation, anchorSize: 0,
      keyboardAvoidMode: SheetKeyboardAvoidMode.TRANSLATE_AND_SCROLL,
      onClosed: (): void => { this.finishDismissal() } }) {
      this.SettingsContent()
    }
  }
}
