import { common } from '@kit.AbilityKit'
import { resourceManager } from '@kit.LocalizationKit'

export class AppStrings {
  private static context: common.Context | null = null
  private static overrideResMgr: resourceManager.ResourceManager | null = null
  private static readonly resolvedStrings = new Map<string, string>()
  private static cachedLocale: string = ''
  private static observedLocale?: () => string

  static init(context: common.Context, observedLocale?: () => string): void {
    AppStrings.context = context
    if (observedLocale !== undefined) AppStrings.observedLocale = observedLocale
    AppStrings.invalidateResources()
  }

  static invalidateResources(): void {
    AppStrings.resolvedStrings.clear()
  }

  static effectiveLocale(): string {
    return AppStrings.observedLocale?.() ?? ''
  }

  static setOverrideLocale(locale: string): string {
    if (locale.length === 0) {
      AppStrings.overrideResMgr = null
      AppStrings.invalidateResources()
      return locale
    }
    if (AppStrings.context === null) throw new Error('language_resources_not_initialized')
    const config: resourceManager.Configuration = AppStrings.context.resourceManager.getOverrideConfiguration()
    config.locale = locale
    // Construction must succeed before replacing the previous manager.
    const next = AppStrings.context.resourceManager.getOverrideResourceManager(config)
    AppStrings.overrideResMgr = next
    AppStrings.invalidateResources()
    return locale
  }

  static get(name: string): string {
    // Read the locale signal so computed labels repaint on in-app language switches.
    const locale: string = AppStrings.effectiveLocale()
    if (AppStrings.cachedLocale !== locale) {
      AppStrings.cachedLocale = locale
      AppStrings.invalidateResources()
    }
    const cached = AppStrings.resolvedStrings.get(name)
    if (cached !== undefined) return cached
    const mgr: resourceManager.ResourceManager | undefined =
      AppStrings.overrideResMgr ?? AppStrings.context?.resourceManager
    if (mgr === undefined) {
      return name
    }
    try {
      // Reuse only successful resource reads in this configuration. A failed
      // lookup can resolve later when resources become available.
      const resolved = mgr.getStringByNameSync(name)
      AppStrings.resolvedStrings.set(name, resolved)
      return resolved
    } catch (_error) {
      return name
    }
  }

  static format(name: string, ...args: Array<string | number>): string {
    let value = AppStrings.get(name)
    args.forEach((arg: string | number) => {
      value = value.replace('%s', `${arg}`)
    })
    return value
  }
}
