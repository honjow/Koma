import { common } from '@kit.AbilityKit'
import { preferences } from '@kit.ArkData'
import type { LlmSourceProfile } from './LlmSourceProfile'
import { GLM_CHAT_BASE_URL, GLM_RESPONSES_BASE_URL, useResponses } from '../network/OpenAiEndpoint'

export interface LlmGenerationRoute { api: string; baseUrl: string }

// models.dev/providers/zhipuai/models, [api.responses] with the public /api/v1 base,
// verified 2026-12-28. Exact IDs only. This is neither discovery nor a billing probe.
const GLM_GENERAL_MODELS: string[] = [
  'glm-4.5', 'glm-4.5-air', 'glm-4.5-flash', 'glm-4.5v', 'glm-4.6', 'glm-4.6v',
  'glm-4.6v-flash', 'glm-4.6v-flashx', 'glm-4.7', 'glm-4.7-flash', 'glm-4.7-flashx',
  'glm-5', 'glm-5-turbo', 'glm-5.1', 'glm-5.2', 'glm-5.3', 'glm-5.3-flash',
  'glm-5.3-flashx', 'glm-5.3-flashx-legal', 'glm-5.4', 'glm-5v-turbo',
]

interface Modalities { input?: string[]; input_modalities?: string[]; output_modalities?: string[] }
interface ProviderContext { context_length?: number }
interface RouteEntry {
  context_length?: number
  top_provider?: ProviderContext
  id: string
  supported_endpoints?: string[]
  endpoints?: string[]
  api?: Record<string, Object>
  modalities?: Modalities
  architecture?: Modalities
}
export interface RouteHint { id: string; api: string; textOnly: boolean; contextLength?: number }
interface SavedHints { updated: number; hints: RouteHint[] }

// A gateway may advertise Responses for one model and only Chat for another.
// Only consume the protocol names, never a base URL supplied by a catalog.
// These are public preset catalogs. Keys, custom endpoints and user switches
// are not part of this cache, and no discovery request is made at startup.
export class LlmModelRoutes {
  private static readonly presets: string[] = ['command-code', 'opencode-go', 'openrouter']
  private static readonly store: string = 'koma_public_model_routes_v1'
  private static readonly tables: Map<string, Map<string, RouteHint>> = new Map()
  private static initialized: boolean = false
  // A custom gateway may advertise per-model capabilities. Scope those to
  // this exact connection in memory only. Never adopt a preset by hostname.
  private static readonly custom: WeakMap<LlmSourceProfile, string> = new WeakMap()

  static bind(profile: LlmSourceProfile, identity: string): void {
    if (!profile.providerPresetId && identity) LlmModelRoutes.custom.set(profile, 'custom:' + identity)
    else LlmModelRoutes.custom.delete(profile)
  }

  static copyBinding(profile: LlmSourceProfile, copy: LlmSourceProfile): void {
    const key = LlmModelRoutes.custom.get(profile)
    if (key) LlmModelRoutes.custom.set(copy, key)
  }

  static scope(profile: LlmSourceProfile): string {
    if (profile.sourceType === 'codex_oauth_experimental') {
      return 'codex:' + profile.sourceProfileId + ':' + String(profile.sourceRevision)
    }
    return profile.providerPresetId || LlmModelRoutes.custom.get(profile) || ''
  }

  // Only retain restrictions for models the user saved in a configuration.
  // Restored hints cannot grant capabilities or replace a fresh catalog.
  static selected(profile: LlmSourceProfile, models: string[]): RouteHint[] {
    const scope = LlmModelRoutes.custom.get(profile)
    if (!scope) return []
    const table = LlmModelRoutes.tables.get(scope)
    if (!table) return []
    return Array.from(table.values()).filter((hint: RouteHint): boolean =>
      models.includes(hint.id) && (!!hint.api || hint.textOnly))
  }

  static restoreSelected(profile: LlmSourceProfile, models: string[], hints?: RouteHint[]): void {
    const scope = LlmModelRoutes.custom.get(profile)
    if (!scope || LlmModelRoutes.tables.has(scope) || !Array.isArray(hints) || hints.length > models.length) return
    const saved = hints.filter((hint: RouteHint): boolean => !!hint && models.includes(hint.id) &&
      ['', 'chat', 'responses', 'unsupported'].includes(hint.api) && typeof hint.textOnly === 'boolean')
    if (saved.length) LlmModelRoutes.install(scope, saved)
  }

  private static install(preset: string, hints: RouteHint[]): void {
    const map = new Map<string, RouteHint>()
    for (const hint of hints) {
      const previous = map.get(hint.id)
      if (previous?.contextLength !== undefined || hint.contextLength !== undefined) {
        const retained = !hint.api && !hint.textOnly && previous ? previous : hint
        const size = Math.min(previous?.contextLength ?? Number.POSITIVE_INFINITY,
          hint.contextLength ?? Number.POSITIVE_INFINITY)
        map.set(hint.id, { id: hint.id, api: retained.api, textOnly: retained.textOnly, contextLength: size })
      } else map.set(hint.id, hint)
    }
    if ((preset.startsWith('custom:') || preset.startsWith('codex:')) && LlmModelRoutes.tables.size >= 32) {
      const oldest = Array.from(LlmModelRoutes.tables.keys()).find((key: string) =>
        key.startsWith('custom:') || key.startsWith('codex:'))
      if (oldest) LlmModelRoutes.tables.delete(oldest)
    }
    LlmModelRoutes.tables.set(preset, map)
  }

  static restore(context: common.Context): void {
    if (LlmModelRoutes.initialized) return
    LlmModelRoutes.initialized = true
    try {
      const store = preferences.getPreferencesSync(context, { name: LlmModelRoutes.store })
      for (const preset of LlmModelRoutes.presets) {
        if (LlmModelRoutes.tables.has(preset)) continue
        const raw = store.getSync(preset, '') as string
        if (!raw || raw.length > 65536) continue
        const data = JSON.parse(raw) as SavedHints
        if (Number.isFinite(data.updated) && Date.now() - data.updated < 7 * 86400000 &&
          Array.isArray(data.hints) && data.hints.length <= 2048) LlmModelRoutes.install(preset, data.hints)
      }
    } catch (_) { /* Discovery can rebuild this cache. */ }
  }

  static observe(preset: string, entries: RouteEntry[], context?: common.Context): void {
    const custom = preset.startsWith('custom:')
    const windowsOnly = preset.startsWith('codex:') || preset === 'glm-cn' || preset === 'deepseek'
    if (!windowsOnly && !custom && !LlmModelRoutes.presets.includes(preset)) return
    const hints: RouteHint[] = []
    for (const item of entries) {
      if (!item || typeof item.id !== 'string' || !item.id || item.id.length > 160) continue
      let api = ''
      const endpoints = item.supported_endpoints ?? item.endpoints
      if ((custom || preset === 'command-code' || preset === 'openrouter') && Array.isArray(endpoints)) {
        // Read only declared operation names, never use returned URLs for requests.
        const responses = endpoints.some((v: string) => typeof v === 'string' && v.endsWith('/responses'))
        const chat = endpoints.some((v: string) => typeof v === 'string' && v.endsWith('/chat/completions'))
        if (responses || chat) api = responses && chat ? '' : (responses ? 'responses' : 'chat')
        else if (!custom || endpoints.some((v: string) => typeof v === 'string' &&
          /\/(batches|messages|embeddings|images|videos)$/.test(v))) api = 'unsupported'
      } else if (preset === 'opencode-go' && item.api) {
        api = item.api['responses'] ? 'responses' : (item.api['chat-completions'] ? 'chat' : 'unsupported')
      }
      const inputs = item.modalities?.input ?? item.architecture?.input_modalities
      const outputs = item.architecture?.output_modalities
      if (Array.isArray(outputs) && !outputs.includes('text')) api = 'unsupported'
      const textOnly = Array.isArray(inputs) && !inputs.some((x: string): boolean =>
        typeof x === 'string' && (x === 'image' || x.startsWith('image/')))
      // OpenRouter documents both model and top-provider windows. Treat a
      // smaller declared window as binding. Custom hints stay connection-scoped.
      const windows = [item.context_length, item.top_provider?.context_length]
      let contextLength: number | undefined = undefined
      for (const size of windows) {
        if (size !== undefined && Number.isSafeInteger(size) && size > 0) {
          contextLength = Math.min(contextLength ?? size, size)
        }
      }
      if (windowsOnly) {
        if (contextLength !== undefined) {
          hints.push({ id: item.id.trim(), api: '', textOnly: false, contextLength: contextLength })
        }
      } else if (api || textOnly || contextLength !== undefined) {
        const hint: RouteHint = { id: item.id.trim(), api: api, textOnly: textOnly }
        if (contextLength !== undefined) hint.contextLength = contextLength
        hints.push(hint)
      }
    }
    LlmModelRoutes.install(preset, hints)
    if (custom || windowsOnly || !context) return
    try {
      const store = preferences.getPreferencesSync(context, { name: LlmModelRoutes.store })
      const data: SavedHints = { updated: Date.now(), hints: hints }
      store.putSync(preset, JSON.stringify(data))
      void store.flush().catch(() => {})
    } catch (_) { /* The current session still has the validated catalog. */ }
  }

  static catalogHint(p: LlmSourceProfile, model: string): RouteHint | undefined {
    // Context-only metadata must never supersede a consumer's saved API.
    const hint = LlmModelRoutes.chapterOrderHint(p, model)
    return hint?.api || hint?.textOnly ? hint : undefined
  }

  static chapterOrderHint(p: LlmSourceProfile, model: string): RouteHint | undefined {
    return LlmModelRoutes.tables.get(LlmModelRoutes.scope(p))?.get(model)
  }

  static api(p: LlmSourceProfile, model: string, savedHint?: RouteHint): string {
    return LlmModelRoutes.generation(p, model, savedHint).api
  }

  private static supportsGlmGeneral(p: LlmSourceProfile, model: string): boolean {
    return p.providerPresetId === 'glm-cn' && p.baseUrl === GLM_CHAT_BASE_URL && GLM_GENERAL_MODELS.includes(model)
  }

  static contextLength(p: LlmSourceProfile, model: string, savedHint?: RouteHint): number | undefined {
    // https://docs.bigmodel.cn/cn/update/new-releases (2026-12-02).
    // 1M context, not the separate 128K output limit. Never infer by hostname.
    let known: number | undefined = undefined
    if (LlmModelRoutes.supportsGlmGeneral(p, model)) {
      if (model === 'glm-5.4') known = 1000000
      if (model === 'glm-5.1' || model === 'glm-4.7') known = 200000
    }
    if (p.providerPresetId === 'deepseek' && p.baseUrl === 'https://api.deepseek.com' &&
      ['deepseek-flash', 'deepseek-v4-pro', 'deepseek-v4-flash'].includes(model)) known = 1000000
    const hint = LlmModelRoutes.chapterOrderHint(p, model) ?? (savedHint?.id === model ? savedHint : undefined)
    const size = hint?.contextLength
    return size !== undefined && Number.isSafeInteger(size) && size > 0 ? Math.min(known ?? size, size) : known
  }

  static canSwitchGlm(p: LlmSourceProfile, model: string): boolean {
    return !p.glmGeneral && LlmModelRoutes.supportsGlmGeneral(p, model) && !p.modelDisabled(model) &&
      LlmModelRoutes.api(p, model) === 'chat'
  }

  // Only generation changes base. Catalogs and credential checks always use the saved base URL.
  static generation(p: LlmSourceProfile, model: string, savedHint?: RouteHint): LlmGenerationRoute {
    if (p.glmGeneral && LlmModelRoutes.supportsGlmGeneral(p, model)) {
      return { api: 'responses', baseUrl: GLM_RESPONSES_BASE_URL }
    }
    return { api: LlmModelRoutes.configuredApi(p, model, savedHint), baseUrl: p.baseUrl }
  }

  private static configuredApi(p: LlmSourceProfile, model: string, savedHint?: RouteHint): string {
    // A consumer may preserve its own selected route across process restarts.
    // A later directory entry and the connection's configured APIs still win.
    const hint = LlmModelRoutes.catalogHint(p, model) ?? (savedHint?.id === model ? savedHint : undefined)
    if (hint?.api === 'unsupported') return ''
    if (hint?.api !== 'chat' && useResponses(p.baseUrl, p.capabilities.responses)) return 'responses'
    if (hint?.api === 'responses' || /\/responses\/*$/.test(p.baseUrl.split('?')[0])) return ''
    return p.capabilities.chatCompletions ? 'chat' : ''
  }

  static acceptsImage(p: LlmSourceProfile, model: string): boolean {
    if (!p.capabilities.imageInput) return false
    if (p.providerPresetId === 'deepseek' && model === 'deepseek-v4-pro') return false
    return !LlmModelRoutes.tables.get(LlmModelRoutes.scope(p))?.get(model)?.textOnly
  }
}
