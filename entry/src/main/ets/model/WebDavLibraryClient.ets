import { taskpool } from '@kit.ArkTS'
import { webDavNameKeys, webDavResourceHash } from './WebDavNames'
import { compareNaturalPathTokens, NaturalSortToken, naturalSortTokens } from '../import/ImageSortUtils'
import { PrivateLibraryErrorKind, PrivateLibraryRequestError } from '../remote/PrivateLibraryRequest'
import { parseWebDavMultiStatus, WebDavClient, WebDavRoot } from '../remote/WebDavClient'
import { DavComicCandidateKind, DavResource } from '../remote/WebDavModels'

export interface WebDavDirectory {
  folders: DavResource[]
  images: DavResource[]
}

interface WebDavListing extends WebDavDirectory {
  resources: DavResource[]
  errorKind?: PrivateLibraryErrorKind
  errorCode?: number
}

interface NamedResource {
  name: string
  tokens: NaturalSortToken[]
  resource: DavResource
}

// A single Depth 1 response can hold the entire library. Keep the XML and
// natural sort on this worker. Never send credentials, clients or UI state.
@Concurrent
export function decodeWebDavListing(xml: string, url: string, rootUrl: string, parent: string[],
  directory: boolean): WebDavListing {
  const result: WebDavListing = { resources: [], folders: [], images: [] }
  try {
    const root = new WebDavRoot(rootUrl)
    const children = new Map<string, DavResource>()
    for (const resource of parseWebDavMultiStatus(xml, url)) {
      const path = root.relativeSegments(resource.href)
      if (path === undefined) continue
      resource.libraryHash = webDavResourceHash(resource.href)
      if (!directory) {
        resource.libraryPath = path
        result.resources.push(resource)
        continue
      }
      if (path.length !== parent.length + 1 || parent.some((part: string, i: number): boolean => path[i] !== part)) {
        continue
      }
      const name = path[parent.length]
      if (!resource.displayname) resource.displayname = name
      children.set(name, resource)
    }
    if (!directory) return result
    // Keep the last property set for the same path, not for the same display
    // name. A sort key must not change the identity of a book or page.
    const collator = new Intl.Collator()
    const folders: NamedResource[] = []
    const images: NamedResource[] = []
    const rows = Array.from(children.values()).filter((resource: DavResource): boolean =>
      resource.isCollection || resource.candidateKind === DavComicCandidateKind.IMAGE_FILE)
    const keys = webDavNameKeys(rows.map((resource: DavResource): string => resource.displayname ?? resource.href))
    rows.forEach((resource: DavResource, index: number) => {
      const name = resource.displayname ?? resource.href
      const key = keys[index]
      resource.pageSortKey = key
      const row: NamedResource = { name, tokens: naturalSortTokens(key), resource }
      if (resource.isCollection) folders.push(row)
      else images.push(row)
    })
    const compare = (a: NamedResource, b: NamedResource): number =>
      compareNaturalPathTokens(a.name, b.name, a.tokens, b.tokens, collator)
    result.folders = folders.sort(compare).map((row: NamedResource): DavResource => row.resource)
    result.images = images.sort(compare).map((row: NamedResource): DavResource => row.resource)
  } catch (error) {
    const failure = error as Error
    if (!(failure instanceof PrivateLibraryRequestError)) throw failure
    // Exceptions crossing TaskPool lose their custom prototype and fields.
    result.errorKind = failure.kind
    result.errorCode = failure.code
  }
  return result
}

export class WebDavLibraryClient extends WebDavClient {
  /** @throws 连接测试和搜索分别处理目录请求或解析失败。 */
  async propfind(path: string[] = [], depth: 0 | 1 = 1): Promise<DavResource[]> {
    return (await this.listing(path, depth, false)).resources
  }

  /** @throws 浏览页可重试该目录，查更保留原章节并记录失败。 */
  async readDirectory(path: string[]): Promise<WebDavDirectory> {
    return this.listing(path, 1, true)
  }

  /** @throws 网络或工作线程失败时向浏览、搜索、连接测试和书架查更传播，保留各入口的失败恢复。 */
  private async listing(path: string[], depth: 0 | 1, directory: boolean): Promise<WebDavListing> {
    const body = await this.requestMultiStatus(path, depth)
    const result = await taskpool.execute(decodeWebDavListing, body, this.buildUrl(path), this.buildUrl(), path,
      directory) as WebDavListing
    if (result.errorKind !== undefined) throw new PrivateLibraryRequestError(result.errorKind, result.errorCode)
    return result
  }
}
