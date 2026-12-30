import type { BackupUndo } from '../model/BackupUndo'
import type { RouteHint } from './model/LlmModelRoutes'
import { LlmModelRoutes } from './model/LlmModelRoutes'
import { secureRandomBytes } from '../SecureRandom'
import { sha256Hex } from '../Sha256'
import { common } from '@kit.AbilityKit'
import { asset } from '@kit.AssetStoreKit'
import { AppStorageV2 } from '@kit.ArkUI'
import { buffer } from '@kit.ArkTS'
import { BusinessError } from '@kit.BasicServicesKit'
import { COMIC_VISUAL_ROUTE_KOHARU, KoharuServerEndpoint } from './settings/KoharuServerEndpoint'
import { KomaTranslationLlmSource } from './KomaTranslationLlmSource'
import { LlmSourceProfile, allowsKeylessLlmSource, supportsMangaTranslation, LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL } from './model/LlmSourceProfile'
import { CodexOAuthTokenSet } from './model/CodexOAuth'
import { CodexOAuthTokenCodec, CODEX_OAUTH_TOKEN_STORE_MAX_CHARS } from './services/CodexOAuthTokenCodec'
import { MAX_LLM_SOURCE_PROFILES, MAX_LLM_SOURCE_PROFILE_STORE_CHARS } from './services/LlmSourceProfileContract'

/** Only this non-sensitive revision is reactive. The backup exporter reads
 * settings directly only when preparing the authenticated encryption payload. */
@ObservedV2
export class KomaTranslationSettingsState {
  @Trace revision: number = 0
}

export function connectKomaTranslationSettings(): KomaTranslationSettingsState {
  return AppStorageV2.connect(KomaTranslationSettingsState, 'komaReaderTranslation',
    () => new KomaTranslationSettingsState())!
}

export const MAX_COMIC_TRANSLATION_CONFIGURATIONS: number = 16
export const MAX_COMIC_TRANSLATION_CONFIGURATION_NAME: number = 60

/** A named configuration owns the route and its parameters. The model source
 * registry, model downloads, and runtime revision remain shared. */
export class KomaTranslationConfiguration {
  configurationId: string = 'default'
  configurationName: string = ''
  route: string = 'local'
  sourceLanguage: string = 'auto'
  targetLanguage: string = 'zh-CN'
  apiBaseUrl: string = ''
  apiModel: string = ''
  apiKey: string = ''
  reasoningEffort: string = ''
  sourceProfileId: string = ''
  multimodal: boolean = true
  sidecarUrl: string = ''
  sidecarUsername: string = ''
  sidecarPassword: string = ''
  koharuUrl: string = ''
  koharuToken: string = ''
  toriiApiKey: string = ''
  toriiModel: string = 'gemini-3.1-flash-lite'
  toriiFont: string = 'noto'

  applyConfiguration(source: KomaTranslationConfiguration): void {
    this.configurationId = source.configurationId
    this.configurationName = source.configurationName
    this.route = source.route
    this.sourceLanguage = source.sourceLanguage
    this.targetLanguage = source.targetLanguage
    this.apiBaseUrl = source.apiBaseUrl
    this.apiModel = source.apiModel
    this.apiKey = source.apiKey
    this.reasoningEffort = source.reasoningEffort
    this.sourceProfileId = source.sourceProfileId
    this.multimodal = source.multimodal
    this.sidecarUrl = source.sidecarUrl
    this.sidecarUsername = source.sidecarUsername
    this.sidecarPassword = source.sidecarPassword
    this.koharuUrl = source.koharuUrl
    this.koharuToken = source.koharuToken
    this.toriiApiKey = source.toriiApiKey
    this.toriiModel = source.toriiModel
    this.toriiFont = source.toriiFont
  }

  configuration(): KomaTranslationConfiguration {
    const value = new KomaTranslationConfiguration()
    value.applyConfiguration(this)
    return value
  }
}

/** Keep the active configuration in the original flat fields. Runtime callers
 * and legacy backups still see the active values, while inactive configurations
 * carry their own credentials in the same encrypted store. */
export class KomaTranslationSettingsSnapshot extends KomaTranslationConfiguration {
  revision: number = 0
  llmSources: KomaTranslationLlmSource[] = []
  otherConfigurations: KomaTranslationConfiguration[] = []

  textConfigured(): boolean {
    const source = this.textSource()
    return source !== null && !source.profile.modelDisabled(this.apiModel) &&
      supportsMangaTranslation(source.profile, this.multimodal, this.apiModel) &&
      (source.profile.sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL
        ? CodexOAuthTokenCodec.parse(source.codexTokens) !== null
        : (source.apiKey.trim().length > 0 || allowsKeylessLlmSource(source.profile))) && this.apiModel.length > 0
  }

  textSource(): KomaTranslationLlmSource | null {
    return this.llmSources.find((source: KomaTranslationLlmSource): boolean =>
      source.profile.sourceProfileId === this.sourceProfileId) ?? null
  }

  configured(): boolean {
    if (this.route === COMIC_VISUAL_ROUTE_KOHARU) return this.koharuUrl.length > 0
    if (this.route === 'torii_whole_page') return this.toriiApiKey.length > 0
    // Reuse the original MTU connection fields when loading saved profiles.
    if (this.route === 'self_hosted') {
      return this.sidecarUrl.length > 0 && this.sidecarUsername.length > 0 && this.sidecarPassword.length > 0
    }
    return this.textConfigured()
  }

  referencesSource(profileId: string): boolean {
    return this.sourceProfileId === profileId ||
      this.otherConfigurations.some((item: KomaTranslationConfiguration): boolean => item.sourceProfileId === profileId)
  }

  configurationIdentity(): string {
    const bytes = buffer.from(JSON.stringify([this.configuration(), this.otherConfigurations]), 'utf8')
    return sha256Hex(new Uint8Array(bytes.buffer))
  }

  selectConfiguration(id: string): boolean {
    const index = this.otherConfigurations.findIndex((item: KomaTranslationConfiguration): boolean =>
      item.configurationId === id)
    if (index < 0) return false
    const next = this.otherConfigurations[index]
    this.otherConfigurations[index] = this.configuration()
    this.applyConfiguration(next)
    return true
  }

  copy(): KomaTranslationSettingsSnapshot {
    const value = new KomaTranslationSettingsSnapshot()
    value.applyConfiguration(this)
    value.revision = this.revision
    value.llmSources = this.llmSources.map((source: KomaTranslationLlmSource): KomaTranslationLlmSource => source.copy())
    value.otherConfigurations = this.otherConfigurations.map((item: KomaTranslationConfiguration): KomaTranslationConfiguration =>
      item.configuration())
    return value
  }
}

const TRANSLATION_ASSET_ALIAS: string = 'koma.reader.translation.configuration.v1'
// Match NextE's 16-source/token/API-key capacities; keep the existing 1024-byte
// encrypted chunks and atomic manifest rather than truncating a valid source.
const MAX_CONFIGURATION_CHARS: number = MAX_LLM_SOURCE_PROFILE_STORE_CHARS +
  MAX_LLM_SOURCE_PROFILES * (CODEX_OAUTH_TOKEN_STORE_MAX_CHARS + 16 * 1024) +
    MAX_COMIC_TRANSLATION_CONFIGURATIONS * 64 * 1024

interface SourceEdit {
  id: string
  revision: number
}

class KomaTranslationManifest {
  format: string = 'koma-reader-translation-chunks-v1'
  id: string = ''
  revision: number = 0
  chunks: number = 0
  bytes: number = 0
  sha256: string = ''
}

/**
 * AssetStore SECRET is limited to 1024 bytes (Huawei asset-js-add).
 * Immutable encrypted chunks become current only with one atomic short manifest write.
 * Readers/writers share one queue; failed staging never changes the committed configuration.
 */
export class KomaTranslationSettings {
  private static writes: Promise<void> = Promise.resolve()

  static runtimeRevision(): number { return connectKomaTranslationSettings().revision }

  static assertRevision(expected: number, actual: number = KomaTranslationSettings.runtimeRevision()): void {
    if (expected >= 0 && (actual !== expected || KomaTranslationSettings.runtimeRevision() !== expected)) {
      throw new Error('reader_translation_configuration_changed')
    }
  }

  private static bytes(value: string): Uint8Array {
    return new Uint8Array(buffer.from(value, 'utf8').buffer)
  }

  private static identity(alias: string = TRANSLATION_ASSET_ALIAS): asset.AssetMap {
    const values: asset.AssetMap = new Map<asset.Tag, asset.Value>()
    values.set(asset.Tag.ALIAS, KomaTranslationSettings.bytes(alias))
    return values
  }

  /** @throws 身份摘要失败时中断当前目录操作，不能沿用其他凭据的能力。 */
  static bindModelCatalog(source: KomaTranslationLlmSource): void {
    const profile = source.profile
    if (profile.providerPresetId || !profile.baseUrl || !profile.capabilities.modelCatalog) {
      LlmModelRoutes.bind(profile, '')
      return
    }
    const identity = KomaTranslationSettings.digest(KomaTranslationSettings.bytes(JSON.stringify(
      [profile.sourceProfileId, profile.baseUrl, source.apiKey])))
    LlmModelRoutes.bind(profile, identity)
  }

  /** @throws 读取、校验或写入失败时向恢复事务传播，统一回滚。 */
  static checkedBackup(snapshot: KomaTranslationSettingsSnapshot, publicOnly: boolean): KomaTranslationSettingsSnapshot {
    if (!snapshot || (snapshot.llmSources !== undefined && !Array.isArray(snapshot.llmSources))) {
      throw new Error('backup_content_invalid')
    }
    const value = KomaTranslationSettings.decode(JSON.stringify(snapshot), true)
    const raw = [snapshot, ...(snapshot.otherConfigurations ?? [])]
    const configs: KomaTranslationConfiguration[] = [value, ...value.otherConfigurations]
    configs.forEach((config: KomaTranslationConfiguration, index: number): void => {
      const record = raw[index] as Object as Record<string, Object>
      const decoded = config as Object as Record<string, Object>
      for (const key of Object.keys(new KomaTranslationConfiguration())) {
        if (record[key] !== undefined && typeof record[key] !== typeof decoded[key]) throw new Error('backup_content_invalid')
      }
      if (!record['route'] || (publicOnly && (config.apiKey || config.toriiApiKey || config.sidecarPassword || config.koharuToken))) {
        throw new Error('backup_content_invalid')
      }
    })
    for (const source of value.llmSources) {
      if (publicOnly && (source.apiKey || source.codexTokens || source.profile.accountIdentityHash)) {
        throw new Error('backup_content_invalid')
      }
    }
    return value
  }

  // The regular editor reconciles OAuth against a possibly newer login.
  // Here the authenticated snapshot itself owns tokens and selected routes.
  /** @throws 校验或存储操作失败时中止备份事务。 */
  static restoreFromBackup(_context: common.Context, snapshot: KomaTranslationSettingsSnapshot,
    undo?: BackupUndo, publicOnly: boolean = false): Promise<void> {
    const value = KomaTranslationSettings.checkedBackup(snapshot, publicOnly)
    const task = KomaTranslationSettings.writes.then(async (): Promise<void> => {
      const old = await KomaTranslationSettings.read(true)
      if (publicOnly) {
        const matched = new Set<string>()
        for (const source of value.llmSources) {
          const p = source.profile
          const local = old.llmSources.find((entry: KomaTranslationLlmSource): boolean =>
            p.sourceProfileId === entry.profile.sourceProfileId && p.providerPresetId === entry.profile.providerPresetId &&
            p.baseUrl === entry.profile.baseUrl && p.sourceType === entry.profile.sourceType)
          if (local) {
            matched.add(p.sourceProfileId)
            source.apiKey = local.apiKey
            source.codexTokens = local.codexTokens
            p.accountIdentityHash = local.profile.accountIdentityHash
          }
        }
        const previous: KomaTranslationConfiguration[] = [old, ...old.otherConfigurations]
        for (const config of [value, ...value.otherConfigurations]) {
          const local = previous.find((entry: KomaTranslationConfiguration): boolean => entry.configurationId === config.configurationId)
          if (!local) continue
          if (config.apiBaseUrl === local.apiBaseUrl && config.sourceProfileId === local.sourceProfileId &&
            (!config.sourceProfileId || matched.has(config.sourceProfileId))) config.apiKey = local.apiKey
          if (config.sidecarUrl === local.sidecarUrl && config.sidecarUsername === local.sidecarUsername) {
            config.sidecarPassword = local.sidecarPassword
          }
          if (config.koharuUrl === local.koharuUrl) config.koharuToken = local.koharuToken
          config.toriiApiKey = local.toriiApiKey // Torii has a fixed service endpoint.
        }
      }
      await KomaTranslationSettings.commit(value, true, undefined, true, undo)
    })
    KomaTranslationSettings.writes = task.then((): void => {}, (): void => {})
    return task
  }

  static load(_context: common.Context, backup: boolean = false): Promise<KomaTranslationSettingsSnapshot> {
    LlmModelRoutes.restore(_context)
    const task = KomaTranslationSettings.writes.then((): Promise<KomaTranslationSettingsSnapshot> =>
      KomaTranslationSettings.read(backup))
    KomaTranslationSettings.writes = task.then((): void => {}, (): void => {})
    return task
  }

  /** @throws 配置凭据解码失败时向读取或提交过程传播。 */
  private static text(bytes: Uint8Array): string {
    const exact = new Uint8Array(bytes.byteLength)
    exact.set(bytes)
    return buffer.from(exact.buffer).toString('utf8')
  }

  private static hex(bytes: Uint8Array): string {
    return Array.from(bytes).map((value: number): string => value.toString(16).padStart(2, '0')).join('')
  }

  /** @throws 摘要失败时向配置读写流程传播，不使用未验证的配置或账号身份。 */
  private static digest(bytes: Uint8Array): string {
    return sha256Hex(bytes)
  }

  private static chunkAlias(id: string, index: number): string {
    return `${TRANSLATION_ASSET_ALIAS}.chunk.${id}.${index}`
  }

  private static async readAsset(alias: string = TRANSLATION_ASSET_ALIAS): Promise<Uint8Array | null> {
    const query = KomaTranslationSettings.identity(alias)
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL)
    query.set(asset.Tag.RETURN_LIMIT, 1)
    let rows: asset.AssetMap[]
    try { rows = await asset.query(query) }
    catch (error) {
      if ((error as BusinessError).code === 24000002) return null
      throw new Error('reader_translation_configuration_read_failed')
    }
    if (rows.length === 0) return null
    const secret = rows[0].get(asset.Tag.SECRET) as Uint8Array | undefined
    if (secret === undefined || secret.byteLength === 0 || secret.byteLength > 1024) {
      throw new Error('reader_translation_configuration_invalid')
    }
    return secret
  }

  private static manifest(raw: string): KomaTranslationManifest | null {
    let value: KomaTranslationManifest
    try { value = JSON.parse(raw) as KomaTranslationManifest }
    catch (_error) { throw new Error('reader_translation_configuration_invalid') }
    if (value === null || typeof value !== 'object' || Array.isArray(value)) {
      throw new Error('reader_translation_configuration_invalid')
    }
    if (value.format === undefined) return null // Previously saved short inline configuration.
    if (value.format !== 'koma-reader-translation-chunks-v1' || !/^[0-9a-f]{32}$/.test(value.id) ||
      !Number.isSafeInteger(value.revision) || value.revision < 0 || !Number.isInteger(value.chunks) ||
      !Number.isInteger(value.bytes) || value.bytes <= 0 || value.bytes > MAX_CONFIGURATION_CHARS * 4 ||
      value.chunks !== Math.ceil(value.bytes / 1024) || !/^[0-9a-f]{64}$/.test(value.sha256)) {
      throw new Error('reader_translation_configuration_invalid')
    }
    return value
  }

  /** @throws 凭据分段读取或完整性校验失败时向设置与备份流程传播。 */
  private static async read(backup: boolean = false): Promise<KomaTranslationSettingsSnapshot> {
    const root = await KomaTranslationSettings.readAsset()
    if (root === null) return new KomaTranslationSettingsSnapshot()
    let raw = KomaTranslationSettings.text(root)
    const manifest = KomaTranslationSettings.manifest(raw)
    if (manifest !== null) {
      const bytes = new Uint8Array(manifest.bytes)
      let offset = 0
      for (let index = 0; index < manifest.chunks; index += 1) {
        const chunk = await KomaTranslationSettings.readAsset(KomaTranslationSettings.chunkAlias(manifest.id, index))
        const expected = Math.min(1024, manifest.bytes - offset)
        if (chunk === null || chunk.byteLength !== expected) throw new Error('reader_translation_configuration_invalid')
        bytes.set(chunk, offset); offset += chunk.byteLength
      }
      if (KomaTranslationSettings.digest(bytes) !== manifest.sha256) throw new Error('reader_translation_configuration_invalid')
      raw = KomaTranslationSettings.text(bytes)
    }
    const value = KomaTranslationSettings.decode(raw, backup)
    if (manifest !== null && value.revision !== manifest.revision) throw new Error('reader_translation_configuration_invalid')
    connectKomaTranslationSettings().revision = Math.max(KomaTranslationSettings.runtimeRevision(), value.revision)
    return value
  }

  /** @throws 安全配置分段写入失败时交由提交方清理并报告。 */
  private static async writeAsset(alias: string, bytes: Uint8Array): Promise<void> {
    if (bytes.byteLength === 0 || bytes.byteLength > 1024) throw new Error('reader_translation_configuration_invalid')
    const attrs = KomaTranslationSettings.identity(alias)
    attrs.set(asset.Tag.SECRET, bytes)
    attrs.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED)
    attrs.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE)
    await asset.add(attrs)
  }

  private static async removeChunks(id: string, count: number): Promise<void> {
    for (let index = 0; index < count; index += 1) {
      try { await asset.remove(KomaTranslationSettings.identity(KomaTranslationSettings.chunkAlias(id, index))) }
      catch (_error) { /* A cleanup failure cannot undo an already committed manifest. */ }
    }
  }

  static save(_context: common.UIAbilityContext, next: KomaTranslationSettingsSnapshot): Promise<void> {
    return KomaTranslationSettings.enqueueSave(next, false)
  }

  // A consumer form owns its binding and visual options, never the source registry.
  // A retained page can predate a source add/delete performed in the manager.
  static saveConfiguration(_context: common.UIAbilityContext, next: KomaTranslationSettingsSnapshot,
    expectedIdentity: string = ''): Promise<void> {
    return KomaTranslationSettings.enqueueSave(next, true, false, expectedIdentity)
  }

  static saveSources(_context: common.UIAbilityContext, next: KomaTranslationSettingsSnapshot,
    edit?: SourceEdit): Promise<void> {
    return KomaTranslationSettings.enqueueSave(next, false, true, '', edit)
  }

  // Compare the exact connection that failed, not the translation configuration or a shared host.
  static glmSwitchCurrent(snapshot: KomaTranslationSettingsSnapshot, expected: LlmSourceProfile, model: string): boolean {
    const source = snapshot.llmSources.find(item => item.profile.sourceProfileId === expected.sourceProfileId)
    return !!source && source.apiKey.trim().length > 0 && source.profile.sourceRevision === expected.sourceRevision &&
      source.profile.createdAt === expected.createdAt && source.profile.updatedAt === expected.updatedAt &&
      source.profile.requestIdentity() === expected.requestIdentity() &&
      LlmModelRoutes.canSwitchGlm(expected, model) && LlmModelRoutes.canSwitchGlm(source.profile, model)
  }

  // A confirmed change owns only this connection's generation route. Re-read inside the
  // writer queue so no credentials, restrictions or other consumers are copied from a stale draft.
  static switchGlmGeneral(expected: LlmSourceProfile, model: string, stillCurrent: () => boolean): Promise<boolean> {
    const profile = expected.copy()
    const task = KomaTranslationSettings.writes.then(async (): Promise<boolean> => {
      const current = await KomaTranslationSettings.read()
      if (!stillCurrent() || !KomaTranslationSettings.glmSwitchCurrent(current, profile, model)) return false
      const source = current.llmSources.find(item => item.profile.sourceProfileId === profile.sourceProfileId)!
      source.profile.glmGeneral = true
      source.profile.sourceRevision++
      source.profile.updatedAt = Date.now()
      await KomaTranslationSettings.commit(current, true, stillCurrent)
      return true
    })
    KomaTranslationSettings.writes = task.then((): void => {}, (): void => {})
    return task
  }

  private static enqueueSave(next: KomaTranslationSettingsSnapshot, preserveSources: boolean,
    preserveConfigurations: boolean = false, expectedIdentity: string = '', edit?: SourceEdit): Promise<void> {
    const draft = next.copy()
    const task = KomaTranslationSettings.writes.then(async (): Promise<void> => {
      const current = await KomaTranslationSettings.read()
      if (expectedIdentity.length > 0 && current.configurationIdentity() !== expectedIdentity) {
        throw new Error('comic_translation_configurations_changed')
      }
      // An editor owns one row. A switch, token refresh or edit on a different connection
      // must survive even when it was queued after the editor read the registry.
      if (edit) {
        const index = current.llmSources.findIndex(item => item.profile.sourceProfileId === edit.id)
        const replacement = draft.llmSources.find(item => item.profile.sourceProfileId === edit.id)
        if ((index < 0 ? 0 : current.llmSources[index].profile.sourceRevision) !== edit.revision) {
          throw new Error('reader_translation_configuration_changed')
        }
        draft.llmSources = current.llmSources.slice()
        if (index < 0 && replacement) draft.llmSources.push(replacement)
        else if (replacement) draft.llmSources[index] = replacement
        else if (index >= 0) draft.llmSources.splice(index, 1)
      } else if (preserveConfigurations && draft.revision !== current.revision &&
        current.llmSources.some(item => item.profile.glmGeneral &&
          !draft.llmSources.some(next => next.profile.sourceProfileId === item.profile.sourceProfileId &&
            next.profile.glmGeneral))) throw new Error('reader_translation_configuration_changed')
      // Keep the stored sources for credential merging when saveSources replaces the list on current.
      const storedSources = current.llmSources
      const value = preserveConfigurations ? current : draft
      if (preserveSources) {
        value.llmSources = storedSources
      } else if (preserveConfigurations) {
        value.llmSources = draft.llmSources
      }
      // Ordinary form saves cannot overwrite a refresh token rotated since the form loaded.
      for (const source of value.llmSources) {
        const existing = storedSources.find((item: KomaTranslationLlmSource): boolean =>
          item.profile.sourceProfileId === source.profile.sourceProfileId)
        // A retained editor may predate the switch. Only switchGlmGeneral upgrades an existing GLM ID.
        if (preserveConfigurations && existing?.profile.providerPresetId === 'glm-cn' &&
          source.profile.providerPresetId === 'glm-cn') source.profile.glmGeneral = existing.profile.glmGeneral
        if (source.profile.sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL &&
          existing?.profile.sourceType === LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL) {
          source.codexTokens = existing.codexTokens
          source.profile.accountIdentityHash = existing.profile.accountIdentityHash
          source.profile.sourceRevision = Math.max(source.profile.sourceRevision, existing.profile.sourceRevision)
        } else {
          source.codexTokens = ''
        }
      }
      await KomaTranslationSettings.commit(value, true)
    })
    KomaTranslationSettings.writes = task.then((): void => {}, (): void => {})
    return task
  }

  static updateSourceTokens(_context: common.UIAbilityContext, sourceProfileId: string,
    tokens: CodexOAuthTokenSet | null, previousRefreshToken: string = ''): Promise<void> {
    const encoded = tokens === null ? '' : CodexOAuthTokenCodec.serialize(tokens)
    const task = KomaTranslationSettings.writes.then(async (): Promise<void> => {
      const current = await KomaTranslationSettings.read()
      const source = current.llmSources.find((item: KomaTranslationLlmSource): boolean =>
        item.profile.sourceProfileId === sourceProfileId)
      if (source === undefined || source.profile.sourceType !== LLM_SOURCE_TYPE_CODEX_OAUTH_EXPERIMENTAL) {
        throw new Error('LLM source no longer exists')
      }
      if (previousRefreshToken.length > 0 &&
        CodexOAuthTokenCodec.parse(source.codexTokens)?.refreshToken !== previousRefreshToken) {
        throw new Error('LLM source credentials changed')
      }
      source.codexTokens = encoded
      if (previousRefreshToken.length === 0) {
        source.profile.accountIdentityHash = tokens === null || tokens.accountId.length === 0 ? '' :
          KomaTranslationSettings.digest(KomaTranslationSettings.bytes(tokens.accountId.trim()))
        source.profile.sourceRevision += 1
        source.profile.updatedAt = Date.now()
      }
      // A same-account automatic refresh is credential maintenance, not a user config change:
      // advancing the revision here would invalidate the Reader request that caused the refresh.
      await KomaTranslationSettings.commit(current, previousRefreshToken.length === 0)
    })
    KomaTranslationSettings.writes = task.then((): void => {}, (): void => {})
    return task
  }

  private static selectedModels(value: KomaTranslationSettingsSnapshot, id: string): string[] {
    const configs: KomaTranslationConfiguration[] = [value, ...value.otherConfigurations]
    return configs.filter((item: KomaTranslationConfiguration): boolean =>
      item.sourceProfileId === id && !!item.apiModel).map((item: KomaTranslationConfiguration): string => item.apiModel)
  }

  // Discovery is not a save. Bind only explicit selections at the same atomic
  // commit as the source and model, using the current URL and credential.
  /** @throws 无法确定目录身份时保留上次完整配置。 */
  private static encode(value: KomaTranslationSettingsSnapshot): string {
    const wire = value.copy()
    for (const source of wire.llmSources) {
      KomaTranslationSettings.bindModelCatalog(source)
      const models = KomaTranslationSettings.selectedModels(value, source.profile.sourceProfileId)
      const hints = LlmModelRoutes.selected(source.profile, models)
      if (hints.length) source.selectedRoutes = hints
    }
    // The existing size guard rejects the entire write before staging any chunks.
    return JSON.stringify(wire)
  }

  /** @throws 配置校验、随机标识、摘要或安全存储写入失败时向调用方传播。 */
  private static async commit(value: KomaTranslationSettingsSnapshot, advanceRevision: boolean,
    stillCurrent?: () => boolean, backup: boolean = false, undo?: BackupUndo): Promise<void> {
    KomaTranslationSettings.validate(value)
    const root = await KomaTranslationSettings.readAsset()
    const previous = root === null ? null : KomaTranslationSettings.manifest(KomaTranslationSettings.text(root))
    const previousRevision = previous?.revision ?? (root === null ? 0 :
      KomaTranslationSettings.decode(KomaTranslationSettings.text(root)).revision)
    value.revision = advanceRevision
      ? Math.max(Date.now(), KomaTranslationSettings.runtimeRevision() + 1, previousRevision + 1)
      : previousRevision
    const raw = backup ? JSON.stringify(value) : KomaTranslationSettings.encode(value)
    if (raw.length > MAX_CONFIGURATION_CHARS) throw new Error('reader_translation_configuration_invalid')
    const bytes = KomaTranslationSettings.bytes(raw)
    const manifest = new KomaTranslationManifest()
    manifest.id = KomaTranslationSettings.hex(secureRandomBytes(16))
    if (manifest.id === previous?.id) throw new Error('reader_translation_configuration_write_failed')
    manifest.revision = value.revision
    manifest.bytes = bytes.byteLength
    manifest.chunks = Math.ceil(bytes.byteLength / 1024)
    manifest.sha256 = KomaTranslationSettings.digest(bytes)
    const restoreRoot = async (): Promise<void> => {
      if (root !== null) await KomaTranslationSettings.writeAsset(TRANSLATION_ASSET_ALIAS, root)
      else if (await KomaTranslationSettings.readAsset() !== null) await asset.remove(KomaTranslationSettings.identity())
      connectKomaTranslationSettings().revision = previousRevision
    }
    let publishing = false
    let staged = 0
    try {
      for (let index = 0; index < manifest.chunks; index += 1) {
        staged = index + 1
        await KomaTranslationSettings.writeAsset(KomaTranslationSettings.chunkAlias(manifest.id, index),
          bytes.slice(index * 1024, Math.min(bytes.byteLength, (index + 1) * 1024)))
      }
      // The chapter binding is stored separately and can change while staging encrypted chunks.
      if (stillCurrent && !stillCurrent()) throw new Error('reader_translation_configuration_changed')
      publishing = true
      await KomaTranslationSettings.writeAsset(TRANSLATION_ASSET_ALIAS,
        KomaTranslationSettings.bytes(JSON.stringify(manifest)))
    } catch (error) {
      // A failed IPC acknowledgement can arrive after the root became visible.
      if (publishing && undo) {
        undo.add(async (): Promise<void> => {
          await restoreRoot()
          await KomaTranslationSettings.removeChunks(manifest.id, staged)
        })
      } else await KomaTranslationSettings.removeChunks(manifest.id, staged)
      if (undo) throw undo.assetFailure('reader_translation_configuration_write_failed', error as Error)
      throw new Error('reader_translation_configuration_write_failed')
    }
    connectKomaTranslationSettings().revision = value.revision
    // Hold the previous encrypted chunks until checkpoint commit. The in-memory
    // root also distinguishes a first install from a stored default configuration.
    if (undo) {
      undo.add(async (): Promise<void> => {
        await restoreRoot()
        await KomaTranslationSettings.removeChunks(manifest.id, manifest.chunks)
      })
      if (previous !== null) {
        undo.afterCommit((): Promise<void> => KomaTranslationSettings.removeChunks(previous.id, previous.chunks))
      }
    } else if (previous !== null) await KomaTranslationSettings.removeChunks(previous.id, previous.chunks)
  }

  /** @throws 不能解析安全存储或绑定来源时拒绝发布该配置。 */
  private static decode(raw: string, backup: boolean = false): KomaTranslationSettingsSnapshot {
    if (raw.length === 0 || raw.length > MAX_CONFIGURATION_CHARS) throw new Error('reader_translation_configuration_invalid')
    let record: Record<string, Object>
    try { record = JSON.parse(raw) as Record<string, Object> }
    catch (_error) { throw new Error('reader_translation_configuration_invalid') }
    if (record === null || typeof record !== 'object' || Array.isArray(record)) throw new Error('reader_translation_configuration_invalid')
    const value = new KomaTranslationSettingsSnapshot()
    value.applyConfiguration(KomaTranslationSettings.decodeConfiguration(record))
    const other = record['otherConfigurations']
    if (other !== undefined) {
      if (!Array.isArray(other) || other.length >= MAX_COMIC_TRANSLATION_CONFIGURATIONS) {
        throw new Error('reader_translation_configuration_invalid')
      }
      value.otherConfigurations = (other as Object[]).map((item: Object): KomaTranslationConfiguration =>
        KomaTranslationSettings.decodeConfiguration(item as Record<string, Object>))
    }
    if (Array.isArray(record['llmSources'])) {
      value.llmSources = KomaTranslationLlmSource.decode(JSON.stringify(record['llmSources']))
    } else if (value.apiBaseUrl.length > 0) {
      // Migrate the existing single API source in memory; persist only on a successful user save.
      const source = new KomaTranslationLlmSource()
      source.profile.sourceProfileId = 'koma-api-original'
      source.profile.displayName = 'OpenAI API'
      source.profile.baseUrl = value.apiBaseUrl
      source.profile.sourceRevision = 1
      source.profile.capabilities.responses = true
      source.profile.capabilities.imageInput = true
      source.profile.capabilities.modelCatalog = true
      source.apiKey = value.apiKey
      value.llmSources = [source]
      value.sourceProfileId = source.profile.sourceProfileId
    }
    value.revision = typeof record['revision'] === 'number' ? record['revision'] as number : 0
    KomaTranslationSettings.validate(value)
    const sources = record['llmSources'] as KomaTranslationLlmSource[] | undefined
    value.llmSources.forEach((source: KomaTranslationLlmSource, index: number): void => {
      const models = KomaTranslationSettings.selectedModels(value, source.profile.sourceProfileId)
      const hints = sources?.[index]?.selectedRoutes
      if (hints !== undefined) {
        if (!Array.isArray(hints) || hints.length > models.length || hints.some((hint: RouteHint): boolean =>
          !hint || !models.includes(hint.id) || !['', 'chat', 'responses', 'unsupported'].includes(hint.api) ||
          typeof hint.textOnly !== 'boolean' || (hint.contextLength !== undefined && !Number.isSafeInteger(hint.contextLength)))) {
          if (backup) throw new Error('backup_content_invalid')
        } else {
          source.selectedRoutes = hints.map((hint: RouteHint): RouteHint => ({ id: hint.id, api: hint.api,
            textOnly: hint.textOnly, contextLength: hint.contextLength }))
        }
      }
      if (!backup) {
        KomaTranslationSettings.bindModelCatalog(source)
        LlmModelRoutes.restoreSelected(source.profile, models, source.selectedRoutes)
        source.selectedRoutes = undefined
      }
    })
    return value
  }

  private static decodeConfiguration(record: Record<string, Object>): KomaTranslationConfiguration {
    if (record === null || typeof record !== 'object' || Array.isArray(record)) {
      throw new Error('reader_translation_configuration_invalid')
    }
    const value = new KomaTranslationConfiguration()
    value.configurationId = KomaTranslationSettings.stringField(record, 'configurationId', value.configurationId)
    value.configurationName = KomaTranslationSettings.stringField(record, 'configurationName', '')
    value.route = KomaTranslationSettings.stringField(record, 'route', value.route)
    value.sourceLanguage = KomaTranslationSettings.stringField(record, 'sourceLanguage', value.sourceLanguage)
    value.targetLanguage = KomaTranslationSettings.stringField(record, 'targetLanguage', value.targetLanguage)
    value.apiBaseUrl = KomaTranslationSettings.stringField(record, 'apiBaseUrl', '')
    value.apiModel = KomaTranslationSettings.stringField(record, 'apiModel', '')
    value.apiKey = KomaTranslationSettings.stringField(record, 'apiKey', '')
    value.reasoningEffort = KomaTranslationSettings.stringField(record, 'reasoningEffort', '')
    value.sourceProfileId = KomaTranslationSettings.stringField(record, 'sourceProfileId', '')
    value.multimodal = record['multimodal'] !== false
    value.sidecarUrl = KomaTranslationSettings.stringField(record, 'sidecarUrl', '')
    value.sidecarUsername = KomaTranslationSettings.stringField(record, 'sidecarUsername', '')
    value.sidecarPassword = KomaTranslationSettings.stringField(record, 'sidecarPassword', '')
    value.koharuUrl = KomaTranslationSettings.stringField(record, 'koharuUrl', '')
    value.koharuToken = KomaTranslationSettings.stringField(record, 'koharuToken', '')
    value.toriiApiKey = KomaTranslationSettings.stringField(record, 'toriiApiKey', '')
    value.toriiModel = KomaTranslationSettings.stringField(record, 'toriiModel', value.toriiModel)
    value.toriiFont = KomaTranslationSettings.stringField(record, 'toriiFont', value.toriiFont)
    return value
  }

  private static stringField(record: Record<string, Object>, key: string, fallback: string): string {
    return typeof record[key] === 'string' ? record[key] as string : fallback
  }

  private static validate(value: KomaTranslationSettingsSnapshot): void {
    KomaTranslationLlmSource.decode(JSON.stringify(value.llmSources))
    if (!Number.isSafeInteger(value.revision) || value.revision < 0 ||
      value.otherConfigurations.length >= MAX_COMIC_TRANSLATION_CONFIGURATIONS) {
      throw new Error('reader_translation_configuration_invalid')
    }
    KomaTranslationSettings.validateConfiguration(value)
    const ids: Set<string> = new Set<string>([value.configurationId])
    for (const item of value.otherConfigurations) {
      if (ids.has(item.configurationId)) throw new Error('reader_translation_configuration_invalid')
      ids.add(item.configurationId)
      KomaTranslationSettings.validateConfiguration(item)
    }
  }

  private static validateConfiguration(value: KomaTranslationConfiguration): void {
    const languages: string[] = ['auto', 'zh-CN', 'zh-TW', 'en', 'ja', 'ko', 'fr', 'de', 'es', 'pt', 'ru']
    if (!/^[A-Za-z0-9-]{1,64}$/.test(value.configurationId) ||
      value.configurationName.length > MAX_COMIC_TRANSLATION_CONFIGURATION_NAME ||
      /[\r\n\t]/.test(value.configurationName) ||
      !['local', 'self_hosted', 'torii_whole_page', COMIC_VISUAL_ROUTE_KOHARU].includes(value.route) ||
      !languages.includes(value.sourceLanguage) || value.targetLanguage === 'auto' ||
      !languages.includes(value.targetLanguage) ||
      !['', 'none', 'minimal', 'low', 'medium', 'high', 'xhigh', 'max'].includes(value.reasoningEffort) ||
      !['noto', 'wildwords', 'mashanzheng'].includes(value.toriiFont)) {
      throw new Error('reader_translation_configuration_invalid')
    }
    try {
      const koharuUrl = value.koharuUrl.length > 0 ? KoharuServerEndpoint.baseUrl(value.koharuUrl) : ''
      KoharuServerEndpoint.validateToken(koharuUrl, value.koharuToken)
    } catch (_error) {
      throw new Error('reader_translation_configuration_invalid')
    }
    if ([value.apiBaseUrl, value.sidecarUrl].some((url: string): boolean =>
      url.length > 2048 || (url.length > 0 && !/^https?:\/\/[^\s/@?#]+(?:\/[^\s]*)?$/.test(url))) ||
      value.apiModel.length > 160 || value.toriiModel.length > 160 || value.apiKey.length > 16384 ||
      value.toriiApiKey.length > 8192 || value.sidecarPassword.length > 2048 || value.sidecarUsername.length > 50 ||
      /[\r\n]/.test(value.apiKey + value.toriiApiKey + value.apiModel + value.toriiModel)) {
      throw new Error('reader_translation_configuration_invalid')
    }
  }
}
