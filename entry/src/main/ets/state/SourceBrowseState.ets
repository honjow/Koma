import { AppStorageV2 } from '@kit.ArkUI'

@ObservedV2
export class SourceBrowseState {
  @Trace hideInLibrary: boolean = false
  @Trace autoHealthEnabled: boolean = false
  @Trace autoHealthIntervalMinutes: number = 60
}

export function connectSourceBrowseState(): SourceBrowseState {
  return AppStorageV2.connect(SourceBrowseState, 'koma_source_browse', () => new SourceBrowseState())!
}
