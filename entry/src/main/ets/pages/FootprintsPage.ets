import { common } from '@kit.AbilityKit'
import { LengthMetrics, UIUtils } from '@kit.ArkUI'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { CachedCoverImage, coverDecodeEdgeForDisplay } from '../components/CachedCoverImage'
import { KomaEmptyState } from '../components/ui/KomaEmptyState'
import { KomaIconButton } from '../components/ui/KomaIconButton'
import { KomaMenuAction, KomaMenuGroup } from '../components/ui/KomaMenuController'
import { KomaMenuChip } from '../components/ui/KomaMenuChip'
import { appDeviceSync, DeviceSyncViewState } from '../deviceSync/DeviceSyncRuntime'
import { appHuaweiCloudSync } from '../deviceSync/HuaweiCloudSync'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { AppStrings } from '../i18n/AppStrings'
import type { FootprintModel } from '../model/FootprintRows'
import { FootprintStore, FOOTPRINT_LATEST } from '../model/FootprintStore'
import { FootprintDay, FootprintSource, FootprintVisit, FootprintWeek, FootprintWork,
  footprintDayStart, footprintParent, footprintWeek, PRIVATE_FOOTPRINT_PREFIX } from '../model/FootprintTimeline'
import { privateLibraryCategoryIds, visibleLibraryMembership } from '../model/LibraryPrivacyVisibility'
import type { LibraryStore } from '../model/LibraryStore'
import { privateFootprintCover, PrivateWorkCover } from '../model/PrivateLibraryWork'
import { AppForegroundState, connectAppForegroundState } from '../state/AppForegroundState'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { connectLibraryCoverLayout, LibraryCoverLayoutState } from '../state/LibraryCoverLayoutState'
import { appMotion } from '../state/AppMotion'
import { LibraryContentMotion } from '../state/LibraryMotion'
import { KomaRollingNumber, LIBRARY_COUNT_DURATION } from '../components/ui/KomaRollingNumber'
import { LibraryGridMotion, removeRetainedKeys } from '../state/LibraryGridMotion'
import { komaAlertOptions, komaMenuOptions, komaShowToast, komaToastOptions } from '../theme/KomaPopupOptions'
import { ThemeConstants } from '../theme/ThemeConstants'

function s(key: string): string {
  return AppStrings.get(key)
}

@ObservedV2
export class FootprintChrome {
  readonly anchor: string = 'footprints-actions'
  readonly scroller: ListScroller = new ListScroller()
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
  remote?: PrivateWorkCover
  device?: FootprintModel
  last?: boolean
}

interface TimelineAnchor {
  index: number
  top: number
}

function deviceIcon(form: string): Resource {
  if (form === 'phone') return $r('sys.symbol.phone_1')
  if (form === 'tablet') return $r('sys.symbol.pad')
  if (form === 'pc') return $r('sys.symbol.pc')
  return $r('sys.symbol.pad_and_iphone')
}

function deviceKind(form: string): string {
  if (form === 'phone') return s('footprint_phone')
  if (form === 'tablet') return s('footprint_tablet')
  if (form === 'pc') return s('footprint_pc')
  return s('device_sync_other_device')
}

const FIRST_ROW: number = 2
// A small thumbnail determines the nested radii. Reducing the gutter should
// never turn the 54 vp cover into a capsule.
const COVER_INSET: number = 6
const VISIT_RADIUS: number = ThemeConstants.RADIUS_COVER + COVER_INSET
const COVER_HEIGHT: number = 78
const NAME_DWELL_MS: number = 1000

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

// List motion commits row geometry without an implicit animation. Give only
// the displayed totals their own transaction, after the row has been reused.
@ComponentV2
struct FootprintTotals {
  @Require @Param books: number
  @Require @Param elapsed: number
  @Param date: number = 0
  @Local private count: number = 0
  @Local private time: number = 0
  private currentDate: number = 0
  private motion: LibraryContentMotion = new LibraryContentMotion()

  aboutToAppear(): void { this.publish() }
  aboutToDisappear(): void { this.motion.cancel() }

  private publish(): void {
    this.currentDate = this.date
    this.count = this.books
    this.time = this.elapsed
  }

  @Monitor('books', 'elapsed', 'date')
  private update(): void {
    this.motion.update(this.getUIContext(), LIBRARY_COUNT_DURATION,
      (): boolean => this.currentDate === this.date, (): void => { this.publish() })
  }

  @Builder
  private Count(size: number, color: ResourceColor, weight: FontWeight) {
    Row() {
      KomaRollingNumber({ digits: String(this.count), color, digitSize: size, weight })
      Text(AppStrings.format('library_count_works', ''))
        .fontSize(size).fontColor(color).fontWeight(weight)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
    }.accessibilityGroup(true).accessibilityText(AppStrings.format('library_count_works', this.count))
  }

  @Builder
  private Time(size: number) {
    Stack({ alignContent: this.date === 0 ? Alignment.Start : Alignment.End }) {
      // Fade the real label and let its parent recentre the count in the
      // same layout transaction. A browse does not reserve a phantom line.
      ForEach(this.time > 0 ? [duration(this.time)] : [], (label: string) => {
        Row({ space: 10 }) {
          if (this.date !== 0) {
            SymbolGlyph($r('sys.symbol.clock')).fontSize(13).fontColor([ThemeConstants.TEXT_SECONDARY])
          }
          Text(label).fontSize(size).fontColor(ThemeConstants.TEXT_SECONDARY)
            .maxLines(this.date === 0 ? 2 : 1).textOverflow({ overflow: TextOverflow.Ellipsis }).flexShrink(1)
        }.padding({ top: this.date === 0 ? 3 : 0 }).transition(TransitionEffect.OPACITY)
      }, (label: string): string => label)
    }
  }

  build() {
    if (this.date === 0) {
      Column() {
        this.Count(ThemeConstants.FONT_SIZE_H1, ThemeConstants.TEXT_PRIMARY, FontWeight.Bold)
        this.Time(ThemeConstants.FONT_SIZE_CAPTION)
      }.alignItems(HorizontalAlign.Start).width('100%')
    } else {
      Row({ space: 10 }) {
        Text(dayLabel(this.date))
          .fontSize(ThemeConstants.FONT_SIZE_HEADING).fontColor(ThemeConstants.TEXT_PRIMARY).fontWeight(FontWeight.Bold)
        this.Count(ThemeConstants.FONT_SIZE_META, ThemeConstants.TEXT_SECONDARY, FontWeight.Normal)
        Blank()
        this.Time(ThemeConstants.FONT_SIZE_META)
      }.width('100%').padding({ top: 16, bottom: 12, left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD })
    }
  }
}

@ComponentV2
export struct FootprintsPage {
  @Require @Param chrome: FootprintChrome
  @Param libraryRevision: number = 0
  @Require @Param libraryStore: LibraryStore
  @Event onOpen: (work: FootprintWork) => void = () => {}
  @Local private rows: TimelineRow[] = []
  @Local private namesRunning: boolean = false
  private nameTimer: number = -1
  private scrolling: boolean = false
  private refreshPending: boolean = false
  @Local private week: FootprintWeek = footprintWeek([], Date.now())
  @Local private safeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  private models: Map<string, FootprintModel> = new Map()
  @Local private paused: boolean = false
  @Local private sources: FootprintSource[] = []
  @Local private sourceId: string | undefined = undefined
  @Local private failed: boolean = false
  @Local private loading: 'refresh' | 'append' | 'action' | undefined = undefined
  @Local private sync: DeviceSyncViewState = appDeviceSync.view
  @Local private foreground: AppForegroundState = connectAppForegroundState()
  @Local private language: LanguageState = connectLanguageState()
  @Local private layout: LibraryCoverLayoutState = connectLibraryCoverLayout()
  private get scroller(): ListScroller {
    return this.chrome.scroller
  }
  private motion: LibraryGridMotion = new LibraryGridMotion()
  private firstVisible: number = FIRST_ROW
  private lastVisible: number = FIRST_ROW
  private checkedLibraryRevision: number = -1
  private requestedSource?: string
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
    appDeviceSync.footprintsOpened()
  }

  aboutToDisappear(): void {
    this.mounted = false
    this.invalidate()
  }

  private invalidate(): void {
    this.epoch++
    this.motion.cancelReorder()
    this.scrolling = false
    this.refreshPending = false
    this.pauseNames()
    this.loading = undefined
  }

  private visible(): boolean {
    return this.mounted && this.chrome.visible && this.foreground.active
  }

  @Monitor('chrome.visible', 'foreground.active', 'language.effectiveLocale', 'sync.footprintRevision', 'libraryRevision')
  private refresh(): void {
    if (this.checkedLibraryRevision !== this.libraryRevision) {
      this.checkedLibraryRevision = this.libraryRevision
      this.restrictBeforeRefresh()
    }
    if (!this.visible()) this.invalidate()
    else if (this.scrolling || this.loading === 'append') this.refreshPending = true
    else {
      this.refreshPending = false
      void this.load(false, true)
    }
  }

  // A shelf publication includes ordinary metadata changes. Keep the live
  // list while querying, unless its current public scope has been revoked.
  // A private album protects its individual images even while unlocked.
  private restrictBeforeRefresh(): void {
    if (!this.rows.length) return
    let allowed: TimelineRow[] = []
    try {
      const categories = privateLibraryCategoryIds(this.libraryStore.listCustomCategories())
      if (!categories.size) return
      const ids: string[] = []
      const current = UIUtils.getTarget(this.rows)
      for (const row of current) {
        if (!row.visit) continue
        const work = row.visit.event
        ids.push(work.comicId)
        const parent = footprintParent(work)
        if (parent) ids.push(parent)
      }
      const hidden = this.libraryStore.matchingMembershipIds(ids,
        (memberships: string[] | undefined): boolean => !visibleLibraryMembership(memberships, categories, ''))
      if (!hidden.size) return
      const visible = (visit: FootprintVisit): boolean => !hidden.has(visit.event.comicId) &&
        !hidden.has(footprintParent(visit.event))
      // Withdraw affected summaries too. Only the next public snapshot can
      // compute the exact duration of the remaining overlapping visits.
      allowed = current.filter((row: TimelineRow): boolean =>
        row.visit ? visible(row.visit) : row.date?.visits.every(visible) === true)
    } catch (error) {
      // An incomplete membership read cannot authorize stale public rows.
      DiagnosticLogger.exception('footprints', 'verify_visibility_failed', error as Error)
    }
    this.invalidate()
    const sources = new Set<string>()
    for (const row of allowed) {
      if (row.visit) sources.add(row.visit.event.sourceId)
    }
    const anchor = this.visible() ? this.visibleAnchor(allowed) : undefined
    this.models.clear()
    this.week = footprintWeek([], Date.now())
    this.sources = this.sources.filter((source: FootprintSource): boolean => sources.has(source.id))
    this.chrome.hasRows = allowed.length > 0
    this.replaceRows(allowed, anchor)
  }

  private error(): void {
    if (this.visible()) {
      komaShowToast(this.getUIContext(), komaToastOptions({ message: s('footprint_error') }))
    }
  }

  // A fresh snapshot can add several days above us. Anchor the first card
  // still visible below the title bar, using its actual offset at publication.
  // A removed or newly promoted visit must not carry the viewport with it.
  private visibleAnchor(rows: TimelineRow[]): TimelineAnchor | undefined {
    if (this.firstVisible < FIRST_ROW || !rows.length) return undefined
    const inset = this.safeArea.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT
    for (let index = this.firstVisible; index <= this.lastVisible; index++) {
      const visit = this.rows[index - FIRST_ROW]?.visit
      if (!visit) continue
      try {
        const rect = this.scroller.getItemRect(index)
        if (rect.height <= 0 || rect.y + rect.height <= inset) continue
        const next = rows.findIndex((row: TimelineRow): boolean => row.key === visit.key && row.visit?.last === visit.last)
        if (next < 0) continue
        if (next + FIRST_ROW === index) return undefined
        return { index: FIRST_ROW + next, top: rect.y }
      } catch (_error) {
        // During attachment there may be no measured rows to retain yet.
        return undefined
      }
    }
    return undefined
  }

  private replaceRows(rows: TimelineRow[], anchor?: TimelineAnchor): void {
    this.rows = rows
    if (anchor) this.scroller.scrollToIndex(anchor.index, false, ScrollAlign.START,
      { extraOffset: LengthMetrics.vp(-anchor.top) })
  }

  private async load(append: boolean, keepPosition: boolean = false): Promise<void> {
    if (!this.visible() || (append && !this.more)) return
    // Reaching the end is a one-shot request. Finish it first in either
    // arrival order, then refresh through the newly extended date range.
    if (append && this.loading) {
      if (this.loading !== 'refresh') return
      this.refreshPending = true
    }
    const token = ++this.epoch
    const scope = this.requestedSource
    const switching = scope !== this.sourceId
    this.loading = append ? 'append' : keepPosition && !switching ? 'refresh' : 'action'
    this.failed = false
    try {
      const store = this.store()
      const revision = this.libraryRevision
      const snapshot = await store.load(scope, append ? this.before : FOOTPRINT_LATEST)
      if (token !== this.epoch) return
      if (append && revision !== this.libraryRevision) {
        // An unloaded work may have turned private during this read.
        this.loading = undefined
        return this.load(true)
      }
      if (!append && scope !== undefined && !snapshot.sources.some((source: FootprintSource): boolean => source.id === scope)) {
        this.select(undefined)
        return
      }
      const rows = append ? this.rows.slice() : new Array<TimelineRow>()
      const models = append ? this.models : new Map<string, FootprintModel>()
      for (const model of snapshot.models) models.set(model.origin, model)
      let page = snapshot.page
      // Keep all previously paged dates when a change arrives above the viewport.
      while (true) {
        for (const day of page.days) {
          rows.push({ key: day.key, date: day })
          day.visits.forEach((visit: FootprintVisit, index: number): void => {
            const event = visit.event
            // Another device can first appear between the initial query and
            // the next page, before the sync notification refreshes the list.
            let device = models.get(event.origin)
            if (event.origin === snapshot.device.origin && visit.concurrent) {
              device = { origin: event.origin, form: event.form, marketName: s('device_sync_this_device') }
            } else if (!device && event.origin !== snapshot.device.origin) {
              device = { origin: event.origin, form: event.form, marketName: event.marketName }
            }
            rows.push({ key: visit.key, visit, device, remote: privateFootprintCover(visit.event),
              last: index === day.visits.length - 1 })
          })
        }
        if (append || switching || !page.more || page.before <= this.before) break
        page = (await store.load(scope, page.before)).page
        if (token !== this.epoch) return
      }
      // A gesture may have started while the database was reading. A seek
      // during the gesture would end native inertia. Coalesce passive refreshes.
      if (keepPosition && this.scrolling && !switching) {
        this.refreshPending = true
        this.loading = undefined
        return
      }
      // Keep the previous filter, chart and real rows together until the new
      // snapshot can be published. The motion owner needs their painted bounds.
      const anchor = keepPosition && !switching ? this.visibleAnchor(rows) : undefined
      const publish = (): number => {
        if (token !== this.epoch) return FIRST_ROW + this.rows.length
        if (!append) {
          this.sourceId = scope
          this.sources = snapshot.sources
          const week = footprintWeek(snapshot.page.days, Date.now())
          // Selecting a source must not rescale every day or collapse the date
          // rail when all its visits predate this week.
          if (scope !== undefined) week.peak = Math.max(week.peak, snapshot.weekPeak)
          this.week = week
        }
        this.models = models
        this.paused = snapshot.device.paused
        this.chrome.ready = true
        this.chrome.paused = this.paused
        this.chrome.hasRows = rows.length > 0
        this.before = page.before
        this.more = page.more
        this.replaceRows(rows, anchor)
        this.loading = undefined
        if (switching && this.scroller.currentOffset().yOffset > 0) this.scroller.scrollToIndex(0)
        if (rows.length === 0) this.pauseNames()
        else this.scheduleNames()
        return FIRST_ROW + rows.length
      }
      if (append || anchor || !this.rows.length || !rows.length) {
        this.motion.cancelReorder()
        publish()
      } else {
        this.motion.reorder(this.getUIContext(), {
          scroller: this.scroller, itemCount: FIRST_ROW + this.rows.length, motion: this.layout.layoutMotion,
          comicIdAt: (index: number): string | undefined => this.rows[index - FIRST_ROW]?.key,
          removeRetained: removeRetainedKeys<TimelineRow>(rows, (row: TimelineRow): string => row.key, FIRST_ROW),
        }, Math.max(FIRST_ROW, this.firstVisible), publish)
      }
    } catch (_error) {
      if (token !== this.epoch) return
      this.loading = undefined
      if (switching) {
        this.requestedSource = this.sourceId
        this.scheduleNames()
        this.error()
      } else this.failed = true
    } finally {
      if (append && token === this.epoch && this.refreshPending) this.refresh()
    }
  }

  private select(id?: string): void {
    if (this.requestedSource === id) return
    this.invalidate()
    try {
      this.scroller.closeAllSwipeActions()
    } catch (_error) {
      // The last visible source may have disappeared before List attached.
    }
    this.requestedSource = id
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
        if (token === this.epoch && ids.length > 0) this.confirmClear(ids)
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

  private confirmClear(ids: string[]): void {
    const title = this.sourceId === undefined ?
      s('footprint_clear_title') : AppStrings.format('footprint_clear_source', this.filterName())
    const sync = !this.sourceId?.startsWith(PRIVATE_FOOTPRINT_PREFIX) &&
      (this.sync.connected || appHuaweiCloudSync.view.enabled) && this.sync.selected.includes('footprints')
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title, message: sync ? s('footprint_clear_sync') : '',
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

  // Text.delay separates loops, not the initial start. Share one dwell across
  // the list and leave overflow detection to each Text after layout.
  private pauseNames(): void {
    if (this.nameTimer !== -1) clearTimeout(this.nameTimer)
    this.nameTimer = -1
    this.namesRunning = false
  }

  private scheduleNames(): void {
    if (this.scrolling || this.namesRunning || this.nameTimer !== -1 || !this.rows.length || !this.visible()) return
    this.nameTimer = setTimeout((): void => {
      this.nameTimer = -1
      this.namesRunning = true
    }, NAME_DWELL_MS)
  }

  private nameMarquee(): TextMarqueeOptions {
    return { start: this.namesRunning, step: 2, delay: NAME_DWELL_MS, spacing: LengthMetrics.vp(18) }
  }

  @Builder
  private SourceLine(row: RepeatItem<TimelineRow>) {
    // Drop the optional manufacturer before scrolling a long model. Source
    // and model scroll independently, never moving the icon or the number.
    Row() {
      Text(this.sourceName(row.item.visit!.event.sourceId, row.item.visit!.event.sourceName))
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor(ThemeConstants.TEXT_SECONDARY)
        .constraintSize({ maxWidth: row.item.device ? '35%' : '100%' })
        .maxLines(1).textOverflow({ overflow: TextOverflow.MARQUEE }).marqueeOptions(this.nameMarquee())
      if (row.item.device) {
        SymbolGlyph(deviceIcon(row.item.device!.form))
          .fontSize(13).fontColor([ThemeConstants.TEXT_SECONDARY])
          .margin({ left: 6, right: 3 }).accessibilityText(deviceKind(row.item.device!.form))
        Row() {
          if (row.item.device!.marketName?.startsWith('HUAWEI ')) {
            Text('HUAWEI ')
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor(ThemeConstants.TEXT_SECONDARY)
              .maxLines(1).displayPriority(1).accessibilityLevel('no')
          }
          // Keep these in one priority group. Priority alone would hide both
          // children when a long model and its number exceed the row width.
          Flex({ alignItems: ItemAlign.Center }) {
            Text(row.item.device!.marketName?.replace(/^HUAWEI /, '') ?? deviceKind(row.item.device!.form))
              .fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor(ThemeConstants.TEXT_SECONDARY)
              .maxLines(1).textOverflow({ overflow: TextOverflow.MARQUEE }).marqueeOptions(this.nameMarquee())
              .flexShrink(1)
              .accessibilityText(row.item.device!.marketName ?? deviceKind(row.item.device!.form))
            if (row.item.device!.number !== undefined) {
              Text(' #' + row.item.device!.number)
                .fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor(ThemeConstants.TEXT_SECONDARY)
                .maxLines(1).flexShrink(0)
            }
          }.width(LayoutPolicy.wrapContent).displayPriority(2)
        }.layoutWeight(1)
      }
    }.width('100%')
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
      Column() {
        FootprintTotals({ books: this.week.books, elapsed: this.week.duration })
      }.layoutWeight(2)
      Row() {
        ForEach([0, 1, 2, 3, 4, 5, 6], (index: number) => {
          Column({ space: 5 }) {
            Stack({ alignContent: Alignment.Bottom }) {
              Row().width(10).height(36).borderRadius(5).backgroundColor(ThemeConstants.BG_SUB)
              Row().width(10)
                .height(this.week.dates[index].books > 0 ? Math.max(6, Math.round(this.week.dates[index].books * 36 / this.week.peak)) : 0)
                .borderRadius(5).backgroundColor(ThemeConstants.BRAND_PRIMARY).opacity(index === 6 ? 1 : 0.56)
                .animation(this.layout.layoutMotion === 'off' ? undefined :
                  { duration: appMotion().duration(220), curve: Curve.EaseInOut })
            }
            Text(String(new Date(this.week.dates[index].date).getDate()))
              .fontSize(ThemeConstants.FONT_SIZE_TAG)
              .fontColor(index === 6 ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_SECONDARY)
              .fontWeight(index === 6 ? FontWeight.Bold : FontWeight.Normal)
          }.layoutWeight(1).enabled(this.week.dates[index].books > 0)
          .accessibilityText(dayLabel(this.week.dates[index].date) + ' ' + AppStrings.format('library_count_works', this.week.dates[index].books))
          .onClick(() => { this.jumpToDate(this.week.dates[index].date) })
        }, (index: number): string => String(index))
      }.layoutWeight(4).constraintSize({ maxWidth: 360 })
    }.width('100%').justifyContent(FlexAlign.SpaceBetween)
  }

  @Builder
  private Filters() {
    Column({ space: 10 }) {
      Row({ space: 6 }) {
        if (this.week.peak > 0) {
          Text(s('history_group_last_7_days')).fontSize(ThemeConstants.FONT_SIZE_BODY)
            .fontWeight(FontWeight.Medium).fontColor(ThemeConstants.TEXT_PRIMARY)
        }
        Blank()
        KomaMenuChip({ label: this.filterName(), active: this.sourceId !== undefined, maxWidth: 168 })
          .id('footprints-source')
          .bindMenu(this.SourceMenu(), komaMenuOptions({ placement: Placement.BottomRight }))
      }.width('100%')
      if (this.week.peak > 0) this.WeekChart()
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
    FootprintTotals({ date: row.item.date!.date, books: row.item.date!.books, elapsed: row.item.date!.duration })
  }

  @Builder
  private Cover(row: RepeatItem<TimelineRow>) {
    Stack() {
      SymbolGlyph($r('sys.symbol.book')).fontSize(23).fontColor([ThemeConstants.TEXT_TERTIARY])
      if (row.item.remote || row.item.visit!.event.coverUri) {
        CachedCoverImage({
          coverOwnerId: row.item.visit!.event.comicId,
          uri: row.item.remote?.coverUri ?? row.item.visit!.event.coverUri,
          objectFit: ImageFit.Cover,
          sourceKind: row.item.remote?.sourceKind,
          remoteServerId: row.item.remote?.remoteServerId ?? '',
          sourceRuntimeId: row.item.remote ? '' : row.item.visit!.event.sourceId,
          sourceImageId: row.item.remote?.sourceImageId ?? row.item.visit!.event.mangaId,
          decodeMaxEdge: coverDecodeEdgeForDisplay(this.getUIContext(), COVER_HEIGHT, 192),
        })
      }
    }.width(54).height(COVER_HEIGHT)
    .borderRadius(ThemeConstants.RADIUS_COVER).clip(true)
    .backgroundColor(ThemeConstants.BG_SUB)
  }

  private deleteVisit(row: RepeatItem<TimelineRow>): void {
    // The native action can finish after a filter change or a cloud refresh.
    const visit = this.rows[row.index]?.visit
    if (visit && visit.key === row.item.key) void this.remove(visit.ids)
  }

  @Builder
  private SwipeDelete(row: RepeatItem<TimelineRow>) {
    Row() {
      KomaIconButton({ icon: $r('sys.symbol.trash'), iconSize: 20, controlSize: 44, kind: 'danger',
        accessibilityLabel: s('common_delete'), action: (): void => { this.deleteVisit(row) } })
    }.padding({ left: 4, right: ThemeConstants.SPACE_MD, bottom: 8 })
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
      }.width(42).height(COVER_HEIGHT + 2 * COVER_INSET + 8).padding({ top: 5 })
      Row({ space: 10 }) {
        this.Cover(row)
        Column({ space: 5 }) {
          Text(row.item.visit!.event.title)
            .fontSize(ThemeConstants.FONT_SIZE_BODY).fontWeight(FontWeight.Medium).fontColor(ThemeConstants.TEXT_PRIMARY)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
          this.SourceLine(row)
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
      }
      .padding({ top: COVER_INSET, bottom: COVER_INSET, left: COVER_INSET, right: ThemeConstants.SPACE_MD })
      .backgroundColor(ThemeConstants.CARD).borderRadius(VISIT_RADIUS)
      .layoutWeight(1)
      .onClick(() => {
        const visit = this.rows[row.index]?.visit
        if (visit && visit.key === row.item.key) this.onOpen(visit.event)
      })
    }.width('100%').alignItems(VerticalAlign.Top)
    .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD, bottom: 4 })
  }

  build() {
    SecondaryListScaffold({
      // Keep the gutter inside the content so the swiping ListItem reaches both edges.
      scroller: this.scroller, horizontalPadding: 0, listSpace: 0,
      onScrollStart: (): void => { this.scrolling = true; this.pauseNames() },
      onScrollStop: (): void => {
        this.scrolling = false
        this.scheduleNames()
        if (this.refreshPending) this.refresh()
      },
      onVisibleContentChange: (start: VisibleListContentInfo, end: VisibleListContentInfo): void => {
        this.firstVisible = start.index
        this.lastVisible = end.index
      },
      onReachEnd: (): void => { if (!this.failed) void this.load(true) },
    }) {
      if (this.sources.length > 0) {
        ListItem() {
          this.Filters()
        }.padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD })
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
          .swipeAction(row.item.visit ? {
            end: {
              builder: () => { this.SwipeDelete(row) },
              onAction: (): void => { this.deleteVisit(row) },
            },
          } : {})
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
