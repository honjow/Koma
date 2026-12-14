import { common } from '@kit.AbilityKit'
import { getInstalledSourcePackage, pickSourcePackageArchives, SourcePackageInstallResult } from './SourceRuntimeAppRegistry'
import { SourceIndexService } from './SourceIndexService'
import { appSourcePackageManagerCache } from '../viewmodel/SourcePackageManagerCache'
import { DiagnosticLogger } from '../diagnostics/DiagnosticLogger'

// The root Browse button and manager share one picker owner. Archive install
// still enters SourceIndexService's existing exclusive install barrier.
@ObservedV2
export class SourcePackageLocalImport {
  @Trace busy: boolean = false

  async run(context: common.UIAbilityContext): Promise<SourcePackageInstallResult[]> {
    if (this.busy) return []
    this.busy = true
    try {
      const uris = await pickSourcePackageArchives(context)
      const results: SourcePackageInstallResult[] = []
      const service = new SourceIndexService(context)
      for (const uri of uris) {
        // Keep the suffix rule local to the picker. Install still validates each package.
        try {
          const path = decodeURIComponent(uri.split('#')[0].split('?')[0])
          if (!path.toLowerCase().endsWith('.koma')) {
            results.push({ ok: false, reasonCode: 'unsafe_archive_entry' })
            continue
          }
          results.push(await service.installLocalArchive(uri))
        } catch (error) {
          DiagnosticLogger.exception('source_package', 'import_failed', error as Error)
          results.push({ ok: false, reasonCode: 'import_failed' })
          continue
        }
        const result = results[results.length - 1]
        const id = result.id
        if (result.ok && id !== undefined) {
          try {
            const source = getInstalledSourcePackage(id)
            if (source !== undefined) appSourcePackageManagerCache.recordInstalledPackage(source)
          } catch (error) {
            result.refreshFailed = true
            DiagnosticLogger.exception('source_package', 'install_refresh_failed', error as Error)
          }
        }
      }
      return results
    } finally { this.busy = false }
  }
}

export const appSourcePackageLocalImport: SourcePackageLocalImport = new SourcePackageLocalImport()
