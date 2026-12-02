// Ported from NextE; host source files and the existing Kit demand contract stay authoritative.
import { KomaReaderSuperResolutionViewport } from './KomaReaderSuperResolutionViewport'
import { READER_SUPER_RESOLUTION_AUTO_INPUT, ReaderSuperResolutionModel } from '../state/ReaderModeState'
import { common } from '@kit.AbilityKit'
import {
  ReaderAsset, ReaderAssetKind, ReaderAssetProvider, ReaderCancellation, ReaderProcessingCancellation, ReaderImageInformation,
  ReaderImagePixelSize, ReaderOriginalAssetPlan, ReaderPage,
  ReaderProcessedAssetVariant, ReaderVariantAssetPlan,
} from '@reader-kit/core'
import { ReaderFileInformation } from '@reader-kit/ui'
import { ReaderSuperResolutionResult, ReaderSuperResolutionTaskPriority,
  readerSuperResolutionProcess, readerSuperResolutionReleaseOwner,
  readerSuperResolutionUpdateOwnerPriority } from '../model/ReaderSuperResolutionService'
import { KomaReaderCropSource } from './KomaReaderCropSource'

export class KomaReaderSuperResolutionInformation {
  identity: string
  model: string
  applied: boolean
  reason: string

  constructor(identity: string, model: string, applied: boolean, reason: string) {
    this.identity = identity
    this.model = model
    this.applied = applied
    this.reason = reason
  }

  copy(): KomaReaderSuperResolutionInformation {
    return new KomaReaderSuperResolutionInformation(this.identity, this.model, this.applied, this.reason)
  }
}

export class KomaReaderSuperResolutionConfiguration {
  enabled: boolean
  model: string
  backend: string
  maxSourceHeight: number
  inputIdentity: string
  inputPercent: number
  viewport: KomaReaderSuperResolutionViewport | null

  constructor(enabled: boolean, model: string, backend: string, maxSourceHeight: number, inputIdentity: string = '',
    inputPercent: number = 100, viewport: KomaReaderSuperResolutionViewport | null = null) {
    this.viewport = viewport
    this.enabled = enabled
    this.model = model
    this.backend = backend
    this.inputPercent = model === ReaderSuperResolutionModel.SYSTEM_CORE_VISION ? 100 : inputPercent
    this.inputIdentity = inputIdentity
    this.maxSourceHeight = maxSourceHeight
  }

  identity(): string {
    let suffix = this.inputPercent === 100 ? '' : `|input=${this.inputPercent}-hq-v1`
    if (this.inputPercent === READER_SUPER_RESOLUTION_AUTO_INPUT) suffix = `|auto=${this.viewport?.identity() ?? 'pending'}-v1`
    return `koma-super-resolution:${this.model}:${this.backend}:${this.maxSourceHeight}:${this.inputIdentity}${suffix}`
  }
}

class KomaReaderSuperResolutionPlan implements ReaderVariantAssetPlan {
  page: ReaderPage
  variant: ReaderProcessedAssetVariant = 'enhanced'
  identity: string
  private path: string
  private ownerKey: string
  private originalAvailable: boolean
  private pixelSize: ReaderImagePixelSize | null
  private cropStrength: () => string
  private saveUri: string

  constructor(page: ReaderPage, identity: string, path: string, ownerKey: string, originalAvailable: boolean,
    pixelSize: ReaderImagePixelSize | null,
    cropStrength: () => string = (): string => '', saveUri: string = '') {
    this.page = page.copy()
    this.identity = identity
    this.path = path
    this.ownerKey = ownerKey
    this.originalAvailable = originalAvailable
    this.pixelSize = pixelSize
    this.cropStrength = cropStrength
    this.saveUri = saveUri
  }

  release(): void { readerSuperResolutionReleaseOwner(this.ownerKey) }

  async load(cancellation: ReaderCancellation, _forceReload: boolean): Promise<ReaderAsset> {
    cancellation.check()
    const facts = new ReaderImageInformation()
    facts.variant = 'enhanced'
    facts.originalAvailable = this.originalAvailable
    facts.width = this.pixelSize?.width ?? 0
    facts.height = this.pixelSize?.height ?? 0
    const asset = new ReaderAsset(`file://${this.path}`,
      (): void => { readerSuperResolutionReleaseOwner(this.ownerKey) },
      new ReaderFileInformation(this.path, facts))
    asset.saveUri = this.saveUri
    asset.crop = new KomaReaderCropSource(this.path, this.cropStrength)
    asset.originalAvailable = this.originalAvailable
    asset.pixelSize = this.pixelSize
    return asset
  }
}

/**
 * Koma owns enhancement configuration, source-file discovery and service lifetime.
 * reader-kit owns demand and receives an exact resolved recipe independent of native presentation.
 */
export class KomaReaderSuperResolutionProvider implements ReaderAssetProvider {
  private static sequence: number = 0
  cancellationMode: 'consumer-only' | 'transport'
  informationSupported: boolean
  prepareOriginal?: (page: ReaderPage, cancellation: ReaderCancellation) => Promise<ReaderOriginalAssetPlan>
  private provider: ReaderAssetProvider
  private context: common.UIAbilityContext
  private autoTargetWidth: (page: ReaderPage, viewport: KomaReaderSuperResolutionViewport) => number
  private configuration: () => KomaReaderSuperResolutionConfiguration
  private sourcePaths: Map<string, string> = new Map<string, string>()
  private informationByPage: Map<string, KomaReaderSuperResolutionInformation> =
    new Map<string, KomaReaderSuperResolutionInformation>()
  private ownerPrefix: string
  private preparationSequence: number = 0
  private cropStrength: () => string
  private saveUriForPage: (page: ReaderPage) => string
  private preloadSource: ((page: ReaderPage, cancellation: ReaderCancellation) => Promise<ReaderAsset>) | null

  constructor(context: common.UIAbilityContext, provider: ReaderAssetProvider,
    configuration: () => KomaReaderSuperResolutionConfiguration,
    cropStrength: () => string = (): string => '',
    saveUriForPage: (page: ReaderPage) => string = (_page: ReaderPage): string => '',
    preloadSource: ((page: ReaderPage, cancellation: ReaderCancellation) => Promise<ReaderAsset>) | null = null,
    autoTargetWidth: (page: ReaderPage, viewport: KomaReaderSuperResolutionViewport) => number =
      (page: ReaderPage, viewport: KomaReaderSuperResolutionViewport): number => viewport.targetWidth(page, [])) {
    this.autoTargetWidth = autoTargetWidth
    this.context = context
    this.provider = provider
    this.configuration = configuration
    this.cropStrength = cropStrength
    this.saveUriForPage = saveUriForPage
    this.preloadSource = preloadSource
    this.cancellationMode = provider.cancellationMode
    this.informationSupported = provider.informationSupported === true
    this.ownerPrefix = `reader-shared:${++KomaReaderSuperResolutionProvider.sequence}`
    if (provider.prepareOriginal !== undefined) {
      this.prepareOriginal = (page: ReaderPage, cancellation: ReaderCancellation): Promise<ReaderOriginalAssetPlan> => {
        cancellation.check()
        if (this.provider.prepareOriginal === undefined) throw new Error('reader_original_unavailable')
        return this.provider.prepareOriginal(page, cancellation)
      }
    }
  }

  async load(page: ReaderPage, kind: ReaderAssetKind, cancellation: ReaderCancellation,
    forceReload: boolean, onProgress?: (loaded: number, total: number) => void): Promise<ReaderAsset> {
    const asset = await this.provider.load(page, kind, cancellation, forceReload, onProgress)
    if (kind === 'original') {
      const path = KomaReaderSuperResolutionProvider.localPath(asset.uri)
      if (path.length > 0 && asset.notice === null) this.sourcePaths.set(this.pageIdentity(page), path)
      else this.sourcePaths.delete(this.pageIdentity(page))
    }
    return asset
  }

  async prepareVariant(page: ReaderPage, variant: ReaderProcessedAssetVariant, identity: string,
    cancellation: ReaderCancellation): Promise<ReaderVariantAssetPlan> {
    cancellation.check()
    const configuration = this.configuration()
    if (variant !== 'enhanced' || !configuration.enabled || configuration.identity() !== identity) {
      throw new Error('reader_variant_unavailable')
    }
    const sourceKey = `${page.unit.scope}:${page.unit.work}:${page.unit.unit}:${page.key}:${page.sourceIndex}`
    const ownerKey = `${this.ownerPrefix}:task:${++this.preparationSequence}:${page.unit.scope}:${page.unit.work}:${page.unit.unit}:${page.key}:${identity}`
    const detach = cancellation.onCancel((): void => {
      readerSuperResolutionReleaseOwner(ownerKey)
    })
    const priority = (): number => cancellation instanceof ReaderProcessingCancellation && cancellation.priority === 'prefetch'
      ? ReaderSuperResolutionTaskPriority.PREFETCH : ReaderSuperResolutionTaskPriority.CURRENT
    const stopPriorityUpdates = cancellation instanceof ReaderProcessingCancellation
      ? cancellation.onPriorityChange((): void => readerSuperResolutionUpdateOwnerPriority(ownerKey, priority())) : (): void => {}
    let sourceAsset: ReaderAsset | null = null
    let retained: boolean = false
    try {
      if (this.preloadSource !== null) {
        sourceAsset = await this.preloadSource(page, cancellation)
        cancellation.check()
        const path = KomaReaderSuperResolutionProvider.localPath(sourceAsset.uri)
        if (sourceAsset.notice !== null || path.length === 0) throw new Error('reader_variant_source_unavailable')
        this.sourcePaths.set(this.pageIdentity(page), path)
      }
      const sourcePath = this.sourcePaths.get(this.pageIdentity(page)) ?? ''
      if (sourcePath.length === 0) throw new Error('reader_variant_source_unavailable')
      const targetWidth = configuration.viewport === null ? 0 : this.autoTargetWidth(page, configuration.viewport)
      const result: ReaderSuperResolutionResult = await readerSuperResolutionProcess(
        this.context, sourcePath, sourceKey, configuration.model, configuration.backend,
        configuration.maxSourceHeight, (state: string): void => {
          if (!cancellation.isCancelled()) this.rememberInformation(page, identity, configuration.model, false, state)
        }, ownerKey, priority,
        (): boolean => {
          const current = this.configuration()
          return !cancellation.isCancelled() && current.enabled && current.identity() === identity
        }, configuration.inputPercent, targetWidth)
      cancellation.check()
      if (result.reason === 'superseded' && cancellation instanceof ReaderProcessingCancellation) {
        cancellation.prefetchSuperseded = true
      }
      this.rememberInformation(page, identity, configuration.model, result.applied, result.reason)
      const current = this.configuration()
      if (!current.enabled || current.identity() !== identity || !result.applied) {
        throw new Error(`reader_variant_not_applied:${result.reason}`)
      }
      const path = result.filePath.length > 0
        ? result.filePath
        : KomaReaderSuperResolutionProvider.localPath(result.displayUri)
      if (path.length === 0) throw new Error('reader_variant_output_unavailable')
      // Koma exports the immutable original file, even while enhancement is displayed.
      const saveUri = this.saveUriForPage(page) || `file://${sourcePath}`
      if (saveUri.length === 0) throw new Error('reader_variant_save_source_unavailable')
      retained = true
      return new KomaReaderSuperResolutionPlan(page, identity, path, ownerKey,
        this.provider.prepareOriginal !== undefined, result.outputWidth > 0 && result.outputHeight > 0
          ? { width: result.outputWidth, height: result.outputHeight } : null, this.cropStrength, saveUri)
    } catch (error) {
      const current = this.informationByPage.get(this.pageIdentity(page))
      if (!cancellation.isCancelled() && current !== undefined && current.identity === identity && !current.applied &&
        (current.reason === 'queued' || current.reason === 'processing')) {
        this.rememberInformation(page, identity, configuration.model, false, (error as Error).message)
      }
      throw error as Error
    } finally {
      detach(); stopPriorityUpdates(); sourceAsset?.release()
      if (!retained) readerSuperResolutionReleaseOwner(ownerKey)
    }
  }

  information(page: ReaderPage, identity: string): KomaReaderSuperResolutionInformation | null {
    const value = this.informationByPage.get(this.pageIdentity(page))
    return value !== undefined && value.identity === identity ? value.copy() : null
  }

  private rememberInformation(page: ReaderPage, identity: string, model: string,
    applied: boolean, reason: string): void {
    this.informationByPage.set(this.pageIdentity(page),
      new KomaReaderSuperResolutionInformation(identity, model, applied, reason))
  }

  private pageIdentity(page: ReaderPage): string {
    return JSON.stringify([page.unit.scope, page.unit.work, page.unit.unit, page.key, page.sourceIndex])
  }

  private static localPath(uri: string): string {
    return uri.startsWith('file://') ? uri.substring('file://'.length) : ''
  }
}
