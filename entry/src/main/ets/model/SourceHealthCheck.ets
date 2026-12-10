import { connection } from '@kit.NetworkKit'
import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { AppStrings } from '../i18n/AppStrings'
import { appSourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { clearSourceRejectedRequest } from '../sourceRuntime/SourceRuntimeHttpTransport'
import { SourcePrivateSessionHost } from '../sourceRuntime/SourcePrivateSessionHost'
import { markAutomaticSourceProbe, newSourceRuntimeOperationGuardId, recordSourceRuntimeChallenge, registerSourceRuntimeOperationGuard,
  trackSourceRuntimeChallenge } from '../sourceRuntime/SourceRuntimeOperationGuard'
import { SourceRuntimeRegistryEntry, SourceRuntimeRegistryInstalledSourceSummary } from '../sourceRuntime/SourceRuntimeRegistry'
import { appSourceSettingsStore } from '../sourceRuntime/SourceSettingsStore'
import { appSourceWebSessionStore, loadSourceWebTokenRevision, sourceWebPackageIdentity,
  sourceSessionStorageIdentity, sourceWebTokenRevision } from '../sourceRuntime/SourceWebSessionStore'
import { BrowseViewModel } from '../viewmodel/BrowseViewModel'
import { sampleSourceChapterList } from './SourceChapterListResolver'
import { resolveSourceChapterPages } from './SourceChapterPageHydrator'
import { Page } from './ComicModels'
import { fetchSourceMangaDetail } from './SourceMangaDetailRequest'
import { checkSourceReaderImage } from './ReaderPageSourceAdapter'
import { SourceFailureDetails, sourceFailureDetails, sourceFailureText, SourceRuntimeError } from './SourceRuntimeError'
import { SourceManga } from './SourceModels'
import { groupSourcesByLanguage } from './SourceCatalogPresentation'

export type SourceHealthStage = 'idle' | 'preparing' | 'browse' | 'catalog' | 'reading'
export type SourceHealthStatusTone = 'success' | 'failure' | 'warning' | 'working' | 'neutral'

export interface SourceHealthListStatus {
  text: string
  tone: SourceHealthStatusTone
}
type SourceHealthOutcome = 'available' | 'no_sample' | 'unsupported' | 'failed'
type SourceHealthCatalogStep = 'detail' | 'chapters'
type SourceHealthProbe = 'browse' | 'catalog' | 'reading'
const RESULT_VALID_MS: number = 30 * 60 * 1000
const OBSERVATION_REFRESH_MS: number = 5 * 60 * 1000
const MAX_PARALLEL_SOURCE_CHECKS: number = 5
const AUTOMATIC_SOURCE_CHECK_WORKERS: number = 1
const MAX_AUTOMATIC_PROBE_PAUSE_MS: number = 5000
const MAX_CATALOG_SAMPLES: number = 5
// These outcomes belong to a single title. Preserve transport, login, and parser failures.
const UNSAMPLEABLE_TITLE_FAILURES: string[] = [
  'not_found', 'content_removed', 'no_chapters', 'chapter_unavailable', 'chapter_locked', 'paid_chapter',
]

export interface SourceHealthResult {
  outcome: SourceHealthOutcome
  checkedAt: number
  environment: string
  failure?: SourceFailureDetails
  failedCatalogStep?: SourceHealthCatalogStep
}

interface SourceHealthSnapshot {
  browse?: SourceHealthResult
  catalog?: SourceHealthResult
  reading?: SourceHealthResult
}

const HEALTH_STORE: string = 'koma_source_health_v1'
let healthStore: preferences.Preferences | undefined
let healthStoreLoading: Promise<void> | undefined

export function prepareSourceHealth(context: common.Context): Promise<void> {
  if (healthStoreLoading === undefined) {
    healthStoreLoading = preferences.getPreferences(context, HEALTH_STORE).then(async (store): Promise<void> => {
      const values = await store.getAll() as Record<string, preferences.ValueType>
      for (const id of Object.keys(values)) {
        const value = values[id]
        if (typeof value !== 'string') continue
        try { sourceHealthCheck(id).restore(JSON.parse(value) as SourceHealthSnapshot) } catch (_error) {}
      }
      healthStore = store
    }).catch((): void => {
      healthStoreLoading = undefined
      DiagnosticLogger.warn('source_health', 'load_results_failed', 'local_preferences')
    })
  }
  return healthStoreLoading as Promise<void>
}

interface SourceHealthSample {
  mangaId: string
  mangaUrl?: string
  chapterId: string
  environment: string
  checkedAt: number
}

function healthEnvironment(entry: SourceRuntimeRegistryEntry): string {
  let network = -1
  try { network = connection.getDefaultNetSync().netId } catch (_error) {}
  const sessions = (entry.webSessionOrigins ?? []).map((origin: string): string => {
    const status = appSourceWebSessionStore.status(entry.sourceId, origin)
    return `${status.state}:${status.sessionId}`
  })
  const credentials = entry.authentication?.kind === 'credentials' ?
    SourcePrivateSessionHost.authenticationRevision(entry.sourceId, sourceSessionStorageIdentity(entry)) : ''
  return JSON.stringify([sourceWebPackageIdentity(entry), appSourceSettingsStore.revisionForSource(entry.sourceId),
    credentials, sourceWebTokenRevision(entry), sessions, network])
}

function presentFailure(entry: SourceRuntimeRegistryEntry | undefined, failure: SourceFailureDetails): SourceFailureDetails {
  if (failure.kind !== 'auth') return failure
  const explicitLogin = (failure.reason === 'auth_required' || failure.code === 'auth_required') &&
    (failure.status === 0 || failure.status === 401)
  const kind = failure.code === 'auth_required' && entry?.authentication === undefined &&
    (entry?.webSessionOrigins?.length ?? 0) > 0 ? 'challenge' : explicitLogin ? 'auth' : 'access'
  return { reason: failure.reason, code: failure.code, status: failure.status, kind }
}

function checkFailure(error: Error): SourceFailureDetails {
  if (error instanceof SourceRuntimeError) return error.diagnostic
  const status = /^reader_remote_image_http_(\d{3})$/.exec(error.message)
  if (status !== null) {
    return sourceFailureDetails({ ok: false, reasonCode: 'http_error', error: { 'status': Number(status[1]) } })
  }
  const reason = error.message === 'reader_remote_image_fetch_failed_2300028' ? 'timeout' :
    error.message.startsWith('reader_remote_image_fetch_failed_') ? 'network_error' : 'runtime_error'
  return sourceFailureDetails({ ok: false, reasonCode: reason })
}

/** Device-local samples belong to the installed package, settings, session and network that produced them. */
@ObservedV2
export class SourceHealthCheck {
  @Trace stage: SourceHealthStage = 'idle'
  @Trace queued: boolean = false
  @Trace stopping: boolean = false
  @Trace browse?: SourceHealthResult = undefined
  @Trace catalog?: SourceHealthResult = undefined
  @Trace reading?: SourceHealthResult = undefined
  private readonly sourceId: string
  private sample?: SourceHealthSample = undefined
  private catalogStep: SourceHealthCatalogStep = 'detail'
  private ordinaryResults: SourceHealthSnapshot = {}
  private writes: Promise<void> = Promise.resolve()
  private lastAutomaticAttemptAt: number = 0

  constructor(sourceId: string) {
    this.sourceId = sourceId
  }

  restore(snapshot: SourceHealthSnapshot): void {
    if (this.browse === undefined) this.browse = snapshot.browse
    if (this.catalog === undefined) this.catalog = snapshot.catalog
    if (this.reading === undefined) this.reading = snapshot.reading
  }

  recordOrdinarySuccess(stage: SourceHealthProbe, environment: string): void {
    const previous = stage === 'browse' ? this.browse : stage === 'catalog' ? this.catalog : this.reading
    // A run in progress may contain a partial result which will be rolled back on stop.
    if (this.stage === 'idle' && previous?.outcome === 'available' && previous.environment === environment &&
      Date.now() - previous.checkedAt < OBSERVATION_REFRESH_MS) return
    const result = this.result('available', environment)
    if (this.stage !== 'idle') {
      if (stage === 'browse') this.ordinaryResults.browse = result
      else if (stage === 'catalog') this.ordinaryResults.catalog = result
      else this.ordinaryResults.reading = result
      return
    }
    if (stage === 'browse') this.browse = result
    else if (stage === 'catalog') this.catalog = result
    else this.reading = result
    void this.storeResults()
  }

  private mergeOrdinaryResults(): void {
    const latest = (previous?: SourceHealthResult, observed?: SourceHealthResult): SourceHealthResult | undefined =>
      observed !== undefined && (previous?.checkedAt ?? 0) <= observed.checkedAt ? observed : previous
    this.browse = latest(this.browse, this.ordinaryResults.browse)
    this.catalog = latest(this.catalog, this.ordinaryResults.catalog)
    this.reading = latest(this.reading, this.ordinaryResults.reading)
    this.ordinaryResults = {}
  }

  private async storeResults(): Promise<void> {
    await healthStoreLoading
    const store = healthStore
    if (store === undefined) return
    // A cold launch cannot prove it has the same network and login session.
    // Save the last outcome only, without URLs, account state or identity stamps.
    const safe = (result?: SourceHealthResult): SourceHealthResult | undefined => result === undefined ? undefined :
      { outcome: result.outcome, checkedAt: result.checkedAt, environment: '', failure: result.failure,
        failedCatalogStep: result.failedCatalogStep }
    const snapshot: SourceHealthSnapshot = { browse: safe(this.browse), catalog: safe(this.catalog), reading: safe(this.reading) }
    this.writes = this.writes.then(async (): Promise<void> => {
      await store.put(this.sourceId, JSON.stringify(snapshot))
      await store.flush()
    }).catch((): void => {
      DiagnosticLogger.warn('source_health', 'save_result_failed', 'local_preferences')
    })
    await this.writes
  }

  private isPrevious(result: SourceHealthResult): boolean {
    if (result.environment.length === 0 || Date.now() - result.checkedAt >= RESULT_VALID_MS) return true
    const entry = appSourceRuntimeRegistry.lookup(this.sourceId).entry
    return entry === undefined || !entry.enabled || result.environment !== healthEnvironment(entry)
  }

  automaticCheckDue(intervalMs: number): boolean {
    const cutoff = Date.now() - intervalMs
    if (this.stage !== 'idle' || this.lastAutomaticAttemptAt > cutoff) return false
    const entry = appSourceRuntimeRegistry.lookup(this.sourceId).entry
    if (entry === undefined || !entry.enabled || entry.packageManifestUnavailable === true) return false
    const browse = this.browse
    const catalog = this.catalog
    // Session changes affect result freshness in the detail panel. Use the
    // selected interval for background requests, including after a relaunch.
    return browse === undefined || browse.checkedAt <= cutoff ||
      (browse.outcome === 'available' && (catalog === undefined || catalog.checkedAt <= cutoff))
  }

  private resultText(stage: SourceHealthStage, result?: SourceHealthResult): string {
    if (result === undefined) return AppStrings.get('source_health_not_checked')
    const phaseFailure = result.failedCatalogStep === undefined ? '' :
      AppStrings.get('source_health_row_' + result.failedCatalogStep + '_failed')
    const failure = result.failure === undefined ? '' :
      sourceFailureText(presentFailure(appSourceRuntimeRegistry.lookup(this.sourceId).entry, result.failure), '')
    const outcome = phaseFailure.length > 0 ? (failure.length > 0 ? phaseFailure + '\n' + failure : phaseFailure) :
      failure || AppStrings.get('source_health_' + result.outcome)
    // An earlier phase can prevent this run from reaching a saved stage.
    // Preserve that record while making it clear it needs to be checked again.
    const skippedAfterBrowse = stage !== 'browse' && this.browse !== undefined && this.browse.outcome !== 'available' &&
      this.browse.checkedAt > result.checkedAt
    const skippedAfterCatalog = stage === 'reading' && this.catalog !== undefined && this.catalog.outcome !== 'available' &&
      this.catalog.checkedAt > result.checkedAt
    return this.isPrevious(result) || skippedAfterBrowse || skippedAfterCatalog ?
      AppStrings.get('source_health_expired') + ' · ' + outcome : outcome
  }

  private listResultLabel(stage: SourceHealthStage, result: SourceHealthResult, kind?: string): string {
    switch (kind) {
      case 'network': return AppStrings.get('source_health_row_connection')
      case 'timeout': return AppStrings.get('library_update_failure_timeout')
      case 'auth': return AppStrings.get('source_health_login_needed')
      case 'challenge': return AppStrings.get('source_health_verification_needed')
      case 'access': return AppStrings.get('source_health_row_access')
      case 'rate_limit': return AppStrings.get('source_health_row_rate_limit')
      case 'image_quota_exhausted': return AppStrings.get('source_health_row_quota')
    }
    if (result.outcome === 'no_sample' || result.outcome === 'unsupported') {
      return AppStrings.get('source_health_row_' + result.outcome)
    }
    if (result.failedCatalogStep !== undefined) {
      return AppStrings.get('source_health_row_' + result.failedCatalogStep + '_failed')
    }
    return AppStrings.get('source_health_row_' + stage + (result.outcome === 'available' ? '_ok' : '_failed'))
  }

  private listResult(stage: SourceHealthStage, result: SourceHealthResult): SourceHealthListStatus {
    const entry = appSourceRuntimeRegistry.lookup(this.sourceId).entry
    const kind = result.failure === undefined ? undefined : presentFailure(entry, result.failure).kind
    const text = this.listResultLabel(stage, result, kind)
    let tone: SourceHealthStatusTone = 'neutral'
    if (result.outcome === 'available') tone = 'success'
    else if (kind !== undefined && ['auth', 'challenge', 'rate_limit', 'image_quota_exhausted'].includes(kind)) tone = 'warning'
    else if (result.outcome === 'failed') tone = 'failure'
    return { text, tone }
  }

  stageText(stage: SourceHealthStage): string {
    if (this.stopping && this.stage === stage) return AppStrings.get('source_health_row_stopping')
    if (this.stage === stage) return AppStrings.get('source_health_checking')
    return this.resultText(stage, stage === 'browse' ? this.browse : stage === 'catalog' ? this.catalog : this.reading)
  }

  listStatus(): SourceHealthListStatus | undefined {
    if (this.stopping) return { text: AppStrings.get('source_health_row_stopping'), tone: 'working' }
    if (this.stage !== 'idle') return { text: AppStrings.get('source_health_row_checking'), tone: 'working' }
    const latestCheck = Math.max(this.browse?.checkedAt ?? 0, this.catalog?.checkedAt ?? 0)
    if (this.reading !== undefined && (this.reading.checkedAt >= latestCheck ||
      ((this.reading.outcome === 'available' || this.reading.outcome === 'failed') &&
        (this.catalog === undefined || this.catalog.outcome === 'available') &&
        (this.browse === undefined || this.browse.outcome === 'available') && !this.isPrevious(this.reading)))) {
      // A successful earlier stage cannot replace current evidence from the image host.
      return this.listResult('reading', this.reading)
    }
    if (this.browse !== undefined && (this.catalog === undefined || this.browse.checkedAt > this.catalog.checkedAt ||
      (this.browse.checkedAt === this.catalog.checkedAt && this.browse.outcome !== 'available'))) {
      if (this.catalog !== undefined && this.browse.outcome === 'available' && !this.isPrevious(this.catalog)) {
        return this.listResult('catalog', this.catalog)
      }
      return this.listResult('browse', this.browse)
    }
    if (this.catalog !== undefined) return this.listResult('catalog', this.catalog)
    // A manual queue can explain the wait for a first result. Keep any
    // existing result visible while waiting for a worker.
    return this.queued ? { text: AppStrings.get('source_health_queued'), tone: 'working' } : undefined
  }

  async run(includeReading: boolean, requested: () => boolean = (): boolean => true,
    automatic: boolean = false): Promise<void> {
    if (this.stage !== 'idle' || !requested()) return
    const entry = appSourceRuntimeRegistry.lookup(this.sourceId).entry
    if (entry === undefined || !entry.enabled || entry.packageManifestUnavailable === true) return
    this.stage = 'preparing'
    let previous: SourceHealthSnapshot | undefined
    const previousSample = this.sample
    let guardId: string | undefined
    let release: (() => void) | undefined
    let releaseChallenge: (() => void) | undefined
    let releaseAutomaticProbe: (() => void) | undefined
    let environment = ''
    try {
      await healthStoreLoading
      previous = { browse: this.browse, catalog: this.catalog, reading: this.reading }
      // Loading the saved token can itself update the session revision on cold start.
      await loadSourceWebTokenRevision(entry)
      environment = healthEnvironment(entry)
      const current = (): boolean => requested() && appSourceRuntimeRegistry.lookup(this.sourceId).entry === entry &&
        entry.enabled && environment === healthEnvironment(entry)
      if (!current()) return
      guardId = newSourceRuntimeOperationGuardId()
      releaseAutomaticProbe = markAutomaticSourceProbe(guardId, automatic)
      release = registerSourceRuntimeOperationGuard(guardId, current)
      releaseChallenge = trackSourceRuntimeChallenge(guardId)
      const fresh = this.sample !== undefined && this.sample.environment === environment &&
        Date.now() - this.sample.checkedAt < RESULT_VALID_MS
      if (!includeReading || !fresh) {
        // An interrupted probe may leave no new result to apply the interval to.
        if (automatic) this.lastAutomaticAttemptAt = Date.now()
        await this.checkCatalog(entry, environment, current, guardId, automatic)
      }
      if (!includeReading || !current() || this.sample === undefined) return
      this.stage = 'reading'
      recordSourceRuntimeChallenge(guardId)
      this.reading = await this.checkReading(entry, environment, current, guardId)
    } catch (error) {
      if (requested() && appSourceRuntimeRegistry.lookup(this.sourceId).entry === entry &&
        environment === healthEnvironment(entry)) {
        this.recordFailure(this.result('failed', environment, checkFailure(error as Error)))
      }
    } finally {
      release?.()
      releaseChallenge?.()
      releaseAutomaticProbe?.()
      if (guardId !== undefined) clearSourceRejectedRequest(this.sourceId, guardId)
      if (!requested() && previous !== undefined) {
        // A stopped probe may have finished just its list request. Keep the
        // last completed report instead of replacing it with a partial check.
        this.browse = previous.browse
        this.catalog = previous.catalog
        this.reading = previous.reading
        this.sample = previousSample
      }
      this.mergeOrdinaryResults()
      this.stage = 'idle'
      if (previous !== undefined &&
        (this.browse !== previous.browse || this.catalog !== previous.catalog || this.reading !== previous.reading)) {
        await this.storeResults()
      }
    }
  }

  private recordFailure(result: SourceHealthResult): void {
    if (this.stage === 'browse') this.browse = result
    else if (this.stage === 'catalog') {
      result.failedCatalogStep = this.catalogStep
      this.catalog = result
    }
    else this.reading = result
  }

  private async checkCatalog(entry: SourceRuntimeRegistryEntry, environment: string, current: () => boolean,
    guardId: string, automatic: boolean): Promise<void> {
    this.stage = 'browse'
    this.sample = undefined
    const summary = appSourceRuntimeRegistry.listInstalledSourceSummaries().find((item): boolean => item.sourceId === this.sourceId)
    const items = summary === undefined ? undefined :
      await new BrowseViewModel().sampleSourceBrowse(summary, current, MAX_CATALOG_SAMPLES, automatic)
    if (!current()) return
    this.browse = this.result(items === undefined ? 'unsupported' : items.length === 0 ? 'no_sample' : 'available', environment)
    // Keep the last real directory result if this run did not reach that stage.
    if (items === undefined || items.length === 0) return
    this.stage = 'catalog'
    for (const item of items) {
      try {
        const sample = await this.sampleTitle(entry, item, environment, current, guardId)
        if (!current()) return
        if (sample === undefined) continue
        this.sample = sample
        this.catalog = this.result('available', environment)
        return
      } catch (error) {
        if (!current()) return
        if (!UNSAMPLEABLE_TITLE_FAILURES.includes(checkFailure(error as Error).kind)) throw error as Error
      }
    }
    this.catalog = this.result('no_sample', environment)
  }

  /** @throws 作品或章节检查失败时向健康检查汇总流程传播。 */
  private async sampleTitle(entry: SourceRuntimeRegistryEntry, item: SourceManga, environment: string,
    current: () => boolean, guardId: string): Promise<SourceHealthSample | undefined> {
    this.catalogStep = 'detail'
    const listedUrl = item.url?.trim()
    const detail = await fetchSourceMangaDetail(entry, item.id, listedUrl !== undefined && /^https?:\/\//i.test(listedUrl) ?
      listedUrl : undefined,
      appSourceSettingsStore.loadForSource(entry.sourceId), 'source-health', guardId)
    if (!current()) return undefined
    const detailUrl = detail.detail.url?.trim()
    const mangaUrl = detailUrl !== undefined && /^https?:\/\//i.test(detailUrl) ? detailUrl :
      listedUrl !== undefined && /^https?:\/\//i.test(listedUrl) ? listedUrl : undefined
    this.catalogStep = 'chapters'
    recordSourceRuntimeChallenge(guardId)
    const chapters = await sampleSourceChapterList(entry, item.id, mangaUrl, current, detail.chapterContext, guardId)
    if (!current()) return undefined
    const validChapters = chapters.filter((row): boolean => row.id.trim().length > 0)
    const chapter = validChapters.find((row): boolean => row.continuationEligible !== false) ?? validChapters[0]
    return chapter === undefined ? undefined :
      { mangaId: item.id, mangaUrl, chapterId: chapter.id, environment, checkedAt: Date.now() }
  }

  /** @throws 页面或图片检查失败时向健康检查汇总流程传播。 */
  private async checkReading(entry: SourceRuntimeRegistryEntry, environment: string, current: () => boolean,
    guardId: string): Promise<SourceHealthResult | undefined> {
    const sample = this.sample
    if (sample === undefined) return this.reading
    const pages = await resolveSourceChapterPages(appSourceRuntimeRegistry, { sourceId: entry.sourceId,
      comicId: `${entry.sourceId}:${sample.mangaId}`, mangaId: sample.mangaId, mangaUrl: sample.mangaUrl,
      chapterId: sample.chapterId, operationGuardId: guardId })
    if (!current()) return this.reading
    if (pages.sourceFailure !== undefined) return this.result('failed', environment, pages.sourceFailure)
    if (pages.reasonCode !== undefined) return this.result('failed', environment)
    const page = pages.pages.find((item: Page): boolean => /^https?:\/\//i.test(item.uri))
    if (page === undefined) return this.result('no_sample', environment)
    await checkSourceReaderImage(entry, page, sample.mangaUrl, current, guardId)
    return current() ? this.result('available', environment) : this.reading
  }

  private result(outcome: SourceHealthOutcome, environment: string, failure?: SourceFailureDetails): SourceHealthResult {
    return { outcome, environment, failure, checkedAt: Date.now() }
  }
}

@ObservedV2
export class SourceHealthBatch {
  @Trace running: boolean = false
  private cancelled: boolean = false
  private pending: SourceHealthCheck[] = []
  private active: Set<SourceHealthCheck> = new Set<SourceHealthCheck>()
  private automaticIntervalMs: number = 0
  private automaticPausedUntil: number = 0
  private resumeAutomaticQueue?: () => void

  toggle(sourceIds: string[]): void {
    if (this.running) {
      if (this.automaticIntervalMs > 0) this.automaticPausedUntil = Date.now() + this.automaticIntervalMs
      this.cancelled = true
      this.active.forEach((check: SourceHealthCheck): void => { check.stopping = true })
      this.pending.forEach((check: SourceHealthCheck): void => { check.queued = false })
      this.pending = []
      this.resumeAutomaticQueue?.()
      return
    }
    if (sourceIds.length === 0) return
    void this.run(sourceIds)
  }

  startAutomatic(sourceIds: string[], intervalMs: number, foreground: () => boolean): void {
    if (this.running || !foreground() || Date.now() < this.automaticPausedUntil) return
    try { if (connection.getDefaultNetSync().netId <= 0) return } catch (_error) { return }
    const due = sourceIds.filter((id: string): boolean => sourceHealthCheck(id).automaticCheckDue(intervalMs))
    if (due.length === 0) return
    DiagnosticLogger.info('source_health', 'automatic_start', `sources=${due.length}`)
    this.automaticIntervalMs = intervalMs
    void this.run(due, foreground)
  }

  private async run(sourceIds: string[], foreground: () => boolean = (): boolean => true): Promise<void> {
    this.cancelled = false
    this.running = true
    this.pending = Array.from(new Set(sourceIds)).map((id: string): SourceHealthCheck => sourceHealthCheck(id))
    const automatic = this.automaticIntervalMs > 0
    if (!automatic) this.pending.forEach((check: SourceHealthCheck): void => { check.queued = true })
    const requested = (): boolean => !this.cancelled && foreground()
    try {
      // A cold foreground can have many due sources. Keep automatic WASM and
      // HTML probes serial so they don't occupy the interactive source slots.
      const workerCount = automatic ? AUTOMATIC_SOURCE_CHECK_WORKERS : MAX_PARALLEL_SOURCE_CHECKS
      const workers: Promise<void>[] = []
      for (let i = 0; i < workerCount; i++) workers.push(this.runQueue(requested))
      await Promise.all(workers)
    } finally {
      this.pending.forEach((check: SourceHealthCheck): void => { check.queued = false })
      this.pending = []
      this.automaticIntervalMs = 0
      this.running = false
    }
  }

  private async runQueue(requested: () => boolean): Promise<void> {
    const intervalMs = this.automaticIntervalMs
    while (requested() && this.pending.length > 0) {
      const check = this.pending.shift()
      if (check === undefined) return
      check.queued = false
      // Ordinary use or a separate check can produce a result while waiting.
      if (intervalMs > 0 && !check.automaticCheckDue(intervalMs)) continue
      this.active.add(check)
      const started = Date.now()
      try {
        await check.run(false, requested, intervalMs > 0)
      } finally {
        check.stopping = false
        this.active.delete(check)
      }
      if (intervalMs > 0 && this.pending.length > 0 && requested()) {
        await this.pauseAutomaticQueue(Date.now() - started)
      }
    }
  }

  private pauseAutomaticQueue(probeMs: number): Promise<void> {
    // A serial backlog can still spend all its time parsing. Give the device
    // a break after each automatic probe, without inheriting a slow site's timeout.
    const pauseMs = Math.min(MAX_AUTOMATIC_PROBE_PAUSE_MS, probeMs)
    if (pauseMs <= 0) return Promise.resolve()
    return new Promise<void>((resolve): void => {
      const resume = (): void => {
        this.resumeAutomaticQueue = undefined
        resolve()
      }
      const timer = setTimeout(resume, pauseMs)
      this.resumeAutomaticQueue = (): void => {
        clearTimeout(timer)
        resume()
      }
    })
  }
}

export const appSourceHealthBatch: SourceHealthBatch = new SourceHealthBatch()

/** The input already follows the catalog's localized order and filtering. */
export function catalogHealthCheckOrder(sources: SourceRuntimeRegistryInstalledSourceSummary[], pinnedIds: string[],
  isCollapsed: (language: string) => boolean): string[] {
  const eligible = new Set(sources.map((source): string => source.sourceId))
  const pinned = new Set(pinnedIds)
  const expanded = pinnedIds.filter((id: string): boolean => eligible.has(id))
  const collapsed: string[] = []
  // Recent rows are shortcuts. Each source queues at its pinned or language row.
  for (const group of groupSourcesByLanguage(sources.filter((source): boolean => !pinned.has(source.sourceId)),
    (source): string => source.language)) {
    const queue = isCollapsed(group.language) ? collapsed : expanded
    group.items.forEach((source): void => { queue.push(source.sourceId) })
  }
  return expanded.concat(collapsed)
}

/** Capture the request environment before ordinary use, publish only after the caller confirms success. */
export function beginSourceHealthObservation(sourceId: string, stage: SourceHealthProbe): (() => void) | undefined {
  const entry = appSourceRuntimeRegistry.lookup(sourceId).entry
  if (entry === undefined || !entry.enabled || entry.packageManifestUnavailable === true) return undefined
  const environment = healthEnvironment(entry)
  return (): void => {
    if (appSourceRuntimeRegistry.lookup(sourceId).entry !== entry || !entry.enabled || healthEnvironment(entry) !== environment) return
    sourceHealthCheck(sourceId).recordOrdinarySuccess(stage, environment)
  }
}

const checks: Map<string, SourceHealthCheck> = new Map<string, SourceHealthCheck>()

export function sourceHealthCheck(sourceId: string): SourceHealthCheck {
  let check = checks.get(sourceId)
  if (check === undefined) {
    check = new SourceHealthCheck(sourceId)
    checks.set(sourceId, check)
  }
  return check
}
