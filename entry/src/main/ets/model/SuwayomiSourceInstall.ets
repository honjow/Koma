import { SuwayomiClient } from '../remote/SuwayomiClient'
import { SuwayomiExtension, SuwayomiExtensionStore, SuwayomiManga, SUWAYOMI_LOCAL_SOURCE_ID,
  sameSuwayomiStore } from '../remote/SuwayomiModels'
import { IndexedExtension } from '../remote/SuwayomiExtensionIndex'
import { extensionListAddress, readExtensionIndex } from '../remote/SuwayomiExtensionIndexRequest'
import { applyServerPackages, pendingServerPackages, ServerPackageNames, verifyServerPackages } from './SuwayomiExtensions'

interface StoreSnapshot {
  expires: number
  entries: Promise<IndexedExtension[]>
}
interface StoreCatalog {
  store: SuwayomiExtensionStore
  entries: IndexedExtension[]
}

// A single index covers the entire shelf. Share reads, including an in-flight
// one, only within the authenticated connection. Don't retain failed reads.
const indices = new WeakMap<SuwayomiClient, Map<string, StoreSnapshot>>()

async function catalogFor(client: SuwayomiClient, store: SuwayomiExtensionStore, fresh: boolean): Promise<StoreCatalog> {
  let cache = indices.get(client)
  if (!cache) {
    cache = new Map<string, StoreSnapshot>()
    indices.set(client, cache)
  }
  const key = JSON.stringify([store.indexUrl, extensionListAddress(store), !!store.extensionListUrl])
  const now = Date.now()
  const cached = cache.get(key)
  if (!fresh && cached && now < cached.expires) return { store, entries: await cached.entries }
  cache.forEach((row: StoreSnapshot, id: string): void => { if (now >= row.expires) cache?.delete(id) })
  let snapshot: StoreSnapshot | undefined
  try {
    snapshot = { expires: now + 300000, entries: readExtensionIndex(store) }
    cache.set(key, snapshot)
    return { store, entries: await snapshot.entries }
  } catch (error) {
    if (snapshot && cache.get(key) === snapshot) cache.delete(key)
    throw error as Error
  }
}

export function unavailableSuwayomiSource(manga?: SuwayomiManga): string {
  // An omitted field on a shelf card isn't evidence of an absent source.
  const id = manga?.sourceId
  return manga?.source === null && id && id !== SUWAYOMI_LOCAL_SOURCE_ID && /^-?[1-9]\d{0,18}$/.test(id) ? id : ''
}

export interface SuwayomiInstallOffer {
  item: SuwayomiExtension
  catalog: SuwayomiExtension[]
}

export function matchSuwayomiExtension(id: string, stores: StoreCatalog[],
  catalog: SuwayomiExtension[]): SuwayomiExtension | undefined {
  if (!id || id === SUWAYOMI_LOCAL_SOURCE_ID) return undefined
  let match: SuwayomiExtension | undefined
  for (const store of stores) {
    for (const row of store.entries) {
      if (!row.sources.includes(id)) continue
      // Two repositories can publish the same id. Never guess by language,
      // title, package prefix, list order or a shared repository host.
      if (match || !row.pkg || !row.code) return undefined
      const offers = catalog.filter((offer: SuwayomiExtension): boolean => offer.pkgName === row.pkg)
      const item = offers[0]
      if (offers.length !== 1 || !item.storeIndexUrl || !sameSuwayomiStore(store.store.indexUrl, item.storeIndexUrl) ||
        item.versionCodeLong !== row.code || item.isInstalled !== false || item.isObsolete !== false) return undefined
      match = item
    }
  }
  return match
}

export type SourceInstallResult = 'ready' | 'manage' | 'cancelled' | 'failed'

export class SuwayomiSourceInstall {
  readonly client: SuwayomiClient
  readonly mangaId: number
  readonly sourceId: string
  private lookup?: Promise<SuwayomiInstallOffer | undefined>
  private unmatched: boolean = false

  constructor(client: SuwayomiClient, mangaId: number, sourceId: string) {
    this.client = client
    this.mangaId = mangaId
    this.sourceId = sourceId
  }

  // Entry can prepare the confirmation. It must never fetchExtensions
  // (a server mutation), apply a package or replay a pending operation.
  prepare(): Promise<SuwayomiInstallOffer | undefined> {
    if (!this.lookup) {
      // Share a lookup or a positive match. After an offline or ambiguous
      // visit, only another reading gesture checks for a changed Web store.
      this.lookup = this.resolve(this.unmatched).catch((): undefined => undefined).then((offer) => {
        this.unmatched = !offer
        if (!offer) this.lookup = undefined
        return offer
      })
    }
    return this.lookup
  }

  private async resolve(fresh: boolean = false): Promise<SuwayomiInstallOffer | undefined> {
    const stores = await this.client.extensionIndices()
    if (!stores.length) return undefined
    const catalogs = await Promise.all(stores.map((store: SuwayomiExtensionStore): Promise<StoreCatalog> =>
      catalogFor(this.client, store, fresh)))
    // Web can uninstall an extension behind an "installed" row in memory.
    // A verified missing source is a reason to query the live server list.
    const packages = await this.client.extensions(false, true)
    const item = matchSuwayomiExtension(this.sourceId, catalogs, packages)
    return item ? { item, catalog: packages } : undefined
  }

  // Re-read the association before confirmation and immediately before a
  // write. The work can be migrated or repaired by Web while the dialog is up.
  async sourceState(): Promise<'ready' | 'missing' | 'changed'> {
    const current = await this.client.manga(this.mangaId)
    if (current.sourceId !== this.sourceId) return 'changed'
    if (current.source?.id === this.sourceId) return 'ready'
    return unavailableSuwayomiSource(current) === this.sourceId ? 'missing' : 'changed'
  }

  canVerify(item: SuwayomiExtension): boolean {
    const pending = pendingServerPackages(this.client)
    if (!pending || pending.action !== 'install' || pending.offers.length !== 1) return false
    const prior = pending.offers[0]
    return prior.pkgName === item.pkgName && prior.versionCodeLong === item.versionCodeLong &&
      prior.storeIndexUrl === item.storeIndexUrl
  }

  async install(offer: SuwayomiInstallOffer, names: ServerPackageNames,
    current: () => boolean): Promise<SourceInstallResult> {
    const state = await this.sourceState()
    if (!current()) return 'cancelled'
    if (state !== 'missing') return state === 'ready' ? 'ready' : 'manage'
    // Do not consume a different work's pending batch or silently discard
    // its partial failures. The manager owns that receipt and its retry UI.
    const pending = pendingServerPackages(this.client)
    if (pending && !this.canVerify(offer.item)) return 'manage'
    if (!pending) {
      // A repository may have gained another package for this source
      // while confirmation was open. Recheck both sides without caches.
      const latest = await this.resolve(true)
      if (!current()) return 'cancelled'
      if (!latest || latest.item.pkgName !== offer.item.pkgName ||
        latest.item.storeIndexUrl !== offer.item.storeIndexUrl ||
        latest.item.versionCodeLong !== offer.item.versionCodeLong) {
        this.lookup = undefined
        return await this.sourceState() === 'ready' ? 'ready' : 'manage'
      }
      const beforeWrite = await this.sourceState()
      if (!current()) return 'cancelled'
      if (beforeWrite !== 'missing') return beforeWrite === 'ready' ? 'ready' : 'manage'
    }
    const result = pending ? await verifyServerPackages(this.client) :
      await applyServerPackages(this.client, [offer.item], 'install', current, () => {}, names)
    if (!current()) return 'cancelled'
    if (result.failed.length) {
      this.lookup = undefined
      return 'failed'
    }
    return await this.sourceState() === 'ready' ? 'ready' : 'manage'
  }
}
