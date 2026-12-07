import { AppStrings } from '../i18n/AppStrings'
import { appMembership, MembershipService } from '../membership/MembershipService'
import { APP_ICON_OPTIONS, AppIconOption, AppIconSettings, AppIconState, connectAppIconState } from '../model/AppIconSettings'
import { komaModalCardSurface, komaToastOptions } from '../theme/KomaPopupOptions'
import { ThemeConstants } from '../theme/ThemeConstants'
import { KomaVipBadge } from './ui/ConciseListRow'

const APP_ICON_PREVIEW_SIZE: number = 76
const APP_ICON_CORNER_RATIO: number = 0.24
const APP_ICON_SELECTION_MARK_SIZE: number = 18
const APP_ICON_SELECTION_MARK_TOP: number = 27
const APP_ICON_OPTION_BORDER_WIDTH: number = 1

@ComponentV2
export struct AppIconPreview {
  @Require @Param option: AppIconOption
  @Param iconSize: number = APP_ICON_PREVIEW_SIZE

  build() {
    Stack() {
      Image(this.option.background).width('100%').height('100%').objectFit(ImageFit.Fill)
      Image(this.option.foreground).width('100%').height('100%').objectFit(ImageFit.Fill)
    }
    .width(this.iconSize)
    .height(this.iconSize)
    .borderRadius(this.iconSize * APP_ICON_CORNER_RATIO)
    .clip(true)
    .accessibilityLevel('no-hide-descendants')
  }
}

@ComponentV2
struct AppIconTile {
  @Require @Param option: AppIconOption
  @Param checked: boolean = false
  @Param showVipBadge: boolean = false

  build() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column({ space: ThemeConstants.SPACE_SM }) {
        AppIconPreview({ option: this.option })
        // Let longer translated names wrap instead of hiding their ending.
        Text(AppStrings.get(this.option.labelKey))
          .width('100%')
          .fontSize(ThemeConstants.FONT_SIZE_LIST_ITEM)
          .fontWeight(FontWeight.Medium)
          .fontColor(ThemeConstants.TEXT_PRIMARY)
          .textAlign(TextAlign.Center)
          .wordBreak(WordBreak.BREAK_WORD)
      }
      .width('100%')
      .padding({ top: APP_ICON_SELECTION_MARK_TOP, left: ThemeConstants.SPACE_XS, right: ThemeConstants.SPACE_XS,
        bottom: ThemeConstants.SPACE_MD })

      if (this.showVipBadge) {
        Row() {
          KomaVipBadge()
        }
        .width('100%')
        .padding({ top: ThemeConstants.SPACE_SM, left: ThemeConstants.SPACE_SM })
        .hitTestBehavior(HitTestMode.None)
        .accessibilityLevel('no')
      }

      // One hit target controls the choice. The native checkbox mirrors the system's confirmed state.
      Checkbox({ name: this.option.name || 'default' })
        .select(this.checked)
        .selectedColor(ThemeConstants.BRAND_PRIMARY)
        .unselectedColor(ThemeConstants.TEXT_TERTIARY)
        .width(APP_ICON_SELECTION_MARK_SIZE)
        .height(APP_ICON_SELECTION_MARK_SIZE)
        .margin({ top: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM, left: 0, bottom: 0 })
        .hitTestBehavior(HitTestMode.None)
        .focusable(false)
        .accessibilityLevel('no')
    }
    .width('100%')
  }
}

@ComponentV2
export struct AppIconPicker {
  @Param inModal: boolean = false
  @Local private iconState: AppIconState = connectAppIconState()
  @Local private membership: MembershipService = appMembership

  aboutToAppear(): void {
    void AppIconSettings.refresh()
  }

  private async select(name: string): Promise<void> {
    try {
      await AppIconSettings.select(name)
    } catch (error) {
      const key = (error as Error).message === 'membership_pro_required'
        ? 'membership_pro_required' : 'settings_app_icon_switch_failed'
      this.getUIContext().getPromptAction()
        .showToast(komaToastOptions({ message: AppStrings.get(key) }))
    }
  }

  private showsVipBadge(name: string): boolean {
    return AppIconSettings.requiresPro(name) && this.membership.shouldShowVipBadges()
  }

  build() {
    if (this.iconState.activeName !== undefined) {
      GridRow({
        columns: { xs: 2, sm: 3, md: 4, lg: 5, xl: 6, xxl: 6 },
        gutter: 10,
        breakpoints: { value: ['316vp', '500vp', '680vp', '860vp'], reference: BreakpointsReference.ComponentSize },
      }) {
        ForEach(APP_ICON_OPTIONS, (option: AppIconOption) => {
          if (option.name.length === 0 || this.iconState.availableNames.includes(option.name)) {
            GridCol() {
              AppIconTile({
                option,
                checked: option.name === this.iconState.activeName,
                showVipBadge: this.showsVipBadge(option.name),
              })
            }
            .backgroundColor(option.name === this.iconState.activeName ? ThemeConstants.SOFT_TINT :
              (this.inModal ? komaModalCardSurface() : ThemeConstants.CARD))
            .border({ width: APP_ICON_OPTION_BORDER_WIDTH,
              color: option.name === this.iconState.activeName ? ThemeConstants.BRAND_PRIMARY :
              Color.Transparent, radius: ThemeConstants.LIST_ROW_RADIUS })
            .focusable(true)
            .accessibilityGroup(true)
            .accessibilityText(AppStrings.get(option.labelKey) + (this.showsVipBadge(option.name) ? ' VIP' : ''))
            .accessibilityRole(AccessibilityRoleType.CHECKBOX)
            .accessibilityChecked(option.name === this.iconState.activeName)
            .id('launcher-icon-' + (option.name || 'default'))
            .onClick((): void => { void this.select(option.name) })
          }
        }, (option: AppIconOption): string => option.name || 'default')
      }
      .width('100%')
      // Keep cards in the same row aligned when translated names wrap.
      .alignItems(ItemAlign.Stretch)
      .enabled(!this.iconState.changing)
    } else {
      Column({ space: ThemeConstants.SPACE_MD }) {
        Text(AppStrings.get(this.iconState.loadFailed ? 'settings_app_icon_load_failed' : 'common_loading'))
          .fontColor(ThemeConstants.TEXT_SECONDARY)
        if (this.iconState.loadFailed) {
          Button(AppStrings.get('common_retry'))
            .onClick((): void => { void AppIconSettings.refresh() })
        }
      }
      .width('100%')
      .padding(ThemeConstants.SPACE_XL)
    }
  }
}
