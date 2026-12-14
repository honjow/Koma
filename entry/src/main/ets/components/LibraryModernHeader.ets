import { resumeLabel } from './ResumeCardContent'
import { Chip, ChipSize, ColorMetrics, LengthMetrics, SymbolGlyphModifier, UIContext, uiMaterial } from '@kit.ArkUI'
import { deviceInfo } from '@kit.BasicServicesKit'
import { i18n } from '@kit.LocalizationKit'
import { BlurStrategy, HdsNavigation, HdsNavigationMenuItemOptions, HdsNavigationTitleBarOptions, HdsNavigationTitleBarStyle,
  HdsNavigationTitleMode, ScrollEffectType, hdsMaterial } from '@kit.UIDesignKit'
import { AppStrings } from '../i18n/AppStrings'
import { ContinueReadingCardViewModel } from '../model/MockLibraryData'
import type { LibraryViewMode } from '../model/LibraryFilterStore'
import { coverMainColor } from '../model/CoverMainColor'
import { ThemeConstants } from '../theme/ThemeConstants'
import { componentColor } from '../theme/OptionalColor'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { connectLibraryCoverLayout, LibraryCoverLayoutState } from '../state/LibraryCoverLayoutState'
import { appMotion } from '../state/AppMotion'
import { CachedCoverImage, cachedCoverFailureKey } from './CachedCoverImage'
import { komaTitleMoreIcon } from './ui/KomaMenuController'
import { categoryRailInset, INITIAL_CATEGORY_RAIL_INSET } from './ui/CategoryRailInset'
import { usesWideTwoColumnLayout } from './ui/WideTwoColumn'

export const LIBRARY_CHIP_ROW_HEIGHT = ThemeConstants.TITLE_BAR_HEIGHT
// The title can reveal one row. Both chip rows stay together underneath it.
export const LIBRARY_RAIL_HEIGHT = LIBRARY_CHIP_ROW_HEIGHT + 36
export const PRIVATE_SHELF_MORE_BUTTON = 'private-shelf-more'
export const PRIVATE_SHELF_MODERN_MORE_BUTTON = 'private-shelf-modern-more'
const CARD_HEIGHT = 176
const CARD_GAP = 12
const LIBRARY_RESUME_CAROUSEL_HEIGHT = CARD_HEIGHT + CARD_GAP * 2
const CAROUSEL_GAP = 8
const CHIP_GAP = 8
const TOOL_SYMBOL = 16
const PAINT_ROOM = 24
const BACKGROUND_EXIT_DISTANCE = 46
const EDGE_FADE = 34
const CENTERED_CHIP_PADDING = (ThemeConstants.SPACE_MD + EDGE_FADE) / 2
const SEARCH_WIDTH = 56
const PRIVATE_HEADER_ID = 'private-shelf-modern-title'
const PRIVATE_BACK_ID = 'private-shelf-modern-back'
const RAIL_LEFT_PAINT_ROOM = 12
const ACTION_PAINT_WIDTH = 192
const ACTION_HANDOFF = 40
const SEARCH_FADE = 22
const REVEAL_THRESHOLD = 20
const REVEAL_SETTLE_MS = 160
const CHIP_SCROLL_MS = 240

function unit(value: number): number {
  return Math.max(0, Math.min(1, value))
}

export interface LibraryModernCategory {
  id: string
  name: string
  locked: boolean
}

export const LIBRARY_COUNT_DURATION = 440
export type ShelfTool = 'layout' | 'sort' | 'filters'

interface ShelfToolLabels {
  sort: string
  filters: string
  compactCount: boolean
}

@ObservedV2
export class LibraryModernHeaderState {
  @Trace shelfScroller?: Scroller = undefined
  @Trace enabled: boolean = false
  @Trace continueReadingEnabled: boolean = true
  @Trace categories: LibraryModernCategory[] = []
  @Trace categoryId: string = 'all'
  @Trace viewMode: LibraryViewMode = 'grid'
  @Trace viewDescription: string = ''
  @Trace matchCount: string = ''
  @Trace categoryCount: string = ''
  @Trace sortLabel: string = ''
  @Trace shortSortLabel: string = ''
  @Trace sortDescription: string = ''
  @Trace filterLabel: string = ''
  @Trace filterCount: number = 0
  activateTool: (tool: ShelfTool, anchor: string) => void = (_tool: ShelfTool, _anchor: string) => {}
  @Trace railDrop: number = LIBRARY_CHIP_ROW_HEIGHT
  @Trace titleOpacity: number = 1
  @Trace expandedActions: number = 1
  @Trace singleSearch: number = 0
  @Trace docked: boolean = false
  @Trace edgeProgress: number = 0
  @Trace pullOffset: number = 0
  @Trace heroExitOffset: number = 0
  @Trace centerRevision: number = 0
  chooseCategory: (id: string) => void = (_id: string) => {}
  moveFeed: (delta: number) => void = (_delta: number) => {}
  onCategorySelected: (id: string) => void = (_id: string) => {}
  private feedOffset: number = 0
  private bodyOffset: number = 0
  private revealDrop: number = 0
  private dockOffset: number = LIBRARY_CHIP_ROW_HEIGHT
  private inlineTitle: boolean = true

  selectCategory(id: string): void {
    if (this.categoryId === id) return
    this.categoryId = id
    this.onCategorySelected(id)
  }

  setHeader(hasCards: boolean, offset: number, statusInset: number,
    titleHeight: number = LIBRARY_CHIP_ROW_HEIGHT): void {
    this.inlineTitle = titleHeight > 0
    this.dockOffset = titleHeight + (hasCards ? LIBRARY_RESUME_CAROUSEL_HEIGHT : 0)
    this.feedOffset = offset
    this.revealDrop = 0
    this.update(statusInset)
  }

  setBodyOffset(offset: number): void { this.bodyOffset = offset }

  scroll(offset: number, body: number, drag: boolean, statusInset: number): void {
    const delta = offset + body - this.feedOffset - this.bodyOffset
    const wasDocked = this.feedOffset >= this.dockOffset
    this.feedOffset = offset
    this.bodyOffset = body
    // Only the first title-bar height of a reverse drag is used to reveal
    // the tools. The carousel stays part of the existing list header.
    if (!this.inlineTitle || offset <= this.dockOffset - LIBRARY_CHIP_ROW_HEIGHT) {
      this.revealDrop = 0
    } else if ((wasDocked || this.revealDrop > 0) && (delta > 0 || (delta < 0 && drag))) {
      this.revealDrop = Math.max(0, Math.min(LIBRARY_CHIP_ROW_HEIGHT, this.revealDrop - delta))
    }
    this.update(statusInset)
  }

  settle(context: UIContext, statusInset: number): void {
    if (this.revealDrop <= 0 || this.revealDrop >= LIBRARY_CHIP_ROW_HEIGHT) return
    context.animateTo({ duration: REVEAL_SETTLE_MS, curve: Curve.EaseOut }, (): void => {
      this.revealDrop = this.revealDrop >= REVEAL_THRESHOLD ? LIBRARY_CHIP_ROW_HEIGHT : 0
      this.update(statusInset)
    })
  }

  dockTarget(): number {
    return this.dockOffset
  }

  private update(statusInset: number): void {
    const drop = Math.max(this.dockOffset - this.feedOffset, this.revealDrop)
    if (this.railDrop !== drop) this.railDrop = drop
    const title = unit((drop - 10) / 36)
    if (this.titleOpacity !== title) this.titleOpacity = title
    const expanded = unit((drop - ACTION_HANDOFF) / (LIBRARY_CHIP_ROW_HEIGHT - ACTION_HANDOFF))
    if (expanded !== this.expandedActions) this.expandedActions = expanded
    const search = unit((ACTION_HANDOFF - drop) / SEARCH_FADE)
    if (search !== this.singleSearch) this.singleSearch = search
    const docked = this.feedOffset >= this.dockOffset
    if (docked !== this.docked) this.docked = docked
    const edge = unit((BACKGROUND_EXIT_DISTANCE - drop) / BACKGROUND_EXIT_DISTANCE)
    if (edge !== this.edgeProgress) this.edgeProgress = edge
    const exit = unit((this.feedOffset - this.dockOffset + BACKGROUND_EXIT_DISTANCE) / BACKGROUND_EXIT_DISTANCE)
    const heroExit = -Math.max(0, statusInset - CARD_GAP) * exit * exit
    if (heroExit !== this.heroExitOffset) this.heroExitOffset = heroExit
  }
}

@ObservedV2
class LibraryCategoryChipAppearance {
  @Trace docked: boolean
  @Trace activated: boolean

  constructor(docked: boolean, activated: boolean) {
    this.docked = docked
    this.activated = activated
  }
}

// Chip's prefixSymbol ignores SymbolEffect. Use the same native capsule
// material on a Button whose glyphs can blend without remounting its label.
class ShelfCountMaterial implements AttributeModifier<ButtonAttribute> {
  private readonly material?: uiMaterial.Material

  constructor(material?: uiMaterial.Material) {
    this.material = material
  }

  applyNormalAttribute(button: ButtonAttribute): void {
    if (deviceInfo.apiAvailable('26.0.0')) button.systemMaterial(this.material)
  }
}

@ComponentV2
export struct LibraryModernHeader {
  @Param shelfScroller: Scroller = new Scroller()
  @Param title: string = ''
  @Param state: LibraryModernHeaderState = new LibraryModernHeaderState()
  @Param topInset: number = 0
  @Param selecting: boolean = false
  @Param showBackButton: boolean = false
  @Event onClose: () => void = () => {}
  @Param updatesUnseen: boolean = false
  @Event onSearch: () => void = () => {}
  @Event onUpdates: () => void = () => {}
  @Event onMore: () => void = () => {}
  private activeCategoryId: string = 'all'
  @Local private railFitInset: number | undefined = undefined
  @Local private backReserve: number = INITIAL_CATEGORY_RAIL_INSET
  @Local private languageState: LanguageState = connectLanguageState()
  @Local private coverLayout: LibraryCoverLayoutState = connectLibraryCoverLayout()
  private readonly digitRoll = TransitionEffect.asymmetric(
    TransitionEffect.translate({ y: '-100%' }), TransitionEffect.translate({ y: '100%' }))
  private readonly scroller: Scroller = new Scroller()
  private readonly widths: Map<string, number> = new Map()
  private readonly chipAppearances = new Map<string, LibraryCategoryChipAppearance>()
  private chipRailDocked: boolean = false
  private chipRailMirrored: boolean = false
  private railViewportWidth: number = 0
  private railDrag: number = 0
  private categoryArea?: Area
  private readonly toolAreas = new Map<ShelfTool, Area>()
  @Local private toolsWidth: number = 0
  @Local private sortTextLimit: number = Number.POSITIVE_INFINITY

  aboutToAppear(): void {
    this.setActiveCategory(this.state.categoryId)
    this.chipRailDocked = this.state.docked
    this.updateChipDirection()
    this.state.onCategorySelected = (id: string): void => { this.animateSelection(id) }
  }

  aboutToDisappear(): void {
    this.state.onCategorySelected = (_id: string): void => {}
  }

  private animateSelection(id: string): void {
    this.getUIContext().animateTo({ duration: CHIP_SCROLL_MS, curve: Curve.EaseOut }, (): void => {
      this.setActiveCategory(id)
    })
    this.center()
  }

  // The native Chip updates all its options when the selection binding
  // changes. Only the old and new chips should participate in this animation.
  // A chip first built after the tap reads the latest ID in chipAppearance.
  private setActiveCategory(id: string): void {
    if (id === this.activeCategoryId) return
    const previous = this.chipAppearances.get(this.activeCategoryId)
    this.activeCategoryId = id
    const current = this.chipAppearances.get(id)
    if (previous !== undefined) previous.activated = false
    if (current !== undefined) current.activated = true
  }

  @Monitor('state.centerRevision')
  private center(): void {
    if (this.railFitInset !== undefined || this.railViewportWidth <= 0) return
    const index = this.state.categories.findIndex((category: LibraryModernCategory): boolean =>
      category.id === this.state.categoryId)
    if (index < 0) return
    let target = ThemeConstants.SPACE_MD
    for (let i = 0; i <= index; i++) {
      const width = this.widths.get(this.state.categories[i].id)
      if (width === undefined) {
        // The leading spacer is item zero. Let List resolve widths for a
        // category whose chips have not appeared in the viewport yet.
        this.scroller.scrollToIndex(index + 1, true, ScrollAlign.CENTER)
        return
      }
      target += i === index ? width / 2 : width + CHIP_GAP
    }
    this.scroller.scrollTo({
      xOffset: Math.max(0, target - this.railViewportWidth / 2),
      yOffset: 0,
      animation: { duration: CHIP_SCROLL_MS, curve: Curve.EaseOut },
    })
  }

  private updateRailFit(): void {
    if (this.showBackButton) return
    const categories = this.state.categories
    let contentWidth = Math.max(0, categories.length - 1) * CHIP_GAP
    for (const category of categories) {
      const width = this.widths.get(category.id)
      if (width === undefined) {
        this.railFitInset = undefined
        return
      }
      contentWidth += width
    }
    const inset = (this.railViewportWidth - contentWidth) / 2
    this.railFitInset = inset >= CENTERED_CHIP_PADDING ? inset : undefined
  }

  private chipAppearance(id: string): LibraryCategoryChipAppearance {
    let appearance = this.chipAppearances.get(id)
    if (appearance === undefined) {
      appearance = new LibraryCategoryChipAppearance(this.chipRailDocked, id === this.activeCategoryId)
      this.chipAppearances.set(id, appearance)
    }
    return appearance
  }

  @Monitor('state.docked')
  private onChipRailDockChanged(): void {
    this.chipRailDocked = this.state.docked
    this.updateChipAppearances(this.chipRailOffset())
  }

  @Monitor('languageState.effectiveLocale')
  private updateChipDirection(): void {
    const locale = this.languageState.effectiveLocale
    this.chipRailMirrored = locale.length === 0 || i18n.isRTL(locale)
    this.updateChipAppearances(this.chipRailOffset())
  }

  @Monitor('state.categories')
  private onChipCategoriesChanged(): void {
    const ids = new Set(this.state.categories.map((category: LibraryModernCategory): string => category.id))
    for (const id of this.chipAppearances.keys()) {
      if (!ids.has(id)) {
        this.chipAppearances.delete(id)
        this.widths.delete(id)
      }
    }
    this.updateRailFit()
    this.updateChipAppearances(this.chipRailOffset())
  }

  private chipRailOffset(): number {
    // A layout callback can arrive while the measured rail is unbound. Without
    // its offset, refresh chip appearances without culling to a guessed viewport.
    return this.railViewportWidth > 0 ? (this.scroller.offset()?.xOffset ?? Number.NaN) : 0
  }

  private updateChipAppearances(offset: number): void {
    // Preserve the native rail and its scroll position. Rebind the native
    // material only inside the viewport, including paint outside the chip
    // and the portion exposed when the search button retracts.
    const start = Math.max(0, offset)
    const leadingEdge = start - PAINT_ROOM
    const trailingEdge = start + this.railViewportWidth + SEARCH_WIDTH + PAINT_ROOM
    let left = this.railStart()
    let measured = !this.chipRailMirrored && this.railViewportWidth > 0 && Number.isFinite(start)
    for (const category of this.state.categories) {
      const width = this.widths.get(category.id)
      if (width === undefined) measured = false
      const right = left + (width ?? 0)
      if (!measured || this.railFitInset !== undefined || (right >= leadingEdge && left <= trailingEdge)) {
        const appearance = this.chipAppearance(category.id)
        if (appearance.docked !== this.chipRailDocked) appearance.docked = this.chipRailDocked
      }
      left = right + CHIP_GAP
    }
  }

  private chipMaterial(selected: boolean): uiMaterial.ImmersiveMaterial | undefined {
    if (deviceInfo.apiAvailable('26.0.0')) {
      if (uiMaterial.isImmersiveMaterialSupported()) {
        return new uiMaterial.ImmersiveMaterial({
          style: uiMaterial.ImmersiveStyle.THIN,
          materialColor: selected ? ThemeConstants.BRAND_PRIMARY : undefined,
          colorInvert: !selected,
          applyShadow: !selected,
          interactive: true,
        })
      }
    }
    return undefined
  }

  private emptyChipMaterial(): uiMaterial.Material | undefined {
    if (deviceInfo.apiAvailable('26.0.0')) return uiMaterial.Material.empty
    return undefined
  }

  private readonly glassChip = this.chipMaterial(false)
  private readonly emptyMaterial = this.emptyChipMaterial()
  private readonly countGlass = new ShelfCountMaterial(this.glassChip)
  private readonly countPlain = new ShelfCountMaterial(this.emptyMaterial)

  @Computed
  private get selectedChip(): uiMaterial.ImmersiveMaterial | undefined {
    // The retained shelf must pick up the saved accent without rebuilding the chip rail.
    return this.chipMaterial(true)
  }

  private updateBackReserve(): void {
    if (!this.showBackButton) return
    this.backReserve = categoryRailInset(this.getUIContext(), PRIVATE_HEADER_ID, PRIVATE_BACK_ID,
      CHIP_GAP, this.backReserve)
  }

  private railLeftPaintRoom(): number {
    return this.showBackButton ? RAIL_LEFT_PAINT_ROOM * this.state.edgeProgress : 0
  }

  private railStart(): number {
    if (!this.showBackButton) return this.railFitInset ?? ThemeConstants.SPACE_MD
    // Keep the same scroll origin through the dock transition, even as the
    // narrower rail changes from fitting every chip to needing horizontal scroll.
    return ThemeConstants.SPACE_MD * (1 - this.state.edgeProgress) + this.railLeftPaintRoom()
  }

  private railWidth(): string {
    if (this.selecting) return '100%'
    const leading = this.showBackButton ? this.backReserve : 0
    return `calc(100% - ${(leading + SEARCH_WIDTH) * this.state.edgeProgress - this.railLeftPaintRoom()}vp)`
  }

  @Builder
  private Chips() {
    List({ scroller: this.scroller, space: CHIP_GAP }) {
      // The gutters are part of the scrollable content. With contentStartOffset,
      // programmatic centering can scroll the opening gutter out of the rail.
      ListItem() {}
        .width(Math.max(0, this.railStart() - CHIP_GAP))
        .accessibilityLevel('no')
      Repeat<LibraryModernCategory>(this.state.categories)
        .each((category: RepeatItem<LibraryModernCategory>) => {
          ListItem() {
            Chip({
              size: ChipSize.NORMAL,
              label: {
                text: category.item.name,
                // The solid chip follows app colors. Only docked glass uses the system inversion resource.
                fontColor: this.chipAppearance(category.item.id).docked ?
                  (this.glassChip === undefined ? undefined : $r('sys.color.font_primary')) : ThemeConstants.TEXT_PRIMARY,
              },
              prefixSymbol: category.item.locked ? { normal: new SymbolGlyphModifier($r('sys.symbol.lock')) } : undefined,
              allowClose: false,
              activated: this.chipAppearance(category.item.id).activated,
              backgroundColor: this.chipAppearance(category.item.id).docked ?
                (this.glassChip === undefined ? undefined : Color.Transparent) :
                $r('app.color.koma_library_category_chip_fill'),
              activatedBackgroundColor: this.selectedChip === undefined ? ThemeConstants.BRAND_PRIMARY : Color.Transparent,
              backgroundSystemMaterial: this.chipAppearance(category.item.id).docked ? this.glassChip : this.emptyMaterial,
              activatedBackgroundSystemMaterial: this.selectedChip,
              onClicked: (): void => {
                if (!this.selecting && (!this.showBackButton || this.state.categories.length > 1)) {
                  this.state.chooseCategory(category.item.id)
                }
              },
            })
          }
            .height(LIBRARY_CHIP_ROW_HEIGHT)
            .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
              this.widths.set(category.item.id, Number(size.width))
              this.updateRailFit()
              this.centerIfInitial()
            })
        })
        // The native Chip captures the optional lock icon on construction.
        .key((category: LibraryModernCategory): string => category.id + ':' + (category.locked ? 'private' : 'public'))
        .virtualScroll({ reusable: false })
      ListItem() {}
        .width((this.railFitInset ?? EDGE_FADE) - CHIP_GAP)
        .accessibilityLevel('no')
    }
    .id('library-modern-categories')
    .width('100%')
    .height(LIBRARY_CHIP_ROW_HEIGHT + PAINT_ROOM)
    .listDirection(Axis.Horizontal)
    .edgeEffect(EdgeEffect.None) // Preserve Scroll's original edge behavior.
    .scrollBar(BarState.Off)
    .fadingEdge(this.state.edgeProgress > 0, { fadingEdgeLength: LengthMetrics.vp(EDGE_FADE * this.state.edgeProgress) })
    .onWillScroll((xOffset: number): void => {
      if (xOffset !== 0 && !this.chipRailMirrored) this.updateChipAppearances(this.chipRailOffset() + xOffset)
    })
    .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
      this.railViewportWidth = Number(size.width)
      this.updateRailFit()
      this.updateChipAppearances(this.chipRailOffset())
      this.centerIfInitial()
    })
  }

  private toolId(name: ShelfTool): string {
    return (this.showBackButton ? 'private-shelf-modern-' : 'library-modern-') + name
  }

  private toolForeground(): ResourceColor {
    // Let the same material invert both glyph and label over a cover.
    return this.state.docked && this.glassChip !== undefined ? $r('sys.color.font_primary') : ThemeConstants.TEXT_PRIMARY
  }

  @Computed
  private get countLabel(): string {
    const count = this.state.matchCount
    if (!count) return '—'
    return this.state.categoryCount ? count + ' / ' + this.state.categoryCount : count
  }

  private toolTextWidth(text: string, size: number = ThemeConstants.FONT_SIZE_BODY): number {
    const ui = this.getUIContext()
    return ui.px2vp(ui.getMeasureUtils().measureText({
      textContent: text, fontSize: `${size}fp`, fontWeight: FontWeight.Medium
    }))
  }

  private measureSortChip(width: number): void {
    // SMALL chips can cap a long translation even when the row fits.
    // Only a full label can tell us about that cap, never the short one.
    if (width <= 0 || this.toolLabels.sort !== this.state.sortLabel) return
    const room = Math.ceil(width - 2 * ThemeConstants.SPACE_MD)
    if (room > 0 && Math.floor(this.toolTextWidth(this.state.sortLabel)) > room) this.sortTextLimit = room
  }

  @Computed
  private get toolLabels(): ShelfToolLabels {
    // Decide from the complete labels and the container, never the space
    // left by an already shortened chip. That would oscillate on resize.
    const short = this.state.shortSortLabel
    const filters = this.state.filterLabel
    const fullWidth = this.toolTextWidth(this.state.sortLabel)
    const sort = fullWidth > this.sortTextLimit ? short : this.state.sortLabel
    const sortWidth = sort === short ? this.toolTextWidth(short) : fullWidth
    const full: ShelfToolLabels = { sort, filters, compactCount: false }
    if (this.toolsWidth <= 0) return full
    // Row insets, three capsule paddings, two gaps and two leading symbols.
    const fixed = 8 * ThemeConstants.SPACE_MD + 2 * CHIP_GAP + 2 * (TOOL_SYMBOL + ThemeConstants.SPACE_XS)
    const textSpace = this.toolsWidth - fixed
    const remaining = textSpace - this.toolTextWidth(this.countLabel)
    if (sortWidth + this.toolTextWidth(filters) <= remaining) return full
    const badge = this.state.filterCount > 0 ? String(this.state.filterCount) : ''
    const badgeWidth = badge ? this.toolTextWidth(badge) : 0
    if (sortWidth + badgeWidth <= remaining) return { sort, filters: badge, compactCount: false }
    const countSpace = textSpace - badgeWidth - this.toolTextWidth(short)
    return { sort: short, filters: badge,
      compactCount: this.toolTextWidth(this.countLabel, ThemeConstants.FONT_SIZE_TAG) > countSpace }
  }

  @Builder
  private LayoutGlyph(mode: LibraryViewMode, symbol: Resource) {
    SymbolGlyph(symbol).fontSize(TOOL_SYMBOL).fontColor([this.toolForeground()])
      .opacity(this.state.viewMode === mode ? 1 : 0)
      .accessibilityLevel('no')
  }

  private countPlaces(total: boolean): number[] {
    const value = total ? this.state.categoryCount : this.state.matchCount
    return Array.from(value, (_digit: string, index: number): number => value.length - index - 1)
  }

  private countDigit(total: boolean, place: number): string {
    const value = total ? this.state.categoryCount : this.state.matchCount
    return value.charAt(value.length - place - 1)
  }

  private leadingDigitTransition(): TransitionEffect {
    if (this.coverLayout.layoutMotion === 'off') return TransitionEffect.IDENTITY
    // Leading digits leave while their space is still available and enter
    // once the other digits have made room. Never squash or crop a glyph.
    const half = appMotion().duration(LIBRARY_COUNT_DURATION / 2)
    return TransitionEffect.asymmetric(
      TransitionEffect.OPACITY.animation({ duration: half, delay: half, curve: Curve.EaseIn }),
      TransitionEffect.OPACITY.animation({ duration: half, curve: Curve.EaseOut }))
  }

  @Builder
  private CountNumber(total: boolean) {
    // Decimal places survive a width change (119 → 19 keeps both digits).
    // Replace only the changed glyph in the capsule's layout transaction.
    // NumericTextTransition uses its own faster clock on device.
    Row() {
      ForEach(this.countPlaces(total), (place: number) => {
        Stack() {
          ForEach([this.countDigit(total, place)], (digit: string) => {
            Text(digit)
              .minFontSize(11).maxFontSize(this.toolLabels.compactCount ? 11 : 14)
              .fontColor(this.toolForeground()).maxLines(1)
              .transition(this.coverLayout.layoutMotion === 'off' ? TransitionEffect.IDENTITY : this.digitRoll)
          }, (digit: string): string => digit)
        }
        .clip(true)
        .transition(this.leadingDigitTransition())
      }, (place: number): string => place.toString())
    }
  }

  @Builder
  private LayoutButton() {
    Button({ type: ButtonType.Capsule }) {
      Flex({ alignItems: ItemAlign.Center, space: { main: LengthMetrics.vp(4) } }) {
        Stack() {
          this.LayoutGlyph('grid', $r('sys.symbol.square_grid_2x2'))
          this.LayoutGlyph('cover_grid', $r('sys.symbol.square_fill_grid_2x2'))
          this.LayoutGlyph('list', $r('sys.symbol.list_bullet'))
        }
        .flexShrink(0)
        if (this.state.matchCount.length > 0) {
          Row() {
            Row() {
              this.CountNumber(false)
            }.displayPriority(2)
            if (this.state.categoryCount.length > 0) {
              // Keep the separator out of the native numeric transition.
              // On narrow screens the whole optional denominator yields first.
              Row() {
                Text(this.toolLabels.compactCount ? '/' : ' / ')
                  .minFontSize(11).maxFontSize(this.toolLabels.compactCount ? 11 : 14)
                  .fontColor(this.toolForeground()).maxLines(1)
                this.CountNumber(true)
              }.displayPriority(1)
            }
          }
          .flexShrink(1)
        } else {
          Text('—')
            .minFontSize(11).maxFontSize(14).fontColor(this.toolForeground())
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
        }
      }
      .width('auto')
    }
    .id(this.toolId('layout'))
    .onAreaChange((_old: Area, area: Area): void => { this.toolAreas.set('layout', area) })
    .height(28).padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD })
    .buttonStyle(ButtonStyleMode.NORMAL)
    .backgroundColor(this.state.docked && this.glassChip !== undefined ? Color.Transparent :
      $r('app.color.koma_library_category_chip_fill'))
    .attributeModifier(this.state.docked ? this.countGlass : this.countPlain)
    .accessibilityText(this.state.matchCount ? AppStrings.format('library_count_works', this.countLabel) : '—')
    .accessibilityDescription(this.state.viewDescription)
    .onClick((): void => {
      if (!this.selecting) this.state.activateTool('layout', this.toolId('layout'))
    })
  }

  @Builder
  private ShelfAction(tool: 'sort' | 'filters') {
    Row() {
      Chip({
        size: ChipSize.SMALL, allowClose: false,
        label: {
          text: tool === 'sort' ? this.toolLabels.sort : this.toolLabels.filters,
          fontColor: this.toolForeground(),
        },
        accessibilityDescription: tool === 'sort' ? this.state.sortDescription :
          (this.toolLabels.filters !== this.state.filterLabel ? this.state.filterLabel : undefined),
        prefixSymbol: tool === 'sort' ? undefined : {
          normal: new SymbolGlyphModifier($r('sys.symbol.funnel')).fontColor([this.toolForeground()]),
          activated: new SymbolGlyphModifier($r('sys.symbol.funnel'))
            .fontColor([$r('sys.color.ohos_id_color_text_primary_contrary')]),
        },
        activated: tool === 'filters' && this.state.filterCount > 0,
        backgroundColor: this.state.docked ?
          (this.glassChip === undefined ? undefined : Color.Transparent) : $r('app.color.koma_library_category_chip_fill'),
        activatedBackgroundColor: this.selectedChip === undefined ? ThemeConstants.BRAND_PRIMARY : Color.Transparent,
        backgroundSystemMaterial: this.state.docked ? this.glassChip : this.emptyMaterial,
        activatedBackgroundSystemMaterial: this.selectedChip,
        onClicked: (): void => {
          if (!this.selecting) this.state.activateTool(tool, this.toolId(tool))
        },
      })
    }
    .id(this.toolId(tool))
    .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
      if (tool === 'sort') this.measureSortChip(Number(size.width))
    })
    .onAreaChange((_old: Area, area: Area): void => { this.toolAreas.set(tool, area) })
  }

  @Builder
  private ShelfChips() {
    Stack({ alignContent: Alignment.TopStart }) {
      // Only the category rail has to yield to the back and search buttons.
      Stack() {
        this.Chips()
      }
      .width(this.railWidth())
      .height(LIBRARY_CHIP_ROW_HEIGHT + PAINT_ROOM)
      .clip(true)
      .margin({ left: !this.showBackButton ? 0 :
        this.backReserve * this.state.edgeProgress - this.railLeftPaintRoom() })
      .onAreaChange((_old: Area, area: Area): void => { this.categoryArea = area })
      if (!this.selecting) {
        Row({ space: CHIP_GAP }) {
          Row() {
            this.LayoutButton()
          }
          .layoutWeight(1)
          this.ShelfAction('sort')
          this.ShelfAction('filters')
        }
        .width('100%')
        .height(LIBRARY_RAIL_HEIGHT - LIBRARY_CHIP_ROW_HEIGHT)
        .onSizeChange((old: SizeOptions, size: SizeOptions): void => {
          if (this.toolsWidth > 0 && old.width !== size.width) this.sortTextLimit = Number.POSITIVE_INFINITY
          this.toolsWidth = Number(size.width)
        })
        .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD })
        .position({ x: 0, y: LIBRARY_CHIP_ROW_HEIGHT })
        .transition(TransitionEffect.OPACITY)
      }
    }
    .width('100%').height(LIBRARY_RAIL_HEIGHT + PAINT_ROOM)
  }

  // The title surface includes space for glass shadows. Only intercept the
  // actual controls so books under the empty part of row two are reachable.
  private railHitTest(event: TouchEvent): HitTestMode {
    const point = event.touches[0]
    if (point === undefined || point.y < 0 || point.y >= LIBRARY_RAIL_HEIGHT) return HitTestMode.None
    if (point.y < LIBRARY_CHIP_ROW_HEIGHT) {
      if (!this.categoryArea) return HitTestMode.None
      const left = Number(this.categoryArea.position.x)
      return point.x >= left + this.railLeftPaintRoom() && point.x < left + Number(this.categoryArea.width) ?
        HitTestMode.Default : HitTestMode.None
    }
    if (!this.selecting) {
      for (const area of this.toolAreas.values()) {
        const left = Number(area.globalPosition.x)
        if (point.windowX >= left && point.windowX < left + Number(area.width)) return HitTestMode.Default
      }
    }
    return HitTestMode.None
  }

  private centeredInitially: boolean = false

  private centerIfInitial(): void {
    if (this.centeredInitially || this.railViewportWidth <= 0 || this.widths.size === 0) return
    this.centeredInitially = true
    this.center()
  }

  private actionProgress(expanded: boolean): number {
    return expanded ? this.state.expandedActions : this.state.singleSearch
  }

  private readonly expandedSearchAction: HdsNavigationMenuItemOptions = {
    content: { label: AppStrings.get('tab_search'), icon: $r('sys.symbol.magnifyingglass'),
      componentId: 'library-title-search',
      action: (): void => { if (this.state.expandedActions === 1) this.onSearch() } },
  }
  private readonly dockedSearchAction: HdsNavigationMenuItemOptions = {
    content: { label: AppStrings.get('tab_search'), icon: $r('sys.symbol.magnifyingglass'),
      componentId: 'library-title-docked-search',
      action: (): void => { if (this.state.singleSearch === 1) this.onSearch() } },
  }
  private readonly updateAction: HdsNavigationMenuItemOptions = {
    content: { label: AppStrings.get('library_updates_title'), icon: $r('sys.symbol.bell'),
      componentId: 'library-title-updates',
      action: (): void => { if (this.state.expandedActions === 1) this.onUpdates() } },
  }
  private readonly moreAction: HdsNavigationMenuItemOptions = {
    content: { label: AppStrings.get('common_more_actions'), icon: komaTitleMoreIcon(), componentId: 'library-title-more',
      action: (): void => { if (this.state.expandedActions === 1) this.onMore() } },
  }
  private readonly destinationMoreAction: HdsNavigationMenuItemOptions = {
    content: { label: AppStrings.get('common_more_actions'), icon: komaTitleMoreIcon(),
      componentId: PRIVATE_SHELF_MODERN_MORE_BUTTON,
      action: (): void => { if (this.state.expandedActions === 1) this.onMore() } },
  }

  private expandedMenu(): HdsNavigationMenuItemOptions[] {
    if (this.showBackButton) return [this.expandedSearchAction, this.destinationMoreAction]
    const updates: HdsNavigationMenuItemOptions = this.updatesUnseen ?
      { content: this.updateAction.content, badge: { value: '' } } : this.updateAction
    return [this.expandedSearchAction, updates, this.moreAction]
  }

  private shelfTitleOptions(): HdsNavigationTitleBarOptions {
    const text = componentColor(ThemeConstants.TEXT_PRIMARY, this.getUIContext())
    const color = ColorMetrics.rgba(text.red, text.green, text.blue, this.state.titleOpacity).color
    const style: HdsNavigationTitleBarStyle = { contentStyle: { titleStyle: { mainTitleColor: color } } }
    return {
      avoidLayoutSafeArea: true,
      enableComponentSafeArea: false,
      content: {
        title: { mainTitle: this.title },
        backIcon: this.showBackButton ? {
          componentId: PRIVATE_BACK_ID,
          label: AppStrings.get('common_back'), action: (): void => { this.onClose() },
        } : undefined,
      },
      style: {
        blurStrategy: BlurStrategy.ENABLE,
        systemMaterialEffect: { materialType: hdsMaterial.MaterialType.ADAPTIVE,
          materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE },
        scrollEffectOpts: { enableScrollEffect: true, scrollEffectType: ScrollEffectType.GRADIENT_BLUR },
        originalStyle: style,
        scrollEffectStyle: style,
      },
    }
  }

  @Builder
  private TitleActions(expanded: boolean) {
    Stack() {
      HdsNavigation() {}
        .width('100%').height('100%')
        .mode(NavigationMode.Stack).titleMode(HdsNavigationTitleMode.MINI).hideBackButton(true)
        .titleBar({
          avoidLayoutSafeArea: true, enableComponentSafeArea: false,
          content: { title: { mainTitle: '' }, menu: {
            value: expanded ? this.expandedMenu() : [this.dockedSearchAction],
            maxCount: expanded ? (this.showBackButton ? 2 : 3) : 1 } },
          style: {
            blurStrategy: BlurStrategy.DISABLE,
            systemMaterialEffect: { materialType: hdsMaterial.MaterialType.ADAPTIVE,
              materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE },
            originalStyle: { backgroundStyle: { backgroundColor: Color.Transparent } },
          },
        })
        .backgroundColor(Color.Transparent)
        .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP])
    }
    // Both native rows keep room for their shadows. Only the title-row grip
    // owns input, and the rail's search-side fade retains its own boundary.
    .width(ACTION_PAINT_WIDTH).height(this.topInset + LIBRARY_CHIP_ROW_HEIGHT + PAINT_ROOM)
    .position({ right: 0, top: 0 })
    .responseRegion({ x: expanded ? 0 : ACTION_PAINT_WIDTH - SEARCH_WIDTH, y: this.topInset,
      width: expanded ? ACTION_PAINT_WIDTH : SEARCH_WIDTH, height: LIBRARY_CHIP_ROW_HEIGHT })
    .hitTestBehavior(this.actionProgress(expanded) === 1 ? HitTestMode.Default : HitTestMode.None)
    .onTouchIntercept((event: TouchEvent): HitTestMode => {
      const point = event.touches[0]
      if (this.actionProgress(expanded) !== 1 ||
        (!expanded && point !== undefined && point.x < ACTION_PAINT_WIDTH - SEARCH_WIDTH)) {
        return HitTestMode.None
      }
      return HitTestMode.Default
    })
    .accessibilityLevel(this.actionProgress(expanded) === 1 ? 'auto' : 'no-hide-descendants')
    .visibility(this.actionProgress(expanded) > 0 ? Visibility.Visible : Visibility.Hidden)
    .translate({ x: (expanded ? 36 : 8) * (1 - this.actionProgress(expanded)) })
    .scale({ x: 0.86 + 0.14 * this.actionProgress(expanded), y: 0.86 + 0.14 * this.actionProgress(expanded),
      centerX: '100%', centerY: this.topInset + LIBRARY_CHIP_ROW_HEIGHT / 2 })
    .opacity(this.actionProgress(expanded))
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      if (!this.selecting) {
        HdsNavigation() {}
          .mode(NavigationMode.Stack).titleMode(HdsNavigationTitleMode.MINI)
          .hideBackButton(!this.showBackButton)
          .titleBar(this.shelfTitleOptions())
          .id(this.showBackButton ? PRIVATE_HEADER_ID : '')
          .onAreaChange((): void => this.updateBackReserve())
          .bindToScrollable([this.shelfScroller])
          .width('100%').height(this.topInset + LIBRARY_CHIP_ROW_HEIGHT + PAINT_ROOM)
          .backgroundColor(Color.Transparent)
          .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP])
          .hitTestBehavior(this.showBackButton ? HitTestMode.Transparent : HitTestMode.None)
          .accessibilityLevel(this.showBackButton || this.state.titleOpacity > 0 ? 'auto' : 'no-hide-descendants')
        this.TitleActions(true)
        this.TitleActions(false)
      }
      Stack({ alignContent: Alignment.TopStart }) {
        // The native title slot supplies the docked Chip material surface.
        // Rendering the same rail directly preserves its bounds but loses
        // the glass and selected fill on device (work item #376).
        Navigation() {}
          .title({ builder: this.ShelfChips, height: LIBRARY_RAIL_HEIGHT + PAINT_ROOM }, {
            backgroundColor: Color.Transparent, systemMaterial: this.emptyMaterial,
          })
          .mode(NavigationMode.Stack).hideBackButton(true).hideToolBar(true)
          .titleMode(NavigationTitleMode.Mini)
          .width('100%').height(LIBRARY_RAIL_HEIGHT + PAINT_ROOM)
          .backgroundColor(Color.Transparent)
      }
      .width('100%')
      .height(LIBRARY_RAIL_HEIGHT + PAINT_ROOM)
      .clip(true)
      .onTouchIntercept((event: TouchEvent): HitTestMode => this.railHitTest(event))
      .parallelGesture(
        PanGesture({ direction: PanDirection.Vertical })
          .onActionStart((): void => { this.railDrag = 0 })
          .onActionUpdate((event: GestureEvent): void => {
            this.state.moveFeed(this.railDrag - event.offsetY)
            this.railDrag = event.offsetY
          })
          .onActionEnd((): void => { this.state.settle(this.getUIContext(), this.topInset) })
          .onActionCancel((): void => { this.state.settle(this.getUIContext(), this.topInset) })
      )
      .translate({ y: this.topInset + this.state.pullOffset +
        Math.max(this.selecting ? LIBRARY_CHIP_ROW_HEIGHT : 0, this.state.railDrop) })
    }
    .width('100%').height('100%')
    .hitTestBehavior(HitTestMode.Transparent)
  }
}

@ComponentV2
struct LibraryModernResumeCard {
  @Param artworkId: string = ''
  @Param info: ContinueReadingCardViewModel = { title: '', detail: '', progress: 0, color: '', comicId: '' }
  @Event resume: (comicId: string) => void = (_id: string) => {}

  private cardTone(alpha: number = 1, brighter: boolean = false): string {
    const source = coverMainColor(cachedCoverFailureKey(this.info.coverUri, this.info.sourceRuntimeId,
      this.info.sourceImageId ?? this.info.comicId, this.info.sourceKind, this.info.remoteServerId,
      this.info.sourceMangaUrl), this.info.color || ThemeConstants.SOURCE_LOCAL_COLOR)
    const color = componentColor(source, this.getUIContext())
    const factor = brighter ? 0.57 : 0.40
    return ColorMetrics.rgba(Math.round(color.red * factor + 12), Math.round(color.green * factor + 14),
      Math.round(color.blue * factor + 20), alpha).color
  }

  build() {
    Button({ type: ButtonType.Normal, stateEffect: true }) {
      Row() {
        Column({ space: ThemeConstants.SPACE_SM }) {
          Text(AppStrings.get('library_continue_reading')).fontSize(ThemeConstants.FONT_SIZE_META).fontColor('#DAFFFFFF')
          Text(this.info.title).fontSize(ThemeConstants.FONT_SIZE_TITLE).fontWeight(FontWeight.Bold)
            .fontColor(Color.White).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          resumeLabel({ text: this.info.detail, size: ThemeConstants.FONT_SIZE_BODY, color: '#EEFFFFFF', lines: 2 })
        }
        .layoutWeight(1)
        .padding({ left: 20, right: 10 })
        .alignItems(HorizontalAlign.Start)
        Stack({ alignContent: Alignment.TopStart }) {
          if ((this.info.coverUri ?? '').length > 0) {
            CachedCoverImage({
              uri: this.info.coverUri ?? '', coverOwnerId: this.info.comicId, objectFit: ImageFit.Cover,
              sourceRuntimeId: this.info.sourceRuntimeId ?? '', sourceImageId: this.info.sourceImageId ?? this.info.comicId,
              sourceKind: this.info.sourceKind, remoteServerId: this.info.remoteServerId ?? '',
              sourceMangaUrl: this.info.sourceMangaUrl ?? '', extractMainColor: true, decodeMaxEdge: 512,
            })
            Blank().width(36).height('100%')
              .linearGradient({ angle: 90, colors: [[this.cardTone(), 0], [this.cardTone(0), 1]] })
              .hitTestBehavior(HitTestMode.None)
          } else {
            Row() {
              SymbolGlyph($r('sys.symbol.book')).fontSize(42).fontColor(['#BBFFFFFF'])
            }.width('100%').height('100%').justifyContent(FlexAlign.Center)
          }
        }.width('40%').height('100%')
      }.width('100%').height('100%')
    }
    .width('100%').height(CARD_HEIGHT).padding(0)
    .id(this.artworkId)
    .transition(TransitionEffect.OPACITY)
    .backgroundColor(Color.Transparent)
    .linearGradient({ angle: 90, colors: [[this.cardTone(1, true), 0], [this.cardTone(), 0.6], [this.cardTone(), 1]] })
    .borderRadius(ThemeConstants.RADIUS_CARD)
    .clip(true)
    .onClick((): void => { this.resume(this.info.comicId) })
  }
}

@ComponentV2
export struct LibraryModernResumeCarousel {
  @Param artworkPrefix: string = ''
  @Param cards: ContinueReadingCardViewModel[] = []
  @Param exitOffset: number = 0
  @Param viewportWidth: number = 0
  @Param startInset: number = 0
  @Param endInset: number = 0
  @Event resume: (comicId: string) => void = (_id: string) => {}

  @Computed
  private get wide(): boolean {
    return usesWideTwoColumnLayout(this.viewportWidth)
  }

  @Computed
  private get itemGap(): number {
    if (this.cards.length < 2) return 0
    // Preserve the next-card preview from standard spacing inside the
    // smaller gutter. Swiper adds this gap to each nonzero outer margin.
    const standardPreview = ThemeConstants.SPACE_MD - CAROUSEL_GAP
    const gutter = Math.min(this.startInset, this.endInset)
    return Math.min(CAROUSEL_GAP, Math.max(0, gutter - standardPreview))
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      Swiper() {
        ForEach(this.cards, (card: ContinueReadingCardViewModel) => {
          // Two visible works can exchange places. With one visible slot
          // the neighbour is just a peek. Fade the replacement in that slot
          // instead of pulling a cached page across the entire carousel.
          LibraryModernResumeCard({
            artworkId: this.artworkPrefix + card.comicId,
            info: this.cards.find((current: ContinueReadingCardViewModel): boolean => current.comicId === card.comicId) ?? card,
            resume: this.resume,
          })
        }, (card: ContinueReadingCardViewModel, index: number): string =>
          this.wide ? card.comicId : index + ':' + card.comicId)
      }
      .id('library-modern-resume')
      // Share the scroll viewport's width with the rest of the shelf during rotation (#379).
      .width('100%')
      .height(CARD_HEIGHT)
      .indicator(false).loop(false).displayCount(this.wide ? 2 : 1)
      .itemSpace(this.itemGap)
      .prevMargin(Math.max(0, this.startInset - this.itemGap))
      .nextMargin(Math.max(0, this.endInset - this.itemGap))
      .margin({ top: CARD_GAP })
      .translate({ y: this.exitOffset })
    }
    .width('100%').height(LIBRARY_RESUME_CAROUSEL_HEIGHT).clip(false)
    .transition(TransitionEffect.OPACITY)
  }
}
