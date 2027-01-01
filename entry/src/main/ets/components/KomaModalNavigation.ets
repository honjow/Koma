import { appMotion } from '../state/AppMotion'
import { connectLibraryCoverLayout } from '../state/LibraryCoverLayoutState'
import { FrameCallback } from '@kit.ArkUI'
import { HdsNavigation } from '@kit.UIDesignKit'
import { KomaModalScaffold } from './KomaModalScaffold'

interface ModalNavigationMotion {
  from: NavPathInfo
  to: NavPathInfo
  pushing: boolean
}

class ModalNavigationLayoutFrame extends FrameCallback {
  private readonly onLayout: () => void

  constructor(onLayout: () => void) {
    super()
    this.onLayout = onLayout
  }

  onIdle(): void {
    this.onLayout()
  }
}

// Settings and source details share the native stack and adjacent-page motion.
// Each destination keeps its own controls and scroll state for the round trip.
@ObservedV2
export class KomaModalNavigation {
  @Trace stack: NavPathStack = new NavPathStack()
  @Trace private top?: NavPathInfo = undefined
  @Trace private motion?: ModalNavigationMotion = undefined
  @Trace private progress: number = 1

  private followAppMotion: boolean = false

  open(home: NavPathInfo, followAppMotion: boolean = false): void {
    this.followAppMotion = followAppMotion
    const stack = new NavPathStack()
    stack.setInterception({
      interception: (from: NavPathInfo | NavBar, to: NavPathInfo | NavBar, _stack: NavPathStack,
        operation: NavigationOperation, animated: boolean): void => {
        if (from === 'navBar' || to === 'navBar' || !animated || (followAppMotion && connectLibraryCoverLayout().layoutMotion === 'off')) {
          this.top = to === 'navBar' ? undefined : to
          this.motion = undefined
          return
        }
        // Establish the new page's start before Navigation creates it.
        this.progress = 0
        this.motion = { from, to, pushing: operation === NavigationOperation.PUSH }
      },
    })
    this.stack = stack
    this.top = home
    stack.pushPath(home, false)
  }

  reset(): void {
    this.stack = new NavPathStack()
    this.top = undefined
    this.motion = undefined
  }

  consumeNestedBack(): boolean {
    // A queued Back during the child transition belongs to that navigation,
    // even if the native stack already reports the root as its top.
    if (this.motion !== undefined) return true
    if (this.stack.size() < 2) return false
    this.stack.pop()
    return true
  }

  offset(name: string, param?: Object): string {
    const motion = this.motion
    if (motion !== undefined) {
      const direction: number = motion.pushing ? 1 : -1
      if (motion.from.name === name && motion.from.param === param) {
        return `${-direction * this.progress * 100}%`
      }
      if (motion.to.name === name && motion.to.param === param) {
        return `${direction * (1 - this.progress) * 100}%`
      }
    }
    // Keep covered destinations offscreen, including the first frame of a pop.
    return this.top?.name === name && this.top.param === param ? '0%' : '-100%'
  }

  transition(ui: UIContext, from: NavContentInfo, to: NavContentInfo): NavigationAnimatedTransition | undefined {
    if (from.index < 0 || to.index < 0) return undefined
    const motion = this.motion
    if (motion === undefined) return undefined
    return {
      transition: (proxy: NavigationTransitionProxy): void => {
        ui.postFrameCallback(new ModalNavigationLayoutFrame((): void => {
          if (this.motion !== motion) {
            proxy.finishTransition()
            return
          }
          ui.animateTo({ duration: this.followAppMotion ? appMotion().duration(300) : 300, curve: Curve.FastOutSlowIn,
            onFinish: (): void => { proxy.finishTransition() } },
            (): void => { this.progress = 1 })
        }))
      },
      onTransitionEnd: (): void => {
        if (this.motion === motion) {
          const paths = this.stack.getAllPathName()
          const top = paths.length - 1
          this.top = top < 0 ? undefined : { name: paths[top], param: this.stack.getParamByIndex(top) }
          this.motion = undefined
        }
      },
    }
  }
}

@ComponentV2
export struct KomaModalNavigationScaffold {
  @Require @Param navigation: KomaModalNavigation
  // The caller wraps its builder so `this` remains the owning page.
  @BuilderParam destination: (name: string, param: Object) => void

  build() {
    KomaModalScaffold({ contentOwnsNavigation: true }) {
      Column() {
        HdsNavigation(this.navigation.stack) {}
          .hideNavBar(true)
          .navDestination(this.destination)
          .customNavContentTransition((from: NavContentInfo, to: NavContentInfo): NavigationAnimatedTransition | undefined =>
            this.navigation.transition(this.getUIContext(), from, to))
          .mode(NavigationMode.Stack)
          .expandSafeArea([], [])
          .width('100%')
          .height('100%')
      }
      .width('100%')
      .height('100%')
    }
  }
}
