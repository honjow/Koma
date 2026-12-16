import type { KomgaHeaders, KomgaHttpAdapter } from './KomgaClient'
import { PrivateLibraryRequestError } from './PrivateLibraryRequest'
import {
  SuwayomiRecord, SuwayomiCategory, SuwayomiChapter, SuwayomiChapterPatch, SuwayomiDetails,
  SuwayomiExtension, SuwayomiExtensionAction, SuwayomiFilter, SuwayomiFilterChange, SuwayomiListing,
  SuwayomiManga, SuwayomiNodes, SuwayomiPagePlan, SuwayomiQueue, SuwayomiResults, SuwayomiSource,
  SuwayomiUpdates, validSuwayomiUrl,
} from './SuwayomiModels'

interface GraphVariables {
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
}
interface GraphEnvelope<T> {
  data?: GraphResult<T>
  errors?: GraphError[]
}
interface GraphResult<T> {
  result?: T
}
interface TokenResult {
  accessToken: string
  refreshToken?: string
}
interface MangaResult {
  manga: SuwayomiManga
}
interface ChapterResult {
  chapter: SuwayomiChapter
}
interface ChapterBatchResult {
  chapters: SuwayomiChapter[]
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

const CARD = 'id title author artist inLibrary thumbnailUrl'
const CATEGORY = 'id name isDefaultCategory'
const DETAIL = CARD + ' description genre status categories { nodes { ' + CATEGORY + ' } }'
const CHAPTER = 'id mangaId name sourceOrder chapterNumber scanlator uploadDate pageCount lastPageRead lastReadAt isRead isBookmarked isDownloaded'
const SOURCE = 'id name lang iconUrl contentWarning supportsLatest'
const EXTENSION = 'pkgName name lang iconUrl contentWarning isInstalled hasUpdate isObsolete versionName storeIndexUrl'
const DOWNLOADS = 'state queue { position progress state tries chapter { id name } manga { id title } }'
const UPDATES = 'jobsInfo { isRunning finishedJobs totalJobs skippedMangasCount } mangaUpdates { manga { id title } status }'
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

function positive(value: number): boolean {
  return Number.isSafeInteger(value) && value > 0
}
function checkedManga(manga: SuwayomiManga): SuwayomiManga {
  if (!manga || !positive(manga.id) || !manga.title?.trim() || typeof manga.inLibrary !== 'boolean') throw invalid()
  return manga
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
  const ids = new Set<number>()
  for (const chapter of result.chapters) {
    if (ids.has(checkedChapter(chapter, id).id)) throw invalid()
    ids.add(chapter.id)
  }
  return result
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
    this.token = undefined
    this.refreshToken = undefined
    this.basic = undefined
  }

  private ensureCurrent(): void {
    if (this.closed) throw new PrivateLibraryRequestError('credentials')
  }

  private async request<T>(query: string, variables: GraphVariables, auth?: KomgaHeaders): Promise<T> {
    this.ensureCurrent()
    const response = await this.http.request({ method: 'POST', url: this.baseUrl + '/api/graphql',
      headers: { authorization: auth?.authorization, cookie: auth?.cookie, contentType: 'application/json', accept: 'application/json' },
      body: JSON.stringify({ query, variables }) })
    this.ensureCurrent()
    if (response.status !== 200) throw new PrivateLibraryRequestError('http', response.status)
    let envelope: GraphEnvelope<T>
    try {
      envelope = JSON.parse(response.body) as GraphEnvelope<T>
    } catch (_) {
      throw invalid()
    }
    // An HTTP 200 response with partial data and errors cannot replace a catalogue.
    if (envelope?.errors?.length) {
      // A partial mutation may already have committed. Never reissue it
      // because authorization failed while resolving a nested result field.
      if (envelope.data?.result !== undefined && envelope.data.result !== null) throw invalid()
      if (envelope.errors.some((entry: GraphError): boolean =>
        /unauthori[sz]ed|unauthenticated|not authenticated|invalid (?:token|credentials)|incorrect username or password|login required/i.test(entry.message ?? ''))) {
        throw new PrivateLibraryRequestError('credentials')
      }
      throw invalid()
    }
    if (envelope?.data?.result === undefined || envelope.data.result === null) throw invalid()
    return envelope.data.result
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
        reply = await this.request<TokenResult>(
          'mutation($token:String!){result:refreshToken(input:{refreshToken:$token}){accessToken}}',
          { token: this.refreshToken })
      } catch (error) {
        if ((error as PrivateLibraryRequestError).kind === 'network') throw error as Error
        this.refreshToken = undefined
      }
    }
    if (!reply) {
      const input: AuthInput = { username: credential.username, password: credential.password }
      reply = await this.request<TokenResult>(
        'mutation($input:LoginInput!){result:login(input:$input){accessToken refreshToken}}', { input })
      this.refreshToken = reply.refreshToken
    }
    if (!reply.accessToken) throw new PrivateLibraryRequestError('credentials')
    this.token = 'Bearer ' + reply.accessToken
    this.tokenUntil = Date.now() + 4 * 60 * 1000
    return this.token
  }

  async imageHeaders(): Promise<KomgaHeaders> {
    this.ensureCurrent()
    if (this.record.server.authKind === 'none') return {}
    if (this.record.server.authKind === 'basic') {
      if (!this.basic) throw new PrivateLibraryRequestError('credentials')
      return { authorization: 'Basic ' + this.basic }
    }
    if (!this.token || this.tokenUntil <= Date.now()) {
      if (!this.authorizing) this.authorizing = this.login().finally(() => { this.authorizing = undefined })
      await this.authorizing
      this.ensureCurrent()
    }
    return this.record.server.authKind === 'simple' ? { cookie: this.token } : { authorization: this.token }
  }

  private async run<T>(query: string, variables: GraphVariables = {}): Promise<T> {
    const auth = await this.imageHeaders()
    try {
      return await this.request<T>(query, variables, auth)
    } catch (error) {
      // Only retry a rejected credential. Ambiguous transport failures can
      // already have changed the queue or installed an extension.
      const reason = error as PrivateLibraryRequestError
      if ((this.record.server.authKind !== 'login' && this.record.server.authKind !== 'simple') ||
        !(reason.kind === 'credentials' || (reason.kind === 'http' && reason.code === 401))) throw error as Error
      if (this.token === (auth.authorization ?? auth.cookie)) this.tokenUntil = 0
      return this.request<T>(query, variables, await this.imageHeaders())
    }
  }

  async categories(): Promise<SuwayomiCategory[]> {
    return nodes(await this.run<SuwayomiNodes<SuwayomiCategory>>(
      `{result:categories(order:[{by:ORDER}]){nodes{${CATEGORY}}}}`))
  }

  async editCategory(name: string, id?: number): Promise<void> {
    if (id === undefined) {
      await this.run<Object>('mutation($name:String!){result:createCategory(input:{name:$name}){category{id}}}', { name })
    } else {
      await this.run<Object>('mutation($name:String!,$id:Int!){result:updateCategory(input:{id:$id,patch:{name:$name}}){category{id}}}', { id, name })
    }
  }

  async deleteCategory(id: number): Promise<void> {
    if (!positive(id)) throw invalid()
    await this.run<Object>('mutation($id:Int!){result:deleteCategory(input:{categoryId:$id}){clientMutationId}}', { id })
  }

  async library(page: number, categoryId?: number, search: string = '', offset?: number): Promise<SuwayomiResults> {
    const condition: LibraryCondition = { inLibrary: true }
    // Category 0 is virtual. CategoryType.mangas includes unassigned titles,
    // but condition.categoryIds: [0] matches no category membership rows.
    const filter: LibraryFilter = {}
    if (categoryId === 0) filter.categoryId = { isNull: true }
    else if (categoryId !== undefined) condition.categoryIds = [categoryId]
    if (search) filter.title = { likeInsensitive: '%' + search + '%' }
    const variables: GraphVariables = { condition, first: PAGE_SIZE, offset: offset ?? (page - 1) * PAGE_SIZE }
    if (filter.title || filter.categoryId) variables.filter = filter
    const result = await this.run<SuwayomiNodes<SuwayomiManga>>(`query($condition:MangaConditionInput!,
      $filter:MangaFilterInput,$first:Int!,$offset:Int!){result:mangas(condition:$condition,filter:$filter,
      first:$first,offset:$offset,order:[{by:TITLE},{by:ID}]){nodes{${CARD}} pageInfo{hasNextPage}}}`, variables)
    const mangas = nodes(result).map(checkedManga)
    if (typeof result.pageInfo?.hasNextPage !== 'boolean') throw invalid()
    return { mangas, hasNextPage: result.pageInfo.hasNextPage }
  }

  async manga(id: number): Promise<SuwayomiManga> {
    const result = checkedManga(await this.run<SuwayomiManga>(`query($id:Int!){result:manga(id:$id){${DETAIL}}}`, { id }))
    if (result.id !== id) throw invalid()
    return result
  }

  async chapters(id: number, selected?: number[]): Promise<SuwayomiChapter[]> {
    if (selected && selected.length === 0) return []
    const list = selected ? await this.run<SuwayomiNodes<SuwayomiChapter>>(
      `query($id:Int!,$ids:[Int!]!){result:chapters(condition:{mangaId:$id},filter:{id:{in:$ids}}){nodes{${CHAPTER}}}}`,
      { id, ids: selected }) : await this.run<SuwayomiNodes<SuwayomiChapter>>(
      `query($id:Int!){result:chapters(condition:{mangaId:$id},order:[{by:SOURCE_ORDER}]){nodes{${CHAPTER}}}}`, { id })
    const wanted = selected ? new Set<number>(selected) : undefined
    return nodes(list).map((row: SuwayomiChapter): SuwayomiChapter => {
      if (wanted && !wanted.delete(row.id)) throw invalid()
      return checkedChapter(row, id)
    })
  }

  async details(id: number, refresh: boolean): Promise<SuwayomiDetails> {
    if (!refresh) {
      const manga = await this.manga(id)
      const chapters = await this.chapters(id)
      if (chapters.length) return checkedDetails({ manga, chapters }, id)
    }
    return checkedDetails(await this.run<SuwayomiDetails>(`mutation($id:Int!){
      result:fetchMangaAndChapters(input:{id:$id,fetchManga:true,fetchChapters:true}){
        manga{${DETAIL}} chapters{${CHAPTER}}}}`, { id }), id)
  }

  async pages(id: number, manga: number): Promise<SuwayomiPagePlan> {
    const plan = await this.run<SuwayomiPagePlan>(`mutation($id:Int!){
      result:fetchChapterPages(input:{chapterId:$id}){pages chapter{${CHAPTER}}}}`, { id })
    if (checkedChapter(plan.chapter, manga).id !== id) throw invalid()
    return plan
  }

  async updateChapter(id: number, manga: number, patch: SuwayomiChapterPatch): Promise<SuwayomiChapter> {
    const result = await this.run<ChapterResult>(`mutation($id:Int!,$patch:UpdateChapterPatchInput!){
      result:updateChapter(input:{id:$id,patch:$patch}){chapter{${CHAPTER}}}}`, { id, patch })
    if (result.chapter?.id !== id) throw invalid()
    return this.checkedChange(result.chapter, manga, patch)
  }

  // Batch only identical changes. Every returned chapter must still belong
  // to this manga and match the requested fields before it can be acknowledged.
  async updateChapters(ids: number[], manga: number, patch: SuwayomiChapterPatch): Promise<SuwayomiChapter[]> {
    if (!ids.length) return []
    if (ids.length === 1) return [await this.updateChapter(ids[0], manga, patch)]
    const result = await this.run<ChapterBatchResult>(`mutation($ids:[Int!]!,$patch:UpdateChapterPatchInput!){
      result:updateChapters(input:{ids:$ids,patch:$patch}){chapters{${CHAPTER}}}}`, { ids, patch })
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

  async setLibrary(id: number, inLibrary: boolean): Promise<SuwayomiManga> {
    const result = await this.run<MangaResult>(`mutation($id:Int!,$value:Boolean!){
      result:updateManga(input:{id:$id,patch:{inLibrary:$value}}){manga{${DETAIL}}}}`, { id, value: inLibrary })
    if (checkedManga(result.manga).id !== id || result.manga.inLibrary !== inLibrary) throw invalid()
    return result.manga
  }

  async setCategory(id: number, category: number, add: boolean): Promise<SuwayomiManga> {
    const patch: CategoryPatch = add ? { addToCategories: [category] } : { removeFromCategories: [category] }
    const result = await this.run<MangaResult>(`mutation($id:Int!,$patch:UpdateMangaCategoriesPatchInput!){
      result:updateMangaCategories(input:{id:$id,patch:$patch}){manga{${DETAIL}}}}`, { id, patch })
    if (checkedManga(result.manga).id !== id ||
      result.manga.categories?.nodes.some((item: SuwayomiCategory): boolean => item.id === category) !== add) throw invalid()
    return result.manga
  }

  async sources(): Promise<SuwayomiSource[]> {
    return nodes(await this.run<SuwayomiNodes<SuwayomiSource>>(`{result:sources(order:[{by:NAME}]){nodes{${SOURCE}}}}`))
  }

  async filters(id: string): Promise<SuwayomiFilter[]> {
    const result = await this.run<SuwayomiSource>(`query($id:LongString!){result:source(id:$id){${SOURCE}
      filters{${FILTER} ... on GroupFilter { name filters { ${FILTER} } }}}}`, { id })
    if (result.id !== id || !Array.isArray(result.filters)) throw invalid()
    return result.filters
  }

  async browse(source: string, type: SuwayomiListing, page: number, query: string = '',
    changes: SuwayomiFilterChange[] = []): Promise<SuwayomiResults> {
    const input: SourceInput = { source, type, page }
    if (type === 'SEARCH') {
      input.query = query
      input.filters = changes
    }
    const result = await this.run<SuwayomiResults>(`mutation($input:FetchSourceMangaInput!){
      result:fetchSourceManga(input:$input){mangas{${CARD}} hasNextPage}}`, { input })
    if (!Array.isArray(result.mangas) || typeof result.hasNextPage !== 'boolean') throw invalid()
    result.mangas.forEach(checkedManga)
    return result
  }

  async extensions(refresh: boolean): Promise<SuwayomiExtension[]> {
    if (!refresh) return nodes(await this.run<SuwayomiNodes<SuwayomiExtension>>(
      `{result:extensions{nodes{${EXTENSION}}}}`))
    const result = await this.run<ExtensionsResult>(
      `mutation{result:fetchExtensions(input:{}){extensions{${EXTENSION}}}}`)
    if (!Array.isArray(result.extensions)) throw invalid()
    return result.extensions
  }

  async changeExtension(id: string, action: SuwayomiExtensionAction): Promise<void> {
    const patch: Record<string, Object> = {}
    patch[action] = true
    const result = await this.run<ExtensionResult>(`mutation($id:String!,$patch:UpdateExtensionPatchInput!){
      result:updateExtension(input:{id:$id,patch:$patch}){extension{${EXTENSION}}}}`, { id, patch })
    const row = result.extension
    if ((row && row.pkgName !== id) || (action === 'uninstall' ? row?.isInstalled :
      (!row?.isInstalled || (action === 'update' && row.hasUpdate)))) throw invalid()
  }

  async enqueue(ids: number[]): Promise<void> {
    if (!ids.length || ids.some((id: number): boolean => !Number.isSafeInteger(id) || id <= 0)) throw invalid()
    const input: DownloadIdsInput = { ids: ids }
    const result = await this.run<QueueResult>(
      'mutation($input:EnqueueChapterDownloadsInput!){result:enqueueChapterDownloads(input:$input){downloadStatus{state}}}',
      { input })
    if (!result.downloadStatus) throw invalid()
  }

  async queue(action?: SuwayomiQueueAction, id?: number, to?: number): Promise<SuwayomiQueue> {
    if (!action) return this.run<SuwayomiQueue>(`{result:downloadStatus{${DOWNLOADS}}}`)
    const input: Record<string, Object> = {}
    if (action === 'reorderChapterDownload') {
      if (id === undefined || to === undefined) throw invalid()
      input['chapterId'] = id
      input['to'] = to
    } else if (id !== undefined) {
      input['id'] = id
    }
    const type = action.charAt(0).toUpperCase() + action.slice(1) + 'Input'
    const response = await this.run<QueueResult>(
      `mutation($input:${type}!){result:${action}(input:$input){downloadStatus{${DOWNLOADS}}}}`, { input })
    if (!response.downloadStatus) throw invalid()
    return response.downloadStatus
  }

  async deleteDownload(id: number): Promise<void> {
    await this.run<Object>('mutation($id:Int!){result:deleteDownloadedChapter(input:{id:$id}){clientMutationId}}', { id })
  }

  async updates(): Promise<SuwayomiUpdates> {
    return this.run<SuwayomiUpdates>(`{result:libraryUpdateStatus{${UPDATES}}}`)
  }

  async updateLibrary(stop: boolean, category?: number): Promise<void> {
    if (stop) {
      await this.run<Object>('mutation{result:updateStop(input:{}){clientMutationId}}')
      return
    }
    const input: Record<string, Object> = {}
    if (category !== undefined) input['categories'] = [category]
    await this.run<Object>('mutation($input:UpdateLibraryInput!){result:updateLibrary(input:$input){clientMutationId}}', { input })
  }
}
