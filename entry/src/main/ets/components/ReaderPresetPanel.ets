import { common } from '@kit.AbilityKit'
import { AppStrings } from '../i18n/AppStrings'
import { readerControlDirection, readerControlDirectionLabelKey } from '../model/ReaderControlChoices'
import { PRESET_NAME_LIMIT } from '../model/ReaderPreferenceColumns'
import {
  DEFAULT_READER_PREFERENCES, getReaderContinuousPageGapModeLabel, getReaderPageModeLabel, getReaderWideImageModeLabel,
  normalizeReaderPreferences, ReaderLayoutPreset, ReaderPreferences, ReaderPreferencesStore,
} from '../model/ReaderPreferencesStore'
import { komaAlertOptions, komaCustomDialogOptions, komaShowToast } from '../theme/KomaPopupOptions'
import { ThemeConstants } from '../theme/ThemeConstants'
import { SecondaryListScaffold } from './SecondaryListScaffold'
import { ConciseListRow } from './ui/ConciseListRow'
import { GroupedListSection, ListDivider } from './ui/GroupedListSection'
import { controlFeedback, controlTransition } from './ui/KomaChangingText'
import { KomaEmptyState } from './ui/KomaEmptyState'
import { KomaTextInputDialog } from './ui/KomaTextInputDialog'

function s(key: string): string {
  return AppStrings.get(key)
}

@ObservedV2
class ReaderPresetCount {
  @Trace value: number = -1

  label(): string {
    return this.value < 0 ? '' : this.value === 0 ? s('reader_preset_none') : String(this.value)
  }
}

export const readerPresetCount = new ReaderPresetCount()

function summary(p: ReaderPreferences): string {
  const direction = readerControlDirection({ pageMode: p.pageMode, readingDirection: p.readingDirection })
  const parts: string[] = []
  if (direction === 'continuous') {
    parts.push(s('reader_webtoon_settings'), AppStrings.format('reader_preset_width', p.webtoonWidth),
      AppStrings.format('reader_preset_gap', getReaderContinuousPageGapModeLabel(p.continuousPageGapMode)))
  } else if (direction === 'continuous_ltr' || direction === 'continuous_rtl') {
    parts.push(s(readerControlDirectionLabelKey(direction)))
  } else {
    parts.push(getReaderPageModeLabel(p.pageMode))
    if (direction !== 'vertical_page') parts.push(s(readerControlDirectionLabelKey(direction)))
    if (p.wideImageMode !== 'keep_single') parts.push(getReaderWideImageModeLabel(p.wideImageMode))
  }
  if (p.trimPageMarginsEnabled) parts.push(s('reader_preset_trim'))
  return parts.join(' · ')
}

@ComponentV2
export struct ReaderPresetPanel {
  @Param management: boolean = false
  @Param inModal: boolean = false
  @Param scroller: Scroller = new Scroller()
  @Param preferences: ReaderPreferences = DEFAULT_READER_PREFERENCES
  @Event onApply: (next: ReaderPreferences) => void = () => {}
  @Local private items: ReaderLayoutPreset[] = []
  @Local private ready: boolean = false
  @Local private failed: boolean = false
  @Local private pending: boolean = false
  @Local private draft: string = ''
  @Local private editingId: string = ''
  @Local private snapshot: ReaderPreferences = DEFAULT_READER_PREFERENCES
  private store?: ReaderPreferencesStore
  private dialog: number = -1
  private opening: boolean = false

  aboutToAppear(): void {
    this.store = new ReaderPreferencesStore(this.getUIContext().getHostContext() as common.UIAbilityContext)
    this.load()
  }

  aboutToDisappear(): void {
    this.store = undefined
    this.dismiss()
  }

  private load(): void {
    const store = this.store
    if (!store) return
    void store.layoutPresets().then((items: ReaderLayoutPreset[]): void => {
      if (this.store === store) this.publish(items)
    }).catch((): void => {
      if (this.store === store) this.failed = true
    })
  }

  private publish(items: ReaderLayoutPreset[]): void {
    readerPresetCount.value = items.length
    const update = (): void => {
      this.items = items
      this.ready = true
      this.failed = false
    }
    const feedback = controlFeedback()
    if (!this.ready || feedback.duration === 0) update()
    else this.getUIContext().animateTo(feedback, update)
  }

  private notify(key: string): void {
    komaShowToast(this.getUIContext(), { message: s(key) })
  }

  private dismiss(): void {
    if (this.dialog < 0) return
    const id = this.dialog
    this.dialog = -1
    try {
      this.getUIContext().getPromptAction().closeCustomDialog(id)
    } catch (_error) {
      // The system can already have dismissed this dialog while the save was pending.
    }
  }

  private edit(item?: ReaderLayoutPreset): void {
    if (this.pending || this.opening || this.dialog >= 0 || !this.store) return
    this.draft = item?.name ?? ''
    this.editingId = item?.id ?? ''
    this.snapshot = item ? item.applyTo(DEFAULT_READER_PREFERENCES) : normalizeReaderPreferences(this.preferences)
    this.opening = true
    void this.getUIContext().getPromptAction().openCustomDialog(komaCustomDialogOptions({
      builder: (): void => { this.NameDialog() }, alignment: DialogAlignment.Center, autoCancel: true,
      onDidDisappear: (): void => { this.dialog = -1 },
    })).then((id: number): void => {
      this.dialog = id
      if (!this.store) this.dismiss()
    }).catch((): void => { this.notify('reader_preset_failed') })
      .finally((): void => { this.opening = false })
  }

  private async save(): Promise<void> {
    if (!this.store || this.pending || !this.validName()) return
    this.pending = true
    const creating = !this.editingId
    try {
      const items = creating ? await this.store.createPreset(this.draft, this.snapshot) :
        await this.store.renamePreset(this.editingId, this.draft)
      readerPresetCount.value = items.length
      if (this.store) {
        this.dismiss()
        this.publish(items)
        if (creating) this.notify('reader_preset_saved')
      }
    } catch (_error) {
      if (this.store) this.notify('reader_preset_failed')
    } finally {
      this.pending = false
    }
  }

  private validName(): boolean {
    return this.draft.trim().length > 0 && this.draft.trim().length <= PRESET_NAME_LIMIT
  }

  @Builder
  private NameDialog() {
    KomaTextInputDialog({
      title: s(this.editingId ? 'reader_preset_rename' : 'reader_preset_new'),
      label: summary(this.snapshot), wrapLabel: true, placeholder: s('reader_preset_name'),
      value: this.draft, busy: this.pending, confirmLabel: s('common_save'), confirmEnabled: this.validName(),
      error: this.draft.trim().length > PRESET_NAME_LIMIT ? AppStrings.format('reader_preset_limit', PRESET_NAME_LIMIT) : '',
      change: (value: string): void => { this.draft = value },
      confirm: (): void => { void this.save() }, cancel: (): void => { this.dismiss() },
    })
  }

  private confirmDelete(item: ReaderLayoutPreset): void {
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: s('reader_preset_delete'), message: item.name + '\n' + s('reader_preset_delete_hint'),
      primaryButton: { value: s('common_cancel'), action: (): void => {} },
      secondaryButton: { value: s('common_delete'), fontColor: ThemeConstants.DANGER,
        action: (): void => { void this.remove(item.id) } },
    }))
  }

  private async remove(id: string): Promise<void> {
    if (!this.store || this.pending) return
    this.pending = true
    try {
      const items = await this.store.deletePreset(id)
      readerPresetCount.value = items.length
      if (this.store) this.publish(items)
    } catch (_error) {
      if (this.store) this.notify('reader_preset_failed')
    } finally {
      this.pending = false
    }
  }

  private move(from: number, to: number): void {
    if (!this.store || this.pending || from === to || !this.items[from] || !this.items[to]) return
    const previous = this.items
    const next = previous.slice()
    const item = next.splice(from, 1)[0]
    next.splice(to, 0, item)
    // Native drag owns the animation and needs the stable keys reordered synchronously.
    this.items = next
    this.pending = true
    void this.store.movePreset(item.id, to).catch((): void => {
      this.items = previous
      if (this.store) this.notify('reader_preset_failed')
    }).finally((): void => { this.pending = false })
  }

  @Builder
  private ApplyMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(this.items, (item: ReaderLayoutPreset) => {
        MenuItem({ content: item.name })
          .onClick((): void => { select((): void => { this.onApply(item.applyTo(this.preferences)) }) })
      }, (item: ReaderLayoutPreset): string => item.id)
    }
  }

  @Builder
  private EditMenu(item: ReaderLayoutPreset, select: (action: () => void) => void) {
    Menu() {
      MenuItem({ content: s('reader_preset_rename') })
        .onClick((): void => { select((): void => { this.edit(item) }) })
      MenuItem({ content: s('common_delete') })
        .onClick((): void => { select((): void => { this.confirmDelete(item) }) })
    }
  }

  // Resolve through the current list so a retained ForEach key sees a rename.
  private current(item: ReaderLayoutPreset): ReaderLayoutPreset {
    return this.items.find(row => row.id === item.id) ?? item
  }

  @Builder
  private ManagementList() {
    SecondaryListScaffold({ scroller: this.scroller, inModal: this.inModal }) {
      ForEach(this.items, (item: ReaderLayoutPreset) => {
        ListItem() {
          GroupedListSection({ inModal: this.inModal }) {
            Row() {
              ConciseListRow({ title: this.current(item).name, wrapTitle: true,
                subtitle: summary(item.applyTo(DEFAULT_READER_PREFERENCES)), subtitleMaxLines: 4,
                trailingDropdown: true, showChevron: false, dropdownMenuEnabled: true,
                dropdownMenuBuilder: (select: (action: () => void) => void) => { this.EditMenu(this.current(item), select) } })
                .layoutWeight(1)
              SymbolGlyph($r('sys.symbol.line_3_horizontal')).fontSize(22)
                .fontColor([$r('sys.color.font_secondary')]).margin({ right: ThemeConstants.SPACE_MD })
            }.width('100%')
          }
        }.transition(controlTransition())
      }, (item: ReaderLayoutPreset): string => item.id)
      .onMove((from: number, to: number): void => { this.move(from, to) })
      if (this.items.length === 0 && (this.ready || this.failed)) {
        ListItem() {
          KomaEmptyState({ title: s(this.failed ? 'reader_preset_failed' : 'reader_preset_none'),
            message: this.failed ? '' : s('reader_preset_empty'), showAction: this.failed,
            actionLabel: s('common_retry'), action: (): void => { this.load() } })
        }.transition(controlTransition())
      }
    }
  }

  build() {
    if (this.management) {
      this.ManagementList()
    } else {
      GroupedListSection({ title: s('reader_presets'), headerSpacing: ThemeConstants.SPACE_SM }) {
        ConciseListRow({ title: s('reader_preset_apply'), isEnabled: this.items.length > 0 || this.failed,
          trailingText: this.failed ? s('common_retry') : this.ready ? readerPresetCount.label() : '',
          trailingDropdown: this.items.length > 0, showChevron: false, dropdownMenuEnabled: this.items.length > 0,
          dropdownMenuBuilder: (select: (action: () => void) => void) => { this.ApplyMenu(select) },
          action: (): void => { if (this.failed) this.load() } })
        ListDivider()
        ConciseListRow({ title: s('reader_preset_save'), wrapTitle: true, showChevron: false,
          action: (): void => { this.edit() } })
      }
    }
  }
}
