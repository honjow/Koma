import { common } from '@kit.AbilityKit'
import { sourceBrowseLayoutRecords } from './MigratedPreferenceRecords'

export type SourceBrowseLayout = 'grid' | 'list'

/** Device-local display preferences keyed by source identity. Backup and sync leave this store local. */
export class SourceBrowseLayoutPreferences {
  private context: common.Context
  constructor(context: common.Context) { this.context = context }

  /** @throws 布局偏好读取失败时交由浏览页保留默认布局。 */
  load(sourceId: string, previousId?: string): SourceBrowseLayout {
    const records = sourceBrowseLayoutRecords.prepared(this.context.filesDir)
    const stored = records?.get(sourceId) ?? (previousId ? records?.get(previousId) : undefined)
    return stored === '"list"' ? 'list' : 'grid'
  }

  /** @throws 布局偏好读取或保存失败时交由界面操作流程处理。 */
  async save(sourceId: string, layout: SourceBrowseLayout): Promise<void> {
    const records = await sourceBrowseLayoutRecords.prepare(this.context)
    const current = records.get(sourceId) === '"list"' ? 'list' : 'grid'
    if (layout !== current || records.get(sourceId) === undefined) records.put(sourceId, JSON.stringify(layout))
  }
}
