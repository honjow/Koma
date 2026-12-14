import { UIContext } from '@kit.ArkUI'
import { connectLayoutSafeArea } from '../state/LayoutSafeAreaState'
import { connectMangaDetailTransition, MangaDetailReturnLayout } from '../state/MangaDetailTransitionState'
import { MangaDetailTransitionCoverSource } from '../state/MangaDetailTransitionCoverSource'
import { ReadButtonBounds, ReaderCardEntry, readerCardBounds } from '../state/ReaderEntrySurface'
import { ThemeConstants } from '../theme/ThemeConstants'
import { MANGA_DETAIL_ROOT_TABS_ID, MangaDetailTransitionCoordinator } from './MangaDetailTransitionCoordinator'

// #491. History keeps its key across dates. An update belongs to one chapter
// and occurrence, even when the neighbouring artwork is identical. Never
// use a RepeatItem, an index or an old rectangle as a landing target.
export function recordCardId(surface: string, key: string): string {
  return MangaDetailTransitionCoordinator.sourceId(surface, 'record', key)
}

export interface ReadingRecordSurface {
  record: Object
  radius: number | BorderRadiuses
}

export class ReadingRecordTransition {
  private readonly ui: UIContext
  private readonly surface: string
  private readonly card: string
  private readonly resolve: () => ReadingRecordSurface | undefined

  constructor(ui: UIContext, surface: string, key: string, resolve: () => ReadingRecordSurface | undefined) {
    this.ui = ui
    this.surface = surface
    this.card = recordCardId(surface, key)
    this.resolve = resolve
  }

  private bounds(row?: ReadingRecordSurface): ReadButtonBounds | undefined {
    if (!row) return undefined
    const safe = connectLayoutSafeArea()
    return readerCardBounds(this.ui, this.card, row.radius, safe.topAvoidHeight + ThemeConstants.TITLE_BAR_HEIGHT,
      this.surface === MANGA_DETAIL_ROOT_TABS_ID ? ThemeConstants.FLOATING_TAB_BAR_CLEARANCE : safe.bottomAvoidHeight)
  }

  reader(owner?: Object): ReaderCardEntry {
    return new ReaderCardEntry((): ReadButtonBounds | undefined => this.bounds(this.resolve()), owner)
  }

  detail(source: MangaDetailTransitionCoverSource, navigate: () => void): void {
    // A partially covered row can still be tapped. Keep the ordinary route
    // when there is no whole card to hand to the shared transition.
    const row = this.resolve()
    if (!row) return
    const initial = this.bounds(row)
    if (!initial) {
      navigate()
      return
    }
    const refresh = (): MangaDetailReturnLayout => {
      const current = this.resolve()
      if (!current) return MangaDetailReturnLayout.SOURCE_NOT_VISIBLE
      const target = this.bounds(current)
      if (!target) return MangaDetailReturnLayout.SOURCE_NOT_VISIBLE
      // The detail snapshot includes the entire page. Keeping it after a
      // chapter moves would show its old neighbours until the last frame.
      if (current.record !== row.record || target.left !== initial.left || target.bottom !== initial.bottom ||
        target.width !== initial.width || target.height !== initial.height) {
        const transition = connectMangaDetailTransition()
        if (transition.sourceComponentId === this.card) transition.sourceSurfaceRadius = current.radius
        return MangaDetailReturnLayout.CHANGED
      }
      return MangaDetailReturnLayout.UNCHANGED
    }
    MangaDetailTransitionCoordinator.open(this.ui, this.card, navigate, this.surface, this.card + '-cover', source,
      (): boolean => this.resolve() !== undefined, refresh,
      { radius: row.radius, background: ThemeConstants.CARD })
  }
}
