import { common } from '@kit.AbilityKit'
import { LibraryCoverLayoutState, connectLibraryCoverLayout } from '../state/LibraryCoverLayoutState'
import { LibraryFilterStore, LibraryFilterPreferenceChanges, LibraryFilterPreferences, LibraryServerSourceFilter } from './LibraryFilterStore'
import { LibraryCategoryDisplayStrategy, LibraryStore } from './LibraryStore'
import { sourceBrowseLayoutRecords, readBrowseFields, writeBrowseFields } from './MigratedPreferenceRecords'
import { OfflineDownloadStatus } from './OfflineDownloadStore'
import type { ServerReadBatch } from './PrivateLibraryFeedback'

export interface ShelfSourceChoice {
  filter: LibraryServerSourceFilter
  title: string
}

export interface ShelfPreferences {
  loadSync(): LibraryFilterPreferences
  load(): Promise<LibraryFilterPreferences>
  update(changes: LibraryFilterPreferenceChanges): Promise<LibraryFilterPreferences>
}

// Only remember per-book differences actually sent in this picker session.
// The mixed check has no single boolean value to replay after a lost reply.
export interface ShelfCategoryEdits {
  rememberChange(comicId: string, category: string, previous: boolean): void
  mixedRestorations(comicId: string): Map<string, boolean>
}

// The shelf owns rendering, navigation and selection. Only these data operations
// are delegated. A host never receives the phone's LibraryPersistenceService.
export interface HostedShelf {
  readonly progress: string
  cancelBatch(): void
  filters: HostedShelfPreferences
  downloads: Map<string, OfflineDownloadStatus>
  updateTimes: Map<string, number>
  sourceIds: Map<string, string>
  sourceChoices: ShelfSourceChoice[]
  editCategories(ids: string[], added: string[], removed: string[], edits?: ShelfCategoryEdits): Promise<void>
  remove(ids: string[]): Promise<number>
  markRead(ids: string[], read: boolean, batch: ServerReadBatch): Promise<number>
  canDownload(id: string): boolean
  download(ids: string[], unread: boolean): Promise<number>
}

// Only explicit UI preferences go into the existing, account-keyed browse
// records. Never persist titles, memberships, reading positions or credentials.
export class HostedShelfPreferences implements ShelfPreferences {
  readonly layout: LibraryCoverLayoutState = new LibraryCoverLayoutState()
  private readonly context: common.UIAbilityContext
  private readonly key: string
  private readonly previousKey: string
  private lastCommitted?: LibraryFilterPreferences

  constructor(context: common.UIAbilityContext, serverId: string) {
    this.context = context
    this.key = 'shelf:' + serverId + '/'
    this.previousKey = 'private-library:' + serverId
  }

  /** @throws 交给书架的首帧恢复或刷新流程，保留已显示的布局。 */
  private snapshot(base: LibraryFilterPreferences): LibraryFilterPreferences {
    const entries = sourceBrowseLayoutRecords.prepared(this.context.filesDir)?.entries()
    const own = readBrowseFields<LibraryFilterPreferenceChanges>(entries, this.key + 'display/')
    const legacy = entries?.get(this.previousKey)
    this.layout.gridColumnWidth = own.gridColumnWidth ?? connectLibraryCoverLayout().gridColumnWidth
    this.layout.gridSpacing = own.gridSpacing ?? base.gridSpacing
    this.layout.layoutMotion = base.layoutMotion
    return {
      sortBy: own.sortBy ?? base.sortBy, sortDirection: own.sortDirection ?? base.sortDirection,
      sortConfigured: own.sortBy !== undefined || base.sortConfigured,
      layoutMode: own.layoutMode ?? base.layoutMode,
      viewMode: own.viewMode ?? (legacy === '"grid"' ? 'grid' : legacy === '"list"' ? 'list' : base.viewMode),
      listDensity: own.listDensity ?? base.listDensity, gridSpacing: this.layout.gridSpacing,
      layoutMotion: base.layoutMotion, showBadges: base.showBadges, showChapterCount: base.showChapterCount,
      randomReadingMode: base.randomReadingMode,
      showContinueReadingCard: base.showContinueReadingCard, showUncategorized: base.showUncategorized,
      independentPrivateShelf: false, category: own.category ?? 'all', source: own.source ?? 'all',
      readState: own.readState ?? 'all', availability: own.availability ?? 'all',
      metadataStatus: own.metadataStatus ?? 'all',
    }
  }

  /** @throws Before the first completed read let LibraryPage recover asynchronously. */
  loadSync(): LibraryFilterPreferences {
    // A warm visit starts a background refresh before LibraryPage mounts. Its
    // queued load temporarily forbids loadSync(). Never substitute defaults
    // for the known density, uncategorized visibility or appearance.
    if (this.lastCommitted) return this.snapshot(this.lastCommitted)
    this.lastCommitted = new LibraryFilterStore(this.context).loadSync()
    return this.snapshot(this.lastCommitted)
  }

  /** @throws 存储异常时由页面保留原有书架。 */
  async load(): Promise<LibraryFilterPreferences> {
    await sourceBrowseLayoutRecords.prepare(this.context)
    this.lastCommitted = await new LibraryFilterStore(this.context).load()
    return this.snapshot(this.lastCommitted)
  }

  /** @throws 由书架偏好保存流程读回上次配置并提示失败。 */
  async update(changes: LibraryFilterPreferenceChanges): Promise<LibraryFilterPreferences> {
    const records = await sourceBrowseLayoutRecords.prepare(this.context)
    writeBrowseFields(records, this.key + 'display/', changes)
    return this.loadSync()
  }

  /** @throws 分类排序读取失败时保留上一份完整书架。 */
  restoreOrders(store: LibraryStore): void {
    const entries = sourceBrowseLayoutRecords.prepared(this.context.filesDir)?.entries()
    const prefix = this.key + 'order/'
    const groups = new Map<string, Map<string, string>>()
    entries?.forEach((value: string, key: string): void => {
      if (!key.startsWith(prefix)) return
      const id = key.slice(prefix.length, key.lastIndexOf('/'))
      const rows = groups.get(id) ?? new Map<string, string>()
      rows.set(key, value)
      groups.set(id, rows)
    })
    const orders: LibraryCategoryDisplayStrategy[] = []
    groups.forEach((rows: Map<string, string>, id: string): void => {
      const order = readBrowseFields<LibraryCategoryDisplayStrategy>(rows, prefix + id + '/')
      if (order.categoryId === id) orders.push(order)
    })
    if (orders.length) store.replaceCategoryDisplayStrategies(orders)
  }

  /** @throws Preserve the old category order if the preference cannot be saved. */
  saveOrder(store: LibraryStore, strategy: LibraryCategoryDisplayStrategy): void {
    const previous = store.listCategoryDisplayStrategies()
    store.setCategoryDisplayStrategy(strategy)
    try {
      const records = sourceBrowseLayoutRecords.prepared(this.context.filesDir)
      if (!records) throw new Error('host_layout_unavailable')
      writeBrowseFields(records, this.key + 'order/' + strategy.categoryId + '/', strategy,
        ['sortDirection', 'followsDefaultSort'])
    } catch (error) {
      store.replaceCategoryDisplayStrategies(previous)
      throw error as Error
    }
  }
}
