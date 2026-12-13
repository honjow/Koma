import { PrivateLibraryRequestError, privateLibraryHttpUrl } from './PrivateLibraryRequest'
import {
  KavitaChapterDto,
  KavitaChapterInfoDto,
  KavitaLibraryDto,
  KavitaProgressDto,
  KavitaResolvedCredential,
  KavitaServerConfig,
  KavitaSearchResultDto,
  KavitaSearchResultGroupDto,
  KavitaSeriesDto,
  KavitaVolumeDto,
} from './KavitaModels'

export interface KavitaHeaders {
  accept?: string
  contentType?: string
  xApiKey?: string
}

export interface KavitaHttpRequest {
  method: 'GET' | 'POST'
  url: string
  headers: KavitaHeaders
  body?: string
}

export interface KavitaHttpResponse {
  status: number
  body: string
}

export interface KavitaHttpAdapter {
  request(request: KavitaHttpRequest): Promise<KavitaHttpResponse>
}

export interface KavitaClientOptions {
  server: KavitaServerConfig
  credential: KavitaResolvedCredential
  http?: KavitaHttpAdapter
}

interface KavitaSeriesFilterStatement {
  comparison: number
  field: number
  value: string
}

interface KavitaSeriesSortOptions {
  sortField: number
  isAscending: boolean
}

interface KavitaSeriesFilterRequest {
  statements: KavitaSeriesFilterStatement[]
  combination: number
  sortOptions: KavitaSeriesSortOptions
  limitTo: number
}

interface KavitaSeriesByIdsRequest {
  seriesIds: number[]
}

export class KavitaPaths {
  static libraries(): string {
    return '/api/Library/libraries'
  }

  static librarySeries(pageNumber: number = 1, pageSize: number = 50): string {
    return `/api/Series/all-v2?PageNumber=${pageNumber}&PageSize=${pageSize}`
  }

  static search(query: string): string {
    return `/api/Search/search?queryString=${encodeURIComponent(query)}&includeChapterAndFiles=false`
  }

  static seriesByIds(): string {
    return '/api/Series/series-by-ids'
  }

  static seriesVolumes(seriesId: number): string {
    return `/api/Series/volumes?seriesId=${seriesId}`
  }

  static chapterInfo(chapterId: number, includeDimensions: boolean = true, extractPdf: boolean = true): string {
    return `/api/Reader/chapter-info?chapterId=${chapterId}&extractPdf=${extractPdf}&includeDimensions=${includeDimensions}`
  }

  static readerImage(chapterId: number, page: number, extractPdf: boolean = true): string {
    return `/api/Reader/image?chapterId=${chapterId}&page=${page}&extractPdf=${extractPdf}`
  }

  static readerProgress(chapterId: number): string {
    return `/api/Reader/get-progress?chapterId=${chapterId}`
  }

  static saveReaderProgress(): string {
    return '/api/Reader/progress'
  }
}

export function normalizeKavitaBaseUrl(baseUrl: string): string {
  const trimmed = baseUrl.trim()
  let end = trimmed.length
  while (end > 0 && trimmed.charAt(end - 1) === '/') {
    end -= 1
  }
  return trimmed.substring(0, end)
}

export function buildKavitaUrl(baseUrl: string, path: string): string {
  const normalizedBase = privateLibraryHttpUrl(normalizeKavitaBaseUrl(baseUrl))
  if (path.startsWith('/')) {
    return `${normalizedBase}${path}`
  }
  return `${normalizedBase}/${path}`
}

export function buildKavitaAuthHeaders(credential: KavitaResolvedCredential): KavitaHeaders {
  if (credential.apiKey.length === 0) {
    throw new PrivateLibraryRequestError('credentials')
  }
  return { xApiKey: credential.apiKey } as KavitaHeaders
}

export function kavitaHeadersToHttpHeaderObject(headers: KavitaHeaders): Object {
  const entries: string[] = []
  if (headers.accept !== undefined) {
    entries.push(`"Accept":${JSON.stringify(headers.accept)}`)
  }
  if (headers.contentType !== undefined) {
    entries.push(`"Content-Type":${JSON.stringify(headers.contentType)}`)
  }
  if (headers.xApiKey !== undefined) {
    entries.push(`"x-api-key":${JSON.stringify(headers.xApiKey)}`)
  }
  return JSON.parse(`{${entries.join(',')}}`) as Object
}

function parseKavitaJson<T>(body: string): T {
  try {
    return JSON.parse(body) as T
  } catch (_error) {
    throw new PrivateLibraryRequestError('response')
  }
}

function parseKavitaRows<T>(body: string): T[] {
  const values = parseKavitaJson<T[]>(body)
  if (!Array.isArray(values) || values.some((item: T): boolean => item === null || typeof item !== 'object')) {
    throw new PrivateLibraryRequestError('response')
  }
  return values
}

export class KavitaClient {
  private server: KavitaServerConfig
  private credential: KavitaResolvedCredential
  private http?: KavitaHttpAdapter

  constructor(options: KavitaClientOptions) {
    this.server = options.server
    this.credential = options.credential
    this.http = options.http
  }

  getBaseUrl(): string {
    return normalizeKavitaBaseUrl(this.server.baseUrl)
  }

  buildUrl(path: string): string {
    return buildKavitaUrl(this.server.baseUrl, path)
  }

  buildHeaders(extraHeaders: KavitaHeaders = {} as KavitaHeaders): KavitaHeaders {
    const authHeaders = buildKavitaAuthHeaders(this.credential)
    const headers: KavitaHeaders = {} as KavitaHeaders
    headers.accept = extraHeaders.accept === undefined ? authHeaders.accept : extraHeaders.accept
    headers.contentType = extraHeaders.contentType === undefined ? authHeaders.contentType : extraHeaders.contentType
    headers.xApiKey = extraHeaders.xApiKey === undefined ? authHeaders.xApiKey : extraHeaders.xApiKey
    return headers
  }

  async listLibraries(): Promise<KavitaLibraryDto[]> {
    const response = await this.request('GET', KavitaPaths.libraries(), {
      accept: 'application/json',
    } as KavitaHeaders)
    if (response.status < 200 || response.status >= 300) {
      throw new PrivateLibraryRequestError('http', response.status)
    }
    const rows = parseKavitaRows<KavitaLibraryDto>(response.body)
    if (rows.some((row: KavitaLibraryDto): boolean => !Number.isInteger(row.id) || typeof row.name !== 'string')) {
      throw new PrivateLibraryRequestError('response')
    }
    return rows
  }

  async listSeries(libraryId: number, pageNumber: number = 1, pageSize: number = 50): Promise<KavitaSeriesDto[]> {
    const request: KavitaSeriesFilterRequest = {
      statements: [{
        comparison: 0,
        field: 19,
        value: `${libraryId}`,
      }],
      combination: 1,
      sortOptions: {
        sortField: 1,
        isAscending: true,
      },
      limitTo: 0,
    }
    const body = JSON.stringify(request)
    const response = await this.request('POST', KavitaPaths.librarySeries(pageNumber, pageSize), {
      accept: 'application/json',
      contentType: 'application/json',
    } as KavitaHeaders, body)
    if (response.status < 200 || response.status >= 300) {
      throw new PrivateLibraryRequestError('http', response.status)
    }
    const rows = parseKavitaRows<KavitaSeriesDto>(response.body)
    if (rows.some((row: KavitaSeriesDto): boolean => !Number.isInteger(row.id) || typeof row.name !== 'string')) {
      throw new PrivateLibraryRequestError('response')
    }
    return rows
  }

  async listVolumes(seriesId: number): Promise<KavitaVolumeDto[]> {
    const response = await this.request('GET', KavitaPaths.seriesVolumes(seriesId), {
      accept: 'application/json',
    } as KavitaHeaders)
    if (response.status < 200 || response.status >= 300) {
      throw new PrivateLibraryRequestError('http', response.status)
    }
    const rows = parseKavitaRows<KavitaVolumeDto>(response.body)
    if (rows.some((row: KavitaVolumeDto): boolean => !Number.isInteger(row.id) ||
      (row.chapters != null && (!Array.isArray(row.chapters) || row.chapters.some((chapter: KavitaChapterDto): boolean =>
        !Number.isInteger(chapter?.id)))))) throw new PrivateLibraryRequestError('response')
    return rows
  }

  async searchSeries(query: string): Promise<KavitaSearchResultDto[]> {
    const response = await this.request('GET', KavitaPaths.search(query), {
      accept: 'application/json',
    } as KavitaHeaders)
    if (response.status < 200 || response.status >= 300) {
      throw new PrivateLibraryRequestError('http', response.status)
    }
    const result = parseKavitaJson<KavitaSearchResultGroupDto>(response.body)
    if (result === null || !Array.isArray(result.series)) {
      throw new PrivateLibraryRequestError('response')
    }
    return result.series
  }

  async getSeriesByIds(seriesIds: number[]): Promise<KavitaSeriesDto[]> {
    if (seriesIds.length === 0) {
      return []
    }
    const request: KavitaSeriesByIdsRequest = { seriesIds }
    const response = await this.request('POST', KavitaPaths.seriesByIds(), {
      accept: 'application/json',
      contentType: 'application/json',
    } as KavitaHeaders, JSON.stringify(request))
    if (response.status < 200 || response.status >= 300) {
      throw new PrivateLibraryRequestError('http', response.status)
    }
    const result = parseKavitaJson<KavitaSeriesDto[]>(response.body)
    if (!Array.isArray(result)) {
      throw new PrivateLibraryRequestError('response')
    }
    return result
  }

  async getChapterInfo(chapterId: number): Promise<KavitaChapterInfoDto> {
    const response = await this.request('GET', KavitaPaths.chapterInfo(chapterId), {
      accept: 'application/json',
    } as KavitaHeaders)
    if (response.status < 200 || response.status >= 300) {
      throw new PrivateLibraryRequestError('http', response.status)
    }
    const info = parseKavitaJson<KavitaChapterInfoDto>(response.body)
    if (!Number.isSafeInteger(info?.pages) || (info?.pages ?? -1) < 0) throw new PrivateLibraryRequestError('response')
    return info
  }

  async getReadProgress(chapterId: number): Promise<KavitaProgressDto> {
    const response = await this.request('GET', KavitaPaths.readerProgress(chapterId), {
      accept: 'application/json',
    } as KavitaHeaders)
    if (response.status < 200 || response.status >= 300) {
      throw new PrivateLibraryRequestError('http', response.status)
    }
    return parseKavitaJson<KavitaProgressDto>(response.body)
  }

  async saveReadProgress(progress: KavitaProgressDto): Promise<void> {
    const response = await this.request('POST', KavitaPaths.saveReaderProgress(), {
      accept: 'application/json',
      contentType: 'application/json',
    } as KavitaHeaders, JSON.stringify(progress))
    if (response.status < 200 || response.status >= 300) {
      throw new PrivateLibraryRequestError('http', response.status)
    }
  }

  buildReaderImageUrl(chapterId: number, page: number): string {
    return this.buildUrl(KavitaPaths.readerImage(chapterId, page))
  }

  private async request(method: 'GET' | 'POST', path: string, headers: KavitaHeaders, body?: string): Promise<KavitaHttpResponse> {
    if (this.http === undefined) {
      throw new Error('Kavita HTTP adapter is required')
    }
    return this.http.request({
      method,
      url: this.buildUrl(path),
      headers: this.buildHeaders(headers),
      body,
    })
  }
}
