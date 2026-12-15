import { ColorMetrics, curves, FrameCallback } from '@kit.ArkUI'
import { appMotion, AppMotion } from './AppMotion'
import { beginAppMotion, pendingAppMotion, rootScrollRemainingMs } from './RootScrollActivity'
import { LibraryLayoutMotion } from '../model/LibraryGridPreferences'
import { optionalColor } from '../theme/OptionalColor'

export class LibraryGridFrame extends FrameCallback {
  private readonly publish: (timestamp: number) => void

  constructor(publish: (timestamp: number) => void) {
    super()
    this.publish = publish
  }

  onFrame(timestamp: number): void { this.publish(timestamp) }
  onIdle(_timeLeft: number): void {}
}

@ObservedV2
class CoverDecodeBatch {
  @Trace edge: number = 0
}

interface ReorderBatch {
  publish: () => void
}

// A sort can replace the entire painted range without changing the count.
// Compare only those measured slots, shifting the range back at a shorter
// tail. The native list still supplies every actual origin and destination.
type RetainedKeys = (keys: Set<string>, first: number, last: number) => void
export function removeRetainedKeys<T>(rows: T[], key: (row: T) => string, offset: number = 0): RetainedKeys {
  return (keys: Set<string>, first: number, last: number): void => {
    const end = Math.min(rows.length, last - offset + 1)
    const start = Math.max(0, end - (last - first + 1))
    for (let i = start; i < end; i++) {
      keys.delete(key(rows[i]))
      if (keys.size === 0) break
    }
  }
}

interface GridAnchor {
  scroller: Scroller
  index: number
  comicId: string
  x: number
  top: number
  fraction: number
}

export interface ShelfCaption {
  onCover: boolean
  titleSize: number
  chapterSize: number
}

interface LayoutViewport {
  scroller: Scroller
  // Bound the walk by the actual projection as well as the virtual window.
  // Grid callers include any leading inset or section header in this count.
  itemCount: number
  previousColumns?: number
  nextColumns?: number
  // Native rects are local to the temporarily larger List. Gesture anchors
  // and the motion origins stay in the unchanged on-screen coordinate space.
  leading?: number
  windowHeight?: number
  motion?: LibraryLayoutMotion
  // Source grids set this for both a style switch (true) and a column
  // change (false). Their keys identify real cover and title nodes.
  switchCards?: boolean
  caption?: () => ShelfCaption
  previousDensity?: string
  // Only List uses groups. Read the index again after a change of presentation:
  // the simple shelf moves its controls out of the group in list mode.
  listGroup?: () => number
  comicIdAt?: (index: number) => string | undefined
  // A native row can host several independently moving entries. Keep the
  // physical index for virtualization, and match each measured child by id.
  cellIdsAt?: (index: number) => LayoutCell[]
  removeRetained?: RetainedKeys
  replaceRange?: (removed: Set<string>) => boolean
  exitDelay?: (removed: Set<string>) => number
}

export interface LayoutCell {
  key: string
  nodeId: string
}

export interface CoverViewport extends LayoutViewport {
  comicIdAt: (index: number) => string | undefined
  x: number
  y: number
  gap: number
}

function libraryGridAnimation(profile: AppMotion): AnimateParam {
  return { curve: curves.springMotion(profile.response, profile.damping) }
}

// These are differences between two ArkUI layouts, in vp. Never infer a
// destination from a requested width, row number, inset or display size.
class LayoutPose implements AttributeModifier<CommonAttribute> {
  private x: number
  private y: number
  private scale: number
  private scaleY: number
  private alpha: number

  constructor(x: number = 0, y: number = 0, scale: number = 1, alpha: number = 1, scaleY: number = scale) {
    this.x = x
    this.y = y
    this.scale = scale
    this.scaleY = scaleY
    this.alpha = alpha
  }

  applyNormalAttribute(node: CommonAttribute): void {
    node.translate({ x: this.x, y: this.y })
    node.scale({ x: this.scale, y: this.scaleY, centerX: 0, centerY: 0 })
    node.opacity(this.alpha)
  }

  // The destination clip is scaled with the image. In the first frame it
  // already has to look like the old cover. Balance both axes because the
  // list and grid thumbnails have slightly different aspect ratios.
  radiusScale(): number {
    return 1 / Math.sqrt(this.scale * this.scaleY)
  }
}

const REST = new LayoutPose()
const ENTER = new LayoutPose(0, 0, 1, 0)
const SOURCE_PARTS: string[] = ['cover', 'title']
const SHELF_PARTS: string[] = ['cover', 'title', 'chapters', 'categories', 'action']
const COMPACT_PARTS: string[] = SHELF_PARTS.concat('scrim')

export function cardLayoutPart(motion: LibraryGridMotion | undefined, id: string,
  name: string): AttributeModifier<CommonAttribute> {
  return motion?.part(id, name) ?? REST
}

interface LayoutBox {
  x: number
  y: number
  width: number
  height: number
}

interface LayoutItem {
  index: number
  id: string
  rect: RectResult
  caption?: ShelfCaption
  parts: Map<string, LayoutBox>
}

interface LayoutExtension {
  scroller: Scroller
  above: number
  below: number
  gridItems?: number
}

// Only the sparser layout needs extra rows. Estimate which works the denser
// layout can show on either side of the gesture, counting partial rows. The
// estimate controls creation only. No animation coordinate comes from it.
function columnWindow(view: CoverViewport, seen: LayoutItem[], anchor?: GridAnchor): LayoutExtension | undefined {
  const from = view.previousColumns ?? 0
  const to = view.nextColumns ?? 0
  const height = view.windowHeight ?? 0
  if (!view.listGroup || from < 1 || to < 1 || from === to || height <= 0 || seen.length === 0) return undefined
  const pivot = seen.find((entry: LayoutItem): boolean => entry.index === (anchor?.index ?? 0))
  if (!pivot) return undefined
  const pitch = pivot.rect.height
  const nextPitch = pitch * from / to
  const nextTop = anchor ? view.y - anchor.fraction * nextPitch : pivot.rect.y
  const row = Math.floor(pivot.index / to)
  let above = 0
  let below = 0
  if (to > from) {
    const end = row + Math.ceil((height - nextTop) / nextPitch)
    const start = end * to > view.itemCount ?
      Math.ceil(view.itemCount / to) - Math.ceil(height / nextPitch) : row + Math.floor(-nextTop / nextPitch)
    const low = Math.max(0, start * to)
    const high = Math.min(view.itemCount, end * to)
    // Start with the real visible rows. Rounding each edge independently
    // accounts for a pinch near the top needing all new rows below it.
    const visible = seen.filter((item: LayoutItem): boolean => item.rect.y < height && item.rect.y + item.rect.height > 0)
    if (visible.length === 0) return undefined
    above = Math.ceil((visible[0].index - low) / from) * pitch
    below = Math.ceil((high - visible[visible.length - 1].index - 1) / from) * pitch
  } else {
    // The old range is known. Retain at least the centres of its two edge
    // rows in the new List until the last moving work has left the screen.
    const first = Math.floor(seen[0].index / to)
    const last = Math.floor(seen[seen.length - 1].index / to)
    // Allow for a one-line difference in the caption on the outer row.
    const partial = 0.4
    above = (row - first - partial) * nextPitch - nextTop
    below = (last - row + 1 - partial) * nextPitch + nextTop - height
  }
  above = anchor ? Math.max(0, Math.ceil(above)) : 0
  below = Math.max(0, Math.ceil(below))
  if (above === 0 && below === 0) return undefined
  return { scroller: view.scroller, above, below }
}

@ObservedV2
class LayoutStep {
  @Trace pending: boolean = true
  item: LayoutPose = REST
  parts: Map<string, LayoutPose> = new Map()
  density?: string
  fromCover: boolean = false
  priority: number = 0
  shadeHeight: number = 0
}

@ObservedV2
class LayoutSequence {
  scroller: Scroller
  phase: 'move' | 'exit' | 'handoff' = 'move'
  items: Map<number | string, LayoutStep> = new Map()
  cards: Map<string, LayoutStep> = new Map()

  constructor(scroller: Scroller) { this.scroller = scroller }
}

function measuredBox(ui: UIContext, id: string): LayoutBox | undefined {
  const node = ui.getFrameNodeById(id)
  if (!node) return undefined
  const size = node.getMeasuredSize()
  if (size.width <= 0 || size.height <= 0) return undefined
  const origin = node.getPositionToWindow()
  return { x: origin.x, y: origin.y, width: ui.px2vp(size.width), height: ui.px2vp(size.height) }
}

function readParts(ui: UIContext, id: string, parts: Map<string, LayoutBox>, names: string[]): void {
  for (const part of names) {
    const box = measuredBox(ui, id + ':' + part)
    if (box) parts.set(part, box)
  }
}

// Both kinds of shelf and source grids keep text, the native badge and
// buttons at their own sizes. Only the settings preview has bare images.
function usesCardParts(view: LayoutViewport): boolean {
  return view.previousDensity === undefined && (view.caption !== undefined || view.switchCards !== undefined)
}

// A native virtual list reports an empty rect outside its layout window.
// Walk out from the anchor, never from the start of a large collection.
function visibleItems(ui: UIContext, view: LayoutViewport, pivot: number): LayoutItem[] {
  const items: LayoutItem[] = []
  const caption = view.caption?.()
  const grid = view.listGroup === undefined && view.switchCards !== undefined
  const height = view.windowHeight ?? 0
  for (const direction of [1, -1]) {
    for (let i = direction === 1 ? pivot : pivot - 1; i >= 0 && i < view.itemCount; i += direction) {
      try {
        let rect = coverRect(view, i)
        const cached = !(rect.width > 0 && rect.height > 0)
        if (cached) {
          // Index zero can be a zero-height leading inset in a source Grid.
          if (i === 0 && view.listGroup === undefined && direction === 1) continue
          if (!grid || height <= 0) break
        }
        if (view.cellIdsAt) {
          for (const cell of view.cellIdsAt(i)) {
            const box = measuredBox(ui, cell.nodeId)
            if (box) items.push({ index: i, id: cell.key, rect: box, parts: new Map<string, LayoutBox>() })
          }
          continue
        }
        const id = view.comicIdAt?.(i)
        if (id === undefined) {
          if (cached) break
          continue
        }
        const parts = new Map<string, LayoutBox>()
        if (usesCardParts(view)) {
          readParts(ui, id, parts, caption ? (caption.onCover ? COMPACT_PARTS : SHELF_PARTS) : SOURCE_PARTS)
        }
        if (cached) {
          // Grid.getItemRect excludes cached rows. A mounted, same-key
          // cover still has a real window position. Stop at an unmeasured
          // cell or the first stale position on the wrong side.
          const cover = parts.get('cover')
          if (!cover || (direction > 0 ? cover.y < height : cover.y >= 0)) break
          rect = { x: cover.x, y: cover.y, width: cover.width, height: cover.height }
        }
        items.push({ index: i, id, rect, parts, caption })
      } catch (_error) {
        // Some controllers throw at the end of a short section. Keep any
        // mounted cells we already measured, including a single-card grid.
        break
      }
    }
  }
  return items.sort((a: LayoutItem, b: LayoutItem): number => a.index - b.index)
}

// A cached cell can have a valid layout even though it never appears on
// screen. A work crossing either edge must still participate. Exclude only
// those that stay entirely on the same side of the actual window.
function outsideWindow(item: LayoutItem, height: number): number {
  const cover = item.parts.get('cover')
  if (!cover || height <= 0) return 0
  let top = cover.y
  let bottom = top + cover.height
  item.parts.forEach((part: LayoutBox): void => {
    top = Math.min(top, part.y)
    bottom = Math.max(bottom, part.y + part.height)
  })
  return top >= height ? 1 : (bottom <= 0 ? -1 : 0)
}

// A recycled work has no previous layout. Start at the measured window
// edge on its side. A measured work always starts at its own position.
function entryAtEdge(end: LayoutItem, before: LayoutItem[], height: number): LayoutPose {
  const cover = end.parts.get('cover')
  if (!cover || height <= 0 || before.length === 0) return ENTER
  if (end.index > before[before.length - 1].index) {
    return new LayoutPose(0, Math.max(0, height - cover.y))
  }
  if (end.index < before[0].index) {
    let bottom = cover.y + cover.height
    end.parts.forEach((box: LayoutBox): void => { bottom = Math.max(bottom, box.y + box.height) })
    return new LayoutPose(0, -Math.max(0, bottom))
  }
  return ENTER
}

// One spring per stagger start. Every part of a work follows the same
// progress between its two measured positions, including the category pill.
function cardStep(step: LayoutStep, from: LayoutItem, to: LayoutItem, moveRow: boolean): void {
  // Move the badge with its cover, but resize only the image. Scaling the
  // entire surface makes a bookmark more than twice as large on the first
  // frame of a switch to a list. Text can rewrap at its target width.
  const cover = to.parts.get('cover')
  const source = from.parts.get('cover')
  // Grid changes the entire branch under an existing GridItem. Keep both
  // the outgoing and incoming branch on the old row for the first frame.
  // The item's translation is shared. Never scale that parent.
  const rowX = moveRow ? from.rect.x - to.rect.x : 0
  const rowY = moveRow ? from.rect.y - to.rect.y : 0
  if (moveRow) step.item = new LayoutPose(rowX, rowY)
  step.fromCover = from.caption?.onCover === true
  if (step.fromCover && !to.caption?.onCover && source) {
    const shade = from.parts.get('scrim')
    if (shade) step.shadeHeight = 100 * shade.height / source.height
  }
  to.parts.forEach((end: LayoutBox, part: string): void => {
    const start = from.parts.get(part)
    let scale = 1
    if (from.caption && to.caption) {
      if (part === 'title') scale = from.caption.titleSize / to.caption.titleSize
      if (part === 'chapters') scale = from.caption.chapterSize / to.caption.chapterSize
    }
    if (!start) {
      step.parts.set(part, ENTER)
    } else if (part === 'cover') {
      step.parts.set(part, new LayoutPose(start.x - end.x - rowX, start.y - end.y - rowY))
      step.parts.set('image', new LayoutPose(0, 0, start.width / end.width, 1, start.height / end.height))
    } else if (to.caption?.onCover && part !== 'action' && source && cover) {
      // Compact captions share the badge's translation, not the image scale.
      // Only their background fills the measured width of the caption.
      const dx = start.x - source.x - (end.x - cover.x)
      const dy = start.y - source.y - (end.y - cover.y)
      step.parts.set(part, part === 'scrim' ?
        new LayoutPose(dx, dy, start.width / end.width, 1, start.height / end.height) : new LayoutPose(dx, dy, scale))
    } else {
      step.parts.set(part, new LayoutPose(start.x - end.x - rowX, start.y - end.y - rowY, scale))
    }
  })
}

/** @throws The caller discards the anchor if the viewport has detached. */
function coverRect(view: LayoutViewport, index: number): RectResult {
  if (view.listGroup === undefined) return view.scroller.getItemRect(index)
  const rect = (view.scroller as ListScroller).getItemRectInGroup(view.listGroup(), index)
  if (!view.leading) return rect
  return { x: rect.x, y: rect.y - view.leading, width: rect.width, height: rect.height }
}

/** @throws The caller leaves scrolling to the new viewport if the controller is unbound. */
function centerWork(view: CoverViewport, index: number): void {
  if (view.listGroup === undefined) view.scroller.scrollToIndex(index, false, ScrollAlign.CENTER)
  else (view.scroller as ListScroller).scrollToItemInGroup(view.listGroup(), index, false, ScrollAlign.CENTER)
}

/** Native List and Grid own the layout. Keep only a point inside a work,
 * never a row number or an offset inferred from the number of columns. */
@ObservedV2
export class LibraryGridMotion {
  @Trace private extension?: LayoutExtension
  @Trace private sequence?: LayoutSequence
  @Trace private cardSequence?: LayoutSequence
  private previous?: GridAnchor
  private revision: number = 0
  private endMotion?: () => void
  private pendingReorder?: ReorderBatch
  private transferringCells?: Set<string>
  private readonly batches: CoverDecodeBatch[] = [
    new CoverDecodeBatch(), new CoverDecodeBatch(), new CoverDecodeBatch(), new CoverDecodeBatch()
  ]

  private extensionFor(scroller: Scroller): LayoutExtension | undefined {
    return this.extension?.scroller === scroller ? this.extension : undefined
  }

  leading(scroller: Scroller): number {
    return this.extensionFor(scroller)?.above ?? 0
  }

  trailing(scroller: Scroller): number {
    return this.extensionFor(scroller)?.below ?? 0
  }

  retainedGridItems(scroller: Scroller): number {
    return this.extensionFor(scroller)?.gridItems ?? 0
  }

  layoutMargin(scroller: Scroller): Margin {
    return { top: -this.leading(scroller), bottom: -this.trailing(scroller) }
  }

  layoutHeight(scroller: Scroller): string {
    const extra = this.leading(scroller) + this.trailing(scroller)
    return extra > 0 ? 'calc(100% + ' + extra + 'vp)' : '100%'
  }

  private releaseWindow(): void {
    const extra = this.extension
    this.extension = undefined
    if (extra && extra.above > 0) {
      // The temporary origin is above the real scroll origin. Restore both
      // in the same layout pass, without replaying a now stale scroll offset.
      try {
        extra.scroller.scrollBy(0, extra.above)
      } catch (_error) {
        // A category change can detach the whole List before completion.
      }
    }
  }

  private prepareOrigins(ui: UIContext, view: CoverViewport, seen: LayoutItem[],
    extra: LayoutExtension, anchor?: GridAnchor): LayoutItem[] {
    const scroller = view.scroller
    if (extra.above <= this.leading(scroller) && extra.below <= this.trailing(scroller)) return seen
    const pivot = anchor?.index ?? 0
    const first = seen.find((item: LayoutItem): boolean => item.index === pivot)
    if (!first) return seen
    // cachedCount is prepared in idle slots. A quick reversal needs both
    // directions now. Recenter in the expanded List and restore the measured
    // work before taking origins. A backward scrollBy alone can miss the tail.
    ui.animateTo({ duration: 0 }, (): void => {
      this.extension = { scroller, above: Math.max(extra.above, this.leading(scroller)),
        below: Math.max(extra.below, this.trailing(scroller)) }
      view.leading = this.leading(scroller)
      if (anchor) {
        try {
          centerWork(view, pivot)
        } catch (_error) {
          // The incoming layout will bind its own controller if detached.
        }
      }
    })
    if (anchor) {
      ui.animateTo({ duration: 0 }, (): void => {
        try {
          const rect = coverRect(view, pivot)
          if (rect.height > 0 && Math.abs(rect.y - first.rect.y) > 0.1) scroller.scrollBy(0, rect.y - first.rect.y)
        } catch (_error) {
          // Keep the original measured range when a category has detached.
        }
      })
    }
    const expanded = visibleItems(ui, view, pivot)
    const current = expanded.find((item: LayoutItem): boolean => item.id === first.id)
    return current && Math.abs(current.rect.y - first.rect.y) < 1 ? expanded : seen
  }

  heldEdge(index: number): number {
    return this.batches[index % this.batches.length]?.edge ?? 0
  }

  reset(): void {
    this.cancelReorder()
    this.endMotion?.()
    this.endMotion = undefined
    this.revision++
    this.releaseWindow()
    this.previous = undefined
    this.sequence = undefined
    this.cardSequence = undefined
    this.batches.forEach((batch: CoverDecodeBatch): void => { batch.edge = 0 })
  }

  private itemAt(scroller: Scroller, index: number | string): LayoutStep | undefined {
    const current = this.sequence
    return current?.scroller === scroller ? current.items.get(index) : undefined
  }

  movingItems(): boolean { return this.sequence?.phase === 'move' }

  transferringCell(key: string): boolean { return this.transferringCells?.has(key) === true }

  item(scroller: Scroller, index: number | string): AttributeModifier<CommonAttribute> {
    const step = this.itemAt(scroller, index)
    return step && step.item !== REST && step.pending ? step.item : REST
  }

  // Repeat paints later slots last. Keep a promoted work above the rows
  // sliding back so it remains visible without altering either trajectory.
  itemZIndex(scroller: Scroller, index: number | string): number {
    return this.itemAt(scroller, index)?.priority ?? 0
  }

  density(scroller: Scroller, index: number, value: string): string {
    const step = this.itemAt(scroller, index)
    return step?.pending && step.density !== undefined ? step.density : value
  }

  private pose(id: string, name: string): LayoutPose {
    const step = this.cardSequence?.cards.get(id)
    return step?.pending ? step.parts.get(name) ?? REST : REST
  }

  part(id: string, name: string): AttributeModifier<CommonAttribute> {
    return this.pose(id, name)
  }

  // Use the very same pending flag and spring as the image, including its
  // stagger delay. A recycled or unmeasured item keeps its normal radius.
  radiusScale(id: string, part: string = 'image'): number {
    return this.pose(id, part).radiusScale()
  }

  movingCard(id: string): boolean {
    return this.cardSequence?.cards.has(id) === true
  }

  // A card crossing layouts or settling at the last column may temporarily
  // extend into the inset. Keep the normal content clip for every other list.
  cardClipMode(scroller: Scroller): ContentClipMode {
    return this.cardSequence?.scroller === scroller ? ContentClipMode.BOUNDARY : ContentClipMode.CONTENT_ONLY
  }

  leavingShadeHeight(id: string): number {
    return this.cardSequence?.cards.get(id)?.shadeHeight ?? 0
  }

  captionOnCover(id: string, target: boolean): boolean {
    const step = this.cardSequence?.cards.get(id)
    return step?.pending ? step.fromCover : target
  }

  background(id: string, color: ResourceColor): ResourceColor {
    if (this.part(id, 'extra') !== ENTER) return color
    // Color.Transparent is transparent black. Interpolating from that value
    // would flash grey on a white card. Keep the current theme's RGB.
    const c = optionalColor(color)
    return c ? ColorMetrics.rgba(c.red, c.green, c.blue, 0).color : Color.Transparent
  }

  private play(ui: UIContext, sequence: LayoutSequence, stagger: boolean): void {
    // One native transaction per start time. A large display never queues
    // more than eleven starts. Do not keep per-work state while scrolling.
    const steps = Array.from(sequence.items.values())
    const last = stagger ? Math.min(steps.length - 1, 10) : 0
    const profile = appMotion()
    const endMotion = beginAppMotion(profile.duration(900) + profile.delay(last * 22))
    this.endMotion = endMotion
    for (let rank = 0; rank <= last; rank++) {
      const options = libraryGridAnimation(profile)
      options.delay = profile.delay(rank * 22)
      if (rank === last) {
        options.onFinish = (): void => {
          endMotion()
          if (this.sequence !== sequence && this.cardSequence !== sequence) return
          const finish = (): void => {
            this.sequence = undefined
            this.cardSequence = undefined
            this.releaseWindow()
          }
          if (this.extensionFor(sequence.scroller)) ui.animateTo({ duration: 0 }, finish)
          else finish()
        }
      }
      ui.animateTo(options, (): void => {
        const limit = rank === last ? steps.length : rank + 1
        for (let i = rank; i < limit; i++) steps[i].pending = false
      })
    }
  }

  private moveItems(ui: UIContext, view: LayoutViewport, before: LayoutItem[], pivot: number,
    reorder: boolean = false): void {
    const origins = new Map<string, LayoutItem>()
    before.forEach((item: LayoutItem): void => { origins.set(item.id, item) })
    const sequence = new LayoutSequence(view.scroller)
    const after = visibleItems(ui, view, pivot)
    const height = view.windowHeight ?? 0
    let movesWholeItems = false
    for (const end of after) {
      const start = origins.get(end.id)
      if (view.previousColumns && height > 0 && (end.rect.y + end.rect.height <= 0 || end.rect.y >= height)) {
        if (!start || start.rect.y + start.rect.height <= 0 || start.rect.y >= height) continue
      }
      if (view.switchCards || !view.listGroup) {
        const edge = outsideWindow(end, height)
        if (edge !== 0 && (!start || outsideWindow(start, height) === edge)) continue
      }
      const step = new LayoutStep()
      if (!start) {
        step.item = usesCardParts(view) ? entryAtEdge(end, before, height) : ENTER
        if (step.item !== ENTER) sequence.cards.set(end.id, step)
      } else if (usesCardParts(view)) {
        cardStep(step, start, end, view.switchCards === true && !start.caption)
        // List-only content fades in on the same spring as the rest of the work.
        if (view.switchCards) step.parts.set('extra', ENTER)
        sequence.cards.set(end.id, step)
      } else if (reorder) {
        // Same presentation. Only the origin changes, never the size of
        // the item, its type, its badges or its hit area.
        const dx = start.rect.x - end.rect.x
        const dy = start.rect.y - end.rect.y
        if (Math.abs(dx) < 0.25 && Math.abs(dy) < 0.25) continue
        if (view.cellIdsAt) {
          // Paired ListItems have their own opaque surfaces. When several
          // advance, an earlier pair must paint above the next pair's new
          // background. Both directions stay above a newly entering cell.
          step.priority = dy > 0 || (dy === 0 && dx > 0) ? view.itemCount - end.index + 1 : 1
        } else if (start.index > end.index) {
          step.priority = 1
        }
        step.item = new LayoutPose(dx, dy)
      } else {
        // The column-width preview contains only an image.
        step.item = new LayoutPose(start.rect.x - end.rect.x, start.rect.y - end.rect.y,
          start.rect.width / end.rect.width)
      }
      if (step.item !== REST) movesWholeItems = true
      sequence.items.set(view.cellIdsAt ? end.id : end.index, step)
    }
    if (sequence.items.size === 0) {
      this.releaseWindow()
      return
    }
    ui.animateTo({ duration: 0 }, (): void => {
      // Matched card parts move inside the item. Don't invalidate the
      // surrounding rows or the list's density measurements in that case.
      if (movesWholeItems) this.sequence = sequence
      if (sequence.cards.size > 0) this.cardSequence = sequence
    })
    this.play(ui, sequence, view.motion === 'staggered')
  }

  cancelReorder(): void {
    this.pendingReorder = undefined
    if (this.sequence?.phase === 'exit') this.sequence = undefined
  }

  // In a V2 monitor the projection and its transforms would be flushed as
  // a single final state. Start the entire layout transaction on the next
  // native frame, before publishing any new slots. Fold a burst of changes
  // into the newest projection, without delaying the underlying store.
  private scheduleReorder(ui: UIContext, next: () => void): void {
    if (this.pendingReorder) {
      this.pendingReorder.publish = next
      return
    }
    const batch: ReorderBatch = { publish: next }
    this.pendingReorder = batch
    const schedule = (): void => {
      if (this.pendingReorder !== batch) return
      ui.postFrameCallback(new LibraryGridFrame((): void => {
        if (this.pendingReorder !== batch) return
        this.pendingReorder = undefined
        batch.publish()
      }))
    }
    // Mid-spring List reports the destination, not the painted position.
    // Let this move finish and present just the newest committed order.
    const settling = this.sequence ? pendingAppMotion() : undefined
    if (settling) settling.then(schedule)
    else schedule()
  }

  // A data publication reuses the same measured origins and springs. Never
  // center, scroll, pre-mount missing works or start an animation on reuse.
  // Once admitted, publish even if measurement fails. An already visible
  // empty history has no origins when its first saved record arrives.
  reorder(ui: UIContext, view: LayoutViewport, first: number, publish: () => number): void {
    if (view.motion === 'off' || this.extension || this.cardSequence || rootScrollRemainingMs() > 0) {
      this.cancelReorder()
      publish()
      return
    }
    this.scheduleReorder(ui, (): void => {
      if (this.extension || this.cardSequence || rootScrollRemainingMs() > 0) publish()
      else this.publishReorder(ui, view, first, publish)
    })
  }

  private publishReorder(ui: UIContext, view: LayoutViewport, first: number, publish: () => number): void {
    const pivot = view.itemCount === 0 ? first : Math.min(Math.max(0, first), view.itemCount - 1)
    let before = visibleItems(ui, view, pivot)
    if (before.length === 0 && view.itemCount !== 0) {
      publish()
      return
    }
    const commit = (): void => {
      // Scrolling can start during the optional exit fade. Sample it here,
      // before the synchronous layout itself can emit onDidScroll even at
      // unchanged offset. That notification must not cancel its own reflow.
      const scrolling = rootScrollRemainingMs() > 0
      // A changed native pair can recreate a visible cell even when its id
      // survives. Only lend the just-painted identities to that layout pass.
      // A later scroll or a newly visible cell must not force a sync decode.
      if (view.cellIdsAt && !scrolling) {
        this.transferringCells = new Set(before.map((item: LayoutItem): string => item.id))
      }
      try {
        ui.animateTo({ duration: 0 }, (): void => { view.itemCount = publish() })
      } finally {
        this.transferringCells = undefined
      }
      if (view.itemCount === 0 || scrolling) return
      this.moveItems(ui, view, before, Math.min(pivot, view.itemCount - 1), true)
    }
    if (!view.removeRetained || before.length === 0) {
      commit()
      return
    }
    const removed = new Set<string>()
    let low = before[0].index
    let high = low
    for (const item of before) {
      removed.add(item.id)
      low = Math.min(low, item.index)
      high = Math.max(high, item.index)
    }
    view.removeRetained(removed, low, high)
    if (removed.size === 0) {
      commit()
      return
    }
    if (view.replaceRange?.(removed)) {
      // ArkUI keeps drawing the outgoing subtree during an opacity
      // transition. Do not restore cells already faded by a prior filter.
      const exit = this.sequence
      if (exit?.phase === 'exit') exit.phase = 'handoff'
      const duration = appMotion().duration(220)
      const finish = beginAppMotion(duration + 100)
      ui.animateTo({ duration, curve: Curve.EaseInOut, onFinish: (): void => {
        if (exit?.phase === 'handoff' && this.sequence === exit) this.sequence = undefined
        finish()
      } }, (): void => { publish() })
      return
    }
    // Repeat can recycle the old slot as soon as the array changes. Fade
    // only departures in place before giving their slots to surviving rows.
    // A second edit replaces the pending publication, including during exit.
    const exit = new LayoutSequence(view.scroller)
    for (const item of before) {
      if (!removed.has(item.id)) continue
      const step = new LayoutStep()
      step.item = ENTER
      exit.items.set(view.cellIdsAt ? item.id : item.index, step)
    }
    // A different row height can expose another slot. An origin that has
    // already faded away must not flash back at its old location.
    before = before.filter((item: LayoutItem): boolean => !removed.has(item.id))
    const batch: ReorderBatch = { publish: commit }
    this.pendingReorder = batch
    exit.phase = 'exit'
    const profile = appMotion()
    ui.animateTo({ duration: profile.duration(90), delay: profile.duration(view.exitDelay?.(removed) ?? 0),
      curve: Curve.EaseOut, onFinish: (): void => {
      if (this.pendingReorder !== batch) return
      this.pendingReorder = undefined
      // An intervening search can hand the exiting cells to the next
      // transaction. Index-based slots must be released before reuse.
      if (!view.cellIdsAt || batch.publish === commit) this.cancelReorder()
      try {
        batch.publish()
      } finally {
        if (this.sequence === exit && exit.phase === 'exit') this.sequence = undefined
      }
    } }, (): void => { this.sequence = exit })
  }

  changeColumns(ui: UIContext, pinch: CoverViewport, oldEdge: number, apply: () => void,
    replaceList: boolean = false): void {
    pinch.leading = this.leading(pinch.scroller)
    let anchor: GridAnchor | undefined
    try {
      anchor = this.anchorAt(pinch)
    } catch (_error) {
      // The category can detach while a gesture is ending. A stale controller
      // must not block the actual width change.
      anchor = undefined
    }
    this.previous = undefined
    this.endMotion?.()
    this.endMotion = undefined
    const revision = ++this.revision
    const pivot = anchor?.index ?? 0
    const stagger = pinch.motion === 'staggered'
    const disabled = pinch.motion === 'off'
    let before = !disabled && (stagger || usesCardParts(pinch)) ? visibleItems(ui, pinch, pivot) : []
    const extra = columnWindow(pinch, before, anchor)
    const moreColumns = (pinch.nextColumns ?? 0) > (pinch.previousColumns ?? 0)
    if (moreColumns && extra) before = this.prepareOrigins(ui, pinch, before, extra, anchor)
    const rows = pinch.previousDensity !== undefined && before.length > 0
    const options: AnimateParam = disabled || (before.length > 0 && !rows) ? { duration: 0 } : libraryGridAnimation(appMotion())
    const sequence = rows ? new LayoutSequence(pinch.scroller) : undefined
    if (sequence !== undefined) {
      // Let HDS measure each row as its cover changes size. Stretching a
      // whole list row would also stretch the text and the touch targets.
      before.forEach((entry: LayoutItem): void => {
        const step = new LayoutStep()
        step.density = pinch.previousDensity
        sequence.items.set(entry.index, step)
      })
    }
    if (!disabled && before.length === 0) {
      this.endMotion = beginAppMotion(appMotion().duration(900))
      options.onFinish = this.endMotion
    }
    ui.animateTo(options, (): void => {
      this.sequence = sequence
      this.cardSequence = undefined
      // The decode bound participates in the image key. Keep existing images
      // during relayout, then admit new resolutions independently of motion.
      this.batches.forEach((batch: CoverDecodeBatch): void => {
        if (batch.edge === 0) batch.edge = oldEdge
      })
      apply()
      if (!pinch.listGroup && usesCardParts(pinch) && before.length > 0) {
        // Grid can draw preloaded rows without moving the scrolling viewport
        // or its pagination boundary. Keep the old works through this layout.
        this.extension = { scroller: pinch.scroller, above: 0, below: 0, gridItems: before.length }
      } else this.extension = moreColumns ? undefined : extra
      pinch.leading = this.leading(pinch.scroller)
      if (anchor !== undefined && !replaceList) {
        // Fewer columns can otherwise put the target outside the virtual
        // window, where getItemRectInGroup would return an empty rectangle.
        try {
          centerWork(pinch, anchor.index)
        } catch (_error) {
          anchor = undefined
        }
      }
    })
    // Switching between the shelf Grid and List mounts a different native
    // List on this controller. Only its own group can reveal the old work.
    if (replaceList && anchor !== undefined) {
      const index = anchor.index
      ui.animateTo(options, (): void => {
        try {
          if (pinch.comicIdAt(index) === anchor?.comicId) centerWork(pinch, index)
        } catch (_error) {
          anchor = undefined
        }
      })
    }
    const target = anchor
    if (target !== undefined) {
      // Read the new layout synchronously, before the centered frame can
      // appear. Let List clamp the correction at either end of the shelf.
      ui.animateTo(options, (): void => {
        try {
          const rect = coverRect(pinch, target.index)
          if (rect.height <= 0 || pinch.comicIdAt(target.index) !== target.comicId) return
          const dy = rect.y + target.fraction * rect.height - pinch.y
          if (Math.abs(dy) > 0.25) target.scroller.scrollBy(0, dy)
          target.top = rect.y - dy
          this.previous = target
        } catch (_error) {
          // No longer attached. Keep the List's own fall-back offset.
          this.previous = undefined
        }
      })
    }
    if (sequence !== undefined) this.play(ui, sequence, true)
    else if (before.length > 0) this.moveItems(ui, pinch, before, pivot)
    if (oldEdge > 0 || this.batches.some((batch: CoverDecodeBatch): boolean => batch.edge !== 0)) {
      this.releaseBatches(ui, revision)
    }
  }

  /** @throws If the List has detached, the caller falls back to native relayout. */
  private anchorAt(pinch: CoverViewport): GridAnchor | undefined {
    const scroller = pinch.scroller
    if (scroller.currentOffset().yOffset + (pinch.leading ?? 0) <= 0.25) return undefined
    // Reversing a pinch can put another column under the same fingers.
    // Reuse the work only while its identity and vertical position still match.
    const previous = this.previous
    if (previous !== undefined && previous.scroller === scroller && Math.abs(previous.x - pinch.x) < pinch.gap &&
      pinch.comicIdAt(previous.index) === previous.comicId) {
      const rect = coverRect(pinch, previous.index)
      if (Math.abs(rect.y - previous.top) < 1 && pinch.y >= rect.y && pinch.y < rect.y + rect.height) {
        previous.fraction = (pinch.y - rect.y) / rect.height
        previous.x = pinch.x
        return previous
      }
    }
    // A pinch between columns is common on even-column grids.
    for (const x of [pinch.x, Math.max(0, pinch.x - pinch.gap), pinch.x + pinch.gap]) {
      const index = pinch.listGroup === undefined ? scroller.getItemIndex(x, pinch.y) :
        (scroller as ListScroller).getVisibleListContentInfo(x, pinch.y + (pinch.leading ?? 0)).itemIndexInGroup
      if (index === undefined || index < 0 || index >= pinch.itemCount) continue
      const comicId = pinch.comicIdAt(index)
      if (comicId === undefined) continue
      const rect = coverRect(pinch, index)
      if (pinch.y >= rect.y && pinch.y < rect.y + rect.height) {
        return { scroller, index, comicId, x: pinch.x, top: rect.y, fraction: (pinch.y - rect.y) / rect.height }
      }
    }
    return undefined
  }

  private releaseBatches(ui: UIContext, revision: number): void {
    let next = 0
    let lastFrame = -1
    const release = (timestamp: number): void => {
      if (revision !== this.revision) return
      if (timestamp !== lastFrame) {
        this.batches[next++].edge = 0
        lastFrame = timestamp
      }
      if (next < this.batches.length) ui.postFrameCallback(new LibraryGridFrame(release))
    }
    ui.postFrameCallback(new LibraryGridFrame(release))
  }
}
