import { READER_RUNTIME_SHAPE_POLICY, ReaderDisplayPolicy, ReaderImagePixelSize, readerReadingShape } from '@reader-kit/core'
import { ReaderLabRequest } from '@reader-kit/ui'
import { ReadingDirection } from '../model/ComicModels'
import { ReaderColumnMode, ReaderPreferences } from '../model/ReaderPreferencesStore'

/** Initial host mapping only; subsequent reader policy belongs to the session. */
export class KomaReaderInitialPolicy {
  /** A partial paged sample is conclusive only if no remaining size can make it a strip. */
  static canStillDetectWebtoon(sizes: Array<ReaderImagePixelSize | undefined>): boolean {
    const tallest: ReaderImagePixelSize = { width: 1, height: READER_RUNTIME_SHAPE_POLICY.strongRatio }
    return readerReadingShape(sizes.map((size: ReaderImagePixelSize | undefined): ReaderImagePixelSize =>
      size ?? tallest)) === 'webtoon'
  }

  static resolveHost(preferences: ReaderPreferences, column: ReaderColumnMode): ReaderDisplayPolicy {
    const policy = new ReaderDisplayPolicy()
    const vertical = preferences.pageMode === 'vertical_page'
    const horizontalContinuous = preferences.pageMode === 'horizontal_continuous_scroll'
    const continuous = horizontalContinuous || preferences.pageMode === 'continuous_scroll' ||
      preferences.readingDirection === ReadingDirection.WEBTOON
    policy.layout = vertical ? 'single' : continuous ? 'continuous' :
      preferences.pageMode === 'double_page' ? 'spread' : 'single'
    policy.continuousAxis = horizontalContinuous ? 'horizontal' : 'vertical'
    policy.automaticPaging = preferences.pageMode === 'auto_page' && policy.layout === 'single' && !vertical
    policy.pagingAxis = vertical ? 'vertical' : 'horizontal'
    policy.direction = preferences.readingDirection === ReadingDirection.RIGHT_TO_LEFT ? 'rtl' : 'ltr'
    policy.spreadLayout = preferences.spreadLayoutMode === 'split' ? 'split' : 'joined'
    policy.firstPageAlone = column === 'even_left'
    policy.splitWidePages = preferences.wideImageMode === 'split_wide_pages'
    policy.rotateWidePages = preferences.wideImageMode === 'rotate_wide_pages'
    // Wide-page preferences stay saved for paged layouts, but never rotate a webtoon.
    policy.rotateWidePagesInContinuous = false
    return policy
  }

  static resolve(preferences: ReaderPreferences, column: ReaderColumnMode,
    request: ReaderLabRequest): ReaderDisplayPolicy {
    const policy = KomaReaderInitialPolicy.resolveHost(preferences, column)
    if (request.entryLayoutOverride === 'single' || request.entryLayoutOverride === 'spread' ||
      request.entryLayoutOverride === 'continuous') {
      policy.layout = request.entryLayoutOverride
      policy.continuousAxis = 'vertical'
      policy.automaticPaging = false
      policy.pagingAxis = 'horizontal'
    }
    if (request.entryDirectionOverride === 'ltr' || request.entryDirectionOverride === 'rtl') {
      policy.direction = request.entryDirectionOverride
    }
    if (request.rotateWidePagesOverride !== null) {
      policy.rotateWidePages = request.rotateWidePagesOverride
      if (request.rotateWidePagesOverride) policy.splitWidePages = false
    }
    return policy
  }
}
