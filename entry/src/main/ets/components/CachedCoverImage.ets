import { ThemeConstants } from '../theme/ThemeConstants'
import { resolveDownloadCover } from '../model/OfflineDownloadCover'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { common } from '@kit.AbilityKit'
import { UIContext } from '@kit.ArkUI'
import { BusinessError } from '@kit.BasicServicesKit'
import { fileIo as fs, fileUri } from '@kit.CoreFileKit'
import { image } from '@kit.ImageKit'
import { effectKit } from '@kit.ArkGraphics2D'
import {
  configureReaderRemoteImageCache,
  fetchAndCacheSourceRuntimeCoverImage,
  invalidateReaderRemoteImageCachePath,
} from '../model/ReaderPageSourceAdapter'
import { ComicSourceKind } from '../model/ComicModels'
import { SourceCoverHeaders } from '../model/SourceModels'
import { invalidateCachedCoverImagePath, resolveCachedCoverImage } from '../model/CoverImageCacheService'
import { waitForRestoredLocalLibraryFolderAccess } from '../model/LocalLibraryFolderAccessService'
import {
  CoverPixelMapLease,
  CoverPixelMapMemoryCache,
  coverPixelMapMemoryCache,
  coverPixelMapMemoryCacheKey,
} from '../model/CoverPixelMapMemoryCache'
import { coverImageAutomaticRetryDelayMs } from '../model/CoverImageRetryPolicy'
import { cacheCoverMainColor, markCoverColorUnavailable } from '../model/CoverMainColor'
import {
  BADGE_INSET, badgeBackdropHeight, badgeBackdropWidth, libraryUnreadBadgeBackdrop, UNREAD_BADGE_BLUR_RADIUS,
} from './LibraryUnreadBadge'

const COVER_DECODE_MAX_EDGE: number = 320
const COVER_RESAMPLE_MAX_INPUT_EDGE: number = 2048
const COVER_FADE_DURATION_MS: number = 200
const BADGE_COVER_SCALE: number = 0.5
const DETAIL_BACKDROP_CACHE_ENTRIES: number = 6
const DETAIL_BACKDROP_CACHE_BYTES: number = 12 * 1024 * 1024
const unreadBadgeCovers = new CoverPixelMapMemoryCache(96, 6 * 1024 * 1024)
const detailCoverBackdrops = new CoverPixelMapMemoryCache(DETAIL_BACKDROP_CACHE_ENTRIES, DETAIL_BACKDROP_CACHE_BYTES)

async function blurDetailCover(source: CoverPixelMapLease, radius: number): Promise<image.PixelMap> {
  const retained = coverPixelMapMemoryCache.acquire(source.key)
  if (retained === undefined || retained.entryToken !== source.entryToken) {
    await coverPixelMapMemoryCache.release(retained)
    throw new Error('Cover changed before preparing its backdrop')
  }
  try {
    const blurred = await effectKit.createEffect(retained.pixelMap).blur(radius).getEffectPixelMap(true)
    if (blurred === retained.pixelMap) throw new Error('Backdrop must have a separate PixelMap')
    return blurred
  } finally {
    await coverPixelMapMemoryCache.release(retained)
  }
}

/** @throws 背景生成失败时由调用方保留既有半透明徽标，不保留中间图片。 */
async function blurBadgeCover(source: CoverPixelMapLease, radius: number, cover: image.Size,
  badge: image.Region): Promise<image.PixelMap> {
  const retained = coverPixelMapMemoryCache.acquire(source.key)
  if (retained === undefined || retained.entryToken !== source.entryToken) {
    await coverPixelMapMemoryCache.release(retained)
    throw new Error('Cover was replaced before preparing its unread backdrop')
  }
  let input: image.PixelMap | undefined
  let result: image.PixelMap | undefined
  let keepResult = false
  try {
    input = await retained.pixelMap.createScaledPixelMap(BADGE_COVER_SCALE, BADGE_COVER_SCALE,
      image.AntiAliasingLevel.MEDIUM)
    result = await effectKit.createEffect(input).blur(radius).getEffectPixelMap(true)
    // Blur before taking the badge rectangle so pixels outside the capsule
    // still influence its edges. Match ImageFit.Cover's centered crop.
    const bitmap = result.getImageInfoSync().size
    const scale = Math.max(cover.width / bitmap.width, cover.height / bitmap.height)
    const x = Math.min(bitmap.width - 1,
      Math.max(0, Math.round((bitmap.width - cover.width / scale) / 2 + badge.x / scale)))
    const y = Math.min(bitmap.height - 1,
      Math.max(0, Math.round((bitmap.height - cover.height / scale) / 2 + badge.y / scale)))
    const width = Math.min(bitmap.width - x, Math.max(1, Math.round(badge.size.width / scale)))
    const height = Math.min(bitmap.height - y, Math.max(1, Math.round(badge.size.height / scale)))
    await result.crop({ x, y, size: { width, height } })
    const cropped = result.getImageInfoSync().size
    if (cropped.width !== width || cropped.height !== height) throw new Error('Unexpected unread backdrop crop')
    keepResult = true
    return result
  } finally {
    if (result !== undefined && !keepResult && result !== input) await result.release().catch((): void => {})
    if (input !== undefined && (input !== result || !keepResult)) await input.release().catch((): void => {})
    await coverPixelMapMemoryCache.release(retained)
  }
}

/** Round physical pixels upward to reuse cache entries across near-identical layouts. */
export function coverDecodeEdgeForDisplay(context: UIContext, heightVp: number, fallback: number = COVER_DECODE_MAX_EDGE): number {
  if (!Number.isFinite(heightVp) || heightVp <= 0) return fallback
  return Math.min(768, Math.max(fallback, Math.ceil(context.vp2px(heightVp) / 32) * 32))
}

async function decodeCoverThumbnail(source: image.ImageSource, size: image.Size, maxEdge: number): Promise<image.PixelMap> {
  const sourceEdge = Math.max(size.width, size.height)
  if (sourceEdge <= maxEdge) return source.createPixelMap()

  // ArkUI interpolation runs after decoding and cannot recover pixels omitted
  // by the decoder's resize. Bound the intermediate bitmap for large covers,
  // then explicitly low-pass the image when generating the cached thumbnail.
  const inputEdge = Math.max(maxEdge, COVER_RESAMPLE_MAX_INPUT_EDGE)
  const inputScale = Math.min(1, inputEdge / sourceEdge)
  const pixels = inputScale < 1 ? await source.createPixelMap({ desiredSize: {
    width: Math.max(1, Math.round(size.width * inputScale)),
    height: Math.max(1, Math.round(size.height * inputScale)),
  } }) : await source.createPixelMap()
  try {
    const decodedSize = pixels.getImageInfoSync().size
    const ratio = maxEdge / Math.max(decodedSize.width, decodedSize.height)
    const width = Math.max(1, Math.round(decodedSize.width * ratio))
    const height = Math.max(1, Math.round(decodedSize.height * ratio))
    return await pixels.createScaledPixelMap(width / decodedSize.width, height / decodedSize.height,
      image.AntiAliasingLevel.MEDIUM)
  } catch (_error) {
    // Preserve the existing decoder route if the bitmap backing rejects scaling.
    const ratio = maxEdge / sourceEdge
    return await source.createPixelMap({ desiredSize: {
      width: Math.max(1, Math.round(size.width * ratio)),
      height: Math.max(1, Math.round(size.height * ratio)),
    } })
  } finally {
    await pixels.release().catch((error: BusinessError): void => {
      DiagnosticLogger.warn('cached_cover_image', 'resample_release_failed', 'code=' + error.code)
    })
  }
}

// Contain leaves margins in the full-width preview. Round the fitted bitmap,
// keeping the outer stack and all ordinary cover layouts unchanged.
@Extend(Image)
function coverFrame(previewHeight: number, ratio: number) {
  .width(previewHeight > 0 && ratio > 0 ? previewHeight * ratio : '100%')
  .height(previewHeight > 0 && ratio > 0 ? undefined : '100%')
  .constraintSize(previewHeight > 0 ? { maxWidth: '100%' } : undefined)
  .aspectRatio(previewHeight > 0 && ratio > 0 ? ratio : undefined)
  .borderRadius(previewHeight > 0 ? ThemeConstants.RADIUS_COVER : undefined)
  .clip(previewHeight > 0)
}

interface AnimatedCover {
  ratio: number
  uri: string
  signature: string
  generation: number
}

/** Native image path used by cross-search results that manage their own URI. */
@ComponentV2
export struct NativeCoverImage {
  @Param uri: string = ''
  @Param objectFit: ImageFit = ImageFit.Cover
  @Event onError: () => void = () => {}
  @Local private visible: boolean = false

  @Monitor('uri')
  private onUriChanged(): void {
    this.visible = false
  }

  build() {
    Image(this.uri)
      .width('100%')
      .height('100%')
      .objectFit(this.objectFit)
      .interpolation(ImageInterpolation.Medium)
      .opacity(this.visible ? 1 : 0)
      .onComplete(() => {
        this.getUIContext().animateTo({ duration: COVER_FADE_DURATION_MS, curve: Curve.EaseOut }, () => {
          this.visible = true
        })
      })
      .onError(() => { this.onError() })
  }
}

export function cachedCoverFailureKey(
  uri: string | undefined,
  sourceRuntimeId?: string,
  sourceImageId?: string,
  sourceKind?: ComicSourceKind,
  remoteServerId?: string,
  sourceMangaUrl?: string,
  sourceCoverHeaders?: SourceCoverHeaders,
): string {
  const key = `${uri ?? ''}::${(sourceRuntimeId ?? '').trim()}::${(sourceImageId ?? '').trim()}::${sourceKind ?? ''}::${(remoteServerId ?? '').trim()}`
  const route = sourceMangaUrl?.trim() ?? ''
  const routedKey = route.length === 0 ? key : `${key}::${route}`
  return sourceCoverHeaders === undefined ? routedKey : `${routedKey}::${JSON.stringify(sourceCoverHeaders)}`
}

/** Resolve the same full-resolution artwork for storage and display.
 * @throws 本地或远程封面解析失败时向显示或增强请求传播。 */
export async function resolveComicCoverArtwork(
  context: common.UIAbilityContext,
  uri: string,
  sourceRuntimeId: string,
  sourceImageId: string,
  sourceKind: ComicSourceKind | undefined,
  remoteServerId: string,
  sourceMangaUrl: string,
  sourceCoverHeaders?: SourceCoverHeaders,
  downloadedComicId: string = '',
): Promise<string> {
  if (uri.startsWith('file://')) return uri
  if (downloadedComicId.length > 0) {
    const path = await resolveDownloadCover(context, downloadedComicId, {
      uri,
      sourceId: sourceRuntimeId,
      imageId: sourceImageId,
      mangaUrl: sourceMangaUrl,
      sourceKind,
      serverId: remoteServerId,
    })
    if (path.length > 0 || uri.length === 0) return path
  }
  // Mihon records store a backup thumbnail URL before they have a runtime source.
  // Load that URL through the cover cache until the shelf record is linked.
  if (sourceRuntimeId.trim().length > 0 && !sourceRuntimeId.startsWith('mihon:')) {
    configureReaderRemoteImageCache(context.cacheDir)
    return fetchAndCacheSourceRuntimeCoverImage(sourceRuntimeId, uri, sourceImageId, sourceMangaUrl, sourceCoverHeaders)
  }
  return resolveCachedCoverImage(context, {
    uri,
    identity: sourceImageId.trim().length > 0 ? sourceImageId : uri,
    sourceKind,
    remoteServerId,
  })
}

@ComponentV2
export struct CachedCoverImage {
  @Param uri: string = ''
  @Param coverOwnerId: string = ''
  @Param roundedPreviewHeight: number = 0
  @Local private previewRatio: number = 0
  @Param downloadedComicId: string = ''
  @Param objectFit: ImageFit = ImageFit.Cover
  @Param sourceRuntimeId: string = ''
  @Param sourceImageId: string = ''
  @Param sourceMangaUrl: string = ''
  @Param sourceCoverHeaders: SourceCoverHeaders | undefined = undefined
  @Param sourceKind: ComicSourceKind | undefined = undefined
  @Param remoteServerId: string = ''
  @Param decodeMaxEdge: number = COVER_DECODE_MAX_EDGE
  @Param immediateAppearance: boolean = false
  @Param extractMainColor: boolean = false
  // A static cover can reuse its live PixelMap if an unread badge appears later.
  // Keep animated covers on their existing first-frame extraction path.
  @Param mainColorVisible: boolean = true
  @Param unreadBackdropCount: number | undefined = undefined
  @Param backdropBlurRadius: number = 0
  @Param backdropWidth: number = 0
  @Param backdropHeight: number = 0
  @Event onError: () => void = () => {}
  @Event onReady: () => void = () => {}
  @Event onPreviewReady: (ratio: number) => void = (_ratio: number) => {}
  @Local private pixelMap: image.PixelMap | undefined = undefined
  @Local private unreadBackdrop: image.PixelMap | undefined = undefined
  @Local private preparedBackdrop: image.PixelMap | undefined = undefined
  @Local private coverWidth: number = 0
  @Local private coverHeight: number = 0
  @Local private displayedOwnerId: string = ''
  @Local private animatedCover: AnimatedCover | undefined = undefined
  @Local private animatedCoverVisible: boolean = false
  @Local private fadeStaticCover: boolean = false
  @Local private loading: boolean = false
  @Local private failedSignature: string = ''
  private disposed: boolean = false
  private sourceSignature: string = ''
  private requestedOwnerId: string = ''
  // This is deliberately separate from sourceSignature. During a source
  // change, sourceSignature describes the requested cover while the current
  // PixelMap may still be the previously rendered cover until the replacement
  // has its own lease.
  private displayedSignature: string = ''
  private decodeGeneration: number = 0
  private loadingSignature: string = ''
  private loadingGeneration: number = 0
  private pixelMapLease: CoverPixelMapLease | undefined = undefined
  private unreadBackdropLease: CoverPixelMapLease | undefined = undefined
  private preparedBackdropLease: CoverPixelMapLease | undefined = undefined
  private preparedBackdropKey: string = ''
  private unreadBackdropGeneration: number = 0
  private unreadBackdropTimer: number = -1
  private failedAnimationSignature: string = ''
  private automaticRetryTimer: number = -1
  private completedAutomaticRetries: number = 0
  private coverVisible: boolean = false

  private coverVisibilityChanged(visible: boolean): void {
    const reentered = visible && !this.coverVisible
    this.coverVisible = visible
    // A failed attempt keeps its placeholder, not a permanent ban on this URI.
    // Returning to the page or viewport is a new attempt; unchanged visible
    // content still uses the existing single bounded automatic retry.
    if (reentered && !this.disposed && this.failedSignature.length > 0 &&
      this.failedSignature === this.sourceSignature) {
      this.failedSignature = ''
      this.onSourceChanged()
    }
  }

  private cancelAutomaticRetry(): void {
    if (this.automaticRetryTimer !== -1) {
      clearTimeout(this.automaticRetryTimer)
      this.automaticRetryTimer = -1
    }
  }

  private scheduleAutomaticRetry(error: Error, signature: string, generation: number,
    sourceRuntimeId: string, sourceImageId: string, sourceKind: ComicSourceKind | undefined,
    remoteServerId: string, sourceMangaUrl: string, decodedCachePath: string, decodeFailure: boolean): boolean {
    const delay = coverImageAutomaticRetryDelayMs(error, this.completedAutomaticRetries, decodeFailure)
    if (delay < 0 || this.disposed || this.sourceSignature !== signature || this.decodeGeneration !== generation) {
      return false
    }
    this.completedAutomaticRetries += 1
    this.automaticRetryTimer = setTimeout((): void => {
      this.automaticRetryTimer = -1
      if (this.disposed || this.sourceSignature !== signature) return
      void (async (): Promise<void> => {
        if (decodedCachePath.length > 0) {
          const context = this.getUIContext().getHostContext() as common.UIAbilityContext
          const invalidated = sourceRuntimeId.trim().length > 0
            ? await invalidateReaderRemoteImageCachePath(decodedCachePath).catch((): boolean => false)
            : await invalidateCachedCoverImagePath(context, decodedCachePath).catch((): boolean => false)
          if (!invalidated) {
            if (!this.disposed && this.sourceSignature === signature && this.decodeGeneration === generation) {
              this.reportCoverFailure()
            }
            return
          }
          DiagnosticLogger.warn('cached_cover_image', 'cache_invalidated',
            '[CachedCoverImage] step=cache_invalidated stage=decode')
        }
        if (this.disposed || this.sourceSignature !== signature) return
        // A failed decode is a terminal state for one attempt, not for the cover.
        // Clear that attempt and create a fresh generation for the bounded retry.
        this.failedSignature = ''
        this.loading = false
        this.loadingSignature = ''
        this.loadingGeneration = 0
        this.decodeGeneration += 1
        const retryGeneration = this.decodeGeneration
        await this.decodeImage(this.uri, signature, retryGeneration, sourceRuntimeId, sourceImageId,
          sourceKind, remoteServerId, sourceMangaUrl)
      })()
    }, delay)
    return true
  }

  aboutToDisappear(): void {
    // Custom-component disappearance is the destruction boundary. A retained
    // root tab does not remove this component, so its small thumbnail remains
    // available when the tab is shown again.
    this.disposed = true
    this.decodeGeneration += 1
    this.cancelAutomaticRetry()
    this.releaseUnreadBackdrop()
    this.releasePreparedBackdrop()
    // Do not mutate @Local render state during component destruction. The
    // component tree is leaving; only return the ownership lease to the cache.
    const lease = this.pixelMapLease
    this.pixelMapLease = undefined
    void coverPixelMapMemoryCache.release(lease)
  }

  aboutToAppear(): void {
    // aboutToAppear runs before the first build. Starting here lets the synchronous memory-cache
    // lease paint on the initial frame instead of waiting for the post-render onAppear callback.
    this.disposed = false
    void this.handleSourceChanged(this.uri, this.sourceRuntimeId, this.sourceImageId, this.sourceKind, this.remoteServerId, this.sourceMangaUrl)
  }

  private async releasePixelMap(): Promise<void> {
    this.releaseUnreadBackdrop()
    this.releasePreparedBackdrop()
    this.pixelMap = undefined
    this.animatedCover = undefined
    this.displayedSignature = ''
    const lease = this.pixelMapLease
    this.pixelMapLease = undefined
    await coverPixelMapMemoryCache.release(lease)
  }

  private async replacePixelMap(
    lease: CoverPixelMapLease,
    signature: string,
    fromMemory: boolean = false,
  ): Promise<void> {
    // Render the new map before giving the prior lease back to the cache. The
    // cache may release an unindexed, unleased map immediately, so reversing
    // this order would leave Image bound to a released PixelMap (and visibly
    // flash blank) between detail-list cover identities.
    const previousLease = this.pixelMapLease
    this.releaseUnreadBackdrop()
    this.pixelMapLease = lease
    // A memory hit can paint in the first frame. Keep it immediate; fade only
    // when a loaded image actually replaces a placeholder, not another cover.
    this.fadeStaticCover = !fromMemory && this.pixelMap === undefined && this.animatedCover === undefined
    if (this.roundedPreviewHeight > 0) {
      try {
        const size = lease.pixelMap.getImageInfoSync().size
        this.previewRatio = size.height > 0 ? size.width / size.height : 0
      } catch {
        // Keep the original Contain layout if bitmap metadata is unavailable.
        this.previewRatio = 0
      }
    }
    this.pixelMap = lease.pixelMap
    this.animatedCover = undefined
    this.displayedSignature = signature
    this.displayedOwnerId = this.requestedOwnerId
    this.failedSignature = ''
    this.completedAutomaticRetries = 0
    this.cancelAutomaticRetry()
    this.updateCoverMainColor()
    this.updateUnreadBackdrop()
    this.prepareDetailBackdrop()
    await coverPixelMapMemoryCache.release(previousLease)
  }

  private mainColorKey(): string {
    return cachedCoverFailureKey(this.uri, this.sourceRuntimeId, this.sourceImageId,
      this.sourceKind, this.remoteServerId, this.sourceMangaUrl, this.sourceCoverHeaders)
  }

  private reportCoverFailure(): void {
    if (this.extractMainColor) markCoverColorUnavailable(this.mainColorKey())
    this.onError()
  }

  @Monitor('extractMainColor', 'mainColorVisible')
  private updateCoverMainColor(): void {
    const lease = this.pixelMapLease
    if (!this.disposed && this.extractMainColor && this.mainColorVisible && lease !== undefined &&
      this.displayedSignature === this.sourceSignature) {
      void cacheCoverMainColor(this.mainColorKey(), lease)
    }
  }

  private onAnimatedCoverReady(cover: AnimatedCover): void {
    if (this.disposed || this.animatedCover?.generation !== cover.generation) return
    if (!this.immediateAppearance && this.pixelMap === undefined) {
      this.getUIContext().animateTo({ duration: COVER_FADE_DURATION_MS, curve: Curve.EaseOut }, () => {
        this.animatedCoverVisible = true
      })
    } else {
      this.animatedCoverVisible = true
    }
    this.completedAutomaticRetries = 0
    this.cancelAutomaticRetry()
    const lease = this.pixelMapLease
    this.releaseUnreadBackdrop()
    this.releasePreparedBackdrop()
    this.pixelMapLease = undefined
    this.pixelMap = undefined
    void coverPixelMapMemoryCache.release(lease)
  }

  private onAnimatedCoverError(cover: AnimatedCover): void {
    if (this.disposed || this.animatedCover?.generation !== cover.generation ||
      this.sourceSignature !== cover.signature) return
    // Let the original first-frame decoder handle a platform animation error.
    this.failedAnimationSignature = cover.signature
    this.animatedCover = undefined
    this.displayedSignature = ''
    this.loading = false
    this.onSourceChanged()
  }

  private createSourceSignature(
    uri: string,
    sourceRuntimeId: string | undefined,
    sourceImageId: string | undefined,
    sourceKind: ComicSourceKind | undefined,
    remoteServerId: string | undefined,
    sourceMangaUrl: string | undefined,
  ): string {
    return `${cachedCoverFailureKey(uri, sourceRuntimeId, sourceImageId, sourceKind, remoteServerId, sourceMangaUrl,
      this.sourceCoverHeaders)}::${this.downloadedComicId}::${Math.max(1, Math.round(this.decodeMaxEdge))}`
  }

  /** @throws 封面解析失败时交由解码流程处理。 */
  private async resolveImageUri(
    uri: string,
    sourceRuntimeId: string,
    sourceImageId: string,
    sourceKind: ComicSourceKind | undefined,
    remoteServerId: string,
    sourceMangaUrl: string,
  ): Promise<string> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    return resolveComicCoverArtwork(context, uri, sourceRuntimeId, sourceImageId, sourceKind, remoteServerId,
      sourceMangaUrl, this.sourceCoverHeaders, this.downloadedComicId)
  }

  private async decodeImage(
    uri: string,
    signature: string,
    generation: number,
    sourceRuntimeId: string,
    sourceImageId: string,
    sourceKind: ComicSourceKind | undefined,
    remoteServerId: string,
    sourceMangaUrl: string,
  ): Promise<void> {
    if ((uri.length === 0 && this.downloadedComicId.length === 0) ||
      this.disposed ||
      this.sourceSignature !== signature ||
      this.decodeGeneration !== generation ||
      this.failedSignature === signature ||
      (this.loading && this.loadingSignature === signature && this.loadingGeneration === generation)) {
      return
    }
    const memoryCacheKey = coverPixelMapMemoryCacheKey(signature, this.decodeMaxEdge)
    const cachedLease = coverPixelMapMemoryCache.acquire(memoryCacheKey)
    if (cachedLease !== undefined) {
      if (!this.disposed && this.sourceSignature === signature && this.decodeGeneration === generation) {
        await this.replacePixelMap(cachedLease, signature, true)
      } else {
        await coverPixelMapMemoryCache.release(cachedLease)
      }
      return
    }
    this.loading = true
    this.loadingSignature = signature
    this.loadingGeneration = generation
    let imageSource: image.ImageSource | undefined = undefined
    let sourceFile: fs.File | undefined = undefined
    let decodeStep: string = 'resolve'
    let resolvedCachePath: string = ''
    try {
      const resolvedUri = await this.resolveImageUri(uri, sourceRuntimeId, sourceImageId, sourceKind, remoteServerId, sourceMangaUrl)
      if (this.disposed || this.sourceSignature !== signature || this.decodeGeneration !== generation) {
        return
      }
      if (resolvedUri.startsWith('/')) resolvedCachePath = resolvedUri
      // A document URI is not a path with its scheme removed. Let FileIO
      // resolve its read grant, then retain the descriptor through decoding.
      if (resolvedUri.startsWith('file://')) {
        if (resolvedUri.startsWith('file://docs/')) {
          decodeStep = 'folder_access'
          await waitForRestoredLocalLibraryFolderAccess()
        }
        decodeStep = 'open_uri'
        sourceFile = await fs.open(resolvedUri, fs.OpenMode.READ_ONLY)
        decodeStep = 'image_source'
        imageSource = image.createImageSource(sourceFile.fd)
      } else {
        imageSource = image.createImageSource(resolvedUri)
      }
      decodeStep = 'image_info'
      const imageInfo = await imageSource.getImageInfo()
      if (this.disposed || this.sourceSignature !== signature || this.decodeGeneration !== generation) {
        return
      }
      const format = imageInfo.mimeType
      if (this.failedAnimationSignature !== signature && (format === 'image/gif' || format === 'image/webp')) {
        const frames = await imageSource.getFrameCount().catch((): number => 1)
        if (this.disposed || this.sourceSignature !== signature || this.decodeGeneration !== generation) return
        if (frames > 1) {
          const displayUri = resolvedUri.startsWith('/') ? fileUri.getUriFromPath(resolvedUri) : resolvedUri
          // Feed the already cached original to the native Image. Avoid allocating
          // every frame as a PixelMap and keep static covers on the thumbnail cache.
          this.animatedCoverVisible = false
          this.animatedCover = { uri: displayUri, signature, generation, ratio: imageInfo.size.width / imageInfo.size.height }
          this.displayedSignature = signature
          this.displayedOwnerId = this.requestedOwnerId
          this.failedSignature = ''
          if (this.extractMainColor) {
            try {
              const lease = await coverPixelMapMemoryCache.acquireOrLoad(memoryCacheKey,
                () => decodeCoverThumbnail(imageSource!, imageInfo.size, Math.max(1, this.decodeMaxEdge)))
              if (!this.disposed && this.sourceSignature === signature && this.decodeGeneration === generation) {
                void cacheCoverMainColor(this.mainColorKey(), lease)
              }
              await coverPixelMapMemoryCache.release(lease)
            } catch (_) {
              // A missing optional thumbnail must not fail the animated cover.
              if (!this.disposed && this.sourceSignature === signature && this.decodeGeneration === generation) {
                markCoverColorUnavailable(this.mainColorKey())
              }
            }
          }
          return
        }
      }
      const maxEdge = Math.max(1, this.decodeMaxEdge)
      decodeStep = 'pixel_map'
      const lease = await coverPixelMapMemoryCache.acquireOrLoad(memoryCacheKey,
        () => decodeCoverThumbnail(imageSource!, imageInfo.size, maxEdge))
      if (this.disposed || this.sourceSignature !== signature || this.decodeGeneration !== generation) {
        await coverPixelMapMemoryCache.release(lease)
        return
      }
      await this.replacePixelMap(lease, signature)
    } catch (error) {
      DiagnosticLogger.warn('cached_cover_image', 'decode_failed', '[CachedCoverImage] step=decode_failed stage=' + decodeStep +
        ' code=' + ((error as BusinessError).code ?? 'unknown'))
      if (!this.disposed && this.sourceSignature === signature && this.decodeGeneration === generation) {
        this.failedSignature = signature
        if (!this.scheduleAutomaticRetry(error as Error, signature, generation, sourceRuntimeId,
          sourceImageId, sourceKind, remoteServerId, sourceMangaUrl, resolvedCachePath, decodeStep !== 'resolve')) {
          this.reportCoverFailure()
        } else {
          DiagnosticLogger.info('cached_cover_image', 'automatic_retry',
            '[CachedCoverImage] attempt=1 reason=' + (error as Error).message)
        }
      }
    } finally {
      if (imageSource !== undefined) {
        try {
          await imageSource.release()
        } catch (_error) {
          DiagnosticLogger.warn('cached_cover_image', 'image_source_release_failed', '[CachedCoverImage] step=image_source_release_failed')
        }
      }
      if (sourceFile !== undefined) {
        try {
          await fs.close(sourceFile)
        } catch (_error) {
          DiagnosticLogger.warn('cached_cover_image', 'source_file_close_failed', '[CachedCoverImage] step=source_file_close_failed')
        }
      }
      if (!this.disposed && this.loading && this.loadingSignature === signature && this.loadingGeneration === generation) {
        this.loading = false
        this.loadingSignature = ''
        this.loadingGeneration = 0
      }
    }
  }

  private async handleSourceChanged(
    nextUri: string,
    nextSourceRuntimeId: string | undefined,
    nextSourceImageId: string | undefined,
    nextSourceKind: ComicSourceKind | undefined,
    nextRemoteServerId: string | undefined,
    nextSourceMangaUrl: string | undefined,
  ): Promise<void> {
    const nextSignature = this.createSourceSignature(
      nextUri,
      nextSourceRuntimeId,
      nextSourceImageId,
      nextSourceKind,
      nextRemoteServerId,
      nextSourceMangaUrl,
    )
    const ownerChanged = this.requestedOwnerId !== this.coverOwnerId
    if (!ownerChanged && this.sourceSignature === nextSignature &&
      (this.displayedSignature === nextSignature ||
        (this.loading && this.loadingSignature === nextSignature && this.loadingGeneration === this.decodeGeneration))) {
      return
    }
    this.decodeGeneration += 1
    this.cancelAutomaticRetry()
    this.completedAutomaticRetries = 0
    const generation = this.decodeGeneration
    this.sourceSignature = nextSignature
    this.loading = false
    this.loadingSignature = ''
    this.loadingGeneration = 0
    this.requestedOwnerId = this.coverOwnerId
    // A removed cover has no replacement to resolve, so the old lease can be
    // returned immediately. For a non-empty replacement, retain it until
    // decodeImage installs the new lease through replacePixelMap().
    if (nextUri.length === 0 && this.downloadedComicId.length === 0) {
      await this.releasePixelMap()
      return
    }
    // Reused shelf slots can keep the image node. Previous work leases must
    // disappear immediately, even if the replacement still needs decoding.
    if (ownerChanged) {
      this.failedSignature = ''
      void this.releasePixelMap()
    }
    if (!this.disposed && this.sourceSignature === nextSignature && this.decodeGeneration === generation) {
      await this.decodeImage(
        nextUri,
        nextSignature,
        generation,
        nextSourceRuntimeId ?? '',
        nextSourceImageId ?? '',
        nextSourceKind,
        nextRemoteServerId ?? '',
        nextSourceMangaUrl ?? '',
      )
    }
  }

  @Monitor('uri', 'coverOwnerId', 'downloadedComicId', 'sourceRuntimeId', 'sourceImageId', 'sourceKind', 'remoteServerId', 'sourceMangaUrl', 'sourceCoverHeaders', 'decodeMaxEdge')
  onSourceChanged(): void {
    this.handleSourceChanged(this.uri, this.sourceRuntimeId, this.sourceImageId, this.sourceKind, this.remoteServerId, this.sourceMangaUrl)
  }

  private releasePreparedBackdrop(): void {
    this.preparedBackdropKey = ''
    this.replacePreparedBackdrop(undefined)
  }

  private replacePreparedBackdrop(lease: CoverPixelMapLease | undefined): void {
    const previous = this.preparedBackdropLease
    this.preparedBackdropLease = lease
    if (!this.disposed) this.preparedBackdrop = lease?.pixelMap
    void detailCoverBackdrops.release(previous)
  }

  @Monitor('backdropBlurRadius', 'backdropWidth', 'backdropHeight')
  private prepareDetailBackdrop(): void {
    const source = this.pixelMapLease
    if (this.disposed) return
    if (this.backdropBlurRadius <= 0) {
      this.releasePreparedBackdrop()
      return
    }
    if (source === undefined || this.animatedCover !== undefined ||
      this.backdropWidth <= 0 || this.backdropHeight <= 0) return
    let size: image.Size
    try {
      size = source.pixelMap.getImageInfoSync().size
    } catch {
      return
    }
    if (size.width <= 0 || size.height <= 0) return
    const context = this.getUIContext()
    const scale = Math.max(context.vp2px(this.backdropWidth) / size.width, context.vp2px(this.backdropHeight) / size.height)
    const radius = Math.round(context.vp2px(this.backdropBlurRadius) / scale * 100) / 100
    if (!Number.isFinite(radius) || radius <= 0) return
    const key = `${source.entryToken}:${radius}`
    if (this.preparedBackdropKey === key) return
    this.preparedBackdropKey = key
    const cached = detailCoverBackdrops.acquire(key)
    if (cached !== undefined) {
      this.replacePreparedBackdrop(cached)
      return
    }
    // Keep the rendered blur while the same work's next cover or size is
    // prepared. Live blur is only needed before the first bitmap is ready.
    void detailCoverBackdrops.acquireOrLoad(key, () => blurDetailCover(source, radius)).then((lease: CoverPixelMapLease) => {
      if (this.disposed || this.pixelMapLease?.entryToken !== source.entryToken || this.preparedBackdropKey !== key) {
        void detailCoverBackdrops.release(lease)
        return
      }
      this.replacePreparedBackdrop(lease)
    }).catch((): void => {
      if (this.preparedBackdropKey === key) this.preparedBackdropKey = ''
    })
  }

  private releaseUnreadBackdrop(): void {
    if (this.unreadBackdropCount === undefined && this.unreadBackdropGeneration === 0) return
    this.unreadBackdropGeneration += 1
    if (this.unreadBackdropTimer !== -1) {
      clearTimeout(this.unreadBackdropTimer)
      this.unreadBackdropTimer = -1
    }
    if (!this.disposed) this.unreadBackdrop = undefined
    const lease = this.unreadBackdropLease
    this.unreadBackdropLease = undefined
    void unreadBadgeCovers.release(lease)
  }

  @Monitor('unreadBackdropCount')
  private updateUnreadBackdrop(): void {
    const source = this.pixelMapLease
    if (this.disposed || (this.unreadBackdropCount ?? 0) <= 0 || source === undefined ||
      this.coverWidth <= 0 || this.coverHeight <= 0 || this.animatedCover !== undefined) {
      if (this.unreadBackdropLease !== undefined || this.unreadBackdropTimer !== -1) this.releaseUnreadBackdrop()
      return
    }
    let dimensions: image.Size
    try {
      dimensions = source.pixelMap.getImageInfoSync().size
    } catch (_error) {
      this.releaseUnreadBackdrop()
      return
    }
    const context = this.getUIContext()
    const cover: image.Size = { width: context.vp2px(this.coverWidth), height: context.vp2px(this.coverHeight) }
    const inset = context.vp2px(BADGE_INSET)
    const badge: image.Region = { x: inset, y: inset, size: {
      width: context.vp2px(badgeBackdropWidth(this.unreadBackdropCount ?? 0, context)),
      height: context.vp2px(badgeBackdropHeight(context)),
    } }
    const scale = Math.max(cover.width / dimensions.width, cover.height / dimensions.height)
    if (!Number.isFinite(scale) || scale <= 0) return
    const radius = Math.max(1, Math.round(context.vp2px(UNREAD_BADGE_BLUR_RADIUS) * BADGE_COVER_SCALE / scale))
    const key = `${source.entryToken}:${radius}:${cover.width}:${cover.height}:${badge.size.width}:${badge.size.height}:${inset}`
    if (this.unreadBackdropLease?.key === key) return
    this.releaseUnreadBackdrop()
    const generation = this.unreadBackdropGeneration
    const prepare = (): void => {
      this.unreadBackdropTimer = -1
      void unreadBadgeCovers.acquireOrLoad(key, () => blurBadgeCover(source, radius, cover, badge)).then((lease: CoverPixelMapLease) => {
        if (this.disposed || generation !== this.unreadBackdropGeneration || this.pixelMapLease !== source ||
          (this.unreadBackdropCount ?? 0) <= 0) {
          void unreadBadgeCovers.release(lease)
          return
        }
        this.unreadBackdropLease = lease
        this.unreadBackdrop = lease.pixelMap
      }).catch((): void => { /* The translucent badge already has a cover behind it. */ })
    }
    // The existing image fade must finish before its static backdrop appears.
    if (this.fadeStaticCover) this.unreadBackdropTimer = setTimeout(prepare, COVER_FADE_DURATION_MS)
    else prepare()
  }

  private imageReady(ratio: number): void {
    this.onReady()
    if (this.roundedPreviewHeight > 0 && this.displayedSignature === this.sourceSignature) {
      this.onPreviewReady(ratio)
    }
  }

  @Builder
  private AnimatedCoverImage(cover: AnimatedCover) {
    Image(cover.uri)
      .coverFrame(this.roundedPreviewHeight, cover.ratio)
      .objectFit(this.objectFit)
      .interpolation(ImageInterpolation.Medium)
      .opacity(this.animatedCoverVisible ? 1 : 0)
      .onComplete(() => { this.onAnimatedCoverReady(cover); this.imageReady(cover.ratio) })
      .onError(() => { this.onAnimatedCoverError(cover) })
  }

  @Builder
  private FrostedUnreadBadge() {
    Stack({ alignContent: Alignment.TopStart }) {
      libraryUnreadBadgeBackdrop({ count: this.unreadBackdropCount, context: this.getUIContext(),
        blurredCover: this.unreadBackdrop })
    }
    .width('100%')
    .height('100%')
    .hitTestBehavior(HitTestMode.None)
    .accessibilityLevel('no')
    .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
      const width = Number(size.width)
      const height = Number(size.height)
      if (width === this.coverWidth && height === this.coverHeight) return
      this.coverWidth = width
      this.coverHeight = height
      this.updateUnreadBackdrop()
    })
  }

  build() {
    Stack() {
      if (this.pixelMap !== undefined && this.displayedOwnerId === this.coverOwnerId) {
        Image(this.preparedBackdrop ?? this.pixelMap)
          .coverFrame(this.roundedPreviewHeight, this.previewRatio)
          .objectFit(this.objectFit)
          .interpolation(ImageInterpolation.Medium)
          .syncLoad(this.immediateAppearance)
          .onComplete(() => { this.imageReady(this.previewRatio) })
          // A virtual row can bind its handoff state after preparing the image.
          // Use the current value when installing the Image transition.
          .transition(this.fadeStaticCover && !this.immediateAppearance
            ? TransitionEffect.asymmetric(TransitionEffect.OPACITY.animation({ duration: COVER_FADE_DURATION_MS, curve: Curve.EaseOut }), TransitionEffect.IDENTITY)
            : TransitionEffect.IDENTITY)
      }
      if (this.animatedCover !== undefined && this.displayedOwnerId === this.coverOwnerId) {
        this.AnimatedCoverImage(this.animatedCover)
      }
      if ((this.unreadBackdropCount ?? 0) > 0) {
        this.FrostedUnreadBadge()
      }
    }
    .width('100%')
    .height('100%')
    .blur(this.preparedBackdrop === undefined ? this.backdropBlurRadius : 0)
    .onVisibleAreaChange([0.01], (visible: boolean) => { this.coverVisibilityChanged(visible) })
  }
}
