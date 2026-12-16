import { AppStrings } from '../i18n/AppStrings'
import { sourceDisplayName } from '../sourceRuntime/SourceRuntimeAppRegistry'
import { SourceRuntimeRegistryInstalledSourceSummary } from '../sourceRuntime/SourceRuntimeRegistry'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { komaModalCardSurface } from '../theme/KomaPopupOptions'
import { ThemeConstants } from '../theme/ThemeConstants'
import { KomaModalScaffold } from './KomaModalScaffold'
import { ConciseListRow } from './ui/ConciseListRow'

export interface OrderedSource {
  sourceId: string
  displayName: string
  icon?: string
}

@ComponentV2
export struct PinnedSourceOrderSheet {
  @Param sources: SourceRuntimeRegistryInstalledSourceSummary[] = []
  @Param remoteSources?: OrderedSource[] = undefined
  @Event onSave: (order: string[]) => Promise<void> = (_order: string[]): Promise<void> => Promise.resolve()
  @Event onClose: () => void = () => {}
  @Local private rows: OrderedSource[] = []
  @Local private saving: boolean = false
  @Local private saveFailed: boolean = false
  private layout: LayoutSafeAreaState = connectLayoutSafeArea()

  aboutToAppear(): void {
    this.rows = this.remoteSources?.slice() ?? this.sources.slice()
  }

  private move(from: number, to: number): void {
    if (this.saving || from === to || from < 0 || to < 0 || from >= this.rows.length || to >= this.rows.length) return
    const rows = this.rows.slice()
    const moved = rows.splice(from, 1)[0]
    rows.splice(to, 0, moved)
    this.rows = rows
    this.saveFailed = false
  }

  private async save(): Promise<void> {
    if (this.saving) return
    this.saving = true
    this.saveFailed = false
    try {
      await this.onSave(this.rows.map((source: OrderedSource): string => source.sourceId))
      this.onClose()
    } catch (_error) {
      this.saveFailed = true
    } finally {
      this.saving = false
    }
  }

  @Builder
  private DragHandle() {
    SymbolGlyph($r('sys.symbol.line_3_horizontal'))
      .fontSize(20)
      .fontColor([ThemeConstants.TEXT_SECONDARY])
  }

  build() {
    KomaModalScaffold({
      title: AppStrings.get('browse_pinned_sources_heading'),
      subtitle: AppStrings.get('library_category_drag_to_sort'),
      confirmLabel: AppStrings.get('common_save'),
      confirmEnabled: !this.saving,
      contentOwnsScrolling: true,
      onConfirm: (): void => { void this.save() },
      onClose: (): void => { this.onClose() },
    }) {
      Column({ space: ThemeConstants.SPACE_SM }) {
        if (this.saveFailed) {
          Text(AppStrings.get('browse_source_pin_save_failed'))
            .width('100%')
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor(ThemeConstants.DANGER)
        }
        List({ space: ThemeConstants.SPACE_XS }) {
          ForEach(this.rows, (source: OrderedSource) => {
            ListItem() {
              ConciseListRow({
                title: this.remoteSources ? source.displayName : sourceDisplayName(source.sourceId, source.displayName),
                hasSourceIdentityPrefix: true,
                sourceIdentityIconUri: source.icon ?? '',
                showChevron: false,
                wrapTitle: true,
                // ArkUI must compile the glyph inside a declared builder for this suffix.
                suffixBuilderParam: (): void => { this.DragHandle() },
              })
            }
            .backgroundColor(komaModalCardSurface())
            .borderRadius(ThemeConstants.RADIUS_CARD)
          }, (source: OrderedSource): string => source.sourceId)
            .onMove((from: number, to: number): void => { this.move(from, to) })
        }
        .width('100%')
        .layoutWeight(1)
        .contentEndOffset(this.layout.bottomAvoidHeight + ThemeConstants.SPACE_MD)
        .scrollBar(BarState.Off)
      }
      .width('100%')
      .height('100%')
    }
  }
}
