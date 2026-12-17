import { taskpool } from '@kit.ArkTS'
import { http } from '@kit.NetworkKit'
import { decodeExtensionIndex, IndexedExtension, INDEX_LIMIT } from './SuwayomiExtensionIndex'
import { SuwayomiExtensionStore, validSuwayomiStoreUrl } from './SuwayomiModels'

/** @throws An inaccessible index falls back to the server extension manager. */
@Concurrent
async function fetchExtensionIndex(url: string, separate: boolean): Promise<IndexedExtension[]> {
  // This is intentionally independent of the authenticated GraphQL adapter.
  // No server credentials, work/source IDs or account data go to repositories.
  const request = http.createHttp()
  try {
    const response = await request.request(url, { method: http.RequestMethod.GET, usingCache: false,
      expectDataType: http.HttpDataType.ARRAY_BUFFER, maxLimit: INDEX_LIMIT, maxRedirects: 4,
      connectTimeout: 3100, readTimeout: 6000 })
    if (response.responseCode !== 200 || !(response.result instanceof ArrayBuffer)) {
      throw new Error('unavailable_extension_index')
    }
    return await decodeExtensionIndex(response.result, separate)
  } finally {
    request.destroy()
  }
}

export function extensionListAddress(store: SuwayomiExtensionStore): string {
  if (store.extensionListUrl) return store.extensionListUrl
  if (store.isLegacy && store.indexUrl.endsWith('/repo.json')) {
    return store.indexUrl.slice(0, -'/repo.json'.length) + '/index.min.json'
  }
  return store.indexUrl
}

// GitHub's /raw/ link redirects to its own raw host. Skip that extra
// handshake for plain public paths only; never forward a query or token.
function githubRawIndex(address: string): string {
  const parts = /^https:\/\/github\.com\/([\w.-]+\/[\w.-]+)\/raw\/([\w.-]+(?:\/[\w.-]+)+)$/.exec(address)
  if (!parts || address.split('/').some((part: string): boolean => part === '.' || part === '..')) return ''
  return 'https://raw.githubusercontent.com/' + parts[1] + '/' + parts[2]
}

/** @throws A failed worker or fetch prevents automatic package selection. */
export async function readExtensionIndex(store: SuwayomiExtensionStore): Promise<IndexedExtension[]> {
  const address = extensionListAddress(store)
  if (!validSuwayomiStoreUrl(address) || /[\\\x00-\x1f]/.test(address)) throw new Error('invalid_extension_index_url')
  const raw = githubRawIndex(address)
  if (raw) {
    try {
      return await taskpool.execute(fetchExtensionIndex, raw, !!store.extensionListUrl) as IndexedExtension[]
    } catch (_error) {
      // The configured URL can remain reachable on a different network.
    }
  }
  return await taskpool.execute(fetchExtensionIndex, address, !!store.extensionListUrl) as IndexedExtension[]
}
