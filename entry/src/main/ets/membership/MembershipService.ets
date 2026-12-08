import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { asset } from '@kit.AssetStoreKit'
import { authentication } from '@kit.AccountKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { util } from '@kit.ArkTS'
import { iap } from '@kit.IAPKit'
import { MEMBERSHIP_DEBUG_BUILD, MEMBERSHIP_ENABLED } from './MembershipBuild'
import { isActivePro } from './MembershipAccess'
import { HuaweiMembershipPurchases, MembershipGrant } from './HuaweiMembershipPurchases'
import { loadHuaweiMembershipLaunchOffer } from './HuaweiMembershipLaunchConfig'
import { MembershipLaunchOffer } from './MembershipOffers'

export interface MembershipAccount {
  name: string
  avatar: string
  active: boolean
  expiresAt: number
  subscription: boolean
  autoRenews: boolean
  productId?: string
}

interface LocalMembership {
  openId: string
  name: string
  avatar: string
  grant?: MembershipGrant
  checkedAt?: number
}

const AUTH_CANCELLED = 1001502012
const ASSET_NOT_FOUND = 24000002
const MAX_SESSION_ASSET_BYTES = 1024
const MEMBERSHIP_CACHE_MS = 86400000
const PROFILE_ALIAS = util.TextEncoder.create().encodeInto('koma-huawei-membership-v2')
const BADGE_PREFERENCES = 'koma_membership_preferences'
const HIDE_VIP_BADGES = 'hide_vip_badges'

function profileQuery(): asset.AssetMap {
  const map: asset.AssetMap = new Map()
  map.set(asset.Tag.ALIAS, PROFILE_ALIAS)
  return map
}

async function readProfile(): Promise<LocalMembership | undefined> {
  const query = profileQuery()
  query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL)
  query.set(asset.Tag.RETURN_LIMIT, 1)
  try {
    const rows = await asset.query(query)
    const raw = rows[0]?.get(asset.Tag.SECRET) as Uint8Array | undefined
    if (raw === undefined) return undefined
    const profile = JSON.parse(util.TextDecoder.create('utf-8').decodeToString(raw)) as LocalMembership
    return profile.openId ? profile : undefined
  } catch (error) {
    if ((error as BusinessError).code !== ASSET_NOT_FOUND) throw error as Error
    return undefined
  }
}

/** @throws 账号或权益持久化失败时向账号操作流程传播。 */
async function saveProfile(profile: LocalMembership): Promise<void> {
  const values = profileQuery()
  const encoder = util.TextEncoder.create()
  const raw = encoder.encodeInto(JSON.stringify(profile))
  const compact: LocalMembership = {
    openId: profile.openId, name: profile.name, avatar: '', grant: profile.grant, checkedAt: profile.checkedAt,
  }
  values.set(asset.Tag.SECRET, raw.byteLength <= MAX_SESSION_ASSET_BYTES ? raw : encoder.encodeInto(JSON.stringify(compact)))
  values.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED)
  values.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE)
  await asset.add(values)
}

/** @throws 华为账号状态检查失败时向账号操作流程传播。 */
async function isCurrentHuaweiAccount(openId: string): Promise<boolean> {
  const result = await new authentication.HuaweiIDProvider().getHuaweiIDState({
    idType: authentication.IdType.OPEN_ID, idValue: openId,
  })
  return result.state === authentication.State.AUTHORIZED
}

function accessUntil(profile?: LocalMembership): number {
  const grant = profile?.grant
  const checkedAt = profile?.checkedAt ?? 0
  const now = Date.now()
  if (grant === undefined || !Number.isSafeInteger(checkedAt) || checkedAt <= 0 || checkedAt > now ||
    !isActivePro(true, grant.expiresAt)) return -1
  const cachedUntil = checkedAt + MEMBERSHIP_CACHE_MS
  if (cachedUntil <= now) return -1
  return grant.expiresAt === 0 ? cachedUntil : Math.min(grant.expiresAt, cachedUntil)
}

@ObservedV2
export class MembershipService {
  @Trace account?: MembershipAccount = undefined
  @Trace activePro: boolean = false
  @Trace hideVipBadges: boolean = false
  @Trace savingVipBadges: boolean = false
  @Trace busy: boolean = false
  @Trace catalogLoading: boolean = false
  @Trace products: iap.Product[] = []
  @Trace launchOffer?: MembershipLaunchOffer = undefined
  @Trace accountMessage: string = ''
  @Trace purchaseMessage: string = ''
  private profile?: LocalMembership
  private purchases?: HuaweiMembershipPurchases
  private accountVerification?: Promise<void>
  private started: boolean = false
  private catalogGeneration: number = 0
  private expiryTimer: number = -1

  private purchaseKit(context: common.Context): HuaweiMembershipPurchases {
    if (this.purchases === undefined) this.purchases = new HuaweiMembershipPurchases(context)
    return this.purchases
  }

  hasProAccess(): boolean {
    // A public build never opens Account Kit, IAP Kit, or membership storage.
    return !MEMBERSHIP_ENABLED || (this.activePro && accessUntil(this.profile) > 0)
  }

  shouldShowVipBadges(): boolean {
    // Presentation is separate from access. Expired members still see the badges for locked features.
    return MEMBERSHIP_ENABLED && (!this.hasProAccess() || !this.hideVipBadges)
  }

  private async loadVipBadgePreference(context: common.UIAbilityContext): Promise<void> {
    try {
      const store = await preferences.getPreferences(context, BADGE_PREFERENCES)
      this.hideVipBadges = (await store.get(HIDE_VIP_BADGES, false)) === true
    } catch (_) {
      this.hideVipBadges = false
    }
  }

  async setVipBadgesHidden(context: common.UIAbilityContext, hidden: boolean): Promise<boolean> {
    if (!MEMBERSHIP_ENABLED || !this.hasProAccess() || this.savingVipBadges) return false
    if (hidden === this.hideVipBadges) return true
    const previous = this.hideVipBadges
    this.hideVipBadges = hidden
    this.savingVipBadges = true
    try {
      const store = await preferences.getPreferences(context, BADGE_PREFERENCES)
      await store.put(HIDE_VIP_BADGES, hidden)
      await store.flush()
      return true
    } catch (_) {
      this.hideVipBadges = previous
      return false
    } finally {
      this.savingVipBadges = false
    }
  }

  static async backgroundProExpiry(): Promise<number> {
    if (!MEMBERSHIP_ENABLED) return 0
    // Huawei's purchase query accepts a UIAbilityContext. The separate scheduler may only reuse a recent check.
    try {
      const profile = await readProfile()
      return profile !== undefined && await isCurrentHuaweiAccount(profile.openId) ? accessUntil(profile) : -1
    } catch (_) {
      return -1
    }
  }

  private presentProfile(profile?: LocalMembership): void {
    this.profile = profile
    if (this.expiryTimer >= 0) clearTimeout(this.expiryTimer)
    this.expiryTimer = -1
    const deadline = accessUntil(profile)
    this.activePro = deadline > 0
    this.account = profile === undefined ? undefined : {
      name: profile.name,
      avatar: profile.avatar,
      active: this.activePro,
      expiresAt: profile.grant?.expiresAt ?? -1,
      subscription: profile.grant?.subscription ?? false,
      autoRenews: profile.grant?.autoRenews ?? false,
      productId: profile.grant?.productId,
    }
    if (deadline > 0) {
      this.expiryTimer = setTimeout((): void => this.presentProfile(this.profile), Math.max(1, deadline - Date.now()))
    }
  }

  private async removeProfile(): Promise<void> {
    try {
      await asset.remove(profileQuery())
    } catch (error) {
      if ((error as BusinessError).code !== ASSET_NOT_FOUND) throw error as Error
    }
    this.presentProfile()
    this.products = []
    this.launchOffer = undefined
    this.catalogLoading = false
    this.catalogGeneration += 1
    this.purchaseMessage = ''
  }

  /** @throws 账号校验或权益保存失败时向购买或刷新流程传播。 */
  private async applyGrant(profile: LocalMembership, grant?: MembershipGrant): Promise<void> {
    if (this.profile?.openId !== profile.openId || !await isCurrentHuaweiAccount(profile.openId)) {
      throw new Error('membership_account_changed')
    }
    const checked: LocalMembership = {
      openId: profile.openId, name: profile.name, avatar: profile.avatar, grant, checkedAt: Date.now(),
    }
    await saveProfile(checked)
    this.presentProfile(checked)
  }

  /** @throws 购买记录刷新或权益保存失败时向账号操作传播。 */
  private async refresh(context: common.UIAbilityContext, profile: LocalMembership): Promise<void> {
    const grant = await this.purchaseKit(context).refresh(context,
      async (pending: MembershipGrant): Promise<void> => this.applyGrant(profile, pending))
    await this.applyGrant(profile, grant)
  }

  async onForeground(context: common.UIAbilityContext): Promise<void> {
    if (!MEMBERSHIP_ENABLED || (this.busy && this.accountVerification === undefined)) return
    if (this.accountVerification !== undefined) {
      await this.accountVerification
      return
    }
    if (this.started && this.profile === undefined) return
    this.busy = true
    const run = this.loadForeground(context, !this.started)
    this.started = true
    this.accountVerification = run
    try {
      await run
    } finally {
      this.accountVerification = undefined
      this.busy = false
    }
  }

  async start(context: common.UIAbilityContext): Promise<void> {
    if (!this.started || this.accountVerification !== undefined) await this.onForeground(context)
  }

  private async loadForeground(context: common.UIAbilityContext, restore: boolean): Promise<void> {
    try {
      if (restore) await this.loadVipBadgePreference(context)
      const profile = restore ? await readProfile() : this.profile
      if (profile === undefined) return
      if (!await isCurrentHuaweiAccount(profile.openId)) {
        await this.removeProfile()
        return
      }
      this.presentProfile(profile)
      await this.refresh(context, profile)
      this.accountMessage = ''
    } catch (_) {
      this.accountMessage = 'membership_service_failed'
    }
  }

  async login(context: common.UIAbilityContext): Promise<void> {
    if (!MEMBERSHIP_ENABLED || this.busy || this.account !== undefined) return
    this.busy = true
    this.accountMessage = ''
    try {
      const request = new authentication.HuaweiIDProvider().createAuthorizationWithHuaweiIDRequest()
      request.scopes = ['openid', 'profile']
      request.state = util.generateRandomUUID()
      request.forceAuthorization = true
      const controller = new authentication.AuthenticationController(context)
      const result = await controller.executeRequest(request) as authentication.AuthorizationWithHuaweiIDResponse
      if (result.state !== request.state || !result.data?.openID || !await isCurrentHuaweiAccount(result.data.openID)) {
        throw new Error('authorization failed')
      }
      const profile: LocalMembership = {
        openId: result.data.openID,
        name: result.data.nickName?.trim().slice(0, 100) ?? '',
        avatar: result.data.avatarUri?.startsWith('https://') ? result.data.avatarUri : '',
      }
      await saveProfile(profile)
      this.started = true
      this.presentProfile(profile)
      try {
        await this.refresh(context, profile)
      } catch (_) {
        this.accountMessage = 'membership_service_failed'
      }
    } catch (error) {
      const code = (error as BusinessError).code
      if (MEMBERSHIP_DEBUG_BUILD) console.warn('KomaMembership account authorization code=' + String(code ?? 0))
      if (code !== AUTH_CANCELLED) this.accountMessage = 'membership_login_failed'
    } finally {
      this.busy = false
    }
  }

  async logout(): Promise<boolean> {
    if (this.busy) return false
    this.busy = true
    this.accountMessage = ''
    try {
      await this.removeProfile()
      return true
    } catch (_) {
      this.accountMessage = 'membership_service_failed'
      return false
    } finally {
      this.busy = false
    }
  }

  async loadCatalog(context: common.UIAbilityContext): Promise<void> {
    if (!MEMBERSHIP_ENABLED || this.profile === undefined || this.catalogLoading) return
    const generation = ++this.catalogGeneration
    this.catalogLoading = true
    this.purchaseMessage = ''
    // AGC describes the offer only. A slow or failed fetch never blocks the IAP catalogue or supplies a payment amount.
    void loadHuaweiMembershipLaunchOffer(context.getApplicationContext()).then((offer: MembershipLaunchOffer | undefined): void => {
      if (this.catalogGeneration === generation) this.launchOffer = offer
    })
    try {
      const products = await this.purchaseKit(context).products(context)
      if (this.catalogGeneration === generation) this.products = products
    } catch (_) {
      if (this.catalogGeneration === generation) this.purchaseMessage = 'membership_catalog_failed'
    } finally {
      if (this.catalogGeneration === generation) this.catalogLoading = false
    }
  }

  warmCatalog(context: common.UIAbilityContext): void {
    if (this.products.length === 0 && this.purchaseMessage === '') void this.loadCatalog(context)
  }

  canPurchaseProduct(product: iap.Product): boolean {
    if (!MEMBERSHIP_ENABLED || this.profile === undefined) return false
    if (!this.hasProAccess()) return true
    // The Huawei subscription manager handles switches in the same subscription group.
    return this.profile.grant?.expiresAt !== 0 && product.type === iap.ProductType.NONCONSUMABLE
  }

  async purchase(context: common.UIAbilityContext, product: iap.Product): Promise<boolean> {
    const profile = this.profile
    if (this.busy || profile === undefined || !this.canPurchaseProduct(product)) return false
    this.busy = true
    this.purchaseMessage = ''
    try {
      const kit = this.purchaseKit(context)
      if (!await isCurrentHuaweiAccount(profile.openId)) {
        await this.removeProfile()
        return false
      }
      const challenge = util.generateRandomUUID()
      const receipt = await kit.beginPurchase(context, product, challenge)
      const environment = await kit.environment(context)
      const order = await kit.receipt(context, product.type, receipt, environment, product.id, challenge)
      if (order.grant === undefined) throw new Error('invalid_iap_order')
      await this.applyGrant(profile, order.grant)
      if (order.finish !== undefined) await iap.finishPurchase(context, order.finish)
      // This result belongs to the current checkout, including upgrades from an active membership.
      return this.hasProAccess()
    } catch (error) {
      const code = (error as BusinessError).code
      if (code === iap.IAPErrorCode.PRODUCT_OWNED) {
        try { await this.refresh(context, profile) } catch (_) {}
      }
      if (code !== iap.IAPErrorCode.USER_CANCELED && this.canPurchaseProduct(product)) {
        this.purchaseMessage = (error as Error).message === 'membership_sandbox_required' ?
          'membership_sandbox_required' : 'membership_purchase_failed'
      }
      return false
    } finally {
      this.busy = false
    }
  }

  async restore(context: common.UIAbilityContext): Promise<string | undefined> {
    const profile = this.profile
    if (!MEMBERSHIP_ENABLED || this.busy || profile === undefined) return
    this.busy = true
    try {
      if (!await isCurrentHuaweiAccount(profile.openId)) {
        await this.removeProfile()
        return
      }
      if (!this.purchaseKit(context).configured()) return 'membership_no_products'
      await this.refresh(context, profile)
      return 'membership_restore_done'
    } catch (_) {
      return 'membership_restore_partial'
    } finally {
      this.busy = false
    }
  }

  async manage(context: common.UIAbilityContext): Promise<boolean> {
    const profile = this.profile
    if (!MEMBERSHIP_ENABLED || this.busy || profile === undefined) return false
    this.busy = true
    this.purchaseMessage = ''
    try {
      const group = this.purchaseKit(context).subscriptionGroup()
      await iap.showManagedSubscriptions(context, { windowScreenMode: iap.WindowScreenMode.FULLSCREEN }, group)
      await this.refresh(context, profile)
      return true
    } catch (_) {
      this.purchaseMessage = 'membership_service_failed'
      return false
    } finally {
      this.busy = false
    }
  }
}

export const appMembership = new MembershipService()
