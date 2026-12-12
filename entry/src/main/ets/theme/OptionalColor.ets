import { ColorMetrics, UIContext } from '@kit.ArkUI'

/** Only for optional native overrides. Keep resource tracking and never cache a resolved theme color. */
export function optionalColor(value: ResourceColor): ColorMetrics | undefined {
  try {
    return ColorMetrics.resourceColor(value)
  } catch (_error) {
    console.warn('[Theme] step=optional_color_unavailable')
    return undefined
  }
}

/** Derived colors need real channels. If ArkUI cannot resolve an ID, ask the
 * same host for that resource. Never substitute a palette or cache the RGB. */
export function componentColor(value: ResourceColor, context: UIContext): ColorMetrics {
  try {
    return ColorMetrics.resourceColor(value)
  } catch (original) {
    try {
      if (typeof value === 'number') return ColorMetrics.numeric(value)
      if (typeof value === 'object' && value.id > 0) {
        const host = context.getHostContext()
        if (host !== undefined) return ColorMetrics.numeric(host.resourceManager.getColorSync(value.id))
      }
    } catch (_error) {
      console.warn('[Theme] step=color_id_lookup_failed')
    }
    throw original as Error
  }
}
