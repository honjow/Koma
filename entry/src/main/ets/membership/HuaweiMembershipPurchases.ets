import { common } from '@kit.AbilityKit'
import { iap } from '@kit.IAPKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { util } from '@kit.ArkTS'
import { MEMBERSHIP_DEBUG_BUILD } from './MembershipBuild'
import { HuaweiPurchaseSignature } from './HuaweiPurchaseSignature'

export interface MembershipProduct {
  id: string
  type: iap.ProductType
  groupId?: string
  durationDays?: number
  forSale?: boolean
}

export interface MembershipGrant {
  expiresAt: number
  subscription: boolean
  autoRenews: boolean
  productId?: string
}

interface MembershipCatalog {
  applicationId: string
  products: MembershipProduct[]
}

interface PurchaseData {
  type: number
  jwsPurchaseOrder?: string
  jwsSubscriptionStatus?: string
}

interface PurchaseOrder {
  environment: string
  applicationId: string
  productId: string
  productType: string
  purchaseOrderId: string
  purchaseToken: string
  purchaseTime: number
  developerPayload?: string
  subGroupId?: string
  finishStatus?: string
  needFinish?: boolean
  purchaseOrderRevocationReasonCode?: string
  revocationTime?: number
}

interface SubscriptionRenewal {
  autoRenewStatusCode?: string
}

interface SubscriptionStatus {
  purchaseToken: string
  status: string
  expiresTime: number
  lastPurchaseOrder?: PurchaseOrder
  renewalInfo?: SubscriptionRenewal
}

interface SubscriptionGroup {
  environment: string
  applicationId: string
  packageName: string
  subGroupId: string
  lastSubscriptionStatus?: SubscriptionStatus
}

interface VerifiedPurchase {
  grant?: MembershipGrant
  finish?: iap.FinishPurchaseParameter
}

const MILLIS_PER_DAY = 86400000

export class HuaweiMembershipPurchases {
  private signature: HuaweiPurchaseSignature = new HuaweiPurchaseSignature()
  private readonly applicationId: string
  private readonly catalog: MembershipProduct[]

  constructor(context: common.Context) {
    const raw = context.resourceManager.getRawFileContentSync('membership/products.json')
    const config = JSON.parse(util.TextDecoder.create('utf-8').decodeToString(raw)) as MembershipCatalog
    this.applicationId = config.applicationId
    this.catalog = config.products
  }

  configured(): boolean {
    return this.applicationId !== '' && this.catalog.length > 0
  }

  private productTypes(): iap.ProductType[] {
    return Array.from(new Set(this.catalog.map((product: MembershipProduct): iap.ProductType => product.type)))
  }

  /** @throws 查询环境或商品失败时向会员流程传播，不把查询失败当作空商品列表。 */
  async products(context: common.UIAbilityContext): Promise<iap.Product[]> {
    if (!this.configured()) return []
    await iap.queryEnvironmentStatus(context)
    const products: iap.Product[] = []
    for (const type of this.productTypes()) {
      const productIds = this.catalog.filter((sku: MembershipProduct): boolean => sku.type === type && sku.forSale !== false)
        .map((sku: MembershipProduct): string => sku.id)
      if (productIds.length > 0) products.push(...await iap.queryProducts(context, { productIds, productType: type }))
    }
    return products
  }

  subscriptionGroup(): string | undefined {
    return this.catalog.find((sku: MembershipProduct): boolean => sku.type === iap.ProductType.AUTORENEWABLE)?.groupId
  }

  async environment(context: common.Context): Promise<string> {
    try {
      return (await iap.isSandboxActivated(context)) ? 'SANDBOX' : 'NORMAL'
    } catch (error) {
      const code = (error as BusinessError).code
      if (code === 1001860057 || code === 1001860058) return 'NORMAL'
      throw error as Error
    }
  }

  /** @throws 环境校验或购买请求失败时向会员流程传播，包括用户取消。 */
  async beginPurchase(context: common.UIAbilityContext, product: iap.Product, challenge: string): Promise<string> {
    if (this.applicationId === '' || !this.catalog.some((sku: MembershipProduct): boolean =>
      sku.id === product.id && sku.type === product.type && sku.forSale !== false)) throw new Error('invalid_iap_product')
    await iap.queryEnvironmentStatus(context)
    const environment = await this.environment(context)
    if (MEMBERSHIP_DEBUG_BUILD && environment !== 'SANDBOX') throw new Error('membership_sandbox_required')
    if (!MEMBERSHIP_DEBUG_BUILD && environment !== 'NORMAL') throw new Error('invalid_iap_environment')
    const result = await iap.createPurchase(context, {
      productId: product.id, productType: product.type, developerPayload: challenge,
    })
    return result.purchaseData
  }

  /** @throws 订单解析或验签失败时向购买或恢复流程传播，不授予未经验证的权益。 */
  async receipt(context: common.UIAbilityContext, type: iap.ProductType, raw: string, environment: string,
    checkoutProduct?: string, challenge?: string): Promise<VerifiedPurchase> {
    const purchase = JSON.parse(raw) as PurchaseData
    if (purchase.type !== type) throw new Error('invalid_iap_product_type')
    const group = purchase.jwsSubscriptionStatus ?
      await this.signature.verify<SubscriptionGroup>(context, purchase.jwsSubscriptionStatus) : undefined
    const subscription = group?.lastSubscriptionStatus
    const latest = subscription?.lastPurchaseOrder
    const checkoutOrder = purchase.jwsPurchaseOrder ?
      await this.signature.verify<PurchaseOrder>(context, purchase.jwsPurchaseOrder) : undefined
    const order = checkoutOrder ?? latest
    if (order === undefined || order.applicationId !== this.applicationId || order.environment !== environment ||
      !order.purchaseOrderId || !order.purchaseToken || Number(order.productType) !== type ||
      !Number.isSafeInteger(order.purchaseTime) || order.purchaseTime <= 0 ||
      (checkoutProduct !== undefined && (order.productId !== checkoutProduct || order.developerPayload !== challenge))) {
      throw new Error('invalid_iap_order')
    }
    const sku = this.catalog.find((product: MembershipProduct): boolean => product.id === order.productId && product.type === type)
    if (sku === undefined || order.purchaseOrderRevocationReasonCode || order.revocationTime) return {}
    let expiresAt = 0
    let autoRenews = false
    if (type === iap.ProductType.AUTORENEWABLE) {
      if (group === undefined || subscription === undefined || latest === undefined ||
        group.applicationId !== this.applicationId || group.environment !== environment || group.packageName !== context.abilityInfo.bundleName ||
        group.subGroupId !== sku.groupId || latest.applicationId !== this.applicationId || latest.environment !== environment ||
        latest.subGroupId !== sku.groupId || latest.purchaseToken !== order.purchaseToken || subscription.purchaseToken !== order.purchaseToken ||
        !this.catalog.some((candidate: MembershipProduct): boolean => candidate.id === latest.productId &&
          candidate.type === type && candidate.groupId === sku.groupId) ||
        (subscription.status !== '1' && subscription.status !== '3') || latest.purchaseOrderRevocationReasonCode || latest.revocationTime ||
        !Number.isSafeInteger(subscription.expiresTime)) return {}
      expiresAt = subscription.expiresTime
      autoRenews = subscription.renewalInfo?.autoRenewStatusCode === '1'
    } else if (type === iap.ProductType.NONRENEWABLE) {
      if (!sku.durationDays || !Number.isSafeInteger(sku.durationDays) || sku.durationDays < 1) return {}
      expiresAt = order.purchaseTime + sku.durationDays * MILLIS_PER_DAY
    } else if (type !== iap.ProductType.NONCONSUMABLE) {
      return {}
    }
    if (expiresAt !== 0 && expiresAt <= Date.now()) return {}
    return {
      grant: { expiresAt, subscription: type === iap.ProductType.AUTORENEWABLE, autoRenews,
        productId: latest?.productId ?? order.productId },
      finish: order.finishStatus === '1' || order.needFinish === false ? undefined : {
        productType: type, purchaseOrderId: order.purchaseOrderId, purchaseToken: order.purchaseToken,
      },
    }
  }

  /** @throws 购买记录查询、验证或交付失败时向会员刷新流程传播。 */
  private async query(context: common.UIAbilityContext, environment: string, kind: iap.PurchaseQueryType,
    onVerified: (purchase: VerifiedPurchase) => Promise<void>): Promise<void> {
    for (const type of this.productTypes()) {
      let continuationToken: string | undefined = undefined
      const seen = new Set<string>()
      do {
        const page: iap.QueryPurchaseResult = await iap.queryPurchases(context, { productType: type, queryType: kind, continuationToken })
        for (const raw of page.purchaseDataList) {
          await onVerified(await this.receipt(context, type, raw, environment))
        }
        continuationToken = page.continuationToken
        if (continuationToken) {
          if (seen.has(continuationToken)) throw new Error('invalid_iap_pagination')
          seen.add(continuationToken)
        }
      } while (continuationToken)
    }
  }

  /** @throws 购买环境、记录查询或权益交付失败时向会员服务传播。 */
  async refresh(context: common.UIAbilityContext, deliver: (grant: MembershipGrant) => Promise<void>): Promise<MembershipGrant | undefined> {
    if (!this.configured()) return undefined
    await iap.queryEnvironmentStatus(context)
    const environment = await this.environment(context)
    let active: MembershipGrant | undefined
    const keepLongest = (grant: MembershipGrant): void => {
      if (active === undefined || (active.expiresAt > 0 && (grant.expiresAt === 0 || grant.expiresAt > active.expiresAt))) {
        active = grant
      }
    }
    await this.query(context, environment, iap.PurchaseQueryType.UNFINISHED, async (order: VerifiedPurchase): Promise<void> => {
      if (order.grant === undefined || order.finish === undefined) return
      keepLongest(order.grant)
      await deliver(active ?? order.grant)
      await iap.finishPurchase(context, order.finish)
    })
    // Keep verified pending deliveries if Huawei's current-entitlement view has not caught up yet.
    await this.query(context, environment, iap.PurchaseQueryType.CURRENT_ENTITLEMENT, async (order: VerifiedPurchase): Promise<void> => {
      if (order.grant !== undefined) keepLongest(order.grant)
    })
    return active
  }
}
