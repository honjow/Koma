import { appMotion } from './AppMotion'
import { LibraryGridFrame } from './LibraryGridMotion'
import { beginAppMotion } from './RootScrollActivity'

interface ResultCard {
  key: string
  kind: string
}

// Stage only the leading results in a newly published dataset. Recycled
// Repeat nodes, scrolling, pagination prefetch and cover completions never
// initiate motion. Concurrent source replies share the next native frame.
@ObservedV2
export class ResultEntrance {
  private previous: Set<string> = new Set()
  private revision: number = 0
  @Trace private pending?: Set<string>

  grid(ui: UIContext, rows: ResultCard[], visible: boolean): void {
    const keys: string[] = []
    for (const row of rows) {
      if (row.kind === 'manga') keys.push(row.key)
      if (keys.length === 18) break
    }
    this.publish(ui, keys, visible)
  }

  publish(ui: UIContext, keys: string[], visible: boolean): void {
    const old = this.previous
    this.previous = new Set(keys)
    if (!visible || keys.length === 0) {
      this.pending = undefined
      return
    }
    const added = keys.filter((key: string): boolean => !old.has(key))
    if (!added.length) return
    const scheduled = this.pending !== undefined
    const batch = this.pending ?? new Set<string>()
    for (const key of added) batch.add(key)
    if (scheduled) return
    this.pending = batch
    const revision = ++this.revision
    ui.postFrameCallback(new LibraryGridFrame((): void => {
      if (!this.pending || this.revision !== revision) return
      const duration = appMotion().duration(215)
      ui.animateTo({ duration, curve: Curve.EaseOut, onFinish: beginAppMotion(duration + 80) },
        (): void => { this.pending = undefined })
    }))
  }

  entering(key: string): boolean { return this.pending?.has(key) === true }
}
