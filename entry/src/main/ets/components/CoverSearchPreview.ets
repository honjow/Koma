import { common } from '@kit.AbilityKit'
import { fileIo as fs, fileUri } from '@kit.CoreFileKit'
import { image } from '@kit.ImageKit'
import { AppStrings } from '../i18n/AppStrings'
import { Comic, comicDisplayCover } from '../model/ComicModels'
import { copyCustomCover, discardUncommittedComicCover } from '../model/ComicPersonalization'
import { SourceManga } from '../model/SourceModels'
import { fetchSourceMangaDetail } from '../model/SourceMangaDetailRequest'
import { appSourceRuntimeRegistry, sourceDisplayName } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { appSourceSettingsStore } from '../sourceRuntime/SourceSettingsStore'
import { ThemeConstants } from '../theme/ThemeConstants'
import { resolveComicCoverArtwork } from './CachedCoverImage'
import { ComicCoverComparison, COMPARE_HEIGHT } from './ComicCoverComparison'
import { KomaModalScaffold } from './KomaModalScaffold'

interface CoverFile {
  path: string
  pixels: number
  description: string
}

// Inspect the downloaded bytes, not the small PixelMap decoded for the search grid.
async function inspectCover(context: common.UIAbilityContext, manga: SourceManga, url: string,
  pageUrl: string): Promise<CoverFile | undefined> {
  if (!url || url.startsWith('/') || url.startsWith('file:')) return undefined
  try {
    const path = await resolveComicCoverArtwork(context, url, manga.sourceId, manga.id, undefined, '', pageUrl,
      url === manga.coverUrl ? manga.coverHeaders : undefined)
    return await inspectFile(path)
  } catch {
    return undefined
  }
}

async function inspectFile(uri: string): Promise<CoverFile | undefined> {
  try {
    const path = uri.startsWith('file://') ? new fileUri.FileUri(uri).path : uri
    if (!path.startsWith('/')) return undefined
    const source = image.createImageSource(path)
    try {
      const info = await source.getImageInfo()
      const bytes = (await fs.stat(path)).size
      const size = bytes < 1048576 ? Math.ceil(bytes / 1024) + ' KB' : (bytes / 1048576).toFixed(2) + ' MB'
      const format = info.mimeType.replace('image/', '').toUpperCase()
      return { path, pixels: info.size.width * info.size.height,
        description: `${info.size.width} × ${info.size.height} · ${format} · ${size}` }
    } finally { await source.release() }
  } catch {
    return undefined
  }
}

@ComponentV2
export struct CoverSearchPreview {
  @Param @Require target: Comic
  @Param @Require manga: SourceManga
  @Param active: boolean = true
  @Event onClose: () => void = () => {}
  @Event apply: (uri: string) => boolean = () => false
  @Local private file?: CoverFile = undefined
  @Local private stage: string = 'cover_loading_search'
  @Local private fromDetail: boolean = false
  @Local private currentInfo: string = ''
  @Local private selected: boolean = true
  @Local private saving: boolean = false
  @Local private failed: boolean = false
  @Local private ready: boolean = false
  private generation: number = 0

  aboutToAppear(): void { void this.load() }
  aboutToDisappear(): void { this.generation++ }

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private async readCurrent(token: number): Promise<void> {
    const comic = this.target
    const uri = comicDisplayCover(comic) ?? ''
    let file: CoverFile | undefined
    try {
      if (uri.length > 0) {
        const path = await resolveComicCoverArtwork(this.context(), uri, comic.sourceRuntimeId ?? '',
          comic.remoteResourceId ?? comic.id, comic.sourceKind, comic.remoteServerId ?? '', comic.sourcePath)
        file = await inspectFile(path)
      }
    } catch {
      // The source may be offline. A missing current cover must not block replacement.
    }
    if (token !== this.generation) return
    // Upscaled dimensions describe the displayed file, not the source resolution.
    const suffix = comic.enhancedCoverUri ? ' · ' + AppStrings.get('cover_enhancement_suffix') : ''
    this.currentInfo = file ? file.description + suffix : AppStrings.get('common_unavailable')
  }

  private async load(): Promise<void> {
    const token = ++this.generation
    void this.readCurrent(token)
    const manga = this.manga
    const context = this.context()
    this.failed = false
    this.ready = false
    this.file = undefined
    this.selected = true
    const entry = appSourceRuntimeRegistry.lookup(manga.sourceId).entry
    if (!entry?.enabled) {
      this.failed = true
      return
    }
    const revision = appSourceSettingsStore.revisionForSource(manga.sourceId)
    const current = (): boolean => token === this.generation && this.active && !this.saving && !this.failed
    const accept = (file: CoverFile | undefined, fromDetail: boolean): void => {
      if (!current()) return
      if (appSourceRuntimeRegistry.lookup(manga.sourceId).entry !== entry ||
        revision !== appSourceSettingsStore.revisionForSource(manga.sourceId)) {
        this.failed = true
        return
      }
      if (file === undefined || file.pixels <= (this.file?.pixels ?? 0)) return
      this.ready = false
      this.fromDetail = fromDetail
      this.file = file
    }
    // Make either file usable as soon as it arrives. Saving pins the displayed
    // file, so a delayed detail response cannot substitute a different edition.
    const listed = manga.coverUrl ?? ''
    this.stage = listed ? 'cover_loading_search' : 'cover_check_detail'
    const searchFile = inspectCover(context, manga, listed, manga.url ?? '').then((file) => {
      accept(file, false)
      if (current() && this.stage === 'cover_loading_search') this.stage = 'cover_check_detail'
      return file
    })
    let detailUrl = ''
    let pageUrl = manga.url ?? ''
    try {
      const detail = (await fetchSourceMangaDetail(entry, manga.id, manga.url,
        appSourceSettingsStore.loadForSource(manga.sourceId), 'cover')).detail
      detailUrl = detail.coverUrl ?? ''
      pageUrl = detail.url || pageUrl
    } catch {
      // A failed detail request should not discard an available search cover.
    }
    if (!current()) return
    if (detailUrl && (detailUrl !== listed || (await searchFile) === undefined) && current()) {
      this.stage = 'cover_loading_detail'
      accept(await inspectCover(context, manga, detailUrl, pageUrl), true)
    }
    if (!current()) return
    this.stage = 'cover_loading_search'
    await searchFile
    if (!current()) return
    this.stage = ''
    this.failed = this.file === undefined
  }

  private async save(): Promise<void> {
    const file = this.file
    if (!file || !this.active || !this.ready || this.saving) return
    const context = this.context()
    const token = this.generation
    this.saving = true
    let staged: string | undefined
    try {
      staged = await copyCustomCover(context, file.path)
      if (this.active && token === this.generation && this.apply(staged)) staged = undefined
      else if (this.active && token === this.generation) this.failed = true
    } catch {
      if (token === this.generation) this.failed = true
    } finally {
      if (staged !== undefined) await discardUncommittedComicCover(context, staged)
      if (token === this.generation) this.saving = false
    }
  }

  @Builder
  private ImageInfo() {
    // The longest actual value sets the width. Only shrink when both columns
    // together exceed the available row, including larger type and long formats.
    Row({ space: ThemeConstants.SPACE_MD }) {
      Column({ space: ThemeConstants.SPACE_XS }) {
        Text(AppStrings.get('cover_current')).fontSize(ThemeConstants.FONT_SIZE_META)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
        Text(AppStrings.get('cover_candidate')).fontSize(ThemeConstants.FONT_SIZE_META)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
      }.alignItems(HorizontalAlign.Start)
      Column({ space: ThemeConstants.SPACE_XS }) {
        Text(this.currentInfo || AppStrings.get('common_loading'))
          .fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.TEXT_PRIMARY)
        Text(this.file?.description ?? AppStrings.get(this.failed ? 'common_unavailable' : 'common_loading'))
          .fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.TEXT_PRIMARY)
      }.alignItems(HorizontalAlign.Start).flexShrink(1)
    }
    .padding({ left: ThemeConstants.SPACE_LG, right: ThemeConstants.SPACE_LG })
  }

  build() {
    KomaModalScaffold({ title: AppStrings.get('cover_candidate'), onClose: this.onClose }) {
      ListItem() {
        Column({ space: ThemeConstants.SPACE_MD }) {
          if (this.file !== undefined && !this.failed) {
            ComicCoverComparison({
              comic: this.target, baseCover: comicDisplayCover(this.target) ?? '',
              sourceImageId: this.target.remoteResourceId ?? this.target.id,
              candidate: fileUri.getUriFromPath(this.file.path), active: this.active,
              labels: [AppStrings.get('cover_current'), AppStrings.get('cover_candidate')],
              showingEnhanced: this.selected, onSelect: (value: boolean): void => { this.selected = value },
              onCandidateReady: (): void => { this.ready = true },
              onCandidateError: (): void => { this.failed = true },
            })
          } else {
            Stack() {
              if (this.failed) {
                Text(AppStrings.get(this.file ? 'manga_personalization_failed' : 'reader_image_display_failed'))
              } else {
                LoadingProgress().width(32).height(32)
              }
            }.height(232 + COMPARE_HEIGHT + ThemeConstants.SPACE_MD).width('100%')
          }
          Column({ space: ThemeConstants.SPACE_XS }) {
            Text(sourceDisplayName(this.manga.sourceId) + ' · ' + this.manga.title)
              .fontSize(ThemeConstants.FONT_SIZE_BODY).fontWeight(FontWeight.Medium)
              .fontColor(ThemeConstants.TEXT_PRIMARY).maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
            // Never replace the title or add/remove a navigation subtitle during I/O.
            // Keep one status line in place, including when the search image wins.
            Text(AppStrings.get(this.failed ? 'common_unavailable' : this.stage ||
              (this.fromDetail ? 'cover_from_detail' : 'cover_from_results')))
              .fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.TEXT_SECONDARY)
              .height(22).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            this.ImageInfo()
          }.width('100%')
          Button(AppStrings.get(this.failed ? 'common_retry' : 'cover_set'))
            .type(ButtonType.Capsule).width('100%').height(ThemeConstants.BUTTON_HEIGHT)
            .backgroundColor(ThemeConstants.BRAND_PRIMARY).fontColor(ThemeConstants.TEXT_ON_BRAND)
            .enabled(!this.saving && (this.failed || this.ready && this.selected))
            .onClick((): void => {
              if (this.failed) void this.load()
              else void this.save()
            })
        }.width('100%')
      }
    }
  }
}
