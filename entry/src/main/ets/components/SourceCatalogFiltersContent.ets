import { komaToastOptions } from '../theme/KomaPopupOptions'
import { AppStrings } from '../i18n/AppStrings'
import { sourceLanguageName } from '../sourceRuntime/SourceLanguagePresentation'
import { SourceCatalogRating } from '../model/SourceCatalogPresentation'
import { SourceCatalogFilterState, SourceCatalogListStyle, appSourceCatalogFilters } from '../state/SourceCatalogFilterState'
import { KomaModalScaffold } from './KomaModalScaffold'
import { ConciseListRow } from './ui/ConciseListRow'
import { GroupedListSection, ListDivider } from './ui/GroupedListSection'
import { ThemeConstants } from '../theme/ThemeConstants'

export function sourceCatalogRatingLabel(rating: SourceCatalogRating): string {
  if (rating === 'all') return AppStrings.get('common_all')
  if (rating === 'safe') return AppStrings.get('source_pkg_rating_all_ages')
  if (rating === 'suggestive') return AppStrings.get('source_pkg_rating_suggestive')
  if (rating === 'adult') return '18+'
  return AppStrings.get('source_pkg_rating_unknown')
}

function sourceCatalogListStyleLabel(style: SourceCatalogListStyle): string {
  return AppStrings.get(style === 'detailed' ? 'source_catalog_list_detailed' : 'source_catalog_list_compact')
}

@ComponentV2
export struct SourceCatalogFiltersContent {
  @Param filters: SourceCatalogFilterState = appSourceCatalogFilters
  @Param languages: string[] = []
  @Param showAllLanguages: boolean = false
  @Param showRecentSourcesOption: boolean = false
  @Param ratingChoices?: SourceCatalogRating[] = undefined
  @Event ratingLabel: (rating: SourceCatalogRating) => string = sourceCatalogRatingLabel
  @Param hasAdultSources: boolean = false
  @Event languageLabel: (code: string) => string = (code: string): string => sourceLanguageName(code)
  @Event onClose: () => void = () => {}

  @Computed
  private get displayedRating(): SourceCatalogRating {
    return this.filters.filtersForCatalog(this.hasAdultSources).rating
  }

  private setRating(rating: SourceCatalogRating): void {
    void this.filters.setRating(rating).catch((): void => {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: AppStrings.get('source_catalog_filter_save_failed') }))
    })
  }

  private setLanguage(language: string, enabled: boolean): void {
    void this.filters.setLanguage(language, enabled).catch((): void => {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: AppStrings.get('source_catalog_filter_save_failed') }))
    })
  }

  private setShowAdult(enabled: boolean): void {
    void this.filters.setShowAdult(enabled).catch((): void => {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: AppStrings.get('source_catalog_filter_save_failed') }))
    })
  }

  @Builder
  private ListStyleMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(['compact', 'detailed'] as SourceCatalogListStyle[], (style: SourceCatalogListStyle) => {
        MenuItem({ content: sourceCatalogListStyleLabel(style) })
          .selected(this.filters.listStyle === style)
          .onClick(() => {
            select(() => {
              void this.filters.setListStyle(style).catch((): void => {
                this.getUIContext().getPromptAction().showToast(
                  komaToastOptions({ message: AppStrings.get('source_catalog_list_style_save_failed') }))
              })
            })
          })
      }, (style: SourceCatalogListStyle): string => style)
    }
  }

  @Builder
  private RatingMenu(select: (action: () => void) => void) {
    Menu() {
      ForEach(this.ratingChoices ?? (this.hasAdultSources && this.filters.showAdult ? ['all', 'safe', 'suggestive', 'adult', 'unknown'] :
        ['all', 'safe', 'suggestive', 'unknown']) as SourceCatalogRating[], (rating: SourceCatalogRating) => {
        MenuItem({ content: this.ratingLabel(rating) })
          .selected(this.displayedRating === rating)
          .onClick(() => { select(() => { this.setRating(rating) }) })
      }, (rating: SourceCatalogRating) => rating)
    }
  }

  build() {
    KomaModalScaffold({ title: AppStrings.get('common_filter'), onClose: this.onClose,
      contentHorizontalPadding: ThemeConstants.SPACE_MD }) {
      Column({ space: ThemeConstants.SPACE_MD }) {
        GroupedListSection({ inModal: true }) {
          ConciseListRow({ title: AppStrings.get('source_catalog_list_style'),
            trailingText: sourceCatalogListStyleLabel(this.filters.listStyle), trailingDropdown: true,
            dropdownMenuEnabled: true, isEnabled: this.filters.loaded,
            dropdownMenuBuilder: (select: (action: () => void) => void) => { this.ListStyleMenu(select) } })
          if (this.showRecentSourcesOption && this.filters.loaded) {
            ListDivider()
            ConciseListRow({ title: AppStrings.get('browse_show_recent_sources'), hasSwitch: true,
              checked: this.filters.showRecentSources, switchAction: (enabled: boolean): void => {
                void this.filters.setShowRecentSources(enabled).catch((): void => {
                  this.getUIContext().getPromptAction().showToast(
                    komaToastOptions({ message: AppStrings.get('source_catalog_filter_save_failed') }))
                })
              } })
          }
          ListDivider()
          ConciseListRow({ title: AppStrings.get('source_pkg_content_rating'),
            trailingText: this.ratingLabel(this.displayedRating), trailingDropdown: true, dropdownMenuEnabled: true,
            dropdownMenuBuilder: (select: (action: () => void) => void) => { this.RatingMenu(select) } })
          if (this.hasAdultSources) {
            ListDivider()
            ConciseListRow({ title: AppStrings.get('source_catalog_show_adult'), hasSwitch: true, checked: this.filters.showAdult,
              isEnabled: this.filters.loaded, switchAction: (enabled: boolean): void => { this.setShowAdult(enabled) } })
          }
        }
        GroupedListSection({ inModal: true, title: AppStrings.get('source_catalog_languages') }) {
          if (this.showAllLanguages && this.languages.length > 0) {
            ConciseListRow({ title: AppStrings.get('common_all'), hasSwitch: true, checked: this.filters.allLanguages,
              switchAction: (enabled: boolean): void => {
                if (enabled === this.filters.allLanguages) return
                void this.filters.setAllLanguages(enabled).catch((): void => {
                  this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: AppStrings.get('source_catalog_filter_save_failed') }))
                })
              } })
            ListDivider()
          }
          ForEach(this.languages, (language: string, index: number) => {
            if (index > 0) { ListDivider() }
            ConciseListRow({ title: this.languageLabel(language) || AppStrings.get('source_catalog_language_unknown'),
              hasSwitch: true, checked: this.filters.languageSelected(language),
              switchAction: (enabled: boolean): void => { this.setLanguage(language, enabled) } })
          }, (language: string) => language)
        }
      }
      .width('100%')
    }
  }
}
