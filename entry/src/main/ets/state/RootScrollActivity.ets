import { systemDateTime } from '@kit.BasicServicesKit'

const ROOT_SCROLL_SETTLE_MS: number = 120
// Consecutive gestures include pauses with no scroll offsets. Cold ArkWeb
// initialization can span the next touch even if the previous fling stopped.
export const ROOT_COLD_WORK_QUIET_MS: number = 2000
let lastRootScroll = 0
let lastRootTouch = 0
let nextMotionId = 0
const motionDeadlines = new Map<number, number>()
let idle: Promise<void> | undefined
let wake: (() => void) | undefined

function uptime(): number {
  try { return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP) } catch (_error) { return 0 }
}

// A POP may interrupt a PUSH, or a second grid gesture may start before
// the first spring settles. A stale completion can release only its own
// claim. Expire lost callbacks lazily without scheduling work per frame.
export function beginAppMotion(maxDurationMs: number): () => void {
  const now = uptime()
  motionWaitMs(now)
  const id = ++nextMotionId
  if (now > 0 && maxDurationMs > 0) motionDeadlines.set(id, now + maxDurationMs)
  return (): void => {
    if (motionDeadlines.delete(id) && motionDeadlines.size === 0) wake?.()
  }
}

function motionWaitMs(now: number): number {
  if (motionDeadlines.size === 0 || now <= 0) return 0
  let end = 0
  motionDeadlines.forEach((deadline: number, id: number): void => {
    if (deadline <= now) motionDeadlines.delete(id)
    else end = Math.max(end, deadline)
  })
  // Recheck interruptible animations at the existing settle interval.
  return Math.min(ROOT_SCROLL_SETTLE_MS, Math.max(0, end - now))
}

// Optional work shares one waiter, even with many newly mounted covers.
// A normal completion wakes it immediately. The timer only handles missed
// completions, e.g. a view removed with a native transaction still running.
export function pendingAppMotion(): Promise<void> | undefined {
  if (motionDeadlines.size === 0) return undefined
  if (idle !== undefined) return idle
  const remaining = motionWaitMs(uptime())
  if (remaining <= 0) return undefined
  idle = new Promise<void>((resume: () => void): void => {
    let timer = -1
    const check = (): void => {
      const wait = motionWaitMs(uptime())
      if (wait > 0) {
        timer = setTimeout(check, wait)
        return
      }
      clearTimeout(timer)
      idle = undefined
      wake = undefined
      resume()
    }
    wake = check
    timer = setTimeout(check, remaining)
  })
  return idle
}

/** The selected root list reports both touch and inertial scrolling. */
export function noteRootScroll(): void {
  const now = uptime()
  if (now > 0) lastRootScroll = now
}

export function noteRootTouch(): void {
  const now = uptime()
  if (now > 0) lastRootTouch = now
}

export function rootScrollRemainingMs(uptimeMs?: number): number {
  if (lastRootScroll === 0) return 0
  const now = uptimeMs ?? uptime()
  return now > 0 ? Math.max(0, lastRootScroll + ROOT_SCROLL_SETTLE_MS - now) : 0
}

/** Leave time for a new touch to reach the scroll callback before optional UI work. */
function optionalWorkWaitMs(quietMs: number): number {
  const lastActivity = Math.max(lastRootScroll, lastRootTouch)
  if (lastActivity === 0 && motionDeadlines.size === 0) return 0
  const now = uptime()
  return Math.max(motionWaitMs(now), now > 0 && lastActivity > 0 ? lastActivity + quietMs - now : 0)
}

export function rootInteractionRemainingMs(): number {
  return optionalWorkWaitMs(ROOT_SCROLL_SETTLE_MS)
}

export function rootColdWorkRemainingMs(): number {
  return optionalWorkWaitMs(ROOT_COLD_WORK_QUIET_MS)
}
