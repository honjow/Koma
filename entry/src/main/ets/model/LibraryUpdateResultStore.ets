import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { LibraryChapterUpdate, cachedLibraryChapterUpdates, setCachedLibraryChapterUpdates, libraryChapterUpdatesEpoch,
  cacheLibraryChapterUpdateTimes, cachedLibraryChapterUpdateTimes, publishInsertedChapterUpdates,
  mergeLibraryChapterUpdates } from './LibraryChapterUpdates'
import { common, wantAgent } from '@kit.AbilityKit'
import { taskpool } from '@kit.ArkTS'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import { MigratedPreferenceRecords, orderedPreferenceRecords, LegacyPreferenceValue,
  PreferenceRecordCodec } from './MigratedPreferenceRecords'
import { openUserDataDatabase, openUserDataSnapshotDatabase } from './UserDataDatabase'
import { LibraryDiscoverySnapshot, readDiscoveryData, readDiscoveryRows,
  readLibraryUpdateJobRow, readLibraryUpdateSummaryRow } from './LibraryUpdateReportRows'
import { UserRecordValues, writeUserRecords } from './UserKeyedRecords'
import { BusinessError } from '@kit.BasicServicesKit'
import { notificationManager } from '@kit.NotificationKit'
import type { Want, WantAgent } from '@kit.AbilityKit'
import {
  LibraryUpdateComicResult,
  LibraryUpdateProviderKind,
  LibraryUpdateProviderSummary,
  LibraryUpdateResultStatus,
  LibraryUpdateSummary,
  LibraryUpdateTotals,
  countLibraryUpdateNewChapters,
  isSuwayomiUpdateFailure,
  summarizeLibraryUpdateProviders,
} from './LibraryUpdateReport'
import {
  LibraryUpdateNotificationStatus,
  isLibraryUpdateNotificationDeliveryEnabled,
} from './LibraryUpdatePreferencesStore'
import {
  KOMA_BUNDLE_NAME,
  KOMA_LAUNCH_ROUTE_LIBRARY_UPDATES,
  KOMA_LAUNCH_ROUTE_PARAM,
} from '../common/Constants'
import { AppStrings } from '../i18n/AppStrings'

export const LIBRARY_UPDATE_RESULT_STORE_NAME: string = 'koma_library_update_results_v1'
export const LIBRARY_UPDATE_LATEST_RESULT_JSON_KEY: string = 'libraryUpdate.latestResultJson'
export const LIBRARY_UPDATE_LATEST_JOB_JSON_KEY: string = 'libraryUpdate.latestJobJson'
const LIBRARY_CHAPTER_UPDATES_KEY: string = 'libraryUpdate.chapterUpdatesJson'
const LIBRARY_CHAPTER_UPDATES_SEEN_KEY: string = 'libraryUpdate.chapterUpdatesSeenAt'
const updateFields = new MigratedPreferenceRecords(LIBRARY_UPDATE_RESULT_STORE_NAME, '', [LIBRARY_CHAPTER_UPDATES_KEY])
const updateArrayCodec = orderedPreferenceRecords(['comicId', 'chapterId'])
const chapterUpdateCodec: PreferenceRecordCodec = {
  decode: (value: LegacyPreferenceValue | undefined): UserRecordValues | undefined => updateArrayCodec.decode(value === '' ? '[]' : value),
  encode: updateArrayCodec.encode,
}
const chapterUpdateRecords = new MigratedPreferenceRecords(LIBRARY_UPDATE_RESULT_STORE_NAME, LIBRARY_CHAPTER_UPDATES_KEY, [], chapterUpdateCodec)

interface PendingChapterUpdates {
  directory: string
  epoch: number
  rows: Promise<LibraryDiscoverySnapshot>
}

let pendingUpdates: PendingChapterUpdates | undefined = undefined

/** @throws 读取或关闭失败时由入口重试实时库。 */
@Concurrent
async function readDiscoverySnapshot(context: common.UIAbilityContext, details: boolean): Promise<LibraryDiscoverySnapshot> {
  hiTraceMeter.startTrace('KomaChapterDiscoveries', 0)
  try {
    const store = await openUserDataSnapshotDatabase(context)
    try {
      return await readDiscoveryData(store, details)
    } finally {
      await store.close()
    }
  } finally {
    hiTraceMeter.finishTrace('KomaChapterDiscoveries', 0)
  }
}

/** @throws 迁移或实时重试失败时保留未加载状态。 */
async function loadDiscoveries(context: common.UIAbilityContext, details: boolean): Promise<LibraryDiscoverySnapshot> {
  const records = await chapterUpdateRecords.prepare(context)
  if (!records.collectionExists()) return { records: [] }
  try {
    return await taskpool.execute(readDiscoverySnapshot, context, details) as LibraryDiscoverySnapshot
  } catch (_error) {
    console.warn('[LibraryUpdates] step=discovery_snapshot_failed')
    return readDiscoveryRows(await openUserDataDatabase(context), true)
  }
}

export const LIBRARY_UPDATE_RESULT_MAX_MESSAGE_LENGTH: number = 512
export const LIBRARY_UPDATE_RESULT_MAX_SOURCE_KEY_LENGTH: number = 64

export type LibraryUpdateJobState = 'due' | 'running' | 'success' | 'failed' | 'backed-off'
export type LibraryUpdateSummaryOutcome = 'all-failed' | 'partial-failure' | 'no-eligible' | 'updated' | 'unchanged'

export function classifyLibraryUpdateSummary(summary: LibraryUpdateSummary): LibraryUpdateSummaryOutcome {
  const successfulCount = summary.updatedCount + summary.unchangedCount
  if (summary.failedCount > 0) {
    return successfulCount > 0 ? 'partial-failure' : 'all-failed'
  }
  if (successfulCount === 0) {
    return 'no-eligible'
  }
  return summary.updatedCount > 0 ? 'updated' : 'unchanged'
}

export interface PersistedLibraryUpdateResult {
  comicId: string
  providerKind: LibraryUpdateProviderKind
  sourceKey: string
  status: LibraryUpdateResultStatus
  previousChapterCount: number
  newChapterCount: number
  addedChapterCount?: number
  message: string
}

export interface PersistedLibraryUpdateProviderSummary {
  providerKind: LibraryUpdateProviderKind
  sourceKey: string
  totalCount: number
  updatedCount: number
  unchangedCount: number
  skippedCount: number
  failedCount: number
  newChapterCount: number
  failureCodes: string[]
}

export interface PersistedLibraryUpdateSummary {
  checkedAt: number
  totalCount: number
  updatedCount: number
  unchangedCount: number
  skippedCount: number
  failedCount: number
  providerSummaries: PersistedLibraryUpdateProviderSummary[]
  results: PersistedLibraryUpdateResult[]
}

export interface LibraryUpdateJobStatus {
  state: LibraryUpdateJobState
  updatedAt: number
}

export interface LibraryUpdateJobSnapshot extends LibraryUpdateJobStatus {
  startedAt?: number
  finishedAt?: number
  nextDueAt?: number
  failureCode?: string
  summary?: LibraryUpdateSummary
  providerSummaries: LibraryUpdateProviderSummary[]
}

export interface PersistedLibraryUpdateJobSnapshot {
  state: LibraryUpdateJobState
  updatedAt: number
  startedAt?: number
  finishedAt?: number
  nextDueAt?: number
  failureCode?: string
  summary?: PersistedLibraryUpdateSummary
  providerSummaries: PersistedLibraryUpdateProviderSummary[]
}

export interface LibraryUpdateNotificationSummary {
  checkedAt: number
  totalCount: number
  updatedCount: number
  newChapterCount: number
  failedCount: number
  failureCodes: string[]
  summaryText: string
  systemDispatchEnabled: boolean
}

export type LibraryUpdateNotificationDispatchCode =
  'delivered' |
    'disabled' |
    'not_needed' |
    'publish_failed'

export interface LibraryUpdateNotificationDispatchResult {
  delivered: boolean
  code: LibraryUpdateNotificationDispatchCode
}

export async function getLibraryUpdateNotificationStatus(): Promise<LibraryUpdateNotificationStatus> {
  if (!isLibraryUpdateNotificationDeliveryEnabled()) {
    return 'disabled'
  }
  try {
    return await notificationManager.isNotificationEnabled() ? 'enabled' : 'disabled'
  } catch (error) {
    const businessError = error as BusinessError
    DiagnosticLogger.warn('library_update_result_store', 'query_library_update_notification_status_failed', '[LibraryUpdateResultStore] step=query_library_update_notification_status_failed code=' + businessError.code)
    return 'unavailable'
  }
}

export async function requestLibraryUpdateNotificationPermission(context: common.UIAbilityContext): Promise<LibraryUpdateNotificationStatus> {
  if (await getLibraryUpdateNotificationStatus() === 'enabled') {
    return 'enabled'
  }
  try {
    await notificationManager.requestEnableNotification(context)
  } catch (error) {
    const businessError = error as BusinessError
    DiagnosticLogger.warn('library_update_result_store', 'request_library_update_notification_permission_failed', '[LibraryUpdateResultStore] step=request_library_update_notification_permission_failed code=' + businessError.code)
  }
  return getLibraryUpdateNotificationStatus()
}

let latestLibraryUpdateSummary: LibraryUpdateSummary | undefined = undefined
let latestLibraryUpdateJobSnapshot: LibraryUpdateJobSnapshot | undefined = undefined
let lastReportedTotals: LibraryUpdateTotals | undefined = undefined
let lastReportedJob: LibraryUpdateJobStatus | undefined = undefined

function clampString(value: string, maxLength: number): string {
  if (value.length <= maxLength) {
    return value
  }
  return value.substring(0, maxLength)
}

export function redactLibraryUpdateFailureCode(value: string | undefined): string {
  if (value === undefined) {
    return 'unknown'
  }
  // A saved report already carries these exact public codes. Only accept
  // fixed points of the redaction below, never an arbitrary raw message.
  if (isSuwayomiUpdateFailure(value) || value === 'timeout' || value === 'storage_error' || value === 'auth_error' ||
    value === 'network_error' || value === 'source_runtime_error' || value === 'unknown' ||
    value === 'all_failed' || value === 'partial_failure') {
    return value
  }
  const trimmed = value.trim().toLocaleLowerCase()
  if (trimmed.length === 0) {
    return 'unknown'
  }
  if (trimmed === 'all_failed' || trimmed === 'partial_failure') {
    return trimmed
  }
  if (/timeout|timed\s*out|deadline|etimedout/.test(trimmed)) {
    return 'timeout'
  }
  if (/storage|database|disk|quota|file|cache|path|directory|(^|\s)\/[^\s]+|(^|\s)[a-z]:[\\/]|enoent|eacces/.test(trimmed)) {
    return 'storage_error'
  }
  if (/auth|unauthori[sz]ed|forbidden|permission|login|credential|tok(?:en)?|api[_\s-]?key|secret|401|403/.test(trimmed)) {
    return 'auth_error'
  }
  if (/network|fetch|http|https|dns|socket|connection|econn|enotfound|eai_again|ssl|tls|remote/.test(trimmed)) {
    return 'network_error'
  }
  if (/source|runtime|wasm|provider|plugin|script|exception|unavailable/.test(trimmed)) {
    return 'source_runtime_error'
  }
  return clampString('unknown', 64)
}

function isNonNegativeFiniteNumber(value: number): boolean {
  return Number.isFinite(value) && value >= 0
}

function normalizeCount(value: number): number {
  if (!isNonNegativeFiniteNumber(value)) {
    return 0
  }
  return Math.floor(value)
}

function isValidCheckedAt(value: number): boolean {
  return Number.isFinite(value) && value > 0
}

function isValidStatus(value: string): boolean {
  return value === 'updated' ||
    value === 'unchanged' ||
    value === 'skipped' ||
    value === 'failed'
}

function isValidProviderKind(value: string): boolean {
  return value === 'source_runtime' ||
    value === 'local' ||
    value === 'komga' ||
    value === 'kavita' ||
    value === 'suwayomi' ||
    value === 'opds' ||
    value === 'webdav' ||
    value === 'private_library' ||
    value === 'unsupported'
}

function isValidJobState(value: string): boolean {
  return value === 'due' ||
    value === 'running' ||
    value === 'success' ||
    value === 'failed' ||
    value === 'backed-off'
}

function normalizeProviderKind(value: string | undefined): LibraryUpdateProviderKind {
  if (value !== undefined && isValidProviderKind(value)) {
    return value as LibraryUpdateProviderKind
  }
  return 'unsupported'
}

const validSourceKey = /^(source:[a-z0-9]+|local|komga|kavita|suwayomi|opds|webdav|private_library|unsupported)$/

function normalizeSourceKey(value: string | undefined): string {
  if (value === undefined) {
    return 'source:unknown'
  }
  if (validSourceKey.test(value)) return clampString(value, LIBRARY_UPDATE_RESULT_MAX_SOURCE_KEY_LENGTH)
  const trimmed = value.trim().toLocaleLowerCase()
  if (validSourceKey.test(trimmed)) {
    return clampString(trimmed, LIBRARY_UPDATE_RESULT_MAX_SOURCE_KEY_LENGTH)
  }
  return 'source:unknown'
}

function sanitizeLibraryUpdateResultMessage(status: LibraryUpdateResultStatus, message: string): string {
  return status === 'failed' ? redactLibraryUpdateFailureCode(message) : message
}

function cloneLibraryUpdateResult(result: LibraryUpdateComicResult): LibraryUpdateComicResult {
  return {
    comicId: result.comicId,
    providerKind: result.providerKind,
    sourceKey: result.sourceKey,
    status: result.status,
    previousChapterCount: result.previousChapterCount,
    newChapterCount: result.newChapterCount,
    addedChapterCount: result.addedChapterCount,
    message: sanitizeLibraryUpdateResultMessage(result.status, result.message),
  }
}

function persistLibraryUpdateResult(result: LibraryUpdateComicResult): PersistedLibraryUpdateResult {
  const message = sanitizeLibraryUpdateResultMessage(result.status, result.message)
  return {
    comicId: result.comicId,
    providerKind: normalizeProviderKind(result.providerKind),
    sourceKey: normalizeSourceKey(result.sourceKey),
    status: result.status,
    previousChapterCount: normalizeCount(result.previousChapterCount),
    newChapterCount: normalizeCount(result.newChapterCount),
    addedChapterCount: result.addedChapterCount !== undefined && isNonNegativeFiniteNumber(result.addedChapterCount)
      ? normalizeCount(result.addedChapterCount) : undefined,
    message: clampString(message, LIBRARY_UPDATE_RESULT_MAX_MESSAGE_LENGTH),
  }
}

function persistLibraryUpdateProviderSummary(summary: LibraryUpdateProviderSummary): PersistedLibraryUpdateProviderSummary {
  const failureCodes: string[] = []
  summary.failureCodes.forEach((code: string) => {
    const safeCode = redactLibraryUpdateFailureCode(code)
    if (!failureCodes.includes(safeCode)) {
      failureCodes.push(safeCode)
    }
  })
  return {
    providerKind: normalizeProviderKind(summary.providerKind),
    sourceKey: normalizeSourceKey(summary.sourceKey),
    totalCount: normalizeCount(summary.totalCount),
    updatedCount: normalizeCount(summary.updatedCount),
    unchangedCount: normalizeCount(summary.unchangedCount),
    skippedCount: normalizeCount(summary.skippedCount),
    failedCount: normalizeCount(summary.failedCount),
    newChapterCount: normalizeCount(summary.newChapterCount),
    failureCodes,
  }
}

export function createLibraryUpdateNotificationSummary(summary: LibraryUpdateSummary): LibraryUpdateNotificationSummary {
  const failureCodes: string[] = []
  summary.results.forEach((result: LibraryUpdateComicResult) => {
    if (result.status !== 'failed') {
      return
    }
    const code = redactLibraryUpdateFailureCode(result.message)
    if (!failureCodes.includes(code)) {
      failureCodes.push(code)
    }
  })
  const newChapterCount = countLibraryUpdateNewChapters(summary)
  const summaryText = AppStrings.format('library_update_summary_counts', newChapterCount, summary.updatedCount, summary.failedCount)
  return {
    checkedAt: summary.checkedAt,
    totalCount: summary.totalCount,
    updatedCount: summary.updatedCount,
    newChapterCount,
    failedCount: summary.failedCount,
    failureCodes,
    summaryText,
    systemDispatchEnabled: isLibraryUpdateNotificationDeliveryEnabled(),
  }
}

export function formatLibraryUpdateNotificationSummary(summary: LibraryUpdateSummary): string {
  // Failure codes belong to the saved diagnostic result, not notification copy.
  return createLibraryUpdateNotificationSummary(summary).summaryText
}

export async function publishLibraryUpdateNotification(summary: LibraryUpdateSummary): Promise<LibraryUpdateNotificationDispatchResult> {
  const notificationSummary = createLibraryUpdateNotificationSummary(summary)
  if (notificationSummary.newChapterCount <= 0 && notificationSummary.failedCount <= 0) {
    return { delivered: false, code: 'not_needed' }
  }
  const title = notificationSummary.failedCount > 0 && notificationSummary.newChapterCount <= 0
    ? AppStrings.get('library_update_notification_failed_title')
    : AppStrings.get('library_update_notification_title')
  return publishLibraryUpdateNotificationText(title, notificationSummary.summaryText, notificationSummary.checkedAt)
}

export async function publishLibraryUpdateFailureNotification(
  checkedAt: number,
  failureCode: string,
): Promise<LibraryUpdateNotificationDispatchResult> {
  return publishLibraryUpdateNotificationText(
    AppStrings.get('library_update_notification_failed_title'),
    AppStrings.get('library_updates_check_failed'),
    checkedAt,
  )
}

async function publishLibraryUpdateNotificationText(
  title: string,
  text: string,
  checkedAt: number,
): Promise<LibraryUpdateNotificationDispatchResult> {
  if (!isLibraryUpdateNotificationDeliveryEnabled()) {
    return { delivered: false, code: 'disabled' }
  }
  try {
    const enabled = await notificationManager.isNotificationEnabled()
    if (!enabled) {
      return { delivered: false, code: 'disabled' }
    }
    const request: notificationManager.NotificationRequest = {
      id: 3801,
      label: 'koma.library_update',
      appMessageId: `koma.library_update.${checkedAt}`,
      notificationSlotType: notificationManager.SlotType.CONTENT_INFORMATION,
      wantAgent: await createLibraryUpdateWantAgent(),
      tapDismissed: true,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: {
          title,
          text,
        },
      },
    }
    await notificationManager.publish(request)
    return { delivered: true, code: 'delivered' }
  } catch (error) {
    const businessError = error as BusinessError
    DiagnosticLogger.warn('library_update_result_store', 'publish_library_update_notification_failed', '[LibraryUpdateResultStore] step=publish_library_update_notification_failed code=' + businessError.code)
    return { delivered: false, code: 'publish_failed' }
  }
}

/** @throws 路由代理创建失败交由通知发布流程报告失败。 */
async function createLibraryUpdateWantAgent(): Promise<WantAgent> {
  const parameters: Record<string, Object> = {}
  parameters[KOMA_LAUNCH_ROUTE_PARAM] = KOMA_LAUNCH_ROUTE_LIBRARY_UPDATES
  const launchWant: Want = {
    bundleName: KOMA_BUNDLE_NAME,
    abilityName: 'EntryAbility',
    parameters,
  }
  return wantAgent.getWantAgent({
    wants: [launchWant],
    actionType: wantAgent.OperationType.START_ABILITY,
    requestCode: 3801,
    wantAgentFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG],
  })
}

export function persistLibraryUpdateSummary(summary: LibraryUpdateSummary): PersistedLibraryUpdateSummary {
  const results = summary.results
    .map((result: LibraryUpdateComicResult): PersistedLibraryUpdateResult => persistLibraryUpdateResult(result))
  const providerSummaries = (summary.providerSummaries.length > 0 ? summary.providerSummaries : summarizeLibraryUpdateProviders(summary.results))
    .map((providerSummary: LibraryUpdateProviderSummary): PersistedLibraryUpdateProviderSummary =>
      persistLibraryUpdateProviderSummary(providerSummary))
  return {
    checkedAt: isValidCheckedAt(summary.checkedAt) ? summary.checkedAt : Date.now(),
    totalCount: normalizeCount(summary.totalCount),
    updatedCount: normalizeCount(summary.updatedCount),
    unchangedCount: normalizeCount(summary.unchangedCount),
    skippedCount: normalizeCount(summary.skippedCount),
    failedCount: normalizeCount(summary.failedCount),
    providerSummaries,
    results,
  }
}

export function serializeLibraryUpdateSummary(summary: LibraryUpdateSummary): string {
  return JSON.stringify(persistLibraryUpdateSummary(summary))
}

function isRecord(value: Object | null): boolean {
  return value !== null && typeof value === 'object' && !Array.isArray(value)
}

function numberField(record: Record<string, Object>, key: string): number | undefined {
  const value = record[key]
  if (typeof value !== 'number') {
    return undefined
  }
  return value
}

function aggregateCountField(record: Record<string, Object>, key: string, fallback: number): number {
  const value = numberField(record, key)
  if (value === undefined || !isNonNegativeFiniteNumber(value)) {
    return fallback
  }
  return normalizeCount(value)
}

function stringField(record: Record<string, Object>, key: string): string | undefined {
  const value = record[key]
  if (typeof value !== 'string') {
    return undefined
  }
  return value
}

function hydrateLibraryUpdateResult(value: Object): LibraryUpdateComicResult | undefined {
  if (!isRecord(value)) {
    return undefined
  }
  const record = value as Record<string, Object>
  const comicId = stringField(record, 'comicId')
  const providerKind = stringField(record, 'providerKind')
  const sourceKey = stringField(record, 'sourceKey')
  const status = stringField(record, 'status')
  const previousChapterCount = numberField(record, 'previousChapterCount')
  const newChapterCount = numberField(record, 'newChapterCount')
  const addedChapterCount = numberField(record, 'addedChapterCount')
  const message = stringField(record, 'message')
  if (comicId === undefined ||
    status === undefined ||
    previousChapterCount === undefined ||
    newChapterCount === undefined ||
    message === undefined) {
    return undefined
  }
  if (!isValidStatus(status) ||
    !isNonNegativeFiniteNumber(previousChapterCount) ||
    !isNonNegativeFiniteNumber(newChapterCount)) {
    return undefined
  }
  const safeStatus = status as LibraryUpdateResultStatus
  return {
    comicId,
    providerKind: normalizeProviderKind(providerKind),
    sourceKey: normalizeSourceKey(sourceKey),
    status: safeStatus,
    previousChapterCount: normalizeCount(previousChapterCount),
    newChapterCount: normalizeCount(newChapterCount),
    addedChapterCount: addedChapterCount !== undefined && isNonNegativeFiniteNumber(addedChapterCount)
      ? normalizeCount(addedChapterCount) : undefined,
    message: clampString(sanitizeLibraryUpdateResultMessage(safeStatus, message), LIBRARY_UPDATE_RESULT_MAX_MESSAGE_LENGTH),
  }
}

function hydrateLibraryUpdateProviderSummary(value: Object): LibraryUpdateProviderSummary | undefined {
  if (!isRecord(value)) {
    return undefined
  }
  const record = value as Record<string, Object>
  const providerKind = stringField(record, 'providerKind')
  const sourceKey = stringField(record, 'sourceKey')
  const totalCount = numberField(record, 'totalCount')
  const updatedCount = numberField(record, 'updatedCount')
  const unchangedCount = numberField(record, 'unchangedCount')
  const skippedCount = numberField(record, 'skippedCount')
  const failedCount = numberField(record, 'failedCount')
  const newChapterCount = numberField(record, 'newChapterCount')
  const rawFailureCodesObject = record['failureCodes']
  if (totalCount === undefined ||
    updatedCount === undefined ||
    unchangedCount === undefined ||
    skippedCount === undefined ||
    failedCount === undefined ||
    newChapterCount === undefined ||
    !Array.isArray(rawFailureCodesObject)) {
    return undefined
  }
  const failureCodes: string[] = []
  const rawFailureCodes = rawFailureCodesObject as Object[]
  rawFailureCodes.forEach((rawCode: Object) => {
    if (typeof rawCode !== 'string') {
      return
    }
    const code = redactLibraryUpdateFailureCode(rawCode)
    if (!failureCodes.includes(code)) {
      failureCodes.push(code)
    }
  })
  return {
    providerKind: normalizeProviderKind(providerKind),
    sourceKey: normalizeSourceKey(sourceKey),
    totalCount: normalizeCount(totalCount),
    updatedCount: normalizeCount(updatedCount),
    unchangedCount: normalizeCount(unchangedCount),
    skippedCount: normalizeCount(skippedCount),
    failedCount: normalizeCount(failedCount),
    newChapterCount: normalizeCount(newChapterCount),
    failureCodes,
  }
}

export function hydrateLibraryUpdateSummaryFromJson(jsonText: string): LibraryUpdateSummary | undefined {
  try {
    return hydrateLibraryUpdateSummaryObject(JSON.parse(jsonText) as Object)
  } catch (_error) {
    return undefined
  }
}

export function hydrateLibraryUpdateSummaryObject(parsed: Object): LibraryUpdateSummary | undefined {
  try {
    if (!isRecord(parsed)) {
      return undefined
    }
    const record = parsed as Record<string, Object>
    const checkedAt = numberField(record, 'checkedAt')
    if (checkedAt === undefined || !isValidCheckedAt(checkedAt)) {
      return undefined
    }
    const rawResultsObject = record['results']
    if (!Array.isArray(rawResultsObject)) {
      return undefined
    }
    const rawResults = rawResultsObject as Object[]
    const results: LibraryUpdateComicResult[] = []
    let resultUpdatedCount = 0
    let resultUnchangedCount = 0
    let resultSkippedCount = 0
    let resultFailedCount = 0
    for (const item of rawResults) {
      const result = hydrateLibraryUpdateResult(item)
      if (result === undefined) {
        return undefined
      }
      results.push(result)
      if (result.status === 'updated') resultUpdatedCount++
      else if (result.status === 'unchanged') resultUnchangedCount++
      else if (result.status === 'skipped') resultSkippedCount++
      else if (result.status === 'failed') resultFailedCount++
    }
    let providerSummaries: LibraryUpdateProviderSummary[] = []
    const rawProviderSummariesObject = record['providerSummaries']
    if (Array.isArray(rawProviderSummariesObject)) {
      for (const item of rawProviderSummariesObject as Object[]) {
        const providerSummary = hydrateLibraryUpdateProviderSummary(item)
        if (providerSummary === undefined) {
          return undefined
        }
        providerSummaries.push(providerSummary)
      }
    } else {
      // Only legacy reports without provider totals need to regroup every work.
      providerSummaries = summarizeLibraryUpdateProviders(results)
    }
    const resultTotalCount = results.length
    return {
      checkedAt,
      totalCount: aggregateCountField(record, 'totalCount', resultTotalCount),
      updatedCount: aggregateCountField(record, 'updatedCount', resultUpdatedCount),
      unchangedCount: aggregateCountField(record, 'unchangedCount', resultUnchangedCount),
      skippedCount: aggregateCountField(record, 'skippedCount', resultSkippedCount),
      failedCount: aggregateCountField(record, 'failedCount', resultFailedCount),
      providerSummaries,
      results,
    }
  } catch (_error) {
    return undefined
  }
}

function cloneProviderSummaries(providers: LibraryUpdateProviderSummary[]): LibraryUpdateProviderSummary[] {
  return providers.map((providerSummary: LibraryUpdateProviderSummary): LibraryUpdateProviderSummary => {
    return {
      providerKind: providerSummary.providerKind,
      sourceKey: providerSummary.sourceKey,
      totalCount: providerSummary.totalCount,
      updatedCount: providerSummary.updatedCount,
      unchangedCount: providerSummary.unchangedCount,
      skippedCount: providerSummary.skippedCount,
      failedCount: providerSummary.failedCount,
      newChapterCount: providerSummary.newChapterCount,
      failureCodes: providerSummary.failureCodes.map((code: string): string => redactLibraryUpdateFailureCode(code)),
    }
  })
}

export function cloneLibraryUpdateSummary(summary: LibraryUpdateSummary): LibraryUpdateSummary {
  return {
    checkedAt: summary.checkedAt,
    totalCount: summary.totalCount,
    updatedCount: summary.updatedCount,
    unchangedCount: summary.unchangedCount,
    skippedCount: summary.skippedCount,
    failedCount: summary.failedCount,
    providerSummaries: cloneProviderSummaries(summary.providerSummaries),
    results: summary.results.map((result: LibraryUpdateComicResult): LibraryUpdateComicResult => cloneLibraryUpdateResult(result)),
  }
}

export function createLibraryUpdateJobSnapshot(
  state: LibraryUpdateJobState,
  updatedAt: number,
  summary?: LibraryUpdateSummary,
  failureCode?: string,
  nextDueAt?: number,
  startedAt?: number,
): LibraryUpdateJobSnapshot {
  const snapshot: LibraryUpdateJobSnapshot = {
    state,
    updatedAt: isValidCheckedAt(updatedAt) ? updatedAt : Date.now(),
    providerSummaries: summary === undefined ? [] : cloneProviderSummaries(summary.providerSummaries),
  }
  if (startedAt !== undefined && isValidCheckedAt(startedAt)) {
    snapshot.startedAt = startedAt
  }
  if (summary !== undefined) {
    snapshot.finishedAt = summary.checkedAt
    snapshot.summary = cloneLibraryUpdateSummary(summary)
  }
  if (failureCode !== undefined) {
    snapshot.failureCode = redactLibraryUpdateFailureCode(failureCode)
  }
  if (nextDueAt !== undefined && nextDueAt >= 0) {
    snapshot.nextDueAt = normalizeCount(nextDueAt)
  }
  return snapshot
}

export function completedLibraryUpdateJobSnapshot(
  summary: LibraryUpdateSummary,
  startedAt?: number,
  nextDueAt?: number,
): LibraryUpdateJobSnapshot {
  const outcome = classifyLibraryUpdateSummary(summary)
  let state: LibraryUpdateJobState = 'success'
  let failureCode: string | undefined = undefined
  if (outcome === 'all-failed') {
    state = nextDueAt !== undefined && nextDueAt > summary.checkedAt ? 'backed-off' : 'failed'
    failureCode = 'all_failed'
  } else if (outcome === 'partial-failure') {
    state = 'failed'
    failureCode = 'partial_failure'
  }
  return createLibraryUpdateJobSnapshot(state, summary.checkedAt, summary, failureCode, nextDueAt, startedAt)
}

export function persistLibraryUpdateJobSnapshot(snapshot: LibraryUpdateJobSnapshot): PersistedLibraryUpdateJobSnapshot {
  const persisted: PersistedLibraryUpdateJobSnapshot = {
    state: snapshot.state,
    updatedAt: isValidCheckedAt(snapshot.updatedAt) ? snapshot.updatedAt : Date.now(),
    providerSummaries: snapshot.providerSummaries
      .map((providerSummary: LibraryUpdateProviderSummary): PersistedLibraryUpdateProviderSummary =>
        persistLibraryUpdateProviderSummary(providerSummary)),
  }
  if (snapshot.startedAt !== undefined && isValidCheckedAt(snapshot.startedAt)) {
    persisted.startedAt = snapshot.startedAt
  }
  if (snapshot.finishedAt !== undefined && isValidCheckedAt(snapshot.finishedAt)) {
    persisted.finishedAt = snapshot.finishedAt
  }
  if (snapshot.nextDueAt !== undefined && snapshot.nextDueAt >= 0) {
    persisted.nextDueAt = normalizeCount(snapshot.nextDueAt)
  }
  if (snapshot.failureCode !== undefined) {
    persisted.failureCode = redactLibraryUpdateFailureCode(snapshot.failureCode)
  }
  if (snapshot.summary !== undefined) {
    persisted.summary = persistLibraryUpdateSummary(snapshot.summary)
  }
  return persisted
}

export function serializeLibraryUpdateJobSnapshot(snapshot: LibraryUpdateJobSnapshot): string {
  return JSON.stringify(persistLibraryUpdateJobSnapshot(snapshot))
}

export function hydrateLibraryUpdateJobSnapshotFromJson(jsonText: string): LibraryUpdateJobSnapshot | undefined {
  try {
    return hydrateLibraryUpdateJobSnapshotObject(JSON.parse(jsonText) as Object)
  } catch (_error) {
    return undefined
  }
}

export function hydrateLibraryUpdateJobSnapshotObject(parsed: Object): LibraryUpdateJobSnapshot | undefined {
  try {
    if (!isRecord(parsed)) {
      return undefined
    }
    const record = parsed as Record<string, Object>
    const state = stringField(record, 'state')
    const updatedAt = numberField(record, 'updatedAt')
    if (state === undefined || !isValidJobState(state) || updatedAt === undefined || !isValidCheckedAt(updatedAt)) {
      return undefined
    }
    const rawProviderSummariesObject = record['providerSummaries']
    if (!Array.isArray(rawProviderSummariesObject)) {
      return undefined
    }
    const providerSummaries: LibraryUpdateProviderSummary[] = []
    for (const item of rawProviderSummariesObject as Object[]) {
      const providerSummary = hydrateLibraryUpdateProviderSummary(item)
      if (providerSummary === undefined) {
        return undefined
      }
      providerSummaries.push(providerSummary)
    }
    const snapshot: LibraryUpdateJobSnapshot = {
      state: state as LibraryUpdateJobState,
      updatedAt,
      providerSummaries,
    }
    const startedAt = numberField(record, 'startedAt')
    if (startedAt !== undefined && isValidCheckedAt(startedAt)) {
      snapshot.startedAt = startedAt
    }
    const finishedAt = numberField(record, 'finishedAt')
    if (finishedAt !== undefined && isValidCheckedAt(finishedAt)) {
      snapshot.finishedAt = finishedAt
    }
    const nextDueAt = numberField(record, 'nextDueAt')
    if (nextDueAt !== undefined && nextDueAt >= 0) {
      snapshot.nextDueAt = normalizeCount(nextDueAt)
    }
    const failureCode = stringField(record, 'failureCode')
    if (failureCode !== undefined) {
      snapshot.failureCode = redactLibraryUpdateFailureCode(failureCode)
    }
    const summaryObject = record['summary']
    if (summaryObject !== undefined && summaryObject !== null && isRecord(summaryObject as Object | null)) {
      const summary = hydrateLibraryUpdateSummaryObject(summaryObject as Object)
      if (summary === undefined) {
        return undefined
      }
      snapshot.summary = summary
    }
    return snapshot
  } catch (_error) {
    return undefined
  }
}

// The update page can still need the full report when its write failed.
// A settings read must never replace that report with partial details.
export function setLatestLibraryUpdateSummary(summary: LibraryUpdateSummary): void {
  latestLibraryUpdateSummary = cloneLibraryUpdateSummary(summary)
  lastReportedTotals = libraryUpdateTotals(summary)
}

export function clearLatestLibraryUpdateSummary(): void {
  latestLibraryUpdateSummary = undefined
  lastReportedTotals = undefined
}

export function getLatestLibraryUpdateSummary(): LibraryUpdateSummary | undefined {
  if (latestLibraryUpdateSummary === undefined) {
    return undefined
  }
  return cloneLibraryUpdateSummary(latestLibraryUpdateSummary)
}

export function setLatestLibraryUpdateJobSnapshot(snapshot: LibraryUpdateJobSnapshot): void {
  latestLibraryUpdateJobSnapshot = createLibraryUpdateJobSnapshot(
    snapshot.state,
    snapshot.updatedAt,
    snapshot.summary,
    snapshot.failureCode,
    snapshot.nextDueAt,
    snapshot.startedAt,
  )
  lastReportedJob = { state: snapshot.state, updatedAt: latestLibraryUpdateJobSnapshot.updatedAt }
}

export function getLatestLibraryUpdateJobSnapshot(): LibraryUpdateJobSnapshot | undefined {
  if (latestLibraryUpdateJobSnapshot === undefined) {
    return undefined
  }
  return createLibraryUpdateJobSnapshot(
    latestLibraryUpdateJobSnapshot.state,
    latestLibraryUpdateJobSnapshot.updatedAt,
    latestLibraryUpdateJobSnapshot.summary,
    latestLibraryUpdateJobSnapshot.failureCode,
    latestLibraryUpdateJobSnapshot.nextDueAt,
    latestLibraryUpdateJobSnapshot.startedAt,
  )
}

// Settings only shows the last valid check time. Keep the counters and job
// state independent of the full report so a status notification never copies
// all works. Details and failure reasons still come from the result store.
export function libraryUpdateTotals(summary: LibraryUpdateTotals): LibraryUpdateTotals {
  return {
    checkedAt: summary.checkedAt,
    totalCount: summary.totalCount,
    updatedCount: summary.updatedCount,
    unchangedCount: summary.unchangedCount,
    skippedCount: summary.skippedCount,
    failedCount: summary.failedCount,
  }
}

export function getLibraryUpdateTotals(): LibraryUpdateTotals | undefined {
  return lastReportedTotals === undefined ? undefined : libraryUpdateTotals(lastReportedTotals)
}

export function getLibraryUpdateJobStatus(): LibraryUpdateJobStatus | undefined {
  const job = lastReportedJob
  if (job === undefined) return undefined
  return { state: job.state, updatedAt: job.updatedAt }
}

export function mergeLibraryUpdateStatus(job?: LibraryUpdateJobStatus, totals?: LibraryUpdateTotals): void {
  if (job !== undefined && (lastReportedJob === undefined || job.updatedAt > lastReportedJob.updatedAt)) {
    lastReportedJob = { state: job.state, updatedAt: job.updatedAt }
  }
  if (totals !== undefined && (lastReportedTotals === undefined || totals.checkedAt > lastReportedTotals.checkedAt)) {
    lastReportedTotals = libraryUpdateTotals(totals)
  }
}

// 新报告保存策略键。旧报告已将跳过原因翻译成当时的界面语言，切换语言后仍需识别。
const expectedSkipReasons = new Set<string>([
  'library_update_skip_manual_only', 'library_update_skip_category', 'library_update_skip_automatic_policy',
  'automation_skip_completed', 'automation_skip_not_due', 'automation_skip_not_started',
  'automation_skip_unread', 'library_update_skip_local_unsupported', 'library_update_no_new_chapters',
  'source_disabled', 'source_runtime_error',
  'Manual checks only', 'Outside the update scope', 'Skipped by automatic update rules', 'Completed', 'Before expected update date', 'Not started', 'Has unread chapters', 'Remote update unavailable for local imports',
  'No new chapters',
  '手動確認のみ', '更新対象外', '自動更新ルールによりスキップ', '完了', '予定された更新日以前', '開始していません', '未読の章があります', 'ローカルインポートでは遠隔更新が利用できません',
  '新しい話はありません',
  '수동 확인만', '업데이트 범위 밖', '자동 업데이트 정책으로 건너뛰었습니다', '완료됨', '예상 업데이트 날짜 전', '시작되지 않음', '미독해된 챕터가 있는 것', '로컬로 가져온 작품은 원격 업데이트를 지원하지 않습니다', '새로운 챕터가 없습니다',
  '仅手动检查', '不在更新范围内', '已按自动更新规则跳过', '已完结', '未到预计更新日期', '尚未开读', '还有未读章节', '本地导入暂不支持远程更新', '没有新章节',
  '僅手動檢查', '不在更新範圍內', '已按自動更新規則跳過', '已完結', '未到預計更新日期', '尚未開讀', '還有未讀章節', '本地導入暫不支持遠程更新', '沒有新章節',
])

function needsSkipNotice(row: LibraryUpdateComicResult): boolean {
  // 旧版禁用书源经错误脱敏后写成 source_runtime_error，仅在 skipped 状态下忽略。
  return row.status === 'skipped' && row.providerKind !== 'local' && !expectedSkipReasons.has(row.message)
}

const FAILURE_DISMISSED = 'libraryUpdate.failureDismissedAt'
const SKIP_DISMISSED = 'libraryUpdate.skipDismissedAt'

export interface LibraryUpdateFailureDetails {
  reportAt?: number
  results: LibraryUpdateComicResult[]
  skipped?: LibraryUpdateComicResult[]
  checkFailureCode?: string
}

// A notice is not a persistable summary. Its rows can omit every successful
// result, but only after the entire saved report (including providers) passed
// the ordinary hydration checks. Keep job and report clocks independent.
interface NoticeReport {
  checkedAt: number
  failedCount: number
  rows: LibraryUpdateComicResult[]
}

interface NoticeJob extends LibraryUpdateJobStatus {
  failureCode?: string
  summary?: NoticeReport
}

export interface SavedNotices {
  job?: NoticeJob
  standalone?: NoticeReport
  chunks?: string[]
}

function noticeReport(summary?: LibraryUpdateSummary): NoticeReport | undefined {
  if (summary === undefined) return undefined
  return { checkedAt: summary.checkedAt, failedCount: summary.failedCount, rows: summary.results }
}

function noticeJob(job?: LibraryUpdateJobSnapshot): NoticeJob | undefined {
  if (job === undefined) return undefined
  return { state: job.state, updatedAt: job.updatedAt, failureCode: job.failureCode, summary: noticeReport(job.summary) }
}

/** @throws 打开、查询或关闭失败时由入口回退至实时库。 */
export async function readSavedNotices(context: common.UIAbilityContext): Promise<SavedNotices> {
  const database = await openUserDataSnapshotDatabase(context)
  try {
    const jobRow = readLibraryUpdateJobRow(database)
    const job = jobRow === undefined ? undefined : noticeJob(hydrateLibraryUpdateJobSnapshotObject(jobRow))
    const saved: SavedNotices = { job }
    if (job?.summary === undefined) {
      const row = readLibraryUpdateSummaryRow(database)
      if (row !== undefined) saved.standalone = noticeReport(hydrateLibraryUpdateSummaryObject(row))
    }
    const report = job?.summary ?? saved.standalone
    if (report !== undefined) {
      report.rows = report.rows.filter((row: LibraryUpdateComicResult): boolean =>
        row.status === 'failed' || needsSkipNotice(row))
      // If every provider failed, the notices themselves can be as large
      // as the report. Avoid materializing thousands of objects in one
      // taskpool callback. Small reports take the direct path.
      if (report.rows.length > 256) {
        saved.chunks = []
        for (let i = 0; i < report.rows.length; i += 128) {
          saved.chunks.push(JSON.stringify(report.rows.slice(i, i + 128)))
        }
        report.rows = []
      }
    }
    return saved
  } finally {
    await database.close()
  }
}

/** @throws 传输内容异常时丢弃这次快照，改读实时库。 */
async function unpackSavedNotices(saved: SavedNotices): Promise<void> {
  const report = saved.job?.summary ?? saved.standalone
  if (report === undefined || saved.chunks === undefined) return
  let started = Date.now()
  for (const chunk of saved.chunks) {
    if (Date.now() - started >= 2) {
      await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 0) })
      started = Date.now()
    }
    const rows = JSON.parse(chunk) as LibraryUpdateComicResult[]
    for (const row of rows) {
      // JSON omits an unset count; the ordinary loader exposes it as undefined.
      if (row.addedChapterCount === undefined) row.addedChapterCount = undefined
      report.rows.push(row)
    }
  }
  saved.chunks = undefined
}

export function libraryUpdateFailureDetails(
  summary?: LibraryUpdateSummary,
  job?: LibraryUpdateJobSnapshot,
): LibraryUpdateFailureDetails {
  return resolveFailureDetails(noticeReport(summary), noticeJob(job))
}

function resolveFailureDetails(summary?: NoticeReport, job?: NoticeJob): LibraryUpdateFailureDetails {
  const jobSummary = job?.summary
  const latest = jobSummary !== undefined && (summary === undefined || jobSummary.checkedAt >= summary.checkedAt)
    ? jobSummary : summary
  if (job !== undefined && job.updatedAt > (latest?.checkedAt ?? 0)) {
    // A check can fail before it produces any per-work results.
    if (job.state === 'failed' || job.state === 'backed-off') {
      return { results: [], checkFailureCode: job.failureCode ?? 'unknown' }
    }
    if (job.state === 'success') return { results: [] }
  }
  const results = latest?.rows.filter((row: LibraryUpdateComicResult): boolean => row.status === 'failed') ?? []
  const skipped = latest?.rows.filter(needsSkipNotice) ?? []
  const details: LibraryUpdateFailureDetails = {
    results, checkFailureCode: results.length === 0 && (latest?.failedCount ?? 0) > 0 ? 'unknown' : undefined,
  }
  if (skipped.length > 0) details.skipped = skipped
  return details
}

export class LibraryUpdateResultStore {
  private context: common.UIAbilityContext

  constructor(context: common.UIAbilityContext) {
    this.context = context
  }

  async prepareStorage(): Promise<void> {
    await Promise.all([updateFields.prepare(this.context), chapterUpdateRecords.prepare(this.context)])
  }

  /** @throws 报告迁移失败时保留原状态并允许下次重试。 */
  async prepareReports(): Promise<void> {
    await updateFields.prepare(this.context)
  }

  async load(): Promise<LibraryUpdateSummary | undefined> {
    try {
      const fields = await updateFields.prepare(this.context)
      const direct = typeof fields.readStructuredReport === 'function' ?
        fields.readStructuredReport(LIBRARY_UPDATE_LATEST_RESULT_JSON_KEY) : undefined
      if (direct !== undefined) return hydrateLibraryUpdateSummaryObject(direct)
      const value = fields.get(LIBRARY_UPDATE_LATEST_RESULT_JSON_KEY)
      return value === undefined ? undefined : hydrateLibraryUpdateSummaryFromJson(JSON.parse(value) as string)
    } catch (_error) {
      return undefined
    }
  }

  /** @throws 清除标记读取失败时交由更新页处理。 */
  async loadFailureDetails(read: (context: common.UIAbilityContext) => Promise<SavedNotices>):
    Promise<LibraryUpdateFailureDetails> {
    const fields = await updateFields.prepare(this.context)
    let saved: SavedNotices
    try {
      saved = await read(this.context)
      if (saved.chunks !== undefined) await unpackSavedNotices(saved)
    } catch (_error) {
      console.warn('[LibraryUpdates] step=notice_snapshot_failed')
      const liveJob = noticeJob(await this.loadJobSnapshot())
      saved = { job: liveJob, standalone: liveJob?.summary === undefined ? noticeReport(await this.load()) : undefined }
    }
    // A newer run can finish during the read. Prefer live values on equal
    // timestamps, then prefer the chosen job's report on a report-clock tie.
    const savedJob = saved.job
    const savedSummary = savedJob?.summary ?? saved.standalone
    const cachedJob = noticeJob(latestLibraryUpdateJobSnapshot)
    const cachedSummary = noticeReport(latestLibraryUpdateSummary)
    const job = cachedJob !== undefined && cachedJob.updatedAt >= (savedJob?.updatedAt ?? 0) ? cachedJob : savedJob
    const summary = cachedSummary !== undefined && cachedSummary.checkedAt >= (savedSummary?.checkedAt ?? 0)
      ? cachedSummary : savedSummary
    const details = resolveFailureDetails(summary, job)
    // 运行中的任务仍显示上次报告，只有整次检查失败才用任务时间。
    const checkedAt = Math.max(summary?.checkedAt ?? 0, job?.summary?.checkedAt ?? 0)
    details.reportAt = job !== undefined && (job.state === 'failed' || job.state === 'backed-off')
      ? Math.max(checkedAt, job.updatedAt) : checkedAt
    if (details.reportAt === Number(fields.get(FAILURE_DISMISSED))) {
      details.results = []
      details.checkFailureCode = undefined
    }
    if (details.reportAt === Number(fields.get(SKIP_DISMISSED))) details.skipped = undefined
    return details
  }

  /** 仅清除打开明细时的那次提醒。检查记录和新章节独立保留。
   * @throws 偏好写入失败时由明细页提示重试。 */
  async dismissNotice(reportAt: number, skipped: boolean): Promise<void> {
    const fields = await updateFields.prepare(this.context)
    fields.put(skipped ? SKIP_DISMISSED : FAILURE_DISMISSED, String(reportAt))
  }

  /** @throws 历史读取失败后允许下一次刷新重试。 */
  private async prepareDiscoveries(details: boolean): Promise<void> {
    if (cachedLibraryChapterUpdates() !== undefined || (!details && cachedLibraryChapterUpdateTimes() !== undefined)) return
    const epoch = libraryChapterUpdatesEpoch()
    // The badge and shelf start together. Share a single read, but never
    // join a previous restore epoch or let it retire a newer in-flight read.
    const directory = this.context.filesDir
    if (pendingUpdates === undefined || pendingUpdates.epoch !== epoch || pendingUpdates.directory !== directory) {
      pendingUpdates = { directory, epoch, rows: loadDiscoveries(this.context, details) }
    }
    const pending = pendingUpdates
    try {
      const received = await pending.rows
      if (epoch !== libraryChapterUpdatesEpoch()) return this.prepareDiscoveries(details)
      if (received.records !== undefined) {
        if (cachedLibraryChapterUpdates() === undefined) setCachedLibraryChapterUpdates(received.records, received.orderedUnique)
      } else if (received.times !== undefined) {
        cacheLibraryChapterUpdateTimes(received.times, received.preview)
      } else {
        throw new Error('library_updates_incomplete')
      }
    } finally {
      if (pendingUpdates === pending) pendingUpdates = undefined
    }
    // An early tap can join the shelf's smaller request. Start the detailed
    // read only after retiring that request, so concurrent page loads share it.
    if (details && cachedLibraryChapterUpdates() === undefined) return this.prepareDiscoveries(true)
  }

  /** @throws 无法确认排序或红点时保留书架原状态。 */
  async loadChapterUpdateTimes(): Promise<Map<string, number>> {
    await this.prepareDiscoveries(false)
    const times = cachedLibraryChapterUpdateTimes()
    return times ?? this.loadChapterUpdateTimes()
  }

  /** @throws 只有明细成功读回，才允许更新页结束加载及确认已看。 */
  async loadChapterUpdates(): Promise<LibraryChapterUpdate[]> {
    await this.prepareDiscoveries(true)
    const updates = cachedLibraryChapterUpdates()
    return updates ?? this.loadChapterUpdates()
  }

  /** @throws 未读状态读取失败交给调用方处理，不把失败当成已读。 */
  async hasUnseenChapterUpdates(): Promise<boolean> {
    const times = await this.loadChapterUpdateTimes()
    const seen = Number((await updateFields.prepare(this.context)).get(LIBRARY_CHAPTER_UPDATES_SEEN_KEY) ?? '0')
    for (const time of times.values()) {
      if (time > seen) return true
    }
    return false
  }

  /** @throws 已读状态读取或写入失败时不报告成功。 */
  async markChapterUpdatesSeen(): Promise<void> {
    const updates = await this.loadChapterUpdates()
    const latest = updates.reduce((time: number, update: LibraryChapterUpdate): number =>
      Math.max(time, update.discoveredAt), 0)
    const store = await updateFields.prepare(this.context)
    const seen = Number(store.get(LIBRARY_CHAPTER_UPDATES_SEEN_KEY) ?? '0')
    if (latest <= seen) return
    store.put(LIBRARY_CHAPTER_UPDATES_SEEN_KEY, String(latest))
  }

  /** @throws 汇总与章节记录事务失败时回滚并向更新协调流程报告。 */
  async save(summary: LibraryUpdateSummary, snapshot?: LibraryUpdateJobSnapshot,
    chapterUpdates: LibraryChapterUpdate[] = []): Promise<void> {
    const database = await openUserDataDatabase(this.context)
    const fields = await updateFields.prepare(this.context)
    const chapters = chapterUpdates.length === 0 ? undefined : await chapterUpdateRecords.prepare(this.context)
    const updates = mergeLibraryChapterUpdates([], chapterUpdates)
    let inserted: LibraryChapterUpdate[] = []
    writeUserRecords(database, (): void => {
      if (chapters !== undefined) inserted = chapters.prependChapterDiscoveries(updates)
      if (typeof fields.writeStructuredReportInTransaction === 'function') {
        fields.writeStructuredReportInTransaction(LIBRARY_UPDATE_LATEST_RESULT_JSON_KEY, persistLibraryUpdateSummary(summary))
        fields.writeStructuredReportInTransaction(LIBRARY_UPDATE_LATEST_JOB_JSON_KEY,
          persistLibraryUpdateJobSnapshot(snapshot ?? completedLibraryUpdateJobSnapshot(summary)))
      } else {
        fields.putInTransaction(LIBRARY_UPDATE_LATEST_RESULT_JSON_KEY, JSON.stringify(serializeLibraryUpdateSummary(summary)))
        fields.putInTransaction(LIBRARY_UPDATE_LATEST_JOB_JSON_KEY,
          JSON.stringify(serializeLibraryUpdateJobSnapshot(snapshot ?? completedLibraryUpdateJobSnapshot(summary))))
      }
    })
    if (inserted.length > 0) publishInsertedChapterUpdates(inserted)
  }

  async loadJobSnapshot(): Promise<LibraryUpdateJobSnapshot | undefined> {
    try {
      const fields = await updateFields.prepare(this.context)
      const direct = typeof fields.readStructuredReport === 'function' ?
        fields.readStructuredReport(LIBRARY_UPDATE_LATEST_JOB_JSON_KEY) : undefined
      if (direct !== undefined) return hydrateLibraryUpdateJobSnapshotObject(direct)
      const value = fields.get(LIBRARY_UPDATE_LATEST_JOB_JSON_KEY)
      return value === undefined ? undefined : hydrateLibraryUpdateJobSnapshotFromJson(JSON.parse(value) as string)
    } catch (_error) {
      return undefined
    }
  }

  /** @throws 任务快照事务失败时交由协调流程标记持久化失败。 */
  async saveJobSnapshot(snapshot: LibraryUpdateJobSnapshot): Promise<void> {
    const database = await openUserDataDatabase(this.context)
    const store = await updateFields.prepare(this.context)
    writeUserRecords(database, (): void => {
      if (typeof store.writeStructuredReportInTransaction === 'function') {
        if (snapshot.summary !== undefined && snapshot.summary.checkedAt === snapshot.updatedAt) {
          store.writeStructuredReportInTransaction(LIBRARY_UPDATE_LATEST_RESULT_JSON_KEY, persistLibraryUpdateSummary(snapshot.summary))
        } else if (snapshot.state === 'failed' || snapshot.state === 'backed-off') {
          store.writeStructuredReportInTransaction(LIBRARY_UPDATE_LATEST_RESULT_JSON_KEY, undefined)
        }
        store.writeStructuredReportInTransaction(LIBRARY_UPDATE_LATEST_JOB_JSON_KEY, persistLibraryUpdateJobSnapshot(snapshot))
      } else {
        if (snapshot.summary !== undefined && snapshot.summary.checkedAt === snapshot.updatedAt) {
          store.putInTransaction(LIBRARY_UPDATE_LATEST_RESULT_JSON_KEY, JSON.stringify(serializeLibraryUpdateSummary(snapshot.summary)))
        } else if (snapshot.state === 'failed' || snapshot.state === 'backed-off') {
          store.putInTransaction(LIBRARY_UPDATE_LATEST_RESULT_JSON_KEY, undefined)
        }
        store.putInTransaction(LIBRARY_UPDATE_LATEST_JOB_JSON_KEY, JSON.stringify(serializeLibraryUpdateJobSnapshot(snapshot)))
      }
    })
  }

  /** @throws 清除事务失败时不清空内存中的章节更新缓存。 */
  async clear(): Promise<void> {
    const database = await openUserDataDatabase(this.context)
    const fields = await updateFields.prepare(this.context)
    const chapters = await chapterUpdateRecords.prepare(this.context)
    writeUserRecords(database, (): void => {
      chapters.replaceInTransaction(undefined)
      fields.putInTransaction(FAILURE_DISMISSED, undefined)
      fields.putInTransaction(SKIP_DISMISSED, undefined)
      fields.putInTransaction(LIBRARY_UPDATE_LATEST_RESULT_JSON_KEY, undefined)
      fields.putInTransaction(LIBRARY_UPDATE_LATEST_JOB_JSON_KEY, undefined)
    })
    setCachedLibraryChapterUpdates(undefined)
  }

}
