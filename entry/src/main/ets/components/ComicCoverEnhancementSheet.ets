import { common } from '@kit.AbilityKit'
import { RectShape, SymbolGlyphModifier } from '@kit.ArkUI'
import { fileIo as fs } from '@kit.CoreFileKit'
import { util } from '@kit.ArkTS'
import { AppStrings } from '../i18n/AppStrings'
import { Comic } from '../model/ComicModels'
import { discardUncommittedComicCover, prepareComicCoverEnhancementInput, stageEnhancedComicCover } from '../model/ComicPersonalization'
import { appMembership } from '../membership/MembershipService'
import { ReaderSuperResolutionModelDefinition, ReaderSuperResolutionModelRegistry } from '../model/ReaderSuperResolutionModelRegistry'
import { ReaderSuperResolutionModelService } from '../model/ReaderSuperResolutionModelService'
import { readerSuperResolutionModelLabel } from '../model/ReaderSuperResolutionPresentation'
import { COVER_ENHANCEMENT_MAX_INPUT_EDGE, ReaderSuperResolutionService, ReaderSuperResolutionTaskState } from '../model/ReaderSuperResolutionService'
import { ReaderSuperResolutionModel } from '../state/ReaderModeState'
import { ThemeConstants } from '../theme/ThemeConstants'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { CachedCoverImage, resolveComicCoverArtwork } from './CachedCoverImage'
import { ConciseListRow } from './ui/ConciseListRow'
import { KomaModalScaffold } from './KomaModalScaffold'
import { KomaSegmentedControl } from './ui/KomaSegmentedControl'

interface CoverModelOption {
  definition: ReaderSuperResolutionModelDefinition
  installed: boolean
}

function s(key: string): string { return AppStrings.get(key) }

const COMPARE_HEIGHT = ThemeConstants.BUTTON_HEIGHT + 2 * ThemeConstants.SPACE_XS
const MODEL_ROW_HEIGHT = 48
const STATUS_HEIGHT = ThemeConstants.BUTTON_HEIGHT
const PREVIEW_MIN_HEIGHT: number = 112
const PREVIEW_MAX_HEIGHT: number = 232
const PREVIEW_VIEWPORT_RATIO: number = 0.30
const SHEET_MAX_VIEWPORT_RATIO: number = 0.88
const ENHANCEMENT_LOADING_SIZE: number = 22

export function coverEnhancementPreviewHeight(viewportHeight: number): number {
  return Math.round(Math.min(PREVIEW_MAX_HEIGHT, Math.max(PREVIEW_MIN_HEIGHT, viewportHeight * PREVIEW_VIEWPORT_RATIO)))
}

export function coverEnhancementSheetHeight(viewportHeight: number, bottomInset: number, canUndo: boolean): number {
  const rows = coverEnhancementPreviewHeight(viewportHeight) + COMPARE_HEIGHT + MODEL_ROW_HEIGHT +
    STATUS_HEIGHT + ThemeConstants.BUTTON_HEIGHT + (canUndo ? ThemeConstants.BUTTON_HEIGHT : 0)
  const gaps = ThemeConstants.SPACE_MD * (canUndo ? 5 : 4)
  const chrome = ThemeConstants.TITLE_BAR_HEIGHT + ThemeConstants.SPACE_LG + ThemeConstants.SPACE_MD + bottomInset
  return Math.min(rows + gaps + chrome, Math.floor(viewportHeight * SHEET_MAX_VIEWPORT_RATIO))
}


@ComponentV2
export struct ComicCoverEnhancementSheet {
  @Param @Require comic: Comic
  @Param baseCover: string = ''
  @Param sourceImageId: string = ''
  @Param previewHeight: number = PREVIEW_MAX_HEIGHT
  @Param active: boolean = true
  @Event onClose: () => void = () => {}
  @Event onApply: (cover: string | undefined, model: string | undefined) => boolean =
    (_cover: string | undefined, _model: string | undefined): boolean => false

  @Local private models: CoverModelOption[] = []
  @Local private selected: string = ''
  @Local private loadingModels: boolean = true
  @Local private busy: boolean = false
  @Local private stage: string = ''
  @Local private runningActionLabel: string = ''
  @Local private downloadedBytes: number = 0
  @Local private error: string = ''
  @Local private candidate: string = ''
  @Local private showingEnhanced: boolean = false
  @Local private originalRatio: number = 0
  @Local private readyEnhancedUri: string = ''
  @Local private previewWidth: number = 0
  @Local private split: number = -1
  @Local private coverSelection: boolean | undefined = undefined
  private tracking: boolean = false
  private startX: number = 0
  private startY: number = 0
  private alive: boolean = false
  private generation: number = 0
  private stopObservingDownload?: () => void
  private readonly ownerKey: string = 'cover:' + util.generateRandomUUID()

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  aboutToAppear(): void {
    this.alive = true
    this.showingEnhanced = this.comic.enhancedCoverUri !== undefined
    void this.loadModels()
  }

  aboutToDisappear(): void {
    this.alive = false
    this.cancel()
  }

  @Monitor('active')
  private visibilityChanged(): void {
    if (!this.active) this.cancel()
  }

  private cancel(): void {
    this.generation++
    this.downloadedBytes = 0
    ReaderSuperResolutionService.releaseOwner(this.ownerKey)
    this.stopObservingDownload?.()
    this.stopObservingDownload = undefined
    this.discardCandidate()
    this.busy = false
    this.stage = ''
  }

  private discardCandidate(): void {
    const candidate = this.candidate
    this.candidate = ''
    if (candidate.length > 0) void discardUncommittedComicCover(this.context(), candidate)
  }

  private async loadModels(): Promise<void> {
    try {
      const context = this.context()
      const models: CoverModelOption[] = []
      for (const definition of ReaderSuperResolutionModelService.definitions()) {
        if (!definition.userAvailable && !definition.legacyAvailableWhenInstalled) continue
        const installed = await ReaderSuperResolutionModelService.isInstalled(context, definition.id)
        if (!this.alive || !this.active) return
        if (definition.userAvailable || installed) models.push({ definition, installed })
      }
      this.models = models
      const saved = models.find((option: CoverModelOption): boolean => option.definition.id === this.comic.enhancedCoverModel)
      const installed = models.filter((option: CoverModelOption): boolean => option.installed)
        .map((option: CoverModelOption): string => option.definition.id)
      this.selected = saved?.definition.id ?? ReaderSuperResolutionModelRegistry.preferredInstalled(installed,
        ReaderSuperResolutionModel.WAIFU2X_ART_NOISE0_2X)
    } catch (error) {
      if (this.alive && this.active) {
        DiagnosticLogger.exception('cover-enhancement', 'model_list_failed', error as Error)
        this.error = s('cover_sr_failed')
      }
    } finally {
      if (this.alive && this.active) this.loadingModels = false
    }
  }

  private modelLabel(model: string): string {
    return model === ReaderSuperResolutionModel.SYSTEM_CORE_VISION
      ? s('cover_sr_system') : readerSuperResolutionModelLabel(model)
  }

  private optionLabel(option: CoverModelOption): string {
    const name = this.modelLabel(option.definition.id)
    if (option.definition.systemModel) return name
    return name + ' · ' + (option.installed ? s('cover_sr_installed') :
      s('cover_sr_model_size').replace('%s', (option.definition.downloadBytes() / 1048576).toFixed(1)))
  }

  private selectModel(model: string): void {
    if (model === this.selected || this.busy) return
    this.discardCandidate()
    this.selected = model
    this.error = ''
    this.showingEnhanced = this.comic.enhancedCoverUri !== undefined
  }

  private async createPreview(): Promise<void> {
    const option = this.models.find((value: CoverModelOption): boolean => value.definition.id === this.selected)
    if (!this.alive || !this.active || this.busy || option === undefined || this.baseCover.length === 0) return
    if (!appMembership.hasProAccess()) {
      this.error = s('membership_pro_required')
      return
    }
    const context = this.context()
    const generation = ++this.generation
    const current = (): boolean => this.alive && this.active && generation === this.generation
    const canProcess = (): boolean => current() && appMembership.hasProAccess()
    const model = option.definition.id
    this.error = ''
    this.discardCandidate()
    this.showingEnhanced = this.comic.enhancedCoverUri !== undefined
    this.runningActionLabel = this.actionLabel()
    this.busy = true
    let inputPath = ''
    let completedPath = ''
    try {
      if (!option.installed) {
        this.stage = s('cover_sr_model_downloading')
        this.downloadedBytes = 0
        const stopObserving = ReaderSuperResolutionModelService.observeDownload(context, model, (bytes: number): void => {
          if (current()) this.downloadedBytes = bytes
        })
        this.stopObservingDownload = stopObserving
        try { await ReaderSuperResolutionModelService.install(context, model) } finally {
          stopObserving()
          if (current()) this.stopObservingDownload = undefined
        }
        if (!canProcess()) return
        this.models = this.models.map((value: CoverModelOption): CoverModelOption =>
          value.definition.id === model ? { definition: value.definition, installed: true } : value)
      }
      this.downloadedBytes = 0
      this.stage = s('cover_sr_original_loading')
      const uri = await resolveComicCoverArtwork(context, this.baseCover, this.comic.sourceRuntimeId ?? '',
        this.sourceImageId, this.comic.sourceKind, this.comic.remoteServerId ?? '', this.comic.sourcePath)
      if (!canProcess()) return
      if (!uri.startsWith('/') && !uri.startsWith('file://')) throw new Error('cover_unreadable')
      inputPath = context.cacheDir + '/cover-sr-' + util.generateRandomUUID()
      await prepareComicCoverEnhancementInput(uri, inputPath, COVER_ENHANCEMENT_MAX_INPUT_EDGE)
      if (!canProcess()) return
      const result = await ReaderSuperResolutionService.processCover(context, inputPath, 'cover:' + this.comic.id,
        model, (state: ReaderSuperResolutionTaskState): void => {
          if (current()) this.stage = s(state === ReaderSuperResolutionTaskState.QUEUED ? 'cover_sr_queued' : 'cover_sr_processing')
        }, this.ownerKey, canProcess)
      if (!canProcess()) return
      if (!result.applied) {
        this.error = s(result.reason === 'height_limit' || result.reason === 'pixel_limit' ? 'cover_sr_size_limit' : 'cover_sr_failed')
        DiagnosticLogger.warn('cover-enhancement', 'preview_unavailable', 'model=' + model + ' reason=' + result.reason)
        return
      }
      completedPath = await stageEnhancedComicCover(context, result.filePath)
      if (!canProcess()) return
      this.candidate = completedPath
      completedPath = ''
      this.showingEnhanced = true
      DiagnosticLogger.info('cover-enhancement', 'preview_ready',
        'model=' + model + ' backend=' + result.backend + ' elapsedMs=' + result.elapsedMs)
    } catch (error) {
      if (current()) {
        if (!appMembership.hasProAccess()) this.error = s('membership_pro_required')
        DiagnosticLogger.exception('cover-enhancement', 'preview_failed', error as Error)
        this.error = s(this.stage === s('cover_sr_model_downloading') ?
          'settings_reader_super_resolution_model_download_failed' : 'cover_sr_failed')
      }
    } finally {
      if (inputPath.length > 0) await fs.unlink(inputPath).catch((): void => {})
      if (completedPath.length > 0) await discardUncommittedComicCover(context, completedPath)
      if (current()) {
        this.busy = false
        this.downloadedBytes = 0
        this.stage = ''
      }
    }
  }

  private apply(): void {
    if (this.candidate.length === 0 || this.busy || !this.active) return
    if (!appMembership.hasProAccess()) {
      this.error = s('membership_pro_required')
      return
    }
    if (this.onApply(this.candidate, this.selected)) {
      this.candidate = ''
      this.onClose()
    } else {
      this.error = s('manga_personalization_failed')
    }
  }

  private undo(): void {
    if (this.busy || !this.active) return
    if (this.onApply(undefined, undefined)) this.onClose()
    else this.error = s('manga_personalization_failed')
  }

  private actionLabel(): string {
    const option = this.models.find((value: CoverModelOption): boolean => value.definition.id === this.selected)
    if (option !== undefined && !option.installed) return s('cover_sr_download_and_start')
    return s(this.comic.enhancedCoverUri === undefined ? 'cover_sr_start' : 'cover_sr_again')
  }

  private hasEnhancedPreview(): boolean {
    return this.candidate.length > 0 || this.comic.enhancedCoverUri !== undefined
  }

  private enhancedUri(): string {
    return this.candidate.length > 0 ? this.candidate : this.comic.enhancedCoverUri ?? ''
  }

  @Monitor('candidate', 'active', 'baseCover')
  private previewChanged(): void {
    this.endComparison()
    if (this.readyEnhancedUri !== this.enhancedUri()) this.readyEnhancedUri = ''
  }

  private fittedWidth(): number {
    return Math.min(this.previewWidth, this.previewHeight * this.originalRatio)
  }

  private dividerX(): number {
    return this.previewWidth / 2 + (this.split - 0.5) * this.fittedWidth()
  }

  private endComparison(): void {
    this.tracking = false
    this.coverSelection = undefined
    this.split = -1
  }

  private comparisonReady(): boolean {
    return this.active && this.previewWidth > 0 && this.originalRatio > 0 &&
      this.readyEnhancedUri.length > 0 && this.readyEnhancedUri === this.enhancedUri()
  }

  // Preview selection follows the larger side. A cancelled touch keeps the committed selection.
  private touchCover(event: TouchEvent): void {
    if (event.type === TouchType.Up) {
      if (this.coverSelection !== undefined) this.showingEnhanced = this.coverSelection
      this.endComparison()
      return
    }
    if (event.type === TouchType.Cancel || event.touches.length !== 1 || !this.comparisonReady()) {
      this.endComparison()
      return
    }
    if (event.type !== TouchType.Down && this.coverSelection === undefined) return
    const width = this.fittedWidth()
    const touch = event.touches[0]
    const x = touch.x - (this.previewWidth - width) / 2
    if (event.type === TouchType.Down && (x < 0 || x > width ||
      Math.abs(touch.y - this.previewHeight / 2) > width / this.originalRatio / 2)) return
    this.split = Math.max(0, Math.min(1, x / width))
    this.coverSelection = this.split === 0.5 ? this.showingEnhanced : this.split > 0.5
  }

  // Observe only. Native segment selection owns taps, drag settlement and cancellation.
  private observeComparison(event: TouchEvent): void {
    if (event.type === TouchType.Up || event.type === TouchType.Cancel || event.touches.length !== 1 ||
      !this.comparisonReady()) {
      this.endComparison()
      return
    }
    const touch = event.touches[0]
    if (event.type === TouchType.Down) {
      this.startX = touch.x
      this.startY = touch.y
      this.tracking = true
    } else if (event.type === TouchType.Move && this.tracking) {
      if (this.split < 0) {
        const dx = Math.abs(touch.x - this.startX)
        const dy = Math.abs(touch.y - this.startY)
        if (Math.max(dx, dy) < 5) return
        if (dy >= dx) {
          this.endComparison()
          return
        }
      }
      // Map the two item centers to the image edges, excluding outer and button padding.
      const travel = this.previewWidth / 2 - 2 * ThemeConstants.SPACE_XS
      if (travel > 0) this.split = Math.max(0, Math.min(1, 0.5 + (touch.x - this.previewWidth / 2) / travel))
    }
  }

  @Builder
  private PreviewImage(uri: string, enhanced: boolean) {
    CachedCoverImage({
      uri: uri,
      roundedPreviewHeight: this.previewHeight,
      objectFit: ImageFit.Contain,
      coverOwnerId: this.comic.id,
      sourceRuntimeId: this.comic.sourceRuntimeId ?? '',
      sourceImageId: this.sourceImageId,
      sourceKind: this.comic.sourceKind,
      remoteServerId: this.comic.remoteServerId ?? '',
      sourceMangaUrl: this.comic.sourcePath,
      decodeMaxEdge: 960,
      onPreviewReady: (ratio: number): void => {
        if (enhanced && uri === this.enhancedUri()) this.readyEnhancedUri = uri
        if (!enhanced && uri === this.baseCover) this.originalRatio = ratio
      },
    })
  }

  @Builder
  private ModelMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(this.models, (option: CoverModelOption) => {
        MenuItem({ content: this.optionLabel(option), symbolEndIcon: this.selected === option.definition.id ?
          new SymbolGlyphModifier($r('sys.symbol.checkmark')) : undefined })
          .onClick(() => { select(() => { this.selectModel(option.definition.id) }) })
      }, (option: CoverModelOption): string => option.definition.id)
    }
  }

  build() {
    KomaModalScaffold({ title: s('cover_sr_title'), onClose: this.onClose }) {
      ListItem() {
        Column({ space: ThemeConstants.SPACE_MD }) {
          Stack() {
            this.PreviewImage(this.baseCover, false)
            ForEach(this.hasEnhancedPreview() ? [this.enhancedUri()] : [], (uri: string) => {
              Stack() {
                this.PreviewImage(uri, true)
              }
              .width('100%').height('100%')
              .opacity(this.split >= 0 || this.showingEnhanced ? 1 : 0)
              .clipShape(this.split >= 0 ? new RectShape({ width: this.dividerX(), height: this.previewHeight }) : undefined)
            }, (uri: string) => uri)
            if (this.split >= 0) {
              Stack() {
                Row()
                  .width(2).height('100%')
                  .backgroundColor(Color.White)
                  .shadow({ radius: 2, color: '#99000000' })
                  .translate({ x: (this.split - 0.5) * this.fittedWidth() })
              }
              .width(this.fittedWidth()).height(this.fittedWidth() / this.originalRatio)
              .borderRadius(ThemeConstants.RADIUS_COVER).clip(true)
              .hitTestBehavior(HitTestMode.None)
            }
          }.width('100%').height(this.previewHeight)
          .onTouch((event: TouchEvent): void => { this.touchCover(event) })
          .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
            this.previewWidth = Number(size.width)
            this.endComparison()
          })
          // Preserve geometry across idle, queued, processing, failure and preview.
          Column() {
            KomaSegmentedControl({ labels: [s('cover_sr_original'), s('cover_sr_enhanced')],
              nativeDragSelection: true, selectedIndex: (this.coverSelection ?? this.showingEnhanced) ? 1 : 0,
              select: (index: number): void => { this.showingEnhanced = index === 1 } })
              .visibility(this.hasEnhancedPreview() ? Visibility.Visible : Visibility.Hidden)
          }.width('100%').height(COMPARE_HEIGHT)
          .onTouch((event: TouchEvent): void => { this.observeComparison(event) })
          ConciseListRow({
            title: s('settings_reader_super_resolution_model'),
            trailingText: this.selected.length > 0 ? this.modelLabel(this.selected) : s('common_loading'),
            trailingDropdown: true, dropdownMenuEnabled: true, isEnabled: !this.busy && !this.loadingModels,
            dropdownMenuBuilder: (select: (action: () => void) => void) => { this.ModelMenu(select) },
          }).height(MODEL_ROW_HEIGHT).id('cover-sr-model')
          Row({ space: ThemeConstants.SPACE_SM }) {
            if (this.busy) {
        LoadingProgress().width(ENHANCEMENT_LOADING_SIZE).height(ENHANCEMENT_LOADING_SIZE).color(ThemeConstants.BRAND_PRIMARY)
            }
            Text(this.error.length > 0 ? this.error : this.downloadedBytes > 0
              ? this.stage + ' ' + (this.downloadedBytes / 1048576).toFixed(1) + ' MB' : this.stage)
              .layoutWeight(1).fontColor(ThemeConstants.TEXT_SECONDARY).maxLines(2)
            if (this.busy) {
              Button(s('common_cancel'), { buttonStyle: ButtonStyleMode.TEXTUAL })
                .height(STATUS_HEIGHT).fontColor(ThemeConstants.BRAND_PRIMARY)
                .onClick(() => this.cancel()).id('cover-sr-cancel')
            }
          }.width('100%').height(STATUS_HEIGHT)
          Button(this.busy ? this.runningActionLabel : this.candidate.length > 0 ? s('cover_sr_apply') : this.actionLabel())
            .type(ButtonType.Capsule).width('100%').height(ThemeConstants.BUTTON_HEIGHT)
            .backgroundColor(ThemeConstants.BRAND_PRIMARY).fontColor(ThemeConstants.TEXT_ON_BRAND)
            .enabled(!this.busy && !this.loadingModels && this.models.length > 0 && this.baseCover.length > 0)
            .onClick((): void => {
              if (this.busy) return
              if (this.candidate.length > 0) this.apply()
              else void this.createPreview()
            })
            .id('cover-sr-primary')
          if (this.comic.enhancedCoverUri !== undefined) {
            Button(s('cover_sr_undo'), { buttonStyle: ButtonStyleMode.TEXTUAL })
              .width('100%').height(ThemeConstants.BUTTON_HEIGHT).fontColor(ThemeConstants.BRAND_PRIMARY)
              .enabled(!this.busy).onClick(() => this.undo()).id('cover-sr-undo')
          }
        }.width('100%').padding({ bottom: ThemeConstants.SPACE_LG })
      }
    }
  }
}
