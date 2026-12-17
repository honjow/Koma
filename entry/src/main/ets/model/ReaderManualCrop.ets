import { ReaderImageCropBounds } from '@reader-kit/core'

export class KomaReaderCropPreview {
  readonly uri: string
  readonly pageKey: string
  readonly width: number
  readonly height: number
  constructor(uri: string, pageKey: string, width: number, height: number) {
    this.uri = uri
    this.pageKey = pageKey
    this.width = width
    this.height = height
  }
}

// The chapter template is a geometric guard, not a detector for artwork or covers.
export function readerCropMatchesPageShape(referenceRatio: number, ratio: number): boolean {
  return Number.isFinite(ratio) && ratio > 0 && referenceRatio > 0 &&
    Math.abs(Math.log(ratio / referenceRatio)) <= Math.log(1.12)
}

export class KomaReaderCropRule {
  readonly bounds: ReaderImageCropBounds
  readonly pageRatio: number
  constructor(bounds: ReaderImageCropBounds, pageRatio: number) {
    this.bounds = bounds
    this.pageRatio = pageRatio
  }

  sameBounds(bounds: ReaderImageCropBounds): boolean {
    return this.bounds.left === bounds.left && this.bounds.top === bounds.top &&
      this.bounds.right === bounds.right && this.bounds.bottom === bounds.bottom
  }

  static from(value: KomaReaderCropRule | null | undefined): KomaReaderCropRule | undefined {
    if (value === null || value === undefined || !Number.isFinite(value.pageRatio) || value.pageRatio <= 0) return undefined
    const bounds = value.bounds
    if (bounds === null || bounds === undefined ||
      [bounds.left, bounds.top, bounds.right, bounds.bottom].some((edge: number): boolean =>
        !Number.isFinite(edge) || edge < 0 || edge > 0.49) ||
      bounds.left + bounds.right > 0.75 || bounds.top + bounds.bottom > 0.75) return undefined
    return new KomaReaderCropRule(new ReaderImageCropBounds(bounds.left, bounds.top, bounds.right, bounds.bottom), value.pageRatio)
  }
}

class KomaReaderChapterCrop {
  template: KomaReaderCropRule | undefined = undefined
  pages: Map<string, KomaReaderCropRule> = new Map()
}

interface CropPageRecord {
  id: string
  rule: KomaReaderCropRule
}

export interface CropChapterRecord {
  id: string
  template?: KomaReaderCropRule
  pages: CropPageRecord[]
}

export class KomaReaderCropEdits {
  templateChanged: boolean = false
  template: KomaReaderCropRule | undefined = undefined
  // A null value removes that page's override and restores normal inheritance.
  pages: Map<string, KomaReaderCropRule | null> = new Map()

  changed(): boolean { return this.templateChanged || this.pages.size > 0 }

  copy(): KomaReaderCropEdits {
    const result = new KomaReaderCropEdits()
    result.templateChanged = this.templateChanged
    result.template = this.template
    result.pages = new Map(this.pages)
    return result
  }
}

/** One work owns the persisted chapter templates and explicit source-page overrides. */
export class KomaReaderManualCrop {
  private chapters: Map<string, KomaReaderChapterCrop> = new Map()

  static parse(value: string | undefined): KomaReaderManualCrop {
    const result = new KomaReaderManualCrop()
    if (value === undefined) return result
    try {
      const encoded = JSON.parse(value) as string
      const records = JSON.parse(encoded) as CropChapterRecord[]
      if (!Array.isArray(records)) return result
      for (const record of records) {
        if (record === null || typeof record.id !== 'string' || record.id.length === 0 || !Array.isArray(record.pages)) continue
        const chapter = new KomaReaderChapterCrop()
        chapter.template = KomaReaderCropRule.from(record.template)
        for (const page of record.pages) {
          if (page === null || typeof page.id !== 'string' || page.id.length === 0) continue
          const rule = KomaReaderCropRule.from(page.rule)
          if (rule !== undefined && (rule.bounds.applied() || chapter.template !== undefined)) chapter.pages.set(page.id, rule)
        }
        if (chapter.template !== undefined || chapter.pages.size > 0) result.chapters.set(record.id, chapter)
      }
    } catch (_error) {
      // An unreadable custom crop must not prevent the work from opening.
    }
    return result
  }

  serializePreference(): string | undefined {
    if (this.chapters.size === 0) return undefined
    const records: CropChapterRecord[] = []
    this.chapters.forEach((chapter: KomaReaderChapterCrop, id: string): void => {
      const pages: CropPageRecord[] = []
      chapter.pages.forEach((rule: KomaReaderCropRule, pageId: string): void => { pages.push({ id: pageId, rule }) })
      records.push({ id, template: chapter.template, pages })
    })
    // The generic local preferences owner stores a string for the work row.
    return JSON.stringify(JSON.stringify(records))
  }

  hasRules(chapter: string): boolean { return this.chapters.has(chapter) }

  hasAnyRules(): boolean { return this.chapters.size > 0 }

  pageRule(chapter: string, page: string): KomaReaderCropRule | undefined { return this.chapters.get(chapter)?.pages.get(page) }

  template(chapter: string): KomaReaderCropRule | undefined { return this.chapters.get(chapter)?.template }

  rule(chapter: string, page: string): KomaReaderCropRule | undefined {
    return this.pageRule(chapter, page) ?? this.template(chapter)
  }

  apply(chapterId: string, edits: KomaReaderCropEdits): void {
    const chapter = this.chapters.get(chapterId) ?? new KomaReaderChapterCrop()
    if (edits.templateChanged) chapter.template = edits.template
    edits.pages.forEach((rule: KomaReaderCropRule | null, page: string): void => {
      if (rule === null) chapter.pages.delete(page)
      else chapter.pages.set(page, rule)
    })
    if (chapter.template === undefined) {
      chapter.pages.forEach((value: KomaReaderCropRule, pageKey: string): void => {
        if (!value.bounds.applied()) chapter.pages.delete(pageKey)
      })
    }
    if (chapter.template === undefined && chapter.pages.size === 0) this.chapters.delete(chapterId)
    else this.chapters.set(chapterId, chapter)
  }
}
