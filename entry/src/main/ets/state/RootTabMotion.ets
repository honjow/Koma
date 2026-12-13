import { AttributeUpdater, curves } from '@kit.ArkUI'
import { appMotion } from './AppMotion'
import { beginAppMotion } from './RootScrollActivity'

// Observing the pose on TabContent also reruns tabBar(), destroying the
// native icon twice per switch. Bind one updater to each content node and
// leave selection, badges and symbol feedback in the existing tab builder.
class TabPose extends AttributeUpdater<TabContentAttribute> {
  private direction: number = 0

  move(direction: number): void {
    this.direction = direction
    const node = this.attribute
    if (node !== undefined) this.applyPose(node)
  }

  initializeModifier(node: TabContentAttribute): void {
    this.applyPose(node)
  }

  private applyPose(node: TabContentAttribute): void {
    const scale = this.direction === 0 ? 1 : 0.988
    node.translate({ x: this.direction * 14 })
    node.scale({ x: scale, y: scale })
    node.opacity(this.direction === 0 ? 1 : 0.01)
  }
}

const TAB_CURVE = curves.cubicBezierCurve(0.18, 0.94, 0.26, 1)

// Leave HDS in charge of selection, the floating bar and the scrollers.
// Animate only the incoming content, never a second copy of a page.
export class RootTabMotion {
  private readonly poses = new Map<number, TabPose>()
  private release?: () => void

  pose(tab: number): TabPose {
    let pose = this.poses.get(tab)
    if (pose === undefined) {
      pose = new TabPose()
      this.poses.set(tab, pose)
    }
    return pose
  }

  switchTo(ui: UIContext, from: number, to: number): void {
    if (from === to) return
    this.release?.()
    const duration = appMotion().duration(235)
    this.release = beginAppMotion(duration + 80)
    const incoming = this.pose(to)
    ui.animateToImmediately({ duration: 0 }, (): void => { incoming.move(to > from ? 1 : -1) })
    ui.animateTo({ duration, curve: TAB_CURVE, onFinish: this.release }, (): void => { incoming.move(0) })
  }
}
