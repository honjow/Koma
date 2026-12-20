import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { display, window } from '@kit.ArkUI'
import { systemDateTime } from '@kit.BasicServicesKit'
import { hiTraceMeter } from '@kit.PerformanceAnalysisKit'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'
import { MangaDetailTransitionMode } from '../state/AppearanceState'

const STORE_NAME: string = 'koma_detail_entry_performance'
const CUSTOM_MOTIONS: MangaDetailTransitionMode[] =
  [MangaDetailTransitionMode.SEAMLESS, MangaDetailTransitionMode.COVER_EXPAND]
// Relearn v1 decisions, which could be trained by a single slightly over-budget frame per entry.
const LEARNING_POLICY_VERSION: number = 2
const LEARNED_SMOOTH_KEYS: string[] = CUSTOM_MOTIONS.map(
  (motion: MangaDetailTransitionMode): string => `v${LEARNING_POLICY_VERSION}.${motion}`,
)
const NANOS_PER_SECOND: number = 1_000_000_000
const NANOS_PER_MILLISECOND: number = 1_000_000
const ENTRY_WINDOW: number = 3
const SLOW_ENTRIES_TO_SWITCH: number = 2
const TOLERATED_FRAME_BUDGET_MULTIPLIER: number = 1.25
const LONG_FRAME_BUDGET_MULTIPLIER: number = 2
const SLOW_FRAME_POINTS: number = 1
const LONG_FRAME_POINTS: number = 2
const FRAME_POINTS_TO_MARK_SLOW: number = 2
// Standard entry schedules three frames. Allow two extra frames at 60 Hz (or at
// the display rate if lower) so normal UI pacing on a high-refresh panel passes.
const PREPARATION_FRAME_ALLOWANCE: number = 5
const NOMINAL_UI_RATE_HZ: number = 60

interface EntryDisplay {
  id: number
  rotation: number
  refreshRate: number
}

class EntrySample {
  readonly token: number
  readonly mode: string
  readonly screen: EntryDisplay
  readonly startedAt: number
  private readonly frameBudgetNs: number
  layoutReadyAt: number = 0
  animationStartedAt: number = 0
  animationFinishedAt: number = 0
  lastVsync: number = 0
  frames: number = 0
  slowFrames: number = 0
  framePenaltyPoints: number = 0
  preparationFrameNs: number = 0
  animationFrameNs: number = 0

  constructor(token: number, mode: string, screen: EntryDisplay, startedAt: number) {
    this.token = token
    this.mode = mode
    this.screen = screen
    this.startedAt = startedAt
    this.frameBudgetNs = NANOS_PER_SECOND / screen.refreshRate
  }

  observe(metrics: window.FrameMetrics): void {
    const vsync = metrics.vsyncTimestamp
    const measure = metrics.layoutMeasureDuration
    const input = metrics.inputHandlingDuration
    if (!Number.isFinite(vsync) || vsync < this.startedAt || vsync <= this.lastVsync ||
      (this.animationFinishedAt > 0 && vsync > this.animationFinishedAt) ||
      !Number.isFinite(measure) || measure < 0 || !Number.isFinite(input) || input < 0) return
    const workNs = measure + input
    if (workNs <= 0) return
    this.lastVsync = vsync
    if (this.animationStartedAt > 0 && vsync >= this.animationStartedAt) {
      this.animationFrameNs = Math.max(workNs, this.animationFrameNs)
    } else if (this.layoutReadyAt === 0 || vsync <= this.layoutReadyAt) {
      this.preparationFrameNs = Math.max(workNs, this.preparationFrameNs)
    } else {
      return
    }
    this.frames++
    if (workNs <= this.frameBudgetNs * TOLERATED_FRAME_BUDGET_MULTIPLIER) return
    this.slowFrames++
    // One frame spanning two refresh intervals or two smaller overruns.
    // A single marginal miss still doesn't mark the entry slow.
    this.framePenaltyPoints += workNs >= this.frameBudgetNs * LONG_FRAME_BUDGET_MULTIPLIER ?
      LONG_FRAME_POINTS : SLOW_FRAME_POINTS
  }

  preparationNs(): number {
    return this.layoutReadyAt - this.startedAt
  }

  isSlow(): boolean {
    const preparationBudget =
      PREPARATION_FRAME_ALLOWANCE * NANOS_PER_SECOND / Math.min(this.screen.refreshRate, NOMINAL_UI_RATE_HZ)
    return this.preparationNs() > preparationBudget || this.framePenaltyPoints >= FRAME_POINTS_TO_MARK_SLOW
  }
}

function nowNs(): number {
  return systemDateTime.getUptime(systemDateTime.TimeType.ACTIVE, true)
}

// #359: train only successful Auto / Standard custom entries. Layout preparation
// and in-flight app work are measured separately. Window callbacks report app
// input/layout work on redraws and cannot count compositor misses or measure FPS.
// A confirmed choice affects the next entry, stays on this device, and is never
// exported as the user's appearance preference. A policy version can reset it.
export class MangaDetailEntryPerformance {
  private store: preferences.Preferences | undefined
  private mainWindow: window.Window | undefined
  private active: EntrySample | undefined
  private recentEntries: Map<string, boolean[]> = new Map()
  private learned: Set<string> = new Set()
  private saving: Set<string> = new Set()
  private preferenceWrites: Promise<void> = Promise.resolve()
  private readonly onMetrics = (metrics: window.FrameMetrics): void => { this.active?.observe(metrics) }

  /** @throws 详情入场性能偏好读取失败时由启动流程记录。 */
  async load(context: common.UIAbilityContext): Promise<void> {
    const store = await preferences.getPreferences(context, STORE_NAME)
    const saved = await Promise.all(CUSTOM_MOTIONS.map(
      (_mode: MangaDetailTransitionMode, index: number): Promise<preferences.ValueType> =>
        store.get(LEARNED_SMOOTH_KEYS[index], false),
    ))
    CUSTOM_MOTIONS.forEach((mode: MangaDetailTransitionMode, index: number): void => {
      if (saved[index] === true) this.learned.add(mode)
    })
    this.store = store
  }

  bindWindow(mainWindow: window.Window | undefined): void {
    this.cancel()
    this.mainWindow = mainWindow
  }

  usesSmooth(mode: string): boolean {
    return this.learned.has(mode)
  }

  start(token: number, mode: string): void {
    this.cancel()
    const mainWindow = this.mainWindow
    if (!mainWindow || !this.store || this.learned.has(mode) || this.saving.has(mode)) return
    const screen = this.readDisplay(mainWindow)
    if (!screen) return
    try {
      const sample = new EntrySample(token, mode, screen, nowNs())
      mainWindow.on('frameMetricsMeasured', this.onMetrics)
      this.active = sample
    } catch (_error) {
      // Some devices do not expose frame metrics. Keep the initial Auto choice.
    }
  }

  layoutReady(token: number): void {
    const sample = this.active
    if (sample?.token === token) sample.layoutReadyAt = nowNs()
  }

  animationStarted(token: number, mode: string): void {
    const sample = this.active
    if (sample?.token !== token) return
    if (sample.mode !== mode || sample.layoutReadyAt === 0) {
      this.cancel(token)
      return
    }
    sample.animationStartedAt = nowNs()
  }

  animationFinished(token: number): void {
    const sample = this.active
    if (sample?.token === token && sample.animationStartedAt > 0) sample.animationFinishedAt = nowNs()
  }

  finish(token: number, success: boolean): void {
    const sample = this.active
    const mainWindow = this.mainWindow
    if (!sample || sample.token !== token || !mainWindow) return
    this.cancel(token)
    if (!success || sample.animationFinishedAt === 0) return
    hiTraceMeter.traceByValue(hiTraceMeter.HiTraceOutputLevel.COMMERCIAL, 'KomaDetailAutoAppFrameCount', sample.frames)
    if (sample.frames === 0) return
    const screen = this.readDisplay(mainWindow)
    if (!screen || screen.id !== sample.screen.id || screen.rotation !== sample.screen.rotation ||
      screen.refreshRate !== sample.screen.refreshRate) return

    // Count valid entries per motion. One fast entry can separate two visible
    // stalls, while two fast entries retire an isolated cold start.
    const recent: boolean[] = this.recentEntries.get(sample.mode) ?? []
    recent.push(sample.isSlow())
    if (recent.length > ENTRY_WINDOW) recent.shift()
    this.recentEntries.set(sample.mode, recent)
    const slowCount = recent.filter((slow: boolean): boolean => slow).length
    hiTraceMeter.traceByValue(hiTraceMeter.HiTraceOutputLevel.COMMERCIAL, 'KomaDetailAutoSlowEntries', slowCount)
    DiagnosticLogger.info('detail-entry', 'auto_sample',
      `mode=${sample.mode} hz=${screen.refreshRate} appFrames=${sample.frames} slowFrames=${sample.slowFrames} ` +
      `framePenaltyPoints=${sample.framePenaltyPoints} ` +
      `prepMs=${(sample.preparationNs() / NANOS_PER_MILLISECOND).toFixed(2)} ` +
      `prepWorkMs=${(sample.preparationFrameNs / NANOS_PER_MILLISECOND).toFixed(2)} ` +
      `animationWorkMs=${(sample.animationFrameNs / NANOS_PER_MILLISECOND).toFixed(2)} recentSlow=${slowCount}`)
    if (slowCount >= SLOW_ENTRIES_TO_SWITCH) this.rememberSmooth(sample.mode)
  }

  cancel(token?: number): void {
    const sample = this.active
    if (!sample || (token !== undefined && sample.token !== token)) return
    this.active = undefined
    try {
      this.mainWindow?.off('frameMetricsMeasured', this.onMetrics)
    } catch (_error) {
      // A destroyed window already owns no measured frames.
    }
  }

  private readDisplay(mainWindow: window.Window): EntryDisplay | undefined {
    try {
      const id = mainWindow.getWindowProperties().displayId
      const screen = id === undefined ? display.getDefaultDisplaySync() : display.getDisplayByIdSync(id)
      if (!Number.isFinite(screen.refreshRate) || screen.refreshRate <= 0) return undefined
      return { id: screen.id, rotation: screen.rotation, refreshRate: screen.refreshRate }
    } catch (_error) {
      return undefined
    }
  }

  private rememberSmooth(mode: string): void {
    const store = this.store
    const index = CUSTOM_MOTIONS.findIndex((motion: MangaDetailTransitionMode): boolean => motion === mode)
    if (!store || index < 0 || this.saving.has(mode)) return
    this.saving.add(mode)
    this.preferenceWrites = this.preferenceWrites.then(async (): Promise<void> => {
      const key = LEARNED_SMOOTH_KEYS[index]
      try {
        await store.put(key, true)
        await store.flush()
        this.learned.add(mode)
        hiTraceMeter.traceByValue(hiTraceMeter.HiTraceOutputLevel.COMMERCIAL, 'KomaDetailAutoSwitchedToSmooth', 1)
        DiagnosticLogger.info('detail-entry', 'auto_switched_to_smooth', `mode=${mode}`)
      } catch (error) {
        await store.delete(key).catch((_rollbackError: Error): void => {})
        DiagnosticLogger.exception('detail-entry', 'auto_save_failed', error as Error)
      } finally {
        this.saving.delete(mode)
      }
    })
  }
}

export const mangaDetailEntryPerformance: MangaDetailEntryPerformance = new MangaDetailEntryPerformance()
