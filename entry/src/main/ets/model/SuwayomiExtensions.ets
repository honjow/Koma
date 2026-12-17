import { SuwayomiClient } from '../remote/SuwayomiClient'
import { sameSuwayomiStore, SuwayomiExtension, SuwayomiExtensionAction, SuwayomiExtensionStore,
  suwayomiUpdateAvailable } from '../remote/SuwayomiModels'
import { privateLibraryOrigin, PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'

interface ServerRepositoryLabel {
  title: string
  subtitle: string
}

// Use the store's name on confirmations and its public owner/repo in
// details. An origin is not a repository. Never display an arbitrary
// subscription path, branch or query, or use these labels to match offers.
export function serverRepositoryLabel(store?: SuwayomiExtensionStore, indexUrl?: string): ServerRepositoryLabel {
  const address = indexUrl || store?.indexUrl || ''
  const origin = privateLibraryOrigin(address)
  const repository = /^https:\/\/github\.com(?::443)?\/([a-z0-9-]+\/[\w.-]+)\/(?:raw|blob)\//i.exec(address) ??
    /^https:\/\/raw\.githubusercontent\.com(?::443)?\/([a-z0-9-]+\/[\w.-]+)\//i.exec(address)
  const host = origin.replace(/^https:\/\/(.+):443$/, '$1').replace(/^http:\/\/(.+):80$/, '$1')
    .replace(/^https?:\/\//, '')
  const identity = repository?.[1] || host
  const name = store?.indexUrl && sameSuwayomiStore(address, store.indexUrl) && typeof store.name === 'string' ?
    store.name.trim() : ''
  // Some legacy servers use the raw subscription URL as an unnamed store.
  const title = name && name.toLowerCase() !== host && !/[\\/?#=@\x00-\x1f\u202a-\u202e\u2066-\u2069]/.test(name) ?
    name : identity
  return { title, subtitle: title === identity ? '' : identity }
}

// A filtered tab, a partial failure or a recheck may show just one of the
// homonyms. Keep the original distinction through the receipt and retry.
// Only pkgName identifies a command. Labels never change an offer.
export class ServerPackageNames {
  private readonly languages = new Map<string, string>()
  private readonly showPackage = new Set<string>()

  constructor(catalog: SuwayomiExtension[], offers: SuwayomiExtension[], language: (code: string) => string) {
    const selected = new Set(offers.map((item: SuwayomiExtension): string => item.name.trim()))
    const byId = new Map<string, SuwayomiExtension>()
    for (const item of catalog) {
      if (selected.has(item.name.trim())) byId.set(item.pkgName, item)
    }
    for (const item of offers) byId.set(item.pkgName, item)
    const counts = new Map<string, number>()
    byId.forEach((item: SuwayomiExtension): void => {
      const name = item.name.trim()
      counts.set(name, (counts.get(name) ?? 0) + 1)
    })
    const first = new Map<string, string>()
    byId.forEach((item: SuwayomiExtension): void => {
      const name = item.name.trim()
      if (counts.get(name) === 1) return
      const label = language(item.lang)
      this.languages.set(item.pkgName, label)
      // Two distinct tags may render as the same language.
      const key = JSON.stringify([name, label])
      const previous = first.get(key)
      if (previous === undefined) first.set(key, item.pkgName)
      else {
        this.showPackage.add(previous)
        this.showPackage.add(item.pkgName)
      }
    })
  }

  short(item: SuwayomiExtension): string {
    const language = this.languages.get(item.pkgName)
    return language ? item.name + ' · ' + language : item.name
  }

  full(item: SuwayomiExtension): string {
    return this.short(item) + (this.showPackage.has(item.pkgName) ? ' · ' + item.pkgName : '')
  }

  // The ordinary failure toast has no row. Only identify a single
  // ambiguous target here. Batch results identify each failure separately.
  failure(message: string, rows: SuwayomiExtension[]): string {
    if (rows.length !== 1 || !this.languages.has(rows[0].pkgName)) return message
    return message + ' · ' + this.full(rows[0])
  }

  repository(item: SuwayomiExtension, label: string): string {
    if (!label) return item.pkgName
    return this.showPackage.has(item.pkgName) ? item.pkgName + ' · ' + label : label
  }

  scope(item: SuwayomiExtension, label: string): string {
    return this.short(item) + ' · ' + this.repository(item, label)
  }
}

export interface ServerPackageResult {
  packages: SuwayomiExtension[]
  failed: SuwayomiExtension[]
  skipped: number
}

export interface ServerPackageAttempt {
  action: SuwayomiExtensionAction
  offers: SuwayomiExtension[]
  names?: ServerPackageNames
  // A write invalidates live offers. Preserve the last verified rows only
  // for this client's unresolved operation, never as targets for a retry.
  catalog?: SuwayomiExtension[]
  submitted: Set<string>
  running?: Promise<ServerPackageResult>
}

// A receipt belongs to the authenticated session, not to the route or to
// another connection to the same host. Reopening the manager joins the same
// operation, or just reads its outcome if the last query failed.
const outstanding = new WeakMap<SuwayomiClient, ServerPackageAttempt>()

export function pendingServerPackages(client: SuwayomiClient): ServerPackageAttempt | undefined {
  return outstanding.get(client)
}

export async function verifyServerPackages(client: SuwayomiClient): Promise<ServerPackageResult> {
  const check = outstanding.get(client)
  if (!check) throw new PrivateLibraryRequestError('response')
  if (check.running) return check.running
  return follow(client, check, readBack(client, check))
}

async function follow(client: SuwayomiClient, check: ServerPackageAttempt,
  task: Promise<ServerPackageResult>): Promise<ServerPackageResult> {
  check.running = task
  let verified = false
  try {
    const result = await task
    verified = true
    return result
  } finally {
    // Two failed reads cannot leave an unsubmitted operation pending. If
    // even one mutation was attempted, keep the receipt for a read-only retry.
    if (verified || check.submitted.size === 0) outstanding.delete(client)
    check.running = undefined
  }
}

// GraphQL uses a LongString. Compare decimal codes without narrowing them
// to double precision. A change of offer flags alone is not an upgrade.
function newer(candidate: string, installed: string): boolean {
  if (!/^\d+$/.test(candidate) || !/^\d+$/.test(installed)) return false
  return candidate.length === installed.length ? candidate > installed : candidate.length > installed.length
}

function reached(action: SuwayomiExtensionAction, expected: SuwayomiExtension, current?: SuwayomiExtension): boolean {
  if (action === 'uninstall') return !current || current.isInstalled === false
  if (!current?.isInstalled || current.isObsolete || current.storeIndexUrl !== expected.storeIndexUrl) return false
  if (action === 'install') return current.versionCodeLong === expected.versionCodeLong
  return !current.hasUpdate && newer(current.versionCodeLong, expected.versionCodeLong)
}

// A retry always starts by reading the current server catalogue. Do not
// turn the user's confirmation into permission to install a changed offer,
// install from a different repository, or uninstall a replacement package.
export async function applyServerPackages(client: SuwayomiClient, confirmed: SuwayomiExtension[],
  action: SuwayomiExtensionAction, active: () => boolean, progress: (id: string, done: number) => void,
  names?: ServerPackageNames): Promise<ServerPackageResult> {
  if (outstanding.has(client)) throw new PrivateLibraryRequestError('response')
  const unique = new Map<string, SuwayomiExtension>()
  for (const item of confirmed) unique.set(item.pkgName, item)
  const check: ServerPackageAttempt = { offers: Array.from(unique.values()), action, submitted: new Set<string>(),
    catalog: client.knownExtensions, names }
  outstanding.set(client, check)
  return follow(client, check, changePackages(client, check, active, progress))
}

async function changePackages(client: SuwayomiClient, check: ServerPackageAttempt,
  active: () => boolean, progress: (id: string, done: number) => void): Promise<ServerPackageResult> {
  const action = check.action
  let done = 0
  for (const item of check.offers) {
    if (!active()) break
    const id = item.pkgName
    progress(id, done)
    try {
      const row = await client.extension(id)
      if (!active()) throw new PrivateLibraryRequestError('response')
      if (!reached(action, item, row) && row.isInstalled === item.isInstalled && row.storeIndexUrl === item.storeIndexUrl &&
        row.versionCodeLong === item.versionCodeLong && row.versionName === item.versionName &&
        row.isObsolete === item.isObsolete && row.contentWarning === item.contentWarning &&
        (action === 'uninstall' || (action === 'install' ? !row.isObsolete : suwayomiUpdateAvailable(row)))) {
        // The reply can be lost. Remember attempts across rechecks, without
        // counting a completed change by another client as a local action.
        check.submitted.add(id)
        await client.changeExtension(id, action)
      }
    } catch (_error) {
      // Read every outcome below. Never repeat an ambiguous mutation.
    }
    done++
    progress('', done)
  }
  return readBack(client, check)
}

async function readBack(client: SuwayomiClient, check: ServerPackageAttempt): Promise<ServerPackageResult> {
  const packages = await client.extensions(false, true)
  let skipped = 0
  const action = check.action
  const byId = new Map<string, SuwayomiExtension>()
  for (const row of packages) byId.set(row.pkgName, row)
  const failed: SuwayomiExtension[] = []
  for (const item of check.offers) {
    if (!reached(action, item, byId.get(item.pkgName))) {
      failed.push(item)
    } else if (!check.submitted.has(item.pkgName)) {
      skipped++
    }
  }
  return { packages, failed, skipped }
}
