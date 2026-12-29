import { TextAiRequestOptions } from './TextAiRequest'
import { SourceComment } from '../../sourceRuntime/SourceCommentsContract'
import { CommentText, CommentTranslation } from './SourceCommentsAiService'
import { textAiHash } from './TextAiTranslationCache'

// Reply IDs are scoped to the parent. Keep source identifiers and author metadata off the wire.
export function commentKey(comment: SourceComment, parent: string = ''): string {
  try {
    return textAiHash([parent, comment.id]).slice(0, 16)
  } catch (_error) {
    // Digest failure cannot break the original comment list. Invalid IDs fail closed in the service.
    return ''
  }
}

export function appendCommentText(rows: CommentText[], comment: SourceComment, parent: string = ''): void {
  if (!comment.deleted && comment.content.trim()) {
    rows.push({ id: commentKey(comment, parent), content: comment.content })
  }
}

export function commentBatch(rows: CommentText[], limit: number, budget: number): CommentText[] {
  const batch: CommentText[] = []
  for (const row of rows) {
    if (batch.length === limit) break
    if (row.content.length > budget) continue
    batch.push(row)
    budget -= row.content.length
  }
  return batch
}

// Immutable snapshots keep mounted LazyForEach rows reactive without replacing their scroll anchors.
export class CommentTranslationSession {
  readonly batch: boolean
  readonly showing: boolean
  private readonly translations: Map<string, string>
  private readonly shown: Set<string>

  constructor(previous?: CommentTranslationSession, batch: boolean = false, showing: boolean = false) {
    this.batch = batch
    this.showing = showing
    this.translations = new Map<string, string>(previous?.translations)
    this.shown = new Set<string>(previous?.shown)
  }

  has(id: string): boolean { return this.translations.has(id) }
  visible(id: string): boolean { return this.shown.has(id) }
  text(id: string, original: string): string {
    return this.shown.has(id) ? this.translations.get(id) ?? original : original
  }

  missing(rows: CommentText[]): CommentText[] {
    return rows.filter((row: CommentText): boolean => !this.has(row.id))
  }

  toggle(id: string): CommentTranslationSession {
    const next = new CommentTranslationSession(this, this.batch, this.showing)
    if (!next.shown.delete(id) && this.has(id)) next.shown.add(id)
    return next
  }

  toggleAll(): CommentTranslationSession {
    const next = new CommentTranslationSession(this, true, !this.showing)
    next.shown.clear()
    if (next.showing) next.translations.forEach((_text: string, id: string) => { next.shown.add(id) })
    return next
  }

  apply(items: CommentTranslation[]): CommentTranslationSession {
    const next = new CommentTranslationSession(this, this.batch, this.showing)
    for (const item of items) {
      next.translations.set(item.id, item.text)
      next.shown.add(item.id)
    }
    return next
  }
}

// Translation and discussion have separate owners. A late cancellation cannot affect a newer request.
export class CommentAiTask {
  private generation: number = 0
  private cancel?: () => void

  stop(): void {
    this.generation++
    const cancel = this.cancel
    this.cancel = undefined
    cancel?.()
  }

  begin(visible: () => boolean): TextAiRequestOptions {
    const token = ++this.generation
    return {
      current: (): boolean => token === this.generation && visible(),
      registerCancel: (cancel: () => void): void => {
        if (token === this.generation) this.cancel = cancel
        else cancel()
      },
    }
  }

  finish(): void {
    this.cancel = undefined
  }
}

export interface CommentTranslationHost {
  visible: () => boolean
  rows: () => CommentText[]
  translate: (rows: CommentText[], options: TextAiRequestOptions) => Promise<CommentTranslation[]>
  publish: (view: CommentTranslationSession, busy: boolean, singleId: string) => void
  failure: (error: Error) => void
}

// Only the title action grants permission to follow pages and expanded replies in this sheet.
// Keep one worker even across rapid off/on taps: wait for the cancelled transport to unwind.
export class CommentTranslationQueue {
  private view: CommentTranslationSession = new CommentTranslationSession()
  private task: CommentAiTask = new CommentAiTask()
  private running: boolean = false
  private paused: boolean = false
  private starting: boolean = false
  private singleId: string = ''
  private host: CommentTranslationHost

  constructor(host: CommentTranslationHost) {
    this.host = host
  }

  stop(): void {
    this.task.stop()
    this.singleId = ''
    if (this.view.showing) this.view = this.view.toggleAll()
    this.host.publish(this.view, false, '')
  }

  toggleAll(): Promise<void> {
    if (!this.host.visible()) return Promise.resolve()
    if (this.view.showing) {
      this.stop()
      return Promise.resolve()
    }
    this.paused = false
    this.starting = true
    this.view = this.view.toggleAll()
    this.host.publish(this.view, this.running, this.singleId)
    return this.resume()
  }

  single(id: string): Promise<void> {
    if (!this.host.visible() || !id) return Promise.resolve()
    if (this.view.has(id)) {
      this.view = this.view.toggle(id)
      this.host.publish(this.view, this.running, this.singleId)
      return Promise.resolve()
    }
    if (this.running) return Promise.resolve()
    this.singleId = id
    return this.drain()
  }

  resume(): Promise<void> {
    if (this.running || !this.view.showing || this.paused || !this.host.visible()) return Promise.resolve()
    return this.drain()
  }

  private async drain(): Promise<void> {
    this.running = true
    const options = this.task.begin(this.host.visible)
    const current = options.current!
    try {
      while (current()) {
        const single = this.singleId.length > 0
        if (!single && (!this.view.showing || this.paused)) break
        const rows = this.host.rows()
        const missing = single ? rows.filter((row: CommentText): boolean => row.id === this.singleId) :
          this.view.missing(rows)
        if (!missing.length) {
          this.starting = false
          break
        }
        // An untranslatable row must not be skipped and selected again on every pass.
        if (missing.some((row: CommentText): boolean => row.content.length > 12000)) {
          throw new Error('text_ai_invalid_input')
        }
        const batch = commentBatch(missing, 20, 12000)
        if (!batch.length) throw new Error('text_ai_invalid_input')
        this.host.publish(this.view, true, this.singleId)
        const items = await this.host.translate(batch, options)
        if (!current()) return
        // The service validates exact IDs. Also guard progress if a provider ever returns an empty result.
        if (!items.length || !items.some((item: CommentTranslation): boolean =>
          batch.some((row: CommentText): boolean => row.id === item.id))) throw new Error('text_ai_invalid_response')
        if (!single) this.starting = false
        this.view = this.view.apply(items)
        this.singleId = ''
        this.host.publish(this.view, true, '')
      }
    } catch (error) {
      if (!current()) return
      // Keep completed pages readable. Only a deliberate off/on can restart a failed round.
      this.paused = true
      if (this.starting && this.view.showing) this.view = this.view.toggleAll()
      this.host.failure(error as Error)
    } finally {
      this.task.finish()
      this.running = false
      this.singleId = ''
      if (current()) this.host.publish(this.view, false, '')
      else if (this.host.visible() && this.view.showing) await this.resume()
    }
  }
}
