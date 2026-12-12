import lazy nativeRuntime from 'libreader_enhancement.so'
import type { ReaderEnhancement } from 'libreader_enhancement.so'

let loaded: ReaderEnhancement | undefined
let paused: boolean = false

// The reader reports gestures even without enhancement or translation. A
// gesture alone must not load the GPU library. If work starts mid-gesture,
// apply the current pause before issuing the first native request.
export function pauseReaderEnhancement(pausing: boolean): void {
  paused = pausing
  if (loaded === undefined) return
  try {
    loaded.setInteractionPaused(paused)
  } catch (_error) {
    // The optional interaction hook must never interrupt paging.
  }
}

/** @throws 原生库加载失败时由原调用方保留各自的回退策略。 */
export function readerEnhancementRuntime(): ReaderEnhancement {
  if (loaded === undefined) {
    loaded = nativeRuntime
    if (paused) pauseReaderEnhancement(true)
  }
  return loaded
}
