import type { relationalStore } from '@kit.ArkData'
import type { ComicSourceKind, ReadingDirection } from './ComicModels'
import type { PersistedChapter, PersistedComic, PersistedPage } from './LibraryPersistence'
import { SourceTextPage, sourceTextLayout } from './SourceTextPageDescriptor'
import type { SourceRequiredImageDecode } from './SourceRequiredImageDecode'
import { metadataRow, readShelfMetadata, SHELF_METADATA_FIELDS, shelfMetadataValues } from './LibraryRelations'
import { ShelfSharedWork, sharedShelfWork } from './ShelfSharedRows'
import { booleanColumn, booleanValue, integerColumn, LocalColumnValue, LocalDataRows, LocalRecord, realColumn, textColumn } from './LocalDataRows'

export interface ShelfWorkRow {
  order: number
  hasCategories: boolean
  work: PersistedComic
}

export interface ShelfChapterRow {
  ownerId: string
  order: number
  occurrence: number
  chapter: PersistedChapter
}

export interface ShelfPageRow {
  ownerId: string
  ownerChapterId: string
  chapterOccurrence: number
  order: number
  occurrence: number
  page: PersistedPage
}

function requiredDecodeValues(value: SourceRequiredImageDecode | undefined): LocalColumnValue[] {
  if (value?.kind === 'jm_stripes_v1') return [value.kind, value.rows, null, null]
  return [value?.kind ?? null, null, value?.bytes ?? null, value?.pixels ?? null]
}

/** @throws 读取页的必需还原信息失败时向书架查询传播，不伪造缺省值。 */
function requiredDecode(row: relationalStore.ResultSet, offset: number): SourceRequiredImageDecode | undefined {
  const kind = textColumn(row, offset)
  if (kind === 'jm_stripes_v1') return { kind, rows: row.getLong(offset + 1) }
  if (kind === 'wasm_image_v1') return { kind, bytes: textColumn(row, offset + 2), pixels: textColumn(row, offset + 3) }
  return undefined
}

function workRows(table: string, detailsTable: boolean = false): LocalDataRows<ShelfWorkRow> {
  return new LocalDataRows<ShelfWorkRow>(table, ['comic_id'], [
    'list_order', 'has_categories', 'title', 'subtitle', 'author',
    'source_kind', 'source_path', 'source_runtime_id', 'remote_server_id', 'remote_resource_id',
    'cover_uri', 'personal_notes', 'custom_cover_uri', 'source_cover_uri', 'sort_title',
    'preferred_direction', 'chapter_count', 'page_count', 'created_at', 'updated_at',
    'last_imported_at',
  ].concat(SHELF_METADATA_FIELDS, ['enhanced_cover_uri', 'enhanced_cover_model'], detailsTable ? ['shared_scope'] : []), 'list_order',
  (entry: ShelfWorkRow): LocalColumnValue[] => {
    const shared: ShelfSharedWork | undefined = sharedShelfWork(entry.work)
    const local: LocalColumnValue[] = [
    entry.work.id, entry.order, booleanValue(entry.hasCategories),
    entry.work.title ?? null, entry.work.subtitle ?? null, entry.work.author ?? null,
    entry.work.sourceKind ?? null, entry.work.sourcePath ?? null, entry.work.sourceRuntimeId ?? null,
    entry.work.remoteServerId ?? null, entry.work.remoteResourceId ?? null, entry.work.coverUri ?? null,
    entry.work.personalNotes ?? null, entry.work.customCoverUri ?? null, entry.work.sourceCoverUri ?? null,
    entry.work.sortTitle ?? null, entry.work.preferredDirection ?? null, entry.work.chapterCount ?? null,
    entry.work.pageCount ?? null, entry.work.createdAt ?? null, entry.work.updatedAt ?? null,
    entry.work.lastImportedAt ?? null, ...shelfMetadataValues(metadataRow(entry.work)),
    entry.work.enhancedCoverUri ?? null, entry.work.enhancedCoverModel ?? null,
    ]
    if (shared !== undefined) {
      if (local[3] === shared.title) local[3] = null
      if (local[7] === shared.workUrl) local[7] = null
      local[8] = null
      local[10] = null
      if (local[11] === shared.coverUri) local[11] = null
      if (local[14] === shared.sourceCoverUri) local[14] = null
      if (local[32] === shared.sourceName) local[32] = null
      if (local[38] === shared.catalogUpdatedAt) local[38] = null
      if (shared.hasSharedChapters === 1) local[41] = 0
    }
    if (detailsTable) local.push(shared === undefined ? 0 : 1)
    return local
  },
  (row: relationalStore.ResultSet): ShelfWorkRow => {
    // Work and metadata fields share a wide row. Copy it across ArkData once,
    // preserving LocalRecord's cursor conversions for legacy SQLite values.
    const values = new LocalRecord(row)
    const id = values.string(0)
    const details = readShelfMetadata(values, 22, id)
    return {
      order: values.long(1),
      hasCategories: values.long(2) !== 0,
      work: {
        id,
        title: values.text(3) as string,
        subtitle: values.text(4),
        author: values.text(5),
        sourceKind: values.text(6) as ComicSourceKind,
        sourcePath: values.text(7) as string,
        sourceRuntimeId: values.text(8),
        remoteServerId: values.text(9),
        remoteResourceId: values.text(10),
        coverUri: values.text(11),
        personalNotes: values.text(12),
        customCoverUri: values.text(13),
        enhancedCoverUri: values.text(22 + SHELF_METADATA_FIELDS.length),
        enhancedCoverModel: values.text(23 + SHELF_METADATA_FIELDS.length),
        sourceCoverUri: values.text(14),
        sortTitle: values.text(15) as string,
        preferredDirection: values.text(16) as ReadingDirection,
        chapterCount: values.integer(17) as number,
        pageCount: values.integer(18) as number,
        createdAt: values.integer(19) as number,
        updatedAt: values.integer(20) as number,
        lastImportedAt: values.integer(21) as number,
        updateSchedule: details.updateSchedule,
        localMetadata: details.localMetadata,
        localImportOrigin: details.localImportOrigin,
        sourceMetadata: details.sourceMetadata,
        chapters: [],
      },
    }
  })
}

export const shelfWorks = workRows('shelf_works_all')
export const shelfWorkDetails = workRows('shelf_work_details', true)

export const shelfChapters = new LocalDataRows<ShelfChapterRow>('shelf_chapters', ['comic_id', 'chapter_id', 'chapter_occurrence'], [
    'list_order', 'title', 'chapter_index', 'chapter_number', 'volume_number',
    'reading_order', 'reading_group', 'reading_variant_group', 'reading_variant_sequence', 'continuation_eligible',
    'scanlator', 'language', 'date_upload', 'source_path', 'sort_key',
    'settings_fingerprint', 'page_count', 'created_at', 'updated_at', 'comic_id_override',
  ], 'comic_id, list_order',
  (entry: ShelfChapterRow): LocalColumnValue[] => [
    entry.ownerId, entry.chapter.id, entry.occurrence,
    entry.order, entry.chapter.title ?? null, entry.chapter.index ?? null,
    entry.chapter.chapterNumber ?? null, entry.chapter.volumeNumber ?? null, entry.chapter.readingOrder ?? null,
    entry.chapter.readingGroup ?? null, entry.chapter.readingVariantGroup ?? null, entry.chapter.readingVariantSequence ?? null,
    booleanValue(entry.chapter.continuationEligible), entry.chapter.scanlator ?? null, entry.chapter.language ?? null,
    entry.chapter.dateUpload ?? null, entry.chapter.sourcePath ?? null, entry.chapter.sortKey ?? null,
    entry.chapter.sourceSettingsFingerprint ?? null, entry.chapter.pageCount ?? null, entry.chapter.createdAt ?? null,
    entry.chapter.updatedAt ?? null, entry.chapter.comicId === entry.ownerId ? null : entry.chapter.comicId,
  ],
  (row: relationalStore.ResultSet): ShelfChapterRow => {
    const record = new LocalRecord(row)
    return {
      ownerId: record.string(0),
      occurrence: record.long(2),
      order: record.long(3),
      chapter: {
        comicId: record.text(22) ?? record.string(0),
        id: record.string(1),
        title: record.text(4) as string,
        index: record.integer(5) as number,
        chapterNumber: record.real(6),
        volumeNumber: record.text(7),
        readingOrder: record.real(8),
        readingGroup: record.text(9),
        readingVariantGroup: record.text(10),
        readingVariantSequence: record.text(11),
        continuationEligible: record.boolean(12),
        scanlator: record.text(13),
        language: record.text(14),
        dateUpload: record.integer(15),
        sourcePath: record.text(16) as string,
        sortKey: record.text(17) as string,
        sourceSettingsFingerprint: record.text(18),
        pageCount: record.integer(19) as number,
        createdAt: record.integer(20) as number,
        updatedAt: record.integer(21) as number,
        pages: [],
      },
    }
  })

/** @throws 拒绝写入缺失或无效的 layout_v1 布局，避免恢复后整章无法读取。 */
function textLayoutValues(text: SourceTextPage | undefined): LocalColumnValue[] {
  const layout = text?.template === 'layout_v1' ? sourceTextLayout(text.layout) : undefined
  return [layout?.width ?? null, layout?.paddingX ?? null, layout?.paddingY ?? null, layout?.fontSize ?? null,
    layout?.headingSize ?? null, layout?.gap ?? null, layout?.minHeight ?? null, layout?.maxHeight ?? null,
    layout?.flow ?? null, layout?.overflow ?? null]
}

/** @throws 新模板缺列时不能将 NULL 读作合法的零间距。 */
function readPageText(row: relationalStore.ResultSet, offset: number): SourceTextPage | undefined {
  const template = textColumn(row, 13)
  if (template === undefined) return undefined
  const text: SourceTextPage = { template, heading: textColumn(row, 14) ?? '', paragraphs: [] }
  if (template !== 'layout_v1') return text
  for (let i = 0; i < 10; i++) {
    if (row.isColumnNull(offset + i)) throw new Error('source_text_page_invalid')
  }
  text.layout = {
    width: row.getLong(offset), paddingX: row.getLong(offset + 1), paddingY: row.getLong(offset + 2),
    fontSize: row.getLong(offset + 3), headingSize: row.getLong(offset + 4), gap: row.getLong(offset + 5),
    minHeight: row.getLong(offset + 6), maxHeight: row.getLong(offset + 7),
    flow: row.getString(offset + 8), overflow: row.getString(offset + 9),
  }
  return text
}

const pageExtraColumns: string[] = [
  'text_template', 'text_heading', 'text_request_template', 'overlay_version',
  'required_decode_kind', 'required_decode_rows', 'required_decode_bytes', 'required_decode_pixels',
  'comic_id_override', 'chapter_id_override',
  'text_layout_width', 'text_layout_padding_x', 'text_layout_padding_y', 'text_layout_font_size',
  'text_layout_heading_size', 'text_layout_gap', 'text_layout_min_height', 'text_layout_max_height',
  'text_layout_flow', 'text_layout_overflow',
]

// Bind only the image columns if the entire work has ordinary page owners
// and no text or decoder metadata. The writer verifies each omitted value.
export function plainPageNulls(rows: ShelfPageRow[]): number {
  return rows.every((row: ShelfPageRow): boolean => row.page.comicId === row.ownerId &&
    row.page.chapterId === row.ownerChapterId && row.page.sourceText === undefined &&
    row.page.sourceTextRequest === undefined && row.page.sourceTextOverlay === undefined &&
    row.page.requiredImageDecode === undefined) ? pageExtraColumns.length : 0
}

export const shelfPages = new LocalDataRows<ShelfPageRow>('shelf_pages', ['comic_id', 'chapter_id', 'chapter_occurrence', 'page_id', 'page_occurrence'], [
    'list_order', 'page_index', 'file_name', 'uri', 'sort_key',
    'width', 'height', 'byte_size',
  ].concat(pageExtraColumns), 'comic_id, chapter_id, chapter_occurrence, list_order',
  (entry: ShelfPageRow): LocalColumnValue[] => [
    entry.ownerId, entry.ownerChapterId, entry.chapterOccurrence,
    entry.page.id, entry.occurrence, entry.order,
    entry.page.index ?? null, entry.page.fileName ?? null, entry.page.uri ?? null,
    entry.page.sortKey ?? null, entry.page.width ?? null, entry.page.height ?? null,
    entry.page.byteSize ?? null, entry.page.sourceText?.template ?? null, entry.page.sourceText?.heading ?? null,
    entry.page.sourceTextRequest?.template ?? null, entry.page.sourceTextOverlay?.version ?? null,
    ...requiredDecodeValues(entry.page.requiredImageDecode),
    entry.page.comicId === entry.ownerId ? null : entry.page.comicId,
    entry.page.chapterId === entry.ownerChapterId ? null : entry.page.chapterId,
    ...textLayoutValues(entry.page.sourceText),
  ],
  (row: relationalStore.ResultSet): ShelfPageRow => ({
    ownerId: row.getString(0),
    ownerChapterId: row.getString(1),
    chapterOccurrence: row.getLong(2),
    occurrence: row.getLong(4),
    order: row.getLong(5),
    page: {
      comicId: textColumn(row, 21) ?? row.getString(0),
      chapterId: textColumn(row, 22) ?? row.getString(1),
      id: row.getString(3),
      index: integerColumn(row, 6) as number,
      fileName: textColumn(row, 7) as string,
      uri: textColumn(row, 8) as string,
      sortKey: textColumn(row, 9) as string,
      width: integerColumn(row, 10),
      height: integerColumn(row, 11),
      byteSize: integerColumn(row, 12),
      sourceText: readPageText(row, 23),
      sourceTextRequest: row.isColumnNull(15) ? undefined : { template: row.getString(15) },
      sourceTextOverlay: row.isColumnNull(16) ? undefined : { version: row.getLong(16), balloons: [] },
      requiredImageDecode: requiredDecode(row, 17),
    },
  }))
