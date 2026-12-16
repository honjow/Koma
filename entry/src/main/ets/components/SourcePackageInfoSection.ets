import { AppStrings } from '../i18n/AppStrings'
import { ConciseListRow } from './ui/ConciseListRow'
import { GroupedListSection, ListDivider } from './ui/GroupedListSection'

// Identity artwork and release links come from the package provider.
// Omit metadata not supplied by that provider.
@ComponentV2
export struct SourcePackageInfoSection {
  @Param author: string = ''
  @Param @Require rating: string
  @Param minVersion: string = ''
  @BuilderParam @Require identity: () => void
  @BuilderParam @Require additional: () => void

  build() {
    GroupedListSection({ inModal: true, title: AppStrings.get('source_pkg_information_section') }) {
      this.identity()
      ListDivider()
      if (this.author.trim().length > 0) {
        ConciseListRow({ title: AppStrings.get('source_pkg_author'), subtitle: this.author, showChevron: false })
        ListDivider()
      }
      ConciseListRow({ title: AppStrings.get('source_pkg_content_rating'), subtitle: this.rating, showChevron: false })
      if (this.minVersion.length > 0) {
        ListDivider()
        ConciseListRow({ title: AppStrings.get('source_pkg_min_app_version'), subtitle: this.minVersion, showChevron: false })
      }
      this.additional()
    }
  }
}
