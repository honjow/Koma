import { common } from '@kit.AbilityKit'
import { SuwayomiSourceRow, suwayomiLanguage } from '../components/SuwayomiSourceRow'
import { PrivateLibraryState, PrivateLibraryStatus } from '../components/PrivateLibraryState'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { ConciseListRow } from '../components/ui/ConciseListRow'
import { GroupedListRowSurface, GroupedListSection, ListDivider } from '../components/ui/GroupedListSection'
import { KomaSearchField } from '../components/KomaSearchField'
import { AppStrings } from '../i18n/AppStrings'
import { RemoteServerStore } from '../model/RemoteServerStore'
import { PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'
import { SuwayomiClient } from '../remote/SuwayomiClient'
import { SuwayomiCategory, SuwayomiSource } from '../remote/SuwayomiModels'
import { SuwayomiRoute, SuwayomiScreen, SuwayomiVisibility } from '../state/SuwayomiNavigation'
import { ThemeConstants } from '../theme/ThemeConstants'
import { SuwayomiCatalog } from './SuwayomiCatalog'
import { SuwayomiManagement } from './SuwayomiManagement'

function s(key: string): string {
  return AppStrings.get(key)
}

@ComponentV2
export struct SuwayomiBrowsePage {
  @Require @Param params: SuwayomiRoute
  @Param routeVisibility: SuwayomiVisibility = new SuwayomiVisibility()
  @Event onNavigate: (target: SuwayomiRoute) => void = () => {}
  @Local private client?: SuwayomiClient
  @Local private categories: SuwayomiCategory[] = []
  @Local private sources: SuwayomiSource[] = []
  @Local private status: PrivateLibraryStatus = new PrivateLibraryStatus('Suwayomi')
  @Local private query: string = ''
  private epoch: number = 0

  aboutToAppear(): void {
    void this.load()
  }

  aboutToDisappear(): void {
    this.epoch++
  }

  @Monitor('routeVisibility.visits')
  private onReturn(): void {
    const screen = this.params.screen ?? 'home'
    if (this.routeVisibility.visits > 1 && (screen === 'home' || screen === 'sources')) void this.load()
  }

  private async load(): Promise<void> {
    const epoch = ++this.epoch
    try {
      const store = new RemoteServerStore(this.getUIContext().getHostContext() as common.UIAbilityContext)
      const record = await store.loadSuwayomi()
      if (!record || (this.params.expectedServerId && this.params.expectedServerId !== record.server.id)) {
        throw new PrivateLibraryRequestError('credentials')
      }
      const client = store.createSuwayomiClient(record)
      const screen = this.params.screen ?? 'home'
      const categories = screen === 'home' ? await client.categories() : []
      const sources = screen === 'sources' ? await client.sources() : []
      if (epoch !== this.epoch) return
      this.status.failure = undefined
      this.categories = categories
      this.sources = sources
      this.client = client
    } catch (error) {
      if (epoch === this.epoch) this.status.fail('common_load_failed', () => this.load(), error as Error)
    }
  }

  private visit(screen: SuwayomiScreen, title: string, categoryId?: number): void {
    this.onNavigate({ screen, title, categoryId, expectedServerId: this.client?.serverId })
  }

  @Computed
  private get filteredSources(): SuwayomiSource[] {
    const term = this.query.trim().toLowerCase()
    return this.sources.filter((source: SuwayomiSource): boolean =>
      !term || (source.name + ' ' + source.lang + ' ' + suwayomiLanguage(source.lang)).toLowerCase().includes(term))
  }

  @Builder
  private Destination(screen: SuwayomiScreen, title: string, icon: Resource) {
    ConciseListRow({ title, leadingIcon: icon, wrapTitle: true,
      action: (): void => { this.visit(screen, title) } })
  }

  @Builder
  private Home() {
    SecondaryListScaffold() {
      ListItem() {
        GroupedListSection() {
          this.Destination('library', s('suwayomi_library'), $r('sys.symbol.books_vertical_fill'))
          ListDivider()
          this.Destination('sources', s('suwayomi_sources'), $r('sys.symbol.compass'))
        }
      }
      ListItem() {
        GroupedListSection({ title: s('source_pkg_management_section') }) {
          this.Destination('extensions', s('suwayomi_extensions'), $r('sys.symbol.square_grid_2x2'))
          ListDivider()
          this.Destination('downloads', s('suwayomi_downloads'), $r('sys.symbol.arrow_down_to_line'))
          ListDivider()
          this.Destination('updates', s('suwayomi_updates'), $r('sys.symbol.arrow_clockwise'))
        }
      }
      ListItem() {
        GroupedListSection({ title: s('library_action_categories'),
          actionLabel: s('settings_row_library_categories_title'),
          action: (): void => { this.visit('categories', s('suwayomi_categories')) } }) {
          ForEach(this.categories, (category: SuwayomiCategory, index: number) => {
            if (index > 0) ListDivider()
            ConciseListRow({ title: category.isDefaultCategory ? s('library_category_uncategorized') : category.name,
              wrapTitle: true, leadingIcon: $r('sys.symbol.folder'), action: (): void => {
                this.visit('library', category.isDefaultCategory ? s('library_category_uncategorized') : category.name, category.id)
              } })
          }, (category: SuwayomiCategory): string => category.id + ':' + category.name)
        }
      }
    }
  }

  @Builder
  private Sources() {
    SecondaryListScaffold() {
      ListItem() {
        KomaSearchField({ placeholder: s('source_search_placeholder'), value: this.query,
          change: (value: string): void => { this.query = value } })
          .padding({ bottom: ThemeConstants.SPACE_SM })
      }
      if (this.filteredSources.length === 0) {
        ListItem() {
          PrivateLibraryState({ inline: true, title: s(this.query.trim() ? 'suwayomi_no_matches' : 'suwayomi_no_sources'),
            message: this.query.trim() ? '' : s('suwayomi_sources_hint') })
        }
      }
      if (this.filteredSources.length > 0) {
        ListItemGroup({ space: 0 }) {
          Repeat<SuwayomiSource>(this.filteredSources)
            .each((row: RepeatItem<SuwayomiSource>) => {
              ListItem() {
                GroupedListRowSurface({ first: row.index === 0, last: row.index === this.filteredSources.length - 1 }) {
                  SuwayomiSourceRow({ server: this.client!.serverId, icon: row.item.iconUrl, title: row.item.name,
                    subtitle: suwayomiLanguage(row.item.lang), adult: row.item.contentWarning === 'NSFW', action: (): void => {
                      this.onNavigate({ screen: 'source', source: row.item, title: row.item.name,
                        expectedServerId: this.client?.serverId })
                    } })
                }
              }
            })
            .key((row: SuwayomiSource): string => row.id)
            .virtualScroll()
        }
        .divider({ strokeWidth: 0.5, color: ThemeConstants.DIVIDER,
          startMargin: ThemeConstants.LIST_SECTION_INSET + ThemeConstants.SPACE_LG, endMargin: ThemeConstants.LIST_SECTION_INSET })
      }
    }
  }

  build() {
    if (this.status.blocking() || !this.client) {
      PrivateLibraryState({ failure: this.status.failure, loading: !this.status.failure,
        onRetry: (): void => { void this.status.retry() } })
    } else if (!this.params.screen || this.params.screen === 'home') {
      this.Home()
    } else if (this.params.screen === 'sources') {
      this.Sources()
    } else if (this.params.screen === 'library' || this.params.screen === 'source') {
      SuwayomiCatalog({ client: this.client, params: this.params, routeVisibility: this.routeVisibility,
        onNavigate: this.onNavigate })
    } else {
      SuwayomiManagement({ client: this.client, params: this.params, routeVisibility: this.routeVisibility, onNavigate: this.onNavigate })
    }
  }
}
