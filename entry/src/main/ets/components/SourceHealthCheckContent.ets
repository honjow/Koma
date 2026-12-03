import { AppStrings } from '../i18n/AppStrings'
import { SourceHealthCheck, SourceHealthStage } from '../model/SourceHealthCheck'
import { ThemeConstants } from '../theme/ThemeConstants'
import { KomaModalContent } from './KomaModalScaffold'
import { ConciseListRow } from './ui/ConciseListRow'
import { GroupedListSection, ListDivider } from './ui/GroupedListSection'

@ComponentV2
export struct SourceHealthCheckContent {
  @Require @Param check: SourceHealthCheck
  @Require @Param scroller: Scroller
  @Param sourceEnabled: boolean = true

  @Builder
  private ResultRow(label: string, stage: SourceHealthStage) {
    ConciseListRow({ title: AppStrings.get(label),
      subtitle: this.check.stageText(stage),
      subtitleMaxLines: 6,
      showChevron: false })
  }

  build() {
    KomaModalContent() {
      List({ space: ThemeConstants.SPACE_LG, scroller: this.scroller }) {
        ListItem() {
          GroupedListSection({ inModal: true }) {
            this.ResultRow('tab_browse', 'browse')
            ListDivider()
            this.ResultRow('source_health_catalog', 'catalog')
            ListDivider()
            this.ResultRow('source_health_reading', 'reading')
          }
        }
        ListItem() {
          GroupedListSection({ inModal: true }) {
            ConciseListRow({ title: AppStrings.get('source_health_check_catalog'),
              subtitle: AppStrings.get(this.sourceEnabled ? 'source_health_catalog_sample' : 'source_pkg_disabled'),
              isEnabled: this.sourceEnabled && this.check.stage === 'idle', showChevron: false,
              action: (): void => { void this.check.run(false) } })
            ListDivider()
            ConciseListRow({ title: AppStrings.get('source_health_check_reading'),
              subtitle: AppStrings.get('source_health_reading_sample'),
              isEnabled: this.sourceEnabled && this.check.stage === 'idle', showChevron: false,
              action: (): void => { void this.check.run(true) } })
          }
        }
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .clip(false)
      .contentEndOffset(ThemeConstants.SPACE_XL)
      .edgeEffect(EdgeEffect.Spring, { alwaysEnabled: true })
    }
  }
}
