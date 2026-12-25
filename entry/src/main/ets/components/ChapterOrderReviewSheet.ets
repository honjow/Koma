import { common } from '@kit.AbilityKit'
import { AppStrings } from '../i18n/AppStrings'
import { chapterOrderLocalStore } from '../model/ChapterOrderLocalStore'
import {
  ChapterOrderAnalysis, ChapterOrderFinding, ChapterOrderPreview, ChapterOrderProposal, ChapterOrderSnapshot,
  ChapterOrderSnapshotEntry, ReaderChapterOrderCatalog, createChapterOrderSnapshot, detectChapterOrderIssues,
  previewChapterOrderProposal,
} from '../model/ChapterOrderTidy'
import { KomaTranslationSettings } from '../readerTranslation/KomaTranslationSettings'
import { LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL, LlmSourceProfile, allowsKeylessLlmSource } from '../readerTranslation/model/LlmSourceProfile'
import {
  ChapterOrderModelError, requestChapterOrderSuggestion, supportsChapterOrderModel,
} from '../readerTranslation/services/ChapterOrderModelService'
import { ThemeConstants } from '../theme/ThemeConstants'
import { KomaModalScaffold } from './KomaModalScaffold'
import { KomaActionButton } from './ui/KomaActionButton'

interface ChapterOrderComparisonRow {
  number: number
  id: string
  title: string
}

@ComponentV2
export struct ChapterOrderReviewSheet {
  @Param catalog: ReaderChapterOrderCatalog | undefined = undefined
  @Param sourceSortSelected: boolean = true
  @Event currentCatalog: () => ReaderChapterOrderCatalog | undefined = () => undefined
  @Event onClose: () => void = () => {}
  @Event onSaved: () => void = () => {}
  @Local private analysis: ChapterOrderAnalysis | undefined = undefined
  @Local private findingLabels: string[] = []
  @Local private before: ChapterOrderComparisonRow[] = []
  @Local private after: ChapterOrderComparisonRow[] = []
  @Local private profiles: LlmSourceProfile[] = []
  @Local private profilesLoaded: boolean = false
  @Local private selectedProfileIndex: number = -1
  @Local private modelId: string = ''
  @Local private busy: boolean = false
  @Local private statusKey: string = ''
  @Local private draftReady: boolean = false
  @Local private hasSaved: boolean = false
  @Local private restoring: boolean = false
  private snapshot?: ChapterOrderSnapshot
  private draft?: ChapterOrderProposal
  private modelDefaults: Map<string, string> = new Map()
  private epoch: number = 0

  aboutToAppear(): void {
    const catalog = this.catalog
    if (catalog === undefined) return
    const snapshot = createChapterOrderSnapshot(catalog.chapters, catalog)
    this.snapshot = snapshot
    this.analysis = detectChapterOrderIssues(snapshot)
    this.findingLabels = this.jumpLabels(snapshot, this.analysis)
    const saved = chapterOrderLocalStore.saved(catalog.sourceId, catalog.workId)
    this.hasSaved = saved !== undefined
    if (saved !== undefined) {
      const preview = previewChapterOrderProposal(snapshot, saved)
      this.setComparison(preview)
      this.statusKey = preview.accepted ? 'chapter_order_saved' : 'chapter_order_stale'
    }
    void this.loadProfiles(++this.epoch)
  }

  aboutToDisappear(): void {
    this.epoch++
  }

  private async loadProfiles(epoch: number): Promise<void> {
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      // Load the configured choices from this device. Opening the sheet and
      // selecting a provider do not query its endpoint or refresh a session.
      const settings = await KomaTranslationSettings.load(context)
      if (epoch !== this.epoch) return
      const profiles: LlmSourceProfile[] = []
      for (const source of settings.llmSources) {
        if (supportsChapterOrderModel(source.profile) &&
          (source.profile.sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL
            ? source.codexTokens.length > 0
            : (source.apiKey.trim().length > 0 || allowsKeylessLlmSource(source.profile)))) {
          profiles.push(source.profile.copy())
        }
      }
      for (const configuration of settings.otherConfigurations) {
        if (configuration.apiModel.length > 0) {
          this.modelDefaults.set(configuration.sourceProfileId, configuration.apiModel)
        }
      }
      if (settings.apiModel.length > 0) this.modelDefaults.set(settings.sourceProfileId, settings.apiModel)
      this.profiles = profiles
      const preferred = profiles.findIndex((profile: LlmSourceProfile): boolean =>
        profile.sourceProfileId === settings.sourceProfileId)
      this.selectProfile(preferred !== -1 ? preferred : (profiles.length === 1 ? 0 : -1))
    } catch (_error) {
      if (epoch === this.epoch) this.profiles = []
    } finally {
      if (epoch === this.epoch) this.profilesLoaded = true
    }
  }

  private modelDisabled(): boolean {
    return this.profiles[this.selectedProfileIndex]?.modelDisabled(this.modelId) ?? false
  }

  private selectProfile(index: number): void {
    this.selectedProfileIndex = index
    const profileId = this.profiles[index]?.sourceProfileId
    this.modelId = profileId === undefined ? '' : (this.modelDefaults.get(profileId) ?? '')
  }

  private jumpLabels(snapshot: ChapterOrderSnapshot, analysis: ChapterOrderAnalysis): string[] {
    const titles = new Map<string, string>()
    snapshot.entries.forEach((entry: ChapterOrderSnapshotEntry): void => { titles.set(entry.id, entry.title) })
    return analysis.findings.filter((finding: ChapterOrderFinding): boolean => finding.kind === 'backwardJump')
      .slice(0, 5).map((finding: ChapterOrderFinding): string =>
        AppStrings.format('chapter_order_jump', titles.get(finding.fromId ?? '') ?? '',
          titles.get(finding.toId ?? '') ?? ''))
  }

  private comparisonRows(items: ChapterOrderSnapshotEntry[], ids: Set<string>): ChapterOrderComparisonRow[] {
    const rows: ChapterOrderComparisonRow[] = []
    items.forEach((item: ChapterOrderSnapshotEntry, index: number): void => {
      if (ids.has(item.id)) rows.push({ id: item.id, title: item.title, number: index + 1 })
    })
    return rows
  }

  private setComparison(preview?: ChapterOrderPreview): void {
    if (preview === undefined || !preview.accepted || !preview.changed) {
      this.before = []
      this.after = []
      return
    }
    const changed = new Set(preview.affected.map((entry): string => entry.id))
    this.before = this.comparisonRows(preview.originalItems, changed)
    this.after = this.comparisonRows(preview.suggestedItems, changed)
  }

  private catalogIsCurrent(): boolean {
    const current = this.currentCatalog()
    return current !== undefined && current.workId === this.catalog?.workId &&
      current.sourceId === this.catalog?.sourceId && createChapterOrderSnapshot(current.chapters, current).snapshotId ===
        this.snapshot?.snapshotId
  }

  private async generate(): Promise<void> {
    const snapshot = this.snapshot
    const profile = this.profiles[this.selectedProfileIndex]
    const modelId = this.modelId.trim()
    if (snapshot === undefined || profile === undefined || !modelId || this.modelDisabled() || this.busy) return
    if (!this.catalogIsCurrent()) {
      this.statusKey = 'chapter_order_stale'
      this.draftReady = false
      return
    }
    this.busy = true
    this.restoring = false
    this.draft = undefined
    this.draftReady = false
    this.statusKey = ''
    const epoch = ++this.epoch
    try {
      const context = this.getUIContext().getHostContext() as common.UIAbilityContext
      // This is the only feature call site that can send a model request.
      const result = await requestChapterOrderSuggestion(context, snapshot, profile, modelId)
      if (epoch !== this.epoch) return
      if (!this.catalogIsCurrent()) {
        this.statusKey = 'chapter_order_stale'
        return
      }
      const preview = previewChapterOrderProposal(snapshot, result)
      this.setComparison(preview)
      if (!preview.accepted) this.statusKey = 'chapter_order_rejected'
      else if (!preview.changed) this.statusKey = 'chapter_order_no_change'
      else {
        this.draft = result
        this.draftReady = true
      }
    } catch (error) {
      if (epoch === this.epoch) {
        this.statusKey = error instanceof ChapterOrderModelError && !error.codes.some((code: string): boolean =>
          code.startsWith('http_') || ['transport', 'invalidModel', 'missingCredential', 'sourceChanged', 'unsupportedSource',
            'invalidBaseUrl', 'inputTooLarge'].includes(code)) ?
          'chapter_order_rejected' : 'chapter_order_request_failed'
      }
    } finally {
      if (epoch === this.epoch) this.busy = false
    }
  }

  private apply(): void {
    const current = this.currentCatalog()
    if (this.busy || current === undefined || this.draft === undefined || !this.catalogIsCurrent()) {
      this.statusKey = 'chapter_order_stale'
      this.draftReady = false
      return
    }
    try {
      if (!chapterOrderLocalStore.apply(current, this.draft)) {
        this.statusKey = 'chapter_order_rejected'
        this.draftReady = false
        return
      }
      this.hasSaved = true
      this.draft = undefined
      this.draftReady = false
      this.statusKey = 'chapter_order_saved'
      this.onSaved()
    } catch (_error) {
      this.statusKey = 'chapter_order_save_failed'
    }
  }

  private restore(): void {
    const catalog = this.catalog
    if (catalog === undefined || this.busy) return
    try {
      chapterOrderLocalStore.restore(catalog.sourceId, catalog.workId)
      this.hasSaved = false
      this.restoring = false
      this.draftReady = false
      this.draft = undefined
      this.setComparison()
      this.statusKey = 'chapter_order_restored'
      this.onSaved()
    } catch (_error) {
      this.statusKey = 'chapter_order_save_failed'
    }
  }

  @Builder
  private label(value: string) {
    Text(value)
      .width('100%')
      .fontSize(ThemeConstants.FONT_SIZE_META)
      .fontColor(ThemeConstants.TEXT_SECONDARY)
  }

  @Builder
  private comparison(title: string, rows: ChapterOrderComparisonRow[]) {
    Column({ space: ThemeConstants.SPACE_XS }) {
      Text(title).width('100%').fontWeight(FontWeight.Medium).fontColor(ThemeConstants.TEXT_PRIMARY)
      ForEach(rows, (row: ChapterOrderComparisonRow) => {
        this.label(AppStrings.format('chapter_order_row', row.number, row.title))
      }, (row: ChapterOrderComparisonRow): string => row.id)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  private content() {
    Column({ space: ThemeConstants.SPACE_MD }) {
      if (this.analysis !== undefined) {
        this.label(AppStrings.format('chapter_order_findings', this.analysis.backwardJumpCount,
          this.analysis.sameTitleMultipleIdsCount, this.analysis.mixedEditionCount))
        ForEach(this.findingLabels, (label: string) => { this.label(label) },
          (label: string, index: number): string => index + ':' + label)
      }
      if (!this.sourceSortSelected) this.label(AppStrings.get('chapter_order_source_sort_hint'))
      if (this.profiles.length > 0) {
        Select(this.profiles.map((profile: LlmSourceProfile): SelectOption => ({ value: profile.displayName })))
          .selected(this.selectedProfileIndex)
          .value(this.profiles[this.selectedProfileIndex]?.displayName ?? AppStrings.get('llm_binding_select_source'))
          .onSelect((index: number): void => { this.selectProfile(index) })
          .enabled(!this.busy)
        if (this.selectedProfileIndex >= 0) {
          TextInput({ placeholder: AppStrings.get('chapter_order_model_id'), text: this.modelId })
            .onChange((modelId: string): void => { this.modelId = modelId })
            .enabled(!this.busy)
          if (this.modelDisabled()) this.label(AppStrings.get('llm_model_blocked'))
          this.label(AppStrings.get('chapter_order_send_notice'))
          KomaActionButton({ label: AppStrings.get(this.busy ? 'chapter_order_generating' : 'chapter_order_generate'),
            kind: 'primary', busy: this.busy, isEnabled: !this.busy && !this.modelDisabled() && this.modelId.trim().length > 0,
            action: (): void => { void this.generate() } })
        }
      } else if (this.profilesLoaded) {
        this.label(AppStrings.get('chapter_order_models_unavailable'))
      }
      if (this.statusKey.length > 0) this.label(AppStrings.get(this.statusKey))
      if (this.before.length > 0) {
        this.comparison(AppStrings.get('chapter_order_before'), this.before)
        this.comparison(AppStrings.get('chapter_order_after'), this.after)
      }
      if (this.hasSaved && !this.restoring) {
        KomaActionButton({ label: AppStrings.get('chapter_order_restore'), isEnabled: !this.busy,
          action: (): void => { this.restoring = true } })
      } else if (this.restoring) {
        this.label(AppStrings.get('chapter_order_restore_confirm'))
        Row({ space: ThemeConstants.SPACE_SM }) {
          KomaActionButton({ label: AppStrings.get('chapter_order_restore'), action: (): void => { this.restore() } })
          KomaActionButton({ label: AppStrings.get('common_cancel'), action: (): void => { this.restoring = false } })
        }
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    KomaModalScaffold({
      title: AppStrings.get('chapter_order_review'),
      confirmLabel: AppStrings.get('chapter_order_apply'),
      confirmEnabled: this.draftReady && !this.busy && !this.restoring,
      onClose: (): void => { this.onClose() },
      onConfirm: (): void => { this.apply() },
      content: (): void => { this.content() },
    })
  }
}
