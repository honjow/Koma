import { UIContext } from '@kit.ArkUI'
import { connectLayoutSafeArea } from './LayoutSafeAreaState'

export interface ReadButtonBounds {
  artworkId: string
  tint: ResourceColor
  left: number
  bottom: number
  width: number
  height: number
  radius?: number | BorderRadiuses
  // The artwork is an opaque face, not ink on a translucent button.
  fillsFrame?: boolean
}

// The owning page supplies the live source again on return. HDS may
// have moved or collapsed the MiniBar while the reader was in front.
@ObservedV2
export class ReaderEntrySurface {
  readButtonBounds?: () => ReadButtonBounds | undefined
  @Trace readerBackdropScale: number = 1
  @Trace readerBackdropBrightness: number = 1
  @Trace readButtonInTransition: boolean = false
}

export type ReaderCardBounds = () => ReadButtonBounds | undefined

// One tap owns one resolver. A replacement record in the same slot, or the
// same work on a different navigation stack, cannot take over the return.
@ObservedV2
export class ReaderCardEntry extends ReaderEntrySurface {
  readonly owner?: Object

  constructor(measure: ReaderCardBounds, owner?: Object) {
    super()
    this.readButtonBounds = measure
    this.owner = owner
  }
}

// Swiper and List keep neighbours alive outside the viewport. Use the
// rendered window position, including their transforms, on both legs.
export function readerCardBounds(ui: UIContext, artworkId: string, radius?: number | BorderRadiuses, top: number = 0,
  bottomInset: number = 0): ReadButtonBounds | undefined {
  try {
    const node = ui.getFrameNodeById(artworkId)
    if (!node) return undefined
    const origin = node.getPositionToWindowWithTransform()
    const size = node.getMeasuredSize()
    const viewport = connectLayoutSafeArea().windowSizeVp
    const width = ui.px2vp(size.width)
    const height = ui.px2vp(size.height)
    const bottom = viewport.height - origin.y - height
    if (!(width > 0 && height > 0 && origin.x >= 0 && origin.x + width <= viewport.width + 1 &&
      origin.y >= top - 1 && bottom >= bottomInset - 1)) return undefined
    return { artworkId, tint: Color.Transparent, width, height, left: origin.x, bottom, radius }
  } catch (_error) {
    // A virtual record can be recycled between resolving its ID and layout.
    return undefined
  }
}
