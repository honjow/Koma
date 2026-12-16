import type { CustomLibraryCategory } from './ComicModels'

export interface CategorySnapshot {
  rows: CustomLibraryCategory[]
  counts: Map<string, number>
}

export interface HostedCategories {
  preview(): CategorySnapshot | undefined
  read(): Promise<CategorySnapshot>
  save(name: string, id: string): Promise<CategorySnapshot>
  remove(id: string): Promise<CategorySnapshot>
  move(id: string, destination: string): Promise<CategorySnapshot>
}

@ObservedV2
export class LibraryCategoryManagementChrome {
  readonly scroller: Scroller = new Scroller()
  @Trace createRequest: number = 0
  @Trace busy: boolean = false
}
