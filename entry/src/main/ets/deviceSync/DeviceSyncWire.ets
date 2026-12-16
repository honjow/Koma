import { util } from '@kit.ArkTS'
import { createSha256, digestHex, sha256Hex } from '../Sha256'
import { checkedSyncFact, isSyncReplica, SyncFact } from './DeviceSyncFacts'

export const SYNC_WIRE_VERSION = 2
export const SYNC_MAX_OBJECT_BYTES = 1024 * 1024
export const SYNC_MAX_ROUND_BYTES = 64 * SYNC_MAX_OBJECT_BYTES
// Two changed reading keys can land in different leaves. Split only
// above twice the 128 KiB target so the extra object can pay for itself.
const SYNC_READING_SHARD_TARGET_BYTES = 128 * 1024
export const SYNC_READING_HOT_SHARD_BYTES = 2 * SYNC_READING_SHARD_TARGET_BYTES
export const SYNC_COLLECTION = 'koma-device-sync-v2'
const SYNC_FINGERPRINT_CHUNK_CHARS = 64 * 1024

export interface SyncShardRef {
  bucket: string
  epoch: number
  hash: string
  bytes: number
  slot?: string
  immutable?: string
}

export interface SyncDatasetRef {
  id: string
  schema: number
  shards: SyncShardRef[]
}

export interface SyncLegacyMigration {
  frontier: string[]
  legacyHash?: string
}

export interface SyncManifest {
  format: 'KOMA_DEVICE_SYNC'
  schema: number
  minWriter: number
  space: string
  revision: number
  epoch: number
  maintenance: boolean
  datasets: SyncDatasetRef[]
  previous: SyncDatasetRef[]
  // Unselected/unknown groups retain every concurrent branch without reading their data.
  alternatives?: SyncDatasetRef[]
  legacyMigration?: SyncLegacyMigration
}

export interface SyncObject {
  ref: SyncShardRef
  body: string
  dataset?: string
}

export function copySyncManifest(value: SyncManifest, space: string = value.space): SyncManifest {
  return { format: value.format, schema: value.schema, minWriter: value.minWriter, space,
    revision: value.revision, epoch: value.epoch, maintenance: value.maintenance, datasets: value.datasets,
    previous: value.previous, alternatives: value.alternatives, legacyMigration: value.legacyMigration }
}

export interface SyncDataset {
  ref: SyncDatasetRef
  objects: SyncObject[]
}

export function syncUtf8(text: string): Uint8Array {
  // TextEncoder.encodeInto('') can return undefined on HarmonyOS. Only a
  // genuinely empty string is a valid empty payload, never mask encoding failures.
  return text === '' ? new Uint8Array(0) : new util.TextEncoder().encodeInto(text)
}

export function syncDigest(text: string): string {
  return syncDigestBytes(syncUtf8(text))
}

/** Preserve the existing length-prefixed stream. Batch small rows to reduce
 * encoder and native hash calls, with memory bounded by the largest row.
 * @throws 摘要计算失败时向同步版本检查传播。 */
export function syncRowsDigest<T>(rows: T[]): string {
  const digest = createSha256()
  const encoder = new util.TextEncoder()
  let chunk = `${rows.length}:`
  for (const row of rows) {
    const text = JSON.stringify(row)
    const framed = `${text.length}:` + text
    if (chunk.length + framed.length > SYNC_FINGERPRINT_CHUNK_CHARS && chunk.length > 0) {
      digest.updateSync({ data: encoder.encodeInto(chunk) })
      chunk = ''
    }
    chunk += framed
  }
  if (chunk.length > 0) digest.updateSync({ data: encoder.encodeInto(chunk) })
  return digestHex(digest.digestSync().data)
}

export function syncDigestBytes(bytes: Uint8Array): string {
  try {
    return sha256Hex(bytes)
  } catch (error) {
    console.warn('[DeviceSync] payload_digest_failed')
    throw error as Error
  }
}

function validNumber(value: number, min: number, max: number): boolean {
  return Number.isSafeInteger(value) && value >= min && value <= max
}

export function isSyncDigest(value: string): boolean {
  return typeof value === 'string' && /^[0-9a-f]{64}$/.test(value)
}

export function strongSyncTag(tag: string): boolean {
  return typeof tag === 'string' && /^"[\x21\x23-\x7e]+"$/.test(tag)
}

export function syncShardPath(ref: SyncShardRef): string {
  return `object-${ref.epoch}-${ref.hash}.json`
}

export function newSyncManifest(space: string): SyncManifest {
  if (!isSyncReplica(space)) throw new Error('sync_invalid_space')
  return { format: 'KOMA_DEVICE_SYNC', schema: 2, minWriter: SYNC_WIRE_VERSION, space, revision: 0,
    epoch: 1, maintenance: false, datasets: [], previous: [] }
}

export function checkedSyncDatasets(datasets: SyncDatasetRef[], epoch: number): void {
  if (!Array.isArray(datasets) || datasets.length > 128) throw new Error('sync_invalid_datasets')
  const ids = new Set<string>()
  datasets.forEach((dataset: SyncDatasetRef): void => {
    if (!dataset || typeof dataset.id !== 'string' || !/^[a-z0-9-]{1,64}$/.test(dataset.id) ||
      !validNumber(dataset.schema, 1, Number.MAX_SAFE_INTEGER) || ids.has(dataset.id) ||
      !Array.isArray(dataset.shards) || dataset.shards.length > 16384) throw new Error('sync_invalid_dataset')
    ids.add(dataset.id)
    const buckets = new Set<string>()
    dataset.shards.forEach((ref: SyncShardRef): void => {
      if (!ref || typeof ref.bucket !== 'string' || !/^(?:0[0-9a-f]|[1-3][0-9a-f]|g-[0-7])(?:-[0-9a-f]{1,64})?$/.test(ref.bucket) ||
        !validNumber(ref.epoch, 1, epoch) || !isSyncDigest(ref.hash) ||
        !validNumber(ref.bytes, 1, SYNC_MAX_OBJECT_BYTES) || buckets.has(ref.bucket) ||
        (ref.bucket.startsWith('g-') ? ref.slot !== 'a' && ref.slot !== 'b' : ref.slot !== undefined) ||
        (ref.immutable !== undefined && (!isSyncReplica(ref.immutable) || ref.slot === undefined))) {
        throw new Error('sync_invalid_shard_reference')
      }
      buckets.add(ref.bucket)
    })
  })
}

export function decodeSyncManifest(body: string): SyncManifest {
  let manifest: SyncManifest
  try {
    manifest = JSON.parse(body) as SyncManifest
  } catch (_error) {
    throw new Error('sync_invalid_manifest')
  }
  if (!manifest || manifest.format !== 'KOMA_DEVICE_SYNC') throw new Error('sync_invalid_manifest')
  if ((manifest.schema !== 1 && manifest.schema !== 2) || manifest.minWriter > SYNC_WIRE_VERSION) throw new Error('sync_update_required')
  if (!isSyncReplica(manifest.space) || !validNumber(manifest.revision, 1, Number.MAX_SAFE_INTEGER) ||
    !validNumber(manifest.epoch, 1, manifest.revision) || !validNumber(manifest.minWriter, 1, SYNC_WIRE_VERSION) ||
    typeof manifest.maintenance !== 'boolean') {
    throw new Error('sync_invalid_manifest')
  }
  checkedSyncDatasets(manifest.datasets, manifest.epoch)
  checkedSyncDatasets(manifest.previous, manifest.epoch)
  if (manifest.alternatives !== undefined) {
    if (manifest.schema !== 2 || !Array.isArray(manifest.alternatives) || manifest.alternatives.length > 512) {
      throw new Error('sync_invalid_datasets')
    }
    manifest.alternatives.forEach((ref: SyncDatasetRef): void => { checkedSyncDatasets([ref], manifest.epoch) })
  }
  const migration = manifest.legacyMigration
  if (migration !== undefined && (!migration || !Array.isArray(migration.frontier) ||
    migration.frontier.some((path: string): boolean => typeof path !== 'string' || path.length > 240) ||
    (migration.legacyHash !== undefined && !isSyncDigest(migration.legacyHash)))) throw new Error('sync_invalid_manifest')
  return manifest
}

export function syncDatasetBranches(manifest: SyncManifest | undefined, id: string): SyncDatasetRef[] {
  return (manifest?.datasets ?? []).concat(manifest?.alternatives ?? [])
    .filter((ref: SyncDatasetRef): boolean => ref.id === id)
}

export function syncDatasetBytes(ref: SyncDatasetRef): number {
  return ref.shards.reduce((size: number, shard: SyncShardRef): number => size + shard.bytes, 0)
}

function compareKey(a: SyncFact, b: SyncFact): number {
  return a.key === b.key ? 0 : a.key < b.key ? -1 : 1
}

/** Deterministic first-level bucket shared by the full sync and per-work reads. */
export function syncRootBucket(key: string): string {
  return (parseInt(syncDigest(key).substring(0, 2), 16) & 63).toString(16).padStart(2, '0')
}

/** Keep small datasets together. Reading and catalog data are larger and change independently. */
export function sharedSyncRootBucket(dataset: string, key: string): string {
  const count = dataset === 'shelf-catalog-records' ? 8 : dataset === 'reading-records' ? 4 : 1
  return 'g-' + (count === 1 ? '0' : (parseInt(syncDigest(key).charAt(0), 16) % count).toString(16))
}

/** The leaf for an existing key includes any subdivisions below its shared root. */
export function sharedSyncShardContains(dataset: string, ref: SyncShardRef, key: string,
  bucketKey: (key: string) => string): boolean {
  const root = sharedSyncRootBucket(dataset, bucketKey(key))
  return ref.bucket === root || (ref.bucket.startsWith(root + '-') &&
    syncDigest(key).startsWith(ref.bucket.substring(root.length + 1)))
}

function shardBody(id: string, facts: SyncFact[]): string {
  return JSON.stringify({ dataset: id, schema: 1, facts })
}

interface WireShard {
  dataset: string
  schema: number
  facts: SyncFact[]
}

function hasSharedChildren(sorted: string[], bucket: string, root: boolean): boolean {
  const prefix = root ? bucket + '-' : bucket
  let left = 0
  let right = sorted.length
  while (left < right) {
    const middle = Math.floor((left + right) / 2)
    if (sorted[middle] < prefix || sorted[middle] === bucket) left = middle + 1
    else right = middle
  }
  return sorted[left]?.startsWith(prefix) === true
}

function splitBucket(id: string, root: string, prefix: string, facts: SyncFact[], epoch: number,
  old: Map<string, SyncShardRef>, sortedOldBuckets: string[], result: SyncDataset, hotBucket?: string): void {
  const body = shardBody(id, facts)
  const encoded = syncUtf8(body)
  const bytes = encoded.byteLength
  const bucket = prefix.length === 0 ? root : `${root}-${prefix}`
  const shared = root.startsWith('g-')
  let hot = false
  if (shared && bucket === hotBucket && bytes > SYNC_READING_HOT_SHARD_BYTES && prefix.length < 64 && facts.length > 1) {
    const first = syncDigest(facts[0].key).charAt(prefix.length)
    hot = facts.some((fact: SyncFact): boolean => syncDigest(fact.key).charAt(prefix.length) !== first)
  }
  if (!hot && bytes <= SYNC_MAX_OBJECT_BYTES && (!shared || !hasSharedChildren(sortedOldBuckets, bucket, prefix.length === 0))) {
    const hash = syncDigestBytes(encoded)
    const cached = old.get(bucket)
    if (cached !== undefined && cached.hash === hash && cached.bytes === bytes &&
      (!shared || cached.immutable !== undefined)) {
      result.ref.shards.push(cached)
    } else {
      const ref: SyncShardRef = { bucket, epoch, hash, bytes }
      if (shared) {
        ref.slot = 'a'
        // A retried write gets a new object path, even if an earlier attempt
        // uploaded identical bytes that have already entered collection.
        ref.immutable = util.generateRandomUUID()
      }
      result.ref.shards.push(ref)
      result.objects.push(shared ? { ref, body, dataset: id } : { ref, body })
    }
    return
  }
  if (prefix.length >= 64 || (facts.length === 1 && bytes > SYNC_MAX_OBJECT_BYTES)) throw new Error('sync_record_too_large')
  const children = new Map<string, SyncFact[]>()
  facts.forEach((fact: SyncFact): void => {
    const next = syncDigest(fact.key).charAt(prefix.length)
    const bucket = children.get(next)
    if (bucket === undefined) children.set(next, [fact])
    else bucket.push(fact)
  })
  // Each discretionary split publishes at most one extra level. Keep the
  // normal object limit and reuse the published subdivisions in later rounds.
  Array.from(children.keys()).sort().forEach((next: string): void => {
    splitBucket(id, root, prefix + next, children.get(next) ?? [], epoch, old, sortedOldBuckets, result, hotBucket)
  })
}

export function buildSyncDataset(id: string, facts: SyncFact[], epoch: number, previous: SyncDatasetRef | undefined,
  bucketKey: (key: string) => string, shared: boolean = false, hotBucket?: string): SyncDataset {
  const roots = new Map<string, SyncFact[]>()
  const rootByKey = new Map<string, string>()
  const old = new Map<string, SyncShardRef>()
  previous?.shards.forEach((shard: SyncShardRef): void => { old.set(shard.bucket, shard) })
  // Shared roots keep their existing subdivision. Look up descendants
  // without scanning or copying every old shard at each node.
  const sortedOldBuckets = shared ? Array.from(old.keys()).sort() : []
  facts.map(checkedSyncFact).sort(compareKey).forEach((fact: SyncFact): void => {
    // Chapters of the same work share a bucket key. Reuse its SHA-derived
    // root within this dataset, keeping the wire partition and order intact.
    const bucket = bucketKey(fact.key)
    let root = rootByKey.get(bucket)
    if (root === undefined) {
      root = shared ? sharedSyncRootBucket(id, bucket) : syncRootBucket(bucket)
      rootByKey.set(bucket, root)
    }
    const rows = roots.get(root)
    if (rows === undefined) roots.set(root, [fact])
    else rows.push(fact)
  })
  const result: SyncDataset = { ref: { id, schema: 1, shards: [] }, objects: [] }
  Array.from(roots.keys()).sort().forEach((key: string): void => {
    splitBucket(id, key, '', roots.get(key) ?? [], epoch, old, sortedOldBuckets, result, hotBucket)
  })
  return result
}

/** Rebuild a verified shared leaf, preserving the subdivision and existing wire format. */
export function rewriteSharedSyncShard(id: string, old: SyncShardRef, facts: SyncFact[], epoch: number): SyncDataset {
  const parts = old.bucket.split('-')
  const result: SyncDataset = { ref: { id, schema: 1, shards: [] }, objects: [] }
  splitBucket(id, parts[0] + '-' + parts[1], parts[2] ?? '', facts.map(checkedSyncFact).sort(compareKey),
    epoch, new Map<string, SyncShardRef>([[old.bucket, old]]), [], result)
  return result
}

export function decodeSyncShard(id: string, ref: SyncShardRef, body: string,
  bucketKey: (key: string) => string): SyncFact[] {
  const encoded = syncUtf8(body)
  if (encoded.byteLength !== ref.bytes || syncDigestBytes(encoded) !== ref.hash) {
    throw new Error('sync_shard_damaged')
  }
  const shard = JSON.parse(body) as WireShard
  if (!shard || shard.dataset !== id || shard.schema !== 1 || !Array.isArray(shard.facts) ||
    Object.keys(shard).sort().join(',') !== 'dataset,facts,schema') throw new Error('sync_update_required')
  const parts = ref.bucket.split('-')
  const ids = new Set<string>()
  const shared = parts[0] === 'g'
  const expectedRoot = shared ? parts[0] + '-' + parts[1] : parts[0]
  const prefix = parts[shared ? 2 : 1]
  const rootByKey = new Map<string, string>()
  return shard.facts.map((raw: SyncFact): SyncFact => {
    const fact = checkedSyncFact(raw)
    const bucket = bucketKey(fact.key)
    let root = rootByKey.get(bucket)
    if (root === undefined) {
      root = shared ? sharedSyncRootBucket(id, bucket) : syncRootBucket(bucket)
      rootByKey.set(bucket, root)
    }
    const matches = root === expectedRoot && (prefix === undefined || syncDigest(fact.key).startsWith(prefix))
    if (ids.has(fact.key) || !matches) throw new Error('sync_invalid_bucket')
    ids.add(fact.key)
    return fact
  })
}
