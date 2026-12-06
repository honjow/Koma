import { common } from '@kit.AbilityKit'
import { CustomContentDialogV2, LengthMetrics } from '@kit.ArkUI'
import { iap } from '@kit.IAPKit'
import { AppStrings } from '../i18n/AppStrings'
import { AppIconPreview } from '../components/AppIconPicker'
import { KomaModalScaffold } from '../components/KomaModalScaffold'
import { GroupedListSection, ListDivider } from '../components/ui/GroupedListSection'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { AppIconOption } from '../model/AppIconSettings'
import { komaDialogMaterial, komaToastOptions } from '../theme/KomaPopupOptions'
import { ThemeConstants } from '../theme/ThemeConstants'
import { appMembership, MembershipAccount, MembershipService } from './MembershipService'
import { PRO_BENEFIT_KEYS } from './MembershipAccess'

function membershipStatus(account: MembershipAccount, activePro: boolean): string {
  if (!activePro) return AppStrings.get('membership_inactive')
  if (account.expiresAt <= 0) return AppStrings.get('membership_active')
  return AppStrings.format('membership_valid_until', new Date(account.expiresAt).toLocaleDateString())
}

function renewalPeriod(product: iap.Product): string {
  const period = product.subscriptionInfo
  if (period === undefined || period.periodCount < 1) return ''
  switch (period.periodUnit) {
    case iap.PeriodUnit.DAY: return AppStrings.format('membership_period_day', period.periodCount)
    case iap.PeriodUnit.WEEK: return AppStrings.format('membership_period_week', period.periodCount)
    case iap.PeriodUnit.MONTH: return AppStrings.format('membership_period_month', period.periodCount)
    case iap.PeriodUnit.YEAR: return AppStrings.format('membership_period_year', period.periodCount)
    default: return ''
  }
}

@ComponentV2
struct MembershipIdentity {
  @Param title: string = ''
  @Param subtitle: string = ''
  @Param avatar: string = ''
  @Param signedOut: boolean = false
  @Param animateContent: boolean = false

  @Builder
  private AvatarSymbol() {
    SymbolGlyph(this.signedOut ? $r('sys.symbol.person_fill') : $r('sys.symbol.person'))
      .fontSize(this.signedOut ? 26 : 23)
      .fontColor([this.signedOut ? Color.White : ThemeConstants.BRAND_PRIMARY])
  }

  @Builder
  private Labels(title: string, subtitle: string) {
    Column({ space: ThemeConstants.SPACE_XS }) {
      Text(title)
        .fontSize(ThemeConstants.FONT_SIZE_HEADING)
        .fontWeight(FontWeight.Medium)
        .fontColor(ThemeConstants.TEXT_PRIMARY)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (subtitle.length > 0) {
        Text(subtitle)
          .fontSize(ThemeConstants.FONT_SIZE_LIST_ITEM)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .transition(this.animateContent ? TransitionEffect.OPACITY : TransitionEffect.IDENTITY)
  }

  build() {
    Row({ space: ThemeConstants.SPACE_MD }) {
      if (!this.animateContent && this.avatar.length > 0) {
        Image(this.avatar).width(46).height(46).borderRadius(ThemeConstants.RADIUS_ROUND)
          .objectFit(ImageFit.Cover).flexShrink(0)
      } else {
        Stack({ alignContent: Alignment.Center }) {
          this.AvatarSymbol()
          if (this.animateContent && this.avatar.length > 0) {
            Image(this.avatar)
              .width(46).height(46).objectFit(ImageFit.Cover)
              .borderRadius(ThemeConstants.RADIUS_ROUND)
              .contentTransition(ContentTransitionEffect.OPACITY)
              .transition(TransitionEffect.OPACITY)
          }
        }
        .width(46)
        .height(46)
        .borderRadius(ThemeConstants.RADIUS_ROUND)
        .backgroundColor(this.signedOut ? ThemeConstants.BRAND_PRIMARY : ThemeConstants.SOFT_TINT)
        .flexShrink(0)
      }
      Stack({ alignContent: Alignment.Center }) {
        // Both label groups use the same slot. ArkUI fades the outgoing group over the incoming one.
        if (this.animateContent && this.signedOut) {
          this.Labels(this.title, this.subtitle)
        } else {
          this.Labels(this.title, this.subtitle)
        }
      }
      .layoutWeight(1)
    }
    .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD,
      top: ThemeConstants.SPACE_MD, bottom: ThemeConstants.SPACE_MD })
    .width('100%')
  }
}

function accountName(account: MembershipAccount): string {
  return account.name.length === 0 ? AppStrings.get('membership_login') : account.name
}

@ComponentV2
export struct MembershipAccountCard {
  @Param service: MembershipService = appMembership
  @Require @Param appIcon: AppIconOption
  @Event onAccount: () => void = () => {}
  @Event onMembership: () => void = () => {}
  @Local private displayedAccount?: MembershipAccount = undefined
  @Local private guestSubtitle?: string = undefined
  private loginDialogOpen: boolean = false
  private loginDialogId: number = -1

  private loginStatus(): string {
    if (this.service.busy) return AppStrings.get('membership_loading')
    return this.service.accountMessage.length > 0 ? AppStrings.get(this.service.accountMessage) : ''
  }

  aboutToAppear(): void {
    this.displayedAccount = this.service.account
  }

  aboutToDisappear(): void {
    this.loginDialogOpen = false
    this.closeLoginDialog()
  }

  @Monitor('service.account')
  private syncDisplayedAccount(): void {
    // Keep the same card and update its identity and intrinsic height in one ArkUI layout transaction.
    if (this.loginDialogOpen) return
    const next = this.service.account
    if ((next === undefined) === (this.displayedAccount === undefined)) {
      this.displayedAccount = next
      this.guestSubtitle = undefined
      return
    }
    this.getUIContext().animateTo({ duration: 350, curve: Curve.Friction }, (): void => {
      this.displayedAccount = next
      this.guestSubtitle = undefined
    })
  }

  private openLoginDialog(): void {
    if (this.loginDialogOpen) return
    this.guestSubtitle = this.loginStatus()
    this.loginDialogOpen = true
    const prompt = this.getUIContext().getPromptAction()
    void prompt.openCustomDialog({
      systemMaterial: komaDialogMaterial(),
      alignment: DialogAlignment.Center,
      autoCancel: true,
      builder: (): void => { this.LoginDialog() },
      onDidDisappear: (): void => {
        const wasOpen = this.loginDialogOpen
        this.loginDialogId = -1
        this.loginDialogOpen = false
        if (wasOpen) this.syncDisplayedAccount()
      },
    }).then((id: number): void => {
      if (this.loginDialogOpen) this.loginDialogId = id
      else prompt.closeCustomDialog(id)
    }).catch((): void => {
      if (!this.loginDialogOpen) return
      this.loginDialogOpen = false
      this.guestSubtitle = undefined
      prompt.showToast(komaToastOptions({ message: AppStrings.get('membership_login_failed') }))
    })
  }

  private closeLoginDialog(): void {
    if (this.loginDialogId < 0) return
    const id = this.loginDialogId
    this.loginDialogId = -1
    try {
      this.getUIContext().getPromptAction().closeCustomDialog(id)
    } catch (_) {
      // A system dismissal can remove the dialog before the login callback returns.
    }
  }

  private async signIn(): Promise<void> {
    const context = this.getUIContext().getHostContext() as common.UIAbilityContext
    await this.service.login(context)
    if (this.service.account !== undefined) this.closeLoginDialog()
  }

  @Builder
  private LoginDialog() {
    CustomContentDialogV2({
      contentAreaPadding: {
        top: LengthMetrics.vp(ThemeConstants.SPACE_XL),
        bottom: LengthMetrics.vp(ThemeConstants.SPACE_XL),
        start: LengthMetrics.vp(ThemeConstants.SPACE_XL),
        end: LengthMetrics.vp(ThemeConstants.SPACE_XL),
      },
      contentBuilder: (): void => { this.LoginDialogContent() },
    })
  }

  @Builder
  private LoginDialogContent() {
    Column({ space: ThemeConstants.SPACE_XL }) {
      Column({ space: ThemeConstants.SPACE_SM }) {
        AppIconPreview({ option: this.appIcon, iconSize: 64 })
        Text($r('app.string.app_name'))
          .fontSize(ThemeConstants.FONT_SIZE_HEADING)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.font_primary'))
      }
      Column({ space: ThemeConstants.SPACE_SM }) {
        if (this.loginStatus().length > 0) {
          Text(this.loginStatus())
            .fontSize(ThemeConstants.FONT_SIZE_BODY)
            .fontColor($r('sys.color.font_secondary'))
            .textAlign(TextAlign.Center)
        }
        // Use the card's existing Account Kit authorization action.
        Button({ type: ButtonType.Capsule }) {
          Text(AppStrings.get('membership_login'))
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(Color.White)
            .textAlign(TextAlign.Center)
        }
        .width('100%')
        .constraintSize({ maxWidth: 220, minHeight: ThemeConstants.BUTTON_HEIGHT })
        .padding({ left: ThemeConstants.SPACE_LG, right: ThemeConstants.SPACE_LG,
          top: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_SM })
        .backgroundColor('#CF0A2C')
        .enabled(!this.service.busy)
        .onClick(() => { void this.signIn() })
      }
      .width('100%')
    }
    .width('100%')
  }

  @Builder
  private MembershipActions() {
    ListDivider({ leftMargin: ThemeConstants.SPACE_MD, rightMargin: ThemeConstants.SPACE_MD })
    Row({ space: ThemeConstants.SPACE_SM }) {
      Text(this.displayedAccount === undefined ? AppStrings.get('membership_inactive') :
        membershipStatus(this.displayedAccount, this.service.activePro))
        .fontSize(ThemeConstants.FONT_SIZE_BODY)
        .fontColor(ThemeConstants.TEXT_SECONDARY)
        .layoutWeight(1)
      Button({ type: ButtonType.Normal, stateEffect: true }) {
        Text(AppStrings.get('membership_center'))
          .fontColor($r('app.color.koma_membership_button_text'))
          .fontSize(ThemeConstants.FONT_SIZE_LIST_ITEM)
          .fontWeight(FontWeight.Medium)
          .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD,
            top: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_SM })
          .borderRadius(ThemeConstants.RADIUS_ROUND)
          .backgroundColor($r('app.color.koma_membership_button_fill'))
      }
      .constraintSize({ minHeight: 48, maxWidth: '60%' })
      .padding(0)
      .backgroundColor(Color.Transparent)
      .onClick(() => {
        if (this.service.account !== undefined) this.onMembership()
      })
    }
    .width('100%')
    // Match the section's bottom inset with the space below the divider.
    .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD,
      top: ThemeConstants.LIST_SECTION_INSET })
  }

  build() {
    GroupedListSection() {
      Button({ type: ButtonType.Normal, stateEffect: true }) {
        MembershipIdentity({
          title: this.displayedAccount === undefined ? AppStrings.get('membership_login') : accountName(this.displayedAccount),
          subtitle: this.displayedAccount === undefined ? (this.guestSubtitle ?? this.loginStatus()) :
            AppStrings.get('membership_signed_in'),
          avatar: this.displayedAccount?.avatar ?? '',
          signedOut: this.displayedAccount === undefined,
          animateContent: true,
        })
      }
      .width('100%')
      .padding(0)
      .borderRadius(ThemeConstants.GROUPED_LIST_INNER_RADIUS)
      .backgroundColor(Color.Transparent)
      .enabled(this.displayedAccount !== undefined || !this.service.busy)
      .onClick(() => {
        if (this.displayedAccount === undefined) this.openLoginDialog()
        else this.onAccount()
      })
      if (this.displayedAccount !== undefined) {
        Column() {
          this.MembershipActions()
        }
        .width('100%')
        .transition(TransitionEffect.OPACITY)
      }
    }
  }
}

@ComponentV2
export struct MembershipAccountContent {
  @Param service: MembershipService = appMembership
  @Event onSignedOut: () => void = () => {}

  build() {
    SecondaryListScaffold({ listSpace: ThemeConstants.SPACE_LG }) {
      if (this.service.account !== undefined) {
        ListItem() {
          GroupedListSection() {
            MembershipIdentity({
              title: accountName(this.service.account),
              subtitle: membershipStatus(this.service.account, this.service.activePro),
              avatar: this.service.account.avatar,
            })
          }
        }
        if (this.service.activePro) {
          ListItem() {
            GroupedListSection() {
              Column({ space: ThemeConstants.SPACE_SM }) {
                Text(AppStrings.get('membership_owned_benefits')).fontWeight(FontWeight.Medium)
                ForEach(PRO_BENEFIT_KEYS, (benefit: string) => {
                  Text(AppStrings.get(benefit)).fontColor(ThemeConstants.TEXT_SECONDARY)
                }, (benefit: string): string => benefit)
              }
              .alignItems(HorizontalAlign.Start)
              .padding(ThemeConstants.SPACE_MD)
              .width('100%')
            }
          }
        }
        ListItem() {
          GroupedListSection() {
            if (this.service.account.subscription) {
              Button(AppStrings.get('membership_manage'), { buttonStyle: ButtonStyleMode.TEXTUAL })
                .enabled(!this.service.busy)
                .width('100%')
                .onClick(() => {
                  void this.service.manage(this.getUIContext().getHostContext() as common.UIAbilityContext)
                })
            }
            Button(AppStrings.get('membership_logout'), { buttonStyle: ButtonStyleMode.TEXTUAL })
              .enabled(!this.service.busy)
              .width('100%')
              .onClick(async () => { if (await this.service.logout()) this.onSignedOut() })
          }
        }
        if (this.service.accountMessage.length > 0) {
          ListItem() {
            Text(AppStrings.get(this.service.accountMessage))
              .fontColor(ThemeConstants.TEXT_SECONDARY)
          }
        }
      }
    }
  }
}

@ComponentV2
export struct MembershipCenter {
  @Param service: MembershipService = appMembership
  @Event onClose: () => void = () => {}

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private get availableProducts(): iap.Product[] {
    return this.service.products.filter((product: iap.Product): boolean =>
      product.type !== iap.ProductType.AUTORENEWABLE || renewalPeriod(product).length > 0)
  }

  build() {
    KomaModalScaffold({ title: AppStrings.get('membership_center'), onClose: () => { this.onClose() } }) {
      if (this.service.account !== undefined) {
        ListItem() {
          Text(membershipStatus(this.service.account, this.service.activePro)).fontWeight(FontWeight.Medium)
        }
      }
      ListItem() {
        Column({ space: ThemeConstants.SPACE_SM }) {
          Text(AppStrings.get('membership_pro_benefits')).fontWeight(FontWeight.Medium)
          ForEach(PRO_BENEFIT_KEYS, (benefit: string) => {
            Text(AppStrings.get(benefit)).fontColor(ThemeConstants.TEXT_SECONDARY)
          }, (benefit: string): string => benefit)
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
      }
      if (this.service.catalogLoading) {
        ListItem() {
          Text(AppStrings.get('membership_loading')).fontColor(ThemeConstants.TEXT_SECONDARY)
        }
      } else if (this.availableProducts.length === 0 && this.service.purchaseMessage.length === 0) {
        ListItem() {
          Text(AppStrings.get('membership_no_products')).fontColor(ThemeConstants.TEXT_SECONDARY)
        }
      }
      if (this.service.account !== undefined && !this.service.activePro && !this.service.catalogLoading) {
        ForEach(this.availableProducts, (product: iap.Product) => {
          ListItem() {
            GroupedListSection() {
              Column({ space: ThemeConstants.SPACE_SM }) {
                Text(product.name).fontWeight(FontWeight.Medium)
                if (product.description.length > 0) {
                  Text(product.description).fontColor(ThemeConstants.TEXT_SECONDARY)
                }
                Text(product.localPrice ?? product.price).fontWeight(FontWeight.Medium)
                if (product.type === iap.ProductType.AUTORENEWABLE) {
                  Text(AppStrings.format('membership_renews', product.localPrice ?? product.price, renewalPeriod(product)))
                    .fontColor(ThemeConstants.TEXT_SECONDARY)
                }
                Button(AppStrings.get('membership_buy'))
                  .enabled(!this.service.busy)
                  .onClick(() => { void this.service.purchase(this.context(), product) })
              }
              .alignItems(HorizontalAlign.Start)
              .padding(ThemeConstants.SPACE_MD)
              .width('100%')
            }
          }
        }, (product: iap.Product): string => product.id)
      }
      ListItem() {
        Column() {
          if (this.service.account?.subscription) {
            Button(AppStrings.get('membership_manage'), { buttonStyle: ButtonStyleMode.TEXTUAL })
              .enabled(!this.service.busy)
              .width('100%')
              .onClick(() => { void this.service.manage(this.context()) })
          }
          Button(AppStrings.get('membership_restore'), { buttonStyle: ButtonStyleMode.TEXTUAL })
            .enabled(this.service.account !== undefined && !this.service.busy && !this.service.catalogLoading)
            .width('100%')
            .onClick(() => { void this.service.restore(this.context()) })
          if (this.service.purchaseMessage === 'membership_catalog_failed') {
            Button(AppStrings.get('common_retry'), { buttonStyle: ButtonStyleMode.TEXTUAL })
              .width('100%')
              .onClick(() => { void this.service.loadCatalog(this.context()) })
          }
          if (this.service.purchaseMessage.length > 0) {
            Text(AppStrings.get(this.service.purchaseMessage)).fontColor(ThemeConstants.TEXT_SECONDARY)
          }
        }
        .width('100%')
      }
    }
  }
}
