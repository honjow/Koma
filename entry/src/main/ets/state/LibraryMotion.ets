import { UIContext } from '@kit.ArkUI'
import { appMotion } from './AppMotion'
import { connectLibraryCoverLayout } from './LibraryCoverLayoutState'
import { LibraryGridFrame } from './LibraryGridMotion'
import { beginAppMotion } from './RootScrollActivity'

// Start outside the current monitor or HDS navigation update. Otherwise
// layout may jump directly to the target, or a system menu inherits the
// row animation and fades from the default blue. Only the last update wins.
export class LibraryContentMotion {
  private revision = 0

  cancel(): void { this.revision++ }

  update(ui: UIContext | undefined, ms: number, visible: () => boolean, publish: () => void): void {
    const id = ++this.revision
    const animate = (): boolean => visible() && connectLibraryCoverLayout().layoutMotion !== 'off'
    if (!ui || !animate()) { publish(); return }
    ui.postFrameCallback(new LibraryGridFrame((): void => {
      if (id !== this.revision) return
      if (!animate()) { publish(); return }
      const duration = appMotion().duration(ms)
      ui.animateTo({ duration, curve: Curve.EaseInOut, onFinish: beginAppMotion(duration + 100) }, publish)
    }))
  }
}
