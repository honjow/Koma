import { appMotion } from '../state/AppMotion'
import { connectLibraryCoverLayout } from '../state/LibraryCoverLayoutState'
import { LibraryGridFrame } from '../state/LibraryGridMotion'
import { beginAppMotion } from '../state/RootScrollActivity'

interface ResumeLabel {
  text: string
  size: number
  color: ResourceColor
  lines?: number
  weight?: FontWeight
}

// Replace only the text that changed. The cover and its native slot stay mounted.
@Builder
export function resumeLabel($$: ResumeLabel) {
  ForEach([$$.text], (label: string) => {
    Text(label).fontSize($$.size).fontColor($$.color).fontWeight($$.weight ?? FontWeight.Normal)
      .maxLines($$.lines ?? 1).textOverflow({ overflow: TextOverflow.Ellipsis })
      .transition(TransitionEffect.OPACITY)
  }, (label: string): string => label)
}

export class ResumeCardMotion {
  private revision = 0

  cancel(): void { this.revision++ }

  // A monitor runs inside the current update. Start the transaction on the
  // next frame, unless a covering route or a privacy change needs it now.
  update(ui: UIContext, ms: number, visible: () => boolean, publish: () => void): void {
    const id = ++this.revision
    const animate = (): boolean => visible() && connectLibraryCoverLayout().layoutMotion !== 'off'
    if (!animate()) { publish(); return }
    ui.postFrameCallback(new LibraryGridFrame((): void => {
      if (id !== this.revision) return
      if (!animate()) { publish(); return }
      const duration = appMotion().duration(ms)
      ui.animateTo({ duration, curve: Curve.EaseInOut, onFinish: beginAppMotion(duration + 100) }, publish)
    }))
  }
}
