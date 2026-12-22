import { common } from '@kit.AbilityKit'
import { util } from '@kit.ArkTS'
import { fileIo } from '@kit.CoreFileKit'
import { image } from '@kit.ImageKit'
import { http } from '@kit.NetworkKit'
import { sha256Hex } from '../../Sha256'
import { KomaTranslationSettings } from '../KomaTranslationSettings'
import { ComicRenderedPage } from '../model/ComicVisualTranslation'
import { KoharuServerEndpoint } from '../settings/KoharuServerEndpoint'
import { ComicVisualPageSource, ComicWholePageRenderBackend, ComicWholePageRenderRequest } from './ComicVisualTranslationBackend'
import { ComicVisualTranslationContract, COMIC_RENDERED_PAGE_CACHE_DIRECTORY_NAME,
  MAX_COMIC_RENDERED_PAGE_BYTES } from './ComicVisualTranslationContract'

export const KOHARU_RENDER_PROFILE_ID: string = 'koharu-http-whole-page-v1'
const MAX_SOURCE_BYTES: number = 48 * 1024 * 1024
const MAX_JSON_BYTES: number = 256 * 1024
const JOB_TIMEOUT_MS: number = 5 * 60 * 1000
const JOB_ID_PATTERN: RegExp = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i

interface KoharuJob {
  id: string
  status: string
  result_url?: string
}

interface KoharuApi {
  paths: Record<string, Record<string, Object>>
}

function digestText(value: string): string {
  return sha256Hex(new util.TextEncoder().encodeInto(value))
}

/** Koharu HTTP owns recognition, translation and composition. The app sends only the
 * selected image and target language, using the server's configured engines. */
export class KoharuWholePageRenderBackend implements ComicWholePageRenderBackend {
  private readonly baseUrl: string
  private readonly profileId: string
  private readonly context: common.UIAbilityContext
  private readonly token: string
  private readonly revision: number

  constructor(context: common.UIAbilityContext, baseUrl: string, token: string, revision: number) {
    this.context = context
    this.token = token
    this.revision = revision
    this.baseUrl = KoharuServerEndpoint.baseUrl(baseUrl)
    KoharuServerEndpoint.validateToken(this.baseUrl, token)
    this.profileId = 'koharu-http:' + digestText(JSON.stringify([this.baseUrl, token]))
  }

  sourceProfileId(): string { return this.profileId }
  sourceRevision(): number { return 1 }
  modelId(): string { return 'server-default' }
  promptVersion(): string { return KOHARU_RENDER_PROFILE_ID }

  contextFingerprint(request: ComicWholePageRenderRequest): string {
    return digestText(request.context.targetLanguage)
  }

  /** Connection checking only reads the server's published API. */
  async checkConnection(): Promise<void> {
    const response = await this.request('/openapi.json', http.RequestMethod.GET, MAX_JSON_BYTES)
    const api = this.readJson(response, 200) as KoharuApi
    if (!api.paths?.['/translations']?.['post'] ||
      !api.paths?.['/translations/{id}']?.['get'] ||
      !api.paths?.['/translations/{id}/result']?.['get']) {
      throw new Error('Koharu translation API is unavailable')
    }
  }

  async render(request: ComicWholePageRenderRequest): Promise<ComicRenderedPage> {
    ComicVisualTranslationContract.validateWholePageRenderRequest(request)
    if (request.identity.translationSourceProfileId !== this.profileId ||
      request.identity.renderBackendId !== this.profileId ||
      request.identity.renderProfileId !== KOHARU_RENDER_PROFILE_ID ||
      request.identity.translationContextFingerprint !== this.contextFingerprint(request)) {
      throw new Error('Koharu render identity is invalid')
    }
    const bytes = await this.translate(request.source, request.context.targetLanguage)
    await KoharuWholePageRenderBackend.validatePng(bytes, request.source.imageWidth, request.source.imageHeight)
    KomaTranslationSettings.assertRevision(this.revision)

    const page = new ComicRenderedPage()
    page.identity = request.identity.copy()
    page.artifactHash = sha256Hex(new Uint8Array(bytes))
    page.mimeType = 'image/png'
    page.width = request.source.imageWidth
    page.height = request.source.imageHeight
    page.byteLength = bytes.byteLength
    page.createdAt = Date.now()
    page.lastAccessAt = page.createdAt
    page.localFilePath = await this.persistPng(page, bytes)
    return page
  }

  private async translate(source: ComicVisualPageSource, language: string): Promise<ArrayBuffer> {
    const jobId = await this.submit(source, language)
    // Construct every job URL locally. Do not follow arbitrary URLs from a response
    // or redirect a request that carries a reverse proxy credential.
    const path = '/translations/' + jobId
    const deadline = Date.now() + JOB_TIMEOUT_MS
    let finished = false
    try {
      while (Date.now() < deadline) {
        const response = await this.request(path, http.RequestMethod.GET, MAX_JSON_BYTES)
        const job = this.readJson(response, 200) as KoharuJob
        if (job.id !== jobId) throw new Error('Koharu returned a different translation job')
        switch (job.status) {
          case 'completed': {
            finished = true
            if (job.result_url !== path + '/result') throw new Error('Koharu result path is invalid')
            const result = await this.request(path + '/result', http.RequestMethod.GET, MAX_COMIC_RENDERED_PAGE_BYTES)
            if (result.responseCode !== 200 || !(result.result instanceof ArrayBuffer)) {
              throw new Error('Koharu could not download the translated page')
            }
            return result.result
          }
          case 'failed':
          case 'cancelled':
            finished = true
            throw new Error('Koharu translation ' + job.status)
          case 'queued':
          case 'running':
          case 'cancelling':
            await new Promise<void>((resolve: () => void) => { setTimeout(resolve, 1500) })
            break
          default:
            throw new Error('Koharu returned an unknown job status')
        }
      }
      throw new Error('Koharu translation timed out')
    } finally {
      if (!finished) {
        // Best effort to free the server worker even if the selected provider has changed.
        void this.request(path + '/cancel', http.RequestMethod.POST, MAX_JSON_BYTES, undefined, '', false)
          .catch(() => {})
      }
    }
  }

  private async submit(source: ComicVisualPageSource, language: string): Promise<string> {
    const stat = await fileIo.stat(source.imageFilePath)
    if (!stat.isFile() || stat.size <= 0 || stat.size > MAX_SOURCE_BYTES) {
      throw new Error('Koharu source image exceeds the supported size')
    }
    const file = await fileIo.open(source.imageFilePath, fileIo.OpenMode.READ_ONLY)
    const data = new ArrayBuffer(stat.size)
    try {
      if (await fileIo.read(file.fd, data) !== data.byteLength) throw new Error('Koharu source image is incomplete')
    } finally {
      await fileIo.close(file)
    }
    const bytes = new Uint8Array(data)
    if (sha256Hex(bytes) !== source.imageHash) throw new Error('Koharu source image changed')
    const mime = KoharuWholePageRenderBackend.sourceMime(bytes)
    const boundary = 'Koma' + util.generateRandomUUID(true).replace(/-/g, '')
    const encoder = new util.TextEncoder()
    const head = encoder.encodeInto(`--${boundary}\r\nContent-Disposition: form-data; name="target_language"\r\n\r\n` +
      `${language}\r\n--${boundary}\r\nContent-Disposition: form-data; name="image"; filename="page"\r\n` +
      `Content-Type: ${mime}\r\n\r\n`)
    const tail = encoder.encodeInto(`\r\n--${boundary}--\r\n`)
    const body = new Uint8Array(head.length + bytes.length + tail.length)
    body.set(head)
    body.set(bytes, head.length)
    body.set(tail, head.length + bytes.length)
    const response = await this.request('/translations', http.RequestMethod.POST, MAX_JSON_BYTES, body.buffer as ArrayBuffer,
      `multipart/form-data; boundary=${boundary}`)
    const submitted = this.readJson(response, 202) as KoharuJob
    if (typeof submitted.id !== 'string' || !JOB_ID_PATTERN.test(submitted.id)) {
      throw new Error('Koharu translation job ID is invalid')
    }
    return submitted.id
  }

  private async request(path: string, method: http.RequestMethod, maxBytes: number,
    body?: ArrayBuffer, contentType: string = '', checkRevision: boolean = true): Promise<http.HttpResponse> {
    if (checkRevision) KomaTranslationSettings.assertRevision(this.revision)
    const header: Record<string, string> = { 'Accept': maxBytes === MAX_JSON_BYTES ? 'application/json' : 'image/png' }
    if (contentType.length > 0) header['Content-Type'] = contentType
    if (this.token.length > 0) header['Authorization'] = 'Bearer ' + this.token
    const options: http.HttpRequestOptions = {
      method: method, header: header, expectDataType: http.HttpDataType.ARRAY_BUFFER,
      usingCache: false, maxRedirects: 0, maxLimit: maxBytes, connectTimeout: 8000, readTimeout: 20000,
    }
    if (body !== undefined) options.extraData = body
    const client = http.createHttp()
    try {
      return await client.request(this.baseUrl + path, options)
    } finally {
      client.destroy()
    }
  }

  private readJson(response: http.HttpResponse, status: number): Object {
    if (response.responseCode !== status) throw new Error(`Koharu HTTP ${response.responseCode}`)
    if (!(response.result instanceof ArrayBuffer) || response.result.byteLength > MAX_JSON_BYTES) {
      throw new Error('Koharu response is invalid')
    }
    const text = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(response.result))
    const data = JSON.parse(text) as Object
    if (data === null || typeof data !== 'object' || Array.isArray(data)) {
      throw new Error('Koharu response is invalid')
    }
    return data
  }

  private static sourceMime(bytes: Uint8Array): string {
    if (KoharuWholePageRenderBackend.isPng(bytes)) return 'image/png'
    if (bytes.length >= 3 && bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255) return 'image/jpeg'
    if (bytes.length >= 12 && bytes[0] === 82 && bytes[1] === 73 && bytes[2] === 70 && bytes[3] === 70 &&
      bytes[8] === 87 && bytes[9] === 69 && bytes[10] === 66 && bytes[11] === 80) return 'image/webp'
    throw new Error('Koharu accepts PNG, JPEG and WebP pages')
  }

  private static isPng(bytes: Uint8Array): boolean {
    return bytes.length >= 24 && [137, 80, 78, 71, 13, 10, 26, 10]
      .every((part: number, index: number): boolean => bytes[index] === part)
  }

  private static async validatePng(data: ArrayBuffer, width: number, height: number): Promise<void> {
    if (data.byteLength > MAX_COMIC_RENDERED_PAGE_BYTES || !KoharuWholePageRenderBackend.isPng(new Uint8Array(data))) {
      throw new Error('Koharu result is not a supported PNG')
    }
    const header = new DataView(data)
    if (header.getUint32(12) !== 0x49484452 || header.getUint32(16) !== width || header.getUint32(20) !== height) {
      throw new Error('Koharu result size does not match the source')
    }
    const source = image.createImageSource(data)
    try {
      const thumbnail = await source.createPixelMap({ desiredSize: { width: 1, height: 1 } })
      await thumbnail.release()
    } finally {
      await source.release()
    }
  }

  private async persistPng(page: ComicRenderedPage, bytes: ArrayBuffer): Promise<string> {
    const dir = `${this.context.cacheDir}/${COMIC_RENDERED_PAGE_CACHE_DIRECTORY_NAME}`
    try {
      await fileIo.mkdir(dir, true)
    } catch (error) {
      if (!await fileIo.access(dir)) throw error as Error
    }
    const path = `${dir}/${digestText(page.identity.cacheKey())}-${page.artifactHash}.png`
    const temporary = `${path}.part-${util.generateRandomUUID(true)}`
    try {
      const handle = await fileIo.open(temporary, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.CREATE)
      try {
        if (await fileIo.write(handle.fd, bytes) !== bytes.byteLength) throw new Error('Koharu result write is incomplete')
      } finally {
        await fileIo.close(handle)
      }
      KomaTranslationSettings.assertRevision(this.revision)
      await fileIo.rename(temporary, path)
      return path
    } catch (error) {
      await fileIo.unlink(temporary).catch(() => {})
      throw error as Error
    }
  }
}
