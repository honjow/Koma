import { UIContext } from '@kit.ArkUI'
import { Comic, ComicSourceKind, isLinkedArchive } from '../model/ComicModels'
import { AppStrings } from '../i18n/AppStrings'
import { komaDialogMaterial } from '../theme/KomaPopupOptions'
import { ThemeConstants } from '../theme/ThemeConstants'

// A managed copy may be the user's only remaining copy. An external file
// stays in place, but its read grant or folder membership does not.
function removalMessage(comic: Comic): string {
  const question = AppStrings.format('library_remove_message', comic.title)
  if (comic.sourceKind === ComicSourceKind.LOCAL_ARCHIVE) {
    return question + '\n' + AppStrings.get(isLinkedArchive(comic) ? 'library_remove_linked' : 'library_remove_copy')
  }
  if (comic.sourceKind === ComicSourceKind.LOCAL_FOLDER) {
    return question + '\n' + AppStrings.get(comic.localImportOrigin?.kind === 'images' ?
      'library_remove_images' : 'library_remove_folder')
  }
  return question
}

export function confirmLibraryRemoval(context: UIContext, comic: Comic, remove: () => void): void {
  context.showAlertDialog({
    systemMaterial: komaDialogMaterial(),
    title: AppStrings.get('library_remove_title'),
    message: removalMessage(comic),
    autoCancel: true,
    primaryButton: { value: AppStrings.get('common_cancel'), action: (): void => {} },
    secondaryButton: { value: AppStrings.get('common_remove'), fontColor: ThemeConstants.DANGER, action: remove },
  })
}
