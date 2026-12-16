import { common } from '@kit.AbilityKit'
import { fileIo as fs, fileUri, picker } from '@kit.CoreFileKit'
import { KOMA_BUNDLE_NAME } from '../common/Constants'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'

// Core File Kit FAQ 0006. The app has one DOWNLOAD directory. Reads, workers
// and writes address it even before there is a window or if a request fails.
export function komaContentStorageUri(): string {
  return 'file://docs/storage/Users/currentUser/Download/' + KOMA_BUNDLE_NAME
}

export function komaContentStorageBase(_context: common.Context): string {
  return new fileUri.FileUri(komaContentStorageUri()).path
}

export function komaRuntimeStorageKey(context: common.Context): string {
  return context.filesDir
}

// Only remove Koma's obsolete locator. Never open it, follow its contents or
// enumerate either the old sandbox or the user's downloaded files.
export function discardObsoleteStorageLocator(context: common.Context): void {
  const locator = context.filesDir + '/.koma-content-storage.v1.json'
  for (const path of [locator, locator + '.tmp']) {
    try {
      if (fs.accessSync(path)) fs.unlinkSync(path)
    } catch (error) {
      DiagnosticLogger.exception('storage', 'obsolete_locator_cleanup_failed', error as Error)
    }
  }
}

// Coalesce window startup and concurrent consumers. A successful picker
// result means the URI was returned, never that a particular write succeeded.
let downloadRequested: boolean = false
let pendingDownload: Promise<void> | undefined = undefined

async function requestSystemDownload(context: common.UIAbilityContext): Promise<void> {
  try {
    // DOWNLOAD without file names requests the system app directory silently.
    // Never persist, manually activate or revoke the returned grant.
    const options = new picker.DocumentSaveOptions()
    options.pickerMode = picker.DocumentPickerMode.DOWNLOAD
    const result = await new picker.DocumentViewPicker(context).save(options)
    if (!result.length || new fileUri.FileUri(result[0]).path.replace(/\/+$/, '') !== komaContentStorageBase(context)) {
      DiagnosticLogger.warn('storage', 'download_directory_unexpected', '')
      return
    }
    downloadRequested = true
    DiagnosticLogger.info('storage', 'download_directory_returned', '')
  } catch (error) {
    // A failed request says nothing about existing files. Let the actual
    // operation report its own error and allow the next request to retry.
    DiagnosticLogger.exception('storage', 'download_directory_request_failed', error as Error)
  }
}

export async function ensureKomaContentStorageBase(context: common.UIAbilityContext): Promise<string> {
  if (!downloadRequested) {
    if (pendingDownload === undefined) {
      pendingDownload = requestSystemDownload(context).finally((): void => { pendingDownload = undefined })
    }
    await pendingDownload
  }
  return komaContentStorageBase(context)
}
