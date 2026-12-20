import type { SourceSelectionFilterContext } from '../viewmodel/MangaMigrationProvider'
import { SourceFilter } from '../model/SourceModels'
import { SourceFilterControlValue, SourceFilterControlValues } from '../components/SourceFilterControls'
import { SourceFiltersSheetScaffold } from '../components/SourceFiltersSheetScaffold'
import { PrivateLibraryState, PrivateLibraryStatus } from '../components/PrivateLibraryState'
import { komaShowToast, komaToastOptions } from '../theme/KomaPopupOptions'
import { AppStrings } from '../i18n/AppStrings'
import { SuwayomiSourceFeed } from '../viewmodel/SuwayomiSourceFeed'
import { SuwayomiFilter, SuwayomiFilterChange, SuwayomiTriState } from '../remote/SuwayomiModels'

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
  @Require @Param feed: SuwayomiSourceFeed
  @Event onClose: () => void = () => {}
  @Event onApply: (changes: SuwayomiFilterChange[]) => void = () => {}
  @Local private status: PrivateLibraryStatus = new PrivateLibraryStatus('Suwayomi')
  @Local private rows: FilterRow[] = []
  @Local private changes: SuwayomiFilterChange[] = []
  @Local private loading: boolean = true
  private epoch: number = 0
  private schema?: SuwayomiFilter[]
  @Local private confirming: boolean = false

  aboutToAppear(): void {
    this.changes = this.feed.filters.slice()
    const known = this.feed.openFilters()
    if (known !== undefined) {
      this.setRows(known)
      this.loading = false
      const epoch = this.epoch
      void this.feed.validatingFilters()?.then((): void => {
        if (this.epoch === epoch && !this.confirming) this.refreshRows()
      })
    } else {
      void this.load()
    }
  }

  aboutToDisappear(): void {
    this.epoch++
  }

  private setRows(filters: SuwayomiFilter[]): void {
    this.changes = this.changes.filter((change): boolean => this.feed.filterStillMatches(change, this.schema))
    this.schema = filters
    const rows: FilterRow[] = []
    // Position is the original index, including headers and separators.
    // A group can submit multiple independent child changes.
    filters.forEach((item: SuwayomiFilter, position: number): void => {
      // A new field at the same position must not inherit the old input
      // draft, menu options, or the previous control's event closure.
      const key = position + ':' + JSON.stringify(item)
      rows.push({ key, item, position })
      item.filters?.forEach((child: SuwayomiFilter, index: number): void => {
        const childKey = position + '.' + index + ':' + JSON.stringify([item.name, JSON.stringify(child)])
        rows.push({ key: childKey, item: child, position: index, group: position })
      })
    })
    this.rows = rows
  }

  private async load(): Promise<void> {
    const epoch = ++this.epoch
    this.loading = true
    try {
      const filters = await this.feed.readFilters()
      if (epoch !== this.epoch) return
      this.setRows(filters)
    } catch (error) {
      if (epoch === this.epoch) this.status.fail('common_load_failed', () => this.load(), error as Error)
    } finally {
      if (epoch === this.epoch) this.loading = false
    }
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

  // Display values are keyed by the original positions, never by translated
  // names. Extensions can repeat a label within a group or across groups.
  @Computed
  private get controls(): SourceFilter[] {
    const result: SourceFilter[] = []
    for (const row of this.rows) {
      const field = row.item
      const id = row.key
      const name = field.name
      if (field.__typename === 'CheckBoxFilter') {
        result.push({ id, name, type: 'check' })
      } else if (field.__typename === 'TextFilter') {
        result.push({ id, name, type: 'text' })
      } else if (field.__typename === 'TriStateFilter') {
        result.push({ id, name, type: 'select', optionIds: ['IGNORE', 'INCLUDE', 'EXCLUDE'],
          options: [s('suwayomi_ignore'), s('suwayomi_include'), s('suwayomi_exclude')] })
      } else if (field.__typename === 'SelectFilter') {
        result.push({ id, name, type: 'select', options: field.values,
          optionIds: field.values?.map((_value: string, index: number): string => String(index)) })
      } else if (field.__typename === 'SortFilter') {
        const options: string[] = []
        const optionIds: string[] = []
        field.values?.forEach((label: string, index: number): void => {
          options.push(label + ' ↑', label + ' ↓')
          optionIds.push(index + '+', index + '-')
        })
        result.push({ id, name, type: 'sort', options, optionIds })
      } else if (name && field.__typename !== 'SeparatorFilter') {
        result.push({ id, name, type: 'header' })
      }
    }
    return result
  }

  @Computed
  private get values(): SourceFilterControlValues {
    const result: SourceFilterControlValues = {}
    for (const row of this.rows) {
      const field = row.item
      const change = this.value(row)
      if (field.__typename === 'CheckBoxFilter') result[row.key] = change?.checkBoxState ?? field.check ?? false
      if (field.__typename === 'TextFilter') result[row.key] = change?.textState ?? field.text ?? ''
      if (field.__typename === 'SelectFilter') {
        const selected = change?.selectState ?? field.selected
        if (selected !== undefined) result[row.key] = String(selected)
      }
      if (field.__typename === 'TriStateFilter') result[row.key] = change?.triState ?? field.tri ?? 'IGNORE'
      if (field.__typename === 'SortFilter') {
        const sort = change?.sortState ?? field.sort
        if (sort) result[row.key] = sort.index + (sort.ascending ? '+' : '-')
      }
    }
    return result
  }

  private change(filter: SourceFilter, value: SourceFilterControlValue | undefined): void {
    const row = this.rows.find((entry: FilterRow): boolean => entry.key === filter.id)
    if (!row) return
    const position = row.position
    if (filter.type === 'check') {
      this.set(row, { position, checkBoxState: value === true })
    } else if (value === undefined) {
      this.changes = this.changes.filter((entry: SuwayomiFilterChange): boolean => !this.matches(row, entry))
    } else if (row.item.__typename === 'TriStateFilter') {
      this.set(row, { position, triState: value as SuwayomiTriState })
    } else if (filter.type === 'sort' && typeof value === 'string') {
      this.set(row, { position, sortState: { index: Number(value.slice(0, -1)), ascending: value.endsWith('+') } })
    } else if (filter.type === 'select') this.set(row, { position, selectState: Number(value) })
  }

  private refreshRows(): boolean {
    const latest = this.feed.openFilters()
    if (latest === this.schema) return false
    if (latest) this.setRows(latest)
    else void this.load()
    komaShowToast(this.getUIContext(), komaToastOptions({ message: s('suwayomi_filters_changed') }))
    return true
  }

  private async submit(text: Record<string, string>): Promise<void> {
    if (this.confirming) return
    const check = this.feed.validatingFilters()
    if (check) {
      const epoch = this.epoch
      this.confirming = true
      await check
      if (this.epoch !== epoch) return
      this.confirming = false
    }
    if (this.refreshRows()) return
    for (const row of this.rows) {
      if (row.item.__typename === 'TextFilter' && text[row.key] !== undefined) {
        this.set(row, { position: row.position, textState: text[row.key] })
      }
    }
    this.onApply(this.changes)
  }

  @Builder
  private Empty() {
    PrivateLibraryState({ inline: true, icon: $r('sys.symbol.funnel'), failure: this.status.failure,
      loading: this.loading || this.status.retrying, title: s('suwayomi_no_filters'),
      onRetry: (): void => { void this.status.retry() } })
  }

  build() {
    SourceFiltersSheetScaffold({ title: s('common_filter'), filters: this.controls, values: this.values,
      emptyContent: (): void => { this.Empty() }, showReset: this.controls.length > 0,
      resetLabel: s('common_reset'), resetEnabled: !this.loading && !this.confirming && !this.status.blocking() &&
        (this.controls.length > 0 || this.feed.filters.length > 0),
      submitLabel: this.controls.length ? s('tab_search') : this.feed.filters.length ? s('common_reset') : undefined, onClose: this.onClose,
      onFilterChange: (filter: SourceFilter, value: SourceFilterControlValue | undefined): void => { this.change(filter, value) },
      onReset: (): void => { this.changes = [] }, onSubmit: (text: Record<string, string>): void => { void this.submit(text) } })
  }
}

// Reuse the ordinary source's definition checks, values, reset and form
// layout. The selection page need not know which server supplies a filter.
@Builder
export function SuwayomiSelectionFilters(params: SourceSelectionFilterContext) {
  if (params.feed instanceof SuwayomiSourceFeed) {
    SuwayomiFilters({
      feed: params.feed as SuwayomiSourceFeed,
      onClose: params.close,
      onApply: (changes: SuwayomiFilterChange[]): void => {
        params.close()
        const feed = params.feed as SuwayomiSourceFeed
        feed.search(params.query, changes)
      },
    })
  }
}
