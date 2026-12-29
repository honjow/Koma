import { common } from '@kit.AbilityKit'
import { AppStrings } from '../i18n/AppStrings'
import { PreparedReadInspection } from '../model/SourceMangaMigrationService'
import { Chapter } from '../model/ComicModels'
import { MigrationChapterMappingAiService, MappingChapter } from '../readerTranslation/services/MigrationChapterMappingAiService'
import { approvedChoices, manualChoice, MappingChoice, suggestedChoices, targetFree } from '../viewmodel/MigrationMappingDraft'
import { ThemeConstants } from '../theme/ThemeConstants'
import { komaShowToast, komaToastOptions } from '../theme/KomaPopupOptions'
import { KomaModalScaffold } from './KomaModalScaffold'
import { KomaManagedSheet, KomaSheetPresentation } from './KomaManagedSheet'
import { textAiFailure } from './TextAiActions'
import { controlTransition, controlFeedback, KomaChangingText } from './ui/KomaChangingText'
import { KomaMenuAction, KomaMenuController, KomaMenuGroup } from './ui/KomaMenuController'
import { GroupedListSection, ListDivider } from './ui/GroupedListSection'
import { KomaActionButton } from './ui/KomaActionButton'

function s(key: string): string { return AppStrings.get(key) }

function metadata(chapter: Chapter): MappingChapter {
  return { id: chapter.id, title: chapter.title, volumeNumber: chapter.volumeNumber, chapterNumber: chapter.chapterNumber }
}

function caption(chapter: MappingChapter): string {
  const parts: string[] = []
  if (chapter.volumeNumber) parts.push(s('kavita_volume_number_title').replace('%s', chapter.volumeNumber))
  if (chapter.chapterNumber !== undefined && chapter.chapterNumber >= 0) parts.push('#' + chapter.chapterNumber)
  if (chapter.title) parts.push(chapter.title)
  return parts.join(' · ')
}

@ComponentV2
struct MappingContent {
  @Require @Param plan: PreparedReadInspection
  @Require @Param title: string
  @Param approved?: Map<string, string> = undefined
  @Event active: () => boolean = () => false
  @Event close: () => void = () => {}
  @Event settings: () => void = () => {}
  @Event apply: (value: Map<string, string>) => void = () => {}
  @Local private choices: MappingChoice[] = []
  @Local private loading: boolean = false
  @Local private generated: boolean = false
  private sources: MappingChapter[] = []
  private targets: MappingChapter[] = []
  private menu: KomaMenuController = new KomaMenuController()
  private run: number = 0
  private abort?: () => void

  aboutToAppear(): void {
    this.sources = this.plan.inspection.unmatched.map(metadata)
    this.targets = this.plan.target.chapters.filter((chapter: Chapter): boolean =>
      !this.plan.inspection.occupiedTargetIds.has(chapter.id)).map(metadata)
    const free = new Set<string>(this.targets.map((target: MappingChapter): string => target.id))
    this.choices = this.sources.map((chapter: MappingChapter): MappingChoice => {
      const target = this.approved?.get(chapter.id)
      return manualChoice(chapter.id, target && free.delete(target) ? target : null)
    })
  }

  aboutToDisappear(): void {
    this.menu.close()
    this.cancel()
  }

  private cancel(): void {
    this.run++
    this.abort?.()
    this.abort = undefined
    this.loading = false
  }

  private async suggest(): Promise<void> {
    const ui = this.getUIContext()
    if (this.loading) {
      ui.animateTo(controlFeedback(), (): void => this.cancel())
      return
    }
    this.menu.close()
    const request = ++this.run
    const current = (): boolean => request === this.run && this.active()
    ui.animateTo(controlFeedback(), (): void => { this.loading = true })
    try {
      const suggestions = await MigrationChapterMappingAiService.suggest(ui.getHostContext() as common.UIAbilityContext,
        this.title, this.sources, this.targets, {
          current, registerCancel: (cancel: () => void): void => { this.abort = cancel },
        })
      if (current()) ui.animateTo(controlFeedback(), (): void => {
        this.choices = suggestedChoices(this.choices, suggestions)
        this.generated = true
      })
    } catch (error) {
      if (current()) textAiFailure(ui, error as Error, (): void => { if (current()) this.settings() })
    } finally {
      if (this.run === request) ui.animateTo(controlFeedback(), (): void => {
        this.abort = undefined
        this.loading = false
      })
    }
  }

  private conflict(): void {
    komaShowToast(this.getUIContext(), komaToastOptions({ message: s('text_ai_mapping_conflict') }))
  }

  private confirm(): void {
    if (!this.active() || this.loading) return
    try {
      this.apply(approvedChoices(this.choices, this.sources, this.targets))
    } catch (_) { this.conflict() }
  }

  private update(index: number, choice: MappingChoice): void {
    if (!this.active() || this.loading) return
    const proposal = choice.proposal
    if (choice.checked && (!proposal.target || !targetFree(this.choices, proposal.source, proposal.target))) {
      this.conflict()
      return
    }
    const next = this.choices.slice()
    next[index] = choice
    this.getUIContext().animateTo(controlFeedback(), (): void => { this.choices = next })
  }

  private choose(index: number): void {
    const source = this.choices[index].proposal.source
    const options = this.targets.filter((chapter: MappingChapter): boolean => targetFree(this.choices, source, chapter.id))
    if (!options.length) { this.conflict(); return }
    this.menu.open(this.getUIContext(), 'migration-target-' + index, (): KomaMenuGroup[] => [{
      id: 'available', items: options.map((chapter: MappingChapter): KomaMenuAction => ({
        label: caption(chapter), selected: chapter.id === this.choices[index].proposal.target,
        action: (): void => this.update(index, manualChoice(source, chapter.id)),
      })),
    }], (): void => this.conflict())
  }

  private canCheck(index: number): boolean {
    const proposal = this.choices[index].proposal
    return !this.loading && proposal.target !== null && targetFree(this.choices, proposal.source, proposal.target)
  }

  private targetCaption(index: number): string {
    const id = this.choices[index].proposal.target
    const target = id === null ? undefined : this.targets.find((item: MappingChapter): boolean => item.id === id)
    return target ? caption(target) : s('text_ai_mapping_skip')
  }

  private summary(): string {
    // 预检不含手选映射。书签与续读同样进入待处理队列，概览分母也要包含它们。
    const matched = this.plan.inspection.occupiedTargetIds.size
    const total = matched + this.sources.length
    return s('text_ai_mapping_summary').replace('%s', String(matched))
      .replace('%s', String(total)).replace('%s', String(this.sources.length))
  }

  private badge(index: number, fill: boolean): ResourceColor {
    switch (this.choices[index].proposal.confidence) {
      case 'high': return fill ? ThemeConstants.ORGANIZE_SUCCESS_FILL : ThemeConstants.ORGANIZE_SUCCESS
      case 'medium': return fill ? ThemeConstants.SOFT_TINT : ThemeConstants.BRAND_PRIMARY
      case 'low': return fill ? ThemeConstants.ORGANIZE_WARNING_FILL : ThemeConstants.ORGANIZE_WARNING
      default: return fill ? $r('sys.color.comp_background_tertiary') : ThemeConstants.TEXT_SECONDARY
    }
  }

  @Builder
  private chapterRow(chapter: MappingChapter, index: number) {
    Row({ space: ThemeConstants.SPACE_SM }) {
      Checkbox().select(this.choices[index].checked).selectedColor(ThemeConstants.BRAND_PRIMARY)
        .enabled(this.canCheck(index)).accessibilityText(caption(chapter))
        .onChange((checked: boolean): void => {
          const choice = this.choices[index]
          if (checked !== choice.checked) this.update(index, { proposal: choice.proposal, manual: choice.manual, checked })
        })
      Column({ space: ThemeConstants.SPACE_SM }) {
        Row({ space: ThemeConstants.SPACE_SM }) {
          Text(caption(chapter)).fontColor(ThemeConstants.TEXT_PRIMARY).fontSize(ThemeConstants.FONT_SIZE_BODY)
            .fontWeight(FontWeight.Medium).layoutWeight(1)
          if (this.choices[index].proposal.reason) {
            KomaChangingText({ value: s('text_ai_mapping_' + this.choices[index].proposal.confidence),
              textSize: ThemeConstants.FONT_SIZE_CAPTION, ink: this.badge(index, false) })
              .padding({ left: 8, right: 8, top: 3, bottom: 3 })
              .borderRadius(ThemeConstants.RADIUS_ROUND).backgroundColor(this.badge(index, true))
              .transition(controlTransition())
          }
        }.width('100%')
        Row({ space: ThemeConstants.SPACE_SM }) {
          SymbolGlyph($r('sys.symbol.arrow_right')).fontSize(ThemeConstants.FONT_SIZE_META)
            .fontColor([this.choices[index].proposal.target ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.TEXT_SECONDARY])
          KomaChangingText({ value: this.targetCaption(index), lines: undefined, textSize: ThemeConstants.FONT_SIZE_META,
            weight: this.choices[index].proposal.target ? FontWeight.Medium : FontWeight.Normal,
            ink: this.choices[index].proposal.target ? ThemeConstants.TEXT_PRIMARY : ThemeConstants.TEXT_SECONDARY })
            .layoutWeight(1)
          Button(s('text_ai_mapping_change')).id('migration-target-' + index)
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontWeight(FontWeight.Medium)
            .fontColor(ThemeConstants.BRAND_PRIMARY).backgroundColor(Color.Transparent)
            .padding(0).height(28).responseRegion({ y: -6, height: 40, width: '100%' })
            .enabled(!this.loading && this.targets.length > 0).onClick((): void => this.choose(index))
        }.width('100%').backgroundColor($r('sys.color.comp_background_tertiary')).borderRadius(ThemeConstants.RADIUS_MD)
          .padding({ left: 10, right: 8, top: 6, bottom: 6 })
        if (this.choices[index].proposal.reason) {
          KomaChangingText({ value: this.choices[index].proposal.reason, lines: undefined,
            textSize: ThemeConstants.FONT_SIZE_CAPTION, ink: ThemeConstants.TEXT_SECONDARY })
            .transition(controlTransition())
        }
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
    }.width('100%').alignItems(VerticalAlign.Top).padding(ThemeConstants.SPACE_MD)
  }

  build() {
    KomaModalScaffold({ title: s('text_ai_mapping_title'), confirmPlacement: 'footer',
      confirmLabel: s('text_ai_mapping_confirm').replace('%s',
        String(this.choices.filter((choice: MappingChoice): boolean => choice.checked).length)),
      confirmEnabled: !this.loading, onConfirm: (): void => this.confirm(), onClose: this.close }) {
      ListItem() {
        GroupedListSection({ inModal: true }) {
          Column({ space: ThemeConstants.SPACE_XS }) {
            Text(this.summary()).fontSize(ThemeConstants.FONT_SIZE_BODY).fontWeight(FontWeight.Medium)
              .fontColor(ThemeConstants.TEXT_PRIMARY)
            Text(s('text_ai_mapping_reset')).fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor(ThemeConstants.TEXT_SECONDARY)
            if (this.generated) {
              Text(s('text_ai_mapping_defaults')).fontSize(ThemeConstants.FONT_SIZE_CAPTION)
                .fontColor(ThemeConstants.TEXT_SECONDARY).transition(controlTransition())
            }
          }.alignItems(HorizontalAlign.Start).width('100%').padding(ThemeConstants.SPACE_MD)
        }
      }
      ListItem() {
        GroupedListSection({ inModal: true }) {
          ForEach(this.sources, (chapter: MappingChapter, index: number) => {
            if (index > 0) ListDivider()
            this.chapterRow(chapter, index)
          }, (chapter: MappingChapter): string => chapter.id)
        }
      }
      ListItem() {
        Column({ space: ThemeConstants.SPACE_SM }) {
          KomaActionButton({ fullWidth: true, fillColor: ThemeConstants.SOFT_TINT,
            contentColor: ThemeConstants.BRAND_PRIMARY, icon: $r('sys.symbol.AI'), animateContent: true,
            label: s(this.loading ? 'common_cancel' : 'text_ai_mapping_generate'),
            isEnabled: this.targets.length > 0, action: (): void => { void this.suggest() } })
          Text(s('text_ai_mapping_privacy')).fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor(ThemeConstants.TEXT_SECONDARY)
        }.width('100%').alignItems(HorizontalAlign.Start)
      }
    }
  }
}

@ComponentV2
export struct MigrationChapterMappingSheet {
  @Require @Param presentation: KomaSheetPresentation
  @Param plan?: PreparedReadInspection = undefined
  @Param title: string = ''
  @Param approved?: Map<string, string> = undefined
  @Event onApply: (value: Map<string, string>) => void = () => {}
  @Event onClosed: (settings: boolean) => void = () => {}
  private settingsPending: boolean = false

  build() {
    KomaManagedSheet({ presentation: this.presentation, anchorSize: 0,
      options: { height: SheetSize.LARGE, showClose: false, enableFloatingDragBar: true, enableOutsideInteractive: false },
      onClosed: (): void => {
        const settings = this.settingsPending
        this.settingsPending = false
        this.onClosed(settings)
      } }) {
      if (this.plan) {
        MappingContent({ title: this.title, plan: this.plan, approved: this.approved,
          active: (): boolean => this.presentation.isOpen,
          close: (): void => this.presentation.requestClose(),
          settings: (): void => { this.settingsPending = true; this.presentation.requestClose() },
          apply: (approved: Map<string, string>): void => { this.onApply(approved); this.presentation.requestClose() } })
      }
    }
  }
}
