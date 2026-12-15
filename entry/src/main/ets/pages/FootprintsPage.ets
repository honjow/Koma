import { common } from '@kit.AbilityKit'
import { LengthMetrics } from '@kit.ArkUI'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { CachedCoverImage, coverDecodeEdgeForDisplay } from '../components/CachedCoverImage'
import { KomaEmptyState } from '../components/ui/KomaEmptyState'
import { KomaIconButton } from '../components/ui/KomaIconButton'
import { KomaMenuAction, KomaMenuGroup } from '../components/ui/KomaMenuController'
import { KomaMenuChip } from '../components/ui/KomaMenuChip'
import { appDeviceSync, DeviceSyncViewState } from '../deviceSync/DeviceSyncRuntime'
import { AppStrings } from '../i18n/AppStrings'
import { FootprintStore, FOOTPRINT_LATEST } from '../model/FootprintStore'
import { FootprintColumn, FootprintDay, FootprintSource, FootprintVisit, FootprintWeek, FootprintWork,
  footprintDayStart, footprintWeek } from '../model/FootprintTimeline'
import { AppForegroundState, connectAppForegroundState } from '../state/AppForegroundState'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { connectLibraryCoverLayout, LibraryCoverLayoutState } from '../state/LibraryCoverLayoutState'
import { LibraryGridMotion } from '../state/LibraryGridMotion'
import { komaAlertOptions, komaMenuOptions, komaShowToast, komaToastOptions } from '../theme/KomaPopupOptions'
import { ThemeConstants } from '../theme/ThemeConstants'

function s(key: string): string {
  return AppStrings.get(key)
}

@ObservedV2
export class FootprintChrome {
  readonly anchor: string = 'footprints-actions'
  @Trace visible: boolean = false
  @Trace commandVersion: number = 0
  paused: boolean = false
  ready: boolean = false
  hasRows: boolean = false
  clear: boolean = false

  menu(): KomaMenuGroup[] {
    const items: KomaMenuAction[] = [{
      label: s(this.paused ? 'footprint_resume' : 'footprint_pause'), isEnabled: this.ready,
      icon: this.paused ? $r('sys.symbol.play') : $r('sys.symbol.pause'),
      action: (): void => { this.clear = false; this.commandVersion++ },
    }]
    if (this.hasRows) {
      items.push({ label: s('footprint_clear'), icon: $r('sys.symbol.trash'),
        action: (): void => { this.clear = true; this.commandVersion++ } })
    }
    return [{ id: 'footprints', items }]
  }
}

interface TimelineRow {
  key: string
  date?: FootprintDay
  visit?: FootprintVisit
  last?: boolean
}

const FIRST_ROW: number = 2

function duration(ms: number): string {
  const minutes = Math.floor(ms / 60000)
  if (minutes >= 60) return AppStrings.format('reading_statistics_duration_value', Math.floor(minutes / 60), minutes % 60)
  if (minutes > 0) return AppStrings.format('footprint_minute', minutes)
  return AppStrings.format('reading_statistics_seconds_value', Math.max(1, Math.floor(ms / 1000)))
}

function two(value: number): string {
  return String(value).padStart(2, '0')
}

function clock(time: number): string {
  const date = new Date(time)
  return two(date.getHours()) + ':' + two(date.getMinutes())
}

function dayLabel(date: number): string {
  const today = footprintDayStart(Date.now())
  if (date === today) return s('history_group_today')
  if (date === footprintDayStart(today - 1)) return s('history_group_yesterday')
  const day = new Date(date)
  return (day.getFullYear() === new Date(today).getFullYear() ? '' : String(day.getFullYear()) + '.') +
    two(day.getMonth() + 1) + '.' + two(day.getDate())
}

@ComponentV2
export struct FootprintsPage {
  @Require @Param chrome: FootprintChrome
  @Param libraryRevision: number = 0
  @Param categoryRevision: number = 0
  @Event onOpen: (work: FootprintWork) => void = () => {}
  @Local private rows: TimelineRow[] = []
  @Local private week: FootprintWeek = footprintWeek([], Date.now())
  @Local private safeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  @Local private origin: string = ''
  @Local private paused: boolean = false
  @Local private sources: FootprintSource[] = []
  @Local private sourceId: string | undefined = undefined
  @Local private failed: boolean = false
  @Local private loading: boolean = false
  @Local private sync: DeviceSyncViewState = appDeviceSync.view
  @Local private foreground: AppForegroundState = connectAppForegroundState()
  @Local private language: LanguageState = connectLanguageState()
  @Local private layout: LibraryCoverLayoutState = connectLibraryCoverLayout()
  private scroller: Scroller = new Scroller()
  private motion: LibraryGridMotion = new LibraryGridMotion()
  private firstVisible: number = FIRST_ROW
  private before: number = FOOTPRINT_LATEST
  private more: boolean = false
  private epoch: number = 0
  private mounted: boolean = false
  private busy: boolean = false

  private store(): FootprintStore {
    return new FootprintStore(this.getUIContext().getHostContext() as common.UIAbilityContext)
  }

  aboutToAppear(): void {
    this.mounted = true
    this.refresh()
  }

  aboutToDisappear(): void {
    this.mounted = false
    this.invalidate()
  }

  private invalidate(): void {
    this.epoch++
    this.motion.cancelReorder()
    this.loading = false
  }

  private visible(): boolean {
    return this.mounted && this.chrome.visible && this.foreground.active
  }

  @Monitor('chrome.visible', 'foreground.active', 'language.effectiveLocale', 'sync.footprintRevision')
  private refresh(): void {
    if (this.visible()) void this.load(false)
    else this.invalidate()
  }

  @Monitor('categoryRevision', 'libraryRevision')
  private privacyChanged(): void {
    this.invalidate()
    this.rows = []
    this.week = footprintWeek([], Date.now())
    this.sources = []
    this.chrome.hasRows = false
    this.refresh()
  }

  private error(): void {
    if (this.visible()) {
      komaShowToast(this.getUIContext(), komaToastOptions({ message: s('footprint_error') }))
    }
  }

  private async load(append: boolean): Promise<void> {
    if (!this.visible() || (append && (this.loading || !this.more))) return
    const token = ++this.epoch
    const scope = this.sourceId
    this.loading = true
    this.failed = false
    try {
      const store = this.store()
      const snapshot = await store.load(scope, append ? this.before : FOOTPRINT_LATEST)
      if (token !== this.epoch) return
      if (!append && scope !== undefined && !snapshot.sources.some((source: FootprintSource): boolean => source.id === scope)) {
        this.select(undefined)
        return
      }
      const rows = append ? this.rows.slice() : new Array<TimelineRow>()
      let page = snapshot.page
      // Keep all previously paged dates when a change arrives above the viewport.
      while (true) {
        for (const day of page.days) {
          rows.push({ key: day.key, date: day })
          day.visits.forEach((visit: FootprintVisit, index: number): void => {
            rows.push({ key: visit.key, visit, last: index === day.visits.length - 1 })
          })
        }
        if (append || !page.more || page.before <= this.before) break
        page = (await store.load(scope, page.before)).page
        if (token !== this.epoch) return
      }
      if (!append) {
        this.sources = snapshot.sources
        this.week = footprintWeek(snapshot.page.days, Date.now())
      }
      this.origin = snapshot.device.origin
      this.paused = snapshot.device.paused
      this.chrome.ready = true
      this.chrome.paused = this.paused
      this.chrome.hasRows = rows.length > 0
      this.before = page.before
      this.more = page.more
      const publish = (): number => {
        if (token === this.epoch) this.rows = rows
        return FIRST_ROW + this.rows.length
      }
      if (append || !this.rows.length || !rows.length) {
        this.motion.cancelReorder()
        publish()
      } else {
        this.motion.reorder(this.getUIContext(), {
          scroller: this.scroller, itemCount: FIRST_ROW + this.rows.length, motion: this.layout.layoutMotion,
          comicIdAt: (index: number): string | undefined => this.rows[index - FIRST_ROW]?.key,
        }, Math.max(FIRST_ROW, this.firstVisible), publish)
      }
    } catch (_error) {
      if (token === this.epoch) this.failed = true
    } finally {
      if (token === this.epoch) this.loading = false
    }
  }

  private select(id?: string): void {
    if (this.sourceId === id) return
    this.invalidate()
    this.sourceId = id
    this.rows = []
    this.week = footprintWeek([], Date.now())
    this.more = false
    this.before = FOOTPRINT_LATEST
    this.firstVisible = FIRST_ROW
    this.chrome.hasRows = false
    this.scroller.scrollToIndex(0)
    void this.load(false)
  }

  private sourceName(id: string, name: string): string {
    return id === '' ? s('library_source_local') : name || id
  }

  private filterName(): string {
    const source = this.sources.find((item: FootprintSource): boolean => item.id === this.sourceId)
    return source ? this.sourceName(source.id, source.name) : s('footprint_all_sources')
  }

  @Monitor('chrome.commandVersion')
  private handleAction(): void {
    void this.execute(this.chrome.clear)
  }

  private async execute(clear: boolean): Promise<void> {
    if (this.busy || !this.visible()) return
    this.busy = true
    const token = this.epoch
    try {
      if (clear) {
        const ids = await this.store().keys(this.sourceId)
        if (token === this.epoch && ids.length > 0) this.confirmRemoval(ids)
      } else {
        await this.store().setPaused(!this.paused)
        await this.load(false)
      }
    } catch (_error) {
      this.error()
    } finally {
      this.busy = false
    }
  }

  private confirmRemoval(ids: string[], target?: string): void {
    const title = target !== undefined ? s('footprint_remove') : this.sourceId === undefined ?
      s('footprint_clear_title') : AppStrings.format('footprint_clear_source', this.filterName())
    const sync = this.sync.connected && this.sync.selected.includes('footprints')
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title, message: [target || '', sync ? s('footprint_clear_sync') : ''].filter((part: string): boolean => !!part).join('\n'),
      primaryButton: { value: s('common_cancel'), action: () => {} },
      secondaryButton: { value: s('common_delete'), fontColor: ThemeConstants.DANGER,
        action: (): void => { void this.remove(ids) } },
    }))
  }

  private async remove(ids: string[]): Promise<void> {
    if (this.busy || !this.visible()) return
    this.busy = true
    try {
      await this.store().remove(ids)
      await this.load(false)
    } catch (_error) {
      this.error()
    } finally {
      this.busy = false
    }
  }

  private sourceLine(visit: FootprintVisit): string {
    const work = visit.event
    const name = this.sourceName(work.sourceId, work.sourceName)
    if (work.origin === this.origin && !visit.concurrent) return name
    const device = work.origin === this.origin ? 'device_sync_this_device' :
      work.form === 'tablet' ? 'footprint_tablet' : work.form === 'phone' ? 'footprint_phone' : 'device_sync_other_device'
    return name + ' · ' + s(device)
  }

  @Builder
  private SourceMenu() {
    Menu() {
      MenuItem({ content: s('footprint_all_sources') })
        .selected(this.sourceId === undefined)
        .onClick(() => { this.select(undefined) })
      ForEach(this.sources, (source: FootprintSource) => {
        MenuItem({ content: this.sourceName(source.id, source.name) })
          .selected(this.sourceId === source.id)
          .onClick(() => { this.select(source.id) })
      }, (item: FootprintSource): string => item.id || 'local:')
    }
  }

  private jumpToDate(date: number): void {
    const index = this.rows.findIndex((row: TimelineRow): boolean => row.date?.date === date)
    if (index < 0) return
    const offset = this.safeArea.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT
    this.scroller.scrollToIndex(FIRST_ROW + index, this.layout.layoutMotion !== 'off', ScrollAlign.START,
      { extraOffset: LengthMetrics.vp(-offset) })
  }

  @Builder
  private WeekChart() {
    Row() {
      Column({ space: 3 }) {
        Text(AppStrings.format('library_count_works', this.week.books))
          .fontSize(ThemeConstants.FONT_SIZE_H1).fontWeight(FontWeight.Bold)
          .fontColor(ThemeConstants.TEXT_PRIMARY).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.week.duration > 0) {
          Text(duration(this.week.duration)).fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor(ThemeConstants.TEXT_SECONDARY).maxLines(2)
        }
      }.alignItems(HorizontalAlign.Start).layoutWeight(2)
      Row() {
        ForEach(this.week.dates, (item: FootprintColumn, index: number) => {
          Column({ space: 5 }) {
            Stack({ alignContent: Alignment.Bottom }) {
              Row().width(10).height(36).borderRadius(5).backgroundColor(ThemeConstants.BG_SUB)
              if (item.books > 0) {
                Row().width(10).height(Math.max(6, Math.round(item.books * 36 / this.week.peak)))
                  .borderRadius(5).backgroundColor(ThemeConstants.BRAND_PRIMARY).opacity(index === 6 ? 1 : 0.56)
              }
            }
            Text(String(new Date(item.date).getDate()))
              .fontSize(ThemeConstants.FONT_SIZE_TAG)
              .fontColor(index === 6 ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_SECONDARY)
              .fontWeight(index === 6 ? FontWeight.Bold : FontWeight.Normal)
          }.layoutWeight(1).enabled(item.books > 0)
          .accessibilityText(dayLabel(item.date) + ' ' + AppStrings.format('library_count_works', item.books))
          .onClick(() => { this.jumpToDate(item.date) })
        }, (item: FootprintColumn): string => String(item.date) + ':' + item.books + ':' + this.week.peak)
      }.layoutWeight(4).constraintSize({ maxWidth: 360 })
    }.width('100%').justifyContent(FlexAlign.SpaceBetween)
  }

  @Builder
  private Filters() {
    Column({ space: 10 }) {
      Row({ space: 6 }) {
        if (this.week.books > 0) {
          Text(s('history_group_last_7_days')).fontSize(ThemeConstants.FONT_SIZE_BODY)
            .fontWeight(FontWeight.Medium).fontColor(ThemeConstants.TEXT_PRIMARY)
        }
        Blank()
        KomaMenuChip({ label: this.filterName(), active: this.sourceId !== undefined, maxWidth: 168 })
          .id('footprints-source')
          .bindMenu(this.SourceMenu(), komaMenuOptions({ placement: Placement.BottomRight }))
      }.width('100%')
      if (this.week.books > 0) this.WeekChart()
      if (this.paused) {
        Button(s('footprint_paused'))
          .fontSize(ThemeConstants.FONT_SIZE_META)
          .fontColor(ThemeConstants.BRAND_PRIMARY)
          .backgroundColor(ThemeConstants.SOFT_TINT)
          .height(32)
          .onClick(() => { void this.execute(false) })
      }
    }
    .width('100%')
    .padding({ top: 10, bottom: 14, left: 16, right: 12 })
    .borderRadius(ThemeConstants.RADIUS_CARD)
    .backgroundColor(ThemeConstants.CARD)
  }

  @Builder
  private Day(row: RepeatItem<TimelineRow>) {
    Row({ space: 10 }) {
      Text(dayLabel(row.item.date!.date))
        .fontSize(ThemeConstants.FONT_SIZE_HEADING)
        .fontColor(ThemeConstants.TEXT_PRIMARY)
        .fontWeight(FontWeight.Bold)
      Text(AppStrings.format('library_count_works', row.item.date!.books))
        .fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.TEXT_SECONDARY)
      Blank()
      if (row.item.date!.duration > 0) {
        SymbolGlyph($r('sys.symbol.clock')).fontSize(13).fontColor([ThemeConstants.TEXT_SECONDARY])
        Text(duration(row.item.date!.duration))
          .fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.TEXT_SECONDARY)
      }
    }.width('100%').padding({ top: 16, bottom: 12 })
  }

  @Builder
  private Cover(row: RepeatItem<TimelineRow>) {
    Stack() {
      SymbolGlyph($r('sys.symbol.book')).fontSize(23).fontColor([ThemeConstants.TEXT_TERTIARY])
      if (row.item.visit!.event.coverUri) {
        CachedCoverImage({
          coverOwnerId: row.item.visit!.event.comicId,
          uri: row.item.visit!.event.coverUri,
          objectFit: ImageFit.Cover,
          sourceRuntimeId: row.item.visit!.event.sourceId,
          sourceImageId: row.item.visit!.event.mangaId,
          decodeMaxEdge: coverDecodeEdgeForDisplay(this.getUIContext(), 78, 192),
        })
      }
    }.width(54).height(78).borderRadius(ThemeConstants.RADIUS_THUMB).clip(true)
    .backgroundColor(ThemeConstants.BG_SUB)
  }

  @Builder
  private Visit(row: RepeatItem<TimelineRow>) {
    Row({ space: 8 }) {
      Column({ space: 6 }) {
        Text(clock(row.item.visit!.first))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
        Row().width(8).height(8).borderRadius(4)
          .backgroundColor(row.item.visit!.duration > 0 ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_TERTIARY)
        if (!row.item.last) {
          Row().width(1).layoutWeight(1).backgroundColor(ThemeConstants.DIVIDER)
        }
      }.width(42).height(106).padding({ top: 5 })
      Row({ space: 10 }) {
        this.Cover(row)
        Column({ space: 5 }) {
          Text(row.item.visit!.event.title)
            .fontSize(ThemeConstants.FONT_SIZE_TITLE).fontWeight(FontWeight.Medium).fontColor(ThemeConstants.TEXT_PRIMARY)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.sourceLine(row.item.visit!))
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor(ThemeConstants.TEXT_SECONDARY)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Row({ space: 4 }) {
            SymbolGlyph(row.item.visit!.duration > 0 ? $r('sys.symbol.book') : $r('sys.symbol.eye'))
              .fontSize(13)
              .fontColor([row.item.visit!.duration > 0 ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_TERTIARY])
            Text(row.item.visit!.duration > 0 ? duration(row.item.visit!.duration) : s('footprint_browsed'))
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor(row.item.visit!.duration > 0 ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_SECONDARY)
            if (row.item.visit!.duration > 0 && (row.item.visit!.concurrent || row.item.visit!.event.chapter)) {
              Text(row.item.visit!.concurrent ? s('footprint_overlap') : row.item.visit!.event.chapter)
                .fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor(ThemeConstants.TEXT_SECONDARY)
                .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }.width('100%')
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        KomaIconButton({ icon: $r('sys.symbol.trash'), iconSize: 16, controlSize: 34,
          accessibilityLabel: s('common_delete'), accentColor: ThemeConstants.TEXT_TERTIARY,
          action: (): void => {
            const visit = this.rows[row.index]?.visit
            if (visit && visit.key === row.item.key) this.confirmRemoval(visit.ids, clock(visit.first) + ' · ' + visit.event.title)
          } })
      }
      .padding({ top: 10, bottom: 10, left: 10, right: 4 })
      .backgroundColor(ThemeConstants.CARD).borderRadius(ThemeConstants.RADIUS_CARD)
      .layoutWeight(1)
      .onClick(() => {
        const visit = this.rows[row.index]?.visit
        if (visit && visit.key === row.item.key) this.onOpen(visit.event)
      })
    }.width('100%').alignItems(VerticalAlign.Top).padding({ bottom: 4 })
  }

  build() {
    SecondaryListScaffold({
      scroller: this.scroller, listSpace: 0, alwaysEnableEdgeSpring: false,
      onVisibleContentChange: (start: VisibleListContentInfo): void => { this.firstVisible = start.index },
      onReachEnd: (): void => { if (!this.failed) void this.load(true) },
    }) {
      if (this.sources.length > 0) {
        ListItem() {
          this.Filters()
        }
      }
      Repeat<TimelineRow>(this.rows)
        .each((row: RepeatItem<TimelineRow>) => {
          ListItem() {
            if (row.item.date !== undefined) {
              this.Day(row)
            } else {
              this.Visit(row)
            }
          }
          .attributeModifier(this.motion.item(this.scroller, FIRST_ROW + row.index))
          .zIndex(this.motion.itemZIndex(this.scroller, FIRST_ROW + row.index))
        })
        .key((row: TimelineRow): string => row.key)
        .virtualScroll()
      if (this.failed || this.rows.length === 0) {
        ListItem() {
          if (this.loading) {
            Row() {
              LoadingProgress().width(32).height(32).color(ThemeConstants.BRAND_PRIMARY)
            }.width('100%').justifyContent(FlexAlign.Center).padding(40)
          } else {
            KomaEmptyState({ image: $r('app.media.ic_footprints'),
              title: s(this.failed ? 'footprint_error' : this.paused ? 'footprint_paused' : 'footprint_empty'),
              showAction: this.failed || this.paused,
              actionLabel: s(this.failed ? 'common_retry' : 'footprint_resume'),
              action: () => {
                if (this.failed) void this.load(false)
                else void this.execute(false)
              } })
          }
        }
      }
    }
  }
}
