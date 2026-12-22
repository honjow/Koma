import { ComponentContent, LoadingDialogV2, promptAction, UIContext } from '@kit.ArkUI'
import { DiagnosticLogger } from '../../diagnostics/DiagnosticLogger'
import { applyKomaLoadingDialogSurface } from '../../theme/KomaPopupOptions'

interface LoadingContentParams {
  message: ResourceStr
}

@Builder
function LoadingContent(params: LoadingContentParams) {
  LoadingDialogV2({ content: params.message })
}

/** Explicit operations that must keep a draft stable use one modal prompt.
 * Read-only navigation and background work must not use this interaction lock. */
export async function openKomaBlockingLoading(context: UIContext, message: ResourceStr): Promise<() => void> {
  let content: ComponentContent<LoadingContentParams> | undefined
  try {
    const prompt = context.getPromptAction()
    // The helper has no ArkUI component instance to own a custom builder.
    // Attach the dialog content to the caller's UI context explicitly.
    const dialog = new ComponentContent<LoadingContentParams>(context,
      wrapBuilder<[LoadingContentParams]>(LoadingContent), { message })
    content = dialog
    const options: promptAction.DialogOptions = {
      alignment: DialogAlignment.Center,
      autoCancel: false,
      onWillDismiss: (_action: DismissDialogAction): void => {},
    }
    applyKomaLoadingDialogSurface(options)
    await prompt.openCustomDialog(dialog, options)
    let closed = false
    return (): void => {
      if (closed) return
      closed = true
      void prompt.closeCustomDialog(dialog).catch((): void => {
        DiagnosticLogger.warn('ui', 'loading_dialog_close_failed', 'reason=unavailable')
      }).finally((): void => { dialog.dispose() })
    }
  } catch (_error) {
    content?.dispose()
    // A prompt failure does not invalidate the user's explicit operation.
    return (): void => {}
  }
}
