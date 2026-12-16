import { PrivateLibraryRequestError, privateLibraryHttpUrl } from './PrivateLibraryRequest'
import {
  KomgaAuthKind,
  KomgaBookDto,
  KomgaBookId,
  KomgaCatalogItem,
  KomgaCredentialRef,
  KomgaLibraryDto,
  KomgaListRequest,
  KomgaPageDto,
  KomgaPageImageKind,
  KomgaPageList,
  KomgaPageResponseDto,
  KomgaReadProgressDto,
  KomgaResolvedCredential,
  RemotePageRef,
  KomgaSeriesDto,
  KomgaServerConfig,
} from './KomgaModels'

export interface KomgaHeaders {
  authorization?: string
  accept?: string
  contentType?: string
  xApiKey?: string
  xAuthToken?: string
  cookie?: string
}

export interface KomgaHttpRequest {
  method: 'GET' | 'POST' | 'PATCH'
  url: string
  headers: KomgaHeaders
  body?: string
}

export interface RedactedKomgaHttpRequest {
  method: 'GET' | 'POST' | 'PATCH'
  url: string
  headers: KomgaHeaders
  body?: string
}

export interface KomgaHttpResponse {
  status: number
  body: string
  cookies?: string
}

export interface KomgaHttpAdapter {
  request(request: KomgaHttpRequest): Promise<KomgaHttpResponse>
}

export const KOMGA_BROWSE_PAGE_SIZE: number = 30

/** Settings must exercise the same first page that opens in Browse. */
export function komgaBrowseRequest(page: number = 0, libraryId: string = ''): KomgaListRequest {
  return { page, size: KOMGA_BROWSE_PAGE_SIZE, sort: ['metadata.titleSort,asc'],
    libraryIds: libraryId.length === 0 ? undefined : [libraryId] }
}

export interface KomgaClientOptions {
  server: KomgaServerConfig
  credential?: KomgaResolvedCredential
  http?: KomgaHttpAdapter
}

interface KomgaSearchOperatorIs {
  operator: 'is'
  value: string
}

interface KomgaSearchCondition {
  anyOf?: KomgaSearchCondition[]
  allOf?: KomgaSearchCondition[]
  libraryId?: KomgaSearchOperatorIs
  seriesId?: KomgaSearchOperatorIs
}

interface KomgaSearchRequestBody {
  condition?: KomgaSearchCondition
  fullTextSearch?: string
}

export class KomgaPaths {
  static libraries(): string {
    return '/api/v1/libraries'
  }

  static seriesList(): string {
    return '/api/v1/series/list'
  }

  static booksList(): string {
    return '/api/v1/books/list'
  }

  static bookPages(bookId: KomgaBookId): string {
    return `/api/v1/books/${encodePathSegment(bookId)}/pages`
  }

  static book(bookId: KomgaBookId): string {
    return `/api/v1/books/${encodePathSegment(bookId)}`
  }

  static bookReadProgress(bookId: KomgaBookId): string {
    return `/api/v1/books/${encodePathSegment(bookId)}/read-progress`
  }

  static pageImage(bookId: KomgaBookId, pageNumber: number, kind: KomgaPageImageKind = KomgaPageImageKind.STREAM): string {
    const base = `/api/v1/books/${encodePathSegment(bookId)}/pages/${pageNumber}`
    if (kind === KomgaPageImageKind.RAW) {
      return `${base}/raw`
    }
    if (kind === KomgaPageImageKind.THUMBNAIL) {
      return `${base}/thumbnail`
    }
    return base
  }
}

export function normalizeKomgaBaseUrl(baseUrl: string): string {
  const trimmed = baseUrl.trim()
  let end = trimmed.length
  while (end > 0 && trimmed.charAt(end - 1) === '/') {
    end -= 1
  }
  return trimmed.substring(0, end)
}

export function buildKomgaUrl(baseUrl: string, path: string): string {
  const normalizedBase = privateLibraryHttpUrl(normalizeKomgaBaseUrl(baseUrl))
  if (path.startsWith('/')) {
    return `${normalizedBase}${path}`
  }
  return `${normalizedBase}/${path}`
}

export function buildKomgaAuthHeaders(config: KomgaServerConfig, credential?: KomgaResolvedCredential): KomgaHeaders {
  if (config.authKind === KomgaAuthKind.NONE) {
    return {} as KomgaHeaders
  }
  assertCredentialRef(config, credential)
  if (credential === undefined) {
    throw new PrivateLibraryRequestError('credentials')
  }
  if (config.authKind === KomgaAuthKind.BASIC) {
    if (credential.basicToken === undefined || credential.basicToken.length === 0) {
      throw new PrivateLibraryRequestError('credentials')
    }
    return { authorization: `Basic ${credential.basicToken}` } as KomgaHeaders
  }
  if (config.authKind === KomgaAuthKind.API_KEY) {
    if (credential.apiKey === undefined || credential.apiKey.length === 0) {
      throw new PrivateLibraryRequestError('credentials')
    }
    return { xApiKey: credential.apiKey } as KomgaHeaders
  }
  if (credential.sessionToken === undefined || credential.sessionToken.length === 0) {
    throw new PrivateLibraryRequestError('credentials')
  }
  return { xAuthToken: credential.sessionToken } as KomgaHeaders
}

export function redactKomgaHeaders(headers: KomgaHeaders): KomgaHeaders {
  const redacted: KomgaHeaders = {} as KomgaHeaders
  redacted.accept = headers.accept
  redacted.contentType = headers.contentType
  if (headers.cookie !== undefined) redacted.cookie = '<redacted>'
  if (headers.authorization !== undefined) {
    redacted.authorization = '<redacted>'
  }
  if (headers.xApiKey !== undefined) {
    redacted.xApiKey = '<redacted>'
  }
  if (headers.xAuthToken !== undefined) {
    redacted.xAuthToken = '<redacted>'
  }
  return redacted
}

export function komgaHeadersToHttpHeaderObject(headers: KomgaHeaders): Object {
  const entries: string[] = []
  if (headers.cookie !== undefined) entries.push(`"Cookie":${JSON.stringify(headers.cookie)}`)
  if (headers.authorization !== undefined) {
    entries.push(`"Authorization":${JSON.stringify(headers.authorization)}`)
  }
  if (headers.accept !== undefined) {
    entries.push(`"Accept":${JSON.stringify(headers.accept)}`)
  }
  if (headers.contentType !== undefined) {
    entries.push(`"Content-Type":${JSON.stringify(headers.contentType)}`)
  }
  if (headers.xApiKey !== undefined) {
    entries.push(`"X-API-Key":${JSON.stringify(headers.xApiKey)}`)
  }
  if (headers.xAuthToken !== undefined) {
    entries.push(`"X-Auth-Token":${JSON.stringify(headers.xAuthToken)}`)
  }
  return JSON.parse(`{${entries.join(',')}}`) as Object
}

export function redactKomgaRequest(request: KomgaHttpRequest): RedactedKomgaHttpRequest {
  return {
    method: request.method,
    url: request.url,
    headers: redactKomgaHeaders(request.headers),
    body: request.body,
  }
}

export function createRemotePageRef(
  serverId: string,
  bookId: KomgaBookId,
  pageNumber: number,
  imageKind: KomgaPageImageKind = KomgaPageImageKind.STREAM
): RemotePageRef {
  return {
    sourceType: 'komga',
    serverId,
    bookId,
    pageNumber,
    imageKind,
    path: KomgaPaths.pageImage(bookId, pageNumber, imageKind),
  }
}

export class KomgaClient {
  private server: KomgaServerConfig
  private credential?: KomgaResolvedCredential
  private http?: KomgaHttpAdapter
  private readonly legacyLists: Set<string> = new Set<string>()

  constructor(options: KomgaClientOptions) {
    this.server = options.server
    this.credential = options.credential
    this.http = options.http
  }

  getBaseUrl(): string {
    return normalizeKomgaBaseUrl(this.server.baseUrl)
  }

  buildUrl(path: string): string {
    return buildKomgaUrl(this.server.baseUrl, path)
  }

  buildHeaders(extraHeaders: KomgaHeaders = {} as KomgaHeaders): KomgaHeaders {
    const authHeaders = buildKomgaAuthHeaders(this.server, this.credential)
    const headers: KomgaHeaders = {} as KomgaHeaders
    headers.authorization = extraHeaders.authorization === undefined ? authHeaders.authorization : extraHeaders.authorization
    headers.accept = extraHeaders.accept === undefined ? authHeaders.accept : extraHeaders.accept
    headers.contentType = extraHeaders.contentType === undefined ? authHeaders.contentType : extraHeaders.contentType
    headers.xApiKey = extraHeaders.xApiKey === undefined ? authHeaders.xApiKey : extraHeaders.xApiKey
    headers.xAuthToken = extraHeaders.xAuthToken === undefined ? authHeaders.xAuthToken : extraHeaders.xAuthToken
    return headers
  }

  buildLibrariesRequest(): KomgaHttpRequest {
    return this.buildJsonRequest('GET', KomgaPaths.libraries())
  }

  buildSeriesListRequest(request: KomgaListRequest = {}): KomgaHttpRequest {
    return this.buildListRequest(KomgaPaths.seriesList(), request)
  }

  buildBooksListRequest(request: KomgaListRequest = {}): KomgaHttpRequest {
    return this.buildListRequest(KomgaPaths.booksList(), request)
  }

  buildBookPagesRequest(bookId: KomgaBookId): KomgaHttpRequest {
    return this.buildJsonRequest('GET', KomgaPaths.bookPages(bookId))
  }

  buildBookRequest(bookId: KomgaBookId): KomgaHttpRequest {
    return this.buildJsonRequest('GET', KomgaPaths.book(bookId))
  }

  buildPatchBookReadProgressRequest(bookId: KomgaBookId, page: number, completed: boolean): KomgaHttpRequest {
    return this.buildJsonRequest('PATCH', KomgaPaths.bookReadProgress(bookId), {
      page,
      completed,
    } as KomgaReadProgressPatchRequest)
  }

  seriesThumbnail(seriesId: string): string {
    return this.buildUrl('/api/v1/series/' + encodePathSegment(seriesId) + '/thumbnail')
  }

  bookThumbnail(bookId: string): string {
    return this.buildUrl(KomgaPaths.book(bookId) + '/thumbnail')
  }

  getPageImageUrl(bookId: KomgaBookId, pageNumber: number, kind: KomgaPageImageKind = KomgaPageImageKind.STREAM): string {
    return privateLibraryHttpUrl(this.buildUrl(KomgaPaths.pageImage(bookId, pageNumber, kind)))
  }

  async listLibraries(): Promise<KomgaLibraryDto[]> {
    const response = await this.send(this.buildLibrariesRequest())
    const libraries = parseKomgaJson<KomgaLibraryDto[]>(response.body)
    if (!Array.isArray(libraries) || libraries.some(row => !validCatalogItem(row))) {
      throw new PrivateLibraryRequestError('response')
    }
    return libraries
  }

  /** @throws 系列请求或响应校验失败时，保留具体错误供浏览和连接测试反馈。 */
  async listSeries(request: KomgaListRequest = {}): Promise<KomgaPageList<KomgaSeriesDto>> {
    const legacy = (request.seriesIds?.length ?? 0) > 0 ? undefined : '/api/v1/series'
    return this.catalogPage<KomgaSeriesDto>(KomgaPaths.seriesList(), legacy, request)
  }

  /** @throws 书卷请求或响应校验失败时中止本次翻页。 */
  async listBooks(request: KomgaListRequest = {}): Promise<KomgaPageList<KomgaBookDto>> {
    const ids = request.seriesIds ?? []
    let legacy: string | undefined
    if (ids.length === 0) legacy = '/api/v1/books'
    else if (ids.length === 1 && (request.libraryIds?.length ?? 0) === 0 && request.search === undefined) {
      legacy = `/api/v1/series/${encodePathSegment(ids[0])}/books`
    }
    return this.catalogPage<KomgaBookDto>(KomgaPaths.booksList(), legacy, request)
  }

  /** Komga 1.12 and 1.14 reject both POST lists, 1.18 only rejects the books list.
   * Remember each successful fallback on this client only. Never widen a filter
   * or retry authentication, permission or network errors through another route.
   * @throws 目录接口不可用或响应格式不符时由调用者按请求阶段反馈。 */
  private async catalogPage<T extends KomgaCatalogItem>(path: string, legacy: string | undefined,
    request: KomgaListRequest): Promise<KomgaPageList<T>> {
    if (legacy !== undefined && this.legacyLists.has(path)) {
      return this.legacyCatalogPage<T>(legacy, request)
    }
    try {
      const response = await this.send(this.buildListRequest(path, request))
      return parseCatalogPage<T>(response.body)
    } catch (error) {
      if (legacy === undefined || !(error instanceof PrivateLibraryRequestError) || error.kind !== 'http' ||
        ![404, 405, 501].includes(error.code)) throw error as Error
      const page = await this.legacyCatalogPage<T>(legacy, request)
      this.legacyLists.add(path)
      return page
    }
  }

  private async legacyCatalogPage<T extends KomgaCatalogItem>(path: string,
    request: KomgaListRequest): Promise<KomgaPageList<T>> {
    const response = await this.send(this.buildJsonRequest('GET', this.listUrl(path, request, true)))
    return parseCatalogPage<T>(response.body)
  }

  /** @throws 加载任一页失败时不以残缺的书卷列表覆盖现有目录。 */
  async listBooksForSeries(seriesId: string): Promise<KomgaBookDto[]> {
    const pageSize = 100
    const books: KomgaBookDto[] = []
    const seenIds = new Set<string>()
    let page = 0
    while (true) {
      const response = await this.listBooks({
        page,
        size: pageSize,
        seriesIds: [seriesId],
        sort: ['metadata.numberSort,asc'],
      })
      let addedCount = 0
      for (let index = 0; index < response.content.length; index += 1) {
        const book = response.content[index]
        if (book.seriesId !== seriesId || seenIds.has(book.id)) {
          continue
        }
        seenIds.add(book.id)
        books.push(book)
        addedCount += 1
      }

      const hasMoreByMetadata = response.last === false ||
        (response.totalPages !== undefined && page + 1 < response.totalPages)
      const isLastByMetadata = response.last === true ||
        (response.totalPages !== undefined && page + 1 >= response.totalPages)
      if (addedCount === 0) {
        if (response.content.length > 0 || hasMoreByMetadata) {
          throw new PrivateLibraryRequestError('pagination')
        }
        return books
      }
      if (isLastByMetadata) {
        return books
      }
      if (!hasMoreByMetadata && response.content.length < pageSize) {
        return books
      }
      page += 1
    }
  }

  async listBookPages(bookId: KomgaBookId): Promise<KomgaPageDto[]> {
    const response = await this.send(this.buildBookPagesRequest(bookId))
    const parsed = parseKomgaJson<KomgaPageDto[] | KomgaPageResponseDto>(response.body)
    const pages = Array.isArray(parsed) ? parsed : parsed?.content
    if (!Array.isArray(pages) || pages.some(page => typeof page?.number !== 'number')) throw new PrivateLibraryRequestError('response')
    return pages
  }

  async getBookReadProgress(bookId: KomgaBookId): Promise<KomgaReadProgressDto | undefined> {
    const response = await this.send(this.buildBookRequest(bookId))
    const book = JSON.parse(response.body) as KomgaBookDto
    return book.readProgress
  }

  async patchBookReadProgress(bookId: KomgaBookId, page: number, completed: boolean): Promise<void> {
    await this.send(this.buildPatchBookReadProgressRequest(bookId, page, completed))
  }

  private listUrl(path: string, request: KomgaListRequest, legacy: boolean): string {
    const query: string[] = []
    if (request.page !== undefined) {
      query.push(`page=${encodeURIComponent(`${request.page}`)}`)
    }
    if (request.size !== undefined) {
      query.push(`size=${encodeURIComponent(`${request.size}`)}`)
    }
    if (request.sort !== undefined) {
      request.sort.forEach((sort: string) => query.push(`sort=${encodeURIComponent(sort)}`))
    }
    if (legacy) {
      if (request.search !== undefined) query.push(`search=${encodeURIComponent(request.search)}`)
      request.libraryIds?.forEach((id: string) => query.push(`library_id=${encodeURIComponent(id)}`))
    }
    return query.length === 0 ? path : `${path}?${query.join('&')}`
  }

  private buildListRequest(path: string, request: KomgaListRequest): KomgaHttpRequest {
    const queryPath = this.listUrl(path, request, false)
    const body: KomgaSearchRequestBody = {}
    const conditions: KomgaSearchCondition[] = []
    const libraryCondition = this.libraryIdCondition(request.libraryIds)
    const seriesCondition = this.seriesIdCondition(request.seriesIds)
    if (libraryCondition !== undefined) {
      conditions.push(libraryCondition)
    }
    if (seriesCondition !== undefined) {
      conditions.push(seriesCondition)
    }
    const condition = this.combineConditions(conditions)
    if (condition !== undefined) {
      body.condition = condition
    }
    if (request.search !== undefined) {
      body.fullTextSearch = request.search
    }
    return this.buildJsonRequest('POST', queryPath, body)
  }

  private libraryIdCondition(ids?: string[]): KomgaSearchCondition | undefined {
    if (ids === undefined || ids.length === 0) {
      return undefined
    }
    const conditions: KomgaSearchCondition[] = []
    ids.forEach((id: string) => conditions.push({ libraryId: { operator: 'is', value: id } }))
    return conditions.length === 1 ? conditions[0] : { anyOf: conditions }
  }

  private seriesIdCondition(ids?: string[]): KomgaSearchCondition | undefined {
    if (ids === undefined || ids.length === 0) {
      return undefined
    }
    const conditions: KomgaSearchCondition[] = []
    ids.forEach((id: string) => conditions.push({ seriesId: { operator: 'is', value: id } }))
    return conditions.length === 1 ? conditions[0] : { anyOf: conditions }
  }

  private combineConditions(conditions: KomgaSearchCondition[]): KomgaSearchCondition | undefined {
    if (conditions.length === 0) {
      return undefined
    }
    return conditions.length === 1 ? conditions[0] : { allOf: conditions }
  }

  private buildJsonRequest(method: 'GET' | 'POST' | 'PATCH', path: string, body?: KomgaSearchRequestBody | KomgaReadProgressPatchRequest): KomgaHttpRequest {
    const headers = this.buildHeaders({ accept: 'application/json' } as KomgaHeaders)
    if (method === 'POST' || method === 'PATCH') {
      headers.contentType = 'application/json'
    }
    return {
      method,
      url: this.buildUrl(path),
      headers,
      body: body === undefined ? undefined : JSON.stringify(body),
    }
  }

  private async send(request: KomgaHttpRequest): Promise<KomgaHttpResponse> {
    if (this.http === undefined) {
      throw new Error('KomgaHttpAdapter is required for network requests')
    }
    const response = await this.http.request(request)
    if (response.status < 200 || response.status >= 300) {
      throw new PrivateLibraryRequestError('http', response.status)
    }
    return response
  }
}

function parseKomgaJson<T>(body: string): T {
  try {
    return JSON.parse(body) as T
  } catch (_error) {
    throw new PrivateLibraryRequestError('response')
  }
}

function validCatalogItem(item: KomgaCatalogItem): boolean {
  return typeof item?.id === 'string' && item.id.length > 0 && typeof item.name === 'string'
}

function parseCatalogPage<T extends KomgaCatalogItem>(body: string): KomgaPageList<T> {
  const page = parseKomgaJson<KomgaPageList<T>>(body)
  if (!Array.isArray(page?.content) || page.content.some(row => !validCatalogItem(row))) {
    throw new PrivateLibraryRequestError('response')
  }
  return page
}

function encodePathSegment(value: string): string {
  return encodeURIComponent(value)
}

function assertCredentialRef(config: KomgaServerConfig, credential?: KomgaResolvedCredential): void {
  if (config.credentialRef === undefined || config.credentialRef.length === 0) {
    throw new PrivateLibraryRequestError('credentials')
  }
  if (credential !== undefined && credential.credentialRef !== config.credentialRef) {
    throw new PrivateLibraryRequestError('credentials')
  }
}

interface KomgaReadProgressPatchRequest {
  page: number
  completed: boolean
}

function isSensitiveHeader(key: string): boolean {
  const normalized = key.toLocaleLowerCase()
  return normalized === 'authorization' || normalized === 'x-api-key' || normalized === 'x-auth-token' || normalized === 'cookie'
}
