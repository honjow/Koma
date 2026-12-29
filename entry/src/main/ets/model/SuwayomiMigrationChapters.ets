import { SuwayomiChapter, SuwayomiDetails,
  suwayomiChapterId, suwayomiComic, suwayomiId } from '../remote/SuwayomiModels'
import type { Chapter, Comic } from './ComicModels'
import { MangaMigrationOptions, migrationChapterMatch, supplementMigrationMatches } from './SourceMangaMigration'

export interface ChapterPlan {
  read: Set<number>
  bookmarks: Set<number>
  resume?: number
  unmatched: number
}

export function hasMigrationPosition(chapter: SuwayomiChapter): boolean {
  return chapter.lastPageRead > 0 || Number(chapter.lastReadAt) > 0
}

// Match common Chinese and Arabic number labels (第一卷 / 第01巻).
// Unrecognized designators remain literal, never guessed by source order.
function numericLabel(value: string): string {
  const text = value.replace(/[兩两]/g, '二').replace(/〇/g, '零')
  const digits = '零一二三四五六七八九'
  let result = 0
  let pending = ''
  let previousUnit = 10000
  for (const char of text) {
    const digit = digits.indexOf(char)
    if (digit >= 0) {
      pending += String(digit)
      continue
    }
    const unit = char === '十' ? 10 : char === '百' ? 100 : char === '千' ? 1000 : 0
    if (!unit || unit >= previousUnit || Number(pending) > 9) return value
    result += (pending ? Number(pending) : 1) * unit
    pending = ''
    previousUnit = unit
  }
  if (previousUnit < 10000 && Number(pending) > 9) return value
  return String(result + Number(pending))
}

// The server supplies a chapterNumber but no separate volumeNumber. Feed
// explicit volume hints into the same conflict checks as native migration,
// on these temporary catalogues only. A whole volume (even "收录1-10话")
// cannot match a single chapter. Never invent a missing chapter number.
interface ChapterUnit {
  volumeOnly: boolean
  number?: number
  range?: string
  section?: string
  collection?: string
}

// A sequence number cannot distinguish halves or a bundle from its first
// chapter. Keep explicit divisions even when only one edition has them.
function sectionLabel(name: string): string | undefined {
  const half = name.match(/(?:[(【\[]\s*|[卷巻册冊话話局章回]\s*[-_:]?\s*)([上中下])(?:篇|集|半(?:部|话|話|卷)?)?(?=$|[)】\]\s:,-])/)
  if (half) return half[1]
  return name.match(/\b(?:part|pt)\.?\s*(\d+)\b/)?.[1] ??
    name.match(/第\s*(\d+)\s*(?:部分|篇|部)/)?.[1]
}

function collectionLabel(name: string): string | undefined {
  const entries = name.match(/\d+(?:\.\d+)?\s*[话話局章回화]|\b(?:chapter|chap|ch|episode|ep)[\s._-]*\d+/g)
  const list = /\d+\s*(?:[话話局章回화]\s*)?[+&、,]\s*第?\s*\d+\s*[话話局章回화]/.test(name)
  // With several explicit numbers a different grouping/order is ambiguous.
  return list || (entries?.length ?? 0) > 1 ? name.replace(/\s/g, '').replace(/話/g, '话') : undefined
}

function indexUnits(comic: Comic, units: Map<string, ChapterUnit>): void {
  for (const chapter of comic.chapters) {
    const name = chapter.title.normalize('NFKC').toLowerCase()
      .replace(/[零〇一二三四五六七八九十百千兩两]+/g, numericLabel)
    const volume = name.match(/(\d+(?:\.\d+)?|[上中下])\s*[卷巻册冊권]/) ??
      name.match(/(?:[卷巻册冊권]|\b(?:vol(?:ume)?|tome))[\s.:_-]*(\d+(?:\.\d+)?|[上中下])/)
    if (volume) chapter.volumeNumber = volume[1]
    const part = name.match(/(\d+(?:\.\d+)?)\s*[话話局章回화]/) ??
      name.match(/\b(?:chapter|chap|ch|episode|ep)[\s._-]*(\d+(?:\.\d+)?)/)
    const range = name.match(/(\d+)\s*[话話局章回화]?\s*[-~–—至到]\s*第?\s*(\d+)\s*[话話局章回화]/) ??
      name.match(/\b(?:chapters?|chap|chs?|episodes?|ep)[\s._-]*(\d+)\s*[-~–—]\s*(?:ch\.?\s*)?(\d+)/)
    const total = /(?:共|全|收录|收錄|含|合计|合計)\s*第?\s*\d+\s*[话話局章回화]/.test(name)
    const volumeOnly = !!volume && (!part || !!range || total)
    units.set(chapter.id, { volumeOnly, range: range ? range[1] + '-' + range[2] : undefined,
      section: sectionLabel(name), collection: collectionLabel(name),
      number: part && !volumeOnly ? Number(part[1]) : undefined })
  }
}

function correspondingChapter(row: SuwayomiChapter, server: string, from: Comic, to: Comic,
  units: Map<string, ChapterUnit>): number | undefined {
  const oldId = suwayomiChapterId(server, row.id)
  const old = from.chapters.find((chapter: Chapter): boolean => chapter.id === oldId)
  const match = old ? migrationChapterMatch(old, from.chapters, to.chapters) : undefined
  if (!match) return undefined
  const left = units.get(oldId), right = units.get(match.id)
  if (!left || !right || left.volumeOnly !== right.volumeOnly || left.range !== right.range ||
    left.section !== right.section || left.collection !== right.collection ||
    (left.number !== undefined && right.number !== undefined && left.number !== right.number)) return undefined
  return suwayomiId(match.id, server, 'chapter')
}

// A destination may already have history of its own. Never fill the gaps
// below a highest chapter number, overwrite a bookmark, or copy page offsets
// between editions. Suwayomi timestamps a resume only on a page write.
export function planChapters(server: string, before: SuwayomiDetails, after: SuwayomiDetails,
  options: MangaMigrationOptions, approvedChapterMappings?: Map<number, number>): ChapterPlan {
  const changes: ChapterPlan = { read: new Set<number>(), bookmarks: new Set<number>(), unmatched: 0 }
  if (!options.readProgress) return changes
  const from = suwayomiComic(server, before), to = suwayomiComic(server, after)
  const units = new Map<string, ChapterUnit>()
  indexUnits(from, units)
  indexUnits(to, units)
  // Moving is destructive to membership. Copy may report unmapped chapters
  // once per chapter, even when a bookmark and the resume refer to it.
  const history = before.chapters.filter(hasMigrationPosition)
    .sort((a: SuwayomiChapter, b: SuwayomiChapter): number => Number(b.lastReadAt) - Number(a.lastReadAt))
  const matches = new Map<number, number>()
  const unmatched = new Set<number>()
  for (const row of before.chapters) {
    if (!row.isRead && !row.isBookmarked && row !== history[0]) continue
    const id = correspondingChapter(row, server, from, to, units)
    if (id === undefined) unmatched.add(row.id)
    else matches.set(row.id, id)
  }
  supplementMigrationMatches(matches, unmatched, after.chapters.map((row: SuwayomiChapter): number => row.id),
    approvedChapterMappings)
  const skipped = new Set<number>()
  const resolve = (row: SuwayomiChapter): number | undefined => {
    const id = matches.get(row.id)
    if (id === undefined) {
      if (!options.copy) throw new Error('migration_chapter_mismatch')
      skipped.add(row.id)
    }
    return id
  }
  for (const row of before.chapters) {
    if (!row.isRead && !row.isBookmarked) continue
    const id = resolve(row)
    if (id === undefined) continue
    if (row.isRead) changes.read.add(id)
    if (row.isBookmarked) changes.bookmarks.add(id)
  }
  if (history.length) {
    const latest = history[0]
    const tied = history.filter((row: SuwayomiChapter): boolean => Number(row.lastReadAt) === Number(latest.lastReadAt))
    if (tied.length > 1) {
      if (!options.copy) throw new Error('migration_chapter_mismatch')
      for (const row of tied) skipped.add(row.id)
    } else {
      // Keep an existing destination position but still check that the
      // original resume is represented before removing the original.
      const match = resolve(latest)
      if (!after.chapters.some(hasMigrationPosition)) changes.resume = match
    }
  }
  changes.unmatched = skipped.size
  return changes
}
