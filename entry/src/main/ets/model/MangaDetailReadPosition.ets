import { motion } from '@kit.MultimodalAwarenessKit'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'

export enum MangaDetailReadPosition {
  SMART_GRIP = 'smartGrip',
  FOLLOW_OPERATION = 'followOperation',
  FIXED_LEFT = 'fixedLeft',
  FIXED_RIGHT = 'fixedRight',
}

export const MANGA_DETAIL_READ_POSITION_LABELS: Record<MangaDetailReadPosition, string> = {
  [MangaDetailReadPosition.SMART_GRIP]: 'appearance_read_position_smart_grip',
  [MangaDetailReadPosition.FOLLOW_OPERATION]: 'appearance_read_position_follow_operation',
  [MangaDetailReadPosition.FIXED_LEFT]: 'appearance_read_position_fixed_left',
  [MangaDetailReadPosition.FIXED_RIGHT]: 'appearance_read_position_fixed_right',
}

export function isMangaDetailReadPosition(value: Object): boolean {
  return value === MangaDetailReadPosition.SMART_GRIP || value === MangaDetailReadPosition.FOLLOW_OPERATION ||
    value === MangaDetailReadPosition.FIXED_LEFT || value === MangaDetailReadPosition.FIXED_RIGHT
}

export function normalizeMangaDetailReadPosition(value: Object): MangaDetailReadPosition {
  return isMangaDetailReadPosition(value) ? value as MangaDetailReadPosition : MangaDetailReadPosition.SMART_GRIP
}

export function effectiveMangaDetailReadPosition(
  position: MangaDetailReadPosition, gripAvailable: boolean,
): MangaDetailReadPosition {
  // Preserve the existing default on devices that cannot detect holding hand.
  return position === MangaDetailReadPosition.SMART_GRIP && !gripAvailable ? MangaDetailReadPosition.FIXED_RIGHT : position
}

type HoldingHandListener = (status: motion.HoldingHandStatus) => void
const GRIP_CONFIRM_MS = 450
let gripAvailable: boolean | undefined

function subscribeMangaDetailReadGrip(listener: HoldingHandListener): boolean {
  if (canIUse('SystemCapability.MultimodalAwareness.Motion')) {
    try {
      motion.on('holdingHandChanged', listener)
      gripAvailable = true
      return true
    } catch (error) {
      DiagnosticLogger.warn('manga_detail', 'holding_hand_unavailable', `code=${error.code}`)
    }
  }
  gripAvailable = false
  return false
}

function unsubscribeMangaDetailReadGrip(listener: HoldingHandListener): void {
  if (canIUse('SystemCapability.MultimodalAwareness.Motion')) {
    try {
      motion.off('holdingHandChanged', listener)
    } catch (error) {
      DiagnosticLogger.warn('manga_detail', 'holding_hand_unsubscribe_failed', `code=${error.code}`)
    }
  }
}

export function supportsMangaDetailReadGrip(): boolean {
  // Generic motion capability does not guarantee this particular subscription.
  // Probe once for the settings menu and release its listener immediately.
  if (gripAvailable !== undefined) return gripAvailable
  const listener = (_status: motion.HoldingHandStatus): void => {}
  if (!subscribeMangaDetailReadGrip(listener)) return false
  unsubscribeMangaDetailReadGrip(listener)
  return true
}

// Resolve the side before the next detail mounts. Each detail still owns its
// own animation while the last grip/operation survives navigation in this app.
@ObservedV2
export class MangaDetailReadPlacement {
  @Trace gripEdge?: number
  private operationEdge?: number
  private mode?: MangaDetailReadPosition
  private foreground: boolean = false
  private gripSubscribed: boolean = false
  private gripTimer: number = -1
  private pendingGrip?: number

  initialEdge(mode: MangaDetailReadPosition): number {
    if (mode === MangaDetailReadPosition.FIXED_LEFT) return 0
    if (mode === MangaDetailReadPosition.FIXED_RIGHT) return 1
    if (mode === MangaDetailReadPosition.FOLLOW_OPERATION) return this.operationEdge ?? this.gripEdge ?? 1
    return gripAvailable === false ? 1 : this.gripEdge ?? this.operationEdge ?? 1
  }

  rememberOperationEdge(edge: number): void {
    this.operationEdge = edge
  }

  setMode(mode: MangaDetailReadPosition): void {
    if (this.mode === mode) return
    this.mode = mode
    this.syncGrip()
  }

  setForeground(foreground: boolean): void {
    if (this.foreground === foreground) return
    this.foreground = foreground
    this.syncGrip()
  }

  private syncGrip(): void {
    if (this.foreground && this.mode === MangaDetailReadPosition.SMART_GRIP) {
      if (this.gripSubscribed) return
      this.gripSubscribed = subscribeMangaDetailReadGrip(this.onGrip)
      if (this.gripSubscribed) {
        DiagnosticLogger.info('manga_detail', 'holding_hand_subscribed', 'holding hand listener active')
      }
      return
    }
    this.cancelPendingGrip()
    if (this.gripSubscribed) {
      this.gripSubscribed = false
      unsubscribeMangaDetailReadGrip(this.onGrip)
    }
  }

  private readonly onGrip = (status: motion.HoldingHandStatus): void => {
    if (canIUse('SystemCapability.MultimodalAwareness.Motion')) {
      if (!this.foreground || this.mode !== MangaDetailReadPosition.SMART_GRIP) return
      if (status !== motion.HoldingHandStatus.LEFT_HAND_HELD && status !== motion.HoldingHandStatus.RIGHT_HAND_HELD) return
      const next = status === motion.HoldingHandStatus.LEFT_HAND_HELD ? 0 : 1
      if (this.gripEdge === undefined) {
        this.gripEdge = next
        return
      }
      if (next === this.pendingGrip) return
      this.cancelPendingGrip()
      if (next === this.gripEdge) return
      this.pendingGrip = next
      this.gripTimer = setTimeout((): void => {
        this.gripTimer = -1
        this.pendingGrip = undefined
        this.gripEdge = next
      }, GRIP_CONFIRM_MS)
    }
  }

  private cancelPendingGrip(): void {
    if (this.gripTimer >= 0) clearTimeout(this.gripTimer)
    this.gripTimer = -1
    this.pendingGrip = undefined
  }
}

export const mangaDetailReadPlacement = new MangaDetailReadPlacement()
