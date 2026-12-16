import { PrivateLibraryState, PrivateLibraryStatus } from '../components/PrivateLibraryState'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { ConciseListRow } from '../components/ui/ConciseListRow'
import { GroupedListRowSurface, ListDivider, SectionHeader } from '../components/ui/GroupedListSection'
import { KomaModalScaffold } from '../components/KomaModalScaffold'
import { komaModalCardSurface } from '../theme/KomaPopupOptions'
import { KomaFormTextField } from '../components/ui/KomaFormTextField'
import { AppStrings } from '../i18n/AppStrings'
import { SuwayomiClient } from '../remote/SuwayomiClient'
import { SuwayomiFilter, SuwayomiFilterChange, SuwayomiSort, SuwayomiTriState } from '../remote/SuwayomiModels'
import { ThemeConstants } from '../theme/ThemeConstants'

function s(key: string): string {
  return AppStrings.get(key)
}

interface FilterRow {
  key: string
  group?: number
  position: number
  item: SuwayomiFilter
}

@ComponentV2
export struct SuwayomiFilters {
  @Require @Param sourceId: string
  @Require @Param initial: SuwayomiFilterChange[]
  @Require @Param client: SuwayomiClient
  @Event onClose: () => void = () => {}
  @Event onApply: (changes: SuwayomiFilterChange[]) => void = () => {}
  @Local private status: PrivateLibraryStatus = new PrivateLibraryStatus('Suwayomi')
  @Local private rows: FilterRow[] = []
  @Local private changes: SuwayomiFilterChange[] = []
  @Local private loading: boolean = true
  @Local private expanded: string = ''
  private epoch: number = 0

  aboutToAppear(): void {
    this.changes = this.initial.slice()
    void this.load()
  }

  aboutToDisappear(): void {
    this.epoch++
  }

  private async load(): Promise<void> {
    const epoch = ++this.epoch
    this.loading = true
    try {
      const filters = await this.client.filters(this.sourceId)
      if (epoch !== this.epoch) return
      const rows: FilterRow[] = []
      // Position is the original index, including headers and separators.
      // A group can submit multiple independent child changes.
      filters.forEach((item: SuwayomiFilter, position: number): void => {
        rows.push({ key: String(position), item, position })
        item.filters?.forEach((child: SuwayomiFilter, index: number): void => {
          rows.push({ key: position + '.' + index, item: child, position: index, group: position })
        })
      })
      this.rows = rows
    } catch (error) {
      if (epoch === this.epoch) this.status.fail('common_load_failed', () => this.load(), error as Error)
    } finally {
      if (epoch === this.epoch) this.loading = false
    }
  }

  private boundary(index: number): boolean {
    const type = this.rows[index]?.item.__typename
    return !type || type === 'HeaderFilter' || type === 'GroupFilter' || type === 'SeparatorFilter'
  }

  private matches(row: FilterRow, change: SuwayomiFilterChange): boolean {
    return row.group === undefined ? change.position === row.position && change.groupChange === undefined :
      change.position === row.group && change.groupChange?.position === row.position
  }

  private value(row: FilterRow): SuwayomiFilterChange | undefined {
    const found = this.changes.find((change: SuwayomiFilterChange): boolean => this.matches(row, change))
    return found?.groupChange ?? found
  }

  private isDefault(item: SuwayomiFilter, value: SuwayomiFilterChange): boolean {
    if (value.checkBoxState !== undefined) return value.checkBoxState === (item.check ?? false)
    if (value.textState !== undefined) return value.textState === (item.text ?? '')
    if (value.triState !== undefined) return value.triState === (item.tri ?? 'IGNORE')
    if (value.selectState !== undefined) return value.selectState === item.selected
    return !!value.sortState && item.sort?.index === value.sortState.index &&
      item.sort?.ascending === value.sortState.ascending
  }

  private set(row: FilterRow, value: SuwayomiFilterChange): void {
    // Count only deviations from the extension's defaults, including when
    // one child is reset while another filter in the same group stays active.
    const next = this.changes.filter((change: SuwayomiFilterChange): boolean => !this.matches(row, change))
    if (!this.isDefault(row.item, value)) {
      next.push(row.group === undefined ? value : { position: row.group, groupChange: value })
    }
    this.changes = next
  }

  private tri(row: FilterRow): SuwayomiTriState {
    return this.value(row)?.triState ?? row.item.tri ?? 'IGNORE'
  }

  private sort(row: FilterRow): SuwayomiSort | undefined {
    return this.value(row)?.sortState ?? row.item.sort
  }

  private selected(row: FilterRow): number {
    return row.item.__typename === 'SortFilter' ? this.sort(row)?.index ?? -1 :
      this.value(row)?.selectState ?? row.item.selected ?? -1
  }

  private selectionLabel(row: FilterRow): string {
    const label = row.item.values?.[this.selected(row)] ?? ''
    const sort = this.sort(row)
    return label && sort ? label + (sort.ascending ? ' ↑' : ' ↓') : label
  }

  private choose(row: FilterRow, index: number): void {
    if (row.item.__typename === 'SortFilter') {
      const sort = this.sort(row)
      this.set(row, { position: row.position, sortState: { index, ascending: sort?.index === index ? !sort.ascending : true } })
    } else this.set(row, { position: row.position, selectState: index })
    this.expanded = ''
  }

  @Builder
  private Field(row: FilterRow) {
    if (row.item.__typename === 'TextFilter') {
      Column() {
        KomaFormTextField({ label: row.item.name, wrapLabel: true, value: this.value(row)?.textState ?? row.item.text ?? '',
          change: (text: string): void => { this.set(row, { position: row.position, textState: text }) } })
      }.width('100%').padding(ThemeConstants.SPACE_MD)
    } else if (row.item.__typename === 'CheckBoxFilter') {
      ConciseListRow({ title: row.item.name, wrapTitle: true, showChevron: false,
        selectionChecked: this.value(row)?.checkBoxState ?? row.item.check ?? false, action: (): void => {
          this.set(row, { position: row.position, checkBoxState: !(this.value(row)?.checkBoxState ?? row.item.check) })
        } })
    } else if (row.item.__typename === 'TriStateFilter') {
      ConciseListRow({ title: row.item.name, wrapTitle: true, showChevron: false,
        trailingText: s(this.tri(row) === 'INCLUDE' ? 'suwayomi_include' :
          (this.tri(row) === 'EXCLUDE' ? 'suwayomi_exclude' : 'suwayomi_ignore')), action: (): void => {
          const state = this.tri(row)
          this.set(row, { position: row.position, triState: state === 'IGNORE' ? 'INCLUDE' :
            (state === 'INCLUDE' ? 'EXCLUDE' : 'IGNORE') })
        } })
    } else if (row.item.__typename === 'SelectFilter' || row.item.__typename === 'SortFilter') {
      Column() {
        ConciseListRow({ title: row.item.name, wrapTitle: true, trailingText: this.selectionLabel(row),
          action: (): void => { this.expanded = this.expanded === row.key ? '' : row.key } })
        if (this.expanded === row.key) {
          ForEach(row.item.values ?? [], (option: string, index: number) => {
            ListDivider()
            ConciseListRow({ title: option, wrapTitle: true, showChevron: false, selectionChecked: this.selected(row) === index,
              action: (): void => { this.choose(row, index) } })
          }, (_option: string, index: number): string => row.key + '-' + index)
        }
      }
    }
  }

  build() {
    KomaModalScaffold({
      title: s('common_filter'), contentOwnsScrolling: true,
      confirmLabel: s('tab_search'), confirmPlacement: 'footer',
      confirmEnabled: !this.loading && !this.status.blocking() && this.rows.length > 0,
      additionalActions: [{ content: { label: s('common_reset'), icon: $r('sys.symbol.arrow_counterclockwise'),
        isEnabled: this.changes.length > 0,
        action: (): void => { this.changes = []; this.expanded = '' } } }],
      onClose: this.onClose, onConfirm: (): void => { this.onApply(this.changes) },
    }) {
      if (this.loading || this.status.blocking()) {
        PrivateLibraryState({ inline: true, failure: this.status.failure, loading: this.loading || this.status.retrying,
          onRetry: (): void => { void this.status.retry() } })
      } else if (!this.rows.length) {
        PrivateLibraryState({ inline: true, title: s('suwayomi_no_filters') })
      } else {
        SecondaryListScaffold({ listSpace: 0, inModal: true }) {
          Repeat<FilterRow>(this.rows)
            .each((row: RepeatItem<FilterRow>) => {
              ListItem() {
                if (this.boundary(row.index)) {
                  if (row.item.item.name && row.item.item.__typename !== 'SeparatorFilter') {
                    SectionHeader({ title: row.item.item.name })
                    .margin({ top: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_XS })
                  } else {
                    Blank().height(ThemeConstants.SPACE_MD)
                  }
                } else {
                  GroupedListRowSurface({ surfaceColor: komaModalCardSurface(),
                    first: this.boundary(row.index - 1), last: this.boundary(row.index + 1) }) {
                    this.Field(row.item)
                    if (!this.boundary(row.index + 1)) ListDivider()
                  }
                }
              }.zIndex(this.rows.length - row.index)
            })
            .key((row: FilterRow): string => row.key)
            .virtualScroll({ reusable: false })
        }
      }
    }
  }
}
