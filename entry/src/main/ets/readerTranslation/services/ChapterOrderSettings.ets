import { common } from '@kit.AbilityKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { writeAppTextFile } from '../../model/AppFileTextPersistence'
import { KomaTranslationLlmSource } from '../KomaTranslationLlmSource'
import { LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL, allowsKeylessLlmSource } from '../model/LlmSourceProfile'
import { LlmModelRoutes, RouteHint } from '../model/LlmModelRoutes'
import { supportsChapterOrderModel } from './ChapterOrderModelService'
import { LlmSourceProfileContract, MAX_LLM_MODEL_ID_CHARS } from './LlmSourceProfileContract'
import { TextAiSettings, TextModelBinding, explicitEffort, sameTextBinding, textBinding } from './TextAiSettings'

export interface ChapterOrderBinding extends TextModelBinding {
  useDefaultTextModel?: boolean
}

interface ChapterOrderSettingsDocument extends ChapterOrderBinding {
  version: number
}

const MAX_BINDING_SIZE: number = 8192

/** The model supplier owns credentials and model restrictions. This file only
 * stores the chapter workbench's independent connection, model and thinking depth. */
export class ChapterOrderSettings {
  private static revisionValue: number = 0

  static get revision(): number { return ChapterOrderSettings.revisionValue + TextAiSettings.revision }

  private static path(context: common.Context): string { return context.filesDir + '/chapter-order-settings.v1.json' }

  static fromText(value: TextModelBinding): ChapterOrderBinding {
    const normalized = textBinding(value)
    const result: ChapterOrderBinding = { sourceProfileId: normalized.sourceProfileId, modelId: normalized.modelId }
    if (normalized.sourceRevision !== undefined) result.sourceRevision = normalized.sourceRevision
    if (normalized.routeHint) result.routeHint = normalized.routeHint
    if (normalized.reasoningEffort) result.reasoningEffort = normalized.reasoningEffort
    return result
  }

  static load(context: common.Context): ChapterOrderBinding {
    const path = ChapterOrderSettings.path(context)
    if (!fs.accessSync(path)) return { sourceProfileId: '', modelId: '', useDefaultTextModel: true }
    if (fs.statSync(path).size > MAX_BINDING_SIZE) throw new Error('chapter_order_settings_invalid')
    const value = JSON.parse(fs.readTextSync(path, { encoding: 'utf-8' })) as ChapterOrderSettingsDocument
    if (value?.version !== 1 || typeof value.sourceProfileId !== 'string' || typeof value.modelId !== 'string') {
      throw new Error('chapter_order_settings_invalid')
    }
    const binding = ChapterOrderSettings.fromText(value)
    // A partially configured v1 connection also belongs to the existing user.
    binding.useDefaultTextModel = typeof value.useDefaultTextModel === 'boolean' ? value.useDefaultTextModel :
      !binding.sourceProfileId && !binding.modelId
    return binding
  }

  static resolveEffectiveBinding(context: common.Context): ChapterOrderBinding {
    const saved = ChapterOrderSettings.load(context)
    if (!saved.useDefaultTextModel) return saved
    const effective = ChapterOrderSettings.fromText(TextAiSettings.load(context))
    effective.useDefaultTextModel = true
    return effective
  }

  /** The revision detects a same-session A → B → A change while a request waits. */
  static isCurrent(context: common.Context, selected: ChapterOrderBinding, revision: number): boolean {
    if (revision !== ChapterOrderSettings.revision) return false
    try {
      const binding = ChapterOrderSettings.resolveEffectiveBinding(context)
      return binding.useDefaultTextModel === (selected.useDefaultTextModel ?? false) && sameTextBinding(binding, selected)
    } catch (_error) {
      return false
    }
  }

  static save(context: common.Context, binding: ChapterOrderBinding): void {
    const document: ChapterOrderSettingsDocument = {
      version: 1, useDefaultTextModel: binding.useDefaultTextModel,
      sourceProfileId: binding.sourceProfileId, modelId: binding.modelId,
      sourceRevision: binding.sourceRevision, routeHint: binding.routeHint,
      reasoningEffort: explicitEffort(binding.reasoningEffort),
    }
    writeAppTextFile(ChapterOrderSettings.path(context), JSON.stringify(document))
    ChapterOrderSettings.revisionValue++
  }

  static selection(source: KomaTranslationLlmSource, modelId: string, reasoningEffort?: string): ChapterOrderBinding {
    const profile = source.profile
    const routeHint = LlmModelRoutes.chapterOrderHint(profile, modelId)
    return { sourceProfileId: profile.sourceProfileId, modelId: modelId,
      sourceRevision: routeHint === undefined ? undefined : profile.sourceRevision, routeHint: routeHint,
      reasoningEffort: explicitEffort(reasoningEffort) }
  }

  static routeHint(source: KomaTranslationLlmSource, binding: TextModelBinding): RouteHint | undefined {
    return source.profile.sourceProfileId === binding.sourceProfileId &&
      source.profile.sourceRevision === binding.sourceRevision ? binding.routeHint : undefined
  }

  /** The selected route belongs to this consumer. A later catalog entry wins,
   * and a connection revision change invalidates the saved restriction. */
  static bindingProblem(source: KomaTranslationLlmSource | undefined, binding: TextModelBinding): string {
    if (source && (binding.routeHint?.api || binding.routeHint?.textOnly) && source.profile.sourceRevision !== binding.sourceRevision &&
      !source.profile.modelDisabled(binding.modelId) && source.profile.capabilities.responses &&
      source.profile.capabilities.chatCompletions && !LlmModelRoutes.catalogHint(source.profile, binding.modelId)) {
      return 'chapter_order_binding_changed'
    }
    return ChapterOrderSettings.modelProblem(source, binding.modelId,
      source === undefined ? undefined : ChapterOrderSettings.routeHint(source, binding))
  }

  static sourceProblem(source?: KomaTranslationLlmSource): string {
    if (!source) return 'llm_pick_connection_first'
    if (!supportsChapterOrderModel(source.profile)) return 'llm_no_model_api'
    const ready = source.profile.sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL
      ? source.codexTokens.length > 0
      : source.apiKey.trim().length > 0 || allowsKeylessLlmSource(source.profile)
    return ready ? '' : 'chapter_order_connection_credentials'
  }

  static modelProblem(source?: KomaTranslationLlmSource, modelId: string = '', hint?: RouteHint): string {
    const problem = ChapterOrderSettings.sourceProblem(source)
    if (problem || !source) return problem
    if (!modelId || LlmSourceProfileContract.canonicalText(modelId, MAX_LLM_MODEL_ID_CHARS) !== modelId) {
      return 'llm_binding_not_configured'
    }
    if (source.profile.modelDisabled(modelId)) return 'llm_model_blocked'
    if (source.profile.sourceType !== LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL &&
      !LlmModelRoutes.api(source.profile, modelId, hint)) return 'llm_no_model_api'
    return ''
  }
}
