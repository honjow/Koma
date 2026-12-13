import { curves } from '@kit.ArkUI'
import { appMotion } from './AppMotion'
import { beginAppMotion } from './RootScrollActivity'

class TabPose implements AttributeModifier<CommonAttribute> {
  private readonly direction: number

  constructor(direction: number) { this.direction = direction }

  applyNormalAttribute(node: CommonAttribute): void {
    const scale = this.direction === 0 ? 1 : 0.988
    node.translate({ x: this.direction * 14 })
    node.scale({ x: scale, y: scale })
    node.opacity(this.direction === 0 ? 1 : 0.01)
  }
}

const REST = new TabPose(0)
const LEFT = new TabPose(-1)
const RIGHT = new TabPose(1)
const TAB_CURVE = curves.cubicBezierCurve(0.18, 0.94, 0.26, 1)

// Leave HDS in charge of selection, the floating bar and the scrollers.
// Animate only the incoming content, never a second copy of a page.
@ObservedV2
export class RootTabMotion {
  @Trace private target: number = -1
  private direction: TabPose = REST
  private release?: () => void

  pose(tab: number): AttributeModifier<CommonAttribute> {
    return this.target === tab ? this.direction : REST
  }

  switchTo(ui: UIContext, from: number, to: number): void {
    if (from === to) return
    this.release?.()
    const duration = appMotion().duration(235)
    this.release = beginAppMotion(duration + 80)
    this.direction = to > from ? RIGHT : LEFT
    ui.animateToImmediately({ duration: 0 }, (): void => { this.target = to })
    ui.animateTo({ duration, curve: TAB_CURVE, onFinish: this.release }, (): void => { this.target = -1 })
  }
}
