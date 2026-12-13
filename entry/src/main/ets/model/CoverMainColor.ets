import { effectKit } from '@kit.ArkGraphics2D'
import { image } from '@kit.ImageKit'
import { pendingAppMotion } from '../state/RootScrollActivity'
import { taskpool } from '@kit.ArkTS'
import { CoverPixelMapLease, coverPixelMapMemoryCache } from './CoverPixelMapMemoryCache'
import { scoreCoverPalettePixels } from './CoverPaletteWorker'

@ObservedV2
class CoverMainColors {
  @Trace colors: Map<string, string> = new Map<string, string>()
}

const COLOR_GROUP_COUNT: number = 64
const colorGroups: CoverMainColors[] = Array.from<number, CoverMainColors>({ length: COLOR_GROUP_COUNT },
  (): CoverMainColors => new CoverMainColors())
const tokens: Map<string, number> = new Map<string, number>()
const pending: Map<string, Promise<void>> = new Map<string, Promise<void>>()
const MAX_COLORS: number = 512
let paletteScoring: Promise<void> = Promise.resolve()

// ArkUI tracks mutations to the observed Map, including for a get() of another
// key. Keep observation groups stable across eviction and refill so a cover
// only invalidates a small group of readers. The cache still has one limit.
function colorsForKey(key: string): Map<string, string> {
  let hash = 0
  for (let index = 0; index < key.length; index++) {
    hash = (hash * 31 + key.charCodeAt(index)) | 0
  }
  return colorGroups[(hash >>> 0) % COLOR_GROUP_COUNT].colors
}

export function coverMainColor(key: string, fallback: ResourceColor): ResourceColor {
  return colorsForKey(key).get(key) || fallback
}

// The resume gradient always needs a color. Only unread badges distinguish
// an absent result (still waiting) from a completed attempt with no swatch.
export function unreadCoverColor(key: string, fallback: ResourceColor): ResourceColor | undefined {
  if (key.length === 0) return fallback
  const color = colorsForKey(key).get(key)
  return color === '' ? fallback : color
}

function rememberToken(key: string, token: number): void {
  tokens.set(key, token)
  while (tokens.size > MAX_COLORS) {
    const oldest: string = tokens.keys().next().value
    tokens.delete(oldest)
    colorsForKey(oldest).delete(oldest)
  }
}

// A failed cover load has no bitmap lease. Its fallback must never replace
// a successful or in-flight extraction for another view of this cover.
export function markCoverColorUnavailable(key: string): void {
  if (tokens.has(key)) return
  rememberToken(key, 0)
  colorsForKey(key).set(key, '')
}

function channelHex(channel: number): string {
  return Math.max(0, Math.min(255, Math.round(channel))).toString(16).padStart(2, '0')
}

// Main color is a display-only derivative of the decoded cover, never a new
// network request or a change to the stored artwork. Keep the original color
// as fallback and let LibraryUnreadBadge own opacity and shadow.
export function cacheCoverMainColor(key: string, lease: CoverPixelMapLease): Promise<void> {
  const requestKey = `${key}::${lease.entryToken}`
  const inFlight = pending.get(requestKey)
  if (inFlight !== undefined) return inFlight
  if (tokens.get(key) === lease.entryToken) return Promise.resolve()

  // Async native extraction needs its own lease: a recycled row or cache clear
  // must not release the bitmap while ColorPicker is still reading it.
  const retained = coverPixelMapMemoryCache.acquire(lease.key)
  if (retained === undefined) return Promise.resolve()
  if (retained.entryToken !== lease.entryToken) return coverPixelMapMemoryCache.release(retained)
  rememberToken(key, lease.entryToken)
  if (colorsForKey(key).get(key) === '') colorsForKey(key).delete(key)
  const loading = extractMainColor(key, retained).finally(() => { pending.delete(requestKey) })
  pending.set(requestKey, loading)
  return loading
}

// Recheck just before native work, including jobs queued before the
// transition. The visible cover and its network fetch never wait here.
async function extractMainColor(key: string, lease: CoverPixelMapLease): Promise<void> {
  try {
    const motion = pendingAppMotion()
    if (motion) await motion
    if (tokens.get(key) !== lease.entryToken) return
    const picker = await effectKit.createColorPicker(lease.pixelMap)
    const swatches: number[] = []
    for (const color of picker.getTopProportionColors(16)) {
      if (color !== null) swatches.push((Math.round(color.red) << 16) | (Math.round(color.green) << 8) | Math.round(color.blue))
    }
    if (swatches.length === 0) return
    const info = lease.pixelMap.getImageInfoSync()
    if (info.pixelFormat !== image.PixelMapFormat.RGBA_8888 && info.pixelFormat !== image.PixelMapFormat.BGRA_8888) return
    // Keep the native picker independent, but admit only one pixel copy and
    // score at a time. A burst of badge colors otherwise expands TaskPool,
    // whose workers keep their ArkTS environments alive after scrolling.
    const scoring = paletteScoring.then(async (): Promise<number> => {
      const queuedMotion = pendingAppMotion()
      if (queuedMotion) await queuedMotion
      const bytes = new ArrayBuffer(lease.pixelMap.getPixelBytesNumber())
      await lease.pixelMap.readPixelsToBuffer(bytes)
      return await taskpool.execute(scoreCoverPalettePixels, bytes, info.size.width, info.size.height,
        swatches, info.pixelFormat === image.PixelMapFormat.BGRA_8888) as number
    })
    paletteScoring = scoring.then((): void => {}, (): void => {})
    const selected = await scoring
    if (tokens.get(key) === lease.entryToken && selected >= 0) {
      const color = `#${channelHex((selected >>> 16) & 255)}${channelHex((selected >>> 8) & 255)}${channelHex(selected & 255)}`
      const colors = colorsForKey(key)
      if (colors.get(key) !== color) colors.set(key, color)
    }
  } catch (_) {
    // Extraction is optional. Keep the cover and original badge color usable.
  } finally {
    if (tokens.get(key) === lease.entryToken && !colorsForKey(key).has(key)) {
      colorsForKey(key).set(key, '')
    }
    await coverPixelMapMemoryCache.release(lease)
  }
}
