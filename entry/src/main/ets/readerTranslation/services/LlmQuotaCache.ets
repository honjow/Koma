import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import { util } from '@kit.ArkTS'
import { sha256Hex } from '../../Sha256'
import { KomaTranslationLlmSource } from '../KomaTranslationLlmSource'
import type { LlmQuota, QuotaLine } from './LlmQuota'

export interface QuotaSnapshot {
  identity: string
  lines: QuotaLine[]
  at: number
}

interface PendingQuota {
  query: LlmQuota
  result: Promise<QuotaSnapshot>
  persist: boolean
  id: string
}

// Local only. The same preset may have several keys; a rename must not invalidate the balance.
export class LlmQuotaCache {
  private static pending: Map<string, PendingQuota> = new Map()
  private static memory: Map<string, QuotaSnapshot> = new Map()
  private static storeName: string = 'koma_provider_usage_v1'

  static identity(source: KomaTranslationLlmSource): string {
    const p = source.profile
    try {
      return sha256Hex(new util.TextEncoder().encodeInto(JSON.stringify(
        [p.sourceProfileId, p.providerPresetId, p.baseUrl, source.apiKey])))
    } catch (_) { return '' }
  }

  static read(ctx: common.UIAbilityContext, id: string, identity: string): QuotaSnapshot | undefined {
    if (!identity) return undefined
    const current = LlmQuotaCache.memory.get(id)
    if (current?.identity === identity) return current
    try {
      const store = preferences.getPreferencesSync(ctx, { name: LlmQuotaCache.storeName })
      const raw = store.getSync(id, '') as string
      if (!raw || raw.length > 32768) return undefined
      const snapshot = JSON.parse(raw) as QuotaSnapshot
      if (snapshot.identity !== identity || !Number.isFinite(snapshot.at) || snapshot.at <= 0 ||
        !Array.isArray(snapshot.lines) || !snapshot.lines.length || snapshot.lines.length > 64 ||
        !snapshot.lines.every((line: QuotaLine): boolean => !!line && typeof line.label === 'string' &&
          typeof line.value === 'string' && Number.isFinite(line.reset))) return undefined
      LlmQuotaCache.memory.set(id, snapshot)
      return snapshot
    } catch (_) { return undefined }
  }

  // A committed request outlives the editor. Reopening joins it instead of
  // sending the same key twice. An abandoned draft can never populate storage.
  static refresh(ctx: common.UIAbilityContext, source: KomaTranslationLlmSource, query: LlmQuota,
    persist: boolean): Promise<QuotaSnapshot> {
    const id = source.profile.sourceProfileId
    const identity = LlmQuotaCache.identity(source)
    if (!identity) return Promise.reject(new Error('invalid'))
    const existing = LlmQuotaCache.pending.get(identity)
    if (existing) {
      if (persist) existing.persist = true
      return existing.result
    }
    const previous = LlmQuotaCache.read(ctx, id, identity)
    const result = query.query(source).then((lines: QuotaLine[]): QuotaSnapshot => {
      const request = LlmQuotaCache.pending.get(identity)
      if (request?.query !== query) throw new Error('cancelled')
      const snapshot: QuotaSnapshot = { identity: identity, at: Date.now(),
        lines: previous ? query.combine(source.profile.providerPresetId, lines, previous.lines, previous.at) : lines }
      if (request.persist) void LlmQuotaCache.write(ctx, id, snapshot)
      return snapshot
    }).finally((): void => {
      if (LlmQuotaCache.pending.get(identity)?.query === query) LlmQuotaCache.pending.delete(identity)
    })
    LlmQuotaCache.pending.set(identity, { id: id, persist: persist, query: query, result: result })
    return result
  }

  static discardDraft(identity: string): void {
    const request = LlmQuotaCache.pending.get(identity)
    if (request && !request.persist) {
      LlmQuotaCache.pending.delete(identity)
      request.query.cancel()
    }
  }

  static saveConnection(ctx: common.UIAbilityContext, source: KomaTranslationLlmSource,
    identity: string, snapshot?: QuotaSnapshot): void {
    const id = source.profile.sourceProfileId
    const request = LlmQuotaCache.pending.get(identity)
    if (request) request.persist = true
    const value = snapshot?.identity === identity ? snapshot : LlmQuotaCache.read(ctx, id, identity)
    void LlmQuotaCache.write(ctx, id, value, identity)
  }

  static async write(ctx: common.UIAbilityContext, id: string, value?: QuotaSnapshot,
    keepIdentity: string = ''): Promise<void> {
    LlmQuotaCache.pending.forEach((pending: PendingQuota, key: string): void => {
      if (pending.id === id && key !== (value?.identity ?? keepIdentity) && (pending.persist || (!value && !keepIdentity))) {
        LlmQuotaCache.pending.delete(key)
        pending.query.cancel()
      }
    })
    if (value) LlmQuotaCache.memory.set(id, value)
    else LlmQuotaCache.memory.delete(id)
    try {
      const store = preferences.getPreferencesSync(ctx, { name: LlmQuotaCache.storeName })
      if (value) store.putSync(id, JSON.stringify(value))
      else store.deleteSync(id)
      await store.flush()
    } catch (_) { /* Cache I/O never blocks saving the connection or reading fresh results. */ }
  }
}
