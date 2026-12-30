import { common } from '@kit.AbilityKit'
import { AppStrings } from '../i18n/AppStrings'
import { PageBookmark } from '../model/PageBookmark'
import { bookmarkImagePath, matchesBookmarkImage } from '../model/PageBookmarkFiles'
import { ThemeConstants } from '../theme/ThemeConstants'
import { KomaIconButton } from './ui/KomaIconButton'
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
  @Event removePage: (mark: PageBookmark) => void = () => {}
  @Event scrolled: (pastTop: boolean) => void = () => {}
  @Local private managing: boolean = false
  @Local private columns: number = 0
  private filesDir: string = ''

  aboutToAppear(): void {
    this.filesDir = (this.getUIContext().getHostContext() as common.UIAbilityContext).filesDir
  }

  @Monitor('marks')
  private finishManagement(): void {
    if (!this.marks.length) this.managing = false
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
        Image('file://' + bookmarkImagePath(this.filesDir, mark.id))
          .objectFit(ImageFit.Cover).width('100%').height('100%').draggable(false)
      }
      Column() {
        Row() {
          Blank()
          if (this.managing) {
            KomaIconButton({ icon: $r('sys.symbol.trash'), kind: 'danger',
              accessibilityLabel: AppStrings.get('common_delete') + ' P' + (mark.sourceIndex + 1),
              iconSize: ThemeConstants.FONT_SIZE_TITLE, controlSize: ThemeConstants.ACTION_CHIP_HEIGHT,
              action: (): void => { this.removePage(mark) } })
              .transition(controlTransition())
          }
        }.width('100%').height(ThemeConstants.ACTION_CHIP_HEIGHT)
        Blank()
        Text('P' + (mark.sourceIndex + 1)).fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontWeight(FontWeight.Medium).fontColor(ThemeConstants.TEXT_ON_BRAND)
          .backgroundColor(ThemeConstants.READER_BG_DARK).borderRadius(ThemeConstants.RADIUS_CHIP)
          .padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM,
            top: ThemeConstants.SPACE_XS, bottom: ThemeConstants.SPACE_XS })
      }.width('100%').height('100%').padding(ThemeConstants.SPACE_XS).alignItems(HorizontalAlign.Start)
    }.layoutWeight(1).aspectRatio(0.75).clip(true).borderRadius(ThemeConstants.RADIUS_COVER)
      .backgroundColor(ThemeConstants.SOFT_TINT)
      .onClick((): void => { if (!this.managing) this.openPage(mark) })
  }

  build() {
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
        ListItem() {
          Row() {
            Blank()
            Button(this.managing ? $r('app.string.page_bookmark_done') : $r('app.string.page_bookmark_manage'))
              .height(ThemeConstants.ACTION_CHIP_HEIGHT).fontSize(ThemeConstants.FONT_SIZE_BODY)
              .fontColor(ThemeConstants.BRAND_PRIMARY).backgroundColor(ThemeConstants.SOFT_TINT)
              .onClick((): void => {
                this.getUIContext().animateTo(controlFeedback(), (): void => { this.managing = !this.managing })
              })
          }.width('100%')
        }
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
      .contentEndOffset(ThemeConstants.SPACE_XL).scrollBar(BarState.Off)
      .onAreaChange((_old: Area, area: Area): void => {
        const width = Number(area.width)
        if (width > 0) this.columns = width < 440 ? 2 : Math.max(3, Math.floor((width + ThemeConstants.SPACE_SM) / 140))
      })
      .onScrollIndex((start: number): void => { this.scrolled(start > 0) })
  }
}
