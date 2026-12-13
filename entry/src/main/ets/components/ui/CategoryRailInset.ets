import { UIContext } from '@kit.ArkUI'

// Only used before HDS has laid out the back button. Keep the most recent
// measurement if the native title temporarily detaches during a transition.
export const INITIAL_CATEGORY_RAIL_INSET = 64

export function categoryRailInset(ui: UIContext, titleId: string, backId: string, gap: number,
  previous: number): number {
  const bar = ui.getFrameNodeById(titleId)
  const back = ui.getFrameNodeById(backId)
  if (!bar || !back) return previous
  // HDS adjusts the leading margin with the container. Positions are window
  // vp, whereas the measured button width is in physical pixels.
  const left = back.getPositionToWindow().x - bar.getPositionToWindow().x
  const width = ui.px2vp(back.getMeasuredSize().width)
  return left >= 0 && width > 0 ? left + width + gap : previous
}
