import { SourceMangaWebLink, sourceMangaWebUrl } from './MangaWebLink'
import { AppStrings } from '../i18n/AppStrings'
import { normalizeSourceDisplayText, normalizeSourceImageUrl } from './SourceTextNormalizer'
import { normalizeSourceMangaListInfo, SourceMangaListInfo } from './SourceMangaListInfo'

export type SourceMangaStatus = 'ongoing' | 'completed' | 'hiatus' | 'cancelled' | 'unknown'
export type SourceCoverHeaders = Record<string, string>

export interface SourceMangaIdentity {
  id: string
  sourceId: string
}

export interface SourceManga extends SourceMangaIdentity {
  title: string
  subtitle?: string
  author?: string
  artist?: string
  description?: string
  coverUrl?: string
  coverHeaders?: SourceCoverHeaders
  status?: SourceMangaStatus
  contentRating?: string
  tags?: string[]
  // Content tags explicitly supplied as `tags`; legacy sourceTags can be provenance only.
  listTags?: string[]
  listInfo?: SourceMangaListInfo[]
  url?: string
  webUrl?: string
}

export interface SourceMangaList {
  manga: SourceManga[]
  hasNextPage: boolean
  nextCursor?: string
}

export interface SourceChapter {
  id: string
  title: string
  scanlator?: string
  language?: string
  dateUpload?: number
  chapterNumber?: number
  volumeNumber?: number
  url?: string
}

export interface SourceFilter {
  id: string
  type: 'select' | 'text' | 'check' | 'sort' | 'multiselect' | 'tristate' | 'range' | 'group' | 'header'
  name: string
  description?: string
  scope?: 'browse' | 'search'
  options?: string[]
  optionIds?: string[]
  value?: string | number | boolean | string[]
  minValue?: number
  maxValue?: number
  step?: number
}

interface SourceRuntimeCoverPayload {
  url?: string
  uri?: string
  src?: string
  href?: string
  kind?: string
  headers?: Object
}

const PUBLIC_COVER_HEADER_NAMES: string[] = ['accept', 'referer', 'user-agent', 'version', 'webp', 'platform']

/** An already resolved public cover. Invalid or stateful descriptors use the legacy resolver. */
export function sourceStaticCoverHeaders(cover: Object | undefined, url: string | undefined): SourceCoverHeaders | undefined {
  if (cover === undefined || cover === null || Array.isArray(cover) || typeof cover !== 'object' || url === undefined) return undefined
  const descriptor = cover as Record<string, Object>
  return descriptor['kind'] === 'url' && descriptor['url'] === url ? sourcePublicCoverHeaders(url, descriptor['headers']) : undefined
}

export function sourcePublicCoverHeaders(url: string, raw: Object | undefined): SourceCoverHeaders | undefined {
  if (!/^https?:\/\/[^\s/?#@]+(?:[/?#][^\s]*)?$/i.test(url) || raw === null || raw === undefined ||
    typeof raw !== 'object' || Array.isArray(raw)) return undefined
  const headers: SourceCoverHeaders = {}
  const values = raw as Record<string, Object>
  for (const name of Object.keys(values)) {
    const key = name.toLowerCase()
    const value = values[name]
    if (!PUBLIC_COVER_HEADER_NAMES.includes(key) || headers[key] !== undefined || typeof value !== 'string' ||
      value.length === 0 || /[\r\n\u0000]/.test(value)) return undefined
    headers[key] = value
  }
  return headers
}

interface SourceRuntimeMangaPayload {
  id?: string
  title?: string
  subtitle?: string
  author?: string
  artist?: string
  description?: string
  summary?: string
  synopsis?: string
  cover_url?: string
  coverUrl?: string
  cover_uri?: string
  coverUri?: string
  thumbnail?: string
  thumbnailUrl?: string
  imageUrl?: string
  image_url?: string
  cover?: SourceRuntimeCoverPayload
  image?: SourceRuntimeCoverPayload
  authors?: string[]
  artists?: string[]
  status?: string
  contentRating?: string
  content_rating?: string
  tags?: string[]
  sourceTags?: string[]
  listInfo?: Object
  links?: SourceMangaWebLink[]
  url?: string
}

interface SourceRuntimePagePayload {
  hasMore?: boolean
  hasNextPage?: boolean
  nextCursor?: string | null
}

interface SourceRuntimeMangaListPayload {
  manga?: SourceRuntimeMangaPayload[]
  items?: SourceRuntimeMangaPayload[]
  hasNextPage?: boolean
  page?: SourceRuntimePagePayload
}

interface SourceRuntimeChapterPayload {
  id?: string
  title?: string
  scanlator?: string
  scanlators?: string[]
  group?: string
  groups?: string[]
  lang?: string
  language?: string
  translatedLanguage?: string
  locale?: string
  date_upload?: number | string
  dateUpload?: number | string
  uploadDate?: number | string
  uploadedAt?: number | string
  updatedAt?: number | string
  chapter?: number | string
  index?: number | string
  volume?: number | string
  chapterNumber?: number | string
  volumeNumber?: number | string
  url?: string
}

interface SourceRuntimeChapterListPayload {
  chapters?: SourceRuntimeChapterPayload[]
  items?: SourceRuntimeChapterPayload[]
}

interface SourceRuntimeFilterOptionPayload {
  value?: string
  label?: string
  name?: string
  id?: string
}

interface SourceRuntimeFilterPayload {
  id?: string
  type?: string
  kind?: string
  name?: string
  label?: string
  description?: string
  scope?: 'browse' | 'search'
  options?: string[] | SourceRuntimeFilterOptionPayload[]
  value?: string | number | boolean | string[]
  default?: string | number | boolean | string[]
  min?: number | string
  max?: number | string
  step?: number | string
  filters?: SourceRuntimeFilterPayload[]
}

interface SourceRuntimeFiltersPayload {
  filters?: SourceRuntimeFilterPayload[]
  items?: SourceRuntimeFilterPayload[]
  supportsFilterFetching?: boolean
  useSearchForFilters?: boolean
}

export interface SourceFilterSchema {
  filters: SourceFilter[]
  supportsFilterFetching: boolean
  useSearchForFilters?: boolean
}

function normalizeSourceMangaStatus(value: string | undefined): SourceMangaStatus {
  if (value === 'ongoing' || value === 'completed' || value === 'hiatus' || value === 'cancelled') {
    return value
  }
  return 'unknown'
}

function optionalString(value: string | undefined): string | undefined {
  if (value === undefined || value.trim().length === 0) {
    return undefined
  }
  return value
}

function optionalNumber(value: number | string | undefined): number | undefined {
  if (typeof value === 'number' && Number.isFinite(value)) {
    return value
  }
  if (typeof value !== 'string') {
    return undefined
  }
  const parsed = Number(value)
  return Number.isFinite(parsed) ? parsed : undefined
}

function optionalTimestamp(value: number | string | undefined): number | undefined {
  const numeric = optionalNumber(value)
  if (numeric !== undefined) {
    return numeric > 0 && numeric < 100000000000 ? numeric * 1000 : numeric
  }
  if (typeof value !== 'string') {
    return undefined
  }
  const parsed = Date.parse(value)
  return Number.isFinite(parsed) ? parsed : undefined
}

function firstNonEmpty(values: (string | undefined)[]): string | undefined {
  for (let index = 0; index < values.length; index += 1) {
    const normalized = optionalString(values[index])
    if (normalized !== undefined) {
      return normalized
    }
  }
  return undefined
}

function firstNumber(values: (number | string | undefined)[]): number | undefined {
  for (let index = 0; index < values.length; index += 1) {
    const value = optionalNumber(values[index])
    if (value !== undefined) {
      return value
    }
  }
  return undefined
}

function firstTimestamp(values: (number | string | undefined)[]): number | undefined {
  for (let index = 0; index < values.length; index += 1) {
    const value = optionalTimestamp(values[index])
    if (value !== undefined) {
      return value
    }
  }
  return undefined
}

function firstNonEmptyList(values: (string | string[] | undefined)[]): string | undefined {
  for (let index = 0; index < values.length; index += 1) {
    const value = values[index]
    if (typeof value === 'string') {
      const normalized = normalizeSourceDisplayText(value)
      if (normalized !== undefined) {
        return normalized
      }
    } else if (Array.isArray(value)) {
      const normalizedValues: string[] = []
      value.forEach((item: string) => {
        const normalized = normalizeSourceDisplayText(item)
        if (normalized !== undefined) {
          normalizedValues.push(normalized)
        }
      })
      if (normalizedValues.length > 0) {
        return normalizedValues.join(', ')
      }
    }
  }
  return undefined
}

function normalizeTags(payload: SourceRuntimeMangaPayload): string[] | undefined {
  const source = payload.tags !== undefined ? payload.tags : payload.sourceTags
  if (source === undefined) {
    return undefined
  }
  const tags: string[] = []
  source.forEach((tag: string) => {
    const normalized = normalizeSourceDisplayText(tag)
    if (normalized !== undefined) {
      tags.push(normalized)
    }
  })
  return tags.length === 0 ? undefined : tags
}

export function normalizeSourceManga(sourceId: string, payload: SourceRuntimeMangaPayload): SourceManga {
  const title = firstNonEmpty([payload.title, payload.subtitle, payload.id]) ?? AppStrings.get('manga_detail_title_fallback')
  const tags = normalizeTags(payload)
  const coverUrl = normalizeSourceImageUrl(firstNonEmpty([
    payload.cover_url, payload.coverUrl, payload.cover_uri, payload.coverUri, payload.thumbnail, payload.thumbnailUrl,
    payload.imageUrl, payload.image_url, payload.cover?.url, payload.cover?.uri, payload.cover?.src, payload.cover?.href,
    payload.image?.url, payload.image?.uri, payload.image?.src, payload.image?.href,
  ]))
  return {
    id: firstNonEmpty([payload.id, title]) ?? title,
    sourceId,
    title: normalizeSourceDisplayText(title) ?? title,
    subtitle: normalizeSourceDisplayText(payload.subtitle),
    author: firstNonEmptyList([payload.author, payload.authors]),
    artist: firstNonEmptyList([payload.artist, payload.artists]),
    description: normalizeSourceDisplayText(firstNonEmpty([payload.description, payload.summary, payload.synopsis])),
    coverUrl,
    coverHeaders: sourceStaticCoverHeaders(payload.cover, coverUrl),
    status: normalizeSourceMangaStatus(payload.status),
    contentRating: optionalString(payload.contentRating ?? payload.content_rating),
    tags,
    listTags: payload.tags !== undefined ? tags ?? [] : [],
    listInfo: normalizeSourceMangaListInfo(payload.listInfo),
    url: optionalString(payload.url),
    webUrl: sourceMangaWebUrl(payload.links, payload.url),
  }
}

/** Reuse only data already returned with this card; never fetch details per list row. */
export function sourceMangaListInfo(manga: SourceManga): SourceMangaListInfo[] {
  if (manga.listInfo !== undefined) return manga.listInfo
  const rows: SourceMangaListInfo[] = []
  if (manga.subtitle && manga.subtitle !== manga.title) rows.push({ type: 'text', text: manga.subtitle })
  const creator: string[] = []
  if (manga.author) creator.push(manga.author)
  if (manga.status && manga.status !== 'unknown') creator.push(AppStrings.get(`manga_status_${manga.status}`))
  if (creator.length > 0) rows.push({ type: 'text', text: creator.join(' · ') })
  const tags = manga.listTags ?? manga.tags
  if (tags && tags.length > 0) rows.push({ type: 'tags', items: tags })
  return normalizeSourceMangaListInfo(rows) ?? []
}

/** Optional detail recommendations have the same identity and cover contract as catalogue cards. */
export function parseSourceRelatedManga(sourceId: string, mangaId: string, value: Object | undefined): SourceManga[] {
  if (!Array.isArray(value)) return []
  const rows = value as Object[]
  const seen = new Set<string>([mangaId])
  const items: SourceManga[] = []
  for (let index = 0; index < Math.min(rows.length, 100); index++) {
    const raw: Object = rows[index]
    if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) continue
    const item = raw as SourceRuntimeMangaPayload
    if (typeof item.id !== 'string' || typeof item.title !== 'string' || item.title.trim().length === 0) continue
    const id = item.id.trim()
    if (id.length === 0 || seen.has(id)) continue
    try {
      items.push(normalizeSourceManga(sourceId, item))
      seen.add(id)
    } catch (_error) {
      // A malformed recommendation does not invalidate the work or its chapters.
    }
  }
  return items
}

export function parseSourceMangaListJson(sourceId: string, json: string): SourceMangaList {
  try {
    const payload = JSON.parse(json) as SourceRuntimeMangaListPayload
    const rows = payload.manga !== undefined ? payload.manga : (payload.items ?? [])
    const hasNextPage = payload.hasNextPage === true ||
      payload.page?.hasMore === true ||
      payload.page?.hasNextPage === true ||
      payload.page?.nextCursor !== undefined && payload.page?.nextCursor !== null
    return {
      manga: rows.map((row: SourceRuntimeMangaPayload): SourceManga => normalizeSourceManga(sourceId, row)),
      hasNextPage,
      nextCursor: optionalString(payload.page?.nextCursor === null ? undefined : payload.page?.nextCursor),
    }
  } catch (_err) {
    return { manga: [], hasNextPage: false }
  }
}

export function parseSourceChaptersJson(json: string): SourceChapter[] {
  try {
    const payload = JSON.parse(json) as SourceRuntimeChapterListPayload
    const rows = payload.chapters !== undefined ? payload.chapters : (payload.items ?? [])
    return rows.map((row: SourceRuntimeChapterPayload): SourceChapter => {
      const chapterNumber = firstNumber([row.chapterNumber, row.chapter])
      const title = firstNonEmpty([row.title]) ?? (chapterNumber === undefined
        ? AppStrings.get('manga_detail_chapter_untitled')
        : AppStrings.get('library_update_chapter_fallback_title').replace('%s', `${chapterNumber}`))
      return {
        id: firstNonEmpty([row.id, row.title]) ?? 'chapter',
        title: normalizeSourceDisplayText(title) ?? title,
        scanlator: firstNonEmptyList([row.scanlator, row.scanlators, row.group, row.groups]),
        language: optionalString(firstNonEmpty([row.language, row.lang, row.translatedLanguage, row.locale])),
        dateUpload: firstTimestamp([row.date_upload, row.dateUpload, row.uploadDate, row.uploadedAt, row.updatedAt]),
        chapterNumber,
        volumeNumber: firstNumber([row.volumeNumber, row.volume]),
        url: optionalString(row.url),
      }
    })
  } catch (_err) {
    return []
  }
}

function normalizeFilterType(value: string | undefined): 'select' | 'text' | 'check' | 'sort' | 'multiselect' | 'tristate' | 'range' | 'group' | 'header' {
  if (value === 'select' || value === 'text' || value === 'sort' || value === 'range' || value === 'group' || value === 'header' || value === 'tristate') {
    return value
  }
  if (value === 'multiselect' || value === 'multi-select' || value === 'multiSelect') {
    return 'multiselect'
  }
  if (value === 'boolean' || value === 'check') {
    return 'check'
  }
  return 'text'
}

function normalizeFilterOptions(options: string[] | SourceRuntimeFilterOptionPayload[] | undefined): string[] | undefined {
  if (options === undefined) {
    return undefined
  }
  const labels: string[] = []
  options.forEach((option: string | SourceRuntimeFilterOptionPayload) => {
    if (typeof option === 'string') {
      labels.push(option)
      return
    }
    labels.push(firstNonEmpty([option.label, option.name, option.id, option.value]) ?? '')
  })
  return labels.filter((label: string): boolean => label.trim().length > 0)
}

function normalizeFilterOptionIds(options: string[] | SourceRuntimeFilterOptionPayload[] | undefined): string[] | undefined {
  if (options === undefined) {
    return undefined
  }
  const ids: string[] = []
  options.forEach((option: string | SourceRuntimeFilterOptionPayload) => {
    if (typeof option === 'string') {
      ids.push(option)
      return
    }
    // An empty-string value is a source-declared request value (the option that
    // means "all"), not a missing ID. Replacing it with the label sends the label
    // as the filter value and the source rejects it (bookwalkertw 分類 "全部漫畫",
    // user report 2026-11-24). Keep every ID at its option index.
    if (typeof option.value === 'string') {
      ids.push(option.value)
      return
    }
    ids.push(firstNonEmpty([option.id, option.label, option.name]) ?? '')
  })
  return ids
}

export function parseSourceFiltersJson(json: string): SourceFilter[] {
  return parseSourceFilterSchemaJson(json).filters
}

export function parseSourceFilterSchemaJson(json: string): SourceFilterSchema {
  try {
    const payload = JSON.parse(json) as SourceRuntimeFiltersPayload
    const filters: SourceFilter[] = []
    appendSourceFilters(filters, payload.filters ?? (payload.items ?? []))
    const schema: SourceFilterSchema = { filters, supportsFilterFetching: payload.supportsFilterFetching === true }
    if (payload.useSearchForFilters === true) schema.useSearchForFilters = true
    return schema
  } catch (_err) {
    return { filters: [], supportsFilterFetching: false }
  }
}

function appendSourceFilters(target: SourceFilter[], rows: SourceRuntimeFilterPayload[]): void {
  rows.forEach((row: SourceRuntimeFilterPayload) => {
    const type = normalizeFilterType(row.type ?? row.kind)
    if (type === 'group') {
      appendSourceFilters(target, row.filters ?? [])
      return
    }
    const name = firstNonEmpty([row.name, row.label, row.id]) ?? AppStrings.get('common_filter')
    target.push({
      id: firstNonEmpty([row.id, row.name, row.label]) ?? name,
      type,
      name,
      description: row.description,
      scope: row.scope === 'browse' || row.scope === 'search' ? row.scope : undefined,
      options: normalizeFilterOptions(row.options),
      optionIds: normalizeFilterOptionIds(row.options),
      value: row.value ?? row.default,
      minValue: optionalNumber(row.min),
      maxValue: optionalNumber(row.max),
      step: optionalNumber(row.step),
    })
  })
}

// A missing scope keeps legacy filters available on both routes. A header is
// presentation only and remains in this list so both pages can render it.
export function sourceFiltersForQuery(filters: SourceFilter[], query: string, searchWithoutQuery: boolean = false): SourceFilter[] {
  const scope = searchWithoutQuery || query.trim().length > 0 ? 'search' : 'browse'
  return filters.filter((filter: SourceFilter): boolean => filter.scope === undefined || filter.scope === scope)
}
