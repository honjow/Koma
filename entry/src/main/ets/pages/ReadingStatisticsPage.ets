import { komaToastOptions, komaShowToast } from '../theme/KomaPopupOptions'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { common } from '@kit.AbilityKit'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { ConciseListRow } from '../components/ui/ConciseListRow'
import { GroupedListSection, ListDivider } from '../components/ui/GroupedListSection'
import { KomaMenuListRow } from '../components/ui/KomaMenuListRow'
import { LibraryStore } from '../model/LibraryStore'
import { ReaderSessionStore } from '../model/ReaderSessionStore'
import { OfflineDownloadQueueStore, OfflineDownloadQueueEntry } from '../model/OfflineDownloadQueueStore'
import { komaContentStorageBase, komaRuntimeStorageKey } from '../model/KomaContentStorage'
import { OfflineDownloadStatus } from '../model/OfflineDownloadStore'
import { ReadingStatistics, ReadingLibraryStatistics, ReadingStatisticsPeriod, ReadingSessionRecord,
  ReadingSessionIndex, indexReadingSessions, readingPeriodStatistics,
  ReadingDayStatistics, summarizeReadingLibrary, readingCalendarDays } from '../model/ReadingStatistics'
import { loadReadingStatisticsFromRdb, ReadingStatisticsSnapshot } from '../model/ReadingStatisticsRdb'
import { ThemeConstants } from '../theme/ThemeConstants'
import { AppStrings } from '../i18n/AppStrings'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { UiLayoutFrame } from '../utils/UiLayoutFrame'

const CALENDAR_DAYS_PER_WEEK: number = 7
const CALENDAR_DAY_SIZE: number = 14
const CALENDAR_DAY_GAP: number = 4
const CALENDAR_DAY_RADIUS: number = 3
enum StatisticsSection {
  Period = 1, Reading, Streaks, Calendar, Library
}
const CALENDAR_DAY_ROWS: number[] = Array.from({ length: CALENDAR_DAYS_PER_WEEK },
  (_: Object, index: number): number => index)

function s(key: string): string { return AppStrings.get(key) }

@ComponentV2
export struct ReadingStatisticsPage {
  @Param libraryStore?: LibraryStore = undefined
  @Param sessionStore?: ReaderSessionStore = undefined
  @Local private languageState: LanguageState = connectLanguageState()
  @Local private period: ReadingStatisticsPeriod = 'all'
  @Local private selectedDate: number = Date.now()
  @Local private menuKey: string = ''
  private sessions: ReadingSessionIndex = indexReadingSessions([])
  @Local private statistics: ReadingStatistics = readingPeriodStatistics(this.sessions, 'all', Date.now())
  @Local private libraryStatistics: ReadingLibraryStatistics = { books: 0, startedBooks: 0,
    completedBooks: 0, chapters: 0, readChapters: 0, downloadedChapters: 0 }
  @Local private calendar: ReadingDayStatistics[] = []
  @Local private shownSections: number = StatisticsSection.Period
  private calendarScroller: Scroller = new Scroller()
  private pageActive: boolean = false
  private sectionFrame?: UiLayoutFrame

  aboutToAppear(): void {
    this.pageActive = true
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    const queueStore = new OfflineDownloadQueueStore(komaContentStorageBase(context), komaRuntimeStorageKey(context))
    try {
      const queueId = queueStore.rdbQueueId()
      void this.loadStatistics(context, queueStore, queueId)
    } catch (error) {
      // An unknown queue is not the same as an absent queue: the database
      // snapshot would otherwise silently omit downloaded chapters.
      DiagnosticLogger.exception('reading_statistics', 'queue_identity_failed', error as Error)
      void this.loadStatistics(context, queueStore, undefined, false)
    }
  }

  aboutToDisappear(): void {
    this.pageActive = false
    this.sectionFrame = undefined
  }

  private scheduleSection(): void {
    if (!this.pageActive || this.sectionFrame !== undefined || this.shownSections >= StatisticsSection.Library) return
    const frame = new UiLayoutFrame((): void => {
      if (this.sectionFrame !== frame || !this.pageActive) return
      this.sectionFrame = undefined
      // Each existing card stays in its final list position. Navigation and
      // the period control can paint before the heavier metrics and calendar.
      this.shownSections++
      this.scheduleSection()
    })
    this.sectionFrame = frame
    this.getUIContext().postFrameCallback(frame)
  }

  private async loadStatistics(
    context: common.UIAbilityContext,
    queueStore: OfflineDownloadQueueStore,
    queueId?: string,
    useSnapshot: boolean = true
  ): Promise<void> {
    const rdbSnapshot: ReadingStatisticsSnapshot | undefined = useSnapshot ?
      await loadReadingStatisticsFromRdb(context, queueId) : undefined
    if (!this.pageActive) return
    if (rdbSnapshot !== undefined) {
      this.sessions = rdbSnapshot.sessions
      this.libraryStatistics = rdbSnapshot.libraryStatistics
      this.refreshPeriod()
      return
    }
    const records = this.sessionStore?.listReadingSessions() ?? []
    const downloaded = new Set<string>()
    try {
      queueStore.load().forEach((entry: OfflineDownloadQueueEntry): void => {
        if (entry.status === OfflineDownloadStatus.DOWNLOADED) downloaded.add(JSON.stringify([entry.comicId, entry.chapterId]))
      })
    } catch (error) {
      DiagnosticLogger.exception('reading_statistics', 'fallback_queue_load_failed', error as Error)
    }
    if (this.sessionStore !== undefined) this.libraryStatistics = summarizeReadingLibrary(
      this.libraryStore?.listComicSummaries() ?? [], this.sessionStore, downloaded,
      (comicId: string): string[] => this.libraryStore?.listComicChapterIds(comicId) ?? [])
    DiagnosticLogger.info('reading_statistics', 'fallback_applied',
      `hasLibrary=${this.libraryStore !== undefined} hasSession=${this.sessionStore !== undefined}` +
      ` books=${this.libraryStatistics.books} sessions=${records.length}`)
    this.refreshPeriod(records)
  }

  private refreshPeriod(fallback?: ReadingSessionRecord[]): void {
    if (fallback !== undefined) this.sessions = indexReadingSessions(fallback)
    this.statistics = readingPeriodStatistics(this.sessions, this.period, this.selectedDate)
    this.calendar = readingCalendarDays(this.statistics, this.period, this.selectedDate)
  }

  private periodTitle(period: ReadingStatisticsPeriod): string { return s(`reading_statistics_${period}`) }
  private dateTitle(timestamp: number): string {
    const date = new Date(timestamp)
    return this.period === 'month' ? `${date.getFullYear()}-${`${date.getMonth() + 1}`.padStart(2, '0')}` : `${date.getFullYear()}`
  }
  private dateOptions(): number[] {
    const options = new Set<number>()
    const today = new Date()
    const month = this.period === 'month'
    options.add(new Date(today.getFullYear(), month ? today.getMonth() : 0, 1).getTime())
    for (const key of Object.keys(this.sessions.books)) {
      if (key === 'all' || key.includes('-') !== month) continue
      const parts = key.split('-')
      options.add(new Date(Number(parts[0]), month ? Number(parts[1]) - 1 : 0, 1).getTime())
    }
    return Array.from(options).sort((a: number, b: number): number => b - a)
  }
  private duration(value: number): string {
    if (value < 60000) return AppStrings.format('reading_statistics_seconds_value', Math.floor(value / 1000))
    const minutes = Math.floor(value / 60000)
    return AppStrings.format('reading_statistics_duration_value', Math.floor(minutes / 60), minutes % 60)
  }

  @Builder
  private PeriodMenu() {
    Menu() {
      ForEach(['all', 'month', 'year'], (key: string) => {
        MenuItem({ content: this.periodTitle(key as ReadingStatisticsPeriod) })
          .selected(this.period === key)
          .onClick((): void => { this.period = key as ReadingStatisticsPeriod; this.menuKey = ''; this.refreshPeriod() })
      })
    }
  }

  @Builder
  private DateMenu() {
    Menu() {
      ForEach(this.dateOptions(), (timestamp: number) => {
        MenuItem({ content: this.dateTitle(timestamp) })
          .selected(this.dateTitle(this.selectedDate) === this.dateTitle(timestamp))
          .onClick((): void => { this.selectedDate = timestamp; this.menuKey = ''; this.refreshPeriod() })
      })
    }
  }

  private calendarColumns(): number[] { return Array.from({ length: Math.ceil(this.calendar.length / CALENDAR_DAYS_PER_WEEK) },
    (_: Object, index: number): number => index) }
  private calendarDay(column: number, row: number): ReadingDayStatistics | undefined {
    return this.calendar[column * CALENDAR_DAYS_PER_WEEK + row]
  }
  private calendarOpacity(column: number, row: number): number {
    const day = this.calendarDay(column, row)
    return day === undefined ? 0 : day.pagesRead === 0 ? 0.12 : Math.min(1, 0.35 + day.durationMs / 3600000)
  }
  private showDay(column: number, row: number): void {
    const day = this.calendarDay(column, row)
    if (day !== undefined) komaShowToast(this.getUIContext(), komaToastOptions({ message:
      `${day.day} · ${this.duration(day.durationMs)} · ${AppStrings.format('reading_statistics_pages_value', day.pagesRead)}` }))
  }

  @Builder
  private ReadingCalendar() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      // Attach only once the real date range is available. The initial jump
      // belongs to this mount, so later updates cannot undo a user's scroll.
      if (this.calendar.length > 0) {
        List({ space: CALENDAR_DAY_GAP, scroller: this.calendarScroller }) {
          Repeat<number>(this.calendarColumns())
            .each((column: RepeatItem<number>) => {
              ListItem() {
                Column({ space: CALENDAR_DAY_GAP }) {
                  ForEach(CALENDAR_DAY_ROWS, (row: number) => {
                    Button({ type: ButtonType.Normal, stateEffect: true }) {}
                      .width(CALENDAR_DAY_SIZE).height(CALENDAR_DAY_SIZE).borderRadius(CALENDAR_DAY_RADIUS)
                      .backgroundColor(ThemeConstants.BRAND_PRIMARY).opacity(this.calendarOpacity(column.item, row))
                      .accessibilityText(this.calendarDay(column.item, row)?.day ?? '')
                      .onClick((): void => { this.showDay(column.item, row) })
                  }, (row: number): string => `${row}`)
                }
              }
              .width(CALENDAR_DAY_SIZE)
            })
            .key((column: number): string => `${column}`)
            .virtualScroll()
        }
        .listDirection(Axis.Horizontal).scrollBar(BarState.Off).width('100%')
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
        .height(CALENDAR_DAY_SIZE * CALENDAR_DAYS_PER_WEEK + CALENDAR_DAY_GAP * (CALENDAR_DAYS_PER_WEEK - 1))
        .onAttach((): void => {
          const lastWeek = Math.ceil(this.calendar.length / CALENDAR_DAYS_PER_WEEK) - 1
          this.calendarScroller.scrollToIndex(lastWeek, false, ScrollAlign.END)
        })
      }
      Text(`${this.calendar[0]?.day ?? ''} — ${this.calendar[this.calendar.length - 1]?.day ?? ''}`)
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor(ThemeConstants.TEXT_SECONDARY)
    }
    .width('100%').alignItems(HorizontalAlign.Start).padding(ThemeConstants.SPACE_MD)
  }

  @Builder
  private Content() {
    ListItem() {
      GroupedListSection() {
        KomaMenuListRow({ title: s('reading_statistics_period'), trailingText: this.periodTitle(this.period),
          trailingDropdown: true, showChevron: false, isMenuOpen: this.menuKey === 'period',
          action: (): void => { this.menuKey = this.menuKey === 'period' ? '' : 'period' },
          onDismiss: (): void => { if (this.menuKey === 'period') this.menuKey = '' },
          menuBuilderParam: (): void => { this.PeriodMenu() } })
        if (this.period !== 'all') {
          ListDivider()
          KomaMenuListRow({ title: this.periodTitle(this.period), trailingText: this.dateTitle(this.selectedDate),
            trailingDropdown: true, showChevron: false, isMenuOpen: this.menuKey === 'date',
            action: (): void => { this.menuKey = this.menuKey === 'date' ? '' : 'date' },
            onDismiss: (): void => { if (this.menuKey === 'date') this.menuKey = '' },
            menuBuilderParam: (): void => { this.DateMenu() } })
        }
      }
    }
    .onAppear(() => { this.scheduleSection() })
    if (this.shownSections >= StatisticsSection.Reading) {
      ListItem() {
        GroupedListSection({ title: s('reading_statistics_reading') }) {
          ConciseListRow({ title: s('reading_statistics_duration'), trailingText: this.duration(this.statistics.durationMs), showChevron: false })
          ListDivider()
          ConciseListRow({ title: s('reading_statistics_pages'), trailingText: `${this.statistics.pagesRead}`, showChevron: false })
          ListDivider()
          ConciseListRow({ title: s('reading_statistics_books'), trailingText: `${this.statistics.booksRead}`, showChevron: false })
        }
      }
    }
    if (this.shownSections >= StatisticsSection.Streaks) {
      ListItem() {
        GroupedListSection({ title: s('reading_statistics_streaks') }) {
          ConciseListRow({ title: s('reading_statistics_current_streak'), trailingText: AppStrings.format('reading_statistics_days_value', this.statistics.currentStreak), showChevron: false })
          ListDivider()
          ConciseListRow({ title: s('reading_statistics_longest_streak'), trailingText: AppStrings.format('reading_statistics_days_value', this.statistics.longestStreak), showChevron: false })
        }
      }
    }
    if (this.shownSections >= StatisticsSection.Calendar) {
      ListItem() { GroupedListSection({ title: s('reading_statistics_daily') }) { this.ReadingCalendar() } }
    }
    if (this.shownSections >= StatisticsSection.Library) {
      ListItem() {
        GroupedListSection({ title: s('reading_statistics_library') }) {
          ConciseListRow({ title: s('reading_statistics_total_books'), trailingText: `${this.libraryStatistics.books}`, showChevron: false })
          ListDivider()
          ConciseListRow({ title: s('reading_statistics_started_books'), trailingText: `${this.libraryStatistics.startedBooks}`, showChevron: false })
          ListDivider()
          ConciseListRow({ title: s('reading_statistics_completed_books'), trailingText: `${this.libraryStatistics.completedBooks}`, showChevron: false })
          ListDivider()
          ConciseListRow({ title: s('reading_statistics_total_chapters'), trailingText: `${this.libraryStatistics.chapters}`, showChevron: false })
          ListDivider()
          ConciseListRow({ title: s('reading_statistics_read_chapters'), trailingText: `${this.libraryStatistics.readChapters}`, showChevron: false })
          ListDivider()
          ConciseListRow({ title: s('reading_statistics_downloaded_chapters'), trailingText: `${this.libraryStatistics.downloadedChapters}`, showChevron: false })
        }
      }
    }
  }

  build() {
    if (this.languageState.effectiveLocale.length >= 0) SecondaryListScaffold({ content: (): void => { this.Content() } })
  }
}
