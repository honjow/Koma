import { ReadingPresentationChange } from '../model/ReaderSessionStore'
import { ComicSourceKind } from '../model/ComicModels'

@ObservedV2
class LibraryWorkCoverRevision {
  @Trace value: number = 0
}

@ObservedV2
export class LibraryPageUpdateState {
  @Trace preferencesRevision: number = 0
  // A committed Mihon replacement is consumed with the matching shelf revision.
  @Trace mihonLink?: ReadingPresentationChange = undefined
  private readonly workCovers: Map<string, LibraryWorkCoverRevision> = new Map()

  // Only mounted consumers of this work observe its cover revision. A cover
  // commit leaves shelf membership, sorting, progress and download eligibility intact.
  workCoverRevision(id: string, kind?: ComicSourceKind): number {
    if (kind !== ComicSourceKind.LOCAL_ARCHIVE && kind !== ComicSourceKind.LOCAL_FOLDER) return 0
    let revision = this.workCovers.get(id)
    if (revision === undefined) {
      revision = new LibraryWorkCoverRevision()
      this.workCovers.set(id, revision)
    }
    return revision.value
  }

  publishWorkCovers(ids: string[]): void {
    for (const id of ids) {
      const revision = this.workCovers.get(id)
      if (revision !== undefined) revision.value += 1
    }
  }
}
