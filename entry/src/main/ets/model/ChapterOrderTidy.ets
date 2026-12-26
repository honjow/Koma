import type { SourceChapterOrder } from '../sourceRuntime/SourceChapterOrder'
import { ReaderChapterDescriptor, ReaderChapterOrder, readerChapterPickerChapters } from './ReaderChapterSequence'

/**
 * Model proposals are checked against the exact complete catalog used to make
 * the request. Moves preserve the source's group, edition and continuation
 * boundaries. A confirmed manual order is a separate, complete ID permutation.
 * Neither path rewrites any chapter metadata or reading state.
 */
export const CHAPTER_ORDER_PROTOCOL_VERSION = 1
export const CHAPTER_ORDER_MAX_OPERATIONS: number = 16

export type ChapterOrderScope = 'complete' | 'partial'

export type ChapterEditionFamily =
  'serial' | 'preview' | 'tankobon' | 'volume_extra' | 'extra' | 'special' | 'other'

export interface ChapterOrderSnapshotEntry {
  id: string
  title: string
  chapterNumber?: number
  volumeNumber?: string
  readingGroup?: string
  readingOrder?: number
  readingVariantGroup?: string
  readingVariantSequence?: string
  continuationEligible?: boolean
}

export interface ChapterOrderSnapshotOptions {
  generation?: string
  scope?: ChapterOrderScope
  sourceOrder?: SourceChapterOrder
}

export interface ChapterOrderSnapshot {
  snapshotId: string
  generation?: string
  scope: ChapterOrderScope
  complete: boolean
  entries: ChapterOrderSnapshotEntry[]
  originalIds: string[]
  duplicateIds: string[]
}

export type ChapterOrderFindingKind =
  'backwardJump' | 'sameTitleMultipleIds' | 'mixedEdition' | 'sameNumberDifferentEdition'

export interface ChapterOrderFinding {
  kind: ChapterOrderFindingKind
  group: string
  message: string
  id?: string
  fromId?: string
  toId?: string
  ids?: string[]
  title?: string
  chapterNumber?: number
  fromFamily?: ChapterEditionFamily
  toFamily?: ChapterEditionFamily
  families?: string[]
}

export interface ChapterOrderAnalysis {
  snapshotId: string
  findings: ChapterOrderFinding[]
  backwardJumpCount: number
  sameTitleMultipleIdsCount: number
  mixedEditionCount: number
  sameNumberDifferentEditionCount: number
  zeroChangeRecommended: boolean
}

export interface ChapterOrderOperation {
  op?: string
  ids?: string[]
  after?: string
  reason?: string
  doubt?: string
  titleRef?: string
  title?: string
  assumesSameContentAs?: string
}

export interface ChapterOrderProposal {
  protocolVersion?: number
  snapshotId?: string
  generation?: string
  operations?: ChapterOrderOperation[]
  reason?: string
  doubt?: string
  humanConfirmed?: boolean
}

export interface ChapterOrderError {
  code: string
  message: string
  ids?: string[]
}

export interface ChapterOrderNeighborView {
  pickerPrev?: string
  pickerNext?: string
  continuationPrev?: string
  continuationNext?: string
}

export interface ChapterOrderAffectedItem {
  id: string
  title: string
  readingGroup?: string
  readingOrder?: number
  continuationEligible?: boolean
  before: ChapterOrderNeighborView
  after: ChapterOrderNeighborView
}

export interface ChapterOrderMovedItem {
  id: string
  title: string
  oldIndex: number
  newIndex: number
  readingGroup?: string
  readingOrder?: number
}

export interface ChapterOrderPreviewMove {
  operationIndex: number
  ids: string[]
  after: string
  oldIndex: number
  newIndex: number
  moved: ChapterOrderMovedItem[]
  shifted: ChapterOrderMovedItem[]
}

export interface ChapterOrderPreview {
  accepted: boolean
  errors: ChapterOrderError[]
  snapshotId: string
  originalIds: string[]
  suggestedIds: string[]
  originalItems: ChapterOrderSnapshotEntry[]
  suggestedItems: ChapterOrderSnapshotEntry[]
  changed: boolean
  zeroChange: boolean
  moves: ChapterOrderPreviewMove[]
  affected: ChapterOrderAffectedItem[]
  findingsAfter: ChapterOrderFinding[]
}

export interface ChapterTitleSignal {
  family: ChapterEditionFamily
  number?: number
}

export function classifyChapterTitle(title: string): ChapterTitleSignal {
  const trimmed = title.trim()
  if (trimmed.includes('番外')) {
    return { family: 'extra' }
  }
  if (trimmed.includes('特别篇') || trimmed.includes('特別篇')) {
    return { family: 'special' }
  }
  if (/[增附][页頁]/.test(trimmed)) {
    return { family: 'volume_extra' }
  }
  const tankobon = /^[单單]行本\s*(\d+(?:\.\d+)?)/.exec(trimmed)
  if (tankobon !== null) {
    return { family: 'tankobon', number: Number(tankobon[1]) }
  }
  const serial = /^第?\s*(\d+(?:\.\d+)?)\s*[话話]/.exec(trimmed)
  if (serial !== null) {
    const number = Number(serial[1])
    if (/[试試]看/.test(trimmed)) {
      return { family: 'preview', number: number }
    }
    return { family: 'serial', number: number }
  }
  return { family: 'other' }
}

function numberedFamily(family: ChapterEditionFamily): boolean {
  return family === 'serial' || family === 'preview' || family === 'tankobon'
}

function hashText(text: string, seed: number): string {
  let hash = seed >>> 0
  for (let index = 0; index < text.length; index += 1) {
    hash = (((hash << 5) - hash) + text.charCodeAt(index) + seed) >>> 0
  }
  const hex = hash.toString(16)
  return ('00000000' + hex).slice(-8)
}

function digestField(value: string | number | boolean | undefined): string {
  if (value === undefined) {
    return '~'
  }
  const text = String(value)
  return text.length.toString() + ':' + text
}

function snapshotDigest(entries: ChapterOrderSnapshotEntry[], generation: string | undefined,
  scope: ChapterOrderScope): string {
  const rows: string[] = []
  for (let index = 0; index < entries.length; index += 1) {
    const entry = entries[index]
    rows.push([
      digestField(entry.id), digestField(entry.title), digestField(entry.readingGroup),
      digestField(entry.readingOrder), digestField(entry.continuationEligible),
      digestField(entry.readingVariantGroup), digestField(entry.readingVariantSequence),
      digestField(entry.chapterNumber), digestField(entry.volumeNumber),
    ].join(','))
  }
  const blob = digestField(generation) + '|' + digestField(scope) + '|' + rows.join(';')
  return 'koma-chapter-order-v1-' + hashText(blob, 2166136261) + hashText(blob, 2246822519)
}

function copyEntry(entry: ChapterOrderSnapshotEntry): ChapterOrderSnapshotEntry {
  return {
    id: entry.id,
    title: entry.title,
    chapterNumber: entry.chapterNumber,
    volumeNumber: entry.volumeNumber,
    readingGroup: entry.readingGroup,
    readingOrder: entry.readingOrder,
    readingVariantGroup: entry.readingVariantGroup,
    readingVariantSequence: entry.readingVariantSequence,
    continuationEligible: entry.continuationEligible,
  }
}

function entryFromChapter(chapter: ReaderChapterDescriptor): ChapterOrderSnapshotEntry {
  return {
    id: chapter.id,
    title: chapter.title,
    chapterNumber: chapter.chapterNumber,
    volumeNumber: chapter.volumeNumber,
    readingGroup: chapter.readingGroup,
    readingOrder: chapter.readingOrder,
    readingVariantGroup: chapter.readingVariantGroup,
    readingVariantSequence: chapter.readingVariantSequence,
    continuationEligible: chapter.continuationEligible,
  }
}

/** Projects the existing picker order into an immutable-by-contract snapshot. */
export function createChapterOrderSnapshot(chapters: ReaderChapterDescriptor[],
  options?: ChapterOrderSnapshotOptions): ChapterOrderSnapshot {
  const ordered = readerChapterPickerChapters(chapters, options?.sourceOrder)
  const entries: ChapterOrderSnapshotEntry[] = []
  const seen = new Map<string, number>()
  const duplicateIds: string[] = []
  for (let index = 0; index < ordered.length; index += 1) {
    const entry = entryFromChapter(ordered[index])
    entries.push(entry)
    const count = (seen.get(entry.id) ?? 0) + 1
    seen.set(entry.id, count)
    if (count === 2) {
      duplicateIds.push(entry.id)
    }
  }
  const scope: ChapterOrderScope = options?.scope ?? 'complete'
  const generation = options?.generation
  const originalIds = entries.map((entry: ChapterOrderSnapshotEntry): string => entry.id)
  return {
    snapshotId: snapshotDigest(entries, generation, scope),
    generation: generation,
    scope: scope,
    complete: scope === 'complete',
    entries: entries,
    originalIds: originalIds,
    duplicateIds: duplicateIds,
  }
}

function analyzeEntries(entries: ChapterOrderSnapshotEntry[]): ChapterOrderFinding[] {
  const findings: ChapterOrderFinding[] = []

  // Same title, different IDs inside one group: evidence only, never deduplicated.
  const titles = new Map<string, string[]>()
  entries.forEach((entry: ChapterOrderSnapshotEntry): void => {
    const group = entry.readingGroup ?? ''
    if (group.length === 0) {
      return
    }
    const key = group + '\u0000' + entry.title
    const ids = titles.get(key) ?? []
    if (!ids.includes(entry.id)) {
      ids.push(entry.id)
    }
    titles.set(key, ids)
  })
  titles.forEach((ids: string[], key: string): void => {
    if (ids.length <= 1) {
      return
    }
    const separator = key.indexOf('\u0000')
    const group = key.slice(0, separator)
    const title = key.slice(separator + 1)
    findings.push({
      kind: 'sameTitleMultipleIds',
      group: group,
      title: title,
      ids: ids.slice(),
      message: `同组「${group}」中标题「${title}」对应 ${ids.length} 个不同章节 ID，仅列证据，不推断内容相同或去重`,
    })
  })

  // Same chapter number across serial/preview/tankobon inside one group.
  interface NumberGroup {
    number: number
    group: string
    families: Map<string, string[]>
  }
  const numbers = new Map<string, NumberGroup>()
  entries.forEach((entry: ChapterOrderSnapshotEntry): void => {
    const group = entry.readingGroup ?? ''
    if (group.length === 0) {
      return
    }
    const signal = classifyChapterTitle(entry.title)
    if (!numberedFamily(signal.family) || signal.number === undefined) {
      return
    }
    const key = group + '\u0000' + String(signal.number)
    const existing = numbers.get(key)
    const bucket: NumberGroup = existing ?? { number: signal.number, group: group, families: new Map<string, string[]>() }
    const familyIds = bucket.families.get(signal.family) ?? []
    if (!familyIds.includes(entry.id)) {
      familyIds.push(entry.id)
    }
    bucket.families.set(signal.family, familyIds)
    numbers.set(key, bucket)
  })
  numbers.forEach((bucket: NumberGroup): void => {
    if (bucket.families.size <= 1) {
      return
    }
    const ids: string[] = []
    const families: string[] = []
    bucket.families.forEach((familyIds: string[], family: string): void => {
      families.push(family)
      familyIds.forEach((id: string): void => { ids.push(id) })
    })
    findings.push({
      kind: 'sameNumberDifferentEdition',
      group: bucket.group,
      chapterNumber: bucket.number,
      families: families,
      ids: ids,
      message: `同组「${bucket.group}」第 ${bucket.number} 话存在不同版本 ${families.join('/')}，不自动互相插入或合并`,
    })
  })

  // Consecutive entries inside the same group only; cross-group edges are ignored.
  for (let index = 1; index < entries.length; index += 1) {
    const previous = entries[index - 1]
    const current = entries[index]
    const group = previous.readingGroup ?? ''
    if (group.length === 0 || group !== (current.readingGroup ?? '')) {
      continue
    }
    const previousSignal = classifyChapterTitle(previous.title)
    const currentSignal = classifyChapterTitle(current.title)
    if (previousSignal.family === currentSignal.family &&
      numberedFamily(currentSignal.family) &&
      previousSignal.number !== undefined && currentSignal.number !== undefined &&
      currentSignal.number < previousSignal.number) {
      findings.push({
        kind: 'backwardJump',
        group: group,
        fromId: previous.id,
        toId: current.id,
        fromFamily: previousSignal.family,
        toFamily: currentSignal.family,
        chapterNumber: currentSignal.number,
        message: `同组「${group}」相邻章节数值倒跳：${previous.title}（${previous.id}）→${current.title}（${current.id}）`,
      })
    }
    if (previousSignal.family !== currentSignal.family) {
      findings.push({
        kind: 'mixedEdition',
        group: group,
        fromId: previous.id,
        toId: current.id,
        fromFamily: previousSignal.family,
        toFamily: currentSignal.family,
        message: `同组「${group}」相邻条目版本族不同：${previous.title}（${previousSignal.family}）→${current.title}（${currentSignal.family}）`,
      })
    }
  }
  return findings
}

export function detectChapterOrderIssues(snapshot: ChapterOrderSnapshot): ChapterOrderAnalysis {
  const findings = analyzeEntries(snapshot.entries)
  let backwardJumpCount = 0
  let sameTitleMultipleIdsCount = 0
  let mixedEditionCount = 0
  let sameNumberDifferentEditionCount = 0
  findings.forEach((finding: ChapterOrderFinding): void => {
    if (finding.kind === 'backwardJump') backwardJumpCount += 1
    else if (finding.kind === 'sameTitleMultipleIds') sameTitleMultipleIdsCount += 1
    else if (finding.kind === 'mixedEdition') mixedEditionCount += 1
    else if (finding.kind === 'sameNumberDifferentEdition') sameNumberDifferentEditionCount += 1
  })
  return {
    snapshotId: snapshot.snapshotId,
    findings: findings,
    backwardJumpCount: backwardJumpCount,
    sameTitleMultipleIdsCount: sameTitleMultipleIdsCount,
    mixedEditionCount: mixedEditionCount,
    sameNumberDifferentEditionCount: sameNumberDifferentEditionCount,
    // Numeric inversion is the only clear local ordering conflict. Duplicate
    // titles/numbers and edition switches are evidence for a human, not a
    // forced reorder or de-duplication.
    zeroChangeRecommended: backwardJumpCount === 0,
  }
}

function neighborView(order: string[], entries: Map<string, ChapterOrderSnapshotEntry>,
  targetId: string): ChapterOrderNeighborView {
  const view: ChapterOrderNeighborView = {
    pickerPrev: undefined,
    pickerNext: undefined,
    continuationPrev: undefined,
    continuationNext: undefined,
  }
  const pickerIndex = order.indexOf(targetId)
  if (pickerIndex > 0) {
    view.pickerPrev = order[pickerIndex - 1]
  }
  if (pickerIndex >= 0 && pickerIndex < order.length - 1) {
    view.pickerNext = order[pickerIndex + 1]
  }
  const entry = entries.get(targetId)
  if (entry !== undefined && entry.readingGroup !== undefined && entry.readingGroup.length > 0 &&
    entry.continuationEligible === true) {
    const stream = order.filter((id: string): boolean => {
      const other = entries.get(id)
      return other !== undefined && other.readingGroup === entry.readingGroup &&
        other.continuationEligible === true
    })
    const continuationIndex = stream.indexOf(targetId)
    if (continuationIndex > 0) {
      view.continuationPrev = stream[continuationIndex - 1]
    }
    if (continuationIndex >= 0 && continuationIndex < stream.length - 1) {
      view.continuationNext = stream[continuationIndex + 1]
    }
  }
  return view
}

function sameNeighbors(left: ChapterOrderNeighborView, right: ChapterOrderNeighborView): boolean {
  return left.pickerPrev === right.pickerPrev && left.pickerNext === right.pickerNext &&
    left.continuationPrev === right.continuationPrev && left.continuationNext === right.continuationNext
}

function rejectedPreview(snapshot: ChapterOrderSnapshot, error: ChapterOrderError): ChapterOrderPreview {
  const items = snapshot.entries.map((entry: ChapterOrderSnapshotEntry): ChapterOrderSnapshotEntry => copyEntry(entry))
  const originalIds = snapshot.originalIds.slice()
  return {
    accepted: false,
    errors: [error],
    snapshotId: snapshot.snapshotId,
    originalIds: originalIds,
    suggestedIds: originalIds.slice(),
    originalItems: items,
    suggestedItems: items.map((entry: ChapterOrderSnapshotEntry): ChapterOrderSnapshotEntry => copyEntry(entry)),
    changed: false,
    zeroChange: false,
    moves: [],
    affected: [],
    findingsAfter: [],
  }
}

/** Validates a proposal against the current snapshot and returns an offline
 * single-move preview. Every rejection returns the untouched original order
 * with no moves or affected items. */
export function previewChapterOrderProposal(snapshot: ChapterOrderSnapshot,
  proposal: ChapterOrderProposal | null): ChapterOrderPreview {
  if (!snapshot.complete) {
    return rejectedPreview(snapshot, {
      code: 'partialCatalogUnsupported',
      message: '输入方标记目录为不完整范围；当前产品不消费部分目录，拒绝生成可应用预览',
    })
  }
  if (snapshot.duplicateIds.length > 0) {
    return rejectedPreview(snapshot, {
      code: 'snapshotDuplicateId',
      message: '快照自身存在重复章 ID，无法安全定位归属，拒绝任何提议',
      ids: snapshot.duplicateIds.slice(),
    })
  }
  if (proposal === null || typeof proposal !== 'object') {
    return rejectedPreview(snapshot, { code: 'incompleteOperation', message: '提议必须是对象' })
  }
  if (proposal.protocolVersion !== CHAPTER_ORDER_PROTOCOL_VERSION) {
    return rejectedPreview(snapshot, {
      code: 'unsupportedProtocolVersion',
      message: `不支持协议版本 ${String(proposal.protocolVersion)}；仅支持 ${CHAPTER_ORDER_PROTOCOL_VERSION}`,
    })
  }
  if (proposal.snapshotId !== snapshot.snapshotId) {
    return rejectedPreview(snapshot, {
      code: 'staleSnapshot',
      message: '提议快照标识与当前快照不一致，拒绝过期提议',
    })
  }
  if (proposal.generation !== snapshot.generation) {
    return rejectedPreview(snapshot, {
      code: 'staleGeneration',
      message: '提议代次与当前快照不一致，拒绝过期代次提议',
    })
  }
  const operations = proposal.operations
  if (!Array.isArray(operations)) {
    return rejectedPreview(snapshot, {
      code: 'incompleteOperation',
      message: '提议缺少 operations 数组',
    })
  }
  if (operations.length > CHAPTER_ORDER_MAX_OPERATIONS) {
    return rejectedPreview(snapshot, {
      code: 'operationLimit',
      message: '超过单次建议的移动数量上限',
    })
  }

  const entryMap = new Map<string, ChapterOrderSnapshotEntry>()
  snapshot.entries.forEach((entry: ChapterOrderSnapshotEntry): void => {
    if (!entryMap.has(entry.id)) {
      entryMap.set(entry.id, entry)
    }
  })
  const originalIds = snapshot.originalIds.slice()
  let order = originalIds.slice()
  const moves: ChapterOrderPreviewMove[] = []

  const movedIds = new Set<string>()
  for (let operationIndex = 0; operationIndex < operations.length; operationIndex += 1) {
    const operation = operations[operationIndex]
    if (operation === null || typeof operation !== 'object' ||
      typeof operation.op !== 'string' || operation.op.length === 0) {
      return rejectedPreview(snapshot, {
        code: 'incompleteOperation',
        message: '操作缺少 op 字段',
      })
    }
    if (operation.op !== 'moveBlock') {
      return rejectedPreview(snapshot, {
        code: 'unsupportedOperation',
        message: `不支持操作「${operation.op}」；当前协议仅支持 moveBlock`,
      })
    }
    if (operation.titleRef !== undefined || operation.title !== undefined) {
      return rejectedPreview(snapshot, {
        code: 'titleReferenceUnsupported',
        message: '操作必须使用精确章 ID，禁止按标题引用',
      })
    }
    if (operation.assumesSameContentAs !== undefined) {
      return rejectedPreview(snapshot, {
        code: 'sameNameDifferentIdNotEquivalent',
        message: '同名或同话数不同 ID 不能断言内容相同或可互换',
      })
    }
    if (!Array.isArray(operation.ids) || operation.ids.length === 0) {
      return rejectedPreview(snapshot, {
        code: 'incompleteOperation',
        message: 'moveBlock 需要非空精确 ID 数组 ids',
      })
    }
    if (typeof operation.after !== 'string' || operation.after.length === 0) {
      return rejectedPreview(snapshot, {
        code: 'incompleteOperation',
        message: 'moveBlock 缺少精确插入锚点 after',
      })
    }
    const ids = operation.ids
    const after = operation.after
    for (let index = 0; index < ids.length; index += 1) {
      const id = ids[index]
      if (typeof id !== 'string' || id.length === 0) {
        return rejectedPreview(snapshot, {
          code: 'incompleteOperation',
          message: 'moveBlock 的 ids 必须全部是非空精确 ID',
        })
      }
    }
    const blockIds = new Set<string>(ids)
    if (blockIds.size !== ids.length) {
      return rejectedPreview(snapshot, {
        code: 'duplicateIdInBlock',
        message: '同一移动块内重复出现同一章 ID（重复归属）',
        ids: ids.slice(),
      })
    }
    const unknown: string[] = []
    ids.forEach((id: string): void => {
      if (!entryMap.has(id)) unknown.push(id)
    })
    if (!entryMap.has(after)) unknown.push(after)
    if (unknown.length > 0) {
      return rejectedPreview(snapshot, {
        code: 'unknownId',
        message: '提议引用了当前快照中不存在的章 ID',
        ids: unknown,
      })
    }
    if (blockIds.has(after)) {
      return rejectedPreview(snapshot, {
        code: 'cycleDetected',
        message: '插入锚点位于被移动块内部（含自身），会形成循环/无定义移动',
        ids: [after],
      })
    }
    if (ids.some((id: string): boolean => movedIds.has(id))) {
      return rejectedPreview(snapshot, { code: 'repeatedMove', message: '同一章节不能在一份建议中重复移动', ids: ids })
    }
    ids.forEach((id: string): void => { movedIds.add(id) })
    const positions = ids.map((id: string): number => order.indexOf(id))
    for (let index = 1; index < positions.length; index += 1) {
      if (positions[index] !== positions[index - 1] + 1) {
        return rejectedPreview(snapshot, {
          code: 'nonContiguousBlock',
          message: '被移动块必须按当前顺序连续，且 ids 顺序与当前顺序一致',
          ids: ids.slice(),
        })
      }
    }
    const firstEntry = entryMap.get(ids[0]) as ChapterOrderSnapshotEntry
    const blockGroup = firstEntry.readingGroup
    if (blockGroup === undefined || blockGroup.length === 0) {
      return rejectedPreview(snapshot, {
        code: 'crossGroupMove',
        message: '被移动条目缺少阅读组，无法确认同组局部移动',
        ids: ids.slice(),
      })
    }
    for (let index = 0; index < ids.length; index += 1) {
      const entry = entryMap.get(ids[index]) as ChapterOrderSnapshotEntry
      if (entry.readingGroup !== blockGroup) {
        return rejectedPreview(snapshot, {
          code: 'crossGroupMove',
          message: '被移动块跨越多个阅读组，拒绝越权跨组',
          ids: ids.slice(),
        })
      }
      if (entry.continuationEligible !== true) {
        return rejectedPreview(snapshot, {
          code: 'manualOnlyImmutable',
          message: '条目缺少明确的自动续读许可，不能被本协议移动',
          ids: [entry.id],
        })
      }
    }
    const anchorEntry = entryMap.get(after) as ChapterOrderSnapshotEntry
    if (anchorEntry.readingGroup !== blockGroup) {
      return rejectedPreview(snapshot, {
        code: 'crossGroupMove',
        message: '插入锚点与被移动块不属于同一阅读组，moveBlock 仅允许同组内移动',
        ids: [after],
      })
    }
    if (anchorEntry.continuationEligible !== true) {
      return rejectedPreview(snapshot, {
        code: 'manualOnlyImmutable',
        message: '条目缺少明确的自动续读许可，不能作为移动锚点',
        ids: [after],
      })
    }
    const anchorSignal = classifyChapterTitle(anchorEntry.title)
    for (let index = 0; index < ids.length; index += 1) {
      const entry = entryMap.get(ids[index]) as ChapterOrderSnapshotEntry
      if (entry.title === anchorEntry.title && entry.id !== anchorEntry.id) {
        return rejectedPreview(snapshot, {
          code: 'sameTitleDifferentIdNotEquivalent',
          message: '被移动项与锚点同名但 ID 不同：不能据此把同名章节视为同内容或替代',
          ids: [entry.id, anchorEntry.id],
        })
      }
      const movedSignal = classifyChapterTitle(entry.title)
      if (numberedFamily(movedSignal.family) && numberedFamily(anchorSignal.family) &&
        movedSignal.family !== anchorSignal.family) {
        return rejectedPreview(snapshot, {
          code: 'crossEditionAnchor',
          message: '连载、试看和单行本之间不能互作插入锚点',
          ids: [entry.id, anchorEntry.id],
        })
      }
    }

    const ordinals = new Set<number>()
    for (const entry of snapshot.entries) {
      if (entry.readingGroup !== blockGroup || entry.continuationEligible !== true) continue
      const ordinal = entry.readingOrder
      if (ordinal === undefined || !Number.isFinite(ordinal) || ordinal < 0 || ordinals.has(ordinal) ||
        entry.readingVariantGroup !== undefined || entry.readingVariantSequence !== undefined) {
        return rejectedPreview(snapshot, {
          code: 'ambiguousReadingSequence',
          message: '阅读组包含缺失或重复顺序号，或需要处理书源声明的版本序列，保留原序',
          ids: [entry.id],
        })
      }
      ordinals.add(ordinal)
    }
    const anchorPosition = order.indexOf(after)
    const start = Math.min(positions[0], anchorPosition)
    const end = Math.max(positions[positions.length - 1], anchorPosition)
    for (let index = start; index <= end; index += 1) {
      if (entryMap.get(order[index])?.readingGroup !== blockGroup) {
        return rejectedPreview(snapshot, {
          code: 'interleavedGroup',
          message: '移动会改变另一阅读组在选章列表中的位置，保留原序',
          ids: [order[index]],
        })
      }
    }

    const rest = order.filter((id: string): boolean => !blockIds.has(id))
    const anchorIndex = rest.indexOf(after)
    const candidate = rest.slice(0, anchorIndex + 1).concat(ids).concat(rest.slice(anchorIndex + 1))
    if (candidate.length !== order.length) {
      return rejectedPreview(snapshot, {
        code: 'orderIntegrityFailed',
        message: '建议序未完整保留原目录条目',
      })
    }
    const candidateSet = new Set<string>(candidate)
    for (let index = 0; index < order.length; index += 1) {
      if (!candidateSet.has(order[index])) {
        return rejectedPreview(snapshot, {
          code: 'orderIntegrityFailed',
          message: '建议序遗漏原目录条目',
        })
      }
    }
    const unmovedBefore = order.filter((id: string): boolean => !blockIds.has(id))
    const unmovedAfter = candidate.filter((id: string): boolean => !blockIds.has(id))
    for (let index = 0; index < unmovedBefore.length; index += 1) {
      if (unmovedBefore[index] !== unmovedAfter[index]) {
        return rejectedPreview(snapshot, {
          code: 'unmovedOrderChanged',
          message: '未移动条目的相对顺序发生变化',
        })
      }
    }
    for (let index = 0; index < order.length; index += 1) {
      const entry = entryMap.get(order[index]) as ChapterOrderSnapshotEntry
      if (entry.continuationEligible === true) {
        continue
      }
      const before = neighborView(order, entryMap, entry.id)
      const afterView = neighborView(candidate, entryMap, entry.id)
      if (!sameNeighbors(before, afterView)) {
        return rejectedPreview(snapshot, {
          code: 'manualOnlyContextChanged',
          message: '操作会改变 manual-only 条目的相邻上下文，manual-only 仅保持手动打开',
          ids: [entry.id],
        })
      }
    }
    const oldIndex = positions[0]
    const newIndex = candidate.indexOf(ids[0])
    if (oldIndex !== newIndex) {
      const moved: ChapterOrderMovedItem[] = []
      const shifted: ChapterOrderMovedItem[] = []
      const afterPositions = new Map<string, number>()
      candidate.forEach((id: string, index: number): void => { afterPositions.set(id, index) })
      order.forEach((id: string, index: number): void => {
        const target = afterPositions.get(id) as number
        if (index === target) return
        const entry = entryMap.get(id) as ChapterOrderSnapshotEntry
        const item: ChapterOrderMovedItem = {
          id: id, title: entry.title, oldIndex: index, newIndex: target,
          readingGroup: entry.readingGroup, readingOrder: entry.readingOrder,
        }
        if (blockIds.has(id)) moved.push(item)
        else shifted.push(item)
      })
      moves.push({ operationIndex: operationIndex, ids: ids.slice(), after: after, oldIndex: oldIndex,
        newIndex: newIndex, moved: moved, shifted: shifted })
    }
    order = candidate
  }

  const changed = order.length !== originalIds.length ||
    order.some((id: string, index: number): boolean => id !== originalIds[index])
  const affected: ChapterOrderAffectedItem[] = []
  if (changed) {
    originalIds.forEach((id: string): void => {
      const entry = entryMap.get(id) as ChapterOrderSnapshotEntry
      const before = neighborView(originalIds, entryMap, id)
      const afterView = neighborView(order, entryMap, id)
      if (!sameNeighbors(before, afterView)) {
        affected.push({
          id: entry.id,
          title: entry.title,
          readingGroup: entry.readingGroup,
          readingOrder: entry.readingOrder,
          continuationEligible: entry.continuationEligible,
          before: before,
          after: afterView,
        })
      }
    })
  }
  const originalItems = snapshot.entries.map((entry: ChapterOrderSnapshotEntry): ChapterOrderSnapshotEntry =>
    copyEntry(entry))
  const suggestedItems = order.map((id: string): ChapterOrderSnapshotEntry =>
    copyEntry(entryMap.get(id) as ChapterOrderSnapshotEntry))
  const orderedEntries = order.map((id: string): ChapterOrderSnapshotEntry =>
    entryMap.get(id) as ChapterOrderSnapshotEntry)
  return {
    accepted: true,
    errors: [],
    snapshotId: snapshot.snapshotId,
    originalIds: originalIds,
    suggestedIds: order.slice(),
    originalItems: originalItems,
    suggestedItems: suggestedItems,
    changed: changed,
    zeroChange: !changed,
    moves: moves,
    affected: affected,
    findingsAfter: analyzeEntries(orderedEntries),
  }
}

/** The host supplies a verified complete catalog after resolving the source.
 * A history or download placeholder must use the partial scope. */
export interface ReaderChapterOrderCatalog extends ChapterOrderSnapshotOptions {
  sourceId: string
  /** The Koma work key used by Comic.id and SourceReaderSessionRequest.comicId. */
  workId: string
  chapters: ReaderChapterDescriptor[]
  scope: ChapterOrderScope
}

class ResolvedReaderChapterOrder implements ReaderChapterOrder {
  readonly sourceId: string
  readonly workId: string
  private readonly ranks: Map<string, number>

  constructor(sourceId: string, workId: string, ranks: Map<string, number>) {
    this.sourceId = sourceId
    this.workId = workId
    this.ranks = ranks
  }

  rank(chapterId: string): number | undefined {
    return this.ranks.get(chapterId)
  }
}

/** One in-memory confirmation. Proposal payloads never grant confirmation.
 * Reuse the accepted ranks only for the same work and unchanged catalog. */
export class ConfirmedChapterOrder {
  private readonly snapshotId: string
  private readonly order: ReaderChapterOrder

  private constructor(snapshotId: string, order: ReaderChapterOrder) {
    this.snapshotId = snapshotId
    this.order = order
  }

  static confirm(catalog: ReaderChapterOrderCatalog, proposal: ChapterOrderProposal | null):
    ConfirmedChapterOrder | undefined {
    if (catalog.scope !== 'complete' || !catalog.sourceId || !catalog.workId) return undefined
    const snapshot = createChapterOrderSnapshot(catalog.chapters, catalog)
    const preview = previewChapterOrderProposal(snapshot, proposal)
    if (!preview.accepted || !preview.changed) return undefined
    const order = resolvedChapterRanks(catalog, preview.suggestedIds)
    return new ConfirmedChapterOrder(snapshot.snapshotId, order)
  }

  resolve(catalog: ReaderChapterOrderCatalog): ReaderChapterOrder | undefined {
    if (catalog.scope !== 'complete' || catalog.sourceId !== this.order.sourceId || catalog.workId !== this.order.workId) {
      return undefined
    }
    const current = createChapterOrderSnapshot(catalog.chapters, catalog)
    return current.snapshotId === this.snapshotId ? this.order : undefined
  }
}

function resolvedChapterRanks(catalog: ReaderChapterOrderCatalog, ids: string[]): ReaderChapterOrder {
  const ranks = new Map<string, number>()
  ids.forEach((id: string, index: number): void => { ranks.set(id, index) })
  return new ResolvedReaderChapterOrder(catalog.sourceId, catalog.workId, ranks)
}

export function sameChapterIds(left: string[], right: string[]): boolean {
  return left.length === right.length && left.every((id: string, index: number): boolean => id === right[index])
}

export function isChapterPermutation(snapshot: ChapterOrderSnapshot, ids: string[]): boolean {
  if (!snapshot.complete || snapshot.duplicateIds.length > 0 || snapshot.originalIds.length !== ids.length) return false
  const originals = new Set<string>(snapshot.originalIds)
  return ids.every((id: string): boolean => originals.delete(id))
}

/** Leave new source chapters in their natural slots and fill only the surviving
 * old slots in confirmed relative order. Disappeared IDs are never projected. */
export function rebaseChapterOrder(snapshot: ChapterOrderSnapshot, savedIds: string[]): string[] {
  if (!snapshot.complete || snapshot.duplicateIds.length > 0) return snapshot.originalIds
  const current = new Set<string>(snapshot.originalIds)
  const surviving = savedIds.filter((id: string): boolean => current.delete(id))
  let index = 0
  return snapshot.originalIds.map((id: string): string => current.has(id) ? id : surviving[index++])
}

export function resolveChapterRanks(catalog: ReaderChapterOrderCatalog, snapshot: ChapterOrderSnapshot,
  ids: string[]): ReaderChapterOrder | undefined {
  if (!isChapterPermutation(snapshot, ids) || sameChapterIds(snapshot.originalIds, ids)) return undefined
  return resolvedChapterRanks(catalog, ids)
}

/** Model previews start at the order the user sees. The unmodified source
 * snapshot remains the optimistic concurrency check when applying the draft. */
export function chapterOrderDraftSnapshot(snapshot: ChapterOrderSnapshot, ids: string[]): ChapterOrderSnapshot {
  if (!isChapterPermutation(snapshot, ids) || sameChapterIds(snapshot.originalIds, ids)) return snapshot
  const byId = new Map<string, ChapterOrderSnapshotEntry>()
  snapshot.entries.forEach((entry: ChapterOrderSnapshotEntry): void => { byId.set(entry.id, entry) })
  const entries = ids.map((id: string): ChapterOrderSnapshotEntry => byId.get(id) as ChapterOrderSnapshotEntry)
  return {
    snapshotId: snapshotDigest(entries, snapshot.generation, snapshot.scope), generation: snapshot.generation,
    scope: snapshot.scope, complete: snapshot.complete, entries: entries, originalIds: ids.slice(), duplicateIds: [],
  }
}
