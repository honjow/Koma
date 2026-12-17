import { common } from '@kit.AbilityKit'
import { UIContext } from '@kit.ArkUI'
import { AppStrings } from '../i18n/AppStrings'
import { privateLibraryFailureMessage } from '../model/PrivateLibraryFeedback'
import { RemoteServerStore } from '../model/RemoteServerStore'
import { sourceCatalogLanguage } from '../model/SourceCatalogPresentation'
import { pendingServerPackages, ServerPackageNames, serverRepositoryLabel, verifyServerPackages } from '../model/SuwayomiExtensions'
import { SourceInstallResult, SuwayomiSourceInstall } from '../model/SuwayomiSourceInstall'
import { SuwayomiExtension, SuwayomiExtensionAction } from '../remote/SuwayomiModels'
import { sourceLanguageName } from '../sourceRuntime/SourceLanguagePresentation'
import { serverFilters } from '../state/SourceCatalogFilterState'
import { komaAlertOptions, komaShowToast, komaToastOptions } from '../theme/KomaPopupOptions'
import { ThemeConstants } from '../theme/ThemeConstants'

function s(key: string): string { return AppStrings.get(key) }

export function serverPackageNames(catalog: SuwayomiExtension[], rows: SuwayomiExtension[]): ServerPackageNames {
  const locale = AppStrings.effectiveLocale()
  return new ServerPackageNames(catalog, rows, (code: string): string =>
    sourceLanguageName(sourceCatalogLanguage(code === 'multi' ? 'all' : code), locale) ||
      s('source_catalog_language_unknown'))
}

// Recovery and extension management must identify and confirm exactly the
// same server offer. The index path and query can contain private tokens.
export function confirmServerPackage(ui: UIContext, item: SuwayomiExtension, names: ServerPackageNames,
  action: SuwayomiExtensionAction, label: string, cancel: () => void, accept: () => void): void {
  const repository = serverRepositoryLabel(item.extensionStore, item.storeIndexUrl)
  // For updates the API reports the installed version until the update succeeds.
  const version = (action === 'update' ? s('source_pkg_installed') + ' ' : '') + 'v' + item.versionName
  const message = names.repository(item, repository.title) + (action === 'update' ? '\n' : ' · ') + version + '\n\n' +
    s(action === 'uninstall' ? 'suwayomi_uninstall_confirm' : 'suwayomi_install_confirm')
  ui.showAlertDialog(komaAlertOptions({ title: label + ' · ' + names.short(item), message, autoCancel: true, cancel,
    primaryButton: { value: s('common_cancel'), action: cancel },
    secondaryButton: { value: label, fontColor: action === 'uninstall' ? ThemeConstants.DANGER : ThemeConstants.BRAND_PRIMARY,
      action: accept } }))
}

export async function requestSuwayomiInstall(ui: UIContext, repair: SuwayomiSourceInstall,
  active: () => boolean, progress: (stage: 'matched' | 'installing') => void): Promise<SourceInstallResult> {
  const client = repair.client
  const current = (): boolean => active() && RemoteServerStore.currentSuwayomiSession(client.serverId) === client
  if (!current()) return 'cancelled'
  try {
    const state = await repair.sourceState()
    if (!current()) return 'cancelled'
    if (state === 'ready') return 'ready'
    if (state === 'changed') return 'manage'
    const offer = await repair.prepare()
    if (!current()) return 'cancelled'
    if (!offer) return 'manage'
    const item = offer.item
    const filters = serverFilters(client.serverId)
    if (item.contentWarning === 'NSFW') await filters.prepare(ui.getHostContext() as common.UIAbilityContext)
    if (!current()) return 'cancelled'
    if (!filters.canOpenCatalog(item.contentWarning)) return 'manage'
    if (pendingServerPackages(client)) {
      if (!repair.canVerify(item)) return 'manage'
      // A lost reply is not a failed installation. Only ask for another
      // write once this exact single-package attempt is known to have failed.
      const receipt = await verifyServerPackages(client)
      if (!current()) return 'cancelled'
      const now = await repair.sourceState()
      if (!current()) return 'cancelled'
      if (now === 'ready') return 'ready'
      if (now === 'changed' || !receipt.failed.length || !filters.canOpenCatalog(item.contentWarning)) return 'manage'
    }
    const names = serverPackageNames(offer.catalog, [item])
    progress('matched')
    const agreed = await new Promise<boolean>((resolve: (yes: boolean) => void): void => {
      confirmServerPackage(ui, item, names, 'install', s('source_pkg_install'),
        (): void => resolve(false), (): void => resolve(true))
    })
    if (!agreed || !current()) return 'cancelled'
    progress('installing')
    const result = await repair.install(offer, names, (): boolean => current() && filters.canOpenCatalog(item.contentWarning))
    if (!current()) return 'cancelled'
    if (result === 'failed') {
      komaShowToast(ui, komaToastOptions({ message: names.failure(s('suwayomi_install_incomplete'), [item]) }))
    }
    return result
  } catch (error) {
    if (current()) {
      komaShowToast(ui, komaToastOptions({ message: pendingServerPackages(client) ?
        s('suwayomi_pending_packages') : privateLibraryFailureMessage(error as Error, 'Suwayomi') }))
    }
    return 'failed'
  }
}
