import { common } from '@kit.AbilityKit'
import { ComicSourceKind } from '../model/ComicModels'
import { SourceBrowseLayout } from '../model/SourceBrowseLayoutPreferences'
import { SourceManga } from '../model/SourceModels'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { LibraryCoverGridAdjustment } from '../state/LibraryCoverGridAdjustment'
import { connectLibraryCoverLayout, LibraryCoverLayoutState } from '../state/LibraryCoverLayoutState'
import { LibraryGridFrame, LibraryGridMotion } from '../state/LibraryGridMotion'
import { PrivateLibraryDisplay } from '../state/PrivateLibraryDisplay'
import { ThemeConstants } from '../theme/ThemeConstants'
import { libraryCoverGridGap } from '../utils/LibraryCoverLayout'
import { MangaGridItem } from './MangaGridItem'
import { PrivateLibraryFailure, PrivateLibraryState } from './PrivateLibraryState'
import { SourceMangaGrid } from './SourceMangaGrid'
import { ConciseListRow } from './ui/ConciseListRow'

export interface PrivateLibraryItem {
  key: string
  index: number
  kind: 'folder' | 'work' | 'image'
  title: string
  subtitle?: string
  author?: string
  cover?: string
  imageId?: string
}

let nextPrivateViewport: number = 0

// SourceMangaGrid owns the scrolling surface in both modes. A work keeps one
// key across relayout. Directory entries never trigger a cover or detail probe.
@ComponentV2
export struct PrivateLibraryCatalog {
  @Param display: PrivateLibraryDisplay = new PrivateLibraryDisplay()
  @Param serverId: string = ''
  @Param sourceKind: ComicSourceKind = ComicSourceKind.KOMGA_REMOTE
  @Param items: PrivateLibraryItem[] = []
  @Param loadingMore: boolean = false
  @Param hasMore: boolean = false
  @Param failure?: PrivateLibraryFailure = undefined
  @Param pinnedOverlayHeight: number = 0
  @Param emptyIcon?: Resource = undefined
  @Param emptyActionLabel: string = ''
  @Event onEmptyAction?: () => void
  @Param resetPosition: number = 0
  @Event onRefresh?: () => Promise<void>
  @Param emptyTitle: string = ''
  @Param emptyMessage: string = ''
  @BuilderParam header?: () => void
  @Event onOpen: (item: PrivateLibraryItem) => void = () => {}
  @Event onMore: () => void = () => {}
  @Event onRetry: () => void = () => {}
  private readonly scope: string = 'private-grid-' + (++nextPrivateViewport).toString() + ':'
  @Param scroller?: Scroller = undefined
  private readonly motion: LibraryGridMotion = new LibraryGridMotion()
  @Local private safeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  @Local private coverLayout: LibraryCoverLayoutState = connectLibraryCoverLayout()
  @Local private gridAdjustment: LibraryCoverGridAdjustment = new LibraryCoverGridAdjustment()

  private listScroller(): Scroller {
    return this.scroller ?? this.display.scroller
  }

  @Monitor('resetPosition')
  private rewind(): void {
    if (this.resetPosition > 0) this.listScroller().scrollEdge(Edge.Top)
  }

  aboutToAppear(): void {
    this.display.bind(this.getUIContext().getHostContext() as common.UIAbilityContext, this.serverId)
    const onLayoutSelected = (layout: SourceBrowseLayout): void => {
      // Match SourceBrowsePage. Keep the grid transaction out of the title
      // action, and never apply a delayed change to a replacement viewport.
      this.getUIContext().postFrameCallback(new LibraryGridFrame((): void => {
        if (this.display.changeLayout !== onLayoutSelected || this.display.layout === layout) return
        const size = this.safeArea.windowSizeVp
        this.relayout(size.width / 2, size.height / 2, (): void => { this.display.layout = layout }, true)
      }))
    }
    this.display.changeLayout = onLayoutSelected
    this.updateActions()
  }

  aboutToDisappear(): void {
    this.display.canSwitch = false
    this.display.changeLayout = undefined
    this.motion.reset()
  }

  @Monitor('items')
  private updateActions(): void {
    this.display.canSwitch = this.items.some((item: PrivateLibraryItem): boolean => item.kind !== 'folder')
  }

  private relayout(x: number, y: number, apply: () => void, switchCards: boolean = false): void {
    this.motion.changeColumns(this.getUIContext(), {
      scroller: this.listScroller(), x, y, motion: this.coverLayout.layoutMotion, switchCards,
      itemCount: 1 + this.headerCount + this.items.length,
      windowHeight: this.safeArea.windowSizeVp.height,
      gap: libraryCoverGridGap(this.coverLayout.gridSpacing),
      comicIdAt: (index: number): string | undefined => {
        const item = this.items[index - 1 - this.headerCount]
        // Index 0 is the grid's top inset. Folders and non-card rows
        // cannot anchor a cover, even when titles coincide across destinations.
        return item && item.kind !== 'folder' ? this.scope + item.key : undefined
      },
    }, 0, apply)
  }

  @Computed
  private get headerCount(): number {
    return this.header ? 1 : 0
  }

  @Computed
  private get footerIndex(): number {
    return this.headerCount + this.items.length
  }

  @Computed
  private get fullRows(): number[] {
    const indexes: number[] = this.header ? [0] : []
    this.items.forEach((item: PrivateLibraryItem, index: number): void => {
      if (item.kind === 'folder') indexes.push(index + this.headerCount)
    })
    indexes.push(this.footerIndex)
    return indexes
  }

  private manga(item: PrivateLibraryItem): SourceManga {
    return { id: item.key, sourceId: '', title: item.title, subtitle: item.subtitle, author: item.author,
      coverUrl: item.cover }
  }

  @Builder
  private Card(row: RepeatItem<PrivateLibraryItem>) {
    if (row.item.kind === 'folder' || (row.item.kind === 'image' && this.display.layout === 'list')) {
      ConciseListRow({ title: row.item.title, wrapTitle: true, subtitle: row.item.subtitle ?? '',
        leadingIcon: row.item.kind === 'folder' ? $r('sys.symbol.folder') : $r('sys.symbol.picture'),
        action: () => { this.onOpen(row.item) } })
    } else {
      MangaGridItem({ manga: this.manga(row.item), layoutMotion: this.motion,
        layoutCoverId: this.scope + row.item.key,
        coverOptions: { nativeImage: false, sourceKind: this.sourceKind, remoteServerId: this.serverId,
          imageId: row.item.imageId ?? row.item.key },
        deferOffscreenCover: true, listLayout: this.display.layout === 'list',
        onMangaTap: () => { this.onOpen(row.item) } })
    }
  }

  build() {
    SourceMangaGrid({
      scroller: this.listScroller(), layoutMotion: this.motion,
      withPullRefresh: this.onRefresh !== undefined, onRefresh: this.onRefresh,
      pinnedOverlayHeight: this.pinnedOverlayHeight,
      singleColumn: this.display.layout === 'list', useSharedColumnWidth: true,
      gridAdjustment: this.gridAdjustment,
      onColumnChange: (x: number, y: number, apply: () => void): void => { this.relayout(x, y, apply) },
      contentItemCount: this.footerIndex + 1,
      fullRowIndexes: this.fullRows,
      paginationItemIndex: this.hasMore && !this.loadingMore && !this.failure ? this.footerIndex : -1,
      onPaginationRequested: this.onMore,
    }) {
      if (this.header) {
        GridItem() { this.header() }
          .padding({ bottom: ThemeConstants.SPACE_MD })
          .clip(false)
      }
      Repeat<PrivateLibraryItem>(this.items)
        .each((row: RepeatItem<PrivateLibraryItem>) => {
          GridItem() { this.Card(row) }
            .padding({ bottom: this.display.layout === 'list' || row.item.kind === 'folder' ?
              ThemeConstants.SPACE_SM : ThemeConstants.SPACE_LG })
            .clip(false)
            .attributeModifier(this.motion.item(this.listScroller(), row.index + 1 + this.headerCount))
        })
        .key((item: PrivateLibraryItem): string => item.key)
        .virtualScroll()
      GridItem() {
        if (this.failure || this.loadingMore || this.items.length === 0) {
          PrivateLibraryState({ inline: true, failure: this.failure, loading: this.loadingMore,
            icon: this.items.length === 0 ? this.emptyIcon : undefined,
            emptyActionLabel: this.emptyActionLabel, onEmptyAction: this.onEmptyAction, title: this.emptyTitle, message: this.emptyMessage, onRetry: this.onRetry })
            .constraintSize({ minHeight: this.items.length === 0 && this.emptyIcon ?
              Math.max(0, this.safeArea.windowSizeVp.height - this.safeArea.topAvoidHeight -
                this.safeArea.bottomAvoidHeight - this.pinnedOverlayHeight - ThemeConstants.TITLE_BAR_HEIGHT -
                (this.header ? ThemeConstants.BUTTON_HEIGHT : 0) - ThemeConstants.SPACE_XXL) : 0 })
        } else {
          Blank().height(1)
        }
      }
    }
  }
}
