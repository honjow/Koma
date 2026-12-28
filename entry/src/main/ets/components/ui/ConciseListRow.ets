import { komaControlMaterial } from '../../theme/KomaMaterial'
import { komaMenuOptions } from '../../theme/KomaPopupOptions'
import { fileUri } from '@kit.CoreFileKit'
import { image } from '@kit.ImageKit'
import {
  HdsListItemCard,
  HdsListItemCardOptions,
  PrefixCustomBuilder,
  PrefixImage,
  SuffixCustomBuilder,
  SuffixButton,
  SuffixIcon,
  SuffixIconOptions,
  SuffixSubIcon,
  SuffixSwitch,
  SuffixText,
  SuffixTextAndArrow,
} from '@kit.UIDesignKit'
import { ColorMetrics, ImageModifier, LengthMetrics, ProgressButtonV2, ProgressButtonV2Color,
  SymbolGlyphModifier, TextModifier } from '@kit.ArkUI'
import { connectLanguageState } from '../../state/LanguageState'
import { AppearanceState, connectAppearanceState } from '../../state/AppearanceState'
import { KomaChangingText } from './KomaChangingText'
import { ThemeConstants } from '../../theme/ThemeConstants'
import { componentColor } from '../../theme/OptionalColor'
import { AppStrings } from '../../i18n/AppStrings'
import type { SourceHealthListStatus } from '../../model/SourceHealthCheck'
import { CoverPixelMapLease, CoverPixelMapMemoryCache } from '../../model/CoverPixelMapMemoryCache'

const SOURCE_IDENTITY_DECODE_HISTORY_LIMIT: number = 128
const SOURCE_IDENTITY_DECODE_CACHE_BYTES: number = 8 * 1024 * 1024
const sourceIdentityPixelCache = new CoverPixelMapMemoryCache(SOURCE_IDENTITY_DECODE_HISTORY_LIMIT,
  SOURCE_IDENTITY_DECODE_CACHE_BYTES)
let nextSourceIdentityDecodeScope: number = 0
// The normal and animated list items can create different HDS rows for the
// same icon. Keep readiness by local URI across those mounts. Image still owns
// the decoded data, and an unseen URI always starts with asynchronous loading.
const decodedSourceIdentityUris: Set<string> = new Set()

@ObservedV2
export class SourceIdentityIconState {
  readonly decodeScope: number = ++nextSourceIdentityDecodeScope
  @Trace uri: string = ''
  @Trace reloadRevision: number = 0
  loading: boolean = false
  automaticRequestKey: string = ''
}

export function conciseCardOptions(options: HdsListItemCardOptions,
  radius: number = ThemeConstants.LIST_ROW_RADIUS): HdsListItemCardOptions {
  options.cardPrefixMargin = 0
  options.cardSuffixMargin = 0
  options.cardBackgroundColor = Color.Transparent
  options.cardBorderRadius = radius
  options.hoverBorderRadius = radius
  return options
}

const CONCISE_COUNTER_DISABLED_OPACITY: number = 0.45
const CONCISE_COUNTER_BUTTON_WIDTH: number = 32
const CONCISE_COUNTER_BUTTON_HEIGHT: number = 30
const CONCISE_LEADING_ICON_SIZE: number = 30
const CONCISE_LEADING_ICON_RADIUS: number = 7
const CONCISE_WRAPPED_TITLE_MAX_LINES: number = 2147483647
const SOURCE_SUMMARY_CHEVRON_SIZE: number = ThemeConstants.LIST_CHEVRON_SIZE
const SOURCE_SUMMARY_CHEVRON_SLOT: number = 40

function conciseTitleModifier(color: ResourceColor, maxLines: number = 1,
  wordBreak: WordBreak = WordBreak.BREAK_WORD, overflow: TextOverflow = TextOverflow.Ellipsis): TextModifier {
  return new TextModifier()
    .fontSize(ThemeConstants.FONT_SIZE_LIST_ITEM)
    .fontWeight(FontWeight.Regular)
    .fontColor(color)
    .maxLines(maxLines)
    .wordBreak(wordBreak)
    .textOverflow({ overflow: overflow })
}

function conciseSubtitleModifier(color: ResourceColor, maxLines: number = 2): TextModifier {
  return new TextModifier()
    .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
    .fontColor(color)
    .maxLines(maxLines)
    .textOverflow({ overflow: TextOverflow.Ellipsis })
}

@Builder
function ConciseColoredIcon(icon: Resource, fill: ResourceColor) {
  Stack() {
    SymbolGlyph(icon)
      .fontSize(18)
      .fontColor([Color.White])
  }
  .width(CONCISE_LEADING_ICON_SIZE)
  .height(CONCISE_LEADING_ICON_SIZE)
  .borderRadius(CONCISE_LEADING_ICON_RADIUS)
  .backgroundColor(fill)
}

// Settings home creates all its visible links in the entry frame. Keep
// these native HDS cards out of the state machinery for switches, menus and
// asynchronously decoded source icons.
@ComponentV2
export struct ConciseSymbolLink {
  @Require @Param title: ResourceStr
  @Require @Param subtitle: ResourceStr
  @Require @Param icon: Resource
  @Require @Param fill: ResourceColor
  @Consumer('koma.groupedList.surfaceRadius') private groupedSurfaceRadius: number = ThemeConstants.LIST_ROW_RADIUS
  @Event action: () => void = () => {}

  @Builder
  private Prefix() {
    Row() {
      ConciseColoredIcon(this.icon, this.fill)
    }
    .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_SM })
  }

  build() {
    Column() {
      HdsListItemCard(conciseCardOptions({
        textItem: {
          primaryText: { text: this.title, modifier: conciseTitleModifier($r('sys.color.font_primary')) },
          secondaryText: this.subtitle ?
            { text: this.subtitle, modifier: conciseSubtitleModifier($r('sys.color.font_secondary')) } : undefined,
        },
        prefixItem: new PrefixCustomBuilder(() => { this.Prefix() }),
        suffixItem: new SuffixTextAndArrow({ text: '' }, { color: Color.Gray }),
        enable: true,
        onClick: () => { this.action() },
      }, this.groupedSurfaceRadius))
    }
    .width('100%')
  }
}

// Provider rows only need a local brand image, two text lines and an independent
// status/action slot. Keep native card metrics and the suffix anchor on updates.
@ComponentV2
export struct ConciseImageLink {
  @Require @Param title: ResourceStr
  @Require @Param subtitle: ResourceStr
  @Require @Param leadingImage: Resource
  @Param isEnabled: boolean = true
  @Consumer('koma.groupedList.surfaceRadius') private groupedSurfaceRadius: number = ThemeConstants.LIST_ROW_RADIUS
  @Event action: () => void = () => {}
  @BuilderParam suffixBuilderParam?: () => void
  private customSuffixItem: SuffixCustomBuilder | undefined = undefined

  @Builder
  private WrappedSuffixBuilder() {
    Row() {
      if (this.suffixBuilderParam) {
        this.suffixBuilderParam()
      }
    }
    .padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_MD })
  }

  private suffixItem(): SuffixCustomBuilder {
    if (this.customSuffixItem === undefined) {
      this.customSuffixItem = new SuffixCustomBuilder(() => { this.WrappedSuffixBuilder() })
    }
    return this.customSuffixItem
  }

  build() {
    Column() {
      HdsListItemCard(conciseCardOptions({
        textItem: {
          primaryText: { text: this.title, modifier: conciseTitleModifier($r('sys.color.font_primary')) },
          secondaryText: this.subtitle ?
            { text: this.subtitle, modifier: conciseSubtitleModifier($r('sys.color.font_secondary')) } : undefined,
        },
        prefixItem: new PrefixImage({
          image: this.leadingImage,
          modifier: new ImageModifier().alt($r('sys.media.ohos_app_icon'))
            .width(ThemeConstants.SOURCE_LIST_ICON_SIZE).height(ThemeConstants.SOURCE_LIST_ICON_SIZE)
            .borderRadius(ThemeConstants.SOURCE_LIST_ICON_RADIUS),
        }),
        suffixItem: this.suffixItem(),
        enable: this.isEnabled,
        onClick: () => {
          if (this.isEnabled) {
            this.action()
          }
        },
      }, this.groupedSurfaceRadius))
    }
    .width('100%')
    .opacity(this.isEnabled ? 1.0 : 0.4)
  }
}

@Builder
export function KomaVipBadge() {
  Text('VIP')
    .fontSize(10)
    .fontWeight(FontWeight.Medium)
    .fontColor($r('app.color.koma_membership_button_text'))
    .backgroundColor($r('app.color.koma_membership_button_fill'))
    .borderRadius(ThemeConstants.RADIUS_ROUND)
    .padding({ left: 5, right: 5, top: 2.5, bottom: 2.5 })
    .flexShrink(0)
}

@ComponentV2
export struct ConciseListRow {
  @Param title: ResourceStr = ''
  @Param showVipBadge: boolean = false
  @Param wrapTitle: boolean = false
  // URL-like titles keep their existing character breaks; prose can opt into word breaks.
  @Param wrapTitleByWord: boolean = false
  @Param subtitle: ResourceStr = ''
  @Param subtitleMaxLines: number = 2
  @Param description: string = ''
  @Param healthStatus: SourceHealthListStatus | undefined = undefined
  // Only catalog cards opt in. Both presentations keep the same HDS press
  // surface, icon, heading and controls. Other rows use their native slots.
  @Param fullWidthSourceSummary?: boolean = undefined
  @Param subtitleContentRating: boolean = false
  @Param trailingText: ResourceStr = ''
  @Param trailingTextColor: ResourceColor | undefined = undefined
  @Param trailingIcon: Resource | undefined = undefined
  @Param trailingIconColor: ResourceColor | undefined = undefined
  @Param trailingIconLabel: ResourceStr = ''
  @Param trailingIconWithChevron: boolean = false
  @Event trailingIconAction?: () => void
  @Param actionButtonText: ResourceStr = ''
  @Param actionButtonEnabled: boolean = true
  @Param actionButtonBusy: boolean = false
  @Param actionButtonProgress: number | undefined = undefined
  @Param trailingMaxLines: number = 1
  @Param selectionChecked?: boolean = undefined
  @Param selectionReplacesText: boolean = false
  @Param trailingTextFontSize: Resource | number = ThemeConstants.FONT_SIZE_CAPTION
  @Param trailingTextPaddingRight: number = 0
  @Param leadingImageUrl: string = ''
  @Param leadingImage: Resource | undefined = undefined
  @Param leadingImageSize: number = 0
  @Param leadingImageRadius: number = 0
  @Param leadingIcon: Resource | undefined = undefined
  // Monochrome SVGs share the symbol slot, unlike the larger cover/image prefix.
  @Param leadingIconIsSvg: boolean = false
  @Param leadingIconBackgroundColor: ResourceColor | undefined = undefined
  // Source rows use one host-owned identity slot. It is rendered inside this
  // component because HDS invokes PrefixCustomBuilder through NAPI; callers
  // must not construct another component or global builder across that edge.
  @Param hasSourceIdentityPrefix: boolean = false
  @Param sourceIdentityResource?: Resource = undefined
  @Param sourceIdentityInset: number = 0
  @Param sourceIdentityIconUri: string = ''
  @Param decodeSourceIdentityLocally: boolean = false
  @Param sourceIdentityIconDecodeScope: number = 0
  @Param sourceIdentityIconReloadRevision: number = 0
  @Param sourceIdentityIconSize: number = ThemeConstants.SOURCE_LIST_ICON_SIZE
  @Param sourceIdentityIconReloadable: boolean = false
  @Event onSourceIdentityIconReload: () => void = () => {}
  @Event onSourceIdentityIconNeeded: () => void = () => {}
  @Param allowSynchronousSourceIconReload: boolean = true
  @Param showSourceIdentityPlaceholderWhileLoading: boolean = false
  @Param sourceIdentityFallbackIcon: Resource = $r('sys.symbol.compass')
  @Param sourceIdentityFallbackColor: ResourceColor = ThemeConstants.SOURCE_WASM_COLOR
  private sourceIdentityPrefixItem: PrefixCustomBuilder | undefined = undefined
  @Local private sourceIdentityPixels: image.PixelMap | undefined = undefined
  private sourceIdentityPixelLease: CoverPixelMapLease | undefined = undefined
  private sourceIdentityMounted: boolean = false
  private sourceIdentityRequest: number = 0
  private sourceIdentityPixelUri: string = ''
  private customSuffixItem: SuffixCustomBuilder | undefined = undefined
  private selectionSuffixItem: SuffixCustomBuilder | undefined = undefined
  private progressSuffixItem: SuffixCustomBuilder | undefined = undefined
  private readOnlySwitchSuffixItem: SuffixCustomBuilder | undefined = undefined
  @Local private switchSuffixItem: SuffixSwitch | undefined = undefined
  @Local private switchAppearanceState: AppearanceState = connectAppearanceState()
  private switchNativeValue: boolean = false
  private switchSuffixAccent: string = ''
  @Local private decodedSourceIdentityUri: string = ''
  @Param count: number = -1
  @Param destructive: boolean = false
  @Param showChevron: boolean = true
  @Param trailingSwatchColor: ResourceColor | undefined = undefined
  @Param animateDropdownText: boolean = false
  @Param trailingDropdown: boolean = false
  @Param dropdownMenuEnabled: boolean = false
  @Local private dropdownMenuShown: boolean = false
  @Param hasSwitch: boolean = false
  @Param switchReadOnly: boolean = false
  @Param hasCounter: boolean = false
  @Param counterValue: string = ''
  @Param counterDecreaseEnabled: boolean = true
  @Param counterIncreaseEnabled: boolean = true
  @Param checked: boolean = false
  @Param isEnabled: boolean = true
  @Param primaryColor: ResourceColor | undefined = undefined
  @Param secondaryColor: ResourceColor | undefined = undefined
  @Param suffixPaddingRight: Length = ThemeConstants.SPACE_MD
  // Custom prefixes can opt into the same text alignment as HDS leading
  // icons without changing older custom-prefix consumers (such as covers).
  @Param prefixActsAsLeading: boolean = false
  @Param prefixPaddingLeft: Length = ThemeConstants.SPACE_SM
  @Param prefixPaddingRight: Length = ThemeConstants.SPACE_SM
  // Zero means “take the enclosing GroupedListSection's computed surface”.
  // Standalone rows have no provider and retain LIST_ROW_RADIUS instead.
  @Param surfaceRadius: number = 0
  @Consumer('koma.groupedList.surfaceRadius') private groupedSurfaceRadius: number = ThemeConstants.LIST_ROW_RADIUS
  @Event action?: () => void
  @Event actionButtonAction?: () => void
  @BuilderParam suffixBuilderParam?: () => void
  @BuilderParam prefixBuilderParam?: () => void
  // Preserve a caller's established text geometry while sharing the native
  // inset press/hover surface. Existing rows retain their HDS text contract.
  @BuilderParam textBuilderParam?: () => void
  // Put a single-line title's preview before the native HDS suffix. A custom
  // suffix would replace the standard navigation arrow along with its spacing.
  @BuilderParam titlePreviewBuilder?: () => void
  @BuilderParam dropdownMenuBuilder: (select: (action: () => void) => void) => void =
    this.EmptyDropdownMenu
  @Event switchAction?: (value: boolean) => void
  @Event counterDecreaseAction?: () => void
  @Event counterIncreaseAction?: () => void

  aboutToAppear(): void {
    this.syncSwitchSuffix()
    const uri = this.sourceIdentityUri()
    if (this.decodeSourceIdentityLocally && uri.length > 0) {
      // A disclosure swaps the virtual row and the temporary animated row.
      // Seed the next prefix before its first paint with the same decoded map.
      const lease = sourceIdentityPixelCache.acquire(this.sourceIdentityDecodeKey(uri, this.sourceIdentityDecodeSize()))
      if (lease !== undefined) this.setSourceIdentityPixels(uri, lease)
    }
  }

  aboutToDisappear(): void {
    this.sourceIdentityMounted = false
    this.sourceIdentityRequest += 1
    this.setSourceIdentityPixels('', undefined)
  }

  @Monitor('hasSwitch', 'checked', 'isEnabled', 'switchAppearanceState.accentColor')
  private syncSwitchSuffix(): void {
    if (!this.hasSwitch) {
      this.switchSuffixItem = undefined
      return
    }
    const accent = this.switchAppearanceState.accentColor
    // CURRENT_STATUS #361: a native onChange already owns its new value.
    // Acknowledge the parent's echo without invalidating the HDS builder.
    // Only a genuine external change/rollback, enable or accent change reseeds it.
    if (this.switchSuffixItem !== undefined && this.switchNativeValue === this.checked &&
      this.switchSuffixItem.options?.enable === this.isEnabled && this.switchSuffixAccent === accent) return
    this.switchNativeValue = this.checked
    this.switchSuffixAccent = accent
    this.switchSuffixItem = new SuffixSwitch({
      isCheck: this.checked,
      selectColor: ThemeConstants.BRAND_PRIMARY,
      enable: this.isEnabled,
      onChange: (value: boolean) => {
        if (this.isEnabled && !this.switchReadOnly && this.switchAction) {
          this.switchNativeValue = value
          if (this.switchSuffixItem?.options !== undefined) this.switchSuffixItem.options.isCheck = value
          this.switchAction(value)
        }
      },
    })
  }

  private hasLeading(): boolean {
    return this.leadingImageUrl.length > 0 || this.leadingImage !== undefined || this.leadingIcon !== undefined || this.hasSourceIdentityPrefix ||
      this.prefixActsAsLeading
  }

  private primaryTextModifier(): TextModifier {
    const modifier = conciseTitleModifier(this.primaryColor ?? (this.destructive ? Color.Red : $r('sys.color.font_primary')),
      this.wrapTitle ? CONCISE_WRAPPED_TITLE_MAX_LINES : 1,
      this.wrapTitle && !this.wrapTitleByWord ? WordBreak.BREAK_ALL : WordBreak.BREAK_WORD,
      this.wrapTitle ? TextOverflow.Clip : TextOverflow.Ellipsis)
    if (!this.hasLeading()) {
      modifier.padding({ left: ThemeConstants.LIST_ROW_TEXT_INDENT })
    }
    return modifier
  }

  private secondaryTextModifier(): TextModifier {
    const modifier = conciseSubtitleModifier(this.secondaryColor ?? $r('sys.color.font_secondary'), this.subtitleMaxLines)
    if (!this.hasLeading()) {
      modifier.padding({ left: ThemeConstants.LIST_ROW_TEXT_INDENT })
    }
    return modifier
  }

  @Builder
  private ExtendedRowHeading() {
    Text(this.title)
      .attributeModifier(this.primaryTextModifier())
      .fontSize($r('sys.float.Body_L'))
      .fontWeight(FontWeight.Medium)
      .width('100%')
    if (this.subtitle || this.subtitleContentRating) {
      Text() {
        Span(this.subtitle)
        if (this.subtitleContentRating) {
          Span(' · ')
          Span('18+').fontColor(ThemeConstants.DANGER)
        }
      }
      .attributeModifier(this.secondaryTextModifier())
      .fontSize($r('sys.float.Body_M'))
      .width('100%')
    }
  }

  @Builder
  private SourceSummaryText() {
    if (this.healthStatus !== undefined) {
      this.SourceHealthLabel()
    }
    if (this.description.length > 0) {
      Text(this.description)
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor(this.secondaryColor ?? ThemeConstants.TEXT_SECONDARY)
        .maxLines(3)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
    }
  }

  @Builder
  private ExtendedRowText() {
    // Native HDS B-area extension; retain the measured 2vp title/subtitle gap.
    Column({ space: 2 }) {
      this.ExtendedRowHeading()
      if (!this.fullWidthSourceSummary) {
        this.SourceSummaryText()
      }
    }
    .alignItems(HorizontalAlign.Start)
    // Preserve the native 64vp two-line source row: HDS adds its own 8vp
    // above/below this 48vp B slot. Let longer or scaled text grow naturally.
    .constraintSize({ minHeight: 48 })
    .justifyContent(FlexAlign.Center)
    .width('100%')
    // When the native layout animates this slot's width, keep the outgoing
    // description inside it so the text stays clear of the suffix controls.
    .clip(!this.fullWidthSourceSummary && (this.description.length > 0 || this.healthStatus !== undefined))
  }

  @Builder
  private SourceSummaryChevron(width: number) {
    Stack() {
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(SOURCE_SUMMARY_CHEVRON_SIZE)
        .fontColor([$r('sys.color.font_primary')])
    }
    .width(width)
    .height(SOURCE_SUMMARY_CHEVRON_SLOT)
    .hitTestBehavior(HitTestMode.None)
    .accessibilityLevel('no')
  }

  @Builder
  private CatalogSourceSummary() {
    Column() {
      Row({ space: ThemeConstants.SPACE_SM }) {
        this.SourceIdentityPrefix()
        Column({ space: 2 }) {
          this.ExtendedRowHeading()
          if (!this.fullWidthSourceSummary && this.healthStatus !== undefined) {
            this.SourceHealthLabel()
          }
        }
        .layoutWeight(1)
        Row({ space: ThemeConstants.SPACE_SM }) {
          if (this.selectionChecked !== undefined) {
            this.SelectionSuffix()
          } else if (this.actionButtonProgress !== undefined && (this.actionButtonText !== '' || this.trailingText !== '')) {
            this.ActionProgressSuffix(true)
          } else if (this.trailingText && this.showChevron && this.trailingIcon === undefined) {
            Row({ space: ThemeConstants.SPACE_XS }) {
              Text(this.trailingText)
                .attributeModifier(this.trailingTextModifier())
              this.SourceSummaryChevron(SOURCE_SUMMARY_CHEVRON_SIZE)
            }
            // Keep the arrow centered at its old position; give the space to its left back to the label.
            .padding({ right: (SOURCE_SUMMARY_CHEVRON_SLOT - SOURCE_SUMMARY_CHEVRON_SIZE) / 2 })
          } else {
            if (this.trailingText) {
              Text(this.trailingText)
                .attributeModifier(this.trailingTextModifier())
            }
            if (this.trailingIcon !== undefined) {
              Button({ type: ButtonType.Circle, stateEffect: true }) {
                SymbolGlyph(this.trailingIcon)
                  .fontSize(this.fullWidthSourceSummary ? 20 : SOURCE_SUMMARY_CHEVRON_SIZE)
                  .fontColor([this.trailingIconColor ?? ThemeConstants.TEXT_SECONDARY])
              }
              .width(40)
              .height(40)
              .backgroundColor(Color.Transparent)
              .accessibilityText(typeof this.trailingIconLabel === 'string' ? this.trailingIconLabel : '')
              .onTouch((event: TouchEvent): void => { event.stopPropagation() })
              .onClick((): void => { if (this.isEnabled) this.trailingIconAction?.() })
            }
            if (this.showChevron) {
              this.SourceSummaryChevron(SOURCE_SUMMARY_CHEVRON_SLOT)
            }
          }
        }
        // The outer HDS B slot has a trailing inset; align these glyphs to the native suffix.
        .translate({ x: ThemeConstants.SPACE_SM })
        .margin({ left: this.fullWidthSourceSummary ? 0 :
          (this.trailingIconWithChevron ? -ThemeConstants.SPACE_MD : -2 * ThemeConstants.SPACE_SM) })
      }
      .width('100%')
      .padding({ left: this.fullWidthSourceSummary ? ThemeConstants.SPACE_MD : ThemeConstants.SPACE_XS })
      .constraintSize({ minHeight: 48 })
      if (this.fullWidthSourceSummary && (this.healthStatus !== undefined || this.description.length > 0)) {
        Column({ space: 2 }) {
          this.SourceSummaryText()
        }
        .width('100%')
        .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD })
        .alignItems(HorizontalAlign.Start)
      }
    }
    .width('100%')
  }

  private healthIcon(): Resource {
    switch (this.healthStatus?.tone) {
      case 'success': return $r('sys.symbol.checkmark_circle_fill')
      case 'failure': return $r('sys.symbol.xmark_circle_fill')
      case 'warning': return $r('sys.symbol.exclamationmark_triangle_fill')
      case 'working': return $r('sys.symbol.arrow_clockwise')
      default: return $r('sys.symbol.circle')
    }
  }

  private healthColor(): ResourceColor {
    switch (this.healthStatus?.tone) {
      case 'success': return ThemeConstants.STATUS_SUCCESS
      case 'failure': return ThemeConstants.DANGER
      case 'warning': return ThemeConstants.STATUS_WARNING
      case 'working': return ThemeConstants.BRAND_PRIMARY
      default: return ThemeConstants.TEXT_SECONDARY
    }
  }

  @Builder
  private SourceHealthLabel() {
    // Keep the icon separate and wrap
    // the result at the actual available width, including after text scaling.
    Row({ space: ThemeConstants.SPACE_XS }) {
      SymbolGlyph(this.healthIcon()).fontSize(ThemeConstants.FONT_SIZE_META).fontColor([this.healthColor()]).flexShrink(0)
      Text(this.healthStatus?.text ?? '').layoutWeight(1)
        .fontSize(ThemeConstants.FONT_SIZE_META).fontWeight(FontWeight.Medium)
        .fontColor(ThemeConstants.TEXT_PRIMARY).wordBreak(WordBreak.BREAK_WORD)
    }
    .width('100%')
    .margin({ top: ThemeConstants.SPACE_XS, bottom: this.description.length > 0 ? ThemeConstants.SPACE_XS : 0 })
    .geometryTransition('source-health-' + this.getUniqueId())
  }

  private trailingTextModifier(): TextModifier {
    const modifier = new TextModifier()
      .fontSize(this.trailingTextFontSize)
      .fontColor(this.trailingTextColor ?? this.secondaryColor ?? $r('sys.color.font_secondary'))
      .maxLines(this.trailingMaxLines)
      .textOverflow({ overflow: TextOverflow.Ellipsis })
    if (this.trailingTextPaddingRight > 0) modifier.padding({ right: this.trailingTextPaddingRight })
    return modifier
  }

  private normalizeImageUrl(path: string): string {
    if (path.length === 0) {
      return ''
    }
    if (path.startsWith('//')) {
      return `https:${path}`
    }
    return path
  }

  private leadingImageModifier(): ImageModifier {
    const modifier = new ImageModifier().alt($r('sys.media.ohos_app_icon'))
    if (this.leadingImageSize > 0) {
      modifier.width(this.leadingImageSize).height(this.leadingImageSize)
    }
    if (this.leadingImageRadius > 0) {
      modifier.borderRadius(this.leadingImageRadius)
    }
    return modifier
  }

  private resolvedSurfaceRadius(): number {
    return this.surfaceRadius > 0 ? this.surfaceRadius : this.groupedSurfaceRadius
  }

  @Builder
  private WrappedSuffixBuilder() {
    if (this.dropdownMenuEnabled) {
      Row() {
        if (this.suffixBuilderParam) {
          this.suffixBuilderParam()
        }
      }
      .padding({ left: ThemeConstants.SPACE_SM, right: this.suffixPaddingRight })
      .bindMenu(this.dropdownMenuShown, this.BoundDropdownMenu, komaMenuOptions({
        placement: Placement.BottomRight,
        onDisappear: () => {
          this.dropdownMenuShown = false
        },
      }))
    } else {
      Row() {
        if (this.suffixBuilderParam) {
          this.suffixBuilderParam()
        }
      }
      .padding({ left: ThemeConstants.SPACE_SM, right: this.suffixPaddingRight })
    }
  }

  @Builder
  private WrappedPrefixBuilder() {
    Row() {
      if (this.hasSourceIdentityPrefix) {
        if (this.sourceIdentityIconReloadable) {
          Button({ type: ButtonType.Normal }) {
            this.SourceIdentityPrefix()
          }
          .width(this.sourceIdentityIconSize).height(this.sourceIdentityIconSize)
          .borderRadius(ThemeConstants.SOURCE_LIST_ICON_RADIUS)
          .backgroundColor(Color.Transparent)
          .accessibilityText(AppStrings.get('source_pkg_reload_icon'))
          .id('source-manager-reload-icon')
          .onClick((): void => { this.onSourceIdentityIconReload() })
        } else {
          this.SourceIdentityPrefix()
        }
      } else if (this.prefixBuilderParam) {
        this.prefixBuilderParam()
      }
    }
    .padding({ left: this.prefixPaddingLeft, right: this.prefixPaddingRight })
  }

  // Success belongs to the same non-interactive slot until its offer leaves.
  // Never infer it from download progress, which can finish before installation.
  @Builder
  private ActionProgressSuffix(inCardHeader: boolean = false) {
    Row() {
      ProgressButtonV2({
        progress: this.actionButtonText === '' ? 100 : this.actionButtonProgress ?? 0,
        content: this.actionButtonText === '' ? this.trailingText : this.actionButtonText,
        // Match the original Chinese HDS button width and fit the full English busy label.
        progressButtonWidth: LengthMetrics.vp(connectLanguageState().effectiveLocale.startsWith('zh') ? 64 : 80),
        // #309: pending installs still report progress. Native disabled styling fades both text and border.
        isEnabled: this.isEnabled && (this.actionButtonEnabled || this.actionButtonBusy),
        colorOptions: this.actionProgressColors(),
        onClicked: () => {
          if (this.actionButtonText !== '' && this.isEnabled && this.actionButtonEnabled && this.actionButtonAction) {
            this.actionButtonAction()
          }
        },
      })
      .hitTestBehavior(this.actionButtonBusy || this.actionButtonText === '' ? HitTestMode.None : HitTestMode.Default)
      .onTouch((event: TouchEvent): void => {
        if (inCardHeader) event.stopPropagation()
      })
    }
    .padding({ left: ThemeConstants.SPACE_SM, right: this.suffixPaddingRight })
  }

  private actionProgressColors(): ProgressButtonV2Color {
    const accent = componentColor(ThemeConstants.BRAND_PRIMARY, this.getUIContext())
    return new ProgressButtonV2Color({
      textColor: accent,
      borderColor: ColorMetrics.rgba(accent.red, accent.green, accent.blue, 0.2),
      progressColor: ColorMetrics.rgba(accent.red, accent.green, accent.blue, 0.5),
    })
  }

  @Builder
  private SelectableRowText() {
    // HDS reserves a minimum width for a custom suffix, even when empty.
    // Keep the label and checkbox in this same layout. Swapping the HDS
    // suffix also destroys the label before the handoff can finish.
    Row() {
      Column({ space: 2 }) {
        this.ExtendedRowHeading()
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      if (this.selecting) {
        Stack() {
          this.SelectionSuffix()
        }
        .width(40)
        .padding({ left: ThemeConstants.SPACE_LG, top: ThemeConstants.SPACE_SM })
        .transition(TransitionEffect.OPACITY)
      } else if (this.trailingText) {
        Text(this.trailingText)
          .attributeModifier(this.trailingTextModifier())
          .fontSize($r('sys.float.Body_M'))
          .margin({ left: ThemeConstants.SPACE_SM })
          .transition(TransitionEffect.OPACITY)
      }
    }
    .width('100%')
  }

  @Builder
  private SelectionSuffix() {
    // The whole native row owns selection, including taps on the mark.
    Checkbox()
      .select(this.selectionChecked === true)
      .selectedColor(ThemeConstants.BRAND_PRIMARY)
      .margin(this.selectionReplacesText ? 0 : { right: this.suffixPaddingRight })
      .hitTestBehavior(HitTestMode.None)
      .focusable(false)
      .accessibilityLevel('no')
  }

  // HDS also reapplies the prefix when its options change. Let the checkbox
  // observe its own value without rebuilding the rest of the row.
  @Computed
  private get selecting(): boolean { return this.selectionChecked !== undefined }

  private suffixItem(): SuffixTextAndArrow | SuffixText | SuffixCustomBuilder | SuffixSwitch | SuffixButton | SuffixIcon | SuffixSubIcon | undefined {
    if (this.selectionReplacesText) return undefined
    if (this.selecting) {
      if (this.selectionSuffixItem === undefined) {
        this.selectionSuffixItem = new SuffixCustomBuilder(() => { this.SelectionSuffix() })
      }
      return this.selectionSuffixItem
    }
    if (this.suffixBuilderParam) {
      // A suffix may own a native menu anchor. Replacing its HDS descriptor
      // on a row update destroys that anchor while the menu is opening.
      if (this.customSuffixItem === undefined) {
        this.customSuffixItem = new SuffixCustomBuilder(() => { this.WrappedSuffixBuilder() })
      }
      return this.customSuffixItem
    }

    if (this.trailingIcon !== undefined) {
      const options: SuffixIconOptions = {
        iconValue: { symbol: this.trailingIconColor === undefined ? this.trailingIcon :
          new SymbolGlyphModifier(this.trailingIcon).fontColor([this.trailingIconColor]) },
        enable: this.isEnabled,
        accessibilityOptions: this.trailingIconLabel === '' ? undefined : { accessibilityText: this.trailingIconLabel },
        onClick: () => {
          if (this.isEnabled && this.trailingIconAction) this.trailingIconAction()
        },
      }
      if (this.trailingIconWithChevron && this.showChevron) {
        return new SuffixSubIcon(options, {
          iconValue: { symbol: $r('sys.symbol.chevron_right') },
          enable: this.isEnabled,
          accessibilityOptions: { accessibilityLevel: 'no' },
          onClick: () => { if (this.isEnabled && this.action) this.action() },
        })
      }
      return new SuffixIcon(options)
    }
    if (this.actionButtonText !== '') {
      if (this.actionButtonProgress !== undefined) {
        if (this.progressSuffixItem === undefined) {
          this.progressSuffixItem = new SuffixCustomBuilder(() => { this.ActionProgressSuffix() })
        }
        return this.progressSuffixItem
      }
      return new SuffixButton({
        text: this.actionButtonText,
        textColor: ThemeConstants.BRAND_PRIMARY,
        enable: this.isEnabled && this.actionButtonEnabled,
        onClick: () => {
          if (this.isEnabled && this.actionButtonEnabled && this.actionButtonAction) this.actionButtonAction()
        },
      })
    }
    if (this.hasSwitch) {
      if (this.switchReadOnly) {
        if (this.readOnlySwitchSuffixItem === undefined) {
          this.readOnlySwitchSuffixItem = new SuffixCustomBuilder(() => { this.ReadOnlySwitch() })
        }
        return this.readOnlySwitchSuffixItem
      }
      // Do not read checked here: even returning the same SuffixSwitch from a
      // checked-dependent builder reapplies native options during the animation.
      return this.switchSuffixItem
    }
    if (this.hasCounter) {
      return new SuffixCustomBuilder(() => {
        this.CounterSuffix()
      })
    }
    if (this.count >= 0) {
      return new SuffixTextAndArrow({ text: `${this.count}` }, { color: Color.Gray })
    }
    // A menu can expose just its disclosure icon. Its anchor and lifecycle
    // must not disappear merely because the caller has no trailing summary.
    if (this.trailingDropdown) {
      return new SuffixCustomBuilder(() => {
        this.DropdownSuffix()
      })
    }
    if (this.trailingText) {
      if (this.showChevron) {
        return new SuffixTextAndArrow({
          text: this.trailingText,
          modifier: this.trailingTextModifier(),
        }, { color: Color.Gray })
      }
      return new SuffixText({
        text: this.trailingText,
        modifier: this.trailingTextModifier(),
      })
    }
    if (this.showChevron) {
      return new SuffixTextAndArrow({ text: '' }, { color: Color.Gray })
    }
    return undefined
  }

  @Builder
  private ReadOnlySwitch() {
    // The custom suffix sits 4 vp lower and farther right than the HDS switch slot.
    Toggle({ type: ToggleType.Switch, isOn: this.checked })
      .attributeModifier(komaControlMaterial())
      .width(36)
      .height(20)
      .selectedColor(ThemeConstants.BRAND_PRIMARY)
      .enabled(this.isEnabled)
      .translate({ x: -ThemeConstants.SPACE_XS, y: -ThemeConstants.SPACE_XS })
      .hitTestBehavior(HitTestMode.None)
      .focusable(false)
      .accessibilityLevel('no')
  }

  @Builder
  private CounterSuffix() {
    Row({ space: ThemeConstants.SPACE_SM }) {
      this.CounterButton('-', this.counterDecreaseEnabled, () => {
        if (this.counterDecreaseAction) {
          this.counterDecreaseAction()
        }
      })
      Text(this.counterValue)
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontColor(this.secondaryColor ?? $r('sys.color.font_secondary'))
        .textAlign(TextAlign.Center)
        .width(44)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      this.CounterButton('+', this.counterIncreaseEnabled, () => {
        if (this.counterIncreaseAction) {
          this.counterIncreaseAction()
        }
      })
    }
    .alignItems(VerticalAlign.Center)
    .opacity(this.isEnabled ? 1.0 : CONCISE_COUNTER_DISABLED_OPACITY)
    .padding({ right: ThemeConstants.SPACE_MD })
  }

  @Builder
  private CounterButton(label: string, enabled: boolean, action: () => void) {
    Button() {
      Text(label)
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontWeight(FontWeight.Medium)
        .fontColor(enabled ? $r('sys.color.font_primary') : $r('sys.color.font_tertiary'))
        .textAlign(TextAlign.Center)
        .width('100%')
    }
    .backgroundColor($r('sys.color.ohos_id_color_button_normal'))
    .borderRadius(ThemeConstants.RADIUS_ROUND)
    .width(CONCISE_COUNTER_BUTTON_WIDTH)
    .height(CONCISE_COUNTER_BUTTON_HEIGHT)
    .enabled(enabled && this.isEnabled)
    .opacity(enabled ? 1.0 : CONCISE_COUNTER_DISABLED_OPACITY)
    .onClick(action)
  }

  @Builder
  private EmptyDropdownMenu(_select: (action: () => void) => void) {}

  private selectDropdownItem(action: () => void): void {
    // Finish the MenuItem dispatch before removing the overlay so the same
    // pointer event cannot fall through to the reader-settings row below it.
    setTimeout((): void => {
      this.dropdownMenuShown = false
      action()
    }, 0)
  }

  @Builder
  private BoundDropdownMenu() {
    this.dropdownMenuBuilder((action: () => void) => {
      this.selectDropdownItem(action)
    })
  }

  @Builder
  private DropdownSuffixContent() {
    if (this.trailingSwatchColor !== undefined) {
      Row() {}.width(16).height(16).borderRadius(ThemeConstants.RADIUS_ROUND)
        .backgroundColor(this.trailingSwatchColor)
    }
    if (this.animateDropdownText && typeof this.trailingText === 'string' && this.trailingText.length > 0) {
      KomaChangingText({ value: this.trailingText, textSize: ThemeConstants.FONT_SIZE_BODY,
        ink: this.secondaryColor ?? $r('sys.color.font_secondary') })
    } else if (this.trailingText) {
      Text(this.trailingText)
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontColor(this.secondaryColor ?? $r('sys.color.font_secondary'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    SymbolGlyph($r('sys.symbol.arrowtriangle_down_fill'))
      .fontSize(ThemeConstants.FONT_SIZE_TITLE)
      .fontColor([$r('sys.color.font_tertiary')])
      .padding({ left: 4, right: 12 })
  }

  @Builder
  private DropdownSuffix() {
    if (this.dropdownMenuEnabled) {
      Row({ space: ThemeConstants.SPACE_XS }) {
        this.DropdownSuffixContent()
      }
      // Reserve space inside the measured suffix so long descriptions wrap
      // before reaching the selected value. The menu's right edge stays put.
      .padding({ left: this.trailingText ? ThemeConstants.SPACE_MD : 0 })
      .alignItems(VerticalAlign.Center)
      .bindMenu(this.dropdownMenuShown, this.BoundDropdownMenu, komaMenuOptions({
        placement: Placement.BottomRight,
        onDisappear: () => {
          this.dropdownMenuShown = false
        },
      }))
    } else {
      Row({ space: ThemeConstants.SPACE_XS }) {
        this.DropdownSuffixContent()
      }
      .alignItems(VerticalAlign.Center)
    }
  }

  @Builder
  private IconPrefix() {
    Row() {
      if (this.leadingIcon !== undefined) {
        if (this.leadingIconIsSvg) {
          Image(this.leadingIcon)
            .width(22).height(22)
            .fillColor(this.destructive ? Color.Red : (this.secondaryColor ?? $r('sys.color.font_secondary')))
        } else if (this.leadingIconBackgroundColor !== undefined) {
          ConciseColoredIcon(this.leadingIcon, this.leadingIconBackgroundColor)
        } else {
          SymbolGlyph(this.leadingIcon)
            .fontSize(22)
            .fontColor([
              this.destructive ? Color.Red : (this.secondaryColor ?? $r('sys.color.font_secondary')),
            ])
        }
      }
    }
    .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_SM })
  }

  private sourceIdentityUri(): string {
    return this.sourceIdentityIconUri
  }

  @Monitor('sourceIdentityIconUri', 'sourceIdentityIconReloadRevision', 'decodeSourceIdentityLocally',
    'sourceIdentityIconDecodeScope', 'sourceIdentityIconSize')
  private sourceIdentityIconChanged(): void {
    void this.refreshSourceIdentityPixels()
  }

  private sourceIdentitySlotAppeared(): void {
    if (!this.decodeSourceIdentityLocally || this.sourceIdentityMounted) return
    // HDS mounts the native prefix builder after its parent row. Start decoding
    // when the image slot itself is attached, so it observes the first result.
    this.sourceIdentityMounted = true
    void this.refreshSourceIdentityPixels()
  }

  private setSourceIdentityPixels(uri: string, lease: CoverPixelMapLease | undefined): void {
    const previous = this.sourceIdentityPixelLease
    this.sourceIdentityPixelUri = uri
    this.sourceIdentityPixelLease = lease
    this.sourceIdentityPixels = lease?.pixelMap
    void sourceIdentityPixelCache.release(previous)
  }

  private sourceIdentityDecodeSize(): number {
    return Math.max(1, Math.ceil(this.getUIContext().vp2px(this.sourceIdentityIconSize)))
  }

  private sourceIdentityDecodeKey(uri: string, size: number): string {
    // Manual reload can replace bytes at the same URI. A new icon state also
    // starts a new revision sequence after a subscription or installed row changes identity.
    return JSON.stringify([this.sourceIdentityIconDecodeScope, uri, size, this.sourceIdentityIconReloadRevision])
  }

  private async decodeSourceIdentityPixels(uri: string, size: number): Promise<image.PixelMap> {
    const path = uri.startsWith('file://') ? new fileUri.FileUri(uri).path : uri
    const source = image.createImageSource(path)
    if (source === undefined) throw new Error('Source icon file is unavailable')
    try {
      const dimensions = (await source.getImageInfo()).size
      if (dimensions.width <= 0 || dimensions.height <= 0) throw new Error('Invalid source icon dimensions')
      const scale = Math.min(1, size / Math.max(dimensions.width, dimensions.height))
      return await source.createPixelMap({ desiredSize: {
        width: Math.max(1, Math.round(dimensions.width * scale)),
        height: Math.max(1, Math.round(dimensions.height * scale)),
      } })
    } finally {
      await source.release().catch((): void => {})
    }
  }

  private async refreshSourceIdentityPixels(): Promise<void> {
    if (!this.sourceIdentityMounted || !this.decodeSourceIdentityLocally) return
    const uri = this.sourceIdentityIconUri
    const revision = this.sourceIdentityIconReloadRevision
    const request = ++this.sourceIdentityRequest
    if (uri !== this.sourceIdentityPixelUri) this.setSourceIdentityPixels('', undefined)
    if (uri.length === 0) {
      this.onSourceIdentityIconNeeded()
      return
    }
    const size = this.sourceIdentityDecodeSize()
    const key = this.sourceIdentityDecodeKey(uri, size)
    if (this.sourceIdentityPixelLease?.key === key) return
    const cached = sourceIdentityPixelCache.acquire(key)
    if (cached !== undefined) {
      this.setSourceIdentityPixels(uri, cached)
      return
    }
    try {
      const lease = await sourceIdentityPixelCache.acquireOrLoad(key, () => this.decodeSourceIdentityPixels(uri, size))
      if (request === this.sourceIdentityRequest && this.decodeSourceIdentityLocally &&
        uri === this.sourceIdentityIconUri && revision === this.sourceIdentityIconReloadRevision &&
        key === this.sourceIdentityDecodeKey(uri, this.sourceIdentityDecodeSize())) {
        this.setSourceIdentityPixels(uri, lease)
      } else await sourceIdentityPixelCache.release(lease)
    } catch (_error) {
      // Keep the existing artwork on a failed reload, or the compass on first load.
      if (request === this.sourceIdentityRequest && this.sourceIdentityPixels === undefined) {
        this.onSourceIdentityIconNeeded()
      }
    }
  }

  private sourceIdentityNeedsPlaceholder(uri: string): boolean {
    if (this.decodeSourceIdentityLocally) return this.sourceIdentityPixels === undefined
    return uri.trim().length === 0 ||
      (this.showSourceIdentityPlaceholderWhileLoading && this.decodedSourceIdentityUri !== uri)
  }

  private sourceIdentityCanSyncLoad(uri: string): boolean {
    return this.allowSynchronousSourceIconReload && uri.startsWith('file://') &&
      (this.decodedSourceIdentityUri === uri || decodedSourceIdentityUris.has(uri))
  }

  private sourceIdentityDecoded(uri: string): void {
    if (this.sourceIdentityUri() !== uri || !uri.startsWith('file://')) return
    if (this.decodedSourceIdentityUri !== uri) this.decodedSourceIdentityUri = uri
    decodedSourceIdentityUris.delete(uri)
    decodedSourceIdentityUris.add(uri)
    if (decodedSourceIdentityUris.size > SOURCE_IDENTITY_DECODE_HISTORY_LIMIT) {
      const oldest = decodedSourceIdentityUris.values().next()
      if (!oldest.done) decodedSourceIdentityUris.delete(oldest.value)
    }
  }

  private sourceIdentityDecodeFailed(uri: string): void {
    if (this.sourceIdentityUri() !== uri) return
    if (this.decodedSourceIdentityUri === uri) this.decodedSourceIdentityUri = ''
    decodedSourceIdentityUris.delete(uri)
  }

  @Builder
  private SourceIdentityImage(uri: string) {
    Image(uri)
      .width('100%')
      .height('100%')
      .objectFit(ImageFit.Contain)
      .interpolation(ImageInterpolation.Medium)
      .syncLoad(this.sourceIdentityCanSyncLoad(uri))
      .onComplete((event) => {
        if (event?.loadingStatus === 1) this.sourceIdentityDecoded(uri)
      })
      .onError(() => { this.sourceIdentityDecodeFailed(uri) })
  }

  @Builder
  private SourceIdentityPrefix() {
    Stack({ alignContent: Alignment.Center }) {
      // Bundled private-library logos occupy the same native slot as package
      // artwork, including its padding and corner radius.
      if (this.sourceIdentityResource) {
        Image(this.sourceIdentityResource)
          .width('100%').height('100%')
          .objectFit(ImageFit.Contain)
          .padding(this.sourceIdentityInset)
          .backgroundColor(this.sourceIdentityInset ? this.sourceIdentityFallbackColor : Color.Transparent)
          .syncLoad(true)
      } else if (this.sourceIdentityNeedsPlaceholder(this.sourceIdentityUri())) {
        Stack() {
          SymbolGlyph(this.sourceIdentityFallbackIcon)
            .fontSize(18)
            .fontColor([Color.White])
        }
        .width('100%')
        .height('100%')
        .borderRadius(ThemeConstants.SOURCE_LIST_ICON_RADIUS)
        .backgroundColor(this.sourceIdentityFallbackColor)
      }
      if (this.decodeSourceIdentityLocally) {
        // HDS may attach a new URI-based Image without painting it until the row
        // is recreated. Publish decoded pixels directly in materialized rows.
        if (this.sourceIdentityPixels !== undefined) {
          Image(this.sourceIdentityPixels)
            .width('100%').height('100%')
            .objectFit(ImageFit.Contain)
            .interpolation(ImageInterpolation.Medium)
            // A new prefix can otherwise miss its first frame even when
            // the decoded PixelMap is already leased. File I/O stays async.
            .syncLoad(this.allowSynchronousSourceIconReload)
        }
      } else if (this.sourceIdentityUri().trim().length > 0) {
        // Keep the placeholder until this row decodes the cached image.
        // Callbacks from replaced images must not change the current slot.
        this.SourceIdentityImage(this.sourceIdentityUri())
      }
    }
    .width(this.sourceIdentityIconSize)
    .height(this.sourceIdentityIconSize)
    .borderRadius(ThemeConstants.SOURCE_LIST_ICON_RADIUS)
    .clip(true)
    .onAppear((): void => { this.sourceIdentitySlotAppeared() })
  }

  private prefixItem(): PrefixImage | PrefixCustomBuilder | undefined {
    if (this.hasSourceIdentityPrefix) {
      // Suffix updates keep the same native prefix and its asynchronous artwork.
      if (this.sourceIdentityPrefixItem === undefined) {
        this.sourceIdentityPrefixItem = new PrefixCustomBuilder(() => { this.WrappedPrefixBuilder() })
      }
      return this.sourceIdentityPrefixItem
    }
    if (this.prefixBuilderParam) {
      return new PrefixCustomBuilder(() => { this.WrappedPrefixBuilder() })
    }
    if (this.leadingIcon !== undefined) {
      return new PrefixCustomBuilder(() => {
        this.IconPrefix()
      })
    }

    const imageUrl = this.normalizeImageUrl(this.leadingImageUrl)
    if (this.leadingImage !== undefined || imageUrl.length > 0) {
      return new PrefixImage({
        image: this.leadingImage ?? imageUrl,
        modifier: this.leadingImageModifier(),
      })
    }
    return undefined
  }

  @Builder
  private VipTitle() {
    Column({ space: 2 }) {
      Row({ space: ThemeConstants.SPACE_XS }) {
        Text(this.title)
          .attributeModifier(this.primaryTextModifier())
          .fontSize($r('sys.float.Body_L'))
          .fontWeight(FontWeight.Medium)
          .enabled(this.isEnabled)
          .flexShrink(1)
        KomaVipBadge()
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      if (this.subtitle) {
        Text(this.subtitle)
          .attributeModifier(this.secondaryTextModifier())
          .fontSize($r('sys.float.Body_M'))
          .enabled(this.isEnabled)
          .width('100%')
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private WrappedTextBuilder() {
    if (this.selectionReplacesText) {
      this.SelectableRowText()
    } else if (this.textBuilderParam) {
      this.textBuilderParam()
    } else if (this.showVipBadge) {
      this.VipTitle()
    } else if (this.titlePreviewBuilder) {
      Row({ space: ThemeConstants.SPACE_SM }) {
        Text(this.title)
          .attributeModifier(this.primaryTextModifier())
          // The HDS title applies these system defaults after its modifier.
          .fontSize($r('sys.float.Body_L'))
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
        this.titlePreviewBuilder()
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
  }

  @Builder
  private RowContent() {
    HdsListItemCard(conciseCardOptions({
      textItem: {
        customBuilder: this.textBuilderParam || this.titlePreviewBuilder || this.showVipBadge || this.selectionReplacesText
          ? () => { this.WrappedTextBuilder() }
          : (this.subtitleContentRating || this.description.length > 0 || this.healthStatus !== undefined
            ? () => { this.ExtendedRowText() } : undefined),
        primaryText: this.textBuilderParam ? undefined : {
          text: this.title,
          modifier: this.primaryTextModifier(),
        },
        secondaryText: !this.textBuilderParam && !this.showVipBadge && this.subtitle ? {
          text: this.subtitle,
          modifier: this.secondaryTextModifier(),
        } : undefined,
      },
      prefixItem: this.prefixItem(),
      suffixItem: this.suffixItem(),
      enable: this.hasSwitch ? true : this.isEnabled,
      onClick: () => {
        if (this.isEnabled || this.switchReadOnly) {
          if (this.dropdownMenuEnabled) {
            this.dropdownMenuShown = true
          }
          if (this.action) {
            this.action()
          }
        }
      },
    }, this.resolvedSurfaceRadius()))
  }

  build() {
    Column() {
      if (this.fullWidthSourceSummary !== undefined) {
        // One native press surface includes the title, summary and system chevron.
        // Pins and update buttons keep their independent actions. Selection uses the entire card.
        HdsListItemCard(conciseCardOptions({
          textItem: { customBuilder: () => { this.CatalogSourceSummary() } },
          // A remote install has no byte progress. Use the standard HDS
          // action, since tapping ProgressButtonV2 toggles 0% before consent.
          suffixItem: !this.selecting && this.actionButtonText !== '' && this.actionButtonProgress === undefined ?
            this.suffixItem() : undefined,
          enable: this.isEnabled,
          onClick: (): void => { this.action?.() },
        }, this.resolvedSurfaceRadius()))
      } else {
        this.RowContent()
      }
    }
    .width('100%')
    .accessibilityChecked(this.selectionChecked)
    .opacity(this.isEnabled ? 1.0 : 0.4)
  }
}
