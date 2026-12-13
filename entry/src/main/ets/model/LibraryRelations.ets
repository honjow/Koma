import type { relationalStore } from '@kit.ArkData'
import type { LocalImportOrigin, SourceMangaMetadata } from './ComicModels'
import type { ComicUpdateSchedule } from './ComicReleaseSchedule'
import type { PersistedComic } from './LibraryPersistence'
import type { ShelfPageRow } from './LibraryCoreRows'
import type { LocalLibraryMetadataStatus, LocalLibraryStoredMetadata } from './LocalLibraryMetadataService'
import type { SourceTextOverlayBalloon } from './SourceTextOverlay'
import { booleanValue, LocalColumnValue, LocalDataRows, LocalRecord, realColumn } from './LocalDataRows'

export interface ShelfWorkMetadata {
  comicId: string
  updateSchedule?: ComicUpdateSchedule
  localMetadata?: LocalLibraryStoredMetadata
  localImportOrigin?: LocalImportOrigin
  sourceMetadata?: SourceMangaMetadata
}

export const SHELF_METADATA_FIELDS: string[] = [
  'update_interval_days', 'next_check_at', 'has_local_metadata', 'override_title', 'local_status', 'override_cover_path',
  'has_local_authors', 'import_kind', 'epub_order_revision', 'has_source_metadata', 'source_name', 'content_rating',
  'artist', 'source_status', 'web_url', 'settings_fingerprint', 'chapter_catalog_updated_at',
  'has_source_tags', 'has_excluded_chapters', 'has_shared_chapters',
]

export function shelfMetadataValues(entry: ShelfWorkMetadata): LocalColumnValue[] {
  return [
    entry.updateSchedule?.intervalDays ?? null, entry.updateSchedule?.nextCheckAt ?? null,
    booleanValue(entry.localMetadata !== undefined), entry.localMetadata?.titleOverride ?? null,
    entry.localMetadata?.status ?? null, entry.localMetadata?.coverOverridePath ?? null,
    booleanValue(entry.localMetadata?.authors !== undefined),
    entry.localImportOrigin?.kind ?? null, entry.localImportOrigin?.epubOrderRevision ?? null,
    booleanValue(entry.sourceMetadata !== undefined), entry.sourceMetadata?.sourceName ?? null,
    entry.sourceMetadata?.contentRating ?? null, entry.sourceMetadata?.artist ?? null,
    entry.sourceMetadata?.status ?? null, entry.sourceMetadata?.webUrl ?? null,
    entry.sourceMetadata?.settingsFingerprint ?? null, entry.sourceMetadata?.chapterCatalogUpdatedAt ?? null,
    booleanValue(entry.sourceMetadata?.tags !== undefined), booleanValue(entry.sourceMetadata?.excludedChapterIds !== undefined),
    booleanValue(entry.sourceMetadata?.sharedChapterIds !== undefined),
  ]
}

/** @throws 书架元数据的游标读取失败时向调用者传播。 */
export function readShelfMetadata(row: LocalRecord, offset: number, comicId: string): ShelfWorkMetadata {
  const intervalDays = row.integer(offset)
  const importKind = row.text(7 + offset)
  return {
    comicId,
    updateSchedule: intervalDays === undefined ? undefined : { intervalDays, nextCheckAt: row.long(1 + offset) },
    localMetadata: row.long(2 + offset) === 0 ? undefined : {
      titleOverride: row.text(3 + offset), status: row.text(4 + offset) as LocalLibraryMetadataStatus | undefined,
      coverOverridePath: row.text(5 + offset), authors: row.long(6 + offset) === 0 ? undefined : [],
    },
    localImportOrigin: importKind === undefined ? undefined : {
      kind: importKind as 'archive' | 'images', sourceUris: [], epubOrderRevision: row.integer(8 + offset),
    },
    sourceMetadata: row.long(9 + offset) === 0 ? undefined : {
      sourceName: row.text(10 + offset), contentRating: row.text(11 + offset), artist: row.text(12 + offset),
      status: row.text(13 + offset), webUrl: row.text(14 + offset), settingsFingerprint: row.text(15 + offset),
      chapterCatalogUpdatedAt: row.integer(16 + offset), tags: row.long(17 + offset) === 0 ? undefined : [],
      excludedChapterIds: row.long(18 + offset) === 0 ? undefined : [], sharedChapterIds: row.long(19 + offset) === 0 ? undefined : [],
    },
  }
}

export interface ShelfWorkListValue {
  comicId: string
  kind: string
  order: number
  value: string
}

export const shelfMetadataLists = new LocalDataRows<ShelfWorkListValue>('shelf_work_metadata_items',
  ['comic_id', 'list_kind', 'item_order'], ['item_value'], 'comic_id, list_kind, item_order',
  (entry: ShelfWorkListValue): LocalColumnValue[] => [entry.comicId, entry.kind, entry.order, entry.value],
  (row: relationalStore.ResultSet): ShelfWorkListValue =>
    ({ comicId: row.getString(0), kind: row.getString(1), order: row.getLong(2), value: row.getString(3) }))

export interface ShelfSharedChapter {
  comicId: string
  order: number
  chapterId: string
}

function sharedChapterRows(table: string): LocalDataRows<ShelfSharedChapter> {
  return new LocalDataRows<ShelfSharedChapter>(table,
  ['comic_id', 'chapter_order'], ['chapter_id'], 'comic_id, chapter_order',
  (entry: ShelfSharedChapter): LocalColumnValue[] => [entry.comicId, entry.order, entry.chapterId],
  (row: relationalStore.ResultSet): ShelfSharedChapter =>
    ({ comicId: row.getString(0), order: row.getLong(1), chapterId: row.getString(2) }))
}

export const shelfSharedChapters = sharedChapterRows('shelf_shared_chapters')
export const shelfSharedChaptersLocal = sharedChapterRows('shelf_shared_chapters_local')
export const shelfSharedChaptersAll = sharedChapterRows('shelf_shared_chapters_all')

export function metadataRow(work: PersistedComic): ShelfWorkMetadata {
  return { comicId: work.id, localMetadata: work.localMetadata, localImportOrigin: work.localImportOrigin,
    sourceMetadata: work.sourceMetadata, updateSchedule: work.updateSchedule }
}

export function metadataItems(row: ShelfWorkMetadata, items: ShelfWorkListValue[]): void {
  collectMetadataList(items, row.comicId, 'local_author', row.localMetadata?.authors)
  collectMetadataList(items, row.comicId, 'import_uri', row.localImportOrigin?.sourceUris)
  const origin = row.localImportOrigin
  if (origin?.linkedArchiveHash !== undefined) {
    items.push({ comicId: row.comicId, kind: 'linked_archive_hash', order: 0, value: origin.linkedArchiveHash })
    if (origin.linkedArchiveVersion !== undefined) {
      items.push({ comicId: row.comicId, kind: 'linked_archive_version', order: 0, value: origin.linkedArchiveVersion })
    }
  }
  collectMetadataList(items, row.comicId, 'source_tag', row.sourceMetadata?.tags)
  collectMetadataList(items, row.comicId, 'excluded_chapter', row.sourceMetadata?.excludedChapterIds)
}

function collectMetadataList(items: ShelfWorkListValue[], comicId: string, kind: string, values: string[] | undefined): void {
  values?.forEach((value: string, order: number): void => { items.push({ comicId, kind, order, value }) })
}

export function appendMetadataItem(row: ShelfWorkMetadata, item: ShelfWorkListValue): void {
  if (item.kind === 'local_author') row.localMetadata?.authors?.push(item.value)
  if (item.kind === 'import_uri') row.localImportOrigin?.sourceUris.push(item.value)
  if (row.localImportOrigin !== undefined) {
    if (item.kind === 'linked_archive_hash') row.localImportOrigin.linkedArchiveHash = item.value
    if (item.kind === 'linked_archive_version') row.localImportOrigin.linkedArchiveVersion = item.value
  }
  if (item.kind === 'source_tag') row.sourceMetadata?.tags?.push(item.value)
  if (item.kind === 'excluded_chapter') row.sourceMetadata?.excludedChapterIds?.push(item.value)
}

export interface ShelfMembershipRow {
  comicId: string
  categoryId: string
  occurrence: number
  order: number
}

function membershipDataRows(table: string): LocalDataRows<ShelfMembershipRow> {
  return new LocalDataRows<ShelfMembershipRow>(table,
  ['comic_id', 'category_id', 'category_occurrence'], ['list_order'], 'comic_id, list_order',
  (row: ShelfMembershipRow): LocalColumnValue[] => [row.comicId, row.categoryId, row.occurrence, row.order],
  (row: relationalStore.ResultSet): ShelfMembershipRow => ({
    comicId: row.getString(0), categoryId: row.getString(1), occurrence: row.getLong(2), order: row.getLong(3),
  }))
}
export const shelfMemberships = membershipDataRows('shelf_memberships')
export const shelfMembershipsLocal = membershipDataRows('shelf_memberships_local')
export const shelfMembershipsAll = membershipDataRows('shelf_memberships_all')

interface ShelfPageKey {
  comicId: string
  chapterId: string
  chapterOccurrence: number
  pageId: string
  pageOccurrence: number
}

export interface ShelfPageLine extends ShelfPageKey {
  order: number
  text: string
}

export interface ShelfPageBalloon extends ShelfPageKey {
  order: number
  balloon: SourceTextOverlayBalloon
}

const PAGE_KEYS: string[] = ['comic_id', 'chapter_id', 'chapter_occurrence', 'page_id', 'page_occurrence', 'item_order']

export const shelfPageLines = new LocalDataRows<ShelfPageLine>('shelf_page_text_lines', PAGE_KEYS, ['body_text'],
  PAGE_KEYS.join(', '),
  (row: ShelfPageLine): LocalColumnValue[] => [
    row.comicId, row.chapterId, row.chapterOccurrence, row.pageId, row.pageOccurrence, row.order, row.text,
  ],
  (row: relationalStore.ResultSet): ShelfPageLine => ({
    comicId: row.getString(0), chapterId: row.getString(1), chapterOccurrence: row.getLong(2),
    pageId: row.getString(3), pageOccurrence: row.getLong(4), order: row.getLong(5), text: row.getString(6),
  }))

export const shelfPageBalloons = new LocalDataRows<ShelfPageBalloon>('shelf_page_text_balloons', PAGE_KEYS,
  ['body_text', 'x', 'y', 'width'], PAGE_KEYS.join(', '),
  (row: ShelfPageBalloon): LocalColumnValue[] => [
    row.comicId, row.chapterId, row.chapterOccurrence, row.pageId, row.pageOccurrence, row.order,
    row.balloon.text, row.balloon.x, row.balloon.y, row.balloon.width,
  ],
  (row: relationalStore.ResultSet): ShelfPageBalloon => ({
    comicId: row.getString(0), chapterId: row.getString(1), chapterOccurrence: row.getLong(2),
    pageId: row.getString(3), pageOccurrence: row.getLong(4), order: row.getLong(5),
    balloon: { text: row.getString(6), x: realColumn(row, 7) as number, y: realColumn(row, 8) as number, width: row.getLong(9) },
  }))

export function shelfPageKey(comicId: string, chapterId: string, chapterOccurrence: number, pageId: string,
  pageOccurrence: number): string {
  return JSON.stringify([comicId, chapterId, chapterOccurrence, pageId, pageOccurrence])
}

export function appendPageContent(row: ShelfPageRow, lines: ShelfPageLine[], balloons: ShelfPageBalloon[]): void {
  const page = row.page
  page.sourceText?.paragraphs.forEach((text: string, order: number): void => {
    lines.push({ comicId: row.ownerId, chapterId: row.ownerChapterId, chapterOccurrence: row.chapterOccurrence,
      pageId: page.id, pageOccurrence: row.occurrence, order, text })
  })
  page.sourceTextOverlay?.balloons.forEach((balloon: SourceTextOverlayBalloon, order: number): void => {
    balloons.push({ comicId: row.ownerId, chapterId: row.ownerChapterId, chapterOccurrence: row.chapterOccurrence,
      pageId: page.id, pageOccurrence: row.occurrence, order, balloon })
  })
}
