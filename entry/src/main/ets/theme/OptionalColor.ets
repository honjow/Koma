import { ColorMetrics } from '@kit.ArkUI'

/** Only for optional native overrides. Keep resource tracking and never cache a resolved theme color. */
export function optionalColor(value: ResourceColor): ColorMetrics | undefined {
  try {
    return ColorMetrics.resourceColor(value)
  } catch (_error) {
    console.warn('[Theme] step=optional_color_unavailable')
    return undefined
  }
}
