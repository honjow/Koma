import { common } from '@kit.AbilityKit'
import { relationalStore } from '@kit.ArkData'
import { taskpool, util } from '@kit.ArkTS'
import { deviceInfo } from '@kit.BasicServicesKit'
import { footprintMarketName } from '../deviceSync/DeviceSyncData'
import { signalDeviceSyncChange } from '../deviceSync/DeviceSyncSignals'
import { BackupRestoreActivity } from './BackupRestoreActivity'
import { openUserDataDatabase, openUserDataSnapshotDatabase } from './UserDataDatabase'
import { writeUserRecords } from './UserKeyedRecords'
import { putFootprint } from './FootprintScope'
import { deleteFootprints, FootprintDevice, FootprintModel, footprintModels, readFootprintDevice, footprintKeys, footprintSources, publicFootprintWork,
  footprintWeekPeak, readFootprintPage, recentlyBrowsed } from './FootprintRows'
import { footprintParent, FootprintEvent, FootprintPage, FootprintSource, FootprintWork } from './FootprintTimeline'

export interface FootprintSnapshot {
  device: FootprintDevice
  models: FootprintModel[]
  sources: FootprintSource[]
  weekPeak: number
  page: FootprintPage
}

/** @throws 建立的随机标识只属于本机足迹，与硬件、账号和 WebDAV 登录信息无关。 */
function ensureDevice(store: relationalStore.RdbStore): FootprintDevice {
  const device = readFootprintDevice(store)
  if (device.origin === '') {
    device.origin = util.generateRandomUUID(true)
    store.executeSync('INSERT INTO footprint_device (id, origin, paused) VALUES (1, ?, 0)', [device.origin])
  }
  return device
}

/** @throws 只读快照失败时不能以空列表替换上一批。 */
@Concurrent
async function loadTimeline(context: common.UIAbilityContext, before: number, first: boolean,
  source?: string): Promise<FootprintSnapshot> {
  const store = await openUserDataSnapshotDatabase(context)
  try {
    const device = readFootprintDevice(store)
    return { device, models: first ? footprintModels(store, device.origin) : [], sources: first ? footprintSources(store) : [],
      weekPeak: first && source !== undefined ? footprintWeekPeak(store, Date.now()) : 0,
      page: readFootprintPage(store, before, source, first) }
  } finally {
    await store.close()
  }
}

/** @throws 确认前取完整可见事件键，排除刚好在确认期间到达的新事件。 */
@Concurrent
async function keysForRemoval(context: common.UIAbilityContext, source?: string): Promise<string[]> {
  const store = await openUserDataSnapshotDatabase(context)
  try {
    return footprintKeys(store, source)
  } finally {
    await store.close()
  }
}

export const FOOTPRINT_LATEST: number = 8640000000000000

export class FootprintStore {
  private readonly context: common.UIAbilityContext

  constructor(context: common.UIAbilityContext) {
    this.context = context
  }

  /** @throws 首屏和下一页均显示真实的读取失败，保留重试。 */
  async load(source?: string, before: number = FOOTPRINT_LATEST): Promise<FootprintSnapshot> {
    await openUserDataDatabase(this.context)
    return taskpool.execute(loadTimeline, this.context, before, before === FOOTPRINT_LATEST, source) as Promise<FootprintSnapshot>
  }

  async setPaused(paused: boolean): Promise<void> {
    await BackupRestoreActivity.runWrite(async (): Promise<void> => {
      const store = await openUserDataDatabase(this.context)
      writeUserRecords(store, (): void => {
        ensureDevice(store)
        store.executeSync('UPDATE footprint_device SET paused = ? WHERE id = 1', [paused ? 1 : 0])
      })
    })
  }

  // Suppress only duplicate detail points. A new visit still owns its own
  // reading intervals, even when it started from an old timeline card.
  async record(work: FootprintWork, visitId: string, start: number, end: number, chapter: string): Promise<void> {
    if (!work.comicId || !work.title.trim() || start <= 0 || end < start) return
    await BackupRestoreActivity.runWrite(async (): Promise<void> => {
      const store = await openUserDataDatabase(this.context)
      let published = false
      writeUserRecords(store, (): void => {
        const device = ensureDevice(store)
        const parent = footprintParent(work)
        if (device.paused || !publicFootprintWork(store, work.comicId) || (parent && !publicFootprintWork(store, parent))) return
        if (start === end && recentlyBrowsed(store, device.origin, work.comicId, start)) return
        const type = deviceInfo.deviceType
        // HarmonyOS reports PCs as 2in1. The public model is a label only,
        // never the identity used to join or de-duplicate visits.
        const form = type === '2in1' || type === 'pc' ? 'pc' : type === 'phone' || type === 'tablet' ? type : 'other'
        const marketName = footprintMarketName(deviceInfo.marketName)
        // Store the two sides of midnight separately. Each day can then be
        // loaded, merged or removed without borrowing minutes from its neighbour.
        let from = start
        do {
          const midnight = new Date(from)
          midnight.setHours(24, 0, 0, 0)
          const until = Math.min(end, midnight.getTime())
          const event: FootprintEvent = { id: util.generateRandomUUID(true), visitId, origin: device.origin,
            form, marketName, comicId: work.comicId,
            sourceId: work.sourceId, mangaId: work.mangaId, title: work.title, sourceName: work.sourceName,
            coverUri: work.coverUri, chapter: end > start ? chapter : '', startedAt: from, endedAt: until }
          if (putFootprint(store, event)) published = true
          from = until
        } while (from < end)
      })
      if (published) signalDeviceSyncChange('footprints')
    })
  }

  /** @throws 不完整的删除范围不进入确认。 */
  async keys(source?: string): Promise<string[]> {
    return taskpool.execute(keysForRemoval, this.context, source) as Promise<string[]>
  }

  async remove(ids: string[]): Promise<void> {
    if (ids.length === 0) return
    await BackupRestoreActivity.runWrite(async (): Promise<void> => {
      const store = await openUserDataDatabase(this.context)
      writeUserRecords(store, (): void => { deleteFootprints(store, ids, true) })
      signalDeviceSyncChange('footprints')
    })
  }
}
