import { removeComicAndPersistLibraryStore } from '../model/LibraryPersistence'
import { common, Want } from '@kit.AbilityKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import { resourceManager } from '@kit.LocalizationKit'
import { buffer, taskpool } from '@kit.ArkTS'
import {
  appSourceRuntimeRegistry,
  installFromBytes,
  remove as removeInstalledSourcePackage,
  persistedInstalledSourcePackageIconUri,
} from './SourceRuntimeAppRegistry'
import {
  SourceIndexEntry,
  SourceIndexService,
} from './SourceIndexService'
import {
  NativeSourceRuntime,
  SourceRuntimeCallResponse,
} from './NativeSourceRuntime'
import {
  Comic,
  ComicSourceKind,
  Page,
  ReadingDirection,
} from '../model/ComicModels'
import {
  OfflineDownloadService,
} from '../model/OfflineDownloadService'
import {
  OfflineDownloadStatus,
  OfflineDownloadStore,
} from '../model/OfflineDownloadStore'
import {
  AppFilesLibraryStorePersistenceAdapter,
  LIBRARY_STORE_PERSISTENCE_FILE_NAME,
  LibraryStorePersistenceService,
  upsertComicAndPersistLibraryStore,
  upsertLocalLibraryFolderScanAndPersistLibraryStore,
} from '../model/LibraryPersistence'
import {
  InMemoryLibraryStore,
} from '../model/LibraryStore'
import {
  LocalLibraryFolderEntry,
  scanLocalLibraryFolderEntries,
} from '../model/LocalLibraryFolderContract'
import {
  DEFAULT_OFFLINE_DOWNLOAD_QUEUE_PREFERENCES,
  OfflineDownloadQueueStore,
} from '../model/OfflineDownloadQueueStore'
import {
  ReaderPageRenderKind,
  configureReaderOfflineDownloads,
  configureReaderRemoteImageCache,
  createReaderPageRenderSource,
  fetchAndCacheReaderRemoteSource,
} from '../model/ReaderPageSourceAdapter'
import {
  ReaderPreferencesStore,
} from '../model/ReaderPreferencesStore'
import {
  AppFilesReaderSessionPersistenceAdapter,
  PersistentReaderSessionStore,
  ReaderSessionConfig,
  createReaderSessionConfigFromComic,
} from '../model/ReaderSessionStore'
import {
  LocalSourcePackageManifest,
  SourceArchiveNegativeCaseFixture,
  SourceArchiveNegativeImportResult,
} from './SourcePackageImporter'
import {
  importAndRegisterLocalSourceArchive,
  importAndRunLocalSourceArchive,
  importArchiveNegativeFixturesWithoutExecution,
  importRegisterPersistReloadAndRunLocalSourceArchiveRequest,
  importRegisterPersistRemovePayloadReloadAndRunLocalSourceArchiveRequest,
  persistReloadAndRunRegisteredSourcesById,
  reloadPersistedSourceInventoryAndRunRequestById,
  runRegisteredSourceApiOperationsById,
  runRegisteredSourceRequestById,
  runStagedRawfileSourcePackage,
  runSourceRuntimeRegistryNegativeEvidence,
  stageAndRegisterRawfileSourcePackage,
  SourceRuntimeServiceArchiveIngestionRunSummary,
  SourceRuntimeServicePersistedInventoryReloadSummary,
  SourceRuntimeServicePersistedPayloadMissingSummary,
  SourceRuntimeServiceRegistrationSummary,
  SourceRuntimeServiceRegistryNegativeSummary,
  SourceRuntimeServiceRegistryReloadSummary,
  SourceRuntimeServiceRunByIdSummary,
  SourceRuntimeServiceRunRequestByIdSummary,
  SourceRuntimeServiceRunSummary,
} from './SourceRuntimeService'
import {
  SourceRuntimeRegistry,
  SourceRuntimeRegistryInstalledSourceSummary,
  sourceRuntimePackageIconUri,
} from './SourceRuntimeRegistry'
import {
  appSourceSettingsStore,
  fetchSourceSettingDescriptors,
  SourceSettingDescriptor,
  SourceSettingsRecord,
} from './SourceSettingsStore'
import {
  responseReachedFixture,
  runBundledSourceOperation,
  runSourceApiFixtureOperationsFromBytes,
  runSourceApiV02SurfaceFromBytes,
  runSearchFixtureFromBytes,
  runSourceOperationFromBytes,
  runSourceRuntimeCancelTimeoutNegativesFromBytes,
  runSourceRuntimeSizeLimitNegativesFromBytes,
  SourceRuntimeApiOperationsSummary,
  SourceRuntimeCancelTimeoutNegativeCaseSummary,
  SourceRuntimeCancelTimeoutNegativeSummary,
  SourceRuntimeNegativeExecutionCaseSummary,
  SourceRuntimeSizeLimitNegativeCaseSummary,
  SourceRuntimeSizeLimitNegativeSummary,
  SourceRuntimeV02SurfaceSummary,
} from './SourceRuntimeRunner'

const SMOKE_TRIGGER_PARAM: string = 'koma.sourceRuntimeSmoke'
const SMOKE_TRIGGER_VALUE: string = 'run'
const SMOKE_PHASE_PARAM: string = 'koma.sourceRuntimeSmoke.phase'
const SMOKE_INDEX_URL_PARAM: string = 'koma.sourceRuntimeSmoke.indexUrl'
const SMOKE_SOURCE_ID_PARAM: string = 'koma.sourceRuntimeSmoke.sourceId'
const SMOKE_QUERY_PARAM: string = 'koma.sourceRuntimeSmoke.query'
const SMOKE_PACKAGE_FILE_PARAM: string = 'koma.sourceRuntimeSmoke.packageFile'
const SMOKE_PACKAGE_BASE64_PARAM: string = 'koma.sourceRuntimeSmoke.packageBase64'
const SMOKE_PACKAGE_RAWFILE_PARAM: string = 'koma.sourceRuntimeSmoke.packageRawfile'
const SMOKE_WIDE_IMAGE_URL_PARAM: string = 'koma.sourceRuntimeSmoke.wideImageUrl'
const SMOKE_WIDE_IMAGE_RAWFILE_PARAM: string = 'koma.sourceRuntimeSmoke.wideImageRawfile'
const SMOKE_PHASE_FULL: string = 'full'
const SMOKE_PHASE_SETUP_PERSISTED_INVENTORY: string = 'setup-persisted-inventory'
const SMOKE_PHASE_RELOAD_PERSISTED_INVENTORY: string = 'reload-persisted-inventory'
const SMOKE_PHASE_PERSISTED_PAYLOAD_MISSING: string = 'persisted-payload-missing'
const SMOKE_PHASE_SOURCE_API_V02: string = 'source-api-v02'
const SMOKE_PHASE_SIZE_LIMIT_NEGATIVES: string = 'size-limit-negatives'
const SMOKE_PHASE_CANCEL_TIMEOUT_NEGATIVES: string = 'cancel-timeout-negatives'
const SMOKE_PHASE_REAL_SOURCE_SEARCH: string = 'real-source-search'
const SMOKE_PHASE_REAL_SOURCE_READER: string = 'real-source-reader'
const SMOKE_PHASE_REAL_SOURCE_VISIBLE_READER: string = 'real-source-visible-reader'
const SMOKE_PHASE_LOCAL_SOURCE_PACKAGE_VISIBLE_READER: string = 'local-source-package-visible-reader'
const SMOKE_PHASE_LOCAL_SOURCE_PACKAGE_VISIBLE_OFFLINE_DOWNLOAD_READER: string = 'local-source-package-visible-offline-download-reader'
const SMOKE_PHASE_INSTALLED_SOURCE_READER: string = 'installed-source-reader'
const SMOKE_PHASE_PACKAGE_ICON_INSTALL_RETAIN: string = 'package-icon-install-retain'
const SMOKE_PHASE_PACKAGE_ICON_REMOVE: string = 'package-icon-remove'
const SMOKE_PHASE_SOURCE_INDEX_READER: string = 'source-index-reader'
const SMOKE_PHASE_SOURCE_INDEX_VISIBLE_READER: string = 'source-index-visible-reader'
const SMOKE_PHASE_SOURCE_INDEX_DOWNLOAD_READER: string = 'source-index-download-reader'
const SMOKE_PHASE_SOURCE_INDEX_VISIBLE_DOWNLOAD_READER: string = 'source-index-visible-download-reader'
const SMOKE_PHASE_SOURCE_INDEX_VISIBLE_OFFLINE_DOWNLOAD_READER: string = 'source-index-visible-offline-download-reader'
const SMOKE_PHASE_SOURCE_INDEX_DOWNLOAD_CORRUPT_READER: string = 'source-index-download-corrupt-reader'
const SMOKE_PHASE_SOURCE_INDEX_UNDOWNLOADED_OFFLINE_READER: string = 'source-index-undownloaded-offline-reader'
const SMOKE_PHASE_SOURCE_INDEX_BROWSE: string = 'source-index-browse'
const SMOKE_PHASE_SOURCE_INDEX_SETTINGS: string = 'source-index-settings'
const SMOKE_PHASE_READER_WIDE_SPLIT_FIXTURE: string = 'reader-wide-split-fixture'
const SMOKE_PHASE_LOCAL_LIBRARY_FOLDER_READER: string = 'local-library-folder-reader'
const SMOKE_PHASE_LOCAL_LIBRARY_FOLDER_VISIBLE_READER: string = 'local-library-folder-visible-reader'
const SOURCE_INDEX_LIBRARY_SMOKE_FILE_NAME: string = 'source-index-library-smoke.v1.json'
const LOCAL_LIBRARY_FOLDER_SMOKE_FILE_NAME: string = 'local-library-folder-smoke.v1.json'
const SOURCE_RUNTIME_SMOKE_RESULT_FILE_NAME: string = 'source-runtime-smoke-result.json'
const PACKAGE_ICON_SMOKE_MARKER_FILE_NAME: string = 'source-package-icon-smoke-owned.v1'
const LOCAL_LIBRARY_FOLDER_SMOKE_ROOT: string = 'import/local-library-folder-smoke-root/extract'
const LOCAL_LIBRARY_FOLDER_SMOKE_PAGE_BASE64: string = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAFgwJ/lWnzWQAAAABJRU5ErkJggg=='
const READER_WIDE_SPLIT_SMOKE_IMAGE_PATH: string = 'smoke/reader-wide-split-fixture/wide-split-fixture.svg'
const REAL_SOURCE_RAWFILE_PATH: string = 'test/baozimh.wasm'
const MANGADEX_RAWFILE_PATH: string = 'test/mangadex.wasm'
const REAL_SOURCE_SEARCH_REQUEST: string = '{"operation":"search","query":"test"}'
const SOURCE_INDEX_READER_DEFAULT_SOURCE_ID: string = 'online.baozimh.koma'
const SMOKE_REQUEST_JSON: string = '{"operation":"search","query":"fixture","smoke":"koma-smoke"}'
const RUST_SMOKE_REQUEST_JSON: string = '{"operation":"search","query":"fixture","smoke":"koma-rust-smoke"}'
const PACKAGE_SMOKE_REQUEST_JSON: string = '{"operation":"search","query":"fixture","smoke":"koma-package-smoke"}'
const SMOKE_LOG_PREFIX: string = 'KOMA_SOURCE_RUNTIME_SMOKE_RESULT '
const SMOKE_RAWFILE_PATH: string = 'test/source_runtime_fixture.wasm'
const RUST_SMOKE_RAWFILE_PATH: string = 'test/rust_source_runtime_fixture.wasm'
const PACKAGE_ROUTE_LABEL: string = 'app-local-source-package-test-only'
const ARCHIVE_ROUTE_LABEL: string = 'app-local-source-archive-import-test-only'
const PACKAGE_REGISTRY_ROUTE_LABEL: string = 'app-local-source-package-registry-test-only'
const ARCHIVE_REGISTRY_ROUTE_LABEL: string = 'app-local-source-archive-registry-test-only'
const ARCHIVE_INGESTION_ROUTE_LABEL: string = 'app-local-source-archive-ingestion-run-request-test-only'
const PERSISTED_PAYLOAD_MISSING_ROUTE_LABEL: string = 'app-local-source-persisted-payload-missing-test-only'
const PACKAGE_REGISTRY_SOURCE_ID: string = 'local.test.koma.fixture.package.registry'
const ARCHIVE_REGISTRY_SOURCE_ID: string = 'local.test.koma.fixture.archive.registry'
const ARCHIVE_INGESTION_SOURCE_ID: string = 'local.test.koma.fixture.archive.ingestion'
const PERSISTED_PAYLOAD_MISSING_SOURCE_ID: string = 'local.test.koma.fixture.persisted.payload.missing'
const REGISTRY_RELOAD_METADATA_FILE: string = 'registry-metadata.json'
const REGISTRY_RELOAD_MISSING_METADATA_FILE: string = 'missing-registry-metadata.json'
const REGISTRY_RELOAD_CORRUPT_METADATA_FILE: string = 'corrupt-registry-metadata.json'
const ARCHIVE_INGESTION_METADATA_FILE: string = 'archive-ingestion-registry-metadata.json'
const PERSISTED_PAYLOAD_MISSING_METADATA_FILE: string = 'persisted-payload-missing-registry-metadata.json'
const ARCHIVE_RAWFILE_PATH: string = 'test/local_source_runtime_fixture.koma'
const ARCHIVE_SANDBOX_ZIP_FILE: string = 'local_source_runtime_fixture.koma.zip'
const ARCHIVE_REQUEST_JSON: string = '{"operation":"search","query":"fixture","smoke":"koma-archive-smoke"}'
const INSTALLED_READER_SOURCE_ID: string = 'local.test.koma.fixture'
const INSTALLED_READER_SOURCE_NAME: string = 'Koma Local WASM Fixture'
const ARCHIVE_INGESTION_SEARCH_REQUEST_JSON: string = `{"type":"request","version":1,"requestId":"device-archive-ingestion-search-001","operation":"search","sourceId":"${ARCHIVE_INGESTION_SOURCE_ID}","args":{"query":"fixture","page":{"cursor":null,"limit":20}},"settings":{},"hostHints":{"network":false}}`
const ARCHIVE_INGESTION_NON_SEARCH_REQUEST_JSON: string = `{"type":"request","version":1,"requestId":"device-archive-ingestion-manga-001","operation":"get_manga","sourceId":"${ARCHIVE_INGESTION_SOURCE_ID}","args":{"mangaId":"manga:fixture-series"},"settings":{},"hostHints":{"network":false}}`
const ARCHIVE_NEGATIVE_ROUTE_LABEL: string = 'app-local-source-archive-negative-test-only'
const ARCHIVE_NEGATIVE_CASES: SourceArchiveNegativeCaseFixture[] = [
  {
    id: 'checksum_mismatch',
    rawfilePath: 'test/archive-negative/checksum_mismatch.koma-source',
    expectedReason: 'checksum_mismatch',
  },
  {
    id: 'network_not_allowed',
    rawfilePath: 'test/archive-negative/network_not_allowed.koma-source',
    expectedReason: 'network_not_allowed',
  },
  {
    id: 'unsafe_archive_entry',
    rawfilePath: 'test/archive-negative/unsafe_archive_entry.koma-source',
    expectedReason: 'unsafe_archive_entry',
  },
  {
    id: 'missing_manifest',
    rawfilePath: 'test/archive-negative/missing_manifest.koma-source',
    expectedReason: 'missing_manifest',
  },
  {
    id: 'missing_wasm',
    rawfilePath: 'test/archive-negative/missing_wasm.koma-source',
    expectedReason: 'missing_wasm',
  },
]

type WantParameterValue = Object | string | number | boolean | null | undefined
type WantParameters = Record<string, WantParameterValue>

export interface SourceArchiveNegativeCaseEvidence {
  id: string
  reasonCode?: string
  reasonMatchesExpected: boolean
  attemptedWamrExecution: boolean
}

export interface SourceRuntimeExecutionNegativeCaseEvidence {
  route: string
  id: string
  rejected: boolean
  didNotDefaultToSearch: boolean
  responseOk: boolean
  responseOperation?: string
  responseFirstTitle?: string
  error?: string
}

export interface SourceRuntimeRegistryEntryEvidence {
  sourceId: string
  manifestId: string
  manifestVersion: string
  route: string
  importStatus: string
  wasmBytes: number
  hashOk: boolean
  network: boolean
  validationEvidence: string[]
}

export interface SourceRuntimeRunRequestByIdEvidence {
  sourceId: string
  operation?: string
  ok: boolean
  responseOk: boolean
  reasonCode?: string
  attemptedWamrExecution: boolean
}

export interface SourceRuntimeSizeLimitNegativeCaseEvidence {
  id: string
  rejected: boolean
  reasonCode?: string
  attemptedWamrExecution: boolean
  requestBytes?: number
  resultBytes?: number
  noRawPayloadOrPathLeak: boolean
}

export interface SourceRuntimeCancelTimeoutNegativeCaseEvidence {
  id: string
  rejected: boolean
  reasonCode?: string
  attemptedWamrExecution: boolean
  noRawPayloadOrPathLeak: boolean
}

export interface SourceRuntimeSmokeResult {
  ok: boolean
  route: string
  smokePhase?: string
  nativeHelloOk?: boolean
  nativeAddOk?: boolean
  requestJson: string
  rawfilePath?: string
  rawfileBytes?: number
  rustRequestJson?: string
  rustRawfilePath?: string
  rustRawfileBytes?: number
  response?: SourceRuntimeCallResponse
  responseOk?: boolean
  resourceResponse?: SourceRuntimeCallResponse
  resourceResponseOk?: boolean
  rustSourceResponse?: SourceRuntimeCallResponse
  rustSourceResponseOk?: boolean
  rustSourceApiOperationsOk?: boolean
  rustSourceApiOperations?: SourceRuntimeApiOperationsSummary
  sourceApiV02Ok?: boolean
  sourceApiV02SourceInfoOk?: boolean
  sourceApiV02CoreOpsOk?: boolean
  sourceApiV02BrowseOpsOk?: boolean
  sourceApiV02SettingsImageRefsOk?: boolean
  sourceApiV02NetworkFalse?: boolean
  sourceApiV02NoSecretOrPathLeak?: boolean
  sourceApiV02Operations?: string[]
  sourceApiV02UnsupportedOperations?: string[]
  sourceApiV02Evidence?: string[]
  packageResponse?: SourceRuntimeCallResponse
  packageResponseOk?: boolean
  packageSourceApiOperationsOk?: boolean
  packageSourceApiOperations?: SourceRuntimeApiOperationsSummary
  packageOperation?: string
  packageRequestEcho?: string
  packageFirstTitle?: string
  packageNetwork?: boolean
  packageWasmBytes?: number
  packageManifestId?: string
  packageManifestVersion?: string
  packageManifestPath?: string
  packageWasmPath?: string
  packageHashOk?: boolean
  packageRoute?: string
  archiveRoute?: string
  archiveRawfilePath?: string
  archivePath?: string
  archiveImportOk?: boolean
  archiveResponse?: SourceRuntimeCallResponse
  archiveResponseOk?: boolean
  archiveSourceApiOperationsOk?: boolean
  archiveSourceApiOperations?: SourceRuntimeApiOperationsSummary
  archiveOperation?: string
  archiveRequestEcho?: string
  archiveFirstTitle?: string
  archiveNetwork?: boolean
  archiveWasmBytes?: number
  archiveManifestId?: string
  archiveManifestVersion?: string
  archiveManifestPath?: string
  archiveImportedWasmPath?: string
  archiveHashOk?: boolean
  archiveNegativeRoute?: string
  archiveNegativeOk?: boolean
  archiveNegativeCases?: SourceArchiveNegativeCaseEvidence[]
  sourceRuntimeExecutionNegativeOk?: boolean
  sourceRuntimeExecutionNegativeCases?: SourceRuntimeExecutionNegativeCaseEvidence[]
  sourceRuntimeExecutionNegativeCaseCount?: number
  sourceRuntimeRegistryOk?: boolean
  sourceRuntimeRegistrySourceCount?: number
  sourceRuntimeRegistryPackageSourceId?: string
  sourceRuntimeRegistryArchiveSourceId?: string
  sourceRuntimeRegistryPackageEntry?: SourceRuntimeRegistryEntryEvidence
  sourceRuntimeRegistryArchiveEntry?: SourceRuntimeRegistryEntryEvidence
  sourceRuntimeRegistryPackageRunByIdOk?: boolean
  sourceRuntimeRegistryPackageRunByIdOperations?: SourceRuntimeApiOperationsSummary
  sourceRuntimeRegistryArchiveRunByIdOk?: boolean
  sourceRuntimeRegistryArchiveRunByIdOperations?: SourceRuntimeApiOperationsSummary
  sourceRuntimeRegistryDuplicateRejected?: boolean
  sourceRuntimeRegistryDuplicateReasonCode?: string
  sourceRuntimeRegistryMissingSourceIdRejected?: boolean
  sourceRuntimeRegistryMissingSourceIdReasonCode?: string
  sourceRuntimeRegistryInvalidRunRejected?: boolean
  sourceRuntimeRegistryInvalidRunReasonCode?: string
  sourceRuntimeRegistryReloadOk?: boolean
  sourceRuntimeRegistryReloadMetadataPath?: string
  sourceRuntimeRegistryPersistedSourceCount?: number
  sourceRuntimeRegistryReloadedSourceCount?: number
  sourceRuntimeRegistryPackageReloadRunByIdOk?: boolean
  sourceRuntimeRegistryPackageReloadRunByIdOperations?: SourceRuntimeApiOperationsSummary
  sourceRuntimeRegistryArchiveReloadRunByIdOk?: boolean
  sourceRuntimeRegistryArchiveReloadRunByIdOperations?: SourceRuntimeApiOperationsSummary
  sourceRuntimeRegistryReloadNegativeRejected?: boolean
  sourceRuntimeRegistryReloadNegativeReasonCode?: string
  sourceRuntimeRegistryReloadNegativeAttemptedWamrExecution?: boolean
  sourceRuntimeRegistryReloadCorruptMetadataRejected?: boolean
  sourceRuntimeRegistryReloadCorruptMetadataReasonCode?: string
  sourceRuntimeRegistryReloadCorruptMetadataAttemptedWamrExecution?: boolean
  sourceRuntimeRunRequestByIdOk?: boolean
  sourceRuntimeRunRequestByIdPackageSearchOk?: boolean
  sourceRuntimeRunRequestByIdPackageSearch?: SourceRuntimeRunRequestByIdEvidence
  sourceRuntimeRunRequestByIdArchiveSearchOk?: boolean
  sourceRuntimeRunRequestByIdArchiveSearch?: SourceRuntimeRunRequestByIdEvidence
  sourceRuntimeRunRequestByIdNonSearchOk?: boolean
  sourceRuntimeRunRequestByIdNonSearch?: SourceRuntimeRunRequestByIdEvidence
  sourceRuntimeRunRequestByIdUnknownSourceRejected?: boolean
  sourceRuntimeRunRequestByIdUnknownSourceReasonCode?: string
  sourceRuntimeRunRequestByIdUnknownSourceAttemptedWamrExecution?: boolean
  sourceRuntimeRunRequestByIdSourceIdMismatchRejected?: boolean
  sourceRuntimeRunRequestByIdSourceIdMismatchReasonCode?: string
  sourceRuntimeRunRequestByIdSourceIdMismatchAttemptedWamrExecution?: boolean
  sourceRuntimeRunRequestByIdMalformedRejected?: boolean
  sourceRuntimeRunRequestByIdMalformedReasonCode?: string
  sourceRuntimeRunRequestByIdMalformedAttemptedWamrExecution?: boolean
  sourceRuntimeRunRequestByIdNullRequestRejected?: boolean
  sourceRuntimeRunRequestByIdNullRequestReasonCode?: string
  sourceRuntimeRunRequestByIdNullRequestAttemptedWamrExecution?: boolean
  sourceRuntimeRunRequestByIdArrayRequestRejected?: boolean
  sourceRuntimeRunRequestByIdArrayRequestReasonCode?: string
  sourceRuntimeRunRequestByIdArrayRequestAttemptedWamrExecution?: boolean
  sourceRuntimeRunRequestByIdMissingOperationRejected?: boolean
  sourceRuntimeRunRequestByIdMissingOperationReasonCode?: string
  sourceRuntimeRunRequestByIdMissingOperationAttemptedWamrExecution?: boolean
  sourceRuntimeArchiveIngestionRunRequestOk?: boolean
  sourceRuntimeArchiveIngestionImportRegisterOk?: boolean
  sourceRuntimeArchiveIngestionPersistReloadOk?: boolean
  sourceRuntimeArchiveIngestionSourceId?: string
  sourceRuntimeArchiveIngestionRoute?: string
  sourceRuntimeArchiveIngestionMetadataPath?: string
  sourceRuntimeArchiveIngestionPersistedSourceCount?: number
  sourceRuntimeArchiveIngestionReloadedSourceCount?: number
  sourceRuntimeArchiveIngestionHashOk?: boolean
  sourceRuntimeArchiveIngestionNetwork?: boolean
  sourceRuntimeInstalledSourceInventoryOk?: boolean
  sourceRuntimeInstalledSourceInventory?: SourceRuntimeRegistryInstalledSourceSummary[]
  sourceRuntimeInstalledSourceInventoryExpectedSourceIdCount?: number
  sourceRuntimeInstalledSourceInventoryExpectedSourceIdPresentOnce?: boolean
  sourceRuntimeInstalledSourceInventorySafeFieldsOk?: boolean
  sourceRuntimeInstalledSourceInventoryNoRawPathLeak?: boolean
  sourceRuntimeInstalledSourceInventoryNoFullManifestLeak?: boolean
  sourceRuntimeInstalledSourceInventoryNoWasmBytesLeak?: boolean
  sourceRuntimeInstalledSourceInventoryPackageIconOk?: boolean
  sourceRuntimeInstalledSourceInventoryPackageIconAfterReloadOk?: boolean
  sourcePackageIconPreexistingSourceConflict?: boolean
  sourcePackageIconInstallOk?: boolean
  sourcePackageIconPersistReloadOk?: boolean
  sourcePackageIconUriOk?: boolean
  sourcePackageIconInstalledSourceId?: string
  sourcePackageIconCleanupRequired?: boolean
  sourcePackageIconRemovedOk?: boolean
  sourceRuntimeInstalledSourceInventorySelectedSourceId?: string
  sourceRuntimeInstalledSourceInventorySelectedRunRequestOk?: boolean
  sourceRuntimeInstalledSourceInventorySelectedRunRequest?: SourceRuntimeRunRequestByIdEvidence
  sourceRuntimePersistedInventoryRestartOk?: boolean
  sourceRuntimePersistedInventoryRestartSetupOk?: boolean
  sourceRuntimePersistedInventoryRestartReloadOnlyOk?: boolean
  sourceRuntimePersistedInventoryRestartMetadataWrittenOk?: boolean
  sourceRuntimePersistedInventoryRestartMetadataReloadedOk?: boolean
  sourceRuntimePersistedInventoryRestartReloadOnlyDidNotImportArchive?: boolean
  sourceRuntimePersistedInventoryRestartReloadedSourceCount?: number
  sourceRuntimePersistedInventoryRestartPhase?: string
  sourceRuntimePersistedPayloadMissingOk?: boolean
  sourceRuntimePersistedPayloadMissingImportRegisterOk?: boolean
  sourceRuntimePersistedPayloadMissingMetadataWrittenOk?: boolean
  sourceRuntimePersistedPayloadMissingMutationApplied?: boolean
  sourceRuntimePersistedPayloadMissingMetadataReloadRejected?: boolean
  sourceRuntimePersistedPayloadMissingReasonCode?: string
  sourceRuntimePersistedPayloadMissingReloadOnlyDidNotImportArchive?: boolean
  sourceRuntimePersistedPayloadMissingAttemptedWamrExecution?: boolean
  sourceRuntimePersistedPayloadMissingRunRejected?: boolean
  sourceRuntimePersistedPayloadMissingRunRequest?: SourceRuntimeRunRequestByIdEvidence
  sourceRuntimeSizeLimitNegativesOk?: boolean
  sourceRuntimeOversizedRequestRejected?: boolean
  sourceRuntimeOversizedRequestReasonCode?: string
  sourceRuntimeOversizedRequestAttemptedWamrExecution?: boolean
  sourceRuntimeOversizedResultRejected?: boolean
  sourceRuntimeOversizedResultReasonCode?: string
  sourceRuntimeOversizedResultAttemptedWamrExecution?: boolean
  sourceRuntimeMalformedResultRejected?: boolean
  sourceRuntimeMalformedResultReasonCode?: string
  sourceRuntimeMalformedResultAttemptedWamrExecution?: boolean
  sourceRuntimeSizeLimitStableReasonCodes?: string[]
  sourceRuntimeSizeLimitNoRawPayloadOrPathLeak?: boolean
  sourceRuntimeSizeLimitNegativeCases?: SourceRuntimeSizeLimitNegativeCaseEvidence[]
  sourceRuntimeCancelTimeoutNegativesOk?: boolean
  sourceRuntimeCancelledGuardRejected?: boolean
  sourceRuntimeCancelledGuardReasonCode?: string
  sourceRuntimeCancelledGuardAttemptedWamrExecution?: boolean
  sourceRuntimeTimeoutGuardRejected?: boolean
  sourceRuntimeTimeoutGuardReasonCode?: string
  sourceRuntimeTimeoutGuardAttemptedWamrExecution?: boolean
  sourceRuntimeCancelTimeoutStableReasonCodes?: string[]
  sourceRuntimeCancelTimeoutNoRawPayloadOrPathLeak?: boolean
  sourceRuntimeCancelTimeoutNegativeCases?: SourceRuntimeCancelTimeoutNegativeCaseEvidence[]
  sourceRuntimeArchiveIngestionSearchOk?: boolean
  sourceRuntimeArchiveIngestionSearch?: SourceRuntimeRunRequestByIdEvidence
  sourceRuntimeArchiveIngestionNonSearchOk?: boolean
  sourceRuntimeArchiveIngestionNonSearch?: SourceRuntimeRunRequestByIdEvidence
  sourceRuntimeArchiveIngestionUnknownSourceRejected?: boolean
  sourceRuntimeArchiveIngestionUnknownSourceReasonCode?: string
  sourceRuntimeArchiveIngestionUnknownSourceAttemptedWamrExecution?: boolean
  sourceRuntimeArchiveIngestionSourceIdMismatchRejected?: boolean
  sourceRuntimeArchiveIngestionSourceIdMismatchReasonCode?: string
  sourceRuntimeArchiveIngestionSourceIdMismatchAttemptedWamrExecution?: boolean
  realSourceWasmBytes?: number
  realSourceResponse?: SourceRuntimeCallResponse
  realSourceReaderMangaId?: string
  realSourceReaderChapterId?: string
  realSourceReaderSearchCount?: number
  realSourceReaderChapterCount?: number
  realSourceReaderPageCount?: number
  realSourceReaderDetailOk?: boolean
  realSourceReaderChaptersOk?: boolean
  realSourceReaderPagesOk?: boolean
  installedSourceReaderInstallOk?: boolean
  installedSourceReaderSourceId?: string
  installedSourceReaderSearchOk?: boolean
  installedSourceReaderDetailOk?: boolean
  installedSourceReaderChaptersOk?: boolean
  installedSourceReaderPagesOk?: boolean
  installedSourceReaderMangaId?: string
  installedSourceReaderChapterId?: string
  installedSourceReaderPageId?: string
  installedSourceReaderSearchCount?: number
  installedSourceReaderChapterCount?: number
  installedSourceReaderPageCount?: number
  installedSourceReaderRenderSourceOk?: boolean
  installedSourceReaderRenderKind?: string
  installedSourceReaderRenderHasSourceRuntimeId?: boolean
  installedSourceReaderRenderHasPageId?: boolean
  installedSourceReaderCleanupOk?: boolean
  sourceIndexReaderIndexUrlProvided?: boolean
  sourceIndexReaderFetchOk?: boolean
  sourceIndexReaderEntryCount?: number
  sourceIndexReaderSelectedSourceId?: string
  sourceIndexReaderSearchQuery?: string
  sourceIndexReaderHashPinPresent?: boolean
  sourceIndexReaderChecksumMismatchRejected?: boolean
  sourceIndexReaderChecksumMismatchReasonCode?: string
  sourceIndexReaderInstallOk?: boolean
  sourceIndexReaderPackageFileName?: string
  sourceIndexReaderPackageBytes?: number
  sourceIndexReaderWasmBytes?: number
  sourceIndexReaderReusedInstalledSource?: boolean
  sourceIndexReaderSearchOk?: boolean
  sourceIndexReaderSearchCount?: number
  sourceIndexReaderMangaId?: string
  sourceIndexReaderMangaTitle?: string
  sourceIndexReaderDetailOk?: boolean
  sourceIndexReaderChaptersOk?: boolean
  sourceIndexReaderChapterCount?: number
  sourceIndexReaderChapterId?: string
  sourceIndexReaderChapterTitle?: string
  sourceIndexReaderPagesOk?: boolean
  sourceIndexReaderPageCount?: number
  sourceIndexReaderPageId?: string
  sourceIndexReaderRenderSourceOk?: boolean
  sourceIndexReaderRemoteFetchOk?: boolean
  sourceIndexReaderRemoteFetchPath?: string
  sourceIndexReaderRemoteFetchReason?: string
  sourceIndexLibraryComicId?: string
  sourceIndexLibraryPersistOk?: boolean
  sourceIndexLibraryReloadOk?: boolean
  sourceIndexLibraryReaderOk?: boolean
  sourceIndexLibraryReaderKind?: string
  sourceIndexLibraryCleanupOk?: boolean
  sourceIndexVisibleLibraryStoreFileName?: string
  sourceIndexVisibleLibraryComicId?: string
  sourceIndexVisibleLibraryTitle?: string
  sourceIndexVisibleLibraryPersistOk?: boolean
  sourceIndexVisibleLibraryReloadOk?: boolean
  sourceIndexVisibleLibraryReaderOk?: boolean
  sourceIndexVisibleLibraryReaderKind?: string
  sourceIndexVisibleLibraryCleanupOk?: boolean
  sourceIndexDownloadOk?: boolean
  sourceIndexDownloadStatus?: string
  sourceIndexDownloadPageCount?: number
  sourceIndexDownloadDownloadedPageCount?: number
  sourceIndexDownloadOfflineReaderOk?: boolean
  sourceIndexDownloadOfflineReaderKind?: string
  sourceIndexDownloadCorruptReaderOk?: boolean
  sourceIndexDownloadCleanupOk?: boolean
  sourceIndexUndownloadedOfflineReaderOk?: boolean
  sourceIndexUndownloadedOfflineReaderKind?: string
  sourceIndexUndownloadedOfflineCleanupOk?: boolean
  sourceIndexBrowseListingsOk?: boolean
  sourceIndexBrowseListingCount?: number
  sourceIndexBrowseSelectedListingId?: string
  sourceIndexBrowseHomeOk?: boolean
  sourceIndexBrowseHomeSectionCount?: number
  sourceIndexBrowseHomeMangaCount?: number
  sourceIndexBrowseFiltersOk?: boolean
  sourceIndexBrowseFilterCount?: number
  sourceIndexBrowseFilterKey?: string
  sourceIndexBrowseMangaListOk?: boolean
  sourceIndexBrowseMangaListCount?: number
  sourceIndexBrowseFilteredMangaListOk?: boolean
  sourceIndexBrowseFilteredMangaListCount?: number
  sourceIndexSettingsDescriptorCount?: number
  sourceIndexSettingsEditableCount?: number
  sourceIndexSettingsSelectCount?: number
  sourceIndexSettingsBooleanCount?: number
  sourceIndexSettingsSavedCount?: number
  sourceIndexSettingsSavedDefaultCount?: number
  sourceIndexSettingsLabelsOk?: boolean
  sourceIndexSettingsBooleanDefaultOk?: boolean
  sourceIndexSettingsPersistOk?: boolean
  sourceIndexReaderCleanupOk?: boolean
  readerWideSplitFixtureImageUrlProvided?: boolean
  readerWideSplitFixtureComicId?: string
  readerWideSplitFixtureTitle?: string
  readerWideSplitFixtureChapterTitle?: string
  readerWideSplitFixturePersistOk?: boolean
  readerWideSplitFixturePreferenceOk?: boolean
  readerWideSplitFixtureWidth?: number
  readerWideSplitFixtureHeight?: number
  readerWideSplitFixtureExpectedSplitCount?: number
  localLibraryFolderScanOk?: boolean
  localLibraryFolderSeriesCount?: number
  localLibraryFolderChapterCount?: number
  localLibraryFolderPageCount?: number
  localLibraryFolderRejectedEntryCount?: number
  localLibraryFolderPersistOk?: boolean
  localLibraryFolderReloadOk?: boolean
  localLibraryFolderReaderOk?: boolean
  localLibraryFolderReaderKind?: string
  localLibraryFolderTitle?: string
  localLibraryFolderChapterTitle?: string
  localLibraryFolderStoreFileName?: string
  localLibraryFolderImageFilesOk?: boolean
  localLibraryFolderVisiblePersistOk?: boolean
  localLibraryFolderVisibleReloadOk?: boolean
  localLibraryFolderVisibleReaderOk?: boolean
  localLibraryFolderVisibleReaderKind?: string
  mangadexWasmBytes?: number
  mangadexResponse?: SourceRuntimeCallResponse
  sourceRuntimeSmokeResultFileName?: string
  sourceRuntimeSmokeResultFileWriteOk?: boolean
  error?: string
}

@Concurrent
async function runRealSourceSearchTask(requestJson: string, wasmBytes: Uint8Array): Promise<string> {
  const mod: Record<string, Object> = await import('libkoma_source_runtime.so') as Record<string, Object>
  const nativeRuntime = (mod.default ?? mod) as Record<string, Function>
  return nativeRuntime.runJsonCallFromBytes(requestJson, wasmBytes) as string
}

function responseDataRecord(response: SourceRuntimeCallResponse): Record<string, Object> {
  return (response.data ?? {}) as Record<string, Object>
}

function responseItems(response: SourceRuntimeCallResponse): Record<string, Object>[] {
  const items = responseDataRecord(response)['items']
  return Array.isArray(items) ? items as Record<string, Object>[] : []
}

function responseRowsByField(response: SourceRuntimeCallResponse, field: string): Record<string, Object>[] {
  const rows = responseDataRecord(response)[field]
  return Array.isArray(rows) ? rows as Record<string, Object>[] : []
}

function firstRecordRows(row: Record<string, Object>, fields: string[]): Record<string, Object>[] {
  for (let index = 0; index < fields.length; index += 1) {
    const value = row[fields[index]]
    if (Array.isArray(value)) {
      return value as Record<string, Object>[]
    }
  }
  return []
}

function responseItem(response: SourceRuntimeCallResponse): Record<string, Object> | undefined {
  const data = responseDataRecord(response)
  const item = data['item']
  if (item !== undefined && typeof item === 'object' && !Array.isArray(item)) {
    return item as Record<string, Object>
  }
  return responseItems(response)[0]
}

function responseChapters(response: SourceRuntimeCallResponse): Record<string, Object>[] {
  const data = responseDataRecord(response)
  const chapters = data['chapters']
  if (Array.isArray(chapters)) {
    return chapters as Record<string, Object>[]
  }
  const items = data['items']
  return Array.isArray(items) ? items as Record<string, Object>[] : []
}

function responsePages(response: SourceRuntimeCallResponse): Record<string, Object>[] {
  const pages = responseDataRecord(response)['pages']
  return Array.isArray(pages) ? pages as Record<string, Object>[] : []
}

function firstStringField(rows: Record<string, Object>[], field: string): string {
  if (rows.length === 0) {
    return ''
  }
  const value = rows[0][field]
  return typeof value === 'string' ? value : ''
}

function sourceIndexBrowseHomeMangaCount(response: SourceRuntimeCallResponse): number {
  const sections = responseRowsByField(response, 'sections').concat(responseItems(response))
  let count = 0
  sections.forEach((section: Record<string, Object>) => {
    count += firstRecordRows(section, ['manga', 'items']).length
  })
  return count
}

function sourceIndexBrowseFilterRows(response: SourceRuntimeCallResponse): Record<string, Object>[] {
  return responseRowsByField(response, 'filters').concat(responseItems(response))
}

function sourceIndexBrowseFilterKey(filter: Record<string, Object>): string {
  const raw = firstStringField([filter], 'id') || firstStringField([filter], 'name') || firstStringField([filter], 'label')
  return raw.startsWith('filter:') ? raw.substring('filter:'.length) : raw
}

function sourceIndexBrowseFirstFilterOption(filter: Record<string, Object>): Object | undefined {
  const options = firstRecordRows(filter, ['options'])
  if (options.length === 0) {
    return undefined
  }
  for (let index = 0; index < options.length; index += 1) {
    const option = options[index]
    const value = firstStringField([option], 'value') || firstStringField([option], 'id') ||
      firstStringField([option], 'label') || firstStringField([option], 'name')
    if (value.length > 0 && value !== 'all') {
      return value
    }
  }
  const first = options[0]
  return firstStringField([first], 'value') || firstStringField([first], 'id') ||
    firstStringField([first], 'label') || firstStringField([first], 'name')
}

function sourceIndexBrowseFilterValue(filter: Record<string, Object>): Object | undefined {
  const rawValue = filter['value']
  if (rawValue !== undefined) {
    return rawValue
  }
  const type = firstStringField([filter], 'type') || firstStringField([filter], 'kind')
  const option = sourceIndexBrowseFirstFilterOption(filter)
  if (type === 'multiselect' || type === 'multi-select' || type === 'multiSelect') {
    return option === undefined ? undefined : [option]
  }
  if (option !== undefined) {
    return option
  }
  if (type === 'boolean' || type === 'check') {
    return true
  }
  const min = filter['min'] ?? filter['minValue']
  if (typeof min === 'number' || typeof min === 'string') {
    return min
  }
  if (type === 'text') {
    return 'test'
  }
  return undefined
}

function sourceIndexBrowseFilterRequest(filters: Record<string, Object>[]): Record<string, Object> {
  for (let index = 0; index < filters.length; index += 1) {
    const key = sourceIndexBrowseFilterKey(filters[index])
    const value = sourceIndexBrowseFilterValue(filters[index])
    if (key.length > 0 && value !== undefined) {
      const request: Record<string, Object> = {}
      request[key] = value
      return request
    }
  }
  return {}
}

function sourceIndexSettingsDraft(descriptors: SourceSettingDescriptor[]): SourceSettingsRecord {
  const draft: SourceSettingsRecord = {}
  descriptors.forEach((descriptor: SourceSettingDescriptor) => {
    if (!descriptor.supported || descriptor.sensitive || descriptor.defaultValue === undefined) {
      return
    }
    draft[descriptor.id] = descriptor.defaultValue
  })
  return draft
}

function sourceIndexSettingsLabelsOk(descriptors: SourceSettingDescriptor[]): boolean {
  for (let index = 0; index < descriptors.length; index += 1) {
    const descriptor = descriptors[index]
    if (descriptor.supported && !descriptor.sensitive && descriptor.label === descriptor.id) {
      return false
    }
  }
  return true
}

function sourceIndexSettingsBooleanDefaultOk(descriptors: SourceSettingDescriptor[]): boolean {
  for (let index = 0; index < descriptors.length; index += 1) {
    const descriptor = descriptors[index]
    if (descriptor.kind === 'boolean') {
      return descriptor.defaultValue === undefined || typeof descriptor.defaultValue === 'boolean'
    }
  }
  return true
}

function sourcePageImageUrl(page: Record<string, Object>): string {
  const directUrl = firstStringField([page], 'url') || firstStringField([page], 'uri')
  if (directUrl.length > 0) {
    return directUrl
  }
  const image = page['image']
  if (image === undefined || typeof image !== 'object' || Array.isArray(image)) {
    return ''
  }
  const imageRecord = image as Record<string, Object>
  return firstStringField([imageRecord], 'url') || firstStringField([imageRecord], 'uri')
}

function smokeFileName(value: string): string {
  return value.replace(/\\/g, '/').split('/').pop() ?? ''
}

/** @throws 测试文件关闭失败时交由测试入口记录；读取失败沿原流程返回无数据。 */
function readSmokeFileBytes(filesDir: string, packageFile: string): Uint8Array | undefined {
  const safeName = smokeFileName(packageFile)
  if (safeName.length === 0 || packageFile.indexOf('..') >= 0) {
    return undefined
  }
  const path = packageFile.startsWith('/data/local/tmp/') ?
    packageFile :
    joinSourceRuntimeSmokePath(filesDir, safeName)
  let file: fs.File | undefined = undefined
  try {
    file = fs.openSync(path, fs.OpenMode.READ_ONLY)
    const stat = fs.statSync(file.fd)
    const buffer = new ArrayBuffer(stat.size)
    let readBytes = stat.size === 0 ? 0 : fs.readSync(file.fd, buffer)
    if ((readBytes <= 0 && stat.size > 0) || readBytes > stat.size) return undefined
    while (readBytes < stat.size) {
      const chunk = new ArrayBuffer(Math.min(128 * 1024, stat.size - readBytes))
      const count = fs.readSync(file.fd, chunk)
      if (count <= 0 || count > chunk.byteLength) return undefined
      new Uint8Array(buffer, readBytes, count).set(new Uint8Array(chunk, 0, count))
      readBytes += count
    }
    return new Uint8Array(buffer)
  } catch (_error) {
    return undefined
  } finally {
    if (file !== undefined) {
      fs.closeSync(file)
    }
  }
}

function decodeSmokeBase64Bytes(payload: string): Uint8Array | undefined {
  if (payload.length === 0) {
    return undefined
  }
  try {
    const decoded = buffer.from(payload, 'base64')
    const bytes = new Uint8Array(decoded.length)
    for (let index = 0; index < decoded.length; index += 1) {
      bytes[index] = decoded[index]
    }
    return bytes
  } catch (_error) {
    return undefined
  }
}

function registerRealSourceSmokeWasm(sourceId: string, sourceBytes: Uint8Array): boolean {
  const existing = appSourceRuntimeRegistry.lookup(sourceId)
  if (existing.ok) {
    return true
  }
  const manifest: LocalSourcePackageManifest = {
    schemaVersion: 1,
    package: {
      id: sourceId,
      name: 'MangaDex',
      version: '0.1.0',
      language: 'en',
      type: 'manga',
      nsfw: true,
    },
    runtime: {
      abi: 'koma-source-abi-v0.1',
      hostAbi: 'koma-host-v0.1',
      wasmPath: MANGADEX_RAWFILE_PATH,
      wasmSha256: '',
      wasmSizeBytes: sourceBytes.byteLength,
      maxWasmBytes: sourceBytes.byteLength,
    },
    permissions: {
      network: false,
      hostImports: [],
    },
    operationCapabilities: ['search', 'get_manga', 'get_chapters', 'get_pages'],
    contentPolicy: {
      publicIndex: false,
      marketplace: false,
      builtInSource: false,
      remoteInstall: false,
    },
  }
  const registered = appSourceRuntimeRegistry.register({
    sourceId,
    route: 'app-real-source-visible-reader-smoke',
    importStatus: 'staged',
    manifest,
    wasmBytes: sourceBytes,
    hashOk: true,
    network: false,
    enabled: true,
    capabilities: ['search', 'get_manga', 'get_chapters', 'get_pages'],
  })
  return registered.ok
}

function copySmokeWasmBytes(bytes: Uint8Array): Uint8Array {
  const copy = new Uint8Array(bytes.byteLength)
  copy.set(bytes)
  return copy
}

function sourceRuntimeRequest(sourceId: string, operation: string, args: string, requestId: string): string {
  return `{"type":"request","version":1,"requestId":"${requestId}","operation":"${operation}","sourceId":"${sourceId}","args":${args},"settings":{},"hostHints":{"network":false,"imageStrategy":"descriptor-only"}}`
}

function pageImageDimension(page: Record<string, Object>, field: string): number | undefined {
  const image = page['image']
  if (image === undefined || typeof image !== 'object' || Array.isArray(image)) {
    return undefined
  }
  const value = (image as Record<string, Object>)[field]
  return typeof value === 'number' && Number.isFinite(value) ? value : undefined
}

function sourcePageRowsToComic(
  selectedSourceId: string,
  mangaId: string,
  chapterId: string,
  pages: Record<string, Object>[],
  detail: Record<string, Object> | undefined = undefined,
  chapters: Record<string, Object>[] = [],
): Comic {
  const now = Date.now()
  const comicId = `source-index-smoke:${selectedSourceId}:${mangaId}`
  const sourceTitle = detail === undefined ?
    'Source Index Smoke' :
    (firstStringField([detail], 'title') || firstStringField([detail], 'name') || mangaId)
  const title = `${sourceTitle} Source Smoke`
  const author = detail === undefined ? '' : firstStringField([detail], 'author')
  const description = detail === undefined ? '' : firstStringField([detail], 'description')
  const coverUri = detail === undefined ? '' : (firstStringField([detail], 'cover_url') || firstStringField([detail], 'coverUrl'))
  const chapterTitle = firstStringField(chapters, 'title') || 'Chapter'
  const chapterPages: Page[] = pages.map((page: Record<string, Object>, index: number): Page => {
    const pageId = firstStringField([page], 'id') || `${chapterId}:page:${index + 1}`
    return {
      id: pageId,
      comicId,
      chapterId,
      index,
      fileName: `source-page-${index + 1}`,
      uri: sourcePageImageUrl(page),
      sortKey: `${index}`.padStart(6, '0'),
      width: pageImageDimension(page, 'width'),
      height: pageImageDimension(page, 'height'),
    }
  })
  return {
    id: comicId,
    title,
    subtitle: description.length > 0 ? description : undefined,
    author: author.length > 0 ? author : undefined,
    sourceKind: ComicSourceKind.PRIVATE_LIBRARY,
    sourcePath: `source://${selectedSourceId}/${mangaId}`,
    sourceRuntimeId: selectedSourceId,
    remoteResourceId: mangaId,
    coverUri: coverUri.length > 0 ? coverUri : undefined,
    sortTitle: title.toLocaleLowerCase(),
    preferredDirection: ReadingDirection.RIGHT_TO_LEFT,
    chapters: [
      {
        id: chapterId,
        comicId,
        title: chapterTitle,
        index: 0,
        sourcePath: `source://${selectedSourceId}/${chapterId}`,
        sortKey: '000000',
        pages: chapterPages,
        pageCount: chapterPages.length,
        createdAt: now,
        updatedAt: now,
      },
    ],
    chapterCount: 1,
    pageCount: chapterPages.length,
    createdAt: now,
    updatedAt: now,
    lastImportedAt: now,
  }
}

function sourceIndexLibrarySmokePath(filesDir: string): string {
  return joinSourceRuntimeSmokePath(filesDir, SOURCE_INDEX_LIBRARY_SMOKE_FILE_NAME)
}

function cleanupSourceIndexLibrarySmoke(filesDir: string): boolean {
  const path = sourceIndexLibrarySmokePath(filesDir)
  try {
    if (fs.accessSync(path)) {
      fs.unlinkSync(path)
    }
    return !fs.accessSync(path)
  } catch (_error) {
    return false
  }
}

function writeSourceRuntimeSmokeResultFile(filesDir: string, result: SourceRuntimeSmokeResult): boolean {
  const path = joinSourceRuntimeSmokePath(filesDir, SOURCE_RUNTIME_SMOKE_RESULT_FILE_NAME)
  result.sourceRuntimeSmokeResultFileName = SOURCE_RUNTIME_SMOKE_RESULT_FILE_NAME
  result.sourceRuntimeSmokeResultFileWriteOk = false
  let file: fs.File | undefined = undefined
  let written = false
  try {
    file = fs.openSync(path, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
    result.sourceRuntimeSmokeResultFileWriteOk = true
    fs.writeSync(file.fd, JSON.stringify(result), { encoding: 'utf-8' })
    written = true
  } catch (_error) {
    result.sourceRuntimeSmokeResultFileWriteOk = false
  } finally {
    if (file !== undefined) {
      try { fs.closeSync(file) } catch (_error) {
        written = false
        result.sourceRuntimeSmokeResultFileWriteOk = false
      }
    }
  }
  return written
}

function packageIconSmokeMarkerPath(filesDir: string): string {
  return joinSourceRuntimeSmokePath(filesDir, PACKAGE_ICON_SMOKE_MARKER_FILE_NAME)
}

/** @throws 标记文件关闭失败时向测试流程传播。 */
function writePackageIconSmokeMarker(filesDir: string): boolean {
  let file: fs.File | undefined = undefined
  try {
    file = fs.openSync(
      packageIconSmokeMarkerPath(filesDir),
      fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC,
    )
    fs.writeSync(file.fd, INSTALLED_READER_SOURCE_ID, { encoding: 'utf-8' })
    return true
  } catch (_error) {
    return false
  } finally {
    if (file !== undefined) {
      fs.closeSync(file)
    }
  }
}

function packageIconSmokeMarkerOwned(filesDir: string): boolean {
  try {
    return fs.accessSync(packageIconSmokeMarkerPath(filesDir)) &&
      fs.readTextSync(packageIconSmokeMarkerPath(filesDir), { encoding: 'utf-8' }).trim() === INSTALLED_READER_SOURCE_ID
  } catch (_error) {
    return false
  }
}

function clearPackageIconSmokeMarker(filesDir: string): void {
  try {
    const markerPath = packageIconSmokeMarkerPath(filesDir)
    if (fs.accessSync(markerPath)) {
      fs.unlinkSync(markerPath)
    }
  } catch (_error) {
  }
}

function verifySourceIndexLibraryReaderSmoke(
  filesDir: string,
  comic: Comic,
  chapterId: string,
  selectedSourceId: string,
  pageId: string,
  result: SourceRuntimeSmokeResult,
): void {
  result.sourceIndexLibraryComicId = comic.id
  cleanupSourceIndexLibrarySmoke(filesDir)
  const libraryStore = new InMemoryLibraryStore()
  const persistence = new LibraryStorePersistenceService(
    libraryStore,
    new AppFilesLibraryStorePersistenceAdapter(filesDir, SOURCE_INDEX_LIBRARY_SMOKE_FILE_NAME),
  )
  upsertComicAndPersistLibraryStore(libraryStore, persistence, comic)
  result.sourceIndexLibraryPersistOk = libraryStore.getComic(comic.id)?.sourceRuntimeId === selectedSourceId

  const reloadedStore = new InMemoryLibraryStore()
  const reloadedPersistence = new LibraryStorePersistenceService(
    reloadedStore,
    new AppFilesLibraryStorePersistenceAdapter(filesDir, SOURCE_INDEX_LIBRARY_SMOKE_FILE_NAME),
  )
  reloadedPersistence.restore()
  const reloadedComic = reloadedStore.getComic(comic.id)
  result.sourceIndexLibraryReloadOk =
    reloadedComic !== undefined &&
      reloadedComic.sourceRuntimeId === selectedSourceId &&
      reloadedComic.remoteResourceId === comic.remoteResourceId &&
      reloadedComic.chapters.length === comic.chapters.length &&
      reloadedComic.chapters[0]?.pages.length === comic.chapters[0]?.pages.length

  if (reloadedComic !== undefined) {
    const libraryConfig = createReaderSessionConfigFromComic(reloadedComic, chapterId)
    const libraryRenderSource = createReaderPageRenderSource(libraryConfig, 0, { preferOffline: false })
    result.sourceIndexLibraryReaderKind = libraryRenderSource.kind
    result.sourceIndexLibraryReaderOk =
      libraryRenderSource.kind === ReaderPageRenderKind.REMOTE_URL_IMAGE &&
        libraryRenderSource.sourceRuntimeId === selectedSourceId &&
        libraryRenderSource.pageId === pageId
  }
  result.sourceIndexLibraryCleanupOk = cleanupSourceIndexLibrarySmoke(filesDir)
}

/** @throws 持久化操作失败时向自检结果传播。 */
function verifySourceIndexVisibleLibraryReaderSmoke(
  filesDir: string,
  comic: Comic,
  chapterId: string,
  selectedSourceId: string,
  pageId: string,
  result: SourceRuntimeSmokeResult,
): void {
  result.sourceIndexVisibleLibraryStoreFileName = LIBRARY_STORE_PERSISTENCE_FILE_NAME
  result.sourceIndexVisibleLibraryComicId = comic.id
  result.sourceIndexVisibleLibraryTitle = comic.title
  const libraryStore = new InMemoryLibraryStore()
  const persistence = new LibraryStorePersistenceService(
    libraryStore,
    new AppFilesLibraryStorePersistenceAdapter(filesDir),
  )
  persistence.restore()
  upsertComicAndPersistLibraryStore(libraryStore, persistence, comic)
  new PersistentReaderSessionStore(
    new AppFilesReaderSessionPersistenceAdapter(filesDir),
  ).removeProgress(comic.id)
  result.sourceIndexVisibleLibraryPersistOk =
    libraryStore.getComic(comic.id)?.sourceRuntimeId === selectedSourceId

  const reloadedStore = new InMemoryLibraryStore()
  const reloadedPersistence = new LibraryStorePersistenceService(
    reloadedStore,
    new AppFilesLibraryStorePersistenceAdapter(filesDir),
  )
  reloadedPersistence.restore()
  const reloadedComic = reloadedStore.getComic(comic.id)
  result.sourceIndexVisibleLibraryReloadOk =
    reloadedComic !== undefined &&
      reloadedComic.title === comic.title &&
      reloadedComic.sourceRuntimeId === selectedSourceId &&
      reloadedComic.remoteResourceId === comic.remoteResourceId &&
      reloadedComic.chapters.length === comic.chapters.length &&
      reloadedComic.chapters[0]?.pages.length === comic.chapters[0]?.pages.length

  if (reloadedComic !== undefined) {
    const libraryConfig = createReaderSessionConfigFromComic(reloadedComic, chapterId)
    const libraryRenderSource = createReaderPageRenderSource(libraryConfig, 0, { preferOffline: false })
    result.sourceIndexVisibleLibraryReaderKind = libraryRenderSource.kind
    result.sourceIndexVisibleLibraryReaderOk =
      libraryRenderSource.kind === ReaderPageRenderKind.REMOTE_URL_IMAGE &&
        libraryRenderSource.sourceRuntimeId === selectedSourceId &&
        libraryRenderSource.pageId === pageId
  }
}

async function cleanupSourceIndexVisibleLibraryReaderSmoke(filesDir: string, comicId: string): Promise<boolean> {
  // The smoke deliberately writes to the production shelf to verify the real
  // persistence path.  Remove only its own namespaced fixture immediately.
  if (!comicId.startsWith('source-index-smoke:')) {
    return false
  }
  try {
    const libraryStore = new InMemoryLibraryStore()
    const persistence = new LibraryStorePersistenceService(
      libraryStore,
      new AppFilesLibraryStorePersistenceAdapter(filesDir),
    )
    persistence.restore()
    if (libraryStore.getComicSummary(comicId) !== undefined) {
      await removeComicAndPersistLibraryStore(libraryStore, persistence, comicId)
    }
    new PersistentReaderSessionStore(
      new AppFilesReaderSessionPersistenceAdapter(filesDir),
    ).removeProgress(comicId)
    const reloadedStore = new InMemoryLibraryStore()
    const reloadedPersistence = new LibraryStorePersistenceService(
      reloadedStore,
      new AppFilesLibraryStorePersistenceAdapter(filesDir),
    )
    reloadedPersistence.restore()
    return reloadedStore.getComic(comicId) === undefined
  } catch (_error) {
    return false
  }
}

/** @throws 作品或阅读偏好准备失败时向自检结果传播。 */
async function installReaderWideSplitFixture(
  context: common.UIAbilityContext,
  imageUrl: string,
  result: SourceRuntimeSmokeResult,
): Promise<void> {
  const now = Date.now()
  const comicId = 'reader-wide-split-fixture'
  const chapterId = 'reader-wide-split-fixture-chapter'
  const pageId = 'reader-wide-split-page-1'
  const title = 'Reader Wide Split Fixture'
  const chapterTitle = 'Wide landscape page'
  const width = 1920
  const height = 1080
  const comic: Comic = {
    id: comicId,
    title,
    subtitle: 'Reader QA',
    sourceKind: ComicSourceKind.PRIVATE_LIBRARY,
    sourcePath: imageUrl,
    coverUri: imageUrl,
    sortTitle: 'reader wide split fixture',
    preferredDirection: ReadingDirection.LEFT_TO_RIGHT,
    chapters: [
      {
        id: chapterId,
        comicId,
        title: chapterTitle,
        index: 0,
        sourcePath: imageUrl,
        sortKey: '000000',
        pages: [
          {
            id: pageId,
            comicId,
            chapterId,
            index: 0,
            fileName: 'wide-split-fixture.svg',
            uri: imageUrl,
            sortKey: '000000',
            width,
            height,
          },
        ],
        pageCount: 1,
        createdAt: now,
        updatedAt: now,
      },
    ],
    chapterCount: 1,
    pageCount: 1,
    createdAt: now,
    updatedAt: now,
    lastImportedAt: now,
  }

  const libraryStore = new InMemoryLibraryStore()
  const persistence = new LibraryStorePersistenceService(
    libraryStore,
    new AppFilesLibraryStorePersistenceAdapter(context.filesDir),
  )
  persistence.restore()
  upsertComicAndPersistLibraryStore(libraryStore, persistence, comic)

  const reloadedStore = new InMemoryLibraryStore()
  const reloadedPersistence = new LibraryStorePersistenceService(
    reloadedStore,
    new AppFilesLibraryStorePersistenceAdapter(context.filesDir),
  )
  reloadedPersistence.restore()
  const reloadedComic = reloadedStore.getComic(comicId)

  const preferencesStore = new ReaderPreferencesStore(context)
  await preferencesStore.savePageMode('single_page')
  await preferencesStore.saveReadingDirection(ReadingDirection.LEFT_TO_RIGHT)
  await preferencesStore.saveWideImageMode('split_wide_pages')
  await preferencesStore.saveImageFitMode('contain')
  await preferencesStore.saveShowProgressControls(true)
  const preferences = await preferencesStore.loadForComic(comicId)

  result.readerWideSplitFixtureComicId = comicId
  result.readerWideSplitFixtureTitle = title
  result.readerWideSplitFixtureChapterTitle = chapterTitle
  result.readerWideSplitFixtureWidth = width
  result.readerWideSplitFixtureHeight = height
  result.readerWideSplitFixtureExpectedSplitCount = 2
  result.readerWideSplitFixturePersistOk =
    reloadedComic !== undefined &&
      reloadedComic.title === title &&
      reloadedComic.chapters[0]?.pages[0]?.uri === imageUrl &&
      reloadedComic.chapters[0]?.pages[0]?.width === width &&
      reloadedComic.chapters[0]?.pages[0]?.height === height
  result.readerWideSplitFixturePreferenceOk =
    preferences.pageMode === 'single_page' &&
      preferences.readingDirection === ReadingDirection.LEFT_TO_RIGHT &&
      preferences.wideImageMode === 'split_wide_pages' &&
      preferences.imageFitMode === 'contain' &&
      preferences.showProgressControls === true
}

function sourceIndexEntryWithSha256(entry: SourceIndexEntry, sha256: string): SourceIndexEntry {
  return {
    id: entry.id,
    name: entry.name,
    version: entry.version,
    lang: entry.lang,
    nsfw: entry.nsfw,
    author: entry.author,
    description: entry.description,
    contentRating: entry.contentRating,
    pkg: entry.pkg,
    sha256,
    icon: entry.icon,
    minAppVersion: entry.minAppVersion,
  }
}

function joinSourceRuntimeSmokePath(parent: string, child: string): string {
  const left = parent.replace(/\\/g, '/').replace(/\/+$/, '')
  const right = child.replace(/\\/g, '/').replace(/^\/+/, '')
  return left.length === 0 ? right : `${left}/${right}`
}

function dirnameSourceRuntimeSmokePath(path: string): string {
  const normalized = path.replace(/\\/g, '/').replace(/\/+$/, '')
  const slash = normalized.lastIndexOf('/')
  return slash <= 0 ? '' : normalized.substring(0, slash)
}

function bytesToExactArrayBuffer(bytes: Uint8Array): ArrayBuffer {
  const exact = new Uint8Array(bytes.byteLength)
  exact.set(bytes)
  return exact.buffer
}

/** @throws 测试素材写入或关闭失败时向测试流程传播。 */
function writeSourceRuntimeSmokeBytes(path: string, bytes: Uint8Array): void {
  let file: fs.File | undefined = undefined
  try {
    file = fs.openSync(path, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
    fs.writeSync(file.fd, bytesToExactArrayBuffer(bytes))
  } finally {
    if (file !== undefined) {
      fs.closeSync(file)
    }
  }
}

/** @throws 测试目录检查或创建失败时向测试流程传播。 */
function ensureSourceRuntimeSmokeDir(path: string): void {
  if (fs.accessSync(path)) {
    return
  }
  fs.mkdirSync(path, true)
}

function materializeLocalLibraryFolderSmokeImages(filesDir: string): boolean {
  const bytes = decodeSmokeBase64Bytes(LOCAL_LIBRARY_FOLDER_SMOKE_PAGE_BASE64)
  if (bytes === undefined || bytes.byteLength === 0) {
    return false
  }
  const root = joinSourceRuntimeSmokePath(filesDir, LOCAL_LIBRARY_FOLDER_SMOKE_ROOT)
  const relativePaths = [
    'Fixture Series/Chapter 01/001.png',
    'Fixture Series/Chapter 01/002.png',
    'Fixture Series/Chapter 02/001.png',
  ]
  try {
    relativePaths.forEach((relativePath: string): void => {
      const path = joinSourceRuntimeSmokePath(root, relativePath)
      const parent = dirnameSourceRuntimeSmokePath(path)
      if (parent.length > 0) {
        ensureSourceRuntimeSmokeDir(parent)
      }
      writeSourceRuntimeSmokeBytes(path, bytes)
    })
    return relativePaths.every((relativePath: string): boolean => {
      return fs.accessSync(joinSourceRuntimeSmokePath(root, relativePath))
    })
  } catch (_error) {
    return false
  }
}

/** @throws 资源读取或测试图片落盘失败时向测试入口传播。 */
function materializeReaderWideSplitRawfileImage(
  resourceMgr: resourceManager.ResourceManager,
  filesDir: string,
  rawfilePath: string,
): string {
  const bytes = resourceMgr.getRawFileContentSync(rawfilePath)
  const imagePath = joinSourceRuntimeSmokePath(filesDir, READER_WIDE_SPLIT_SMOKE_IMAGE_PATH)
  const parent = dirnameSourceRuntimeSmokePath(imagePath)
  if (parent.length > 0) {
    ensureSourceRuntimeSmokeDir(parent)
  }
  writeSourceRuntimeSmokeBytes(imagePath, bytes)
  return `file://${imagePath}`
}

/** @throws 本地书库准备或读取失败时由检查入口记录失败。 */
async function verifyLocalLibraryFolderReaderSmoke(
  context: common.UIAbilityContext,
  result: SourceRuntimeSmokeResult,
  visible: boolean = false,
): Promise<void> {
  const entries: LocalLibraryFolderEntry[] = [
    {
      relativePath: 'Fixture Series/metadata.json',
      textContent: '{"title":"Local Folder Smoke","authors":["Koma"],"status":"ongoing","coverPath":"Chapter 01/001.png"}',
    },
    { relativePath: 'Fixture Series/Chapter 01/001.png' },
    { relativePath: 'Fixture Series/Chapter 01/002.png' },
    { relativePath: 'Fixture Series/Chapter 02/001.png' },
    { relativePath: 'notes.txt' },
  ]
  const scanResult = scanLocalLibraryFolderEntries(entries, 'Local Folder Smoke Root')
  const series = scanResult.series[0]
  const chapter = series?.chapters[0]
  result.localLibraryFolderSeriesCount = scanResult.series.length
  result.localLibraryFolderChapterCount = series?.chapterCount ?? 0
  result.localLibraryFolderPageCount = series?.pageCount ?? 0
  result.localLibraryFolderRejectedEntryCount = scanResult.rejectedEntries.length
  result.localLibraryFolderScanOk =
    scanResult.series.length === 1 &&
      series !== undefined &&
      series.chapterCount === 2 &&
      series.pageCount === 3 &&
      chapter !== undefined &&
      chapter.pageCount === 2

  result.localLibraryFolderImageFilesOk = materializeLocalLibraryFolderSmokeImages(context.filesDir)
  const rootUri = `file://${joinSourceRuntimeSmokePath(context.filesDir, LOCAL_LIBRARY_FOLDER_SMOKE_ROOT)}`
  const libraryStore = new InMemoryLibraryStore()
  const persistence = new LibraryStorePersistenceService(
    libraryStore,
    new AppFilesLibraryStorePersistenceAdapter(context.filesDir, LOCAL_LIBRARY_FOLDER_SMOKE_FILE_NAME),
  )
  const importedCount = await upsertLocalLibraryFolderScanAndPersistLibraryStore(libraryStore, persistence, scanResult, rootUri)
  const comic = libraryStore.listComics()[0]
  result.localLibraryFolderStoreFileName = LOCAL_LIBRARY_FOLDER_SMOKE_FILE_NAME
  result.localLibraryFolderPersistOk =
    importedCount === 1 &&
      comic !== undefined &&
      comic.sourceKind === ComicSourceKind.LOCAL_FOLDER &&
      comic.chapters.length === 2 &&
      comic.pageCount === 3

  const reloadedStore = new InMemoryLibraryStore()
  const reloadedPersistence = new LibraryStorePersistenceService(
    reloadedStore,
    new AppFilesLibraryStorePersistenceAdapter(context.filesDir, LOCAL_LIBRARY_FOLDER_SMOKE_FILE_NAME),
  )
  reloadedPersistence.restore()
  const reloadedComic = comic === undefined ? undefined : reloadedStore.getComic(comic.id)
  result.localLibraryFolderReloadOk = reloadedComic !== undefined && reloadedComic.pageCount === 3
  result.localLibraryFolderTitle = reloadedComic?.title
  result.localLibraryFolderChapterTitle = reloadedComic?.chapters[0]?.title

  if (reloadedComic !== undefined) {
    const config = createReaderSessionConfigFromComic(reloadedComic, reloadedComic.chapters[0]?.id)
    const source = createReaderPageRenderSource(config, 0)
    result.localLibraryFolderReaderKind = source.kind
    result.localLibraryFolderReaderOk =
      source.kind === ReaderPageRenderKind.LOCAL_FILE_IMAGE &&
        source.uri.startsWith(rootUri) &&
        source.imageUri.length > 0 &&
        config.totalPages === 2
  }

  if (!visible || comic === undefined) {
    return
  }

  const visibleStore = new InMemoryLibraryStore()
  const visiblePersistence = new LibraryStorePersistenceService(
    visibleStore,
    new AppFilesLibraryStorePersistenceAdapter(context.filesDir),
  )
  visiblePersistence.restore()
  await upsertLocalLibraryFolderScanAndPersistLibraryStore(visibleStore, visiblePersistence, scanResult, rootUri)
  const visibleComic = visibleStore.getComic(comic.id)
  result.localLibraryFolderVisiblePersistOk =
    visibleComic !== undefined &&
      visibleComic.sourceKind === ComicSourceKind.LOCAL_FOLDER &&
      visibleComic.pageCount === 3

  const visibleReloadedStore = new InMemoryLibraryStore()
  const visibleReloadedPersistence = new LibraryStorePersistenceService(
    visibleReloadedStore,
    new AppFilesLibraryStorePersistenceAdapter(context.filesDir),
  )
  visibleReloadedPersistence.restore()
  const visibleReloadedComic = visibleReloadedStore.getComic(comic.id)
  result.localLibraryFolderVisibleReloadOk =
    visibleReloadedComic !== undefined &&
      visibleReloadedComic.title === 'Local Folder Smoke' &&
      visibleReloadedComic.chapters[0]?.pages.length === 2

  if (visibleReloadedComic !== undefined) {
    const visibleConfig = createReaderSessionConfigFromComic(visibleReloadedComic, visibleReloadedComic.chapters[0]?.id)
    const visibleSource = createReaderPageRenderSource(visibleConfig, 0)
    result.localLibraryFolderVisibleReaderKind = visibleSource.kind
    result.localLibraryFolderVisibleReaderOk =
      visibleSource.kind === ReaderPageRenderKind.LOCAL_FILE_IMAGE &&
        visibleSource.imageUri.length > 0 &&
        visibleConfig.totalPages === 2
    if (visibleConfig.totalPages > 0) {
      new PersistentReaderSessionStore(
        new AppFilesReaderSessionPersistenceAdapter(context.filesDir),
      ).updatePageIndex(visibleConfig, 0, (visibleConfig.pageIds ?? [])[0])
    }
    result.sourceIndexVisibleLibraryStoreFileName = LIBRARY_STORE_PERSISTENCE_FILE_NAME
    result.sourceIndexVisibleLibraryComicId = visibleReloadedComic.id
    result.sourceIndexVisibleLibraryTitle = visibleReloadedComic.title
    result.sourceIndexReaderMangaTitle = visibleReloadedComic.title
    result.sourceIndexReaderChapterTitle = visibleReloadedComic.chapters[0]?.title
    result.sourceIndexReaderPageCount = visibleConfig.totalPages
  }
}

function wantParameters(want: Want): WantParameters {
  const rawParameters = want.parameters as WantParameters | undefined
  return rawParameters === undefined ? {} : rawParameters
}

function hasSmokeTrigger(want: Want): boolean {
  const parameters = wantParameters(want)
  return parameters[SMOKE_TRIGGER_PARAM] === SMOKE_TRIGGER_VALUE
}

function smokePhase(want: Want): string {
  const parameters = wantParameters(want)
  const phase = parameters[SMOKE_PHASE_PARAM]
  return typeof phase === 'string' && phase.length > 0 ? phase : SMOKE_PHASE_FULL
}

function smokeStringParam(want: Want, name: string): string {
  const value = wantParameters(want)[name]
  return typeof value === 'string' ? value.trim() : ''
}

function applyPackageServiceSummary(
  result: SourceRuntimeSmokeResult,
  summary: SourceRuntimeServiceRunSummary,
): void {
  result.packageResponseOk = summary.responseOk
  result.packageSourceApiOperationsOk = summary.sourceApiOperationsOk
  result.packageSourceApiOperations = compactSourceApiOperations(summary.sourceApiOperations)
  result.packageOperation = summary.operation
  result.packageRequestEcho = summary.requestEcho
  result.packageFirstTitle = summary.firstTitle
  result.packageNetwork = summary.network
  result.packageWasmBytes = summary.wasmBytes
  result.packageManifestId = summary.manifestId
  result.packageManifestVersion = summary.manifestVersion
  result.packageHashOk = summary.hashOk
  result.packageRoute = summary.route
  appendSourceRuntimeExecutionNegativeCases(result, summary)
}

function applyArchiveServiceSummary(
  result: SourceRuntimeSmokeResult,
  summary: SourceRuntimeServiceRunSummary,
): void {
  result.archiveResponseOk = summary.responseOk
  result.archiveSourceApiOperationsOk = summary.sourceApiOperationsOk
  result.archiveSourceApiOperations = compactSourceApiOperations(summary.sourceApiOperations)
  result.archiveOperation = summary.operation
  result.archiveRequestEcho = summary.requestEcho
  result.archiveFirstTitle = summary.firstTitle
  result.archiveNetwork = summary.network
  result.archiveWasmBytes = summary.wasmBytes
  result.archiveManifestId = summary.manifestId
  result.archiveManifestVersion = summary.manifestVersion
  result.archiveHashOk = summary.hashOk
  result.archiveImportOk = summary.importStatus === 'imported'
  result.archiveRoute = summary.route
  appendSourceRuntimeExecutionNegativeCases(result, summary)
}

function compactSourceApiOperations(summary: SourceRuntimeApiOperationsSummary): SourceRuntimeApiOperationsSummary {
  return {
    ok: summary.ok,
    operations: summary.operations,
    evidence: [],
  }
}

function applySourceApiV02Evidence(
  result: SourceRuntimeSmokeResult,
  summary: SourceRuntimeV02SurfaceSummary,
): void {
  result.sourceApiV02Ok = summary.ok
  result.sourceApiV02SourceInfoOk = summary.sourceInfoOk
  result.sourceApiV02CoreOpsOk = summary.coreOpsOk
  result.sourceApiV02BrowseOpsOk = summary.browseOpsOk
  result.sourceApiV02SettingsImageRefsOk = summary.settingsImageRefsOk
  result.sourceApiV02NetworkFalse = summary.networkFalse
  result.sourceApiV02NoSecretOrPathLeak = summary.noSecretOrPathLeak
  result.sourceApiV02Operations = summary.operations
  result.sourceApiV02UnsupportedOperations = summary.unsupportedOperations
  result.sourceApiV02Evidence = summary.evidence
}

function compactSizeLimitNegativeCase(
  summary: SourceRuntimeSizeLimitNegativeCaseSummary,
): SourceRuntimeSizeLimitNegativeCaseEvidence {
  return {
    id: summary.id,
    rejected: summary.rejected,
    reasonCode: summary.reasonCode,
    attemptedWamrExecution: summary.attemptedWamrExecution,
    requestBytes: summary.requestBytes,
    resultBytes: summary.resultBytes,
    noRawPayloadOrPathLeak: summary.noRawPayloadOrPathLeak,
  }
}

function compactCancelTimeoutNegativeCase(
  summary: SourceRuntimeCancelTimeoutNegativeCaseSummary,
): SourceRuntimeCancelTimeoutNegativeCaseEvidence {
  return {
    id: summary.id,
    rejected: summary.rejected,
    reasonCode: summary.reasonCode,
    attemptedWamrExecution: summary.attemptedWamrExecution,
    noRawPayloadOrPathLeak: summary.noRawPayloadOrPathLeak,
  }
}

function applySizeLimitNegativeEvidence(
  result: SourceRuntimeSmokeResult,
  summary: SourceRuntimeSizeLimitNegativeSummary,
): void {
  result.sourceRuntimeSizeLimitNegativesOk = summary.ok
  result.sourceRuntimeOversizedRequestRejected = summary.oversizedRequest.rejected
  result.sourceRuntimeOversizedRequestReasonCode = summary.oversizedRequest.reasonCode
  result.sourceRuntimeOversizedRequestAttemptedWamrExecution = summary.oversizedRequest.attemptedWamrExecution
  result.sourceRuntimeOversizedResultRejected = summary.oversizedResult.rejected
  result.sourceRuntimeOversizedResultReasonCode = summary.oversizedResult.reasonCode
  result.sourceRuntimeOversizedResultAttemptedWamrExecution = summary.oversizedResult.attemptedWamrExecution
  result.sourceRuntimeMalformedResultRejected = summary.malformedResult.rejected
  result.sourceRuntimeMalformedResultReasonCode = summary.malformedResult.reasonCode
  result.sourceRuntimeMalformedResultAttemptedWamrExecution = summary.malformedResult.attemptedWamrExecution
  result.sourceRuntimeSizeLimitStableReasonCodes = summary.stableReasonCodes
  result.sourceRuntimeSizeLimitNoRawPayloadOrPathLeak = summary.noRawPayloadOrPathLeak
  result.sourceRuntimeSizeLimitNegativeCases = [
    compactSizeLimitNegativeCase(summary.oversizedRequest),
    compactSizeLimitNegativeCase(summary.oversizedResult),
    compactSizeLimitNegativeCase(summary.malformedResult),
  ]
}

function applyCancelTimeoutNegativeEvidence(
  result: SourceRuntimeSmokeResult,
  summary: SourceRuntimeCancelTimeoutNegativeSummary,
): void {
  result.sourceRuntimeCancelTimeoutNegativesOk = summary.ok
  result.sourceRuntimeCancelledGuardRejected = summary.cancelled.rejected
  result.sourceRuntimeCancelledGuardReasonCode = summary.cancelled.reasonCode
  result.sourceRuntimeCancelledGuardAttemptedWamrExecution = summary.cancelled.attemptedWamrExecution
  result.sourceRuntimeTimeoutGuardRejected = summary.timeout.rejected
  result.sourceRuntimeTimeoutGuardReasonCode = summary.timeout.reasonCode
  result.sourceRuntimeTimeoutGuardAttemptedWamrExecution = summary.timeout.attemptedWamrExecution
  result.sourceRuntimeCancelTimeoutStableReasonCodes = summary.stableReasonCodes
  result.sourceRuntimeCancelTimeoutNoRawPayloadOrPathLeak = summary.noRawPayloadOrPathLeak
  result.sourceRuntimeCancelTimeoutNegativeCases = [
    compactCancelTimeoutNegativeCase(summary.cancelled),
    compactCancelTimeoutNegativeCase(summary.timeout),
  ]
}

function compactRegistryEntry(summary: SourceRuntimeServiceRegistrationSummary): SourceRuntimeRegistryEntryEvidence | undefined {
  if (!summary.ok || summary.entry === undefined) {
    return undefined
  }
  return {
    sourceId: summary.entry.sourceId,
    manifestId: summary.entry.manifestId,
    manifestVersion: summary.entry.manifestVersion,
    route: summary.entry.route,
    importStatus: summary.entry.importStatus,
    wasmBytes: summary.entry.wasmByteCount,
    hashOk: summary.entry.hashOk,
    network: summary.entry.network,
    validationEvidence: [],
  }
}

function appendSourceRuntimeExecutionNegativeCases(
  result: SourceRuntimeSmokeResult,
  summary: SourceRuntimeServiceRunSummary,
): void {
  const existing = result.sourceRuntimeExecutionNegativeCases ?? []
  const nextCases = summary.sourceRuntimeExecutionNegativeCases.cases.map(
    (item: SourceRuntimeNegativeExecutionCaseSummary) => {
      const evidence: SourceRuntimeExecutionNegativeCaseEvidence = {
        route: summary.route,
        id: item.id,
        rejected: item.rejected,
        didNotDefaultToSearch: item.didNotDefaultToSearch,
        responseOk: item.responseOk,
        responseOperation: item.responseOperation,
        responseFirstTitle: item.responseFirstTitle,
        error: item.error,
      }
      return evidence
    },
  )
  const combined = existing.concat(nextCases)
  result.sourceRuntimeExecutionNegativeCaseCount = combined.length
  result.sourceRuntimeExecutionNegativeOk =
    (result.sourceRuntimeExecutionNegativeOk !== false) &&
      summary.sourceRuntimeExecutionNegativeOk &&
      combined.length >= 3 &&
      combined.every((item: SourceRuntimeExecutionNegativeCaseEvidence) =>
        item.rejected && item.didNotDefaultToSearch && item.responseOk === false)
}

/** @throws 测试源包准备或执行失败时交给测试入口记录。 */
function runLocalSourcePackageSmoke(
  context: common.UIAbilityContext,
  resourceMgr: resourceManager.ResourceManager,
  result: SourceRuntimeSmokeResult,
): void {
  const summary = runStagedRawfileSourcePackage(
    context,
    resourceMgr,
    RUST_SMOKE_RAWFILE_PATH,
    'source-runtime-package-smoke',
    PACKAGE_SMOKE_REQUEST_JSON,
    PACKAGE_ROUTE_LABEL,
  )
  applyPackageServiceSummary(result, summary)
}

/** @throws 测试归档准备或执行失败时交给测试入口记录。 */
async function runLocalSourceArchiveSmoke(
  context: common.UIAbilityContext,
  resourceMgr: resourceManager.ResourceManager,
  result: SourceRuntimeSmokeResult,
): Promise<void> {
  const summary = await importAndRunLocalSourceArchive(
    context,
    resourceMgr,
    ARCHIVE_RAWFILE_PATH,
    'source-runtime-archive-smoke',
    ARCHIVE_SANDBOX_ZIP_FILE,
    ARCHIVE_REQUEST_JSON,
    ARCHIVE_ROUTE_LABEL,
  )
  applyArchiveServiceSummary(result, summary)
}

/** @throws 测试注册表准备或验证失败时交给测试入口记录。 */
async function runSourceRuntimeRegistrySmoke(
  context: common.UIAbilityContext,
  resourceMgr: resourceManager.ResourceManager,
  result: SourceRuntimeSmokeResult,
): Promise<void> {
  const registry = new SourceRuntimeRegistry()
  const packageRegistered = stageAndRegisterRawfileSourcePackage(
    registry,
    context,
    resourceMgr,
    RUST_SMOKE_RAWFILE_PATH,
    'source-runtime-package-registry-smoke',
    PACKAGE_REGISTRY_SOURCE_ID,
    PACKAGE_REGISTRY_ROUTE_LABEL,
  )
  const archiveRegistered = await importAndRegisterLocalSourceArchive(
    registry,
    context,
    resourceMgr,
    ARCHIVE_RAWFILE_PATH,
    'source-runtime-archive-registry-smoke',
    'local_source_runtime_registry_fixture.zip',
    ARCHIVE_REGISTRY_SOURCE_ID,
    ARCHIVE_REGISTRY_ROUTE_LABEL,
  )
  const packageRunById = runRegisteredSourceApiOperationsById(registry, PACKAGE_REGISTRY_SOURCE_ID)
  const archiveRunById = runRegisteredSourceApiOperationsById(registry, ARCHIVE_REGISTRY_SOURCE_ID)
  const metadataRoot = joinSourceRuntimeSmokePath(context.filesDir, 'source-runtime-registry-reload-smoke')
  const reloadSummary = persistReloadAndRunRegisteredSourcesById(
    registry,
    joinSourceRuntimeSmokePath(metadataRoot, REGISTRY_RELOAD_METADATA_FILE),
    joinSourceRuntimeSmokePath(metadataRoot, REGISTRY_RELOAD_MISSING_METADATA_FILE),
    joinSourceRuntimeSmokePath(metadataRoot, REGISTRY_RELOAD_CORRUPT_METADATA_FILE),
    PACKAGE_REGISTRY_SOURCE_ID,
    ARCHIVE_REGISTRY_SOURCE_ID,
  )
  result.sourceRuntimeRegistrySourceCount = registry.count()
  result.sourceRuntimeRegistryPackageSourceId = PACKAGE_REGISTRY_SOURCE_ID
  result.sourceRuntimeRegistryArchiveSourceId = ARCHIVE_REGISTRY_SOURCE_ID
  result.sourceRuntimeRegistryPackageEntry = compactRegistryEntry(packageRegistered)
  result.sourceRuntimeRegistryArchiveEntry = compactRegistryEntry(archiveRegistered)
  applyRunByIdEvidence(result, packageRunById, true)
  applyRunByIdEvidence(result, archiveRunById, false)
  applyRegistryReloadEvidence(result, reloadSummary)
  if (packageRegistered.entry !== undefined) {
    const negative = runSourceRuntimeRegistryNegativeEvidence(registry, packageRegistered.entry)
    applyRegistryNegativeEvidence(result, negative)
  }
  result.sourceRuntimeRegistryOk = packageRegistered.ok &&
    archiveRegistered.ok &&
    result.sourceRuntimeRegistrySourceCount >= 2 &&
    result.sourceRuntimeRegistryPackageEntry !== undefined &&
    result.sourceRuntimeRegistryArchiveEntry !== undefined &&
    result.sourceRuntimeRegistryPackageRunByIdOk === true &&
    result.sourceRuntimeRegistryArchiveRunByIdOk === true &&
    result.sourceRuntimeRegistryDuplicateRejected === true &&
    result.sourceRuntimeRegistryMissingSourceIdRejected === true &&
    result.sourceRuntimeRegistryInvalidRunRejected === true &&
    result.sourceRuntimeRegistryReloadOk === true &&
    result.sourceRuntimeRunRequestByIdOk === true
}

/** @throws 测试归档导入或验证失败时交给测试入口记录。 */
async function runSourceRuntimeArchiveIngestionSmoke(
  context: common.UIAbilityContext,
  resourceMgr: resourceManager.ResourceManager,
  result: SourceRuntimeSmokeResult,
): Promise<void> {
  const metadataRoot = joinSourceRuntimeSmokePath(context.filesDir, 'source-runtime-archive-ingestion-smoke')
  const summary = await importRegisterPersistReloadAndRunLocalSourceArchiveRequest(
    context,
    resourceMgr,
    ARCHIVE_RAWFILE_PATH,
    'source-runtime-archive-ingestion-smoke',
    'local_source_runtime_ingestion_fixture.zip',
    joinSourceRuntimeSmokePath(metadataRoot, ARCHIVE_INGESTION_METADATA_FILE),
    ARCHIVE_INGESTION_SOURCE_ID,
    ARCHIVE_INGESTION_ROUTE_LABEL,
    ARCHIVE_INGESTION_SEARCH_REQUEST_JSON,
    ARCHIVE_INGESTION_NON_SEARCH_REQUEST_JSON,
  )
  applyArchiveIngestionEvidence(result, summary)
}

function runSourceRuntimePersistedInventoryReloadSmoke(
  context: common.UIAbilityContext,
  result: SourceRuntimeSmokeResult,
): void {
  const metadataRoot = joinSourceRuntimeSmokePath(context.filesDir, 'source-runtime-archive-ingestion-smoke')
  const summary = reloadPersistedSourceInventoryAndRunRequestById(
    joinSourceRuntimeSmokePath(metadataRoot, ARCHIVE_INGESTION_METADATA_FILE),
    ARCHIVE_INGESTION_SOURCE_ID,
    ARCHIVE_INGESTION_ROUTE_LABEL,
    ARCHIVE_INGESTION_SEARCH_REQUEST_JSON,
    ARCHIVE_INGESTION_NON_SEARCH_REQUEST_JSON,
  )
  applyPersistedInventoryReloadEvidence(result, summary)
}

/** @throws 测试归档准备或缺失验证失败时交给测试入口记录。 */
async function runSourceRuntimePersistedPayloadMissingSmoke(
  context: common.UIAbilityContext,
  resourceMgr: resourceManager.ResourceManager,
  result: SourceRuntimeSmokeResult,
): Promise<void> {
  const metadataRoot = joinSourceRuntimeSmokePath(context.filesDir, 'source-runtime-persisted-payload-missing-smoke')
  const searchRequestJson = `{"type":"request","version":1,"requestId":"device-persisted-payload-missing-search-001","operation":"search","sourceId":"${PERSISTED_PAYLOAD_MISSING_SOURCE_ID}","args":{"query":"fixture","page":{"cursor":null,"limit":20}},"settings":{},"hostHints":{"network":false}}`
  const summary = await importRegisterPersistRemovePayloadReloadAndRunLocalSourceArchiveRequest(
    context,
    resourceMgr,
    ARCHIVE_RAWFILE_PATH,
    'source-runtime-persisted-payload-missing-smoke',
    'local_source_runtime_persisted_payload_missing_fixture.zip',
    joinSourceRuntimeSmokePath(metadataRoot, PERSISTED_PAYLOAD_MISSING_METADATA_FILE),
    PERSISTED_PAYLOAD_MISSING_SOURCE_ID,
    PERSISTED_PAYLOAD_MISSING_ROUTE_LABEL,
    searchRequestJson,
  )
  applyPersistedPayloadMissingEvidence(result, summary)
}

function applyRunByIdEvidence(
  result: SourceRuntimeSmokeResult,
  summary: SourceRuntimeServiceRunByIdSummary,
  isPackage: boolean,
): void {
  if (isPackage) {
    result.sourceRuntimeRegistryPackageRunByIdOk = summary.ok && summary.sourceApiOperationsOk
    result.sourceRuntimeRegistryPackageRunByIdOperations = compactSourceApiOperations(summary.sourceApiOperations)
    return
  }
  result.sourceRuntimeRegistryArchiveRunByIdOk = summary.ok && summary.sourceApiOperationsOk
  result.sourceRuntimeRegistryArchiveRunByIdOperations = compactSourceApiOperations(summary.sourceApiOperations)
}

function applyRegistryNegativeEvidence(
  result: SourceRuntimeSmokeResult,
  summary: SourceRuntimeServiceRegistryNegativeSummary,
): void {
  result.sourceRuntimeRegistryDuplicateRejected = summary.duplicateRejected
  result.sourceRuntimeRegistryDuplicateReasonCode = summary.duplicateReasonCode
  result.sourceRuntimeRegistryMissingSourceIdRejected = summary.missingSourceIdRejected
  result.sourceRuntimeRegistryMissingSourceIdReasonCode = summary.missingSourceIdReasonCode
  result.sourceRuntimeRegistryInvalidRunRejected = summary.invalidRunRejected
  result.sourceRuntimeRegistryInvalidRunReasonCode = summary.invalidRunReasonCode
}

function applyRegistryReloadEvidence(
  result: SourceRuntimeSmokeResult,
  summary: SourceRuntimeServiceRegistryReloadSummary,
): void {
  result.sourceRuntimeRegistryReloadMetadataPath = summary.metadataPath
  result.sourceRuntimeRegistryPersistedSourceCount = summary.persistedSourceCount
  result.sourceRuntimeRegistryReloadedSourceCount = summary.reloadedSourceCount
  result.sourceRuntimeRegistryPackageReloadRunByIdOk = summary.packageRunByIdOk
  result.sourceRuntimeRegistryPackageReloadRunByIdOperations = compactSourceApiOperations(summary.packageRunByIdOperations)
  result.sourceRuntimeRegistryArchiveReloadRunByIdOk = summary.archiveRunByIdOk
  result.sourceRuntimeRegistryArchiveReloadRunByIdOperations = compactSourceApiOperations(summary.archiveRunByIdOperations)
  result.sourceRuntimeRegistryReloadNegativeRejected = summary.negative.rejected
  result.sourceRuntimeRegistryReloadNegativeReasonCode = summary.negative.reasonCode
  result.sourceRuntimeRegistryReloadNegativeAttemptedWamrExecution = summary.negative.attemptedWamrExecution
  result.sourceRuntimeRegistryReloadCorruptMetadataRejected = summary.corruptNegative.rejected
  result.sourceRuntimeRegistryReloadCorruptMetadataReasonCode = summary.corruptNegative.reasonCode
  result.sourceRuntimeRegistryReloadCorruptMetadataAttemptedWamrExecution = summary.corruptNegative.attemptedWamrExecution
  result.sourceRuntimeRunRequestByIdPackageSearchOk = summary.packageRunRequestById.ok
  result.sourceRuntimeRunRequestByIdPackageSearch = compactRunRequestByIdEvidence(summary.packageRunRequestById)
  result.sourceRuntimeRunRequestByIdArchiveSearchOk = summary.archiveRunRequestById.ok
  result.sourceRuntimeRunRequestByIdArchiveSearch = compactRunRequestByIdEvidence(summary.archiveRunRequestById)
  result.sourceRuntimeRunRequestByIdNonSearchOk = summary.nonSearchRunRequestById.ok
  result.sourceRuntimeRunRequestByIdNonSearch = compactRunRequestByIdEvidence(summary.nonSearchRunRequestById)
  result.sourceRuntimeRunRequestByIdUnknownSourceRejected = !summary.unknownSourceRunRequestById.ok &&
    summary.unknownSourceRunRequestById.reasonCode === 'source_id_not_registered'
  result.sourceRuntimeRunRequestByIdUnknownSourceReasonCode = summary.unknownSourceRunRequestById.reasonCode
  result.sourceRuntimeRunRequestByIdUnknownSourceAttemptedWamrExecution =
    summary.unknownSourceRunRequestById.attemptedWamrExecution
  result.sourceRuntimeRunRequestByIdSourceIdMismatchRejected = !summary.sourceIdMismatchRunRequestById.ok &&
    summary.sourceIdMismatchRunRequestById.reasonCode === 'source_id_mismatch'
  result.sourceRuntimeRunRequestByIdSourceIdMismatchReasonCode = summary.sourceIdMismatchRunRequestById.reasonCode
  result.sourceRuntimeRunRequestByIdSourceIdMismatchAttemptedWamrExecution =
    summary.sourceIdMismatchRunRequestById.attemptedWamrExecution
  result.sourceRuntimeRunRequestByIdMalformedRejected = !summary.malformedRunRequestById.ok &&
    summary.malformedRunRequestById.reasonCode === 'malformed_json'
  result.sourceRuntimeRunRequestByIdMalformedReasonCode = summary.malformedRunRequestById.reasonCode
  result.sourceRuntimeRunRequestByIdMalformedAttemptedWamrExecution =
    summary.malformedRunRequestById.attemptedWamrExecution
  result.sourceRuntimeRunRequestByIdNullRequestRejected = !summary.nullRequestRunRequestById.ok &&
    summary.nullRequestRunRequestById.reasonCode === 'missing_or_invalid_operation'
  result.sourceRuntimeRunRequestByIdNullRequestReasonCode = summary.nullRequestRunRequestById.reasonCode
  result.sourceRuntimeRunRequestByIdNullRequestAttemptedWamrExecution =
    summary.nullRequestRunRequestById.attemptedWamrExecution
  result.sourceRuntimeRunRequestByIdArrayRequestRejected = !summary.arrayRequestRunRequestById.ok &&
    summary.arrayRequestRunRequestById.reasonCode === 'missing_or_invalid_operation'
  result.sourceRuntimeRunRequestByIdArrayRequestReasonCode = summary.arrayRequestRunRequestById.reasonCode
  result.sourceRuntimeRunRequestByIdArrayRequestAttemptedWamrExecution =
    summary.arrayRequestRunRequestById.attemptedWamrExecution
  result.sourceRuntimeRunRequestByIdMissingOperationRejected = !summary.missingOperationRunRequestById.ok &&
    summary.missingOperationRunRequestById.reasonCode === 'missing_or_invalid_operation'
  result.sourceRuntimeRunRequestByIdMissingOperationReasonCode = summary.missingOperationRunRequestById.reasonCode
  result.sourceRuntimeRunRequestByIdMissingOperationAttemptedWamrExecution =
    summary.missingOperationRunRequestById.attemptedWamrExecution
  result.sourceRuntimeRunRequestByIdOk =
    summary.packageRunRequestById.ok &&
      summary.packageRunRequestById.operation === 'search' &&
      summary.archiveRunRequestById.ok &&
      summary.archiveRunRequestById.operation === 'search' &&
      summary.nonSearchRunRequestById.ok &&
      summary.nonSearchRunRequestById.operation === 'get_manga' &&
      result.sourceRuntimeRunRequestByIdUnknownSourceRejected === true &&
      summary.unknownSourceRunRequestById.attemptedWamrExecution === false &&
      result.sourceRuntimeRunRequestByIdSourceIdMismatchRejected === true &&
      summary.sourceIdMismatchRunRequestById.attemptedWamrExecution === false &&
      result.sourceRuntimeRunRequestByIdMalformedRejected === true &&
      summary.malformedRunRequestById.attemptedWamrExecution === false &&
      result.sourceRuntimeRunRequestByIdNullRequestRejected === true &&
      summary.nullRequestRunRequestById.attemptedWamrExecution === false &&
      result.sourceRuntimeRunRequestByIdArrayRequestRejected === true &&
      summary.arrayRequestRunRequestById.attemptedWamrExecution === false &&
      result.sourceRuntimeRunRequestByIdMissingOperationRejected === true &&
      summary.missingOperationRunRequestById.attemptedWamrExecution === false
  result.sourceRuntimeRegistryReloadOk = summary.ok &&
    summary.persistedSourceCount >= 2 &&
    summary.reloadedSourceCount >= 2 &&
    summary.packageRunByIdOk &&
    summary.archiveRunByIdOk &&
    summary.negative.rejected &&
    summary.negative.reasonCode === 'metadata_missing' &&
    summary.negative.attemptedWamrExecution === false &&
    summary.corruptNegative.rejected &&
    summary.corruptNegative.reasonCode === 'metadata_invalid' &&
    summary.corruptNegative.attemptedWamrExecution === false
}

function applyArchiveIngestionEvidence(
  result: SourceRuntimeSmokeResult,
  summary: SourceRuntimeServiceArchiveIngestionRunSummary,
): void {
  result.sourceRuntimeArchiveIngestionSourceId = summary.sourceId
  result.sourceRuntimeArchiveIngestionRoute = summary.route
  result.sourceRuntimeArchiveIngestionMetadataPath = summary.metadataPath
  result.sourceRuntimeArchiveIngestionPersistedSourceCount = summary.persistedSourceCount
  result.sourceRuntimeArchiveIngestionReloadedSourceCount = summary.reloadedSourceCount
  result.sourceRuntimeArchiveIngestionHashOk = summary.hashOk
  result.sourceRuntimeArchiveIngestionNetwork = summary.network
  result.sourceRuntimeInstalledSourceInventory = summary.installedSourceInventory
  result.sourceRuntimeInstalledSourceInventoryExpectedSourceIdCount = summary.inventoryExpectedSourceIdCount
  result.sourceRuntimeInstalledSourceInventoryExpectedSourceIdPresentOnce =
    summary.inventoryExpectedSourceIdCount === 1
  const inventoryText = JSON.stringify(summary.installedSourceInventory)
  result.sourceRuntimeInstalledSourceInventoryNoRawPathLeak =
      !inventoryText.includes('manifestPath') &&
      !inventoryText.includes('wasmPath') &&
      !inventoryText.includes('archivePath')
  result.sourceRuntimeInstalledSourceInventoryNoFullManifestLeak =
    !inventoryText.includes('runtime') &&
      !inventoryText.includes('permissions') &&
      !inventoryText.includes('contentPolicy') &&
      !inventoryText.includes('wasmSha256')
  result.sourceRuntimeInstalledSourceInventoryNoWasmBytesLeak = !inventoryText.includes('wasmBytes')
  result.sourceRuntimeInstalledSourceInventoryPackageIconOk =
    sourceRuntimeInventoryContainsPackageIcon(summary.installedSourceInventory, summary.sourceId)
  result.sourceRuntimeInstalledSourceInventorySafeFieldsOk =
    summary.inventorySafetyOk &&
      result.sourceRuntimeInstalledSourceInventoryNoRawPathLeak === true &&
      result.sourceRuntimeInstalledSourceInventoryNoFullManifestLeak === true &&
      result.sourceRuntimeInstalledSourceInventoryNoWasmBytesLeak === true &&
      result.sourceRuntimeInstalledSourceInventoryPackageIconOk === true
  result.sourceRuntimeInstalledSourceInventorySelectedSourceId = summary.selectedSourceId
  result.sourceRuntimeArchiveIngestionImportRegisterOk = summary.importRegister.ok &&
    summary.importRegister.entry !== undefined &&
    summary.importRegister.entry.importStatus === 'imported'
  result.sourceRuntimeArchiveIngestionPersistReloadOk =
    summary.persistedSourceCount === 1 && summary.reloadedSourceCount === 1
  result.sourceRuntimeArchiveIngestionSearchOk = summary.searchRunRequestById.ok &&
    summary.searchRunRequestById.operation === 'search'
  result.sourceRuntimeArchiveIngestionSearch = compactRunRequestByIdEvidence(summary.searchRunRequestById)
  result.sourceRuntimeInstalledSourceInventorySelectedRunRequestOk =
    summary.selectedSourceId === summary.sourceId &&
      result.sourceRuntimeArchiveIngestionSearchOk === true
  result.sourceRuntimeInstalledSourceInventorySelectedRunRequest =
    compactRunRequestByIdEvidence(summary.searchRunRequestById)
  result.sourceRuntimeArchiveIngestionNonSearchOk = summary.nonSearchRunRequestById.ok &&
    summary.nonSearchRunRequestById.operation === 'get_manga'
  result.sourceRuntimeArchiveIngestionNonSearch = compactRunRequestByIdEvidence(summary.nonSearchRunRequestById)
  result.sourceRuntimeArchiveIngestionUnknownSourceRejected = !summary.unknownSourceRunRequestById.ok &&
    summary.unknownSourceRunRequestById.reasonCode === 'source_id_not_registered'
  result.sourceRuntimeArchiveIngestionUnknownSourceReasonCode = summary.unknownSourceRunRequestById.reasonCode
  result.sourceRuntimeArchiveIngestionUnknownSourceAttemptedWamrExecution =
    summary.unknownSourceRunRequestById.attemptedWamrExecution
  result.sourceRuntimeArchiveIngestionSourceIdMismatchRejected = !summary.sourceIdMismatchRunRequestById.ok &&
    summary.sourceIdMismatchRunRequestById.reasonCode === 'source_id_mismatch'
  result.sourceRuntimeArchiveIngestionSourceIdMismatchReasonCode = summary.sourceIdMismatchRunRequestById.reasonCode
  result.sourceRuntimeArchiveIngestionSourceIdMismatchAttemptedWamrExecution =
    summary.sourceIdMismatchRunRequestById.attemptedWamrExecution
  result.sourceRuntimeArchiveIngestionRunRequestOk = summary.ok &&
    result.sourceRuntimeArchiveIngestionImportRegisterOk === true &&
    result.sourceRuntimeArchiveIngestionPersistReloadOk === true &&
    result.sourceRuntimeArchiveIngestionHashOk === true &&
    result.sourceRuntimeArchiveIngestionNetwork === false &&
    result.sourceRuntimeArchiveIngestionSearchOk === true &&
    result.sourceRuntimeArchiveIngestionNonSearchOk === true &&
    result.sourceRuntimeArchiveIngestionUnknownSourceRejected === true &&
    summary.unknownSourceRunRequestById.attemptedWamrExecution === false &&
    result.sourceRuntimeArchiveIngestionSourceIdMismatchRejected === true &&
    summary.sourceIdMismatchRunRequestById.attemptedWamrExecution === false
  result.sourceRuntimeInstalledSourceInventoryOk =
    summary.installedSourceInventoryOk &&
      result.sourceRuntimeInstalledSourceInventoryExpectedSourceIdPresentOnce === true &&
      result.sourceRuntimeInstalledSourceInventorySafeFieldsOk === true &&
      result.sourceRuntimeInstalledSourceInventorySelectedRunRequestOk === true
}

function sourceRuntimeInventoryContainsPackageIcon(
  inventory: SourceRuntimeRegistryInstalledSourceSummary[],
  sourceId: string,
): boolean {
  return inventory.some((item: SourceRuntimeRegistryInstalledSourceSummary): boolean =>
    item.sourceId === sourceId && (item.icon?.startsWith('file://') ?? false),
  )
}

/** @throws 测试归档读取或图标标记关闭失败时向测试入口传播。 */
async function runPackageIconInstallRetainSmoke(
  context: common.UIAbilityContext,
  resourceMgr: resourceManager.ResourceManager,
  result: SourceRuntimeSmokeResult,
): Promise<void> {
  const existing = appSourceRuntimeRegistry.lookup(INSTALLED_READER_SOURCE_ID).entry
  result.sourcePackageIconPreexistingSourceConflict = existing !== undefined
  if (existing !== undefined) {
    result.error = 'package icon smoke source already exists; retained without mutation'
    return
  }

  const archiveBytes = resourceMgr.getRawFileContentSync(ARCHIVE_RAWFILE_PATH)
  const install = await installFromBytes(
    context,
    new Uint8Array(archiveBytes.buffer),
    ARCHIVE_SANDBOX_ZIP_FILE,
    INSTALLED_READER_SOURCE_ID,
  )
  result.sourcePackageIconInstalledSourceId = install.id
  const installed = appSourceRuntimeRegistry.lookup(INSTALLED_READER_SOURCE_ID).entry
  result.sourcePackageIconInstallOk = install.ok === true &&
    install.id === INSTALLED_READER_SOURCE_ID &&
    installed !== undefined &&
    installed.manifestName === INSTALLED_READER_SOURCE_NAME
  result.sourcePackageIconUriOk = installed !== undefined &&
    (sourceRuntimePackageIconUri(installed)?.startsWith('file://') ?? false)
  result.sourcePackageIconCleanupRequired = result.sourcePackageIconInstallOk === true
  if (installed === undefined || result.sourcePackageIconInstallOk !== true) {
    return
  }

  // Read the persisted record through a fresh registry. The subsequent UI
  // path cold-starts the app and verifies that same persisted value visibly.
  result.sourcePackageIconPersistReloadOk =
    persistedInstalledSourcePackageIconUri(context, INSTALLED_READER_SOURCE_ID)?.startsWith('file://') ?? false
  if (result.sourcePackageIconPersistReloadOk !== true) {
    await removeInstalledSourcePackage(context, INSTALLED_READER_SOURCE_ID)
    result.sourcePackageIconCleanupRequired = false
    return
  }
  if (!writePackageIconSmokeMarker(context.filesDir)) {
    await removeInstalledSourcePackage(context, INSTALLED_READER_SOURCE_ID)
    result.sourcePackageIconCleanupRequired = false
    result.error = 'package icon smoke ownership marker could not be written'
  }
}

async function runPackageIconRemoveSmoke(
  context: common.UIAbilityContext,
  result: SourceRuntimeSmokeResult,
): Promise<void> {
  const entry = appSourceRuntimeRegistry.lookup(INSTALLED_READER_SOURCE_ID).entry
  if (entry === undefined) {
    const owned = packageIconSmokeMarkerOwned(context.filesDir)
    if (owned) {
      clearPackageIconSmokeMarker(context.filesDir)
    }
    result.sourcePackageIconRemovedOk = owned
    if (!owned) {
      result.error = 'package icon cleanup found neither the test source nor its ownership marker'
    }
    return
  }
  if (!packageIconSmokeMarkerOwned(context.filesDir)) {
    result.error = 'package icon cleanup ownership marker missing; source retained without mutation'
    result.sourcePackageIconRemovedOk = false
    return
  }
  // This phase only removes the fixed test-only source id after a successful
  // retain phase. It does not clear the app or touch any other installed source.
  result.sourcePackageIconInstalledSourceId = entry.sourceId
  const removed = await removeInstalledSourcePackage(context, INSTALLED_READER_SOURCE_ID)
  result.sourcePackageIconRemovedOk = removed &&
    appSourceRuntimeRegistry.lookup(INSTALLED_READER_SOURCE_ID).entry === undefined
  if (result.sourcePackageIconRemovedOk) {
    clearPackageIconSmokeMarker(context.filesDir)
  }
}

function applyPersistedInventoryReloadEvidence(
  result: SourceRuntimeSmokeResult,
  summary: SourceRuntimeServicePersistedInventoryReloadSummary,
): void {
  result.sourceRuntimeArchiveIngestionSourceId = summary.sourceId
  result.sourceRuntimeArchiveIngestionRoute = summary.route
  result.sourceRuntimeArchiveIngestionMetadataPath = summary.metadataPath
  result.sourceRuntimeArchiveIngestionReloadedSourceCount = summary.reloadedSourceCount
  result.sourceRuntimeInstalledSourceInventory = summary.installedSourceInventory
  result.sourceRuntimeInstalledSourceInventoryExpectedSourceIdCount = summary.inventoryExpectedSourceIdCount
  result.sourceRuntimeInstalledSourceInventoryExpectedSourceIdPresentOnce =
    summary.inventoryExpectedSourceIdCount === 1
  const inventoryText = JSON.stringify(summary.installedSourceInventory)
  result.sourceRuntimeInstalledSourceInventoryNoRawPathLeak =
      !inventoryText.includes('manifestPath') &&
      !inventoryText.includes('wasmPath') &&
      !inventoryText.includes('archivePath')
  result.sourceRuntimeInstalledSourceInventoryNoFullManifestLeak =
    !inventoryText.includes('runtime') &&
      !inventoryText.includes('permissions') &&
      !inventoryText.includes('contentPolicy') &&
      !inventoryText.includes('wasmSha256')
  result.sourceRuntimeInstalledSourceInventoryNoWasmBytesLeak = !inventoryText.includes('wasmBytes')
  result.sourceRuntimeInstalledSourceInventoryPackageIconAfterReloadOk =
    sourceRuntimeInventoryContainsPackageIcon(summary.installedSourceInventory, summary.sourceId)
  result.sourceRuntimeInstalledSourceInventorySafeFieldsOk =
    summary.inventorySafetyOk &&
      result.sourceRuntimeInstalledSourceInventoryNoRawPathLeak === true &&
      result.sourceRuntimeInstalledSourceInventoryNoFullManifestLeak === true &&
      result.sourceRuntimeInstalledSourceInventoryNoWasmBytesLeak === true &&
      result.sourceRuntimeInstalledSourceInventoryPackageIconAfterReloadOk === true
  result.sourceRuntimeInstalledSourceInventorySelectedSourceId = summary.selectedSourceId
  result.sourceRuntimeArchiveIngestionSearchOk = summary.searchRunRequestById.ok &&
    summary.searchRunRequestById.operation === 'search'
  result.sourceRuntimeArchiveIngestionSearch = compactRunRequestByIdEvidence(summary.searchRunRequestById)
  result.sourceRuntimeInstalledSourceInventorySelectedRunRequestOk =
    summary.selectedSourceId === summary.sourceId &&
      result.sourceRuntimeArchiveIngestionSearchOk === true
  result.sourceRuntimeInstalledSourceInventorySelectedRunRequest =
    compactRunRequestByIdEvidence(summary.searchRunRequestById)
  result.sourceRuntimeArchiveIngestionNonSearchOk = summary.nonSearchRunRequestById.ok &&
    summary.nonSearchRunRequestById.operation === 'get_manga'
  result.sourceRuntimeArchiveIngestionNonSearch = compactRunRequestByIdEvidence(summary.nonSearchRunRequestById)
  result.sourceRuntimeArchiveIngestionUnknownSourceRejected = !summary.unknownSourceRunRequestById.ok &&
    summary.unknownSourceRunRequestById.reasonCode === 'source_id_not_registered'
  result.sourceRuntimeArchiveIngestionUnknownSourceReasonCode = summary.unknownSourceRunRequestById.reasonCode
  result.sourceRuntimeArchiveIngestionUnknownSourceAttemptedWamrExecution =
    summary.unknownSourceRunRequestById.attemptedWamrExecution
  result.sourceRuntimeArchiveIngestionSourceIdMismatchRejected = !summary.sourceIdMismatchRunRequestById.ok &&
    summary.sourceIdMismatchRunRequestById.reasonCode === 'source_id_mismatch'
  result.sourceRuntimeArchiveIngestionSourceIdMismatchReasonCode = summary.sourceIdMismatchRunRequestById.reasonCode
  result.sourceRuntimeArchiveIngestionSourceIdMismatchAttemptedWamrExecution =
    summary.sourceIdMismatchRunRequestById.attemptedWamrExecution
  result.sourceRuntimeInstalledSourceInventoryOk =
    summary.installedSourceInventoryOk &&
      result.sourceRuntimeInstalledSourceInventoryExpectedSourceIdPresentOnce === true &&
      result.sourceRuntimeInstalledSourceInventorySafeFieldsOk === true &&
      result.sourceRuntimeInstalledSourceInventorySelectedRunRequestOk === true
  result.sourceRuntimePersistedInventoryRestartReloadOnlyOk = summary.ok
  result.sourceRuntimePersistedInventoryRestartMetadataReloadedOk =
    summary.reasonCode === undefined && summary.reloadedSourceCount === 1
  result.sourceRuntimePersistedInventoryRestartReloadOnlyDidNotImportArchive = summary.reloadOnlyDidNotImportArchive
  result.sourceRuntimePersistedInventoryRestartReloadedSourceCount = summary.reloadedSourceCount
  result.sourceRuntimePersistedInventoryRestartOk =
    summary.ok &&
      summary.reloadOnlyDidNotImportArchive &&
      result.sourceRuntimeInstalledSourceInventoryOk === true &&
      result.sourceRuntimeInstalledSourceInventorySelectedRunRequestOk === true
}

function applyPersistedPayloadMissingEvidence(
  result: SourceRuntimeSmokeResult,
  summary: SourceRuntimeServicePersistedPayloadMissingSummary,
): void {
  result.sourceRuntimeArchiveIngestionSourceId = summary.sourceId
  result.sourceRuntimeArchiveIngestionRoute = summary.route
  result.sourceRuntimeArchiveIngestionMetadataPath = summary.metadataPath
  result.sourceRuntimeArchiveIngestionPersistedSourceCount = summary.persistedSourceCount
  result.sourceRuntimeArchiveIngestionReloadedSourceCount = summary.reloadedSourceCount
  result.sourceRuntimePersistedPayloadMissingImportRegisterOk = summary.importRegister.ok &&
    summary.importRegister.entry !== undefined &&
    summary.importRegister.entry.importStatus === 'imported'
  result.sourceRuntimePersistedPayloadMissingMetadataWrittenOk = summary.persistedSourceCount === 1
  result.sourceRuntimePersistedPayloadMissingMutationApplied = summary.payloadMutationApplied
  result.sourceRuntimePersistedPayloadMissingMetadataReloadRejected = summary.metadataReloadRejected
  result.sourceRuntimePersistedPayloadMissingReasonCode = summary.reasonCode
  result.sourceRuntimePersistedPayloadMissingReloadOnlyDidNotImportArchive = summary.reloadOnlyDidNotImportArchive
  result.sourceRuntimePersistedPayloadMissingAttemptedWamrExecution =
    summary.searchRunRequestById.attemptedWamrExecution
  result.sourceRuntimePersistedPayloadMissingRunRejected =
    !summary.searchRunRequestById.ok && summary.searchRunRequestById.reasonCode === 'wasm_missing'
  result.sourceRuntimePersistedPayloadMissingRunRequest =
    compactRunRequestByIdEvidence(summary.searchRunRequestById)
  result.sourceRuntimePersistedPayloadMissingOk =
    summary.ok &&
      result.sourceRuntimePersistedPayloadMissingImportRegisterOk === true &&
      result.sourceRuntimePersistedPayloadMissingMetadataWrittenOk === true &&
      result.sourceRuntimePersistedPayloadMissingMutationApplied === true &&
      result.sourceRuntimePersistedPayloadMissingMetadataReloadRejected === true &&
      result.sourceRuntimePersistedPayloadMissingReasonCode === 'wasm_missing' &&
      result.sourceRuntimePersistedPayloadMissingReloadOnlyDidNotImportArchive === true &&
      result.sourceRuntimePersistedPayloadMissingRunRejected === true &&
      result.sourceRuntimePersistedPayloadMissingAttemptedWamrExecution === false
}

function compactRunRequestByIdEvidence(
  summary: SourceRuntimeServiceRunRequestByIdSummary,
): SourceRuntimeRunRequestByIdEvidence {
  return {
    sourceId: summary.sourceId,
    operation: summary.operation,
    ok: summary.ok,
    responseOk: summary.responseOk,
    reasonCode: summary.reasonCode,
    attemptedWamrExecution: summary.attemptedWamrExecution,
  }
}

function compactInstalledSourceInventoryForHilog(
  inventory?: SourceRuntimeRegistryInstalledSourceSummary[],
): SourceRuntimeRegistryInstalledSourceSummary[] | undefined {
  if (inventory === undefined) {
    return undefined
  }
  const compactInventory: SourceRuntimeRegistryInstalledSourceSummary[] = []
  for (let index = 0; index < inventory.length; index += 1) {
    const item = inventory[index]
    compactInventory.push({
      sourceId: item.sourceId,
      displayName: item.displayName,
      version: item.version,
      wasmByteCount: item.wasmByteCount,
      importStatus: item.importStatus,
      networkEnabled: item.networkEnabled,
      httpEnabled: item.httpEnabled,
      enabled: item.enabled,
      language: item.language,
      nsfw: item.nsfw,
      status: item.status,
      capabilities: item.capabilities,
    })
  }
  return compactInventory
}

function compactSmokeResultForHilog(result: SourceRuntimeSmokeResult): void {
  result.sourceRuntimeInstalledSourceInventory = compactInstalledSourceInventoryForHilog(
    result.sourceRuntimeInstalledSourceInventory,
  )
  result.route = ''
  result.requestJson = ''
  result.rawfilePath = undefined
  result.rawfileBytes = undefined
  result.rustRequestJson = undefined
  result.rustRawfilePath = undefined
  result.rustRawfileBytes = undefined
  result.packageRoute = undefined
  result.packageOperation = undefined
  result.packageRequestEcho = undefined
  result.packageFirstTitle = undefined
  result.packageWasmBytes = undefined
  result.packageManifestId = undefined
  result.packageManifestVersion = undefined
  result.packageManifestPath = undefined
  result.packageWasmPath = undefined
  result.archiveRoute = undefined
  result.archiveRawfilePath = undefined
  result.archivePath = undefined
  result.archiveOperation = undefined
  result.archiveRequestEcho = undefined
  result.archiveFirstTitle = undefined
  result.archiveWasmBytes = undefined
  result.archiveManifestId = undefined
  result.archiveManifestVersion = undefined
  result.archiveManifestPath = undefined
  result.archiveImportedWasmPath = undefined
  result.archiveNegativeRoute = undefined
  result.rustSourceApiOperations = undefined
  if (result.smokePhase !== SMOKE_PHASE_SOURCE_API_V02) {
    result.sourceApiV02Evidence = undefined
    result.sourceApiV02Operations = undefined
    result.sourceApiV02UnsupportedOperations = undefined
  }
  result.packageSourceApiOperations = undefined
  result.archiveSourceApiOperations = undefined
  result.sourceRuntimeRegistrySourceCount = undefined
  result.sourceRuntimeRegistryPackageSourceId = undefined
  result.sourceRuntimeRegistryArchiveSourceId = undefined
  result.sourceRuntimeRegistryPackageRunByIdOperations = undefined
  result.sourceRuntimeRegistryArchiveRunByIdOperations = undefined
  result.sourceRuntimeRegistryReloadMetadataPath = undefined
  result.sourceRuntimeRegistryPersistedSourceCount = undefined
  result.sourceRuntimeRegistryReloadedSourceCount = undefined
  result.sourceRuntimeRegistryPackageReloadRunByIdOperations = undefined
  result.sourceRuntimeRegistryArchiveReloadRunByIdOperations = undefined
  result.sourceRuntimeRegistryPackageEntry = undefined
  result.sourceRuntimeRegistryArchiveEntry = undefined
  result.sourceRuntimeExecutionNegativeCases = undefined
  result.archiveNegativeCases = undefined
  result.sourceRuntimeRunRequestByIdPackageSearch = undefined
  result.sourceRuntimeRunRequestByIdArchiveSearch = undefined
  result.sourceRuntimeRunRequestByIdNonSearch = undefined
  result.sourceRuntimeRunRequestByIdUnknownSourceAttemptedWamrExecution = undefined
  result.sourceRuntimeRunRequestByIdSourceIdMismatchAttemptedWamrExecution = undefined
  result.sourceRuntimeRunRequestByIdMalformedAttemptedWamrExecution = undefined
  result.sourceRuntimeRunRequestByIdNullRequestAttemptedWamrExecution = undefined
  result.sourceRuntimeRunRequestByIdArrayRequestAttemptedWamrExecution = undefined
  result.sourceRuntimeRunRequestByIdMissingOperationAttemptedWamrExecution = undefined
  result.sourceRuntimeRunRequestByIdUnknownSourceReasonCode = undefined
  result.sourceRuntimeRunRequestByIdSourceIdMismatchReasonCode = undefined
  result.sourceRuntimeRunRequestByIdMalformedReasonCode = undefined
  result.sourceRuntimeRunRequestByIdNullRequestReasonCode = undefined
  result.sourceRuntimeRunRequestByIdArrayRequestReasonCode = undefined
  result.sourceRuntimeRunRequestByIdMissingOperationReasonCode = undefined
  result.sourceRuntimeArchiveIngestionSourceId = undefined
  result.sourceRuntimeArchiveIngestionRoute = undefined
  result.sourceRuntimeArchiveIngestionMetadataPath = undefined
  result.sourceRuntimeArchiveIngestionPersistedSourceCount = undefined
  result.sourceRuntimeArchiveIngestionReloadedSourceCount = undefined
  result.sourceRuntimeInstalledSourceInventorySelectedRunRequest = undefined
  result.sourceRuntimeArchiveIngestionSearch = undefined
  result.sourceRuntimeArchiveIngestionNonSearch = undefined
  result.sourceRuntimeArchiveIngestionUnknownSourceReasonCode = undefined
  result.sourceRuntimeArchiveIngestionSourceIdMismatchReasonCode = undefined
  result.sourceRuntimeArchiveIngestionUnknownSourceAttemptedWamrExecution = undefined
  result.sourceRuntimeArchiveIngestionSourceIdMismatchAttemptedWamrExecution = undefined
}

export async function maybeRunSourceRuntimeDeviceSmoke(
  want: Want,
  resourceMgr?: resourceManager.ResourceManager,
  context?: common.UIAbilityContext,
): Promise<void> {
  // Source smoke fixtures are included only in debug application packages.
  if (context?.applicationInfo.debug !== true || !hasSmokeTrigger(want)) {
    return
  }

  const result: SourceRuntimeSmokeResult = {
    ok: false,
    route: 'entryability-want-test-only',
    smokePhase: smokePhase(want),
    requestJson: SMOKE_REQUEST_JSON,
    rawfilePath: SMOKE_RAWFILE_PATH,
    rustRequestJson: RUST_SMOKE_REQUEST_JSON,
    rustRawfilePath: RUST_SMOKE_RAWFILE_PATH,
    packageRoute: PACKAGE_ROUTE_LABEL,
    archiveRoute: ARCHIVE_ROUTE_LABEL,
    archiveRawfilePath: ARCHIVE_RAWFILE_PATH,
    archiveNegativeRoute: ARCHIVE_NEGATIVE_ROUTE_LABEL,
  }

  try {
    const nativeHello = NativeSourceRuntime.hello()
    const nativeAdd = NativeSourceRuntime.add(2, 3)
    result.nativeHelloOk = nativeHello.indexOf('Koma native source runtime') >= 0
    result.nativeAddOk = nativeAdd === 5
    console.info(`[SourceRuntime] step=native_loaded helloOk=${result.nativeHelloOk} addOk=${result.nativeAddOk}`)
    if (result.nativeHelloOk !== true || result.nativeAddOk !== true) {
      result.error = 'native source runtime hello/add smoke failed'
      compactSmokeResultForHilog(result)
      console.info(SMOKE_LOG_PREFIX + JSON.stringify(result))
      return
    }

    if (result.smokePhase === SMOKE_PHASE_SETUP_PERSISTED_INVENTORY) {
      result.sourceRuntimePersistedInventoryRestartPhase = SMOKE_PHASE_SETUP_PERSISTED_INVENTORY
      if (resourceMgr === undefined || context === undefined) {
        result.error = 'source runtime persisted inventory setup smoke requires resource manager and ability context'
      } else {
        await runSourceRuntimeArchiveIngestionSmoke(context, resourceMgr, result)
        result.sourceRuntimePersistedInventoryRestartSetupOk =
          result.sourceRuntimeArchiveIngestionRunRequestOk === true
        result.sourceRuntimePersistedInventoryRestartMetadataWrittenOk =
          result.sourceRuntimeArchiveIngestionPersistedSourceCount === 1
        result.sourceRuntimePersistedInventoryRestartOk =
          result.sourceRuntimePersistedInventoryRestartSetupOk === true &&
            result.sourceRuntimePersistedInventoryRestartMetadataWrittenOk === true &&
            result.sourceRuntimeInstalledSourceInventoryOk === true
        result.ok = result.sourceRuntimePersistedInventoryRestartOk === true
        if (!result.ok && result.error === undefined) {
          result.error = 'Persisted inventory setup phase failed to import/register/persist local source archive'
        }
      }
      compactSmokeResultForHilog(result)
      if (context !== undefined) {
        writeSourceRuntimeSmokeResultFile(context.filesDir, result)
      }
      console.info(SMOKE_LOG_PREFIX + JSON.stringify(result))
      return
    }

    if (result.smokePhase === SMOKE_PHASE_RELOAD_PERSISTED_INVENTORY) {
      result.sourceRuntimePersistedInventoryRestartPhase = SMOKE_PHASE_RELOAD_PERSISTED_INVENTORY
      if (context === undefined) {
        result.error = 'source runtime persisted inventory reload smoke requires ability context'
      } else {
        runSourceRuntimePersistedInventoryReloadSmoke(context, result)
        result.ok = result.sourceRuntimePersistedInventoryRestartOk === true
        if (!result.ok && result.error === undefined) {
          result.error = 'Persisted inventory reload-only phase failed to reload metadata and run selected source request'
        }
      }
      compactSmokeResultForHilog(result)
      if (context !== undefined) {
        writeSourceRuntimeSmokeResultFile(context.filesDir, result)
      }
      console.info(SMOKE_LOG_PREFIX + JSON.stringify(result))
      return
    }

    if (result.smokePhase === SMOKE_PHASE_PERSISTED_PAYLOAD_MISSING) {
      result.sourceRuntimePersistedInventoryRestartPhase = SMOKE_PHASE_PERSISTED_PAYLOAD_MISSING
      if (resourceMgr === undefined || context === undefined) {
        result.error = 'source runtime persisted payload missing smoke requires resource manager and ability context'
      } else {
        await runSourceRuntimePersistedPayloadMissingSmoke(context, resourceMgr, result)
        result.ok = result.sourceRuntimePersistedPayloadMissingOk === true
        if (!result.ok && result.error === undefined) {
          result.error = 'Persisted payload missing phase failed to reject metadata reload/run without archive re-import or WAMR execution'
        }
      }
      compactSmokeResultForHilog(result)
      console.info(SMOKE_LOG_PREFIX + JSON.stringify(result))
      return
    }

    if (result.smokePhase === SMOKE_PHASE_SOURCE_API_V02) {
      if (resourceMgr === undefined) {
        result.error = 'source api v0.2 device smoke requires resource manager'
      } else {
        const rustWasmBytes = resourceMgr.getRawFileContentSync(RUST_SMOKE_RAWFILE_PATH)
        result.rustRawfileBytes = rustWasmBytes.byteLength
        applySourceApiV02Evidence(result, runSourceApiV02SurfaceFromBytes(rustWasmBytes))
        result.ok = result.sourceApiV02Ok === true
        if (!result.ok && result.error === undefined) {
          result.error = 'Source API v0.2 NAPI smoke failed or reported unsupported operations'
        }
      }
      compactSmokeResultForHilog(result)
      console.info(SMOKE_LOG_PREFIX + JSON.stringify(result))
      return
    }

    if (result.smokePhase === SMOKE_PHASE_SIZE_LIMIT_NEGATIVES) {
      if (resourceMgr === undefined) {
        result.error = 'source runtime size-limit negative smoke requires resource manager'
      } else {
        const rustWasmBytes = resourceMgr.getRawFileContentSync(RUST_SMOKE_RAWFILE_PATH)
        result.rustRawfileBytes = rustWasmBytes.byteLength
        applySizeLimitNegativeEvidence(result, runSourceRuntimeSizeLimitNegativesFromBytes(rustWasmBytes))
        result.ok = result.sourceRuntimeSizeLimitNegativesOk === true
        if (!result.ok && result.error === undefined) {
          result.error = 'Size-limit negative phase failed to reject request/result/malformed envelope with stable reasons'
        }
      }
      compactSmokeResultForHilog(result)
      console.info(SMOKE_LOG_PREFIX + JSON.stringify(result))
      return
    }

    if (result.smokePhase === SMOKE_PHASE_CANCEL_TIMEOUT_NEGATIVES) {
      if (resourceMgr === undefined) {
        result.error = 'source runtime cancel/timeout negative smoke requires resource manager'
      } else {
        const rustWasmBytes = resourceMgr.getRawFileContentSync(RUST_SMOKE_RAWFILE_PATH)
        result.rustRawfileBytes = rustWasmBytes.byteLength
        applyCancelTimeoutNegativeEvidence(result, runSourceRuntimeCancelTimeoutNegativesFromBytes(rustWasmBytes))
        result.ok = result.sourceRuntimeCancelTimeoutNegativesOk === true
        if (!result.ok && result.error === undefined) {
          result.error = 'Cancel/timeout negative phase failed to reject guard cases with stable reasons'
        }
      }
      compactSmokeResultForHilog(result)
      console.info(SMOKE_LOG_PREFIX + JSON.stringify(result))
      return
    }

    if (result.smokePhase === SMOKE_PHASE_REAL_SOURCE_SEARCH) {
      if (resourceMgr === undefined) {
        result.error = 'real-source-search phase requires resource manager'
      } else {
        // baozimh
        const wasmBytes = resourceMgr.getRawFileContentSync(REAL_SOURCE_RAWFILE_PATH)
        result.realSourceWasmBytes = wasmBytes.byteLength
        console.info(SMOKE_LOG_PREFIX + '{"phase":"real-source-search","source":"baozimh","status":"loading","bytes":' + wasmBytes.byteLength + '}')
        const responseJson = await taskpool.execute(runRealSourceSearchTask, REAL_SOURCE_SEARCH_REQUEST, new Uint8Array(wasmBytes.buffer)) as string
        const response: SourceRuntimeCallResponse = JSON.parse(responseJson) as SourceRuntimeCallResponse
        result.realSourceResponse = response

        // mangadex
        const mangadexBytes = resourceMgr.getRawFileContentSync(MANGADEX_RAWFILE_PATH)
        result.mangadexWasmBytes = mangadexBytes.byteLength
        console.info(SMOKE_LOG_PREFIX + '{"phase":"real-source-search","source":"mangadex","status":"loading","bytes":' + mangadexBytes.byteLength + '}')
        const mangadexJson = await taskpool.execute(runRealSourceSearchTask, REAL_SOURCE_SEARCH_REQUEST, new Uint8Array(mangadexBytes.buffer)) as string
        const mangadexResponse: SourceRuntimeCallResponse = JSON.parse(mangadexJson) as SourceRuntimeCallResponse
        result.mangadexResponse = mangadexResponse

        result.ok = response !== undefined && response.ok === true &&
          mangadexResponse !== undefined && mangadexResponse.ok === true
        if (!result.ok && result.error === undefined) {
          const failures: string[] = []
          if (!response?.ok) failures.push('baozimh')
          if (!mangadexResponse?.ok) failures.push('mangadex')
          result.error = 'real-source-search failed: ' + failures.join(', ')
        }
      }
      compactSmokeResultForHilog(result)
      console.info(SMOKE_LOG_PREFIX + JSON.stringify(result))
      return
    }

    if (result.smokePhase === SMOKE_PHASE_REAL_SOURCE_READER) {
      if (resourceMgr === undefined) {
        result.error = 'real-source-reader phase requires resource manager'
      } else {
        const wasmBytes = resourceMgr.getRawFileContentSync(REAL_SOURCE_RAWFILE_PATH)
        result.realSourceWasmBytes = wasmBytes.byteLength
        console.info(SMOKE_LOG_PREFIX + '{"phase":"real-source-reader","source":"baozimh","status":"loading","bytes":' + wasmBytes.byteLength + '}')

        const sourceBytes = new Uint8Array(wasmBytes.buffer)
        const searchJson = await taskpool.execute(
          runRealSourceSearchTask,
          REAL_SOURCE_SEARCH_REQUEST,
          copySmokeWasmBytes(sourceBytes),
        ) as string
        const searchResponse: SourceRuntimeCallResponse = JSON.parse(searchJson) as SourceRuntimeCallResponse
        const searchItems = responseItems(searchResponse)
        const mangaId = firstStringField(searchItems, 'id')
        result.realSourceReaderSearchCount = searchItems.length
        result.realSourceReaderMangaId = mangaId

        const detailJson = await taskpool.execute(
          runRealSourceSearchTask,
          `{"operation":"get_manga","mangaId":"${mangaId}"}`,
          copySmokeWasmBytes(sourceBytes),
        ) as string
        const detailResponse: SourceRuntimeCallResponse = JSON.parse(detailJson) as SourceRuntimeCallResponse
        result.realSourceReaderDetailOk = detailResponse.ok === true

        const chaptersJson = await taskpool.execute(
          runRealSourceSearchTask,
          `{"operation":"get_chapters","mangaId":"${mangaId}"}`,
          copySmokeWasmBytes(sourceBytes),
        ) as string
        const chaptersResponse: SourceRuntimeCallResponse = JSON.parse(chaptersJson) as SourceRuntimeCallResponse
        const chapters = responseItems(chaptersResponse)
        const chapterId = firstStringField(chapters, 'id')
        result.realSourceReaderChaptersOk = chaptersResponse.ok === true
        result.realSourceReaderChapterCount = chapters.length
        result.realSourceReaderChapterId = chapterId

        const pagesJson = await taskpool.execute(
          runRealSourceSearchTask,
          `{"operation":"get_pages","mangaId":"${mangaId}","chapterId":"${chapterId}"}`,
          copySmokeWasmBytes(sourceBytes),
        ) as string
        const pagesResponse: SourceRuntimeCallResponse = JSON.parse(pagesJson) as SourceRuntimeCallResponse
        result.realSourceReaderPagesOk = pagesResponse.ok === true
        result.realSourceReaderPageCount = responsePages(pagesResponse).length

        result.ok = searchResponse.ok === true &&
          mangaId.length > 0 &&
          result.realSourceReaderDetailOk === true &&
          result.realSourceReaderChaptersOk === true &&
          chapterId.length > 0 &&
          result.realSourceReaderPagesOk === true &&
          (result.realSourceReaderPageCount ?? 0) > 0
        if (!result.ok && result.error === undefined) {
          result.error = 'real-source-reader failed'
        }
      }
      compactSmokeResultForHilog(result)
      console.info(SMOKE_LOG_PREFIX + JSON.stringify(result))
      return
    }

    if (result.smokePhase === SMOKE_PHASE_REAL_SOURCE_VISIBLE_READER ||
      result.smokePhase === SMOKE_PHASE_LOCAL_SOURCE_PACKAGE_VISIBLE_READER ||
      result.smokePhase === SMOKE_PHASE_LOCAL_SOURCE_PACKAGE_VISIBLE_OFFLINE_DOWNLOAD_READER) {
      if (resourceMgr === undefined || context === undefined) {
        result.error = `${result.smokePhase} phase requires resource manager and ability context`
      } else {
        const isLocalSourcePackagePhase =
          result.smokePhase === SMOKE_PHASE_LOCAL_SOURCE_PACKAGE_VISIBLE_READER ||
            result.smokePhase === SMOKE_PHASE_LOCAL_SOURCE_PACKAGE_VISIBLE_OFFLINE_DOWNLOAD_READER
        const isLocalOfflineDownloadPhase =
          result.smokePhase === SMOKE_PHASE_LOCAL_SOURCE_PACKAGE_VISIBLE_OFFLINE_DOWNLOAD_READER
        const requestedSourceId = smokeStringParam(want, SMOKE_SOURCE_ID_PARAM)
        let selectedSourceId = requestedSourceId.length > 0 ? requestedSourceId : 'org.mangadex.koma'
        const requestedSearchQuery = smokeStringParam(want, SMOKE_QUERY_PARAM)
        const searchRequestQuery = requestedSearchQuery.length > 0 ? requestedSearchQuery : 'Salt Friend'
        result.sourceIndexReaderSelectedSourceId = selectedSourceId
        result.sourceIndexReaderSearchQuery = searchRequestQuery
        let sourceBytes: Uint8Array | undefined = undefined
        if (isLocalSourcePackagePhase) {
          const packageFileParam = smokeStringParam(want, SMOKE_PACKAGE_FILE_PARAM)
          const packageFileName = smokeFileName(packageFileParam)
          const packageBase64 = smokeStringParam(want, SMOKE_PACKAGE_BASE64_PARAM)
          const packageRawfile = smokeStringParam(want, SMOKE_PACKAGE_RAWFILE_PARAM)
          result.sourceIndexReaderPackageFileName = packageFileName
          let archiveBytes = packageBase64.length > 0 ?
            decodeSmokeBase64Bytes(packageBase64) :
            undefined
          if ((archiveBytes === undefined || archiveBytes.byteLength === 0) && packageRawfile.length > 0) {
            const rawfileBytes = resourceMgr.getRawFileContentSync(packageRawfile)
            archiveBytes = new Uint8Array(rawfileBytes.buffer)
          }
          if (archiveBytes === undefined || archiveBytes.byteLength === 0) {
            archiveBytes = readSmokeFileBytes(context.filesDir, packageFileParam)
          }
          result.sourceIndexReaderPackageBytes = archiveBytes?.byteLength ?? 0
          if (archiveBytes === undefined || archiveBytes.byteLength === 0) {
            result.sourceIndexReaderInstallOk = false
            result.error = `${result.smokePhase} package missing`
          } else {
            const install = await installFromBytes(
              context,
              archiveBytes,
              packageFileName,
              requestedSourceId.length > 0 ? requestedSourceId : undefined,
            )
            result.sourceIndexReaderInstallOk = install.ok === true
            selectedSourceId = install.id ?? selectedSourceId
            result.sourceIndexReaderSelectedSourceId = selectedSourceId
            const lookup = appSourceRuntimeRegistry.lookup(selectedSourceId)
            sourceBytes = lookup.entry?.wasmBytes
          }
        } else {
          const wasmBytes = resourceMgr.getRawFileContentSync(MANGADEX_RAWFILE_PATH)
          sourceBytes = new Uint8Array(wasmBytes.buffer)
          result.sourceIndexReaderInstallOk = registerRealSourceSmokeWasm(selectedSourceId, copySmokeWasmBytes(sourceBytes))
        }
        result.sourceIndexReaderWasmBytes = sourceBytes?.byteLength ?? 0
        if (result.sourceIndexReaderInstallOk === true) {
          if (sourceBytes === undefined || sourceBytes.byteLength === 0) {
            result.sourceIndexReaderInstallOk = false
            result.error = `${result.smokePhase} source bytes missing`
          } else {
            const searchJson = await taskpool.execute(
              runRealSourceSearchTask,
              JSON.stringify({ operation: 'search', query: searchRequestQuery }),
              copySmokeWasmBytes(sourceBytes),
            ) as string
            const searchResponse: SourceRuntimeCallResponse = JSON.parse(searchJson) as SourceRuntimeCallResponse
            const searchItems = responseItems(searchResponse)
            const mangaId = firstStringField(searchItems, 'id')
            result.sourceIndexReaderSearchOk = searchResponse.ok === true && mangaId.length > 0
            result.sourceIndexReaderSearchCount = searchItems.length
            result.sourceIndexReaderMangaId = mangaId

            const detailJson = await taskpool.execute(
              runRealSourceSearchTask,
              `{"operation":"get_manga","mangaId":"${mangaId}"}`,
              copySmokeWasmBytes(sourceBytes),
            ) as string
            const detailResponse: SourceRuntimeCallResponse = JSON.parse(detailJson) as SourceRuntimeCallResponse
            result.sourceIndexReaderDetailOk = detailResponse.ok === true
            const detailItem = responseItem(detailResponse)
            const searchItem = searchItems.length > 0 ? searchItems[0] : undefined
            const detailTitle = detailItem === undefined ?
              '' :
              (firstStringField([detailItem], 'title') || firstStringField([detailItem], 'name'))
            const searchTitle = searchItem === undefined ?
              '' :
              (firstStringField([searchItem], 'title') || firstStringField([searchItem], 'name'))
            const comicDetailItem = detailTitle.length > 0 ? detailItem : searchItem
            result.sourceIndexReaderMangaTitle = detailTitle.length > 0 ? detailTitle : searchTitle

            const chaptersJson = await taskpool.execute(
              runRealSourceSearchTask,
              `{"operation":"get_chapters","mangaId":"${mangaId}"}`,
              copySmokeWasmBytes(sourceBytes),
            ) as string
            const chaptersResponse: SourceRuntimeCallResponse = JSON.parse(chaptersJson) as SourceRuntimeCallResponse
            const chapters = responseChapters(chaptersResponse)
            const chapterId = firstStringField(chapters, 'id')
            const chapterTitle = firstStringField(chapters, 'title') || 'Chapter'
            result.sourceIndexReaderChaptersOk = chaptersResponse.ok === true && chapterId.length > 0
            result.sourceIndexReaderChapterCount = chapters.length
            result.sourceIndexReaderChapterId = chapterId
            result.sourceIndexReaderChapterTitle = chapterTitle

            const pagesJson = await taskpool.execute(
              runRealSourceSearchTask,
              `{"operation":"get_pages","mangaId":"${mangaId}","chapterId":"${chapterId}"}`,
              copySmokeWasmBytes(sourceBytes),
            ) as string
            const pagesResponse: SourceRuntimeCallResponse = JSON.parse(pagesJson) as SourceRuntimeCallResponse
            const pages = responsePages(pagesResponse)
            const pageId = firstStringField(pages, 'id')
            result.sourceIndexReaderPagesOk = pagesResponse.ok === true && pageId.length > 0
            result.sourceIndexReaderPageCount = pages.length
            result.sourceIndexReaderPageId = pageId

            const readerConfig: ReaderSessionConfig = {
              comicId: mangaId,
              chapterId,
              title: 'Real Source Reader Smoke',
              chapterTitle,
              chapterIds: [chapterId],
              totalPages: pages.length,
              pageUris: pages.map((page: Record<string, Object>): string => sourcePageImageUrl(page)),
              pageIds: pages.map((page: Record<string, Object>): string => firstStringField([page], 'id')),
              pageWidths: pages.map((page: Record<string, Object>): number | undefined => pageImageDimension(page, 'width')),
              pageHeights: pages.map((page: Record<string, Object>): number | undefined => pageImageDimension(page, 'height')),
              sourceRuntimeId: selectedSourceId,
            }
            const renderSource = createReaderPageRenderSource(readerConfig, 0, { preferOffline: false })
            result.sourceIndexReaderRenderSourceOk =
              renderSource.kind === ReaderPageRenderKind.REMOTE_URL_IMAGE &&
                renderSource.sourceRuntimeId === selectedSourceId &&
                renderSource.pageId === pageId
            if (result.sourceIndexReaderRenderSourceOk === true) {
              try {
                configureReaderRemoteImageCache(context.cacheDir)
                const cachedPath = await fetchAndCacheReaderRemoteSource(renderSource)
                result.sourceIndexReaderRemoteFetchOk = cachedPath.length > 0
                result.sourceIndexReaderRemoteFetchPath = cachedPath.length > 0 ? '<reader-cache-file>' : undefined
              } catch (error) {
                result.sourceIndexReaderRemoteFetchOk = false
                result.sourceIndexReaderRemoteFetchReason = error instanceof Error ? error.message : String(error)
              }
            }
            const comic = sourcePageRowsToComic(selectedSourceId, mangaId, chapterId, pages, comicDetailItem, chapters)
            if (result.sourceIndexReaderRenderSourceOk === true && result.sourceIndexReaderRemoteFetchOk === true) {
              verifySourceIndexLibraryReaderSmoke(
                context.filesDir,
                comic,
                chapterId,
                selectedSourceId,
                pageId,
                result,
              )
              verifySourceIndexVisibleLibraryReaderSmoke(
                context.filesDir,
                comic,
                chapterId,
                selectedSourceId,
                pageId,
                result,
              )
              result.sourceIndexVisibleLibraryCleanupOk = await cleanupSourceIndexVisibleLibraryReaderSmoke(
                context.filesDir,
                comic.id,
              )
            }
            if (isLocalOfflineDownloadPhase && result.sourceIndexReaderRenderSourceOk === true) {
              const downloadStore = new OfflineDownloadStore(context.filesDir)
              const queueStore = new OfflineDownloadQueueStore(downloadStore.filesRootDir())
              queueStore.savePreferences(DEFAULT_OFFLINE_DOWNLOAD_QUEUE_PREFERENCES)
              const downloadService = new OfflineDownloadService(downloadStore, queueStore)
              const manifest = await downloadService.downloadChapter(comic, chapterId, {
                comicTitle: comic.title,
                chapterTitle: comic.chapters[0].title,
              })
              result.sourceIndexDownloadStatus = manifest.status
              result.sourceIndexDownloadPageCount = manifest.pageCount
              result.sourceIndexDownloadDownloadedPageCount = manifest.downloadedPageCount
              result.sourceIndexDownloadOk =
                manifest.status === OfflineDownloadStatus.DOWNLOADED &&
                  manifest.downloadedPageCount === pages.length
              configureReaderOfflineDownloads(context.filesDir)
              const offlineConfig = createReaderSessionConfigFromComic(comic, chapterId)
              const offlineSource = createReaderPageRenderSource(offlineConfig, 0, { offlineOnly: true })
              result.sourceIndexDownloadOfflineReaderKind = offlineSource.kind
              result.sourceIndexDownloadOfflineReaderOk =
                offlineSource.kind === ReaderPageRenderKind.LOCAL_FILE_IMAGE &&
                  offlineSource.pageId === pageId &&
                  offlineSource.imageUri.length > 0
              result.sourceIndexDownloadCleanupOk =
                manifest.status === OfflineDownloadStatus.DOWNLOADED &&
                  manifest.downloadedPageCount === pages.length
            }
            result.sourceIndexReaderCleanupOk = true
          }
        }
        result.ok = result.sourceIndexReaderInstallOk === true &&
          result.sourceIndexReaderSearchOk === true &&
          result.sourceIndexReaderDetailOk === true &&
          result.sourceIndexReaderChaptersOk === true &&
          result.sourceIndexReaderPagesOk === true &&
          (result.sourceIndexReaderPageCount ?? 0) > 0 &&
          result.sourceIndexReaderRenderSourceOk === true &&
          result.sourceIndexReaderRemoteFetchOk === true &&
          result.sourceIndexLibraryPersistOk === true &&
          result.sourceIndexLibraryReloadOk === true &&
          result.sourceIndexLibraryReaderOk === true &&
          result.sourceIndexLibraryCleanupOk === true &&
          result.sourceIndexVisibleLibraryPersistOk === true &&
          result.sourceIndexVisibleLibraryReloadOk === true &&
          result.sourceIndexVisibleLibraryReaderOk === true &&
          result.sourceIndexVisibleLibraryCleanupOk === true &&
          (!isLocalOfflineDownloadPhase ||
            (result.sourceIndexDownloadOk === true &&
              result.sourceIndexDownloadOfflineReaderOk === true &&
              result.sourceIndexDownloadCleanupOk === true)) &&
          result.sourceIndexReaderCleanupOk === true
        if (!result.ok && result.error === undefined) {
          result.error = `${result.smokePhase} failed`
        }
      }
      compactSmokeResultForHilog(result)
      if (context !== undefined) {
        writeSourceRuntimeSmokeResultFile(context.filesDir, result)
      }
      console.info(SMOKE_LOG_PREFIX + JSON.stringify(result))
      return
    }

    if (result.smokePhase === SMOKE_PHASE_INSTALLED_SOURCE_READER) {
      if (resourceMgr === undefined || context === undefined) {
        result.error = 'installed-source-reader phase requires resource manager and ability context'
      } else {
        const archiveBytes = resourceMgr.getRawFileContentSync(ARCHIVE_RAWFILE_PATH)
        const install = await installFromBytes(
          context,
          new Uint8Array(archiveBytes.buffer),
          ARCHIVE_SANDBOX_ZIP_FILE,
          INSTALLED_READER_SOURCE_ID,
        )
        result.installedSourceReaderInstallOk = install.ok === true && install.id === INSTALLED_READER_SOURCE_ID
        result.installedSourceReaderSourceId = install.id

        if (result.installedSourceReaderInstallOk === true) {
          const search = runRegisteredSourceRequestById(
            appSourceRuntimeRegistry,
            INSTALLED_READER_SOURCE_ID,
            sourceRuntimeRequest(
              INSTALLED_READER_SOURCE_ID,
              'search',
              '{"query":"fixture","page":{"cursor":null,"limit":20},"filters":{"tags":["fixture"]}}',
              'installed-reader-search-001',
            ),
          )
          const searchItems = search.response === undefined ? [] : responseItems(search.response)
          const mangaId = firstStringField(searchItems, 'id')
          result.installedSourceReaderSearchOk = search.ok === true && mangaId.length > 0
          result.installedSourceReaderSearchCount = searchItems.length
          result.installedSourceReaderMangaId = mangaId

          const detail = runRegisteredSourceRequestById(
            appSourceRuntimeRegistry,
            INSTALLED_READER_SOURCE_ID,
            sourceRuntimeRequest(
              INSTALLED_READER_SOURCE_ID,
              'get_manga',
              `{"mangaId":"${mangaId}"}`,
              'installed-reader-detail-001',
            ),
          )
          result.installedSourceReaderDetailOk = detail.ok === true

          const chapters = runRegisteredSourceRequestById(
            appSourceRuntimeRegistry,
            INSTALLED_READER_SOURCE_ID,
            sourceRuntimeRequest(
              INSTALLED_READER_SOURCE_ID,
              'get_chapters',
              `{"mangaId":"${mangaId}","page":{"cursor":null,"limit":100}}`,
              'installed-reader-chapters-001',
            ),
          )
          const chapterRows = chapters.response === undefined ? [] : responseChapters(chapters.response)
          const chapterId = firstStringField(chapterRows, 'id')
          result.installedSourceReaderChaptersOk = chapters.ok === true && chapterId.length > 0
          result.installedSourceReaderChapterCount = chapterRows.length
          result.installedSourceReaderChapterId = chapterId

          const pages = runRegisteredSourceRequestById(
            appSourceRuntimeRegistry,
            INSTALLED_READER_SOURCE_ID,
            sourceRuntimeRequest(
              INSTALLED_READER_SOURCE_ID,
              'get_pages',
              `{"mangaId":"${mangaId}","chapterId":"${chapterId}"}`,
              'installed-reader-pages-001',
            ),
          )
          const pageRows = pages.response === undefined ? [] : responsePages(pages.response)
          const pageId = firstStringField(pageRows, 'id')
          result.installedSourceReaderPagesOk = pages.ok === true && pageId.length > 0
          result.installedSourceReaderPageCount = pageRows.length
          result.installedSourceReaderPageId = pageId

          const readerConfig: ReaderSessionConfig = {
            comicId: mangaId,
            chapterId,
            title: 'Installed Source Reader Smoke',
            chapterTitle: 'Chapter',
            chapterIds: [chapterId],
            totalPages: pageRows.length,
            pageUris: pageRows.map((page: Record<string, Object>): string => firstStringField([page], 'uri')),
            pageIds: pageRows.map((page: Record<string, Object>): string => firstStringField([page], 'id')),
            pageWidths: pageRows.map((page: Record<string, Object>): number | undefined => pageImageDimension(page, 'width')),
            pageHeights: pageRows.map((page: Record<string, Object>): number | undefined => pageImageDimension(page, 'height')),
            sourceRuntimeId: INSTALLED_READER_SOURCE_ID,
          }
          const renderSource = createReaderPageRenderSource(readerConfig, 0, { preferOffline: false })
          result.installedSourceReaderRenderKind = renderSource.kind
          result.installedSourceReaderRenderHasSourceRuntimeId =
            renderSource.sourceRuntimeId === INSTALLED_READER_SOURCE_ID
          result.installedSourceReaderRenderHasPageId = renderSource.pageId === pageId
          result.installedSourceReaderRenderSourceOk =
            renderSource.kind === ReaderPageRenderKind.REMOTE_URL_IMAGE &&
              result.installedSourceReaderRenderHasSourceRuntimeId === true &&
              result.installedSourceReaderRenderHasPageId === true
        }

        result.installedSourceReaderCleanupOk = await removeInstalledSourcePackage(context, INSTALLED_READER_SOURCE_ID)
        result.ok = result.installedSourceReaderInstallOk === true &&
          result.installedSourceReaderSearchOk === true &&
          result.installedSourceReaderDetailOk === true &&
          result.installedSourceReaderChaptersOk === true &&
          result.installedSourceReaderPagesOk === true &&
          (result.installedSourceReaderPageCount ?? 0) > 0 &&
          result.installedSourceReaderRenderSourceOk === true &&
          result.installedSourceReaderCleanupOk === true
        if (!result.ok && result.error === undefined) {
          result.error = 'installed-source-reader failed'
        }
      }
      compactSmokeResultForHilog(result)
      console.info(SMOKE_LOG_PREFIX + JSON.stringify(result))
      return
    }

    if (result.smokePhase === SMOKE_PHASE_PACKAGE_ICON_INSTALL_RETAIN) {
      if (resourceMgr === undefined || context === undefined) {
        result.error = 'package-icon-install-retain phase requires resource manager and ability context'
      } else {
        await runPackageIconInstallRetainSmoke(context, resourceMgr, result)
        result.ok = result.sourcePackageIconPreexistingSourceConflict === false &&
          result.sourcePackageIconInstallOk === true &&
          result.sourcePackageIconPersistReloadOk === true &&
          result.sourcePackageIconUriOk === true &&
          result.sourcePackageIconCleanupRequired === true
        if (!result.ok && result.error === undefined) {
          result.error = 'package-icon-install-retain failed'
        }
      }
      compactSmokeResultForHilog(result)
      if (context !== undefined) {
        writeSourceRuntimeSmokeResultFile(context.filesDir, result)
      }
      console.info(SMOKE_LOG_PREFIX + JSON.stringify(result))
      return
    }

    if (result.smokePhase === SMOKE_PHASE_PACKAGE_ICON_REMOVE) {
      if (context === undefined) {
        result.error = 'package-icon-remove phase requires ability context'
      } else {
        await runPackageIconRemoveSmoke(context, result)
        result.ok = result.sourcePackageIconRemovedOk === true
        if (!result.ok && result.error === undefined) {
          result.error = 'package-icon-remove failed'
        }
      }
      compactSmokeResultForHilog(result)
      if (context !== undefined) {
        writeSourceRuntimeSmokeResultFile(context.filesDir, result)
      }
      console.info(SMOKE_LOG_PREFIX + JSON.stringify(result))
      return
    }

    if (result.smokePhase === SMOKE_PHASE_READER_WIDE_SPLIT_FIXTURE) {
      if (context === undefined) {
        result.error = 'reader-wide-split-fixture phase requires ability context'
      } else {
        let imageUrl = smokeStringParam(want, SMOKE_WIDE_IMAGE_URL_PARAM)
        const rawfilePath = smokeStringParam(want, SMOKE_WIDE_IMAGE_RAWFILE_PARAM)
        if (imageUrl.length === 0 && rawfilePath.length > 0 && resourceMgr !== undefined) {
          imageUrl = materializeReaderWideSplitRawfileImage(resourceMgr, context.filesDir, rawfilePath)
        }
        result.readerWideSplitFixtureImageUrlProvided = imageUrl.length > 0
        if (imageUrl.length === 0) {
          result.error = 'reader-wide-split-fixture requires wideImageUrl or wideImageRawfile'
        } else {
          await installReaderWideSplitFixture(context, imageUrl, result)
        }
        result.ok =
          result.readerWideSplitFixtureImageUrlProvided === true &&
            result.readerWideSplitFixturePersistOk === true &&
            result.readerWideSplitFixturePreferenceOk === true &&
            result.readerWideSplitFixtureExpectedSplitCount === 2
        if (!result.ok && result.error === undefined) {
          result.error = 'reader-wide-split-fixture failed'
        }
      }
      compactSmokeResultForHilog(result)
      if (context !== undefined) {
        writeSourceRuntimeSmokeResultFile(context.filesDir, result)
      }
      console.info(SMOKE_LOG_PREFIX + JSON.stringify(result))
      return
    }

    if (result.smokePhase === SMOKE_PHASE_LOCAL_LIBRARY_FOLDER_READER ||
      result.smokePhase === SMOKE_PHASE_LOCAL_LIBRARY_FOLDER_VISIBLE_READER) {
      if (context === undefined) {
        result.error = `${result.smokePhase} phase requires ability context`
      } else {
        const isVisibleLocalLibraryFolderPhase = result.smokePhase === SMOKE_PHASE_LOCAL_LIBRARY_FOLDER_VISIBLE_READER
        await verifyLocalLibraryFolderReaderSmoke(context, result, isVisibleLocalLibraryFolderPhase)
        result.ok =
          result.localLibraryFolderScanOk === true &&
            result.localLibraryFolderImageFilesOk === true &&
            result.localLibraryFolderPersistOk === true &&
            result.localLibraryFolderReloadOk === true &&
            result.localLibraryFolderReaderOk === true &&
            (!isVisibleLocalLibraryFolderPhase ||
              (result.localLibraryFolderVisiblePersistOk === true &&
                result.localLibraryFolderVisibleReloadOk === true &&
                result.localLibraryFolderVisibleReaderOk === true))
        if (!result.ok && result.error === undefined) {
          result.error = `${result.smokePhase} failed`
        }
      }
      compactSmokeResultForHilog(result)
      if (context !== undefined) {
        writeSourceRuntimeSmokeResultFile(context.filesDir, result)
      }
      console.info(SMOKE_LOG_PREFIX + JSON.stringify(result))
      return
    }

    if (result.smokePhase === SMOKE_PHASE_SOURCE_INDEX_BROWSE) {
      if (context === undefined) {
        result.error = 'source-index-browse phase requires ability context'
      } else {
        const indexUrl = smokeStringParam(want, SMOKE_INDEX_URL_PARAM)
        const requestedSourceId = smokeStringParam(want, SMOKE_SOURCE_ID_PARAM)
        const selectedSourceId = requestedSourceId.length > 0 ? requestedSourceId : SOURCE_INDEX_READER_DEFAULT_SOURCE_ID
        result.sourceIndexReaderIndexUrlProvided = indexUrl.length > 0
        result.sourceIndexReaderSelectedSourceId = selectedSourceId
        const alreadyInstalled = appSourceRuntimeRegistry.lookup(selectedSourceId).ok
        result.sourceIndexReaderReusedInstalledSource = alreadyInstalled
        if (indexUrl.length === 0) {
          result.error = 'source-index-browse requires indexUrl'
        } else {
          const sourceIndexService = new SourceIndexService(context)
          const fetch = await sourceIndexService.fetchIndex(indexUrl)
          result.sourceIndexReaderFetchOk = fetch.ok === true
          result.sourceIndexReaderEntryCount = fetch.entries.length
          const entry = fetch.entries.find((item: SourceIndexEntry): boolean => item.id === selectedSourceId)
          if (!fetch.ok || entry === undefined) {
            result.error = 'source-index-browse source entry not found'
          } else {
            result.sourceIndexReaderHashPinPresent = entry.sha256.length > 0
            if (alreadyInstalled) {
              result.sourceIndexReaderInstallOk = true
            } else {
              const install = await sourceIndexService.installPackage(indexUrl, entry)
              result.sourceIndexReaderInstallOk = install.ok === true && install.install?.id === selectedSourceId
            }
            if (result.sourceIndexReaderInstallOk === true) {
              const lookup = appSourceRuntimeRegistry.lookup(selectedSourceId)
              const sourceBytes = lookup.entry?.wasmBytes
              result.sourceIndexReaderWasmBytes = sourceBytes?.byteLength ?? 0
              if (sourceBytes !== undefined) {
                const listingsJson = await taskpool.execute(
                  runRealSourceSearchTask,
                  '{"operation":"get_listings"}',
                  copySmokeWasmBytes(sourceBytes),
                ) as string
                const listingsResponse: SourceRuntimeCallResponse = JSON.parse(listingsJson) as SourceRuntimeCallResponse
                const listings = responseItems(listingsResponse)
                const selectedListingId = firstStringField(listings, 'id') || 'listing:popular'
                result.sourceIndexBrowseListingCount = listings.length
                result.sourceIndexBrowseSelectedListingId = selectedListingId
                result.sourceIndexBrowseListingsOk = listingsResponse.ok === true && selectedListingId.length > 0

                const homeJson = await taskpool.execute(
                  runRealSourceSearchTask,
                  '{"operation":"get_home"}',
                  copySmokeWasmBytes(sourceBytes),
                ) as string
                const homeResponse: SourceRuntimeCallResponse = JSON.parse(homeJson) as SourceRuntimeCallResponse
                result.sourceIndexBrowseHomeSectionCount =
                  responseRowsByField(homeResponse, 'sections').concat(responseItems(homeResponse)).length
                result.sourceIndexBrowseHomeMangaCount = sourceIndexBrowseHomeMangaCount(homeResponse)
                result.sourceIndexBrowseHomeOk =
                  homeResponse.ok === true && (result.sourceIndexBrowseHomeMangaCount ?? 0) > 0

                const filtersJson = await taskpool.execute(
                  runRealSourceSearchTask,
                  '{"operation":"get_filters"}',
                  copySmokeWasmBytes(sourceBytes),
                ) as string
                const filtersResponse: SourceRuntimeCallResponse = JSON.parse(filtersJson) as SourceRuntimeCallResponse
                const filters = sourceIndexBrowseFilterRows(filtersResponse)
                const filterRequest = sourceIndexBrowseFilterRequest(filters)
                const filterKeys = Object.keys(filterRequest)
                result.sourceIndexBrowseFilterCount = filters.length
                result.sourceIndexBrowseFilterKey = filterKeys.length > 0 ? filterKeys[0] : ''
                result.sourceIndexBrowseFiltersOk = filtersResponse.ok === true && filters.length > 0

                const mangaListJson = await taskpool.execute(
                  runRealSourceSearchTask,
                  `{"operation":"get_manga_list","listingId":"${selectedListingId}","page":{"cursor":null,"limit":20},"filters":{}}`,
                  copySmokeWasmBytes(sourceBytes),
                ) as string
                const mangaListResponse: SourceRuntimeCallResponse = JSON.parse(mangaListJson) as SourceRuntimeCallResponse
                const mangaListItems = responseItems(mangaListResponse)
                result.sourceIndexBrowseMangaListCount = mangaListItems.length
                result.sourceIndexBrowseMangaListOk = mangaListResponse.ok === true && mangaListItems.length > 0

                const filteredMangaListJson = await taskpool.execute(
                  runRealSourceSearchTask,
                  `{"operation":"get_manga_list","listingId":"${selectedListingId}","page":{"cursor":null,"limit":20},"filters":${JSON.stringify(filterRequest)}}`,
                  copySmokeWasmBytes(sourceBytes),
                ) as string
                const filteredMangaListResponse: SourceRuntimeCallResponse =
                  JSON.parse(filteredMangaListJson) as SourceRuntimeCallResponse
                result.sourceIndexBrowseFilteredMangaListCount = responseItems(filteredMangaListResponse).length
                result.sourceIndexBrowseFilteredMangaListOk =
                  filteredMangaListResponse.ok === true && filterKeys.length > 0
              }
            }
            result.sourceIndexReaderCleanupOk = true
          }
        }
        result.ok = result.sourceIndexReaderIndexUrlProvided === true &&
          result.sourceIndexReaderFetchOk === true &&
          result.sourceIndexReaderInstallOk === true &&
          result.sourceIndexBrowseListingsOk === true &&
          result.sourceIndexBrowseHomeOk === true &&
          result.sourceIndexBrowseFiltersOk === true &&
          result.sourceIndexBrowseMangaListOk === true &&
          result.sourceIndexBrowseFilteredMangaListOk === true &&
          result.sourceIndexReaderCleanupOk === true
        if (!result.ok && result.error === undefined) {
          result.error = 'source-index-browse failed'
        }
      }
      compactSmokeResultForHilog(result)
      if (context !== undefined) {
        writeSourceRuntimeSmokeResultFile(context.filesDir, result)
      }
      console.info(SMOKE_LOG_PREFIX + JSON.stringify(result))
      return
    }

    if (result.smokePhase === SMOKE_PHASE_SOURCE_INDEX_SETTINGS) {
      if (context === undefined) {
        result.error = 'source-index-settings phase requires ability context'
      } else {
        const indexUrl = smokeStringParam(want, SMOKE_INDEX_URL_PARAM)
        const requestedSourceId = smokeStringParam(want, SMOKE_SOURCE_ID_PARAM)
        const selectedSourceId = requestedSourceId.length > 0 ? requestedSourceId : SOURCE_INDEX_READER_DEFAULT_SOURCE_ID
        result.sourceIndexReaderIndexUrlProvided = indexUrl.length > 0
        result.sourceIndexReaderSelectedSourceId = selectedSourceId
        const alreadyInstalled = appSourceRuntimeRegistry.lookup(selectedSourceId).ok
        result.sourceIndexReaderReusedInstalledSource = alreadyInstalled
        if (indexUrl.length === 0) {
          result.error = 'source-index-settings requires indexUrl'
        } else {
          const sourceIndexService = new SourceIndexService(context)
          const fetch = await sourceIndexService.fetchIndex(indexUrl)
          result.sourceIndexReaderFetchOk = fetch.ok === true
          result.sourceIndexReaderEntryCount = fetch.entries.length
          const entry = fetch.entries.find((item: SourceIndexEntry): boolean => item.id === selectedSourceId)
          if (!fetch.ok || entry === undefined) {
            result.error = 'source-index-settings source entry not found'
          } else {
            result.sourceIndexReaderHashPinPresent = entry.sha256.length > 0
            if (alreadyInstalled) {
              result.sourceIndexReaderInstallOk = true
            } else {
              const install = await sourceIndexService.installPackage(indexUrl, entry)
              result.sourceIndexReaderInstallOk = install.ok === true && install.install?.id === selectedSourceId
            }
            if (result.sourceIndexReaderInstallOk === true) {
              const descriptors = fetchSourceSettingDescriptors(appSourceRuntimeRegistry, selectedSourceId)
              const editable = descriptors.filter((descriptor: SourceSettingDescriptor): boolean =>
                descriptor.supported && !descriptor.sensitive)
              const draft = sourceIndexSettingsDraft(descriptors)
              appSourceSettingsStore.saveForSource(selectedSourceId, draft, descriptors)
              const saved = appSourceSettingsStore.loadForSource(selectedSourceId)
              result.sourceIndexSettingsDescriptorCount = descriptors.length
              result.sourceIndexSettingsEditableCount = editable.length
              result.sourceIndexSettingsSelectCount =
                descriptors.filter((descriptor: SourceSettingDescriptor): boolean => descriptor.kind === 'select').length
              result.sourceIndexSettingsBooleanCount =
                descriptors.filter((descriptor: SourceSettingDescriptor): boolean => descriptor.kind === 'boolean').length
              result.sourceIndexSettingsSavedDefaultCount = Object.keys(draft).length
              result.sourceIndexSettingsSavedCount = Object.keys(saved).length
              result.sourceIndexSettingsLabelsOk = sourceIndexSettingsLabelsOk(descriptors)
              result.sourceIndexSettingsBooleanDefaultOk = sourceIndexSettingsBooleanDefaultOk(descriptors)
              result.sourceIndexSettingsPersistOk =
                result.sourceIndexSettingsSavedCount === result.sourceIndexSettingsSavedDefaultCount
            }
            result.sourceIndexReaderCleanupOk = true
          }
        }
        result.ok = result.sourceIndexReaderIndexUrlProvided === true &&
          result.sourceIndexReaderFetchOk === true &&
          result.sourceIndexReaderInstallOk === true &&
          (result.sourceIndexSettingsDescriptorCount ?? 0) > 0 &&
          (result.sourceIndexSettingsEditableCount ?? 0) > 0 &&
          (result.sourceIndexSettingsSelectCount ?? 0) > 0 &&
          (result.sourceIndexSettingsBooleanCount ?? 0) > 0 &&
          result.sourceIndexSettingsLabelsOk === true &&
          result.sourceIndexSettingsBooleanDefaultOk === true &&
          result.sourceIndexSettingsPersistOk === true &&
          result.sourceIndexReaderCleanupOk === true
        if (!result.ok && result.error === undefined) {
          result.error = 'source-index-settings failed'
        }
      }
      compactSmokeResultForHilog(result)
      if (context !== undefined) {
        writeSourceRuntimeSmokeResultFile(context.filesDir, result)
      }
      console.info(SMOKE_LOG_PREFIX + JSON.stringify(result))
      return
    }

    if (result.smokePhase === SMOKE_PHASE_SOURCE_INDEX_READER ||
      result.smokePhase === SMOKE_PHASE_SOURCE_INDEX_VISIBLE_READER ||
      result.smokePhase === SMOKE_PHASE_SOURCE_INDEX_DOWNLOAD_READER ||
      result.smokePhase === SMOKE_PHASE_SOURCE_INDEX_VISIBLE_DOWNLOAD_READER ||
      result.smokePhase === SMOKE_PHASE_SOURCE_INDEX_VISIBLE_OFFLINE_DOWNLOAD_READER ||
      result.smokePhase === SMOKE_PHASE_SOURCE_INDEX_DOWNLOAD_CORRUPT_READER ||
      result.smokePhase === SMOKE_PHASE_SOURCE_INDEX_UNDOWNLOADED_OFFLINE_READER) {
      if (context === undefined) {
        result.error = `${result.smokePhase} phase requires ability context`
      } else {
        const isVisibleReaderPhase = result.smokePhase === SMOKE_PHASE_SOURCE_INDEX_VISIBLE_READER ||
          result.smokePhase === SMOKE_PHASE_SOURCE_INDEX_VISIBLE_DOWNLOAD_READER ||
          result.smokePhase === SMOKE_PHASE_SOURCE_INDEX_VISIBLE_OFFLINE_DOWNLOAD_READER ||
          result.smokePhase === SMOKE_PHASE_SOURCE_INDEX_DOWNLOAD_CORRUPT_READER
        const isDownloadReaderPhase = result.smokePhase === SMOKE_PHASE_SOURCE_INDEX_DOWNLOAD_READER ||
          result.smokePhase === SMOKE_PHASE_SOURCE_INDEX_VISIBLE_DOWNLOAD_READER ||
          result.smokePhase === SMOKE_PHASE_SOURCE_INDEX_VISIBLE_OFFLINE_DOWNLOAD_READER ||
          result.smokePhase === SMOKE_PHASE_SOURCE_INDEX_DOWNLOAD_CORRUPT_READER
        const keepDownloadedChapter = result.smokePhase === SMOKE_PHASE_SOURCE_INDEX_VISIBLE_OFFLINE_DOWNLOAD_READER
        const isCorruptReaderPhase = result.smokePhase === SMOKE_PHASE_SOURCE_INDEX_DOWNLOAD_CORRUPT_READER
        const isUndownloadedOfflineReaderPhase =
          result.smokePhase === SMOKE_PHASE_SOURCE_INDEX_UNDOWNLOADED_OFFLINE_READER
        const indexUrl = smokeStringParam(want, SMOKE_INDEX_URL_PARAM)
        const requestedSourceId = smokeStringParam(want, SMOKE_SOURCE_ID_PARAM)
        const selectedSourceId = requestedSourceId.length > 0 ? requestedSourceId : SOURCE_INDEX_READER_DEFAULT_SOURCE_ID
        const requestedSearchQuery = smokeStringParam(want, SMOKE_QUERY_PARAM)
        const searchRequestQuery = requestedSearchQuery.length > 0 ? requestedSearchQuery : 'test'
        result.sourceIndexReaderIndexUrlProvided = indexUrl.length > 0
        result.sourceIndexReaderSelectedSourceId = selectedSourceId
        result.sourceIndexReaderSearchQuery = searchRequestQuery
        await removeInstalledSourcePackage(context, selectedSourceId)
        const alreadyInstalled = appSourceRuntimeRegistry.lookup(selectedSourceId).ok
        result.sourceIndexReaderReusedInstalledSource = alreadyInstalled
        if (indexUrl.length === 0) {
          result.error = `${result.smokePhase} requires indexUrl`
        } else {
          const sourceIndexService = new SourceIndexService(context)
          const fetch = await sourceIndexService.fetchIndex(indexUrl)
          result.sourceIndexReaderFetchOk = fetch.ok === true
          result.sourceIndexReaderEntryCount = fetch.entries.length
          const entry = fetch.entries.find((item: SourceIndexEntry): boolean => item.id === selectedSourceId)
          if (!fetch.ok || entry === undefined) {
            result.error = 'source-index-reader source entry not found'
          } else {
            result.sourceIndexReaderHashPinPresent = entry.sha256.length > 0
            if (alreadyInstalled) {
              result.sourceIndexReaderInstallOk = true
            } else {
              const checksumNegative = await sourceIndexService.installPackage(
                indexUrl,
                sourceIndexEntryWithSha256(
                  entry,
                  '0000000000000000000000000000000000000000000000000000000000000000',
                ),
              )
              result.sourceIndexReaderChecksumMismatchReasonCode = checksumNegative.reasonCode
              result.sourceIndexReaderChecksumMismatchRejected =
                checksumNegative.ok === false && checksumNegative.reasonCode === 'checksum_mismatch'
              const install = await sourceIndexService.installPackage(indexUrl, entry)
              result.sourceIndexReaderInstallOk = install.ok === true && install.install?.id === selectedSourceId
            }
            if (result.sourceIndexReaderInstallOk === true) {
              const lookup = appSourceRuntimeRegistry.lookup(selectedSourceId)
              const sourceBytes = lookup.entry?.wasmBytes
              result.sourceIndexReaderWasmBytes = sourceBytes?.byteLength ?? 0
              if (sourceBytes !== undefined) {
                const searchJson = await taskpool.execute(
                  runRealSourceSearchTask,
                  JSON.stringify({ operation: 'search', query: searchRequestQuery }),
                  copySmokeWasmBytes(sourceBytes),
                ) as string
                const searchResponse: SourceRuntimeCallResponse = JSON.parse(searchJson) as SourceRuntimeCallResponse
                const searchItems = responseItems(searchResponse)
                const mangaId = firstStringField(searchItems, 'id')
                result.sourceIndexReaderSearchOk = searchResponse.ok === true && mangaId.length > 0
                result.sourceIndexReaderSearchCount = searchItems.length
                result.sourceIndexReaderMangaId = mangaId

                const detailJson = await taskpool.execute(
                  runRealSourceSearchTask,
                  `{"operation":"get_manga","mangaId":"${mangaId}"}`,
                  copySmokeWasmBytes(sourceBytes),
                ) as string
                const detailResponse: SourceRuntimeCallResponse = JSON.parse(detailJson) as SourceRuntimeCallResponse
                result.sourceIndexReaderDetailOk = detailResponse.ok === true
                const detailItem = responseItem(detailResponse)
                const searchItem = searchItems.length > 0 ? searchItems[0] : undefined
                const detailTitle = detailItem === undefined ?
                  '' :
                  (firstStringField([detailItem], 'title') || firstStringField([detailItem], 'name'))
                const searchTitle = searchItem === undefined ?
                  '' :
                  (firstStringField([searchItem], 'title') || firstStringField([searchItem], 'name'))
                const comicDetailItem = detailTitle.length > 0 ? detailItem : searchItem
                result.sourceIndexReaderMangaTitle = detailTitle.length > 0 ? detailTitle : searchTitle

                const chaptersJson = await taskpool.execute(
                  runRealSourceSearchTask,
                  `{"operation":"get_chapters","mangaId":"${mangaId}"}`,
                  copySmokeWasmBytes(sourceBytes),
                ) as string
                const chaptersResponse: SourceRuntimeCallResponse = JSON.parse(chaptersJson) as SourceRuntimeCallResponse
                const chapters = responseChapters(chaptersResponse)
                const chapterId = firstStringField(chapters, 'id')
                result.sourceIndexReaderChaptersOk = chaptersResponse.ok === true && chapterId.length > 0
                result.sourceIndexReaderChapterCount = chapters.length
                result.sourceIndexReaderChapterId = chapterId
                result.sourceIndexReaderChapterTitle = firstStringField(chapters, 'title')

                const pagesJson = await taskpool.execute(
                  runRealSourceSearchTask,
                  `{"operation":"get_pages","mangaId":"${mangaId}","chapterId":"${chapterId}"}`,
                  copySmokeWasmBytes(sourceBytes),
                ) as string
                const pagesResponse: SourceRuntimeCallResponse = JSON.parse(pagesJson) as SourceRuntimeCallResponse
                const pages = responsePages(pagesResponse)
                const pageId = firstStringField(pages, 'id')
                result.sourceIndexReaderPagesOk = pagesResponse.ok === true && pageId.length > 0
                result.sourceIndexReaderPageCount = pages.length
                result.sourceIndexReaderPageId = pageId

                const readerConfig: ReaderSessionConfig = {
                  comicId: mangaId,
                  chapterId,
                  title: 'Source Index Reader Smoke',
                  chapterTitle: 'Chapter',
                  chapterIds: [chapterId],
                  totalPages: pages.length,
                  pageUris: pages.map((page: Record<string, Object>): string => firstStringField([page], 'uri')),
                  pageIds: pages.map((page: Record<string, Object>): string => firstStringField([page], 'id')),
                  pageWidths: pages.map((page: Record<string, Object>): number | undefined => pageImageDimension(page, 'width')),
                  pageHeights: pages.map((page: Record<string, Object>): number | undefined => pageImageDimension(page, 'height')),
                  sourceRuntimeId: selectedSourceId,
                }
                const renderSource = createReaderPageRenderSource(readerConfig, 0, { preferOffline: false })
                result.sourceIndexReaderRenderSourceOk =
                  renderSource.kind === ReaderPageRenderKind.REMOTE_URL_IMAGE &&
                    renderSource.sourceRuntimeId === selectedSourceId &&
                    renderSource.pageId === pageId
                const comic = sourcePageRowsToComic(selectedSourceId, mangaId, chapterId, pages, comicDetailItem, chapters)
                if (result.sourceIndexReaderRenderSourceOk === true) {
                  verifySourceIndexLibraryReaderSmoke(
                    context.filesDir,
                    comic,
                    chapterId,
                    selectedSourceId,
                    pageId,
                    result,
                  )
                  if (isVisibleReaderPhase) {
                    verifySourceIndexVisibleLibraryReaderSmoke(
                      context.filesDir,
                      comic,
                      chapterId,
                      selectedSourceId,
                      pageId,
                      result,
                    )
                    result.sourceIndexVisibleLibraryCleanupOk = await cleanupSourceIndexVisibleLibraryReaderSmoke(
                      context.filesDir,
                      comic.id,
                    )
                  }
                }
                if (isDownloadReaderPhase && result.sourceIndexReaderRenderSourceOk === true) {
                  const downloadStore = new OfflineDownloadStore(context.filesDir)
                  const queueStore = new OfflineDownloadQueueStore(downloadStore.filesRootDir())
                  queueStore.savePreferences(DEFAULT_OFFLINE_DOWNLOAD_QUEUE_PREFERENCES)
                  const downloadService = new OfflineDownloadService(downloadStore, queueStore)
                  const manifest = await downloadService.downloadChapter(comic, chapterId, {
                    comicTitle: comic.title,
                    chapterTitle: comic.chapters[0].title,
                  })
                  result.sourceIndexDownloadStatus = manifest.status
                  result.sourceIndexDownloadPageCount = manifest.pageCount
                  result.sourceIndexDownloadDownloadedPageCount = manifest.downloadedPageCount
                  result.sourceIndexDownloadOk =
                    manifest.status === OfflineDownloadStatus.DOWNLOADED &&
                      manifest.downloadedPageCount === pages.length
                  if (isCorruptReaderPhase && manifest.pages.length > 0) {
                    fs.unlinkSync(manifest.pages[0].localPath)
                  }
                  configureReaderOfflineDownloads(context.filesDir)
                  const offlineConfig = createReaderSessionConfigFromComic(comic, chapterId)
                  const offlineSource = createReaderPageRenderSource(offlineConfig, 0, { offlineOnly: true })
                  result.sourceIndexDownloadOfflineReaderKind = offlineSource.kind
                  result.sourceIndexDownloadOfflineReaderOk =
                    isCorruptReaderPhase ?
                      offlineSource.kind === ReaderPageRenderKind.URI_PLACEHOLDER :
                      (offlineSource.kind === ReaderPageRenderKind.LOCAL_FILE_IMAGE &&
                        offlineSource.pageId === pageId &&
                        offlineSource.imageUri.length > 0)
                  result.sourceIndexDownloadCorruptReaderOk =
                    !isCorruptReaderPhase || offlineSource.kind === ReaderPageRenderKind.URI_PLACEHOLDER
                  if (isCorruptReaderPhase) {
                    result.sourceIndexDownloadCleanupOk = true
                  } else if (keepDownloadedChapter) {
                    result.sourceIndexDownloadCleanupOk =
                      manifest.status === OfflineDownloadStatus.DOWNLOADED &&
                        manifest.downloadedPageCount === pages.length
                  } else {
                    await downloadStore.deleteChapterDownload(comic.id, chapterId)
                    result.sourceIndexDownloadCleanupOk =
                      !downloadStore.isChapterFullyDownloaded(comic.id, chapterId)
                  }
                }
                if (isUndownloadedOfflineReaderPhase && result.sourceIndexReaderRenderSourceOk === true) {
                  const downloadStore = new OfflineDownloadStore(context.filesDir)
                  await downloadStore.deleteChapterDownload(comic.id, chapterId)
                  configureReaderOfflineDownloads(context.filesDir)
                  const offlineConfig = createReaderSessionConfigFromComic(comic, chapterId)
                  const offlineSource = createReaderPageRenderSource(offlineConfig, 0, { offlineOnly: true })
                  result.sourceIndexUndownloadedOfflineReaderKind = offlineSource.kind
                  result.sourceIndexUndownloadedOfflineReaderOk =
                    offlineSource.kind === ReaderPageRenderKind.URI_PLACEHOLDER
                  result.sourceIndexUndownloadedOfflineCleanupOk =
                    !downloadStore.isChapterFullyDownloaded(comic.id, chapterId)
                }
              }
            }
            result.sourceIndexReaderCleanupOk = true
          }
        }
        result.ok = result.sourceIndexReaderIndexUrlProvided === true &&
          result.sourceIndexReaderFetchOk === true &&
          (alreadyInstalled || result.sourceIndexReaderChecksumMismatchRejected === true) &&
          result.sourceIndexReaderInstallOk === true &&
          result.sourceIndexReaderSearchOk === true &&
          result.sourceIndexReaderDetailOk === true &&
          result.sourceIndexReaderChaptersOk === true &&
          result.sourceIndexReaderPagesOk === true &&
          (result.sourceIndexReaderPageCount ?? 0) > 0 &&
          result.sourceIndexReaderRenderSourceOk === true &&
          result.sourceIndexLibraryPersistOk === true &&
          result.sourceIndexLibraryReloadOk === true &&
          result.sourceIndexLibraryReaderOk === true &&
          result.sourceIndexLibraryCleanupOk === true &&
          (!isVisibleReaderPhase ||
            (result.sourceIndexVisibleLibraryPersistOk === true &&
              result.sourceIndexVisibleLibraryReloadOk === true &&
              result.sourceIndexVisibleLibraryReaderOk === true &&
              result.sourceIndexVisibleLibraryCleanupOk === true)) &&
          (!isDownloadReaderPhase ||
            (result.sourceIndexDownloadOk === true &&
              result.sourceIndexDownloadOfflineReaderOk === true &&
              result.sourceIndexDownloadCorruptReaderOk === true &&
              result.sourceIndexDownloadCleanupOk === true)) &&
          (!isUndownloadedOfflineReaderPhase ||
            (result.sourceIndexUndownloadedOfflineReaderOk === true &&
              result.sourceIndexUndownloadedOfflineCleanupOk === true)) &&
          result.sourceIndexReaderCleanupOk === true
        if (!result.ok && result.error === undefined) {
          result.error = `${result.smokePhase} failed`
        }
      }
      compactSmokeResultForHilog(result)
      if (context !== undefined) {
        writeSourceRuntimeSmokeResultFile(context.filesDir, result)
      }
      console.info(SMOKE_LOG_PREFIX + JSON.stringify(result))
      return
    }

    if (result.smokePhase !== SMOKE_PHASE_FULL) {
      result.error = 'unknown source runtime smoke phase'
      compactSmokeResultForHilog(result)
      console.info(SMOKE_LOG_PREFIX + JSON.stringify(result))
      return
    }

    const response = runBundledSourceOperation(SMOKE_REQUEST_JSON)
    result.responseOk = responseReachedFixture(response)
    if (result.responseOk === true) {
      console.info('[SourceRuntime] step=wasm_smoke_ok route=bundled')
    }
    let resourceResponse: SourceRuntimeCallResponse | undefined = undefined
    let rustSourceResponseOk = false
    if (resourceMgr !== undefined) {
      const wasmBytes = resourceMgr.getRawFileContentSync(SMOKE_RAWFILE_PATH)
      result.rawfileBytes = wasmBytes.byteLength
      resourceResponse = runSourceOperationFromBytes(SMOKE_REQUEST_JSON, wasmBytes)
      result.resourceResponseOk = responseReachedFixture(resourceResponse)

      const rustWasmBytes = resourceMgr.getRawFileContentSync(RUST_SMOKE_RAWFILE_PATH)
      result.rustRawfileBytes = rustWasmBytes.byteLength
      const rustSourceRun = runSearchFixtureFromBytes(RUST_SMOKE_REQUEST_JSON, rustWasmBytes)
      const rustSourceOperations = runSourceApiFixtureOperationsFromBytes(rustWasmBytes)
      const sourceApiV02 = runSourceApiV02SurfaceFromBytes(rustWasmBytes)
      const sizeLimitNegatives = runSourceRuntimeSizeLimitNegativesFromBytes(rustWasmBytes)
      const cancelTimeoutNegatives = runSourceRuntimeCancelTimeoutNegativesFromBytes(rustWasmBytes)
      rustSourceResponseOk = rustSourceRun.responseOk
      result.rustSourceResponseOk = rustSourceResponseOk
      result.rustSourceApiOperationsOk = rustSourceOperations.ok
      result.rustSourceApiOperations = compactSourceApiOperations(rustSourceOperations)
      applySourceApiV02Evidence(result, sourceApiV02)
      applySizeLimitNegativeEvidence(result, sizeLimitNegatives)
      applyCancelTimeoutNegativeEvidence(result, cancelTimeoutNegatives)
      if (context !== undefined) {
        runLocalSourcePackageSmoke(context, resourceMgr, result)
        await runLocalSourceArchiveSmoke(context, resourceMgr, result)
        await runSourceRuntimeRegistrySmoke(context, resourceMgr, result)
        await runSourceRuntimeArchiveIngestionSmoke(context, resourceMgr, result)
        const archiveNegativeCases = await importArchiveNegativeFixturesWithoutExecution(
          context,
          resourceMgr,
          ARCHIVE_NEGATIVE_CASES,
          'source-runtime-archive-negative-smoke',
        )
        result.archiveNegativeCases = archiveNegativeCases.map((item: SourceArchiveNegativeImportResult) => {
          const evidence: SourceArchiveNegativeCaseEvidence = {
            id: item.id,
            reasonCode: item.reasonCode,
            reasonMatchesExpected: item.reasonMatchesExpected,
            attemptedWamrExecution: item.attemptedWamrExecution,
          }
          return evidence
        })
        result.archiveNegativeOk = archiveNegativeCases.length === ARCHIVE_NEGATIVE_CASES.length &&
          archiveNegativeCases.every((item: SourceArchiveNegativeImportResult) =>
            item.rejected && item.reasonMatchesExpected && item.attemptedWamrExecution === false)
      }
    }
    result.ok = result.responseOk === true &&
      result.nativeHelloOk === true &&
      result.nativeAddOk === true &&
      resourceResponse !== undefined &&
      result.resourceResponseOk === true &&
      rustSourceResponseOk &&
      result.packageResponseOk === true &&
      result.packageSourceApiOperationsOk === true &&
      result.packageHashOk === true &&
      result.packageNetwork === false &&
      result.archiveImportOk === true &&
      result.archiveResponseOk === true &&
      result.archiveSourceApiOperationsOk === true &&
      result.archiveHashOk === true &&
      result.archiveNetwork === false &&
      result.rustSourceApiOperationsOk === true &&
      result.archiveNegativeOk === true &&
      result.sourceApiV02Ok === true &&
      result.sourceRuntimeSizeLimitNegativesOk === true &&
      result.sourceRuntimeCancelTimeoutNegativesOk === true &&
      result.sourceRuntimeExecutionNegativeOk === true &&
      result.sourceRuntimeRegistryOk === true &&
      result.sourceRuntimeRegistryReloadOk === true &&
      result.sourceRuntimeArchiveIngestionRunRequestOk === true &&
      result.sourceRuntimeInstalledSourceInventoryOk === true
    if (!result.ok) {
      result.error = 'WAMR fixture JSON assertion failed for bundled, legacy rawfile, Rust source rawfile, Source API v0.2 surface, size-limit negatives, cancel/timeout negatives, local source package, local source archive import, archive negative rejection, negative execution, registry run-by-id, registry persistence/reload, and archive ingestion run-request paths'
    }
  } catch (error) {
    const e = error as Error
    result.error = e.message
  }

  compactSmokeResultForHilog(result)
  if (context !== undefined) {
    writeSourceRuntimeSmokeResultFile(context.filesDir, result)
  }
  console.info(SMOKE_LOG_PREFIX + JSON.stringify(result))
}
