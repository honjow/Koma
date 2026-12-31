import { dismissInputOnDrag, ScrollSearch } from '../state/ScrollInputFocus'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { ThemeConstants } from '../theme/ThemeConstants'
import { PullRefresh, PullRefreshController } from './PullRefresh'
import { connectLibraryCoverLayout, LibraryCoverLayoutState } from '../state/LibraryCoverLayoutState'
import { LibraryCoverGridAdjustment } from '../state/LibraryCoverGridAdjustment'
import { LibraryGridMotion } from '../state/LibraryGridMotion'
import { libraryCoverGridColumnCount, libraryCoverGridGap } from '../utils/LibraryCoverLayout'
import { gridFallbackContainerWidth } from '../utils/GridColumns'

class SourceGridClipModifier implements AttributeModifier<GridAttribute> {
  private unclipped: boolean
  private rows: number
  constructor(unclipped: boolean, rows: number) {
    this.unclipped = unclipped
    this.rows = rows
  }
  applyNormalAttribute(grid: GridAttribute): void {
    if (this.rows > 0) grid.cachedCount(this.rows, true)
    if (this.unclipped) grid.clip(false)
    // The last column can spring a few pixels into the side padding. Clipping
    // at the inset flattens its outer corners until the spring settles.
    else grid.clipContent(this.rows > 0 ? ContentClipMode.BOUNDARY : ContentClipMode.CONTENT_ONLY)
  }
}

// A source page has one scrolling Grid and one parent for all keyed cover items.
// Headers, empty/error states and pagination remain full-width items in that Grid.
@ComponentV2
export struct SourceMangaGrid {
  @BuilderParam content: () => void
  @Param titleSearch?: ScrollSearch = undefined
  @Param scroller: Scroller = new Scroller()
  @Param contentItemCount: number = 0
  @Param fullRowIndexes: number[] = []
  @Param pinnedOverlayHeight: number = 0
  @Param singleColumn: boolean = false
  @Param useSharedColumnWidth: boolean = false
  @Param gridAdjustment?: LibraryCoverGridAdjustment = undefined
  @Param layoutMotion?: LibraryGridMotion = undefined
  @Param withPullRefresh: boolean = false
  @Param paginationItemIndex: number = -1
  private lastVisibleIndex: number = -1
  @Local private safeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  @Local private coverLayout: LibraryCoverLayoutState = connectLibraryCoverLayout()
  @Local private pullScrollEnabled: boolean = true
  @Local private pullRefreshController: PullRefreshController = new PullRefreshController()
  @Event onFirstVisible?: (first: number) => void
  @Event onRefresh?: () => Promise<void>
  @Event onPaginationRequested?: () => void
  @Event onColumnChange?: (x: number, y: number, apply: () => void) => void

  @Monitor('paginationItemIndex')
  private requestNextPageIfVisible(): void {
    // The leading inset occupies Grid index 0. Use the visible range because
    // virtualized items can be built or reused before they are visible. Recheck
    // when a short or empty page completes without changing that range.
    if (this.paginationItemIndex >= 0 && this.lastVisibleIndex >= this.paginationItemIndex + 1 &&
      this.lastVisibleIndex <= this.contentItemCount + 1) {
      this.onPaginationRequested?.()
    }
  }

  private layoutOptions(): GridLayoutOptions {
    const indexes: number[] = [0]
    this.fullRowIndexes.forEach((index: number) => indexes.push(index + 1))
    indexes.push(this.contentItemCount + 1)
    return { regularSize: [1, 1], irregularIndexes: indexes }
  }

  private viewportWidth(): number {
    const width = this.safeArea.windowWidthVp > 0 ? this.safeArea.windowWidthVp : gridFallbackContainerWidth()
    return this.safeArea.gridWidth(width, libraryCoverGridGap(this.coverLayout.gridSpacing))
  }

  private columnCount(): number {
    if (this.singleColumn) return 1
    const preferredWidth = this.useSharedColumnWidth ? this.coverLayout.gridColumnWidth : 0
    const width = this.gridAdjustment?.width(preferredWidth) ?? preferredWidth
    return libraryCoverGridColumnCount(this.viewportWidth(), this.coverLayout.gridSpacing, width)
  }

  private motionRows(): number {
    const count = this.layoutMotion?.retainedGridItems(this.scroller) ?? 0
    return count > 0 ? Math.ceil(count / this.columnCount()) : 0
  }

  @Builder
  private GridSurface() {
    Grid(this.scroller, this.layoutOptions()) {
      GridItem() {
        Column() {
          Blank().height(this.safeArea.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT +
            Math.max(0, this.pinnedOverlayHeight - ThemeConstants.SPACE_MD))
        }.width('100%')
      }
      .padding({ bottom: ThemeConstants.SPACE_MD })
      .clip(false)

      this.content()

      GridItem() {
        Column() {
          Blank().height(this.safeArea.bottomAvoidHeight + ThemeConstants.SPACE_XL +
            Math.max(0, this.safeArea.keyboardHeight))
        }.width('100%')
      }
    }
    .columnsTemplate(this.singleColumn ? '1fr' : `repeat(${this.columnCount()}, 1fr)`)
    .columnsGap(libraryCoverGridGap(this.coverLayout.gridSpacing))
    .rowsGap(0)
    .onWillStartDragging((): void => { dismissInputOnDrag(this.getUIContext(), this.titleSearch) })
    .enableScrollInteraction(this.pullScrollEnabled)
    .backToTop(true)
    .scrollBar(BarState.Off)
    .width('100%')
    .height('100%')
    .padding(this.safeArea.sidePadding(libraryCoverGridGap(this.coverLayout.gridSpacing)))
    .attributeModifier(new SourceGridClipModifier(this.withPullRefresh, this.motionRows()))
    .edgeEffect(!this.withPullRefresh || this.pullRefreshController.nativeSpringEnabled ? EdgeEffect.Spring : EdgeEffect.None, {
      alwaysEnabled: true,
    })
    .gesture(PinchGesture({ fingers: 2 })
      .onActionStart((): void => {
        if (!this.singleColumn) {
          this.gridAdjustment?.beginPinch(this.viewportWidth(), this.coverLayout.gridSpacing, this.coverLayout.gridColumnWidth)
        }
      })
      .onActionUpdate((event: GestureEvent): void => {
        const x = event.pinchCenterX
        const y = event.pinchCenterY
        this.gridAdjustment?.updatePinch(event.scale, this.getUIContext(), (apply: () => void): void => {
          if (this.onColumnChange !== undefined && !this.singleColumn) this.onColumnChange(x, y, apply)
          else apply()
        })
      })
      .onActionEnd((): void => { this.gridAdjustment?.endPinch(this.getUIContext()) })
      .onActionCancel((): void => { this.gridAdjustment?.cancelPinch() }))
    .onScrollIndex((first: number, last: number) => {
      this.onFirstVisible?.(first)
      this.lastVisibleIndex = last
      this.requestNextPageIfVisible()
    })
  }

  build() {
    Stack() {
      if (this.withPullRefresh) {
        PullRefresh({
          scroller: this.scroller,
          controller: this.pullRefreshController,
          onPullStart: (): void => { dismissInputOnDrag(this.getUIContext(), this.titleSearch) },
          indicatorTop: this.safeArea.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT / 2 +
            this.pinnedOverlayHeight,
          bottomIndicatorBottom: this.safeArea.bottomAvoidHeight + ThemeConstants.SPACE_XL +
            Math.max(0, this.safeArea.keyboardHeight),
          onRefresh: async () => { if (this.onRefresh) await this.onRefresh() },
          onScrollEnableChange: (enabled: boolean) => { this.pullScrollEnabled = enabled },
        }) { this.GridSurface() }
      } else {
        this.GridSurface()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(ThemeConstants.BG_SUB)
  }
}
