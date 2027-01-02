import { HdsNavDestination, HdsNavDestinationTitleMode } from '@kit.UIDesignKit'
import { KomaModalNavigation, KomaModalNavigationScaffold } from './KomaModalNavigation'
import { KomaModalContent, komaModalCloseAction, komaModalTitleBarOptions } from './KomaModalScaffold'
import { SourceSettingsEditor, SourceSettingsFooter } from './SourceSettingsEditor'
import { KomaEmptyState } from './ui/KomaEmptyState'
import { controlFeedback } from './ui/KomaChangingText'
import { dismissInputOnDrag, FormInputFocus } from '../state/ScrollInputFocus'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { sourceFieldChanged } from '../sourceRuntime/SourceSettingsIdentity'
import { sourceSettingSummaries, sourceSettingsDraft, sameSetting, copySetting, formChildren, priorityReset, priorityRows, settingCondition, settingInput, tokensFor,
  validRichValue } from '../sourceRuntime/SourceSettingsV2'
import { komaToastOptions, komaAlertOptions } from '../theme/KomaPopupOptions'
import { AppStrings } from '../i18n/AppStrings'
import { ThemeConstants } from '../theme/ThemeConstants'
import { sourceDisplayName } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { SourceAuthenticationRequest, SourceAuthenticationService } from '../sourceRuntime/SourceAuthenticationService'
import { SourceSettingDescriptor, SourceSettingOption, SourceSettingValue, SourceSettingsRecord,
  appSourceSettingsStore, sourceSettingIsVisible, sourceSettingValidationError } from '../sourceRuntime/SourceSettingsStore'
import { KomaModalScaffold } from './KomaModalScaffold'
import { SourceAuthenticationSheetHost } from './SourceAuthenticationSheetHost'
import { ConciseListRow } from './ui/ConciseListRow'
import { GroupedListSection, ListDivider, SectionHeader } from './ui/GroupedListSection'
import { KomaActionButton } from './ui/KomaActionButton'
import { SettingsFieldRow } from './ui/SettingsFieldRow'
import { NativeSourceRuntime } from '../sourceRuntime/NativeSourceRuntime'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { appSourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { loadSourceSettingsDescriptorsAsync, sourceSettingsDescriptorsCurrent,
  sourceSettingDisplayDescriptors } from '../sourceRuntime/SourceSettingsStore'

function t(name: string): string { return AppStrings.get(name) }
function tf(name: string, ...args: Array<string | number>): string { return AppStrings.format(name, ...args) }

export { sourceSettingsDraft } from '../sourceRuntime/SourceSettingsV2'

interface SettingsGroup {
  id: string
  heading?: SourceSettingDescriptor
  fields: SourceSettingDescriptor[]
}

/** The same form is used by the manager and the current source route. */
@ComponentV2
export struct SourceSettingsSheetContent {
  @Require @Param navigation: KomaModalNavigation
  @Provider('koma.formInputFocus') private focus: FormInputFocus = new FormInputFocus()
  @Local private layout: LayoutSafeAreaState = connectLayoutSafeArea()
  @Local private authenticated: boolean = false
  private status?: SourceAuthenticationService = undefined
  private revision?: string = undefined
  @Param settingsSourceId: string = ''
  @Param settingsSourceName: string = ''
  @Param settingDescriptors: SourceSettingDescriptor[] = []
  @Param initialDraft: SourceSettingsRecord = {}
  @Param authenticationAvailable: boolean = false
  @Param active: boolean = false
  @Event onSaved: (cleared: boolean) => void = () => {}
  @Event onClose: () => void = () => {}
  @Event onAuthenticationChanged: () => void = () => {}
  @Local private settingDraft: SourceSettingsRecord = {}
  @Local private languageState: LanguageState = connectLanguageState()
  @Local private localizedDescriptors: SourceSettingDescriptor[] = []
  @Local private authentication: SourceAuthenticationRequest | null = null
  @Local private regexErrors: Record<string, string> = {}
  @Local private regexCheckPending: boolean = false
  private regexCheckToken: number = 0
  private regexCheckRunning: boolean = false
  private regexCheckFailed: boolean = false
  private regexCheckDescriptor: SourceSettingDescriptor | undefined = undefined
  private regexValidatedSourceId: string = ''
  private regexValidatedStoreRevision: string = ''
  private mounted: boolean = false
  private textRefreshRevision: number = 0

  @Computed
  private get displayDescriptors(): SourceSettingDescriptor[] {
    return this.localizedDescriptors.length > 0 ? this.localizedDescriptors : (this.settingDescriptors ?? [])
  }

  @Monitor('languageState.revision')
  private languageChanged(): void { void this.refreshLanguageDescriptors() }

  private async refreshLanguageDescriptors(): Promise<void> {
    if (!this.mounted || !this.active) return
    const sourceId = this.settingsSourceId
    const refresh = ++this.textRefreshRevision
    const entry = appSourceRuntimeRegistry.lookup(sourceId).entry
    const settingsRevision = appSourceSettingsStore.revisionForSource(sourceId)
    try {
      const result = await loadSourceSettingsDescriptorsAsync(appSourceRuntimeRegistry, sourceId)
      if (!this.mounted || !this.active || refresh !== this.textRefreshRevision || sourceId !== this.settingsSourceId ||
        appSourceRuntimeRegistry.lookup(sourceId).entry !== entry ||
        appSourceSettingsStore.revisionForSource(sourceId) !== settingsRevision ||
        !result.ready || !sourceSettingsDescriptorsCurrent(result)) return
      this.localizedDescriptors = sourceSettingDisplayDescriptors(this.displayDescriptors, result.descriptors)
      // Validation results remain valid; only their display message changes.
      const errors: Record<string, string> = {}
      Object.keys(this.regexErrors).forEach((id: string): void => {
        errors[id] = this.displayDescriptors.find((item: SourceSettingDescriptor): boolean => item.id === id)
          ?.validation?.message ?? this.regexErrors[id]
      })
      this.regexErrors = errors
    } catch (_error) { /* Retain the active form and its draft on optional text refresh failure. */ }
  }

  @Monitor('settingDescriptors')
  private resetDisplayDescriptors(): void {
    this.textRefreshRevision += 1
    this.localizedDescriptors = []
  }

  aboutToAppear(): void {
    this.mounted = true
    this.revision = appSourceSettingsStore.revisionForSource(this.settingsSourceId)
    this.settingDraft = sourceSettingsDraft(this.displayDescriptors, this.initialDraft)
    void this.refreshAccount()
    const descriptor = this.displayDescriptors.find((item: SourceSettingDescriptor): boolean =>
      item.supported && !item.sensitive && item.validation?.kind === 'java_regex')
    if (descriptor !== undefined) this.queueRegexCheck(descriptor)
  }

  aboutToDisappear(): void {
    this.mounted = false
    this.status?.cancel()
    this.textRefreshRevision += 1
    // Do not save a stale draft when native validation finishes after dismissal.
    this.regexCheckToken += 1
    this.regexCheckPending = false
  }

  private async refreshAccount(): Promise<void> {
    if (!this.authenticationAvailable || !this.displayDescriptors.some((f: SourceSettingDescriptor): boolean =>
      f.visibleWhen?.authenticated !== undefined || f.enabledWhen?.authenticated !== undefined)) return
    this.status?.cancel()
    const sourceId = this.settingsSourceId
    let service: SourceAuthenticationService
    try {
      service = new SourceAuthenticationService(sourceId, (): boolean =>
        this.mounted && this.active && this.settingsSourceId === sourceId)
    } catch (_error) {
      if (this.mounted && this.active && this.settingsSourceId === sourceId) this.authenticated = false
      return
    }
    this.status = service
    let value = false
    try { value = await service.localStatus() } catch (_error) { value = false }
    // A cancelled lookup can reject after the account page finished a newer login.
    if (this.mounted && this.active && this.status === service && service.isCurrent()) {
      this.getUIContext().animateTo(controlFeedback(), (): void => { this.authenticated = value })
    }
  }

  private openAuthentication(): void {
    if (!this.mounted || !this.active || !this.authenticationAvailable || this.authentication !== null) return
    const sourceId = this.settingsSourceId
    const request: SourceAuthenticationRequest = new SourceAuthenticationRequest(sourceId,
      (): boolean => this.mounted && this.active && this.settingsSourceId === sourceId && this.authentication === request,
      async (): Promise<void> => { if (this.authentication === request) this.authentication = null },
      (): void => { if (this.authentication === request) this.authentication = null }, true)
    this.authentication = request
  }

  private showSettingsToast(message: string): void {
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message }))
    } catch (_error) {
      // A missing toast must not interrupt validation or a completed settings write.
      DiagnosticLogger.warn('source_settings', 'toast', 'reason=unavailable')
    }
  }

  private saveSettings(): void {
    if (this.active === false || this.settingsSourceId.length === 0 || this.hasInvalidSettings() || this.regexCheckPending) {
      return
    }
    if (this.regexCheckFailed) {
      DiagnosticLogger.warn('source_settings', 'java_regex', 'reason=execution_failed')
      this.showSettingsToast(t('source_pkg_reason_runtime_response_not_ok'))
      return
    }
    if (this.regexCheckDescriptor !== undefined &&
      (this.regexValidatedSourceId !== this.settingsSourceId ||
        this.regexValidatedStoreRevision !== appSourceSettingsStore.revisionForSource(this.settingsSourceId))) {
      DiagnosticLogger.warn('source_settings', 'java_regex', 'reason=stale_draft')
      this.showSettingsToast(t('source_pkg_reason_runtime_response_not_ok'))
      return
    }
    try {
      appSourceSettingsStore.saveForSource(this.settingsSourceId, this.settingDraft, this.displayDescriptors,
        this.initialDraft, this.revision)
    } catch (_error) {
      this.showSettingsToast(t('source_form_save_failed'))
      return
    }
    this.showSettingsToast(t('source_pkg_settings_saved'))
    this.onSaved(false)
    this.onClose()
  }

  private clearSavedSettings(): void {
    if (this.active === false || this.settingsSourceId.length === 0) {
      return
    }
    try {
      if (this.revision !== undefined && this.revision !== appSourceSettingsStore.revisionForSource(this.settingsSourceId)) {
        throw new Error('source_settings_stale')
      }
      appSourceSettingsStore.removeSource(this.settingsSourceId)
    } catch (_error) {
      this.showSettingsToast(t('source_form_save_failed'))
      return
    }
    this.regexCheckToken += 1
    this.regexCheckPending = false
    this.showSettingsToast(t('source_pkg_settings_cleared'))
    this.onSaved(true)
    this.onClose()
  }

  private confirmClearSavedSettings(): void {
    if (this.settingsSourceId.length === 0) {
      return
    }
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: t('source_pkg_clear_settings_title'),
      message: tf('source_pkg_clear_settings_message', sourceDisplayName(this.settingsSourceId, this.settingsSourceName)),
      autoCancel: true,
      primaryButton: {
        value: t('common_cancel'),
        action: () => {},
      },
      secondaryButton: {
        value: t('source_pkg_clear_settings'),
        fontColor: ThemeConstants.DANGER,
        action: () => {
          this.clearSavedSettings()
        },
      },
    }))
  }

  private updateSettingValue(id: string, value: SourceSettingValue): void {
    if (this.regexErrors[id] !== undefined) this.setRegexError(id, '')
    const nextDraft: SourceSettingsRecord = {}
    Object.keys(this.settingDraft).forEach((key: string) => {
      nextDraft[key] = this.settingDraft[key]
    })
    nextDraft[id] = value
    if (this.displayDescriptors[0]?.settingsVersion === 2) {
      this.getUIContext().animateTo(controlFeedback(), (): void => { this.settingDraft = nextDraft })
    } else this.settingDraft = nextDraft
    const descriptor = this.displayDescriptors.find((item: SourceSettingDescriptor): boolean => item.id === id)
    if (descriptor?.validation?.kind === 'java_regex' && typeof value === 'string') {
      this.queueRegexCheck(descriptor)
    }
  }

  private queueRegexCheck(descriptor: SourceSettingDescriptor): void {
    this.regexCheckToken += 1
    this.regexCheckDescriptor = descriptor
    this.regexCheckFailed = false
    this.regexCheckPending = true
    this.regexValidatedSourceId = this.settingsSourceId
    this.regexValidatedStoreRevision = appSourceSettingsStore.revisionForSource(this.settingsSourceId)
    if (!this.regexCheckRunning) void this.validateRegexDraft()
  }

  private async validateRegexDraft(): Promise<void> {
    this.regexCheckRunning = true
    try {
      while (this.mounted && this.regexCheckPending) {
        const token = this.regexCheckToken
        const errors: Record<string, string> = {}
        let failed = false
        for (const field of this.displayDescriptors) {
          if (!settingInput(field) || field.validation?.kind !== 'java_regex') continue
          const value = this.settingStringValue(field)
          if (!value) continue
          try {
            const result = await NativeSourceRuntime.javaRegex(value, [])
            if (token !== this.regexCheckToken) break
            if (!result.ok) failed = true
            else if (!result.data.valid) errors[field.id] = field.validation.message
          } catch (_error) { failed = true }
          if (failed) break
        }
        if (token !== this.regexCheckToken) continue
        this.regexErrors = errors
        this.regexCheckFailed = failed
        this.regexCheckPending = false
      }
    } finally { this.regexCheckRunning = false }
  }

  private setRegexError(id: string, message: string): void {
    const errors: Record<string, string> = {}
    Object.keys(this.regexErrors).forEach((key: string) => {
      if (key !== id) errors[key] = this.regexErrors[key]
    })
    if (message.length > 0) errors[id] = message
    this.regexErrors = errors
  }

  private settingStringValue(descriptor: SourceSettingDescriptor): string {
    const value = this.settingDraft[descriptor.id]
    return typeof value === 'string' ? value : ''
  }

  private settingValidationError(descriptor: SourceSettingDescriptor): string | undefined {
    if (descriptor.validation?.kind === 'java_regex' && this.regexErrors[descriptor.id]) return this.regexErrors[descriptor.id]
    const error = sourceSettingValidationError(descriptor, this.settingDraft[descriptor.id])
    if (error === undefined) return undefined
    if (error === 'source_settings_invalid_value') return t('source_form_invalid')
    return descriptor.validation?.kind === 'uuid_list' ? t('source_pkg_invalid_uuid_list') : error
  }

  private hasInvalidSettings(): boolean {
    return this.displayDescriptors.some((descriptor: SourceSettingDescriptor): boolean =>
      descriptor.supported && !descriptor.sensitive && this.settingValidationError(descriptor) !== undefined &&
      (descriptor.settingsVersion !== 2 || descriptor.validation !== undefined || descriptor.kind === 'key_value_list' ||
        sourceFieldChanged(descriptor, this.initialDraft, this.settingDraft)))
  }

  @Computed
  private get visibleDescriptors(): SourceSettingDescriptor[] {
    // Only the presentation changes. Keep hidden preferences in the draft and on disk.
    return this.displayDescriptors.filter((descriptor: SourceSettingDescriptor): boolean =>
      sourceSettingIsVisible(descriptor, this.settingDraft))
  }


  @Computed
  private get hasSettingsActions(): boolean {
    return !this.authenticationAvailable || this.displayDescriptors.length > 0
  }

  @Builder
  private SettingsContent() {
    KomaModalScaffold({
      title: t('source_pkg_settings_title'),
      subtitle: sourceDisplayName(this.settingsSourceId, this.settingsSourceName),
      confirmLabel: this.hasSettingsActions ? t('source_pkg_save_settings') : undefined,
      confirmPlacement: 'footer',
      confirmEnabled: !this.hasInvalidSettings() && !this.regexCheckPending,
      onConfirm: () => { this.saveSettings() },
      onClose: () => {
        this.regexCheckToken += 1
        this.regexCheckPending = false
        this.onClose()
      },
    }) {
      Column({ space: ThemeConstants.SPACE_MD }) {
      if (this.authenticationAvailable) {
        GroupedListSection({ inModal: true, inset: ThemeConstants.SPACE_SM }) {
          ConciseListRow({ title: t('source_account_settings'), leadingIcon: $r('sys.symbol.person'),
            action: () => { this.openAuthentication() } })
        }
      }
      if (this.visibleDescriptors.length === 0 && (!this.authenticationAvailable || this.displayDescriptors.length > 0)) {
        Text(t('source_pkg_no_settings'))
          .width('100%')
          .fontSize(ThemeConstants.FONT_SIZE_META)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
      } else if (this.visibleDescriptors.length > 0) {
        GroupedListSection({ inModal: true, inset: ThemeConstants.SPACE_SM }) {
          ForEach(this.visibleDescriptors, (descriptor: SourceSettingDescriptor, index: number) => {
            SettingsFieldRow({ descriptor, value: this.settingDraft[descriptor.id],
              errorMessage: this.settingValidationError(descriptor),
              onChange: (value: SourceSettingValue): void => { this.updateSettingValue(descriptor.id, value) } })
            if (index < this.visibleDescriptors.length - 1) {
              ListDivider()
            }
          }, (descriptor: SourceSettingDescriptor) => descriptor.id)
        }
      }

      if (this.hasSettingsActions) {
        KomaActionButton({
          label: t('source_pkg_clear_settings'),
          kind: 'ghost',
          fullWidth: true,
          accentColor: ThemeConstants.DANGER,
          controlHeight: ThemeConstants.ACTION_CHIP_HEIGHT,
          action: () => {
            this.confirmClearSavedSettings()
          },
        })
      }
      Blank().height(ThemeConstants.SPACE_XL)
      }
      .width('100%')
      .padding({ top: ThemeConstants.SPACE_LG, bottom: ThemeConstants.SPACE_LG })
    }
  }

  // Closing the whole sheet can still redraw a nested destination after its field is gone.
  // Resolve each render and late event against the current form, never a cached editable row.
  private findField(id: string): SourceSettingDescriptor | undefined {
    return this.displayDescriptors.find((field: SourceSettingDescriptor): boolean => field.id === id)
  }

  private editableField(id: string): SourceSettingDescriptor | undefined {
    if (!this.mounted || !this.active) return undefined
    const field = this.findField(id)
    return field !== undefined && this.fieldEnabled(field) ? field : undefined
  }

  private changeField(id: string, value: SourceSettingValue): void {
    if (this.editableField(id) !== undefined) this.updateSettingValue(id, value)
  }

  private children(owner?: SourceSettingDescriptor): SourceSettingDescriptor[] {
    return formChildren(this.displayDescriptors, owner).filter((field: SourceSettingDescriptor): boolean =>
      field !== undefined && sourceSettingIsVisible(field, this.settingDraft, this.authenticated))
  }

  private groups(owner?: SourceSettingDescriptor): SettingsGroup[] {
    const result: SettingsGroup[] = []
    let section: SettingsGroup | undefined = undefined
    for (const child of this.children(owner)) {
      if (child.kind === 'section') {
        result.push(...this.groups(child))
        section = undefined
      } else {
        if (!section) {
          section = { id: child.id, heading: owner?.kind === 'section' ? owner : undefined, fields: [] }
          result.push(section)
        }
        section.fields.push(child)
      }
    }
    return result
  }

  private fieldEnabled(field: SourceSettingDescriptor): boolean {
    if (!settingCondition(field.enabledWhen, this.settingDraft, this.authenticated)) return false
    const parent = this.displayDescriptors.find((item: SourceSettingDescriptor): boolean =>
      item.children?.includes(field.id) === true)
    return parent === undefined || this.fieldEnabled(parent)
  }

  @Computed
  private get derivedText(): Record<string, string> {
    return sourceSettingSummaries(this.displayDescriptors, this.settingDraft)
  }

  private subtitle(field: SourceSettingDescriptor): string {
    const text = field.description ?? this.summary(field)
    const derived = this.derivedText[field.id] ?? ''
    if (derived.length === 0) return text
    return text.length ? text + '\n' + derived : derived
  }

  private summary(field: SourceSettingDescriptor): string {
    const value = this.settingDraft[field.id]
    if (field.kind === 'status_card' || field.kind === 'notice') return ''
    if (field.kind === 'subpage') {
      return this.children(field).map((child: SourceSettingDescriptor): string => child.label).join(' · ')
    }
    if (field.kind === 'token_list') return tokensFor(field, value).join(' · ')
    if (field.kind === 'priority_list') {
      return priorityRows(field, value).filter((item: string): boolean => item.startsWith('p1:+'))
        .map((item: string): string => field.options?.find((option: SourceSettingOption): boolean =>
          option.id === item.slice(4))?.label ?? item.slice(4)).join(' · ')
    }
    return Array.isArray(value) ? value.map((item: string): string => item.slice(3).split('=')[0]).join(' · ') : ''
  }

  private resetField(id: string): void {
    const field = this.editableField(id)
    if (field === undefined || field.defaultValue === undefined) return
    const value = field.kind === 'priority_list' ?
      priorityReset(field, this.settingDraft[field.id]) : copySetting(field.defaultValue)
    if (value !== undefined) this.updateSettingValue(field.id, value)
  }

  @Builder
  private RichRow(field: SourceSettingDescriptor) {
    Column() {
      Column() {
        if (field.kind === 'notice' || field.kind === 'status_card') {
          ConciseListRow({ title: field.label, subtitle: this.subtitle(field), showChevron: false, wrapTitle: true,
            subtitleMaxLines: 2147483647 })
        } else if (['subpage', 'priority_list', 'token_list', 'key_value_list'].includes(field.kind)) {
          ConciseListRow({ title: field.label, subtitle: this.subtitle(field), wrapTitle: true,
            showChevron: true, action: (): void => {
              if (this.editableField(field.id) !== undefined) {
                this.navigation.stack.pushPath({ name: 'Setting/' + field.id, param: new Scroller() })
              }
            } })
        } else {
          SettingsFieldRow({ descriptor: field, value: this.settingDraft[field.id],
            errorMessage: this.settingValidationError(field),
            onChange: (value: SourceSettingValue): void => { this.changeField(field.id, value) } })
        }
      }.width('100%').enabled(this.fieldEnabled(field)).opacity(this.fieldEnabled(field) ? 1 : 0.5)
      if (!this.fieldEnabled(field) && field.disabledReason) {
        Text(field.disabledReason).width('100%').fontColor(ThemeConstants.TEXT_SECONDARY)
          .fontSize(ThemeConstants.FONT_SIZE_META).padding(ThemeConstants.SPACE_SM)
      }
      if (settingInput(field) && (sourceFieldChanged(field, this.initialDraft, this.settingDraft) ||
        !sameSetting(field.defaultValue, this.settingDraft[field.id]))) {
        Row({ space: ThemeConstants.SPACE_SM }) {
          if (field.kind === 'priority_list' && priorityReset(field, this.settingDraft[field.id]) === undefined) {
            Text(t('source_form_order_locked')).fontSize(ThemeConstants.FONT_SIZE_META)
              .fontColor(ThemeConstants.TEXT_SECONDARY).layoutWeight(1)
          } else if (!validRichValue(field, this.settingDraft[field.id]) &&
            !['string', 'url', 'number', 'stepper', 'slider', 'range'].includes(field.kind)) {
            // SettingsFieldRow already shows inline errors for text and numeric inputs, including invalid sliders.
            Text(t('source_form_invalid')).fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.DANGER)
              .layoutWeight(1)
          } else if (sourceFieldChanged(field, this.initialDraft, this.settingDraft)) {
            Text(t('source_form_dirty')).fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.BRAND_PRIMARY)
          }
          KomaActionButton({ label: t('common_reset'), kind: 'ghost', compact: true,
            controlHeight: ThemeConstants.ACTION_CHIP_HEIGHT, horizontalPadding: ThemeConstants.SPACE_SM,
            isEnabled: this.fieldEnabled(field) && (field.kind !== 'priority_list' ||
              priorityReset(field, this.settingDraft[field.id]) !== undefined),
            action: (): void => { this.resetField(field.id) } })
        }.width('100%').alignItems(VerticalAlign.Center).justifyContent(FlexAlign.End)
          .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_XS })
      }
    }.width('100%')
  }

  @Builder
  private FormPage(scroller: Scroller, owner?: SourceSettingDescriptor) {
    Column() {
      KomaModalContent({ content: (): void => { this.FormScroll(scroller, owner) } }).layoutWeight(1)
      if (owner === undefined) {
        SourceSettingsFooter() {
          KomaActionButton({ label: t('source_pkg_save_settings'), kind: 'primary', fullWidth: true,
            isEnabled: !this.hasInvalidSettings() && !this.regexCheckPending, action: (): void => { this.saveSettings() } })
        }
      }
    }.width('100%').height('100%')
  }

  @Builder
  private FormScroll(scroller: Scroller, owner?: SourceSettingDescriptor) {
    Scroll(scroller) {
      Column({ space: ThemeConstants.SPACE_MD }) {
        if (owner === undefined && this.authenticationAvailable) {
          GroupedListSection({ inModal: true }) {
            ConciseListRow({ title: t('source_account_settings'), leadingIcon: $r('sys.symbol.person'),
              action: (): void => { this.openAuthentication() } })
          }
        }
        if (!this.groups(owner).length) {
          KomaEmptyState({ title: t('source_pkg_no_settings') })
        }
        ForEach(this.groups(owner), (group: SettingsGroup) => {
          Column({ space: ThemeConstants.SPACE_XS }) {
            if (group.heading !== undefined) {
              SectionHeader({ title: group.heading.label, subtitle: group.heading.description })
            }
            GroupedListSection({ inModal: true, inset: ThemeConstants.SPACE_SM }) {
              ForEach(group.fields, (field: SourceSettingDescriptor, index: number) => {
                if (this.findField(field.id) !== undefined) {
                  this.RichRow(this.findField(field.id)!)
                  if (index < group.fields.length - 1) { ListDivider() }
                }
              }, (field: SourceSettingDescriptor): string => field.id)
            }
          }.width('100%')
        }, (group: SettingsGroup): string => group.id + '/' + group.fields.map((item: SourceSettingDescriptor): string =>
          item.id).join('/') + '/' + this.languageState.revision)
        if (owner === undefined) {
          KomaActionButton({ label: t('source_pkg_clear_settings'), kind: 'ghost', fullWidth: true,
            accentColor: ThemeConstants.DANGER, action: (): void => { this.confirmClearSavedSettings() } })
        }
      }.width('100%').padding({ top: ThemeConstants.SPACE_MD,
        bottom: owner === undefined ? ThemeConstants.SPACE_LG : this.layout.bottomAvoidHeight + ThemeConstants.SPACE_MD })
    }.layoutWeight(1).width('100%').align(Alignment.Top).scrollBar(BarState.Off)
      .clip(false)
      .onWillStartDragging((): void => { dismissInputOnDrag(this.getUIContext(), undefined, this.focus) })
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
      .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
  }

  private destinationTitle(name: string): string {
    if (name === 'SourceSettings') return t('source_pkg_settings_title')
    return this.findField(name.slice(8))?.label ?? t('source_pkg_settings_title')
  }

  private destinationSubtitle(name: string): string | undefined {
    if (name === 'SourceSettings') return sourceDisplayName(this.settingsSourceId, this.settingsSourceName)
    const field = this.findField(name.slice(8))
    return field !== undefined && field.kind === 'priority_list' && priorityReset(field, this.settingDraft[field.id]) !== undefined ?
      t('library_category_drag_to_sort') : undefined
  }

  // Resolve fields here so an open editor follows language changes and skips missing fields on dismissal.
  @Builder
  private Destination(name: string, scroller: Scroller) {
    HdsNavDestination() {
      if (name === 'SourceSettings') {
        this.FormPage(scroller)
      } else if (this.findField(name.slice(8))?.kind === 'subpage') {
        this.FormPage(scroller, this.findField(name.slice(8)))
      } else if (this.findField(name.slice(8)) !== undefined) {
        SourceSettingsEditor({ field: this.findField(name.slice(8))!, value: this.settingDraft[name.slice(8)], scroller,
          change: (value: SourceSettingValue): void => { this.changeField(name.slice(8), value) } })
      }
    }
    .titleBar(komaModalTitleBarOptions(this.destinationTitle(name), [komaModalCloseAction((): void => { this.onClose() })],
      this.destinationSubtitle(name)))
    .titleMode(HdsNavDestinationTitleMode.MODAL)
    .hideBackButton(name === 'SourceSettings')
    .bindToScrollable([scroller])
    .backgroundColor(Color.Transparent)
    .translate({ x: this.navigation.offset(name, scroller) })
  }

  build() {
    if (this.authentication !== null) {
      // Keep the draft in this owner while authentication uses the same sheet and the saved settings snapshot.
      SourceAuthenticationSheetHost({ request: this.authentication, active: this.active, inSettings: true,
        onAuthenticationChanged: () => { this.onAuthenticationChanged(); void this.refreshAccount() } })
    } else if (this.displayDescriptors[0]?.settingsVersion === 2) {
      KomaModalNavigationScaffold({ navigation: this.navigation,
        destination: (name: string, param: Object): void => { this.Destination(name, param as Scroller) } })
    } else {
      this.SettingsContent()
    }
  }
}
