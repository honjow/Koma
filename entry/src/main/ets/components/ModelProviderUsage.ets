import { appDateTime } from '../i18n/AppDateTime'
import { quotaResetText } from './ModelProviderTime'
import { AppStrings } from '../i18n/AppStrings'
import { QuotaLine, quotaUsedPercent } from '../readerTranslation/services/LlmQuota'
import { ThemeConstants } from '../theme/ThemeConstants'
import { GroupedListSection, ListDivider } from './ui/GroupedListSection'

// Keep each reset next to its own meter. Ticking the label must never poll the provider.
@ComponentV2
export struct ModelProviderUsage {
  @Param lines: QuotaLine[] = []
  @Param updatedAt: number = 0
  @Param plan: string = ''
  @Param error: string = ''
  @Param inModal: boolean = false
  @Param refreshing: boolean = false
  @Event refresh: () => void = () => {}

  @Local private now: number = Date.now()
  private tick: number = -1

  private updateClock(visible: boolean): void {
    clearInterval(this.tick)
    this.tick = -1
    if (!visible) return
    this.now = Date.now()
    this.tick = setInterval((): void => { this.now = Date.now() }, 15000)
  }

  aboutToDisappear(): void { this.updateClock(false) }

  @Builder
  private Caption(text: string) {
    Text(text).fontSize(ThemeConstants.FONT_SIZE_CAPTION).fontColor(ThemeConstants.TEXT_SECONDARY).width('100%')
  }

  @Builder
  private Metric(line: QuotaLine) {
    Column({ space: ThemeConstants.SPACE_SM }) {
      Row({ space: ThemeConstants.SPACE_MD }) {
        Text(AppStrings.get('llm_quota_' + line.label))
          .fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontColor(ThemeConstants.TEXT_PRIMARY)
          .layoutWeight(1)
        Text(quotaUsedPercent(line) === undefined ? line.value :
          AppStrings.format('llm_quota_used', quotaUsedPercent(line) + '%'))
          .fontSize(line.label === 'balance' ? ThemeConstants.FONT_SIZE_TITLE : ThemeConstants.FONT_SIZE_BODY)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeConstants.TEXT_PRIMARY)
          .textAlign(TextAlign.End)
          .constraintSize({ maxWidth: '60%' })
      }.width('100%')
      if (quotaUsedPercent(line) !== undefined) {
        Progress({ value: quotaUsedPercent(line) ?? 0, total: 100, type: ProgressType.Linear })
          .width('100%').height(4).color(ThemeConstants.BRAND_PRIMARY)
          .backgroundColor(ThemeConstants.SOFT_TINT)
      }
      if (line.reset > 0) {
        this.Caption(quotaResetText(line.reset, this.now))
      }
      if (line.cachedAt) {
        this.Caption(AppStrings.format('llm_quota_cached', appDateTime(line.cachedAt)))
      }
    }.width('100%').padding(ThemeConstants.SPACE_MD)
  }

  build() {
    Column({ space: ThemeConstants.SPACE_XS }) {
      GroupedListSection({ inModal: this.inModal,
        actionLabel: AppStrings.get(this.refreshing ? 'llm_quota_refreshing' : 'llm_quota_refresh'),
        action: () => { if (!this.refreshing) this.refresh() },
        title: AppStrings.get('llm_quota_action') + (this.plan ? ' · ' + this.plan : '') }) {
        if (this.lines.length > 0) {
          ForEach(this.lines, (line: QuotaLine, index: number) => {
            if (index > 0) ListDivider()
            this.Metric(line)
          }, (line: QuotaLine, index: number): string => index.toString() + JSON.stringify(line))
        } else if (this.error) {
          Row() { this.Caption(this.error) }.width('100%').padding(ThemeConstants.SPACE_MD)
        } else {
          Row() {
            LoadingProgress().width(24).height(24)
          }.width('100%').justifyContent(FlexAlign.Center).padding(ThemeConstants.SPACE_MD)
        }
      }
      if (this.lines.length && this.updatedAt > 0) {
        Column({ space: ThemeConstants.SPACE_XS }) {
          if (this.error) this.Caption(this.error)
          this.Caption(AppStrings.format(this.error ? 'llm_quota_cached' : 'llm_quota_updated',
            appDateTime(this.updatedAt)))
        }.width('100%').padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD })
      }
    }.width('100%')
      .onVisibleAreaChange([0], (visible: boolean) => { this.updateClock(visible) })
  }
}
