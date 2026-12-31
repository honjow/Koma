import { common } from '@kit.AbilityKit'
import { connectLibraryCoverLayout } from '../state/LibraryCoverLayoutState'
import { LibraryContentMotion, SelectionControls } from '../state/LibraryMotion'
import { LibraryGridMotion, removeRetainedKeys } from '../state/LibraryGridMotion'
import { CONTROL_CHANGE_MS, KomaChangingText } from '../components/ui/KomaChangingText'
import { LengthMetrics } from '@kit.ArkUI'
import { AppStrings } from '../i18n/AppStrings'
import { ConciseListRow } from '../components/ui/ConciseListRow'
import { GroupedListRowSurface, GroupedListSection, ListDivider, SectionHeader } from '../components/ui/GroupedListSection'
import { KomaEmptyState } from '../components/ui/KomaEmptyState'
import { KomaSelectionToolbar, KomaSelectionToolbarAction, SELECTION_TOOLBAR_CLEARANCE } from '../components/ui/KomaSelectionToolbar'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { SOURCE_MANAGER_SECTIONS_HEIGHT } from '../components/SourceCatalogSections'
import { SourceCatalogPageChrome, SourceCatalogTabs } from '../state/SourceCatalogPageChrome'
import {
  ChapterOrderFilter, ChapterOrderManualMove, ChapterOrderMetricFindings, ChapterOrderRow, ChapterOrderRowSource,
  canDragChapterOrder, canMoveChapterOrder, chapterCategoryLabel, chapterEditionLabel, chapterOrderDragRow,
  chapterOrderMetricFindings, filterChapterOrderRows, mergeChapterDraftOverrides, positionChapterOrderRows,
  replayChapterOrderMoves, summarizeChapterOrganizationDraft,
} from '../model/ChapterOrderWorkbenchState'
import { KomaActionButton } from '../components/ui/KomaActionButton'
import { KomaMenuChip } from '../components/ui/KomaMenuChip'
import { KomaDiagnosticCover, KomaDiagnosticHeroCard, KomaDiagnosticMetric } from '../components/ui/KomaDiagnosticHeroCard'
import { KomaChapterChangeCard, KomaChapterChangeTone, KomaChapterChangeView,
  KomaChapterClassificationRow } from '../components/ui/KomaChapterChangeCard'
import { ChapterOrganizeEdit, ChapterOrganizeEditSheet } from '../components/ChapterOrganizeEditSheet'
import { KomaManagedSheet, KomaSheetPresentation } from '../components/KomaManagedSheet'
import { ChapterCategory, ChapterEdition, ChapterOrganizationOverride, defaultSkipAutoContinue } from '../model/ReaderChapterSequence'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import {
  ChapterOrderOperation, ChapterOrderPreview, ChapterOrderProposal, ChapterOrderSnapshot, ChapterOrderSnapshotEntry,
  ReaderChapterOrderCatalog, chapterOrderDraftSnapshot, chapterOrganization, chapterOrganizationMap,
  createChapterOrderSnapshot, hasChapterOrganizationOverride, mergeChapterOrganizationOverride,
  normalizeChapterOrganizationOverrides, previewChapterOrderProposal, sameChapterIds,
} from '../model/ChapterOrderTidy'
import { ChapterOrganizationDraft, chapterOrderLocalStore } from '../model/ChapterOrderLocalStore'
import { KomaTranslationSettings, KomaTranslationSettingsSnapshot } from '../readerTranslation/KomaTranslationSettings'
import type { LlmSourceProfile } from '../readerTranslation/model/LlmSourceProfile'
import { ChapterOrderBinding, ChapterOrderSettings } from '../readerTranslation/services/ChapterOrderSettings'
import {
  ChapterOrderModelError, canOfferGlmSwitch, chapterOrderDoubtText, chapterOrderHttpErrorText,
  requestChapterOrderSuggestion,
} from '../readerTranslation/services/ChapterOrderModelService'
import { komaAlertOptions, komaCustomDialogOptions, komaShowToast, komaToastOptions } from '../theme/KomaPopupOptions'
import { KomaChipSize } from '../theme/KomaChipSize'
import { ThemeConstants } from '../theme/ThemeConstants'
import { LayoutSafeAreaState, connectLayoutSafeArea } from '../state/LayoutSafeAreaState'

// Route-local metadata only. Never retain the credential registry, request or chapter draft.
interface GlmFailure {
  profile: LlmSourceProfile
  binding: ChapterOrderBinding
  revision: number
  switchable: boolean
  displayed: boolean
}

interface ChapterOrderRetry {
  binding: ChapterOrderBinding
  revision: number
  sourceRevision: number
  identity: string
  snapshotId: string
  bytes: number
  message: string
}

const FILTER_EDGE_FADE = 34

function t(key: string): string { return AppStrings.get(key) }

@ObservedV2
export class ChapterOrderWorkbenchRoute {
  @Trace chrome: SourceCatalogPageChrome = new SourceCatalogPageChrome()
  readonly menuAnchorId: string = 'chapter-order-more-' + this.chrome.search.filterAnchorId
  @Trace hasSaved: boolean = false
  @Trace busy: boolean = false
  requestRestore: () => void = () => {}
  interceptBack: () => boolean = () => false
  refreshBinding: () => void = () => {}
  visible: boolean = false
  endAnalysis: () => void = () => {}

  readonly title: string
  readonly cover?: KomaDiagnosticCover
  readonly catalog: ReaderChapterOrderCatalog
  readonly currentCatalog: () => ReaderChapterOrderCatalog | undefined
  readonly onSaved: () => void

  constructor(title: string, catalog: ReaderChapterOrderCatalog,
    currentCatalog: () => ReaderChapterOrderCatalog | undefined, onSaved: () => void, cover?: KomaDiagnosticCover) {
    const tabs = new SourceCatalogTabs()
    tabs.labels = [t('chapter_order_ai_tab'), t('chapter_order_manual_tab')]
    tabs.title = t('chapter_order_review')
    tabs.placeholder = t('chapter_order_search')
    tabs.counts = [0, 0]
    tabs.iconMenuSlots = 2
    this.chrome.tabs = tabs
    this.title = title
    this.catalog = catalog
    this.cover = cover
    this.currentCatalog = currentCatalog
    this.onSaved = onSaved
  }
}

@ComponentV2
export struct ChapterOrderWorkbench {
  @Require @Param route: ChapterOrderWorkbenchRoute
  @Event onSettings: () => void = () => {}
  @Event onClose: () => void = () => {}
  @Local private rows: ChapterOrderRow[] = []
  @Local private catalogEditable: boolean = false
  @Local private safeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  @Local private modelLabel: string = ''
  @Local private modelProblem: string = 'llm_binding_not_configured'
  @Local private loadingBinding: boolean = true
  @Local private catalogProblem: string = ''
  @Local private noSuggestion: string = ''
  @Local private analysisDoubt: string = ''
  @Local private switchingGlm: boolean = false
  @Local private analysisError: string = ''
  @Local private segmentProgress: string = ''
  private retryPlan?: ChapterOrderRetry
  private abortRequest?: () => void
  private dismissPlan?: () => void
  @Local private dirtyCount: number = 0
  @Local private issues: ChapterOrderMetricFindings = { jump: [], edition: [], noise: [], category: [] }
  @Local private cards: KomaChapterChangeView[] = []
  @Local private filter: ChapterOrderFilter = 'all'
  @Local private issueFilter: string = ''
  @Local private focusId: string = ''
  @Local private batch: boolean = false
  @Local private selected: string[] = []
  @Local private editSheet: KomaSheetPresentation = new KomaSheetPresentation()
  @Local private editing?: ChapterOrganizeEdit = undefined
  @Local private proposalRevision: number = 0
  private saved: ChapterOrganizationDraft = { orderedIds: [], overrides: {} }
  private draft: ChapterOrganizationDraft = { orderedIds: [], overrides: {} }
  private editBase: ChapterOrganizationDraft = { orderedIds: [], overrides: {} }
  private moves: ChapterOrderManualMove[] = []
  private readonly manuallyMoved: Set<string> = new Set()
  private manual: Map<string, ChapterOrganizationOverride> = new Map()
  private snapshot?: ChapterOrderSnapshot
  private aiSnapshot?: ChapterOrderSnapshot
  private aiPreview?: ChapterOrderPreview
  private proposal?: ChapterOrderProposal
  private chosen: number[] = []
  private readonly manualSource: ChapterOrderRowSource = new ChapterOrderRowSource()
  private readonly manualMotion: LibraryGridMotion = new LibraryGridMotion()
  private readonly emptyMotion: LibraryContentMotion = new LibraryContentMotion()
  private readonly handles: LibraryContentMotion = new LibraryContentMotion()
  private readonly checks: SelectionControls = new SelectionControls()
  @Local private paintedRows: ChapterOrderRow[] = []
  @Local private showHandle: boolean = false
  @Local private pendingRows: boolean = false
  private firstManual: number = 0
  private manualScrolling: boolean = false
  // The draft is live even while the old order is still on screen. Never
  // lend its mutable positions or classification to a retained LazyForEach cell.
  private readonly paintedSlots: Map<string, ChapterOrderRow> = new Map()
  private loadedRows: boolean = false
  @Local private nativeMoveRevision: number = 0
  private readonly rowSlots: Map<string, ChapterOrderRow> = new Map()
  private readonly onNativeMove: OnMoveHandler = (from: number, to: number): void => { this.drag(from, to) }
  private lifetime: number = 0
  private undoRevision: number = 0
  private glmFailure?: GlmFailure
  private bindingRead: number = 0
  private focusTimer: number = -1

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  aboutToAppear(): void {
    const route = this.route
    this.lifetime++
    route.requestRestore = (): void => { this.restore() }
    route.interceptBack = (): boolean => this.interceptBack()
    route.refreshBinding = (): void => { void this.refreshBinding() }
    route.endAnalysis = (): void => { this.invalidateAnalysis() }
    const snapshot = createChapterOrderSnapshot(route.catalog.chapters, route.catalog)
    this.snapshot = snapshot
    this.catalogEditable = snapshot.complete && snapshot.duplicateIds.length === 0 && snapshot.entries.length > 1
    snapshot.entries.forEach((entry: ChapterOrderSnapshotEntry): void => {
      this.rowSlots.set(entry.id, new ChapterOrderRow(entry))
    })
    this.saved = chapterOrderLocalStore.draftOrganization(route.catalog, snapshot)
    const record = chapterOrderLocalStore.saved(route.catalog.sourceId, route.catalog.workId)
    this.route.hasSaved = record !== undefined
    this.route.chrome.tabs!.iconMenuSlots = this.route.hasSaved ? 3 : 2
    this.editBase = this.saved
    this.projectDraft(this.saved)
    this.showHandle = this.canDrag
    if (snapshot.duplicateIds.length > 0) this.catalogProblem = 'chapter_order_ambiguous'
    else if (record?.proposal !== undefined && sameChapterIds(snapshot.originalIds, this.saved.orderedIds)) {
      this.catalogProblem = 'chapter_order_stale'
    }
    void this.refreshBinding()
  }

  private cancelAnalysis(): void {
    this.undoRevision++
    this.route.busy = false
    this.segmentProgress = ''
    this.dismissPlan?.()
    this.dismissPlan = undefined
    this.abortRequest?.()
    this.abortRequest = undefined
  }

  private invalidateAnalysis(): void {
    this.cancelAnalysis()
    this.retryPlan = undefined
    this.lifetime++
    this.bindingRead++
    this.glmFailure = undefined
  }

  aboutToDisappear(): void {
    this.loadedRows = false
    this.paintedSlots.clear()
    this.manualMotion.reset()
    this.emptyMotion.cancel()
    this.handles.cancel()
    this.checks.show(false, new Set<string>())
    this.invalidateAnalysis()
    this.editSheet.requestClose()
    clearTimeout(this.focusTimer)
    this.route.endAnalysis = () => {}
    this.route.interceptBack = () => false
    this.route.refreshBinding = () => {}
    this.route.requestRestore = () => {}
  }

  private checkRetry(profile?: LlmSourceProfile, snapshotId?: string): void {
    const retry = this.retryPlan
    if (!retry) return
    if (!profile || profile.sourceProfileId !== retry.binding.sourceProfileId ||
      profile.sourceRevision !== retry.sourceRevision || profile.requestIdentity() !== retry.identity ||
      !ChapterOrderSettings.isCurrent(this.context(), retry.binding, retry.revision) ||
      (snapshotId !== undefined && snapshotId !== retry.snapshotId)) {
      this.retryPlan = undefined
      this.analysisError = ''
    }
  }

  private async refreshBinding(): Promise<void> {
    const id = ++this.bindingRead
    try {
      const context = this.context()
      const registry = await KomaTranslationSettings.load(context)
      if (id !== this.bindingRead) return
      const binding = ChapterOrderSettings.resolveEffectiveBinding(context)
      const source = registry.llmSources.find(item => item.profile.sourceProfileId === binding.sourceProfileId)
      this.checkRetry(source?.profile)
      this.modelProblem = ChapterOrderSettings.bindingProblem(source, binding)
      this.modelLabel = source && binding.modelId ? source.profile.displayName + ' · ' + binding.modelId : ''
      if (this.route.visible && this.glmFailure && !this.switchingGlm) this.publishGlmFailure(this.glmFailure, registry)
    } catch (_error) {
      if (id !== this.bindingRead) return
      // A failed ownership check must not replace the current draft's analysis and retry controls.
      if (this.glmFailure) {
        if (this.route.visible) {
          this.analysisError = t('chapter_order_settings_load_failed')
          this.toast(this.analysisError)
        }
        return
      }
      this.modelLabel = ''
      this.modelProblem = 'chapter_order_settings_load_failed'
    } finally {
      if (id === this.bindingRead) this.loadingBinding = false
    }
  }

  @Computed
  private get filteredRows(): ChapterOrderRow[] { return this.filterRows(this.rows) }

  private issueIds(kind: string): string[] {
    if (kind === 'jump') return this.issues.jump
    if (kind === 'edition') return this.issues.edition
    if (kind === 'noise') return this.issues.noise
    if (kind === 'category') return this.issues.category
    return this.issues.jump.concat(this.issues.edition, this.issues.noise, this.issues.category)
  }

  private filterRows(rows: ChapterOrderRow[]): ChapterOrderRow[] {
    const filtered = filterChapterOrderRows(rows, this.filter,
      this.filter === 'anomaly' ? this.issueIds(this.issueFilter) : [])
    const query = this.route.chrome.search.query.trim().toLowerCase()
    return query ? filtered.filter((row: ChapterOrderRow): boolean =>
      row.entry.title.toLowerCase().includes(query)) : filtered
  }

  @Computed
  private get canEdit(): boolean { return this.catalogEditable }

  @Computed
  private get canAnalyze(): boolean { return this.canEdit && !this.route.busy && !this.switchingGlm }

  @Computed
  private get canDrag(): boolean {
    return canDragChapterOrder(this.canEdit && !this.batch && this.filter === 'all', this.route.chrome.search.query)
  }

  @Computed
  private get batchToolbar(): boolean { return this.batch && this.route.chrome.tabs?.selected === 1 }

  @Computed
  private get showsFloatingToolbar(): boolean { return this.batchToolbar ? this.selected.length > 0 : this.dirtyCount > 0 }

  private batchAction(key: string, messageKey: string, icon: Resource,
    change: ChapterOrganizationOverride): KomaSelectionToolbarAction {
    return { id: key, icon, label: t(key), accessibilityText: t(key), enabled: this.canEdit,
      onClick: (): void => { this.applyBatch(change, messageKey) } }
  }

  @Computed
  private get toolbarActions(): KomaSelectionToolbarAction[] {
    if (this.batchToolbar) return [
      this.batchAction('chapter_organize_batch_edition', 'chapter_organize_batch_edition_feedback',
        $r('sys.symbol.book'), { edition: 'tankobon' }),
      this.batchAction('chapter_organize_batch_noise', 'chapter_organize_batch_noise_feedback',
        $r('sys.symbol.exclamationmark_circle'), { category: 'notice', skipAutoContinue: true }),
      this.batchAction('chapter_organize_batch_main', 'chapter_organize_batch_main_feedback',
        $r('sys.symbol.checkmark_circle'), { edition: 'serial', category: 'main', skipAutoContinue: false }),
    ]
    return [
      { id: 'chapter-order-undo', icon: $r('sys.symbol.arrow_counterclockwise'),
        label: t('chapter_order_undo_short'), accessibilityText: t('chapter_organize_undo_draft'),
        enabled: this.canEdit, onClick: (): void => { this.undoDraft() } },
      { id: 'chapter-order-apply', icon: $r('sys.symbol.checkmark'),
        label: t('chapter_organize_apply'), accessibilityText: t('chapter_order_apply'), primary: true,
        enabled: this.canEdit && this.dirtyCount > 0, onClick: (): void => { this.apply() } },
    ]
  }

  @Monitor('route.chrome.search.queryChangeSeq', 'route.chrome.search.querySubmitSeq')
  private updateSearch(): void {
    this.refreshManualList(true)
    if (!this.focusId) this.route.chrome.availableScroller.scrollEdge(Edge.Top)
  }

  @Computed
  private get manualOffset(): number { return this.catalogProblem ? 3 : 2 }

  @Computed
  private get paintedIndices(): Map<string, number> {
    const indices = new Map<string, number>()
    this.paintedRows.forEach((row: ChapterOrderRow, index: number): void => {
      indices.set(row.entry.id, index + this.manualOffset)
    })
    return indices
  }

  @Computed
  private get interactiveIds(): Set<string> {
    return new Set<string>(this.filteredRows.map((row: ChapterOrderRow): string => row.entry.id))
  }

  @Monitor('canDrag')
  private updateHandle(): void {
    this.handles.update(this.getUIContext(), 200, (): boolean => this.route.chrome.tabs?.selected === 1,
      (): void => { this.showHandle = this.canDrag })
  }

  private paintRow(current: ChapterOrderRow): ChapterOrderRow {
    let row = this.paintedSlots.get(current.entry.id)
    if (!row) {
      row = new ChapterOrderRow(current.entry)
      this.paintedSlots.set(current.entry.id, row)
    }
    row.position = current.position
    row.edition = current.edition
    row.category = current.category
    row.skipAutoContinue = current.skipAutoContinue
    row.sourceManualOnly = current.sourceManualOnly
    return row
  }

  private publishRows(rows: ChapterOrderRow[], nativeMoved: boolean = false): number {
    this.pendingRows = false
    const painted = rows.map((row: ChapterOrderRow): ChapterOrderRow => this.paintRow(row))
    this.paintedRows = painted
    this.manualSource.replace(painted, nativeMoved)
    return rows.length + this.manualOffset
  }

  private refreshManualList(interactive: boolean = false): void {
    const visible = this.filterRows(this.rows)
    if (this.batch) {
      const ids = new Set<string>(visible.map((row: ChapterOrderRow): string => row.entry.id))
      this.selected = this.selected.filter((id: string): boolean => ids.has(id))
    }
    this.emptyMotion.cancel()
    const same = this.loadedRows && visible.length === this.paintedRows.length && visible.every((row: ChapterOrderRow,
      index: number): boolean => row.entry.id === this.paintedRows[index].entry.id)
    const animate = interactive && !this.focusId && !this.manualScrolling && this.route.chrome.tabs?.selected === 1
    // Keep LazyForEach mounted when a filter changes just the controls. A
    // native drag has already moved these slots and never enters this path.
    if (same) {
      this.manualMotion.cancelReorder()
      this.pendingRows = false
      const changed = visible.filter((row: ChapterOrderRow, index: number): boolean => {
        const old = this.paintedRows[index]
        return old.position !== row.position || old.edition !== row.edition || old.category !== row.category ||
          old.skipAutoContinue !== row.skipAutoContinue || old.sourceManualOnly !== row.sourceManualOnly
      })
      if (changed.length) {
        this.emptyMotion.update(animate ? this.getUIContext() : undefined, 200, (): boolean => !this.manualScrolling,
          (): void => { changed.forEach((row: ChapterOrderRow): void => { this.paintRow(row) }) })
      }
      return
    }
    if (!animate) {
      this.manualMotion.reset()
      this.publishRows(visible)
      return
    }
    this.pendingRows = true
    if (!visible.length || !this.paintedRows.length) {
      this.manualMotion.reset()
      this.emptyMotion.update(this.getUIContext(), 220, (): boolean => !this.manualScrolling,
        (): void => { this.publishRows(visible) })
      return
    }
    const offset = this.manualOffset
    this.manualMotion.reorder(this.getUIContext(), {
      scroller: this.route.chrome.availableScroller, itemCount: this.paintedRows.length + offset,
      motion: connectLibraryCoverLayout().layoutMotion,
      comicIdAt: (index: number): string | undefined => this.paintedRows[index - offset]?.entry.id,
      removeRetained: removeRetainedKeys(visible, (row: ChapterOrderRow): string => row.entry.id, offset),
    }, Math.max(offset, this.firstManual), (): number => this.publishRows(visible))
  }

  private projectDraft(draft: ChapterOrganizationDraft, nativeMoved: boolean = false): void {
    const snapshot = this.snapshot!
    const overrides = chapterOrganizationMap(draft.overrides)
    const rows = positionChapterOrderRows(draft.orderedIds, this.rowSlots)
    rows.forEach((row: ChapterOrderRow): void => { row.setOrganization(overrides.get(row.entry.id)) })
    this.issues = chapterOrderMetricFindings(snapshot, draft)
    this.draft = draft
    this.dirtyCount = summarizeChapterOrganizationDraft(snapshot, this.saved, draft).dirtyCount
    // ArkUI expects the native moved block to update in the same dispatch.
    this.rows = rows
    if (nativeMoved) {
      this.nativeMoveRevision++
      this.publishRows(rows, true)
    } else this.refreshManualList(this.loadedRows)
    this.loadedRows = true
  }

  private toast(message: string): void {
    komaShowToast(this.getUIContext(), komaToastOptions({ message }))
  }

  private rebuild(selection: number[], nativeMoved: boolean = false): boolean {
    if (this.retryPlan) {
      this.retryPlan = undefined
      this.analysisError = ''
    }
    // An approved multi-request plan belongs to the exact input draft.
    // Stop before publishing a manual edit. Single replies still replay edits.
    if (this.segmentProgress || this.dismissPlan) {
      this.cancelAnalysis()
      this.toast(t('chapter_order_plan_changed'))
    }
    const result = this.proposal
    let preview: ChapterOrderPreview | undefined
    if (this.aiSnapshot !== undefined && result !== undefined) {
      const partial: ChapterOrderProposal = {
        segmentCount: result.segmentCount, protocolVersion: result.protocolVersion, snapshotId: result.snapshotId, generation: result.generation,
        operations: result.operations?.filter((_operation: ChapterOrderOperation, index: number): boolean =>
          selection.includes(index)),
      }
      preview = previewChapterOrderProposal(this.aiSnapshot, partial)
      if (!preview.accepted) {
        this.toast(t('chapter_order_selection_conflict'))
        return false
      }
    }
    const overrides = mergeChapterDraftOverrides(this.editBase.overrides, preview?.suggestedOverrides ?? {}, this.manual)
    this.projectDraft({
      orderedIds: replayChapterOrderMoves(preview?.suggestedIds ?? this.editBase.orderedIds, this.moves),
      overrides: normalizeChapterOrganizationOverrides(this.snapshot!, overrides),
    }, nativeMoved)
    this.chosen = selection
    this.updateCards(preview)
    return true
  }

  private choose(index: number, enabled: boolean): void {
    if (!this.canAnalyze || this.chosen.includes(index) === enabled) return
    const next = this.chosen.filter((item: number): boolean => item !== index)
    if (enabled) next.push(index)
    if (!this.rebuild(next)) {
      // Remount only the rejected control state after native checkbox dispatch.
      this.proposalRevision++
    }
  }

  private updateCards(preview?: ChapterOrderPreview): void {
    const full = this.aiPreview
    if (full === undefined) {
      this.cards = []
      return
    }
    const operations = this.proposal?.operations ?? []
    const shown = new Set<number>()
    full.moves.forEach(move => { shown.add(move.operationIndex) })
    full.classifications.forEach(change => { shown.add(change.operationIndex) })
    const before = new Map<string, ChapterOrderSnapshotEntry>()
    const after = new Map<string, ChapterOrderSnapshotEntry>()
    full.originalItems.forEach((entry: ChapterOrderSnapshotEntry): void => { before.set(entry.id, entry) })
    full.suggestedItems.forEach((entry: ChapterOrderSnapshotEntry): void => { after.set(entry.id, entry) })
    const cards: KomaChapterChangeView[] = []
    for (let index = 0; index < operations.length; index++) {
      if (!shown.has(index)) continue
      const operation = operations[index]
      const ids = operation.ids ?? []
      const selected = this.chosen.includes(index)
      const selectionIndex = this.chosen.filter((item: number): boolean => item < index).length
      const currentMove = selected ? preview?.moves.find(move => move.operationIndex === selectionIndex) : undefined
      const originalMove = full.moves.find(move => move.operationIndex === index)
      let tone: KomaChapterChangeTone = 'move'
      if (operation.op === 'classify') {
        if (operation.skipAutoContinue === true || defaultSkipAutoContinue(operation.category ?? 'main')) tone = 'noise'
        else tone = operation.edition !== undefined ? 'edition' : 'category'
      }
      const classifications: KomaChapterClassificationRow[] = []
      if (operation.op === 'classify') {
        ids.forEach((id: string): void => {
          const from = before.get(id)!
          const to = after.get(id)!
          const manual = this.manual.get(id)
          const old = chapterOrganization(from, manual)
          const next = chapterOrganization(to, manual)
          const transitions: string[] = []
          if (old.edition !== next.edition) {
            transitions.push(chapterEditionLabel(old.edition) + ' → ' + chapterEditionLabel(next.edition))
          }
          if (old.category !== next.category) {
            transitions.push(chapterCategoryLabel(old.category) + ' → ' + chapterCategoryLabel(next.category))
          }
          if (next.skipAutoContinue && (!old.skipAutoContinue || transitions.length > 0)) {
            transitions.push(t('chapter_organize_skip_badge'))
          }
          if (transitions.length > 0) classifications.push({ id, title: from.title, transitions })
        })
      }
      const count = originalMove?.moved.length ?? Math.max(classifications.length, 1)
      cards.push({ index, tone, label: t('chapter_organize_action_' + tone),
        title: count === 1 ? AppStrings.format('chapter_organize_title_' + tone, before.get(ids[0])?.title ?? '') :
          AppStrings.format('chapter_organize_count_' + tone, count),
        reason: operation.reason ?? '', doubt: chapterOrderDoubtText(operation.doubt),
        targetId: classifications[0]?.id ?? ids[0], selected, move: selected ? currentMove : originalMove,
        classifications, noChange: selected &&
          (originalMove !== undefined ? currentMove === undefined : classifications.length === 0) })
    }
    this.cards = cards
    this.route.chrome.tabs!.counts = [cards.filter((card: KomaChapterChangeView): boolean => card.selected).length, 0]
  }

  private move(id: string, to: number, nativeMoved: boolean = false): boolean {
    const from = this.rowSlots.get(id)?.position ?? -1
    if (!this.canEdit || from < 0 || to < 0 || to >= this.rows.length) return false
    if (from === to) return true
    if (!canMoveChapterOrder(this.rows, from, to)) return false
    const previous = this.moves
    this.moves = previous.concat([{ id, anchor: this.rows[to].entry.id, after: to > from }])
    if (this.rebuild(this.chosen, nativeMoved)) {
      this.manuallyMoved.add(id)
      return true
    }
    this.moves = previous
    return false
  }

  private drag(from: number, to: number): void {
    const row = this.canDrag && !this.pendingRows ? chapterOrderDragRow(this.rows, from, to) : undefined
    if (row !== undefined && this.move(row.entry.id, to, true)) return
    if (row !== undefined) this.toast(t('chapter_order_move_boundary'))
    // Native drop may have moved the cached cells even when the move was rejected.
    const lifetime = this.lifetime
    setTimeout((): void => { if (lifetime === this.lifetime) this.manualSource.reload() }, 0)
  }

  private setFilter(filter: ChapterOrderFilter, issue: string = ''): void {
    this.filter = filter
    this.issueFilter = issue
    this.refreshManualList(true)
    this.route.chrome.availableScroller.scrollEdge(Edge.Top)
  }

  private locate(id: string, issue: string = ''): void {
    this.route.chrome.closeSearch()
    this.route.chrome.tabs!.selected = 1
    this.batch = false
    this.checks.show(false, new Set<string>())
    this.selected = []
    this.focusId = id
    this.setFilter(issue ? 'anomaly' : 'all', issue)
    clearTimeout(this.focusTimer)
    const lifetime = this.lifetime
    this.focusTimer = setTimeout((): void => {
      if (this.lifetime !== lifetime || this.focusId !== id || this.route.chrome.tabs?.selected !== 1) return
      const index = this.filteredRows.findIndex((row: ChapterOrderRow): boolean => row.entry.id === id)
      // The native list has a title reserve and the filter row before the chapter block.
      if (index >= 0) this.route.chrome.availableScroller.scrollToIndex(index + this.manualOffset,
        true, ScrollAlign.CENTER)
      this.focusTimer = setTimeout((): void => { this.focusId = '' }, 1800)
    }, 65)
  }

  private toggleBatch(): void {
    this.batch = !this.batch
    this.checks.show(this.batch, new Set<string>(this.selected), this.getUIContext())
    this.selected = []
  }

  private selectChapter(id: string): void {
    if (!this.batch || !this.canEdit || !this.interactiveIds.has(id)) return
    this.selected = this.selected.includes(id) ? this.selected.filter((other: string): boolean => other !== id) :
      this.selected.concat([id])
  }

  private applyBatch(change: ChapterOrganizationOverride, messageKey: string): void {
    if (!this.canEdit || this.selected.length === 0 || !this.catalogCurrent()) return
    const previousDraft = this.draft
    const previousManual = this.manual
    this.manual = new Map<string, ChapterOrganizationOverride>(previousManual)
    for (const id of this.selected) {
      this.manual.set(id, mergeChapterOrganizationOverride(this.manual.get(id), change))
    }
    this.toggleBatch()
    if (!this.rebuild(this.chosen)) {
      this.manual = previousManual
      return
    }
    // Compare against the previous draft so a re-applied action does not look like a new change.
    if (summarizeChapterOrganizationDraft(this.snapshot!, previousDraft, this.draft).dirtyCount > 0) {
      this.toast(t(messageKey))
    }
  }

  private undoDraft(): void {
    if (!this.canEdit) return
    // An explicit undo also rejects an outstanding response to the discarded draft.
    this.cancelAnalysis()
    this.retryPlan = undefined
    this.glmFailure = undefined
    this.noSuggestion = ''
    this.analysisDoubt = ''
    this.analysisError = ''
    this.moves = []
    this.manuallyMoved.clear()
    this.manual.clear()
    if (this.proposal !== undefined &&
      summarizeChapterOrganizationDraft(this.snapshot!, this.saved, this.editBase).dirtyCount === 0) {
      this.rebuild([])
    } else {
      this.editBase = this.saved
      this.retireSuggestions()
      this.projectDraft(this.saved)
    }
  }

  private editChapter(row: ChapterOrderRow): void {
    if (!this.canEdit || !this.editSheet.canOpen) return
    this.editing = { id: row.entry.id, title: row.entry.title, edition: row.edition, category: row.category,
      skip: row.skipAutoContinue || row.sourceManualOnly,
      sourceManualOnly: row.sourceManualOnly, position: row.position + 1, total: this.rows.length }
    this.editSheet.open()
  }

  private saveChapter(changes: ChapterOrganizationOverride, position?: number): string {
    const editing = this.editing
    if (editing === undefined || !this.canEdit || !this.catalogCurrent()) return t('chapter_order_stale')
    const from = this.rowSlots.get(editing.id)!.position
    const to = position ?? from
    if (!canMoveChapterOrder(this.rows, from, to)) return t('chapter_order_move_boundary')
    if (hasChapterOrganizationOverride(changes)) {
      this.manual.set(editing.id, mergeChapterOrganizationOverride(this.manual.get(editing.id), changes))
    }
    if (from !== to) this.move(editing.id, to)
    else this.rebuild(this.chosen)
    return ''
  }

  private catalogCurrent(): boolean {
    const current = this.route.currentCatalog()
    if (current !== undefined && this.route.catalog.workId === current.workId &&
      this.route.catalog.sourceId === current.sourceId &&
      createChapterOrderSnapshot(current.chapters, current).snapshotId === this.snapshot?.snapshotId) return true
    this.retryPlan = undefined
    this.catalogEditable = false
    this.glmFailure = undefined
    this.noSuggestion = ''
    this.analysisDoubt = ''
    this.analysisError = ''
    this.retireSuggestions()
    this.catalogProblem = 'chapter_order_stale'
    return false
  }

  private retireSuggestions(): void {
    this.aiSnapshot = undefined
    this.aiPreview = undefined
    this.proposal = undefined
    this.chosen = []
    this.cards = []
    this.route.chrome.tabs!.counts = [0, 0]
  }

  private confirmSegments(count: number, model: string, current: () => boolean): Promise<boolean> {
    return new Promise<boolean>((resolve): void => {
      if (!current()) {
        resolve(false)
        return
      }
      const dismiss = (): void => { resolve(false) }
      this.dismissPlan = dismiss
      this.getUIContext().showAlertDialog(komaAlertOptions({
        title: t('chapter_order_split_title'),
        message: AppStrings.format('chapter_order_split_notice', model, count, count),
        autoCancel: true, cancel: dismiss,
        primaryButton: { value: t('common_cancel'), action: dismiss },
        secondaryButton: { value: t('chapter_order_generate'), action: (): void => { resolve(current()) } },
      }))
    })
  }

  private async analyze(): Promise<void> {
    const sourceSnapshot = this.snapshot
    if (!this.canAnalyze || !sourceSnapshot || this.modelProblem || this.loadingBinding || !this.catalogCurrent()) return
    const baseline = this.draft
    const movesAtStart = this.moves.length
    const undoAtStart = this.undoRevision
    const draft = chapterOrderDraftSnapshot(sourceSnapshot, baseline.orderedIds, baseline.overrides)
    this.noSuggestion = ''
    this.analysisDoubt = ''
    this.analysisError = ''
    this.glmFailure = undefined
    this.route.busy = true
    const lifetime = this.lifetime
    const started = Date.now()
    let requestedProfile: LlmSourceProfile | undefined
    let requestedBinding: ChapterOrderBinding | undefined
    let requestedRevision = 0
    let currentBindingCheck: (() => boolean) | undefined
    try {
      const context = this.context()
      const binding = ChapterOrderSettings.resolveEffectiveBinding(context)
      const revision = ChapterOrderSettings.revision
      const bindingCurrent = (): boolean => ChapterOrderSettings.isCurrent(context, binding, revision)
      currentBindingCheck = bindingCurrent
      const current = await KomaTranslationSettings.load(context)
      if (lifetime !== this.lifetime || undoAtStart !== this.undoRevision) return
      const source = current.llmSources.find(item => item.profile.sourceProfileId === binding.sourceProfileId)
      this.checkRetry(source?.profile, draft.snapshotId)
      const problem = ChapterOrderSettings.bindingProblem(source, binding)
      if (!source || problem) {
        this.modelProblem = problem
        return
      }
      if (!this.catalogCurrent()) return
      if (!bindingCurrent()) {
        this.analysisError = t('chapter_order_binding_changed')
        this.toast(this.analysisError)
        return
      }
      requestedProfile = source.profile
      requestedBinding = binding
      requestedRevision = revision
      const active = (): boolean => lifetime === this.lifetime && undoAtStart === this.undoRevision
      let segmented = false
      const planCurrent = (): boolean => active() && this.route.visible && this.draft === baseline
      const result = await requestChapterOrderSuggestion(context, draft, source.profile, binding.modelId,
        ChapterOrderSettings.routeHint(source, binding), {
          retryBytes: this.retryPlan?.bytes,
          reasoningEffort: binding.reasoningEffort,
          confirmSegments: async (count: number): Promise<boolean> => {
            segmented = true
            const approved = await this.confirmSegments(count, source.profile.displayName + ' · ' + binding.modelId,
              planCurrent)
            if (active()) this.dismissPlan = undefined
            return approved
          },
          registerCancel: (cancel: () => void): void => { this.abortRequest = cancel },
          onProgress: (index: number, total: number): void => {
            if (active()) this.segmentProgress = AppStrings.format('chapter_order_split_progress', index, total)
          },
          bindingCurrent: (): boolean => active() && (!segmented || planCurrent()) &&
            bindingCurrent() && this.catalogCurrent(),
        })
      if (lifetime !== this.lifetime || undoAtStart !== this.undoRevision) return
      const registry = await KomaTranslationSettings.load(context)
      if (lifetime !== this.lifetime || undoAtStart !== this.undoRevision || !this.catalogCurrent()) return
      const activeSource = registry.llmSources.find(item => item.profile.sourceProfileId === binding.sourceProfileId)
      // Settings may have changed while this route was covered. Only compare the
      // selected connection and chapter settings, even if translation also writes.
      if (!bindingCurrent() || !activeSource ||
        activeSource.profile.sourceRevision !== source.profile.sourceRevision ||
        activeSource.profile.providerPresetId !== source.profile.providerPresetId ||
        activeSource.profile.requestIdentity() !== source.profile.requestIdentity()) {
        this.analysisError = t('chapter_order_binding_changed')
        this.toast(this.analysisError)
        return
      }
      this.segmentProgress = ''
      this.retryPlan = undefined
      const preview = previewChapterOrderProposal(draft, result)
      DiagnosticLogger.info('chapter_order', 'analysis_completed',
        'elapsed_ms=' + String(Date.now() - started) + ' chapters=' + String(draft.entries.length) +
        ' segments=' + String(result.segmentCount ?? 1) + ' protocol=' + String(result.protocolVersion) +
        ' moves=' + String(preview.moves.length) +
        ' classifications=' + String(preview.classifications.length))
      this.analysisDoubt = chapterOrderDoubtText(result.doubt)
      if (!preview.changed) {
        this.editBase = this.draft
        this.moves = []
        this.retireSuggestions()
        if (!this.analysisDoubt) this.noSuggestion = result.reason || t('chapter_order_no_change')
        return
      }
      // The request already includes the edits made before it started. Only
      // replay newer moves, and keep explicit classifications above the advice.
      const manualChanges = summarizeChapterOrganizationDraft(sourceSnapshot, baseline, this.draft)
      const protectedIds = new Set<string>(manualChanges.reorderedIds.concat(
        manualChanges.editionChangedIds, manualChanges.categoryChangedIds, manualChanges.skipChangedIds))
      this.manuallyMoved.forEach((id: string): void => { protectedIds.add(id) })
      const moveConflict = preview.moves.some(move => protectedIds.has(move.after) ||
        move.moved.some(item => protectedIds.has(item.id)) || move.shifted.some(item => protectedIds.has(item.id)))
      this.editBase = baseline
      this.moves = this.moves.slice(movesAtStart)
      this.aiSnapshot = draft
      this.aiPreview = preview
      this.proposalRevision++
      this.proposal = result
      // Keep overlapping order advice visible for review. Applying it later
      // requires a deliberate selection; the latest manual moves still replay last.
      const selection = preview.classifications.map(change => change.operationIndex)
      if (!moveConflict) selection.push(...preview.moves.map(move => move.operationIndex))
      this.rebuild(selection)
    } catch (error) {
      if (lifetime !== this.lifetime || undoAtStart !== this.undoRevision || !this.catalogCurrent()) return
      const code = currentBindingCheck !== undefined && !currentBindingCheck() ?
        'sourceChanged' : (error as ChapterOrderModelError).codes?.[0] ?? ''
      if (code === 'cancelled') {
        this.analysisError = this.retryPlan?.message ?? ''
        return
      }
      const bytes = (error as ChapterOrderModelError).retryBytes
      if (code === 'sourceChanged' || code === 'inputTooLarge') this.retryPlan = undefined
      if (bytes && this.draft !== baseline) {
        this.analysisError = t('chapter_order_plan_changed')
        return
      }
      if (bytes && code !== 'sourceChanged' && requestedProfile && requestedBinding) {
        const registry = await KomaTranslationSettings.load(this.context()).catch(() => undefined)
        if (lifetime !== this.lifetime || undoAtStart !== this.undoRevision || !this.catalogCurrent()) return
        const target = requestedBinding.sourceProfileId
        const profile = registry?.llmSources.find(item => item.profile.sourceProfileId === target)?.profile
        if (this.draft !== baseline || !currentBindingCheck?.() || !profile ||
          requestedProfile.sourceRevision !== profile.sourceRevision ||
          requestedProfile.requestIdentity() !== profile.requestIdentity()) {
          this.retryPlan = undefined
          this.analysisError = t('chapter_order_binding_changed')
          return
        }
        this.retryPlan = { binding: requestedBinding, revision: requestedRevision, sourceRevision: profile.sourceRevision,
          identity: profile.requestIdentity(), snapshotId: draft.snapshotId, bytes, message: this.errorText(code) }
      }
      DiagnosticLogger.error('chapter_order', 'analysis_failed', 'elapsed_ms=' + String(Date.now() - started) +
        (code ? ' code=' + code : ''))
      if (requestedProfile && requestedBinding && (error as ChapterOrderModelError).codes?.[0] === 'http_429_glm_1113') {
        this.glmFailure = { profile: requestedProfile, binding: requestedBinding, revision: requestedRevision,
          switchable: canOfferGlmSwitch(error as Error, requestedProfile, requestedBinding.modelId), displayed: false }
        // onShown refreshes the same binding after Settings. A covered page publishes nothing.
        if (this.route.visible) await this.refreshBinding()
        return
      }
      this.analysisError = this.errorText(code)
      this.toast(this.analysisError)
    } finally {
      if (lifetime === this.lifetime && undoAtStart === this.undoRevision) {
        this.route.busy = false
        this.segmentProgress = ''
        this.abortRequest = undefined
        this.dismissPlan = undefined
      }
    }
  }

  private publishGlmFailure(failure: GlmFailure, registry: KomaTranslationSettingsSnapshot): void {
    if (!this.catalogCurrent()) return
    const profile = failure.profile
    const model = failure.binding.modelId
    const active = registry.llmSources.find(item => item.profile.sourceProfileId === profile.sourceProfileId)
    const matches = failure.switchable ? KomaTranslationSettings.glmSwitchCurrent(registry, profile, model) :
      active !== undefined && active.profile.sourceRevision === profile.sourceRevision &&
        active.profile.providerPresetId === profile.providerPresetId && active.profile.requestIdentity() === profile.requestIdentity()
    if (!matches || !ChapterOrderSettings.isCurrent(this.context(), failure.binding, failure.revision)) {
      this.glmFailure = undefined
      // A late reply needs feedback. An already displayed error simply leaves with its binding.
      this.analysisError = failure.displayed ? '' : t('chapter_order_binding_changed')
      if (!failure.displayed) this.toast(this.analysisError)
      return
    }
    this.analysisError = this.errorText('http_429_glm_1113')
    if (failure.displayed) return
    failure.displayed = true
    if (!failure.switchable || !this.offerGlmSwitch(failure)) this.toast(this.analysisError)
  }

  private offerGlmSwitch(failure: GlmFailure): boolean {
    // Closing the dialog retires its actions, not ownership of the inline error.
    let dismissed = false
    const dismiss = (): void => { dismissed = true }
    const current = (): boolean => !dismissed && this.glmFailure === failure && this.route.visible &&
      ChapterOrderSettings.isCurrent(this.context(), failure.binding, failure.revision) && this.catalogCurrent()
    try {
      this.getUIContext().showAlertDialog(komaAlertOptions({
        title: t('chapter_order_glm_switch'),
        message: AppStrings.format('chapter_order_glm_switch_notice', failure.profile.displayName),
        autoCancel: true, cancel: dismiss,
        primaryButton: { value: t('common_cancel'), action: dismiss },
        secondaryButton: { value: t('chapter_order_glm_switch'), action: () => {
          if (!this.switchingGlm) void this.switchGlm(failure.profile, failure.binding.modelId, current).finally(dismiss)
        } },
      }))
      return true
    } catch (_error) { return false } // Keep the original HTTP notice if the prompt is unavailable.
  }

  // Consent changes future calls only. Never replay a catalog or reset the workbench draft.
  private async switchGlm(profile: LlmSourceProfile, model: string, current: () => boolean): Promise<void> {
    if (this.switchingGlm || !current()) return
    this.switchingGlm = true
    try {
      const saved = await KomaTranslationSettings.switchGlmGeneral(profile, model, current)
      if (!current()) return
      this.glmFailure = undefined
      this.analysisError = saved ? '' : t('chapter_order_binding_changed')
      this.toast(t(saved ? 'chapter_order_glm_switched' : 'chapter_order_binding_changed'))
    } catch (_error) {
      if (current()) this.toast(t('chapter_order_glm_switch_failed'))
    } finally {
      this.switchingGlm = false
    }
  }

  private errorText(code: string): string {
    if (code.startsWith('http_')) return chapterOrderHttpErrorText(code)
    if (code === 'contextExceeded') return t('chapter_order_context_limit')
    if (code === 'inputTooLarge') return t('chapter_order_input_limit')
    if (code === 'segmentConflict') return t('chapter_order_split_conflict')
    if (code === 'modelDisabled') return t('llm_model_blocked')
    if (code === 'missingCredential') return t('chapter_order_connection_credentials')
    if (code === 'timeout') return t('chapter_order_timeout')
    if (code === 'transport') return t('chapter_order_network_error')
    if (code === 'truncatedResponse') return t('chapter_order_truncated')
    if (code === 'responseTooLarge') return t('chapter_order_response_too_large')
    if (code === 'responseUnavailable') return t('chapter_order_response_unavailable')
    if (code === 'responseUnfinished') return t('chapter_order_response_unfinished')
    if (code === 'malformedResponse') return t('chapter_order_parse_error')
    if (code === 'invalidProposalShape') return t('chapter_order_proposal_shape')
    if (code === 'unexpectedField') return t('chapter_order_unexpected_fields')
    if (['incompleteOperation', 'invalidProposalField', 'invalidClassification'].includes(code)) {
      return t('chapter_order_invalid_fields')
    }
    if (['sourceChanged', 'invalidModel', 'invalidBaseUrl', 'unsupportedSource', 'invalidReasoningEffort'].includes(code)) {
      return t('chapter_order_binding_changed')
    }
    return code ? t('chapter_order_rejected') : t('chapter_order_request_failed')
  }

  private apply(): void {
    if (!this.canEdit || this.dirtyCount === 0 || !this.catalogCurrent()) return
    const route = this.route
    const catalog = route.currentCatalog()!
    try {
      if (!chapterOrderLocalStore.saveOrganization(catalog, this.snapshot!.snapshotId,
        this.draft.orderedIds, this.draft.overrides)) {
        this.catalogProblem = 'chapter_order_stale'
        return
      }
      this.invalidateAnalysis()
      route.onSaved()
      this.onClose()
    } catch (_error) { this.toast(t('chapter_order_save_failed')) }
  }

  private restore(): void {
    if (!this.route.hasSaved || this.route.busy) return
    const route = this.route
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: t('chapter_order_restore'), message: t('chapter_order_restore_confirm'), autoCancel: true,
      primaryButton: { value: t('common_cancel'), action: () => {} },
      secondaryButton: { value: t('chapter_order_restore_action'), action: () => {
        try {
          chapterOrderLocalStore.restore(route.catalog.sourceId, route.catalog.workId)
          route.hasSaved = false
          route.chrome.tabs!.iconMenuSlots = 2
          route.onSaved()
          this.onClose()
        } catch (_error) { this.toast(t('chapter_order_save_failed')) }
      } },
    }))
  }

  private interceptBack(): boolean {
    if (this.batchToolbar) {
      this.toggleBatch()
      return true
    }
    if (this.dirtyCount === 0) return false
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: t('chapter_order_discard'), message: t('chapter_order_discard_message'), autoCancel: true,
      primaryButton: { value: t('common_cancel'), action: () => {} },
      secondaryButton: { value: t('chapter_order_discard_action'), action: () => { this.onClose() } },
    }))
    return true
  }

  @Computed
  private get metrics(): KomaDiagnosticMetric[] {
    return [
      { id: 'jump', label: t('chapter_organize_metric_jump'), count: this.issues.jump.length,
        ink: ThemeConstants.BRAND_PRIMARY, fill: ThemeConstants.SOFT_TINT },
      { id: 'edition', label: t('chapter_organize_metric_edition'), count: this.issues.edition.length,
        ink: ThemeConstants.ORGANIZE_INFO, fill: ThemeConstants.ORGANIZE_INFO_FILL },
      { id: 'noise', label: t('chapter_organize_metric_noise'), count: this.issues.noise.length,
        ink: ThemeConstants.ORGANIZE_WARNING, fill: ThemeConstants.ORGANIZE_WARNING_FILL },
      { id: 'category', label: t('chapter_organize_metric_category'), count: this.issues.category.length,
        ink: ThemeConstants.ORGANIZE_CATEGORY, fill: ThemeConstants.ORGANIZE_CATEGORY_FILL },
    ]
  }

  @Computed
  private get issueCount(): number { return this.issueIds('').length }

  private filterLabel(filter: ChapterOrderFilter): string {
    if (filter === 'all') return AppStrings.format('chapter_organize_all_count', this.rows.length)
    if (filter === 'anomaly') return t('chapter_organize_filter_anomaly')
    if (filter === 'other_cat') return t('chapter_organize_filter_other')
    return chapterEditionLabel(filter)
  }

  @Builder
  private SmallText(value: string) {
    Text(value).fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor(ThemeConstants.TEXT_SECONDARY)
      .lineHeight(ThemeConstants.LINE_HEIGHT_CAPTION + 2)
  }

  @Builder
  private CatalogProblem() {
    if (this.catalogProblem) {
      ListItem() {
        GroupedListSection() {
          ConciseListRow({ leadingIcon: $r('sys.symbol.exclamationmark_circle'), title: t(this.catalogProblem),
            wrapTitle: true, showChevron: false })
        }
      }
    }
  }

  @Builder
  private AnalysisActions() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      if (this.segmentProgress) {
        this.SmallText(this.segmentProgress)
        KomaActionButton({ componentId: 'chapter-order-cancel', fullWidth: true, label: t('common_cancel'),
          kind: 'ghost', action: () => { this.cancelAnalysis() } })
      } else {
        KomaActionButton({ componentId: 'chapter-order-analyze', fullWidth: true, icon: $r('sys.symbol.AI'),
          label: t(this.route.busy ? 'chapter_order_generating' : 'chapter_order_generate'),
          kind: 'primary', busy: this.route.busy, isEnabled: this.canAnalyze, action: () => { void this.analyze() } })
      }
      if (this.analysisError) {
        Text(this.analysisError).fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor(ThemeConstants.DANGER)
      }
      if (this.analysisDoubt) this.SmallText(AppStrings.format('chapter_order_doubt', this.analysisDoubt))
      this.SmallText(t('chapter_order_send_notice'))
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  private BindingProblem() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      KomaEmptyState({ icon: $r('sys.symbol.AI'), title: t(this.modelProblem === 'llm_binding_not_configured' || this.modelProblem === 'llm_pick_connection_first' ?
          'chapter_organize_model_missing' : this.modelProblem),
        message: t('chapter_organize_setup_message'), centered: true })
      KomaActionButton({ componentId: 'chapter-order-open-settings', label: t('chapter_order_open_settings'),
        kind: 'primary', fullWidth: true, action: () => { this.onSettings() } })
      this.SmallText(t('chapter_organize_setup_manual'))
    }.width('100%').alignItems(HorizontalAlign.Center)
      .padding({ top: ThemeConstants.SPACE_XXL, left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD })
  }

  @Builder
  private AiContent() {
    this.CatalogProblem()
    if (!this.loadingBinding && this.modelProblem) {
      ListItem() { this.BindingProblem() }
    } else {
      ListItem() {
        KomaDiagnosticHeroCard({ title: this.route.title, cover: this.route.cover,
          subtitle: AppStrings.format('chapter_order_chapter_count', this.rows.length), metrics: this.metrics,
          health: this.issueCount > 0 ? AppStrings.format('chapter_organize_health_findings', this.issueCount) :
            t(this.route.hasSaved ? 'chapter_organize_health_custom' : 'chapter_organize_health_clean'),
          healthInk: this.issueCount > 0 ? ThemeConstants.ORGANIZE_WARNING :
            this.route.hasSaved ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.ORGANIZE_SUCCESS,
          healthFill: this.issueCount > 0 ? ThemeConstants.ORGANIZE_WARNING_FILL :
            this.route.hasSaved ? ThemeConstants.SOFT_TINT : ThemeConstants.ORGANIZE_SUCCESS_FILL,
          loading: this.loadingBinding, model: this.modelLabel,
          onMetric: (kind: string): void => {
            const id = this.issueIds(kind)[0]
            if (id !== undefined) this.locate(id, kind)
          } })
      }
      if (!this.loadingBinding) ListItem() { this.AnalysisActions() }
    }
    if (this.cards.length > 0) {
      ListItem() {
        Row() {
          Column() {
            SuggestionCount({ count: this.route.chrome.tabs!.counts[0], total: this.cards.length })
          }.layoutWeight(1)
          KomaActionButton({ animateContent: true, label: t(this.route.chrome.tabs!.counts[0] === this.cards.length ?
            'chapter_organize_unselect_all' : 'library_action_select_all'), kind: 'ghost', compact: true, isEnabled: this.canAnalyze,
            action: () => {
              if (!this.canAnalyze) return
              this.rebuild(this.route.chrome.tabs!.counts[0] === this.cards.length ? [] :
                this.cards.map((card: KomaChapterChangeView): number => card.index))
            } })
        }.width('100%')
      }
      ForEach(this.cards, (card: KomaChapterChangeView): void => {
        ListItem() {
          KomaChapterChangeCard({ change: this.cards.find((item: KomaChapterChangeView): boolean =>
            item.index === card.index)!, isEnabled: this.canAnalyze,
            onSelect: (selected: boolean): void => { this.choose(card.index, selected) },
            onLocate: (): void => { this.locate(card.targetId) } })
        }
      }, (card: KomaChapterChangeView): string => this.proposalRevision + '/' + card.index)
    } else if (this.noSuggestion) {
      ListItem() {
        Row({ space: ThemeConstants.SPACE_SM }) {
          SymbolGlyph($r('sys.symbol.checkmark_circle')).fontSize(16).fontColor([ThemeConstants.ORGANIZE_SUCCESS])
            .margin({ top: 1 })
          Text(this.noSuggestion).layoutWeight(1)
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor(ThemeConstants.ORGANIZE_SUCCESS)
            .lineHeight(ThemeConstants.LINE_HEIGHT_CAPTION + 2)
        }.width('100%').alignItems(VerticalAlign.Top)
          .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD, top: 10, bottom: 10 })
          .backgroundColor(ThemeConstants.ORGANIZE_SUCCESS_FILL)
          .borderRadius(ThemeConstants.RADIUS_MD)
      }
    }
  }

  @Builder
  private FilterChip(filter: ChapterOrderFilter) {
    Row() {
      KomaMenuChip({ label: this.filterLabel(filter), active: this.filter === filter, showIndicator: false,
        motionPrefix: this.filterLabel(filter), controlHeight: KomaChipSize.COMPACT_HEIGHT })
        .accessibilityLevel('no-hide-descendants')
    }
    // Match the detail's selected-condition surface without changing the rail or its touch targets.
    .height(KomaChipSize.COMPACT_RAIL_HIT_HEIGHT)
    .alignItems(VerticalAlign.Center)
    .id('chapter-order-filter-' + filter)
    .focusable(true)
    .accessibilityText(this.filterLabel(filter))
    .accessibilityRole(AccessibilityRoleType.BUTTON)
    .accessibilitySelected(this.filter === filter)
    .onClick(() => { this.setFilter(filter) })
  }

  @Builder
  private ManualFilters() {
    Column({ space: ThemeConstants.SPACE_SM }) {
      Row({ space: ThemeConstants.SPACE_SM }) {
        Scroll() {
          Row({ space: KomaChipSize.COMPACT_GAP }) {
            this.FilterChip('all')
            this.FilterChip('anomaly')
            this.FilterChip('serial')
            this.FilterChip('tankobon')
            this.FilterChip('other_cat')
          }
          // The native fading edge follows scroll boundaries, as on the modern shelf.
        }
        .id('chapter-order-filter-rail')
        .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
        .fadingEdge(true, { fadingEdgeLength: LengthMetrics.vp(FILTER_EDGE_FADE) })
        .layoutWeight(1).align(Alignment.Start)
        KomaActionButton({ componentId: 'chapter-order-batch', kind: this.batch ? 'primary' : 'secondary',
          chapterBatch: { idle: t('chapter_organize_batch'), active: t('chapter_organize_batch_done') },
          compact: true, controlHeight: KomaChipSize.TOOLBAR_HEIGHT, isEnabled: this.canEdit,
          label: t(this.batch ? 'chapter_organize_batch_done' : 'chapter_organize_batch'),
          accessibilityLabel: t(this.batch ? 'chapter_organize_batch_done' : 'chapter_organize_batch'),
          action: () => { this.toggleBatch() } })
      }.width('100%')
      KomaChangingText({ value: t(this.batch ? 'chapter_organize_batch_hint' :
        this.canDrag ? 'chapter_organize_manual_hint' : 'chapter_organize_filtered_hint'),
        textSize: ThemeConstants.FONT_SIZE_CAPTION, leading: ThemeConstants.LINE_HEIGHT_CAPTION + 2,
        lines: undefined, ink: ThemeConstants.TEXT_SECONDARY })
    }.width('100%').alignItems(HorizontalAlign.Start)
      .padding({ top: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_MD })
  }

  @Computed
  private get checkedIds(): Set<string> { return new Set<string>(this.selected) }

  @Builder
  private PositionPrefix(row: ChapterOrderRow) {
    if (this.checks.visible) {
      Checkbox({ name: row.entry.id }).select(this.checks.checked(row.entry.id, this.checkedIds))
        .enabled(this.batch && this.interactiveIds.has(row.entry.id))
        .accessibilityLevel(this.batch ? 'yes' : 'no')
        .transition(TransitionEffect.OPACITY)
        .selectedColor(ThemeConstants.BRAND_PRIMARY).width(24).height(24).margin(0)
        .accessibilityText(row.entry.title)
        .onChange((selected: boolean) => {
          if (selected !== this.selected.includes(row.entry.id)) this.selectChapter(row.entry.id)
        })
    } else {
      ManualPosition({ ordinal: row.position + 1, nativeMoveRevision: this.nativeMoveRevision })
        .transition(TransitionEffect.OPACITY)
        .accessibilityText(String((this.rowSlots.get(row.entry.id)?.position ?? row.position) + 1))
    }
  }

  @Builder
  private DragHandle() {
    if (this.showHandle) {
      SymbolGlyph($r('sys.symbol.line_3_horizontal')).fontSize(20).fontColor([ThemeConstants.TEXT_SECONDARY])
        .accessibilityText(t('library_category_drag_to_sort'))
        .accessibilityLevel(this.canDrag && !this.pendingRows ? 'yes' : 'no')
        .transition(TransitionEffect.OPACITY)
    }
  }

  // ConciseListRow invokes the slot as a plain function. Only the builder
  // supplies the ArkUI construction context for this ViewV2 child.
  @Builder
  private ChapterDescription(row: ChapterOrderRow) {
    ManualChapterText({ row })
  }

  @Builder
  private EditorRow(row: ChapterOrderRow) {
    GroupedListRowSurface({ first: this.paintedRows[0] === row,
      last: this.paintedRows[this.paintedRows.length - 1] === row, movingCells: this.canDrag && !this.pendingRows }) {
      ConciseListRow({ title: row.entry.title, showChevron: false, isEnabled: this.canEdit,
        prefixActsAsLeading: true, prefixBuilderParam: (): void => { this.PositionPrefix(row) },
        textBuilderParam: (): void => { this.ChapterDescription(row) },
        suffixBuilderParam: (): void => { this.DragHandle() },
        action: (): void => {
          if (!this.interactiveIds.has(row.entry.id)) return
          if (this.batch) this.selectChapter(row.entry.id)
          else this.editChapter(this.rowSlots.get(row.entry.id)!)
        },
      })
        .backgroundColor(this.focusId === row.entry.id ? ThemeConstants.SOFT_TINT : Color.Transparent)
        .accessibilityDescription(this.batch ? t('chapter_organize_batch') : t('chapter_organize_edit'))
      if (this.paintedRows[this.paintedRows.length - 1] !== row) ListDivider()
    }
  }

  @Builder
  private ManualContent() {
    this.CatalogProblem()
    ListItem() { this.ManualFilters() }
    if (this.paintedRows.length === 0) {
      ListItem() {
        KomaEmptyState({ icon: $r('sys.symbol.magnifyingglass'), title: t('chapter_order_search_empty') })
      }
    } else {
      LazyForEach(this.manualSource, (row: ChapterOrderRow): void => {
        ListItem() { this.EditorRow(row) }
          .hitTestBehavior(this.interactiveIds.has(row.entry.id) ? HitTestMode.Default : HitTestMode.None)
          .accessibilityLevel(this.interactiveIds.has(row.entry.id) ? 'auto' : 'no-hide-descendants')
          .attributeModifier(this.manualMotion.item(this.route.chrome.availableScroller,
            this.paintedIndices.get(row.entry.id) ?? -1))
          .zIndex(this.manualMotion.itemZIndex(this.route.chrome.availableScroller,
            this.paintedIndices.get(row.entry.id) ?? -1))
      }, (row: ChapterOrderRow): string => row.entry.id)
        .onMove(this.canDrag && !this.pendingRows ? this.onNativeMove : undefined)
    }
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Stack() {
        SecondaryListScaffold({ titleSearch: this.route.chrome.search, scroller: this.route.chrome.scroller,
          reserveTitleBar: true, includeTopSafeArea: true, includeKeyboardPadding: true,
          pinnedOverlayHeight: this.route.chrome.inlineSections ? 0 : SOURCE_MANAGER_SECTIONS_HEIGHT,
          bottomPadding: ThemeConstants.SPACE_XL + (this.showsFloatingToolbar ? SELECTION_TOOLBAR_CLEARANCE : 0),
        }) { this.AiContent() }
      }.width('100%').height('100%')
        .visibility(this.route.chrome.tabs?.selected === 0 ? Visibility.Visible : Visibility.Hidden)
      Stack() {
        SecondaryListScaffold({ titleSearch: this.route.chrome.search, scroller: this.route.chrome.availableScroller, listSpace: 0,
          onVisibleContentChange: (start: VisibleListContentInfo): void => { this.firstManual = start.index },
          onScrollStart: (): void => { this.manualScrolling = true },
          onScrollStop: (): void => { this.manualScrolling = false },
          reserveTitleBar: true, includeTopSafeArea: true, includeKeyboardPadding: true,
          pinnedOverlayHeight: this.route.chrome.inlineSections ? 0 : SOURCE_MANAGER_SECTIONS_HEIGHT,
          bottomPadding: ThemeConstants.SPACE_XL + (this.showsFloatingToolbar ? SELECTION_TOOLBAR_CLEARANCE : 0),
        }) { this.ManualContent() }
      }.width('100%').height('100%')
        .visibility(this.route.chrome.tabs?.selected === 1 ? Visibility.Visible : Visibility.Hidden)
      if (this.showsFloatingToolbar) {
        KomaSelectionToolbar({ actions: this.toolbarActions, bottomInset: this.safeArea.bottomAvoidHeight,
          countText: AppStrings.format(this.batchToolbar ? 'chapter_organize_selected' : 'chapter_organize_dirty',
            this.batchToolbar ? this.selected.length : this.dirtyCount),
          countValue: String(this.batchToolbar ? this.selected.length : this.dirtyCount),
          countCaption: t(this.batchToolbar ? 'chapter_organize_selected_caption' : 'chapter_organize_dirty_caption') })
      }
      KomaManagedSheet({ presentation: this.editSheet, anchorSize: 0,
        options: { height: SheetSize.FIT_CONTENT, detents: [520, SheetSize.LARGE], detentSelection: 520,
          enableOutsideInteractive: false, scrollSizeMode: ScrollSizeMode.CONTINUOUS,
          enableFloatingDragBar: true, keyboardAvoidMode: SheetKeyboardAvoidMode.TRANSLATE_AND_SCROLL },
        onClosed: () => { this.editing = undefined } }) {
        if (this.editing !== undefined) {
          ChapterOrganizeEditSheet({ chapter: this.editing,
            onClose: (): void => { this.editSheet.requestClose() },
            onSave: (changes: ChapterOrganizationOverride, position?: number): string => this.saveChapter(changes, position) })
        }
      }
    }.width('100%').height('100%')
  }
}

// Grid reorders commit in a zero-duration transaction. Animate only the
// mounted number after that commit. Native drops already own the movement.
@ComponentV2
struct ManualPosition {
  @Require @Param ordinal: number
  @Require @Param nativeMoveRevision: number
  @Local private drawn: number = 0
  private lastDrop: number = 0
  private readonly motion: LibraryContentMotion = new LibraryContentMotion()

  aboutToAppear(): void {
    this.lastDrop = this.nativeMoveRevision
    this.drawn = this.ordinal
  }

  aboutToDisappear(): void { this.motion.cancel() }

  @Monitor('ordinal', 'nativeMoveRevision')
  private changePosition(): void {
    if (this.lastDrop !== this.nativeMoveRevision) {
      this.motion.cancel()
      this.lastDrop = this.nativeMoveRevision
      this.drawn = this.ordinal
      return
    }
    this.motion.update(this.getUIContext(), 200, (): boolean => this.drawn !== this.ordinal,
      (): void => { this.drawn = this.ordinal })
  }

  build() {
    Stack() {
      ForEach([this.drawn], (position: number): void => {
        Text(String(position)).width(26).textAlign(TextAlign.Center).fontFamily('monospace')
          .fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.TEXT_SECONDARY)
          .transition(TransitionEffect.OPACITY)
      }, (position: number): string => String(position))
    }.width(26).accessibilityLevel('no-hide-descendants')
  }
}

// A stable LazyForEach key owns these badges. Do not animate the row source,
// its native position or the first bind of a recycled cell.
@ComponentV2
struct ManualChapterText {
  @Require @Param row: ChapterOrderRow
  @Builder
  private Tag(text: string, ink: ResourceColor, fill: ResourceColor) {
    Text(text).fontSize(ThemeConstants.FONT_SIZE_TAG).fontColor(ink)
      .borderRadius(ThemeConstants.RADIUS_ROUND).transition(TransitionEffect.OPACITY)
      .backgroundColor(fill).padding({ left: 6, right: 6, top: 2, bottom: 2 })
      .margin({ right: ThemeConstants.SPACE_XS, top: 2 })
  }

  build() {
    Column({ space: ThemeConstants.SPACE_XS }) {
      Text(this.row.entry.title).fontSize(ThemeConstants.FONT_SIZE_META).fontWeight(FontWeight.Medium)
        .fontColor(defaultSkipAutoContinue(this.row.category) ? ThemeConstants.TEXT_SECONDARY : ThemeConstants.TEXT_PRIMARY)
        .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.row.edition !== 'serial' || this.row.category !== 'main' || this.row.skipAutoContinue ||
        this.row.sourceManualOnly) {
        Flex({ wrap: FlexWrap.Wrap }) {
          if (this.row.edition !== 'serial') {
            ForEach([this.row.edition], (edition: ChapterEdition): void => {
              this.Tag(chapterEditionLabel(edition), ThemeConstants.ORGANIZE_INFO, ThemeConstants.ORGANIZE_INFO_FILL)
            }, (edition: ChapterEdition): string => edition)
          }
          if (this.row.category !== 'main') {
            ForEach([this.row.category], (category: ChapterCategory): void => {
              this.Tag(chapterCategoryLabel(category),
                defaultSkipAutoContinue(category) ? ThemeConstants.ORGANIZE_WARNING : ThemeConstants.ORGANIZE_CATEGORY,
                defaultSkipAutoContinue(category) ? ThemeConstants.ORGANIZE_WARNING_FILL : ThemeConstants.ORGANIZE_CATEGORY_FILL)
            }, (category: ChapterCategory): string => category)
          }
          if (this.row.skipAutoContinue) {
            this.Tag(t('chapter_organize_skip_badge'), ThemeConstants.ORGANIZE_WARNING, ThemeConstants.ORGANIZE_WARNING_FILL)
          } else if (this.row.sourceManualOnly) {
            Text(t('chapter_order_manual_only')).fontSize(ThemeConstants.FONT_SIZE_CAPTION)
              .fontColor(ThemeConstants.TEXT_SECONDARY).lineHeight(ThemeConstants.LINE_HEIGHT_CAPTION + 2)
          }
        }.width('100%')
      }
    }.width('100%').alignItems(HorizontalAlign.Start)
  }
}

@ComponentV2
struct SuggestionCount {
  @Require @Param count: number
  @Require @Param total: number
  @Local private drawn: number = 0
  private readonly motion: LibraryContentMotion = new LibraryContentMotion()

  aboutToAppear(): void { this.drawn = this.count }
  aboutToDisappear(): void { this.motion.cancel() }

  @Monitor('count', 'total')
  private updateCount(): void {
    this.motion.update(this.getUIContext(), 200, (): boolean => this.drawn !== this.count,
      (): void => { this.drawn = this.count })
  }

  build() {
    Stack({ alignContent: Alignment.Start }) {
      ForEach([this.drawn], (selected: number): void => {
        SectionHeader({ title: AppStrings.format('chapter_order_suggestions', selected, this.total) })
          .transition(TransitionEffect.OPACITY)
      }, (selected: number): string => String(selected))
    }
    .width('100%').accessibilityGroup(true)
    .accessibilityText(AppStrings.format('chapter_order_suggestions', this.count, this.total))
  }
}
