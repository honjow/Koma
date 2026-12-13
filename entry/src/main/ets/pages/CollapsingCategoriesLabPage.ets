import { Chip, ChipSize, ColorMetrics, curves, LengthMetrics, uiMaterial } from '@kit.ArkUI'
import { deviceInfo } from '@kit.BasicServicesKit'
import { BlurStrategy, HdsNavigation, HdsNavigationBackButtonItemOptions, HdsNavigationMenuItemOptions,
  HdsNavigationTitleBarOptions, HdsNavigationTitleBarStyle, HdsNavigationTitleMode, hdsMaterial,
  ScrollEffectType } from '@kit.UIDesignKit'
import { categoryRailInset, INITIAL_CATEGORY_RAIL_INSET } from '../components/ui/CategoryRailInset'
import { KomaModalScaffold } from '../components/KomaModalScaffold'
import { KomaMenuController, komaTitleMoreIcon } from '../components/ui/KomaMenuController'
import { AppStrings } from '../i18n/AppStrings'
import { komaSheetOptions } from '../theme/KomaPopupOptions'
import { ThemeConstants } from '../theme/ThemeConstants'
import { componentColor } from '../theme/OptionalColor'

const HEADER_HEIGHT = 56
const LAB_HEADER_ID = 'collapse-lab-title'
const LAB_BACK_ID = 'collapse-lab-back'
const PAGE_INSET = 16
const HERO_HEIGHT = 224
const HERO_GAP = 12
const HERO_ITEM_GAP = 8
const HERO_MAX_CARD_WIDTH = 560
const PILL_GAP = 8
const PILL_SHADOW_ROOM = 24
const PILL_SHADOW_LEFT_ROOM = 12
const PILL_PAINT_HEIGHT = HEADER_HEIGHT + PILL_SHADOW_ROOM
const WHITE_PILL_TEXT = '#181A18'
const SEARCH_RESERVE = 56
const PILL_EDGE_FADE_LENGTH = 34
const TITLE_FADE_DISTANCE = 46
const TITLE_FADE_END = 10
const HERO_EXIT_DISTANCE = 46
const DOCK_OFFSET = HEADER_HEIGHT + HERO_HEIGHT + HERO_GAP * 2
const DOCK_DURATION = 260
const PULL_BACK_THRESHOLD = 20
const PULL_BACK_SETTLE_DURATION = 160
const TITLE_ACTIONS_HANDOFF = 40
const DOCKED_SEARCH_FADE_DISTANCE = 22
const TITLE_ACTIONS_WIDTH = 192
const DOCKED_SEARCH_HIT_START = TITLE_ACTIONS_WIDTH - SEARCH_RESERVE
const TITLE_ACTIONS_SLIDE = 36
const DOCKED_SEARCH_SLIDE = 8
const CATEGORY_DURATION = 240
const FEED_SECTION_GAP = 16
const FEED_ROW_GAP = 4
const FEED_ROW_HEIGHT = 78
const FEED_TITLE_HEIGHT = 32
const FEED_TOP = 14
const FEED_BOTTOM = 24
const STORIES_PER_SECTION = 3

interface LabStory {
  title: string
  summary: string
  color: string
  symbol: Resource
}

const CATEGORIES: string[] = ['精选', '分类', '最近新作', '短篇合集', '正在连载', '完结作品', '编辑推荐']
const STORIES: LabStory[] = [
  { title: '山间来信', summary: '山谷小镇收到一封没有署名的信', color: '#286675', symbol: $r('sys.symbol.envelope') },
  { title: '潮汐图书馆', summary: '退潮以后，旧书馆才会开门', color: '#475890', symbol: $r('sys.symbol.book') },
  { title: '夜班列车', summary: '开往城市尽头的最后一班车', color: '#6C4C7D', symbol: $r('sys.symbol.moon') },
  { title: '果园日记', summary: '待果子成熟，夏天就要结束', color: '#4C7344', symbol: $r('sys.symbol.leaf') },
  { title: '雨停之前', summary: '在屋檐下等一场突然来的雨', color: '#486B8C', symbol: $r('sys.symbol.cloud') },
  { title: '望远镜', summary: '两位观星者交换今晚的记录', color: '#823E57', symbol: $r('sys.symbol.eye_viewfinder') },
]
const HERO_STORIES = STORIES.slice(0, 3)
const HERO_MAX_STRIP_WIDTH = 2 * PAGE_INSET + HERO_STORIES.length * HERO_MAX_CARD_WIDTH +
  (HERO_STORIES.length - 1) * HERO_ITEM_GAP

function unit(value: number): number {
  return Math.max(0, Math.min(1, value))
}

@ComponentV2
export struct CollapsingCategoriesLabPage {
  @Param topInset: number = 0
  @Event onClose: () => void = () => {}
  @Local private railDrop: number = DOCK_OFFSET
  @Local private expandedActionsProgress: number = 1
  @Local private dockedSearchProgress: number = 0
  @Local private heroExitOffset: number = 0
  @Local private heroDisplayCount: number = 1
  @Local private titleOpacity: number = 1
  @Local private backReserve: number = INITIAL_CATEGORY_RAIL_INSET
  @Local private searchEdgeProgress: number = 0
  @Local private categoriesDocked: boolean = false
  @Local private category: number = 0
  @Local private sampleSheetShown: boolean = false
  @Local private showingUpdates: boolean = false
  @Local private query: string = ''
  private readonly bodyScroller: Scroller = new Scroller()
  private readonly categoryScroller: Scroller = new Scroller()
  private readonly categoryPager: SwiperController = new SwiperController()
  private readonly moreMenu: KomaMenuController = new KomaMenuController()
  private readonly expandedActions: HdsNavigationMenuItemOptions[] = [
    { content: { label: '搜索样本', icon: $r('sys.symbol.magnifyingglass'), componentId: 'collapse-lab-expanded-search',
      action: (): void => { this.openSearch(true) } } },
    { content: { label: '更新样本', icon: $r('sys.symbol.bell'), componentId: 'collapse-lab-updates',
      action: (): void => {
        if (this.expandedActionsProgress !== 1) return
        this.showingUpdates = true
        this.sampleSheetShown = true
      } } },
    { content: { label: AppStrings.get('common_more_actions'), icon: komaTitleMoreIcon(), componentId: 'collapse-lab-more',
      action: (): void => { this.openMore() } } },
  ]
  private readonly dockedActions: HdsNavigationMenuItemOptions[] = [
    { content: { label: '搜索样本', icon: $r('sys.symbol.magnifyingglass'), componentId: 'collapse-lab-search',
      action: (): void => { this.openSearch(false) } } },
  ]
  private readonly normalChipMaterial = this.chipMaterial(false)
  private readonly selectedChipMaterial = this.chipMaterial(true)
  private readonly emptyChipMaterial = this.resolveEmptyChipMaterial()
  private readonly pillWidths: Map<number, number> = new Map<number, number>()
  private pillViewportWidth: number = 0
  private centerAfterDock: boolean = false
  private feedOffset: number = 0
  private pullBackDrop: number = 0
  private draggingRail: boolean = false
  private lastPillDragOffset: number = 0
  private readonly sections: string[] = ['新上架', '本周推荐', '读者收藏', '发现更多']

  private scrollChanged(state: ScrollState): void {
    // The signed offset also keeps the rail with the carousel during the
    // native spring at the top edge.
    const offset = this.bodyScroller.offset()?.yOffset ?? 0
    const delta = offset - this.feedOffset
    const wasPastDock = this.feedOffset >= DOCK_OFFSET
    this.feedOffset = offset

    // A reverse drag can uncover one title row at any depth. The carousel
    // still belongs to the feed, which retakes the rail as it returns to it.
    if (offset <= DOCK_OFFSET - HEADER_HEIGHT) {
      this.pullBackDrop = 0
    } else if (wasPastDock || this.pullBackDrop > 0) {
      if (delta > 0 || (delta < 0 && (state === ScrollState.Scroll || this.draggingRail))) {
        this.pullBackDrop = Math.max(0, Math.min(HEADER_HEIGHT, this.pullBackDrop - delta))
      }
    }
    const docked = offset >= DOCK_OFFSET
    if (this.categoriesDocked !== docked) this.categoriesDocked = docked
    // At docking, the carousel would still extend into the system status area.
    // Move only the carousel clear during the final approach; its slot and the
    // full-screen viewport stay intact, including when the user scrolls back.
    const exitProgress = unit((offset - DOCK_OFFSET + HERO_EXIT_DISTANCE) / HERO_EXIT_DISTANCE)
    const heroExitOffset = -Math.max(0, this.topInset - HERO_GAP) * exitProgress * exitProgress
    if (this.heroExitOffset !== heroExitOffset) this.heroExitOffset = heroExitOffset
    this.updateRailDrop()
  }

  private updateRailDrop(): void {
    const drop = Math.max(DOCK_OFFSET - this.feedOffset, this.pullBackDrop)
    if (this.railDrop !== drop) this.railDrop = drop
    const titleOpacity = unit((drop - TITLE_FADE_END) / (TITLE_FADE_DISTANCE - TITLE_FADE_END))
    if (this.titleOpacity !== titleOpacity) this.titleOpacity = titleOpacity
    const edge = unit((TITLE_FADE_DISTANCE - drop) / TITLE_FADE_DISTANCE)
    if (this.searchEdgeProgress !== edge) this.searchEdgeProgress = edge
    // The full menu retracts before the chips enter its row. The rail then
    // crosses the same fading edge beside the single search control as before.
    const expandedActions = unit((drop - TITLE_ACTIONS_HANDOFF) / (HEADER_HEIGHT - TITLE_ACTIONS_HANDOFF))
    if (this.expandedActionsProgress !== expandedActions) {
      if (this.expandedActionsProgress === 1) this.moreMenu.close()
      this.expandedActionsProgress = expandedActions
    }
    const dockedSearch = unit((TITLE_ACTIONS_HANDOFF - drop) / DOCKED_SEARCH_FADE_DISTANCE)
    if (this.dockedSearchProgress !== dockedSearch) this.dockedSearchProgress = dockedSearch
  }

  private settlePullBack(): void {
    if (this.pullBackDrop === 0 || this.draggingRail) return
    const target = !this.centerAfterDock && this.pullBackDrop >= PULL_BACK_THRESHOLD ? HEADER_HEIGHT : 0
    if (target === this.pullBackDrop) return
    this.getUIContext().animateTo({ duration: PULL_BACK_SETTLE_DURATION, curve: Curve.EaseOut }, (): void => {
      this.pullBackDrop = target
      this.updateRailDrop()
    })
  }

  private chooseCategory(index: number): void {
    if (this.category !== index) {
      this.selectCategory(index)
      this.categoryPager.changeIndex(index, true)
    } else {
      this.dockCategories()
    }
  }

  private selectCategory(index: number): void {
    if (this.category === index) return
    // Move the existing rail separately from the selection animation so a
    // position correction never changes the color transition.
    this.getUIContext().animateTo({ duration: CATEGORY_DURATION, curve: Curve.EaseOut }, (): void => {
      this.category = index
    })
    this.centerCategory()
  }

  private categoryChanged(index: number): void {
    this.selectCategory(index)
    this.dockCategories()
  }

  private centerCategory(): void {
    const visibleWidth = this.pillViewportWidth - this.pillLeftRoom()
    if (visibleWidth <= 0) return
    let center = PAGE_INSET * (1 - this.searchEdgeProgress)
    for (let index = 0; index <= this.category; index++) {
      const width = this.pillWidths.get(index)
      if (width === undefined || width <= 0) return
      center += index === this.category ? width / 2 : width + PILL_GAP
    }
    this.categoryScroller.scrollTo({
      xOffset: Math.max(0, center - visibleWidth / 2),
      yOffset: 0,
      animation: { duration: CATEGORY_DURATION, curve: Curve.EaseOut },
    })
  }

  private dockCategories(): void {
    if ((this.bodyScroller.offset()?.yOffset ?? 0) < DOCK_OFFSET) {
      this.centerAfterDock = true
      this.bodyScroller.scrollTo({
        xOffset: 0,
        yOffset: DOCK_OFFSET,
        animation: { duration: DOCK_DURATION, curve: curves.cubicBezierCurve(0.24, 0.70, 0.32, 1) },
      })
    }
  }

  private chipMaterial(selected: boolean): uiMaterial.ImmersiveMaterial | undefined {
    if (deviceInfo.apiAvailable('26.0.0')) {
      if (uiMaterial.isImmersiveMaterialSupported()) {
        return new uiMaterial.ImmersiveMaterial({
          style: uiMaterial.ImmersiveStyle.THIN,
          materialColor: selected ? this.themedColor(ThemeConstants.BRAND_PRIMARY, 1) : undefined,
          colorInvert: !selected,
          applyShadow: !selected,
          interactive: true,
        })
      }
    }
    return undefined
  }

  private resolveEmptyChipMaterial(): uiMaterial.Material | undefined {
    if (deviceInfo.apiAvailable('26.0.0')) return uiMaterial.Material.empty
    return undefined
  }

  private chipTitleOptions(): NavigationTitleOptions {
    if (deviceInfo.apiAvailable('26.0.0')) {
      return { backgroundColor: Color.Transparent, systemMaterial: uiMaterial.Material.empty }
    }
    return {
      backgroundColor: Color.Transparent,
      systemMaterial: undefined,
    }
  }

  private pillLeftRoom(): number {
    // Start the rail fade just inside the native back button's inner edge.
    // The same inset is added to the content so the first chip stays put.
    return this.categoriesDocked ? PILL_SHADOW_LEFT_ROOM * this.searchEdgeProgress : 0
  }

  private themedColor(value: ResourceColor, alpha: number): string {
    const color = componentColor(value, this.getUIContext())
    return ColorMetrics.rgba(color.red, color.green, color.blue, alpha).color
  }

  private openSearch(expanded: boolean): void {
    if (this.actionsProgress(expanded) !== 1) return
    this.query = ''
    this.showingUpdates = false
    this.sampleSheetShown = true
  }

  private openMore(): void {
    if (this.expandedActionsProgress !== 1) return
    this.moreMenu.open(this.getUIContext(), 'collapse-lab-more', () => [{ id: 'lab-tools', items: [
      { label: '排序（样本）', isEnabled: false, action: (): void => {} },
      { label: '筛选（样本）', isEnabled: false, action: (): void => {} },
    ] }], (): void => {})
  }

  aboutToDisappear(): void {
    this.moreMenu.close()
  }

  private titleBarOptions(): HdsNavigationTitleBarOptions {
    const style: HdsNavigationTitleBarStyle = {
      contentStyle: {
        titleStyle: { mainTitleColor: this.themedColor(ThemeConstants.TEXT_PRIMARY, this.titleOpacity) },
      },
    }
    return {
      avoidLayoutSafeArea: true,
      enableComponentSafeArea: false,
      content: {
        title: { mainTitle: '书目', mainTitleId: 'collapse-lab-title' },
        backIcon: this.backButtonOptions(),
        menu: { value: [], maxCount: 0 },
      },
      style: {
        blurStrategy: BlurStrategy.ENABLE,
        systemMaterialEffect: {
          materialType: hdsMaterial.MaterialType.ADAPTIVE,
          materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE,
        },
        scrollEffectOpts: { enableScrollEffect: true, scrollEffectType: ScrollEffectType.GRADIENT_BLUR },
        originalStyle: style,
        scrollEffectStyle: style,
      },
    }
  }

  private backButtonOptions(): HdsNavigationBackButtonItemOptions {
    return { componentId: LAB_BACK_ID, label: AppStrings.get('common_back'), action: (): void => { this.onClose() } }
  }

  private actionsProgress(expanded: boolean): number {
    return expanded ? this.expandedActionsProgress : this.dockedSearchProgress
  }

  @Builder
  private NativeTitleActions(expanded: boolean) {
    // HDS still draws and handles the buttons. Only this menu-only layer is
    // transformed; the actual title bar keeps its blur and native back button.
    Stack() {
      HdsNavigation() {}
        .width('100%')
        .height('100%')
        .mode(NavigationMode.Stack)
        .titleMode(HdsNavigationTitleMode.MINI)
        .hideBackButton(true)
        .titleBar({
          avoidLayoutSafeArea: true,
          enableComponentSafeArea: false,
          content: { title: { mainTitle: '' }, menu: { value: expanded ? this.expandedActions : this.dockedActions,
            maxCount: expanded ? this.expandedActions.length : this.dockedActions.length } },
          style: {
            blurStrategy: BlurStrategy.DISABLE,
            systemMaterialEffect: {
              materialType: hdsMaterial.MaterialType.ADAPTIVE,
              materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE,
            },
            originalStyle: { backgroundStyle: { backgroundColor: Color.Transparent } },
          },
        })
        .backgroundColor(Color.Transparent)
        .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP])
    }
    // Keep the native shadow paint bounds clear of the button's edges.
    // SEARCH_RESERVE only bounds the docked rail and the search hit region.
    .width(TITLE_ACTIONS_WIDTH)
    .height(this.topInset + PILL_PAINT_HEIGHT)
    .position({ right: 0, top: 0 })
    .responseRegion({ x: expanded ? 0 : DOCKED_SEARCH_HIT_START, y: this.topInset,
      width: expanded ? TITLE_ACTIONS_WIDTH : SEARCH_RESERVE, height: HEADER_HEIGHT })
    .hitTestBehavior(this.actionsProgress(expanded) === 1 ? HitTestMode.Default : HitTestMode.None)
    .onTouchIntercept((event: TouchEvent): HitTestMode => {
      const point = event.touches[0]
      if (this.actionsProgress(expanded) !== 1 ||
        (!expanded && point !== undefined && point.x < DOCKED_SEARCH_HIT_START)) return HitTestMode.None
      return HitTestMode.Default
    })
    .accessibilityLevel(this.actionsProgress(expanded) === 1 ? 'auto' : 'no-hide-descendants')
    .visibility(this.actionsProgress(expanded) > 0 ? Visibility.Visible : Visibility.Hidden)
    .translate({ x: (expanded ? TITLE_ACTIONS_SLIDE : DOCKED_SEARCH_SLIDE) * (1 - this.actionsProgress(expanded)) })
    .scale({ x: 0.86 + 0.14 * this.actionsProgress(expanded), y: 0.86 + 0.14 * this.actionsProgress(expanded),
      centerX: '100%', centerY: this.topInset + HEADER_HEIGHT / 2 })
    .opacity(this.actionsProgress(expanded))
  }

  private storiesFor(category: number, section: number): LabStory[] {
    const offset = (category + section) % STORIES.length
    return STORIES.slice(offset).concat(STORIES.slice(0, offset)).slice(0, STORIES_PER_SECTION)
  }

  private updateHeroDisplayCount(viewportWidth: number): void {
    const cardSpace = Math.max(0, viewportWidth - 2 * PAGE_INSET)
    const needed = Math.ceil((cardSpace + HERO_ITEM_GAP) / (HERO_MAX_CARD_WIDTH + HERO_ITEM_GAP))
    const count = Math.min(HERO_STORIES.length, Math.max(1, needed))
    if (this.heroDisplayCount !== count) this.heroDisplayCount = count
  }

  @Builder
  private Carousel() {
    Swiper() {
      ForEach(HERO_STORIES, (story: LabStory) => {
        Stack({ alignContent: Alignment.BottomStart }) {
          SymbolGlyph(story.symbol)
            .fontSize(122)
            .fontColor(['#55FFFFFF'])
            .position({ x: '52%', y: 16 })
            .hitTestBehavior(HitTestMode.None)
          Column({ space: 7 }) {
            Text(story.title).fontSize(29).fontWeight(FontWeight.Bold).fontColor(Color.White)
            Text(story.summary).fontSize(14).fontColor('#EEFFFFFF')
          }.alignItems(HorizontalAlign.Start).padding(22)
        }
        .height(HERO_HEIGHT)
        .linearGradient({ angle: 145, colors: [[story.color, 0], ['#17232E', 1]] })
        .borderRadius(18)
        .clip(true)
        .renderGroup(true)
      }, (story: LabStory) => story.title)
    }
    .id('collapse-lab-carousel')
    .width('100%')
    .constraintSize({ maxWidth: HERO_MAX_STRIP_WIDTH })
    .height(HERO_HEIGHT)
    .displayCount(this.heroDisplayCount)
    .indicator(false)
    .loop(false)
    .itemSpace(HERO_ITEM_GAP)
    // Swiper adds the item gap next to each margin. The settled card
    // aligns with the feed, leaving the remaining eight vp as edge previews.
    .prevMargin(PAGE_INSET - HERO_ITEM_GAP)
    .nextMargin(PAGE_INSET - HERO_ITEM_GAP)
    .margin({ top: HERO_GAP, bottom: HERO_GAP })
    .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
      this.updateHeroDisplayCount(Number(size.width))
    })
  }

  @Builder
  private StoryRow(story: LabStory) {
    Row({ space: 12 }) {
      Stack() {
        SymbolGlyph(story.symbol).fontSize(23).fontColor([Color.White])
      }
      .width(52)
      .height(60)
      .borderRadius(12)
      .backgroundColor(story.color)
      Column({ space: 5 }) {
        Text(story.title).fontSize(17).fontWeight(FontWeight.Medium).fontColor(ThemeConstants.TEXT_PRIMARY)
        Text(story.summary).fontSize(13).fontColor(ThemeConstants.TEXT_SECONDARY).maxLines(1)
      }.alignItems(HorizontalAlign.Start).layoutWeight(1)
    }.width('100%').height(FEED_ROW_HEIGHT)
  }

  @Builder
  private Feed(category: number) {
    Column({ space: FEED_SECTION_GAP }) {
      ForEach(this.sections, (section: string, index: number) => {
        Column({ space: FEED_ROW_GAP }) {
          Text(index === 0 && category !== 0 ? CATEGORIES[category] : section)
            .fontSize(21)
            .fontWeight(FontWeight.Bold)
            .fontColor(ThemeConstants.TEXT_PRIMARY)
            .width('100%')
            .height(FEED_TITLE_HEIGHT)
          ForEach(this.storiesFor(category, index), (story: LabStory) => {
            this.StoryRow(story)
          }, (story: LabStory) => story.title)
        }.width('100%')
      }, (section: string) => section)
    }.width('100%').padding({ left: PAGE_INSET, right: PAGE_INSET, top: FEED_TOP, bottom: FEED_BOTTOM })
  }

  @Builder
  private CategoryPages() {
    Swiper(this.categoryPager) {
      ForEach(CATEGORIES, (_label: string, index: number) => {
        this.Feed(index)
      }, (label: string) => label)
    }
    .id('collapse-lab-category-pages')
    .height(FEED_TOP + FEED_BOTTOM +
      this.sections.length * (FEED_TITLE_HEIGHT + STORIES_PER_SECTION * (FEED_ROW_HEIGHT + FEED_ROW_GAP)) +
      (this.sections.length - 1) * FEED_SECTION_GAP)
    .width('100%')
    .indicator(false)
    .loop(false)
    .duration(CATEGORY_DURATION)
    .onChange((index: number): void => { this.categoryChanged(index) })
  }

  @Builder
  private CategoryChip(index: number) {
    Row() {
      Chip({
        size: ChipSize.NORMAL,
        label: { text: CATEGORIES[index], fontColor: this.categoriesDocked ? undefined : WHITE_PILL_TEXT },
        allowClose: false,
        activated: this.category === index,
        backgroundColor: this.categoriesDocked ?
          (this.normalChipMaterial === undefined ? undefined : Color.Transparent) : Color.White,
        activatedBackgroundColor: this.selectedChipMaterial === undefined ? ThemeConstants.BRAND_PRIMARY :
          Color.Transparent,
        backgroundSystemMaterial: this.categoriesDocked ? this.normalChipMaterial : this.emptyChipMaterial,
        activatedBackgroundSystemMaterial: this.selectedChipMaterial,
        onClicked: (): void => { this.chooseCategory(index) },
      })
    }
    .height(HEADER_HEIGHT)
    .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
      this.pillWidths.set(index, Number(size.width))
    })
  }

  @Builder
  private PillRow() {
    Scroll(this.categoryScroller) {
      Row({ space: PILL_GAP }) {
        ForEach(CATEGORIES, (_label: string, index: number) => {
          this.CategoryChip(index)
        }, (label: string) => label)
      }
      .height(HEADER_HEIGHT)
      .padding({
        left: PAGE_INSET * (1 - this.searchEdgeProgress) + this.pillLeftRoom(),
        right: PILL_EDGE_FADE_LENGTH,
      })
    }
    .id('collapse-lab-categories')
    .width('100%')
    .height(PILL_PAINT_HEIGHT)
    .align(Alignment.TopStart)
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .fadingEdge(this.searchEdgeProgress > 0, {
      fadingEdgeLength: LengthMetrics.vp(PILL_EDGE_FADE_LENGTH * this.searchEdgeProgress),
    })
    .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
      const width = Number(size.width)
      if (this.pillViewportWidth !== width) this.pillViewportWidth = width
    })
    .parallelGesture(
      PanGesture({ direction: PanDirection.Vertical })
        .onActionStart((): void => {
          this.draggingRail = true
          this.lastPillDragOffset = 0
        })
        .onActionUpdate((event: GestureEvent): void => {
          if (Math.abs(event.offsetY) <= Math.abs(event.offsetX)) return
          this.bodyScroller.scrollBy(0, this.lastPillDragOffset - event.offsetY)
          this.lastPillDragOffset = event.offsetY
        })
        .onActionEnd((): void => {
          this.draggingRail = false
          this.settlePullBack()
        })
        .onActionCancel((): void => {
          this.draggingRail = false
          this.settlePullBack()
        })
    )
  }

  @Builder
  private PillRail() {
    Stack({ alignContent: Alignment.TopStart }) {
      // Keep the native title scope that provides the chip material.
      Navigation() {}
        .title({ builder: this.PillRow, height: PILL_PAINT_HEIGHT }, this.chipTitleOptions())
        .mode(NavigationMode.Stack)
        .hideBackButton(true)
        .hideToolBar(true)
        .titleMode(NavigationTitleMode.Mini)
        .width('100%')
        .height(PILL_PAINT_HEIGHT)
        .backgroundColor(Color.Transparent)
    }
    .width(`calc(100% - ${(this.backReserve + SEARCH_RESERVE) * this.searchEdgeProgress - this.pillLeftRoom()}vp)`)
    .height(PILL_PAINT_HEIGHT)
    .clip(true)
    .responseRegion({ x: this.pillLeftRoom(), y: 0, width: '100%', height: HEADER_HEIGHT })
    .onTouchIntercept((event: TouchEvent): HitTestMode => {
      const point = event.touches[0]
      if (point !== undefined &&
        (point.x < this.pillLeftRoom() || point.x >= this.pillViewportWidth ||
          point.y < 0 || point.y >= HEADER_HEIGHT)) {
        return HitTestMode.None
      }
      return HitTestMode.Default
    })
    .margin({ left: this.backReserve * this.searchEdgeProgress - this.pillLeftRoom() })
    .translate({ y: this.topInset + this.railDrop })
  }

  @Builder
  private SampleSheet() {
    KomaModalScaffold({ title: this.showingUpdates ? '更新样本' : '搜索样本',
      onClose: (): void => { this.sampleSheetShown = false } }) {
      Column({ space: 12 }) {
        if (!this.showingUpdates) {
          TextInput({ text: this.query, placeholder: '输入作品名' })
            .id('collapse-lab-search-query')
            .width('100%')
            .onChange((value: string): void => { this.query = value })
        }
        ForEach(this.showingUpdates ? STORIES.slice(0, STORIES_PER_SECTION) :
          STORIES.filter((story: LabStory) => story.title.includes(this.query)), (story: LabStory) => {
          this.StoryRow(story)
        }, (story: LabStory) => story.title)
      }.width('100%')
    }
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      HdsNavigation() {
        Column() {
          Scroll(this.bodyScroller) {
            Column() {
              // This is the initial space for the native title row. It
              // scrolls with the feed; the viewport remains fullscreen.
              Blank().height(this.topInset + HEADER_HEIGHT)
              Stack({ alignContent: Alignment.TopStart }) {
                this.Carousel()
              }
              .width('100%')
              .height(HERO_HEIGHT + HERO_GAP * 2)
              .translate({ y: this.heroExitOffset })
              Blank().height(HEADER_HEIGHT).width('100%')
              this.CategoryPages()
            }.width('100%')
          }
          .id('collapse-lab-feed')
          .width('100%')
          .layoutWeight(1)
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
          .clip(false)
          .onDidScroll((_xOffset: number, _yOffset: number, state: ScrollState): void => { this.scrollChanged(state) })
          .onScrollStop((): void => {
            this.settlePullBack()
            if (!this.centerAfterDock) return
            this.centerAfterDock = false
            this.centerCategory()
          })
        }
        .width('100%')
        .height('100%')
      }
      .width('100%')
      .height('100%')
      .mode(NavigationMode.Stack)
      .titleMode(HdsNavigationTitleMode.MINI)
      .hideBackButton(false)
      .titleBar(this.titleBarOptions())
      .id(LAB_HEADER_ID)
      .onAreaChange((): void => {
        this.backReserve = categoryRailInset(this.getUIContext(), LAB_HEADER_ID, LAB_BACK_ID,
          PILL_GAP, this.backReserve)
      })
      .bindToScrollable([this.bodyScroller])
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP])
      // HDS otherwise uses the title color for system status text as well.
      .systemBarStyle(
        { statusBarContentColor: this.themedColor(ThemeConstants.TEXT_PRIMARY, 1) },
        { statusBarContentColor: this.themedColor(ThemeConstants.TEXT_PRIMARY, 1) }
      )
      this.NativeTitleActions(true)
      this.NativeTitleActions(false)
      this.PillRail()
    }
    .width('100%')
    .height('100%')
    .backgroundColor(ThemeConstants.BG_SUB)
    .bindSheet($$this.sampleSheetShown, this.SampleSheet, komaSheetOptions({ height: SheetSize.MEDIUM }))
  }
}
