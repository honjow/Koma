import { motion } from '@kit.MultimodalAwarenessKit'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { DEFAULT_DETAIL_READ_POSITION, MangaDetailReadPosition, isMangaDetailReadPosition } from './AppearancePreferenceValues'
export { DEFAULT_DETAIL_READ_POSITION, MangaDetailReadPosition, isMangaDetailReadPosition } from './AppearancePreferenceValues'

export const MANGA_DETAIL_READ_POSITION_LABELS: Record<MangaDetailReadPosition, string> = {
  [MangaDetailReadPosition.HYBRID]: 'appearance_read_position_hybrid',
  [MangaDetailReadPosition.SMART_GRIP]: 'appearance_read_position_smart_grip',
  [MangaDetailReadPosition.FOLLOW_OPERATION]: 'appearance_read_position_follow_operation',
  [MangaDetailReadPosition.FIXED_LEFT]: 'appearance_read_position_fixed_left',
  [MangaDetailReadPosition.FIXED_RIGHT]: 'appearance_read_position_fixed_right',
}

export function normalizeMangaDetailReadPosition(value: Object): MangaDetailReadPosition {
  return isMangaDetailReadPosition(value) ? value as MangaDetailReadPosition : DEFAULT_DETAIL_READ_POSITION
}

export function effectiveMangaDetailReadPosition(
  position: MangaDetailReadPosition, gripAvailable: boolean,
): MangaDetailReadPosition {
  // Preserve the existing default on devices that cannot detect holding hand.
  return position === MangaDetailReadPosition.SMART_GRIP && !gripAvailable ? MangaDetailReadPosition.FIXED_RIGHT : position
}

type HoldingHandListener = (status: motion.HoldingHandStatus) => void
const GRIP_CONFIRM_MS = 450
// ALN-AL80 reported LEFT_HAND_HELD 430 ms after rotation without a hand change.
// Ignore only sensor input during settling. Deliberate drags remain authoritative.
const ROTATION_GRIP_SETTLE_MS = 900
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
  @Trace automaticEdge?: number
  private mode?: MangaDetailReadPosition
  private foreground: boolean = false
  private gripSubscribed: boolean = false
  private gripTimer: number = -1
  private pendingGrip?: number
  private landscape?: boolean
  private ignoreGripUntil: number = 0

  updateWindowSize(width: number, height: number): void {
    if (width <= 0 || height <= 0 || width === height) return
    const landscape = width > height
    if (this.landscape !== undefined && landscape !== this.landscape) {
      this.cancelPendingGrip()
      this.ignoreGripUntil = Date.now() + ROTATION_GRIP_SETTLE_MS
    }
    this.landscape = landscape
  }

  initialEdge(mode: MangaDetailReadPosition): number {
    if (mode === MangaDetailReadPosition.FIXED_LEFT) return 0
    if (mode === MangaDetailReadPosition.FIXED_RIGHT) return 1
    // Only a confirmed signal changes the shared side. Remounts and rotation
    // can read it, but must never replay an older hand or drag.
    // Once visible, even the default right side requires a confirmed hand switch.
    if (this.automaticEdge === undefined) this.automaticEdge = 1
    return this.automaticEdge
  }

  rememberOperationEdge(edge: number): void {
    this.cancelPendingGrip()
    this.automaticEdge = edge
  }

  private usesGrip(): boolean {
    return this.mode === MangaDetailReadPosition.SMART_GRIP || this.mode === MangaDetailReadPosition.HYBRID
  }

  setMode(mode: MangaDetailReadPosition): void {
    if (this.mode === mode) return
    this.cancelPendingGrip()
    this.mode = mode
    this.syncGrip()
  }

  setForeground(foreground: boolean): void {
    if (this.foreground === foreground) return
    this.foreground = foreground
    this.syncGrip()
  }

  private syncGrip(): void {
    if (this.foreground && this.usesGrip()) {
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
      if (!this.foreground || !this.usesGrip()) return
      if (Date.now() < this.ignoreGripUntil) return
      if (status !== motion.HoldingHandStatus.LEFT_HAND_HELD && status !== motion.HoldingHandStatus.RIGHT_HAND_HELD) {
        this.cancelPendingGrip()
        return
      }
      const next = status === motion.HoldingHandStatus.LEFT_HAND_HELD ? 0 : 1
      if (this.automaticEdge === undefined) {
        this.automaticEdge = next
        return
      }
      if (next === this.pendingGrip) return
      this.cancelPendingGrip()
      if (next === this.automaticEdge) return
      this.pendingGrip = next
      this.gripTimer = setTimeout((): void => {
        this.gripTimer = -1
        this.pendingGrip = undefined
        this.automaticEdge = next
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
