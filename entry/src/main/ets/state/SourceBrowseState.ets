import { AppStorageV2 } from '@kit.ArkUI'

export const DEFAULT_SOURCE_AUTO_HEALTH_ENABLED: boolean = true
export const DEFAULT_SOURCE_AUTO_HEALTH_INTERVAL_MINUTES: number = 60
export type BrowseRootSection = 'libraries' | 'sources'

@ObservedV2
export class SourceBrowseState {
  @Trace hideInLibrary: boolean = false
  @Trace autoHealthEnabled: boolean = DEFAULT_SOURCE_AUTO_HEALTH_ENABLED
  @Trace autoHealthIntervalMinutes: number = DEFAULT_SOURCE_AUTO_HEALTH_INTERVAL_MINUTES
  @Trace rootSection: BrowseRootSection = 'libraries'
  @Trace pendingRootSection?: BrowseRootSection = undefined

  get displayedRootSection(): BrowseRootSection {
    return this.pendingRootSection ?? this.rootSection
  }
}

export function connectSourceBrowseState(): SourceBrowseState {
  return AppStorageV2.connect(SourceBrowseState, 'koma_source_browse', () => new SourceBrowseState())!
}
