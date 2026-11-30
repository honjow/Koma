export type SourcePackageBatchAction = 'install' | 'update' | 'enable' | 'disable' | 'delete'

export interface SourcePackageBatchFailure {
  id: string
  name: string
  reason: string
}

export interface SourcePackageBatchResult {
  action: SourcePackageBatchAction
  succeeded: number
  skipped: number
  failures: SourcePackageBatchFailure[]
  refreshFailed: boolean
}

// The operation and its receipt outlive the settings route. Selection remains
// route-local so the next visit cannot reuse a hidden destructive selection.
@ObservedV2
export class SourcePackageBatchState {
  @Trace action: SourcePackageBatchAction | undefined = undefined
  @Trace total: number = 0
  @Trace completed: number = 0
  @Trace result: SourcePackageBatchResult | undefined = undefined
}

const sourcePackageBatch = new SourcePackageBatchState()

export function connectSourcePackageBatch(): SourcePackageBatchState {
  return sourcePackageBatch
}
