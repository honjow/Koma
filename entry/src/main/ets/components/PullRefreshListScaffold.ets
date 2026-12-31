import { dismissInputOnDrag, ScrollSearch } from '../state/ScrollInputFocus'
import { ListModifier } from '@kit.ArkUI'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { ThemeConstants } from '../theme/ThemeConstants'
import { ContentSidePadding, CutoutRect, viewportFromArea } from '../utils/ContentCutout'
import { isUserScrollSource } from '../utils/ScrollUserInput'
import { PullRefresh, PullRefreshController } from './PullRefresh'

// Koma's root-tab extension of NextE's PullRefreshListScaffold contract.
// PullRefresh and List always share one Scroller. Koma keeps its explicit
// floating-tab, keyboard, and title reserves instead of changing the root HDS
// shell or SecondaryListScaffold.
@ComponentV2
export struct PullRefreshListScaffold {
  @BuilderParam content: () => void
  @Local private safeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  @Local private languageState: LanguageState = connectLanguageState()
  @Local private pullScrollEnabled: boolean = true
  @Local private listViewport?: CutoutRect = undefined
  @Param titleSearch?: ScrollSearch = undefined
  @Param scroller: Scroller = new Scroller()
  @Param controller: PullRefreshController = new PullRefreshController()
  @Param listSpace: number = ThemeConstants.SPACE_SM - 2
  // Flat lists can keep their outer gaps while spacing their own sections.
  @Param contentBoundarySpacing: number = 0
  @Param rowCache?: CacheCountInfo = undefined
  @Param retainLayoutRows: boolean = false
  @Param horizontalPadding: number = ThemeConstants.SPACE_MD
  @Param topPadding: number = 0
  // Unlike ordinary topPadding, this is the total content boundary of a
  // pinned title-bar bottomBuilder. The leading List.space is part of it.
  @Param pinnedOverlayHeight: number = 0
  @Param bottomPadding: number = ThemeConstants.SPACE_XL
  @Param stickyHeaders: boolean = false
  // Number of real content rows, excluding this scaffold's two reserve rows.
  @Param itemCount: number = 0
  @Param normalizeContentIndexes: boolean = false
  @Param floatingTabTailPadding: number = 0
  @Param includeKeyboardPadding: boolean = true
  @Param reserveTitleBar: boolean = true
  // Embedded modal content already receives its safe area from its scaffold.
  @Param reserveSystemSafeArea: boolean = true
  @Param surfaceColor: ResourceColor = ThemeConstants.BG_SUB
  @Param indicatorTop: number = -1
  // Keep the caller's scroll gate separate from PullRefresh's short-lived
  // gesture gate. Browse has no external owner and therefore uses the default.
  @Param scrollEnabled: boolean = true
  @Param inertialSpring: boolean = false
  @Param backToTop: boolean = true
  @Event onRefresh?: () => Promise<void>
  @Event onBottomRefresh?: () => Promise<void>
  @Event canStartBottomRefresh?: () => boolean
  @Event onReachEnd?: () => void
  @Event onScrollIndex?: (start: number, end: number, center: number) => void
  @Event onDidScroll?: (offset: number, state: ScrollState) => void
  @Event onUserScroll?: () => void
  @Event onScrollEnableChange?: (enabled: boolean) => void
  @Event onContentWidth?: (contentWidth: number) => void
  @Event onListAreaChange?: (area: Area) => void
  private readonly listModifier = new ListModifier()
  private viewportRows: number = 1

  private layoutRows(): ListModifier {
    // A change of row height can move a whole group out of the viewport.
    // Keep the adjacent measured range paintable only during that change.
    const modifier = new ListModifier()
    modifier.cachedCount(this.viewportRows, true)
    return modifier
  }

  aboutToAppear(): void {
    const cache = this.rowCache
    if (cache !== undefined) this.listModifier.cachedCount(cache, false)
  }

  build() {
    Stack() {
      PullRefresh({
      scroller: this.scroller,
      controller: this.controller,
      onPullStart: (): void => { dismissInputOnDrag(this.getUIContext(), this.titleSearch) },
      indicatorTop: this.resolvedIndicatorTop(),
      bottomIndicatorBottom: (this.reserveSystemSafeArea ? this.safeArea.bottomAvoidHeight : 0) + this.bottomPadding + this.floatingTabTailPadding + this.keyboardPadding(),
      onRefresh: async () => {
        if (this.onRefresh) {
          await this.onRefresh()
        }
      },
      onBottomRefresh: async () => {
        if (this.onBottomRefresh) {
          await this.onBottomRefresh()
        }
      },
      canStartBottomRefresh: () => {
        if (this.canStartBottomRefresh) {
          return this.canStartBottomRefresh()
        }
        return false
      },
      onScrollEnableChange: (enabled: boolean) => {
        this.pullScrollEnabled = enabled
        if (this.onScrollEnableChange) {
          this.onScrollEnableChange(enabled)
        }
      },
    }) {
      if (this.languageState.effectiveLocale.length >= 0) {
        List({ space: this.listSpace, scroller: this.scroller }) {
          ListItem() {
            Column() {
              Blank().height(
                (this.reserveSystemSafeArea ? this.safeArea.topAvoidHeight : 0) +
                  this.titleBarPadding() +
                  this.topPadding +
                  this.contentBoundarySpacing +
                  this.pinnedOverlayReserve(),
              )
            }
            .width('100%')
          }
          .clip(false)

          this.content()

          ListItem() {
            Column() {
              Blank().height(
                (this.reserveSystemSafeArea ? this.safeArea.bottomAvoidHeight : 0) +
                  this.bottomPadding +
                  this.contentBoundarySpacing +
                  this.floatingTabTailPadding +
                  this.keyboardPadding(),
              )
            }
            .width('100%')
          }
          .onAppear(() => {
            this.maybeLoadOnTailAppear()
          })
        }
        .attributeModifier(this.retainLayoutRows ? this.layoutRows() : this.listModifier)
        .onWillStartDragging((): void => { dismissInputOnDrag(this.getUIContext(), this.titleSearch) })
        .enableScrollInteraction(this.scrollEnabled && this.pullScrollEnabled)
        .maintainVisibleContentPosition(true)
        .backToTop(this.backToTop)
        .sticky(this.stickyHeaders ? StickyStyle.Header : StickyStyle.None)
        .scrollBar(BarState.Off)
        .width('100%')
        .height('100%')
        .padding(this.contentPadding())
        .clip(false)
        .edgeEffect(this.inertialSpring && this.controller.nativeSpringEnabled ? EdgeEffect.Spring : EdgeEffect.None, {
          alwaysEnabled: this.inertialSpring,
        })
        .onWillScroll((_scrollOffset: number, _scrollState: ScrollState, source: ScrollSource) => {
          if (this.onUserScroll && isUserScrollSource(source)) {
            this.onUserScroll()
          }
        })
        .onDidScroll((_scrollOffset: number, scrollState: ScrollState) => {
          if (this.onDidScroll) {
            this.onDidScroll(this.scroller.currentOffset().yOffset, scrollState)
          }
        })
        .onScrollIndex((start: number, end: number, center: number) => {
          if (!this.retainLayoutRows) this.viewportRows = Math.max(1, end - start + 1)
          const adjustedStart = this.normalizeContentIndexes ? this.contentIndex(start) : start
          const adjustedEnd = this.normalizeContentIndexes ? this.contentIndex(end) : end
          const adjustedCenter = this.normalizeContentIndexes ? this.contentIndex(center) : center
          if (this.onScrollIndex) {
            this.onScrollIndex(adjustedStart, adjustedEnd, adjustedCenter)
          }
          if (this.onDidScroll) {
            this.onDidScroll(this.scroller.currentOffset().yOffset, ScrollState.Scroll)
          }
        })
        .onReachEnd(() => {
          if (this.onReachEnd) {
            this.onReachEnd()
          }
        })
        .onAreaChange((_oldValue: Area, newValue: Area) => {
          this.listViewport = viewportFromArea(newValue)
          if (this.onListAreaChange) {
            this.onListAreaChange(newValue)
          }
          if (this.onContentWidth) {
            const padding = this.contentPadding()
            const contentWidth = Number(newValue.width) - padding.left - padding.right
            this.onContentWidth(contentWidth > 0 ? contentWidth : 0)
          }
        })
      }
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.surfaceColor)
  }

  private contentPadding(): ContentSidePadding {
    if (!this.reserveSystemSafeArea && this.listViewport === undefined) {
      return { left: this.horizontalPadding, right: this.horizontalPadding }
    }
    return this.safeArea.sidePadding(this.horizontalPadding, this.listViewport, true, this.floatingTabTailPadding)
  }

  private keyboardPadding(): number {
    if (!this.includeKeyboardPadding) {
      return 0
    }
    return Math.max(0, this.safeArea.keyboardHeight)
  }

  private titleBarPadding(): number {
    return this.reserveTitleBar ? ThemeConstants.TITLE_BAR_HEIGHT : 0
  }

  private pinnedOverlayReserve(): number {
    if (this.pinnedOverlayHeight <= 0) {
      return 0
    }
    return Math.max(0, this.pinnedOverlayHeight - this.listSpace - this.contentBoundarySpacing)
  }

  private resolvedIndicatorTop(): number {
    if (this.indicatorTop >= 0) {
      return this.indicatorTop
    }
    return (this.reserveSystemSafeArea ? this.safeArea.topAvoidHeight : 0) +
      (this.reserveTitleBar ? ThemeConstants.TITLE_BAR_HEIGHT / 2 : 0) +
      this.topPadding +
      this.pinnedOverlayHeight
  }

  private contentIndex(rawIndex: number): number {
    const index = rawIndex - 1
    if (index < 0) {
      return 0
    }
    if (this.itemCount > 0 && index >= this.itemCount) {
      return this.itemCount - 1
    }
    return index
  }

  private maybeLoadOnTailAppear(): void {
    if (this.canStartBottomRefresh && !this.canStartBottomRefresh()) {
      return
    }
    if (this.onReachEnd) {
      this.onReachEnd()
    }
  }
}
