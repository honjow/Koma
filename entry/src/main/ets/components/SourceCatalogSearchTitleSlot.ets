import { AppStrings } from '../i18n/AppStrings'
import { ThemeConstants } from '../theme/ThemeConstants'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { AnimatorResult } from '@kit.ArkUI'
import { SourceCatalogPageChrome } from '../state/SourceCatalogPageChrome'

// HDS shows two actions and overflow. Keep the same envelope for text menus so
// changing sections never moves the control under the user's finger.
const MENU_WIDTH: number = 3 * 40 + 2 * ThemeConstants.SPACE_SM
const BACK_WIDTH: number = 40 + ThemeConstants.SPACE_SM
// Reserve the menu's 8 vp gap at the outer field edge. The segment's own
// 4 vp material inset belongs inside the slot, never inside that gap.
const SLOT_PADDING: number = ThemeConstants.SPACE_MD

const SEARCH_HANDOFF_DURATION_MS: number = 200

/** Browse and source management crossfade their native controls in a single HDS stack. */
@ComponentV2
export struct SourceCatalogSearchTitleSlot {
  @Require @Param chrome: SourceCatalogPageChrome
  @Require @Param slotHeight: number
  @Require @Param labels: string[]
  @Param manager: boolean = false
  @Param managerTitle: string = ''
  @BuilderParam actions: () => void = this.emptyActions
  @Local private layout: LayoutSafeAreaState = connectLayoutSafeArea()
  private barWidth: number = 0
  @Local private slotWidth: number = 0
  @Local private slotY: number = ThemeConstants.TITLE_BAR_HEIGHT
  @BuilderParam segments: () => void
  @BuilderParam search: (shouldFocus: () => boolean) => void
  @Local private searchProgress: number = 0
  @Local private showSearch: boolean = false
  @Local private showSegments: boolean = true
  @Local private focusSearch: boolean = false
  private searchAnimator?: AnimatorResult

  aboutToAppear(): void {
    this.showSearch = this.chrome.searchExpanded
    this.showSegments = !this.chrome.searchExpanded
    this.searchProgress = this.chrome.searchExpanded ? 1 : 0
    this.focusSearch = this.chrome.searchExpanded
  }

  aboutToDisappear(): void {
    const animator = this.searchAnimator
    this.searchAnimator = undefined
    animator?.cancel()
  }

  @Monitor('chrome.searchExpanded')
  private updateSearchPresentation(): void {
    const expanded = this.chrome.searchExpanded
    this.showSearch = true
    this.showSegments = true
    this.focusSearch = false

    // Implicit animation jumps to the endpoint in this HDS slot. Drive both layers from the native animator.
    const dragRevision = this.chrome.search.dragRevision
    const end = expanded ? 1 : 0
    const previous = this.searchAnimator
    const animator = this.getUIContext().createAnimator({
      duration: SEARCH_HANDOFF_DURATION_MS, easing: 'ease-out', delay: 0, fill: 'forwards',
      direction: 'normal', iterations: 1, begin: this.searchProgress, end,
    })
    this.searchAnimator = animator
    previous?.cancel()
    animator.onFrame = (progress: number): void => {
      if (this.searchAnimator === animator) this.searchProgress = progress
    }
    animator.onFinish = (): void => {
      if (this.searchAnimator !== animator || this.chrome.searchExpanded !== expanded) return
      this.searchAnimator = undefined
      this.searchProgress = end
      this.showSearch = expanded
      this.showSegments = !expanded
      this.focusSearch = expanded && dragRevision === this.chrome.search.dragRevision
    }
    animator.play()
  }

  @Builder
  private emptyActions() {}

  @Monitor('labels', 'managerTitle', 'chrome.selecting', 'chrome.selectedSourceIds', 'chrome.tabs.iconMenuSlots', 'layout.topCutout')
  private refreshLayout(): void {
    if (this.barWidth > 0) this.place(this.barWidth)
  }

  private place(width: number): void {
    const ui = this.getUIContext()
    const measure = (text: string, size: number): number => ui.px2vp(Number(ui.getMeasureUtils().measureTextSize({
      textContent: text, fontSize: size, fontWeight: FontWeight.Medium
    }).width))
    const inset = width >= 800 ? ThemeConstants.SPACE_XXL : width >= 600 ? ThemeConstants.SPACE_XL : ThemeConstants.SPACE_LG
    const title = this.chrome.selecting ? AppStrings.format('source_pkg_selected_count', this.chrome.selectedSourceIds.size)
      : this.managerTitle || AppStrings.get('route_source_package_manager_title')
    // Reserve equal sides so the control stays centered even with asymmetric actions.
    const left = this.manager ? BACK_WIDTH + measure(title, 20) : measure(AppStrings.get('tab_browse'), 26)
    const actionLabel = this.manager ? 'source_pkg_index_url_heading' : 'route_source_package_manager_title'
    const slots = this.chrome.tabs?.iconMenuSlots ?? -1
    const right = slots > 0 ? slots * 40 + (slots - 1) * ThemeConstants.SPACE_SM :
      Math.max(MENU_WIDTH, measure(AppStrings.get(actionLabel), 16) + 2 * ThemeConstants.SPACE_LG)
    const cutout = Math.max(this.layout.topCutout.left, this.layout.topCutout.right)
    const available = width - 2 * (inset + Math.max(left, right) + ThemeConstants.SPACE_SM + cutout)
    // Native items share equal widths. Allow for the thumb inset, text padding and manager badges.
    const longest = Math.max(...this.labels.map((label: string): number => measure(label, ThemeConstants.FONT_SIZE_BODY)))
    const itemPadding = 2 * ThemeConstants.SPACE_MD + (this.manager && slots < 0 ? ThemeConstants.SPACE_LG : 0)
    const minimum = 4 * ThemeConstants.SPACE_XS + this.labels.length * (longest + itemPadding)
    const inline = available >= minimum
    const preferred = this.labels.length === 3 ? 408 : 320
    const target = inline ? Math.min(available, Math.max(minimum, preferred)) + 2 * SLOT_PADDING : width
    const initial = this.barWidth === 0
    this.barWidth = width
    // Only the spacer and list inset change rows. Keep the live segment/search node
    // in the title stack throughout rotation, including while the field owns focus.
    this.chrome.inlineSections = inline
    const update = (): void => {
      this.slotWidth = target
      this.slotY = inline ? (this.manager ? 0 : -ThemeConstants.SPACE_XS) : ThemeConstants.TITLE_BAR_HEIGHT
    }
    if (initial) update()
    else ui.animateTo({ duration: 320, curve: Curve.EaseInOut }, update)
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      this.actions()
      this.controls()
    }
    .width('100%')
    .height(ThemeConstants.TITLE_BAR_HEIGHT)
    .hitTestBehavior(HitTestMode.Transparent)
    .onAreaChange((_old: Area, area: Area): void => {
      const width = Number(area.width)
      if (width > 0 && width !== this.barWidth) this.place(width)
    })
  }

  @Builder
  private controls() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column() {
        this.segments()
      }
      .width('100%')
      .height('100%')
      .opacity(1 - this.searchProgress)
      .visibility(this.showSegments ? Visibility.Visible : Visibility.Hidden)
      .hitTestBehavior(this.chrome.searchExpanded ? HitTestMode.None : HitTestMode.Default)
      .accessibilityLevel(this.chrome.searchExpanded ? 'no-hide-descendants' : 'auto')

      if (this.showSearch) {
        Column() {
          // Read focus in the field builder after the fade, not as a snapshot when it mounts.
          this.search((): boolean => this.focusSearch)
        }
        .width('100%')
        .height('100%')
        // Browse has a bottom inset on its search field, management on its segments.
        // Align both with the 56 vp action row without changing either narrow layout.
        .translate({ y: this.chrome.inlineSections ? (this.manager ? -ThemeConstants.SPACE_XS : ThemeConstants.SPACE_XS) : 0 })
        // Fade at full size so the native material and its shadow are never clipped.
        .opacity(this.searchProgress)
        .hitTestBehavior(this.chrome.searchExpanded ? HitTestMode.Default : HitTestMode.None)
        .accessibilityLevel(this.chrome.searchExpanded ? 'auto' : 'no-hide-descendants')
      }
    }
    .width(this.slotWidth || '100%')
    .height(this.slotHeight)
    .translate({ y: this.slotY })
  }
}
