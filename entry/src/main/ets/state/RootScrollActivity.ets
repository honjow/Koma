import { systemDateTime } from '@kit.BasicServicesKit'

const ROOT_SCROLL_SETTLE_MS: number = 120
// Consecutive gestures include pauses with no scroll offsets. Cold ArkWeb
// initialization can span the next touch even if the previous fling stopped.
const ROOT_COLD_WORK_QUIET_MS: number = 2000
let lastRootScroll = 0
let lastRootTouch = 0

function uptime(): number {
  try { return systemDateTime.getUptime(systemDateTime.TimeType.STARTUP) } catch (_error) { return 0 }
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
export function rootInteractionRemainingMs(): number {
  const lastActivity = Math.max(lastRootScroll, lastRootTouch)
  if (lastActivity === 0) return 0
  const now = uptime()
  return now > 0 ? Math.max(0, lastActivity + ROOT_SCROLL_SETTLE_MS - now) : 0
}

export function rootColdWorkRemainingMs(): number {
  const lastActivity = Math.max(lastRootScroll, lastRootTouch)
  if (lastActivity === 0) return 0
  const now = uptime()
  return now > 0 ? Math.max(0, lastActivity + ROOT_COLD_WORK_QUIET_MS - now) : 0
}
