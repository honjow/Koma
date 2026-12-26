import { common } from '@kit.AbilityKit'
import { AppStrings } from '../i18n/AppStrings'
import { ConciseListRow } from '../components/ui/ConciseListRow'
import { GroupedListRowSurface, GroupedListSection, ListDivider, SectionHeader } from '../components/ui/GroupedListSection'
import { KomaEmptyState } from '../components/ui/KomaEmptyState'
import { KomaSelectionToolbar, KomaSelectionToolbarAction, SELECTION_TOOLBAR_CLEARANCE } from '../components/ui/KomaSelectionToolbar'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { SOURCE_MANAGER_SECTIONS_HEIGHT } from '../components/SourceCatalogSections'
import { SourceCatalogPageChrome, SourceCatalogTabs } from '../state/SourceCatalogPageChrome'
import {
  ChapterOrderManualMove, ChapterOrderRow, ChapterOrderRowSource, canDragChapterOrder, canMoveChapterOrder,
  chapterOrderDragRow, chapterOrderPositionLabel, positionChapterOrderRows, replayChapterOrderMoves,
} from '../model/ChapterOrderWorkbenchState'
import { KomaActionButton } from '../components/ui/KomaActionButton'
import { KomaTextInputDialog } from '../components/ui/KomaTextInputDialog'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import {
  ChapterOrderMovedItem, ChapterOrderOperation, ChapterOrderPreview, ChapterOrderPreviewMove, ChapterOrderProposal, ChapterOrderSnapshot, ChapterOrderSnapshotEntry,
  ReaderChapterOrderCatalog, chapterOrderDraftSnapshot, createChapterOrderSnapshot,
  detectChapterOrderIssues, previewChapterOrderProposal, sameChapterIds,
} from '../model/ChapterOrderTidy'
import { chapterOrderLocalStore } from '../model/ChapterOrderLocalStore'
import { KomaTranslationSettings } from '../readerTranslation/KomaTranslationSettings'
import { ChapterOrderSettings } from '../readerTranslation/services/ChapterOrderSettings'
import {
  CHAPTER_ORDER_MAX_ENTRIES, ChapterOrderModelError, chapterOrderDoubtText, requestChapterOrderSuggestion,
} from '../readerTranslation/services/ChapterOrderModelService'
import { komaAlertOptions, komaCustomDialogOptions, komaShowToast, komaToastOptions } from '../theme/KomaPopupOptions'
import { ThemeConstants } from '../theme/ThemeConstants'
import { LayoutSafeAreaState, connectLayoutSafeArea } from '../state/LayoutSafeAreaState'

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

  readonly title: string
  readonly catalog: ReaderChapterOrderCatalog
  readonly currentCatalog: () => ReaderChapterOrderCatalog | undefined
  readonly onSaved: () => void

  constructor(title: string, catalog: ReaderChapterOrderCatalog,
    currentCatalog: () => ReaderChapterOrderCatalog | undefined, onSaved: () => void) {
    const tabs = new SourceCatalogTabs()
    tabs.labels = [t('chapter_order_ai_tab'), t('chapter_order_manual_tab')]
    tabs.title = t('chapter_order_review')
    tabs.placeholder = t('chapter_order_search')
    tabs.counts = [0, 0]
    tabs.iconMenuSlots = 2
    this.chrome.tabs = tabs
    this.title = title
    this.catalog = catalog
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
  @Local private resultReason: string = ''
  @Local private resultDoubt: string = ''
  @Local private savedIds: string[] = []
  @Local private moves: ChapterOrderManualMove[] = []
  @Local private proposal?: ChapterOrderProposal = undefined
  @Local private proposalRevision: number = 0
  @Local private chosen: number[] = []
  @Local private selectionPreview?: ChapterOrderPreview = undefined
  @Local private expandedShifts: number[] = []
  @Local private editingPosition: string = ''
  @Local private positionError: string = ''
  @Local private editingChapter: string = ''
  private snapshot?: ChapterOrderSnapshot
  private aiSnapshot?: ChapterOrderSnapshot
  private editBaseIds: string[] = []
  private aiPreview?: ChapterOrderPreview
  private readonly manualSource: ChapterOrderRowSource = new ChapterOrderRowSource()
  private readonly rowSlots: Map<string, ChapterOrderRow> = new Map()
  private readonly onNativeMove: OnMoveHandler = (from: number, to: number): void => { this.drag(from, to) }
  private readonly entries: Map<string, ChapterOrderSnapshotEntry> = new Map()
  private lifetime: number = 0
  private bindingRead: number = 0
  private dialogId: number = -1
  private dialogOpening: boolean = false
  private findings: string = ''

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  aboutToAppear(): void {
    const route = this.route
    this.lifetime++
    route.requestRestore = (): void => { this.restore() }
    route.interceptBack = (): boolean => this.interceptBack()
    route.refreshBinding = (): void => { void this.refreshBinding() }
    const snapshot = createChapterOrderSnapshot(route.catalog.chapters, route.catalog)
    this.snapshot = snapshot
    this.catalogEditable = snapshot.complete && snapshot.duplicateIds.length === 0 && snapshot.entries.length > 1
    snapshot.entries.forEach((entry: ChapterOrderSnapshotEntry): void => {
      this.entries.set(entry.id, entry)
      this.rowSlots.set(entry.id, new ChapterOrderRow(entry))
    })
    const analysis = detectChapterOrderIssues(snapshot)
    this.findings = AppStrings.format('chapter_order_findings', analysis.backwardJumpCount,
      analysis.sameTitleMultipleIdsCount, analysis.mixedEditionCount)
    this.savedIds = chapterOrderLocalStore.draft(route.catalog, snapshot)
    const saved = chapterOrderLocalStore.saved(route.catalog.sourceId, route.catalog.workId)
    this.route.hasSaved = saved !== undefined
    this.route.chrome.tabs!.iconMenuSlots = this.route.hasSaved ? 3 : 2
    this.editBaseIds = this.savedIds.slice()
    this.setOrder(this.savedIds)
    if (snapshot.duplicateIds.length > 0) this.catalogProblem = 'chapter_order_ambiguous'
    else if (saved !== undefined && saved.orderedIds === undefined && sameChapterIds(snapshot.originalIds, this.savedIds)) {
      this.catalogProblem = 'chapter_order_stale'
    }
    void this.refreshBinding()
  }

  aboutToDisappear(): void {
    this.lifetime++
    this.bindingRead++
    this.closePosition()
    this.route.busy = false
    this.route.interceptBack = () => false
    this.route.refreshBinding = () => {}
    this.route.requestRestore = () => {}
  }

  private async refreshBinding(): Promise<void> {
    const id = ++this.bindingRead
    try {
      const context = this.context()
      const binding = ChapterOrderSettings.load(context)
      const registry = await KomaTranslationSettings.load(context)
      if (id !== this.bindingRead) return
      const source = registry.llmSources.find(item => item.profile.sourceProfileId === binding.sourceProfileId)
      this.modelProblem = ChapterOrderSettings.bindingProblem(source, binding)
      this.modelLabel = source && binding.modelId ? source.profile.displayName + ' · ' + binding.modelId : ''
    } catch (_error) {
      if (id !== this.bindingRead) return
      this.modelLabel = ''
      this.modelProblem = 'chapter_order_settings_load_failed'
    } finally {
      if (id === this.bindingRead) this.loadingBinding = false
    }
  }

  @Computed
  private get filteredRows(): ChapterOrderRow[] { return this.filterRows(this.rows) }

  private filterRows(rows: ChapterOrderRow[]): ChapterOrderRow[] {
    const query = this.route.chrome.search.query.trim().toLowerCase()
    return query ? rows.filter((row: ChapterOrderRow): boolean =>
      row.entry.title.toLowerCase().includes(query)) : rows
  }

  @Computed
  private get dirty(): boolean { return !sameChapterIds(this.savedIds, this.rowIds()) }

  @Computed
  private get canEdit(): boolean { return !this.route.busy && this.catalogEditable }

  @Computed
  private get canDrag(): boolean { return canDragChapterOrder(this.canEdit, this.route.chrome.search.query) }

  @Computed
  private get showsFloatingToolbar(): boolean { return this.dirty || this.moves.length > 0 }

  @Computed
  private get toolbarActions(): KomaSelectionToolbarAction[] {
    const actions: KomaSelectionToolbarAction[] = []
    if (this.moves.length > 0) {
      actions.push({ id: 'chapter-order-undo', icon: $r('sys.symbol.arrow_counterclockwise'),
        label: t('chapter_order_undo_short'), accessibilityText: t('chapter_order_undo'),
        enabled: this.canEdit, onClick: (): void => { this.undoMove() } })
    }
    actions.push({ id: 'chapter-order-apply', icon: $r('sys.symbol.checkmark'),
      label: t('chapter_order_apply_short'), accessibilityText: t('chapter_order_apply'),
      enabled: this.canEdit && this.dirty, onClick: (): void => { if (this.catalogCurrent()) this.apply() } })
    return actions
  }

  @Monitor('route.chrome.search.queryChangeSeq', 'route.chrome.search.querySubmitSeq')
  private updateSearch(): void {
    this.manualSource.replace(this.filterRows(this.rows))
    this.route.chrome.availableScroller.scrollEdge(Edge.Top)
  }

  private rowIds(): string[] { return this.rows.map((row: ChapterOrderRow): string => row.entry.id) }

  private setOrder(ids: string[], nativeMoved: boolean = false): void {
    const rows = positionChapterOrderRows(ids, this.rowSlots)
    // Native movement and first mount both require the data source to be up
    // to date in this event. A computed UI projection may refresh a frame later.
    this.manualSource.replace(this.filterRows(rows), nativeMoved)
    this.rows = rows
  }

  private toast(message: string): void {
    komaShowToast(this.getUIContext(), komaToastOptions({ message }))
  }

  private rebuild(selection: number[], nativeMoved: boolean = false): boolean {
    const base = this.aiSnapshot
    const fullProposal = this.proposal
    if (!base || !fullProposal) {
      this.setOrder(replayChapterOrderMoves(this.editBaseIds, this.moves), nativeMoved)
      return true
    }
    const partial: ChapterOrderProposal = {
      protocolVersion: fullProposal.protocolVersion, snapshotId: fullProposal.snapshotId,
      generation: fullProposal.generation,
      operations: fullProposal.operations?.filter((_move: ChapterOrderOperation, index: number): boolean =>
        selection.includes(index)),
    }
    const preview = previewChapterOrderProposal(base, partial)
    if (!preview.accepted) {
      this.toast(t('chapter_order_selection_conflict'))
      return false
    }
    this.selectionPreview = preview
    this.setOrder(replayChapterOrderMoves(preview.suggestedIds, this.moves), nativeMoved)
    return true
  }

  private choose(index: number, enabled: boolean): void {
    if (!this.canEdit) return
    const next = this.chosen.filter((item: number): boolean => item !== index)
    if (enabled) next.push(index)
    if (this.rebuild(next)) this.chosen = next
  }

  private move(id: string, to: number, nativeMoved: boolean = false): boolean {
    const from = this.rowSlots.get(id)?.position ?? -1
    if (!this.canEdit || from < 0 || to < 0 || to >= this.rows.length) return false
    if (from === to) return true
    if (!canMoveChapterOrder(this.rows, from, to)) {
      if (nativeMoved) this.toast(t('chapter_order_move_boundary'))
      else this.positionError = t('chapter_order_move_boundary')
      return false
    }
    const previous = this.moves
    this.moves = previous.concat([{ id, anchor: this.rows[to].entry.id, after: to > from }])
    if (this.rebuild(this.chosen, nativeMoved)) return true
    this.moves = previous
    return false
  }

  private drag(from: number, to: number): void {
    const row = this.canDrag ? chapterOrderDragRow(this.rows, from, to) : undefined
    if (row !== undefined && this.move(row.entry.id, to, true)) return
    // ArkUI may have moved its cached cells before reporting a rejected drop.
    // Reconcile after native drop dispatch with the unchanged order.
    const lifetime = this.lifetime
    setTimeout((): void => { if (lifetime === this.lifetime) this.manualSource.reload() }, 0)
  }

  private undoMove(): void {
    if (!this.canEdit || this.moves.length === 0) return
    const previous = this.moves
    this.moves = previous.slice(0, -1)
    if (!this.rebuild(this.chosen)) this.moves = previous
  }

  private openPosition(row: ChapterOrderRow): void {
    if (!this.canEdit || this.dialogId >= 0 || this.dialogOpening) return
    this.dialogOpening = true
    this.editingChapter = row.entry.id
    this.editingPosition = String(row.position + 1)
    this.positionError = ''
    const lifetime = this.lifetime
    void this.getUIContext().getPromptAction().openCustomDialog(komaCustomDialogOptions({
      builder: (): void => { this.PositionDialog() }, alignment: DialogAlignment.Center,
      autoCancel: true, onDidDisappear: (): void => { this.dialogId = -1 },
    })).then((id: number): void => {
      this.dialogId = id
      if (lifetime !== this.lifetime) this.closePosition()
    }).catch((): void => { if (lifetime === this.lifetime) this.toast(t('chapter_order_position_invalid')) })
      .finally((): void => { this.dialogOpening = false })
  }

  private closePosition(): void {
    if (this.dialogId < 0) return
    const id = this.dialogId
    this.dialogId = -1
    this.getUIContext().getPromptAction().closeCustomDialog(id)
  }

  private confirmPosition(): void {
    const value = this.editingPosition.trim()
    const to = Number(value)
    if (!/^\d+$/.test(value) || to < 1 || to > this.rows.length) {
      this.positionError = AppStrings.format('chapter_order_position_range', this.rows.length)
      return
    }
    if (this.move(this.editingChapter, to - 1)) this.closePosition()
  }

  private catalogCurrent(): boolean {
    const current = this.route.currentCatalog()
    if (current !== undefined && this.route.catalog.workId === current.workId &&
      this.route.catalog.sourceId === current.sourceId &&
      createChapterOrderSnapshot(current.chapters, current).snapshotId === this.snapshot?.snapshotId) return true
    this.catalogEditable = false
    this.proposal = undefined
    this.selectionPreview = undefined
    this.catalogProblem = 'chapter_order_stale'
    return false
  }

  private finishWithoutSuggestion(draft: ChapterOrderSnapshot): void {
    // The current order was the latest request's input. Keep it editable, but
    // retire choices whose operations were anchored to an earlier AI snapshot.
    if (this.proposal === undefined) return
    this.editBaseIds = draft.originalIds.slice()
    this.aiSnapshot = undefined
    this.aiPreview = undefined
    this.proposal = undefined
    this.selectionPreview = undefined
    this.chosen = []
    this.moves = []
  }

  private async analyze(): Promise<void> {
    const sourceSnapshot = this.snapshot
    if (!this.canEdit || !sourceSnapshot || this.modelProblem || this.loadingBinding || !this.catalogCurrent()) return
    const draft = chapterOrderDraftSnapshot(sourceSnapshot, this.rowIds())
    this.route.busy = true
    const lifetime = this.lifetime
    const started = Date.now()
    try {
      const context = this.context()
      const binding = ChapterOrderSettings.load(context)
      const current = await KomaTranslationSettings.load(context)
      if (lifetime !== this.lifetime) return
      const source = current.llmSources.find(item => item.profile.sourceProfileId === binding.sourceProfileId)
      const problem = ChapterOrderSettings.bindingProblem(source, binding)
      if (!source || problem) {
        this.modelProblem = problem
        return
      }
      if (!this.catalogCurrent()) return
      const result = await requestChapterOrderSuggestion(context, draft, source.profile, binding.modelId,
        ChapterOrderSettings.routeHint(source, binding))
      if (lifetime !== this.lifetime || !this.catalogCurrent()) return
      const preview = previewChapterOrderProposal(draft, result)
      this.resultReason = result.reason ?? ''
      this.resultDoubt = chapterOrderDoubtText(result.doubt)
      DiagnosticLogger.info('chapter_order', 'analysis_completed',
        'elapsed_ms=' + String(Date.now() - started) + ' chapters=' + String(draft.entries.length) +
        ' moves=' + String(preview.moves.length))
      if (!preview.changed) {
        this.finishWithoutSuggestion(draft)
        this.toast(t('chapter_order_no_change'))
        return
      }
      this.aiSnapshot = draft
      this.aiPreview = preview
      this.selectionPreview = preview
      this.expandedShifts = []
      this.proposalRevision++
      this.proposal = result
      this.chosen = preview.moves.map(move => move.operationIndex)
      this.moves = []
      this.setOrder(preview.suggestedIds)
    } catch (error) {
      if (lifetime !== this.lifetime) return
      this.finishWithoutSuggestion(draft)
      const code = (error as ChapterOrderModelError).codes?.[0] ?? ''
      this.toast(this.errorText(code))
      DiagnosticLogger.info('chapter_order', 'analysis_failed', 'elapsed_ms=' + String(Date.now() - started) +
        (code ? ' code=' + code : ''))
    } finally {
      if (lifetime === this.lifetime) this.route.busy = false
    }
  }

  private errorText(code: string): string {
    if (code.startsWith('http_')) return AppStrings.format('chapter_order_http_error', code.slice(5))
    if (code === 'inputTooLarge') return AppStrings.format('chapter_order_input_limit', CHAPTER_ORDER_MAX_ENTRIES)
    if (code === 'modelDisabled') return t('llm_model_blocked')
    if (code === 'missingCredential') return t('chapter_order_connection_credentials')
    if (code === 'transport') return t('chapter_order_network_error')
    if (code === 'truncatedResponse' || code === 'responseTooLarge') return t('chapter_order_truncated')
    if (['malformedResponse', 'unexpectedField', 'incompleteOperation'].includes(code)) return t('chapter_order_parse_error')
    if (['sourceChanged', 'invalidModel', 'invalidBaseUrl', 'unsupportedSource'].includes(code)) {
      return t('chapter_order_binding_changed')
    }
    return code ? t('chapter_order_rejected') : t('chapter_order_request_failed')
  }

  private apply(): void {
    const route = this.route
    const original = this.snapshot
    const catalog = route.currentCatalog()
    if (!this.canEdit || !this.dirty || !original || !catalog ||
      catalog.workId !== route.catalog.workId || catalog.sourceId !== route.catalog.sourceId) {
      this.catalogProblem = 'chapter_order_stale'
      return
    }
    try {
      const ids = this.rowIds()
      if (!chapterOrderLocalStore.saveOrder(catalog, original.snapshotId, ids)) {
        this.catalogProblem = 'chapter_order_stale'
        return
      }
      this.savedIds = ids
      route.hasSaved = !sameChapterIds(original.originalIds, ids)
      route.chrome.tabs!.iconMenuSlots = route.hasSaved ? 3 : 2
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
          this.savedIds = this.snapshot?.originalIds ?? []
          this.setOrder(this.savedIds)
          route.onSaved()
          this.onClose()
        } catch (_error) { this.toast(t('chapter_order_save_failed')) }
      } },
    }))
  }

  private interceptBack(): boolean {
    if (!this.dirty) return false
    this.getUIContext().showAlertDialog(komaAlertOptions({
      title: t('chapter_order_discard'), message: t('chapter_order_discard_message'), autoCancel: true,
      primaryButton: { value: t('common_cancel'), action: () => {} },
      secondaryButton: { value: t('chapter_order_discard_action'), action: () => { this.onClose() } },
    }))
    return true
  }

  @Builder
  private PositionDialog() {
    KomaTextInputDialog({ title: t('chapter_order_move_position'),
      label: AppStrings.format('chapter_order_position_range', this.rows.length),
      value: this.editingPosition, error: this.positionError, confirmLabel: t('chapter_order_move_action'),
      change: (value: string): void => { this.editingPosition = value; this.positionError = '' },
      confirm: (): void => { this.confirmPosition() }, cancel: (): void => { this.closePosition() } })
  }

  @Builder
  private CardNote(text: string, icon?: Resource) {
    Row({ space: ThemeConstants.SPACE_SM }) {
      if (icon) {
        SymbolGlyph(icon).fontSize(16).fontColor([ThemeConstants.TEXT_SECONDARY])
      }
      Text(text)
        .layoutWeight(1)
        .fontSize(ThemeConstants.FONT_SIZE_META)
        .fontWeight(FontWeight.Regular)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
        .lineHeight(ThemeConstants.LINE_HEIGHT_BODY)
        .wordBreak(WordBreak.BREAK_WORD)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD,
      top: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_SM })
  }

  @Builder
  private CatalogProblem() {
    if (this.catalogProblem) {
      ListItem() {
        GroupedListSection() {
          this.CardNote(t(this.catalogProblem), $r('sys.symbol.exclamationmark_circle'))
        }
      }
    }
  }

  @Builder
  private SummaryText(text: string) {
    Text(text)
      .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
      .fontWeight(FontWeight.Regular)
      .fontColor(ThemeConstants.TEXT_SECONDARY)
      .lineHeight(ThemeConstants.LINE_HEIGHT_CAPTION + 2)
  }

  @Builder
  private SummaryCard() {
    GroupedListSection() {
      Column({ space: ThemeConstants.SPACE_XS }) {
        Text(this.route.title)
          .fontSize(ThemeConstants.FONT_SIZE_TITLE)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeConstants.TEXT_PRIMARY)
        this.SummaryText(AppStrings.format('chapter_order_chapter_count', this.rows.length))
        this.SummaryText(this.findings)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .padding(ThemeConstants.SPACE_MD)
      if (this.loadingBinding) {
        ListDivider({ leftMargin: ThemeConstants.SPACE_MD, rightMargin: ThemeConstants.SPACE_MD })
        Row() {
          LoadingProgress().width(24).height(24).color(ThemeConstants.BRAND_PRIMARY)
        }
        .width('100%').height(ThemeConstants.TOUCH_TARGET_SM).justifyContent(FlexAlign.Center)
      } else if (!this.modelProblem && this.modelLabel) {
        ListDivider({ leftMargin: ThemeConstants.SPACE_MD, rightMargin: ThemeConstants.SPACE_MD })
        // A valid binding is metadata. Changes go through the title-bar settings action.
        Row({ space: ThemeConstants.SPACE_SM }) {
          SymbolGlyph($r('sys.symbol.AI')).fontSize(16).fontColor([ThemeConstants.TEXT_SECONDARY])
          Text(this.modelLabel)
            .layoutWeight(1)
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontWeight(FontWeight.Regular)
            .fontColor(ThemeConstants.TEXT_SECONDARY)
            .lineHeight(ThemeConstants.LINE_HEIGHT_CAPTION + 2)
            .wordBreak(WordBreak.BREAK_WORD)
        }
        .id('chapter-order-model-row')
        .width('100%')
        .padding(ThemeConstants.SPACE_MD)
      }
    }
  }

  @Builder
  private BindingProblem() {
    if (!this.loadingBinding && this.modelProblem) {
      ListItem() {
        GroupedListSection() {
          ConciseListRow({
            leadingIcon: $r('sys.symbol.exclamationmark_circle'),
            title: t(this.modelProblem),
            subtitle: t('chapter_order_open_settings'),
            wrapTitle: true,
            showChevron: true,
            action: (): void => { this.onSettings() },
          }).id('chapter-order-problem-row')
        }
      }
    }
  }

  @Builder
  private AnalysisActions() {
    if (!this.loadingBinding) {
      ListItem() {
        // Keep full-width actions and their notes on the page surface, as in the server forms.
        Column({ space: ThemeConstants.SPACE_SM }) {
          if (this.modelProblem) {
            KomaActionButton({
              componentId: 'chapter-order-open-settings',
              label: t('chapter_order_open_settings'),
              kind: 'primary',
              fullWidth: true,
              action: (): void => { this.onSettings() },
            })
          } else {
            if (this.rows.length <= CHAPTER_ORDER_MAX_ENTRIES) {
              KomaActionButton({ componentId: 'chapter-order-analyze', fullWidth: true,
                label: t(this.route.busy ? 'chapter_order_generating' : 'chapter_order_generate'),
                kind: 'primary', busy: this.route.busy, isEnabled: this.canEdit, action: () => { void this.analyze() } })
            }
            this.SummaryText(t('chapter_order_send_notice'))
            if (this.rows.length > CHAPTER_ORDER_MAX_ENTRIES) {
              this.SummaryText(AppStrings.format('chapter_order_input_limit', CHAPTER_ORDER_MAX_ENTRIES))
            }
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ left: ThemeConstants.SPACE_LG, right: ThemeConstants.SPACE_LG,
          top: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_SM })
      }
    }
  }

  @Builder
  private Suggestion(index: number, operation: ChapterOrderOperation) {
    GroupedListSection() {
      ConciseListRow({
        title: AppStrings.format('chapter_order_suggestion_count', operation.ids?.length ?? 0),
        selectionChecked: this.chosen.includes(index), showChevron: false, isEnabled: this.canEdit,
        action: (): void => { this.choose(index, !this.chosen.includes(index)) },
      }).accessibilityDescription(t('chapter_order_adopt'))
      ForEach(operation.ids ?? [], (id: string): void => {
        ListDivider()
        ConciseListRow({ title: this.entries.get(id)?.title ?? '', trailingText: this.positionLabel(id, index),
          trailingTextColor: ThemeConstants.BRAND_PRIMARY, wrapTitle: true, showChevron: false })
      }, (id: string): string => id)
      ListDivider()
      this.CardNote(AppStrings.format('chapter_order_anchor', this.entries.get(operation.after ?? '')?.title ?? ''))
      if (this.chosen.includes(index) && this.selectedMove(index) === undefined) {
        ListDivider()
        this.CardNote(t('chapter_order_selected_no_change'))
      }
      if (this.chosen.includes(index) && this.shifted(index).length > 0) {
        ListDivider()
        SectionHeader({ title: AppStrings.format('chapter_order_shifted', this.shifted(index).length) })
        ForEach(this.shifted(index).slice(0, this.expandedShifts.includes(index) ? undefined : 5),
          (item: ChapterOrderMovedItem): void => {
            ConciseListRow({ title: item.title, trailingText: this.positionLabel(item.id, index),
              wrapTitle: true, showChevron: false })
          }, (item: ChapterOrderMovedItem): string => item.id)
        if (this.shifted(index).length > 5 && !this.expandedShifts.includes(index)) {
          KomaActionButton({ label: t('chapter_order_show_shifted'), kind: 'ghost', compact: true,
            action: () => { this.expandedShifts = this.expandedShifts.concat([index]) } })
        }
      }
      this.ResultText(operation.reason ?? '', chapterOrderDoubtText(operation.doubt), true)
    }
  }

  @Builder
  private ResultText(reason: string, doubt: string, dividerBefore: boolean) {
    if (reason) {
      if (dividerBefore) ListDivider()
      this.CardNote(reason)
    }
    if (doubt) {
      if (dividerBefore || reason) ListDivider()
      this.CardNote(AppStrings.format('chapter_order_doubt', doubt))
    }
  }

  private selectedMove(index: number): ChapterOrderPreviewMove | undefined {
    const selectionIndex = this.chosen.filter((item: number): boolean => item < index).length
    return this.selectionPreview?.moves.find(move => move.operationIndex === selectionIndex)
  }

  private shifted(index: number): ChapterOrderMovedItem[] {
    return (this.selectedMove(index)?.shifted ?? []).filter(item =>
      this.aiSnapshot?.originalIds.indexOf(item.id) !== this.rows.findIndex(row => row.entry.id === item.id))
  }

  private positionLabel(id: string, index: number): string {
    if (!this.chosen.includes(index)) return t('chapter_order_not_adopted')
    const before = (this.aiSnapshot?.originalIds.indexOf(id) ?? -1) + 1
    const after = this.rows.findIndex((row: ChapterOrderRow): boolean => row.entry.id === id) + 1
    return chapterOrderPositionLabel(before, after)
  }

  @Builder
  private PositionPrefix(row: ChapterOrderRow) {
    Text(String(row.position + 1)).width(36).textAlign(TextAlign.Center)
      .fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.TEXT_SECONDARY)
  }

  @Builder
  private DragHandle() {
    if (this.canDrag) {
      SymbolGlyph($r('sys.symbol.line_3_horizontal'))
        .fontSize(20).fontColor([ThemeConstants.TEXT_SECONDARY])
        .accessibilityText(t('library_category_drag_to_sort'))
    }
  }

  @Builder
  private EditorRow(row: ChapterOrderRow) {
    GroupedListRowSurface({
      first: this.filteredRows[0] === row, last: this.filteredRows[this.filteredRows.length - 1] === row,
      movingCells: this.canDrag,
    }) {
      ConciseListRow({ title: row.entry.title,
        subtitle: row.entry.continuationEligible === false ? t('chapter_order_manual_only') : '',
        prefixActsAsLeading: true, wrapTitle: true, showChevron: false, isEnabled: this.canEdit,
        prefixBuilderParam: (): void => { this.PositionPrefix(row) },
        suffixBuilderParam: (): void => { this.DragHandle() },
        action: (): void => { this.openPosition(row) },
      }).accessibilityDescription(t('chapter_order_move_position'))
      if (this.filteredRows[this.filteredRows.length - 1] !== row) ListDivider()
    }
  }

  @Builder
  private ManualContent() {
    this.CatalogProblem()
    if (this.filteredRows.length === 0) {
      ListItem() {
        KomaEmptyState({ icon: $r('sys.symbol.magnifyingglass'), title: t('chapter_order_search_empty') })
      }
    } else {
      ListItem() {
        SectionHeader({ title: t(this.canDrag ? 'chapter_order_manual_hint' : 'chapter_order_position_hint') })
      }
      LazyForEach(this.manualSource, (row: ChapterOrderRow): void => {
        ListItem() { this.EditorRow(row) }
      }, (row: ChapterOrderRow): string => row.entry.id)
        .onMove(this.canDrag ? this.onNativeMove : undefined)
    }
  }

  @Builder
  private AiContent() {
    this.CatalogProblem()
    ListItem() { this.SummaryCard() }
    this.BindingProblem()
    this.AnalysisActions()
    if (this.proposal?.operations?.length) {
      ListItem() { SectionHeader({
        title: AppStrings.format('chapter_order_suggestions', this.chosen.length, this.aiPreview?.moves.length ?? 0),
      }) }
      ForEach(this.aiPreview?.moves ?? [], (move: ChapterOrderPreviewMove): void => {
        ListItem() { this.Suggestion(move.operationIndex, this.proposal!.operations![move.operationIndex]) }
      }, (move: ChapterOrderPreviewMove): string => this.proposalRevision + '/' + move.operationIndex)
    }
    if (this.resultReason || this.resultDoubt) {
      ListItem() {
        GroupedListSection() { this.ResultText(this.resultReason, this.resultDoubt, false) }
      }
    }
  }

  build() {
    Stack({ alignContent: Alignment.Bottom }) {
      Stack() {
        SecondaryListScaffold({ scroller: this.route.chrome.scroller,
          reserveTitleBar: true, includeTopSafeArea: true, includeKeyboardPadding: true,
          pinnedOverlayHeight: this.route.chrome.inlineSections ? 0 : SOURCE_MANAGER_SECTIONS_HEIGHT,
          bottomPadding: ThemeConstants.SPACE_XL + (this.showsFloatingToolbar ? SELECTION_TOOLBAR_CLEARANCE : 0),
        }) { this.AiContent() }
      }.width('100%').height('100%')
        .visibility(this.route.chrome.tabs?.selected === 0 ? Visibility.Visible : Visibility.Hidden)
      Stack() {
        SecondaryListScaffold({ scroller: this.route.chrome.availableScroller, listSpace: 0,
          reserveTitleBar: true, includeTopSafeArea: true, includeKeyboardPadding: true,
          pinnedOverlayHeight: this.route.chrome.inlineSections ? 0 : SOURCE_MANAGER_SECTIONS_HEIGHT,
          bottomPadding: ThemeConstants.SPACE_XL + (this.showsFloatingToolbar ? SELECTION_TOOLBAR_CLEARANCE : 0),
        }) { this.ManualContent() }
      }.width('100%').height('100%')
        .visibility(this.route.chrome.tabs?.selected === 1 ? Visibility.Visible : Visibility.Hidden)
      if (this.showsFloatingToolbar) {
        KomaSelectionToolbar({ actions: this.toolbarActions, bottomInset: this.safeArea.bottomAvoidHeight })
      }
    }.width('100%').height('100%')
  }
}
