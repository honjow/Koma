import { iap } from '@kit.IAPKit'
import { AppStrings } from '../i18n/AppStrings'

export interface MembershipLaunchOffer {
  readonly productId: string
  readonly startsAt: number
  readonly endsAt: number
  readonly deadline: string
  readonly price: string
  readonly referenceMicroPrice: number
}

interface LaunchOfferConfig {
  readonly productId: string
  readonly startsAt: string
  readonly endsAt: string
  readonly currency: string
  readonly priceFen: number
  readonly referenceMicroPrice: number
}

const CHINA_OFFSET_MS = 8 * 60 * 60 * 1000

function parseChinaTime(value: string): number {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\+08:00$/.test(value)) return NaN
  const time = Date.parse(value)
  return Number.isFinite(time) && new Date(time + CHINA_OFFSET_MS).toISOString().slice(0, 19) === value.slice(0, 19) ?
    time : NaN
}

export function parseMembershipLaunchOffer(value: string): MembershipLaunchOffer | undefined {
  try {
    const config = JSON.parse(value) as LaunchOfferConfig | null
    if (config === null || typeof config.productId !== 'string' || !config.productId.trim() ||
      config.currency !== 'CNY' || !Number.isSafeInteger(config.priceFen) || config.priceFen <= 0 ||
      !Number.isSafeInteger(config.referenceMicroPrice) || config.priceFen * 10000 >= config.referenceMicroPrice) {
      return undefined
    }
    const startsAt = parseChinaTime(config.startsAt)
    const endsAt = parseChinaTime(config.endsAt)
    if (!(startsAt < endsAt)) return undefined
    return {
      productId: config.productId,
      startsAt,
      endsAt,
      // The cutoff is exclusive. At midnight the preceding day is the last day on sale.
      deadline: new Date(endsAt + CHINA_OFFSET_MS - 1).toISOString().slice(0, 10),
      price: '¥' + (config.priceFen / 100).toFixed(config.priceFen % 100 === 0 ? 0 : 2),
      referenceMicroPrice: config.referenceMicroPrice,
    }
  } catch (_) {
    return undefined
  }
}

export type MembershipOfferKind = 'lifetime' | 'monthly' | 'yearly' | 'other'

export interface MembershipOffer {
  readonly id: string
  readonly product?: iap.Product
  readonly kind: MembershipOfferKind
  readonly name: string
  readonly price: string
  readonly period: string
  readonly referencePrice: string
  readonly deadline: string
  readonly trialPrice: string
  readonly trialPeriod: string
}

function periodLabel(unit: iap.PeriodUnit, count: number): string {
  if (!Number.isSafeInteger(count) || count < 1) return ''
  switch (unit) {
    case iap.PeriodUnit.DAY: return AppStrings.format('membership_period_day', count)
    case iap.PeriodUnit.WEEK: return AppStrings.format('membership_period_week', count)
    case iap.PeriodUnit.MONTH: return AppStrings.format('membership_period_month', count)
    case iap.PeriodUnit.YEAR: return AppStrings.format('membership_period_year', count)
    default: return ''
  }
}

function offerKind(product: iap.Product): MembershipOfferKind {
  if (product.type === iap.ProductType.NONCONSUMABLE) return 'lifetime'
  if (product.type !== iap.ProductType.AUTORENEWABLE) return 'other'
  const info = product.subscriptionInfo
  if (info?.periodUnit === iap.PeriodUnit.MONTH && info.periodCount === 1) return 'monthly'
  if ((info?.periodUnit === iap.PeriodUnit.YEAR && info.periodCount === 1) ||
    (info?.periodUnit === iap.PeriodUnit.MONTH && info.periodCount === 12)) return 'yearly'
  return 'other'
}

function activeLaunch(product: iap.Product, offer: MembershipLaunchOffer | undefined,
  now: number): MembershipLaunchOffer | undefined {
  // A temporary price adjustment still returns the regular price from queryProducts.
  // Pair the scheduled price with its exact SKU, currency and Huawei reference price.
  if (offer === undefined || product.id !== offer.productId || product.type !== iap.ProductType.NONCONSUMABLE ||
    product.currency !== 'CNY' || (product.originalMicroPrice || product.microPrice) !== offer.referenceMicroPrice ||
    now < offer.startsAt || now >= offer.endsAt) return undefined
  return offer
}

export function membershipOffer(product: iap.Product, launch: MembershipLaunchOffer | undefined,
  now: number): MembershipOffer | undefined {
  if (product.status !== undefined && product.status !== iap.ProductStatus.VALID) return undefined
  const info = product.subscriptionInfo
  const renewing = product.type === iap.ProductType.AUTORENEWABLE
  const period = renewing && info !== undefined ? periodLabel(info.periodUnit, info.periodCount) : ''
  const price = product.localPrice?.trim() || product.price.trim()
  if (!price || (renewing && !period)) return undefined
  const kind = offerKind(product)
  const intro = info?.introductoryOffer
  // Huawei uses false for accounts that have not enjoyed the introductory offer.
  const trialPeriod = renewing && info?.hasEligibilityForIntroOffer === false && intro !== undefined &&
    intro.offerType === iap.OfferType.INTRODUCTORY && intro.paymentMode === iap.OfferPaymentMode.FREE_TRIAL &&
    intro.microPrice === 0 ?
    (intro.periodUnit === iap.PeriodUnit.WEEK && intro.periodCount === 1 ? periodLabel(iap.PeriodUnit.DAY, 7) :
      periodLabel(intro.periodUnit, intro.periodCount)) : ''
  const campaign = activeLaunch(product, launch, now)
  const trialPrice = trialPeriod ? intro?.localPrice?.trim() ?? '' : ''
  return {
    id: product.id,
    product,
    kind,
    name: kind === 'other' ? product.name : AppStrings.get('membership_plan_' + kind),
    price: campaign?.price ?? price,
    period,
    referencePrice: campaign === undefined ? '' : product.originalLocalPrice?.trim() || price,
    deadline: campaign?.deadline ?? '',
    trialPrice,
    trialPeriod: trialPrice ? trialPeriod : '',
  }
}

export function membershipOfferOrder(offer: MembershipOffer): number {
  if (offer.kind === 'lifetime') return 0
  if (offer.kind === 'monthly') return 1
  if (offer.kind === 'yearly') return 2
  return 3
}
