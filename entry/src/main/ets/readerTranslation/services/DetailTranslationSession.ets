import { common } from '@kit.AbilityKit'
import { DetailTranslation, DetailTranslationInput, MangaDetailTranslationService } from './MangaDetailTranslationService'
import { TextAiSettings } from './TextAiSettings'
import { TextAiTranslationCache } from './TextAiTranslationCache'
import { TextAiRequestOptions } from './TextAiRequest'

export interface DetailTranslationView {
  loading: boolean
  showing: boolean
  model: string
  result?: DetailTranslation
}

export interface DetailTag {
  original: string
  label: string
}

export function detailTag(tag: string, view?: DetailTranslationView): DetailTag {
  const labels = view?.showing ? view.result?.tags : undefined
  return { original: tag, label: labels && Object.keys(labels).includes(tag) ? labels[tag] : tag }
}

export class DetailTranslationSession {
  private identity: string = ''
  private generation: number = 0
  private cancel?: () => void
  private view: DetailTranslationView = { loading: false, showing: false, model: '' }

  leave(): void {
    this.generation++
    this.cancel?.()
    this.cancel = undefined
    this.identity = ''
    this.view = { loading: false, showing: false, model: '' }
  }

  // Only a tap may cross the network boundary. Cache reads and paid requests share one generation
  // so a late read cannot replace a fresh translation, even after returning to the same book.
  async update(context: common.UIAbilityContext, source: string, manga: string, input: DetailTranslationInput,
    action: 'open' | 'tap' | 'refresh', publish: (view: DetailTranslationView) => void,
    active: () => boolean): Promise<void> {
    let settings = TextAiSettings.defaults()
    try {
      settings = TextAiSettings.load(context)
    } catch (_error) {
      this.leave()
      publish(this.view)
      throw new Error('text_ai_load_failed')
    }
    const identity = JSON.stringify([source, manga, input.description, JSON.stringify(input.tags),
      TextAiSettings.language(settings), settings.detailTranslateScope, settings.sourceProfileId,
      settings.modelId, String(TextAiSettings.revision), String(TextAiTranslationCache.revision)])
    if (this.identity !== identity) {
      this.leave()
      this.identity = identity
      publish(this.view)
    } else if (action === 'open') return

    const token = ++this.generation
    this.cancel?.()
    this.cancel = undefined
    const previous = this.view
    if (previous.loading || (previous.result && action === 'tap')) {
      this.view = { loading: false, showing: !previous.loading && !previous.showing,
        result: previous.result, model: previous.model }
      publish(this.view)
      return
    }

    if (!input.description.trim() && settings.detailTranslateScope === 'synopsis_only' && settings.modelId) {
      if (action === 'open') return
      throw new Error('text_ai_scope_empty')
    }
    const current = (): boolean => token === this.generation && active()
    const options: TextAiRequestOptions = { current: current,
      registerCancel: (cancel: () => void): void => { this.cancel = cancel } }
    if (action !== 'open') {
      this.view = { loading: true, showing: false, model: previous.model, result: previous.result }
      publish(this.view)
    }
    try {
      const result = action === 'open'
        ? await MangaDetailTranslationService.cached(context, source, manga, input, options)
        : await MangaDetailTranslationService.translate(context, source, manga, input, options, action === 'refresh')
      if (!current() || !result) return
      this.view = { loading: false, showing: true, result: result, model: settings.modelId.split('/').pop() ?? '' }
      publish(this.view)
    } catch (error) {
      if (!current() || action === 'open') return
      this.view = previous
      publish(previous)
      throw error as Error
    } finally {
      if (token === this.generation) this.cancel = undefined
    }
  }
}
