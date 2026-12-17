// Pure report values and calculations. Reading a saved report must not load
// the source runtime, WebView, archive extraction or the foreground checker.
export type LibraryUpdateResultStatus = 'unchanged' | 'updated' | 'skipped' | 'failed'
export type LibraryUpdateProviderKind = 'source_runtime' | 'local' | 'komga' | 'kavita' | 'suwayomi' | 'opds' | 'webdav' | 'private_library' | 'unsupported'

export interface LibraryUpdateComicResult {
  comicId: string
  providerKind: LibraryUpdateProviderKind
  sourceKey: string
  status: LibraryUpdateResultStatus
  previousChapterCount: number
  newChapterCount: number
  addedChapterCount?: number
  /** Newly saved chapter IDs, populated by the foreground batch after commit. */
  addedChapterIds?: string[]
  message: string
  metadataChanged?: boolean
}

export interface LibraryUpdateProviderSummary {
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

export interface LibraryUpdateTotals {
  checkedAt: number
  totalCount: number
  updatedCount: number
  unchangedCount: number
  skippedCount: number
  failedCount: number
}

export interface LibraryUpdateSummary extends LibraryUpdateTotals {
  providerSummaries: LibraryUpdateProviderSummary[]
  results: LibraryUpdateComicResult[]
}

export function summarizeResults(checkedAt: number, results: LibraryUpdateComicResult[]): LibraryUpdateSummary {
  const summary: LibraryUpdateSummary = {
    checkedAt, totalCount: results.length, updatedCount: 0, unchangedCount: 0, skippedCount: 0, failedCount: 0,
    providerSummaries: summarizeLibraryUpdateProviders(results), results,
  }
  results.forEach((row: LibraryUpdateComicResult): void => {
    if (row.status === 'updated') summary.updatedCount++
    else if (row.status === 'unchanged') summary.unchangedCount++
    else if (row.status === 'skipped') summary.skippedCount++
    else if (row.status === 'failed') summary.failedCount++
  })
  return summary
}

export function countLibraryUpdateNewChapters(summary: LibraryUpdateSummary): number {
  return summary.results.reduce((total: number, result: LibraryUpdateComicResult): number => {
    if (result.status !== 'updated') {
      return total
    }
    const added = result.addedChapterCount
    return total + (added !== undefined && Number.isFinite(added) && added >= 0
      ? Math.floor(added)
      : Math.max(result.newChapterCount - result.previousChapterCount, 0))
  }, 0)
}

export function summarizeLibraryUpdateProviders(results: LibraryUpdateComicResult[]): LibraryUpdateProviderSummary[] {
  const summaries: LibraryUpdateProviderSummary[] = []
  // Preserve first-seen order for the report and keep the two identity
  // fields distinct, even when a private source key contains separators.
  const groups = new Map<LibraryUpdateProviderKind, Map<string, LibraryUpdateProviderSummary>>()
  results.forEach((result: LibraryUpdateComicResult) => {
    let providers = groups.get(result.providerKind)
    if (providers === undefined) {
      providers = new Map<string, LibraryUpdateProviderSummary>()
      groups.set(result.providerKind, providers)
    }
    let summary = providers.get(result.sourceKey)
    if (summary === undefined) {
      summary = {
        providerKind: result.providerKind,
        sourceKey: result.sourceKey,
        totalCount: 0,
        updatedCount: 0,
        unchangedCount: 0,
        skippedCount: 0,
        failedCount: 0,
        newChapterCount: 0,
        failureCodes: [],
      }
      providers.set(result.sourceKey, summary)
      summaries.push(summary)
    }
    summary.totalCount += 1
    if (result.status === 'updated') {
      summary.updatedCount += 1
      const added = result.addedChapterCount
      summary.newChapterCount += added !== undefined && Number.isFinite(added) && added >= 0
        ? Math.floor(added)
        : Math.max(result.newChapterCount - result.previousChapterCount, 0)
    } else if (result.status === 'unchanged') {
      summary.unchangedCount += 1
    } else if (result.status === 'skipped') {
      summary.skippedCount += 1
    } else {
      summary.failedCount += 1
      const code = safeLibraryUpdateFailureCode(result.message)
      if (!summary.failureCodes.includes(code)) {
        summary.failureCodes.push(code)
      }
    }
  })
  return summaries
}

// A server extension is managed on Suwayomi, independently of the
// device's source runtime. Keep only public codes across the report,
// persistence and presentation boundaries, never a GraphQL message.
export function isSuwayomiUpdateFailure(value: string): boolean {
  return value === 'suwayomi_source_missing' || value === 'suwayomi_source_unavailable' ||
    value === 'suwayomi_source_failed' || value === 'suwayomi_server_operation_failed'
}

export function safeLibraryUpdateFailureCode(value: string | undefined): string {
  if (value === undefined) {
    return 'source_runtime_error'
  }
  if (isSuwayomiUpdateFailure(value)) return value
  const trimmed = value.trim().toLocaleLowerCase()
  if (trimmed.length === 0) {
    return 'source_runtime_error'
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
  return 'unknown'
}
