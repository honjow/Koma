import { KomaModalScaffold } from './KomaModalScaffold'
import { ConciseListRow } from './ui/ConciseListRow'
import { AppStrings } from '../i18n/AppStrings'
import { ThemeConstants } from '../theme/ThemeConstants'
import { SourcePackageBatchFailure, SourcePackageBatchResult, SourcePackageBatchState } from '../state/SourcePackageBatchState'

// Successful actions have no detail rows. Use the same toast for the initial
// receipt and the menu entry, and reserve the sheet for actionable results.
export function packageBatchToast(result: SourcePackageBatchResult, extensions: boolean = false): string {
  if (result.awaitingCheck || result.failures.length > 0 || result.refreshFailed) return ''
  const key = extensions ? 'suwayomi_batch_success_' : 'source_pkg_batch_success_'
  const message = AppStrings.format(key + result.action, result.succeeded)
  const summary = result.skipped > 0 ? message + ' · ' + AppStrings.format('source_pkg_batch_skipped', result.skipped) : message
  return result.singleName ? summary + ' · ' + result.singleName : summary
}

@ComponentV2
export struct SourcePackageBatchSheet {
  @Param @Require batch: SourcePackageBatchState
  @Param title: string = ''
  @Event close: () => void = () => {}
  @Event retry: () => void = () => {}

  @Computed private get entries(): SourcePackageBatchFailure[] {
    const result = this.batch.result
    return result?.awaitingCheck ?? result?.failures ?? []
  }

  build() {
    if (this.batch.result !== undefined) {
      KomaModalScaffold({
        title: this.title || AppStrings.get('source_pkg_batch_result'),
        subtitle: this.batch.result!.awaitingCheck ? AppStrings.get('suwayomi_pending_packages') :
          AppStrings.format('source_pkg_batch_summary', this.batch.result!.succeeded,
            this.batch.result!.failures.length, this.batch.result!.skipped),
        onClose: (): void => { this.close() },
      }) {
        if (this.batch.result!.refreshFailed) {
          ListItem() {
            Text(AppStrings.get('source_pkg_committed_refresh_failed'))
              .fontSize(ThemeConstants.FONT_SIZE_BODY)
              .fontColor(ThemeConstants.TEXT_SECONDARY)
          }
        }
        if (this.entries.length > 0) {
          ListItem() {
            Button(AppStrings.get(this.batch.result!.awaitingCheck ? 'suwayomi_verify_packages' : 'source_pkg_batch_retry_failed'))
              .enabled(this.batch.action === undefined)
              .onClick((): void => {
                this.retry()
              })
          }
          ForEach(this.entries, (failure: SourcePackageBatchFailure) => {
            ListItem() {
              ConciseListRow({ title: failure.name, wrapTitle: failure.wrapName ?? false,
                subtitle: failure.reason, showChevron: false })
            }
          }, (failure: SourcePackageBatchFailure): string => failure.id + ':' + failure.name + ':' + failure.reason)
        }
      }
    }
  }
}
