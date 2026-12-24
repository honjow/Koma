import type { KomgaHeaders, KomgaHttpAdapter } from './KomgaClient'
import { jwtExpiryMs } from '../JwtExpiry'
import { PrivateLibraryRequestError } from './PrivateLibraryRequest'
import {
  SUWAYOMI_LOCAL_SOURCE_ID, SuwayomiDownloadChapter, SuwayomiDownloadManga,
  SuwayomiRecord, SuwayomiCategory, SuwayomiChapter, SuwayomiChapterPatch, SuwayomiDetails,
  SuwayomiExtension, SuwayomiExtensionStore, SuwayomiExtensionAction, SuwayomiFilter, SuwayomiFilterChange, SuwayomiListing,
  SuwayomiManga, SuwayomiNodes, SuwayomiPagePlan, SuwayomiQueue, SuwayomiDownload, SuwayomiCompletedPage, SuwayomiResults, SuwayomiSource,
  SuwayomiRelease, SuwayomiReleasePage, SuwayomiReleaseKey, SuwayomiReleaseKeys, SuwayomiShelfBatch, SuwayomiShelfWork,
  SuwayomiUpdates, sameSuwayomiStore, suwayomiStoreKey, validSuwayomiUrl, validSuwayomiStoreUrl,
} from './SuwayomiModels'

interface DownloadedChapter {
  id: number
  name: string
  isDownloaded: boolean
  manga: SuwayomiDownloadManga
}

interface ServerCategoryMember {
  inLibrary: boolean
}

interface ServerCategoryMembership {
  totalCount: number
  nodes: ServerCategoryMember[]
}

interface CategoryWithMembership extends SuwayomiCategory {
  mangas?: ServerCategoryMembership
}

interface GraphVariables {
  targetId?: number
  position?: number
  ids?: number[]
  id?: number | string
  token?: string
  name?: string
  input?: Object
  patch?: Object
  value?: boolean
  condition?: LibraryCondition
  first?: number
  offset?: number
  filter?: LibraryFilter
}
interface GraphError {
  message?: string
  path?: (string | number)[]
}
interface GraphEnvelope<T> {
  data?: GraphResult<T>
  errors?: GraphError[]
}
interface GraphResult<T> {
  result: T
  status?: SuwayomiQueue
  owner?: DownloadOwner
  catalogue?: SuwayomiNodes<SuwayomiChapter>
  target?: SuwayomiManga
  targetChapters?: SuwayomiNodes<SuwayomiChapter>
}
interface DownloadOwner {
  id: number
  sourceId: string
  source?: DownloadSource
}
interface DownloadSource { id: string }
interface TokenResult {
  accessToken: string
  refreshToken?: string
}
interface MangaResult {
  manga: SuwayomiManga
}
interface LibraryMembershipResult {
  manga: SuwayomiShelfWork
}
interface ChapterResult {
  chapter: SuwayomiChapter
}
interface ChapterBatchResult {
  chapters: SuwayomiChapter[]
}
interface StoreInput {
  indexUrl: string
}
interface ExtensionStoreResult {
  extensionStore?: SuwayomiExtensionStore
}
interface ExtensionResult {
  extension?: SuwayomiExtension
}
interface ExtensionsResult {
  extensions: SuwayomiExtension[]
}
interface QueueResult {
  downloadStatus: SuwayomiQueue
}
interface LibraryFilter {
  title?: LibraryTitleFilter
  categoryId?: UnassignedCategory
}
interface UnassignedCategory {
  isNull: boolean
}
interface LibraryTitleFilter {
  likeInsensitive: string
}
interface LibraryCondition {
  inLibrary: boolean
  categoryIds?: number[]
}
interface SourceInput {
  source: string
  type: SuwayomiListing
  page: number
  query?: string
  filters?: SuwayomiFilterChange[]
}
interface AuthInput {
  username: string
  password: string
}
interface DownloadIdsInput {
  ids: number[]
}
interface CategoryPatch {
  addToCategories?: number[]
  removeFromCategories?: number[]
}
export type SuwayomiQueueAction = 'startDownloader' | 'stopDownloader' | 'clearDownloader' |
  'dequeueChapterDownload' | 'enqueueChapterDownload' | 'reorderChapterDownload'

// A fresh, well-formed queue can still show that an operation did not
// complete. Do not misdiagnose that as a malformed server address.
export class SuwayomiQueueChangeError extends Error {
  readonly reason?: Error
  constructor(confirmed: boolean, reason?: Error) {
    super(confirmed ? 'queue_incomplete' : 'queue_unconfirmed')
    this.reason = reason
  }
}

const CARD = 'id title author artist inLibrary thumbnailUrl'
const CATEGORY = 'id name isDefaultCategory'
const DETAIL = CARD + ' sourceId description genre status source { id name lang iconUrl contentWarning supportsLatest } ' +
  'categories { nodes { ' + CATEGORY + ' } }'
const SHELF_FACTS = 'inLibraryAt sourceId chapters{totalCount} downloadCount unreadCount ' +
  'latestUploadedChapter{uploadDate} latestFetchedChapter{fetchedAt} ' +
  'lastReadChapter{id name lastPageRead pageCount lastReadAt isRead}'
const CHAPTER = 'id mangaId name sourceOrder chapterNumber scanlator uploadDate pageCount lastPageRead lastReadAt isRead isBookmarked isDownloaded'
const SOURCE = 'id name lang iconUrl contentWarning supportsLatest'
const EXTENSION = 'pkgName name lang iconUrl contentWarning isInstalled hasUpdate isObsolete versionName versionCodeLong storeIndexUrl'
// Resolve the display name with the list, including during refresh and
// receipt reads. The server batches this relation by index URL.
const EXTENSION_WITH_STORE = EXTENSION + ' extensionStore{name indexUrl}'
const DOWNLOADS = 'state queue { position progress state tries chapter { id name } manga { id title } }'
const UPDATES = 'jobsInfo { isRunning finishedJobs totalJobs skippedMangasCount } ' +
  'categoryUpdates { category { id name isDefaultCategory } status } mangaUpdates { manga { id title } status }'
const FILTER = `__typename
  ... on HeaderFilter { name }
  ... on SeparatorFilter { name }
  ... on TextFilter { name text: default }
  ... on CheckBoxFilter { name check: default }
  ... on TriStateFilter { name tri: default }
  ... on SelectFilter { name selected: default values }
  ... on SortFilter { name sort: default { index ascending } values }`
const PAGE_SIZE: number = 50

function invalid(): PrivateLibraryRequestError {
  return new PrivateLibraryRequestError('response')
}

// Only a pre-execution schema rejection permits removing the optional field.
// In particular, never replay an extension fetch after a resolver error.
function unknownWorkPageField<T>(reply: GraphEnvelope<T>): boolean {
  return !!reply && reply.data == null && Array.isArray(reply.errors) && reply.errors.length > 0 &&
    reply.errors.every((error: GraphError): boolean => !error?.path && typeof error?.message === 'string' &&
      /^(?:Validation error .*FieldUndefined.*Field 'realUrl' in type 'Manga(?:Type)?' is undefined|Cannot query field "realUrl" on type "Manga(?:Type)?"\.)/.test(error.message))
}

// A resolver has already run. Discard the whole reply and read the catalogue
// again without its optional link. Never run a source mutation a second time.
class WorkPageResolutionError extends Error {}

function failedWorkPageField<T>(reply: GraphEnvelope<T>, refresh: boolean): boolean {
  const expected = refresh ? 'result/manga/realUrl' : 'result/realUrl'
  return Array.isArray(reply?.errors) && reply.errors.length > 0 &&
    reply.errors.every((error: GraphError): boolean => Array.isArray(error?.path) &&
      error.path.length === (refresh ? 3 : 2) && error.path.join('/') === expected)
}

// Suwayomi 2.4 returns both a saved catalogue and a pathless error when
// updating a missing source. Page requests use the GraphQL exception handler
// instead. Never forward its message, URL, source ID or stack to the UI.
function missingSource(entry: GraphError): boolean {
  if (typeof entry?.message !== 'string') return false
  const message = entry.message
  if (/^Source not installed: -?\d{1,19}$/.test(message)) return true
  return /^Exception while fetching data \(\/result\) : Source not installed: (-?\d{1,19})\r?\n\r?\nsuwayomi\.tachidesk\.manga\.impl\.util\.source\.StubSource\$SourceNotInstalledException: Source not installed: \1(?:\r?\n|$)/.test(message)
}

// A source can also throw "Unauthorized" or "Login required". Only the
// server's own guard runs before the resolver. Even a null top-level data
// field can otherwise mean a write was committed and a child failed.
function rejectedBeforeResolver(query: string, entry: GraphError): boolean {
  if (typeof entry?.message !== 'string' || !Array.isArray(entry.path) || entry.path.length !== 1) return false
  const root = entry.path[0]
  if (typeof root !== 'string' || !['result', 'catalogue', 'status', 'owner', 'target', 'targetChapters'].includes(root) ||
    !query.includes(root + ':')) return false
  const message = entry.message
  const prefix = 'Exception while fetching data (/' + root + ') : '
  return message.startsWith(prefix) &&
    /^Unauthorized\r?\n\r?\nsuwayomi\.tachidesk\.server\.user\.UnauthorizedException: Unauthorized(?:\r?\n|$)/.test(message.slice(prefix.length))
}

// Suwayomi 2.4 returns JWT verification failures as HTTP 200 GraphQL
// errors. Only the refresh resolver can ask us to submit the password again.
function rejectedRefresh(entry: GraphError): boolean {
  if (!Array.isArray(entry.path) || entry.path.length !== 1 || entry.path[0] !== 'result') return false
  return /^Exception while fetching data \(\/result\) : [^\r\n]*\r?\n\r?\ncom\.auth0\.jwt\.exceptions\.(?:TokenExpiredException|JWTDecodeException|SignatureVerificationException|AlgorithmMismatchException|IncorrectClaimException|MissingClaimException|InvalidClaimException|JWTVerificationException):/.test(entry.message ?? '')
}

function authRejected(reason: PrivateLibraryRequestError): boolean {
  return reason.kind === 'credentials' || (reason.kind === 'http' && reason.code === 401)
}

function graphFailure<T>(query: string, envelope: GraphEnvelope<T>): PrivateLibraryRequestError {
  const errors = envelope.errors
  if (!Array.isArray(errors) || !errors.length ||
    errors.some((entry: GraphError): boolean => typeof entry?.message !== 'string')) return invalid()
  if (errors.some(missingSource)) return new PrivateLibraryRequestError('source_missing')
  // r2373 uses getSourceOrNull for the catalogue and getSourceOrStub
  // for pages. A failed lookup can also be a broken extension. The
  // catalogue's pathless exception doesn't prove a particular cause.
  if (query.includes('result:fetchMangaAndChapters(') && errors.some((entry: GraphError): boolean =>
    !entry.path && /^Missing source -?\d{1,19}$/.test(entry.message ?? ''))) {
    return new PrivateLibraryRequestError('source_unavailable')
  }
  const result = envelope.data
  if (!result || (result.result == null && result.catalogue == null && result.owner == null && result.status == null &&
    result.target == null && result.targetChapters == null)) {
    if (errors.every((entry: GraphError): boolean => rejectedBeforeResolver(query, entry))) {
      return new PrivateLibraryRequestError('credentials')
    }
    if (query.includes('result:refreshToken(') && errors.length === 1 && rejectedRefresh(errors[0])) {
      return new PrivateLibraryRequestError('credentials')
    }
    if (query.includes('result:login(') && errors.length === 1 &&
      /^(?:Exception while fetching data \(\/result\) : )?Incorrect username or password\.?(?:\r?\n|$)/i.test(errors[0].message ?? '')) {
      return new PrivateLibraryRequestError('credentials')
    }
  }
  // This is a valid GraphQL reply. It is not an HTML login page. Only
  // requests which actually invoke a source should direct users to a source.
  if (/result:fetch(?:MangaAndChapters|ChapterPages|SourceManga)\(/.test(query)) {
    return new PrivateLibraryRequestError('source_failed')
  }
  return new PrivateLibraryRequestError('server_operation')
}

function positive(value: number): boolean {
  return Number.isSafeInteger(value) && value > 0
}

interface CountedPage<T> extends SuwayomiNodes<T> {
  totalCount: number
}

interface LibraryResults extends SuwayomiResults {
  totalCount: number
}

interface StoreAddition {
  before: string[]
  pending: boolean
  accepted?: string
  candidates?: string[]
}

interface LibraryMembership {
  inLibrary: boolean
  categories?: SuwayomiNodes<SuwayomiCategory>
}

interface DetailRead {
  id: number
  order: number
  newer?: SuwayomiDetails
  membership?: LibraryMembership
  sourceFailure?: PrivateLibraryRequestError
  superseded?: boolean
}

// OFFSET can shift even when the total stays the same. Re-read the
// previous tail, verify it before publishing any row, then discard just
// that deliberate overlap. Other duplicates are never a valid page.
function checkWindow(ids: number[], offset: number, total: number, more: boolean, tail?: number): void {
  if (!Number.isSafeInteger(total) || total < 0 || typeof more !== 'boolean') throw invalid()
  const count = ids.length - (tail === undefined ? 0 : 1)
  if ((tail !== undefined && (offset < 1 || ids[0] !== tail)) || new Set<number>(ids).size !== ids.length ||
    (count <= 0 && (more || offset > 0)) || offset + count > total || more !== (offset + count < total)) {
    throw new PrivateLibraryRequestError('pagination')
  }
}

function checkedManga(manga: SuwayomiManga): SuwayomiManga {
  if (!manga || !positive(manga.id) || !manga.title?.trim() || typeof manga.inLibrary !== 'boolean') throw invalid()
  return manga
}
// A confirmed favorite and the counts needed for a shelf card have
// separate validity. Never project negative counts or more reads than chapters.
function hasShelfFacts(row: SuwayomiShelfWork): boolean {
  return Number.isSafeInteger(row.chapters?.totalCount) && row.chapters.totalCount >= 0 &&
    Number.isSafeInteger(row.unreadCount) && row.unreadCount >= 0 &&
    Number.isSafeInteger(row.downloadCount) && row.downloadCount >= 0 &&
    Array.isArray(row.categories?.nodes)
}
function consistentCounts(row: SuwayomiShelfWork): boolean {
  return row.unreadCount <= row.chapters.totalCount && row.downloadCount <= row.chapters.totalCount
}

function consistentShelfBatch(batch: SuwayomiShelfBatch, offset: number): boolean {
  if (!batch.nodes.every(consistentCounts)) return false
  // The connection form consumes the first page before the full shelf runs.
  // Later pages are checked together with the previous tail by SuwayomiShelf.
  if (offset !== 0) return true
  const size = batch.nodes.length
  return size <= batch.totalCount && (size > 0 || batch.totalCount === 0) &&
    batch.pageInfo?.hasNextPage === (size < batch.totalCount) &&
    batch.nodes.every((item: SuwayomiShelfWork, index: number): boolean =>
      index === 0 || item.id > batch.nodes[index - 1].id)
}

function checkedChapter(chapter: SuwayomiChapter, mangaId: number): SuwayomiChapter {
  if (!chapter || !positive(chapter.id) || chapter.mangaId !== mangaId || !chapter.name?.trim() ||
    !Number.isInteger(chapter.pageCount) || !Number.isInteger(chapter.sourceOrder) ||
    !Number.isInteger(chapter.lastPageRead) || chapter.lastPageRead < 0 || !/^\d+$/.test(chapter.lastReadAt) ||
    typeof chapter.isRead !== 'boolean' || typeof chapter.isBookmarked !== 'boolean' ||
    typeof chapter.isDownloaded !== 'boolean') throw invalid()
  return chapter
}
function checkedDetails(result: SuwayomiDetails, id: number): SuwayomiDetails {
  if (checkedManga(result.manga).id !== id || !Array.isArray(result.chapters)) throw invalid()
  // A truncated response must never retire a whole phone catalogue. Verify
  // the count in the same response before accepting a new set of IDs.
  if (result.manga.chapters?.totalCount !== result.chapters.length) throw invalid()
  const ids = new Set<number>()
  for (const chapter of result.chapters) {
    if (ids.has(checkedChapter(chapter, id).id)) throw invalid()
    ids.add(chapter.id)
  }
  return result
}
function checkedQueue(queue: SuwayomiQueue): SuwayomiQueue {
  if (!queue || !Array.isArray(queue.queue) || !['STOPPED', 'STARTED'].includes(queue.state)) throw invalid()
  const ids = new Set<number>()
  const positions = new Set<number>()
  for (const item of queue.queue) {
    if (!positive(item.chapter?.id) || !positive(item.manga?.id) || !item.chapter.name || !item.manga.title ||
      !Number.isInteger(item.position) || item.position < 0 || !Number.isFinite(item.progress) ||
      !['QUEUED', 'DOWNLOADING', 'ERROR', 'FINISHED'].includes(item.state) ||
      positions.has(item.position) || ids.has(item.chapter.id)) throw invalid()
    positions.add(item.position)
    ids.add(item.chapter.id)
  }
  queue.queue.sort((a: SuwayomiDownload, b: SuwayomiDownload): number => a.position - b.position)
  return queue
}

function nodes<T>(list: SuwayomiNodes<T>): T[] {
  if (!Array.isArray(list?.nodes)) throw invalid()
  return list.nodes
}

/** GraphQL /api/graphql, Suwayomi-Server v2.4.2373. Keep LongString IDs as
 * strings. User values are variables, never query fragments or log fields. */
export class SuwayomiClient {
  readonly serverId: string
  readonly baseUrl: string
  private record: SuwayomiRecord
  private http: KomgaHttpAdapter
  private basic?: string
  private token?: string
  private refreshToken?: string
  private tokenUntil: number = 0
  private authorizing?: Promise<string>
  private closed: boolean = false

  // The same authenticated session owns the initial frame and the subsequent
  // refresh. No credentials, search terms or server results are written to disk.
  // Never seed the view from a different account, even at the same URL.
  private readonly detailFrames = new Map<number, SuwayomiDetails>()
  private supportsWorkPage: boolean = true
  private get workFields(): string { return this.supportsWorkPage ? DETAIL + ' realUrl' : DETAIL }
  private readonly detailReads = new Set<DetailRead>()
  private readonly unverifiedFavorites = new Set<number>()
  private membershipRevision: number = 0

  get libraryRevision(): number { return this.membershipRevision }

  detailsPreview(id: number): SuwayomiDetails | undefined { return this.detailFrames.get(id) }

  rememberDetails(details: SuwayomiDetails): void {
    if (this.closed) return
    this.detailFrames.delete(details.manga.id)
    this.detailFrames.set(details.manga.id, details)
    if (this.detailFrames.size > 8) this.detailFrames.delete(Array.from(this.detailFrames.keys())[0])
  }

  // Each authenticated session owns one shelf. Deliver confirmed changes
  // from every entry point before any follow-up refresh can fail.
  onMembership?: (row: SuwayomiManga, added?: SuwayomiShelfWork) => boolean

  // A complete unfiltered shelf also confirms removals. It can correct the
  // next detail's cloud button, never the phone favourite or its chapters.
  // A single page, a filtered search or a failed load must not call this.
  get membershipReadOrder(): number { return this.sequence }

  private beginDetailRead(id: number): DetailRead {
    const read: DetailRead = { id, order: ++this.sequence }
    this.detailReads.add(read)
    return read
  }

  rememberShelfMembership(order: number, groups: Map<number, SuwayomiNodes<SuwayomiCategory>>): void {
    if (this.closed) return
    this.detailFrames.forEach((frame: SuwayomiDetails, id: number): void => {
      frame.manga.inLibrary = groups.has(id)
      frame.manga.categories = groups.get(id)
    })
    this.detailReads.forEach((read: DetailRead): void => {
      if (read.order <= order) read.membership = { inLibrary: groups.has(read.id), categories: groups.get(read.id) }
    })
    for (const list of Array.from(this.previews.values())) {
      for (const item of list.mangas) item.inLibrary = groups.has(item.id)
    }
  }

  // The phone shelf, history and category sheet can all observe a Web
  // edit without a server-shelf route. Publish only confirmed membership
  // fields. An ordinary unchanged read must not restart an entire shelf.
  private updatedMembership(row: SuwayomiManga, added?: SuwayomiShelfWork, read?: DetailRead): SuwayomiManga {
    if (read?.membership) {
      row.inLibrary = read.membership.inLibrary
      row.categories = read.membership.categories
      return row
    }
    const changed = this.onMembership?.(row, added)
    if (!read || changed) this.invalidateLibrary()
    // Popular and latest are cached independently of the library. Retain
    // their rows and ordering, but never seed a previous favourite marker.
    for (const list of Array.from(this.previews.values())) {
      for (const item of list.mangas) if (item.id === row.id) item.inLibrary = row.inLibrary
    }
    if (!read || changed) this.revisions.clear()
    this.detailReads.forEach((other: DetailRead): void => {
      if (other.id === row.id && (!read || other.order < read.order)) {
        other.membership = { inLibrary: row.inLibrary, categories: row.categories }
      }
    })
    const frame = this.detailFrames.get(row.id)
    if (frame) {
      frame.manga.inLibrary = row.inLibrary
      frame.manga.categories = row.categories
    }
    return row
  }

  private previews: Map<string, SuwayomiResults> = new Map()
  private revisions: Map<string, number> = new Map()
  private sequence: number = 0
  private categoryRows?: SuwayomiCategory[]
  private sourceRows?: SuwayomiSource[]
  private sourceFilters: Map<string, SuwayomiFilter[]> = new Map()
  private filterRequests: Map<string, number> = new Map()
  private filterSequence: number = 0
  private extensionRows?: SuwayomiExtension[]

  private storeRows?: SuwayomiExtensionStore[]
  private readonly storeAdds = new Map<string, StoreAddition>()
  private queueFrame?: SuwayomiQueue
  private completedFrame?: SuwayomiCompletedPage
  private completedRequest: number = 0
  private readonly departed = new Map<number, number>()
  private recentCompleted = new Set<number>()
  private updateFrame?: SuwayomiUpdates
  private releaseRows?: SuwayomiReleasePage
  private releaseRequest: number = 0
  private storesChanged: boolean = false
  private sourceRequest: number = 0
  private extensionRequest: number = 0
  private storeRequest: number = 0
  private queueRequest: number = 0
  private updateRequest: number = 0
  private awaitingUpdateStart: boolean = false
  private categoryRequest: number = 0
  private categoryCountsRequest: number = 0

  get knownStores(): SuwayomiExtensionStore[] | undefined { return this.storeRows }
  get knownCompleted(): SuwayomiCompletedPage | undefined { return this.completedFrame }
  get knownQueue(): SuwayomiQueue | undefined { return this.queueFrame }
  get knownUpdates(): SuwayomiUpdates | undefined { return this.updateFrame }
  get knownReleases(): SuwayomiReleasePage | undefined { return this.releaseRows }
  get knownCategories(): SuwayomiCategory[] | undefined { return this.categoryRows }
  get knownSources(): SuwayomiSource[] | undefined { return this.sourceRows }
  get knownExtensions(): SuwayomiExtension[] | undefined { return this.extensionRows }
  get extensionRefreshDue(): boolean { return this.storesChanged }

  private previewKey(source?: string, type?: SuwayomiListing, category?: number): string {
    return source ? source + ':' + type : 'library:' + (category ?? 'all')
  }

  preview(source?: string, type?: SuwayomiListing, category?: number): SuwayomiResults | undefined {
    return this.previews.get(this.previewKey(source, type, category))
  }

  private beginPreview(key: string): number {
    if (!key) return 0
    const revision = ++this.sequence
    this.revisions.set(key, revision)
    return revision
  }

  private remember(key: string, revision: number, value: SuwayomiResults): void {
    if (this.closed || !key || this.revisions.get(key) !== revision) return
    this.revisions.delete(key)
    this.previews.delete(key)
    this.previews.set(key, value)
    if (this.previews.size > 12) this.previews.delete(Array.from(this.previews.keys())[0])
  }

  private invalidateLibrary(): void {
    this.membershipRevision++
    this.releaseRequest++
    this.releaseRows = undefined
    Array.from(this.previews.keys()).forEach((key: string): void => {
      if (key.startsWith('library:')) this.previews.delete(key)
    })
    Array.from(this.revisions.keys()).forEach((key: string): void => {
      if (key.startsWith('library:')) this.revisions.delete(key)
    })
  }

  constructor(record: SuwayomiRecord, http: KomgaHttpAdapter, basic?: string) {
    if (!validSuwayomiUrl(record.server.baseUrl)) throw invalid()
    this.serverId = record.server.id
    this.baseUrl = record.server.baseUrl
    this.record = record
    this.http = http
    this.basic = basic
  }

  // A page below Settings may still hold this instance after an account
  // switch. Reject its queued requests and ignore any late login response.
  close(): void {
    this.closed = true
    this.unverifiedFavorites.clear()
    this.onMembership = undefined
    this.storeRows = undefined
    this.storeAdds.clear()
    this.releaseRows = undefined
    this.queueFrame = undefined
    this.completedFrame = undefined
    this.departed.clear()
    this.recentCompleted.clear()
    this.updateFrame = undefined
    this.detailFrames.clear()
    this.detailReads.clear()
    this.previews.clear()
    this.revisions.clear()
    this.categoryCountsRequest = ++this.categoryRequest
    this.categoryRows = undefined
    this.sourceRows = undefined
    this.sourceFilters.clear()
    this.filterRequests.clear()
    this.extensionRows = undefined
    this.token = undefined
    this.refreshToken = undefined
    this.basic = undefined
  }

  private ensureCurrent(): void {
    if (this.closed) throw new PrivateLibraryRequestError('credentials')
  }

  private async request<T>(query: string, variables: GraphVariables, auth?: KomgaHeaders): Promise<GraphResult<T>> {
    this.ensureCurrent()
    const response = await this.http.request({ method: 'POST', url: this.baseUrl + '/api/graphql',
      headers: { authorization: auth?.authorization, cookie: auth?.cookie, contentType: 'application/json', accept: 'application/json' },
      body: JSON.stringify({ query, variables }) })
    this.ensureCurrent()
    const withPage = query.includes(' realUrl')
    if (response.status !== 200 && !(withPage && response.status === 400)) {
      throw new PrivateLibraryRequestError('http', response.status)
    }
    let envelope: GraphEnvelope<T>
    try {
      envelope = JSON.parse(response.body) as GraphEnvelope<T>
    } catch (_) {
      throw invalid()
    }
    if (withPage && unknownWorkPageField(envelope)) {
      this.supportsWorkPage = false
      return this.request<T>(query.replace(' realUrl', ''), variables, auth)
    }
    if (response.status !== 200) throw new PrivateLibraryRequestError('http', response.status)
    if (withPage && failedWorkPageField(envelope, query.includes('result:fetchMangaAndChapters('))) {
      throw new WorkPageResolutionError()
    }
    // An HTTP 200 response with partial data and errors cannot replace a catalogue.
    if (envelope?.errors && (!Array.isArray(envelope.errors) || envelope.errors.length)) throw graphFailure(query, envelope)
    if (envelope?.data?.result === undefined || envelope.data.result === null) throw invalid()
    return envelope.data
  }

  private sessionCookie(raw?: string): string {
    let session = ''
    for (const line of (raw ?? '').split(/\r?\n/)) {
      const match = /(?:^|,\s*)JSESSIONID=([A-Za-z0-9._-]+)(?:[;,\s]|$)/.exec(line.trim())
      if (match) session = match[1]
      // The native cookie jar uses the Netscape tab-separated representation.
      const fields = line.split('\t')
      if (fields.length === 7 && fields[5] === 'JSESSIONID' && /^[A-Za-z0-9._-]+$/.test(fields[6])) session = fields[6]
    }
    if (!session) throw new PrivateLibraryRequestError('credentials')
    return 'JSESSIONID=' + session
  }

  // SIMPLE_LOGIN requires a server session. On success Jetty rotates the
  // cookie in the 303 response. Do not follow the redirect or store cookies
  // outside this configured origin's in-memory client.
  private async simpleLogin(): Promise<string> {
    const credential = this.record.credential
    if (!credential) throw new PrivateLibraryRequestError('credentials')
    const url = this.baseUrl + '/login.html'
    const form = await this.http.request({ method: 'GET', url, headers: { accept: 'text/html' } })
    this.ensureCurrent()
    if (form.status !== 200) throw new PrivateLibraryRequestError('http', form.status)
    const token = /name=["']csrf-token["'][^>]*\bvalue=["']([A-Za-z0-9-]+)["']/.exec(form.body)
    if (!token) throw invalid()
    const cookie = this.sessionCookie(form.cookies)
    const reply = await this.http.request({ method: 'POST', url,
      headers: { cookie, contentType: 'application/x-www-form-urlencoded', accept: 'text/html' },
      body: 'csrf-token=' + encodeURIComponent(token[1]) + '&user=' + encodeURIComponent(credential.username) +
        '&pass=' + encodeURIComponent(credential.password) })
    this.ensureCurrent()
    if (reply.status !== 303) throw new PrivateLibraryRequestError('credentials')
    this.token = this.sessionCookie(reply.cookies)
    this.tokenUntil = Date.now() + 20 * 60 * 1000
    return this.token
  }

  private async login(): Promise<string> {
    if (this.record.server.authKind === 'simple') return this.simpleLogin()
    const credential = this.record.credential
    if (!credential) throw new PrivateLibraryRequestError('credentials')
    let reply: TokenResult | undefined
    if (this.refreshToken) {
      try {
        reply = (await this.request<TokenResult>(
          'mutation($token:String!){result:refreshToken(input:{refreshToken:$token}){accessToken}}',
          { token: this.refreshToken })).result
      } catch (error) {
        // A rejected refresh token is a GraphQL error on 2.4. A broken
        // gateway, throttling or a malformed response is not a reason to
        // discard it and submit the password again.
        if (!authRejected(error as PrivateLibraryRequestError)) throw error as Error
        this.ensureCurrent()
        this.refreshToken = undefined
      }
    }
    if (reply === undefined) {
      const input: AuthInput = { username: credential.username, password: credential.password }
      reply = (await this.request<TokenResult>(
        'mutation($input:LoginInput!){result:login(input:$input){accessToken refreshToken}}', { input })).result
    }
    this.ensureCurrent()
    if (typeof reply.accessToken !== 'string' || !reply.accessToken.trim() ||
      (reply.refreshToken != null && (typeof reply.refreshToken !== 'string' || !reply.refreshToken.trim()))) throw invalid()
    if (reply.refreshToken) this.refreshToken = reply.refreshToken
    this.token = 'Bearer ' + reply.accessToken
    // jwtTokenExpiry is configurable. Short-lived tokens must expire for
    // image GETs too. A decoded claim may only shorten the existing window.
    const now = Date.now()
    const expiresAt = jwtExpiryMs(reply.accessToken)
    this.tokenUntil = now + 4 * 60 * 1000
    if (expiresAt !== undefined) {
      const margin = Math.min(30000, Math.max(0, (expiresAt - now) / 10))
      this.tokenUntil = Math.min(this.tokenUntil, expiresAt - margin)
    }
    return this.token
  }

  async imageHeaders(rejected?: string): Promise<KomgaHeaders> {
    this.ensureCurrent()
    if (this.record.server.authKind === 'none') return {}
    if (this.record.server.authKind === 'basic') {
      if (!this.basic) throw new PrivateLibraryRequestError('credentials')
      return { authorization: 'Basic ' + this.basic }
    }
    // A late rejection must not invalidate a newer session token.
    if (rejected !== undefined && this.token === rejected) this.tokenUntil = 0
    if (!this.token || this.tokenUntil <= Date.now()) {
      if (!this.authorizing) this.authorizing = this.login().finally(() => { this.authorizing = undefined })
      await this.authorizing
      this.ensureCurrent()
    }
    return this.record.server.authKind === 'simple' ? { cookie: this.token } : { authorization: this.token }
  }

  private async run<T>(query: string, variables: GraphVariables = {}, beforeSend?: () => void): Promise<T> {
    return (await this.queryData<T>(query, variables, beforeSend)).result
  }

  private async queryData<T>(query: string, variables: GraphVariables, beforeSend?: () => void): Promise<GraphResult<T>> {
    const auth = await this.imageHeaders()
    // A restore, account switch or new local page can intervene during
    // authorisation. Re-check immediately before each authorised write.
    beforeSend?.()
    try {
      return await this.request<T>(query, variables, auth)
    } catch (error) {
      // Only retry a rejected credential. Ambiguous transport failures can
      // already have changed the queue or installed an extension.
      const reason = error as PrivateLibraryRequestError
      if ((this.record.server.authKind !== 'login' && this.record.server.authKind !== 'simple') ||
        !authRejected(reason)) throw error as Error
      const refreshed = await this.imageHeaders(auth.authorization ?? auth.cookie)
      beforeSend?.()
      return this.request<T>(query, variables, refreshed)
    }
  }

  async categories(counts: boolean = false): Promise<SuwayomiCategory[]> {
    const ticket = ++this.categoryRequest
    // CategoryType.mangas also includes detached works. It has no condition
    // or filter argument. Count the in-library flags only and drop the edges
    // before publishing, so the manager agrees with the shelf.
    const raw = nodes(await this.run<SuwayomiNodes<CategoryWithMembership>>(
      `{result:categories(order:[{by:ORDER}]){nodes{${CATEGORY} order ${counts ? 'mangas{totalCount nodes{inLibrary}}' : ''}}}}`))
    this.ensureCurrent()
    const rows = raw.map((row: CategoryWithMembership): SuwayomiCategory => {
      if (!counts) return row
      const members = row.mangas
      if (!members || !Array.isArray(members.nodes) || members.totalCount !== members.nodes.length ||
        members.nodes.some((member: ServerCategoryMember): boolean => typeof member.inLibrary !== 'boolean')) throw invalid()
      const totalCount = members.nodes.filter((member: ServerCategoryMember): boolean => member.inLibrary).length
      return { id: row.id, name: row.name, isDefaultCategory: row.isDefaultCategory, order: row.order, mangas: { totalCount } }
    })
    // Lightweight category queries on details/updates don't include counts.
    // Merge by ID, even when a later lightweight request wins the order race.
    if (counts && ticket > this.categoryCountsRequest) {
      this.categoryCountsRequest = ticket
      if (ticket !== this.categoryRequest && this.categoryRows) {
        const known = new Map<number, number>()
        for (const row of rows) if (row.mangas) known.set(row.id, row.mangas.totalCount)
        this.rememberCategoryCounts(known)
      }
    }
    if (ticket === this.categoryRequest) {
      const previous = this.categoryRows
      this.categoryRows = rows
      if (!counts && previous) {
        const known = new Map<number, number>()
        for (const row of previous) if (row.mangas) known.set(row.id, row.mangas.totalCount)
        this.rememberCategoryCounts(known)
      }
    }
    return rows
  }

  rememberCategoryCounts(known: Map<number, number>): void {
    if (!this.categoryRows) return
    this.categoryRows = this.categoryRows.map((row: SuwayomiCategory): SuwayomiCategory => {
      const total = known.get(row.id)
      if (total === undefined) return row
      return { id: row.id, name: row.name, isDefaultCategory: row.isDefaultCategory,
        order: row.order, mangas: { totalCount: total } }
    })
  }

  async editCategory(name: string, id?: number): Promise<void> {
    this.categoryCountsRequest = ++this.categoryRequest
    this.categoryRows = undefined
    this.invalidateLibrary()
    if (id === undefined) {
      await this.run<Object>('mutation($name:String!){result:createCategory(input:{name:$name}){category{id}}}', { name })
    } else {
      await this.run<Object>('mutation($name:String!,$id:Int!){result:updateCategory(input:{id:$id,patch:{name:$name}}){category{id}}}', { id, name })
    }
  }

  async deleteCategory(id: number): Promise<void> {
    this.categoryCountsRequest = ++this.categoryRequest
    this.categoryRows = undefined
    this.invalidateLibrary()
    if (!positive(id)) throw invalid()
    await this.run<Object>('mutation($id:Int!){result:deleteCategory(input:{categoryId:$id}){clientMutationId}}', { id })
  }

  async moveCategory(id: number, position: number): Promise<void> {
    if (!positive(id) || !Number.isInteger(position) || position < 0) throw invalid()
    await this.run<Object>(`mutation($id:Int!,$position:Int!){
      result:updateCategoryOrder(input:{id:$id,position:$position}){clientMutationId}}`, { id, position })
    this.categoryCountsRequest = ++this.categoryRequest
    this.categoryRows = undefined
    this.invalidateLibrary()
  }

  // This is the input to LibraryPage's local ordering and category counts.
  // Cross-search still uses the small server-filtered, title-ordered library().
  async shelfBatch(offset: number): Promise<SuwayomiShelfBatch> {
    const first = await this.readShelfBatch(offset)
    if (consistentShelfBatch(first, offset)) return first
    // Suwayomi reads the chapter count and its flags in separate transactions.
    // Retry just this slice once if a concurrent chapter edit split the counts.
    // The caller still verifies the total, previous tail and revision.
    const second = await this.readShelfBatch(offset)
    if (!consistentShelfBatch(second, offset)) throw invalid()
    return second
  }

  private async readShelfBatch(offset: number): Promise<SuwayomiShelfBatch> {
    const batch = await this.run<SuwayomiShelfBatch>(`query($offset:Int!, $first:Int!){
      result:mangas(condition:{inLibrary:true},first:$first,offset:$offset,order:[{by:ID}]){
        totalCount pageInfo{hasNextPage} nodes{${CARD} status genre source{${SOURCE}}
          categories{nodes{${CATEGORY}}} ${SHELF_FACTS}}}}`, { offset, first: 200 })
    this.ensureCurrent()
    if (!Number.isSafeInteger(batch.totalCount) || batch.totalCount < 0 ||
      typeof batch.pageInfo?.hasNextPage !== 'boolean') throw invalid()
    nodes(batch).forEach((manga: SuwayomiShelfWork): void => {
      checkedManga(manga)
      if (!manga.inLibrary || !hasShelfFacts(manga)) throw invalid()
    })
    return batch
  }

  async library(page: number, categoryId?: number, search: string = '', offset?: number,
    tail?: number): Promise<LibraryResults> {
    const key = page === 1 && !search && !offset ? this.previewKey(undefined, undefined, categoryId) : ''
    const revision = this.beginPreview(key)
    const condition: LibraryCondition = { inLibrary: true }
    // Category 0 is virtual. CategoryType.mangas includes unassigned titles,
    // but condition.categoryIds: [0] matches no category membership rows.
    const filter: LibraryFilter = {}
    if (categoryId === 0) filter.categoryId = { isNull: true }
    else if (categoryId !== undefined) condition.categoryIds = [categoryId]
    // r2373 also treats % and _ as wildcards for includesInsensitive.
    // A user-entered title is literal, including any escape characters.
    if (search) filter.title = { likeInsensitive: '%' + search.replace(/[\\%_]/g, '\\$&') + '%' }
    const start = offset ?? (page - 1) * PAGE_SIZE
    const overlap = tail === undefined ? 0 : 1
    const variables: GraphVariables = { condition, first: PAGE_SIZE + overlap, offset: start - overlap }
    if (filter.title || filter.categoryId) variables.filter = filter
    const result = await this.run<CountedPage<SuwayomiManga>>(`query($condition:MangaConditionInput!,
      $filter:MangaFilterInput,$first:Int!,$offset:Int!){result:mangas(condition:$condition,filter:$filter,
      first:$first,offset:$offset,order:[{by:TITLE},{by:ID}]){totalCount nodes{${CARD} source{${SOURCE}}} pageInfo{hasNextPage}}}`, variables)
    const mangas = nodes(result).map(checkedManga)
    if (typeof result.pageInfo?.hasNextPage !== 'boolean') throw invalid()
    checkWindow(mangas.map((row: SuwayomiManga): number => row.id), start, result.totalCount,
      result.pageInfo.hasNextPage, tail)
    const rows: LibraryResults = { mangas: mangas.slice(overlap), hasNextPage: result.pageInfo.hasNextPage,
      totalCount: result.totalCount }
    this.remember(key, revision, rows)
    return rows
  }

  private observeMembership(row: SuwayomiManga, read: DetailRead): SuwayomiManga {
    const work = row as SuwayomiShelfWork
    const complete = work.inLibrary && hasShelfFacts(work) && consistentCounts(work)
    return this.updatedMembership(row, complete ? work : undefined, read)
  }

  async manga(id: number): Promise<SuwayomiManga> {
    const read = this.beginDetailRead(id)
    try {
      const row = checkedManga(await this.run<SuwayomiManga>(`query($id:Int!){
        result:manga(id:$id){${DETAIL} ${SHELF_FACTS}}}`, { id }))
      this.ensureCurrent()
      if (row.id !== id) throw invalid()
      return this.observeMembership(row, read)
    } finally {
      this.detailReads.delete(read)
    }
  }

  async chapters(id: number, selected?: number[], allowMissing: boolean = false): Promise<SuwayomiChapter[]> {
    return this.chapterRows(id, selected, allowMissing)
  }

  private async chapterRows(id: number, selected: number[] | undefined, allowMissing: boolean,
    onStatus?: (status: SuwayomiQueue, unavailable: boolean) => void, beforeDelete: boolean = false): Promise<SuwayomiChapter[]> {
    if (selected && selected.length === 0) return []
    const owner = onStatus || beforeDelete ? 'owner:manga(id:$id){id sourceId source{id}}' : ''
    const extra = onStatus ? `${owner} status:downloadStatus{${DOWNLOADS}}` : owner
    const data = selected ? await this.queryData<SuwayomiNodes<SuwayomiChapter>>(
      `query($id:Int!,$ids:[Int!]!){result:chapters(condition:{mangaId:$id},filter:{id:{in:$ids}}){nodes{${CHAPTER}}} ${extra}}`,
      { id, ids: selected }) : await this.queryData<SuwayomiNodes<SuwayomiChapter>>(
      `query($id:Int!){result:chapters(condition:{mangaId:$id},order:[{by:SOURCE_ORDER}]){nodes{${CHAPTER}}}}`, { id })
    const wanted = selected ? new Set<number>(selected) : undefined
    const chapters = nodes(data.result).map((row: SuwayomiChapter): SuwayomiChapter => {
      if (wanted && !wanted.delete(row.id)) throw invalid()
      return checkedChapter(row, id)
    })
    if (!allowMissing && wanted && wanted.size > 0) throw invalid()
    if (beforeDelete && chapters.some((row: SuwayomiChapter): boolean => row.isDownloaded)) {
      // r2373 derives the folder from source.toString(). A stub uses the
      // numeric ID instead of the old folder name. Deleting via that stub
      // can clear the flag while leaving files behind on the server.
      if (data.owner?.id !== id || !data.owner.sourceId) throw invalid()
      if (data.owner.sourceId === SUWAYOMI_LOCAL_SOURCE_ID) throw new PrivateLibraryRequestError('server_operation')
      if (data.owner.source?.id !== data.owner.sourceId) throw new PrivateLibraryRequestError('source_unavailable')
    }
    if (onStatus) {
      if (!data.status || data.owner?.id !== id || !data.owner.sourceId) throw invalid()
      onStatus(data.status, data.owner.source === null && data.owner.sourceId !== SUWAYOMI_LOCAL_SOURCE_ID)
      if (data.owner.sourceId === SUWAYOMI_LOCAL_SOURCE_ID) return []
    }
    return chapters
  }

  async details(id: number, refresh: boolean, display: boolean = true,
    onSourceFailure?: (failure: PrivateLibraryRequestError) => void): Promise<SuwayomiDetails> {
    // Shelf checks overlap ordinary detail requests. A later confirmed
    // catalogue wins over a slow one, while category changes update only
    // membership. Failed requests never supersede usable chapters.
    const read = this.beginDetailRead(id)
    try {
      let response: SuwayomiDetails
      try {
        response = await this.readDetails(read, refresh, display && !!onSourceFailure)
      } catch (error) {
        if (this.closed) throw error as Error
        if (read.newer) response = read.newer
        else if (error instanceof WorkPageResolutionError) response = await this.storedDetails(id, false)
        else throw error as Error
      }
      if (this.closed) throw new PrivateLibraryRequestError('credentials')
      const details = read.newer ?? response
      if (!read.newer || read.membership) this.observeMembership(details.manga, read)
      // A successful read of stored chapters can refresh Web edits, but
      // cannot turn a concurrent source update into a successful check.
      if (!read.newer && !read.superseded) {
        this.detailReads.forEach((other: DetailRead): void => {
          if (other.id !== id || other.order >= read.order) return
          other.superseded = true
          if (!read.sourceFailure) other.newer = details
        })
      }
      // Don't let a whole-shelf check evict the user's recent details.
      if (!read.superseded && (display || this.detailFrames.has(id))) this.rememberDetails(details)
      const failure = read.newer ? undefined : read.sourceFailure
      if (failure && failure.kind !== 'source_failed') {
        onSourceFailure?.(failure)
      } else if (details.manga.source === null && details.manga.sourceId &&
        details.manga.sourceId !== SUWAYOMI_LOCAL_SOURCE_ID) {
        // A fresh null source is more specific than a generic fetch error.
        onSourceFailure?.(new PrivateLibraryRequestError('source_unavailable'))
      } else if (failure) onSourceFailure?.(failure)
      return details
    } finally {
      this.detailReads.delete(read)
    }
  }

  private async storedDetails(id: number, withPage: boolean = true): Promise<SuwayomiDetails> {
    // Only the root chapters query supports SOURCE_ORDER. An absent or
    // partial catalogue must never trigger a source refresh.
    const data = await this.queryData<SuwayomiManga>(`query($id:Int!){
        result:manga(id:$id){${withPage ? this.workFields : DETAIL} ${this.onMembership ? SHELF_FACTS : 'chapters{totalCount}'}}
        catalogue:chapters(condition:{mangaId:$id},order:[{by:SOURCE_ORDER}]){nodes{${CHAPTER}}}}`, { id })
    if (!data.catalogue) throw invalid()
    return checkedDetails({ manga: data.result, chapters: nodes(data.catalogue) }, id)
  }

  // A migration must see this exact server read, including an empty or
  // uninstalled source. Do not overlay preview membership, trigger a source
  // fetch, or reconcile the phone's retained chapters into this catalogue.
  migrationCatalogue(id: number): Promise<SuwayomiDetails> {
    return this.withMigrationCatalogue<SuwayomiDetails>(id,
      (result: SuwayomiDetails): Promise<SuwayomiDetails> => Promise.resolve(result))
  }

  async withMigrationCatalogue<T>(id: number,
    use: (frame: SuwayomiDetails, current: () => void) => Promise<T>): Promise<T> {
    const read = this.beginDetailRead(id)
    try {
      const result = await this.storedDetails(id, false)
      this.checkMigrationRead(read)
      return await use(result, (): void => this.checkMigrationRead(read))
    } finally {
      this.detailReads.delete(read)
    }
  }

  private checkMigrationRead(read: DetailRead): void {
    this.ensureCurrent()
    if (read.newer || read.superseded || read.membership) throw new Error('migration_source_changed')
  }

  private publishMigration(frame: SuwayomiDetails, read: DetailRead): void {
    const old = this.detailFrames.get(read.id)
    if (old?.manga.sourceId === frame.manga.sourceId) frame.manga.realUrl = old?.manga.realUrl
    this.observeMembership(frame.manga, read)
    if (old) this.rememberDetails(frame)
    this.detailReads.forEach((other: DetailRead): void => {
      if (other.id === read.id && other.order < read.order) {
        other.superseded = true
        other.newer = frame
      }
    })
  }

  // The server has no all-or-nothing cross-work mutation. Read both sides
  // together and keep both reads registered through the last authorised POST.
  // A newer detail or membership receipt invalidates the whole decision.
  async confirmMigration(id: number, targetId: number, check: () => void,
    verify: (original: SuwayomiDetails, target: SuwayomiDetails) => boolean, removing: () => void): Promise<void> {
    if (id === targetId) throw new Error('migration_same_manga')
    const source = this.beginDetailRead(id)
    const target = this.beginDetailRead(targetId)
    const active = (): void => {
      check()
      this.checkMigrationRead(source)
      this.checkMigrationRead(target)
    }
    try {
      const fields = DETAIL + ' ' + (this.onMembership ? SHELF_FACTS : 'chapters{totalCount}')
      const data = await this.queryData<SuwayomiManga>(`query($id:Int!,$targetId:Int!){
        result:manga(id:$id){${fields}}
        catalogue:chapters(condition:{mangaId:$id},order:[{by:SOURCE_ORDER}]){nodes{${CHAPTER}}}
        target:manga(id:$targetId){${fields}}
        targetChapters:chapters(condition:{mangaId:$targetId},order:[{by:SOURCE_ORDER}]){nodes{${CHAPTER}}}}`,
        { id, targetId })
      active()
      if (!data.catalogue || !data.target || !data.targetChapters) throw invalid()
      const before = checkedDetails({ manga: data.result, chapters: nodes(data.catalogue) }, id)
      const after = checkedDetails({ manga: data.target, chapters: nodes(data.targetChapters) }, targetId)
      const remove = verify(before, after)
      this.publishMigration(before, source)
      this.publishMigration(after, target)
      this.invalidateLibrary()
      if (remove) {
        // Both in-library flags were just read even if a previous favourite
        // mutation lost its receipt. Avoid an intervening unguarded re-read.
        this.unverifiedFavorites.delete(id)
        await this.setLibrary(id, false, undefined, (): void => { active(); removing() })
        // This request invalidates our own original read. A concurrent
        // removal of the target must still prevent a success report. A Web
        // edit may not have reached this client, so read membership too.
        check()
        this.checkMigrationRead(target)
        const saved = await this.manga(targetId)
        check()
        if (!saved.inLibrary || saved.sourceId !== after.manga.sourceId) throw new Error('migration_source_changed')
      }
    } finally {
      this.detailReads.delete(source)
      this.detailReads.delete(target)
    }
  }

  private async readDetails(read: DetailRead, refresh: boolean, allowStored: boolean): Promise<SuwayomiDetails> {
    const id = read.id
    const stored = refresh ? undefined : await this.storedDetails(id)
    if (read.newer) return read.newer
    if (stored?.chapters.length) return stored
    try {
      return checkedDetails(await this.run<SuwayomiDetails>(`mutation($id:Int!){
        result:fetchMangaAndChapters(input:{id:$id,fetchManga:true,fetchChapters:true}){
          manga{${this.workFields} ${this.onMembership ? SHELF_FACTS : 'chapters{totalCount}'}} chapters{${CHAPTER}}}}`, { id }), id)
    } catch (error) {
      if (!allowStored || read.newer || !(error instanceof PrivateLibraryRequestError) ||
        (error.kind !== 'source_missing' && error.kind !== 'source_unavailable' &&
          error.kind !== 'source_failed')) throw error as Error
      // Never accept a partial mutation or issue it again. The independent
      // library query owns progress, bookmarks and membership even if the
      // extension has gone away since these chapters were saved.
      read.sourceFailure = error
      // A separately verified zero count also owns the current membership.
      // Locally completed downloads remain readable via retainSuwayomiChapters.
      return stored ?? await this.storedDetails(id)
    }
  }

  async pages(id: number, manga: number): Promise<SuwayomiPagePlan> {
    const plan = await this.run<SuwayomiPagePlan>(`mutation($id:Int!){
      result:fetchChapterPages(input:{chapterId:$id}){pages chapter{${CHAPTER}}}}`, { id })
    if (checkedChapter(plan.chapter, manga).id !== id) throw invalid()
    return plan
  }

  async updateChapter(id: number, manga: number, patch: SuwayomiChapterPatch,
    beforeSend?: () => void): Promise<SuwayomiChapter> {
    const result = await this.run<ChapterResult>(`mutation($id:Int!,$patch:UpdateChapterPatchInput!){
      result:updateChapter(input:{id:$id,patch:$patch}){chapter{${CHAPTER}}}}`, { id, patch }, beforeSend)
    if (result.chapter?.id !== id) throw invalid()
    this.releaseRequest++
    this.releaseRows = undefined
    return this.checkedChange(result.chapter, manga, patch)
  }

  // Batch only identical changes. Every returned chapter must still belong
  // to this manga and match the requested fields before it can be acknowledged.
  async updateChapters(ids: number[], manga: number, patch: SuwayomiChapterPatch,
    beforeSend?: () => void): Promise<SuwayomiChapter[]> {
    if (!ids.length) return []
    if (ids.length === 1) return [await this.updateChapter(ids[0], manga, patch, beforeSend)]
    this.releaseRequest++
    this.releaseRows = undefined
    const result = await this.run<ChapterBatchResult>(`mutation($ids:[Int!]!,$patch:UpdateChapterPatchInput!){
      result:updateChapters(input:{ids:$ids,patch:$patch}){chapters{${CHAPTER}}}}`, { ids, patch }, beforeSend)
    if (!Array.isArray(result.chapters) || result.chapters.length !== ids.length) throw invalid()
    const wanted = new Set<number>(ids)
    return result.chapters.map((row: SuwayomiChapter): SuwayomiChapter => {
      if (!wanted.delete(row.id)) throw invalid()
      return this.checkedChange(row, manga, patch)
    })
  }

  private checkedChange(chapter: SuwayomiChapter, manga: number, patch: SuwayomiChapterPatch): SuwayomiChapter {
    const row = checkedChapter(chapter, manga)
    if ((patch.isRead !== undefined && row.isRead !== patch.isRead) ||
      (patch.isBookmarked !== undefined && row.isBookmarked !== patch.isBookmarked) ||
      (patch.lastPageRead !== undefined && row.lastPageRead !== patch.lastPageRead)) throw invalid()
    return row
  }

  async setLibrary(id: number, inLibrary: boolean,
    onConflict?: (current: SuwayomiManga) => void, beforeSend?: () => void): Promise<SuwayomiManga> {
    // A lost receipt followed by a failed read leaves the actual favorite
    // unknown. The next explicit attempt must read this account first. An
    // empty chapter list is valid and never authorizes a source refresh.
    if (this.unverifiedFavorites.has(id)) {
      const current = await this.manga(id)
      this.unverifiedFavorites.delete(id)
      if (current.inLibrary === inLibrary) return current
    }
    this.invalidateLibrary()
    const write = this.beginDetailRead(id)
    let sent: boolean = false
    const authorize = (): void => {
      beforeSend?.()
      sent = true
    }
    let manga: SuwayomiShelfWork
    try {
      const result = await this.run<LibraryMembershipResult>(`mutation($id:Int!,$value:Boolean!){
        result:updateManga(input:{id:$id,patch:{inLibrary:$value}}){manga{${DETAIL} ${SHELF_FACTS}}}}`, { id, value: inLibrary }, authorize)
      manga = result.manga
      // A Web edit may have overtaken the receipt. Resolve the conflict
      // with a read, not another mutation or a stale favourite marker.
      if (write.membership || checkedManga(manga).id !== id || manga.inLibrary !== inLibrary) throw invalid()
    } catch (_error) {
      if (!sent && beforeSend) throw _error as Error
      this.ensureCurrent()
      this.unverifiedFavorites.add(id)
      const current = await this.manga(id)
      this.unverifiedFavorites.delete(id)
      if (current.inLibrary !== inLibrary) {
        onConflict?.(current)
        throw new Error('favorite_not_changed')
      }
      return current
    } finally {
      this.detailReads.delete(write)
    }
    const complete = inLibrary && hasShelfFacts(manga) && consistentCounts(manga)
    return this.updatedMembership(manga, complete ? manga : undefined)
  }

  // The native picker commits one delta on confirmation. Category zero is
  // virtual and is never sent as a real membership.
  async setCategories(id: number, added: number[], removed: number[],
    onConflict?: (current: SuwayomiManga) => void, beforeSend?: () => void): Promise<SuwayomiManga> {
    if (!positive(id) || !added.length && !removed.length ||
      added.concat(removed).some((category: number): boolean => !positive(category)) ||
      added.some((category: number): boolean => removed.includes(category))) throw invalid()
    const patch: CategoryPatch = {}
    if (added.length) patch.addToCategories = added
    if (removed.length) patch.removeFromCategories = removed
    const saved = (manga: SuwayomiManga): boolean => {
      if (manga.id !== id || !manga.inLibrary || !manga.categories || !Array.isArray(manga.categories.nodes)) return false
      const memberships = new Set(manga.categories.nodes.map((item: SuwayomiCategory): number => item.id))
      return added.every((item: number): boolean => memberships.has(item)) &&
        removed.every((item: number): boolean => !memberships.has(item))
    }
    const write = this.beginDetailRead(id)
    let sent: boolean = false
    const authorize = (): void => {
      beforeSend?.()
      sent = true
    }
    let manga: SuwayomiManga
    try {
      const result = await this.run<MangaResult>(`mutation($id:Int!,$patch:UpdateMangaCategoriesPatchInput!){
        result:updateMangaCategories(input:{id:$id,patch:$patch}){manga{${DETAIL}}}}`, { id, patch }, authorize)
      manga = checkedManga(result.manga)
      if (write.membership || !saved(manga)) throw invalid()
    } catch (_error) {
      if (!sent && beforeSend) throw _error as Error
      // Both pickers must resolve a lost receipt before deciding to keep the
      // draft. Read just this book, never replay the write or compare unrelated
      // categories another client may have changed in the meantime.
      try {
        manga = await this.manga(id)
        if (!Array.isArray(manga.categories?.nodes)) throw invalid()
      } catch (_readError) {
        throw new Error('category_unconfirmed')
      }
      if (!saved(manga)) {
        // The picker can outlive its detail preview. A successful read
        // still owns the cloud button even when the write was rejected.
        onConflict?.(manga)
        throw new Error('category_not_saved')
      }
      return manga
    } finally {
      this.detailReads.delete(write)
    }
    return this.updatedMembership(manga)
  }

  async sources(): Promise<SuwayomiSource[]> {
    const ticket = ++this.sourceRequest
    const rows = nodes(await this.run<SuwayomiNodes<SuwayomiSource>>(`{result:sources(order:[{by:NAME}]){nodes{${SOURCE}}}}`))
    this.ensureCurrent()
    if (this.sourceRequest === ticket) this.sourceRows = rows
    return rows
  }

  knownFilters(id: string): SuwayomiFilter[] | undefined {
    return this.sourceFilters.get(id)
  }

  async filters(id: string): Promise<SuwayomiFilter[]> {
    const ticket = ++this.filterSequence
    this.filterRequests.set(id, ticket)
    const result = await this.run<SuwayomiSource>(`query($id:LongString!){result:source(id:$id){${SOURCE}
      filters{${FILTER} ... on GroupFilter { name filters { ${FILTER} } }}}}`, { id })
    if (result.id !== id || !Array.isArray(result.filters)) throw invalid()
    this.ensureCurrent()
    if (this.filterRequests.get(id) !== ticket) throw invalid()
    this.filterRequests.delete(id)
    const previous = this.sourceFilters.get(id)
    if (previous && JSON.stringify(previous) === JSON.stringify(result.filters)) return previous
    this.sourceFilters.delete(id)
    this.sourceFilters.set(id, result.filters)
    if (this.sourceFilters.size > 12) this.sourceFilters.delete(Array.from(this.sourceFilters.keys())[0])
    return result.filters
  }

  async browse(source: string, type: SuwayomiListing, page: number, query: string = '',
    changes: SuwayomiFilterChange[] = []): Promise<SuwayomiResults> {
    const key = page === 1 && type !== 'SEARCH' ? this.previewKey(source, type) : ''
    const revision = this.beginPreview(key)
    const input: SourceInput = { source, type, page }
    if (type === 'SEARCH') {
      input.query = query
      input.filters = changes
    }
    const result = await this.run<SuwayomiResults>(`mutation($input:FetchSourceMangaInput!){
      result:fetchSourceManga(input:$input){mangas{${CARD} sourceId} hasNextPage}}`, { input })
    if (!Array.isArray(result.mangas) || typeof result.hasNextPage !== 'boolean') throw invalid()
    result.mangas.forEach(checkedManga)
    this.remember(key, revision, result)
    return result
  }

  async extensions(refresh: boolean, verifyOnly: boolean = false): Promise<SuwayomiExtension[]> {
    const ticket = ++this.extensionRequest
    // A lost installation receipt only needs a query. Fetching new offers
    // from the repositories is a separate operation, possibly still due.
    const fetch = !verifyOnly && (refresh || this.extensionRefreshDue)
    const rows = fetch ? (await this.run<ExtensionsResult>(
      `mutation{result:fetchExtensions(input:{}){extensions{${EXTENSION_WITH_STORE}}}}`)).extensions :
      nodes(await this.run<SuwayomiNodes<SuwayomiExtension>>(`{result:extensions{nodes{${EXTENSION_WITH_STORE}}}}`))
    if (!Array.isArray(rows)) throw invalid()
    this.ensureCurrent()
    if (ticket === this.extensionRequest) {
      this.extensionRows = rows
      if (fetch) this.storesChanged = false
    }
    return rows
  }

  async extension(pkg: string): Promise<SuwayomiExtension> {
    const result = await this.run<SuwayomiExtension>(`query($id:String!){result:extension(pkgName:$id){
      ${EXTENSION_WITH_STORE} source{nodes{${SOURCE}}}}}`, { id: pkg })
    if (result.pkgName !== pkg) throw invalid()
    return result
  }

  // Store descriptors may resolve to a different index. Only a server
  // receipt can establish that link. It stays with this connection when
  // the user leaves the editor and is forgotten when the index disappears.
  storeAddress(url: string): string {
    return this.storeAdds.get(suwayomiStoreKey(url))?.accepted ?? url
  }

  unresolvedStoreAdd(url: string): boolean {
    const attempt = this.storeAdds.get(suwayomiStoreKey(url))
    return attempt !== undefined && !attempt.accepted
  }

  // Resolving a missing source is a read. It must neither refresh offers
  // nor consume a pending store addition's first recovery read.
  async extensionIndices(): Promise<SuwayomiExtensionStore[]> {
    return nodes(await this.run<SuwayomiNodes<SuwayomiExtensionStore>>(
      '{result:extensionStores{nodes{indexUrl name isLegacy extensionListUrl}}}'))
  }

  async extensionStores(): Promise<SuwayomiExtensionStore[]> {
    const ticket = ++this.storeRequest
    const rows = nodes(await this.run<SuwayomiNodes<SuwayomiExtensionStore>>(
      '{result:extensionStores{nodes{indexUrl name}}}'))
    this.ensureCurrent()
    if (ticket === this.storeRequest) {
      this.storeRows = rows
      this.storeAdds.forEach((attempt: StoreAddition, url: string): void => {
        if (attempt.pending) return
        const accepted = attempt.accepted
        if (accepted) {
          if (!rows.some((row: SuwayomiExtensionStore): boolean => sameSuwayomiStore(row.indexUrl, accepted))) {
            this.storeAdds.delete(url)
          }
        } else if (rows.some((row: SuwayomiExtensionStore): boolean => sameSuwayomiStore(row.indexUrl, url))) {
          this.storeAdds.delete(url)
        } else {
          // Only the first successful read after a lost receipt can identify
          // possible redirects. Later unrelated additions must not keep a
          // removed candidate blocked, and are never evidence for removal.
          const candidates = attempt.candidates
          attempt.candidates = rows.map((row: SuwayomiExtensionStore): string => row.indexUrl)
            .filter((index: string): boolean => candidates === undefined ?
              !attempt.before.some((old: string): boolean => sameSuwayomiStore(old, index)) :
              candidates.some((old: string): boolean => sameSuwayomiStore(old, index)))
          attempt.before = []
          if (!attempt.candidates.length) this.storeAdds.delete(url)
        }
      })
    }
    return rows
  }

  async changeStore(indexUrl: string, add: boolean): Promise<string> {
    const input: StoreInput = { indexUrl: indexUrl.trim() }
    if (!validSuwayomiStoreUrl(input.indexUrl)) throw invalid()
    const key = suwayomiStoreKey(input.indexUrl)
    if (add && this.storeAdds.has(key)) throw invalid()
    const mutation = add ? 'addExtensionStore' : 'removeExtensionStore'
    const type = add ? 'AddExtensionStoreInput!' : 'RemoveExtensionStoreInput!'
    const ticket = ++this.storeRequest
    this.extensionRequest++
    this.storesChanged = true
    const attempt: StoreAddition = { pending: true,
      before: this.storeRows?.map((row: SuwayomiExtensionStore): string => row.indexUrl) ?? [] }
    if (add) this.storeAdds.set(key, attempt)
    try {
      const result = await this.run<ExtensionStoreResult>(`mutation($input:${type}){
        result:${mutation}(input:$input){extensionStore{name indexUrl}}}`, { input })
      if (add && !result.extensionStore?.indexUrl) throw invalid()
      if (add) {
        attempt.accepted = result.extensionStore?.indexUrl
        attempt.before = []
      }
      if (ticket === this.storeRequest) this.storeRows = undefined
      this.extensionRows = undefined
      return result.extensionStore?.indexUrl ?? input.indexUrl
    } finally {
      attempt.pending = false
    }
  }

  async changeExtension(id: string, action: SuwayomiExtensionAction): Promise<void> {
    const patch: Record<string, Object> = {}
    patch[action] = true
    this.sourceRequest++
    this.extensionRequest++
    this.sourceRows = undefined
    this.sourceFilters.clear()
    this.filterRequests.clear()
    this.extensionRows = undefined
    this.previews.clear()
    this.revisions.clear()
    const result = await this.run<ExtensionResult>(`mutation($id:String!,$patch:UpdateExtensionPatchInput!){
      result:updateExtension(input:{id:$id,patch:$patch}){extension{${EXTENSION}}}}`, { id, patch })
    const row = result.extension
    if ((row && row.pkgName !== id) || (action === 'uninstall' ? row?.isInstalled :
      (!row?.isInstalled || (action === 'update' && row.hasUpdate)))) throw invalid()
  }

  // Suwayomi removes FINISHED tasks immediately. A disappearing ID could
  // also be a cancellation. Only isDownloaded is a receipt, including for
  // very short tasks that were never present in a poll.
  private rememberQueue(ticket: number, raw: SuwayomiQueue): SuwayomiQueue {
    this.ensureCurrent()
    const tasks = checkedQueue(raw).queue.filter((row: SuwayomiDownload): boolean => row.state !== 'FINISHED')
    const live: SuwayomiQueue = { state: raw.state, queue: tasks }
    if (ticket !== this.queueRequest) return live
    const present = new Set(tasks.map((row: SuwayomiDownload): number => row.chapter.id))
    for (const row of this.queueFrame?.queue ?? []) {
      if (!present.has(row.chapter.id)) this.departed.set(row.chapter.id, ticket)
    }
    for (const row of raw.queue) {
      if (row.state === 'FINISHED') this.departed.set(row.chapter.id, ticket)
      else this.departed.delete(row.chapter.id)
    }
    this.queueFrame = live
    return live
  }

  // ID is a stable cursor even when a later refresh finds more completed
  // chapters. FETCHED_AT describes discovery, not the time of download.
  private async downloadedPage(before?: number, ids?: number[]): Promise<SuwayomiCompletedPage> {
    const where = ids ? 'id:{in:$ids},' : before ? 'id:{lessThan:$id},' : ''
    const vars = ids ? ',$ids:[Int!]!' : before ? ',$id:Int!' : ''
    const data = await this.run<SuwayomiNodes<DownloadedChapter>>(
      'query($first:Int!' + vars + '){result:chapters(first:$first,filter:{' + where +
      'isDownloaded:{equalTo:true}},order:[{by:ID,byType:DESC}]){' +
      'pageInfo{hasNextPage} nodes{id name isDownloaded manga{id title}}}}', { first: ids?.length ?? PAGE_SIZE, id: before, ids })
    this.ensureCurrent()
    if (typeof data.pageInfo?.hasNextPage !== 'boolean' ||
      (data.pageInfo.hasNextPage && (ids || !data.nodes?.length))) throw invalid()
    let last = before
    const rows = nodes(data).map((row: DownloadedChapter): SuwayomiDownload => {
      if (!positive(row.id) || !positive(row.manga?.id) || !row.manga.title || !row.name || row.isDownloaded !== true ||
        (last !== undefined && row.id >= last) || (ids && !ids.includes(row.id))) throw invalid()
      last = row.id
      const chapter: SuwayomiDownloadChapter = { id: row.id, name: row.name }
      const item: SuwayomiDownload = { chapter,
        manga: row.manga, state: 'FINISHED', progress: 1, tries: 0, position: -1 }
      return item
    })
    return { rows, before: data.pageInfo.hasNextPage ? last : undefined }
  }

  /** @throws 只重试已下载记录读取，不能重放刚才的入队或取消操作。 */
  async completedDownloads(mode: 'refresh' | 'poll' | 'more'): Promise<SuwayomiCompletedPage> {
    const current = this.completedFrame
    if (current && ((mode === 'poll' && !this.departed.size) || (mode === 'more' && !current.before))) return current
    const ticket = ++this.completedRequest
    const changed = new Map(this.departed)
    const first = current && mode !== 'refresh' ? current : await this.downloadedPage()
    let before = first.before
    const rows = new Map<number, SuwayomiDownload>()
    for (const row of first.rows) rows.set(row.chapter.id, row)
    // Maintain the contiguous cursor on return from a deep chapter. A
    // recently finished task may already be in an as-yet-unvisited page.
    const previousRange = (current?.rows.length ?? 0) - this.recentCompleted.size
    const wanted = mode === 'more' ? rows.size + 1 : mode === 'refresh' ? previousRange : 0
    while (before && rows.size < wanted) {
      const part = await this.downloadedPage(before)
      if (ticket !== this.completedRequest) throw invalid()
      for (const row of part.rows) rows.set(row.chapter.id, row)
      before = part.before
    }
    const candidates = new Set(Array.from(changed.keys()))
    // A just-finished low ID can be far beyond the loaded range. Retain its
    // row across a detail round trip until the cursor reaches it or it is
    // explicitly absent from the server's completed chapters.
    if (mode === 'refresh') for (const key of Array.from(this.recentCompleted)) candidates.add(key)
    const ids = Array.from(candidates).filter((id: number): boolean =>
      mode !== 'refresh' || (!!before && id < before && !rows.has(id)))
    const extra = new Map<number, SuwayomiDownload>()
    for (let i = 0; i < ids.length; i += 200) {
      const result = await this.downloadedPage(undefined, ids.slice(i, i + 200))
      if (ticket !== this.completedRequest) throw invalid()
      for (const row of result.rows) extra.set(row.chapter.id, row)
    }
    for (const id of ids) if (!extra.has(id)) rows.delete(id)
    for (const row of Array.from(rows.values())) extra.set(row.chapter.id, row)
    for (const row of this.queueFrame?.queue ?? []) extra.delete(row.chapter.id)
    const page: SuwayomiCompletedPage = { rows: Array.from(extra.values()), before }
    this.ensureCurrent()
    if (ticket === this.completedRequest) {
      this.completedFrame = page
      this.recentCompleted = new Set(Array.from(extra.keys()).filter((id: number): boolean =>
        before !== undefined && id < before))
      changed.forEach((value: number, id: number): void => {
        if (this.departed.get(id) === value) this.departed.delete(id)
      })
    }
    return page
  }

  async enqueue(ids: number[]): Promise<SuwayomiQueue> {
    if (!ids.length || ids.some((id: number): boolean => !Number.isSafeInteger(id) || id <= 0)) throw invalid()
    const ticket = ++this.queueRequest
    for (const id of ids) this.departed.set(id, ticket)
    const input: DownloadIdsInput = { ids: ids }
    const result = await this.run<QueueResult>(
      `mutation($input:EnqueueChapterDownloadsInput!){result:enqueueChapterDownloads(input:$input){downloadStatus{${DOWNLOADS}}}}`,
      { input })
    return this.rememberQueue(ticket, result.downloadStatus)
  }

  // Preview and commit must both exclude stopped, running and completed
  // items. A stale chapter badge alone cannot determine a confirmation count.
  async missingDownloads(manga: number, ids: number[], active: () => boolean,
    allowDetached: boolean = false, unreadOnly: boolean = false): Promise<number[]> {
    const unique = Array.from(new Set(ids))
    if (!unique.length) return []
    // Query queue and chapters together both before confirmation and on
    // commit. Two network round trips let a finishing task disappear between
    // reads. Another client can still enqueue after the server takes the snapshot.
    if (!active()) return []
    const ticket = ++this.queueRequest
    const queued = new Set<number>()
    let sourceUnavailable = false
    const fresh = await this.chapterRows(manga, unique, allowDetached, (status: SuwayomiQueue, unavailable: boolean): void => {
      sourceUnavailable = unavailable
      for (const task of this.rememberQueue(ticket, status).queue) queued.add(task.chapter.id)
    })
    if (!active() || !fresh.length) return []
    // Detail may retain a downloaded phone chapter after the server has
    // removed it. Only an explicitly returned chapter is eligible for enqueue.
    const available = new Set(fresh.filter((row): boolean => !row.isDownloaded && (!unreadOnly || !row.isRead))
      .map((row): number => row.id))
    const requested = unique.filter((id: number): boolean => available.has(id) && !queued.has(id))
    // Existing jobs and downloads can outlive an extension. Only block a
    // new enqueue for an unavailable source, never reading or removing files.
    if (sourceUnavailable && requested.length) throw new PrivateLibraryRequestError('source_unavailable')
    return requested
  }

  // Reconcile an uncertain enqueue against both places it may have landed.
  async enqueueMissing(manga: number, ids: number[], active: () => boolean, allowDetached: boolean = false,
    unreadOnly: boolean = false): Promise<number> {
    const wanted = await this.missingDownloads(manga, ids, active, allowDetached, unreadOnly)
    if (!wanted.length || !active()) return 0
    // A concurrent poll may own the latest UI frame. Only this request's
    // actual reply (or a direct read after reply loss) can confirm its writes.
    let receipt: SuwayomiQueue
    let uncertain = false
    try {
      receipt = await this.enqueue(wanted)
    } catch (error) {
      // A transport failure can follow a committed enqueue. Never repeat it.
      if (!active() || PrivateLibraryRequestError.isAccessDenied(error as Error) ||
        (error instanceof PrivateLibraryRequestError && error.kind === 'source_missing')) throw error as Error
      uncertain = true
      try {
        receipt = await this.queue()
      } catch (lookup) {
        throw new SuwayomiQueueChangeError(false, lookup as Error)
      }
    }
    const waiting = new Set(receipt.queue.map((item): number => item.chapter.id))
    const check = wanted.filter((id: number): boolean => !waiting.has(id))
    if (check.length) {
      let finished: SuwayomiChapter[]
      try {
        finished = await this.chapters(manga, check)
      } catch (lookup) {
        throw new SuwayomiQueueChangeError(false, lookup as Error)
      }
      if (finished.length !== check.length || finished.some((row): boolean => !row.isDownloaded)) {
        throw new SuwayomiQueueChangeError(!uncertain)
      }
    }
    return wanted.length
  }

  async queue(action?: SuwayomiQueueAction, id?: number, to?: number, ids?: number[]): Promise<SuwayomiQueue> {
    const ticket = ++this.queueRequest
    if (!action) {
      const queue = await this.run<SuwayomiQueue>(`{result:downloadStatus{${DOWNLOADS}}}`)
      return this.rememberQueue(ticket, queue)
    }
    const input: Record<string, Object> = {}
    // A global clear can erase a job queued by a second client even after
    // preflight. Ask Suwayomi to remove only the confirmed chapter IDs.
    const operation = action === 'clearDownloader' ? 'dequeueChapterDownloads' : action
    if (action === 'clearDownloader') {
      if (!ids?.length || ids.some((key: number): boolean => !positive(key))) throw invalid()
      input['ids'] = ids
    } else if (action === 'reorderChapterDownload') {
      if (id === undefined || to === undefined) throw invalid()
      input['chapterId'] = id
      input['to'] = to
    } else if (id !== undefined) {
      input['id'] = id
    }
    const type = operation.charAt(0).toUpperCase() + operation.slice(1) + 'Input'
    const response = await this.run<QueueResult>(
      `mutation($input:${type}!){result:${operation}(input:$input){downloadStatus{${DOWNLOADS}}}}`, { input })
    return this.rememberQueue(ticket, response.downloadStatus)
  }

  // Positions belong to the current *global* queue, even when a filter
  // hides some rows. Re-read by identity before writing and after a dropped
  // reply. A confirmation cannot cancel jobs added after the dialog opened.
  async changeQueue(action: SuwayomiQueueAction, active: () => boolean, id?: number, bottom: boolean = false,
    confirmed?: Set<number>): Promise<SuwayomiQueue> {
    const before = await this.queue()
    if (!active() || !before.queue.length) return before
    const task = before.queue.find((item: SuwayomiDownload): boolean => item.chapter.id === id)
    if ((action === 'startDownloader' && before.state === 'STARTED') ||
      (action === 'stopDownloader' && before.state === 'STOPPED')) return before
    if (action === 'clearDownloader' && before.queue.some((item): boolean => !confirmed?.has(item.chapter.id))) {
      throw new SuwayomiQueueChangeError(true)
    }
    if (action === 'dequeueChapterDownload' || action === 'enqueueChapterDownload' || action === 'reorderChapterDownload') {
      if (!task || (action === 'enqueueChapterDownload' && task.state !== 'ERROR')) return before
    }
    const to = action === 'reorderChapterDownload' ? bottom ? before.queue.length - 1 : 0 : undefined
    if (to !== undefined && task?.position === to) return before
    let writeError: Error | undefined
    try {
      await this.queue(action, id, to,
        action === 'clearDownloader' ? before.queue.map((item): number => item.chapter.id) : undefined)
    } catch (error) {
      // Never replay the write. The status may already reflect it.
      writeError = error as Error
    }
    let after: SuwayomiQueue
    try {
      after = await this.queue()
    } catch (error) {
      throw new SuwayomiQueueChangeError(false, error as Error)
    }
    const row = after.queue.find((item: SuwayomiDownload): boolean => item.chapter.id === id)
    if (action === 'clearDownloader' && after.queue.some((item): boolean => confirmed?.has(item.chapter.id) === true) ||
      action === 'startDownloader' && after.queue.length > 0 && after.state !== 'STARTED' ||
      action === 'stopDownloader' && after.state !== 'STOPPED' ||
      action === 'dequeueChapterDownload' && row !== undefined ||
      action === 'enqueueChapterDownload' && row?.state === 'ERROR' ||
      action === 'reorderChapterDownload' && row && row.position !== (bottom ? after.queue.length - 1 : 0)) {
      throw new SuwayomiQueueChangeError(true, writeError)
    }
    if (!row && task && (action === 'enqueueChapterDownload' || action === 'reorderChapterDownload')) {
      try {
        const finished = await this.chapters(task.manga.id, [task.chapter.id])
        if (finished[0].isDownloaded) return after
      } catch (error) {
        throw new SuwayomiQueueChangeError(false, error as Error)
      }
      throw new SuwayomiQueueChangeError(true, writeError)
    }
    return after
  }

  // A group write covers a subset of the live queue. Positions never move:
  // Suwayomi reorders one chapter at a time and has no cross-work transaction,
  // so a group keeps whatever order its tasks already hold.
  async changeQueueGroup(action: 'retry' | 'cancel', manga: number, ids: number[],
    active: () => boolean): Promise<SuwayomiQueue> {
    const wanted = Array.from(new Set(ids))
    if (!positive(manga) || !wanted.length || wanted.some((id: number): boolean => !positive(id))) throw invalid()
    const before = await this.queue()
    if (!active() || !before.queue.length) return before
    const tasks: SuwayomiDownload[] = []
    for (const id of wanted) {
      const task = before.queue.find((item: SuwayomiDownload): boolean => item.chapter.id === id)
      // A task that already left the queue belongs to another client's write.
      if (task === undefined) throw new SuwayomiQueueChangeError(true)
      // Never write for a work other than the one the caller listed.
      if (task.manga.id !== manga) throw invalid()
      if (action === 'retry' && task.state !== 'ERROR') throw new SuwayomiQueueChangeError(true)
      tasks.push(task)
    }
    let writeError: Error | undefined
    try {
      if (action === 'retry') await this.enqueue(wanted)
      else await this.queue('clearDownloader', undefined, undefined, wanted)
    } catch (error) {
      // Never replay the write. The status may already reflect it.
      if (PrivateLibraryRequestError.isAccessDenied(error as Error)) throw error as Error
      writeError = error as Error
    }
    let after: SuwayomiQueue
    try {
      after = await this.queue()
    } catch (error) {
      throw new SuwayomiQueueChangeError(false, error as Error)
    }
    const remaining = after.queue.filter((item: SuwayomiDownload): boolean => wanted.includes(item.chapter.id))
    if (action === 'cancel') {
      if (remaining.length > 0) throw new SuwayomiQueueChangeError(true, writeError)
      return after
    }
    if (remaining.some((item: SuwayomiDownload): boolean => item.state === 'ERROR')) {
      throw new SuwayomiQueueChangeError(true, writeError)
    }
    // A retried task that left the queue needs the same download receipt as any
    // other enqueue; vanishing from the queue alone is not proof.
    const waiting = new Set<number>(remaining.map((item: SuwayomiDownload): number => item.chapter.id))
    const gone = wanted.filter((id: number): boolean => !waiting.has(id))
    if (gone.length > 0) {
      let finished: SuwayomiChapter[]
      try {
        finished = await this.chapters(manga, gone)
      } catch (error) {
        throw new SuwayomiQueueChangeError(false, error as Error)
      }
      if (finished.length !== gone.length || finished.some((row: SuwayomiChapter): boolean => !row.isDownloaded)) {
        throw new SuwayomiQueueChangeError(writeError === undefined, writeError)
      }
    }
    return after
  }

  /** @throws 只核对同一作品的目标章。明确拒绝保留原因，回执失联后不重发删除。 */
  async deleteDownload(manga: number, id: number, active: () => boolean): Promise<boolean> {
    const current = await this.chapterRows(manga, [id], false, undefined, true)
    if (!active()) return false
    const changed = current[0].isDownloaded
    if (changed) {
      try {
        await this.run<Object>('mutation($id:Int!){result:deleteDownloadedChapter(input:{id:$id}){clientMutationId}}', { id })
      } catch (error) {
        if (PrivateLibraryRequestError.isAccessDenied(error as Error)) throw error as Error
        this.ensureCurrent()
      }
      // The mutation only echoes a client ID. Success and a lost receipt
      // both require the same readback, independent of unrelated chapters.
      let checked: SuwayomiChapter[]
      try {
        checked = await this.chapters(manga, [id])
      } catch (_error) {
        throw new Error('download_unconfirmed')
      }
      if (checked[0].isDownloaded) throw new Error('download_not_removed')
    }
    this.ensureCurrent()
    const cached = this.detailFrames.get(manga)?.chapters.find((row: SuwayomiChapter): boolean => row.id === id)
    if (cached) cached.isDownloaded = false
    ++this.completedRequest
    if (this.completedFrame) this.completedFrame = {
      rows: this.completedFrame.rows.filter((row: SuwayomiDownload): boolean => row.chapter.id !== id),
      before: this.completedFrame.before }
    this.departed.delete(id)
    this.recentCompleted.delete(id)
    return changed
  }

  private releaseQuery(unread: boolean, fields: string, selected: boolean = false): string {
    return `query($first:Int!,$offset:Int!${selected ? ',$ids:[Int!]!' : ''}){
      result:chapters(filter:{${selected ? 'id:{in:$ids},' : ''}inLibrary:{equalTo:true}${unread ? ',isRead:{equalTo:false}' : ''}},first:$first,offset:$offset,
      order:[{by:FETCHED_AT,byType:DESC},{by:ID,byType:DESC}]){
        ${fields} pageInfo{hasNextPage}}}`
  }

  /** @throws 同一范围的章节顺序或分页异常时不发布不完整的全选。 */
  async releaseKeys(offset: number, unread: boolean, ids?: number[], tail?: number): Promise<SuwayomiReleaseKeys> {
    const query = this.releaseQuery(unread, 'totalCount nodes{id mangaId manga{sourceId} fetchedAt isRead isDownloaded}', !!ids)
    const overlap = tail === undefined ? 0 : 1
    const result = await this.run<SuwayomiReleaseKeys>(query, { first: 500, offset: offset - overlap, ids })
    this.ensureCurrent()
    if (!Array.isArray(result.nodes) || !Number.isSafeInteger(result.totalCount) || result.totalCount < 0 ||
      typeof result.pageInfo?.hasNextPage !== 'boolean' || result.nodes.some((row: SuwayomiReleaseKey): boolean =>
        !positive(row.id) || !positive(row.mangaId) || !row.manga?.sourceId || typeof row.isDownloaded !== 'boolean' ||
        typeof row.isRead !== 'boolean' || (unread && row.isRead))) throw invalid()
    checkWindow(result.nodes.map((row: SuwayomiReleaseKey): number => row.id), offset, result.totalCount,
      result.pageInfo.hasNextPage, tail)
    if (overlap) result.nodes = result.nodes.slice(1)
    return result
  }

  async releases(offset: number, unread: boolean = false, size: number = PAGE_SIZE,
    tail?: number): Promise<SuwayomiReleasePage> {
    const ticket = !unread && offset === 0 ? ++this.releaseRequest : -1
    const query = this.releaseQuery(unread, 'totalCount nodes{id name fetchedAt isRead manga{id title source{name}}}')
    const overlap = tail === undefined ? 0 : 1
    const result = await this.run<SuwayomiReleasePage>(query, { first: size + overlap, offset: offset - overlap })
    this.ensureCurrent()
    if (!Array.isArray(result.nodes) || !Number.isSafeInteger(result.totalCount) || result.totalCount < 0 ||
      typeof result.pageInfo?.hasNextPage !== 'boolean' || result.nodes.some((entry: SuwayomiRelease): boolean => !positive(entry.id) || !positive(entry.manga?.id) ||
        typeof entry.isRead !== 'boolean' || (unread && entry.isRead))) throw invalid()
    checkWindow(result.nodes.map((row: SuwayomiRelease): number => row.id), offset, result.totalCount,
      result.pageInfo.hasNextPage, tail)
    if (overlap) result.nodes = result.nodes.slice(1)
    if (ticket === this.releaseRequest) this.releaseRows = result
    return result
  }

  private async readUpdateStatus(): Promise<SuwayomiUpdates> {
    const status = await this.run<SuwayomiUpdates>(`{result:libraryUpdateStatus{${UPDATES}}}`)
    this.ensureCurrent()
    if (!status.jobsInfo || typeof status.jobsInfo.isRunning !== 'boolean' ||
      !Array.isArray(status.mangaUpdates) || !Array.isArray(status.categoryUpdates)) throw invalid()
    return status
  }

  async updates(): Promise<SuwayomiUpdates> {
    const ticket = ++this.updateRequest
    let status = await this.readUpdateStatus()
    // r2373 acknowledges a start before populating the job list. Only the
    // first, completely empty read after a start is ambiguous. Never submit
    // again, or wait on Stop, a finished run or an all-skipped library.
    if (this.awaitingUpdateStart) {
      for (const ms of [80, 180, 400, 900, 1800, 3000]) {
        const jobs = status.jobsInfo
        if (ticket !== this.updateRequest || jobs.isRunning || jobs.totalJobs || jobs.finishedJobs ||
          jobs.skippedMangasCount || status.mangaUpdates.length || status.categoryUpdates.length) break
        await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, ms) })
        this.ensureCurrent()
        if (ticket !== this.updateRequest) break
        status = await this.readUpdateStatus()
      }
    }
    if (ticket === this.updateRequest) {
      this.awaitingUpdateStart = false
      if (this.updateFrame?.jobsInfo.isRunning && !status.jobsInfo.isRunning) this.invalidateLibrary()
      this.updateFrame = status
    }
    return status
  }

  async updateLibrary(stop: boolean, category?: number): Promise<void> {
    this.invalidateLibrary()
    const ticket = ++this.updateRequest
    this.awaitingUpdateStart = !stop
    if (stop) {
      await this.run<Object>('mutation{result:updateStop(input:{}){clientMutationId}}')
      return
    }
    const input: Record<string, Object> = {}
    if (category !== undefined) input['categories'] = [category]
    try {
      await this.run<Object>('mutation($input:UpdateLibraryInput!){result:updateLibrary(input:$input){clientMutationId}}', { input })
    } catch (error) {
      // An explicit refusal needs one status read, never the delayed-start
      // polling. A lost receipt can still mean the server accepted the job.
      if (ticket === this.updateRequest && PrivateLibraryRequestError.isAccessDenied(error as Error)) {
        this.awaitingUpdateStart = false
      }
      throw error as Error
    }
  }
}
