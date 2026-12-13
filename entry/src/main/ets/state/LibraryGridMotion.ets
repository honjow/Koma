import { ColorMetrics, curves, FrameCallback } from '@kit.ArkUI'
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

export interface CoverViewport {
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
  x: number
  y: number
  gap: number
  comicIdAt: (index: number) => string | undefined
}

function libraryGridAnimation(): AnimateParam {
  return { curve: curves.springMotion(0.50, 0.84) }
}

// These are differences between two ArkUI layouts, in vp. Never infer a
// destination from a requested width, row number, inset or display size.
class LayoutPose implements AttributeModifier<CommonAttribute> {
  offset?: Position
  depth?: number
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
    if (this.depth !== undefined) node.zIndex(this.depth)
    if (this.offset) node.offset(this.offset)
    node.translate({ x: this.x, y: this.y })
    node.scale({ x: this.scale, y: this.scaleY, centerX: 0, centerY: 0 })
    node.opacity(this.alpha)
  }
}

const REST = new LayoutPose()
const STRAIGHT = new LayoutPose()
STRAIGHT.offset = { x: 0, y: 0 }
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
  @Trace turnFrame?: TurnFrame
  corner?: LayoutTurn
  @Trace following: boolean = false
  followTag?: LayoutPose
  foreground: LayoutPose = REST
  item: LayoutPose = REST
  parts: Map<string, LayoutPose> = new Map()
  density?: string
  fromCover: boolean = false
  shadeHeight: number = 0
}

@ObservedV2
class LayoutSequence {
  @Trace showDetails: boolean = false
  scroller: Scroller
  items: Map<number, LayoutStep> = new Map()
  cards: Map<string, LayoutStep> = new Map()

  constructor(scroller: Scroller) { this.scroller = scroller }
}

function readParts(ui: UIContext, id: string, parts: Map<string, LayoutBox>, names: string[]): void {
  for (const part of names) {
    const node = ui.getFrameNodeById(id + ':' + part)
    if (!node) continue
    const size = node.getMeasuredSize()
    if (size.width <= 0 || size.height <= 0) continue
    const origin = node.getPositionToWindow()
    parts.set(part, { x: origin.x, y: origin.y, width: ui.px2vp(size.width), height: ui.px2vp(size.height) })
  }
}

// Both kinds of shelf and source grids keep text, the native badge and
// buttons at their own sizes. Only the settings preview has bare images.
function usesCardParts(view: CoverViewport): boolean {
  return view.previousDensity === undefined && (view.caption !== undefined || view.switchCards !== undefined)
}

// A native virtual list reports an empty rect outside its layout window.
// Walk out from the anchor, never from the start of a large collection.
function visibleItems(ui: UIContext, view: CoverViewport, pivot: number): LayoutItem[] {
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
        const id = view.comicIdAt(i)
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

// Stay in the measured grid column while moving into the list row. Only
// then pass the text round the cover. Without this separation long names
// cross their neighbours and titles in the last column run off the edge.
class TurnFrame {
  item: LayoutPose = REST
  parts: Map<string, LayoutPose> = new Map()
}

class LayoutTurn {
  column: number = 0
  displacement: number = 0
  intoList: boolean = false
  aligned: TurnFrame = new TurnFrame()
  corner: TurnFrame = new TurnFrame()
}

function captionCorner(from: LayoutItem, to: LayoutItem, depth: number): LayoutTurn | undefined {
  if (from.caption?.onCover || to.caption?.onCover) return undefined
  const a = from.parts.get('cover')
  const b = to.parts.get('cover')
  const start = from.parts.get('title')
  const end = to.parts.get('title')
  if (!a || !b || !start || !end) return undefined
  const intoList = start.y >= a.y + a.height && end.x >= b.x + b.width
  if (!intoList && !(start.x >= a.x + a.width && end.y >= b.y + b.height)) return undefined
  const grid = intoList ? a : b
  const list = intoList ? b : a
  const title = intoList ? start : end
  const gridItem = intoList ? from : to
  const turn = new LayoutTurn()
  turn.column = grid.x
  turn.displacement = Math.abs(list.y - grid.y)
  turn.intoList = intoList
  // Never push the text to the right of both measured starting positions.
  const edge = Math.max(Math.min(grid.x, list.x), title.x - list.width)
  const image = new LayoutPose(0, 0, list.width / b.width, 1, list.height / b.height)
  for (const frame of [turn.aligned, turn.corner]) {
    const align = frame === turn.aligned
    const x = (align ? grid.x : edge) - b.x
    const y = list.y - b.y
    frame.item = new LayoutPose(x, y)
    frame.item.depth = depth
    frame.parts.set('image', image)
    to.parts.forEach((target: LayoutBox, part: string): void => {
      const origin = from.parts.get(part)
      if (!origin) {
        frame.parts.set(part, ENTER)
      } else if (part === 'action') {
        frame.parts.set(part, new LayoutPose((origin.x - target.x) / 2 - x, (origin.y - target.y) / 2 - y))
      } else if (part !== 'cover') {
        const original = gridItem.parts.get(part)
        if (!original) return
        frame.parts.set(part, new LayoutPose(b.x + (align ? original.x - grid.x : list.width) - target.x,
          b.y + list.height + original.y - title.y - target.y))
      }
    })
  }
  return turn
}

function turnOrder(a: LayoutStep, b: LayoutStep): number {
  const first = a.corner
  const second = b.corner
  if (!first || !second) return first ? -1 : (second ? 1 : 0)
  // Clear the edge of each column before its neighbour moves through it.
  // On return the opposite edge has to make space first.
  const order = first.column - second.column || second.displacement - first.displacement
  return first.intoList ? order : -order
}

function tagStart(step: LayoutStep, dx: number, dy: number, intoCover: boolean): LayoutPose {
  // The regular pill sits below both lines. Slide clear of the text before
  // climbing the cover. On return, descend before sliding into the text column.
  const initial = new LayoutPose(intoCover ? dx : 0, intoCover ? 0 : dy)
  const hold = new LayoutPose()
  hold.offset = { x: intoCover ? 0 : dx, y: intoCover ? dy : 0 }
  initial.offset = hold.offset
  step.followTag = hold
  return initial
}

function cardStep(step: LayoutStep, from: LayoutItem, to: LayoutItem): void {
  // Move the badge with its cover, but resize only the image. Scaling the
  // entire surface makes a bookmark more than twice as large on the first
  // frame of a switch to a list. Text can rewrap at its target width.
  const cover = to.parts.get('cover')
  const source = from.parts.get('cover')
  // Grid changes the entire branch under an existing GridItem. Keep both
  // the outgoing and incoming branch on the old row for the first frame.
  // The item's translation is shared. Never scale that parent.
  const moveRow = !from.caption && step.foreground !== REST
  const rowX = moveRow ? from.rect.x - to.rect.x : 0
  const rowY = moveRow ? from.rect.y - to.rect.y : 0
  if (moveRow) {
    step.item = new LayoutPose(rowX, rowY)
    step.item.depth = step.foreground.depth
  }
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
      if (part === 'categories' && start.y >= source.y + source.height) {
        step.parts.set(part, tagStart(step, dx, dy, true))
      } else if (part === 'scrim') {
        step.parts.set(part, new LayoutPose(dx, dy, start.width / end.width, 1, start.height / end.height))
      } else step.parts.set(part, new LayoutPose(dx, dy, scale))
    } else if (part === 'categories' && step.fromCover && cover && end.y >= cover.y + cover.height) {
      step.parts.set(part, tagStart(step, start.x - end.x, start.y - end.y, false))
    } else {
      step.parts.set(part, new LayoutPose(start.x - end.x - rowX, start.y - end.y - rowY, scale))
    }
  })
}

/** @throws The caller discards the anchor if the viewport has detached. */
function coverRect(view: CoverViewport, index: number): RectResult {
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
    this.revision++
    this.releaseWindow()
    this.previous = undefined
    this.sequence = undefined
    this.cardSequence = undefined
    this.batches.forEach((batch: CoverDecodeBatch): void => { batch.edge = 0 })
  }

  private itemAt(scroller: Scroller, index: number): LayoutStep | undefined {
    const current = this.sequence
    return current?.scroller === scroller ? current.items.get(index) : undefined
  }

  item(scroller: Scroller, index: number): AttributeModifier<CommonAttribute> {
    const step = this.itemAt(scroller, index)
    if (!step) return REST
    if (step.turnFrame) return step.turnFrame.item
    return step.item !== REST && step.pending ? step.item : step.foreground
  }

  density(scroller: Scroller, index: number, value: string): string {
    const step = this.itemAt(scroller, index)
    return step?.pending && step.density !== undefined ? step.density : value
  }

  part(id: string, name: string): AttributeModifier<CommonAttribute> {
    const active = this.cardSequence
    if (!active) return REST
    const step = active.cards.get(id)
    if (name === 'extra') return step && !active.showDetails ? ENTER : REST
    if (step?.pending) return step.parts.get(name) ?? REST
    if (name === 'categories' && step?.followTag) return step.following ? STRAIGHT : step.followTag
    if (step?.turnFrame) return step.turnFrame.parts.get(name) ?? REST
    return REST
  }

  movingCard(id: string): boolean {
    return this.cardSequence?.cards.has(id) === true
  }

  leavingShadeHeight(id: string): number {
    return this.cardSequence?.cards.get(id)?.shadeHeight ?? 0
  }

  captionOnCover(id: string, target: boolean): boolean {
    const step = this.cardSequence?.cards.get(id)
    return step?.pending ? step.fromCover : target
  }

  background(id: string, color: ResourceColor): ResourceColor {
    const active = this.cardSequence
    if (!active || active.showDetails || !active.cards.has(id)) return color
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
    const styleSwitch = sequence.cards.size > 0 && !sequence.showDetails
    const turning = styleSwitch && steps.some((s: LayoutStep): boolean => s.corner !== undefined)
    if (turning && stagger) steps.sort(turnOrder)
    if (styleSwitch) {
      // Keep adjacent HDS card backgrounds out of the way while the covers
      // and titles cross rows. Fields unique to the list come in with them.
      const delay = turning ? 254 + last * 22 : 145 + last * 11
      ui.animateTo({ delay, duration: turning ? 145 : 160 }, (): void => { sequence.showDetails = true })
    }
    for (let rank = 0; rank <= last; rank++) {
      const options = libraryGridAnimation()
      options.delay = rank * 22
      if (rank === last) {
        options.onFinish = (): void => {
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
      const limit = rank === last ? steps.length : rank + 1
      if (turning) {
        const move = (phase: number): void => {
          for (let i = rank; i < limit; i++) {
            const step = steps[i]
            step.pending = false
            const turn = step.corner
            if (!turn) continue
            step.turnFrame = phase === 0 ? undefined : ((phase === 1) === turn.intoList ? turn.aligned : turn.corner)
          }
        }
        ui.keyframeAnimateTo({ delay: options.delay, onFinish: options.onFinish }, [
          { duration: 164, curve: Curve.EaseInOut, event: (): void => move(1) },
          { duration: 66, curve: Curve.Linear, event: (): void => move(2) },
          { duration: 177, curve: Curve.EaseOut, event: (): void => move(0) },
        ])
        continue
      }
      ui.animateTo(options, (): void => {
        for (let i = rank; i < limit; i++) steps[i].pending = false
      })
      if (!styleSwitch) continue
      const group = steps.slice(rank, limit)
      const tags = group.filter((s: LayoutStep): boolean => s.followTag !== undefined)
      if (tags.length > 0) {
        ui.animateTo({ delay: rank * 22 + (tags[0].fromCover ? 185 : 115), duration: 235, curve: Curve.EaseOut },
          (): void => { tags.forEach((s: LayoutStep): void => { s.following = true }) })
      }
    }
  }

  private moveItems(ui: UIContext, view: CoverViewport, before: LayoutItem[], pivot: number): void {
    const origins = new Map<string, LayoutItem>()
    before.forEach((item: LayoutItem): void => { origins.set(item.id, item) })
    const sequence = new LayoutSequence(view.scroller)
    sequence.showDetails = !view.switchCards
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
        step.item = ENTER
      } else if (usesCardParts(view)) {
        if (view.switchCards) {
          // An earlier title must not disappear under a later poster as
          // the two rows cross. Drop this ordering with the last spring.
          const foreground = new LayoutPose()
          foreground.depth = after.length - sequence.items.size
          step.foreground = foreground
          step.corner = captionCorner(start, end, foreground.depth)
          movesWholeItems = true
        }
        cardStep(step, start, end)
        sequence.cards.set(end.id, step)
      } else {
        // The column-width preview contains only an image.
        step.item = new LayoutPose(start.rect.x - end.rect.x, start.rect.y - end.rect.y,
          start.rect.width / end.rect.width)
      }
      if (step.item !== REST) movesWholeItems = true
      sequence.items.set(end.index, step)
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
    const revision = ++this.revision
    const pivot = anchor?.index ?? 0
    const stagger = pinch.motion === 'staggered'
    const disabled = pinch.motion === 'off'
    let before = !disabled && (stagger || usesCardParts(pinch)) ? visibleItems(ui, pinch, pivot) : []
    const extra = columnWindow(pinch, before, anchor)
    const moreColumns = (pinch.nextColumns ?? 0) > (pinch.previousColumns ?? 0)
    if (moreColumns && extra) before = this.prepareOrigins(ui, pinch, before, extra, anchor)
    const rows = pinch.previousDensity !== undefined && before.length > 0
    const options: AnimateParam = disabled || (before.length > 0 && !rows) ? { duration: 0 } : libraryGridAnimation()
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
