import { PrivateLibraryRoute } from './PrivateLibraryDisplay'
import { SuwayomiManga, SuwayomiSource } from '../remote/SuwayomiModels'

export type SuwayomiScreen = 'home' | 'library' | 'manga' | 'membership' | 'categories' | 'sources' | 'source' |
  'extensions' | 'downloads' | 'updates'

@ObservedV2
export class SuwayomiVisibility {
  @Trace shown: boolean = false
  @Trace visits: number = 0

  show(): void {
    this.shown = true
    this.visits++
  }

  hide(): void {
    this.shown = false
  }
}

export interface SuwayomiRoute extends PrivateLibraryRoute {
  screen?: SuwayomiScreen
  visibility?: SuwayomiVisibility
  title?: string
  expectedServerId?: string
  categoryId?: number
  mangaId?: number
  resumeChapterId?: string
  source?: SuwayomiSource
  onMangaChanged?: (manga: SuwayomiManga) => void
}
