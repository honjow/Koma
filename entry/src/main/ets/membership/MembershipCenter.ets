import { komaBlurDisabled } from '../theme/KomaMaterial'
import { common } from '@kit.AbilityKit'
import { util } from '@kit.ArkTS'
import { iap } from '@kit.IAPKit'
import { HdsNavDestination, HdsNavDestinationTitleMode } from '@kit.UIDesignKit'
import { AppIconPreview } from '../components/AppIconPicker'
import { KomaModalNavigation, KomaModalNavigationScaffold } from '../components/KomaModalNavigation'
import { KomaModalContent, komaModalCloseAction, komaModalTitleBarOptions } from '../components/KomaModalScaffold'
import { LIST_DISCLOSURE_MS } from '../components/ui/ListDisclosureContent'
import { AppStrings } from '../i18n/AppStrings'
import { APP_ICON_OPTIONS, AppIconOption } from '../model/AppIconSettings'
import { connectLayoutSafeArea, LayoutSafeAreaState } from '../state/LayoutSafeAreaState'
import { komaToastOptions } from '../theme/KomaPopupOptions'
import { ThemeConstants } from '../theme/ThemeConstants'
import { CutoutRect, viewportFromArea } from '../utils/ContentCutout'
import { appMembership, MembershipService } from './MembershipService'
import { MembershipLaunchOffer, membershipOffer, MembershipOffer, membershipOfferOrder } from './MembershipOffers'
import { membershipStatusText } from './MembershipStatusText'

export const MEMBERSHIP_CENTER_HOME = 'membership-center-home'
const AGREEMENT_PAGE = 'membership-service-agreement'

interface ComparisonRow {
  name: string
  free: string
  member: string
}

interface AgreementSection {
  title: string
  paragraphs: string[]
}

interface MembershipAgreement {
  intro: string
  sections: AgreementSection[]
}

interface AgreementRoute {
  scroller: Scroller
  agreement: MembershipAgreement
}

const COMPARISON: ComparisonRow[] = [
  { name: 'membership_table_icons', free: 'membership_table_icons_free', member: 'membership_table_icons_all' },
  { name: 'membership_table_libraries', free: 'membership_table_one_library', member: 'membership_table_many_libraries' },
  { name: 'membership_table_upscale', free: 'membership_table_basic_models', member: 'membership_table_advanced_models' },
  { name: 'comic_translation_settings_title', free: 'membership_table_unavailable', member: 'membership_table_translation' },
  { name: 'membership_benefit_cover_enhancement', free: 'membership_table_unavailable', member: 'membership_table_cover' },
  { name: 'membership_table_updates', free: 'membership_table_manual', member: 'membership_benefit_auto_update' },
  { name: 'settings_continuation_enabled_title', free: 'membership_table_local_reading', member: 'membership_table_nearby' },
  { name: 'settings_row_reader_smart_key_title', free: 'membership_table_unavailable', member: 'membership_table_supported_devices' },
  { name: 'backup_auto_heading', free: 'backup_task_files', member: 'membership_table_cloud_backup' },
]

@ComponentV2
struct MembershipAgreementPage {
  @Require @Param scroller: Scroller
  @Require @Param agreement: MembershipAgreement
  @Local private safeArea: LayoutSafeAreaState = connectLayoutSafeArea()

  build() {
    List({ scroller: this.scroller, space: ThemeConstants.SPACE_LG }) {
      ListItem() {
        Text(this.agreement.intro)
          .fontSize(ThemeConstants.FONT_SIZE_BODY)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
          .lineHeight(24)
      }
      ForEach(this.agreement.sections, (section: AgreementSection) => {
        ListItem() {
          Column({ space: ThemeConstants.SPACE_SM }) {
            Divider().color(ThemeConstants.DIVIDER)
            Text(section.title).fontSize(ThemeConstants.FONT_SIZE_TITLE).fontWeight(FontWeight.Medium)
            ForEach(section.paragraphs, (paragraph: string) => {
              Text(paragraph).fontSize(ThemeConstants.FONT_SIZE_BODY).lineHeight(24)
            }, (paragraph: string): string => paragraph)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
      }, (section: AgreementSection): string => section.title)
    }
    .width('100%')
    .height('100%')
    .contentStartOffset(ThemeConstants.SPACE_SM)
    .contentEndOffset(this.safeArea.bottomAvoidHeight + ThemeConstants.SPACE_LG)
    .scrollBar(BarState.Off)
    .clip(false)
    .cachedCount(3, true)
    .edgeEffect(EdgeEffect.Spring)
  }
}

@ComponentV2
export struct MembershipCenter {
  @Require @Param navigation: KomaModalNavigation
  @Param service: MembershipService = appMembership
  @Param appIcon: AppIconOption = APP_ICON_OPTIONS[0]
  @Event onClose: () => void = () => {}
  @Local private selectedId: string = ''
  @Local private agreed: boolean = false
  @Local private expanded: boolean = false
  @Local private checkoutHeight: number = 0
  @Local private checkoutViewport?: CutoutRect = undefined
  @Local private displayedActivePro: boolean = false
  @Local private displayedProducts: iap.Product[] = []
  @Local private now: number = Date.now()
  @Local private safeArea: LayoutSafeAreaState = connectLayoutSafeArea()
  private campaignTimer: number = -1
  private presented: boolean = false

  private context(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  @Computed
  private get offers(): MembershipOffer[] {
    const offers: MembershipOffer[] = []
    for (const product of this.displayedProducts) {
      const offer = membershipOffer(product, this.service.launchOffer, this.now)
      if (offer !== undefined) offers.push(offer)
    }
    return offers.sort((left: MembershipOffer, right: MembershipOffer): number =>
      membershipOfferOrder(left) - membershipOfferOrder(right))
  }

  @Computed
  private get selected(): MembershipOffer | undefined {
    const chosen = this.offers.find((offer: MembershipOffer): boolean => offer.id === this.selectedId)
    if (chosen !== undefined) return chosen
    // Default to the verified current plan until the user picks a different one.
    const currentId = this.service.activePro ? this.service.account?.productId : undefined
    return this.offers.find((offer: MembershipOffer): boolean => offer.id === currentId)
  }

  @Computed
  private get canChoosePlan(): boolean {
    const account = this.service.account
    return account !== undefined && (!this.displayedActivePro || account.expiresAt > 0)
  }

  @Computed
  private get showCheckout(): boolean { return this.canChoosePlan && this.offers.length > 0 }

  @Computed
  private get hasSubscription(): boolean { return this.service.activePro && this.service.account?.subscription === true }

  aboutToAppear(): void {
    this.presented = true
    this.displayedActivePro = this.service.activePro
    this.displayedProducts = this.service.products
    this.refreshCampaignTime()
  }

  aboutToDisappear(): void {
    this.presented = false
    if (this.campaignTimer >= 0) clearTimeout(this.campaignTimer)
  }

  @Monitor('service.activePro')
  private onMembershipChange(): void {
    this.getUIContext().animateTo({ duration: LIST_DISCLOSURE_MS, curve: Curve.FastOutSlowIn },
      (): void => { this.displayedActivePro = this.service.activePro })
  }

  @Monitor('service.products')
  private onProductsChange(): void {
    const products = this.service.products
    if ((this.displayedProducts.length > 0) === (products.length > 0)) {
      this.displayedProducts = products
    } else {
      // Keep the plan section mounted while its first catalogue replaces the loading message.
      this.getUIContext().animateTo({ duration: LIST_DISCLOSURE_MS, curve: Curve.FastOutSlowIn },
        (): void => { this.displayedProducts = products })
    }
    if (!products.some((product: iap.Product): boolean => product.id === this.selectedId)) {
      this.selectedId = ''
      this.agreed = false
    }
    this.refreshCampaignTime()
  }

  @Monitor('service.launchOffer')
  private onOfferChange(monitor: IMonitor): void {
    const changes = monitor.value<MembershipLaunchOffer | undefined>('service.launchOffer')
    const product = this.selected?.product
    if (changes !== undefined && product !== undefined) {
      const before = membershipOffer(product, changes.before, this.now)
      const after = membershipOffer(product, changes.now, this.now)
      if (before?.price !== after?.price || before?.deadline !== after?.deadline) this.agreed = false
    }
    this.refreshCampaignTime()
  }

  private refreshCampaignTime(): void {
    if (this.campaignTimer >= 0) clearTimeout(this.campaignTimer)
    this.campaignTimer = -1
    const before = this.selected
    this.now = Date.now()
    const after = this.selected
    if (before?.price !== after?.price || before?.trialPeriod !== after?.trialPeriod) this.agreed = false
    let next = Number.POSITIVE_INFINITY
    const campaign = this.service.launchOffer
    if (campaign !== undefined && this.service.products.some((product): boolean => product.id === campaign.productId)) {
      if (campaign.startsAt > this.now) next = Math.min(next, campaign.startsAt)
      if (campaign.endsAt > this.now) next = Math.min(next, campaign.endsAt)
    }
    if (Number.isFinite(next)) {
      this.campaignTimer = setTimeout((): void => this.refreshCampaignTime(),
        Math.min(2147483647, Math.max(1, next - this.now)))
    }
  }

  private statusLabel(): string {
    return membershipStatusText(this.service.activePro, this.service.account?.expiresAt ?? -1)
  }

  private isCurrentPlan(offer?: MembershipOffer): boolean {
    return offer !== undefined && this.service.activePro && this.service.account?.productId === offer.id
  }

  private switchesSubscription(offer?: MembershipOffer): boolean {
    return this.hasSubscription && offer?.product?.type === iap.ProductType.AUTORENEWABLE && !this.isCurrentPlan(offer)
  }

  private canCheckout(offer?: MembershipOffer): boolean {
    const product = offer?.product
    return product !== undefined && !this.service.busy && !this.isCurrentPlan(offer) &&
      (this.switchesSubscription(offer) || (this.agreed && this.service.canPurchaseProduct(product)))
  }

  private renewalText(offer: MembershipOffer): string {
    return AppStrings.format('membership_renewal_line', offer.price, offer.period)
  }

  private planNote(offer: MembershipOffer): string {
    if (this.isCurrentPlan(offer)) return AppStrings.get('membership_current_plan')
    if (offer.trialPeriod && !this.hasSubscription) return AppStrings.format('membership_trial_duration', offer.trialPeriod)
    if (offer.kind === 'monthly') return AppStrings.get('membership_renewal_monthly')
    if (offer.kind === 'yearly') return AppStrings.get('membership_renewal_yearly')
    if (offer.period) return AppStrings.format('membership_renewal_card', offer.period)
    return AppStrings.get('membership_single_purchase')
  }

  private checkoutNote(offer: MembershipOffer): string {
    if (this.hasSubscription && offer.kind === 'lifetime') return AppStrings.get('membership_lifetime_upgrade_note')
    if (this.hasSubscription && offer.period) return this.planNote(offer)
    if (offer.trialPeriod) return AppStrings.format('membership_trial_renewal', offer.price, offer.period)
    return offer.period ? this.renewalText(offer) : this.planNote(offer)
  }

  private checkoutLabel(offer?: MembershipOffer): string {
    if (this.isCurrentPlan(offer)) return AppStrings.get('membership_current_plan')
    if (this.switchesSubscription(offer) || (offer === undefined && this.hasSubscription)) {
      return AppStrings.get('membership_change_plan')
    }
    if (this.service.activePro && offer?.kind === 'lifetime') return AppStrings.get('membership_upgrade_lifetime')
    if (offer?.trialPeriod) return AppStrings.format('membership_trial_start', offer.trialPeriod)
    if (offer?.kind === 'lifetime') return AppStrings.get('membership_buy_lifetime')
    if (offer?.kind === 'monthly') return AppStrings.get('membership_buy_monthly')
    if (offer?.kind === 'yearly') return AppStrings.get('membership_buy_yearly')
    return AppStrings.get('membership_buy_title')
  }

  private openAgreement(): void {
    if (this.navigation.stack.size() !== 1) return
    // Keep the current page on read failure. A new tap should retry the bundled agreement.
    let agreement: MembershipAgreement
    try {
      const bytes = this.context().resourceManager.getRawFileContentSync('membership/agreement.zh-CN.json')
      agreement = JSON.parse(util.TextDecoder.create('utf-8').decodeToString(bytes)) as MembershipAgreement
      if (typeof agreement.intro !== 'string' || !Array.isArray(agreement.sections) || agreement.sections.length === 0 ||
        !agreement.sections.every((section: AgreementSection): boolean => typeof section.title === 'string' &&
          Array.isArray(section.paragraphs) && section.paragraphs.every((line: string): boolean => typeof line === 'string'))) {
        throw new Error('membership_agreement_invalid')
      }
    } catch (_error) {
      this.showServiceFeedback('common_load_failed')
      return
    }
    const route: AgreementRoute = { scroller: new Scroller(), agreement }
    this.navigation.stack.pushPath({ name: AGREEMENT_PAGE, param: route })
  }

  private async startPurchase(): Promise<void> {
    this.refreshCampaignTime()
    const selected = this.selected
    // A consent and selection belong to this catalogue result. IAP still
    // validates the signed order and the currently authorized Huawei account.
    if (selected?.product === undefined || !this.showCheckout || !this.canCheckout(selected)) return
    if (this.switchesSubscription(selected)) {
      await this.manageSubscription()
      return
    }
    // A late checkout result must not dismiss a newly opened membership center.
    if (await this.service.purchase(this.context(), selected.product) && this.presented) this.onClose()
  }

  private showServiceFeedback(message?: string): void {
    if (message === undefined || !this.presented) return
    try {
      this.getUIContext().getPromptAction().showToast(komaToastOptions({ message: AppStrings.get(message) }))
    } catch (_) {}
  }

  private async manageSubscription(): Promise<void> {
    if (!await this.service.manage(this.context())) this.showServiceFeedback('membership_service_failed')
  }

  private async restorePurchase(): Promise<void> {
    this.showServiceFeedback(await this.service.restore(this.context()))
  }

  @Builder
  private StatusCard() {
    Row({ space: ThemeConstants.SPACE_MD }) {
      AppIconPreview({ option: this.appIcon, iconSize: 39 })
      Column({ space: ThemeConstants.SPACE_XS }) {
        Text(AppStrings.get('membership_koma_vip'))
          .fontSize(ThemeConstants.FONT_SIZE_TITLE)
          .fontWeight(FontWeight.Medium)
        Text(this.statusLabel())
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD,
      top: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_SM })
    .backgroundColor($r('app.color.koma_membership_subtle_surface'))
    .borderRadius(16)
  }

  @Builder
  private OfferCard(offer: MembershipOffer) {
    Column({ space: ThemeConstants.SPACE_XS }) {
      Row({ space: ThemeConstants.SPACE_XS }) {
        Text(offer.name).fontSize(ThemeConstants.FONT_SIZE_BODY).fontWeight(FontWeight.Bold)
        if (offer.deadline) {
          Text(AppStrings.get('membership_launch_badge'))
            .fontSize(ThemeConstants.FONT_SIZE_TAG)
            .fontColor($r('app.color.koma_membership_ink'))
            .padding({ left: ThemeConstants.SPACE_SM, right: ThemeConstants.SPACE_SM, top: 2, bottom: 2 })
            .backgroundColor($r('app.color.koma_membership_comparison_fill'))
            .borderRadius(ThemeConstants.RADIUS_ROUND)
        }
        Blank()
        Radio({ value: offer.id, group: 'membership-plan' })
          .checked(this.selected?.id === offer.id)
          .radioStyle({ checkedBackgroundColor: $r('app.color.koma_membership_ink') })
          .width(18).height(18)
          .hitTestBehavior(HitTestMode.None)
          .accessibilityLevel('no')
      }
      .width('100%')
      Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.End }) {
        Text(offer.price)
          .fontSize(offer.kind === 'lifetime' && this.selected?.id === offer.id ? 31 : 25)
          .lineHeight(offer.kind === 'lifetime' ? 36 : 29)
          .fontWeight(FontWeight.Bold)
          .margin({ right: ThemeConstants.SPACE_SM })
        if (offer.referencePrice) {
          Text(offer.referencePrice)
            .decoration({ type: TextDecorationType.LineThrough })
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor(ThemeConstants.TEXT_SECONDARY)
            .margin({ bottom: 3 })
        } else if (offer.period) {
          Text('/ ' + (offer.kind === 'monthly' ? AppStrings.get('membership_unit_month') :
            offer.kind === 'yearly' ? AppStrings.get('membership_unit_year') : offer.period))
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor(ThemeConstants.TEXT_SECONDARY)
            .margin({ bottom: 3 })
        }
      }
      .width('100%')
      .constraintSize({ minHeight: offer.kind === 'lifetime' ? 36 : 29 })
      if (offer.deadline) {
        Text(AppStrings.format('membership_offer_ends', offer.deadline))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.koma_membership_ink'))
      }
      Text(this.planNote(offer))
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor(offer.trialPeriod && !this.hasSubscription ?
          $r('app.color.koma_membership_ink') : ThemeConstants.TEXT_SECONDARY)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding(ThemeConstants.SPACE_MD)
    .borderRadius(16)
    .border({ width: 1,
      color: this.selected?.id === offer.id ? $r('app.color.koma_membership_ink') : ThemeConstants.DIVIDER })
    .backgroundColor(this.selected?.id === offer.id ? $r('app.color.koma_membership_comparison_fill') : ThemeConstants.CARD)
    .accessibilityRole(AccessibilityRoleType.RADIO)
    .accessibilityChecked(this.selected?.id === offer.id)
    .accessibilityText(offer.name + ' ' + offer.price + ' ' + this.planNote(offer))
    .onClick((): void => {
      this.selectedId = offer.id
    })
  }

  private comparisonBackdrop(heading: boolean): ResourceColor {
    return heading ? $r('app.color.koma_membership_subtle_surface') : ThemeConstants.CARD
  }

  @Builder
  private ComparisonLine(name: string, free: string, member: string, heading: boolean = false) {
    Row() {
      Text(AppStrings.get(name))
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontWeight(FontWeight.Medium)
        .width('30%')
        .padding({ left: 10, right: 6 })
      Text(AppStrings.get(free))
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor(heading ? ThemeConstants.TEXT_PRIMARY : ThemeConstants.TEXT_SECONDARY)
        .width('32%')
        .padding({ left: 8, right: 6 })
      Text(AppStrings.get(member))
        .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
        .fontColor($r('app.color.koma_membership_ink'))
        .width('38%')
        .padding({ left: 8, right: 9 })
    }
    .width('100%')
    .constraintSize({ minHeight: 38 })
    .padding({ top: ThemeConstants.SPACE_SM, bottom: ThemeConstants.SPACE_SM })
    .linearGradient({
      direction: GradientDirection.Right,
      colors: [
        [this.comparisonBackdrop(heading), 0], [this.comparisonBackdrop(heading), 0.62],
        [$r('app.color.koma_membership_comparison_fill'), 0.62], [$r('app.color.koma_membership_comparison_fill'), 1],
      ],
    })
  }

  @Builder
  private BenefitRows(items: ComparisonRow[]) {
    ForEach(items, (item: ComparisonRow) => {
      Divider().color(ThemeConstants.DIVIDER)
      this.ComparisonLine(item.name, item.free, item.member)
    }, (item: ComparisonRow): string => item.name)
  }

  @Builder
  private Benefits() {
    Column() {
      Row() {
        Text(AppStrings.get('membership_pro_benefits'))
          .fontSize(ThemeConstants.FONT_SIZE_TITLE)
          .fontWeight(FontWeight.Bold)
        Blank()
        Button(AppStrings.get(this.expanded ? 'membership_table_collapse' : 'membership_table_expand'),
          { buttonStyle: ButtonStyleMode.TEXTUAL })
          .fontColor($r('app.color.koma_membership_ink'))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .onClick((): void => {
            this.getUIContext().animateTo({ duration: LIST_DISCLOSURE_MS, curve: Curve.FastOutSlowIn },
              (): void => { this.expanded = !this.expanded })
          })
      }
      .width('100%')
      Column() {
        this.ComparisonLine('membership_table_benefit', 'membership_table_free', 'membership_table_member', true)
        this.BenefitRows(COMPARISON.slice(0, 4))
        if (this.expanded) {
          Column() { this.BenefitRows(COMPARISON.slice(4)) }
            .width('100%')
            .transition(TransitionEffect.OPACITY)
        }
      }
      .width('100%')
      .backgroundColor(ThemeConstants.CARD)
      .border({ width: 1, color: ThemeConstants.DIVIDER })
      .borderRadius(16)
      .clip(true)
    }
    .width('100%')
  }

  @Builder
  private AgreementLink() {
    Button(AppStrings.get('membership_agreement_link'), { buttonStyle: ButtonStyleMode.TEXTUAL })
      .fontColor($r('app.color.koma_membership_ink'))
      .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
      .padding({ left: ThemeConstants.SPACE_XS, right: ThemeConstants.SPACE_XS })
      .constraintSize({ minHeight: 40 })
      .onClick((): void => { this.openAgreement() })
  }

  private checkoutPadding(): Padding {
    const inset = ThemeConstants.SPACE_LG
    const sides: Padding = this.checkoutViewport === undefined ? { left: inset, right: inset } :
      this.safeArea.sidePadding(inset, this.checkoutViewport)
    return { left: sides.left, right: sides.right, bottom: this.safeArea.bottomAvoidHeight }
  }

  @Builder
  private Checkout() {
    Column({ space: ThemeConstants.SPACE_XS }) {
      Divider().color(ThemeConstants.DIVIDER)
      Row({ space: ThemeConstants.SPACE_SM }) {
        Column({ space: ThemeConstants.SPACE_XS }) {
          if (this.selected !== undefined) {
            Text(this.selected.trialPeriod && !this.hasSubscription ?
              AppStrings.format('membership_trial_due_now', this.selected.trialPeriod, this.selected.trialPrice) : this.selected.price)
              .fontSize(ThemeConstants.FONT_SIZE_H3)
              .fontWeight(FontWeight.Bold)
          }
          Text(this.selected === undefined ? AppStrings.get('membership_plan_select_hint') : this.checkoutNote(this.selected))
            .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
            .fontColor(ThemeConstants.TEXT_SECONDARY)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Button(this.checkoutLabel(this.selected), { type: ButtonType.Capsule })
          .fontSize(ThemeConstants.FONT_SIZE_META)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.koma_membership_button_text'))
          .backgroundColor($r('app.color.koma_membership_button_fill'))
          .constraintSize({ minWidth: 118, minHeight: 44, maxWidth: '58%' })
          .padding({ left: ThemeConstants.SPACE_MD, right: ThemeConstants.SPACE_MD })
          .enabled(this.canCheckout(this.selected))
          .onClick((): void => { void this.startPurchase() })
      }
      .width('100%')
      .padding({ top: ThemeConstants.SPACE_XS })
      Row() {
        Checkbox({ name: 'membership-center-agreement' })
          .shape(CheckBoxShape.ROUNDED_SQUARE)
          .select(this.agreed)
          .selectedColor($r('app.color.koma_membership_ink'))
          .accessibilityText(AppStrings.get('membership_agreement_accept'))
          .onChange((checked: boolean): void => { this.agreed = checked })
        Text(AppStrings.get('membership_agreement_accept'))
          .fontSize(ThemeConstants.FONT_SIZE_CAPTION)
          .fontColor(ThemeConstants.TEXT_SECONDARY)
          .onClick((): void => { this.agreed = !this.agreed })
        this.AgreementLink()
      }
      .width('100%')
    }
    .width('100%')
    .padding(this.checkoutPadding())
    // Apply the theme tint across the sheet and inset only the controls. A thick blur on the inset content leaves dark edges in the footer.
    .backgroundEffect(komaBlurDisabled() ? undefined : { radius: 22, color: ThemeConstants.MODAL_CARD })
    .backgroundColor(komaBlurDisabled() ? ThemeConstants.MODAL_CARD : Color.Transparent)
    .transition(TransitionEffect.OPACITY)
    .onAreaChange((_old: Area, area: Area): void => { this.checkoutViewport = viewportFromArea(area) })
    .onSizeChange((_old: SizeOptions, size: SizeOptions): void => {
      const height = Number(size.height)
      if (height > 0 && height !== this.checkoutHeight) this.checkoutHeight = height
    })
  }

  @Builder
  private CenterBody(scroller: Scroller) {
    Stack({ alignContent: Alignment.Bottom }) {
      KomaModalContent() { this.CenterList(scroller) }
      if (this.showCheckout) {
        this.Checkout()
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  private CenterList(scroller: Scroller) {
    List({ scroller, space: ThemeConstants.SPACE_LG }) {
      ListItem() { this.StatusCard() }
      if (this.canChoosePlan) {
        ListItem() {
          Column({ space: ThemeConstants.SPACE_SM }) {
            Text(AppStrings.get('membership_plan_select')).fontSize(ThemeConstants.FONT_SIZE_TITLE)
              .fontWeight(FontWeight.Bold)
            if (this.offers.length > 0) {
              GridRow({ columns: 2, gutter: ThemeConstants.SPACE_SM }) {
                ForEach(this.offers, (offer: MembershipOffer) => {
                  GridCol({ span: offer.kind === 'monthly' || offer.kind === 'yearly' ? 1 : 2 }) {
                    this.OfferCard(offer)
                  }
                }, (offer: MembershipOffer): string => [offer.id, offer.price, offer.trialPrice, offer.trialPeriod,
                  offer.deadline, offer.referencePrice].join('|'))
              }
              .width('100%')
              .transition(TransitionEffect.OPACITY)
            } else if (this.service.purchaseMessage !== 'membership_catalog_failed') {
              Text(AppStrings.get(this.service.catalogLoading ? 'membership_loading' : 'membership_no_products'))
                .fontSize(ThemeConstants.FONT_SIZE_BODY)
                .fontColor(ThemeConstants.TEXT_SECONDARY)
                .transition(TransitionEffect.OPACITY)
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .transition(TransitionEffect.OPACITY)
        }
      }
      ListItem() { this.Benefits() }
      ListItem() {
        Row() {
          Button(AppStrings.get('membership_restore'), { buttonStyle: ButtonStyleMode.TEXTUAL })
            .fontColor($r('app.color.koma_membership_ink'))
            .enabled(this.service.account !== undefined && !this.service.busy)
            .onClick((): void => { void this.restorePurchase() })
          if (this.service.account?.subscription || (this.service.activePro && this.service.account?.expiresAt === 0)) {
            Button(AppStrings.get('membership_manage'), { buttonStyle: ButtonStyleMode.TEXTUAL })
              .fontColor($r('app.color.koma_membership_ink'))
              .enabled(!this.service.busy)
              .onClick((): void => { void this.manageSubscription() })
          }
          Blank()
        }
        .width('100%')
      }
      if (this.service.purchaseMessage.length > 0) {
        ListItem() {
          Column() {
            Text(AppStrings.get(this.service.purchaseMessage)).fontColor(ThemeConstants.TEXT_SECONDARY)
            if (this.service.purchaseMessage === 'membership_catalog_failed') {
              Button(AppStrings.get('common_retry'), { buttonStyle: ButtonStyleMode.TEXTUAL })
                .onClick((): void => { void this.service.loadCatalog(this.context()) })
            }
          }
          .alignItems(HorizontalAlign.Start)
        }
      }
      if (!this.showCheckout) {
        ListItem() {
          Column() { this.AgreementLink() }
            .alignItems(HorizontalAlign.Start)
            .width('100%')
        }
      }
    }
    .width('100%')
    .height('100%')
    // Insets reserve room at the scroll endpoints without shortening the drawing area of the list.
    .contentStartOffset(ThemeConstants.SPACE_XS)
    .contentEndOffset((this.showCheckout ? this.checkoutHeight : this.safeArea.bottomAvoidHeight) + ThemeConstants.SPACE_SM)
    .maintainVisibleContentPosition(true)
    .scrollBar(BarState.Off)
    .clip(false)
    .cachedCount(3, true)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  private Destination(name: string, param: Object) {
    if (name === MEMBERSHIP_CENTER_HOME) {
      HdsNavDestination() {
        this.CenterBody(param as Scroller)
      }
      .titleBar(komaModalTitleBarOptions(AppStrings.get('membership_center'), [komaModalCloseAction(this.onClose)]))
      .titleMode(HdsNavDestinationTitleMode.MODAL)
      .hideBackButton(true)
      .bindToScrollable([param as Scroller])
      .backgroundColor(Color.Transparent)
      .translate({ x: this.navigation.offset(name, param) })
    } else if (name === AGREEMENT_PAGE) {
      HdsNavDestination() {
        KomaModalContent() {
          MembershipAgreementPage({ scroller: (param as AgreementRoute).scroller, agreement: (param as AgreementRoute).agreement })
        }
      }
      .titleBar(komaModalTitleBarOptions(AppStrings.get('membership_agreement_title'), []))
      .titleMode(HdsNavDestinationTitleMode.MODAL)
      .bindToScrollable([(param as AgreementRoute).scroller])
      .backgroundColor(Color.Transparent)
      .translate({ x: this.navigation.offset(name, param) })
    }
  }

  build() {
    KomaModalNavigationScaffold({ navigation: this.navigation,
      destination: (name: string, param: Object): void => { this.Destination(name, param) } })
  }
}
