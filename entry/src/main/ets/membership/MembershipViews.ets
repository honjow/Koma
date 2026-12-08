import { common } from '@kit.AbilityKit'
import { CustomContentDialogV2, LengthMetrics } from '@kit.ArkUI'
import { AppStrings } from '../i18n/AppStrings'
import { AppIconPreview } from '../components/AppIconPicker'
import { GroupedListSection, ListDivider } from '../components/ui/GroupedListSection'
import { ConciseListRow } from '../components/ui/ConciseListRow'
import { SecondaryListScaffold } from '../components/SecondaryListScaffold'
import { AppIconOption } from '../model/AppIconSettings'
import { komaDialogMaterial, komaToastOptions, komaShowToast } from '../theme/KomaPopupOptions'
import { ThemeConstants } from '../theme/ThemeConstants'
import { appMembership, MembershipAccount, MembershipService } from './MembershipService'
import { membershipStatusText } from './MembershipStatusText'

const MEMBERSHIP_TAGLINES = [
  'membership_tagline_stories', 'membership_tagline_next_page', 'membership_tagline_time',
  'membership_tagline_bookshelf', 'membership_tagline_world',
]
let lastMembershipTagline = -1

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
  @Param active: boolean = true
  @Require @Param appIcon: AppIconOption
  @Event onAccount: () => void = () => {}
  @Event onMembership: () => void = () => {}
  @Local private displayedAccount?: MembershipAccount = undefined
  @Local private guestSubtitle?: string = undefined
  @Local private readingTagline: string = MEMBERSHIP_TAGLINES[0]
  private loginDialogOpen: boolean = false
  private loginDialogId: number = -1

  private loginStatus(): string {
    if (this.service.busy) return AppStrings.get('membership_loading')
    return this.service.accountMessage.length > 0 ? AppStrings.get(this.service.accountMessage) : ''
  }

  aboutToAppear(): void {
    this.displayedAccount = this.service.account
    this.onActiveChanged()
  }

  @Monitor('active')
  private onActiveChanged(): void {
    if (!this.active) return
    const available = MEMBERSHIP_TAGLINES.length - (lastMembershipTagline < 0 ? 0 : 1)
    const slot = Math.floor(Math.random() * available)
    lastMembershipTagline = lastMembershipTagline >= 0 && slot >= lastMembershipTagline ? slot + 1 : slot
    this.readingTagline = MEMBERSHIP_TAGLINES[lastMembershipTagline]
    this.warmCatalog()
  }

  private warmCatalog(): void {
    if (this.active && this.service.account !== undefined) {
      this.service.warmCatalog(this.getUIContext().getHostContext() as common.UIAbilityContext)
    }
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
    if (this.displayedAccount === undefined && next !== undefined) this.warmCatalog()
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
      Text(AppStrings.get(this.readingTagline))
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
  @Event onOpenAutomaticUpdates: () => void = () => {}
  @Event onOpenCloudBackup: () => void = () => {}

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private async manageSubscription(): Promise<void> {
    if (!await this.service.manage(this.context())) {
      komaShowToast(this.getUIContext(), komaToastOptions({
        message: AppStrings.get('membership_service_failed'),
      }))
    }
  }

  build() {
    SecondaryListScaffold({ listSpace: ThemeConstants.SPACE_LG }) {
      if (this.service.account !== undefined) {
        ListItem() {
          GroupedListSection() {
            MembershipIdentity({
              title: accountName(this.service.account),
              subtitle: membershipStatusText(this.service.activePro, this.service.account.expiresAt),
              avatar: this.service.account.avatar,
            })
            if (this.service.account.subscription || (this.service.activePro && this.service.account.expiresAt === 0)) {
              ListDivider({ leftMargin: ThemeConstants.SPACE_MD, rightMargin: ThemeConstants.SPACE_MD })
              ConciseListRow({
                title: AppStrings.get('membership_manage'), showChevron: true,
                isEnabled: !this.service.busy,
                action: () => { void this.manageSubscription() },
              })
            }
          }
        }
        if (this.service.activePro) {
          ListItem() {
            GroupedListSection({ title: AppStrings.get('membership_settings') }) {
              ConciseListRow({
                title: AppStrings.get('membership_hide_badges'), showVipBadge: true, showChevron: false,
                wrapTitle: true, wrapTitleByWord: true,
                hasSwitch: true, checked: this.service.hideVipBadges, isEnabled: !this.service.savingVipBadges,
                switchAction: async (hidden: boolean) => {
                  if (!await this.service.setVipBadgesHidden(this.context(), hidden)) {
                    this.getUIContext().getPromptAction().showToast(komaToastOptions({
                      message: AppStrings.get('membership_badges_save_failed'),
                    }))
                  }
                },
              })
              ListDivider({ leftMargin: ThemeConstants.SPACE_MD, rightMargin: ThemeConstants.SPACE_MD })
              ConciseListRow({
                title: AppStrings.get('settings_row_library_auto_update_title'),
                showVipBadge: this.service.shouldShowVipBadges(), showChevron: true,
                action: this.onOpenAutomaticUpdates,
              })
              ListDivider({ leftMargin: ThemeConstants.SPACE_MD, rightMargin: ThemeConstants.SPACE_MD })
              ConciseListRow({
                title: AppStrings.get('backup_auto_cloud_title'),
                showVipBadge: this.service.shouldShowVipBadges(), showChevron: true,
                action: this.onOpenCloudBackup,
              })
            }
          }
        }
        ListItem() {
          Button(AppStrings.get('membership_logout'), { type: ButtonType.Capsule })
            .buttonStyle(ButtonStyleMode.NORMAL)
            .fontSize($r('sys.float.Body_L'))
            .fontWeight(FontWeight.Medium)
            .fontColor(ThemeConstants.TEXT_PRIMARY)
            .constraintSize({ minHeight: 48 })
            .enabled(!this.service.busy)
            .width('100%')
            .onClick(async () => { if (await this.service.logout()) this.onSignedOut() })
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
