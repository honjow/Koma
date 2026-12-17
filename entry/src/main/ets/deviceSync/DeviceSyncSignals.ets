import { SyncEditKind, SyncGroup, SyncVersion } from './DeviceSyncFacts'
import { ReadingProgress } from '../model/ComicModels'
import { SyncRecentValue, SyncShelfMove } from './DeviceSyncData'

export interface SyncReadingSignal {
  comicId: string
  chapterId: string
  kind: 'read' | 'unread' | 'erase-progress' | 'bookmark' | 'unbookmark' | 'remove-history' | 'clear-history'
  identity?: SyncReadingSource
}

export interface SyncReadingSource {
  source: string
  work: string
}

let restoreStarted: ((catalogMerge: boolean) => Promise<void>) | undefined
let restoreFinished: ((committed: boolean, additive: boolean) => Promise<void>) | undefined
let changed: ((group: SyncGroup, capturedPageTurns: boolean) => void) | undefined
let searchHistoryRemoved: ((query?: string) => void) | undefined

export function connectDeviceSyncSignals(onChanged: (group: SyncGroup, capturedPageTurns: boolean) => void): void {
  changed = onChanged
}

export function signalDeviceSyncChange(group: SyncGroup, capturedPageTurns: boolean = false): void {
  changed?.(group, capturedPageTurns)
}

export function connectDeviceSyncSearchHistory(onRemoved: (query?: string) => void): void {
  searchHistoryRemoved = onRemoved
}

export function signalDeviceSyncSearchRemoved(query?: string): void {
  searchHistoryRemoved?.(query)
}

export function connectDeviceSyncRestore(onStart: (catalogMerge: boolean) => Promise<void>,
  onFinish: (committed: boolean, catalogMerge: boolean) => Promise<void>): void {
  restoreStarted = onStart
  restoreFinished = onFinish
}

export async function signalDeviceSyncRestoreStart(catalogMerge: boolean = false): Promise<void> {
  await restoreStarted?.(catalogMerge)
}

export async function signalDeviceSyncRestoreFinish(committed: boolean, catalogMerge: boolean = false): Promise<void> {
  await restoreFinished?.(committed, catalogMerge)
}

let allowProgress: ((progress: ReadingProgress) => boolean) | undefined

export function connectDeviceSyncProgress(check: (progress: ReadingProgress) => boolean): void {
  allowProgress = check
}

export function allowDeviceSyncReaderProgress(progress: ReadingProgress): boolean {
  return allowProgress?.(progress) ?? true
}

export interface SyncCaptureId {
  id: string
  space: string
}

export interface SyncReadingPositionId extends SyncCaptureId {
  comicId: string
  chapterId: string
}

export interface SyncReadingCapture extends SyncReadingPositionId {
  source: string
  work: string
  page: number
  total: number
  complete: boolean
  date: number
  recent?: SyncRecentValue
  observedActions: string[]
  positionSeen: SyncVersion[]
  recentSeen: SyncVersion[]
  recentCleared: SyncVersion[]
  readSeen: SyncVersion[]
}

export function deviceSyncCaptureKey(capture: SyncReadingPositionId): string {
  return JSON.stringify([capture.space, capture.comicId, capture.chapterId])
}

export interface SyncCapturedReadingEdit {
  key: string
  kind: SyncEditKind
  value: string
  observed: SyncVersion[]
}

export interface SyncReadingActionCapture extends SyncCaptureId {
  source: string
  work: string
  chapterId: string
  edits: SyncCapturedReadingEdit[]
}

export function deviceSyncActionCaptureKey(capture: SyncCaptureId): string {
  return JSON.stringify([capture.space, capture.id])
}

let captureReading: ((rows: ReadingProgress[]) => SyncReadingCapture[]) | undefined
let capturedReading: ((capture: SyncReadingPositionId) => boolean) | undefined
let captureActions: ((actions: SyncReadingSignal[]) => SyncReadingActionCapture[]) | undefined
let capturedAction: ((capture: SyncCaptureId) => boolean) | undefined

// One immutable receipt list publishes one scope. A bounded list of possible
// keys permits indexed lookups. Larger lists still use the exact predicate.
export interface SyncReadingActionScope {
  keys?: SyncCaptureId[]
  // A position receipt also has to match the work and chapter. These pairs
  // only narrow the query. The owner still checks the full identity.
  positionKeys?: SyncCaptureId[]
}

let actionScope: (() => SyncReadingActionScope | undefined) | undefined
let prepareReceipts: ((hasCaptures: () => boolean) => Promise<void> | undefined) | undefined

export function connectDeviceSyncReadingCapture(stage: (rows: ReadingProgress[]) => SyncReadingCapture[],
  acknowledged: (capture: SyncReadingPositionId) => boolean,
  stageActions: (actions: SyncReadingSignal[]) => SyncReadingActionCapture[],
  actionAcknowledged: (capture: SyncCaptureId) => boolean,
  scope?: () => SyncReadingActionScope | undefined,
  prepare?: (hasCaptures: () => boolean) => Promise<void> | undefined): void {
  captureReading = stage
  capturedReading = acknowledged
  captureActions = stageActions
  capturedAction = actionAcknowledged
  actionScope = scope
  prepareReceipts = prepare
}

export function prepareDeviceSyncReadingReceipts(hasCaptures: () => boolean): Promise<void> | undefined {
  return prepareReceipts?.(hasCaptures)
}

export function stageDeviceSyncReading(rows: ReadingProgress[]): SyncReadingCapture[] {
  return captureReading?.(rows) ?? []
}

export function deviceSyncReadingAcknowledged(capture: SyncReadingPositionId): boolean {
  return capturedReading?.(capture) ?? false
}

export function stageDeviceSyncReadingActions(actions: SyncReadingSignal[]): SyncReadingActionCapture[] {
  return captureActions?.(actions) ?? []
}

// An unconnected reader acknowledges nothing. A connected owner may have
// an arbitrary predicate, so no candidate list means check every identity.
export function deviceSyncReadingActionScope(): SyncReadingActionScope | undefined {
  return capturedAction === undefined ? { keys: [], positionKeys: [] } : actionScope?.()
}

export function deviceSyncReadingActionAcknowledged(capture: SyncCaptureId): boolean {
  return capturedAction?.(capture) ?? false
}

export interface SyncLibrarySignal {
  kind: 'add-book' | 'remove-book' | 'remove-category' | 'category-privacy' | 'add-member' | 'remove-member'
  source?: string
  work?: string
  category?: string
  isPrivate?: boolean
}

export interface SyncLocalShelfMove {
  space: string
  source: string
  work: string
  target?: SyncShelfMove
}

export interface SyncBookModeSignal {
  comicId: string
  mode?: string
  direction?: string
}

let libraryEdit: ((actions: SyncLibrarySignal[]) => void) | undefined
let readerModeEdit: ((action: SyncBookModeSignal) => void) | undefined
let removedSubscription: ((address: string) => void) | undefined
let shelfSpace: (() => string | undefined) | undefined

export function connectDeviceSyncOwnerEdits(library: (actions: SyncLibrarySignal[]) => void,
  readerMode: (action: SyncBookModeSignal) => void, subscription: (address: string) => void,
  activeShelfSpace: () => string | undefined): void {
  libraryEdit = library
  readerModeEdit = readerMode
  removedSubscription = subscription
  shelfSpace = activeShelfSpace
}

export function deviceSyncShelfSpace(): string | undefined {
  return shelfSpace?.()
}

export function signalDeviceSyncLibrary(actions: SyncLibrarySignal[]): void {
  libraryEdit?.(actions)
}

export function signalDeviceSyncBookMode(action: SyncBookModeSignal): void {
  readerModeEdit?.(action)
}

export function signalDeviceSyncSubscriptionRemoved(address: string): void {
  removedSubscription?.(address)
}
