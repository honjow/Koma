import { common } from '@kit.AbilityKit'
import { textAiFailure } from '../components/TextAiActions'
import { CONTROL_CHANGE_MS, controlTransition, controlFeedback, KomaChangingText } from '../components/ui/KomaChangingText'
import { KomaActionButton } from '../components/ui/KomaActionButton'
import { KomaSheetPresentation, createKomaSheetPresentation } from '../components/KomaManagedSheet'
import { MigrationChapterMappingSheet } from '../components/MigrationChapterMappingSheet'
import { PreparedReadInspection } from '../model/SourceMangaMigrationService'
import { TitleAliasAiService, TitleAliases, TitleAliasInput, rankAliasesForTarget } from '../readerTranslation/services/TitleAliasAiService'
import { PrivateLibraryFailure, PrivateLibraryState } from '../components/PrivateLibraryState'
import { komaToastOptions, komaShowToast, komaAlertOptions, komaCustomDialogOptions } from '../theme/KomaPopupOptions'
import { AnimatorResult, CustomContentDialogV2, LengthMetrics } from '@kit.ArkUI'
import { appMotion } from '../state/AppMotion'
import { connectLibraryCoverLayout } from '../state/LibraryCoverLayoutState'
import { UiLayoutFrame } from '../utils/UiLayoutFrame'
import { AppStrings } from '../i18n/AppStrings'
import { Chapter, Comic } from '../model/ComicModels'
import { SourceManga } from '../model/SourceModels'
import { LibraryStore, InMemoryLibraryStore } from '../model/LibraryStore'
import { LibraryStorePersistenceService } from '../model/LibraryPersistence'
import type { MangaMigrationOptions } from '../model/SourceMangaMigration'
import { SourceRuntimeError } from '../model/SourceRuntimeError'
import { mihonMatchText } from '../model/MihonImportPlanning'
import { CrossSearchResultItem, CrossSearchSection } from '../model/CrossSearchService'
import { MangaMigrationProvider, MigrationCandidate, MigrationSource } from '../viewmodel/MangaMigrationProvider'
import { MangaMigrationSearchRouteParam } from '../common/RouterHelper'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { ConciseListRow } from '../components/ui/ConciseListRow'
import { KomaDialogActionRow, KomaDialogTextAction, KomaDialogWithPendingActions } from '../components/ui/KomaTextInputDialog'
import { GroupedListSection, ListDivider, SectionHeader } from '../components/ui/GroupedListSection'
import type { MangaGridCoverOptions } from '../components/MangaGridItem'
import { CachedCoverImage, NativeCoverImage, cachedCoverFailureKey, coverDecodeEdgeForDisplay } from '../components/CachedCoverImage'
import { parseComicZipPage } from '../import/ComicZipPage'
import { ThemeConstants } from '../theme/ThemeConstants'
import { connectLanguageState, LanguageState } from '../state/LanguageState'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { MigrationMatchOptions } from '../model/MangaMigrationPreferencesStore'
import { MangaMigrationRouteChromeState } from '../state/MangaMigrationRouteChromeState'
import { SearchRouteChromeState } from '../state/SearchRouteChromeState'
import { chooseMigrationCandidate, migrationSearchQueries, latestMigrationChapter } from '../model/MangaMigrationMatching'
import { SearchPage } from './SearchPage'

function s(key: string): string { return AppStrings.get(key) }

interface MigrationRowUpdate {
  alias?: string
  comic: Comic
  state: 'idle' | 'searching' | 'ready' | 'failed' | 'skipped' | 'done'
  target?: SourceManga
  error?: string
  errorSourceId?: string
  progressBlocked?: boolean
  unmatchedReadCount?: number
  targetComicId?: string
}

// ForEach keeps a row with the same comic ID. Its async result must update
// observed fields on that row, rather than leave the builder holding an old object.
@ObservedV2
class MigrationRow {
  comic: Comic
  @Trace state: 'idle' | 'searching' | 'ready' | 'failed' | 'skipped' | 'done' = 'idle'
  @Trace target?: SourceManga = undefined
  @Trace error?: string = undefined
  @Trace errorSourceId?: string = undefined
  @Trace progressBlocked: boolean = false
  @Trace unmatchedReadCount?: number = undefined
  @Trace targetComicId?: string = undefined

  @Trace retryingAlias: boolean = false
  @Trace alias?: string = undefined
  @Trace unmatched: number = 0
  @Trace approved?: Map<string, string> = undefined

  constructor(comic: Comic) { this.comic = comic }
}

// 条件插入会先让列表占满重搜条高度。沿用 ListDisclosureContent 的测量方式，
// 让提示和上间距一起展开，异步结果折返时从当前高度接续。
@ComponentV2
struct MigrationRevealSlot {
  @Require @Param expanded: boolean
  @BuilderParam content: () => void
  @Local private progress: number = 0
  @Local private mounted: boolean = false
  private animator?: AnimatorResult

  aboutToAppear(): void {
    this.mounted = this.expanded
    this.progress = this.expanded ? 1 : 0
  }

  private stop(): void {
    const previous = this.animator
    this.animator = undefined
    previous?.cancel()
  }

  aboutToDisappear(): void { this.stop() }

  @Monitor('expanded')
  private change(): void {
    this.stop()
    const begin = this.progress
    const end = this.expanded ? 1 : 0
    if (begin === end || connectLibraryCoverLayout().layoutMotion === 'off') {
      this.mounted = this.expanded
      this.progress = end
      return
    }
    const cold = this.expanded && !this.mounted
    this.mounted = true
    const ui = this.getUIContext()
    const animator = ui.createAnimator({
      duration: Math.max(1, appMotion().duration(CONTROL_CHANGE_MS * Math.abs(end - begin))),
      easing: 'ease-in-out', delay: 0, fill: 'forwards', direction: 'normal', iterations: 1, begin, end,
    })
    this.animator = animator
    animator.onFrame = (value: number): void => {
      if (this.animator === animator) this.progress = value
    }
    animator.onFinish = (): void => {
      if (this.animator !== animator) return
      this.animator = undefined
      this.progress = end
      if (!this.expanded) this.mounted = false
    }
    if (!cold) {
      animator.play()
      return
    }
    // 先完整布局一帧零高度。离页或反向后，旧回调不得再启动。
    ui.postFrameCallback(new UiLayoutFrame((): void => {
      if (this.animator !== animator) return
      ui.postFrameCallback(new UiLayoutFrame((): void => {
        if (this.animator === animator) animator.play()
      }))
    }))
  }

  onMeasureSize(_self: GeometryInfo, children: Measurable[], constraint: ConstraintSizeOptions): SizeResult {
    if (!this.mounted || children.length === 0) return { width: Number(constraint.minWidth) || 0, height: 0 }
    const content = children[0].measure(constraint)
    return { width: content.width, height: content.height * this.progress }
  }

  onPlaceChildren(_self: GeometryInfo, children: Layoutable[], _constraint: ConstraintSizeOptions): void {
    children[0]?.layout({ x: 0, y: 0 })
  }

  build() {
    if (this.mounted) {
      Column() {
        this.content()
      }.width('100%')
        // 0–1 vp 只触发逐帧重测，不撑高操作栏。
        .constraintSize({ minHeight: this.progress })
        .opacity(this.progress).clip(true)
        .hitTestBehavior(this.expanded ? HitTestMode.Default : HitTestMode.None)
        .accessibilityLevel(this.expanded ? 'auto' : 'no-hide-descendants')
    }
  }
}

// 迁移卡两侧共享固定尺寸。封面身份与 MangaGridItem 一致，服务端书源不能走本机运行时。
@ComponentV2
struct MigrationCoverThumb {
  @Require @Param manga: SourceManga
  @Param coverOptions: MangaGridCoverOptions | undefined = undefined
  @Local failedKey: string = ''
  private retryOnReturn: boolean = false

  private markFailure(key: string): () => void {
    return (): void => { if (this.failureKey() === key) this.failedKey = key }
  }

  private runtimeId(): string {
    return this.coverOptions?.remoteServerId ? '' : this.manga.sourceId
  }

  private failureKey(): string {
    return cachedCoverFailureKey(this.manga.coverUrl ?? '', this.runtimeId(), this.coverOptions?.imageId ?? this.manga.id,
      this.coverOptions?.sourceKind, this.coverOptions?.remoteServerId, this.manga.url, this.manga.coverHeaders)
  }

  build() {
    Stack() {
      SymbolGlyph(this.coverOptions?.folder ? $r('sys.symbol.folder') : $r('sys.symbol.book'))
        .fontSize(ThemeConstants.FONT_SIZE_H2).fontColor([ThemeConstants.TEXT_TERTIARY])
      if ((this.manga.coverUrl ?? '').length > 0) {
        if (this.coverOptions?.nativeImage === true && parseComicZipPage(this.manga.coverUrl ?? '') === undefined) {
          if (this.failedKey !== this.failureKey()) {
            NativeCoverImage({ uri: this.manga.coverUrl ?? '', onError: this.markFailure(this.failureKey()) })
          }
        } else {
          CachedCoverImage({
            uri: this.manga.coverUrl ?? '',
            coverOwnerId: JSON.stringify([this.coverOptions?.remoteServerId, this.manga.sourceId, this.manga.id]),
            objectFit: ImageFit.Cover,
            decodeMaxEdge: coverDecodeEdgeForDisplay(this.getUIContext(), 54),
            sourceRuntimeId: this.runtimeId(),
            sourceImageId: this.coverOptions?.imageId ?? this.manga.id,
            sourceMangaUrl: this.manga.url ?? '',
            sourceCoverHeaders: this.manga.coverHeaders,
            sourceKind: this.coverOptions?.sourceKind,
            remoteServerId: this.coverOptions?.remoteServerId ?? '',
          })
        }
      }
    }
    .width(40).height(54).backgroundColor(ThemeConstants.COVER_PLACEHOLDER)
    .borderRadius(ThemeConstants.RADIUS_COVER).clip(true)
    .onVisibleAreaChange([0.01], (visible: boolean): void => {
      if (!visible) {
        this.retryOnReturn = this.failedKey === this.failureKey()
      } else if (this.retryOnReturn) {
        this.retryOnReturn = false
        this.failedKey = ''
      }
    })
  }
}

@ComponentV2
struct MigrationComparisonSide {
  @Require @Param manga: SourceManga
  @Param coverOptions: MangaGridCoverOptions | undefined = undefined
  @Require @Param sourceName: string
  @Param summary: string | undefined = undefined
  @Event preview: (manga: SourceManga) => void = () => {}

  build() {
    Row({ space: 6 }) {
      MigrationCoverThumb({ manga: this.manga, coverOptions: this.coverOptions })
      Column({ space: 2 }) {
        Text(this.manga.title)
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontWeight(FontWeight.Medium).fontColor(ThemeConstants.TEXT_PRIMARY)
          .wordBreak(WordBreak.BREAK_WORD)
        Text(this.sourceName)
          .fontSize(ThemeConstants.FONT_SIZE_TAG).fontColor(ThemeConstants.TEXT_SECONDARY)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.summary !== undefined) {
          Text(this.summary)
            .fontSize(ThemeConstants.FONT_SIZE_TAG).fontColor(ThemeConstants.TEXT_SECONDARY)
            .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.width('100%').alignItems(VerticalAlign.Top).onClick((): void => this.preview(this.manga))
  }
}

@ComponentV2
export struct MangaMigrationPage {
  @Require @Param provider: MangaMigrationProvider
  @Param fromMihon: boolean = false
  @Param initialSources: string[] = []
  @Param initialMatchOptions: MigrationMatchOptions = { deepSearch: false, prioritizeChapters: false }
  @Param chrome: MangaMigrationRouteChromeState = new MangaMigrationRouteChromeState()
  @Param libraryStore: LibraryStore = new InMemoryLibraryStore()
  @Param persistence?: LibraryStorePersistenceService = undefined
  @Event onOpenTextAi: () => void = () => {}
  @Local private mappingSheet: KomaSheetPresentation = createKomaSheetPresentation()
  @Local private mappingPlan?: PreparedReadInspection = undefined
  @Local private mappingRow?: MigrationRow = undefined
  @Local private aliasBusy: boolean = false
  private aliasRun: number = 0
  private abortAliases?: () => void
  @Event onComplete: (targetIds: string[]) => void = () => {}
  @Event onBusyChanged: (busy: boolean) => void = () => {}
  @Event onOpenSearch: (param: MangaMigrationSearchRouteParam) => void = () => {}
  @Local private languageState: LanguageState = connectLanguageState()
  @Local private stage: string = 'sources'
  @Local private sourceLoading: boolean = false
  @Local private sourceFailure?: PrivateLibraryFailure = undefined
  @Local private sources: MigrationSource[] = []
  @Local private selectedSources: string[] = []
  @Local private rows: MigrationRow[] = []
  @Local private readProgress: boolean = true
  @Local private categories: boolean = true
  @Local private committing: boolean = false
  @Local private starting: boolean = false
  @Local private deepSearch: boolean = false
  @Local private prioritizeChapters: boolean = false
  @Local private singleConfirmationShown: boolean = false
  private singleDialogId: number = -1
  @Local private searchComicId: string = ''
  private batchSearch?: SearchRouteChromeState
  private initialized: boolean = false
  private handledCommandSeq: number = 0
  private prepared: Map<string, MigrationCandidate> = new Map()
  private generations: Map<string, number> = new Map()
  private matchingRun: number = 0
  private active: boolean = false
  private scroller: Scroller = new Scroller()

  aboutToAppear(): void {
    this.active = true
    if (this.initialized) return
    this.initialized = true
    this.sources = this.provider.sources
    this.rows = this.provider.originals.map((comic: Comic): MigrationRow => new MigrationRow(comic))
    this.selectedSources = this.initialSources.filter((id: string): boolean =>
      this.sources.some((source: MigrationSource): boolean => source.sourceId === id))
    if (this.fromMihon && this.rows.length === 1) {
      const originalName = this.rows[0].comic.sourceMetadata?.sourceName?.trim()
      const suggested = this.sources.filter((source: MigrationSource): boolean =>
        source.displayName === originalName || source.label(this.languageState.effectiveLocale) === originalName)
      if (suggested.length === 1) this.selectedSources = [suggested[0].sourceId]
    }
    this.deepSearch = this.initialMatchOptions.deepSearch
    this.prioritizeChapters = this.initialMatchOptions.prioritizeChapters
    if (this.provider.loadSources) void this.loadSources()
    if (this.fromMihon && this.rows.length === 1 &&
      (this.selectedSources.length > 0 || this.mihonShelfMatches(this.rows[0].comic).length > 0)) {
      this.searchManually(this.rows[0])
      return
    }
    this.syncChrome()
  }

  private async loadSources(): Promise<void> {
    if (!this.provider.loadSources || this.sourceLoading) return
    this.sourceFailure = undefined
    // Show the authenticated session's rows immediately. Always reconcile
    // the Web catalogue, without restoring an order the user just changed.
    this.sourceLoading = this.sources.length === 0
    const previous = this.selectedSources
    try {
      const sources = await this.provider.loadSources()
      if (!this.active) return
      this.sources = sources
      const order = previous === this.selectedSources && this.stage === 'sources' ? this.initialSources : this.selectedSources
      this.selectedSources = order.filter((id: string): boolean =>
        sources.some((row: MigrationSource): boolean => row.sourceId === id))
    } catch (error) {
      if (this.active && !this.sources.length) this.sourceFailure = { titleKey: 'migration_preferences_load_failed',
        message: this.failureText(error as Object), retry: (): Promise<void> => this.loadSources() }
    } finally {
      this.sourceLoading = false
      if (this.active) this.syncChrome()
    }
  }

  aboutToDisappear(): void {
    this.active = false
    this.mappingSheet.requestClose()
    this.mappingRow = undefined
    this.mappingPlan = undefined
    this.stopAliases()
    this.closeSingleConfirmation()
  }

  private localAi(): boolean { return !this.fromMihon && this.provider.catalog === undefined }

  private aliasBook(row: MigrationRow): TitleAliasInput | undefined {
    return this.localAi() ? { title: row.comic.title, author: row.comic.author } : undefined
  }

  private aliasLanguage(): string {
    return this.selected().find((source: MigrationSource): boolean => !!source.languageCode)?.languageCode ?? ''
  }

  private stopAliases(): void {
    this.aliasRun++
    this.abortAliases?.()
    this.abortAliases = undefined
    this.aliasBusy = false
    for (const row of this.rows) row.retryingAlias = false
  }

  private async retryAliases(rows: MigrationRow[]): Promise<void> {
    const ui = this.getUIContext()
    if (this.aliasBusy) {
      ui.animateTo(controlFeedback(), (): void => this.stopAliases())
      return
    }
    if (!this.localAi() || this.committing || this.stage !== 'matches') return
    // Keep failed rows actionable. A native retry, skip or manual selection
    // supersedes the reserved generation even while its batch is in flight.
    const pending = rows.filter((row: MigrationRow): boolean => row.state === 'failed')
    const generations = pending.map((row: MigrationRow): number => this.generations.get(row.comic.id) ?? 0)
    const run = ++this.aliasRun
    const current = (): boolean => this.active && this.stage === 'matches' && run === this.aliasRun
    const valid = (row: MigrationRow): boolean => current() && row.state === 'failed' &&
      (this.generations.get(row.comic.id) ?? 0) === generations[pending.indexOf(row)]
    ui.animateTo(controlFeedback(), (): void => {
      this.aliasBusy = true
      for (const row of pending) row.retryingAlias = true
    })
    try {
      for (let i = 0; current() && i < pending.length; i += 10) {
        const group = pending.slice(i, i + 10).filter(valid)
        if (!group.length) continue
        const results = await TitleAliasAiService.generateBatch(ui.getHostContext() as common.UIAbilityContext,
          group.map((row: MigrationRow): TitleAliasInput => ({ title: row.comic.title, author: row.comic.author })),
          this.aliasLanguage(), { current, registerCancel: (cancel: () => void): void => { this.abortAliases = cancel } })
        for (let j = 0; current() && j < group.length; j++) {
          const row = group[j]
          if (!valid(row)) continue
          await this.matchAliases(row, results[j], (): boolean => valid(row))
          if (current()) ui.animateTo(controlFeedback(), (): void => { row.retryingAlias = false })
        }
      }
    } catch (error) {
      if (current()) textAiFailure(ui, error as Error, this.onOpenTextAi)
    } finally {
      if (run === this.aliasRun) ui.animateTo(controlFeedback(), (): void => this.stopAliases())
    }
  }

  private async matchAliases(row: MigrationRow, aliases: TitleAliases, current: () => boolean): Promise<void> {
    let best: MigrationCandidate | undefined
    let selected: SourceManga | undefined
    let used = ''
    for (const source of this.selected()) {
      for (const alias of rankAliasesForTarget(aliases, source.languageCode ?? '')) {
        if (!current()) return
        try {
          const hits = await this.provider.search(source.sourceId, alias, current)
          if (!current()) return
          const target = chooseMigrationCandidate(alias, hits.manga.filter((manga: SourceManga): boolean =>
            manga.sourceId !== this.provider.sourceId(row.comic) || manga.id !== row.comic.remoteResourceId), false)
          if (!target) continue
          const candidate = await this.provider.prepare(row.comic, target, current)
          if (!current()) return
          if (!best || (latestMigrationChapter(candidate.comic.chapters) ?? 0) > (latestMigrationChapter(best.comic.chapters) ?? 0)) {
            best = candidate
            selected = target
            used = alias
          }
          break
        } catch (_) {
          // Keep the row's original retry/verification route on source failure.
          break
        }
      }
      if (best && !this.prioritizeChapters) break
    }
    if (!current() || !best || !selected) return
    this.prepared.set(row.comic.id, best)
    this.updateRow(row.comic.id, { comic: row.comic, state: 'ready', target: selected, alias: used })
  }

  private inspect(row: MigrationRow, state: string = row.state, enabled: boolean = this.readProgress): PreparedReadInspection | undefined {
    if (!enabled || state !== 'ready') return undefined
    try {
      return this.prepared.get(row.comic.id)?.inspectReadPlan?.()
    } catch (_) {
      // A removed original cannot be previewed. The write path checks it again.
      return undefined
    }
  }

  // A retry of the same destination can return a different catalogue.
  // Recheck approvals before displaying their count and before reusing the draft.
  private refreshDraft(row: MigrationRow, plan?: PreparedReadInspection): number {
    if (!plan) return 0
    const approved = row.approved
    if (approved && approved.size > 0) {
      const sources = new Set<string>(plan.inspection.unmatched.map((c: Chapter): string => c.id))
      const targets = new Set<string>(plan.target.chapters.map((c: Chapter): string => c.id))
      const valid = new Map<string, string>()
      approved.forEach((target: string, source: string): void => {
        if (sources.has(source) && !plan.inspection.occupiedTargetIds.has(target) && targets.delete(target)) {
          valid.set(source, target)
        }
      })
      if (valid.size !== approved.size) row.approved = valid
    }
    return plan.inspection.unmatched.length
  }

  private mappingLabel(row: MigrationRow): string {
    const count = row.approved?.size ?? 0
    if (count === row.unmatched && count > 0) return s('text_ai_mapping_done').replace('%s', String(count))
    return count ? s('text_ai_mapping_applied').replace('%s', String(count)).replace('%s', String(row.unmatched - count)) :
      s('text_ai_mapping_pending').replace('%s', String(row.unmatched))
  }

  private openMapping(row: MigrationRow): void {
    if (this.committing || !this.mappingSheet.canOpen || this.mappingRow) return
    const plan = this.inspect(row)
    if (!plan?.inspection.unmatched.length) {
      row.unmatched = 0
      row.approved = undefined
      return
    }
    row.unmatched = this.refreshDraft(row, plan)
    this.mappingPlan = plan
    this.mappingRow = row
    if (this.rows.length === 1) this.closeSingleConfirmation()
    else this.mappingSheet.open()
  }

  private mappingClosed(settings: boolean): void {
    this.mappingPlan = undefined
    this.mappingRow = undefined
    if (!this.active || !this.chrome.visible) return
    if (settings) this.onOpenTextAi()
    else if (this.rows.length === 1) this.showSingleConfirmation()
  }

  @Builder
  private aliasButton() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      KomaActionButton({ fillColor: ThemeConstants.SOFT_TINT, contentColor: ThemeConstants.BRAND_PRIMARY,
        fullWidth: true, icon: $r('sys.symbol.AI'), animateContent: true,
        label: this.aliasBusy ? s('common_cancel') : s('text_ai_alias_batch').replace('%s', String(this.chrome.failedCount)),
        isEnabled: !this.committing, action: (): void => { void this.retryAliases(this.rows) } })
      KomaChangingText({ value: s(this.aliasBusy ? 'text_ai_alias_searching' : 'text_ai_alias_batch_hint'),
        textSize: ThemeConstants.FONT_SIZE_CAPTION, ink: ThemeConstants.TEXT_SECONDARY, lines: undefined })
    }.width('100%').padding({ top: ThemeConstants.SPACE_SM - 2 })
  }

  private syncChrome(): void {
    this.chrome.stage = this.stage
    this.chrome.busy = this.committing || this.starting
    this.chrome.canContinue = !this.chrome.busy && this.selectedSources.length > 0 && this.rows.length > 0
    this.chrome.readyCount = this.readyCount()
    this.chrome.failedCount = this.rows.filter((row: MigrationRow): boolean => row.state === 'failed').length
    this.chrome.searchingCount = this.rows.filter((row: MigrationRow): boolean => row.state === 'searching').length
    this.syncSearchVisibility()
  }

  @Monitor('chrome.visible', 'singleConfirmationShown', 'mappingRow')
  private syncSearchVisibility(): void {
    if (!this.chrome.visible && this.aliasBusy) this.stopAliases()
    this.chrome.search.visible = this.chrome.visible && this.stage === 'search' && !this.singleConfirmationShown && !this.mappingRow
  }

  @Monitor('chrome.commandSeq')
  private handleTitleCommand(): void {
    if (this.chrome.commandSeq <= this.handledCommandSeq || this.chrome.busy) return
    this.handledCommandSeq = this.chrome.commandSeq
    if (this.chrome.command === 'continue' && this.stage === 'sources') void this.startMatching()
    else if (this.chrome.command === 'copy' && this.readyCount() > 0) this.confirm(true)
    else if (this.chrome.command === 'move' && this.readyCount() > 0) this.confirm(false)
    else if (this.chrome.command === 'finish') this.finish()
    else if (this.chrome.command === 'retryFailed') void this.runMatches(this.rows.filter((row: MigrationRow): boolean => row.state === 'failed'), true)
    else if (this.chrome.command === 'sources') {
      this.stopAliases()
      this.matchingRun += 1
      this.rows.filter((row: MigrationRow): boolean => row.state === 'searching').forEach((row: MigrationRow): void => {
        this.generations.set(row.comic.id, (this.generations.get(row.comic.id) ?? 0) + 1)
        this.updateRow(row.comic.id, { comic: row.comic, state: 'idle' })
      })
      this.stage = 'sources'
      this.scroller.scrollTo({ xOffset: 0, yOffset: 0 })
      this.syncChrome()
    }
  }

  private saveSelectedSources(): Promise<void> {
    if (this.fromMihon) return Promise.resolve()
    return this.provider.preferences.save(this.selectedSources)
  }

  private showSaveFailure(): void {
    komaShowToast(this.getUIContext(), komaToastOptions({ message: s('migration_save_failed') }))
  }

  private saveMatchOptions(): void {
    void this.provider.preferences
      .saveOptions({ deepSearch: this.deepSearch, prioritizeChapters: this.prioritizeChapters })
      .catch((): void => { this.showSaveFailure() })
  }

  private moveSource(from: number, to: number): void {
    if (this.starting || from === to) return
    const sources = this.selectedSources.slice()
    const moved = sources.splice(from, 1)
    sources.splice(to, 0, moved[0])
    this.selectedSources = sources
    void this.saveSelectedSources().catch((): void => { this.showSaveFailure() })
  }

  private updateRow(id: string, next: MigrationRowUpdate): void {
    const row = this.rows.find((value: MigrationRow): boolean => value.comic.id === id)
    if (!this.active || row === undefined) return
    // Keep a confirmed draft across a failed write and a retry of that exact destination.
    const sameTarget = !!row.target && !!next.target && row.target.sourceId === next.target.sourceId &&
      row.target.id === next.target.id
    const unmatched = this.refreshDraft(row, this.inspect(row, next.state))
    const publish = (): void => {
      row.state = next.state
      row.target = next.target
      row.error = next.error
      row.errorSourceId = next.errorSourceId
      row.progressBlocked = next.progressBlocked === true
      row.unmatchedReadCount = next.unmatchedReadCount
      row.targetComicId = next.targetComicId
      row.retryingAlias = false
      row.alias = next.alias
      if (!sameTarget || next.state === 'done') row.approved = undefined
      row.unmatched = unmatched
      // 最后一项失败消失或再出现时，顶部重搜条与行内容要在同一次布局动画中更新。
      this.syncChrome()
    }
    if (this.localAi()) this.getUIContext().animateTo(controlFeedback(), publish)
    else publish()
  }

  private toggleSource(id: string): void {
    this.selectedSources = this.selectedSources.includes(id)
      ? this.selectedSources.filter((value: string): boolean => value !== id) : this.selectedSources.concat([id])
    this.syncChrome()
    void this.saveSelectedSources().catch((): void => { this.showSaveFailure() })
  }

  private selected(): MigrationSource[] {
    return this.selectedSources.map((id: string): MigrationSource | undefined =>
      this.sources.find((source: MigrationSource): boolean => source.sourceId === id))
      .filter((source: MigrationSource | undefined): boolean => source !== undefined) as MigrationSource[]
  }

  @Computed
  get availableSources(): MigrationSource[] {
    return this.sources.filter((source: MigrationSource): boolean =>
      !this.selectedSources.includes(source.sourceId))
  }

  private sourceName(id: string, fallback: string = ''): string {
    return this.provider.sourceName(id, fallback)
  }

  private originalManga(comic: Comic): SourceManga {
    return { id: comic.remoteResourceId ?? comic.id, sourceId: this.provider.sourceId(comic), title: comic.title,
      coverUrl: comic.coverUri, url: comic.sourcePath }
  }

  private mihonShelfMatches(comic: Comic): Comic[] {
    return this.provider.shelfMatches?.(comic) ?? []
  }

  private mihonShelfResults(query: string): CrossSearchSection | undefined {
    if (!this.fromMihon) return undefined
    const row = this.rows.find((item: MigrationRow): boolean => item.comic.id === this.searchComicId)
    if (row === undefined || mihonMatchText(query) !== mihonMatchText(row.comic.title)) return undefined
    const matches = this.mihonShelfMatches(row.comic)
    if (matches.length === 0) return undefined
    const title = s('tab_library')
    const items = matches.map((comic: Comic): CrossSearchResultItem => ({
      id: comic.id, title: comic.title, subtitle: '', sourceKind: 'local', sourceLabel: title,
      coverUri: comic.coverUri, localComicId: comic.id,
      sourceId: comic.sourceRuntimeId, sourceMangaId: comic.remoteResourceId, sourceMangaUrl: comic.sourcePath,
    }))
    return { id: 'migration-shelf', title, sourceKind: 'local', loading: false,
      state: 'ready', resultCount: items.length, diagnosticCode: '', errorText: '', items }
  }

  private failureText(error: Object): string {
    if (error instanceof SourceRuntimeError) return error.userTextFor(s('migration_failed'))
    const code = (error as Error).message
    if (code === 'migration_catalog_unavailable') return s('migration_catalog_unavailable')
    if (code === 'migration_same_manga') return s('migration_same_manga')
    if (code === 'migration_source_changed') return s('migration_source_changed')
    return this.provider.failure?.(error as Error) ?? s('migration_failed')
  }

  private async match(row: MigrationRow, run?: number): Promise<void> {
    const id = row.comic.id
    const generation = (this.generations.get(id) ?? 0) + 1
    this.generations.set(id, generation)
    // Manual selection is another view of the same batch; other rows keep
    // matching while it is open. Changing sources invalidates matchingRun.
    const current = (): boolean => this.active && this.stage !== 'sources' && this.generations.get(id) === generation &&
      (run === undefined || run === this.matchingRun)
    this.prepared.delete(id)
    this.updateRow(id, { comic: row.comic, state: 'searching' })
    let errorText = ''
    let errorSource = ''
    let best: MigrationCandidate | undefined = undefined
    let bestManga: SourceManga | undefined = undefined
    for (const source of this.selected()) {
      if (!current()) return
      try {
        const candidates: SourceManga[] = []
        for (const query of migrationSearchQueries(row.comic.title, this.deepSearch)) {
          if (!current()) return
          const result = await this.provider.search(source.sourceId, query, current)
          if (!current()) return
          result.manga.forEach((manga: SourceManga): void => {
            if ((manga.sourceId !== this.provider.sourceId(row.comic) || manga.id !== row.comic.remoteResourceId) &&
              !candidates.some((value: SourceManga): boolean => value.id === manga.id)) candidates.push(manga)
          })
        }
        const selected = chooseMigrationCandidate(row.comic.title, candidates, this.deepSearch)
        if (selected === undefined) continue
        const target = await this.provider.prepare(row.comic, selected, current)
        if (!current()) return
        if (best === undefined || (latestMigrationChapter(target.comic.chapters) ?? 0) > (latestMigrationChapter(best.comic.chapters) ?? 0)) {
          best = target
          bestManga = selected
        }
        if (!this.prioritizeChapters) break
      } catch (error) {
        errorText = this.failureText(error as Object)
        errorSource = source.sourceId
      }
    }
    if (!current()) return
    if (best !== undefined && bestManga !== undefined) {
      this.prepared.set(id, best)
      this.updateRow(id, { comic: row.comic, state: 'ready', target: bestManga })
    } else this.updateRow(id, { comic: row.comic, state: 'failed', error: errorText || s('migration_no_match'), errorSourceId: errorSource })
  }

  private async startMatching(): Promise<void> {
    if (!this.chrome.canContinue || this.starting) return
    this.starting = true
    this.syncChrome()
    try { await this.saveSelectedSources() }
    catch (_) { this.showSaveFailure(); return }
    finally { this.starting = false; this.syncChrome() }
    if (!this.active) return
    this.scroller.scrollTo({ xOffset: 0, yOffset: 0 })
    this.stage = 'matches'
    this.syncChrome()
    if (this.rows.length === 1) { this.searchManually(this.rows[0]); return }
    if (this.fromMihon) return
    const pending = this.rows.filter((row: MigrationRow): boolean => row.state !== 'done' && row.state !== 'skipped')
    await this.runMatches(pending)
  }

  private async runMatches(pending: MigrationRow[], retryFailed: boolean = false): Promise<void> {
    if (this.committing) return
    const run = ++this.matchingRun
    // Reserve each row at queue time. Skipping or choosing by hand while
    // earlier searches occupy both workers cancels the queued attempt.
    const retryTargets = new Map<string, SourceManga>()
    const queued = pending.map((row: MigrationRow): number => {
      const id = row.comic.id
      // A migration may already have reached the server before a lost
      // receipt. Keep its exact manual destination on a failed-only retry.
      if (this.provider?.retrySelectedTarget && row.state === 'failed' && row.target && retryFailed) {
        retryTargets.set(id, row.target)
      }
      this.prepared.delete(id)
      this.updateRow(id, { comic: row.comic, state: 'searching', target: retryTargets.get(id) })
      return this.generations.get(id) ?? 0
    })
    let next = 0
    const worker = async (): Promise<void> => {
      while (this.active && run === this.matchingRun && next < pending.length) {
        const index = next++
        const row = pending[index]
        if (queued[index] !== (this.generations.get(row.comic.id) ?? 0)) continue
        const selected = retryTargets.get(row.comic.id)
        if (selected) await this.selectTarget(row.comic, selected)
        else await this.match(row, run)
      }
    }
    // Source calls still pass through the shared per-source admission owner.
    await Promise.all([worker(), worker()])
  }

  private searchManually(row: MigrationRow): void {
    if (this.committing) return
    // Entering search is not a choice. A cancelled picker must not strand
    // the interrupted work at idle. selectTarget takes over on actual choice.
    if (this.rows.length > 1) {
      // The review stays mounted while the search destination is on top.
      // Matches, transfer options and scroll position belong to the review.
      const chrome = new SearchRouteChromeState(false)
      const previousQuery = this.searchComicId === row.comic.id ? this.batchSearch?.query : undefined
      chrome.submitQuery(previousQuery ?? row.comic.title)
      this.searchComicId = row.comic.id
      this.batchSearch = chrome
      this.onOpenSearch({
        chrome, aliasBook: this.aliasBook(row), languageCode: this.aliasLanguage(), onOpenTextAi: this.onOpenTextAi,
        sourceIds: this.selectedSources.slice(), catalog: this.provider.catalog,
        fromMihon: this.fromMihon,
        onChooseSources: (): void => { this.chrome.request('sources') },
        onShelfResults: (query: string): CrossSearchSection | undefined => this.mihonShelfResults(query),
        onMangaSelected: (manga: SourceManga): void => { void this.selectTarget(row.comic, manga) },
      })
      return
    }
    const query = this.searchComicId === row.comic.id ? this.chrome.search.query : row.comic.title
    this.searchComicId = row.comic.id
    this.chrome.search.submitQuery(query)
    this.stage = 'search'
    this.syncChrome()
  }

  private selectSearchTarget(manga: SourceManga): void {
    const row = this.rows.find((item: MigrationRow): boolean => item.comic.id === this.searchComicId)
    if (row === undefined || this.committing) return
    void this.selectTarget(row.comic, manga)
  }

  private async selectTarget(comic: Comic, manga: SourceManga): Promise<void> {
    const id = comic.id
    const generation = (this.generations.get(id) ?? 0) + 1
    this.generations.set(id, generation)
    const current = (): boolean => this.active && this.generations.get(id) === generation
    this.prepared.delete(id)
    this.updateRow(id, { comic, target: manga, state: 'searching' })
    if (this.rows.length === 1) {
      this.showSingleConfirmation()
    }
    try {
      if (this.provider.sourceId(comic) === manga.sourceId && comic.remoteResourceId === manga.id) throw new Error('migration_same_manga')
      const prepared = await this.provider.prepare(comic, manga, current)
      if (!current()) return
      this.prepared.set(id, prepared)
      this.updateRow(id, { comic, target: manga, state: 'ready' })
    } catch (error) {
      if (current()) this.updateRow(id, { comic, target: manga, state: 'failed',
        error: this.failureText(error as Object), errorSourceId: manga.sourceId })
    }
  }

  private skip(row: MigrationRow): void {
    this.generations.set(row.comic.id, (this.generations.get(row.comic.id) ?? 0) + 1)
    this.prepared.delete(row.comic.id)
    this.updateRow(row.comic.id, { comic: row.comic, state: 'skipped' })
  }

  private setReadProgress(value: boolean): void {
    if (this.committing || value === this.readProgress) return
    const counts = this.rows.map((row: MigrationRow): number =>
      this.refreshDraft(row, this.inspect(row, row.state, value)))
    this.getUIContext().animateTo(controlFeedback(), (): void => {
      this.readProgress = value
      this.rows.forEach((row: MigrationRow, i: number): void => { row.unmatched = counts[i] })
    })
    if (value) return
    // Keep the exact chosen destination. The next confirmation still checks
    // both catalogues. A transport or write failure always needs a fresh retry.
    for (const row of this.rows) {
      if (row.state !== 'failed' || !row.progressBlocked || !this.prepared.has(row.comic.id)) continue
      row.progressBlocked = false
      row.error = undefined
      row.state = 'ready'
    }
    this.syncChrome()
  }

  private readyCount(): number { return this.rows.filter((row: MigrationRow): boolean => row.state === 'ready').length }

  private readySelection(): Map<string, MigrationCandidate> {
    const selection = new Map<string, MigrationCandidate>()
    for (const row of this.rows) {
      const target = this.prepared.get(row.comic.id)
      if (row.state === 'ready' && target) selection.set(row.comic.id, target)
    }
    return selection
  }

  private confirmationTitle(title: string): string {
    const scope = this.provider.confirmationScope?.()
    return scope ? scope + ' · ' + title : title
  }

  private confirm(copy: boolean): void {
    // A slow match can finish behind this dialog. Only confirmed rows and
    // their exact prepared destinations belong to this action.
    const selection = this.readySelection()
    if (!selection.size) return
    const action = s(this.fromMihon ? 'mihon_import_match_action' : copy ? 'migration_copy' : 'migration_move')
    this.getUIContext().showAlertDialog(komaAlertOptions({ title: this.confirmationTitle(action),
      message: s(this.fromMihon ? 'mihon_import_link_confirm' :
        copy ? 'migration_copy_confirm' : 'migration_move_confirm').replace('%s', `${selection.size}`),
      autoCancel: true,
      primaryButton: { value: s('common_cancel'), action: () => {} },
      secondaryButton: { value: action, action: () => { void this.commit(copy, selection) } },
    }))
  }

  private async commit(copy: boolean, selection: Map<string, MigrationCandidate> = this.readySelection()): Promise<void> {
    if (this.committing || !selection.size || !this.active) return
    this.stopAliases()
    this.committing = true
    this.syncChrome()
    this.onBusyChanged(true)
    const options: MangaMigrationOptions = { copy, readProgress: this.readProgress, categories: this.categories }
    const destinations = new Set<string>()
    const conflicts = new Set<string>()
    if (this.provider.distinctDestinations) {
      for (const row of this.rows) if (row.targetComicId) destinations.add(row.targetComicId)
      for (const selected of Array.from(selection.values())) {
        if (destinations.has(selected.comic.id)) conflicts.add(selected.comic.id)
        destinations.add(selected.comic.id)
      }
    }
    try {
      for (const row of this.rows) {
        const id = row.comic.id
        const target = selection.get(id)
        if (!this.active) break
        if (!target) continue
        const current = (): boolean => this.active && row.state === 'ready' && this.prepared.get(id) === target
        if (!current()) continue
        try {
          if (conflicts.has(target.comic.id)) throw new Error('migration_same_manga')
          const result = await target.commit(options, current, options.readProgress ? row.approved : undefined)
          this.updateRow(id, { comic: row.comic, target: row.target, state: 'done',
            unmatchedReadCount: result.unmatchedReadCount, targetComicId: result.targetComicId })
        } catch (error) {
          this.updateRow(id, { comic: row.comic, target: row.target, state: 'failed',
            error: this.failureText(error as Object),
            progressBlocked: options.readProgress && this.provider.canRetryWithoutProgress?.(error as Error) === true })
        } finally { this.provider.libraryChanged?.() }
      }
    } finally {
      this.committing = false
      this.syncChrome()
      this.onBusyChanged(false)
      if (this.rows.length === 1 && this.rows[0].state === 'done') {
        this.closeSingleConfirmation()
        const unmatched = this.rows[0].unmatchedReadCount ?? 0
        if (unmatched > 0 && this.provider.unmatchedNotice) {
          komaShowToast(this.getUIContext(), komaToastOptions({ message: this.provider.unmatchedNotice(unmatched) }))
        }
        this.finish()
      }
    }
  }

  private finish(): void {
    const ids: string[] = []
    this.rows.filter((row: MigrationRow): boolean => row.state === 'done').forEach((row: MigrationRow): void => {
      if (row.targetComicId !== undefined && !ids.includes(row.targetComicId)) ids.push(row.targetComicId)
    })
    DiagnosticLogger.info('manga_migration', 'finish', `targets=${ids.length}`)
    this.onComplete(ids)
  }

  private verify(row: MigrationRow): void {
    const sourceId = row.errorSourceId ?? row.target?.sourceId ?? ''
    this.provider.verify?.(sourceId, (): void => {
      if (row.target !== undefined) void this.selectTarget(row.comic, row.target)
      else void this.match(row)
    })
  }

  private previewManga(manga: SourceManga): void {
    if (this.committing) return
    this.closeSingleConfirmation()
    this.provider.preview(manga)
  }

  // A blocked progress transfer leaves both catalogues valid. Keep the
  // comparison visible while the user decides whether to change editions.
  private hasComparison(row: MigrationRow): boolean {
    return row.state === 'ready' || row.state === 'done' || row.progressBlocked
  }

  // 无结果只在空目标处说明并重试。有候选的准备失败仍要保留候选及其重试路径。
  private noMatchOnly(row: MigrationRow): boolean {
    return row.state === 'failed' && row.target === undefined &&
      (!row.error || row.error === s('migration_no_match')) && !this.provider.canVerify?.(row.errorSourceId ?? '')
  }

  @Builder
  private EmptyTarget(row: MigrationRow) {
    if (row.state === 'skipped') {
      Text('—').fontColor(ThemeConstants.TEXT_TERTIARY).fontSize(ThemeConstants.FONT_SIZE_META)
        .accessibilityLevel('no').transition(TransitionEffect.IDENTITY)
    } else if (this.noMatchOnly(row)) {
      Column({ space: ThemeConstants.SPACE_XS }) {
        Text(s('migration_no_match')).fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.TEXT_SECONDARY)
        Button(s('common_retry'))
          .fontSize(ThemeConstants.FONT_SIZE_META).fontWeight(FontWeight.Medium)
          .fontColor(ThemeConstants.BRAND_PRIMARY).backgroundColor(Color.Transparent)
          .padding(0).height(28).responseRegion({ x: -6, y: -6, width: 56, height: 40 })
          .onClick((): void => {
            if (this.committing || !this.noMatchOnly(row)) return
            if (this.fromMihon) this.searchManually(row)
            else void this.match(row)
          })
      }.alignItems(HorizontalAlign.Start).enabled(!this.committing)
        .transition(this.localAi() ? this.matchTransition() : TransitionEffect.IDENTITY)
    } else {
      Text(s(row.state === 'failed' ? 'migration_no_match' : 'migration_searching'))
        .fontColor(ThemeConstants.TEXT_SECONDARY).fontSize(ThemeConstants.FONT_SIZE_META)
        .transition(TransitionEffect.IDENTITY)
    }
  }

  @Builder
  private MatchComparison(row: MigrationRow) {
    // 两侧均从顶部排，长书名不能拉低封面。外卡 24 = 分组 4 + 留白 8 + 封面圆角 12。
    Row({ space: ThemeConstants.SPACE_XS }) {
      MigrationComparisonSide({
        manga: this.originalManga(row.comic),
        coverOptions: this.provider.cover?.(this.originalManga(row.comic)),
        sourceName: this.sourceName(this.provider.sourceId(row.comic), row.comic.sourceMetadata?.sourceName ?? ''),
        summary: this.originalChapterSummary(row),
        preview: (manga: SourceManga): void => this.previewManga(manga),
      }).layoutWeight(1)
      SymbolGlyph($r('sys.symbol.arrow_right'))
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor([ThemeConstants.TEXT_SECONDARY])
        .alignSelf(ItemAlign.Center)
      // 固定空槽下限，旧目标立即退出，避免重搜时两个结果同时占高。
      Stack({ alignContent: Alignment.Start }) {
        if (row.target !== undefined) {
          MigrationComparisonSide({
            manga: row.target,
            coverOptions: this.provider.cover?.(row.target),
            sourceName: this.sourceName(row.target.sourceId),
            summary: this.hasComparison(row) ? this.targetChapterSummary(row) : undefined,
            preview: (manga: SourceManga): void => this.previewManga(manga),
          }).transition(this.localAi() ? this.matchTransition() : TransitionEffect.IDENTITY)
        } else {
          this.EmptyTarget(row)
        }
      }.layoutWeight(1).constraintSize({ minHeight: 54 })
    }.alignItems(VerticalAlign.Top).padding(ThemeConstants.SPACE_SM)
  }

  private chapterSummary(count: number, latest?: number): string {
    // 数字与单位一起换行，段间的普通空格保留折行机会。
    const text = s('migration_chapter_count').replace(/ /g, '\u00A0').replace('%s', `${count}`)
    if (latest === undefined) return text
    return text + ' · ' + s('migration_latest_chapter').replace(/ /g, '\u00A0').replace('%s', `${latest}`)
  }

  private originalChapterSummary(row: MigrationRow): string {
    const comic = this.hasComparison(row) ?
      this.prepared.get(row.comic.id)?.original ?? row.comic : row.comic
    return this.chapterSummary(comic.chapters.length || comic.chapterCount || 0, latestMigrationChapter(comic.chapters))
  }

  private targetChapterSummary(row: MigrationRow): string {
    const chapters = this.prepared.get(row.comic.id)?.comic.chapters
    return chapters === undefined ? '' : this.chapterSummary(chapters.length, latestMigrationChapter(chapters))
  }

  // Only the incoming face may draw. The outgoing subtree must never share
  // a frame with the replacement, including during the last batch collapse.
  private matchTransition(): TransitionEffect {
    return TransitionEffect.asymmetric(controlTransition(), TransitionEffect.IDENTITY)
  }

  @Builder
  private mappingBanner(row: MigrationRow) {
    Row({ space: ThemeConstants.SPACE_SM }) {
      SymbolGlyph((row.approved?.size ?? 0) > 0 ? $r('sys.symbol.checkmark_circle') : $r('sys.symbol.exclamationmark_triangle'))
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontColor([(row.approved?.size ?? 0) > 0 ? ThemeConstants.ORGANIZE_SUCCESS : ThemeConstants.ORGANIZE_WARNING])
      Text((row.approved?.size ?? 0) > 0 ? this.mappingLabel(row) :
        s('text_ai_mapping_count').replace('%s', String(row.unmatched)))
        .fontSize(ThemeConstants.FONT_SIZE_META).fontWeight(FontWeight.Medium).layoutWeight(1)
        .fontColor((row.approved?.size ?? 0) > 0 ? ThemeConstants.ORGANIZE_SUCCESS : ThemeConstants.ORGANIZE_WARNING)
      KomaActionButton({ label: s((row.approved?.size ?? 0) > 0 ? 'text_ai_mapping_adjust' : 'text_ai_mapping_preview'),
        kind: 'ghost', compact: true, controlHeight: ThemeConstants.ACTION_CHIP_HEIGHT,
        isEnabled: !this.committing, action: (): void => this.openMapping(row) })
    }.width('100%').padding({ left: 12, right: 4, top: 4, bottom: 4 }).borderRadius(ThemeConstants.RADIUS_MD)
      .backgroundColor((row.approved?.size ?? 0) > 0 ? ThemeConstants.ORGANIZE_SUCCESS_FILL : ThemeConstants.ORGANIZE_WARNING_FILL)
      .transition(controlTransition())
  }

  @Builder
  private failureStrip(row: MigrationRow) {
    Row({ space: ThemeConstants.SPACE_SM }) {
      SymbolGlyph($r('sys.symbol.exclamationmark_triangle')).fontSize(ThemeConstants.FONT_SIZE_META)
        .fontColor([ThemeConstants.DANGER])
      Text(row.error ?? s('migration_failed')).fontColor(ThemeConstants.TEXT_SECONDARY)
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION).layoutWeight(1)
      if (this.provider.canVerify?.(row.errorSourceId ?? '')) {
        Button(s('source_web_open')).fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .backgroundColor(Color.Transparent).fontColor(ThemeConstants.BRAND_PRIMARY)
          .height(32).padding(0).onClick((): void => this.verify(row))
      }
      Button(s('common_retry')).fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .backgroundColor(Color.Transparent).fontColor(ThemeConstants.BRAND_PRIMARY)
        .height(32).padding({ left: 6, right: 6 }).onClick((): void => {
          if (row.target !== undefined) void this.selectTarget(row.comic, row.target)
          else void this.match(row)
        })
    }.width('100%').padding({ left: 10, right: 4, top: 2, bottom: 2 })
      .borderRadius(ThemeConstants.RADIUS_MD).backgroundColor($r('sys.color.comp_background_tertiary'))
      .transition(this.matchTransition())
  }

  @Builder
  private readyStrip(row: MigrationRow) {
    Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center,
      space: { main: LengthMetrics.vp(ThemeConstants.SPACE_SM), cross: LengthMetrics.vp(ThemeConstants.SPACE_XS) } }) {
      if (row.alias) {
        Text(s('text_ai_alias_used').replace('%s', row.alias))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor(ThemeConstants.TEXT_SECONDARY)
          .padding({ left: 8, right: 8, top: 5, bottom: 5 }).borderRadius(ThemeConstants.RADIUS_MD)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: '100%' })
          .backgroundColor($r('sys.color.comp_background_tertiary'))
      }
      if (this.readProgress && row.unmatched > 0) {
        Button(this.mappingLabel(row)).fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor((row.approved?.size ?? 0) > 0 ? ThemeConstants.ORGANIZE_SUCCESS : ThemeConstants.BRAND_PRIMARY)
          .backgroundColor((row.approved?.size ?? 0) > 0 ? ThemeConstants.ORGANIZE_SUCCESS_FILL : ThemeConstants.SOFT_TINT)
          .padding({ left: 10, right: 10 }).height(30).constraintSize({ maxWidth: '100%' })
          .accessibilityText(this.mappingLabel(row)).onClick((): void => this.openMapping(row))
          .transition(this.matchTransition())
      }
    }.width('100%').constraintSize({ minHeight: 36 }).transition(this.matchTransition())
  }

  @Builder
  private localActions(row: MigrationRow) {
    Column() {
      Stack({ alignContent: Alignment.Start }) {
        if (row.state === 'failed' && !this.noMatchOnly(row)) {
          this.failureStrip(row)
        } else if (row.state === 'ready' && (row.alias || (this.readProgress && row.unmatched > 0))) {
          this.readyStrip(row)
        }
      }.width('100%').padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM,
        bottom: (row.state === 'failed' && !this.noMatchOnly(row)) || (row.state === 'ready' &&
          (row.alias || (this.readProgress && row.unmatched > 0))) ? ThemeConstants.SPACE_SM : 0 })
      ListDivider()
      Row() {
        if (row.state === 'skipped') {
          Text(s('migration_skipped')).fontColor(ThemeConstants.TEXT_SECONDARY).fontSize(ThemeConstants.FONT_SIZE_META)
            .margin({ left: 8 }).transition(this.matchTransition())
          Blank()
          KomaActionButton({ kind: 'ghost', compact: true, controlHeight: 44,
            label: s('common_retry'), action: (): void => { void this.match(row) } })
            .transition(this.matchTransition())
        } else {
          if (row.state === 'failed') {
            // Never replace or disable the pressed native label. Only the outer
            // hit area locks, and the spinner paints over a reserved icon slot.
            Stack() {
              Button() {
                Row({ space: 5 }) {
                  Stack() {
                    SymbolGlyph($r('sys.symbol.AI')).fontSize(16).fontColor([ThemeConstants.BRAND_PRIMARY])
                      .opacity(row.retryingAlias ? 0 : 1)
                    if (row.retryingAlias) {
                      LoadingProgress().width(16).height(16).color(ThemeConstants.BRAND_PRIMARY)
                        .transition(controlTransition())
                    }
                  }.width(18).height(18)
                  Text(s('text_ai_alias_search')).fontSize(ThemeConstants.FONT_SIZE_META)
                    .fontWeight(FontWeight.Medium).fontColor(ThemeConstants.BRAND_PRIMARY).maxLines(1)
                }
              }.height(44).backgroundColor(Color.Transparent).padding({ left: 8, right: 8 })
                .onClick((): void => {
                  if (!this.committing && !this.aliasBusy && row.state === 'failed') void this.retryAliases([row])
                })
            }.enabled(!this.aliasBusy).opacity(this.aliasBusy && !row.retryingAlias ? 0.5 : 1)
              .transition(this.matchTransition())
          }
          Button() {
            KomaChangingText({ value: s(row.state === 'failed' ? 'text_ai_alias_manual' : 'text_ai_alias_change'),
              textSize: ThemeConstants.FONT_SIZE_META, ink: ThemeConstants.TEXT_PRIMARY, weight: FontWeight.Medium })
          }.height(44).backgroundColor(Color.Transparent).padding({ left: 8, right: 8 })
            .onClick((): void => this.searchManually(row)).transition(this.matchTransition())
          Blank()
          Button(s('migration_skip')).height(44).backgroundColor(Color.Transparent)
            .fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.TEXT_SECONDARY)
            .padding({ left: 8, right: 8 }).onClick((): void => this.skip(row)).transition(this.matchTransition())
        }
      }.width('100%').height(44).padding({ left: 4, right: 4 })
    }.width('100%').enabled(!this.committing).transition(this.matchTransition())
  }

  @Builder
  private FailureActions(row: MigrationRow) {
    ConciseListRow({ title: row.error ?? s('migration_failed'), wrapTitle: true, showChevron: false,
      isEnabled: !this.committing,
      actionButtonText: s('common_retry'), actionButtonAction: (): void => {
        if (row.target !== undefined) void this.selectTarget(row.comic, row.target)
        else if (this.fromMihon) this.searchManually(row)
        else void this.match(row)
      } })
    if (this.provider.canVerify?.(row.errorSourceId ?? '')) {
      ConciseListRow({ title: s('source_web_open'), isEnabled: !this.committing,
        action: (): void => { this.verify(row) } })
    }
  }

  @Builder
  private MatchRow(row: MigrationRow) {
    if (this.fromMihon && row.state === 'idle') {
      GroupedListSection() {
        ConciseListRow({ title: row.comic.title, subtitle: row.comic.sourceMetadata?.sourceName,
          action: (): void => { this.searchManually(row) } })
      }
    } else {
    GroupedListSection() {
      this.MatchComparison(row)
      if (!this.localAi() && row.state === 'failed' && !this.noMatchOnly(row)) {
        this.FailureActions(row)
      }
      if (row.state === 'done') {
        ConciseListRow({ title: s('migration_done'), showChevron: false,
          subtitle: (row.unmatchedReadCount ?? 0) > 0
            ? this.provider.unmatchedNotice?.(row.unmatchedReadCount ?? 0) ??
              s('migration_unmatched_read').replace('%s', `${row.unmatchedReadCount}`) : '' })
      } else if (this.localAi()) {
        this.localActions(row)
      } else if (row.state === 'skipped') {
        ConciseListRow({ title: s('migration_skipped'), showChevron: false, isEnabled: !this.committing,
          actionButtonText: s('common_retry'), actionButtonAction: (): void => {
            if (this.fromMihon) this.searchManually(row)
            else void this.match(row)
          } })
      } else {
        ConciseListRow({ title: s(this.fromMihon ? 'mihon_import_choose_match' : 'migration_change_match'), isEnabled: !this.committing,
          action: (): void => { this.searchManually(row) } })
        ListDivider()
        ConciseListRow({ title: s('migration_skip'), showChevron: false, isEnabled: !this.committing,
          action: (): void => { this.skip(row) } })
      }
    }
    }
  }

  @Builder
  private SourceSelectionRow(source: MigrationSource, selected: boolean) {
    // This snapshot already holds the row metadata. Rebuilding all summaries
    // here would synchronously recheck every installed source's icon file.
    ConciseListRow({ title: source.label(this.languageState.effectiveLocale), showChevron: false, wrapTitle: true,
      subtitle: source.language, subtitleContentRating: source.adult === true, hasSourceIdentityPrefix: true,
      sourceIdentityIconUri: source.artwork?.uri ?? source.icon ?? '', decodeSourceIdentityLocally: !!source.artwork,
      sourceIdentityIconDecodeScope: source.artwork?.decodeScope ?? 0,
      sourceIdentityIconReloadRevision: source.artwork?.reloadRevision ?? 0,
      onSourceIdentityIconNeeded: (): void => { source.loadIcon?.() },
      isEnabled: !this.starting,
      surfaceRadius: ThemeConstants.GROUPED_LIST_INNER_RADIUS,
      suffixBuilderParam: selected ? (): void => { this.SelectedSourceActions(source.sourceId) } : undefined,
      action: selected ? undefined : (): void => { this.toggleSource(source.sourceId) } })
  }

  @Builder
  private SelectedSourceActions(sourceId: string) {
    // Match the model list's independent suffix action. Row taps do not remove
    // selected sources, and the native drag handle keeps its separate purpose.
    Row({ space: ThemeConstants.SPACE_SM }) {
      Button({ type: ButtonType.Circle, stateEffect: true }) {
        SymbolGlyph($r('sys.symbol.trash')).fontSize(20).fontColor([ThemeConstants.DANGER])
      }.width(40).height(40).backgroundColor(Color.Transparent).enabled(!this.starting)
        .accessibilityText(s('common_remove'))
        .onClick((): void => { this.toggleSource(sourceId) })
      SymbolGlyph($r('sys.symbol.line_3_horizontal'))
        .fontSize(20)
        .fontColor([ThemeConstants.TEXT_SECONDARY])
    }
  }

  @Builder
  private TransferOptions() {
    GroupedListSection({ title: s('migration_include') }) {
      ConciseListRow({ title: s('migration_read_progress'), hasSwitch: true, checked: this.readProgress,
        isEnabled: !this.committing, switchAction: (value: boolean): void => { this.setReadProgress(value) } })
      ListDivider()
      ConciseListRow({ title: s('migration_categories'), hasSwitch: true, checked: this.categories,
        isEnabled: !this.committing, switchAction: (value: boolean): void => { this.categories = value } })
    }
  }

  // The result page owns Mihon-style confirmation. Viewing a work dismisses
  // the dialog and returns to the same results, without a selection route pop.
  private showSingleConfirmation(): void {
    if (this.singleConfirmationShown) return
    this.singleConfirmationShown = true
    this.getUIContext().getPromptAction().openCustomDialog(komaCustomDialogOptions({
      builder: () => { this.SingleConfirmation() },
      onDidDisappear: (): void => {
        if (this.active && this.mappingRow && this.mappingSheet.canOpen) this.mappingSheet.open()
      },
      alignment: DialogAlignment.Center,
      autoCancel: true,
      onWillDismiss: (action: DismissDialogAction): void => {
        if (this.committing) return
        this.singleDialogId = -1
        this.singleConfirmationShown = false
        action.dismiss()
      },
    })).then((id: number): void => {
      if (this.singleConfirmationShown && this.active) this.singleDialogId = id
      else this.getUIContext().getPromptAction().closeCustomDialog(id)
    }).catch((): void => { this.singleConfirmationShown = false })
  }

  private closeSingleConfirmation(): void {
    this.singleConfirmationShown = false
    if (this.singleDialogId < 0) return
    const id = this.singleDialogId
    this.singleDialogId = -1
    try {
      this.getUIContext().getPromptAction().closeCustomDialog(id)
    } catch (error) {
      console.warn('[Koma] closeCustomDialog failed', error)
    }
  }

  @Builder
  private SingleConfirmationContent(hideTransferOptions: boolean = false) {
        Column({ space: ThemeConstants.SPACE_SM }) {
          if (this.rows.length === 1) {
            // Loading, failure and retry share this fixed summary row. Never
            // append error/retry rows that move the options or dialog buttons.
            Row({ space: ThemeConstants.SPACE_SM }) {
              Text(this.rows[0].state === 'failed' ? (this.rows[0].error ?? s('migration_failed')) :
                this.originalChapterSummary(this.rows[0])
                  + (this.hasComparison(this.rows[0]) ? ' → ' + this.targetChapterSummary(this.rows[0]) : ''))
                .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
                .fontColor(this.rows[0].state === 'failed' ? ThemeConstants.DANGER : ThemeConstants.TEXT_SECONDARY)
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
              if (this.rows[0].state === 'failed' && !this.committing) {
                if (this.provider.canVerify?.(this.rows[0].errorSourceId ?? '')) {
                  Button(s('source_web_open'), { buttonStyle: ButtonStyleMode.TEXTUAL })
                    .fontColor(ThemeConstants.BRAND_PRIMARY)
                    .fontSize(ThemeConstants.FONT_SIZE_CAPTION).height(24)
                    .onClick((): void => { this.closeSingleConfirmation(); this.verify(this.rows[0]) })
                }
                Button({ type: ButtonType.Circle, buttonStyle: ButtonStyleMode.TEXTUAL }) {
                  SymbolGlyph($r('sys.symbol.arrow_clockwise')).fontSize(18).fontColor([ThemeConstants.BRAND_PRIMARY])
                }.width(24).height(24)
                  .accessibilityText(s('common_retry'))
                  .accessibilityDescription(this.rows[0].error ?? s('migration_failed'))
                  .onClick((): void => { if (this.rows[0].target !== undefined) void this.selectTarget(this.rows[0].comic, this.rows[0].target!) })
              } else {
                LoadingProgress().width(24).height(24).color(ThemeConstants.BRAND_PRIMARY)
                  .visibility(this.rows[0].state === 'searching' || this.committing ? Visibility.Visible : Visibility.Hidden)
              }
            }.width('100%').constraintSize({ minHeight: 24 })
            if (!hideTransferOptions) {
              Row({ space: ThemeConstants.SPACE_SM }) {
                Checkbox({ name: 'migrationReadProgress' }).selectedColor(ThemeConstants.BRAND_PRIMARY)
                  .select(this.readProgress).enabled(!this.committing)
                  .onChange((checked: boolean): void => { this.setReadProgress(checked) })
                Text(s('migration_read_progress')).layoutWeight(1).fontColor(ThemeConstants.TEXT_PRIMARY)
                  .onClick((): void => { this.setReadProgress(!this.readProgress) })
              }.width('100%')
              if (this.readProgress && this.rows[0].unmatched > 0 && this.rows[0].state === 'ready') {
                this.mappingBanner(this.rows[0])
              }
              Row({ space: ThemeConstants.SPACE_SM }) {
                Checkbox({ name: 'migrationCategories' }).selectedColor(ThemeConstants.BRAND_PRIMARY)
                  .select(this.categories).enabled(!this.committing)
                  .onChange((checked: boolean): void => { this.categories = checked })
                Text(s('migration_categories')).layoutWeight(1).fontColor(ThemeConstants.TEXT_PRIMARY)
                  .onClick((): void => { if (!this.committing) this.categories = !this.categories })
              }.width('100%')
            }
          }
        }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  private SingleConfirmation() {
    if (this.fromMihon) {
      CustomContentDialogV2({
        primaryTitle: this.rows[0]?.target?.title ?? s('mihon_import_match_action'),
        contentBuilder: () => { this.MihonSingleConfirmationContent() },
      })
    } else KomaDialogWithPendingActions({
      title: this.confirmationTitle(this.rows[0]?.target?.title ?? s('migration_include')),
      body: () => { this.SingleConfirmationContent() },
      actions: () => { this.SingleActions() },
    })
  }

  @Builder
  private SingleActions() {
    KomaDialogTextAction({ label: s('migration_show_manga'), isEnabled: !this.committing,
      fontColor: ThemeConstants.TEXT_SECONDARY, fontWeight: FontWeight.Normal,
      action: (): void => { const target = this.rows[0]?.target; if (target !== undefined) this.previewManga(target) } })
    KomaDialogTextAction({ label: s('migration_copy'), isEnabled: !this.committing && this.rows[0]?.state === 'ready',
      fontColor: ThemeConstants.TEXT_SECONDARY, fontWeight: FontWeight.Normal,
      action: (): void => { void this.commit(true) } })
    KomaDialogTextAction({ label: s('migration_move'), isEnabled: !this.committing && this.rows[0]?.state === 'ready',
      fontColor: ThemeConstants.BRAND_PRIMARY, fontWeight: FontWeight.Medium,
      action: (): void => { void this.commit(false) } })
  }

  @Builder
  private MihonSingleConfirmationContent() {
    Column() {
      this.SingleConfirmationContent(true)
      KomaDialogActionRow({ busy: this.committing, confirmEnabled: this.readyCount() > 0,
        confirmLabel: s('mihon_import_match_action'), cancel: (): void => { this.closeSingleConfirmation() },
        confirm: (): void => { void this.commit(false) } })
    }.width('100%')
  }

  build() {
    Stack() {
    if (this.sourceLoading || this.sourceFailure) {
      PrivateLibraryState({ loading: this.sourceLoading, failure: this.sourceFailure })
    } else if (this.stage === 'search') {
      SearchPage({ chrome: this.chrome.search, aliasBook: this.aliasBook(this.rows[0]),
        languageCode: this.aliasLanguage(), onOpenTextAi: this.onOpenTextAi, migrationSources: this.selectedSources, migrationCatalog: this.provider.catalog,
        onMigrationShelfResults: (query: string): CrossSearchSection | undefined => this.mihonShelfResults(query),
        automaticallyOpenWebChallenge: !this.fromMihon,
        libraryStore: this.libraryStore, libraryPersistenceService: this.persistence,
        onMangaSelected: (manga: SourceManga): void => { this.selectSearchTarget(manga) } })
        .hitTestBehavior(this.committing ? HitTestMode.None : HitTestMode.Default)
    } else {
    SecondaryListScaffold({ scroller: this.scroller, listSpace: this.stage === 'sources' ? 0 : ThemeConstants.SPACE_SM - 2 }) {
      if (this.stage === 'sources') {
        if (this.selectedSources.length > 0) {
          ListItem() {
            SectionHeader({ title: s('migration_selected_sources') })
          }.margin({ bottom: ThemeConstants.SPACE_XS })
          // Native onMove needs direct ListItem children. Derive the group edges
          // from the live order so moving one source keeps the other row identities.
          ForEach(this.selected(), (source: MigrationSource) => {
            ListItem() {
              Column() {
                this.SourceSelectionRow(source, true)
                if (source.sourceId !== this.selectedSources[this.selectedSources.length - 1]) ListDivider()
              }.padding({ left: ThemeConstants.LIST_SECTION_INSET, right: ThemeConstants.LIST_SECTION_INSET,
                top: source.sourceId === this.selectedSources[0] ? ThemeConstants.LIST_SECTION_INSET : 0,
                bottom: source.sourceId === this.selectedSources[this.selectedSources.length - 1] ? ThemeConstants.LIST_SECTION_INSET : 0 })
            }
            .backgroundColor(ThemeConstants.CARD)
            .borderRadius({ topLeft: source.sourceId === this.selectedSources[0] ? ThemeConstants.RADIUS_CARD : 0,
              topRight: source.sourceId === this.selectedSources[0] ? ThemeConstants.RADIUS_CARD : 0,
              bottomLeft: source.sourceId === this.selectedSources[this.selectedSources.length - 1] ? ThemeConstants.RADIUS_CARD : 0,
              bottomRight: source.sourceId === this.selectedSources[this.selectedSources.length - 1] ? ThemeConstants.RADIUS_CARD : 0 })
          }, (source: MigrationSource) => source.sourceId)
          .onMove((from: number, to: number): void => { this.moveSource(from, to) })
        }
        if (this.rows.length > 1 && !this.fromMihon) {
          ListItem() {
            GroupedListSection({ title: s('migration_matching_options') }) {
              ConciseListRow({ title: s('migration_deep_search'), hasSwitch: true, checked: this.deepSearch,
                isEnabled: !this.starting, switchAction: (value: boolean): void => { this.deepSearch = value; this.saveMatchOptions() } })
              ListDivider()
              ConciseListRow({ title: s('migration_prioritize_chapters'), hasSwitch: true, checked: this.prioritizeChapters,
                isEnabled: !this.starting, switchAction: (value: boolean): void => { this.prioritizeChapters = value; this.saveMatchOptions() } })
            }
          }.margin({ top: ThemeConstants.SPACE_SM - 2 })
        }
        ListItem() {
          GroupedListSection({ title: s('migration_available_sources') }) {
            // ArkUI otherwise prefixes the row key with the builder's index,
            // rebuilding every following HDS row and icon when a source moves.
            ForEach(this.availableSources, (source: MigrationSource) => {
              this.SourceSelectionRow(source, false)
              if (source.sourceId !== this.availableSources[this.availableSources.length - 1]?.sourceId) ListDivider()
            }, (source: MigrationSource) => source.sourceId)
            if (this.sources.length === 0) ConciseListRow({ title: s('migration_no_sources'), showChevron: false })
          }
        }.margin({ top: this.selectedSources.length > 0 || this.rows.length > 1 ? ThemeConstants.SPACE_SM - 2 : 0 })

      } else {
        if (!this.fromMihon) {
          ListItem() {
            if (this.localAi()) {
              Column() {
                GroupedListSection() {
                  KomaChangingText({ value: s('migration_matching_progress')
                    .replace('%s', String(this.rows.filter((row: MigrationRow): boolean =>
                      row.state !== 'searching' && row.state !== 'idle').length)).replace('%s', String(this.rows.length)) +
                    ' · ' + s('migration_ready_progress').replace('%s', String(this.readyCount()))
                      .replace('%s', String(this.chrome.failedCount)),
                    textSize: ThemeConstants.FONT_SIZE_BODY, weight: FontWeight.Medium,
                    ink: ThemeConstants.TEXT_PRIMARY, lines: undefined })
                    .width('100%').padding(ThemeConstants.SPACE_MD)
                }
                MigrationRevealSlot({ expanded: this.chrome.failedCount > 0 || this.aliasBusy,
                  content: () => { this.aliasButton() } })
                  .width('100%').clip(true)
              }.width('100%')
            } else {
              ConciseListRow({ title: s('migration_matching_progress')
                .replace('%s', `${this.rows.filter((row: MigrationRow): boolean => row.state !== 'searching' && row.state !== 'idle').length}`)
                .replace('%s', `${this.rows.length}`),
                subtitle: s('migration_ready_progress').replace('%s', `${this.readyCount()}`)
                  .replace('%s', `${this.chrome.failedCount}`), showChevron: false })
            }
          }
        }
        ForEach(this.rows, (row: MigrationRow) => {
          ListItem() { this.MatchRow(row) }
        }, (row: MigrationRow) => row.comic.id)
        if (!this.fromMihon) {
          ListItem() {
            this.TransferOptions()
          }
        }
      }
    }
    }
    if (this.localAi()) {
      MigrationChapterMappingSheet({ presentation: this.mappingSheet, plan: this.mappingPlan,
        title: this.mappingRow?.comic.title ?? '', approved: this.mappingRow?.approved,
        onApply: (approved: Map<string, string>): void => {
          if (this.mappingRow) this.mappingRow.approved = approved
        },
        onClosed: (settings: boolean): void => this.mappingClosed(settings) })
    }
    }.width('100%').height('100%')
  }
}
