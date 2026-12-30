import type { BusinessError } from '@kit.BasicServicesKit'

// Secrets never enter the persistent restore checkpoint. Register the inverse
// before each mutation, including the one that can fail after publishing.
export class BackupUndo {
  private actions: Array<() => Promise<void>> = []

  private cleanup: Array<() => Promise<void>> = []

  // Rewrap provider errors at the boundary. Preserve only a numeric system
  // code, never its message, stack, cause, alias or request.
  assetFailure(reason: string, error: Error): Error {
    const failure = new Error(reason) as BusinessError
    const code = (error as BusinessError)?.code
    if (Number.isSafeInteger(code) && code > 0 && code <= 2147483647) failure.code = code
    return failure
  }

  afterCommit(action: () => Promise<void>): void { this.cleanup.push(action) }

  async finish(): Promise<void> {
    this.actions = []
    for (const action of this.cleanup) await action()
    this.cleanup = []
  }

  add(action: () => Promise<void>): void { this.actions.push(action) }

  async rollback(): Promise<boolean> {
    let ok = true
    for (const action of this.actions.reverse()) {
      try { await action() } catch (_) { ok = false }
    }
    this.actions = []
    this.cleanup = []
    return ok
  }
}
