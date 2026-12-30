import { common } from '@kit.AbilityKit'
import { AppStrings } from '../i18n/AppStrings'
import { PageBookmark } from '../model/PageBookmark'
import { matchesBookmarkImage } from '../model/PageBookmarkFiles'
import { ThemeConstants } from '../theme/ThemeConstants'
import { komaContextMenuOptions } from '../theme/KomaPopupOptions'
import { KomaSelectionToolbar, KomaSelectionToolbarAction, SELECTION_TOOLBAR_CLEARANCE } from './ui/KomaSelectionToolbar'
import { controlFeedback, controlTransition } from './ui/KomaChangingText'

interface BookmarkRow {
  title: string
  pages: PageBookmark[]
}

@ComponentV2
export struct PageBookmarkGallery {
  @Param marks: PageBookmark[] = []
  @Param headerHeight: number = 0
  @Event openPage: (mark: PageBookmark) => void = () => {}
  @Param active: boolean = false
  @Event removePages: (marks: PageBookmark[]) => void = () => {}
  @Event scrolled: (pastTop: boolean) => void = () => {}
  @Local private selecting: boolean = false
  @Local private selected: Set<string> = new Set<string>()
  @Local private menuId: string = ''
  @Local private columns: number = 0
  private filesDir: string = ''

  aboutToAppear(): void {
    this.filesDir = (this.getUIContext().getHostContext() as common.UIAbilityContext).filesDir
  }

  // The reader hides this gallery to preserve its scroll position. A hidden
  // segment must not carry a menu or selection into the next visit.
  @Monitor('marks', 'active')
  private reconcileSelection(): void {
    if (!this.active || !this.marks.length) {
      this.menuId = ''
      this.selecting = false
      this.selected = new Set<string>()
      return
    }
    const ids = new Set(this.marks.map((mark: PageBookmark): string => mark.id))
    if (!ids.has(this.menuId)) this.menuId = ''
    if (this.selecting) {
      this.selected = new Set(Array.from(this.selected).filter((id: string): boolean => ids.has(id)))
    }
  }

  private select(ids: string[], enabled: boolean = true): void {
    if (!this.active) return
    this.getUIContext().animateTo(controlFeedback(), (): void => {
      this.selecting = enabled
      this.selected = new Set(ids)
    })
  }

  private current(mark: PageBookmark): boolean {
    return this.active && this.marks.some((item: PageBookmark): boolean =>
      item.id === mark.id && item.comicId === mark.comicId && item.updatedAt === mark.updatedAt)
  }

  private tap(mark: PageBookmark): void {
    if (!this.current(mark)) return
    if (!this.selecting) {
      this.openPage(mark)
      return
    }
    const next = new Set(this.selected)
    if (!next.delete(mark.id)) next.add(mark.id)
    this.select(Array.from(next))
  }

  @Computed
  private get actions(): KomaSelectionToolbarAction[] {
    const all = AppStrings.get(this.selected.size === this.marks.length ?
      'chapter_organize_unselect_all' : 'library_action_select_all')
    const remove = AppStrings.get('common_delete')
    const done = AppStrings.get('page_bookmark_done')
    return [
      { id: 'page-bookmark-all', label: all, accessibilityText: all, icon: $r('sys.symbol.checkmark_circle'),
        enabled: true, onClick: (): void => {
          if (this.selecting) this.select(this.selected.size === this.marks.length ? [] :
            this.marks.map((item: PageBookmark): string => item.id))
        } },
      { id: 'page-bookmark-delete', label: remove, accessibilityText: remove, icon: $r('sys.symbol.trash'),
        enabled: this.selected.size > 0, onClick: (): void => {
          if (this.active && this.selecting && this.selected.size > 0) {
            this.removePages(this.marks.filter((item: PageBookmark): boolean => this.selected.has(item.id)))
          }
        } },
      { id: 'page-bookmark-done', label: done, accessibilityText: done, icon: $r('sys.symbol.checkmark'),
        primary: true, enabled: true, onClick: (): void => { this.select([], false) } },
    ]
  }

  @Builder
  private PageMenu(mark: PageBookmark) {
    Menu() {
      MenuItem({ content: AppStrings.get('page_bookmark_jump') })
        .contentFontColor(ThemeConstants.TEXT_PRIMARY)
        .onClick((): void => {
          if (this.current(mark) && !this.selecting) this.openPage(mark)
        })
      MenuItem({ content: AppStrings.get('common_select') })
        .contentFontColor(ThemeConstants.TEXT_PRIMARY)
        .onClick((): void => {
          if (this.current(mark) && !this.selecting) this.select([mark.id])
        })
      MenuItem({ content: AppStrings.get('common_delete') })
        .contentFontColor(ThemeConstants.DANGER)
        .onClick((): void => {
          if (this.current(mark) && !this.selecting) this.removePages([mark])
        })
    }
  }

  @Computed
  private get rows(): BookmarkRow[] {
    if (this.columns < 1) return []
    const chapters = new Map<string, PageBookmark[]>()
    for (const mark of this.marks) {
      const group = chapters.get(mark.chapterId)
      if (group) group.push(mark)
      else chapters.set(mark.chapterId, [mark])
    }
    const rows: BookmarkRow[] = []
    chapters.forEach((group: PageBookmark[]): void => {
      group.sort((a: PageBookmark, b: PageBookmark): number => a.sourceIndex - b.sourceIndex)
      for (let i = 0; i < group.length; i += this.columns) {
        const title = group[0].chapterTitle || AppStrings.get('reader_control_chapter') + ' ' + (group[0].chapterIndex + 1)
        rows.push({ title: i === 0 ? title : '', pages: group.slice(i, i + this.columns) })
      }
    })
    return rows
  }

  @Builder
  private Tile(mark: PageBookmark) {
    Stack({ alignContent: Alignment.Center }) {
      SymbolGlyph($r('sys.symbol.bookmark')).fontSize(ThemeConstants.FONT_SIZE_H2)
        .fontColor([ThemeConstants.TEXT_TERTIARY])
      if (matchesBookmarkImage(mark.id, mark.thumbPath)) {
        Image('file://' + this.filesDir + '/' + mark.thumbPath)
          .interpolation(ImageInterpolation.Medium)
          .objectFit(ImageFit.Contain).width('100%').height('100%').draggable(false)
      }
      Column() {
        Row() {
          Blank()
          if (this.selecting) {
            SymbolGlyph(this.selected.has(mark.id) ? $r('sys.symbol.checkmark_circle_fill') : $r('sys.symbol.circle'))
              .fontSize(ThemeConstants.FONT_SIZE_H2)
              .fontColor([this.selected.has(mark.id) ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_SECONDARY])
              .backgroundColor(ThemeConstants.BG_PRIMARY).borderRadius(ThemeConstants.RADIUS_ROUND)
              .transition(controlTransition())
          }
        }.width('100%').height(ThemeConstants.ACTION_CHIP_HEIGHT)
        Blank()
        Text('P' + (mark.sourceIndex + 1)).fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontWeight(FontWeight.Medium).fontColor(ThemeConstants.TEXT_ON_BRAND)
          .backgroundColor(ThemeConstants.BOOKMARK_PAGE_BADGE_BG).borderRadius(ThemeConstants.RADIUS_CHIP)
          .padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM,
            top: ThemeConstants.SPACE_XS, bottom: ThemeConstants.SPACE_XS })
      }.width('100%').height('100%').padding(ThemeConstants.SPACE_XS).alignItems(HorizontalAlign.Start)
      // Paint inside the clipped tile so outer columns keep all four corners
      // without changing the image's bounds or intercepting taps.
      if (this.selected.has(mark.id)) {
        Column()
          .width('100%').height('100%')
          .border({ width: 2, color: ThemeConstants.BRAND_PRIMARY, radius: ThemeConstants.RADIUS_COVER })
          .hitTestBehavior(HitTestMode.None)
      }
    }.layoutWeight(1).aspectRatio(0.75).clip(true).borderRadius(ThemeConstants.RADIUS_COVER)
      .backgroundColor(ThemeConstants.COVER_PLACEHOLDER)
      .id('page-bookmark-' + mark.id)
      .accessibilityText('P' + (mark.sourceIndex + 1))
      .onClick((): void => { this.tap(mark) })
      .gesture(LongPressGesture().onAction((): void => {
        if (!this.selecting && this.current(mark)) this.menuId = mark.id
      }))
      .bindContextMenu(this.active && !this.selecting && this.menuId === mark.id, this.PageMenu(mark),
        komaContextMenuOptions({ onDisappear: (): void => {
          if (this.menuId === mark.id) this.menuId = ''
        } }))
  }

  @Builder
  private GalleryList() {
    List({ space: ThemeConstants.SPACE_MD }) {
      if (this.marks.length === 0) {
        ListItem() {
          Column({ space: ThemeConstants.SPACE_SM }) {
            Text($r('app.string.page_bookmark_empty')).fontWeight(FontWeight.Medium)
              .fontSize(ThemeConstants.FONT_SIZE_TITLE).fontColor(ThemeConstants.TEXT_PRIMARY)
            Text($r('app.string.page_bookmark_hint')).textAlign(TextAlign.Center)
              .fontSize(ThemeConstants.FONT_SIZE_BODY).fontColor(ThemeConstants.TEXT_SECONDARY)
          }.padding(ThemeConstants.SPACE_XL).width('100%')
        }
      } else {
        ForEach(this.rows, (row: BookmarkRow) => {
          ListItem() {
            Column({ space: ThemeConstants.SPACE_SM }) {
              if (row.title) {
                Text(row.title).fontWeight(FontWeight.Medium).fontSize(ThemeConstants.FONT_SIZE_BODY)
                  .fontColor(ThemeConstants.TEXT_PRIMARY).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              Row({ space: ThemeConstants.SPACE_SM }) {
                ForEach(row.pages, (mark: PageBookmark) => {
                  this.Tile(mark)
                }, (mark: PageBookmark): string => mark.id + (mark.thumbPath ?? ''))
                ForEach(new Array<number>(this.columns - row.pages.length).fill(0), (_: number, i: number) => {
                  Blank().layoutWeight(1)
                }, (_: number, i: number): string => i.toString())
              }.width('100%')
            }.width('100%').alignItems(HorizontalAlign.Start)
          }
        }, (row: BookmarkRow): string => row.title + JSON.stringify(row.pages.map((mark: PageBookmark): string =>
          mark.id + ':' + mark.sourceIndex + ':' + (mark.thumbPath ?? ''))))
      }
    }.width('100%').height('100%').contentStartOffset(this.headerHeight)
      .contentEndOffset(ThemeConstants.SPACE_XL + (this.selecting ? SELECTION_TOOLBAR_CLEARANCE : 0)).scrollBar(BarState.Off)
      .onAreaChange((_old: Area, area: Area): void => {
        const width = Number(area.width)
        if (width > 0) this.columns = Math.max(3, Math.floor((width + ThemeConstants.SPACE_SM) / 112))
      })
      .onScrollIndex((start: number): void => { this.scrolled(start > 0) })
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      this.GalleryList()
      if (this.active && this.selecting && this.marks.length > 0) {
        KomaSelectionToolbar({ actions: this.actions, sheetFeedback: true,
          countText: AppStrings.format('page_bookmarks_selected', this.selected.size),
          countValue: String(this.selected.size), countCaption: AppStrings.get('page_bookmarks_selected_caption') })
      }
    }.width('100%').height('100%')
  }
}
