import type { BackupUndo } from './BackupUndo'
import { BackupRestoreActivity } from './BackupRestoreActivity'
import { common } from '@kit.AbilityKit'
import { preferences, relationalStore } from '@kit.ArkData'
import { buffer, util } from '@kit.ArkTS'
import { asset } from '@kit.AssetStoreKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { secureRandomBytes } from '../SecureRandom'
import { createSha256 } from '../Sha256'
import { ComicId } from './ComicModels'
import { AppStrings } from '../i18n/AppStrings'
import { readTrackerMappingsToValidate, trackerMappingRecords } from './MigratedPreferenceRecords'

function s(name: string): string {
  return AppStrings.get(name)
}

export type TrackerProviderId = 'anilist' | 'myanimelist' | 'kitsu' | 'mangaupdates' | 'bangumi'
/** Executable remote data clients; pending writes and consumers share this capability boundary. */
export const TRACKER_REMOTE_PROVIDER_IDS: TrackerProviderId[] = ['anilist', 'myanimelist', 'bangumi', 'mangaupdates', 'kitsu']
export type TrackerAccountStatus = 'disconnected' | 'auth_pending' | 'connected' | 'expired' | 'error'
export type TrackerProviderSupportStatus = 'available' | 'planned' | 'unsupported'
export type TrackerMappingState = 'unmapped' | 'candidate' | 'confirmed' | 'rejected' | 'stale'
export type TrackerUpdateStrategy = 'on_chapter_complete' | 'on_reader_close' | 'manual'
export type TrackerAuthPrepareStatus =
  'ready' |
  'provider_config_missing' |
  'secure_storage_unavailable' |
  'provider_unsupported' |
  'pkce_unavailable'

export type TrackerCredentialSecretKind = 'access_token' | 'refresh_token' | 'oauth_code_verifier' | 'bangumi_oauth'
export type TrackerCredentialErrorCode =
  'not_found' |
  'locked' |
  'device_security_required' |
  'access_denied' |
  'storage_unavailable' |
  'corrupted' |
  'quota_exceeded' |
  'unsupported' |
  'invalid_request' |
  'unknown'

export interface TrackerProviderConfig {
  providerId: TrackerProviderId
  displayName: string
  supportStatus: TrackerProviderSupportStatus
  authentication?: 'oauth' | 'token' | 'password'
  authorizationEndpoint?: string
  clientId?: string
  clientSecret?: string
  redirectUri?: string
  scopes: string[]
  supportsPkce: boolean
}

export interface TrackerProviderOAuthConfig {
  providerId: TrackerProviderId
  clientId?: string
  redirectUri?: string
}

export interface TrackerEntryFields {
  volumes?: number
  score?: number
  startedAt?: string
  completedAt?: string
}

export interface TrackerPublicProfile {
  username?: string
  displayName?: string
  providerUserId?: string
}

export interface TrackerAccount {
  providerId: TrackerProviderId
  status: TrackerAccountStatus
  profile?: TrackerPublicProfile
  credentialAccountKey?: string
  connectedAt?: number
  lastSyncAt?: number
  statusReason?: string
}

export interface TrackerBackupAccount {
  account: TrackerAccount
  accessToken?: string
  refreshToken?: string
  bangumiOAuth?: string
}

export interface TrackerBackupCredentials {
  accounts: TrackerBackupAccount[]
  providerOAuthConfigs: TrackerProviderOAuthConfig[]
}

export interface TrackerCredentialAccountRef {
  providerId: TrackerProviderId
  accountKey: string
}

export interface TrackerCredentialSecretRef extends TrackerCredentialAccountRef {
  secretKind: TrackerCredentialSecretKind
}

export interface TrackerCredentialWriteRequest extends TrackerCredentialSecretRef {
  secretBytes: Uint8Array
  expiresAt?: number
}

export interface TrackerCredentialStoreError {
  code: TrackerCredentialErrorCode
  retryable: boolean
  operation: 'write' | 'read' | 'delete'
  providerId?: TrackerProviderId
}

export interface TrackerCredentialStoreResult {
  ok: boolean
  error?: TrackerCredentialStoreError
}

export interface TrackerCredentialSecretStore {
  isAvailable(): boolean
  writeToken(request: TrackerCredentialWriteRequest): Promise<TrackerCredentialStoreResult>
  readToken(ref: TrackerCredentialSecretRef): Promise<Uint8Array | undefined>
  deleteToken(ref: TrackerCredentialSecretRef): Promise<TrackerCredentialStoreResult>
  deleteAccount(ref: TrackerCredentialAccountRef): Promise<TrackerCredentialStoreResult>
}

export interface TrackerOAuthStartRequest {
  providerId: TrackerProviderId
  state: string
  codeChallenge: string
  providerConfig?: TrackerProviderConfig
}

export interface TrackerOAuthStartPreparation {
  status: TrackerAuthPrepareStatus
  providerId: TrackerProviderId
  authorizationUrl?: string
  state?: string
  message: string
}

export interface TrackerOAuthCallbackResult {
  ok: boolean
  state?: string
  codePresent: boolean
  errorCode?: string
  reason?: 'state_mismatch' | 'provider_error' | 'missing_code' | 'invalid_callback'
}

export interface TrackerPkcePair {
  codeVerifier: string
  codeChallenge: string
}

export interface ComicTrackerMapping {
  comicId: ComicId
  providerId: TrackerProviderId
  providerTitleId: string
  providerTitle?: string
  mappingState: TrackerMappingState
  confidence?: number
  userConfirmed: boolean
  createdAt: number
  updatedAt?: number
}

export interface TrackerComicMappingSummary {
  total: number
  confirmed: number
  candidate: number
  stale: number
  rejected: number
  unmapped: number
}

export interface TrackerSyncPreferences {
  autoSyncEnabled: boolean
  updateStrategy: TrackerUpdateStrategy
}

export interface TrackerComicPreferences extends TrackerSyncPreferences {
  accounts: TrackerAccount[]
  comicMappings: ComicTrackerMapping[]
}

export interface TrackerAccountSettings extends TrackerSyncPreferences {
  accounts: TrackerAccount[]
  providerOAuthConfigs: TrackerProviderOAuthConfig[]
}

export interface TrackerPreferences extends TrackerComicPreferences, TrackerAccountSettings {}

export const TRACKER_PREFERENCES_STORE_NAME: string = 'koma_tracker_preferences_v1'
export const TRACKER_ACCOUNTS_KEY: string = 'tracker.accounts'
const TRACKER_RETIRED_CREDENTIALS_KEY: string = 'tracker.retiredCredentials'
export const TRACKER_COMIC_MAPPINGS_KEY: string = 'tracker.comicMappings'
export const TRACKER_PROVIDER_OAUTH_CONFIGS_KEY: string = 'tracker.providerOAuthConfigs'
export const TRACKER_AUTO_SYNC_ENABLED_KEY: string = 'tracker.autoSyncEnabled'
export const TRACKER_UPDATE_STRATEGY_KEY: string = 'tracker.updateStrategy'
export const TRACKER_ASSET_ALIAS_PREFIX: string = 'koma.tracker'
export const TRACKER_ASSET_GROUP_ID: string = 'koma_tracker_credentials'
export const TRACKER_OAUTH_STATE_BYTES: number = 32
export const TRACKER_PKCE_VERIFIER_BYTES: number = 32

// This URI is also registered on EntryAbility for browser callbacks.
export const TRACKER_APP_CALLBACK_URI: string = 'koma://tracker/callback'

export const TRACKER_PROVIDER_CONFIGS: TrackerProviderConfig[] = [
  {
    providerId: 'anilist',
    displayName: 'AniList',
    supportStatus: 'available',
    authorizationEndpoint: 'https://anilist.co/api/v2/oauth/authorize',
    clientId: '55881',
    redirectUri: TRACKER_APP_CALLBACK_URI,
    scopes: [],
    supportsPkce: false,
  },
  {
    providerId: 'myanimelist',
    displayName: 'MyAnimeList',
    supportStatus: 'available',
    authorizationEndpoint: 'https://myanimelist.net/v1/oauth2/authorize',
    clientId: 'c5738b8faba18459c20216543af2cb35',
    redirectUri: TRACKER_APP_CALLBACK_URI,
    scopes: ['list_write'],
    supportsPkce: true,
  },
  {
    providerId: 'kitsu',
    displayName: 'Kitsu',
    supportStatus: 'available',
    authentication: 'password',
    scopes: [],
    supportsPkce: false,
  },
  {
    providerId: 'mangaupdates',
    displayName: 'MangaUpdates',
    supportStatus: 'available',
    authentication: 'password',
    scopes: [],
    supportsPkce: false,
  },
  {
    providerId: 'bangumi',
    displayName: 'Bangumi',
    supportStatus: 'available',
    authentication: 'oauth',
    authorizationEndpoint: 'https://bgm.tv/oauth/authorize',
    clientId: 'bgm74706aea0ee19a0c6',
    clientSecret: '18d9a96ad7c40770ea90f1eec4d50eab',
    redirectUri: TRACKER_APP_CALLBACK_URI,
    scopes: [],
    supportsPkce: false,
  },
]

export const DEFAULT_TRACKER_ACCOUNTS: TrackerAccount[] = TRACKER_PROVIDER_CONFIGS.map((provider: TrackerProviderConfig): TrackerAccount => {
  return {
    providerId: provider.providerId,
    status: 'disconnected',
  }
})

export const DEFAULT_TRACKER_PREFERENCES: TrackerPreferences = {
  accounts: DEFAULT_TRACKER_ACCOUNTS,
  comicMappings: [],
  providerOAuthConfigs: [],
  autoSyncEnabled: false,
  updateStrategy: 'on_chapter_complete',
}

export function getTrackerProviderConfig(providerId: TrackerProviderId): TrackerProviderConfig | undefined {
  return TRACKER_PROVIDER_CONFIGS.find((provider: TrackerProviderConfig): boolean => {
    return provider.providerId === providerId
  })
}

function trackerOptionalText(value: string | undefined): boolean {
  return value === undefined || typeof value === 'string'
}

function trackerOptionalNumber(value: number | undefined): boolean {
  return value === undefined || (typeof value === 'number' && Number.isFinite(value))
}

function trackerAccountMemberValid(value: TrackerAccount): boolean {
  if (value === null || typeof value !== 'object' || Array.isArray(value)) return false
  if (typeof value.providerId !== 'string' || typeof value.status !== 'string') return false
  if (!trackerOptionalText(value.credentialAccountKey) || !trackerOptionalText(value.statusReason) ||
    !trackerOptionalNumber(value.connectedAt) || !trackerOptionalNumber(value.lastSyncAt)) return false
  const profile = value.profile
  if (profile === undefined) return true
  return profile !== null && typeof profile === 'object' && !Array.isArray(profile) &&
    trackerOptionalText(profile.username) && trackerOptionalText(profile.displayName) &&
    trackerOptionalText(profile.providerUserId)
}

function trackerMappingMemberValid(value: ComicTrackerMapping): boolean {
  return value !== null && typeof value === 'object' && !Array.isArray(value) &&
    typeof value.providerId === 'string' && typeof value.comicId === 'string' &&
    typeof value.providerTitleId === 'string' && typeof value.mappingState === 'string' &&
    typeof value.userConfirmed === 'boolean' && typeof value.createdAt === 'number' &&
    Number.isFinite(value.createdAt) && trackerOptionalText(value.providerTitle) &&
    trackerOptionalNumber(value.confidence) && trackerOptionalNumber(value.updatedAt)
}

function trackerOAuthConfigMemberValid(value: TrackerProviderOAuthConfig): boolean {
  return value !== null && typeof value === 'object' && !Array.isArray(value) &&
    typeof value.providerId === 'string' && trackerOptionalText(value.clientId) &&
    trackerOptionalText(value.redirectUri)
}

function normalizeTrackerOAuthText(value: string | undefined): string | undefined {
  if (value === undefined) {
    return undefined
  }
  const normalized = value.trim()
  return normalized.length === 0 ? undefined : normalized
}

export function normalizeTrackerProviderOAuthConfigs(values: TrackerProviderOAuthConfig[]): TrackerProviderOAuthConfig[] {
  if (!Array.isArray(values) || !values.every(trackerOAuthConfigMemberValid)) {
    throw new Error('tracker_provider_configs_invalid')
  }
  const configs: TrackerProviderOAuthConfig[] = []
  values.forEach((config: TrackerProviderOAuthConfig) => {
    const provider = getTrackerProviderConfig(config.providerId)
    if (provider === undefined || provider.supportStatus !== 'available') {
      return
    }
    const next: TrackerProviderOAuthConfig = {
      providerId: provider.providerId,
    }
    const clientId = normalizeTrackerOAuthText(config.clientId)
    if (clientId !== undefined) {
      next.clientId = clientId
    }
    const redirectUri = normalizeTrackerOAuthText(config.redirectUri)
    if (redirectUri !== undefined) {
      next.redirectUri = redirectUri
    }
    if (next.clientId === undefined && next.redirectUri === undefined) {
      return
    }
    const existingIndex = configs.findIndex((item: TrackerProviderOAuthConfig): boolean => item.providerId === next.providerId)
    if (existingIndex < 0) {
      configs.push(next)
    } else {
      configs[existingIndex] = next
    }
  })
  return configs
}

export function getTrackerProviderOAuthConfig(
  providerId: TrackerProviderId,
  configs: TrackerProviderOAuthConfig[],
): TrackerProviderOAuthConfig | undefined {
  return normalizeTrackerProviderOAuthConfigs(configs).find((config: TrackerProviderOAuthConfig): boolean => {
    return config.providerId === providerId
  })
}

export function mergeTrackerProviderOAuthConfig(
  provider: TrackerProviderConfig,
  configs: TrackerProviderOAuthConfig[],
): TrackerProviderConfig {
  const override = getTrackerProviderOAuthConfig(provider.providerId, configs)
  if (override === undefined) {
    return provider
  }
  const merged: TrackerProviderConfig = {
    providerId: provider.providerId,
    displayName: provider.displayName,
    supportStatus: provider.supportStatus,
    authentication: provider.authentication,
    authorizationEndpoint: provider.authorizationEndpoint,
    clientId: override.clientId ?? provider.clientId,
    clientSecret: provider.clientSecret,
    redirectUri: override.redirectUri ?? provider.redirectUri,
    scopes: provider.scopes,
    supportsPkce: provider.supportsPkce,
  }
  return merged
}

export function getConfiguredTrackerProviderConfig(
  providerId: TrackerProviderId,
  configs: TrackerProviderOAuthConfig[],
): TrackerProviderConfig | undefined {
  const provider = getTrackerProviderConfig(providerId)
  return provider === undefined ? undefined : mergeTrackerProviderOAuthConfig(provider, configs)
}

export function getTrackerAccountStatusLabel(status: TrackerAccountStatus): string {
  if (status === 'connected') {
    return s('tracker_status_connected')
  }
  if (status === 'expired') {
    return s('tracker_status_expired')
  }
  if (status === 'error') {
    return s('tracker_status_error')
  }
  return s('tracker_status_disconnected')
}

export function normalizeTrackerUpdateStrategy(value: string): TrackerUpdateStrategy {
  if (value === 'on_reader_close' || value === 'manual') {
    return value
  }
  return 'on_chapter_complete'
}

export function getTrackerUpdateStrategyLabel(strategy: TrackerUpdateStrategy): string {
  if (strategy === 'on_reader_close') {
    return s('tracker_update_strategy_reader_close')
  }
  if (strategy === 'manual') {
    return s('tracker_update_strategy_manual')
  }
  return s('tracker_update_strategy_chapter_complete')
}

export function getTrackerAccountDetail(account: TrackerAccount, secureStorageAvailable: boolean): string {
  if (account.status === 'connected') {
    return account.profile?.displayName ?? account.profile?.username ?? s('tracker_detail_public_profile_saved')
  }
  if (!secureStorageAvailable) {
    return s('tracker_detail_secure_storage_unavailable')
  }
  if (account.status === 'expired') {
    return s('tracker_detail_reauth_required')
  }
  if (account.status === 'error') {
    return getTrackerAccountErrorDetail(account.statusReason)
  }
  return s('tracker_detail_disconnected')
}

function getTrackerAccountErrorDetail(reason: string | undefined): string {
  if (reason === 'secure_storage_unavailable' || reason === 'missing_credential_reference') {
    return s('tracker_detail_account_status_unavailable')
  }
  if (reason === 'provider_config_missing' || reason === 'pkce_unavailable') {
    return s('tracker_detail_connect_unavailable')
  }
  return s('tracker_detail_connect_failed')
}

export function normalizeTrackerAccountStatus(value: string): TrackerAccountStatus {
  if (value === 'auth_pending' || value === 'connected' || value === 'expired' || value === 'error') {
    return value
  }
  return 'disconnected'
}

export function normalizeTrackerAccount(value: TrackerAccount, secureStorageAvailable: boolean): TrackerAccount | undefined {
  const provider = getTrackerProviderConfig(value.providerId)
  if (provider === undefined) {
    return undefined
  }
  const status = normalizeTrackerAccountStatus(value.status)
  const credentialAccountKey = sanitizeOpaqueId(value.credentialAccountKey)
  // Older disconnects discarded the credential reference before a cleanup error.
  // That record represents a signed-out account, not a failed sign-in.
  if (status === 'error' && credentialAccountKey === undefined && value.connectedAt === undefined &&
    ['access_denied', 'invalid_request', 'locked', 'quota_exceeded', 'corrupted', 'unsupported',
      'storage_unavailable', 'unknown'].includes(value.statusReason ?? '')) {
    return { providerId: provider.providerId, status: 'disconnected' }
  }
  const next: TrackerAccount = {
    providerId: provider.providerId,
    status,
  }
  const profile = normalizePublicProfile(value.profile)
  if (profile !== undefined) {
    next.profile = profile
  }
  if (credentialAccountKey !== undefined) {
    next.credentialAccountKey = credentialAccountKey
  }
  if (value.connectedAt !== undefined && value.connectedAt > 0) {
    next.connectedAt = value.connectedAt
  }
  if (value.lastSyncAt !== undefined && value.lastSyncAt > 0) {
    next.lastSyncAt = value.lastSyncAt
  }
  if (value.statusReason !== undefined && value.statusReason.trim().length > 0) {
    next.statusReason = sanitizeStatusReason(value.statusReason)
  }
  if (status === 'connected' && (!secureStorageAvailable || credentialAccountKey === undefined)) {
    next.status = 'error'
    next.statusReason = 'secure_storage_unavailable'
  }
  return next
}

export function mergeTrackerAccounts(savedAccounts: TrackerAccount[], secureStorageAvailable: boolean): TrackerAccount[] {
  if (!Array.isArray(savedAccounts) || !savedAccounts.every(trackerAccountMemberValid)) {
    throw new Error('tracker_accounts_invalid')
  }
  return DEFAULT_TRACKER_ACCOUNTS.map((account: TrackerAccount): TrackerAccount => {
    const saved = savedAccounts.find((item: TrackerAccount): boolean => {
      return item.providerId === account.providerId
    })
    if (saved === undefined) {
      return account
    }
    const normalized = normalizeTrackerAccount(saved, secureStorageAvailable)
    return normalized === undefined ? account : normalized
  })
}

export function normalizeComicTrackerMappings(values: ComicTrackerMapping[]): ComicTrackerMapping[] {
  if (!Array.isArray(values) || !values.every(trackerMappingMemberValid)) {
    throw new Error('tracker_mappings_invalid')
  }
  const mappings: ComicTrackerMapping[] = []
  // Keep the first slot for a work/provider pair. A later record can win
  // by confirmation or timestamp without moving that slot in the result.
  const positions = new Map<string, number>()
  values.forEach((mapping: ComicTrackerMapping) => {
    const provider = getTrackerProviderConfig(mapping.providerId)
    if (provider === undefined || mapping.comicId.trim().length === 0 || mapping.providerTitleId.trim().length === 0) {
      return
    }
    const state = normalizeMappingState(mapping.mappingState)
    const next: ComicTrackerMapping = {
      comicId: mapping.comicId.trim(),
      providerId: provider.providerId,
      providerTitleId: mapping.providerTitleId.trim().slice(0, 128),
      mappingState: state,
      userConfirmed: state === 'confirmed' ? mapping.userConfirmed : false,
      createdAt: mapping.createdAt > 0 ? mapping.createdAt : Date.now(),
    }
    if (mapping.providerTitle !== undefined && mapping.providerTitle.trim().length > 0) {
      next.providerTitle = mapping.providerTitle.trim().slice(0, 200)
    }
    if (mapping.confidence !== undefined && mapping.confidence === mapping.confidence) {
      next.confidence = Math.max(0, Math.min(1, mapping.confidence))
    }
    if (mapping.updatedAt !== undefined && mapping.updatedAt > 0) {
      next.updatedAt = mapping.updatedAt
    }
    // providerId is a validated member of the fixed provider list, while
    // comicId can contain punctuation (including colons).
    const key = next.providerId + ':' + next.comicId
    const existingIndex = positions.get(key)
    if (existingIndex === undefined) {
      positions.set(key, mappings.length)
      mappings.push(next)
    } else if (shouldReplaceComicTrackerMapping(mappings[existingIndex], next)) {
      mappings[existingIndex] = next
    }
  })
  return mappings
}

export function findComicTrackerMappings(comicId: ComicId, mappings: ComicTrackerMapping[]): ComicTrackerMapping[] {
  const normalizedComicId = comicId.trim()
  if (normalizedComicId.length === 0) {
    return []
  }
  return normalizeComicTrackerMappings(mappings).filter((mapping: ComicTrackerMapping): boolean => {
    return mapping.comicId === normalizedComicId
  })
}

export function summarizeComicTrackerMappings(mappings: ComicTrackerMapping[]): TrackerComicMappingSummary {
  const summary: TrackerComicMappingSummary = {
    total: 0,
    confirmed: 0,
    candidate: 0,
    stale: 0,
    rejected: 0,
    unmapped: 0,
  }
  normalizeComicTrackerMappings(mappings).forEach((mapping: ComicTrackerMapping) => {
    summary.total += 1
    if (mapping.mappingState === 'confirmed') {
      summary.confirmed += 1
    } else if (mapping.mappingState === 'candidate') {
      summary.candidate += 1
    } else if (mapping.mappingState === 'stale') {
      summary.stale += 1
    } else if (mapping.mappingState === 'rejected') {
      summary.rejected += 1
    } else {
      summary.unmapped += 1
    }
  })
  return summary
}

export function prepareTrackerOAuthStart(
  request: TrackerOAuthStartRequest,
  secureStorageAvailable: boolean,
): TrackerOAuthStartPreparation {
  const provider = request.providerConfig ?? getTrackerProviderConfig(request.providerId)
  if (provider === undefined || provider.supportStatus === 'unsupported') {
    return {
      status: 'provider_unsupported',
      providerId: request.providerId,
      message: 'provider_unsupported',
    }
  }
  if (provider.supportStatus !== 'available') {
    return {
      status: 'provider_unsupported',
      providerId: request.providerId,
      message: 'provider_planned',
    }
  }
  if (!secureStorageAvailable) {
    return {
      status: 'secure_storage_unavailable',
      providerId: request.providerId,
      message: 'secure_storage_unavailable',
    }
  }
  if (provider.providerId === 'myanimelist' && (!provider.supportsPkce || request.codeChallenge.trim().length === 0)) {
    return {
      status: 'pkce_unavailable',
      providerId: request.providerId,
      message: 'pkce_unavailable',
    }
  }
  if (provider.authorizationEndpoint === undefined || provider.clientId === undefined || provider.redirectUri === undefined ||
    (provider.providerId === 'bangumi' && provider.clientSecret === undefined)) {
    return {
      status: 'provider_config_missing',
      providerId: request.providerId,
      message: 'provider_config_missing',
    }
  }
  const authorizationUrl = buildTrackerAuthorizationUrl(provider, request.state, request.codeChallenge)
  return {
    status: 'ready',
    providerId: request.providerId,
    authorizationUrl,
    state: request.state,
    message: 'ready',
  }
}

// Bangumi's login redirect rebuilds the query, dropping redirect_uri and copying state verbatim.
// Carry the fixed app callback through that redirect. The random state itself remains unchanged.
export function bangumiAuthorizationState(state: string): string {
  return state + '&redirect_uri=' + TRACKER_APP_CALLBACK_URI
}

export function buildTrackerAuthorizationUrl(
  provider: TrackerProviderConfig,
  state: string,
  codeChallenge: string,
): string {
  const implicitGrant = provider.providerId === 'anilist'
  const authorizationState = provider.providerId === 'bangumi' && provider.redirectUri === TRACKER_APP_CALLBACK_URI
    ? bangumiAuthorizationState(state) : state
  const params: string[] = [
    'response_type=' + (implicitGrant ? 'token' : 'code'),
    'client_id=' + encodeURIComponent(provider.clientId ?? ''),
    'state=' + encodeURIComponent(authorizationState),
  ]
  // AniList implicit authorization uses the redirect registered for this client.
  if (!implicitGrant) {
    params.push('redirect_uri=' + encodeURIComponent(provider.redirectUri ?? ''))
  }
  if (provider.supportsPkce) {
    params.push('code_challenge=' + encodeURIComponent(codeChallenge))
    params.push('code_challenge_method=' + (provider.providerId === 'myanimelist' ? 'plain' : 'S256'))
  }
  if (provider.scopes.length > 0) {
    params.push('scope=' + encodeURIComponent(provider.scopes.join(' ')))
  }
  return `${provider.authorizationEndpoint}?${params.join('&')}`
}

export function parseTrackerOAuthCallback(callbackUri: string, expectedState: string, implicitGrant: boolean = false,
  alternateState?: string): TrackerOAuthCallbackResult {
  let query: Record<string, string>
  try {
    query = parseQuery(callbackUri, implicitGrant)
  } catch (_error) {
    return {
      ok: false,
      codePresent: false,
      reason: 'invalid_callback',
    }
  }
  // Compare the full wire value, never a prefix of the random state.
  const receivedState = query['state']
  const state = receivedState !== undefined && receivedState === alternateState ? expectedState : receivedState
  const code = query['code']
  const providerError = query['error']
  if (state === undefined || state !== expectedState) {
    return {
      ok: false,
      state,
      codePresent: code !== undefined && code.length > 0,
      reason: 'state_mismatch',
    }
  }
  if (providerError !== undefined && providerError.length > 0) {
    return {
      ok: false,
      state,
      codePresent: false,
      errorCode: sanitizeStatusReason(providerError),
      reason: 'provider_error',
    }
  }
  if (implicitGrant) {
    const token = query['access_token']?.trim()
    const tokenType = query['token_type']?.toLowerCase()
    return token !== undefined && token.length > 0 && tokenType === 'bearer'
      ? { ok: true, state, codePresent: false }
      : { ok: false, state, codePresent: false, reason: 'invalid_callback' }
  }
  if (code === undefined || code.length === 0) {
    return {
      ok: false,
      state,
      codePresent: false,
      reason: 'missing_code',
    }
  }
  return {
    ok: true,
    state,
    codePresent: true,
  }
}

function trackerBase64UrlEncode(bytes: Uint8Array): string {
  const helper = new util.Base64Helper()
  return helper.encodeToStringSync(bytes)
    .replace(/\+/g, '-')
    .replace(/\//g, '_')
    .replace(/=+$/g, '')
}

/** @throws 安全随机数生成失败时向授权流程传播，不使用替代值。 */
function trackerRandomBase64Url(byteLength: number): string {
  return trackerBase64UrlEncode(secureRandomBytes(byteLength))
}

/** @throws 授权校验摘要计算失败时向调用者传播。 */
function trackerSha256Base64Url(value: string): string {
  const md = createSha256()
  md.updateSync({ data: trackerUtf8Encode(value) })
  return trackerBase64UrlEncode(md.digestSync().data)
}

/** @throws 安全随机数不可用时中止授权，不生成可预测状态。 */
export function createTrackerOAuthState(): string {
  return trackerRandomBase64Url(TRACKER_OAUTH_STATE_BYTES)
}

/** @throws 随机数或摘要计算失败时中止授权。 */
export function createTrackerPkcePair(providerId: TrackerProviderId = 'anilist'): TrackerPkcePair {
  const codeVerifier = trackerRandomBase64Url(TRACKER_PKCE_VERIFIER_BYTES)
  return {
    codeVerifier,
    // MyAnimeList accepts only plain PKCE; its challenge is the saved verifier.
    codeChallenge: providerId === 'myanimelist' ? codeVerifier : trackerSha256Base64Url(codeVerifier),
  }
}

export class UnavailableTrackerCredentialSecretStore implements TrackerCredentialSecretStore {
  isAvailable(): boolean {
    return false
  }

  async writeToken(request: TrackerCredentialWriteRequest): Promise<TrackerCredentialStoreResult> {
    return this.unavailable('write', request.providerId)
  }

  async readToken(_ref: TrackerCredentialSecretRef): Promise<Uint8Array | undefined> {
    return undefined
  }

  async deleteToken(ref: TrackerCredentialSecretRef): Promise<TrackerCredentialStoreResult> {
    return this.unavailable('delete', ref.providerId)
  }

  async deleteAccount(ref: TrackerCredentialAccountRef): Promise<TrackerCredentialStoreResult> {
    return this.unavailable('delete', ref.providerId)
  }

  private unavailable(operation: 'write' | 'delete', providerId: TrackerProviderId): TrackerCredentialStoreResult {
    return {
      ok: false,
      error: {
        code: 'storage_unavailable',
        retryable: false,
        operation,
        providerId,
      },
    }
  }
}

function trackerUtf8Encode(value: string): Uint8Array {
  return new Uint8Array(buffer.from(value, 'utf-8').buffer)
}

/** @throws 凭据解码失败时向调用方传播，不生成替代凭据。 */
export function decodeTrackerSecretBytes(bytes: Uint8Array): string {
  const exact = new Uint8Array(bytes.byteLength)
  exact.set(bytes)
  return buffer.from(exact.buffer).toString('utf-8')
}

function trackerCredentialAlias(ref: TrackerCredentialSecretRef): string {
  return `${TRACKER_ASSET_ALIAS_PREFIX}.${ref.providerId}.${ref.accountKey}.${ref.secretKind}`
}

function trackerAssetIdentity(ref: TrackerCredentialSecretRef, suffix: string = ''): asset.AssetMap {
  const query: asset.AssetMap = new Map<asset.Tag, asset.Value>()
  query.set(asset.Tag.ALIAS, trackerUtf8Encode(trackerCredentialAlias(ref) + suffix))
  query.set(asset.Tag.GROUP_ID, trackerUtf8Encode(TRACKER_ASSET_GROUP_ID))
  return query
}

function trackerAssetQuery(ref: TrackerCredentialSecretRef, suffix: string = ''): asset.AssetMap {
  const query = trackerAssetIdentity(ref, suffix)
  query.set(asset.Tag.DATA_LABEL_CRITICAL_1, trackerUtf8Encode(ref.providerId))
  query.set(asset.Tag.DATA_LABEL_CRITICAL_2, trackerUtf8Encode(ref.accountKey))
  query.set(asset.Tag.DATA_LABEL_CRITICAL_3, trackerUtf8Encode(ref.secretKind))
  return query
}

function trackerAssetAccountQuery(ref: TrackerCredentialAccountRef): asset.AssetMap {
  const query: asset.AssetMap = new Map<asset.Tag, asset.Value>()
  query.set(asset.Tag.DATA_LABEL_CRITICAL_1, trackerUtf8Encode(ref.providerId))
  query.set(asset.Tag.DATA_LABEL_CRITICAL_2, trackerUtf8Encode(ref.accountKey))
  query.set(asset.Tag.GROUP_ID, trackerUtf8Encode(TRACKER_ASSET_GROUP_ID))
  return query
}

function trackerCredentialErrorCode(error: BusinessError | undefined): TrackerCredentialErrorCode {
  const code = error?.code
  if (code === 201 || code === 24000004) {
    return 'access_denied'
  }
  if (code === 401) {
    return 'invalid_request'
  }
  if (code === 24000002) {
    return 'not_found'
  }
  if (code === 24000005) {
    return 'locked'
  }
  if (code === 24000006) {
    return 'quota_exceeded'
  }
  if (code === 24000007) {
    return 'corrupted'
  }
  if (code === 24000017) {
    return 'unsupported'
  }
  if (code === 24000001 || code === 24000008 || code === 24000009 || code === 24000010 ||
    code === 24000011 || code === 24000012 || code === 24000013 || code === 24000014 ||
    code === 24000015) {
    return 'storage_unavailable'
  }
  return 'unknown'
}

function trackerCredentialResult(
  ok: boolean,
  operation: 'write' | 'read' | 'delete',
  providerId: TrackerProviderId,
  error?: BusinessError,
): TrackerCredentialStoreResult {
  if (ok) {
    return { ok: true }
  }
  const code = trackerCredentialErrorCode(error)
  return trackerCredentialFailureResult(code, operation, providerId)
}

function trackerCredentialFailureResult(
  code: TrackerCredentialErrorCode,
  operation: 'write' | 'read' | 'delete',
  providerId: TrackerProviderId,
): TrackerCredentialStoreResult {
  return {
    ok: false,
    error: {
      code,
      retryable: code === 'locked' || code === 'storage_unavailable' || code === 'unknown',
      operation,
      providerId,
    },
  }
}

function sameTrackerBytes(a?: Uint8Array, b?: Uint8Array): boolean {
  if (a === undefined || b === undefined) return a === b
  if (a.length !== b.length) return false
  for (let i = 0; i < a.length; i++) {
    if (a[i] !== b[i]) return false
  }
  return true
}

const TRACKER_ASSET_SECRET_LIMIT: number = 1024

export class AssetStoreTrackerCredentialSecretStore implements TrackerCredentialSecretStore {
  isAvailable(): boolean {
    return true
  }

  async writeToken(request: TrackerCredentialWriteRequest): Promise<TrackerCredentialStoreResult> {
    if (request.secretBytes.byteLength === 0 || request.accountKey.trim().length === 0) {
      return trackerCredentialFailureResult('invalid_request', 'write', request.providerId)
    }
    const partCount = Math.ceil(request.secretBytes.byteLength / TRACKER_ASSET_SECRET_LIMIT)
    if (partCount > 64) return trackerCredentialFailureResult('invalid_request', 'write', request.providerId)
    const generation = partCount > 1 ? util.generateRandomUUID() : ''
    let written = 0
    try {
      // Publish the root last so readers never see a partially written long secret.
      for (let part = 1; part < partCount; part++) {
        const offset = part * TRACKER_ASSET_SECRET_LIMIT
        const attributes = trackerAssetQuery(request, `.${generation}.${part}`)
        await this.writeAsset(attributes, request.secretBytes.slice(offset, offset + TRACKER_ASSET_SECRET_LIMIT))
        written++
      }
      const root = trackerAssetQuery(request)
      if (partCount > 1) {
        root.set(asset.Tag.DATA_LABEL_CRITICAL_4, trackerUtf8Encode(`${generation}:${partCount}`))
      }
      await this.writeAsset(root, request.secretBytes.slice(0, TRACKER_ASSET_SECRET_LIMIT))
      return trackerCredentialResult(true, 'write', request.providerId)
    } catch (error) {
      for (let part = 1; part <= written; part++) {
        try {
          await asset.remove(trackerAssetIdentity(request, `.${generation}.${part}`))
        } catch (_) {}
      }
      return trackerCredentialResult(false, 'write', request.providerId, error as BusinessError)
    }
  }

  /** @throws 安全凭据写入失败时由调用方清理分段并报告失败。 */
  private async writeAsset(attributes: asset.AssetMap, secret: Uint8Array, overwrite: boolean = true): Promise<void> {
    attributes.set(asset.Tag.SECRET, secret)
    attributes.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_FIRST_UNLOCKED)
    attributes.set(asset.Tag.CONFLICT_RESOLUTION, overwrite ? asset.ConflictResolution.OVERWRITE : asset.ConflictResolution.THROW_ERROR)
    await asset.add(attributes)
  }

  async readToken(ref: TrackerCredentialSecretRef): Promise<Uint8Array | undefined> {
    try {
      return await this.readSavedToken(ref)
    } catch (_) {
      return undefined
    }
  }

  /** A missing token is normal across providers. Fail the encrypted export if
   * secure storage is unavailable or a committed token is incomplete.
   * @throws 安全凭据读取失败或分片不完整时向加密备份流程传播。 */
  async readSavedToken(ref: TrackerCredentialSecretRef): Promise<Uint8Array | undefined> {
    let root: asset.AssetMap | undefined
    try {
      root = await this.readAsset(trackerAssetQuery(ref))
    } catch (error) {
      if (trackerCredentialErrorCode(error as BusinessError) === 'not_found') return undefined
      throw new Error('tracker_credential_read_failed')
    }
    if (root === undefined) return undefined
    const first = root.get(asset.Tag.SECRET) as Uint8Array | undefined
    const metadata = root.get(asset.Tag.DATA_LABEL_CRITICAL_4) as Uint8Array | undefined
    if (first === undefined || first.length === 0) throw new Error('tracker_credential_read_failed')
    if (metadata === undefined) return first
    const fields = decodeTrackerSecretBytes(metadata).split(':')
    const partCount = Number(fields[1])
    if (first.length !== TRACKER_ASSET_SECRET_LIMIT || !Number.isInteger(partCount) || partCount < 2 ||
      partCount > 64 || !/^[0-9a-f-]{36}$/i.test(fields[0])) throw new Error('tracker_credential_read_failed')
    const result = new Uint8Array(partCount * TRACKER_ASSET_SECRET_LIMIT)
    result.set(first)
    let offset = first.length
    for (let part = 1; part < partCount; part++) {
      const row = await this.readAsset(trackerAssetQuery(ref, `.${fields[0]}.${part}`))
      const bytes = row?.get(asset.Tag.SECRET) as Uint8Array | undefined
      if (bytes === undefined || bytes.length === 0 || bytes.length > TRACKER_ASSET_SECRET_LIMIT ||
        (part < partCount - 1 && bytes.length !== TRACKER_ASSET_SECRET_LIMIT)) throw new Error('tracker_credential_read_failed')
      result.set(bytes, offset)
      offset += bytes.length
    }
    return result.slice(0, offset)
  }

  /** @throws 安全凭据查询失败时交由读取方区分缺失和错误。 */
  private async readAsset(query: asset.AssetMap): Promise<asset.AssetMap | undefined> {
    query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL)
    query.set(asset.Tag.RETURN_LIMIT, 1)
    const rows = await asset.query(query)
    return rows[0]
  }

  // Group assets can reject critical labels on mutation (401). Only a fresh
  // add carries them. Scope updates/removals by the exact group and alias.
  // Keep the old shards until commit: a rejected call may already have
  // published a new root, and rollback must reuse the old immutable index.
  async replaceForBackup(ref: TrackerCredentialSecretRef, next: Uint8Array | undefined, undo: BackupUndo): Promise<void> {
    const previous = await this.readSavedToken(ref)
    if (sameTrackerBytes(previous, next)) return
    const limit = TRACKER_ASSET_SECRET_LIMIT
    const count = next ? Math.ceil(next.length / limit) : 0
    if (count > 64) throw new Error('backup_content_invalid')
    const oldRoot = previous ? await this.readAsset(trackerAssetIdentity(ref)) : undefined
    if (previous && !oldRoot) throw new Error('tracker_credential_read_failed')
    const oldIndex = oldRoot?.get(asset.Tag.DATA_LABEL_CRITICAL_4) as Uint8Array | undefined
    const generation = count > 1 ? util.generateRandomUUID() : ''
    const newIndex = count > 1 ? trackerUtf8Encode(`${generation}:${count}`) : undefined
    const added: string[] = []
    const remove = async (suffix: string): Promise<void> => {
      try { await asset.remove(trackerAssetIdentity(ref, suffix)) } catch (error) {
        if (trackerCredentialErrorCode(error as BusinessError) !== 'not_found') throw error as Error
      }
    }
    const publish = async (bytes?: Uint8Array, index?: Uint8Array): Promise<void> => {
      if (!bytes) {
        await remove('')
        return
      }
      const current = await this.backupRoot(ref)
      const first = bytes.slice(0, limit)
      if (current && sameTrackerBytes(current.get(asset.Tag.DATA_LABEL_CRITICAL_4) as Uint8Array | undefined, index)) {
        const values: asset.AssetMap = new Map<asset.Tag, asset.Value>()
        values.set(asset.Tag.SECRET, first)
        await asset.update(trackerAssetIdentity(ref), values)
        return
      }
      if (current) await remove('')
      const root = trackerAssetQuery(ref)
      if (index) root.set(asset.Tag.DATA_LABEL_CRITICAL_4, index)
      await this.writeAsset(root, first, false)
    }
    undo.add(async (): Promise<void> => {
      let intact = false
      try { intact = sameTrackerBytes(await this.readSavedToken(ref), previous) } catch (_) {}
      if (!intact) {
        try { await publish(previous, oldIndex) } catch (_) {
          // An acknowledgement may be lost even when rollback succeeded.
        }
        if (!sameTrackerBytes(await this.readSavedToken(ref), previous)) throw new Error('tracker_credential_write_failed')
      }
      for (const suffix of added) await remove(suffix)
    })
    try {
      if (next) {
        for (let part = 1; part < count; part++) {
          const suffix = `.${generation}.${part}`
          added.push(suffix)
          await this.writeAsset(trackerAssetQuery(ref, suffix), next.slice(part * limit, (part + 1) * limit), false)
        }
      }
      await publish(next, newIndex)
      if (!sameTrackerBytes(await this.readSavedToken(ref), next)) throw new Error('tracker_credential_write_failed')
    } catch (error) {
      console.warn('[Tracker] backup_asset_failed operation=' + (next ? 'write' : 'delete'))
      throw undo.assetFailure(next ? 'tracker_credential_write_failed' : 'tracker_credential_delete_failed', error as Error)
    }
    if (oldIndex) {
      const fields = decodeTrackerSecretBytes(oldIndex).split(':')
      undo.afterCommit(async (): Promise<void> => {
        for (let part = 1; part < Number(fields[1]); part++) await remove(`.${fields[0]}.${part}`)
      })
    }
  }

  private async backupRoot(ref: TrackerCredentialSecretRef): Promise<asset.AssetMap | undefined> {
    try {
      return await this.readAsset(trackerAssetIdentity(ref))
    } catch (error) {
      if (trackerCredentialErrorCode(error as BusinessError) === 'not_found') return undefined
      throw error as Error
    }
  }

  async deleteToken(ref: TrackerCredentialSecretRef): Promise<TrackerCredentialStoreResult> {
    const query = trackerAssetQuery(ref)
    query.delete(asset.Tag.ALIAS)
    try {
      await asset.remove(query)
      return trackerCredentialResult(true, 'delete', ref.providerId)
    } catch (error) {
      const code = trackerCredentialErrorCode(error as BusinessError)
      if (code === 'not_found') {
        return trackerCredentialResult(true, 'delete', ref.providerId)
      }
      return trackerCredentialResult(false, 'delete', ref.providerId, error as BusinessError)
    }
  }

  async deleteAccount(ref: TrackerCredentialAccountRef): Promise<TrackerCredentialStoreResult> {
    try {
      await asset.remove(trackerAssetAccountQuery(ref))
      return trackerCredentialResult(true, 'delete', ref.providerId)
    } catch (error) {
      const code = trackerCredentialErrorCode(error as BusinessError)
      if (code === 'not_found') {
        return trackerCredentialResult(true, 'delete', ref.providerId)
      }
      return trackerCredentialResult(false, 'delete', ref.providerId, error as BusinessError)
    }
  }
}

export interface TrackerSyncPreferencesPatch {
  autoSyncEnabled?: boolean
  updateStrategy?: TrackerUpdateStrategy
}

export interface TrackerAccountCommitResult {
  applied: boolean
  preferences: TrackerPreferences
}

const trackerPreferenceOperations: Map<string, Promise<void>> = new Map()
const trackerMappingListeners: Map<string, Set<() => void>> = new Map()
const trackerMappingSnapshots: Map<string, ComicTrackerMapping[]> = new Map()

export class TrackerPreferencesStore {
  private context: common.Context
  private secretStore: TrackerCredentialSecretStore

  constructor(context: common.Context, secretStore: TrackerCredentialSecretStore = new UnavailableTrackerCredentialSecretStore()) {
    this.context = context
    this.secretStore = secretStore
  }

  /** Public mapping projection only. No account/token is read for library filtering. */
  mappingSnapshot(): ComicTrackerMapping[] {
    const cached = trackerMappingSnapshots.get(this.context.filesDir)
    if (cached !== undefined) return normalizeComicTrackerMappings(cached)
    const records = trackerMappingRecords.prepared(this.context.filesDir)
    if (records === undefined) return []
    try {
      const mappings = normalizeComicTrackerMappings(this.parseMappings(trackerMappingRecords.readPreparedValue(records) ?? '[]'))
      trackerMappingSnapshots.set(this.context.filesDir, mappings)
      return normalizeComicTrackerMappings(mappings)
    } catch (error) {
      console.warn('[Tracker] mapping_snapshot_read_failed')
      throw error as Error
    }
  }

  subscribeMappings(listener: () => void): () => void {
    const key = this.context.filesDir
    const listeners = trackerMappingListeners.get(key) ?? new Set<() => void>()
    listeners.add(listener); trackerMappingListeners.set(key, listeners)
    return (): void => { listeners.delete(listener) }
  }

  invalidateMappingSnapshot(): void {
    trackerMappingSnapshots.delete(this.context.filesDir)
    trackerMappingListeners.get(this.context.filesDir)?.forEach((listener: () => void): void => { listener() })
  }

  private ordered<T>(operation: () => Promise<T>): Promise<T> {
    const key = this.context.filesDir
    const result = (trackerPreferenceOperations.get(key) ?? Promise.resolve()).then(operation)
    trackerPreferenceOperations.set(key, result.then(() => {}, () => {}))
    return result
  }

  private write<T>(operation: () => Promise<T>): Promise<T> {
    return BackupRestoreActivity.runWrite(() => this.ordered(operation))
  }

  async load(): Promise<TrackerPreferences> {
    return this.write(() => this.loadCurrent())
  }

  // Only for displaying the switches and ruling out events. Keep these
  // reads ordered with edits and restores. Writes still validate all data.
  loadSyncPreferences(): Promise<TrackerSyncPreferences> {
    return this.write(async (): Promise<TrackerSyncPreferences> => this.readSyncPreferences(await this.preferences()))
  }

  /** @throws 同步偏好读取失败向调用方传播。设置页保留当前值，阅读事件不继续上传。 */
  private async readSyncPreferences(store: preferences.Preferences): Promise<TrackerSyncPreferences> {
    const autoSyncEnabled = await store.get(TRACKER_AUTO_SYNC_ENABLED_KEY, DEFAULT_TRACKER_PREFERENCES.autoSyncEnabled) as boolean
    const updateStrategy = await store.get(TRACKER_UPDATE_STRATEGY_KEY, DEFAULT_TRACKER_PREFERENCES.updateStrategy) as string
    return { autoSyncEnabled: autoSyncEnabled === true, updateStrategy: normalizeTrackerUpdateStrategy(updateStrategy) }
  }

  async importBackupCredentials(data: TrackerBackupCredentials, undo: BackupUndo): Promise<void> {
    await this.ordered(async (): Promise<void> => {
      const store = await this.preferences()
      const secrets = new AssetStoreTrackerCredentialSecretStore()
      if (!data || !Array.isArray(data.accounts) ||
        (data.providerOAuthConfigs !== undefined && !Array.isArray(data.providerOAuthConfigs))) {
        throw new Error('backup_content_invalid')
      }
      const configs = normalizeTrackerProviderOAuthConfigs(data.providerOAuthConfigs ?? [])
      if (data.providerOAuthConfigs && configs.length !== data.providerOAuthConfigs.length) {
        throw new Error('backup_content_invalid')
      }
      const accounts: TrackerAccount[] = []
      const replace = async (account: TrackerAccount, key: string, secretKind: TrackerCredentialSecretKind, value?: string): Promise<void> => {
        if (value !== undefined && (typeof value !== 'string' || !value || value.length > 65536)) {
          throw new Error('backup_content_invalid')
        }
        const ref: TrackerCredentialSecretRef = { providerId: account.providerId, accountKey: key, secretKind }
        await secrets.replaceForBackup(ref, value === undefined ? undefined : trackerUtf8Encode(value), undo)
      }
      for (const row of data.accounts) {
        if (!row || !trackerAccountMemberValid(row.account)) throw new Error('backup_content_invalid')
        const account = normalizeTrackerAccount(row.account, true)
        const key = account?.credentialAccountKey
        if (!account || !key || key !== row.account.credentialAccountKey || account.status !== row.account.status ||
          accounts.some((other: TrackerAccount): boolean => other.providerId === account.providerId)) {
          throw new Error('backup_content_invalid')
        }
        accounts.push(account)
        await replace(account, key, 'access_token', row.accessToken)
        await replace(account, key, 'refresh_token', row.refreshToken)
        await replace(account, key, 'bangumi_oauth', row.bangumiOAuth)
      }
      // A replaced account must not become usable again by reusing a stale alias.
      const prior = this.parseAccounts(await store.get(TRACKER_ACCOUNTS_KEY, '[]') as string)
      for (const previous of prior) {
        const key = previous.credentialAccountKey
        if (!key || accounts.some((current: TrackerAccount): boolean =>
          current.providerId === previous.providerId && current.credentialAccountKey === key)) continue
        await replace(previous, key, 'access_token')
        await replace(previous, key, 'refresh_token')
        await replace(previous, key, 'bangumi_oauth')
      }
      const values = new Map<string, preferences.ValueType>([[TRACKER_ACCOUNTS_KEY, JSON.stringify(accounts)]])
      if (data.providerOAuthConfigs !== undefined) values.set(TRACKER_PROVIDER_OAUTH_CONFIGS_KEY, JSON.stringify(configs))
      const old = JSON.parse(JSON.stringify(await store.getAll())) as Record<string, preferences.ValueType>
      undo.add(async (): Promise<void> => {
        for (const key of Array.from(values.keys())) {
          if (old[key] === undefined) await store.delete(key)
          else await store.put(key, old[key])
        }
        await store.flush()
      })
      await this.commit(values)
    })
  }

  exportBackupCredentials(): Promise<TrackerBackupCredentials> {
    return this.write(async (): Promise<TrackerBackupCredentials> => {
      const store = await this.preferences()
      const secrets = new AssetStoreTrackerCredentialSecretStore()
      const rows = this.parseAccounts(await store.get(TRACKER_ACCOUNTS_KEY, '[]') as string)
      const accounts: TrackerBackupAccount[] = []
      for (const row of rows) {
        const account = normalizeTrackerAccount(row, true)
        const accountKey = account?.credentialAccountKey
        if (account === undefined || accountKey === undefined || accountKey.length === 0) continue
        const read = async (secretKind: TrackerCredentialSecretKind): Promise<string | undefined> => {
          const bytes = await secrets.readSavedToken({ providerId: account.providerId, accountKey, secretKind })
          return bytes === undefined ? undefined : decodeTrackerSecretBytes(bytes)
        }
        accounts.push({ account, accessToken: await read('access_token'), refreshToken: await read('refresh_token'),
          bangumiOAuth: await read('bangumi_oauth') })
      }
      const configs = await store.get(TRACKER_PROVIDER_OAUTH_CONFIGS_KEY, '[]') as string
      return { accounts, providerOAuthConfigs: normalizeTrackerProviderOAuthConfigs(this.parseProviderOAuthConfigs(configs)) }
    })
  }

  // This projection is only for one comic. Never publish it to
  // smart categories or write it back as the whole mapping collection.
  loadComicPreferences(comicId: ComicId): Promise<TrackerComicPreferences> {
    return this.write(() => this.loadCurrent(comicId))
  }

  /** @throws 追踪配置或映射读取失败时向调用方传播，不当作默认设置。 */
  private async loadCurrent(comicId?: ComicId): Promise<TrackerPreferences> {
    const store = await this.preferences()
    const accountsJson = await store.get(TRACKER_ACCOUNTS_KEY, JSON.stringify(DEFAULT_TRACKER_ACCOUNTS)) as string
    const saved = comicId === undefined ? await trackerMappingRecords.readBackupValue(this.context) :
      await readTrackerMappingsToValidate(this.context, comicId)
    const mappings = normalizeComicTrackerMappings(this.parseMappings(saved ?? '[]'))
    if (comicId === undefined) trackerMappingSnapshots.set(this.context.filesDir, mappings)
    const settings = await this.readAccountSettings(store, accountsJson)
    return {
      accounts: settings.accounts,
      comicMappings: comicId === undefined ? normalizeComicTrackerMappings(mappings) :
        mappings.filter((mapping: ComicTrackerMapping): boolean => mapping.comicId === comicId),
      providerOAuthConfigs: settings.providerOAuthConfigs,
      autoSyncEnabled: settings.autoSyncEnabled,
      updateStrategy: settings.updateStrategy,
    }
  }

  // Validate the same records as a full load, but never publish a partial
  // mapping snapshot to smart categories or use it to write a backup.
  loadAccountSettings(): Promise<TrackerAccountSettings> {
    return this.write(async (): Promise<TrackerAccountSettings> => {
      const store = await this.preferences()
      const accountsJson = await store.get(TRACKER_ACCOUNTS_KEY, JSON.stringify(DEFAULT_TRACKER_ACCOUNTS)) as string
      const issues = await readTrackerMappingsToValidate(this.context)
      normalizeComicTrackerMappings(this.parseMappings(issues ?? '[]'))
      return this.readAccountSettings(store, accountsJson)
    })
  }

  /** @throws 账号、授权配置和同步策略读取失败保留原来的错误提示。 */
  private async readAccountSettings(store: preferences.Preferences, accountsJson: string): Promise<TrackerAccountSettings> {
    const providerOAuthConfigsJson = await store.get(TRACKER_PROVIDER_OAUTH_CONFIGS_KEY, JSON.stringify([])) as string
    const policy = await this.readSyncPreferences(store)
    return {
      accounts: mergeTrackerAccounts(this.parseAccounts(accountsJson), this.secretStore.isAvailable()),
      providerOAuthConfigs: normalizeTrackerProviderOAuthConfigs(this.parseProviderOAuthConfigs(providerOAuthConfigsJson)),
      autoSyncEnabled: policy.autoSyncEnabled,
      updateStrategy: policy.updateStrategy,
    }
  }

  async saveAccounts(accounts: TrackerAccount[]): Promise<TrackerPreferences> {
    return this.write(() => this.saveAccountsCurrent(accounts))
  }

  /** @throws 追踪配置读取或提交失败时向保存调用方传播。 */
  private async saveAccountsCurrent(accounts: TrackerAccount[]): Promise<TrackerPreferences> {
    const current = await this.loadCurrent()
    const next: TrackerPreferences = {
      accounts: await this.commitAccounts(accounts),
      comicMappings: current.comicMappings,
      providerOAuthConfigs: current.providerOAuthConfigs,
      autoSyncEnabled: current.autoSyncEnabled,
      updateStrategy: current.updateStrategy,
    }
    return next
  }

  /** @throws 账号校验、序列化或写入失败中止当前保存或同步，交由原有回滚和错误路径处理。 */
  private async commitAccounts(accounts: TrackerAccount[]): Promise<TrackerAccount[]> {
    const normalized = mergeTrackerAccounts(accounts, this.secretStore.isAvailable())
    await this.commit(new Map<string, preferences.ValueType>([[TRACKER_ACCOUNTS_KEY, JSON.stringify(normalized)]]))
    return normalized
  }

  async markAccountSynced(providerId: TrackerProviderId, credentialAccountKey: string, now: number,
    comicId?: ComicId): Promise<void> {
    return this.write(async (): Promise<void> => {
      const current = await this.loadCurrent(comicId)
      const account = current.accounts.find((item: TrackerAccount): boolean => item.providerId === providerId &&
        item.status === 'connected' && item.credentialAccountKey === credentialAccountKey)
      if (account === undefined) return
      account.lastSyncAt = Math.max(account.lastSyncAt ?? 0, now)
      // Already validated in this ordered operation. Only accounts change.
      await this.commitAccounts(current.accounts)
    })
  }

  async saveAccountIfCurrent(
    expected: TrackerAccount,
    next: TrackerAccount,
    prepare?: () => Promise<void>,
  ): Promise<TrackerAccountCommitResult> {
    return this.write(async (): Promise<TrackerAccountCommitResult> => {
      const current = await this.loadCurrent()
      const account = current.accounts.find((item: TrackerAccount): boolean => item.providerId === expected.providerId)
      if (account === undefined || next.providerId !== expected.providerId ||
        account.status !== expected.status || account.credentialAccountKey !== expected.credentialAccountKey ||
        account.connectedAt !== expected.connectedAt || account.lastSyncAt !== expected.lastSyncAt) {
        return { applied: false, preferences: current }
      }
      // Local credential writes share admission with the identity check; network work stays outside.
      if (prepare !== undefined) await prepare()
      const saved = await this.saveAccountsCurrent(current.accounts.map((item: TrackerAccount): TrackerAccount =>
        item.providerId === expected.providerId ? next : item))
      return { applied: true, preferences: saved }
    })
  }

  async replaceLinkedCredential(providerId: TrackerProviderId, accountKey: string,
    replace: () => Promise<void>): Promise<boolean> {
    return this.write(async (): Promise<boolean> => {
      const current = await this.loadCurrent()
      const account = current.accounts.find((item: TrackerAccount): boolean => item.providerId === providerId)
      // Refresh may race a profile or progress update. Only unlinking or changing the credential invalidates it.
      if (account?.credentialAccountKey !== accountKey || account.connectedAt === undefined) return false
      await replace()
      return true
    })
  }

  async disconnectAccount(providerId: TrackerProviderId): Promise<TrackerPreferences> {
    return this.write(async (): Promise<TrackerPreferences> => {
      const current = await this.loadCurrent()
      const account = current.accounts.find((item: TrackerAccount): boolean => item.providerId === providerId)
      if (account === undefined) return current
      const disconnected: TrackerAccount = { providerId, status: 'disconnected',
        credentialAccountKey: account.credentialAccountKey }
      const saved = account.status === 'disconnected' ? current :
        await this.saveAccountsCurrent(current.accounts.map((item: TrackerAccount): TrackerAccount =>
          item.providerId === providerId ? disconnected : item))
      return this.finishDisconnectCleanup(saved, disconnected)
    })
  }

  /** @throws 清理后保存账号状态失败时向断开调用方传播；凭据清理失败沿原流程记录并保留重试。 */
  private async finishDisconnectCleanup(preferences: TrackerPreferences, account: TrackerAccount): Promise<TrackerPreferences> {
    if (account.credentialAccountKey === undefined) return preferences
    try {
      const deleted = await this.secretStore.deleteAccount({ providerId: account.providerId, accountKey: account.credentialAccountKey })
      if (!deleted.ok) {
        console.warn('[Tracker] disconnect_cleanup_failed provider=' + account.providerId + ' code=' + (deleted.error?.code ?? 'unknown'))
        return preferences
      }
    } catch (_) {
      console.warn('[Tracker] disconnect_cleanup_failed provider=' + account.providerId)
      return preferences
    }
    return this.saveAccountsCurrent(preferences.accounts.map((item: TrackerAccount): TrackerAccount =>
      item.providerId === account.providerId ? { providerId: account.providerId, status: 'disconnected' } : item))
  }

  async saveComicMappings(mappings: ComicTrackerMapping[]): Promise<TrackerPreferences> {
    return this.write(() => this.saveComicMappingsCurrent(mappings))
  }

  async saveComicMappingsForBackupRestore(mappings: ComicTrackerMapping[]): Promise<void> {
    if (!BackupRestoreActivity.isRestoring()) throw new Error('backup_restore_not_active')
    await this.ordered(async (): Promise<void> => {
      await trackerMappingRecords.restoreBackupValue(this.context, JSON.stringify(normalizeComicTrackerMappings(mappings)))
      // The restore checkpoint owns rollback. Its caller refreshes the
      // public mapping snapshot after the library and reader are ready.
    })
  }

  /** @throws 映射暂存失败时向 Mihon 导入事务传播。 */
  async stageMihonCandidates(transaction: relationalStore.Transaction, mappings: ComicTrackerMapping[]): Promise<void> {
    if (mappings.length === 0) return
    await transaction.execute('INSERT OR IGNORE INTO typed_preference_collections (domain) VALUES (?)',
      ['preferences/koma_tracker_preferences_v1/tracker.comicMappings'])
    for (const row of mappings) {
      await transaction.execute('INSERT OR IGNORE INTO tracker_mappings (binding_key, comic_id, provider_id, provider_title_id, ' +
        'provider_title, mapping_state, user_confirmed, created_at, list_order) SELECT ?, ?, ?, ?, ?, ?, ?, ?, ' +
        '(SELECT COALESCE(MAX(list_order), -1) + 1 FROM tracker_mappings) WHERE NOT EXISTS ' +
        '(SELECT 1 FROM tracker_mappings WHERE comic_id = ? AND provider_id = ?)',
        [JSON.stringify([row.comicId, row.providerId]), row.comicId, row.providerId, row.providerTitleId,
          row.providerTitle ?? null, row.mappingState, 0, row.createdAt, row.comicId, row.providerId])
    }
  }

  /** Local title bindings only: no account/session transfer or remote progress write.
   * Keep any destination binding selected by the user, including its rejection state. */
  async copyComicMappings(fromComicId: string, toComicId: string): Promise<TrackerPreferences> {
    return this.write(async (): Promise<TrackerPreferences> => {
      const current = await this.loadCurrent()
      const destinationProviders = new Set<TrackerProviderId>(current.comicMappings
        .filter((row: ComicTrackerMapping): boolean => row.comicId === toComicId)
        .map((row: ComicTrackerMapping): TrackerProviderId => row.providerId))
      const copies = current.comicMappings.filter((row: ComicTrackerMapping): boolean =>
        row.comicId === fromComicId && row.mappingState === 'confirmed' && row.userConfirmed &&
        !destinationProviders.has(row.providerId))
        .map((row: ComicTrackerMapping): ComicTrackerMapping => ({ comicId: toComicId,
          providerId: row.providerId, providerTitleId: row.providerTitleId, providerTitle: row.providerTitle,
          mappingState: row.mappingState, confidence: row.confidence, userConfirmed: row.userConfirmed,
          createdAt: row.createdAt, updatedAt: row.updatedAt }))
      return copies.length === 0 ? current : this.saveComicMappingsCurrent(current.comicMappings.concat(copies))
    })
  }

  /** @throws 追踪配置读取或映射保存失败时向保存调用方传播。 */
  private async saveComicMappingsCurrent(mappings: ComicTrackerMapping[]): Promise<TrackerPreferences> {
    const current = await this.loadCurrent()
    const next: TrackerPreferences = {
      accounts: current.accounts,
      comicMappings: normalizeComicTrackerMappings(mappings),
      providerOAuthConfigs: current.providerOAuthConfigs,
      autoSyncEnabled: current.autoSyncEnabled,
      updateStrategy: current.updateStrategy,
    }
    await trackerMappingRecords.restoreBackupValue(this.context, JSON.stringify(next.comicMappings))
    trackerMappingSnapshots.set(this.context.filesDir, normalizeComicTrackerMappings(next.comicMappings))
    trackerMappingListeners.get(this.context.filesDir)?.forEach((listener: () => void): void => { listener() })
    return next
  }

  async saveSyncPreferences(autoSyncEnabled: boolean, updateStrategy: TrackerUpdateStrategy): Promise<TrackerPreferences> {
    return this.saveSyncPreferenceChanges({ autoSyncEnabled, updateStrategy })
  }

  async saveSyncPreferenceChanges(patch: TrackerSyncPreferencesPatch): Promise<TrackerPreferences> {
    return this.write(async (): Promise<TrackerPreferences> => {
      // Missing keys have defaults; damaged existing documents must not be overwritten.
      await this.loadCurrent()
      const values: Map<string, preferences.ValueType> = new Map()
      if (patch.autoSyncEnabled !== undefined) values.set(TRACKER_AUTO_SYNC_ENABLED_KEY, patch.autoSyncEnabled)
      if (patch.updateStrategy !== undefined) values.set(TRACKER_UPDATE_STRATEGY_KEY, normalizeTrackerUpdateStrategy(patch.updateStrategy))
      await this.commit(values)
      return this.loadCurrent()
    })
  }

  async saveProviderOAuthConfig(
    providerId: TrackerProviderId,
    clientId: string,
    redirectUri: string,
  ): Promise<TrackerPreferences> {
    return this.write(async (): Promise<TrackerPreferences> => {
      const current = await this.loadCurrent()
      const nextConfigs = current.providerOAuthConfigs.filter((config: TrackerProviderOAuthConfig): boolean => {
        return config.providerId !== providerId
      })
      nextConfigs.push({ providerId, clientId, redirectUri })
      const next: TrackerPreferences = {
        accounts: current.accounts,
        comicMappings: current.comicMappings,
        providerOAuthConfigs: normalizeTrackerProviderOAuthConfigs(nextConfigs),
        autoSyncEnabled: current.autoSyncEnabled,
        updateStrategy: current.updateStrategy,
      }
      await this.commit(new Map<string, preferences.ValueType>([[TRACKER_PROVIDER_OAUTH_CONFIGS_KEY, JSON.stringify(next.providerOAuthConfigs)]]))
      return next
    })
  }

  async upsertComicMapping(mapping: ComicTrackerMapping): Promise<TrackerPreferences> {
    return this.write(async (): Promise<TrackerPreferences> => {
      const current = await this.loadCurrent()
      const nextMappings = current.comicMappings.filter((item: ComicTrackerMapping): boolean => {
        return item.comicId !== mapping.comicId.trim() || item.providerId !== mapping.providerId
      })
      nextMappings.push(mapping)
      return this.saveComicMappingsCurrent(nextMappings)
    })
  }

  async listComicMappings(comicId: ComicId): Promise<ComicTrackerMapping[]> {
    const current = await this.loadComicPreferences(comicId.trim())
    return findComicTrackerMappings(comicId, current.comicMappings)
  }

  async confirmComicMapping(comicId: ComicId, providerId: TrackerProviderId, now: number = Date.now()): Promise<TrackerPreferences> {
    return this.write(async (): Promise<TrackerPreferences> => {
      return this.updateComicMappingState(comicId, providerId, 'confirmed', true, now)
    })
  }

  async rejectComicMapping(comicId: ComicId, providerId: TrackerProviderId, now: number = Date.now()): Promise<TrackerPreferences> {
    return this.write(async (): Promise<TrackerPreferences> => {
      return this.updateComicMappingState(comicId, providerId, 'rejected', false, now)
    })
  }

  async removeComicMapping(comicId: ComicId, providerId: TrackerProviderId): Promise<TrackerPreferences> {
    return this.write(async (): Promise<TrackerPreferences> => {
      const normalizedComicId = comicId.trim()
      const current = await this.loadCurrent()
      const nextMappings = current.comicMappings.filter((mapping: ComicTrackerMapping): boolean => {
        return mapping.comicId !== normalizedComicId || mapping.providerId !== providerId
      })
      return this.saveComicMappingsCurrent(nextMappings)
    })
  }

  /** @throws 追踪配置读取或映射保存失败时向更新调用方传播。 */
  private async updateComicMappingState(
    comicId: ComicId,
    providerId: TrackerProviderId,
    mappingState: TrackerMappingState,
    userConfirmed: boolean,
    now: number,
  ): Promise<TrackerPreferences> {
    const normalizedComicId = comicId.trim()
    if (normalizedComicId.length === 0) {
      return this.loadCurrent()
    }
    const current = await this.loadCurrent()
    const nextMappings = current.comicMappings.map((mapping: ComicTrackerMapping): ComicTrackerMapping => {
      if (mapping.comicId !== normalizedComicId || mapping.providerId !== providerId) {
        return mapping
      }
      const next: ComicTrackerMapping = {
        comicId: mapping.comicId,
        providerId: mapping.providerId,
        providerTitleId: mapping.providerTitleId,
        mappingState,
        userConfirmed,
        createdAt: mapping.createdAt,
        updatedAt: now,
      }
      if (mapping.providerTitle !== undefined) {
        next.providerTitle = mapping.providerTitle
      }
      if (mapping.confidence !== undefined) {
        next.confidence = mapping.confidence
      }
      return next
    })
    return this.saveComicMappingsCurrent(nextMappings)
  }

  async prepareReconnect(providerId: TrackerProviderId): Promise<TrackerPreferences> {
    return this.write(() => this.prepareReconnectCurrent(providerId))
  }

  /** @throws 追踪配置读取或重连状态提交失败时向调用方传播。 */
  private async prepareReconnectCurrent(providerId: TrackerProviderId): Promise<TrackerPreferences> {
    const current = await this.loadCurrent()
    const store = await this.preferences()
    const retired = JSON.parse(await store.get(TRACKER_RETIRED_CREDENTIALS_KEY, '[]') as string) as TrackerCredentialAccountRef[]
    const pending = retired.filter((ref: TrackerCredentialAccountRef): boolean => ref.providerId !== providerId)
    const account = current.accounts.find((item: TrackerAccount): boolean => item.providerId === providerId)
    const candidates = retired.filter((ref: TrackerCredentialAccountRef): boolean =>
      ref.providerId === providerId && ref.accountKey !== account?.credentialAccountKey)
    const disconnectedKey = account?.status === 'disconnected' ? account.credentialAccountKey : undefined
    if (disconnectedKey !== undefined) candidates.push({ providerId, accountKey: disconnectedKey })
    if (candidates.length === 0) return current

    // New sessions use new keys. Keep failed deletions in the local journal
    // before forgetting the disconnected key, so a later retry can remove them.
    for (const ref of candidates) {
      try {
        const deleted = await this.secretStore.deleteAccount(ref)
        if (deleted.ok) continue
        console.warn('[Tracker] reconnect_cleanup_deferred provider=' + providerId + ' code=' + (deleted.error?.code ?? 'unknown'))
      } catch (_) {
        console.warn('[Tracker] reconnect_cleanup_deferred provider=' + providerId)
      }
      pending.push(ref)
    }
    const accounts = disconnectedKey === undefined ? current.accounts :
      current.accounts.map((item: TrackerAccount): TrackerAccount =>
        item.providerId === providerId ? { providerId, status: 'disconnected' } : item)
    await this.commit(new Map<string, preferences.ValueType>([
      [TRACKER_ACCOUNTS_KEY, JSON.stringify(accounts)],
      [TRACKER_RETIRED_CREDENTIALS_KEY, JSON.stringify(pending)],
    ]))
    return { accounts, comicMappings: current.comicMappings, providerOAuthConfigs: current.providerOAuthConfigs,
      autoSyncEnabled: current.autoSyncEnabled, updateStrategy: current.updateStrategy }
  }

  /** @throws 配置读取或安全授权材料生成失败时向连接入口传播。 */
  async prepareConnect(providerId: TrackerProviderId): Promise<TrackerOAuthStartPreparation> {
    return this.write(async (): Promise<TrackerOAuthStartPreparation> => {
      const current = await this.prepareReconnectCurrent(providerId)
      const state = createTrackerOAuthState()
      const provider = getConfiguredTrackerProviderConfig(providerId, current.providerOAuthConfigs)
      const pkce = provider?.supportsPkce ? createTrackerPkcePair(providerId) : undefined
      const preparation = prepareTrackerOAuthStart({
        providerId,
        state,
        codeChallenge: pkce?.codeChallenge ?? '',
        providerConfig: provider,
      }, this.secretStore.isAvailable())
      if (preparation.status !== 'ready') {
        return preparation
      }
      if (pkce !== undefined) {
        const written = await this.secretStore.writeToken({
          providerId,
          accountKey: state,
          secretKind: 'oauth_code_verifier',
          secretBytes: trackerUtf8Encode(pkce.codeVerifier),
        })
        if (!written.ok) {
          return {
            status: 'secure_storage_unavailable',
            providerId,
            message: written.error?.code ?? 'secure_storage_unavailable',
          }
        }
      }
      try {
        await this.saveAccountsCurrent(current.accounts.map((account: TrackerAccount): TrackerAccount => {
          if (account.providerId !== providerId) {
            return account
          }
          return {
            providerId,
            status: 'auth_pending',
            credentialAccountKey: state,
          }
        }))
      } catch (error) {
        if (pkce !== undefined) {
          await this.secretStore.deleteAccount({ providerId, accountKey: state })
        }
        return {
          status: 'secure_storage_unavailable',
          providerId,
          message: 'auth_pending_save_failed',
        }
      }
      return preparation
    })
  }

  private parseAccounts(value: string): TrackerAccount[] {
    try {
      const parsed = JSON.parse(value) as TrackerAccount[]
      if (!Array.isArray(parsed)) {
        throw new Error('tracker_accounts_invalid')
      }
      return parsed
    } catch (_error) {
      throw new Error('tracker_accounts_invalid')
    }
  }

  private parseMappings(value: string): ComicTrackerMapping[] {
    try {
      const parsed = JSON.parse(value) as ComicTrackerMapping[]
      if (!Array.isArray(parsed)) {
        throw new Error('tracker_mappings_invalid')
      }
      return parsed
    } catch (_error) {
      throw new Error('tracker_mappings_invalid')
    }
  }

  private parseProviderOAuthConfigs(value: string): TrackerProviderOAuthConfig[] {
    try {
      const parsed = JSON.parse(value) as TrackerProviderOAuthConfig[]
      if (!Array.isArray(parsed)) {
        throw new Error('tracker_provider_configs_invalid')
      }
      return parsed
    } catch (_error) {
      throw new Error('tracker_provider_configs_invalid')
    }
  }

  /** @throws 快照读取、提交或回滚失败时向设置保存调用方传播。 */
  private async commit(values: Map<string, preferences.ValueType>): Promise<void> {
    if (values.size === 0) return
    const store = await this.preferences()
    const keys = Array.from(values.keys())
    const previous: Map<string, preferences.ValueType> = new Map()
    for (const key of keys) {
      if (await store.has(key)) previous.set(key, await store.get(key, ''))
    }
    try {
      for (const key of keys) await store.put(key, values.get(key)!)
      await store.flush()
    } catch (error) {
      let restoreFailed = false
      // A failed field must not prevent the other snapshots from being restored.
      for (const key of keys) {
        try {
          if (previous.has(key)) await store.put(key, previous.get(key)!)
          else await store.delete(key)
        } catch (_restoreError) {
          restoreFailed = true
        }
      }
      // Do not persist a mixed snapshot when any field could not be restored.
      if (restoreFailed) throw new Error('tracker_preferences_restore_failed')
      try {
        await store.flush()
      } catch (_restoreError) {
        throw new Error('tracker_preferences_restore_failed')
      }
      throw error as Error
    }
  }

  /** @throws 追踪偏好存储打开失败时向读取或保存流程传播。 */
  private preferences(): Promise<preferences.Preferences> {
    return preferences.getPreferences(this.context, TRACKER_PREFERENCES_STORE_NAME)
  }
}

function normalizePublicProfile(profile: TrackerPublicProfile | undefined): TrackerPublicProfile | undefined {
  if (profile === undefined) {
    return undefined
  }
  const next: TrackerPublicProfile = {}
  const username = sanitizePublicProfileField(profile.username)
  const displayName = sanitizePublicProfileField(profile.displayName)
  const providerUserId = sanitizePublicProfileField(profile.providerUserId)
  if (username !== undefined) {
    next.username = username
  }
  if (displayName !== undefined) {
    next.displayName = displayName
  }
  if (providerUserId !== undefined) {
    next.providerUserId = providerUserId
  }
  return username === undefined && displayName === undefined && providerUserId === undefined ? undefined : next
}

function sanitizePublicProfileField(value: string | undefined): string | undefined {
  if (value === undefined) {
    return undefined
  }
  const trimmed = value.trim()
  return trimmed.length === 0 ? undefined : trimmed.slice(0, 120)
}

function sanitizeOpaqueId(value: string | undefined): string | undefined {
  if (value === undefined) {
    return undefined
  }
  const trimmed = value.trim()
  if (!/^[A-Za-z0-9._:-]{1,96}$/.test(trimmed)) {
    return undefined
  }
  return trimmed
}

function sanitizeStatusReason(value: string): string {
  return value.replace(/[^A-Za-z0-9._-]/g, '_').slice(0, 48)
}

function normalizeMappingState(value: string): 'unmapped' | 'candidate' | 'confirmed' | 'rejected' | 'stale' {
  if (value === 'candidate' || value === 'confirmed' || value === 'rejected' || value === 'stale') {
    return value
  }
  return 'unmapped'
}

function shouldReplaceComicTrackerMapping(current: ComicTrackerMapping, next: ComicTrackerMapping): boolean {
  if (next.mappingState === 'confirmed' && current.mappingState !== 'confirmed') {
    return true
  }
  if (current.mappingState === 'confirmed' && next.mappingState !== 'confirmed') {
    return false
  }
  const currentUpdatedAt = current.updatedAt ?? current.createdAt
  const nextUpdatedAt = next.updatedAt ?? next.createdAt
  return nextUpdatedAt >= currentUpdatedAt
}

function parseQuery(uri: string, fragmentOnly: boolean = false): Record<string, string> {
  const queryStart = uri.indexOf(fragmentOnly ? '#' : '?')
  if (queryStart < 0) {
    return {}
  }
  const fragmentStart = fragmentOnly ? -1 : uri.indexOf('#', queryStart)
  const query = fragmentStart < 0 ? uri.slice(queryStart + 1) : uri.slice(queryStart + 1, fragmentStart)
  const result: Record<string, string> = {}
  query.split('&').forEach((part: string) => {
    const separator = part.indexOf('=')
    const key = separator < 0 ? part : part.slice(0, separator)
    const value = separator < 0 ? '' : part.slice(separator + 1)
    if (key.length > 0) {
      const decodedKey = decodeURIComponent(key)
      if (fragmentOnly && result[decodedKey] !== undefined) {
        throw new Error('invalid_callback')
      }
      result[decodedKey] = decodeURIComponent(value.replace(/\+/g, ' '))
    }
  })
  return result
}
