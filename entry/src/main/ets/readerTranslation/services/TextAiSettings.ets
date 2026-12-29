import { common } from '@kit.AbilityKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { AppStrings } from '../../i18n/AppStrings'
import { writeAppTextFile } from '../../model/AppFileTextPersistence'
import { isLlmReasoningEffort } from '../model/LlmSourceProfile'
import { RouteHint } from '../model/LlmModelRoutes'

export interface TextModelBinding {
  sourceProfileId: string
  modelId: string
  sourceRevision?: number
  routeHint?: RouteHint
  reasoningEffort?: string
}

export type TextAiLanguage = 'app' | 'zh-Hans' | 'zh-Hant' | 'en' | 'ja'
export type DetailTranslateScope = 'synopsis_and_tags' | 'synopsis_only'
export interface TextAiPreferences extends TextModelBinding {
  targetLanguage: TextAiLanguage
  detailTranslateScope: DetailTranslateScope
}
interface TextAiDocument extends TextAiPreferences { version: number }

export function explicitEffort(value?: string): string | undefined {
  return typeof value === 'string' && value.length > 0 && isLlmReasoningEffort(value) ? value : undefined
}

// Rebuild the allowlist even on save. A provider object or catalog metadata must never be persisted here.
export function textBinding(value: TextModelBinding): TextModelBinding {
  if (!value || typeof value.sourceProfileId !== 'string' || typeof value.modelId !== 'string') {
    throw new Error('text_ai_invalid_binding')
  }
  const binding: TextModelBinding = { sourceProfileId: value.sourceProfileId, modelId: value.modelId }
  if (Number.isSafeInteger(value.sourceRevision)) binding.sourceRevision = value.sourceRevision
  const hint = value.routeHint
  if (hint && hint.id === value.modelId && (hint.api === 'chat' || hint.api === 'responses' || hint.api === '') &&
    typeof hint.textOnly === 'boolean' && Number.isSafeInteger(value.sourceRevision)) {
    binding.routeHint = { id: hint.id, api: hint.api, textOnly: hint.textOnly,
      contextLength: Number.isSafeInteger(hint.contextLength) ? hint.contextLength : undefined }
  }
  const effort = explicitEffort(value.reasoningEffort)
  if (effort) binding.reasoningEffort = effort
  return binding
}

export function sameTextBinding(a: TextModelBinding, b: TextModelBinding): boolean {
  return a.sourceProfileId === b.sourceProfileId && a.modelId === b.modelId &&
    a.sourceRevision === b.sourceRevision && a.routeHint?.api === b.routeHint?.api &&
    a.routeHint?.textOnly === b.routeHint?.textOnly && a.routeHint?.contextLength === b.routeHint?.contextLength &&
    a.reasoningEffort === b.reasoningEffort
}

export class TextAiSettings {
  private static serial: number = 0
  static get revision(): number { return TextAiSettings.serial }

  static defaults(): TextAiPreferences {
    return { sourceProfileId: '', modelId: '', targetLanguage: 'app', detailTranslateScope: 'synopsis_and_tags' }
  }

  static language(value: TextAiPreferences): string {
    // EntryAbility supplies LanguageState.effectiveLocale to AppStrings, including Korean.
    return value.targetLanguage === 'app' ? AppStrings.effectiveLocale() : value.targetLanguage
  }

  private static path(context: common.Context): string { return context.filesDir + '/text-ai-settings.v1.json' }

  private static document(value: TextAiPreferences): TextAiDocument {
    const binding = textBinding(value)
    const lang = value.targetLanguage
    return { version: 1, sourceProfileId: binding.sourceProfileId, modelId: binding.modelId,
      sourceRevision: binding.sourceRevision, routeHint: binding.routeHint, reasoningEffort: binding.reasoningEffort,
      targetLanguage: lang === 'zh-Hans' || lang === 'zh-Hant' || lang === 'en' || lang === 'ja' ? lang : 'app',
      detailTranslateScope: value.detailTranslateScope === 'synopsis_only' ? 'synopsis_only' : 'synopsis_and_tags' }
  }

  /** @throws Unreadable storage must be reported by the caller, never treated as an empty writable file. */
  static load(context: common.Context): TextAiPreferences {
    const path = TextAiSettings.path(context)
    if (!fs.accessSync(path) || fs.statSync(path).size > 8192) return TextAiSettings.defaults()
    const raw = fs.readTextSync(path, { encoding: 'utf-8' })
    try {
      const value = JSON.parse(raw) as TextAiDocument
      if (value?.version === 1) {
        const doc = TextAiSettings.document(value)
        // Do not silently widen a damaged scope or drop a protocol restriction on a configured connection.
        if (doc.detailTranslateScope !== value.detailTranslateScope || doc.targetLanguage !== value.targetLanguage ||
          (value.routeHint !== undefined && !doc.routeHint)) return TextAiSettings.defaults()
        return doc
      }
    } catch (_error) {
      // Invalid data must not authorize a model request. Do not overwrite the original on read.
    }
    return TextAiSettings.defaults()
  }

  static save(context: common.Context, value: TextAiPreferences): void {
    writeAppTextFile(TextAiSettings.path(context), JSON.stringify(TextAiSettings.document(value)))
    TextAiSettings.serial++
  }

  static isCurrent(context: common.Context, selected: TextAiPreferences, revision: number,
    language: string = TextAiSettings.language(selected)): boolean {
    if (revision !== TextAiSettings.serial) return false
    try {
      const now = TextAiSettings.load(context)
      return sameTextBinding(now, selected) && now.targetLanguage === selected.targetLanguage &&
        now.detailTranslateScope === selected.detailTranslateScope && TextAiSettings.language(now) === language
    } catch (_error) {
      return false
    }
  }
}
