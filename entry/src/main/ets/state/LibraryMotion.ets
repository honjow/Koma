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

  update(ui: UIContext | undefined, ms: number, visible: () => boolean, publish: () => void,
    finish?: () => void): void {
    const id = ++this.revision
    const animate = (): boolean => visible() && connectLibraryCoverLayout().layoutMotion !== 'off'
    if (!ui || !animate()) { publish(); finish?.(); return }
    ui.postFrameCallback(new LibraryGridFrame((): void => {
      if (id !== this.revision) return
      if (!animate()) { publish(); finish?.(); return }
      const duration = appMotion().duration(ms)
      const end = beginAppMotion(duration + 100)
      ui.animateTo({ duration, curve: Curve.EaseInOut, onFinish: (): void => {
        end()
        if (id === this.revision) finish?.()
      } }, publish)
    }))
  }
}

@ObservedV2
export class SelectionControls {
  @Trace visible: boolean = false
  private readonly motion = new LibraryContentMotion()
  private leaving?: Set<string>

  checked(id: string, selected: Set<string>): boolean {
    return this.visible && (this.leaving ?? selected).has(id)
  }

  show(enabled: boolean, selected: Set<string>, ui?: UIContext): void {
    // Input exits immediately. Keep the old set only until the transaction
    // removes the marks, so a checked row never flashes unchecked on exit.
    this.leaving = !enabled && this.visible ? selected : undefined
    this.motion.update(ui, 200, (): boolean => this.visible !== enabled, (): void => {
      this.visible = enabled
      this.leaving = undefined
    })
  }
}
