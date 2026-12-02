import { AppStrings } from '../i18n/AppStrings'
import { ReleaseNotesEntry } from '../model/AppRelease'
import { SourceIndexChangelog } from '../sourceRuntime/SourceIndexMetadata'
import { cachedSourceReleaseNotes, loadSourceReleaseNotes, SourceReleaseNote } from '../sourceRuntime/SourceReleaseChangelog'
import { ThemeConstants } from '../theme/ThemeConstants'
import { ReleaseNotesPager } from './ReleaseNotesPager'
import { ConciseListRow } from './ui/ConciseListRow'

@ComponentV2
export struct SourcePackageChangelog {
  @Require @Param reference: SourceIndexChangelog
  @Require @Param indexUrl: string
  @Require @Param sourceId: string
  @Require @Param targetVersion: string
  @Local private state: 'loading' | 'ready' | 'failed' = 'loading'
  @Local private notes: SourceReleaseNote[] = []
  private revision: number = 0

  @Computed
  private get releasePages(): ReleaseNotesEntry[] {
    return this.notes.map((note: SourceReleaseNote): ReleaseNotesEntry => ({
      tagName: 'v' + note.version,
      body: note.changes.join('\n'),
    }))
  }

  aboutToAppear(): void {
    void this.load()
  }

  aboutToDisappear(): void {
    this.revision += 1
  }

  @Monitor('reference', 'indexUrl', 'sourceId', 'targetVersion')
  private refresh(): void {
    void this.load()
  }

  private async load(): Promise<void> {
    const revision = ++this.revision
    const cached = cachedSourceReleaseNotes(this.indexUrl, this.sourceId, this.reference, this.targetVersion)
    if (cached !== undefined) {
      this.notes = cached
      this.state = 'ready'
      return
    }
    this.state = 'loading'
    this.notes = []
    try {
      const notes = await loadSourceReleaseNotes(this.indexUrl, this.sourceId, this.reference, this.targetVersion)
      if (this.revision === revision) {
        this.notes = notes
        this.state = 'ready'
      }
    } catch (_error) {
      if (this.revision === revision) this.state = 'failed'
    }
  }

  build() {
    Column() {
      if (this.state === 'loading') {
        ConciseListRow({ title: AppStrings.get('common_loading'), showChevron: false })
      } else if (this.state === 'failed') {
        ConciseListRow({ title: AppStrings.get('source_pkg_changelog_failed'),
          actionButtonText: AppStrings.get('common_retry'), showChevron: false,
          actionButtonAction: (): void => { void this.load() } })
      } else if (this.notes.length === 0) {
        ConciseListRow({ title: AppStrings.get('source_pkg_changelog_empty'), showChevron: false })
      } else {
        ReleaseNotesPager({
          releases: this.releasePages,
          plainTextBullets: true,
          contentMaxHeight: '100%',
          focusRailImage: $r('app.media.release_notes_focus_rail'),
        })
          .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
    .padding({ top: ThemeConstants.SPACE_MD, bottom: ThemeConstants.SPACE_MD })
    .alignItems(HorizontalAlign.Start)
  }
}
