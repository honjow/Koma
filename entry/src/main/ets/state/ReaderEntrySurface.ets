export interface ReadButtonBounds {
  artworkId: string
  tint: ResourceColor
  left: number
  bottom: number
  width: number
  height: number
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
