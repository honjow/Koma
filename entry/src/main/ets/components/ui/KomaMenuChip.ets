import { LibraryContentMotion } from '../../state/LibraryMotion'
import { CONTROL_CHANGE_MS } from './KomaChangingText'
import { KomaRollingNumber } from './KomaRollingNumber'
import { ThemeConstants } from '../../theme/ThemeConstants'

@ComponentV2
export struct KomaMenuChip {
  @Param label: string = ''
  @Param prefixLabel: string = ''
  @Param active: boolean = false
  @Param maxWidth: number = 220
  @Param placeholder: boolean = false
  @Param showIndicator: boolean = true
  @Param leadingIcon: Resource | undefined = undefined
  @Param leadingIconSize: number = ThemeConstants.FONT_SIZE_META
  @Param leadingIconWeight: FontWeight = FontWeight.Normal
  @Param tintedWhenActive: boolean = false
  @Param controlHeight: number = ThemeConstants.ACTION_CHIP_HEIGHT
  @Param contentColor: ResourceColor | undefined = undefined
  @Param fillColor: ResourceColor | undefined = undefined

  // Only the chapter toolbar opts in. The skeleton, downloads and footprint
  // menus must not acquire another clock around their own publications.
  @Param motionPrefix: string | undefined = undefined
  // The manual rail also supplies motionPrefix. Only the two detail controls
  // change the text in an occupied slot.
  @Param detailPart: 'sort' | 'count' | undefined = undefined
  @Param detailAction: number = 0
  @Event needsCompactSort: (label: string) => boolean = () => false
  private lastAction: number = 0
  private requested: string = ''
  @Local private fading: 'basis' | 'direction' | undefined = undefined
  @Local private caption: string = ''
  @Local private suffix: string = ''
  @Local private selected: boolean = false
  @Local private indicator: boolean = false
  private readonly motion: LibraryContentMotion = new LibraryContentMotion()
  private readonly words: LibraryContentMotion = new LibraryContentMotion()

  private publish(): void {
    this.caption = this.motionPrefix ?? this.label
    // Keep the outgoing count intact while its whole row disappears.
    if (this.detailPart !== 'count' || this.active) this.suffix = this.label.slice(this.caption.length)
    this.fading = undefined
    this.selected = this.active
    this.indicator = this.showIndicator
  }

  aboutToAppear(): void {
    this.lastAction = this.detailAction
    this.requested = this.label
    if (this.motionPrefix !== undefined) this.publish()
  }

  aboutToDisappear(): void {
    this.motion.cancel()
    this.words.cancel()
  }

  // One native Text per word. Swap at zero opacity, and let the second
  // transaction move its neighbours to the new intrinsic width. A basis
  // change can also switch compact mode. Shorten the wider part first so
  // there is always a readable word and room for the incoming one.
  private changeSortWord(basis: boolean, half: number, next: boolean): void {
    const ui = this.getUIContext()
    this.words.update(ui, half, (): boolean => true, (): void => {
      this.fading = basis ? 'basis' : 'direction'
    }, (): void => {
      this.words.update(ui, half, (): boolean => true, (): void => {
        if (basis) this.caption = this.motionPrefix ?? this.label
        else {
          this.suffix = this.label.slice((this.motionPrefix ?? '').length)
          this.indicator = this.showIndicator
        }
        this.fading = undefined
      }, (): void => {
        if (next) this.changeSortWord(!basis, half, false)
      })
    })
  }

  @Monitor('label', 'active', 'showIndicator', 'motionPrefix', 'detailAction')
  private updateCaption(): void {
    if (this.motionPrefix === undefined) return
    if (this.detailPart !== undefined) {
      const action = this.lastAction !== this.detailAction
      this.lastAction = this.detailAction
      if (action && this.requested === this.label) return
      this.requested = this.label
      this.words.cancel()
      if (!action) {
        this.motion.cancel()
        this.publish()
        return
      }
      if (this.detailPart === 'sort') {
        const basis = this.caption !== this.motionPrefix
        const nextSuffix = this.label.slice(this.motionPrefix.length)
        const direction = this.suffix !== nextSuffix
        if (basis || direction) {
          this.motion.update(this.getUIContext(), CONTROL_CHANGE_MS, (): boolean => true,
            (): void => { this.selected = this.active })
          const both = basis && direction
          // Reset can change both full words. “Source · Descending” can
          // overflow even when both endpoints fit. Keep the usual order
          // unless only the other intermediate fits the same toolbar.
          const directionFirst = both && this.indicator && this.showIndicator &&
            this.needsCompactSort(this.motionPrefix + this.suffix) &&
            !this.needsCompactSort(this.caption + nextSuffix)
          this.changeSortWord(basis && (!direction || this.showIndicator) && !directionFirst,
            CONTROL_CHANGE_MS / (both ? 4 : 2), both)
          return
        }
      }
    }
    this.motion.update(this.getUIContext(), CONTROL_CHANGE_MS, (): boolean => true, (): void => { this.publish() })
  }

  private highlighted(): boolean {
    return this.motionPrefix === undefined ? this.active : this.selected
  }

  private get divider(): string {
    return this.detailPart === 'sort' && !this.indicator ? ' ' : ' · '
  }

  @Builder
  private DetailCaption() {
    Text(this.caption)
      .fontSize(ThemeConstants.FONT_SIZE_META).lineHeight(18).fontWeight(FontWeight.Medium)
      .fontColor(this.selected ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_PRIMARY)
      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      .opacity(this.fading === 'basis' ? 0 : 1)
    if (this.detailPart === 'sort') {
      // Keep the original suffix as one native measurement. Adding the
      // individually rounded widths of the divider and word moves the next
      // chip. Only the divider and the current direction paint (#491).
      Stack({ alignContent: Alignment.End }) {
        Text(this.suffix)
          .fontSize(ThemeConstants.FONT_SIZE_META).lineHeight(18).fontWeight(FontWeight.Medium)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .visibility(Visibility.Hidden)
        Text(this.divider)
          .fontSize(ThemeConstants.FONT_SIZE_META).lineHeight(18).fontWeight(FontWeight.Medium)
          .fontColor(this.selected ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_PRIMARY)
          .maxLines(1)
          .position({ x: 0, y: 0 })
        Text(this.suffix.slice(this.divider.length))
          .fontSize(ThemeConstants.FONT_SIZE_META).lineHeight(18).fontWeight(FontWeight.Medium)
          .fontColor(this.selected ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_PRIMARY)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .opacity(this.fading === 'direction' ? 0 : 1)
      }
    } else if (this.selected) {
      Row() {
        Text(this.divider)
          .fontSize(ThemeConstants.FONT_SIZE_META).lineHeight(18).fontWeight(FontWeight.Medium)
          .fontColor(this.selected ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_PRIMARY)
          .maxLines(1)
        KomaRollingNumber({ digits: this.suffix.slice(this.divider.length), digitSize: ThemeConstants.FONT_SIZE_META,
          leading: 18, weight: FontWeight.Medium, color: ThemeConstants.BRAND_PRIMARY, inheritTiming: true })
      }.transition(TransitionEffect.OPACITY)
    }
  }

  @Builder
  // Only the slot is constant. Builder string arguments would capture the
  // first count/direction, as in the old BrowsePage and ModelProviderUsage.
  private CaptionPart(isSuffix: boolean) {
    Stack({ alignContent: Alignment.Start }) {
      ForEach(isSuffix ? (this.suffix ? [this.suffix] : []) : [this.caption], (part: string): void => {
        Text(part)
          .fontSize(ThemeConstants.FONT_SIZE_META).lineHeight(18).fontWeight(FontWeight.Medium)
          .fontColor(this.selected ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_PRIMARY)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .transition(TransitionEffect.OPACITY)
      }, (part: string): string => part)
    }
  }

  build() {
    Row({ space: ThemeConstants.SPACE_XS }) {
      if (this.prefixLabel.length > 0) {
        Text(this.prefixLabel).fontSize(ThemeConstants.FONT_SIZE_TAG)
          .fontColor(this.highlighted() && this.tintedWhenActive ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_TERTIARY)
          .opacity(this.highlighted() && this.tintedWhenActive ? 0.78 : 1)
          .maxLines(1).flexShrink(0)
      }
      if (this.leadingIcon !== undefined) {
        if (this.motionPrefix !== undefined) {
          Stack() {
            ForEach([this.selected], (selected: boolean): void => {
              SymbolGlyph(this.leadingIcon!)
                .fontSize(this.leadingIconSize).fontWeight(this.leadingIconWeight)
                .fontColor([selected ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_PRIMARY])
                .transition(TransitionEffect.OPACITY)
            }, (selected: boolean): string => String(selected))
          }.accessibilityLevel('no')
        } else {
          SymbolGlyph(this.leadingIcon)
            .fontSize(this.leadingIconSize)
            .fontWeight(this.leadingIconWeight)
            .fontColor([this.placeholder ? Color.Transparent :
              (this.active ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_PRIMARY)])
            .accessibilityLevel('no')
        }
      }
      if (this.motionPrefix !== undefined) {
        Row() {
          if (this.detailPart !== undefined) {
            this.DetailCaption()
          } else {
            this.CaptionPart(false)
            this.CaptionPart(true)
          }
        }.clip(true).accessibilityLevel('no-hide-descendants')
      } else {
        Text(this.label)
          .fontSize(ThemeConstants.FONT_SIZE_META)
          .lineHeight(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.placeholder ? Color.Transparent :
            (this.contentColor ?? (this.active ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_PRIMARY)))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      if (this.motionPrefix === undefined ? this.showIndicator : this.indicator) {
        SymbolGlyph($r('sys.symbol.arrowtriangle_down_fill'))
          .fontSize(9)
          .fontColor([this.placeholder ? Color.Transparent :
            (this.highlighted() ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_TERTIARY)])
      }
    }
    .height(this.controlHeight)
    .constraintSize({ maxWidth: this.maxWidth })
    .padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM })
    // List-header menus share the capsule outline; height and menu behavior belong to the existing control and callers.
    .borderRadius(ThemeConstants.RADIUS_ROUND)
    .backgroundColor(this.placeholder ? ThemeConstants.DIVIDER :
      (this.fillColor ?? (this.highlighted() && this.tintedWhenActive ?
        ThemeConstants.SOFT_TINT : $r('sys.color.comp_background_tertiary'))))
    .alignItems(VerticalAlign.Center)
    .justifyContent(FlexAlign.Center)
  }
}
