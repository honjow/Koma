import { AppStrings } from '../i18n/AppStrings'
import { ThemeConstants } from '../theme/ThemeConstants'
import { ConciseListRow } from './ui/ConciseListRow'

// Repository identity and actions belong to the host. The row, touch targets
// and editing affordance are identical for phone and server subscriptions.
@ComponentV2
export struct SubscriptionRow {
  @Require @Param title: string
  @Require @Param anchor: string
  @Param subtitle: string = ''
  @Param disabled: boolean = false
  @Param busy: boolean = false
  @Event edit: () => void = () => {}
  @Event more: () => void = () => {}

  @Builder
  private ActionsButton() {
    Row() {
      if (this.disabled) {
        Text(AppStrings.get('source_subscription_disabled'))
          .fontSize(ThemeConstants.FONT_SIZE_META).fontColor(ThemeConstants.TEXT_SECONDARY)
      }
      Button({ type: ButtonType.Circle, stateEffect: true }) {
        SymbolGlyph($r('sys.symbol.ellipsis_circle')).fontSize(18).fontColor([ThemeConstants.TEXT_SECONDARY])
      }
      .id(this.anchor)
      .width(44).height(44).backgroundColor(Color.Transparent).enabled(!this.busy)
      .accessibilityText(AppStrings.get('source_subscription_actions'))
      .onClick((): void => { this.more() })
    }
  }

  build() {
    ConciseListRow({ title: this.title, wrapTitle: true, showChevron: false, subtitle: this.subtitle,
      subtitleMaxLines: 3, action: (): void => { this.edit() },
      suffixBuilderParam: () => { this.ActionsButton() } })
  }
}
