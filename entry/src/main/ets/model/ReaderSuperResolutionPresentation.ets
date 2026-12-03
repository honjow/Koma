import { AppStrings } from '../i18n/AppStrings'
import { ReaderSuperResolutionModelRegistry } from './ReaderSuperResolutionModelRegistry'

export function readerSuperResolutionModelLabel(model: string): string {
  const definition = ReaderSuperResolutionModelRegistry.find(model)
  if (definition === null) return AppStrings.get('settings_reader_super_resolution_model_not_selected')
  return definition.titleStringKey.length > 0 ? AppStrings.get(definition.titleStringKey) : definition.title
}
