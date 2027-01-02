import { KomaModalContent } from './KomaModalScaffold'
import { CutoutRect, viewportFromArea } from '../utils/ContentCutout'
import { ColorMetrics, LengthMetrics } from '@kit.ArkUI'
import { componentColor } from '../theme/OptionalColor'
import { AppStrings } from '../i18n/AppStrings'
import { ThemeConstants } from '../theme/ThemeConstants'
import { KomaChipSize, komaTagStyle } from '../theme/KomaChipSize'
import { komaAlertOptions, komaModalCardSurface } from '../theme/KomaPopupOptions'
import { SettingsFieldDescriptor, SettingsFieldOption, SettingsFieldValue } from '../model/SettingsFormFields'
import { appendTokenInput, isTextTokenList, priorityId, priorityReset, priorityRows, settingPair, tokensFor, tokenValue, validRichValue } from '../sourceRuntime/SourceSettingsV2'
import { dismissInputOnDrag, FormInputFocus } from '../state/ScrollInputFocus'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { KomaActionButton } from './ui/KomaActionButton'
import { controlTransition } from './ui/KomaChangingText'
import { KomaEmptyState } from './ui/KomaEmptyState'
import { KomaFormTextField } from './ui/KomaFormTextField'
import { KomaMenuAction, KomaMenuController, KomaMenuGroup } from './ui/KomaMenuController'
import { ConciseListRow } from './ui/ConciseListRow'
import { GroupedListSection, ListDivider, SectionHeader } from './ui/GroupedListSection'

function t(key: string): string { return AppStrings.get(key) }

// Keep the fade full-bleed like KomaModalScaffold. Insetting the gradient
// along with the list leaves a visible vertical seam on dark sheets.
@ComponentV2
export struct SourceSettingsFooter {
  @Local private layout: LayoutSafeAreaState = connectLayoutSafeArea()
  @Local private viewport?: CutoutRect = undefined
  @BuilderParam content: () => void

  private gradientColor(opacity: number): ResourceColor {
    const surface = componentColor(ThemeConstants.BG_SUB, this.getUIContext())
    return ColorMetrics.rgba(surface.red, surface.green, surface.blue, opacity).color
  }

  build() {
    Column() {
      // The system secondary and disabled fills are translucent. Back only the
      // button footprint so scrolling content still shows through the outer fade.
      Column() { this.content() }
        .width('100%')
        .backgroundColor(ThemeConstants.BG_SUB)
        .borderRadius(ThemeConstants.BUTTON_HEIGHT / 2)
    }
      .width('100%')
      .onAreaChange((_old: Area, area: Area): void => { this.viewport = viewportFromArea(area) })
      .padding({ left: this.layout.sidePadding(ThemeConstants.SPACE_LG, this.viewport).left,
        right: this.layout.sidePadding(ThemeConstants.SPACE_LG, this.viewport).right,
        top: ThemeConstants.SPACE_XL, bottom: this.layout.bottomAvoidHeight + ThemeConstants.SPACE_MD })
      .linearGradient({ direction: GradientDirection.Bottom,
        colors: [[this.gradientColor(0), 0], [this.gradientColor(0.9), 1]] })
  }
}

// Each destination owns only transient input and scroll state. Accepted edits
// belong to the surrounding sheet's draft until its one Save transaction.
@ComponentV2
export struct SourceSettingsEditor {
  @Require @Param field: SettingsFieldDescriptor
  @Require @Param value: SettingsFieldValue
  @Require @Param scroller: Scroller
  @Event change: (value: SettingsFieldValue) => void = () => {}
  @Provider('koma.formInputFocus') private focus: FormInputFocus = new FormInputFocus()
  @Local private headerKey: string = 'accept'
  @Local private input: string = ''
  @Local private raw: string = ''
  @Local private error: string = ''
  private menu: KomaMenuController = new KomaMenuController()

  aboutToAppear(): void {
    this.raw = Array.isArray(this.value) ? this.value.join(this.field.delimiter ?? ',') : String(this.value)
  }

  aboutToDisappear(): void { this.menu.close() }

  @Computed
  private get rows(): string[] {
    if (this.field.kind === 'priority_list') return priorityRows(this.field, this.value)
    if (this.field.kind === 'token_list') return tokensFor(this.field, this.value)
    return Array.isArray(this.value) ? this.value : []
  }

  private title(id: string): string {
    return this.field.options?.find((item: SettingsFieldOption): boolean => item.id === id)?.label ?? id
  }

  private publish(value?: SettingsFieldValue, keepInput: boolean = false): void {
    if (value === undefined || !validRichValue(this.field, value)) {
      this.error = t('source_form_invalid')
      return
    }
    // Removing a chip or choosing a suggestion keeps only the pending text.
    this.error = ''
    if (!keepInput) this.input = ''
    this.change(value)
  }

  private convert(): void {
    const items = this.raw.split(this.field.delimiter ?? ',').map((item: string): string => item.trim())
      .filter((item: string): boolean => item.length > 0)
    const value = tokenValue(this.field, items)
    if (value === undefined) { this.error = t('source_form_invalid'); return }
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: t('source_form_convert'), message: t('source_form_convert_message') + '\n' + items.join(' · '),
      primaryButton: { value: t('common_cancel'), action: (): void => {} },
      secondaryButton: { value: t('common_confirm'), action: (): void => { this.publish(value) } },
    }))
  }

  private add(text: string): void {
    if (this.field.kind === 'token_list') {
      this.publish(appendTokenInput(this.field, this.rows, text))
      return
    }
    const pair = settingPair(this.headerKey, text)
    if (pair === undefined) { this.error = t('source_form_bad_header'); return }
    const other = this.rows.filter((item: string): boolean => !item.startsWith('k1:' + this.headerKey + '='))
    this.publish(other.concat([pair]))
  }

  private remove(item: string): void {
    const next = this.rows.filter((row: string): boolean => row !== item)
    this.publish(this.field.kind === 'token_list' ? tokenValue(this.field, next) : next, isTextTokenList(this.field))
  }

  private move(from: number, to: number): void {
    const next = this.rows.slice()
    if (from === to || from < 0 || to < 0 || from >= next.length || to >= next.length) return
    next.splice(to, 0, next.splice(from, 1)[0])
    this.publish(next)
  }

  private chooseKey(): void {
    this.menu.open(this.getUIContext(), 'source-header-key', (): KomaMenuGroup[] => [{
      id: 'keys', items: ['accept', 'accept-language', 'cache-control'].map((name: string): KomaMenuAction => ({
        label: name, selected: this.headerKey === name, action: (): void => { this.headerKey = name; this.error = '' },
      })),
    }], (): void => { this.error = t('source_form_invalid') })
  }

  @Builder
  private Suggestions() {
    SectionHeader({ title: t('source_form_suggestions') })
    Scroll() {
      Row({ space: KomaChipSize.TAG_GAP }) {
        ForEach(this.field.suggestions ?? [], (item: string) => {
          Text(this.title(item))
            .attributeModifier(komaTagStyle())
            .fontColor(ThemeConstants.BRAND_PRIMARY)
            .backgroundColor(ThemeConstants.BG_SUB)
            .borderRadius(ThemeConstants.RADIUS_CARD)
            .accessibilityText(t('source_form_add') + ' ' + this.title(item))
            .onClick((): void => { this.publish(tokenValue(this.field, this.rows.concat([item])), isTextTokenList(this.field)) })
        }, (item: string): string => item)
      }.padding({ left: ThemeConstants.SPACE_LG, right: ThemeConstants.SPACE_LG,
        top: ThemeConstants.SPACE_XS, bottom: ThemeConstants.SPACE_SM })
    }.width('100%').align(Alignment.Start).scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
  }

  // Single-line TextInput discards pasted line breaks. Keep editing and selection
  // native, including insertion into pending text. Only Add or Done consumes it.
  @Builder
  private KeywordInput() {
    // TextArea has no showError. Match the native TextInput error gap and inset.
    Column({ space: ThemeConstants.SPACE_SM }) {
      TextArea({ text: this.input, placeholder: this.field.delimiter === undefined ?
        t('source_form_lines') : AppStrings.format('source_form_delimited', this.field.delimiter) })
        .accessibilityDescription(this.field.label)
        .width('100%')
        .align(Alignment.Center)
        .constraintSize({ minHeight: ThemeConstants.BUTTON_HEIGHT, maxHeight: ThemeConstants.BUTTON_HEIGHT * 3 })
        .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD, top: 10, bottom: 10 })
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontColor($r('sys.color.font_primary'))
        .placeholderFont({ size: ThemeConstants.FONT_SIZE_BODY })
        .placeholderColor($r('sys.color.font_tertiary'))
        .backgroundColor($r('sys.color.ohos_id_color_button_normal'))
        .borderRadius(ThemeConstants.LIST_ROW_RADIUS)
        .enableAutoFill(false)
        .enterKeyType(EnterKeyType.Done)
        .onFocus((): void => { this.focus.focus(this) })
        .onBlur((): void => { this.focus.blur(this) })
        .onDisAppear((): void => { this.focus.blur(this) })
        .onChange((next: string): void => { this.input = next; this.error = '' })
        .onSubmit((): void => { this.add(this.input) })
      if (this.error) {
        Text(this.error).fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor($r('sys.color.warning'))
          .width('100%').padding({ left: ThemeConstants.SPACE_LG }).transition(controlTransition())
      }
    }.layoutWeight(1)
  }

  @Builder
  private Input() {
    GroupedListSection({ inModal: true }) {
      if (this.field.kind === 'key_value_list') {
        ConciseListRow({ title: t('source_form_header'), trailingText: this.headerKey, trailingDropdown: true,
          action: (): void => { this.chooseKey() } }).id('source-header-key')
        ListDivider()
      }
      Row({ space: ThemeConstants.SPACE_SM }) {
        if (isTextTokenList(this.field)) {
          this.KeywordInput()
        } else {
          KomaFormTextField({ inlineLabel: this.field.kind === 'key_value_list' ? this.headerKey : this.field.label,
            value: this.input, automaticInputFill: false,
            // Latin header examples sit about 1 vp low. Keep the baseline fixed when typing.
            contentPadding: this.field.kind === 'key_value_list' ?
              { left: ThemeConstants.SPACE_LG, right: ThemeConstants.SPACE_LG, top: 0, bottom: 2 } : undefined,
            placeholder: this.field.kind === 'key_value_list' ? this.headerKey === 'accept' ? 'text/plain' :
              this.headerKey === 'accept-language' ? 'zh' : 'no-cache' : '',
            validationError: this.error || undefined, change: (value: string): void => { this.input = value; this.error = '' },
            submit: (): void => { this.add(this.input) } }).layoutWeight(1)
        }
        KomaActionButton({ label: t('source_form_add'), compact: true, isEnabled: this.input.length > 0,
          action: (): void => { this.add(this.input) } })
      }.alignItems(VerticalAlign.Top).padding(ThemeConstants.SPACE_MD).width('100%')
    }
  }

  private itemTitle(item: string): string {
    // Only the first '=' separates the header name. Values such as max-age=60 keep the rest.
    return this.field.kind === 'token_list' ? this.title(item) : item.slice(3, item.indexOf('='))
  }

  @Builder
  private Keywords() {
    GroupedListSection({ inModal: true }) {
      Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.Start, alignItems: ItemAlign.Center,
        space: { main: LengthMetrics.vp(ThemeConstants.SPACE_SM) } }) {
        ForEach(this.rows, (item: string) => {
          // Reserve touch padding in layout so a wrapped keyword keeps its full hit area.
          Column() {
            // Row can measure a wrapping Text at the entire inner width even
            // with flexShrink. Reserve the trailing glyph within the text box.
            Stack({ alignContent: Alignment.End }) {
              Text(this.title(item))
                .fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontWeight(FontWeight.Medium)
                .fontColor(ThemeConstants.BRAND_PRIMARY).wordBreak(WordBreak.BREAK_ALL)
                .padding({ right: ThemeConstants.SPACE_LG + ThemeConstants.SPACE_XS })
              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize(ThemeConstants.FONT_SIZE_TAG).fontWeight(FontWeight.Medium)
                .fontColor([ThemeConstants.BRAND_PRIMARY]).width(ThemeConstants.SPACE_LG).accessibilityLevel('no')
            }
            .constraintSize({ minHeight: KomaChipSize.COMPACT_HEIGHT, maxWidth: '100%' })
            .padding({ left: KomaChipSize.COMPACT_REMOVABLE_START_PADDING, right: ThemeConstants.SPACE_SM,
              top: ThemeConstants.SPACE_XS, bottom: ThemeConstants.SPACE_XS })
            .borderRadius(KomaChipSize.COMPACT_HEIGHT / 2)
            .backgroundColor(ThemeConstants.SOFT_TINT)
          }
          .constraintSize({ maxWidth: '100%' })
          .padding({ top: KomaChipSize.COMPACT_STRIP_HIT_EXTENSION, bottom: KomaChipSize.COMPACT_STRIP_HIT_EXTENSION })
          .focusable(true).accessibilityGroup(true).accessibilityRole(AccessibilityRoleType.BUTTON)
          .accessibilityText(t('common_remove') + ' ' + this.title(item))
          .transition(controlTransition())
          .onClick((): void => { this.remove(item) })
        }, (item: string): string => item)
      }.width('100%').padding({
        left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD,
        top: ThemeConstants.SPACE_MD - KomaChipSize.COMPACT_STRIP_HIT_EXTENSION,
        bottom: ThemeConstants.SPACE_MD - KomaChipSize.COMPACT_STRIP_HIT_EXTENSION,
      })
    }
  }

  @Builder
  private AddedItems() {
    GroupedListSection({ inModal: true }) {
      ForEach(this.rows, (item: string) => {
        if (item !== this.rows[0]) { ListDivider() }
        ConciseListRow({ title: this.itemTitle(item), wrapTitle: true, showChevron: false,
          subtitle: this.field.kind === 'key_value_list' ? item.slice(item.indexOf('=') + 1) : '',
          subtitleMaxLines: 2147483647, trailingIcon: $r('sys.symbol.xmark'),
          trailingIconLabel: t('common_remove') + ' ' + this.itemTitle(item),
          trailingIconAction: (): void => { this.remove(item) } })
      }, (item: string): string => item)
    }
  }

  @Builder
  private RawFallback() {
    GroupedListSection({ inModal: true }) {
      Column({ space: ThemeConstants.SPACE_MD }) {
        if (this.field.kind === 'token_list') {
          Text(t('source_form_raw_hint'))
            .width('100%').fontSize(ThemeConstants.FONT_SIZE_BODY).fontColor(ThemeConstants.TEXT_PRIMARY)
            .padding(ThemeConstants.SPACE_MD).backgroundColor(ThemeConstants.SOFT_TINT)
            .borderRadius(ThemeConstants.RADIUS_MD)
          KomaFormTextField({ label: t('source_form_raw'), value: this.raw, automaticInputFill: false,
            validationError: this.error || undefined, change: (text: string): void => { this.raw = text; this.error = '' } })
        } else if (this.field.kind === 'priority_list') {
          Text(t('source_form_order_locked')).fontColor(ThemeConstants.TEXT_SECONDARY)
          Text(Array.isArray(this.value) ? this.value.join('\n') : String(this.value))
            .fontColor(ThemeConstants.TEXT_PRIMARY).width('100%')
        } else {
          Text(t('source_form_invalid')).fontColor(ThemeConstants.DANGER)
        }
      }.width('100%').padding(ThemeConstants.SPACE_MD)
    }
  }

  private orderMenu(id: string): void {
    this.menu.open(this.getUIContext(), 'source-priority-' + id, (): KomaMenuGroup[] => [{
      id: 'order',
      items: [-1, 1].map((direction: number): KomaMenuAction => ({
        label: t(direction < 0 ? 'source_form_up' : 'source_form_down'),
        isEnabled: priorityId(this.rows[direction < 0 ? 0 : this.rows.length - 1] ?? '') !== id,
        action: (): void => {
          const from = this.rows.map(priorityId).indexOf(id)
          this.move(from, from + direction)
        },
      })),
    }], (): void => { this.menu.close() })
  }

  @Builder
  private PriorityItem(id: string) {
    Row() {
      ConciseListRow({ title: this.title(id), hasSwitch: true, showChevron: false,
        action: (): void => { this.orderMenu(id) },
        checked: this.rows.includes('p1:+' + id), switchAction: (enabled: boolean): void => {
          this.publish(this.rows.map((row: string): string =>
            priorityId(row) === id ? (enabled ? 'p1:+' : 'p1:-') + id : row))
        } }).id('source-priority-' + id).layoutWeight(1)
      SymbolGlyph($r('sys.symbol.line_3_horizontal')).fontSize(20).fontColor([ThemeConstants.TEXT_SECONDARY])
        .margin({ right: ThemeConstants.SPACE_MD })
    }.width('100%').alignItems(VerticalAlign.Center)
  }

  build() {
    Column() {
      KomaModalContent({ content: (): void => { this.EditorList() } }).layoutWeight(1)
      SourceSettingsFooter() {
        KomaActionButton({ label: t(this.field.kind === 'priority_list' ? 'source_form_order' : 'common_reset'),
          fullWidth: true, isEnabled: this.field.kind !== 'priority_list' || this.canReorder(),
          action: (): void => {
            const value = this.field.kind === 'priority_list' ? priorityReset(this.field, this.value) : this.field.defaultValue
            if (value !== undefined) this.publish(value)
          } })
      }
    }.width('100%').height('100%')
  }

  @Builder
  private EditorList() {
    if (this.field.kind === 'priority_list' && this.canReorder()) {
      List({ scroller: this.scroller, space: ThemeConstants.SPACE_XS }) {
        ForEach(this.rows.map(priorityId), (id: string) => {
          ListItem() { this.PriorityItem(id) }
            .backgroundColor(komaModalCardSurface()).borderRadius(ThemeConstants.RADIUS_CARD)
        }, (id: string): string => id)
          .onMove((from: number, to: number): void => { this.move(from, to) })
      }.layoutWeight(1).width('100%').contentStartOffset(ThemeConstants.SPACE_MD)
        .clip(false).cachedCount(3, true)
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
    } else {
      List({ scroller: this.scroller, space: ThemeConstants.SPACE_SM }) {
        if (!validRichValue(this.field, this.value)) {
          ListItem() { this.RawFallback() }
          if (this.field.kind === 'token_list') {
            ListItem() {
              KomaActionButton({ label: t('source_form_convert'), kind: 'secondary', fullWidth: true,
                action: (): void => { this.convert() } })
            }
          }
        } else {
          ListItem() { this.Input() }
          if (this.field.kind === 'token_list' && (this.field.suggestions?.length ?? 0) > 0) {
            ListItem() {
              Column() { this.Suggestions() }.width('100%').alignItems(HorizontalAlign.Start)
            }
          }
          if (!this.rows.length) {
            ListItem() { KomaEmptyState({ title: t('source_form_empty') }) }
          } else if (isTextTokenList(this.field)) {
            ListItem() { this.Keywords() }
          } else {
            ListItem() { this.AddedItems() }
          }
        }
      }.layoutWeight(1).width('100%').contentStartOffset(ThemeConstants.SPACE_MD)
        .clip(false).cachedCount(3, true)
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
        .onWillStartDragging((): void => { dismissInputOnDrag(this.getUIContext(), undefined, this.focus) })
    }
  }

  private canReorder(): boolean {
    return priorityReset(this.field, this.value) !== undefined
  }
}
