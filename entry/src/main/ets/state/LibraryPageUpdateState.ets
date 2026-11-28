import { ReadingPresentationChange } from '../model/ReaderSessionStore'

@ObservedV2
export class LibraryPageUpdateState {
  @Trace preferencesRevision: number = 0
  // A committed Mihon replacement is consumed with the matching shelf revision.
  @Trace mihonLink?: ReadingPresentationChange = undefined
}
