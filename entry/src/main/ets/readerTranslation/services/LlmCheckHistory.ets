import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { KomaTranslationLlmSource } from '../KomaTranslationLlmSource'
import { LlmModelRoutes } from '../model/LlmModelRoutes'
import { LlmQuotaCache } from './LlmQuotaCache'

export interface CheckReceipt {
  model: string
  result: string
  at: number
  elapsed: number
}

const CHECK_LIMIT: number = 64
const CREDENTIAL_CHECK_VERSION: number = 2

// Only local summary codes, model IDs and timings. Never save headers, bodies,
// errors from the provider, tokens or the endpoint. A rename keeps the receipts.
export class LlmCheckHistory {
  private static readonly storeName: string = 'koma_provider_checks_v1'

  static identity(source: KomaTranslationLlmSource): string {
    const principal = LlmQuotaCache.identity(source)
    if (!principal) return ''
    const profile = source.profile
    return JSON.stringify([principal, profile.sourceType, profile.accountIdentityHash, profile.capabilities])
  }

  static record(previous: CheckReceipt[], receipt: CheckReceipt): CheckReceipt[] {
    const next = previous.filter((item: CheckReceipt): boolean => item.model !== receipt.model)
    next.unshift(receipt)
    if (next.length > CHECK_LIMIT) {
      next.splice(next[next.length - 1].model ? next.length - 1 : next.length - 2, 1)
    }
    return next
  }

  static read(context: common.UIAbilityContext, source: KomaTranslationLlmSource): CheckReceipt[] {
    try {
      const store = preferences.getPreferencesSync(context, { name: LlmCheckHistory.storeName })
      const raw = store.getSync(source.profile.sourceProfileId, '') as string
      if (!raw || raw.length > 65536) return []
      const data = JSON.parse(raw) as CheckStore
      const identity = LlmCheckHistory.identity(source)
      const general = data.identity === identity + ':glm-general'
      if (!identity || (data.identity !== identity && !general) ||
        !Array.isArray(data.results) || data.results.length > CHECK_LIMIT) return []
      // The legacy suffix describes generation at test time, never the credential check.
      // Compare routes in memory so no account or endpoint enters the receipt store.
      const profile = source.profile
      const previous = general === (profile.glmGeneral === true) ? profile : profile.copy()
      if (previous !== profile) previous.glmGeneral = general
      return data.results.filter((item: CheckReceipt): boolean =>
        // Pre-v2 connection receipts could describe only a catalog. Model tests are unchanged.
        !!item && typeof item.model === 'string' && (item.model.length > 0 || data.version === CREDENTIAL_CHECK_VERSION) &&
        typeof item.result === 'string' && /^[a-z]+$/.test(item.result) &&
        Number.isFinite(item.at) && item.at > 0 && Number.isFinite(item.elapsed) && item.elapsed >= 0)
        .filter((item: CheckReceipt): boolean => {
          if (!item.model || previous === profile) return true
          const before = LlmModelRoutes.generation(previous, item.model)
          const after = LlmModelRoutes.generation(profile, item.model)
          return before.api === after.api && before.baseUrl === after.baseUrl
        })
    } catch (_) { return [] }
  }

  static clear(context: common.UIAbilityContext, id: string): void {
    try {
      const store = preferences.getPreferencesSync(context, { name: LlmCheckHistory.storeName })
      store.deleteSync(id)
      void store.flush().catch(() => {})
    } catch (_) { /* Unavailable entries cannot match a different connection. */ }
  }

  static save(context: common.UIAbilityContext, source: KomaTranslationLlmSource, results: CheckReceipt[]): void {
    try {
      const store = preferences.getPreferencesSync(context, { name: LlmCheckHistory.storeName })
      const id = source.profile.sourceProfileId
      const identity = LlmCheckHistory.identity(source)
      if (identity && results.length) {
        const data: CheckStore = { identity: source.profile.glmGeneral ? identity + ':glm-general' : identity,
          results: results, version: CREDENTIAL_CHECK_VERSION }
        store.putSync(id, JSON.stringify(data))
      } else store.deleteSync(id)
      void store.flush().catch(() => {})
    } catch (_) { /* A diagnostic receipt must not prevent saving a connection. */ }
  }
}

interface CheckStore {
  version?: number
  identity: string
  results: CheckReceipt[]
}
