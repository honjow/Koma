import { common } from '@kit.AbilityKit'
import { sourceBrowseLayoutRecords } from '../model/MigratedPreferenceRecords'
import { SourceBrowseLayout } from '../model/SourceBrowseLayoutPreferences'
import type { FootprintWork } from '../model/FootprintTimeline'

export interface PrivateLibraryRoute {
  display?: PrivateLibraryDisplay
}

// A destination, including a second instance of the same provider, owns its own
// viewport. Only the user's last layout choice is shared by that server.
@ObservedV2
export class PrivateLibraryDisplay {
  readonly scroller: Scroller = new Scroller()
  @Trace layout: SourceBrowseLayout = 'list'
  @Trace canSwitch: boolean = false
  changeLayout?: (layout: SourceBrowseLayout) => void
  private key: string = ''
  private saving: boolean = false

  // Data and navigation visibility can arrive in either order. Consume
  // this visit once, even if recording is currently paused or incognito.
  work?: FootprintWork
  visitId?: string
  private visible?: (work: FootprintWork) => string

  show(record: (work: FootprintWork) => string): void {
    this.visible = record
    if (this.work && this.visitId === undefined) this.visitId = record(this.work)
  }

  hide(): void { this.visible = undefined }

  present(work?: FootprintWork): void {
    if (!work || this.visitId !== undefined) return
    this.work = work
    if (this.visible) this.visitId = this.visible(work)
  }

  bind(context: common.Context, serverId: string): void {
    this.key = 'private-library:' + serverId
    try {
      const records = sourceBrowseLayoutRecords.prepared(context.filesDir)
      this.layout = records?.get(this.key) === '"grid"' ? 'grid' : 'list'
    } catch (_error) {
      this.layout = 'list'
    }
  }

  /** @throws The title bar reports a failed write without changing the layout. */
  async toggle(context: common.Context): Promise<void> {
    if (this.saving || !this.canSwitch || !this.changeLayout || !this.key) return
    this.saving = true
    const layout: SourceBrowseLayout = this.layout === 'list' ? 'grid' : 'list'
    try {
      const records = await sourceBrowseLayoutRecords.prepare(context)
      records.put(this.key, JSON.stringify(layout))
      this.changeLayout?.(layout)
    } finally {
      this.saving = false
    }
  }
}
