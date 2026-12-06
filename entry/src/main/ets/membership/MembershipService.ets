import { common } from '@kit.AbilityKit'
import { asset } from '@kit.AssetStoreKit'
import { authentication } from '@kit.AccountKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { util } from '@kit.ArkTS'
import { iap } from '@kit.IAPKit'
import { http } from '@kit.NetworkKit'
import { MEMBERSHIP_API, MEMBERSHIP_DEBUG_BUILD, MEMBERSHIP_ENABLED } from './MembershipBuild'
import { isActivePro } from './MembershipAccess'

export interface MembershipAccount {
  name: string
  avatar: string
  active: boolean
  expiresAt: number
  subscription: boolean
  autoRenews: boolean
  benefits: string[]
}

interface MembershipSession {
  token: string
  account: MembershipAccount
}

interface LocalMembershipSession {
  token: string
  name: string
  avatar: string
}

interface MembershipChallenge {
  nonce: string
}

interface MembershipSku {
  id: string
  type: iap.ProductType
  groupId?: string
}

interface MembershipCatalog {
  products: MembershipSku[]
}

interface PurchaseBinding {
  developerPayload: string
  sandbox: boolean
}

interface ReceiptResult {
  account: MembershipAccount
  finish?: iap.FinishPurchaseParameter
}

const AUTH_CANCELLED = 1001502012
function productTypes(): iap.ProductType[] {
  return [iap.ProductType.NONCONSUMABLE, iap.ProductType.AUTORENEWABLE, iap.ProductType.NONRENEWABLE]
}
const SESSION_ALIAS = util.TextEncoder.create().encodeInto('koma-membership-session-v1')
const MAX_SESSION_ASSET_BYTES = 1024

@ObservedV2
export class MembershipService {
  @Trace account?: MembershipAccount = undefined
  @Trace activePro: boolean = false
  @Trace busy: boolean = false
  @Trace catalogLoading: boolean = false
  @Trace products: iap.Product[] = []
  @Trace accountMessage: string = ''
  @Trace purchaseMessage: string = ''
  private token: string = ''
  private profileName: string = ''
  private profileAvatar: string = ''
  private catalog: MembershipSku[] = []
  private started: boolean = false
  private accountVerification?: Promise<void>
  private catalogGeneration: number = 0
  private accountGeneration: number = 0
  private expiryTimer: number = -1

  hasProAccess(): boolean {
    // Public builds grant all feature access without restoring a membership session.
    return !MEMBERSHIP_ENABLED || (this.activePro && isActivePro(true, this.account?.expiresAt ?? -1))
  }

  static async backgroundProExpiry(): Promise<number> {
    if (!MEMBERSHIP_ENABLED) return 0
    // WorkScheduler runs in a separate process. Verify the existing session without changing its asset.
    const service = new MembershipService()
    if (!service.endpointConfigured()) return -1
    try {
      await service.restoreSession()
      if (service.token === '') return -1
      const account = await service.api<MembershipAccount>('/account', http.RequestMethod.GET, service.token)
      return isActivePro(account.active, account.expiresAt) ? account.expiresAt : -1
    } catch (_) {
      return -1
    }
  }

  private endpointConfigured(): boolean {
    return /^https:\/\/[^/?#\s]+(?:\/[^?#\s]*)?$/.test(MEMBERSHIP_API) ||
      (MEMBERSHIP_DEBUG_BUILD && /^http:\/\/127\.0\.0\.1:\d{1,5}$/.test(MEMBERSHIP_API))
  }

  private async api<T>(path: string, method: http.RequestMethod, token: string = '', body: string = ''): Promise<T> {
    if (!MEMBERSHIP_ENABLED || !this.endpointConfigured()) {
      throw new Error('membership_not_configured')
    }
    const request = http.createHttp()
    const headers: Record<string, string> = { 'Accept': 'application/json' }
    if (body !== '') headers['Content-Type'] = 'application/json'
    if (token !== '') headers['Authorization'] = 'Bearer ' + token
    try {
      const options: http.HttpRequestOptions = {
        method: method, header: headers, expectDataType: http.HttpDataType.STRING,
        connectTimeout: 10000, readTimeout: 20000,
      }
      if (body !== '') options.extraData = body
      if (MEMBERSHIP_DEBUG_BUILD && MEMBERSHIP_API.startsWith('http://127.0.0.1:')) options.usingProxy = false
      const result = await request.request(MEMBERSHIP_API.replace(/\/$/, '') + path, options)
      if (result.responseCode < 200 || result.responseCode >= 300) {
        throw new Error('membership_http_' + result.responseCode)
      }
      return JSON.parse(result.result as string) as T
    } finally {
      request.destroy()
    }
  }

  private assetQuery(): asset.AssetMap {
    const map: asset.AssetMap = new Map()
    map.set(asset.Tag.ALIAS, SESSION_ALIAS)
    return map
  }

  private async saveSession(session: LocalMembershipSession): Promise<void> {
    const values = this.assetQuery()
    const encoder = util.TextEncoder.create()
    const encoded = encoder.encodeInto(JSON.stringify(session))
    values.set(asset.Tag.SECRET, encoded.byteLength <= MAX_SESSION_ASSET_BYTES ? encoded :
      encoder.encodeInto(JSON.stringify({ token: session.token, name: session.name, avatar: '' })))
    values.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED)
    values.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE)
    await asset.add(values)
  }

  private async restoreSession(): Promise<void> {
    const query = this.assetQuery()
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL)
    query.set(asset.Tag.RETURN_LIMIT, 1)
    try {
      const rows = await asset.query(query)
      const raw = rows[0]?.get(asset.Tag.SECRET) as Uint8Array | undefined
      if (raw === undefined) return
      const saved = util.TextDecoder.create('utf-8').decodeToString(raw)
      if (saved.startsWith('{')) {
        const session = JSON.parse(saved) as LocalMembershipSession
        this.token = session.token
        this.profileName = session.name
        this.profileAvatar = session.avatar
      } else {
        // Before native profile authorization the same asset contained only the session token.
        this.token = saved
      }
    } catch (error) {
      if ((error as BusinessError).code === 24000002) return
      throw error as Error
    }
  }

  private async clearSession(): Promise<void> {
    try {
      await asset.remove(this.assetQuery())
    } catch (error) {
      if ((error as BusinessError).code !== 24000002) throw error as Error
    }
    this.token = ''
    this.profileName = ''
    this.profileAvatar = ''
    this.account = undefined
    this.accountGeneration += 1
    this.updateProExpiry()
    this.products = []
    this.catalog = []
    this.catalogGeneration += 1
    this.catalogLoading = false
    this.purchaseMessage = ''
  }

  private presentAccount(account: MembershipAccount): void {
    // Native nickname and avatar are device-local display fields; only the verified token identifies the account.
    this.account = {
      name: account.name || this.profileName,
      avatar: account.avatar || this.profileAvatar,
      active: account.active,
      expiresAt: account.expiresAt,
      subscription: account.subscription,
      autoRenews: account.autoRenews,
      benefits: account.benefits,
    }
    this.accountGeneration += 1
    this.updateProExpiry()
  }

  private updateProExpiry(): void {
    if (this.expiryTimer >= 0) clearTimeout(this.expiryTimer)
    this.expiryTimer = -1
    const expiresAt = this.account?.expiresAt ?? -1
    this.activePro = isActivePro(this.account?.active === true, expiresAt)
    if (this.activePro && expiresAt > 0) {
      this.expiryTimer = setTimeout((): void => this.updateProExpiry(),
        Math.min(Math.max(1, expiresAt - Date.now()), 2147483647))
    }
  }

  private async refreshAccount(): Promise<void> {
    const token = this.token
    if (token === '') return
    const generation = this.accountGeneration
    try {
      const account = await this.api<MembershipAccount>('/account', http.RequestMethod.GET, token)
      if (this.token === token && this.accountGeneration === generation) this.presentAccount(account)
    } catch (error) {
      if (this.token !== token || this.accountGeneration !== generation) return
      if ((error as Error).message === 'membership_http_401') await this.clearSession()
      else throw error as Error
    }
  }

  async onForeground(context: common.UIAbilityContext): Promise<void> {
    if (this.accountVerification !== undefined) return this.accountVerification
    if (!MEMBERSHIP_ENABLED || this.busy) return
    if (!this.started) {
      await this.start(context)
    } else if (this.token !== '') {
      await this.verifyForegroundAccount(context, false)
    }
  }

  async start(context: common.UIAbilityContext): Promise<void> {
    if (this.accountVerification !== undefined) return this.accountVerification
    if (!MEMBERSHIP_ENABLED || !this.endpointConfigured() || this.started) return
    this.started = true
    await this.verifyForegroundAccount(context, true)
  }

  private async verifyForegroundAccount(context: common.UIAbilityContext, restore: boolean): Promise<void> {
    this.busy = true
    // A cold reading handoff and the foreground callback wait for the same account check.
    const verification = this.loadForegroundAccount(context, restore)
    this.accountVerification = verification
    try {
      await verification
    } finally {
      this.accountVerification = undefined
      this.busy = false
    }
  }

  private async loadForegroundAccount(context: common.UIAbilityContext, restore: boolean): Promise<void> {
    try {
      if (restore) await this.restoreSession()
      await this.refreshAccount()
      if (restore && this.account !== undefined) await this.finishPending(context)
      if (!restore) this.accountMessage = ''
    } catch (_) {
      this.accountMessage = 'membership_service_failed'
    }
  }

  async login(context: common.UIAbilityContext): Promise<void> {
    if (!MEMBERSHIP_ENABLED || this.busy || this.account !== undefined) return
    this.accountMessage = ''
    if (!this.endpointConfigured()) {
      this.accountMessage = 'membership_not_configured'
      return
    }
    this.busy = true
    let stage = 'session-restore'
    try {
      if (this.token !== '') {
        await this.refreshAccount()
        if (this.account !== undefined) return
      }
      const provider = new authentication.HuaweiIDProvider()
      stage = 'challenge'
      const challenge = await this.api<MembershipChallenge>('/auth/challenge', http.RequestMethod.POST, '', '{}')
      stage = 'native-auth'
      const request = provider.createAuthorizationWithHuaweiIDRequest()
      request.scopes = ['openid', 'profile']
      request.permissions = ['idtoken', 'serviceauthcode']
      request.state = util.generateRandomUUID()
      request.nonce = challenge.nonce
      request.forceAuthorization = true
      const controller = new authentication.AuthenticationController(context)
      const result = await controller.executeRequest(request) as authentication.AuthorizationWithHuaweiIDResponse
      if (result.state !== request.state || !result.data?.idToken) throw new Error('authorization failed')
      stage = 'identity-exchange'
      const session = await this.api<MembershipSession>('/session', http.RequestMethod.POST, '',
        JSON.stringify({ authorizationCode: result.data.authorizationCode, idToken: result.data.idToken,
          nonce: challenge.nonce }))
      const name = result.data.nickName?.trim().slice(0, 100) ?? ''
      const avatar = result.data.avatarUri?.startsWith('https://') ? result.data.avatarUri : ''
      await this.saveSession({ token: session.token, name: name, avatar: avatar })
      this.token = session.token
      this.profileName = name
      this.profileAvatar = avatar
      this.presentAccount(session.account)
      await this.finishPending(context)
    } catch (error) {
      const code = (error as BusinessError).code
      if (MEMBERSHIP_DEBUG_BUILD) console.warn('KomaMembership login stage=' + stage + ', code=' + String(code ?? 0))
      if (code !== AUTH_CANCELLED) this.accountMessage = 'membership_login_failed'
    } finally {
      this.busy = false
    }
  }

  async logout(): Promise<boolean> {
    if (this.busy) return false
    this.busy = true
    this.accountMessage = ''
    const token = this.token
    try {
      if (token !== '') {
        try { await this.api<Object>('/logout', http.RequestMethod.POST, token) }
        catch (error) { if ((error as Error).message !== 'membership_http_401') throw error as Error }
      }
      await this.clearSession()
      return true
    } catch (_) {
      this.accountMessage = 'membership_service_failed'
      return false
    } finally {
      this.busy = false
    }
  }

  async deleteAccount(): Promise<boolean> {
    if (this.busy || this.token === '') return false
    this.busy = true
    this.accountMessage = ''
    try {
      await this.api<Object>('/account', http.RequestMethod.DELETE, this.token)
      await this.clearSession()
      return true
    } catch (_) {
      this.accountMessage = 'membership_delete_failed'
      return false
    } finally {
      this.busy = false
    }
  }

  async loadCatalog(context: common.UIAbilityContext): Promise<void> {
    if (!MEMBERSHIP_ENABLED || this.token === '' || this.catalogLoading) return
    const generation = ++this.catalogGeneration
    this.catalogLoading = true
    this.purchaseMessage = ''
    this.products = []
    try {
      const catalog = await this.api<MembershipCatalog>('/catalog', http.RequestMethod.GET, this.token)
      await this.refreshAccount()
      if (this.catalogGeneration !== generation || this.token === '') return
      const products: iap.Product[] = []
      if (catalog.products.length > 0) await iap.queryEnvironmentStatus(context)
      for (const type of productTypes()) {
        const ids = catalog.products.filter((sku: MembershipSku): boolean => sku.type === type)
          .map((sku: MembershipSku): string => sku.id)
        if (ids.length > 0) products.push(...await iap.queryProducts(context, { productIds: ids, productType: type }))
      }
      if (this.catalogGeneration === generation) {
        this.catalog = catalog.products
        this.products = products
      }
    } catch (_) {
      if (this.catalogGeneration === generation) this.purchaseMessage = 'membership_catalog_failed'
    } finally {
      if (this.catalogGeneration === generation) this.catalogLoading = false
    }
  }

  private async deliver(context: common.UIAbilityContext, receipt: string, acknowledge: boolean): Promise<void> {
    const result = await this.api<ReceiptResult>('/receipt', http.RequestMethod.POST, this.token,
      JSON.stringify({ purchaseData: receipt, acknowledge: acknowledge }))
    this.presentAccount(result.account)
    if (result.finish !== undefined) await iap.finishPurchase(context, result.finish)
  }

  private async queryReceipts(context: common.UIAbilityContext, type: iap.ProductType,
    query: iap.PurchaseQueryType): Promise<boolean> {
    let allDelivered = true
    let continuation: string | undefined = undefined
    do {
      const page: iap.QueryPurchaseResult = await iap.queryPurchases(context, {
        productType: type, queryType: query, continuationToken: continuation,
      })
      for (const receipt of page.purchaseDataList) {
        try { await this.deliver(context, receipt, query === iap.PurchaseQueryType.UNFINISHED) }
        catch (_) { allDelivered = false }
      }
      if (page.continuationToken === continuation) break
      continuation = page.continuationToken
    } while (continuation)
    return allDelivered
  }

  private async finishPending(context: common.UIAbilityContext): Promise<boolean> {
    // Recover a paid order even when checkout's callback was lost with the process.
    let complete = true
    try {
      await iap.queryEnvironmentStatus(context)
      for (const type of productTypes()) {
        if (!await this.queryReceipts(context, type, iap.PurchaseQueryType.UNFINISHED)) complete = false
      }
    } catch (_) {
      complete = false
    }
    return complete
  }

  async purchase(context: common.UIAbilityContext, product: iap.Product): Promise<void> {
    if (!MEMBERSHIP_ENABLED || this.busy || this.token === '' || this.account?.active) return
    this.busy = true
    this.purchaseMessage = ''
    try {
      const binding = await this.api<PurchaseBinding>('/purchase', http.RequestMethod.POST, this.token,
        JSON.stringify({ productId: product.id }))
      if (!await this.matchesPaymentEnvironment(context, binding.sandbox)) {
        this.purchaseMessage = 'membership_sandbox_required'
        return
      }
      const receipt = await iap.createPurchase(context, {
        productId: product.id, productType: product.type, developerPayload: binding.developerPayload,
      })
      await this.deliver(context, receipt.purchaseData, true)
    } catch (error) {
      const code = (error as BusinessError).code
      if (code === iap.IAPErrorCode.PRODUCT_OWNED) await this.finishPending(context)
      if (code !== iap.IAPErrorCode.USER_CANCELED) {
        this.purchaseMessage = 'membership_purchase_failed'
      }
    } finally {
      this.busy = false
    }
  }

  async restore(context: common.UIAbilityContext): Promise<void> {
    if (!MEMBERSHIP_ENABLED || this.busy || this.token === '') return
    this.busy = true
    this.purchaseMessage = ''
    let incomplete = false
    try {
      await this.refreshAccount()
      if (this.token === '') return
      if (!await this.finishPending(context)) incomplete = true
      for (const type of productTypes()) {
        const kind = type === iap.ProductType.NONRENEWABLE ?
          iap.PurchaseQueryType.ALL : iap.PurchaseQueryType.CURRENT_ENTITLEMENT
        if (!await this.queryReceipts(context, type, kind)) incomplete = true
      }
      await this.refreshAccount()
      this.purchaseMessage = incomplete ? 'membership_restore_partial' : 'membership_restore_done'
    } catch (_) {
      this.purchaseMessage = 'membership_restore_partial'
    } finally {
      this.busy = false
    }
  }

  private async matchesPaymentEnvironment(context: common.UIAbilityContext, sandbox: boolean): Promise<boolean> {
    try {
      return sandbox === await iap.isSandboxActivated(context)
    } catch (error) {
      const code = (error as BusinessError).code
      return !sandbox && (code === 1001860057 || code === 1001860058)
    }
  }

  async manage(context: common.UIAbilityContext): Promise<void> {
    if (!MEMBERSHIP_ENABLED || this.busy || this.token === '') return
    const group = this.catalog.find((sku: MembershipSku): boolean =>
      sku.type === iap.ProductType.AUTORENEWABLE && sku.groupId !== undefined)?.groupId
    this.busy = true
    this.purchaseMessage = ''
    try {
      await iap.showManagedSubscriptions(context, { windowScreenMode: iap.WindowScreenMode.FULLSCREEN }, group)
      await this.refreshAccount()
    } catch (_) {
      this.purchaseMessage = 'membership_service_failed'
    } finally {
      this.busy = false
    }
  }
}

export const appMembership = new MembershipService()
