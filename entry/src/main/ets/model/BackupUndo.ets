// Secrets never enter the persistent restore checkpoint. Register the inverse
// before each mutation, including the one that can fail after publishing.
export class BackupUndo {
  private actions: Array<() => Promise<void>> = []

  private cleanup: Array<() => Promise<void>> = []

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
