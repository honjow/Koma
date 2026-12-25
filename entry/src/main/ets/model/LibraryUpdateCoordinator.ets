import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { protectedSourceChapterIds } from './SourceChapterIdentityGuard'
import { ensureKomaContentStorageBase, komaRuntimeStorageKey } from './KomaContentStorage'
import { appReaderSessionStore } from './ReaderSessionStore'
import { Comic } from './ComicModels'
import { BackupRestoreActivity } from './BackupRestoreActivity'
import { common } from '@kit.AbilityKit'
import { LibraryStore } from './LibraryStore'
import { LibraryStorePersistenceService } from './LibraryPersistence'
import { SourceRuntimeRegistry } from '../sourceRuntime/SourceRuntimeRegistry'
import { RemoteServerStore } from './RemoteServerStore'
import { LibraryUpdateService, LibraryUpdateSummary, countLibraryUpdateNewChapters, summarizeResults } from './LibraryUpdateService'
import { privateLibraryCategoryIds, visibleLibraryUpdateResults } from './LibraryPrivacyVisibility'
import {
  LibraryUpdatePreferences,
  LibraryUpdatePreferencesStore,
  getLibraryUpdateNextDueAt,
  isLibraryUpdateDue,
} from './LibraryUpdatePreferencesStore'
import {
  LibraryUpdateResultStore,
  LibraryUpdateNotificationDispatchResult,
  clearLatestLibraryUpdateSummary,
  completedLibraryUpdateJobSnapshot,
  createLibraryUpdateJobSnapshot,
  publishLibraryUpdateFailureNotification,
  publishLibraryUpdateNotification,
  setLatestLibraryUpdateJobSnapshot,
  setLatestLibraryUpdateSummary,
} from './LibraryUpdateResultStore'
import { LibraryUpdateStateBridge } from '../state/LibraryUpdateState'
import { connectAppForegroundState } from '../state/AppForegroundState'
import { LibraryAutomationPreferencesStore } from './LibraryAutomationPreferencesStore'
import {
  libraryUpdateSkipReason,
  LibraryUpdateScope,
  resolveLibraryUpdateSourceConcurrency,
} from './LibraryAutomationPolicy'
import { enqueueAutomaticallyAddedChapters } from './LibraryAutomaticDownload'
import { committedLibraryChapterUpdates } from './LibraryChapterUpdates'
import { LibraryAutomationPreferences } from './LibraryAutomationPolicy'
import { automaticUpdateConditionsSatisfied } from './AutomaticUpdateConditions'
import { appMembership } from '../membership/MembershipService'

export interface LibraryUpdateCategoryTarget {
  id: string
  workIds: Set<string>
}

export interface LibraryUpdateCheckRequest {
  context: common.UIAbilityContext
  libraryStore: LibraryStore
  sourceRegistry: SourceRuntimeRegistry
  libraryPersistenceService?: LibraryStorePersistenceService
  reason: 'manual' | 'due'
  category?: LibraryUpdateCategoryTarget
  complete?: boolean
  requireForeground?: boolean
}

export interface LibraryUpdateCheckResult {
  status: 'completed' | 'failed' | 'not-due' | 'unavailable'
  summary?: LibraryUpdateSummary
  preferences?: LibraryUpdatePreferences
  notification?: LibraryUpdateNotificationDispatchResult
  persistenceFailed: boolean
}

// One execution owner on the application's main thread. No secondary library or process is created.
let inFlight: Promise<LibraryUpdateCheckResult> | undefined = undefined
let inFlightRequest: LibraryUpdateCheckRequest | undefined = undefined
let preferenceMutation: Promise<void> = Promise.resolve()

// Settings edits and completion writes share this short read-modify-write queue, not the network job.
export function mutateLibraryUpdatePreferences(
  operation: () => Promise<LibraryUpdatePreferences>,
): Promise<LibraryUpdatePreferences> {
  const result = preferenceMutation.then(() => BackupRestoreActivity.runWrite(operation))
  preferenceMutation = result.then(() => {}, () => {})
  return result
}

export function requestLibraryUpdateCheck(request: LibraryUpdateCheckRequest): Promise<LibraryUpdateCheckResult> {
  // Explicit checks remain available. Only interval-triggered checks require Pro.
  if (request.reason === 'due' && !appMembership.hasProAccess()) {
    const blocked: LibraryUpdateCheckResult = { status: 'not-due', persistenceFailed: false }
    return Promise.resolve(blocked)
  }
  const active = inFlight
  const activeRequest = inFlightRequest
  if (active !== undefined) {
    DiagnosticLogger.info('library_update', 'admission', '[LibraryUpdateCoordinator] step=admission reason=' + request.reason + ' status=joined')
    if (request.reason === 'manual') {
      return active.then((result: LibraryUpdateCheckResult): Promise<LibraryUpdateCheckResult> | LibraryUpdateCheckResult => {
        // A request for another scope must run after the active check.
        return activeRequest?.reason !== 'manual' || result.status === 'not-due' ||
          activeRequest.category?.id !== request.category?.id || activeRequest.complete !== request.complete
          ? requestLibraryUpdateCheck(request) : result
      })
    }
    return active
  }
  inFlightRequest = request
  let ran = false
  let shelfChanged = false
  // Defer work until after the slot is reserved, including preference reads and running-state writes.
  const operation = Promise.resolve().then(() => runLibraryUpdateCheck(request))
    .then((result: LibraryUpdateCheckResult): LibraryUpdateCheckResult => {
      ran = result.status === 'completed' || result.status === 'failed'
      shelfChanged = result.summary?.results.some((entry): boolean => entry.status === 'updated' || entry.metadataChanged === true) === true
      DiagnosticLogger.info('library_update', 'step', '[LibraryUpdateCoordinator] step=' + (ran ? 'check_done' : 'admission') +
        ' reason=' + request.reason + ' status=' + result.status)
      return result
    })
  inFlight = operation.finally(() => {
    inFlight = undefined
    inFlightRequest = undefined
    LibraryUpdateStateBridge.setBusy(false)
    if (ran) {
      LibraryUpdateStateBridge.notifyCompleted(shelfChanged)
    }
  })
  return inFlight
}

async function runLibraryUpdateCheck(request: LibraryUpdateCheckRequest): Promise<LibraryUpdateCheckResult> {
  const result: LibraryUpdateCheckResult = { status: 'unavailable', persistenceFailed: false }
  if (request.context === undefined || request.libraryStore === undefined || request.sourceRegistry === undefined) {
    return result
  }
  const restoreRevision = BackupRestoreActivity.revision()
  const isCurrent = (): boolean => restoreRevision === BackupRestoreActivity.revision() && !BackupRestoreActivity.isRestoring()
  const guard = (): void => { if (!isCurrent()) throw new Error('library_update_restore_interrupted') }
  const writeState = (write: () => Promise<void>): Promise<void> => BackupRestoreActivity.runWrite(() => {
    guard()
    return write()
  })
  if (!isCurrent()) return result
  const preferencesStore = new LibraryUpdatePreferencesStore(request.context)
  const resultStore = new LibraryUpdateResultStore(request.context)
  try {
    // Read under the same short queue so an edit cannot interleave its multi-key preference writes.
    result.preferences = await mutateLibraryUpdatePreferences(() => preferencesStore.load(true))
  } catch (_error) {
    result.persistenceFailed = true
    DiagnosticLogger.warn('library_update_coordinator', 'preferences_load_failed', '[LibraryUpdateCoordinator] step=preferences_load_failed')
    if (request.reason === 'due') {
      return result
    }
    // Manual checking is still useful, but unknown preferences must never be replaced with defaults.
  }
  if (request.reason === 'due' &&
    (result.preferences === undefined || !isLibraryUpdateDue(result.preferences, Date.now()))) {
    result.status = 'not-due'
    return result
  }
  // Lifecycle-triggered checks revalidate after queued IO. Settings-triggered due/manual checks
  // retain their explicit user action semantics. This is an admission gate, not background execution.
  if (request.reason === 'due' && request.requireForeground && !connectAppForegroundState().active) {
    return result
  }
  let policy: LibraryAutomationPreferences
  try { policy = await new LibraryAutomationPreferencesStore(request.context).load() }
  catch (error) {
    DiagnosticLogger.exception('library_update', 'automation_policy_read_failed', error as Error)
    // Unknown policies may include works explicitly excluded from bulk checks.
    result.persistenceFailed = true
    return result
  }
  if (!isCurrent() || (request.reason === 'due' &&
    (!appMembership.hasProAccess() || !automaticUpdateConditionsSatisfied(policy)))) return result

  const scope: LibraryUpdateScope = request.category !== undefined ? 'category' :
    request.complete === true ? 'complete' : 'library'
  LibraryUpdateStateBridge.setBusy(true)
  const startedAt = Date.now()
  DiagnosticLogger.info('library_update', 'check_started', '[LibraryUpdateCoordinator] step=check_started reason=' + request.reason)
  const running = createLibraryUpdateJobSnapshot('running', startedAt, undefined, undefined, undefined, startedAt)
  setLatestLibraryUpdateJobSnapshot(running)
  try {
    // Await this write so it cannot land after the completed snapshot.
    await writeState(() => resultStore.saveJobSnapshot(running))
  } catch (_error) {
    result.persistenceFailed = true
    DiagnosticLogger.warn('library_update_coordinator', 'running_save_failed', '[LibraryUpdateCoordinator] step=running_save_failed')
  }

  let summary: LibraryUpdateSummary
  const reader = appReaderSessionStore(request.context.filesDir)
  try {
    const storageBase = await ensureKomaContentStorageBase(request.context)
    guard()
    const runtimeKey = komaRuntimeStorageKey(request.context)
    const service = new LibraryUpdateService(request.libraryStore, request.sourceRegistry,
      request.libraryPersistenceService, new RemoteServerStore(request.context),
      (comic: Comic): Set<string> | undefined => protectedSourceChapterIds(
        comic, storageBase, reader,
        request.sourceRegistry.lookup(comic.sourceRuntimeId ?? '').entry?.websitePolicy?.chapterIdentity,
        runtimeKey),
      (comic: Comic): string | undefined => libraryUpdateSkipReason(comic, reader, policy, scope),
      policy.refreshWorkInfo,
      (sourceId: string): number => resolveLibraryUpdateSourceConcurrency(policy, sourceId),
      request.context.filesDir)
    summary = await service.checkLibraryUpdates(request.category?.workIds)
  } catch (_error) {
    if (!isCurrent()) return result
    // Only a service exception reaches this branch; persistence and notification failures are separate.
    result.status = 'failed'
    const checkedAt = Date.now()
    const failureCode = 'check_failed'
    clearLatestLibraryUpdateSummary()
    if (result.preferences !== undefined && scope !== 'category') {
      try {
        result.preferences = await mutateLibraryUpdatePreferences(() => {
          guard()
          return preferencesStore.saveFailedCheck(checkedAt, failureCode, true)
        })
      } catch (_saveError) {
        result.persistenceFailed = true
        result.preferences = undefined
        DiagnosticLogger.warn('library_update_coordinator', 'failure_preferences_save_failed', '[LibraryUpdateCoordinator] step=failure_preferences_save_failed')
      }
    }
    if (!isCurrent()) return { status: 'unavailable', persistenceFailed: false }
    const nextDueAt = result.preferences === undefined ? undefined : getLibraryUpdateNextDueAt(result.preferences)
    const state = nextDueAt !== undefined && nextDueAt > checkedAt ? 'backed-off' : 'failed'
    const snapshot = createLibraryUpdateJobSnapshot(state, checkedAt, undefined, failureCode, nextDueAt, startedAt)
    setLatestLibraryUpdateJobSnapshot(snapshot)
    try {
      await writeState(() => resultStore.saveJobSnapshot(snapshot))
    } catch (_saveError) {
      result.persistenceFailed = true
      DiagnosticLogger.warn('library_update_coordinator', 'failure_result_save_failed', '[LibraryUpdateCoordinator] step=failure_result_save_failed')
    }
    if (isCurrent() && !connectAppForegroundState().active) {
      try {
        result.notification = await publishLibraryUpdateFailureNotification(checkedAt, failureCode)
      } catch (_notificationError) {
        result.notification = { delivered: false, code: 'publish_failed' }
      }
    }
    return result
  }

  if (!isCurrent()) return result
  result.status = 'completed'
  result.summary = summary
  const updates = committedLibraryChapterUpdates(summary)
  try {
    // Persisted library changes come first. Queue only received new chapter IDs, never a count or list position.
    await writeState(() => enqueueAutomaticallyAddedChapters(request.context, request.libraryStore, reader, updates))
  } catch (error) {
    DiagnosticLogger.exception('library_update', 'automatic_download_enqueue_failed', error as Error)
  }
  if (!isCurrent()) return { status: 'unavailable', persistenceFailed: false }
  setLatestLibraryUpdateSummary(summary)
  if (result.preferences !== undefined && scope !== 'category') {
    try {
      result.preferences = await mutateLibraryUpdatePreferences(() => {
        guard()
        return preferencesStore.saveLastSummary(summary.checkedAt, summary.totalCount, countLibraryUpdateNewChapters(summary),
          summary.updatedCount, summary.skippedCount, summary.failedCount, true)
      })
    } catch (_error) {
      result.persistenceFailed = true
      result.preferences = undefined
      DiagnosticLogger.warn('library_update_coordinator', 'summary_preferences_save_failed', '[LibraryUpdateCoordinator] step=summary_preferences_save_failed')
    }
  }
  if (!isCurrent()) return { status: 'unavailable', persistenceFailed: false }
  const nextDueAt = result.preferences === undefined ? undefined : getLibraryUpdateNextDueAt(result.preferences)
  const snapshot = completedLibraryUpdateJobSnapshot(summary, startedAt, nextDueAt)
  setLatestLibraryUpdateJobSnapshot(snapshot)
  try {
    await writeState(() => resultStore.save(summary, snapshot, updates))
  } catch (_error) {
    result.persistenceFailed = true
    DiagnosticLogger.warn('library_update_coordinator', 'summary_result_save_failed', '[LibraryUpdateCoordinator] step=summary_result_save_failed')
  }
  if (isCurrent() && !connectAppForegroundState().active) {
    try {
      const privateIds = privateLibraryCategoryIds(request.libraryStore.listCustomCategories())
      const publicResults = visibleLibraryUpdateResults(summary.results, request.libraryStore, privateIds)
      const visibleSummary = publicResults.length === summary.results.length ? summary : summarizeResults(summary.checkedAt, publicResults)
      if (visibleSummary.totalCount > 0 || privateIds.size === 0) {
        result.notification = await publishLibraryUpdateNotification(visibleSummary)
      }
    } catch (_error) {
      result.notification = { delivered: false, code: 'publish_failed' }
    }
  }
  return result
}
