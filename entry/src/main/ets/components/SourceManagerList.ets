import { ScrollSearch } from '../state/ScrollInputFocus'
import type { InstalledSourcePackage } from '../sourceRuntime/SourceRuntimeAppRegistry'
import type { SourceIndexEntry } from '../sourceRuntime/SourceIndexService'
import type { SourcePackageUpdateCandidate } from '../viewmodel/SourcePackageManagerCache'
import { SourceCatalogListRow } from '../model/SourceCatalogListData'
import { SourceCatalogRows, SourceCatalogStyle } from '../state/SourceCatalogMotion'
import { AppStrings } from '../i18n/AppStrings'
import { ThemeConstants } from '../theme/ThemeConstants'
import { komaModalCardSurface } from '../theme/KomaPopupOptions'
import { PullRefreshListScaffold } from './PullRefreshListScaffold'
import { ListDisclosureContent, ListDisclosureMotion } from './ui/ListDisclosureContent'
import { GroupedListRowSurface, SectionHeader } from './ui/GroupedListSection'
import { WIDE_PAIR_SIZE, WidePairDivider, WidePairRow } from './ui/WideTwoColumn'

export interface SourceManagerCard {
  id: string
  installed?: InstalledSourcePackage
  update?: SourcePackageUpdateCandidate
  offer?: SourceIndexEntry
}

export interface SourceManagerCardParams {
  card: SourceManagerCard
  disclosureSection?: string
}

export interface SourceManagerRow {
  key: string
  contentRevision?: string
  title?: string
  updateHeader?: boolean
  language?: string
  section: string
  count: number
  index: number
  cards: SourceManagerCard[]
  leadingSpace: number
  first: boolean
  last: boolean
  disclosureRows?: SourceManagerRow[]
  sourceIds?: string[]
}

export function managerSourceKeys(row: SourceManagerRow): string[] {
  return row.cards.map((card: SourceManagerCard): string => card.id)
}

export function appendCatalogSection(rows: SourceManagerRow[], section: string, cards: SourceManagerCard[],
  title: string, motion: ListDisclosureMotion, expanded: boolean | undefined,
  language?: string, updateHeader: boolean = false): void {
  if (cards.length === 0) return
  const sectionSpace = rows.length === 0 ? 0 : ThemeConstants.SPACE_MD
  const disclosureRows: SourceManagerRow[] | undefined = motion.section === section ? [] : undefined
  rows.push({ key: section + ':header', section, title, updateHeader, language,
    count: cards.length, index: 0, cards: [], leadingSpace: sectionSpace, first: false, last: false, disclosureRows,
    sourceIds: language === undefined ? undefined : cards.map((card: SourceManagerCard): string => card.id) })
  const cardRows = disclosureRows ?? rows
  const count = Math.ceil(cards.length / WIDE_PAIR_SIZE)
  const visibleCount = language === undefined ? count : motion.rowLimit(section,
    expanded !== false, count)
  for (let index = 0; index < visibleCount; index++) {
    const pair = cards.slice(index * WIDE_PAIR_SIZE, (index + 1) * WIDE_PAIR_SIZE)
    const first = index === 0
    cardRows.push({ key: section + ':' + pair.map((card: SourceManagerCard): string => card.id).join('|'),
      contentRevision: pair.map((card: SourceManagerCard): string =>
        (card.installed?.version ?? '') + ':' + (card.offer?.sha256 ?? card.update?.entry.sha256 ?? '')).join('|'),
      section, language, count: cards.length, index,
      cards: pair, first, last: index + 1 >= count,
      leadingSpace: first ? ThemeConstants.SPACE_XS : 0 })
  }
}


// Keep manager rows, disclosure, row identity, scroll, wide layout and
// pull-to-refresh in one implementation. Only the card and its actions vary.
@ComponentV2
export struct SourceManagerList {
  @Require @Param list: SourceCatalogRows<SourceManagerRow>
  @Param titleSearch?: ScrollSearch = undefined
  @Require @Param scroller: Scroller
  @Require @Param languageMotion: ListDisclosureMotion
  @Require @Param styleState: SourceCatalogStyle
  @Param inModal: boolean = false
  @Param modalGroupedCards: boolean = false
  @Param visible: boolean = true
  @Param recovery: boolean = false
  @Param twoColumns: boolean = false
  @Param selecting: boolean = false
  @Param pinnedOverlayHeight: number = 0
  @Param bottomPadding: number = ThemeConstants.SPACE_XL
  @Param firstActionLabel?: string = undefined
  @Event firstAction: () => void = () => {}
  @Event onRefresh: () => Promise<void> = async () => {}
  @Event expanded: (language: string) => boolean | undefined = () => undefined
  @Event toggle: (section: string, language: string, count: number, bottom?: number) => void = () => {}
  @Param sortablePins: boolean = false
  @Event sortPins: () => void = () => {}
  @Event updateAll: () => void = () => {}
  @Event selected: (ids: string[]) => boolean = () => false
  @Event select: (ids: string[]) => void = () => {}
  @BuilderParam card: (params: SourceManagerCardParams, slot: number) => void
  @BuilderParam fallback: () => void

  @Builder
  private ManagerCardSurface(row: RepeatItem<SourceManagerRow> | SourceCatalogListRow<SourceManagerRow>, slot: number = 0) {
    Column() {
      GroupedListRowSurface({ first: row.item.first, last: row.item.last,
        movingCells: this.list.motion.movingItems(),
        surfaceColor: this.inModal || this.modalGroupedCards ? komaModalCardSurface() : ThemeConstants.CARD }) {
        WidePairRow({
          twoColumns: this.twoColumns,
          topAligned: this.styleState.detailed,
          firstInFront: this.list.firstInFront(row.item),
          singleDivider: row.item.cards.length > 1,
          trailingCellSurface: this.inModal || this.modalGroupedCards ||
            this.list.motion.movingItems() ? Color.Transparent : ThemeConstants.CARD,
          first: () => { this.card({ card: row.item.cards[0], disclosureSection: row.item.section }, slot) },
          second: () => {
            if (row.item.cards.length > 1) this.card({ card: row.item.cards[1], disclosureSection: row.item.section }, slot)
          },
        })
        if (!row.item.last) { WidePairDivider({ twoColumns: this.twoColumns }) }
      }
    }
    .width('100%')
    .padding({ top: row.item.leadingSpace })
    .transition(TransitionEffect.OPACITY)
    .onSizeChange((_oldSize: SizeOptions, size: SizeOptions): void => {
      if (row.item.language !== undefined) {
        this.languageMotion.rememberHeight(row.item.section, row.item.index, Number(size.height))
      }
    })
  }

  @Builder
  private ManagerDisclosureRows(row: SourceCatalogListRow<SourceManagerRow>) {
    Repeat<SourceManagerRow>(row.item.disclosureRows ?? [])
      .each((card: RepeatItem<SourceManagerRow>) => { this.ManagerCardSurface(card) })
      .key((card: SourceManagerRow): string => card.key)
  }

  @Builder
  private ManagerListRow(row: SourceCatalogListRow<SourceManagerRow>) {
    ListItem() {
      if (row.item.title !== undefined) {
        Column() {
          Row() {
            SectionHeader({ title: `${row.item.title!} (${row.item.count})`,
              actionLabel: this.selecting ? undefined : row.item.updateHeader ? AppStrings.get('source_pkg_update_all') :
                row.item.section === 'pinned' && this.sortablePins ? AppStrings.get('library_layout_sort') :
                  row.item.leadingSpace === 0 ? this.firstActionLabel : undefined,
              action: (): void => {
                if (row.item.updateHeader) this.updateAll()
                else if (row.item.section === 'pinned' && this.sortablePins) this.sortPins()
                else this.firstAction()
              },
              expanded: row.item.language === undefined ? undefined : this.expanded(row.item.language),
              onToggle: (bottom?: number): void => {
                const language = row.item.language
                if (language !== undefined) this.toggle(row.item.section, language, row.item.count, bottom)
              } })
              .layoutWeight(1)
            if (this.selecting && row.item.sourceIds !== undefined) {
              Checkbox()
                .select(this.selected(row.item.sourceIds!))
                .selectedColor(ThemeConstants.BRAND_PRIMARY)
                .accessibilityText(row.item.title!)
                // ArkUI also emits onChange for declarative select updates.
                // Only user input may toggle the group, including after select-all.
                .onClick((): void => { this.select(row.item.sourceIds!) })
            }
          }
          .width('100%')
          // Grow the existing header item. Inserting virtual rows up front can
          // evict following groups before the first card has been revealed.
          if (row.item.disclosureRows !== undefined) {
            ListDisclosureContent({ progress: this.languageMotion.progress, heightBudget: this.languageMotion.heightBudget,
              content: () => { this.ManagerDisclosureRows(row) } })
            .width('100%')
            .clip(true)
          }
        }
        .width('100%')
        .padding({ top: row.item.leadingSpace })
        .id(this.list.id(row.slot, row.key))
        .attributeModifier(this.list.cell(row.key))
      } else {
        this.ManagerCardSurface(row, row.slot)
      }
    }
    .transition(TransitionEffect.OPACITY)
    .zIndex(this.list.priority(row.item))
  }

  @Builder
  private ManagerRows() {
    // The outer List keeps the layout cache for each tab. A ListItemGroup here
    // repeatedly rebuilds the same offscreen rows during predicted layout.
    LazyForEach(this.list.data,
      (row: SourceCatalogListRow<SourceManagerRow>) => { this.ManagerListRow(row) },
      (row: SourceCatalogListRow<SourceManagerRow>): string => String(row.slot))
  }

  build() {
    PullRefreshListScaffold({
      titleSearch: this.titleSearch,
      horizontalPadding: this.inModal ? 0 : ThemeConstants.SPACE_MD,
      reserveTitleBar: !this.inModal, reserveSystemSafeArea: !this.inModal,
      surfaceColor: this.inModal ? Color.Transparent : ThemeConstants.BG_SUB,
      scroller: this.scroller, retainLayoutRows: this.styleState.retaining && this.visible,
      onScrollIndex: (start: number): void => { this.list.firstVisible = start },
      onListAreaChange: (area: Area): void => { if (this.visible) this.languageMotion.setViewport(area) },
      pinnedOverlayHeight: this.pinnedOverlayHeight, listSpace: 0,
      contentBoundarySpacing: ThemeConstants.SPACE_MD, bottomPadding: this.bottomPadding,
      onRefresh: this.onRefresh,
    }) {
      if (this.recovery || this.list.empty) {
        this.fallback()
      } else {
        this.ManagerRows()
      }
    }
  }
}
